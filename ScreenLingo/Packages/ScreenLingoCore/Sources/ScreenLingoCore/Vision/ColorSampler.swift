#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

/// The colours a piece of text is set in.
public struct TextColors: Hashable, Sendable, Codable {
    public var background: RGB
    public var ink: RGB
    /// Whether the background is even enough to be painted over with one flat colour.
    public var isFlat: Bool

    public init(background: RGB, ink: RGB, isFlat: Bool) {
        self.background = background
        self.ink = ink
        self.isFlat = isFlat
    }
}

/// Reads the colours around and inside a text, so that a translation can take its place.
public struct ColorSampler {
    private let image: PixelView

    public init(_ image: PixelView) {
        self.image = image
    }

    public func colors(of frame: CGRect) -> TextColors {
        let inner = frame.intersection(image.bounds)
        guard !inner.isNull, inner.width >= 2, inner.height >= 2 else {
            return TextColors(background: .white, ink: .black, isFlat: true)
        }
        let border = ring(around: inner)
        let background = median(border)
        let deviating = border.filter { $0.distance(to: background) > 36 }.count
        return TextColors(
            background: background,
            ink: ink(in: inner, on: background),
            isFlat: deviating * 6 <= border.count
        )
    }

    private func ring(around frame: CGRect) -> [RGB] {
        let margin = max(2, min(frame.width, frame.height) * 0.08)
        let outer = frame.insetBy(dx: -margin, dy: -margin).intersection(image.bounds)
        let left = Int(outer.minX), right = min(image.width - 1, Int(outer.maxX))
        let top = Int(outer.minY), bottom = min(image.height - 1, Int(outer.maxY))
        let stepX = max(1, (right - left) / 48), stepY = max(1, (bottom - top) / 24)
        var colors: [RGB] = []
        for x in stride(from: left, through: right, by: stepX) {
            colors.append(image[x, top])
            colors.append(image[x, bottom])
        }
        for y in stride(from: top, through: bottom, by: stepY) {
            colors.append(image[left, y])
            colors.append(image[right, y])
        }
        return colors
    }

    private func median(_ colors: [RGB]) -> RGB {
        func middle(_ values: [UInt8]) -> UInt8 { values.sorted()[values.count / 2] }
        return RGB(middle(colors.map(\.red)), middle(colors.map(\.green)), middle(colors.map(\.blue)))
    }

    /// The colour that stands out the most from the background. Strokes are thin and antialiased,
    /// so only the most distant tenth of the pixels is the real ink.
    private func ink(in frame: CGRect, on background: RGB) -> RGB {
        let stepX = max(1, Int(frame.width) / 90), stepY = max(1, Int(frame.height) / 24)
        var samples: [(color: RGB, distance: Double)] = []
        for y in stride(from: Int(frame.minY), to: Int(frame.maxY), by: stepY) {
            for x in stride(from: Int(frame.minX), to: Int(frame.maxX), by: stepX) {
                let color = image[x, y]
                let distance = color.distance(to: background)
                if distance > 60 { samples.append((color, distance)) }
            }
        }
        let fallback: RGB = background.relativeLuminance > 0.18 ? .black : .white
        guard samples.count >= 4 else { return fallback }
        samples.sort { $0.distance > $1.distance }
        let ink = median(samples.prefix(max(4, samples.count / 10)).map(\.color))
        return ink.contrast(with: background) >= 3 ? ink : fallback
    }
}
