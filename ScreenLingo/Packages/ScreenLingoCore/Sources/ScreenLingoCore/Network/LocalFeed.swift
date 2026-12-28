import Foundation

/// What the local server understands of HTTP: enough for one page and one stream of events.
public enum LocalFeed {
    public enum Route: Equatable, Sendable {
        case page, events, notFound, forbidden
    }

    public struct Line: Codable, Equatable, Sendable {
        public var id: Int
        public var source: String
        public var translation: String?

        public init(id: Int, source: String, translation: String?) {
            self.id = id
            self.source = source
            self.translation = translation
        }
    }

    /// Returns `nil` until the whole head of the request has arrived.
    /// - Parameter code: the pass in the address, so that others on the same Wi-Fi cannot look.
    public static func route(_ data: Data, code: String) -> Route? {
        guard let end = data.range(of: Data("\r\n\r\n".utf8)) else { return nil }
        let head = String(decoding: data[..<end.lowerBound], as: UTF8.self)
        let parts = head.prefix { !$0.isNewline }.split(separator: " ")
        guard parts.count == 3, parts[0] == "GET", let url = URLComponents(string: String(parts[1])) else {
            return .notFound
        }
        let given = url.queryItems?.first { $0.name == "c" }?.value ?? ""
        switch url.path {
        case "/": return given == code ? .page : .forbidden
        case "/events": return given == code ? .events : .forbidden
        default: return .notFound
        }
    }

    public static func response(to route: Route) -> Data {
        switch route {
        case .page:
            let body = Data(WebResources.followerPage.utf8)
            return head("200 OK", ["Content-Type: text/html; charset=utf-8", "Content-Length: \(body.count)"]) + body
        case .events:
            return head("200 OK", ["Content-Type: text/event-stream", "Connection: keep-alive"])
        case .forbidden: return plain("403 Forbidden")
        case .notFound: return plain("404 Not Found")
        }
    }

    public static func event(_ lines: [Line]) -> Data {
        struct Message: Encodable { var lines: [Line] }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let json = (try? encoder.encode(Message(lines: lines))) ?? Data("{\"lines\":[]}".utf8)
        return Data("data: ".utf8) + json + Data("\n\n".utf8)
    }

    /// Keeps the connection open while nothing changes.
    public static let heartbeat = Data(": \n\n".utf8)

    private static func plain(_ status: String) -> Data {
        head(status, ["Content-Type: text/plain", "Content-Length: \(status.utf8.count)"]) + Data(status.utf8)
    }

    private static func head(_ status: String, _ fields: [String]) -> Data {
        let common = ["Cache-Control: no-store", "X-Content-Type-Options: nosniff", "Referrer-Policy: no-referrer"]
        return Data((["HTTP/1.1 \(status)"] + fields + common).joined(separator: "\r\n").utf8) + Data("\r\n\r\n".utf8)
    }
}
