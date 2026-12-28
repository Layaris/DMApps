import Foundation

/// Scripts and lists used by the browser, the Safari extension and the local network page.
public enum WebResources {
    /// Translates a page in place. The Safari extension ships the same file.
    public static let pageScript = text("page", "js")
    /// The page another device opens to follow a live translation.
    public static let followerPage = text("lan", "html")

    /// Rules for WebKit's content blocker: requests to advertising and tracking hosts never leave.
    public static var blockingRules: String {
        let hosts = text("blocked-hosts", "txt").split(whereSeparator: \.isNewline)
        let block: [JSONValue] = hosts.map { host in
            let pattern = host.replacingOccurrences(of: ".", with: "\\.")
            return [
                "trigger": [
                    "url-filter": .string("^https?://([^/]+\\.)?\(pattern)[:/]"),
                    "load-type": ["third-party"],
                ],
                "action": ["type": "block"],
            ]
        }
        let hide: JSONValue = [
            "trigger": ["url-filter": ".*"],
            "action": [
                "type": "css-display-none",
                "selector": "ins.adsbygoogle, [id^='google_ads_iframe'], [id^='div-gpt-ad'], .OUTBRAIN, [id^='taboola-']",
            ],
        ]
        return (try? JSONValue.array(block + [hide]).encoded()).map { String(decoding: $0, as: UTF8.self) } ?? "[]"
    }

    private static func text(_ name: String, _ type: String) -> String {
        guard let url = Bundle.module.url(forResource: name, withExtension: type),
              let text = try? String(contentsOf: url, encoding: .utf8) else {
            preconditionFailure("Missing resource \(name).\(type)")
        }
        return text
    }
}
