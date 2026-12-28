import CoreGraphics
import Foundation
import ScreenLingoCore

/// A block of text on a picture, with its translation and the colours to draw it in.
public struct TranslatedBlock: Sendable, Hashable, Codable, Identifiable {
    public var id: Int
    public var source: String
    public var translation: String?
    /// In pixels, from the top left.
    public var frame: CGRect
    public var glyphSize: CGFloat
    public var lineCount: Int
    public var isVertical: Bool
    /// Lines sit around a common middle, as in a speech bubble.
    public var isCentered: Bool
    public var colors: TextColors

    public init(_ block: TextBlock, translation: String? = nil, colors: TextColors) {
        id = block.id
        source = block.text
        self.translation = translation
        frame = block.frame
        glyphSize = block.glyphSize
        lineCount = block.lineCount
        isVertical = block.direction == .vertical
        isCentered = block.isCentered
        self.colors = colors
    }
}

extension TextBlock {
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

/// Reads a picture and translates what is written on it.
public struct ImageTranslator: Sendable {
    public var recognizer: TextRecognizer
    public var style: LayoutStyle

    public init(recognizer: TextRecognizer = TextRecognizer(), style: LayoutStyle = .interface) {
        self.recognizer = recognizer
        self.style = style
    }

    public func read(_ image: CGImage) async throws -> [TranslatedBlock] {
        let lines = try await recognizer.lines(in: image)
        let blocks = BlockAssembler(style: style).blocks(from: lines)
        return Self.colored(blocks, in: image)
    }

    static func colored(_ blocks: [TextBlock], in image: CGImage) -> [TranslatedBlock] {
        image.withPixels { pixels in
            let sampler = ColorSampler(pixels)
            return blocks.map { TranslatedBlock($0, colors: sampler.colors(of: $0.frame)) }
        } ?? blocks.map { TranslatedBlock($0, colors: TextColors(background: .white, ink: .black, isFlat: true)) }
    }
}

extension CGImage {
    /// Gives access to the pixels as BGRA, whatever format the image is stored in.
    public func withPixels<T>(_ body: (PixelView) -> T) -> T? {
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ) else { return nil }
        context.draw(self, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let data = context.data else { return nil }
        let bytes = UnsafeRawBufferPointer(start: data, count: context.bytesPerRow * height)
        return PixelView(bytes: bytes, width: width, height: height, bytesPerRow: context.bytesPerRow).map(body)
    }
}
