import Foundation

/// DeepL. Keys that end in `:fx` belong to the free plan and its separate server.
public struct DeepLTranslator: TranslationEngine {
    private let key: String
    private let transport: any HTTPTransport
    private let meter: UsageMeter?

    public init(
        key: String, transport: any HTTPTransport = RetryingTransport(URLSessionTransport()),
        meter: UsageMeter? = nil
    ) {
        self.key = key
        self.transport = transport
        self.meter = meter
    }

    public var identifier: String { "deepl" }
    public var isOnDevice: Bool { false }

    public func translate(_ request: TranslationRequest) async throws -> TranslationResult {
        let request = request.withoutTags
        guard !key.isEmpty else { throw TranslationFailure.missingKey }
        try await meter?.checkBudget()
        let host = key.hasSuffix(":fx") ? "api-free.deepl.com" : "api.deepl.com"
        let texts = request.segments.map { request.glossary.apply(to: $0.text) }
        var body: [String: JSONValue] = [
            "text": .array(texts.map(JSONValue.string)),
            "target_lang": .string(Self.targetCode(request.target)),
            "model_type": request.isLive ? "latency_optimized" : "prefer_quality_optimized",
        ]
        if let source = request.source { body["source_lang"] = .string(source.base.uppercased()) }
        if !request.story.isEmpty { body["context"] = .string(request.story) }
        let response = try await transport.send(.json(
            URL(string: "https://\(host)/v2/translate")!,
            headers: ["Authorization": "DeepL-Auth-Key \(key)"], body: .object(body)
        ))
        guard response.isSuccess else { throw TranslationFailure(response: response) }
        guard let items = (try? JSONValue.parse(response.body))?["translations"]?.array,
              items.count == request.segments.count else { throw TranslationFailure.badResponse }
        let usage = Usage(characters: texts.reduce(0) { $0 + $1.count })
        await meter?.record(usage, price: Price(characters: key.hasSuffix(":fx") ? 0 : 25), model: identifier)
        return TranslationResult(
            texts: Dictionary(uniqueKeysWithValues: zip(request.segments, items).compactMap { segment, item in
                item["text"]?.string.map { (segment.id, $0) }
            }),
            detectedSource: items.first?["detected_source_language"]?.string.map { Language($0) },
            usage: usage
        )
    }

    private static func targetCode(_ language: Language) -> String {
        switch language.code {
        case "en": "EN-US"
        default: language.code.uppercased()
        }
    }
}

/// Google Cloud Translation, basic edition.
public struct GoogleTranslator: TranslationEngine {
    private let key: String
    private let transport: any HTTPTransport
    private let meter: UsageMeter?

    public init(
        key: String, transport: any HTTPTransport = RetryingTransport(URLSessionTransport()),
        meter: UsageMeter? = nil
    ) {
        self.key = key
        self.transport = transport
        self.meter = meter
    }

    public var identifier: String { "google" }
    public var isOnDevice: Bool { false }

    public func translate(_ request: TranslationRequest) async throws -> TranslationResult {
        let request = request.withoutTags
        guard !key.isEmpty else { throw TranslationFailure.missingKey }
        try await meter?.checkBudget()
        var texts: [Int: String] = [:]
        var detected: Language?
        var usage = Usage()
        // The service takes 128 texts at a time.
        for start in stride(from: 0, to: request.segments.count, by: 128) {
            let batch = Array(request.segments[start..<min(start + 128, request.segments.count)])
            let sources = batch.map { request.glossary.apply(to: $0.text) }
            var body: [String: JSONValue] = [
                "q": .array(sources.map(JSONValue.string)),
                "target": .string(Self.code(request.target)), "format": "text",
            ]
            if let source = request.source { body["source"] = .string(Self.code(source)) }
            let response = try await transport.send(.json(
                URL(string: "https://translation.googleapis.com/language/translate/v2")!,
                headers: ["X-Goog-Api-Key": key], body: .object(body)
            ))
            guard response.isSuccess else { throw TranslationFailure(response: response) }
            guard let items = (try? JSONValue.parse(response.body))?["data"]?["translations"]?.array,
                  items.count == batch.count else { throw TranslationFailure.badResponse }
            for (segment, item) in zip(batch, items) { texts[segment.id] = item["translatedText"]?.string }
            detected = detected ?? items.first?["detectedSourceLanguage"]?.string.map { Language($0) }
            usage = usage + Usage(characters: sources.reduce(0) { $0 + $1.count })
        }
        await meter?.record(usage, price: Price(characters: 20), model: identifier)
        return TranslationResult(texts: texts, detectedSource: detected, usage: usage)
    }

    private static func code(_ language: Language) -> String {
        switch language.code {
        case "zh-Hans": "zh-CN"
        case "zh-Hant": "zh-TW"
        case "nb": "no"
        default: language.code
        }
    }
}
