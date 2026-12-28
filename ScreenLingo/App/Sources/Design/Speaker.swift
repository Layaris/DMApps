import AVFoundation
import ScreenLingoCore
import Observation

/// Reads texts aloud with the voices of the device.
@Observable
final class Speaker: NSObject {
    static let shared = Speaker()

    /// What is being read, so its button can turn into a stop button.
    private(set) var current: String?
    /// The part being read right now.
    private(set) var spokenRange: NSRange?

    /// 1 is the regular speed.
    @ObservationIgnored var rate: Float = 1
    @ObservationIgnored private let synthesizer = AVSpeechSynthesizer()
    @ObservationIgnored private var completion: (() -> Void)?
    @ObservationIgnored private var waiting: [(text: String, language: Language, completion: () -> Void)] = []

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    func toggle(_ text: String, in language: Language) {
        if current == text { stop() } else { speak(text, in: language) }
    }

    /// Reads a text and calls back when it has been read to the end, not when it is stopped.
    func speak(_ text: String, in language: Language, completion: (() -> Void)? = nil) {
        let waiting = waiting
        stop()
        self.waiting = waiting
        let audio = AVAudioSession.sharedInstance()
        // While captions are listening the session is already set up for speaking and recording.
        if audio.category != .playAndRecord {
            try? audio.setCategory(.playback, mode: .spokenAudio, options: .duckOthers)
        }
        try? audio.setActive(true)
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = Self.voice(for: language)
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate * rate
        current = text
        self.completion = completion
        synthesizer.speak(utterance)
    }

    /// Reads a text after the ones before it. Used for conversations, where nothing may be skipped.
    func enqueue(_ text: String, in language: Language, completion: @escaping () -> Void) {
        guard current == nil else {
            waiting.append((text, language, completion))
            return
        }
        speak(text, in: language) { [weak self] in
            completion()
            guard let self, !waiting.isEmpty else { return }
            let next = waiting.removeFirst()
            enqueue(next.text, in: next.language, completion: next.completion)
        }
    }

    func stop() {
        waiting = []
        completion = nil
        current = nil
        spokenRange = nil
        if synthesizer.isSpeaking { synthesizer.stopSpeaking(at: .immediate) }
    }

    static func hasVoice(for language: Language) -> Bool { voice(for: language) != nil }

    /// The best voice installed for the language.
    private static func voice(for language: Language) -> AVSpeechSynthesisVoice? {
        AVSpeechSynthesisVoice.speechVoices()
            .filter { Language($0.language).matches(language) && !$0.voiceTraits.contains(.isNoveltyVoice) }
            .max { ($0.quality.rawValue, $0.identifier) < ($1.quality.rawValue, $1.identifier) }
    }
}

extension Speaker: AVSpeechSynthesizerDelegate {
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        let text = utterance.speechString
        Task { @MainActor in
            guard current == text else { return }
            let completion = completion
            current = nil
            spokenRange = nil
            self.completion = nil
            completion?()
        }
    }

    nonisolated func speechSynthesizer(
        _ synthesizer: AVSpeechSynthesizer, willSpeakRangeOfSpeechString range: NSRange, utterance: AVSpeechUtterance
    ) {
        Task { @MainActor in if current != nil { spokenRange = range } }
    }
}
