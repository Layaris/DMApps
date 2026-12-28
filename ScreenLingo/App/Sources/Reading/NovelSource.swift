import Foundation
import ScreenLingoCore
import ScreenLingoKit
import Observation
import UIKit

/// Something read chapter by chapter: a book of the library or a series of web pages.
protocol NovelSource: AnyObject, Observable {
    var title: String { get }
    var language: Language? { get }
    /// Titles of the chapters known so far.
    var chapterTitles: [String] { get }
    /// Whether more chapters may follow the last known one.
    var hasMore: Bool { get }
    var place: BookRecord.Place { get set }
    var bookmarks: [BookRecord.Bookmark] { get set }

    func chapter(_ index: Int) async throws -> BookChapter
    func image(_ path: String) async -> UIImage?
}

@Observable
final class LibraryNovel: NovelSource {
    private let library: BookLibrary
    private let id: UUID
    private let book: Book
    private let archive: ZipArchive?
    @ObservationIgnored private var pending: Task<Void, Never>?

    init(_ record: BookRecord, in library: BookLibrary) async throws {
        self.library = library
        id = record.id
        let file = library.file(of: record)
        (book, archive) = try await Task.detached { () -> (Book, ZipArchive?) in
            if file.pathExtension == "epub" {
                let archive = try ZipArchive(url: file)
                return (try EPUBReader.book(in: archive, fallbackTitle: record.title), archive)
            }
            return (PlainTextBook.book(TextDecoding.string(from: try Data(contentsOf: file)), title: record.title), nil)
        }.value
        place = record.place
    }

    var title: String { book.title }
    var language: Language? { book.language }
    var chapterTitles: [String] { book.chapters.map(\.title) }
    var hasMore: Bool { false }

    var place: BookRecord.Place {
        didSet {
            guard place != oldValue else { return }
            // Scrolling changes the place many times a second; the file is written when it rests.
            pending?.cancel()
            pending = Task {
                try? await Task.sleep(for: .seconds(0.8))
                guard !Task.isCancelled else { return }
                let parts = Double(max(1, book.chapters[place.chapter].parts.count))
                let progress = (Double(place.chapter) + Double(place.part) / parts) / Double(book.chapters.count)
                library.update(id) {
                    $0.place = place
                    $0.progress = progress
                }
            }
        }
    }

    var bookmarks: [BookRecord.Bookmark] {
        get { library.book(id)?.bookmarks ?? [] }
        set { library.update(id) { $0.bookmarks = newValue } }
    }

    func chapter(_ index: Int) async throws -> BookChapter { book.chapters[index] }

    func image(_ path: String) async -> UIImage? {
        guard let archive else { return nil }
        return await Task.detached { (try? archive.data(for: path)).flatMap(UIImage.init(data:)) }.value
    }
}

/// A serial on the web. Each page is a chapter, and its link to the next one leads on.
@Observable
final class WebNovel: NovelSource, Identifiable, Hashable {
    let title: String
    let language: Language?
    var place = BookRecord.Place()
    var bookmarks: [BookRecord.Bookmark] = []
    private var pages: [(title: String, paragraphs: [String], next: URL?)]
    @ObservationIgnored private let browser: BrowserModel

    init(_ article: BrowserModel.Article, url: URL, browser: BrowserModel) {
        title = article.title
        language = article.language.isEmpty ? nil : Language(article.language)
        pages = [(article.title, article.paragraphs, article.next.flatMap { URL(string: $0) })]
        self.browser = browser
    }

    var chapterTitles: [String] { pages.map(\.title) + (hasMore ? [String(localized: "Next page")] : []) }
    var hasMore: Bool { pages.last?.next != nil }

    func chapter(_ index: Int) async throws -> BookChapter {
        while index >= pages.count {
            guard let next = pages.last?.next, let article = await browser.article(at: next), !article.paragraphs.isEmpty else {
                throw TranslationFailure.badResponse
            }
            let following = article.next.flatMap { URL(string: $0) }
            // A page that links back to one already read would go round in circles.
            let isNew = following.map { url in !pages.contains { $0.next == url } } ?? false
            pages.append((article.title, article.paragraphs, isNew ? following : nil))
        }
        let page = pages[index]
        return BookChapter(id: index, title: page.title, parts: page.paragraphs.map(BookPart.paragraph))
    }

    func image(_ path: String) async -> UIImage? { nil }

    nonisolated static func == (a: WebNovel, b: WebNovel) -> Bool { a === b }
    nonisolated func hash(into hasher: inout Hasher) { hasher.combine(ObjectIdentifier(self)) }
}
