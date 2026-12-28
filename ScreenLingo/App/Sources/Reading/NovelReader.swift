import ScreenLingoCore
import ScreenLingoKit
import SwiftUI

struct NovelReader: View {
    let source: any NovelSource

    @Environment(AppModel.self) private var app
    @Environment(\.colorScheme) private var systemScheme
    @State private var model: NovelReaderModel?
    @State private var position = ScrollPosition(idType: Int.self)
    @State private var sheet: Sheet?
    @State private var opened: Opened?
    @State private var isCollecting = false

    private enum Sheet: Identifiable { case contents, appearance; var id: Self { self } }
    private struct Opened: Identifiable { var id: Int; var source: String; var translation: String? }

    init(source: any NovelSource) { self.source = source }

    var body: some View {
        let options = app.preferences.reader
        Group {
            if let model { page(model, options) } else { Color.clear }
        }
        .background(options.theme.paper.ignoresSafeArea())
        .environment(\.colorScheme, options.theme.scheme ?? systemScheme)
        .toolbarColorScheme(options.theme.scheme, for: .navigationBar, .bottomBar)
        .toolbar(.hidden, for: .tabBar)
        .task {
            guard model == nil else { return }
            let model = NovelReaderModel(source: source, center: app.center, preferences: app.preferences)
            self.model = model
            let place = source.place
            await model.open(place.chapter, at: place.part)
            position.scrollTo(id: place.part, anchor: .top)
        }
        .onChange(of: app.preferences) { _, preferences in model?.apply(preferences) }
        .onDisappear {
            model?.stopSpeaking()
            Task { await app.center.cache.save() }
        }
    }

    private func page(_ model: NovelReaderModel, _ options: Preferences.Reader) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 18 * options.textScale) {
                if let chapter = model.chapter {
                    ForEach(chapter.parts.indices, id: \.self) { index in
                        part(chapter.parts[index], at: index, model, options)
                            .onAppear { model.reach(index) }
                    }
                    if let failure = model.failure {
                        FailureRow(failure: failure)
                        Button("Try again") { model.retry() }.buttonStyle(.quiet)
                    }
                    if model.canGoForward {
                        Button("Next chapter") { go(to: source.place.chapter + 1) }
                            .buttonStyle(.quiet).padding(.top, 24)
                    }
                } else if let problem = model.problem {
                    ContentUnavailableView {
                        Label(problem, systemImage: "text.page.slash")
                    } actions: {
                        Button("Try again") { go(to: source.place.chapter) }
                    }
                } else {
                    ProgressView().frame(maxWidth: .infinity).padding(.top, 120)
                }
            }
            .scrollTargetLayout()
            .padding(.horizontal, 24).padding(.vertical, 20)
            .frame(maxWidth: 720)
            .frame(maxWidth: .infinity)
        }
        .scrollPosition($position, anchor: .top)
        .onChange(of: position.viewID(type: Int.self)) { _, part in
            if let part, model.spoken == nil, model.chapter != nil { source.place.part = part }
        }
        .onChange(of: model.spoken) { _, part in
            if let part { withAnimation(.smooth) { position.scrollTo(id: part, anchor: .center) } }
        }
        .navigationTitle(model.chapter?.title ?? source.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { tools(model) }
        .sheet(item: $sheet) { sheet in
            switch sheet {
            case .contents: ContentsView(source: source) { go(to: $0.chapter, at: $0.part) }
            case .appearance: ReaderAppearance()
            }
        }
        .sheet(item: $opened) { LineSheet(source: $0.source, translation: $0.translation, language: source.language) }
    }

    @ViewBuilder
    private func part(_ part: BookPart, at index: Int, _ model: NovelReaderModel, _ options: Preferences.Reader) -> some View {
        switch part {
        case .image(let path): BookImage(path: path, source: source)
        case .heading(let text), .paragraph(let text):
            let isHeading = if case .heading = part { true } else { false }
            let translation = model.translations[index]
            VStack(alignment: .leading, spacing: 6) {
                Text(translation ?? text)
                    .font(options.font.font(size: (isHeading ? 26 : 19) * options.textScale, weight: isHeading ? .bold : .regular))
                    .lineSpacing(6 * options.textScale)
                    .opacity(translation == nil ? 0.45 : 1)
                    .written(in: translation == nil ? source.language : app.preferences.target)
                    .background(model.spoken == index ? AnyShapeStyle(.marker.opacity(0.35)) : AnyShapeStyle(.clear))
                if options.showsOriginal, translation != nil {
                    Text(text).font(options.font.font(size: 15 * options.textScale)).foregroundStyle(.secondary)
                        .written(in: source.language)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(.rect)
            .onTapGesture { opened = Opened(id: index, source: text, translation: translation) }
            .accessibilityAddTraits(isHeading ? .isHeader : [])
        }
    }

    @ToolbarContentBuilder private func tools(_ model: NovelReaderModel) -> some ToolbarContent {
        ToolbarItemGroup(placement: .bottomBar) {
            Button("Contents", systemImage: "list.bullet") { sheet = .contents }
            Button(isBookmarked ? "Remove the bookmark" : "Bookmark", systemImage: isBookmarked ? "bookmark.fill" : "bookmark") {
                toggleBookmark(model)
            }
            Spacer()
            Button(model.spoken == nil ? "Read aloud" : "Stop reading", systemImage: model.spoken == nil ? "speaker.wave.2" : "stop.fill") {
                model.toggleSpeaking()
            }
            Button("Appearance", systemImage: "textformat.size") { sheet = .appearance }
        }
        ToolbarItem {
            Menu("Story", systemImage: "character.book.closed") {
                @Bindable var app = app
                Picker("Glossary", selection: $app.preferences.activeGlossary) {
                    Text("No glossary").tag(UUID?.none)
                    ForEach(app.preferences.glossaries) { Text($0.name).tag(UUID?.some($0.id)) }
                }
                Button("Collect the names in this chapter", systemImage: "text.badge.plus") { collect(model) }
                    .disabled(isCollecting)
            }
        }
    }

    private var isBookmarked: Bool { source.bookmarks.contains { $0.place == source.place } }

    private func toggleBookmark(_ model: NovelReaderModel) {
        if isBookmarked {
            source.bookmarks.removeAll { $0.place == source.place }
        } else {
            let part = source.place.part
            let text = model.translations[part] ?? model.chapter?.parts[safe: part]?.text ?? model.chapter?.title ?? ""
            source.bookmarks.append(.init(place: source.place, excerpt: String(text.prefix(140))))
        }
    }

    private func go(to chapter: Int, at part: Int = 0) {
        Task {
            await model?.open(chapter, at: part)
            position.scrollTo(id: part, anchor: .top)
        }
    }

    /// Adds the terms to the glossary in use, or to a new one named after the book.
    private func collect(_ model: NovelReaderModel) {
        isCollecting = true
        Task {
            defer { isCollecting = false }
            guard let found = try? await model.collectTerms(), !found.entries.isEmpty else { return }
            if let index = app.preferences.glossaries.firstIndex(where: { $0.id == app.preferences.activeGlossary }) {
                // What the reader decided earlier stays.
                let known = Set(app.preferences.glossaries[index].glossary.entries.map(\.source))
                app.preferences.glossaries[index].glossary.entries += found.entries.filter { !known.contains($0.source) }
            } else {
                let glossary = NamedGlossary(name: source.title, glossary: found)
                app.preferences.glossaries.append(glossary)
                app.preferences.activeGlossary = glossary.id
            }
        }
    }
}

extension Collection {
    subscript(safe index: Index) -> Element? { indices.contains(index) ? self[index] : nil }
}

private struct BookImage: View {
    let path: String
    let source: any NovelSource
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFit().clipShape(.rect(cornerRadius: 6))
            } else {
                Color.clear.frame(height: 120)
            }
        }
        .frame(maxWidth: .infinity)
        .task { image = await source.image(path) }
        .accessibilityLabel("Illustration")
    }
}

private struct ContentsView: View {
    let source: any NovelSource
    let onOpen: (BookRecord.Place) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                List {
                    if !source.bookmarks.isEmpty {
                        Section("Bookmarks") {
                            ForEach(source.bookmarks.sorted { $0.place < $1.place }) { bookmark in
                                Button { open(bookmark.place) } label: {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(bookmark.excerpt).lineLimit(2)
                                        Text(source.chapterTitles[safe: bookmark.place.chapter] ?? "")
                                            .font(.footnote).foregroundStyle(.secondary)
                                    }
                                }
                                .swipeActions {
                                    Button("Delete", systemImage: "trash", role: .destructive) {
                                        source.bookmarks.removeAll { $0.id == bookmark.id }
                                    }
                                }
                            }
                        }
                    }
                    Section("Chapters") {
                        ForEach(source.chapterTitles.indices, id: \.self) { index in
                            Button { open(.init(chapter: index)) } label: {
                                HStack {
                                    Text(source.chapterTitles[index]).lineLimit(2)
                                    Spacer()
                                    if index == source.place.chapter {
                                        Image(systemName: "bookmark.fill").font(.footnote).accessibilityLabel("You are here")
                                    }
                                }
                                .contentShape(.rect)
                            }
                            .id(index)
                        }
                    }
                }
                .onAppear { proxy.scrollTo(source.place.chapter, anchor: .center) }
            }
            .buttonStyle(.plain)
            .navigationTitle(source.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close", systemImage: "xmark") { dismiss() } } }
        }
    }

    private func open(_ place: BookRecord.Place) {
        dismiss()
        onOpen(place)
    }
}

struct ReaderAppearance: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        Form {
            SizeSlider(title: "Text size", value: $model.preferences.reader.textScale, range: 0.7...2)
            Picker("Typeface", selection: $model.preferences.reader.font) {
                Text("Serif").tag(Preferences.Reader.Font.serif)
                Text("Sans serif").tag(Preferences.Reader.Font.system)
                Text("Rounded").tag(Preferences.Reader.Font.rounded)
            }
            Picker("Paper", selection: $model.preferences.reader.theme) {
                Text("Like the iPhone").tag(Preferences.Reader.Theme.automatic)
                Text("Light").tag(Preferences.Reader.Theme.paper)
                Text("Dark").tag(Preferences.Reader.Theme.night)
            }
            Toggle("Show the original", isOn: $model.preferences.reader.showsOriginal).tint(.marker)
        }
        .presentationDetents([.height(320), .medium])
    }
}

private extension Preferences.Reader.Font {
    func font(size: CGFloat, weight: Font.Weight = .regular) -> Font {
        switch self {
        case .system: .system(size: size, weight: weight)
        case .serif: .system(size: size, weight: weight, design: .serif)
        case .rounded: .system(size: size, weight: weight, design: .rounded)
        }
    }
}

extension Preferences.Reader.Theme {
    var scheme: ColorScheme? {
        switch self {
        case .automatic: nil
        case .paper: .light
        case .night: .dark
        }
    }

    var paper: Color {
        switch self {
        case .automatic: Color(.systemBackground)
        case .paper: .white
        case .night: .black
        }
    }
}
