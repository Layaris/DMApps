import Foundation
import Testing
@testable import ScreenLingoCore

/// Answers requests from a script and keeps them for inspection.
actor StubTransport: HTTPTransport {
    private var responses: [HTTPResponse]
    private(set) var requests: [HTTPRequest] = []

    init(_ responses: [HTTPResponse]) { self.responses = responses }

    func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        requests.append(request)
        guard !responses.isEmpty else { throw TranslationFailure.offline }
        return responses.count > 1 ? responses.removeFirst() : responses[0]
    }

    nonisolated func lines(_ request: HTTPRequest) -> AsyncThrowingStream<String, any Error> {
        AsyncThrowingStream { continuation in
            Task {
                guard let response = try? await send(request) else { return continuation.finish() }
                for line in String(decoding: response.body, as: UTF8.self).split(separator: "\n") {
                    continuation.yield(String(line))
                }
                continuation.finish()
            }
        }
    }

    func body(_ index: Int = 0) throws -> JSONValue { try JSONValue.parse(requests[index].body ?? Data()) }
}

struct StubEngine: TranslationEngine {
    var identifier: String
    var isOnDevice = false
    var delay: Duration = .zero
    var failure: TranslationFailure?
    var calls = Counter()

    func translate(_ request: TranslationRequest) async throws -> TranslationResult {
        await calls.increment()
        try await Task.sleep(for: delay)
        if let failure { throw failure }
        return TranslationResult(texts: Dictionary(uniqueKeysWithValues: request.segments.map {
            ($0.id, "\(identifier):\($0.text)")
        }))
    }
}

actor Counter {
    private(set) var value = 0
    func increment() { value += 1 }
}

func claudeAnswer(_ text: String, stop: String = "end_turn") throws -> HTTPResponse {
    let body: JSONValue = [
        "content": [["type": "text", "text": .string(text)]], "stop_reason": .string(stop),
        "usage": ["input_tokens": 100, "output_tokens": 20, "cache_read_input_tokens": 500],
    ]
    return HTTPResponse(status: 200, body: try body.encoded())
}

private let screen = TranslationRequest(
    segments: [Segment(id: 3, text: "設定"), Segment(id: 7, text: "戻る")], source: .japanese,
    target: .italian,
    glossary: Glossary(entries: [.init(source: "設定", target: "Opzioni"), .init(source: "犬", target: "Cane")])
)

@Suite struct EngineTests {
    @Test func claudeRequestAndAnswer() async throws {
        let transport = StubTransport([try claudeAnswer(
            #"{"l":"ja","r":[{"i":3,"t":"Opzioni"},{"i":7,"t":"Indietro"},{"i":99,"t":"?"}]}"#
        )])
        let meter = UsageMeter()
        let engine = ModelTranslator(model: AnthropicModel(key: "k", transport: transport, meter: meter))
        let result = try await engine.translate(screen)
        #expect(result.texts == [3: "Opzioni", 7: "Indietro"])
        #expect(result.detectedSource == .japanese)

        let body = try await transport.body()
        #expect(body["model"]?.string == "claude-haiku-5-5")
        #expect(body["thinking"] == ["type": "disabled"])
        #expect(body["output_config"]?["format"]?["type"]?.string == "json_schema")
        #expect(body["system"]?[0]?["cache_control"] != nil)
        #expect(body["temperature"] == nil)
        let message = try #require(body["messages"]?[0]?["content"]?[0]?["text"]?.string)
        #expect(message.contains("設定 → Opzioni") && !message.contains("Cane"))
        let cost = await meter.ledger.cost
        #expect(abs(cost - (100 * 0.1 + 500 * 0.01 + 20 * 0.5) / 1e6) < 1e-12)
    }

    @Test func ownServerInAnthropicFormat() async throws {
        let transport = StubTransport([try claudeAnswer(#"{"l":"ja","r":[{"i":0,"t":"Hi"}]}"#)])
        let server = try #require(URL(string: "http://192.168.1.10:8080/v1"))
        let engine = ModelTranslator(model: AnthropicModel(baseURL: server, key: "", model: "local", transport: transport))
        var request = TranslationRequest(segments: [Segment(id: 0, text: "やあ")], target: .english)
        request.wishes = "Leave the names of places as they are."
        #expect(try await engine.translate(request).texts == [0: "Hi"])
        #expect(await transport.requests[0].url.absoluteString == "http://192.168.1.10:8080/v1/messages")
        let instructions = try await transport.body()["system"]?[0]?["text"]?.string ?? ""
        #expect(instructions.contains(request.wishes))
    }

    @Test func instructionsDoNotDependOnTheText() {
        var other = screen
        other.segments = [Segment(id: 1, text: "別")]
        #expect(ModelTranslator.instructions(for: screen) == ModelTranslator.instructions(for: other))
    }

    @Test func refusalAndBudget() async throws {
        let refusing = AnthropicModel(key: "k", transport: StubTransport([try claudeAnswer("x", stop: "refusal")]))
        await #expect(throws: TranslationFailure.refused) { try await ModelTranslator(model: refusing).translate(screen) }
        let meter = UsageMeter(limit: 0)
        let capped = AnthropicModel(key: "k", transport: StubTransport([]), meter: meter)
        await #expect(throws: TranslationFailure.budgetReached) { try await ModelTranslator(model: capped).translate(screen) }
        await #expect(throws: TranslationFailure.missingKey) {
            try await ModelTranslator(model: AnthropicModel(key: "", transport: StubTransport([]))).translate(screen)
        }
    }

    @Test func claudeStreams() async throws {
        let stream = """
        event: message_start
        data: {"type":"message_start","message":{"usage":{"input_tokens":10,"output_tokens":1}}}
        data: {"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"Ciao"}}
        data: {"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":" mondo"}}
        data: {"type":"message_delta","delta":{"stop_reason":"end_turn"},"usage":{"output_tokens":5}}
        """
        let meter = UsageMeter()
        let model = AnthropicModel(
            key: "k", transport: StubTransport([HTTPResponse(status: 200, body: Data(stream.utf8))]), meter: meter
        )
        var text = ""
        for try await piece in model.stream(ModelPrompt(instructions: "", message: "")) { text += piece }
        #expect(text == "Ciao mondo")
        #expect(await meter.ledger.usage["claude-haiku-5-5"]?.outputTokens == 5)
    }

    @Test func chatCompletions() async throws {
        let answer = #"{"choices":[{"message":{"content":"```json\n{\"l\":\"ja\",\"r\":[{\"i\":3,\"t\":\"A\"}]}\n```"},"finish_reason":"stop"}],"usage":{"prompt_tokens":50,"completion_tokens":9}}"#
        let transport = StubTransport([HTTPResponse(status: 200, body: Data(answer.utf8))])
        let model = ChatCompletionsModel(service: .openAI, key: "k", model: "gpt-6-luna", transport: transport)
        #expect(try await ModelTranslator(model: model).translate(screen).texts == [3: "A"])
        #expect(await transport.requests[0].url.absoluteString == "https://api.openai.com/v1/chat/completions")
        #expect(try await transport.body()["reasoning_effort"]?.string == "none")
    }

    @Test func deepLAndGoogle() async throws {
        let deepL = StubTransport([HTTPResponse(status: 200, body: Data(
            #"{"translations":[{"detected_source_language":"JA","text":"A"},{"text":"B"}]}"#.utf8
        ))])
        let result = try await DeepLTranslator(key: "x:fx", transport: deepL).translate(screen)
        #expect(result.texts == [3: "A", 7: "B"] && result.detectedSource == .japanese)
        #expect(await deepL.requests[0].url.host() == "api-free.deepl.com")
        #expect(try await deepL.body()["text"]?[0]?.string == "Opzioni")

        let google = StubTransport([HTTPResponse(status: 200, body: Data(
            #"{"data":{"translations":[{"translatedText":"A"},{"translatedText":"B"}]}}"#.utf8
        ))])
        #expect(try await GoogleTranslator(key: "x", transport: google).translate(screen).texts == [3: "A", 7: "B"])
    }

    @Test func failuresAreUnderstood() {
        func failure(_ status: Int, _ body: String = "", retry: String? = nil) -> TranslationFailure {
            TranslationFailure(response: HTTPResponse(
                status: status, headers: retry.map { ["retry-after": $0] } ?? [:], body: Data(body.utf8)
            ))
        }
        #expect(failure(401) == .invalidKey)
        #expect(failure(429, retry: "12") == .rateLimited(retryAfter: 12))
        #expect(failure(456) == .creditExhausted)
        #expect(failure(400, #"{"error":{"message":"Your credit balance is too low"}}"#) == .creditExhausted)
        #expect(failure(500, #"{"error":{"message":"Oops"}}"#) == .server(status: 500, message: "Oops"))
        let failures = [failure(500), failure(529), .timedOut, failure(400), failure(401), failure(456)]
        #expect(failures.map(\.isPassing) == [true, true, true, false, false, false])
    }

    @Test func busyServerIsRetried() async throws {
        let stub = StubTransport([
            HTTPResponse(status: 529, headers: ["retry-after": "0"]), try claudeAnswer("ok"),
        ])
        let response = try await RetryingTransport(stub).send(HTTPRequest(url: URL(string: "https://a.b")!))
        #expect(response.status == 200)
        #expect(await stub.requests.count == 2)
    }

    @Test func glossaryRespectsWords() {
        let glossary = Glossary.parse("Al\tAlfredo\n勇者, Eroe\nbad line")
        #expect(glossary.entries.count == 2)
        #expect(glossary.apply(to: "Al told Alice: al!") == "Alfredo told Alice: Alfredo!")
        #expect(glossary.apply(to: "この勇者は強い") == "このEroeは強い")
    }
}

@Suite struct TranslatorTests {
    private func collect(_ translator: Translator, _ request: TranslationRequest = screen) async -> [TranslationEvent] {
        var events: [TranslationEvent] = []
        for await event in translator.events(for: request) { events.append(event) }
        return events
    }

    @Test func draftThenFinal() async {
        let translator = Translator(engines: .init(
            draft: StubEngine(identifier: "fast", isOnDevice: true),
            final: StubEngine(identifier: "good", delay: .milliseconds(60))
        ))
        let events = await collect(translator)
        #expect(events == [
            .texts([3: "fast:設定", 7: "fast:戻る"], .draft), .texts([3: "good:設定", 7: "good:戻る"], .final),
        ])
    }

    @Test func lateDraftIsDropped() async {
        let translator = Translator(engines: .init(
            draft: StubEngine(identifier: "slow", delay: .milliseconds(60)), final: StubEngine(identifier: "good")
        ))
        #expect(await collect(translator).count == 1)
    }

    @Test func secondTimeComesFromTheCache() async {
        let good = StubEngine(identifier: "good")
        let translator = Translator(engines: .init(final: good))
        _ = await collect(translator)
        #expect(await collect(translator) == [.texts([3: "good:設定", 7: "good:戻る"], .final)])
        #expect(await good.calls.value == 1)
    }

    @Test func failingEngineRestsAndDraftStands() async throws {
        let bad = StubEngine(identifier: "bad", failure: .rateLimited(retryAfter: 30))
        let translator = Translator(engines: .init(draft: StubEngine(identifier: "fast"), final: bad))
        #expect(try await translator.translate(screen) == [3: "fast:設定", 7: "fast:戻る"])
        _ = try await translator.translate(screen)
        #expect(await bad.calls.value == 1)
    }

    /// The engine on the device does not know every language; the chosen one does the work alone.
    @Test func failingDraftIsSilent() async {
        let translator = Translator(engines: .init(
            draft: StubEngine(identifier: "fast", failure: .unsupportedPair), final: StubEngine(identifier: "good")
        ))
        #expect(await collect(translator) == [.texts([3: "good:設定", 7: "good:戻る"], .final)])
    }

    @Test func hiddenDraftOnlyFillsIn() async throws {
        let fast = StubEngine(identifier: "fast")
        let working = Translator(engines: .init(draft: fast, final: StubEngine(identifier: "good"), showsDraft: false))
        #expect(try await working.translate("犬", to: .italian) == "good:犬")
        #expect(await fast.calls.value == 0)
        let down = StubEngine(identifier: "bad", failure: .budgetReached)
        let limited = Translator(engines: .init(draft: fast, final: down, showsDraft: false))
        #expect(try await limited.translate("犬", to: .italian) == "fast:犬")
    }

    @Test func nothingWorks() async {
        let translator = Translator(engines: .init(
            draft: StubEngine(identifier: "a", failure: .needsDownload), final: StubEngine(identifier: "b", failure: .offline)
        ))
        await #expect(throws: TranslationFailure.self) { try await translator.translate(screen) }
    }

    @Test func numbersPassThrough() async {
        let translator = Translator(engines: .init(final: StubEngine(identifier: "good")))
        let request = TranslationRequest(segments: [Segment(id: 1, text: "12:30")], target: .italian)
        #expect(await collect(translator, request) == [.texts([1: "12:30"], .final)])
    }

    @Test func longRequestsAreSplit() {
        let request = TranslationRequest(
            segments: (0..<10).map { Segment(id: $0, text: String(repeating: "a", count: 1000)) }, target: .italian
        )
        #expect(RequestSplitter.split(request).map(\.segments.count) == [3, 3, 3, 1])
    }

    @Test func cacheSurvivesOnDisk() async {
        let file = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).cache")
        let key = TranslationCache.Key(text: "a", engine: "e", target: .italian)
        let cache = TranslationCache(file: file)
        await cache.store("b", for: key)
        await cache.save()
        #expect(await TranslationCache(file: file).text(for: key) == "b")
        try? FileManager.default.removeItem(at: file)
    }

    @Test func boardAsksOnce() {
        func tracked(_ id: Int, _ text: String) -> TrackedBlock {
            TrackedBlock(id: id, block: TextBlock(text: text, frame: .zero, glyphSize: 1), sightings: 1, misses: 0)
        }
        var board = LiveBoard()
        let first = board.show([tracked(1, "A"), tracked(2, "B"), tracked(3, "A")], at: 0)
        #expect(first.map(\.text) == ["A", "B"])
        let whilePending = board.show([tracked(1, "A"), tracked(2, "B")], at: 0.2)
        #expect(whilePending.isEmpty)
        board.receive([1: "a", 2: "b"], .draft, for: first)
        board.receive([1: "a!"], .final, for: first)
        board.receive([1: "late"], .draft, for: first)
        board.finish(first, at: 1)
        #expect(board.items.map(\.translation) == ["a!", "b"])
        let tooSoon = board.show([tracked(4, "A"), tracked(5, "B")], at: 1.5)
        let later = board.show([tracked(4, "A"), tracked(5, "B")], at: 2.5)
        #expect(tooSoon.isEmpty && later.map(\.text) == ["B"])
        #expect(board.items[0].translation == "a!")
    }
}

@Suite struct TagTests {
    @Test func tagsAreTakenOut() {
        let request = TranslationRequest(
            segments: [Segment(id: 0, text: "Read <1>the <2>big</2> guide</1>, 3 < 4")], source: nil, target: .italian, kind: .article
        )
        #expect(request.withoutTags.segments[0].text == "Read the big guide, 3 < 4")
    }
}
