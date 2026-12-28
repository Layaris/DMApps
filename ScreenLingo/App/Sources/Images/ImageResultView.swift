import ScreenLingoCore
import ScreenLingoKit
import SwiftUI

struct ImageResultView: View {
    let document: ImageDocument

    @Environment(AppModel.self) private var model
    @State private var view = Mode.translated
    @State private var opened: TranslatedBlock?
    @State private var isShowingKeyPoints = false
    @State private var isShowingMenu = false

    private enum Mode: Hashable { case translated, original, list }

    var body: some View {
        content
            .safeAreaBar(edge: .top) {
                VStack(spacing: 8) {
                    LanguageBar(
                        source: Binding { document.record.source } set: { document.setLanguages(source: $0, target: document.record.target) },
                        target: Binding { document.record.target } set: { document.setLanguages(source: document.record.source, target: $0) }
                    )
                    Picker("View", selection: $view) {
                        Text("Translated").tag(Mode.translated)
                        Text("Original").tag(Mode.original)
                        Text("List").tag(Mode.list)
                    }
                    .pickerStyle(.segmented)
                    if let failure = document.failure { FailureRow(failure: failure).padding(.vertical, 4) }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 8)
            }
            .navigationBarTitleDisplayMode(.inline)
            .navigationTitle(statusTitle)
            .toolbar { tools }
            .toolbar(.hidden, for: .tabBar)
            .sheet(item: $opened) { block in
                LineSheet(source: block.source, translation: block.translation, language: document.record.source)
            }
            .sheet(isPresented: $isShowingKeyPoints) { KeyPointsSheet(document: document) }
            .sheet(isPresented: $isShowingMenu) { MenuView(document: document) }
            .onDisappear { document.close() }
    }

    private var statusTitle: LocalizedStringKey {
        switch document.phase {
        case .preparing: "Preparing…"
        case .reading: "Reading…"
        case .translating: "Translating…"
        case .done: ""
        }
    }

    @ViewBuilder private var content: some View {
        if document.phase == .preparing {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if document.phase == .done, document.record.pages.allSatisfy(\.blocks.isEmpty) {
            ContentUnavailableView(
                "No text found", systemImage: "text.viewfinder",
                description: Text("Try a sharper picture, or choose the language of the text above.")
            )
        } else if view == .list {
            list
        } else {
            ZoomScrollView {
                VStack(spacing: 12) {
                    ForEach(Array(document.images.enumerated()), id: \.offset) { index, image in
                        PageView(
                            image: image, blocks: document.record.pages[index].blocks, isTranslated: view == .translated
                        ) { opened = $0 }
                    }
                }
            }
            .ignoresSafeArea(edges: .bottom)
        }
    }

    private var list: some View {
        List {
            ForEach(Array(document.record.pages.enumerated()), id: \.element.id) { index, page in
                Section {
                    ForEach(page.blocks) { block in
                        Button { opened = block } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(block.translation ?? block.source).written(in: document.record.target)
                                if block.translation != nil {
                                    Text(block.source).font(.footnote).foregroundStyle(.secondary)
                                        .written(in: document.record.source)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                    }
                } header: {
                    if document.record.pages.count > 1 { Text("Page \(index + 1)") }
                }
            }
        }
    }

    @ToolbarContentBuilder private var tools: some ToolbarContent {
        ToolbarItemGroup(placement: .bottomBar) {
            Button("Key points", systemImage: "list.bullet") { isShowingKeyPoints = true }
            Button("Read as a menu", systemImage: "fork.knife") { isShowingMenu = true }
            Spacer()
            ShareLink(items: sharedPages) { page in
                SharePreview(document.record.title, image: Image(decorative: page.image, scale: 1))
            }
            CopyButton(text: document.record.translatedText)
        }
        ToolbarItem {
            Menu("More", systemImage: "ellipsis") {
                Picker("Kind of picture", selection: Binding { document.record.style } set: { document.setStyle($0) }) {
                    Label("Page", systemImage: "doc.text").tag(LayoutStyle.document)
                    Label("App or website", systemImage: "iphone").tag(LayoutStyle.interface)
                    Label("Comic", systemImage: "book.closed").tag(LayoutStyle.manga)
                    Label("Webtoon", systemImage: "scroll").tag(LayoutStyle.webtoon)
                }
                ForEach(document.originals.keys.sorted(), id: \.self) { index in
                    Button("Use the whole photo of page \(index + 1)", systemImage: "arrow.uturn.backward") {
                        document.useOriginal(index)
                    }
                }
                Button("Translate again", systemImage: "arrow.clockwise") { document.retry() }
                Button("Delete", systemImage: "trash", role: .destructive) { model.images.delete(document.record) }
            }
        }
    }

    private var sharedPages: [SharedPage] {
        zip(document.images, document.record.pages).map { SharedPage(image: $0, blocks: $1.blocks) }
    }
}

/// Renders the translated picture only when it is really shared.
nonisolated struct SharedPage: Transferable, @unchecked Sendable {
    let image: CGImage
    let blocks: [TranslatedBlock]

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .jpeg) { page in
            BlockArtist().render(page.image, with: page.blocks).jpegData(compressionQuality: 0.9) ?? Data()
        }
    }
}

/// A picture with its translations painted in place. Every text can be tapped.
private struct PageView: View {
    let image: CGImage
    let blocks: [TranslatedBlock]
    let isTranslated: Bool
    let onTap: (TranslatedBlock) -> Void

    @State private var painted: UIImage?

    var body: some View {
        Image(uiImage: isTranslated ? painted ?? UIImage(cgImage: image) : UIImage(cgImage: image))
            .resizable()
            .aspectRatio(CGFloat(image.width) / CGFloat(image.height), contentMode: .fit)
            .accessibilityHidden(true)
            .overlay {
                GeometryReader { proxy in
                    let scale = proxy.size.width / CGFloat(image.width)
                    ForEach(blocks) { block in
                        Button { onTap(block) } label: { Color.clear.contentShape(.rect) }
                            .frame(width: block.frame.width * scale, height: block.frame.height * scale)
                            .position(x: block.frame.midX * scale, y: block.frame.midY * scale)
                            .accessibilityLabel(isTranslated ? block.translation ?? block.source : block.source)
                    }
                }
            }
            .task(id: blocks) {
                let image = image, blocks = blocks
                painted = await Task.detached { BlockArtist().render(image, with: blocks) }.value
            }
    }
}

struct KeyPointsSheet: View {
    let document: ImageDocument
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                if let points = document.record.keyPoints {
                    List {
                        Section(points.title) {
                            ForEach(points.points, id: \.self) { Text($0) }
                        }
                    }
                } else if let failure = document.failure {
                    FailureRow(failure: failure).padding(20).frame(maxHeight: .infinity, alignment: .top)
                } else {
                    ProgressView()
                }
            }
            .navigationTitle("Key points")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close", systemImage: "xmark") { dismiss() } }
                if let points = document.record.keyPoints {
                    ToolbarItem { CopyButton(text: ([points.title] + points.points.map { "• \($0)" }).joined(separator: "\n")) }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .task { await document.summarize() }
    }
}
