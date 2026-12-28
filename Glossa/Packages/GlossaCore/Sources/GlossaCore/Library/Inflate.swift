import Foundation

/// Decompresses DEFLATE data (RFC 1951).
enum Inflate {
    static func decompress(_ data: Data, expectedSize: Int) throws -> Data {
        try data.withUnsafeBytes { raw in
            var reader = BitReader(bytes: raw.bindMemory(to: UInt8.self))
            var output: [UInt8] = []
            output.reserveCapacity(expectedSize)
            var isLast = false
            while !isLast {
                isLast = try reader.bits(1) == 1
                switch try reader.bits(2) {
                case 0: try copyStored(&reader, &output)
                case 1: try expand(&reader, &output, Huffman.fixedLiterals, Huffman.fixedDistances)
                case 2:
                    let (literals, distances) = try readTables(&reader)
                    try expand(&reader, &output, literals, distances)
                default: throw ArchiveError.damaged
                }
                guard output.count <= expectedSize else { throw ArchiveError.damaged }
            }
            guard output.count == expectedSize else { throw ArchiveError.damaged }
            return Data(output)
        }
    }

    private static let lengthBase = [
        3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, 35, 43, 51, 59, 67, 83, 99, 115,
        131, 163, 195, 227, 258,
    ]
    private static let lengthExtra = [
        0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0,
    ]
    private static let distanceBase = [
        1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193, 257, 385, 513, 769, 1025, 1537,
        2049, 3073, 4097, 6145, 8193, 12289, 16385, 24577,
    ]
    private static let distanceExtra = [
        0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12,
        13, 13,
    ]
    private static let codeLengthOrder = [16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15]

    private static func copyStored(_ reader: inout BitReader, _ output: inout [UInt8]) throws {
        reader.alignToByte()
        let length = try reader.bits(16)
        guard try reader.bits(16) == ~length & 0xFFFF else { throw ArchiveError.damaged }
        for _ in 0..<length { output.append(UInt8(try reader.bits(8))) }
    }

    private static func expand(
        _ reader: inout BitReader, _ output: inout [UInt8], _ literals: Huffman, _ distances: Huffman
    ) throws {
        while true {
            let symbol = try literals.decode(&reader)
            if symbol < 256 {
                output.append(UInt8(symbol))
                continue
            }
            if symbol == 256 { return }
            let lengthCode = symbol - 257
            guard lengthCode < lengthBase.count else { throw ArchiveError.damaged }
            let length = lengthBase[lengthCode] + (try reader.bits(lengthExtra[lengthCode]))
            let distanceCode = try distances.decode(&reader)
            guard distanceCode < distanceBase.count else { throw ArchiveError.damaged }
            let distance = distanceBase[distanceCode] + (try reader.bits(distanceExtra[distanceCode]))
            guard distance <= output.count else { throw ArchiveError.damaged }
            let start = output.count - distance
            for offset in 0..<length { output.append(output[start + offset]) }
        }
    }

    private static func readTables(_ reader: inout BitReader) throws -> (Huffman, Huffman) {
        let literalCount = try reader.bits(5) + 257
        let distanceCount = try reader.bits(5) + 1
        let codeCount = try reader.bits(4) + 4
        var codeLengths = [UInt8](repeating: 0, count: 19)
        for index in 0..<codeCount { codeLengths[codeLengthOrder[index]] = UInt8(try reader.bits(3)) }
        let codes = Huffman(lengths: codeLengths)

        var lengths: [UInt8] = []
        while lengths.count < literalCount + distanceCount {
            let symbol = try codes.decode(&reader)
            switch symbol {
            case 0...15: lengths.append(UInt8(symbol))
            case 16:
                guard let last = lengths.last else { throw ArchiveError.damaged }
                lengths += [UInt8](repeating: last, count: 3 + (try reader.bits(2)))
            case 17: lengths += [UInt8](repeating: 0, count: 3 + (try reader.bits(3)))
            default: lengths += [UInt8](repeating: 0, count: 11 + (try reader.bits(7)))
            }
        }
        guard lengths.count == literalCount + distanceCount else { throw ArchiveError.damaged }
        return (
            Huffman(lengths: Array(lengths[..<literalCount])), Huffman(lengths: Array(lengths[literalCount...]))
        )
    }
}

private struct BitReader {
    private let bytes: UnsafeBufferPointer<UInt8>
    private var position = 0
    private var buffer: UInt64 = 0
    private var available = 0

    init(bytes: UnsafeBufferPointer<UInt8>) { self.bytes = bytes }

    mutating func bits(_ count: Int) throws -> Int {
        if count == 0 { return 0 }
        fill()
        guard available >= count else { throw ArchiveError.damaged }
        let value = Int(buffer & (1 << UInt64(count) - 1))
        drop(count)
        return value
    }

    /// The next bits without consuming them; past the end they read as zero.
    mutating func peek(_ count: Int) -> Int {
        fill()
        return Int(buffer & (1 << UInt64(count) - 1))
    }

    mutating func consume(_ count: Int) throws {
        guard available >= count else { throw ArchiveError.damaged }
        drop(count)
    }

    mutating func alignToByte() { drop(available % 8) }

    private mutating func drop(_ count: Int) {
        buffer >>= UInt64(count)
        available -= count
    }

    private mutating func fill() {
        while available <= 48, position < bytes.count {
            buffer |= UInt64(bytes[position]) << UInt64(available)
            position += 1
            available += 8
        }
    }
}

/// A canonical Huffman code with a lookup table for the short codes, which are the frequent ones.
private struct Huffman {
    private static let tableBits = 10

    private var counts = [Int](repeating: 0, count: 16)
    private var symbols: [Int]
    /// Symbol in the high bits, code length in the low four; zero when the code is longer.
    private var table = [Int32](repeating: 0, count: 1 << tableBits)

    static let fixedLiterals = Huffman(lengths: (0..<288).map { symbol in
        switch symbol {
        case ..<144: 8
        case ..<256: 9
        case ..<280: 7
        default: 8
        }
    })
    static let fixedDistances = Huffman(lengths: [UInt8](repeating: 5, count: 30))

    init(lengths: [UInt8]) {
        for length in lengths { counts[Int(length)] += 1 }
        counts[0] = 0
        var offsets = [Int](repeating: 0, count: 16)
        var firstCodes = offsets
        var code = 0
        for length in 1..<16 {
            offsets[length] = offsets[length - 1] + counts[length - 1]
            code = (code + counts[length - 1]) << 1
            firstCodes[length] = code
        }
        symbols = [Int](repeating: 0, count: lengths.count)
        for (symbol, length) in lengths.enumerated() where length > 0 {
            let length = Int(length)
            symbols[offsets[length]] = symbol
            offsets[length] += 1
            let code = firstCodes[length]
            firstCodes[length] += 1
            guard length <= Self.tableBits else { continue }
            // Codes arrive most significant bit first, the reader works the other way round.
            var reversed = 0
            for bit in 0..<length where code >> bit & 1 == 1 { reversed |= 1 << (length - 1 - bit) }
            for index in stride(from: reversed, to: table.count, by: 1 << length) {
                table[index] = Int32(symbol << 4 | length)
            }
        }
    }

    func decode(_ reader: inout BitReader) throws -> Int {
        let entry = Int(table[reader.peek(Self.tableBits)])
        if entry != 0 {
            try reader.consume(entry & 15)
            return entry >> 4
        }
        var code = 0, first = 0, index = 0
        for length in 1..<16 {
            code |= try reader.bits(1)
            let count = counts[length]
            if code - count < first { return symbols[index + code - first] }
            index += count
            first = (first + count) << 1
            code <<= 1
        }
        throw ArchiveError.damaged
    }
}
