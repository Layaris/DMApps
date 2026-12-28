import Foundation
import ScreenLingoCore

extension TranslationFailure {
    /// What happened and what to do about it, in one sentence.
    nonisolated var message: String {
        switch self {
        case .missingKey: String(localized: "Add an API key in Settings to use this engine.")
        case .invalidKey: String(localized: "The provider refused the API key. Check it in Settings.")
        case .offline: String(localized: "No connection. Texts already translated stay available.")
        case .timedOut: String(localized: "The engine is taking too long to answer. Trying again.")
        case .rateLimited: String(localized: "The provider asks to slow down. Trying again shortly.")
        case .creditExhausted: String(localized: "The credit with the provider is used up.")
        case .budgetReached: String(localized: "You reached your monthly spending limit. You can raise it in Settings.")
        case .refused: String(localized: "The engine declined to translate this text.")
        case .unsupportedPair: String(localized: "This engine does not translate between these languages.")
        case .needsDownload: String(localized: "Download the languages in Settings to translate on the device.")
        case .badResponse: String(localized: "The engine sent an answer ScreenLingo could not read.")
        case .server(_, let message):
            message.isEmpty ? String(localized: "The engine has a problem. Trying again.") : message
        case .cancelled: String(localized: "Stopped.")
        }
    }
}
