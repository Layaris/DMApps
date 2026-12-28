import Foundation

/// Any service that speaks OpenAI's Chat Completions format: OpenAI itself, Gemini, OpenRouter,
/// or a model running on a computer at home with Ollama or LM Studio.
public struct ChatCompletionsModel: TextModel {
    public struct Service: Sendable, Hashable {
        public var baseURL: URL
        /// Local servers usually need no key.
        public var needsKey: Bool
        /// Value of `reasoning_effort` that turns reasoning off, where the service has one.
        public var reasoningOff: String?

        public init(baseURL: URL, needsKey: Bool, reasoningOff: String? = nil) {
            self.baseURL = baseURL
            self.needsKey = needsKey
            self.reasoningOff = reasoningOff
        }

        public static let openAI = Service(
            baseURL: URL(string: "https://api.openai.com/v1")!, needsKey: true, reasoningOff: "none"
        )
        public static let gemini = Service(
            baseURL: URL(string: "https://generativelanguage.googleapis.com/v1beta/openai")!, needsKey: true
        )
    }

    private let service: Service
    private let key: String
    private let model: String
    private let transport: any HTTPTransport
    private let meter: UsageMeter?

    public init(
        service: Service, key: String, model: String,
        transport: any HTTPTransport = RetryingTransport(URLSessionTransport()), meter: UsageMeter? = nil
    ) {
        self.service = service
        self.key = key
        self.model = model
        self.transport = transport
        self.meter = meter
    }

    public var identifier: String { model }
    public var isOnDevice: Bool { false }

    public func answer(_ prompt: ModelPrompt) async throws -> ModelAnswer {
        try await checkReadiness()
        let response = try await transport.send(try request(prompt, isStreaming: false))
        guard response.isSuccess else { throw TranslationFailure(response: response) }
        guard let json = try? JSONValue.parse(response.body), let choice = json["choices"]?[0] else {
            throw TranslationFailure.badResponse
        }
        let usage = Self.usage(json["usage"])
        await meter?.record(usage, price: ModelInfo.price(of: model), model: model)
        try Self.check(finishReason: choice["finish_reason"]?.string)
        guard let text = choice["message"]?["content"]?.string, !text.isEmpty else {
            throw choice["message"]?["refusal"]?.string == nil
                ? TranslationFailure.badResponse : TranslationFailure.refused
        }
        return ModelAnswer(text: text, usage: usage)
    }

    public func stream(_ prompt: ModelPrompt) -> AsyncThrowingStream<String, any Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    try await checkReadiness()
                    for try await line in transport.lines(try request(prompt, isStreaming: true)) {
                        guard let event = ServerSentEvents.payload(of: line) else { continue }
                        if let usage = event["usage"], usage != .null {
                            await meter?.record(
                                Self.usage(usage), price: ModelInfo.price(of: model), model: model
                            )
                        }
                        let choice = event["choices"]?[0]
                        if let text = choice?["delta"]?["content"]?.string { continuation.yield(text) }
                        try Self.check(finishReason: choice?["finish_reason"]?.string)
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private func checkReadiness() async throws {
        guard !key.isEmpty || !service.needsKey else { throw TranslationFailure.missingKey }
        try await meter?.checkBudget()
    }

    private func request(_ prompt: ModelPrompt, isStreaming: Bool) throws -> HTTPRequest {
        var content: [JSONValue] = [["type": "text", "text": .string(prompt.message)]]
        content += prompt.images.map { image in
            ["type": "image_url", "image_url": [
                "url": .string("data:image/jpeg;base64,\(image.base64EncodedString())"),
            ]]
        }
        var body: [String: JSONValue] = [
            "model": .string(model),
            "messages": [
                ["role": "system", "content": .string(prompt.instructions)],
                // Plain text is understood by every compatible server, a list of parts by most.
                ["role": "user", "content": prompt.images.isEmpty ? .string(prompt.message) : .array(content)],
            ],
        ]
        if let schema = prompt.schema {
            body["response_format"] = ["type": "json_schema", "json_schema": [
                "name": "answer", "strict": true, "schema": schema,
            ]]
        }
        if !prompt.allowsThinking, let off = service.reasoningOff { body["reasoning_effort"] = .string(off) }
        if isStreaming {
            body["stream"] = true
            body["stream_options"] = ["include_usage": true]
        }
        return try .json(
            service.baseURL.appending(path: "chat/completions"),
            headers: key.isEmpty ? [:] : ["Authorization": "Bearer \(key)"],
            body: .object(body), timeout: prompt.schema != nil && !prompt.allowsThinking ? 30 : 120
        )
    }

    private static func usage(_ json: JSONValue?) -> Usage {
        let cached = json?["prompt_tokens_details"]?["cached_tokens"]?.int ?? 0
        return Usage(
            inputTokens: max(0, (json?["prompt_tokens"]?.int ?? 0) - cached),
            cachedInputTokens: cached,
            outputTokens: json?["completion_tokens"]?.int ?? 0
        )
    }

    private static func check(finishReason: String?) throws {
        switch finishReason {
        case "content_filter": throw TranslationFailure.refused
        case "length": throw TranslationFailure.badResponse
        default: break
        }
    }
}
