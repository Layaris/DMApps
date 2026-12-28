import Foundation
import ScreenLingoCore
import NaturalLanguage
import Translation

extension Language {
    public var locale: Locale.Language { Locale.Language(identifier: code) }

    public init(_ language: Locale.Language) {
        self.init(language.maximalIdentifier)
    }
}

extension LanguageDetector {
    /// Recognises languages with the system's statistical model.
    public static let system = LanguageDetector { text, hints in
        let recognizer = NLLanguageRecognizer()
        // A hint makes a language likelier, it does not exclude the others.
        if !hints.isEmpty {
            recognizer.languageHints = Dictionary(
                hints.map { (NLLanguage($0.code), 0.6) }, uniquingKeysWith: { a, _ in a }
            )
        }
        recognizer.processString(text)
        guard let (language, confidence) = recognizer.languageHypotheses(withMaximum: 1).first else { return nil }
        // Two or three words are weak evidence: without confidence, prefer what the reader expects.
        if confidence < 0.5, let hint = hints.first(where: { $0.script == Language(language.rawValue).script }) {
            return hint
        }
        return Language(language.rawValue)
    }
}

/// Apple's translation, on the device. Free and private; it needs the languages to be downloaded.
public actor AppleTranslator: TranslationEngine {
    private let usesIntelligence: Bool
    private let detector: LanguageDetector
    private var sessions: [String: TranslationSession] = [:]
    private var lastSource: Language?

    public nonisolated let identifier: String
    public nonisolated var isOnDevice: Bool { true }

    /// - Parameter usesIntelligence: takes the slower, better model of Apple Intelligence.
    public init(usesIntelligence: Bool, detector: LanguageDetector = .system) {
        self.usesIntelligence = usesIntelligence
        identifier = usesIntelligence ? "apple-intelligence" : "apple"
        self.detector = detector
    }

    public func translate(_ request: TranslationRequest) async throws -> TranslationResult {
        let request = request.withoutTags
        // A session handles one source language, a screen can hold several.
        let hints = [request.source, lastSource].compactMap(\.self)
        let groups = Dictionary(grouping: request.segments) { segment in
            request.source ?? detector.language(of: segment.text, hints: hints)
        }
        var texts: [Int: String] = [:]
        var failure: TranslationFailure?
        for (source, segments) in groups {
            guard let source else {
                failure = failure ?? .unsupportedPair
                continue
            }
            if source.matches(request.target) {
                for segment in segments { texts[segment.id] = segment.text }
                continue
            }
            do {
                texts.merge(try await translate(segments, from: source, request)) { $1 }
            } catch {
                failure = Self.failure(error)
            }
        }
        if texts.isEmpty, let failure { throw failure }
        let main = groups.max { $0.value.count < $1.value.count }?.key
        lastSource = main ?? lastSource
        return TranslationResult(texts: texts, detectedSource: main)
    }

    private func translate(
        _ segments: [Segment], from source: Language, _ request: TranslationRequest
    ) async throws -> [Int: String] {
        // The framework runs a session's work off the actor and queues it there, but does not mark
        // the class as safe to share.
        nonisolated(unsafe) let session = try await session(from: source, to: request.target)
        let requests = segments.map { segment in
            TranslationSession.Request(
                sourceText: request.glossary.apply(to: segment.text), clientIdentifier: String(segment.id)
            )
        }
        var texts: [Int: String] = [:]
        for response in try await session.translations(from: requests) {
            if let id = response.clientIdentifier.flatMap(Int.init) { texts[id] = response.targetText }
        }
        return texts
    }

    private func session(from source: Language, to target: Language) async throws -> TranslationSession {
        let name = "\(source.code)>\(target.code)"
        if let session = sessions[name] { return session }
        switch await Self.status(from: source, to: target, usesIntelligence: usesIntelligence) {
        case .installed: break
        case .supported: throw TranslationFailure.needsDownload
        default: throw TranslationFailure.unsupportedPair
        }
        let session = TranslationSession(
            installedSource: source.locale, target: target.locale,
            preferredStrategy: Self.strategy(usesIntelligence)
        )
        sessions[name] = session
        return session
    }

    public static func status(
        from source: Language, to target: Language, usesIntelligence: Bool = false
    ) async -> LanguageAvailability.Status {
        await LanguageAvailability(preferredStrategy: strategy(usesIntelligence))
            .status(from: source.locale, to: target.locale)
    }

    private static func strategy(_ usesIntelligence: Bool) -> TranslationSession.Strategy {
        usesIntelligence ? .highFidelity : .lowLatency
    }

    public static func supportedLanguages() async -> [Language] {
        var seen: Set<Language> = []
        return await LanguageAvailability().supportedLanguages.map { Language($0) }.filter { seen.insert($0).inserted }
    }

    private static func failure(_ error: any Error) -> TranslationFailure {
        switch error {
        case TranslationError.notInstalled: .needsDownload
        case TranslationError.unsupportedSourceLanguage, TranslationError.unsupportedTargetLanguage,
             TranslationError.unsupportedLanguagePairing, TranslationError.unableToIdentifyLanguage: .unsupportedPair
        case TranslationError.alreadyCancelled: .cancelled
        default: TranslationFailure(networkError: error)
        }
    }
}
