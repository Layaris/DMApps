#if targetEnvironment(simulator)
import CoreGraphics
import CoreMedia
import CoreVideo
import Foundation
import ImageIO

/// Plays the part of the screen in the simulator, which cannot capture: the picture named by
/// `SIMULATED_SCREEN` arrives as a frame, again each time the file is replaced, and everything after
/// that is the real thing.
final class ScreenCapture {
    let mailbox = FrameMailbox()
    var onEvent: (CaptureEvent) -> Void = { _ in }
    var onAudio: (@Sendable (CMSampleBuffer) -> Void)?

    private var following: Task<Void, Never>?
    private static let picture = ProcessInfo.processInfo.environment["SIMULATED_SCREEN"]

    static var isSupported: Bool { picture != nil }

    func request(audio: Bool) {
        guard let picture = Self.picture.map({ URL(filePath: $0) }), show(picture) else {
            onEvent(.failed("The picture of the simulated screen cannot be read."))
            return
        }
        onEvent(.started)
        following = Task { [weak self] in
            var shown = Self.date(of: picture)
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(150))
                let date = Self.date(of: picture)
                if date != shown, self?.show(picture) == true { shown = date }
            }
        }
    }

    func stop() async {
        following?.cancel()
        mailbox.clear()
    }

    private func show(_ picture: URL) -> Bool {
        guard let buffer = Self.buffer(from: picture) else { return false }
        let bounds = CGRect(origin: .zero, size: buffer.pixelSize)
        mailbox.put { ScreenFrame(buffer: buffer, orientation: .up, content: bounds, number: $0) }
        return true
    }

    private static func date(of file: URL) -> Date? {
        try? FileManager.default.attributesOfItem(atPath: file.path(percentEncoded: false))[.modificationDate] as? Date
    }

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
