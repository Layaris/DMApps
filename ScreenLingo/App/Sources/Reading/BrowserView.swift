import ScreenLingoCore
import ScreenLingoKit
import SwiftUI
import WebKit

struct BrowserView: View {
    let start: URL

    @Environment(AppModel.self) private var model
    @State private var browser: BrowserModel?
    @State private var address = ""
    @State private var reader: WebNovel?
    @State private var hasNoArticle = false
    @FocusState private var isTyping: Bool

    var body: some View {
        Group {
            if let browser { page(browser) } else { Color.clear }
        }
        .onAppear {
            guard browser == nil else { return }
            let browser = BrowserModel(center: model.center, preferences: model.preferences)
            browser.onVisit = { PageLibrary.shared.visit($0, title: $1) }
            self.browser = browser
            Task { await browser.load(start) }
        }
        .onChange(of: model.preferences) { _, preferences in browser?.apply(preferences) }
    }

    private func page(_ browser: BrowserModel) -> some View {
        @Bindable var browser = browser
        @Bindable var model = model
        return WebContainer(webView: browser.webView)
            .ignoresSafeArea(edges: .bottom)
            .overlay {
                if let problem = browser.problem {
                    ContentUnavailableView {
                        Label("The page did not open", systemImage: "globe")
                    } description: {
                        Text(problem)
                    } actions: {
                        Button("Try again") { browser.webView.reload() }
                    }
                    .background()
                }
            }
            .safeAreaBar(edge: .top) {
                VStack(spacing: 8) {
                    HStack(spacing: 8) {
                        TextField("Address or search", text: $address)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                            .keyboardType(.webSearch).submitLabel(.go)
                            .focused($isTyping)
                            .padding(.horizontal, 14).frame(minHeight: 40)
                            .background(.fill.tertiary, in: .capsule)
                            .onSubmit { browser.open(address) }
                        Button(browser.isLoading ? "Stop" : "Reload", systemImage: browser.isLoading ? "xmark" : "arrow.clockwise") {
                            if browser.isLoading { browser.webView.stopLoading() } else { browser.webView.reload() }
                        }
                        .labelStyle(.iconOnly).frame(width: 40, height: 40)
                    }
                    Picker("View", selection: $browser.mode) {
                        Text("Original").tag(BrowserModel.Mode.original)
                        Text("Both").tag(BrowserModel.Mode.both)
                        Text("Translated").tag(BrowserModel.Mode.only)
                    }
                    .pickerStyle(.segmented)
                    if let failure = browser.failure {
                        HStack {
                            FailureRow(failure: failure)
                            Button("Try again") { browser.retry() }.font(.subheadline.weight(.semibold))
                        }
                    }
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 16).padding(.bottom, 8)
                .overlay(alignment: .bottom) {
                    if browser.isLoading {
                        ProgressView(value: browser.progress).progressViewStyle(.linear).tint(.primary)
                            .accessibilityHidden(true)
                    }
                }
            }
            .navigationTitle(statusText(browser.status))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItemGroup(placement: .bottomBar) {
                    Button("Back", systemImage: "chevron.backward") { browser.webView.goBack() }.disabled(!browser.canGoBack)
                    Button("Forward", systemImage: "chevron.forward") { browser.webView.goForward() }.disabled(!browser.canGoForward)
                    Spacer()
                    Button("Reading view", systemImage: "text.page") { Task { await openReader(browser) } }
                }
                ToolbarItem { menu(browser) }
            }
            .toolbar(.hidden, for: .tabBar)
            .onChange(of: browser.url, initial: true) { _, url in if !isTyping { address = url?.absoluteString ?? start.absoluteString } }
            .navigationDestination(item: $reader) { NovelReader(source: $0) }
            .alert("There is no article on this page", isPresented: $hasNoArticle) { Button("OK") {} }
    }

    private func menu(_ browser: BrowserModel) -> some View {
        @Bindable var model = model
        return Menu("More", systemImage: "ellipsis") {
            if let url = browser.url {
                ShareLink(item: url)
                Button(
                    PageLibrary.shared.isSaved(url) ? "Remove from saved" : "Save the page",
                    systemImage: PageLibrary.shared.isSaved(url) ? "bookmark.slash" : "bookmark"
                ) { PageLibrary.shared.toggleSaved(url) }
            }
            Button("Export as PDF", systemImage: "doc.richtext") {
                if let file = browser.pdf() { ShareSheetPresenter.present(file) }
            }
            Button("Find on page", systemImage: "magnifyingglass") {
                browser.webView.findInteraction?.presentFindNavigator(showingReplace: false)
            }
            Divider()
            Toggle("Translate pictures", systemImage: "photo", isOn: $model.preferences.reader.translatesImages)
            Picker("Pictures are", selection: $model.preferences.reader.comicStyle) {
                Text("Manga, read from the right").tag(LayoutStyle.manga)
                Text("Webtoon or comic").tag(LayoutStyle.webtoon)
                Text("Photos and pages").tag(LayoutStyle.document)
            }
            .pickerStyle(.menu)
            Toggle("Block advertising", systemImage: "hand.raised", isOn: $model.preferences.reader.blocksAds)
        }
    }

    private func statusText(_ status: BrowserModel.Status) -> String {
        status.pending > 0 ? String(localized: "Translating, \(status.pending) left") : ""
    }

    private func openReader(_ browser: BrowserModel) async {
        guard let article = await browser.article(), !article.paragraphs.isEmpty, let url = browser.url else {
            hasNoArticle = true
            return
        }
        reader = WebNovel(article, url: url, browser: BrowserModel(center: model.center, preferences: model.preferences))
    }
}

private struct WebContainer: UIViewRepresentable {
    let webView: WKWebView
    func makeUIView(context: Context) -> WKWebView { webView }
    func updateUIView(_ view: WKWebView, context: Context) {}
}

/// Shares a file that is made at the moment it is asked for.
enum ShareSheetPresenter {
    static func present(_ file: URL) {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard var top = scenes.first(where: { $0.activationState == .foregroundActive })?.keyWindow?.rootViewController else { return }
        while let next = top.presentedViewController { top = next }
        let sheet = UIActivityViewController(activityItems: [file], applicationActivities: nil)
        sheet.popoverPresentationController?.sourceView = top.view
        sheet.popoverPresentationController?.sourceRect = CGRect(x: top.view.bounds.midX, y: 60, width: 0, height: 0)
        top.present(sheet, animated: true)
    }
}
