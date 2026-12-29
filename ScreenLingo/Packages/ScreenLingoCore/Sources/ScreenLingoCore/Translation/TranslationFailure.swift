import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Why a translation did not come, in terms the interface can act on.
public enum TranslationFailure: Error, Equatable, Sendable {
    case missingKey
    case invalidKey
    case offline
    case timedOut
    /// The provider asks to slow down; the wait is given when it says so.
    case rateLimited(retryAfter: TimeInterval?)
    /// The provider's credit or quota is used up.
    case creditExhausted
    /// The monthly limit set in ScreenLingo is reached.
    case budgetReached
    case refused
    case unsupportedPair
    /// The on-device languages have not been downloaded yet.
    case needsDownload
    case badResponse
    case server(status: Int, message: String)
    case cancelled

    public init(networkError error: any Error) {
        if let failure = error as? TranslationFailure {
            self = failure
            return
        }
        if error is CancellationError {
            self = .cancelled
            return
        }
        switch (error as? URLError)?.code {
        case .cancelled: self = .cancelled
        case .timedOut: self = .timedOut
        case .notConnectedToInternet, .networkConnectionLost, .cannotFindHost, .cannotConnectToHost,
             .dnsLookupFailed, .dataNotAllowed, .internationalRoamingOff: self = .offline
        default: self = .server(status: 0, message: error.localizedDescription)
        }
    }

    public init(response: HTTPResponse) {
        let json = try? JSONValue.parse(response.body)
        let error = json?["error"] ?? json?[0]?["error"]
        let message = error?["message"]?.string ?? json?["message"]?.string ?? ""
        let kind = [error?["type"]?.string, error?["code"]?.string, message]
            .compactMap(\.self).joined(separator: " ").lowercased()
        let isAboutCredit = ["insufficient_quota", "credit balance", "billing", "spend limit"]
            .contains(where: kind.contains)
        switch response.status {
        case 401, 403: self = .invalidKey
        case 402, 456: self = .creditExhausted
        case 400 where isAboutCredit, 429 where isAboutCredit: self = .creditExhausted
        case 400 where kind.contains("api key"): self = .invalidKey
        case 429, 529:
            self = .rateLimited(retryAfter: response.headers["retry-after"].flatMap(TimeInterval.init))
        default: self = .server(status: response.status, message: message)
        }
    }

    /// The same request may well succeed a little later, without anyone doing anything about it.
    public var isPassing: Bool {
        switch self {
        case .offline, .timedOut, .rateLimited: true
        case .server(let status, _): status == 0 || status >= 500
        default: false
        }
    }

    /// How long to leave an engine alone after this failure before trying it again.
    public var cooldown: TimeInterval {
        switch self {
        case .cancelled, .refused, .unsupportedPair: 0
        case .rateLimited(let wait): max(2, min(wait ?? 8, 120))
        case .offline, .timedOut: 5
        case .badResponse, .server: 3
        case .missingKey, .invalidKey, .creditExhausted, .budgetReached, .needsDownload: 60
        }
    }
}
