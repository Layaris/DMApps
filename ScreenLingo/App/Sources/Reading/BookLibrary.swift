import Foundation
import ScreenLingoCore
import ScreenLingoKit
import Observation
import PDFKit
import UIKit

nonisolated struct BookRecord: Codable, Identifiable, Sendable, Hashable {
    enum Kind: String, Codable, Sendable {
        /// Text that flows: EPUB, TXT, Markdown.
        case text
        /// Pages that are pictures: CBZ and PDF.
        case pages
    }

    struct Bookmark: Codable, Identifiable, Sendable, Hashable {
        var id = UUID()
        var place: Place
        var excerpt: String
    }

    /// A chapter and a paragraph in a text, or a page.
    struct Place: Codable, Sendable, Hashable, Comparable {
        var chapter = 0
        var part = 0

        static func < (a: Place, b: Place) -> Bool { (a.chapter, a.part) < (b.chapter, b.part) }
    }

    var id = UUID()
    var title: String
    var author: String?
    var kind: Kind
    /// Name of the file in the folder of the book.
    var file: String
    var language: Language?
    var date = Date.now
    var place = Place()
    /// From 0 to 1.
    var progress = 0.0
    var bookmarks: [Bookmark] = []
    var style: LayoutStyle?
}

@Observable
final class BookLibrary {
    private(set) var books: [BookRecord] = []
    @ObservationIgnored private let store = RecordStore<BookRecord>(
        folder: SharedContainer.folder.appending(path: "Books", directoryHint: .isDirectory)
    )
    @ObservationIgnored private let covers = NSCache<NSString, UIImage>()

    enum ImportError: LocalizedError {
        case unsupported, empty
        var errorDescription: String? {
            switch self {
            case .unsupported: String(localized: "ScreenLingo opens EPUB, CBZ, PDF and text files.")
            case .empty: String(localized: "There is nothing to read in this file.")
            }
        }
    }

    init() { books = store.all().sorted { $0.date > $1.date } }

    func book(_ id: UUID) -> BookRecord? { books.first { $0.id == id } }

    func file(of book: BookRecord) -> URL { store.attachments(book.id).appending(path: book.file) }

    /// Copies a file into the library and returns the book.
    func add(_ url: URL) async throws -> BookRecord {
        let isScoped = url.startAccessingSecurityScopedResource()
        defer { if isScoped { url.stopAccessingSecurityScopedResource() } }
        let title = url.deletingPathExtension().lastPathComponent
        let name = "book.\(url.pathExtension.lowercased())"
        let id = UUID(), folder = store.attachments(id)

        let (record, cover) = try await Task.detached { () -> (BookRecord, Data?) in
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let file = folder.appending(path: name)
            try FileManager.default.copyItem(at: url, to: file)
            do {
                return try Self.describe(file, id: id, title: title)
            } catch {
                try? FileManager.default.removeItem(at: folder)
                throw error
            }
        }.value
        if let cover { try? cover.write(to: folder.appending(path: "cover.jpg")) }
        books.insert(record, at: 0)
        try store.save(record)
        return record
    }

    private nonisolated static func describe(_ file: URL, id: UUID, title: String) throws -> (BookRecord, Data?) {
        func cover(_ image: CGImage?) -> Data? { image.flatMap { PhotoPreparer.jpeg($0, longestSide: 600) } }
        let name = file.lastPathComponent
        switch file.pathExtension {
        case "epub":
            let archive = try ZipArchive(url: file)
            let book = try EPUBReader.book(in: archive, fallbackTitle: title)
            guard !book.chapters.isEmpty else { throw ImportError.empty }
            let image = book.cover.flatMap { try? archive.data(for: $0) }.flatMap(PhotoPreparer().decode)
            return (BookRecord(
                id: id, title: book.title, author: book.author, kind: .text, file: name, language: book.language
            ), cover(image))
        case "txt", "md":
            let text = TextDecoding.string(from: try Data(contentsOf: file))
            let book = PlainTextBook.book(text, title: title)
            guard !book.chapters.isEmpty else { throw ImportError.empty }
            return (BookRecord(id: id, title: title, kind: .text, file: name), nil)
        case "cbz", "zip":
            let archive = try ZipArchive(url: file)
            guard let first = ComicReader.pages(in: archive).first else { throw ImportError.empty }
            let image = (try? archive.data(for: first)).flatMap(PhotoPreparer().decode)
            return (BookRecord(id: id, title: title, kind: .pages, file: name, style: .manga), cover(image))
        case "pdf":
            guard let document = PDFDocument(url: file), let page = document.page(at: 0) else { throw ImportError.empty }
            let image = page.thumbnail(of: CGSize(width: 450, height: 600), for: .cropBox).cgImage
            let known = document.documentAttributes?[PDFDocumentAttribute.titleAttribute] as? String
            return (BookRecord(
                id: id, title: known.flatMap { $0.isEmpty ? nil : $0 } ?? title, kind: .pages, file: name, style: .document
            ), cover(image))
        default: throw ImportError.unsupported
        }
    }

    func update(_ id: UUID, _ change: (inout BookRecord) -> Void) {
        guard let index = books.firstIndex(where: { $0.id == id }) else { return }
        var book = books[index]
        change(&book)
        guard book != books[index] else { return }
        books[index] = book
        try? store.save(book)
    }

    /// Moves a book to the front of the shelf.
    func open(_ id: UUID) {
        update(id) { $0.date = .now }
        books.sort { $0.date > $1.date }
    }

    func delete(_ book: BookRecord) {
        books.removeAll { $0.id == book.id }
        store.delete(book.id)
    }

    func cover(of book: BookRecord) async -> UIImage? {
        let key = book.id.uuidString as NSString
        if let known = covers.object(forKey: key) { return known }
        let file = store.attachments(book.id).appending(path: "cover.jpg")
        guard let image = await UIImage(contentsOfFile: file.path(percentEncoded: false))?.byPreparingForDisplay() else { return nil }
        covers.setObject(image, forKey: key)
        return image
    }

    // MARK: Translated pages

    nonisolated struct TranslatedPage: Codable, Sendable { var blocks: [TranslatedBlock] }

    func pageFile(_ page: Int, of book: BookRecord, target: Language) -> URL {
        store.attachments(book.id).appending(path: "page-\(page)-\(target.code).json")
    }
}
