#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

public enum TextDirection: String, Sendable, Codable {
    case horizontal, vertical
}

/// One line as the recogniser reports it. Frames are in image pixels with the origin at the top left.
public struct RecognizedLine: Sendable, Equatable {
    public var text: String
    public var frame: CGRect
    public var confidence: Double
    public var direction: TextDirection
    /// The recogniser's own opinion on whether the sentence continues on the next line.
    public var continues: Bool?

    public init(
        text: String, frame: CGRect, confidence: Double = 1,
        direction: TextDirection = .horizontal, continues: Bool? = nil
    ) {
        self.text = text
        self.frame = frame
        self.confidence = confidence
        self.direction = direction
        self.continues = continues
    }

    /// The direction of a line, from its shape where the recogniser did not notice: a column of
    /// characters is far taller than it is wide.
    public static func direction(of text: String, in frame: CGRect, reported: TextDirection) -> TextDirection {
        guard reported == .horizontal, frame.height > frame.width * 1.6 else { return reported }
        let profile = ScriptProfile(text)
        let characters = profile.han + profile.kana
        return characters >= 2 && characters * 2 > profile.letters ? .vertical : .horizontal
    }

    /// The size of a character: the height of a horizontal line, the width of a vertical one.
    var glyphSize: CGFloat { direction == .horizontal ? frame.height : frame.width }
}

extension String {
    /// A price, a time or an amount: under each other they are a column, not a sentence.
    var isFigure: Bool {
        let digits = count { $0.isNumber }, letters = count { $0.isLetter }
        return digits > 0 && letters <= max(2, digits / 2)
    }
}

/// Lines that belong together and are translated as one piece.
public struct TextBlock: Sendable, Equatable, Identifiable {
    public var id: Int
    public var text: String
    public var frame: CGRect
    public var glyphSize: CGFloat
    public var lineFrames: [CGRect]
    public var direction: TextDirection
    public var confidence: Double

    public init(
        id: Int = 0, text: String, frame: CGRect, glyphSize: CGFloat, lineFrames: [CGRect] = [],
        direction: TextDirection = .horizontal, confidence: Double = 1
    ) {
        self.id = id
        self.text = text
        self.frame = frame
        self.glyphSize = glyphSize
        self.lineFrames = lineFrames.isEmpty ? [frame] : lineFrames
        self.direction = direction
        self.confidence = confidence
    }

    public var lineCount: Int { lineFrames.count }

    /// Little more than a number, which hardly grows when it is translated.
    var isFigure: Bool { text.isFigure }

    /// Lines sit around a common middle, as in a speech bubble.
    var isCentered: Bool {
        guard lineFrames.count > 1, direction == .horizontal else { return false }
        let tolerance = glyphSize * 0.6
        func spread(_ edge: (CGRect) -> CGFloat) -> CGFloat {
            let values = lineFrames.map(edge)
            return (values.max() ?? 0) - (values.min() ?? 0)
        }
        return spread(\.midX) < tolerance && spread(\.minX) > tolerance
    }
}

/// How the text on an image is arranged, which decides what is grouped and in which order it is read.
public enum LayoutStyle: String, Sendable, Codable, CaseIterable {
    /// App screens: separate labels, buttons, chat bubbles.
    case interface
    /// Pages, articles, photographed documents.
    case document
    /// Comics read from the top right, with vertical text.
    case manga
    /// Comics read from the top in one long strip.
    case webtoon
}

/// Joins recognised lines into blocks and puts the blocks in reading order.
public struct BlockAssembler: Sendable {
    public var style: LayoutStyle

    public init(style: LayoutStyle = .interface) {
        self.style = style
    }

    public func blocks(from lines: [RecognizedLine]) -> [TextBlock] {
        let usable = lines.filter { line in
            !line.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && line.frame.width > 0 && line.frame.height > 0
        }
        let groups = group(usable.filter { $0.direction == .horizontal }, follows: horizontallyFollows)
            + group(usable.filter { $0.direction == .vertical }, follows: verticallyFollows)
        let blocks = groups.map(makeBlock)
        return ordered(blocks).enumerated().map { index, block in
            var block = block
            block.id = index
            return block
        }
    }

    // MARK: Grouping

    private func group(
        _ lines: [RecognizedLine], follows: (RecognizedLine, RecognizedLine) -> Bool
    ) -> [[RecognizedLine]] {
        guard let direction = lines.first?.direction else { return [] }
        // Lines come before the ones that can follow them, so each only needs to look back.
        let sorted = lines.sorted { a, b in
            direction == .horizontal
                ? (a.frame.minY, a.frame.minX) < (b.frame.minY, b.frame.minX)
                : (-a.frame.maxX, a.frame.minY) < (-b.frame.maxX, b.frame.minY)
        }
        var groups: [[RecognizedLine]] = []
        for line in sorted {
            let candidates = groups.indices.filter { index in
                groups[index].last.map { follows($0, line) } ?? false
            }
            // With several candidates the nearest one wins: columns side by side stay apart.
            let nearest = candidates.min { a, b in
                distance(groups[a].last!, line) < distance(groups[b].last!, line)
            }
            if let nearest {
                groups[nearest].append(line)
            } else {
                groups.append([line])
            }
        }
        return groups
    }

    private func distance(_ a: RecognizedLine, _ b: RecognizedLine) -> CGFloat {
        abs(a.frame.midX - b.frame.midX) + abs(a.frame.midY - b.frame.midY)
    }

    private func horizontallyFollows(_ previous: RecognizedLine, _ next: RecognizedLine) -> Bool {
        let size = min(previous.glyphSize, next.glyphSize)
        let largest = max(previous.glyphSize, next.glyphSize)
        // A different type size is a different element: a title over its body, a price by a name.
        guard largest <= size * 1.35, !TypeSizes.differ(previous, next) else { return false }

        let gap = next.frame.minY - previous.frame.maxY
        guard gap > -size * 0.45, gap < size * maximumGap else { return false }

        let overlap = min(previous.frame.maxX, next.frame.maxX) - max(previous.frame.minX, next.frame.minX)
        guard overlap > 0.3 * min(previous.frame.width, next.frame.width) else { return false }

        let isLeading = abs(previous.frame.minX - next.frame.minX) < size * 1.2
        let isTrailing = abs(previous.frame.maxX - next.frame.maxX) < size * 1.2
        let isCentred = abs(previous.frame.midX - next.frame.midX) < size * 1.2
        guard isLeading || isTrailing || isCentred || style != .interface else { return false }

        if style == .interface { return interfaceWraps(previous, next, gap: gap, size: size) }
        return true
    }

    /// In an app, stacked labels look like a paragraph. A line that ends well short of the one
    /// below did not wrap, and neither did one that starts a list item.
    private func interfaceWraps(
        _ previous: RecognizedLine, _ next: RecognizedLine, gap: CGFloat, size: CGFloat
    ) -> Bool {
        if startsListItem(next.text) || previous.text.isFigure && next.text.isFigure { return false }
        if previous.continues == true { return true }
        let isShort = previous.frame.width < next.frame.width * 0.72
        let endsSentence = previous.text.last.map { Self.sentenceEnds.contains($0) } ?? false
        if isShort && !endsSentence { return false }
        if previous.text.count <= 3 || next.text.isEmpty { return false }
        // Tightly set lines are a paragraph; loose ones are separate rows.
        return gap < size * 0.75 || previous.text.count > 24
    }

    private func verticallyFollows(_ previous: RecognizedLine, _ next: RecognizedLine) -> Bool {
        let size = min(previous.glyphSize, next.glyphSize)
        guard max(previous.glyphSize, next.glyphSize) <= size * 1.6 else { return false }
        let gap = previous.frame.minX - next.frame.maxX
        guard gap > -size * 0.5, gap < size * 1.1 else { return false }
        let overlap = min(previous.frame.maxY, next.frame.maxY) - max(previous.frame.minY, next.frame.minY)
        return overlap > 0.35 * min(previous.frame.height, next.frame.height)
    }

    private var maximumGap: CGFloat {
        switch style {
        case .interface: 0.95
        case .document: 1.0
        case .manga, .webtoon: 0.9
        }
    }

    private static let sentenceEnds: Set<Character> = [".", "!", "?", "。", "！", "？", "…", ":", "："]
    private static let bullets: Set<Character> = ["•", "·", "-", "–", "—", "*", "・", "◦", "▪", "■", "●"]

    private func startsListItem(_ text: String) -> Bool {
        guard let first = text.first else { return false }
        if Self.bullets.contains(first) { return true }
        let digits = text.prefix { $0.isNumber }
        guard !digits.isEmpty, digits.count <= 2 else { return false }
        let mark = text.dropFirst(digits.count).first
        return mark == "." || mark == ")" || mark == "、"
    }

    // MARK: Building

    private func makeBlock(_ lines: [RecognizedLine]) -> TextBlock {
        let frame = lines.dropFirst().reduce(lines[0].frame) { $0.union($1.frame) }
        let sizes = lines.map(\.glyphSize).sorted()
        return TextBlock(
            text: LineJoiner.join(lines.map(\.text)),
            frame: frame,
            glyphSize: sizes[sizes.count / 2],
            lineFrames: lines.map(\.frame),
            direction: lines[0].direction,
            confidence: lines.map(\.confidence).reduce(0, +) / Double(lines.count)
        )
    }

    // MARK: Reading order

    private func ordered(_ blocks: [TextBlock]) -> [TextBlock] {
        guard blocks.count > 1 else { return blocks }
        let rows = splitIntoRows(blocks)
        if rows.count > 1 { return rows.flatMap(ordered) }
        let columns = splitIntoColumns(blocks)
        if columns.count > 1 {
            return (style == .manga ? columns.reversed() : columns).flatMap(ordered)
        }
        return blocks.sorted { a, b in
            if style == .manga { return (a.frame.minY - a.frame.maxX) < (b.frame.minY - b.frame.maxX) }
            return (a.frame.minY, a.frame.minX) < (b.frame.minY, b.frame.minX)
        }
    }

    private func splitIntoRows(_ blocks: [TextBlock]) -> [[TextBlock]] {
        split(blocks, start: \.minY, end: \.maxY)
    }

    private func splitIntoColumns(_ blocks: [TextBlock]) -> [[TextBlock]] {
        split(blocks, start: \.minX, end: \.maxX)
    }

    /// Cuts wherever an empty band crosses all the blocks.
    private func split(
        _ blocks: [TextBlock], start: KeyPath<CGRect, CGFloat>, end: KeyPath<CGRect, CGFloat>
    ) -> [[TextBlock]] {
        let sorted = blocks.sorted { $0.frame[keyPath: start] < $1.frame[keyPath: start] }
        var parts: [[TextBlock]] = []
        var reach = -CGFloat.infinity
        for block in sorted {
            // Neighbouring boxes often overlap by a hair; forgive a quarter of a character.
            if block.frame[keyPath: start] >= reach - block.glyphSize * 0.25 {
                parts.append([block])
            } else {
                parts[parts.count - 1].append(block)
            }
            reach = max(reach, block.frame[keyPath: end])
        }
        return parts
    }
}

/// Puts wrapped lines back together the way their language writes them.
public enum LineJoiner {
    public static func join(_ lines: [String]) -> String {
        var result = ""
        for raw in lines {
            let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let last = result.last, let first = line.first else {
                result += line
                continue
            }
            if last == "-", first.isLowercase, result.dropLast().last?.isLetter == true {
                result.removeLast()
                result += line
            } else if isUnspaced(last) && (isUnspaced(first) || first.isPunctuation)
                        || isUnspaced(first) && last.isPunctuation && !last.isASCII {
                result += line
            } else {
                result += " " + line
            }
        }
        return result
    }

    private static func isUnspaced(_ character: Character) -> Bool {
        guard let value = character.unicodeScalars.first?.value else { return false }
        return (0x3000...0x30FF).contains(value) || (0x3400...0x9FFF).contains(value)
            || (0xF900...0xFAFF).contains(value) || (0xFF00...0xFFEF).contains(value)
            || (0x0E00...0x0E7F).contains(value)
    }
}
