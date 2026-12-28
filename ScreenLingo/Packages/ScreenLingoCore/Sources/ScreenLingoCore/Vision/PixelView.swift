#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

public struct RGB: Hashable, Sendable, Codable {
    public var red: UInt8, green: UInt8, blue: UInt8

    public init(_ red: UInt8, _ green: UInt8, _ blue: UInt8) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    public var luma: Double {
        0.2126 * Double(red) + 0.7152 * Double(green) + 0.0722 * Double(blue)
    }

    /// WCAG relative luminance.
    public var relativeLuminance: Double {
        func linear(_ value: UInt8) -> Double {
            let c = Double(value) / 255
            return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }

    public func contrast(with other: RGB) -> Double {
        let a = relativeLuminance, b = other.relativeLuminance
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    func distance(to other: RGB) -> Double {
        let r = Double(red) - Double(other.red)
        let g = Double(green) - Double(other.green)
        let b = Double(blue) - Double(other.blue)
        return (r * r + g * g + b * b).squareRoot()
    }

    public static let white = RGB(255, 255, 255)
    public static let black = RGB(0, 0, 0)
}

/// A borrowed look at a BGRA image, valid only while its buffer is.
public struct PixelView {
    public let width: Int
    public let height: Int
    private let bytesPerRow: Int
    private let bytes: UnsafeRawBufferPointer

    /// Returns `nil` when the buffer is too small for the stated size.
    public init?(bytes: UnsafeRawBufferPointer, width: Int, height: Int, bytesPerRow: Int) {
        guard width > 0, height > 0, bytesPerRow >= width * 4,
              bytes.count >= bytesPerRow * (height - 1) + width * 4 else { return nil }
        self.bytes = bytes
        self.width = width
        self.height = height
        self.bytesPerRow = bytesPerRow
    }

    @inline(__always)
    public subscript(x: Int, y: Int) -> RGB {
        let offset = y * bytesPerRow + x * 4
        return RGB(bytes[offset + 2], bytes[offset + 1], bytes[offset])
    }

    public var bounds: CGRect { CGRect(x: 0, y: 0, width: width, height: height) }

    /// The same pixels, limited to a part of the image. `nil` when the part lies outside.
    public func cropped(to region: CGRect) -> PixelView? {
        let part = region.integral.intersection(bounds)
        guard !part.isNull, part.width >= 1, part.height >= 1 else { return nil }
        let start = Int(part.minY) * bytesPerRow + Int(part.minX) * 4
        return PixelView(
            bytes: UnsafeRawBufferPointer(rebasing: bytes[start...]),
            width: Int(part.width), height: Int(part.height), bytesPerRow: bytesPerRow
        )
    }
}
