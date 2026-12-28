import CoreMedia
import CoreVideo
import ScreenLingoKit
import ImageIO
@preconcurrency import ScreenCaptureKit
import Synchronization
import UIKit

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

/// Captures the screen of the iPhone after the user agrees in the system's own dialog.
final class ScreenCapture: NSObject {
    enum Event {
        case started
        /// The user closed the system dialog.
        case declined
        /// The user ended the capture from the system.
        case ended
        case failed(String)
    }

    let mailbox = FrameMailbox()
    var onEvent: (Event) -> Void = { _ in }
    /// Receives what the phone is playing, when audio is wanted.
    var onAudio: (@Sendable (CMSampleBuffer) -> Void)?

    private var wantsAudio = false
    private var filter: SCContentFilter?
    private var stream: SCStream?
    private var receiver: StreamReceiver?
    private var restarts: [Date] = []

    static var isSupported: Bool { SCContentSharingPicker.shared.isAvailable }

    /// Shows the system dialog. The capture starts when the user confirms.
    func request(audio: Bool) {
        wantsAudio = audio
        let picker = SCContentSharingPicker.shared
        var configuration = picker.defaultConfiguration
        configuration.showsMicrophoneControl = false
        configuration.showsCameraControl = false
        picker.configuration = configuration
        picker.remove(self)
        picker.add(self)
        picker.isActive = true
        picker.present()
    }

    func stop() async {
        SCContentSharingPicker.shared.remove(self)
        SCContentSharingPicker.shared.isActive = false
        let running = stream
        filter = nil
        stream = nil
        receiver = nil
        mailbox.clear()
        try? await running?.stopCapture()
    }

    private func start(_ filter: SCContentFilter) async {
        self.filter = filter
        let old = stream
        stream = nil
        try? await old?.stopCapture()

        let receiver = StreamReceiver(mailbox: mailbox, onAudio: onAudio) { [weak self] error in
            Task { @MainActor in self?.streamDidStop(error) }
        }
        let stream = SCStream(filter: filter, configuration: configuration(), delegate: receiver)
        do {
            try stream.addStreamOutput(receiver, type: .screen, sampleHandlerQueue: receiver.queue)
            if wantsAudio { try stream.addStreamOutput(receiver, type: .audio, sampleHandlerQueue: receiver.queue) }
            try await stream.startCapture()
            self.stream = stream
            self.receiver = receiver
            onEvent(.started)
        } catch {
            onEvent(.failed(error.localizedDescription))
        }
    }

    private func configuration() -> SCStreamConfiguration {
        let configuration = SCStreamConfiguration()
        // Sharp enough for small print; more pixels cost time without helping the reading.
        let screen = UIScreen.main.nativeBounds.size
        let scale = min(1, 1290 / screen.width)
        configuration.width = Int(screen.width * scale)
        configuration.height = Int(screen.height * scale)
        configuration.pixelFormat = kCVPixelFormatType_32BGRA
        configuration.queueDepth = 5
        configuration.capturesAudio = wantsAudio
        // The voice that reads translations must not come back as something to translate.
        configuration.excludesCurrentProcessAudio = true
        return configuration
    }

    private func streamDidStop(_ error: any Error) {
        stream = nil
        let code = (error as? SCStreamError)?.code
        guard code != .userStopped, code != .userDeclined, let filter else {
            self.filter = nil
            onEvent(.ended)
            return
        }
        // The system drops streams on calls, lock and memory pressure: take the capture up again
        // where it was, unless it keeps failing.
        restarts = restarts.filter { $0.timeIntervalSinceNow > -60 } + [.now]
        guard restarts.count <= 5 else {
            onEvent(.failed(error.localizedDescription))
            return
        }
        Task {
            try? await Task.sleep(for: .seconds(Double(restarts.count) * 0.6))
            guard self.filter === filter else { return }
            await start(filter)
        }
    }
}

extension ScreenCapture: SCContentSharingPickerObserver {
    nonisolated func contentSharingPicker(
        _ picker: SCContentSharingPicker, didUpdateWith filter: SCContentFilter, for stream: SCStream?
    ) {
        Task { @MainActor in await start(filter) }
    }

    nonisolated func contentSharingPicker(_ picker: SCContentSharingPicker, didCancelFor stream: SCStream?) {
        Task { @MainActor in onEvent(.declined) }
    }

    nonisolated func contentSharingPickerStartDidFailWithError(_ error: any Error) {
        let message = error.localizedDescription
        Task { @MainActor in onEvent(.failed(message)) }
    }
}

/// Receives the stream on its own queue and passes frames on without copying them.
private nonisolated final class StreamReceiver: NSObject, SCStreamOutput, SCStreamDelegate, Sendable {
    let queue = DispatchQueue(label: "app.screenlingo.capture", qos: .userInitiated)
    private let mailbox: FrameMailbox
    private let onAudio: (@Sendable (CMSampleBuffer) -> Void)?
    private let onStop: @Sendable (any Error) -> Void

    init(
        mailbox: FrameMailbox, onAudio: (@Sendable (CMSampleBuffer) -> Void)?,
        onStop: @escaping @Sendable (any Error) -> Void
    ) {
        self.mailbox = mailbox
        self.onAudio = onAudio
        self.onStop = onStop
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        switch type {
        case .screen: receive(sample)
        case .audio: onAudio?(sample)
        default: break
        }
    }

    func stream(_ stream: SCStream, didStopWithError error: any Error) { onStop(error) }

    private func receive(_ sample: CMSampleBuffer) {
        let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false)
            as? [[SCStreamFrameInfo: Any]]
        let info = attachments?.first ?? [:]
        // Idle frames repeat the last picture and carry no image.
        if let status = (info[.status] as? Int).flatMap(SCFrameStatus.init(rawValue:)), status != .complete { return }
        guard let buffer = sample.imageBuffer else { return }
        let bounds = CGRect(x: 0, y: 0, width: CVPixelBufferGetWidth(buffer), height: CVPixelBufferGetHeight(buffer))
        let orientation = (info[.videoOrientation] as? UInt32).flatMap(CGImagePropertyOrientation.init(rawValue:))
        mailbox.put { number in
            ScreenFrame(
                buffer: buffer, orientation: orientation ?? .up, content: Self.content(info, in: bounds), number: number
            )
        }
    }

    private static func content(_ info: [SCStreamFrameInfo: Any], in bounds: CGRect) -> CGRect {
        guard let value = info[.contentRect], let rect = CGRect(dictionaryRepresentation: value as! CFDictionary)
        else { return bounds }
        let scale = info[.scaleFactor] as? CGFloat ?? 1
        let pixels = CGRect(
            x: rect.minX * scale, y: rect.minY * scale, width: rect.width * scale, height: rect.height * scale
        ).integral.intersection(bounds)
        // A rectangle that leaves out most of the picture has been misread.
        return pixels.width * pixels.height > bounds.width * bounds.height * 0.15 ? pixels : bounds
    }
}
