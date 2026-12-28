import CoreVideo
import ImageIO
import Synchronization

/// One picture of the screen, as the system delivered it.
nonisolated struct ScreenFrame: @unchecked Sendable {
    // Capture buffers are not written to again while someone holds them.
    let buffer: CVPixelBuffer
    let orientation: CGImagePropertyOrientation
    /// The part of the buffer the screen fills, in pixels from the top left.
    let content: CGRect
    let number: Int
}

/// Holds the latest frame. Older ones are dropped: only what is on screen now matters.
nonisolated final class FrameMailbox: Sendable {
    private let state = Mutex<(frame: ScreenFrame?, count: Int)>((nil, 0))

    var latest: ScreenFrame? { state.withLock { $0.frame } }

    func put(_ make: (Int) -> ScreenFrame) {
        state.withLock {
            $0.count += 1
            $0.frame = make($0.count)
        }
    }

    func clear() { state.withLock { $0.frame = nil } }
}

/// What can happen to a capture.
enum CaptureEvent {
    case started
    /// The user closed the system dialog.
    case declined
    /// The user ended the capture from the system.
    case ended
    case failed(String)
}
