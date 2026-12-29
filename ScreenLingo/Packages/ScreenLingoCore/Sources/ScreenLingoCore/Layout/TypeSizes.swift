#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

/// The type sizes of a picture. The height of a recognised line depends on its letters and varies
/// from one line to the next, so that a list set in one size would come out in several.
public struct TypeSizes {
    /// Sizes this close to each other are taken for the same one.
    private static let tolerance: CGFloat = 1.15

    /// The size of the characters of each block, the same for blocks that look the same.
    public static func sizes(of blocks: [TextBlock]) -> [CGFloat] {
        let measured = blocks.map(size)
        var evened = measured
        var group: [Int] = []
        func settle() {
            guard !group.isEmpty else { return }
            let common = measured[group[group.count / 2]]
            for index in group { evened[index] = common }
            group = []
        }
        for index in measured.indices.sorted(by: { measured[$0] < measured[$1] }) {
            if let first = group.first, measured[index] > measured[first] * tolerance { settle() }
            group.append(index)
        }
        settle()
        return evened
    }

    private static func size(of block: TextBlock) -> CGFloat {
        let width = block.lineFrames.reduce(0) { $0 + $1.width }
        guard block.direction == .horizontal, let square = square(of: block.text, width: width) else { return block.glyphSize }
        // A line of kana alone is lower than one with Chinese characters of the same size.
        return min(block.glyphSize * 1.2, max(block.glyphSize * 0.6, square))
    }

    /// Whether two lines are set in sizes too far apart for one paragraph, as far as their
    /// characters can tell.
    static func differ(_ a: RecognizedLine, _ b: RecognizedLine) -> Bool {
        guard let a = square(of: a.text, width: a.frame.width), let b = square(of: b.text, width: b.frame.width) else { return false }
        return max(a, b) > min(a, b) * tolerance
    }

    /// Chinese characters and kana are as wide as they are high: many of them side by side tell
    /// their size better than the height of the line does.
    private static func square(of text: String, width: CGFloat) -> CGFloat? {
        let squares = text.count(where: isSquare), others = text.count - squares
        guard squares >= 3, squares >= others * 2 else { return nil }
        // Digits and Latin letters take about half a square, and so does a full stop at the end:
        // the frame stops at the ink.
        let stop = text.last.map { "、。，．".contains($0) } == true ? 0.5 : 0
        return width / (CGFloat(squares) + CGFloat(others) * 0.55 - stop)
    }

    private static func isSquare(_ character: Character) -> Bool {
        let profile = ScriptProfile(String(character))
        return profile.han + profile.kana > 0 || "ー々、。，．・「」『』（）！？〜～…".contains(character)
    }
}
