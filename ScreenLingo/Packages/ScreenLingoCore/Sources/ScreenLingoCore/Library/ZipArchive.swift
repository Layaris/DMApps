import Foundation

public enum ArchiveError: Error, Equatable {
    case notAnArchive, damaged, unsupported, missingEntry
}

/// Reads ZIP files, the container of EPUB books and CBZ comics.
public struct ZipArchive: Sendable {
    public struct Entry: Sendable, Hashable {
        public var path: String
        public var size: Int
        fileprivate var compressedSize: Int
        fileprivate var method: UInt16
        fileprivate var offset: Int
    }

    public let entries: [Entry]
    private let data: Data
    private let index: [String: Int]

    /// A single entry never expands to more than this, whatever the archive claims.
    private static let largestEntry = 256 * 1024 * 1024

    public init(url: URL) throws {
        try self.init(data: try Data(contentsOf: url, options: .mappedIfSafe))
    }

    public init(data: Data) throws {
        // Slices keep the indices of their parent; start from zero.
        let data = data.startIndex == 0 ? data : Data(data)
        guard let end = Self.endOfDirectory(in: data) else { throw ArchiveError.notAnArchive }
        let count = data.integer16(end + 10)
        var cursor = data.integer32(end + 16)
        var entries: [Entry] = []
        for _ in 0..<count {
            guard cursor + 46 <= data.count, data.integer32(cursor) == 0x0201_4b50 else {
                throw ArchiveError.damaged
            }
            let nameLength = data.integer16(cursor + 28)
            let extra = data.integer16(cursor + 30) + data.integer16(cursor + 32)
            guard cursor + 46 + nameLength <= data.count else { throw ArchiveError.damaged }
            let name = data.subdata(in: (cursor + 46)..<(cursor + 46 + nameLength))
            let entry = Entry(
                path: String(data: name, encoding: .utf8) ?? TextDecoding.string(from: name),
                size: data.integer32(cursor + 24), compressedSize: data.integer32(cursor + 20),
                method: UInt16(data.integer16(cursor + 10)), offset: data.integer32(cursor + 42)
            )
            if !entry.path.hasSuffix("/") { entries.append(entry) }
            cursor += 46 + nameLength + extra
        }
        self.data = data
        self.entries = entries
        index = Dictionary(entries.enumerated().map { ($1.path, $0) }, uniquingKeysWith: { a, _ in a })
    }

    public func contains(_ path: String) -> Bool { index[path] != nil }

    public func data(for path: String) throws -> Data {
        guard let position = index[path] else { throw ArchiveError.missingEntry }
        return try data(for: entries[position])
    }

    public func data(for entry: Entry) throws -> Data {
        let header = entry.offset
        guard header + 30 <= data.count, data.integer32(header) == 0x0403_4b50 else {
            throw ArchiveError.damaged
        }
        let start = header + 30 + data.integer16(header + 26) + data.integer16(header + 28)
        guard start + entry.compressedSize <= data.count else { throw ArchiveError.damaged }
        let content = data.subdata(in: start..<(start + entry.compressedSize))
        switch entry.method {
        case 0: return content
        case 8:
            guard entry.size <= Self.largestEntry else { throw ArchiveError.unsupported }
            return try Inflate.decompress(content, expectedSize: entry.size)
        default: throw ArchiveError.unsupported
        }
    }

    private static func endOfDirectory(in data: Data) -> Int? {
        guard data.count >= 22 else { return nil }
        let earliest = max(0, data.count - 22 - 65_535)
        return stride(from: data.count - 22, through: earliest, by: -1).first {
            data[$0] == 0x50 && data.integer32($0) == 0x0605_4b50
        }
    }
}

extension Data {
    fileprivate func integer16(_ offset: Int) -> Int {
        Int(self[offset]) | Int(self[offset + 1]) << 8
    }

    fileprivate func integer32(_ offset: Int) -> Int {
        integer16(offset) | integer16(offset + 2) << 16
    }
}
