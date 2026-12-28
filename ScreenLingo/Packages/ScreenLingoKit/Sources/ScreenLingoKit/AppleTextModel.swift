import Foundation
import FoundationModels
import ScreenLingoCore

/// Apple's on-device language model, for word cards and summaries when no key is set.
public struct AppleTextModel: TextModel {
    public init() {}

    public var identifier: String { "apple-model" }
    public var isOnDevice: Bool { true }

    public static var isAvailable: Bool { SystemLanguageModel.default.isAvailable }

    public func answer(_ prompt: ModelPrompt) async throws -> ModelAnswer {
        guard Self.isAvailable else { throw TranslationFailure.unsupportedPair }
        let session = LanguageModelSession(instructions: Self.instructions(prompt))
        do {
            let response = try await session.respond(to: Self.message(prompt))
            return ModelAnswer(text: response.content)
        } catch is CancellationError {
            throw TranslationFailure.cancelled
        } catch {
            throw TranslationFailure.server(status: 0, message: error.localizedDescription)
        }
    }

    public func stream(_ prompt: ModelPrompt) -> AsyncThrowingStream<String, any Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    guard Self.isAvailable else { throw TranslationFailure.unsupportedPair }
                    let session = LanguageModelSession(instructions: Self.instructions(prompt))
                    // The system sends the whole text so far each time; pass on what is new.
                    var sent = ""
                    for try await snapshot in session.streamResponse(to: Self.message(prompt)) {
                        let text = snapshot.content
                        guard text.count > sent.count else { continue }
                        continuation.yield(String(text.dropFirst(sent.count)))
                        sent = text
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private static func instructions(_ prompt: ModelPrompt) -> String {
        guard let schema = prompt.schema, let json = try? schema.encoded() else { return prompt.instructions }
        return prompt.instructions + "\nAnswer with JSON only, following this schema:\n"
            + String(decoding: json, as: UTF8.self)
    }

    /// The model has a short memory: a long text is cut rather than refused.
    private static func message(_ prompt: ModelPrompt) -> String { String(prompt.message.prefix(9000)) }
}
