import AVFoundation
import AVKit
import ScreenLingoCore
import ScreenLingoKit
import UIKit
import os

private let demo = Logger(subsystem: "app.screenlingo.demo", category: "window")

/// The window that stays above other apps: a Picture in Picture whose video ScreenLingo draws itself.
/// iOS allows one at a time, so the live screen and the captions share this one.
final class FloatingWindow: NSObject {
    /// Has to stay in the view hierarchy for as long as the window may be shown.
    let anchor = AnchorView()
    let painter: WindowPainter

    private(set) var isShown = false
    /// The user closed the window, instead of going back to the app through it.
    var onClose: () -> Void = {}
    /// The user pressed pause or play in the window.
    var onPause: (Bool) -> Void = { _ in }
    /// iOS did not open the window. The text says why and what to try.
    var onFailure: (String) -> Void = { _ in }

    private var controller: AVPictureInPictureController?
    private var isPaused = false
    private var isRestoring = false

    init(style: WindowStyle) {
        painter = WindowPainter(output: FrameOutput(renderer: anchor.display.sampleBufferRenderer), style: style)
        super.init()
        NotificationCenter.default.addObserver(
            self, selector: #selector(repaint), name: UIApplication.willEnterForegroundNotification, object: nil
        )
    }

    static var isSupported: Bool {
        #if targetEnvironment(simulator)
        true // The window cannot open there, but its preview in the app shows the same frames.
        #else
        AVPictureInPictureController.isPictureInPictureSupported()
        #endif
    }

    /// Gets the window ready, so that it opens at once or by itself when the user leaves the app.
    func prepare() throws {
        // Mixing lets the video or song in the other app go on.
        let audio = AVAudioSession.sharedInstance()
        if audio.category != .playAndRecord {
            try audio.setCategory(.playback, mode: .moviePlayback, options: .mixWithOthers)
        }
        try audio.setActive(true)
        isPaused = false
        if controller == nil, AVPictureInPictureController.isPictureInPictureSupported() {
            let controller = AVPictureInPictureController(
                contentSource: .init(sampleBufferDisplayLayer: anchor.display, playbackDelegate: self)
            )
            controller.delegate = self
            self.controller = controller
        }
        controller?.canStartPictureInPictureAutomaticallyFromInline = true
        controller?.invalidatePlaybackState()
    }

    func open() async {
        demo.notice("open: supported \(AVPictureInPictureController.isPictureInPictureSupported()) possible \(self.controller?.isPictureInPicturePossible ?? false)")
        guard let controller, !isShown else { return }
        // The system needs a moment and a first frame before it lets the window open.
        for _ in 0..<30 where !controller.isPictureInPicturePossible {
            await painter.repaint()
            try? await Task.sleep(for: .milliseconds(100))
        }
        demo.notice("starting: possible \(controller.isPictureInPicturePossible)")
        controller.startPictureInPicture()
    }

    func close() {
        controller?.canStartPictureInPictureAutomaticallyFromInline = false
        if isShown {
            isRestoring = true
            controller?.stopPictureInPicture()
        }
    }

    func setPaused(_ paused: Bool) {
        isPaused = paused
        controller?.invalidatePlaybackState()
    }

    @objc private func repaint() {
        Task { await painter.repaint() }
    }

    final class AnchorView: UIView {
        override static var layerClass: AnyClass { AVSampleBufferDisplayLayer.self }
        var display: AVSampleBufferDisplayLayer { layer as! AVSampleBufferDisplayLayer }

        override init(frame: CGRect) {
            super.init(frame: frame)
            display.videoGravity = .resizeAspect
            isUserInteractionEnabled = false
            isAccessibilityElement = false
        }

        required init?(coder: NSCoder) { fatalError("Not used from a storyboard") }
    }
}

extension FloatingWindow: AVPictureInPictureSampleBufferPlaybackDelegate {
    func pictureInPictureController(_ controller: AVPictureInPictureController, setPlaying playing: Bool) {
        isPaused = !playing
        onPause(isPaused)
    }

    /// Without an end the window shows no progress bar, as a live broadcast does.
    func pictureInPictureControllerTimeRangeForPlayback(_ controller: AVPictureInPictureController) -> CMTimeRange {
        CMTimeRange(start: .negativeInfinity, duration: .positiveInfinity)
    }

    func pictureInPictureControllerIsPlaybackPaused(_ controller: AVPictureInPictureController) -> Bool { isPaused }

    func pictureInPictureController(
        _ controller: AVPictureInPictureController, didTransitionToRenderSize size: CMVideoDimensions
    ) {
        repaint()
    }

    /// The skip buttons turn the pages.
    func pictureInPictureController(
        _ controller: AVPictureInPictureController, skipByInterval interval: CMTime,
        completion: @escaping () -> Void
    ) {
        let offset = interval.seconds < 0 ? -1 : 1
        Task {
            await painter.turnPage(by: offset)
            completion()
        }
    }

    func pictureInPictureControllerShouldProhibitBackgroundAudioPlayback(
        _ controller: AVPictureInPictureController
    ) -> Bool { false }
}

extension FloatingWindow: AVPictureInPictureControllerDelegate {
    func pictureInPictureController(_ controller: AVPictureInPictureController, failedToStartPictureInPictureWithError error: any Error) {
        demo.notice("failed: \(error)")
    }

    func pictureInPictureControllerDidStartPictureInPicture(_ controller: AVPictureInPictureController) {
        isShown = true
        demo.notice("shown")
        isRestoring = false
    }

    func pictureInPictureController(
        _ controller: AVPictureInPictureController, failedToStartPictureInPictureWithError error: any Error
    ) {
        let reason = error.localizedDescription
        onFailure(String(localized: "iOS did not open the window. Close any other floating video and start again. (\(reason))"))
    }

    func pictureInPictureController(
        _ controller: AVPictureInPictureController,
        restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completion: @escaping (Bool) -> Void
    ) {
        isRestoring = true
        completion(true)
    }

    func pictureInPictureControllerDidStopPictureInPicture(_ controller: AVPictureInPictureController) {
        isShown = false
        if !isRestoring { onClose() }
        isRestoring = false
    }
}
