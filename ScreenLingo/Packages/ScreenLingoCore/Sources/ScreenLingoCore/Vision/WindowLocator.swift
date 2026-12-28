#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

/// The highlighter stroke down the left edge of the floating window. Besides being ScreenLingo's
/// signature it carries a rhythm of gaps that no interface element has, which is how ScreenLingo
/// recognises its own window in a capture of the screen: iOS does not tell where the user put it.
public enum WindowMark {
    /// Alternating painted and empty lengths, from top to bottom.
    public static let rhythm: [CGFloat] = [2, 0.6, 5, 0.6, 1]
    public static let color = RGB(255, 214, 10)

    /// Position of the stroke inside the window, as shares of the window's own size.
    public static let topInset: CGFloat = 0.14
    public static let bottomInset: CGFloat = 0.14
    public static let leftInsetToHeight: CGFloat = 0.045
    public static let widthToHeight: CGFloat = 0.022

    /// The painted pieces for a window of the given size.
    public static func strokes(in size: CGSize) -> [CGRect] {
        let length = size.height * (1 - topInset - bottomInset)
        let unit = length / rhythm.reduce(0, +)
        var y = size.height * topInset
        var pieces: [CGRect] = []
        for (index, part) in rhythm.enumerated() {
            if index.isMultiple(of: 2) {
                pieces.append(CGRect(
                    x: size.height * leftInsetToHeight, y: y,
                    width: max(2, size.height * widthToHeight), height: part * unit
                ))
            }
            y += part * unit
        }
        return pieces
    }
}

/// Finds ScreenLingo's floating window in a captured frame by its highlighter stroke.
public struct WindowLocator: Sendable {
    /// Width divided by height of the window being looked for.
    public var aspectRatio: CGFloat

    public init(aspectRatio: CGFloat) {
        self.aspectRatio = aspectRatio
    }

    public func locate(in image: PixelView) -> CGRect? {
        let stepX = max(1, image.width / 640)
        let stepY = max(1, image.height / 900)
        var best: (top: Int, bottom: Int, left: Int)?
        for x in stride(from: 0, to: image.width, by: stepX) {
            guard let found = match(in: runs(at: x, step: stepY, image)) else { continue }
            if let current = best, current.bottom - current.top >= found.bottom - found.top { continue }
            best = (found.top, found.bottom, x)
        }
        guard let best else { return nil }
        let share = 1 - WindowMark.topInset - WindowMark.bottomInset
        let height = CGFloat(best.bottom - best.top) / share
        let frame = CGRect(
            x: CGFloat(best.left) - height * WindowMark.leftInsetToHeight,
            y: CGFloat(best.top) - height * WindowMark.topInset,
            width: height * aspectRatio, height: height
        )
        return frame.intersection(image.bounds)
    }

    private struct Run { var start: Int; var end: Int; var length: Int { end - start } }

    private func runs(at x: Int, step: Int, _ image: PixelView) -> [Run] {
        var runs: [Run] = []
        var start: Int?
        for y in stride(from: 0, to: image.height, by: step) {
            if Self.isMark(image[x, y]) {
                if start == nil { start = y }
            } else if let began = start {
                runs.append(Run(start: began, end: y))
                start = nil
            }
        }
        if let began = start { runs.append(Run(start: began, end: image.height)) }
        return runs.filter { $0.length >= step * 2 }
    }

    private func match(in runs: [Run]) -> (top: Int, bottom: Int)? {
        guard runs.count >= 3 else { return nil }
        for index in 0...(runs.count - 3) {
            let a = runs[index], b = runs[index + 1], c = runs[index + 2]
            let lengths = [a.length, b.start - a.end, b.length, c.start - b.end, c.length].map { CGFloat($0) }
            let unit = lengths.reduce(0, +) / WindowMark.rhythm.reduce(0, +)
            guard unit >= 2 else { continue }
            let fits = zip(lengths, WindowMark.rhythm).allSatisfy { length, part in
                abs(length - part * unit) <= max(3, unit * 0.45)
            }
            if fits { return (a.start, c.end) }
        }
        return nil
    }

    /// Yellow after the colour matching and scaling a capture goes through.
    static func isMark(_ color: RGB) -> Bool {
        color.red > 205 && color.green > 165 && color.green < 245 && color.blue < 110
            && Int(color.red) - Int(color.blue) > 130 && color.red >= color.green
    }
}

/// Keeps ScreenLingo from translating what its own window says.
public struct EchoFilter: Sendable {
    private var translations: [String] = []
    private var originals: [String] = []

    public init() {}

    /// Records what the window currently shows.
    public mutating func remember(translations: [String], originals: [String]) {
        self.translations = translations.map(TextSimilarity.fingerprint).filter { $0.count >= Self.shortest }
        self.originals = originals.map(TextSimilarity.fingerprint).filter { $0.count >= Self.shortest }
    }

    /// Drops the lines inside the window. When the window was not found, because it is hidden at the
    /// side or something covers its mark, drops the lines that repeat its text.
    public func external(_ lines: [RecognizedLine], window: CGRect?) -> [RecognizedLine] {
        if let window {
            return lines.filter { line in
                let covered = line.frame.intersection(window)
                return covered.isNull || covered.width * covered.height <= 0.5 * line.frame.width * line.frame.height
            }
        }
        let texts = lines.map { TextSimilarity.fingerprint($0.text) }
        // An original is still on the screen it came from, and there it is larger than in the window.
        var largest: [String: CGFloat] = [:]
        for (line, text) in zip(lines, texts) { largest[text] = max(largest[text] ?? 0, line.glyphSize) }
        return zip(lines, texts).filter { line, text in
            guard text.count >= Self.shortest else { return true }
            if originals.contains(where: { $0.contains(text) }) { return line.glyphSize >= 0.85 * largest[text, default: 0] }
            return !translations.contains { $0.contains(text) }
        }.map(\.0)
    }

    /// Shorter texts repeat by chance.
    private static let shortest = 4
}
