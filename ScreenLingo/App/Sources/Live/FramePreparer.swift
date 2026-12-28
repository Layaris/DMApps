import CoreGraphics
import CoreImage
import CoreVideo
import ScreenLingoCore
import ScreenLingoKit
import ImageIO

/// Turns a captured frame the right way up, cuts off the empty borders and converts it to BGRA: iOS
/// chooses the pixel format of a capture, usually a video one.
nonisolated final class FramePreparer {
    private let context = CIContext(options: [.workingColorSpace: NSNull(), .cacheIntermediates: false])
    private var pool: (width: Int, height: Int, pool: CVPixelBufferPool)?

    func upright(_ frame: ScreenFrame) -> CVPixelBuffer? {
        let height = CVPixelBufferGetHeight(frame.buffer)
        let isWhole = frame.content.width >= CGFloat(CVPixelBufferGetWidth(frame.buffer)) * 0.98
            && frame.content.height >= CGFloat(height) * 0.98
        let isReadable = CVPixelBufferGetPixelFormatType(frame.buffer) == kCVPixelFormatType_32BGRA
        if frame.orientation == .up, isWhole, isReadable { return frame.buffer }

        // Core Image measures from the bottom.
        let crop = CGRect(
            x: frame.content.minX, y: CGFloat(height) - frame.content.maxY,
            width: frame.content.width, height: frame.content.height
        )
        var image = CIImage(cvPixelBuffer: frame.buffer).cropped(to: crop).oriented(frame.orientation)
        image = image.transformed(by: CGAffineTransform(translationX: -image.extent.minX, y: -image.extent.minY))
        guard let output = buffer(width: Int(image.extent.width), height: Int(image.extent.height)) else {
            return nil
        }
        context.render(image, to: output)
        return output
    }

    func image(of buffer: CVPixelBuffer, region: CGRect) -> CGImage? {
        let height = CGFloat(CVPixelBufferGetHeight(buffer))
        let rect = CGRect(x: region.minX, y: height - region.maxY, width: region.width, height: region.height)
        return context.createCGImage(CIImage(cvPixelBuffer: buffer), from: rect)
    }

    private func buffer(width: Int, height: Int) -> CVPixelBuffer? {
        if pool?.width != width || pool?.height != height {
            pool = makePixelBufferPool(width: width, height: height).map { (width, height, $0) }
        }
        guard let pool else { return nil }
        var buffer: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool.pool, &buffer)
        return buffer
    }
}

nonisolated func makePixelBufferPool(width: Int, height: Int) -> CVPixelBufferPool? {
    let attributes: [CFString: Any] = [
        kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA,
        kCVPixelBufferWidthKey: width, kCVPixelBufferHeightKey: height,
        kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary,
        kCVPixelBufferCGBitmapContextCompatibilityKey: true,
    ]
    var pool: CVPixelBufferPool?
    CVPixelBufferPoolCreate(nil, nil, attributes as CFDictionary, &pool)
    return pool
}

extension CVPixelBuffer {
    nonisolated var pixelSize: CGSize { CGSize(width: CVPixelBufferGetWidth(self), height: CVPixelBufferGetHeight(self)) }

    nonisolated func withPixels<T>(_ body: (PixelView) -> T) -> T? {
        guard CVPixelBufferGetPixelFormatType(self) == kCVPixelFormatType_32BGRA,
              CVPixelBufferLockBaseAddress(self, .readOnly) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(self, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(self) else { return nil }
        let row = CVPixelBufferGetBytesPerRow(self), height = CVPixelBufferGetHeight(self)
        return PixelView(
            bytes: UnsafeRawBufferPointer(start: base, count: row * height),
            width: CVPixelBufferGetWidth(self), height: height, bytesPerRow: row
        ).map(body)
    }
}
