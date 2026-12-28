import Foundation
import ScreenLingoCore
import ScreenLingoKit
import Observation
import UserNotifications

/// What the whole app shares: the preferences, the engines and the floating window.
@Observable
final class AppModel {
    var preferences: Preferences {
        didSet {
            guard preferences != oldValue else { return }
            preferencesDidChange(from: oldValue)
        }
    }

    var tab = Tab.screen
    /// Something another app or an extension handed over, waiting for its tab to take it.
    var incoming: Incoming?
    /// The screen of another app translated with one press, over whatever is open here.
    var screenshot: ImageDocument?

    @ObservationIgnored let center: TranslationCenter
    @ObservationIgnored let window: FloatingWindow
    let live: LiveSession
    let voice: VoiceSession
    let images: ImageLibrary
    let transcripts: TranscriptLibrary
    let books: BookLibrary
    @ObservationIgnored private let responder = NotificationResponder()

    enum Tab: String, Hashable, CaseIterable {
        case screen, images, voice, reading, text
    }

    enum Incoming: Equatable {
        case images([Data])
        case document(ImageDocument)
        case camera
        case text(String)
        case page(URL)
        case media(URL)
        case book(URL)
    }

    /// Set once the interface exists. A shortcut can run the app without one.
    private(set) static var shared: AppModel?

    static func make() -> AppModel {
        if let shared { return shared }
        let model = AppModel()
        shared = model
        return model
    }

    private init() {
        let preferences = TranslationCenter.storedPreferences()
        let center = TranslationCenter(preferences: preferences)
        let window = FloatingWindow(style: WindowStyle(preferences.live))
        let transcripts = TranscriptLibrary()
        self.preferences = preferences
        self.center = center
        self.window = window
        self.transcripts = transcripts
        live = LiveSession(window: window, center: center, preferences: preferences)
        voice = VoiceSession(window: window, center: center, library: transcripts, preferences: preferences)
        images = ImageLibrary()
        books = BookLibrary()
        Speaker.shared.rate = Float(preferences.voice.speechRate)
        Task { await center.start() }
        responder.onOpen = { [weak self] text in
            self?.tab = .text
            self?.incoming = .text(text)
        }
        UNUserNotificationCenter.current().delegate = responder
    }

    /// Rebuilds the engines after a key was added or removed.
    func keysDidChange() {
        Task { await center.apply(preferences) }
    }

    /// The live screen and the captions share one floating window and one screen capture.
    func startLive() {
        voice.stop()
        live.start()
    }

    func startVoice(_ mode: VoiceSession.Mode) {
        live.stop()
        voice.start(mode)
    }

    func translateScreenshot(_ data: Data) {
        screenshot = ImageDocument([data], from: .screenshot, preferences: preferences, center: center, library: images)
    }

    private func preferencesDidChange(from old: Preferences) {
        TranslationCenter.store(preferences)
        let preferences = preferences
        Speaker.shared.rate = Float(preferences.voice.speechRate)
        Task {
            if preferences.enginePart != old.enginePart { await center.apply(preferences) }
            live.apply(preferences)
            voice.apply(preferences)
        }
    }

    /// Opens a file or an address in the tab that knows what to do with it.
    func open(_ url: URL) {
        if url.scheme == "screenlingo" {
            openLink(url)
            return
        }
        switch url.pathExtension.lowercased() {
        case "epub", "cbz", "txt", "md", "pdf":
            tab = .reading
            incoming = .book(url)
        case "png", "jpg", "jpeg", "heic", "webp", "gif", "tiff":
            tab = .images
            let isScoped = url.startAccessingSecurityScopedResource()
            defer { if isScoped { url.stopAccessingSecurityScopedResource() } }
            incoming = (try? Data(contentsOf: url)).map { .images([$0]) }
        case "mp3", "m4a", "wav", "aac", "caf", "aiff", "mp4", "mov", "m4v", "srt", "vtt":
            tab = .voice
            incoming = .media(url)
        default:
            guard url.scheme?.hasPrefix("http") == true else { return }
            tab = .reading
            incoming = .page(url)
        }
    }

    /// Addresses used by the widgets, the controls and the share extension.
    private func openLink(_ url: URL) {
        switch url.host() {
        case "screen": tab = .screen
        case "images": tab = .images
        case "voice": tab = .voice
        case "reading": tab = .reading
        case "text": tab = .text
        case "shared": takeShared()
        default: break
        }
    }

    /// Takes what an extension or a shortcut left in the common folder.
    func takeShared() {
        guard let item = SharedInbox.take() else { return }
        switch item {
        case .text(let text):
            tab = .text
            incoming = .text(text)
        case .page(let url):
            tab = .reading
            incoming = .page(url)
        case .images(let images):
            tab = .images
            incoming = .images(images)
        case .file(let url): open(url)
        case .action(.startScreen):
            tab = .screen
            startLive()
        case .action(.startCaptions):
            tab = .voice
            startVoice(.captions)
        case .action(.takePhoto):
            tab = .images
            incoming = .camera
        }
    }
}

private extension Preferences {
    /// The part the engines are built from.
    var enginePart: Preferences {
        var part = self
        part.live = .init()
        part.voice = .init()
        part.images = .init()
        part.reader = .init()
        part.hasSeenWelcome = false
        return part
    }
}
