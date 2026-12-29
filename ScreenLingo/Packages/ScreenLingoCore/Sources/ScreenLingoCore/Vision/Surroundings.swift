#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

/// What lies around a text on a picture, which decides how its translation can be set.
public struct Surroundings: Hashable, Sendable, Codable {
    public var colors: TextColors
    /// Places for the translation, the closest to the original first. All contain empty background
    /// only; the later ones are roomier. The first also covers the original.
    public var spaces: [CGRect]
    /// The text stands in the middle of its background, as on a button or in a speech bubble.
    public var isCentered: Bool

    public init(colors: TextColors, spaces: [CGRect], isCentered: Bool = false) {
        self.colors = colors
        self.spaces = spaces
        self.isCentered = isCentered
    }

    public func offsetBy(dx: CGFloat, dy: CGFloat) -> Surroundings {
        var moved = self
        moved.spaces = spaces.map { $0.offsetBy(dx: dx, dy: dy) }
        return moved
    }
}

/// Finds the colours of the texts on a picture and the empty space next to them.
public struct SurroundingsReader {
    private let image: PixelView
    private let sampler: ColorSampler

    public init(_ image: PixelView) {
        self.image = image
        sampler = ColorSampler(image)
    }

    public func surroundings(of blocks: [TextBlock]) -> [Surroundings] {
        blocks.indices.map { index in
            let others = blocks.indices.filter { $0 != index }.map { blocks[$0] }
            return surroundings(of: blocks[index], among: others)
        }
    }

    private func surroundings(of block: TextBlock, among others: [TextBlock]) -> Surroundings {
        let colors = sampler.colors(of: block.frame)
        let frame = block.frame.intersection(image.bounds)
        guard !frame.isNull, frame.width >= 2, frame.height >= 2 else {
            return Surroundings(colors: colors, spaces: [block.frame])
        }
        guard colors.isFlat else {
            return Surroundings(colors: colors, spaces: block.direction == .vertical ? [frame, lyingDown(block, frame)] : [frame])
        }
        let search = Search(
            image: image, background: colors.background, others: others, glyphSize: block.glyphSize, isFigure: block.isFigure
        )
        let cover = search.cover(of: frame)
        if block.direction == .vertical {
            return Surroundings(colors: colors, spaces: [cover] + search.bands(of: frame), isCentered: true)
        }

        // From the cover on: the frame may end within a stroke, which would be in the way.
        let row = search.widened(CGRect(x: cover.minX, y: frame.minY, width: cover.width, height: frame.height))
        let left = frame.minX - row.minX, right = row.maxX - frame.maxX
        let reach = min(left, right)
        // Without room on either side there is no middle to stand in.
        let isAmid = reach > block.glyphSize * 0.3 && abs(left - right) <= block.glyphSize * 0.5
        let isCentered = block.isCentered || block.lineCount == 1 && isAmid
        let wide = isCentered
            ? frame.insetBy(dx: -reach, dy: 0)
            : CGRect(x: frame.minX, y: frame.minY, width: row.maxX - frame.minX, height: frame.height)
        var spaces = [cover, wide, search.heightened(wide, both: isCentered), search.heightened(row, both: isCentered)]
        // In a chat bubble the room is above as much as below.
        if !isCentered { spaces.append(search.heightened(row, both: true)) }
        return Surroundings(colors: colors, spaces: spaces, isCentered: isCentered)
    }

    /// Over a photograph nothing says where it is safe to write, so vertical text gets the width a
    /// horizontal language needs and no more.
    private func lyingDown(_ block: TextBlock, _ frame: CGRect) -> CGRect {
        let width = min(image.bounds.width, max(frame.width, min(frame.height * 0.8, block.glyphSize * 5)))
        let left = min(max(0, frame.midX - width / 2), image.bounds.width - width)
        return CGRect(x: left, y: frame.minY, width: width, height: frame.height)
    }
}

/// Walks from the edges of a text outwards, for as long as there is nothing but background.
private struct Search {
    let image: PixelView
    let background: RGB
    let others: [TextBlock]
    let glyphSize: CGFloat
    let isFigure: Bool

    /// The frame with a little air around it. Recognised frames cut off the ends of strokes, so
    /// each side first moves past the ink that crosses it.
    func cover(of frame: CGRect) -> CGRect {
        let air = glyphSize * 0.14
        let left = pastInk { columns(from: frame.minX - $0, by: -1, across: frame, atMost: $1) }
        let right = pastInk { columns(from: frame.maxX + $0, by: 1, across: frame, atMost: $1) }
        let wide = CGRect(x: frame.minX - left, y: frame.minY, width: frame.width + left + right, height: frame.height)
        let up = pastInk { rows(from: frame.minY - $0, by: -1, across: wide, atMost: $1) }
        let down = pastInk { rows(from: frame.maxY + $0, by: 1, across: wide, atMost: $1) }
        return CGRect(x: wide.minX, y: frame.minY - up, width: wide.width, height: frame.height + up + down)

        /// Ink that goes on for longer than a stroke belongs to something else, which has to stay.
        func pastInk(_ free: (_ start: CGFloat, _ limit: CGFloat) -> CGFloat) -> CGFloat {
            for ink in stride(from: 0, through: (glyphSize * 0.25).rounded(.up), by: 1) {
                let empty = free(ink, max(2, air))
                if empty > 0 { return ink + empty }
            }
            return 0
        }
    }

    func widened(_ frame: CGRect) -> CGRect {
        let left = padded(columns(from: frame.minX, by: -1, across: frame, atMost: reach(leftOf: frame)))
        let right = padded(columns(from: frame.maxX, by: 1, across: frame, atMost: reach(rightOf: frame)))
        return CGRect(x: frame.minX - left, y: frame.minY, width: frame.width + left + right, height: frame.height)
    }

    /// Room for one more line below, and above as well when the text stands in the middle.
    func heightened(_ frame: CGRect, both: Bool) -> CGRect {
        let most = glyphSize * 1.7
        let down = padded(rows(from: frame.maxY, by: 1, across: frame, atMost: min(most, reach(below: frame))))
        let up = both ? padded(rows(from: frame.minY, by: -1, across: frame, atMost: min(most, reach(above: frame)))) : 0
        return both
            ? frame.insetBy(dx: 0, dy: -min(up, down))
            : CGRect(x: frame.minX, y: frame.minY, width: frame.width, height: frame.height + down)
    }

    /// Bubbles are round: a lower band in their middle is wider than one as high as the columns.
    func bands(of frame: CGRect) -> [CGRect] {
        [1, 0.8, 0.62, 0.45].map { share in
            widened(frame.insetBy(dx: 0, dy: frame.height * (1 - share) / 2))
        }
    }

    private func padded(_ distance: CGFloat) -> CGFloat { max(0, distance - glyphSize * 0.3) }

    // MARK: Limits

    /// Neighbours in a row share the gap between them, so that they cannot meet. A figure next to
    /// a text needs little of it.
    private func share(of gap: CGFloat, between frame: CGRect, and other: TextBlock) -> CGFloat {
        let half = max(0, gap / 2)
        if isFigure == other.isFigure { return half }
        return isFigure ? min(half, frame.width * 0.6) : max(half, gap - other.frame.width * 0.6)
    }

    private func reach(leftOf frame: CGRect) -> CGFloat {
        others.filter { overlaps($0.frame, frame, \.minY, \.maxY) && $0.frame.midX < frame.midX }
            .map { share(of: frame.minX - $0.frame.maxX, between: frame, and: $0) }.min() ?? max(0, frame.minX - margin(of: frame))
    }

    private func reach(rightOf frame: CGRect) -> CGFloat {
        others.filter { overlaps($0.frame, frame, \.minY, \.maxY) && $0.frame.midX >= frame.midX }
            .map { share(of: $0.frame.minX - frame.maxX, between: frame, and: $0) }.min() ?? max(0, CGFloat(image.width) - margin(of: frame) - frame.maxX)
    }

    /// The text keeps the distance from the sides of the picture that it has already.
    private func margin(of frame: CGRect) -> CGFloat {
        max(0, min(frame.minX, CGFloat(image.width) - frame.maxX, glyphSize))
    }

    private func reach(above frame: CGRect) -> CGFloat {
        others.map(\.frame).filter { overlaps($0, frame, \.minX, \.maxX) && $0.midY < frame.midY }
            .map { max(0, (frame.minY - $0.maxY) / 2) }.min() ?? .infinity
    }

    private func reach(below frame: CGRect) -> CGFloat {
        others.map(\.frame).filter { overlaps($0, frame, \.minX, \.maxX) && $0.midY >= frame.midY }
            .map { max(0, ($0.minY - frame.maxY) / 2) }.min() ?? .infinity
    }

    private func overlaps(
        _ a: CGRect, _ b: CGRect, _ start: KeyPath<CGRect, CGFloat>, _ end: KeyPath<CGRect, CGFloat>
    ) -> Bool {
        min(a[keyPath: end], b[keyPath: end]) > max(a[keyPath: start], b[keyPath: start])
    }

    // MARK: Walking

    /// How many pixels there are from an edge, towards one side, to the first thing in the way.
    private func columns(from edge: CGFloat, by step: Int, across frame: CGRect, atMost limit: CGFloat) -> CGFloat {
        walk(from: edge, by: step, end: image.width, atMost: limit) { x in
            isEmpty(from: frame.minY, to: frame.maxY, end: image.height) { image[x, $0] }
        }
    }

    private func rows(from edge: CGFloat, by step: Int, across frame: CGRect, atMost limit: CGFloat) -> CGFloat {
        walk(from: edge, by: step, end: image.height, atMost: limit) { y in
            isEmpty(from: frame.minX, to: frame.maxX, end: image.width) { image[$0, y] }
        }
    }

    private func walk(from edge: CGFloat, by step: Int, end: Int, atMost limit: CGFloat, isFree: (Int) -> Bool) -> CGFloat {
        var position = step > 0 ? Int(edge.rounded(.up)) : Int(edge.rounded(.down)) - 1
        var distance: CGFloat = 0
        while distance + 1 <= limit, position >= 0, position < end, isFree(position) {
            distance += 1
            position += step
        }
        return distance
    }

    /// One stray pixel is noise; two are the beginning of an outline. A pale bubble on a pale page
    /// has no outline: there a small difference counts when a good part of the line shows it.
    private func isEmpty(from start: CGFloat, to stop: CGFloat, end: Int, pixel: (Int) -> RGB) -> Bool {
        let first = max(0, Int(start)), last = min(end - 1, Int(stop))
        guard first <= last else { return false }
        var strays = 0, shaded = 0, seen = 0
        for position in stride(from: first, through: last, by: max(1, (last - first) / 96)) {
            let difference = pixel(position).distance(to: background)
            if difference > 40 { strays += 1 }
            if strays > 1 { return false }
            if difference > 12 { shaded += 1 }
            seen += 1
        }
        return shaded * 4 <= seen
    }
}
