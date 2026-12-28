#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation
@testable import ScreenLingoCore

/// A BGRA image drawn in memory.
struct Canvas {
    let width: Int
    let height: Int
    private var bytes: [UInt8]

    init(_ width: Int, _ height: Int, _ color: RGB = .white) {
        self.width = width
        self.height = height
        bytes = [UInt8](repeating: 255, count: width * height * 4)
        fill(CGRect(x: 0, y: 0, width: width, height: height), color)
    }

    mutating func fill(_ rect: CGRect, _ color: RGB) {
        let rect = rect.intersection(CGRect(x: 0, y: 0, width: width, height: height))
        guard !rect.isNull else { return }
        for y in Int(rect.minY)..<Int(rect.maxY) {
            for x in Int(rect.minX)..<Int(rect.maxX) {
                let offset = (y * width + x) * 4
                bytes[offset] = color.blue
                bytes[offset + 1] = color.green
                bytes[offset + 2] = color.red
            }
        }
    }

    func read<T>(_ body: (PixelView) -> T) -> T {
        bytes.withUnsafeBytes { raw in
            body(PixelView(bytes: raw, width: width, height: height, bytesPerRow: width * 4)!)
        }
    }
}

func line(
    _ text: String, _ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat,
    vertical: Bool = false
) -> RecognizedLine {
    RecognizedLine(
        text: text, frame: CGRect(x: x, y: y, width: width, height: height),
        direction: vertical ? .vertical : .horizontal
    )
}
