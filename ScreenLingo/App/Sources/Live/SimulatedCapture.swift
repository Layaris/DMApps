#if targetEnvironment(simulator)
import CoreGraphics
import CoreMedia
import CoreVideo
import Foundation
import ImageIO

/// Plays the part of the screen in the simulator, which cannot capture: the picture named by
/// `SIMULATED_SCREEN` arrives as a frame, and everything after that is the real thing.
final class ScreenCapture {
    let mailbox = FrameMailbox()
    var onEvent: (CaptureEvent) -> Void = { _ in }
    var onAudio: (@Sendable (CMSampleBuffer) -> Void)?

    private static let picture = ProcessInfo.processInfo.environment["SIMULATED_SCREEN"]

    static var isSupported: Bool { picture != nil }

    func request(audio: Bool) {
        guard let path = Self.picture, let buffer = Self.buffer(from: URL(filePath: path)) else {
            onEvent(.failed("The picture of the simulated screen cannot be read."))
            return
        }
        let bounds = CGRect(origin: .zero, size: buffer.pixelSize)
        mailbox.put { ScreenFrame(buffer: buffer, orientation: .up, content: bounds, number: $0) }
        onEvent(.started)
    }

    func stop() async { mailbox.clear() }

    private static func buffer(from file: URL) -> CVPixelBuffer? {
        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
              let pool = makePixelBufferPool(width: image.width, height: image.height) else { return nil }
        var buffer: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
        guard let buffer, CVPixelBufferLockBaseAddress(buffer, []) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        CGContext(
            data: CVPixelBufferGetBaseAddress(buffer), width: image.width, height: image.height, bitsPerComponent: 8,
            bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        )?.draw(image, in: CGRect(origin: .zero, size: buffer.pixelSize))
        return buffer
    }
}
#endif
