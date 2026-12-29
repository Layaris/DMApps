import CoreGraphics
import Foundation
import ScreenLingoCore
import ScreenLingoKit
import Observation
import UIKit

/// Translation of the screen as it happens, from the tap on Start to the last frame.
@Observable
final class LiveSession {
    enum Phase: Equatable {
        case idle
        /// The system dialog is on screen, or the capture is starting.
        case starting
        case running
        case paused
    }

    private(set) var phase = Phase.idle
    private(set) var lines: [WindowContent.Line] = []
    private(set) var detected: Language?
    private(set) var failure: TranslationFailure?
    /// Something that went wrong outside of the translation, ready to be shown.
    private(set) var problem: String?
    /// Where another device finds the translations, in network mode.
    private(set) var address: URL?
    private(set) var preview: CGImage?

    @ObservationIgnored private let window: FloatingWindow
    @ObservationIgnored private let center: TranslationCenter
    @ObservationIgnored private let capture = ScreenCapture()
    @ObservationIgnored private var preferences: Preferences
    @ObservationIgnored private var reader: ScreenReader?
    @ObservationIgnored private var starting: Task<Void, Never>?
    @ObservationIgnored private var reading: Task<Void, Never>?
    @ObservationIgnored private var clipboard: Task<Void, Never>?
    @ObservationIgnored private var server: LocalServer?
    /// The state of the clipboard this session has dealt with, and the lines it held.
    @ObservationIgnored private var seenCopy = -1
    @ObservationIgnored private var copied: [String] = []

    init(window: FloatingWindow, center: TranslationCenter, preferences: Preferences) {
        self.window = window
        self.center = center
        self.preferences = preferences
        capture.onEvent = { [weak self] in self?.handle($0) }
    }

    var isActive: Bool { phase != .idle }

    // MARK: Controls

    func start() {
        guard phase == .idle else { return }
        problem = nil
        failure = nil
        lines = []
        detected = nil
        guard FloatingWindow.isSupported else {
            problem = String(localized: "This device cannot show a window above other apps.")
            return
        }
        window.onClose = { [weak self] in self?.stop() }
        window.onPause = { [weak self] in self?.setPaused($0) }
        window.onFailure = { [weak self] in self?.problem = $0 }
        phase = .starting
        starting = Task { await prepare() }
    }

    private func prepare() async {
        do {
            try await window.prepare()
        } catch {
            // Stopped meanwhile: another start may already be on its way.
            guard !Task.isCancelled else { return }
            phase = .idle
            problem = error.localizedDescription
            return
        }
        if preferences.live.scope == .clipboard {
            begin()
            watchClipboard()
        } else if ScreenCapture.isSupported {
            capture.request(audio: false)
        } else {
            phase = .idle
            problem = String(localized: "Screen capture is not available on this device.")
        }
    }

    func stop() {
        guard phase != .idle else { return }
        phase = .idle
        starting?.cancel()
        reading?.cancel()
        clipboard?.cancel()
        reader = nil
        window.close()
        address = nil
        preview = nil
        let server = server
        self.server = nil
        UIApplication.shared.isIdleTimerDisabled = false
        Task {
            await window.painter.setPreview(nil)
            await capture.stop()
            await server?.stop()
            await center.cache.save()
        }
    }

    func setPaused(_ paused: Bool) {
        guard phase == .running || phase == .paused else { return }
        phase = paused ? .paused : .running
        window.setPaused(paused)
        Task { await reader?.setPaused(paused) }
    }

    func apply(_ preferences: Preferences) {
        let scope = self.preferences.live.scope
        self.preferences = preferences
        guard isActive else { return }
        // These modes are fed in different ways: changing between them needs a new start.
        let needsRestart = scope != preferences.live.scope
            && [scope, preferences.live.scope].contains { $0 == .clipboard || $0 == .network }
        if needsRestart {
            stop()
            return
        }
        Task {
            await window.painter.setStyle(WindowStyle(preferences.live))
            await reader?.apply(preferences)
        }
    }

    func dismissProblem() { problem = nil }

    // MARK: Events

    private func handle(_ event: CaptureEvent) {
        switch event {
        case .started: if phase == .starting { begin() }
        case .declined: if phase == .starting { stop() }
        case .ended: stop()
        case .failed(let message):
            stop()
            problem = message
        }
    }

    private func begin() {
        phase = .running
        let reader = ScreenReader(
            mailbox: capture.mailbox, painter: window.painter, translator: center.translator, preferences: preferences
        ) { [weak self] update in
            Task { @MainActor in self?.receive(update) }
        }
        self.reader = reader
        reading = Task { await reader.run() }
        Task { [weak self, window, preferences] in
            await window.painter.setStyle(WindowStyle(preferences.live))
            await window.painter.setPreview { [weak self] image in
                Task { @MainActor in self?.showPreview(image) }
            }
            if preferences.live.scope == .network { await self?.startServer() } else { await window.open() }
        }
    }

    private func showPreview(_ image: CGImage) {
        guard isActive, UIApplication.shared.applicationState == .active else { return }
        preview = image
    }

    private func receive(_ update: ScreenReader.Update) {
        guard isActive else { return }
        switch update {
        case .lines(let lines):
            self.lines = lines
            if preferences.live.scope == .clipboard, preferences.live.replacesCopied { replaceCopied(with: lines) }
            if let server {
                let feed = lines.map { LocalFeed.Line(id: $0.id, source: $0.source, translation: $0.translation) }
                Task { await server.show(feed) }
            }
        case .detected(let language): detected = language
        case .failure(let failure): self.failure = failure
        }
    }

    // MARK: Modes

    private func startServer() async {
        let server = LocalServer()
        self.server = server
        do {
            address = try await server.start()
            // The phone is only the camera here; it must not go to sleep.
            UIApplication.shared.isIdleTimerDisabled = true
        } catch {
            stop()
            problem = String(localized: "Connect the iPhone to a Wi-Fi network first.")
        }
    }

    private func watchClipboard() {
        seenCopy = -1
        clipboard = Task { [weak self] in
            while !Task.isCancelled {
                await self?.lookAtClipboard()
                try? await Task.sleep(for: .milliseconds(700))
            }
        }
    }

    private func lookAtClipboard() async {
        let board = UIPasteboard.general
        guard phase == .running, board.changeCount != seenCopy else { return }
        // Asking what kind of content there is does not show the paste alert.
        guard board.hasStrings else {
            seenCopy = board.changeCount
            return
        }
        guard let text = board.string, !text.isEmpty else { return }
        seenCopy = board.changeCount
        copied = text.split { $0.isNewline }.map(String.init)
        await reader?.show(text)
    }

    /// Once every line has its final translation, unless something else was copied meanwhile.
    private func replaceCopied(with lines: [WindowContent.Line]) {
        let board = UIPasteboard.general
        let texts = lines.filter { !$0.isDraft }.compactMap(\.translation)
        guard !texts.isEmpty, lines.map(\.source) == copied, texts.count == copied.count, board.changeCount == seenCopy
        else { return }
        copied = []
        board.string = texts.joined(separator: "\n")
        seenCopy = board.changeCount
    }
}

extension WindowStyle {
    init(_ live: Preferences.Live) {
        self.init(
            shape: live.shape, theme: live.theme, textScale: live.textScale, showsOriginal: live.showsOriginal
        )
    }
}
