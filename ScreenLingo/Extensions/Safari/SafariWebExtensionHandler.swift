import Foundation
import ScreenLingoKit
import SafariServices

/// Answers the extension's scripts with the engines and the keys of the app.
final class SafariWebExtensionHandler: NSObject, NSExtensionRequestHandling {
    func beginRequest(with context: NSExtensionContext) {
        let item = context.inputItems.first as? NSExtensionItem
        let message = item?.userInfo?[SFExtensionMessageKey] as? [String: Any] ?? [:]
        let request = Request(message)
        // The context is handed back exactly once, when the answer is ready.
        nonisolated(unsafe) let context = context
        Task {
            let answer = await Self.answer(request)
            let reply = NSExtensionItem()
            reply.userInfo = [SFExtensionMessageKey: answer.object]
            context.completeRequest(returningItems: [reply])
        }
    }

    private enum Request: Sendable {
        case settings
        case translate([String])
        case image(URL, referer: URL?)
        case unknown

        init(_ message: [String: Any]) {
            if message["settings"] != nil {
                self = .settings
            } else if let texts = message["translate"] as? [String] {
                self = .translate(texts)
            } else if let address = message["image"] as? String, let url = URL(string: address) {
                self = .image(url, referer: (message["page"] as? String).flatMap(URL.init(string:)))
            } else {
                self = .unknown
            }
        }
    }

    private struct Answer: Sendable {
        var json: Data
        var object: Any { (try? JSONSerialization.jsonObject(with: json)) ?? [:] }

        init(_ value: some Encodable) { json = (try? JSONEncoder().encode(value)) ?? Data("{}".utf8) }
    }

    private struct Settings: Encodable { var target: String; var mode: String; var images: Bool }

    private static func answer(_ request: Request) async -> Answer {
        let preferences = TranslationCenter.storedPreferences()
        let center = TranslationCenter(preferences: preferences)
        await center.start()
        let bridge = WebBridge(center: center, preferences: preferences)
        do {
            switch request {
            case .settings:
                return Answer(Settings(
                    target: preferences.target.code, mode: preferences.reader.pageMode.rawValue,
                    images: preferences.reader.translatesImages
                ))
            case .translate(let texts):
                let answer = Answer(["texts": try await bridge.translate(texts)])
                await center.cache.save()
                return answer
            case .image(let url, let referer): return Answer(["blocks": try await bridge.image(at: url, referer: referer)])
            case .unknown: return Answer(["error": "unknown"])
            }
        } catch {
            return Answer(["error": error.localizedDescription])
        }
    }
}
