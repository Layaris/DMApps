import Foundation

/// Brightness of each row of a screenshot, used to find where two of them overlap.
public struct RowSignature: Sendable, Equatable {
    static let columns = 32
    let rows: [[UInt8]]
    public let height: Int

    public init(_ image: PixelView) {
        height = image.height
        // The scroll indicator lives in the last percents of the width: leave the edges out.
        let left = image.width / 20, usable = image.width * 9 / 10
        rows = (0..<image.height).map { y in
            (0..<Self.columns).map { column in
                let start = left + column * usable / Self.columns
                let end = left + (column + 1) * usable / Self.columns
                let step = max(1, (end - start) / 4)
                var sum = 0, count = 0
                for x in stride(from: start, to: max(end, start + 1), by: step) {
                    sum += Int(image[x, y].luma)
                    count += 1
                }
                return UInt8(sum / max(1, count))
            }
        }
    }

    fileprivate func difference(_ row: Int, _ other: RowSignature, _ otherRow: Int) -> Int {
        var sum = 0
        for column in 0..<Self.columns {
            sum += abs(Int(rows[row][column]) - Int(other.rows[otherRow][column]))
        }
        return sum / Self.columns
    }
}

/// Joins screenshots taken while scrolling into one tall picture.
public enum ImageStitcher {
    /// The rows of one screenshot that go into the result, top to bottom.
    public struct Slice: Sendable, Equatable {
        public var image: Int
        public var rows: Range<Int>
    }

    /// Returns `nil` when two neighbours have nothing in common.
    public static func plan(_ images: [RowSignature]) -> [Slice]? {
        guard let first = images.first else { return nil }
        guard images.count > 1 else { return [Slice(image: 0, rows: 0..<first.height)] }
        // Bars at the top and bottom stay put while the content scrolls.
        let header = fixedRows(images, fromTop: true)
        let footer = fixedRows(images, fromTop: false)
        var slices = [Slice(image: 0, rows: 0..<(first.height - footer))]
        for index in 1..<images.count {
            guard let shift = shift(from: images[index - 1], to: images[index], header, footer) else { return nil }
            if shift == 0 { continue }
            let end = images[index].height - footer
            slices.append(Slice(image: index, rows: (end - shift)..<end))
        }
        if footer > 0 {
            let last = images.count - 1
            slices.append(Slice(image: last, rows: (images[last].height - footer)..<images[last].height))
        }
        return slices
    }

    private static func fixedRows(_ images: [RowSignature], fromTop: Bool) -> Int {
        let height = images.map(\.height).min() ?? 0
        var count = 0
        while count < height / 4 {
            let isFixed = (1..<images.count).allSatisfy { index in
                let a = images[index - 1], b = images[index]
                return a.difference(fromTop ? count : a.height - 1 - count, b, fromTop ? count : b.height - 1 - count) <= 2
            }
            guard isFixed else { break }
            count += 1
        }
        return count
    }

    /// How many rows the content moved up between two screenshots.
    private static func shift(
        from a: RowSignature, to b: RowSignature, _ header: Int, _ footer: Int
    ) -> Int? {
        let top = header, bottom = min(a.height, b.height) - footer
        let usable = bottom - top
        guard usable > 80 else { return nil }
        let smallestOverlap = max(40, usable / 12)
        var best: (shift: Int, score: Double)?
        for shift in 0...(usable - smallestOverlap) {
            let overlap = usable - shift
            let step = max(1, overlap / 60)
            var sum = 0, count = 0, texture = 0
            for offset in stride(from: 0, to: overlap, by: step) {
                sum += a.difference(top + shift + offset, b, top + offset)
                if offset >= step { texture += b.difference(top + offset, b, top + offset - step) }
                count += 1
                // Give up early on hopeless positions.
                if count > 12, sum > count * 12 { break }
            }
            // An overlap of blank rows matches anything and proves nothing.
            guard Double(sum) / Double(count) < 4, texture > count else { continue }
            // The sample may have skipped the one row that tells this position from the next.
            let score = Double((0..<overlap).reduce(0) { $0 + a.difference(top + shift + $1, b, top + $1) })
                / Double(overlap)
            if best.map({ score < $0.score - 0.01 }) ?? true { best = (shift, score) }
        }
        return best?.shift
    }
}
