import ScreenLingoCore
import UIKit

/// Sets text as large as a space allows.
public struct TextFitter {
    public var weight: UIFont.Weight
    public var design: UIFontDescriptor.SystemDesign
    public var alignment: NSTextAlignment
    public var lineSpacing: CGFloat

    public init(
        weight: UIFont.Weight = .medium, design: UIFontDescriptor.SystemDesign = .default,
        alignment: NSTextAlignment = .natural, lineSpacing: CGFloat = 1.06
    ) {
        self.weight = weight
        self.design = design
        self.alignment = alignment
        self.lineSpacing = lineSpacing
    }

    public func attributes(size: CGFloat, color: UIColor) -> [NSAttributedString.Key: Any] {
        let base = UIFont.systemFont(ofSize: size, weight: weight)
        let descriptor = base.fontDescriptor.withDesign(design) ?? base.fontDescriptor
        let style = NSMutableParagraphStyle()
        style.alignment = alignment
        style.lineHeightMultiple = lineSpacing
        style.lineBreakMode = .byWordWrapping
        style.lineBreakStrategy = [.pushOut, .hangulWordPriority]
        return [.font: UIFont(descriptor: descriptor, size: size), .paragraphStyle: style, .foregroundColor: color]
    }

    public func height(of text: String, width: CGFloat, size: CGFloat) -> CGFloat {
        ceil((text as NSString).boundingRect(
            with: CGSize(width: width, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: attributes(size: size, color: .black),
            context: nil
        ).height)
    }

    /// The largest size between the limits at which the text fits; the smaller limit when none does.
    public func size(for text: String, in space: CGSize, from smallest: CGFloat, to largest: CGFloat) -> CGFloat {
        guard largest > smallest else { return smallest }
        let words: [Substring] = text.split { $0.isWhitespace }
        let longestWord = words.max { $0.count < $1.count }.map { String($0) }
        func fits(_ size: CGFloat) -> Bool {
            guard height(of: text, width: space.width, size: size) <= space.height else { return false }
            // A word broken in the middle reads worse than a smaller word. Scripts without spaces
            // break anywhere, and their "words" are whole sentences.
            guard let longestWord, longestWord.count < 24, !(ScriptProfile(longestWord).isUnspaced) else { return true }
            let width = (longestWord as NSString).size(withAttributes: attributes(size: size, color: .black)).width
            return width <= space.width
        }
        if fits(largest) { return largest }
        var low = smallest, high = largest
        while high - low > 0.75 {
            let middle = (low + high) / 2
            if fits(middle) { low = middle } else { high = middle }
        }
        return low
    }
}

private extension ScriptProfile {
    var isUnspaced: Bool { han + kana > 0 }
}

/// Paints translations over the original text of a picture.
public struct BlockArtist {
    public init() {}

    /// Draws into the current UIKit context.
    /// - Parameters:
    ///   - scale: from the pixels the blocks are measured in to the points of the context.
    ///   - origin: the point of the picture at the origin of the context, in the picture's pixels.
    public func draw(_ blocks: [TranslatedBlock], scale: CGFloat, origin: CGPoint = .zero, limits: CGRect) {
        for block in blocks {
            guard let text = block.translation, !text.isEmpty, text != block.source else { continue }
            let frame = space(for: block, text: text, limits: limits)
            let target = CGRect(
                x: (frame.minX - origin.x) * scale, y: (frame.minY - origin.y) * scale,
                width: frame.width * scale, height: frame.height * scale
            )
            draw(text, in: target, glyphSize: block.glyphSize * scale, block: block)
        }
    }

    private func draw(_ text: String, in target: CGRect, glyphSize: CGFloat, block: TranslatedBlock) {
        let isCentered = block.isVertical || (block.lineCount > 1 && block.isCentered)
        let fitter = TextFitter(weight: .medium, alignment: isCentered ? .center : .natural, lineSpacing: 1)
        let size = fitter.size(for: text, in: target.size, from: max(6, glyphSize * 0.45), to: max(8, glyphSize * 1.05))
        let height = min(fitter.height(of: text, width: target.width, size: size), target.height * 1.4)

        let paper = UIColor(block.colors.background)
        let cover = target.insetBy(dx: -glyphSize * 0.14, dy: -glyphSize * 0.1)
        let shape = UIBezierPath(roundedRect: cover, cornerRadius: glyphSize * 0.16)
        paper.withAlphaComponent(block.colors.isFlat ? 1 : 0.9).setFill()
        shape.fill()

        (text as NSString).draw(
            with: CGRect(
                x: target.minX, y: target.minY + max(0, (target.height - height) / 2),
                width: target.width, height: height
            ),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: fitter.attributes(size: size, color: UIColor(block.colors.ink)), context: nil
        )
    }

    /// The room for a translation. Vertical text stands in narrow columns where a horizontal
    /// language would get one syllable a line, so it is given more width.
    private func space(for block: TranslatedBlock, text: String, limits: CGRect) -> CGRect {
        var frame = block.frame
        if block.isVertical, frame.width < frame.height * 0.8 {
            let width = min(limits.width, max(frame.width, min(frame.height * 0.8, block.glyphSize * 5)))
            frame = CGRect(x: frame.midX - width / 2, y: frame.minY, width: width, height: frame.height)
        }
        if frame.minX < limits.minX { frame.origin.x = limits.minX }
        if frame.maxX > limits.maxX { frame.origin.x = max(limits.minX, limits.maxX - frame.width) }
        return frame.intersection(limits)
    }

    /// The whole picture with its translations, for sharing.
    public func render(_ image: CGImage, with blocks: [TranslatedBlock]) -> UIImage {
        let size = CGSize(width: image.width, height: image.height)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            UIImage(cgImage: image).draw(in: CGRect(origin: .zero, size: size))
            draw(blocks, scale: 1, limits: CGRect(origin: .zero, size: size))
        }
    }
}

extension UIColor {
    public convenience init(_ color: RGB) {
        self.init(
            red: CGFloat(color.red) / 255, green: CGFloat(color.green) / 255, blue: CGFloat(color.blue) / 255, alpha: 1
        )
    }
}
