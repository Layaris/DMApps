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
        extent(of: text, width: width, size: size).height
    }

    /// The room the text takes when its lines may be as long as the width.
    func extent(of text: String, width: CGFloat, size: CGFloat) -> CGSize {
        let bounds = (text as NSString).boundingRect(
            with: CGSize(width: width, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: attributes(size: size, color: .black),
            context: nil
        )
        return CGSize(width: ceil(bounds.width), height: ceil(bounds.height))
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
    public func draw(_ blocks: [TranslatedBlock], scale: CGFloat = 1, origin: CGPoint = .zero) {
        let placed = blocks.compactMap { block -> (TranslatedBlock, String, Setting)? in
            guard let text = block.translation, !text.isEmpty, text != block.source else { return nil }
            return (block, text, setting(of: text, for: block, scale: scale, origin: origin))
        }
        // First every original goes, so that no translation is covered by its neighbour.
        for (block, _, setting) in placed {
            let colors = block.surroundings.colors
            // On a photograph the words need a ground of their own.
            let ground = colors.isFlat ? setting.cover : setting.cover.union(setting.frame).insetBy(dx: -setting.size * 0.14, dy: 0)
            UIColor(colors.background).withAlphaComponent(colors.isFlat ? 1 : 0.9).setFill()
            // Round corners would leave the corners of the original.
            UIBezierPath(roundedRect: ground, cornerRadius: colors.isFlat ? 0 : setting.size * 0.16).fill()
        }
        for (block, text, setting) in placed {
            (text as NSString).draw(
                with: setting.frame, options: [.usesLineFragmentOrigin, .usesFontLeading],
                attributes: setting.fitter.attributes(size: setting.size, color: UIColor(block.surroundings.colors.ink)),
                context: nil
            )
        }
    }

    private struct Setting {
        var fitter: TextFitter
        var size: CGFloat
        /// Where the words go.
        var frame: CGRect
        /// The original, which has to disappear.
        var cover: CGRect
    }

    /// Takes the closest place where the translation is as large as the original, or else the one
    /// where it is largest. Settling for a little less would show next to a row that did not have to.
    private func setting(of text: String, for block: TranslatedBlock, scale: CGFloat, origin: CGPoint) -> Setting {
        func placed(_ rect: CGRect) -> CGRect {
            CGRect(
                x: (rect.minX - origin.x) * scale, y: (rect.minY - origin.y) * scale,
                width: rect.width * scale, height: rect.height * scale
            )
        }
        let isCentered = block.isVertical || block.surroundings.isCentered
        let fitter = TextFitter(weight: .medium, alignment: isCentered ? .center : .natural, lineSpacing: 1)
        let original = placed(block.frame), typeSize = (block.typeSize ?? block.glyphSize) * scale
        let spaces = block.surroundings.spaces.map(placed)
        let full = max(8, typeSize * 1.05)
        var space = spaces.first ?? original, size: CGFloat = 0
        for candidate in spaces {
            let largest = fitter.size(for: text, in: candidate.size, from: max(6, typeSize * 0.35), to: full)
            guard largest > size + 0.5 else { continue }
            (space, size) = (candidate, largest)
            if size >= full * 0.98 { break }
        }

        let extent = fitter.extent(of: text, width: space.width, size: size)
        // As close to the original as the space allows.
        let top = max(space.minY, min(original.midY - extent.height / 2, space.maxY - extent.height))
        let left = isCentered ? space.minX : max(space.minX, min(original.minX, space.maxX - extent.width))
        return Setting(
            fitter: fitter, size: size,
            frame: CGRect(x: left, y: top, width: space.maxX - left, height: max(extent.height, 1)),
            cover: spaces.first ?? original
        )
    }

    /// The part of a picture a translation takes, with the original it covers.
    public func frame(of block: TranslatedBlock) -> CGRect {
        guard let text = block.translation else { return block.frame }
        let setting = setting(of: text, for: block, scale: 1, origin: .zero)
        return setting.cover.union(setting.frame)
    }

    /// The whole picture with its translations, for sharing.
    public func render(_ image: CGImage, with blocks: [TranslatedBlock]) -> UIImage {
        let size = CGSize(width: image.width, height: image.height)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            UIImage(cgImage: image).draw(in: CGRect(origin: .zero, size: size))
            draw(blocks)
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
