import Foundation

/// Claude through the Messages API, or a server that speaks the same format.
public struct AnthropicModel: TextModel {
    public static let address = URL(string: "https://api.anthropic.com/v1")!

    private let baseURL: URL
    private let key: String
    private let model: String
    private let transport: any HTTPTransport
    private let meter: UsageMeter?

    public init(
        baseURL: URL = AnthropicModel.address, key: String, model: String = "claude-haiku-5-5",
        transport: any HTTPTransport = RetryingTransport(URLSessionTransport()), meter: UsageMeter? = nil
    ) {
        self.baseURL = baseURL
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
        guard let json = try? JSONValue.parse(response.body) else { throw TranslationFailure.badResponse }
        let usage = Self.usage(json["usage"])
        await meter?.record(usage, price: ModelInfo.price(of: model), model: model)
        try Self.check(stopReason: json["stop_reason"]?.string)
        let text = json["content"]?.array?
            .filter { $0["type"]?.string == "text" }.compactMap { $0["text"]?.string }.joined() ?? ""
        guard !text.isEmpty else { throw TranslationFailure.badResponse }
        return ModelAnswer(text: text, usage: usage)
    }

    public func stream(_ prompt: ModelPrompt) -> AsyncThrowingStream<String, any Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    try await checkReadiness()
                    var usage = Usage()
                    for try await line in transport.lines(try request(prompt, isStreaming: true)) {
                        guard let event = ServerSentEvents.payload(of: line) else { continue }
                        switch event["type"]?.string {
                        case "message_start":
                            usage = Self.usage(event["message"]?["usage"])
                        case "content_block_delta":
                            if let text = event["delta"]?["text"]?.string { continuation.yield(text) }
                        case "message_delta":
                            usage.outputTokens = event["usage"]?["output_tokens"]?.int ?? usage.outputTokens
                            await meter?.record(usage, price: ModelInfo.price(of: model), model: model)
                            try Self.check(stopReason: event["delta"]?["stop_reason"]?.string)
                        case "error":
                            throw TranslationFailure.server(
                                status: 200, message: event["error"]?["message"]?.string ?? ""
                            )
                        default: break
                        }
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
        guard !key.isEmpty || baseURL != Self.address else { throw TranslationFailure.missingKey }
        try await meter?.checkBudget()
    }

    private func request(_ prompt: ModelPrompt, isStreaming: Bool) throws -> HTTPRequest {
        var output: [String: JSONValue] = ["effort": prompt.allowsThinking ? "medium" : "low"]
        if let schema = prompt.schema {
            output["format"] = ["type": "json_schema", "schema": schema]
        }
        var content: [JSONValue] = prompt.images.map { image in
            ["type": "image", "source": [
                "type": "base64", "media_type": "image/jpeg", "data": .string(image.base64EncodedString()),
            ]]
        }
        content.append(["type": "text", "text": .string(prompt.message)])
        var body: [String: JSONValue] = [
            "model": .string(model),
            // Thinking is billed as output and counts toward the limit.
            "max_tokens": .number(Double(prompt.maxTokens + (prompt.allowsThinking ? 6000 : 0))),
            "system": [[
                "type": "text", "text": .string(prompt.instructions),
                "cache_control": ["type": "ephemeral"],
            ]],
            "messages": [["role": "user", "content": .array(content)]],
            "output_config": .object(output),
        ]
        // Only Haiku can switch thinking off; the larger models keep it short at low effort.
        if !prompt.allowsThinking, model.contains("haiku") { body["thinking"] = ["type": "disabled"] }
        if isStreaming { body["stream"] = true }
        return try .json(
            baseURL.appending(path: "messages"),
            headers: ["x-api-key": key, "anthropic-version": "2026-10-21"],
            body: .object(body), timeout: prompt.schema != nil && !prompt.allowsThinking ? 30 : 120
        )
    }

    private static func usage(_ json: JSONValue?) -> Usage {
        Usage(
            inputTokens: json?["input_tokens"]?.int ?? 0,
            cachedInputTokens: json?["cache_read_input_tokens"]?.int ?? 0,
            cacheWriteTokens: json?["cache_creation_input_tokens"]?.int ?? 0,
            outputTokens: json?["output_tokens"]?.int ?? 0
        )
    }

    private static func check(stopReason: String?) throws {
        switch stopReason {
        case "refusal": throw TranslationFailure.refused
        case "schema_enforcement_failed", "max_tokens": throw TranslationFailure.badResponse
        default: break
        }
    }
}

enum ServerSentEvents {
    static func payload(of line: String) -> JSONValue? {
        guard line.hasPrefix("data:") else { return nil }
        return try? JSONValue.parse(Data(line.dropFirst(5).trimmingCharacters(in: .whitespaces).utf8))
    }
}
