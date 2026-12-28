import ScreenLingoCore
import ScreenLingoKit
import SwiftUI

/// Reads comics and PDFs page by page or in one long strip.
struct PagedReader: View {
    let id: UUID

    @Environment(AppModel.self) private var app
    @State private var model: PagedReaderModel?
    @State private var page = 0
    @State private var showsOriginal = false
    @State private var showsControls = true
    @State private var opened: TranslatedBlock?
    @State private var isChoosingPage = false

    private var book: BookRecord? { app.books.book(id) }
    private var isStrip: Bool { book?.style == .webtoon }
    private var isRightToLeft: Bool { book?.style == .manga }

    var body: some View {
        Group {
            if let problem = model?.problem {
                ContentUnavailableView(problem, systemImage: "book.closed")
            } else if let model, model.count > 0 {
                pages(model)
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(Color(.systemBackground).ignoresSafeArea())
        .navigationTitle(book?.title ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { if let model, let book { tools(model, book) } }
        .toolbar(showsControls ? .visible : .hidden, for: .navigationBar, .bottomBar)
        .toolbar(.hidden, for: .tabBar)
        .statusBarHidden(!showsControls)
        .persistentSystemOverlays(showsControls ? .automatic : .hidden)
        .task {
            guard model == nil else { return }
            let model = PagedReaderModel(id, library: app.books, center: app.center, preferences: app.preferences)
            self.model = model
            page = book?.place.part ?? 0
            await model.open()
            model.show(page)
        }
        .onChange(of: page) { _, page in model?.show(page) }
        .onChange(of: book?.style) { model?.show(page) }
        .onChange(of: app.preferences) { _, preferences in
            model?.apply(preferences)
            model?.show(page)
        }
        .onDisappear { Task { await app.center.cache.save() } }
        .sheet(item: $opened) { LineSheet(source: $0.source, translation: $0.translation, language: app.preferences.source) }
        .sheet(isPresented: $isChoosingPage) { if let model { PagePicker(count: model.count, page: $page) } }
    }

    @ViewBuilder private func pages(_ model: PagedReaderModel) -> some View {
        if isStrip {
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(0..<model.count, id: \.self) { index in
                        ComicPage(index: index, model: model, showsOriginal: showsOriginal) { opened = $0 }
                    }
                }
                .scrollTargetLayout()
                .frame(maxWidth: 820)
                .frame(maxWidth: .infinity)
            }
            .scrollPosition(id: Binding { page } set: { page = $0 ?? page }, anchor: .top)
            .onTapGesture { withAnimation { showsControls.toggle() } }
        } else {
            TabView(selection: $page) {
                ForEach(0..<model.count, id: \.self) { index in
                    ZoomScrollView { ComicPage(index: index, model: model, showsOriginal: showsOriginal) { opened = $0 } }
                        .tag(index)
                        .environment(\.layoutDirection, .leftToRight)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .environment(\.layoutDirection, isRightToLeft ? .rightToLeft : .leftToRight)
            .simultaneousGesture(TapGesture().onEnded { withAnimation { showsControls.toggle() } })
        }
    }

    @ToolbarContentBuilder private func tools(_ model: PagedReaderModel, _ book: BookRecord) -> some ToolbarContent {
        ToolbarItemGroup(placement: .bottomBar) {
            Button(showsOriginal ? "Show the translation" : "Show the original", systemImage: showsOriginal ? "character.bubble.fill" : "character.bubble") {
                showsOriginal.toggle()
            }
            Spacer()
            Button { isChoosingPage = true } label: {
                Text("\(page + 1) of \(model.count)").monospacedDigit().font(.subheadline.weight(.medium))
            }
            .accessibilityLabel("Page \(page + 1) of \(model.count)")
            Spacer()
            let bookmark = book.bookmarks.first { $0.place.part == page }
            Button(bookmark == nil ? "Bookmark" : "Remove the bookmark", systemImage: bookmark == nil ? "bookmark" : "bookmark.fill") {
                app.books.update(id) { book in
                    if let bookmark { book.bookmarks.removeAll { $0.id == bookmark.id } } else {
                        book.bookmarks.append(.init(place: .init(part: page), excerpt: ""))
                    }
                }
            }
        }
        ToolbarItem {
            Menu("More", systemImage: "ellipsis") {
                Picker("Layout", selection: Binding { book.style ?? .document } set: { model.setStyle($0) }) {
                    Label("Manga, from the right", systemImage: "arrow.left").tag(LayoutStyle.manga)
                    Label("Webtoon, one long strip", systemImage: "arrow.down").tag(LayoutStyle.webtoon)
                    Label("Document", systemImage: "doc.text").tag(LayoutStyle.document)
                }
                if !book.bookmarks.isEmpty {
                    Menu("Bookmarks", systemImage: "bookmark") {
                        ForEach(book.bookmarks.sorted { $0.place < $1.place }) { bookmark in
                            Button("Page \(bookmark.place.part + 1)") { page = bookmark.place.part }
                        }
                    }
                }
                Button("Translate this page again", systemImage: "arrow.clockwise") { model.retry(page) }
                Button("Export a translated PDF", systemImage: "doc.richtext") {
                    Task { if let file = await model.export() { ShareSheetPresenter.present(file) } }
                }
                .disabled(model.exportProgress != nil)
            }
        }
        if let progress = model.exportProgress {
            ToolbarItem(placement: .principal) {
                ProgressView(value: progress) { Text("Writing the PDF").font(.footnote) }.tint(.primary).frame(width: 160)
            }
        }
    }
}

private struct ComicPage: View {
    let index: Int
    let model: PagedReaderModel
    let showsOriginal: Bool
    let onTap: (TranslatedBlock) -> Void

    @State private var image: UIImage?
    @State private var painted: UIImage?

    var body: some View {
        let blocks = model.blocks[index] ?? []
        VStack(spacing: 0) {
            if let image {
                Image(uiImage: showsOriginal ? image : painted ?? image)
                    .resizable()
                    .aspectRatio(image.size.width / image.size.height, contentMode: .fit)
                    .overlay {
                        GeometryReader { proxy in
                            let scale = proxy.size.width / image.size.width
                            ForEach(blocks) { block in
                                Button { onTap(block) } label: { Color.clear.contentShape(.rect) }
                                    .frame(width: block.frame.width * scale, height: block.frame.height * scale)
                                    .position(x: block.frame.midX * scale, y: block.frame.midY * scale)
                                    .accessibilityLabel(showsOriginal ? block.source : block.translation ?? block.source)
                            }
                        }
                    }
                    .overlay(alignment: .top) {
                        if model.working.contains(index) {
                            ProgressView().padding(10).background(.regularMaterial, in: .circle).padding(.top, 12)
                        }
                    }
            } else {
                Color.clear.aspectRatio(0.7, contentMode: .fit).overlay { ProgressView() }
            }
            if let failure = model.failure, blocks.isEmpty { FailureRow(failure: failure).padding(20) }
        }
        .task { image = await model.image(at: index) }
        .task(id: Key(blocks: blocks, hasImage: image != nil)) {
            guard let picture = image?.cgImage, !blocks.isEmpty else {
                painted = nil
                return
            }
            painted = await Task.detached { BlockArtist().render(picture, with: blocks) }.value
        }
    }

    private struct Key: Equatable { var blocks: [TranslatedBlock]; var hasImage: Bool }
}

private struct PagePicker: View {
    let count: Int
    @Binding var page: Int
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 18) {
            Text("Page \(page + 1)").font(.title2.weight(.semibold)).monospacedDigit()
            if count > 1 {
                Slider(value: Binding { Double(page) } set: { page = Int($0.rounded()) }, in: 0...Double(count - 1), step: 1)
                    .tint(.primary)
                    .accessibilityLabel("Page")
            }
            Button("Done") { dismiss() }.buttonStyle(.quiet)
        }
        .padding(24)
        .presentationDetents([.height(220)])
    }
}
