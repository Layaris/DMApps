import Foundation

public struct ModelPrompt: Sendable, Equatable {
    /// Instructions that stay the same from one request to the next, kept apart so that providers
    /// can reuse them at a tenth of the price.
    public var instructions: String
    public var message: String
    /// JPEG images placed before the message.
    public var images: [Data]
    /// When set, the answer is JSON that follows this schema.
    public var schema: JSONValue?
    public var maxTokens: Int
    /// Lets the model reason first. Slower and dearer; for questions, not for live text.
    public var allowsThinking: Bool

    public init(
        instructions: String, message: String, images: [Data] = [], schema: JSONValue? = nil,
        maxTokens: Int = 4096, allowsThinking: Bool = false
    ) {
        self.instructions = instructions
        self.message = message
        self.images = images
        self.schema = schema
        self.maxTokens = maxTokens
        self.allowsThinking = allowsThinking
    }
}

public struct ModelAnswer: Sendable, Equatable {
    public var text: String
    public var usage: Usage

    public init(text: String, usage: Usage = Usage()) {
        self.text = text
        self.usage = usage
    }
}

/// A language model, whether in the cloud or on the device.
public protocol TextModel: Sendable {
    var identifier: String { get }
    var isOnDevice: Bool { get }
    func answer(_ prompt: ModelPrompt) async throws -> ModelAnswer
    /// Yields the answer in pieces as it is written.
    func stream(_ prompt: ModelPrompt) -> AsyncThrowingStream<String, any Error>
}

extension TextModel {
    public func stream(_ prompt: ModelPrompt) -> AsyncThrowingStream<String, any Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    continuation.yield(try await answer(prompt).text)
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// Asks for JSON and decodes it.
    public func object<T: Decodable>(_ type: T.Type, _ prompt: ModelPrompt) async throws -> T {
        try ModelJSON.decode(type, from: try await answer(prompt).text)
    }
}

public enum ModelJSON {
    /// Decodes the JSON in an answer, forgiving a code fence or a sentence around it.
    public static func decode<T: Decodable>(_ type: T.Type, from text: String) throws -> T {
        let decoder = JSONDecoder()
        if let value = try? decoder.decode(type, from: Data(text.utf8)) { return value }
        guard let start = text.firstIndex(where: { $0 == "{" || $0 == "[" }),
              let end = text.lastIndex(where: { $0 == "}" || $0 == "]" }), start < end,
              let value = try? decoder.decode(type, from: Data(text[start...end].utf8))
        else { throw TranslationFailure.badResponse }
        return value
    }
}

/// The models offered in settings, with the prices their providers publish.
public struct ModelInfo: Sendable, Hashable, Identifiable {
    public var id: String
    public var name: String
    public var price: Price

    public static let anthropic: [ModelInfo] = [
        ModelInfo(id: "claude-haiku-5-5", name: "Claude Haiku 5.5",
                  price: Price(input: 0.10, cachedInput: 0.01, cacheWrite: 0.125, output: 0.50)),
        ModelInfo(id: "claude-sonnet-5-6", name: "Claude Sonnet 5.6",
                  price: Price(input: 2, cachedInput: 0.10, cacheWrite: 2.5, output: 10)),
        ModelInfo(id: "claude-opus-5-6", name: "Claude Opus 5.6",
                  price: Price(input: 4, cachedInput: 0.20, cacheWrite: 5, output: 20)),
    ]

    public static let openAI: [ModelInfo] = [
        ModelInfo(id: "gpt-6-luna", name: "GPT-6 Luna",
                  price: Price(input: 0.10, cachedInput: 0.01, cacheWrite: 0.125, output: 0.50)),
    ]

    public static let gemini: [ModelInfo] = [
        ModelInfo(id: "gemini-3.1-flash-lite", name: "Gemini 3.1 Flash-Lite",
                  price: Price(input: 0.25, cachedInput: 0.025, output: 1.50)),
    ]

    public static func price(of id: String) -> Price {
        (anthropic + openAI + gemini).first { $0.id == id }?.price ?? Price()
    }
}
