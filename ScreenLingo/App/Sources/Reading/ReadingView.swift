import ScreenLingoCore
import ScreenLingoKit
import SwiftUI
import UniformTypeIdentifiers

struct ReadingView: View {
    @Environment(AppModel.self) private var model
    @State private var path: [Destination] = []
    @State private var address = ""
    @State private var isImporting = false
    @State private var isAdding = false
    @State private var problem: String?
    private let pages = PageLibrary.shared

    enum Destination: Hashable { case page(URL), book(UUID) }

    var body: some View {
        @Bindable var model = model
        NavigationStack(path: $path) {
            List {
                Section {
                    TextField("Address or search", text: $address)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .keyboardType(.webSearch).submitLabel(.go)
                        .onSubmit {
                            guard !address.isEmpty else { return }
                            path = [.page(BrowserModel.address(address))]
                            address = ""
                        }
                    LanguageBar(source: $model.preferences.source, target: $model.preferences.target).listRowInsets(.init())
                } header: {
                    Text("Web")
                } footer: {
                    Text("Pages open with the translation next to the original or in its place. ScreenLingo also works inside Safari: turn on its extension in the Settings of the iPhone.")
                }
                shelf
                saved
                recent
            }
            .listSectionSpacing(20)
            .navigationTitle("Read")
            .toolbar { SettingsButton() }
            .navigationDestination(for: Destination.self) { destination in
                switch destination {
                case .page(let url): BrowserView(start: url)
                case .book(let id): BookView(id: id)
                }
            }
        }
        .fileImporter(isPresented: $isImporting, allowedContentTypes: Self.readable, allowsMultipleSelection: true) { result in
            add((try? result.get()) ?? [])
        }
        .onChange(of: model.incoming, initial: true) { _, incoming in
            switch incoming {
            case .page(let url):
                model.incoming = nil
                path = [.page(url)]
            case .book(let url):
                model.incoming = nil
                add([url])
            default: break
            }
        }
        .alert(problem: $problem)
    }

    private static let readable: [UTType] = [.epub, .pdf, .plainText, .zip] + [UTType(filenameExtension: "cbz")].compactMap(\.self)

    private var shelf: some View {
        Section("Books") {
            if !model.books.books.isEmpty {
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: 16) {
                        ForEach(model.books.books) { book in
                            Button {
                                model.books.open(book.id)
                                path.append(.book(book.id))
                            } label: { CoverView(book: book) }
                            .buttonStyle(.plain)
                            .contextMenu {
                                Button("Delete", systemImage: "trash", role: .destructive) { model.books.delete(book) }
                            }
                        }
                    }
                    .padding(.horizontal, 20)
                }
                .scrollIndicators(.hidden)
                .listRowInsets(.init(top: 14, leading: 0, bottom: 14, trailing: 0))
            }
            Button { isImporting = true } label: {
                HStack(spacing: 14) {
                    Image(systemName: "plus").frame(width: 28).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Add a book")
                        Text("EPUB, CBZ, PDF or text").font(.footnote).foregroundStyle(.secondary)
                    }
                    if isAdding { Spacer(); ProgressView() }
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .disabled(isAdding)
        }
    }

    @ViewBuilder private var saved: some View {
        let saved = pages.pages.filter(\.isSaved)
        if !saved.isEmpty { Section("Saved pages") { rows(saved) } }
    }

    @ViewBuilder private var recent: some View {
        let recent = pages.pages.filter { !$0.isSaved }
        if !recent.isEmpty { Section("Recent pages") { rows(Array(recent.prefix(10))) } }
    }

    private func rows(_ pages: [PageRecord]) -> some View {
        ForEach(pages) { page in
            NavigationLink(value: Destination.page(page.url)) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(page.title).lineLimit(1)
                    Text(page.url.host() ?? "").font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                }
            }
        }
        .onDelete { offsets in offsets.map { pages[$0] }.forEach(self.pages.delete) }
    }

    private func add(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        isAdding = true
        Task {
            defer { isAdding = false }
            for url in urls {
                do {
                    let book = try await model.books.add(url)
                    if urls.count == 1 { path = [.book(book.id)] }
                } catch {
                    problem = error.localizedDescription
                }
            }
        }
    }
}

private struct CoverView: View {
    let book: BookRecord
    @Environment(AppModel.self) private var model
    @State private var cover: UIImage?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Rectangle().fill(.fill.tertiary)
                .overlay {
                    if let cover {
                        Image(uiImage: cover).resizable().scaledToFill()
                    } else {
                        Text(book.title).font(.system(.subheadline, design: .serif, weight: .semibold))
                            .multilineTextAlignment(.center).padding(10)
                    }
                }
                .frame(width: 104, height: 152)
                .clipShape(.rect(cornerRadius: 6, style: .continuous))
                .overlay { RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(.separator, lineWidth: 0.5) }
            Text(book.title).font(.footnote.weight(.medium)).lineLimit(2, reservesSpace: true)
            ProgressView(value: book.progress).tint(.primary).accessibilityLabel("Progress")
        }
        .frame(width: 104)
        .task { cover = await model.books.cover(of: book) }
    }
}

/// Opens a book in the reader that suits it.
private struct BookView: View {
    let id: UUID
    @Environment(AppModel.self) private var model
    @State private var novel: LibraryNovel?
    @State private var problem: String?

    var body: some View {
        if let book = model.books.book(id) {
            switch book.kind {
            case .pages: PagedReader(id: id)
            case .text:
                if let novel { NovelReader(source: novel) } else if let problem {
                    ContentUnavailableView("This book does not open", systemImage: "book.closed", description: Text(problem))
                } else {
                    ProgressView().task {
                        do { novel = try await LibraryNovel(book, in: model.books) } catch { problem = error.localizedDescription }
                    }
                }
            }
        }
    }
}
