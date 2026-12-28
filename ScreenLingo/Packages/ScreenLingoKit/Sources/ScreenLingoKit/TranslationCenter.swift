import Foundation
import ScreenLingoCore

/// Builds the engines the preferences ask for. The app and every extension have one.
public actor TranslationCenter {
    public nonisolated let translator: Translator
    public nonisolated let meter: UsageMeter
    public nonisolated let cache: TranslationCache
    private let secrets = SecretStore()
    private var preferences: Preferences

    private static let ledgerKey = "usage"
    private static let preferencesKey = "preferences"

    public init(preferences: Preferences = TranslationCenter.storedPreferences()) {
        self.preferences = preferences
        cache = TranslationCache(file: SharedContainer.folder.appending(path: "translations.cache"))
        translator = Translator(cache: cache)
        meter = UsageMeter(ledger: Self.storedLedger(), limit: preferences.monthlyLimit) { ledger in
            SharedContainer.defaults.set(try? JSONEncoder().encode(ledger), forKey: Self.ledgerKey)
        }
    }

    /// Applies preferences. Call it once before the first translation and after every change.
    public func apply(_ preferences: Preferences) async {
        self.preferences = preferences
        await meter.setLimit(preferences.monthlyLimit)
        let main = engine(preferences.engine)
        let draft = preferences.engine == .onDevice ? nil : AppleTranslator(usesIntelligence: false)
        await translator.setEngines(.init(draft: draft, final: main, showsDraft: preferences.showsDraft))
    }

    public func start() async { await apply(preferences) }

    /// The language model for everything that is not plain translation.
    public func textModel() throws -> any TextModel {
        if preferences.engine.isLanguageModel, let model = model(preferences.engine) { return model }
        // The chosen engine only translates: use a key that is there, or Apple's model.
        for engine in [EngineChoice.claude, .openAI, .gemini] where !secrets.key(for: engine).isEmpty {
            if let model = model(engine) { return model }
        }
        guard AppleTextModel.isAvailable else { throw TranslationFailure.missingKey }
        return AppleTextModel()
    }

    public func assistant() throws -> Assistant {
        Assistant(model: try textModel(), target: preferences.target)
    }

    /// Checks a key with a request of a few tokens.
    public func test(_ engine: EngineChoice) async throws {
        _ = try await self.engine(engine).translate(TranslationRequest(
            segments: [Segment(id: 0, text: "Good morning")], source: .english,
            target: preferences.target.base == "en" ? .italian : preferences.target
        ))
    }

    private func engine(_ choice: EngineChoice) -> any TranslationEngine {
        switch choice {
        case .onDevice: AppleTranslator(usesIntelligence: false)
        case .appleIntelligence: AppleTranslator(usesIntelligence: true)
        case .deepL: DeepLTranslator(key: secrets.key(for: .deepL), meter: meter)
        case .google: GoogleTranslator(key: secrets.key(for: .google), meter: meter)
        case .claude, .openAI, .gemini, .custom:
            model(choice).map(ModelTranslator.init) ?? AppleTranslator(usesIntelligence: false)
        }
    }

    private func model(_ choice: EngineChoice) -> (any TextModel)? {
        let key = secrets.key(for: choice)
        switch choice {
        case .claude:
            return AnthropicModel(key: key, model: preferences.claudeModel, meter: meter)
        case .openAI:
            return ChatCompletionsModel(service: .openAI, key: key, model: preferences.openAIModel, meter: meter)
        case .gemini:
            return ChatCompletionsModel(service: .gemini, key: key, model: preferences.geminiModel, meter: meter)
        case .custom:
            guard let url = URL(string: preferences.customServer), url.scheme != nil else { return nil }
            if preferences.customFormat == .anthropic {
                return AnthropicModel(baseURL: url, key: key, model: preferences.customModel, meter: meter)
            }
            return ChatCompletionsModel(
                service: .init(baseURL: url, needsKey: false), key: key, model: preferences.customModel, meter: meter
            )
        default: return nil
        }
    }

    // MARK: Storage

    public static func storedPreferences() -> Preferences {
        let device = Locale.preferredLanguages.first.map { Language($0) } ?? .english
        var defaults = Preferences(
            target: device, homeCurrency: Locale.current.currency?.identifier ?? "EUR"
        )
        defaults.voice.source = device.base == "en" ? .japanese : .english
        defaults.voice.partner = defaults.voice.source
        guard let data = SharedContainer.defaults.data(forKey: preferencesKey) else { return defaults }
        return Preferences.decode(data, defaults: defaults)
    }

    public static func store(_ preferences: Preferences) {
        SharedContainer.defaults.set(try? JSONEncoder().encode(preferences), forKey: preferencesKey)
    }

    public static func storedLedger() -> UsageLedger {
        let stored = SharedContainer.defaults.data(forKey: ledgerKey)
        return stored.flatMap { try? JSONDecoder().decode(UsageLedger.self, from: $0) } ?? UsageLedger()
    }
}

extension Preferences {
    /// A request with everything the preferences say about it.
    public func request(
        _ segments: [Segment], kind: TextKind, source: Language? = nil, isLive: Bool = false,
        recent: [TranslatedPair] = []
    ) -> TranslationRequest {
        TranslationRequest(
            segments: segments, source: source ?? self.source, target: target, kind: kind, tone: tone,
            glossary: glossary?.glossary ?? Glossary(), story: glossary?.story ?? "",
            wishes: instructions, recent: recent, isLive: isLive
        )
    }
}
