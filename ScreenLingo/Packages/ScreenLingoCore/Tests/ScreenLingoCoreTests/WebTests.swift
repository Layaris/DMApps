import Foundation
import Testing
@testable import ScreenLingoCore

@Suite struct WebTests {
    @Test func localRoutes() {
        func route(_ request: String) -> LocalFeed.Route? { LocalFeed.route(Data(request.utf8), code: "4821") }
        #expect(route("GET /?c=4821 HTTP/1.1\r\nHost: a\r\n") == nil)
        #expect(route("GET /?c=4821 HTTP/1.1\r\nHost: a\r\n\r\n") == .page)
        #expect(route("GET /events?c=4821 HTTP/1.1\r\n\r\n") == .events)
        #expect(route("GET /?c=1 HTTP/1.1\r\n\r\n") == .forbidden)
        #expect(route("GET /etc/passwd HTTP/1.1\r\n\r\n") == .notFound)
        #expect(route("POST / HTTP/1.1\r\n\r\n") == .notFound)
        let page = String(decoding: LocalFeed.response(to: .page), as: UTF8.self)
        #expect(page.hasPrefix("HTTP/1.1 200 OK\r\n") && page.contains("EventSource"))
    }

    @Test func eventsAreOneLineOfJSON() {
        let event = String(decoding: LocalFeed.event([.init(id: 1, source: "a\nb", translation: nil)]), as: UTF8.self)
        #expect(event == "data: {\"lines\":[{\"id\":1,\"source\":\"a\\nb\"}]}\n\n")
    }

    @Test func blockingRulesAreValid() throws {
        let rules = try #require(try JSONValue.parse(Data(WebResources.blockingRules.utf8)).array)
        #expect(rules.count > 50)
        let filter = try #require(rules[0]["trigger"]?["url-filter"]?.string)
        #expect("https://ads.2mdn.net/x".range(of: filter, options: .regularExpression) != nil)
        #expect("https://not2mdn.net/x".range(of: filter, options: .regularExpression) == nil)
    }
}
