import Foundation
import ScreenLingoCore
import ScreenLingoKit
import Observation
import UIKit
import WebKit

/// A web page and its translation.
@Observable
final class BrowserModel: NSObject {
    enum Mode: Hashable { case original, both, only }

    struct Status: Equatable { var translated = 0; var pending = 0; var failed = 0 }

    /// The text of a page without everything around it.
    struct Article: Decodable, Sendable {
        var title: String
        var language: String
        var paragraphs: [String]
        var next: String?
    }

    let webView: WKWebView
    private(set) var url: URL?
    private(set) var title = ""
    private(set) var progress = 0.0
    private(set) var isLoading = false
    private(set) var canGoBack = false
    private(set) var canGoForward = false
    private(set) var status = Status()
    private(set) var failure: TranslationFailure?
    private(set) var problem: String?
    var mode = Mode.both { didSet { if mode != oldValue { modeDidChange(from: oldValue) } } }

    @ObservationIgnored private let bridge: WebBridge
    @ObservationIgnored private var preferences: Preferences
    @ObservationIgnored private var observations: [NSKeyValueObservation] = []
    @ObservationIgnored private var blocker: WKContentRuleList?
    @ObservationIgnored private var loading: CheckedContinuation<Void, Never>?
    @ObservationIgnored var onVisit: (URL, String) -> Void = { _, _ in }

    /// The script runs apart from the page's own, which can neither see it nor change it.
    private static let world = WKContentWorld.world(name: "ScreenLingo")

    init(center: TranslationCenter, preferences: Preferences) {
        self.preferences = preferences
        bridge = WebBridge(center: center, preferences: preferences)
        mode = preferences.reader.pageMode == .both ? .both : .only
        let configuration = WKWebViewConfiguration()
        configuration.allowsInlineMediaPlayback = true
        configuration.userContentController.addUserScript(WKUserScript(
            source: WebResources.pageScript, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: Self.world
        ))
        webView = WKWebView(frame: .zero, configuration: configuration)
        super.init()
        configuration.userContentController.addScriptMessageHandler(
            WeakHandler(self), contentWorld: Self.world, name: "screenlingo"
        )
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = true
        webView.isFindInteractionEnabled = true
        observe()
    }

    // MARK: Navigation

    /// Opens an address, or searches for the words when it is none.
    func open(_ text: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        Task { await load(Self.address(text)) }
    }

    func load(_ url: URL) async {
        await prepareBlocker()
        webView.load(URLRequest(url: url))
    }

    static func address(_ text: String) -> URL {
        if let url = URL(string: text), let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme) { return url }
        let looksLikeHost = !text.contains(" ") && text.range(of: #"^[^/\s]+\.[\p{L}]{2,}(/|:|\?|$)"#, options: .regularExpression) != nil
        if looksLikeHost, let url = URL(string: "https://\(text)") { return url }
        var search = URLComponents(string: "https://duckduckgo.com/")!
        search.queryItems = [URLQueryItem(name: "q", value: text)]
        return search.url!
    }

    func apply(_ preferences: Preferences) {
        let old = self.preferences
        self.preferences = preferences
        Task {
            await bridge.apply(preferences)
            if old.reader.blocksAds != preferences.reader.blocksAds {
                await prepareBlocker()
                webView.reload()
            } else if old.target != preferences.target || old.source != preferences.source || old.tone != preferences.tone
                || old.reader.translatesImages != preferences.reader.translatesImages {
                await stopTranslating()
                await translate()
            }
        }
    }

    // MARK: Translation

    private func modeDidChange(from old: Mode) {
        Task {
            if mode == .original {
                await stopTranslating()
            } else if old == .original {
                await translate()
            } else {
                await run("ScreenLingo.setMode(mode)", ["mode": mode == .both ? "both" : "only"])
            }
        }
    }

    func retry() {
        failure = nil
        Task { await run("ScreenLingo.retry()") }
    }

    private func translate() async {
        guard mode != .original else { return }
        failure = nil
        await run("""
            const host = webkit.messageHandlers.screenlingo;
            ScreenLingo.start({
              translate: (texts) => host.postMessage({ translate: texts }),
              image: (source) => host.postMessage({ image: source.url }),
              status: (counts) => { host.postMessage({ status: counts }); },
            }, settings);
            """, ["settings": [
                "mode": mode == .both ? "both" : "only", "target": preferences.target.code,
                "images": preferences.reader.translatesImages, "captions": true,
            ] as [String: Any]])
    }

    private func stopTranslating() async {
        status = Status()
        failure = nil
        await run("ScreenLingo.stop()")
    }

    func article() async -> Article? {
        let result = try? await webView.callAsyncJavaScript(
            "return JSON.stringify(ScreenLingo.article())", contentWorld: Self.world
        )
        return (result as? String).flatMap { try? JSONDecoder().decode(Article.self, from: Data($0.utf8)) }
    }

    /// Loads a page and waits until it can be read.
    func article(at url: URL) async -> Article? {
        await prepareBlocker()
        await withCheckedContinuation { continuation in
            loading?.resume()
            loading = continuation
            webView.load(URLRequest(url: url))
        }
        return await article()
    }

    private func run(_ script: String, _ arguments: [String: Any] = [:]) async {
        _ = try? await webView.callAsyncJavaScript(script, arguments: arguments, contentWorld: Self.world)
    }

    // MARK: Export

    /// The page as a PDF on A4 paper, translated as it is on screen.
    func pdf() -> URL? {
        let paper = CGRect(x: 0, y: 0, width: 595.2, height: 841.8)
        let renderer = UIPrintPageRenderer()
        renderer.addPrintFormatter(webView.viewPrintFormatter(), startingAtPageAt: 0)
        renderer.setValue(paper, forKey: "paperRect")
        renderer.setValue(paper.insetBy(dx: 36, dy: 40), forKey: "printableRect")
        let data = UIGraphicsPDFRenderer(bounds: paper).pdfData { context in
            for page in 0..<renderer.numberOfPages {
                context.beginPage()
                renderer.drawPage(at: page, in: paper)
            }
        }
        let name = title.isEmpty ? url?.host() ?? "Page" : title
        let file = URL.temporaryDirectory.appending(path: "\(name.replacing("/", with: " ").prefix(80)).pdf")
        return (try? data.write(to: file)).map { file }
    }

    // MARK: Setup

    private func observe() {
        func watch<Value>(
            _ path: KeyPath<WKWebView, Value>, _ change: @escaping @MainActor @Sendable (BrowserModel, WKWebView) -> Void
        ) {
            observations.append(webView.observe(path, options: [.initial, .new]) { [weak self] view, _ in
                MainActor.assumeIsolated { if let self { change(self, view) } }
            })
        }
        watch(\.url) { $0.url = $1.url }
        watch(\.title) { $0.title = $1.title ?? "" }
        watch(\.estimatedProgress) { $0.progress = $1.estimatedProgress }
        watch(\.isLoading) { $0.isLoading = $1.isLoading }
        watch(\.canGoBack) { $0.canGoBack = $1.canGoBack }
        watch(\.canGoForward) { $0.canGoForward = $1.canGoForward }
    }

    private func prepareBlocker() async {
        let controller = webView.configuration.userContentController
        guard preferences.reader.blocksAds else {
            controller.removeAllContentRuleLists()
            blocker = nil
            return
        }
        guard blocker == nil else { return }
        let rules = WebResources.blockingRules
        // The name changes with the rules, so an update is compiled and an old list is reused.
        let name = "ads-\(StableHash.hex(rules))"
        let store = WKContentRuleListStore.default()
        if let known = try? await store?.contentRuleList(forIdentifier: name) {
            blocker = known
        } else {
            blocker = try? await store?.compileContentRuleList(forIdentifier: name, encodedContentRuleList: rules)
        }
        if let blocker { controller.add(blocker) }
    }

    fileprivate func answer(_ body: Any) async -> (Any?, String?) {
        guard let message = body as? [String: Any] else { return (nil, "Unknown message") }
        if let counts = message["status"] as? [String: Int] {
            status = Status(
                translated: counts["translated"] ?? 0, pending: counts["pending"] ?? 0, failed: counts["failed"] ?? 0
            )
            return (nil, nil)
        }
        do {
            if let texts = message["translate"] as? [String] {
                let answers = try await bridge.translate(texts)
                failure = nil
                return (answers.map { $0.map { $0 as Any } ?? NSNull() }, nil)
            }
            if let address = message["image"] as? String, let url = URL(string: address) {
                let blocks = try await bridge.image(at: url, referer: webView.url)
                let object = try JSONSerialization.jsonObject(with: JSONEncoder().encode(blocks))
                return (["blocks": object], nil)
            }
            return (nil, "Unknown message")
        } catch {
            failure = TranslationFailure(networkError: error)
            return (nil, error.localizedDescription)
        }
    }
}

/// The content controller keeps its handlers alive; this keeps it from keeping the browser.
private final class WeakHandler: NSObject, WKScriptMessageHandlerWithReply {
    private weak var model: BrowserModel?
    init(_ model: BrowserModel) { self.model = model }

    func userContentController(
        _ controller: WKUserContentController, didReceive message: WKScriptMessage
    ) async -> (Any?, String?) {
        await model?.answer(message.body) ?? (nil, "Closed")
    }
}

extension BrowserModel: WKNavigationDelegate, WKUIDelegate {
    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        status = Status()
        problem = nil
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if let url = webView.url { onVisit(url, webView.title ?? "") }
        if let loading {
            self.loading = nil
            loading.resume()
        } else {
            Task { await translate() }
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) { didFail(error) }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {
        didFail(error)
    }

    private func didFail(_ error: any Error) {
        loading?.resume()
        loading = nil
        // A page that was left before it finished is not a problem.
        guard (error as? URLError)?.code != .cancelled, (error as NSError).code != 102 else { return }
        problem = error.localizedDescription
    }

    /// Links that ask for a new window open here: there is only one.
    func webView(
        _ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
        for action: WKNavigationAction, windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        if action.targetFrame == nil { webView.load(action.request) }
        return nil
    }
}
