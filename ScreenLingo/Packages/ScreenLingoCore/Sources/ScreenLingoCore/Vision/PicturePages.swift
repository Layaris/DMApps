#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

/// Chooses which parts of a picture to show in a small window, one after the other, so that its
/// texts can be read there.
public struct PicturePages {
    /// The size of the picture, in pixels.
    public var picture: CGSize
    /// The size of the window, in its own units.
    public var window: CGSize
    /// The smallest comfortable size of a character in the window.
    public var readableSize: CGFloat

    public init(picture: CGSize, window: CGSize, readableSize: CGFloat) {
        self.picture = picture
        self.window = window
        self.readableSize = readableSize
    }

    /// The parts of the picture, in its pixels, each to be scaled to fit the window.
    /// - Parameter glyphSize: the usual size of a character in the picture.
    public func pages(showing texts: [CGRect], glyphSize: CGFloat) -> [CGRect] {
        let bounds = CGRect(origin: .zero, size: picture)
        guard let first = texts.first, glyphSize > 0, window.width > 0, window.height > 0 else { return [bounds] }
        let air = glyphSize * 0.8
        let focus = texts.dropFirst().reduce(first) { $0.union($1) }.insetBy(dx: -air, dy: -air).intersection(bounds)
        guard !focus.isNull else { return [bounds] }

        // All of it when that can be read; larger when it cannot, but never wider than the window.
        let widest = window.width / focus.width
        let whole = min(widest, window.height / focus.height)
        let scale = min(widest, max(whole, readableSize / glyphSize))
        let size = CGSize(width: min(picture.width, window.width / scale), height: min(picture.height, window.height / scale))
        let left = min(max(0, focus.midX - size.width / 2), picture.width - size.width)

        return groups(of: texts, height: size.height - air * 2).map { group in
            let middle = group.height > size.height - air * 2 ? group.minY - air + size.height / 2 : group.midY
            let top = min(max(0, middle - size.height / 2), picture.height - size.height)
            return CGRect(x: left, y: top, width: size.width, height: size.height)
        }
    }

    /// Texts from top to bottom, as many together as fit. None is cut in two.
    private func groups(of texts: [CGRect], height: CGFloat) -> [CGRect] {
        var groups: [CGRect] = []
        for text in texts.sorted(by: { $0.minY < $1.minY }) {
            if let last = groups.last, last.union(text).height <= height {
                groups[groups.count - 1] = last.union(text)
            } else {
                groups.append(text)
            }
        }
        return groups
    }
}
