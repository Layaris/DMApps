import CoreGraphics
import Foundation
import ScreenLingoCore
import ScreenLingoKit
import Observation
import PDFKit
import UIKit

/// Where the pages of a comic or a PDF come from.
nonisolated enum PageSource: @unchecked Sendable {
    case comic(ZipArchive, [String])
    // PDFDocument is only read from, one page at a time.
    case pdf(PDFDocument)

    init(_ file: URL) throws {
        if file.pathExtension == "pdf" {
            guard let document = PDFDocument(url: file) else { throw BookLibrary.ImportError.empty }
            self = .pdf(document)
        } else {
            let archive = try ZipArchive(url: file)
            self = .comic(archive, ComicReader.pages(in: archive))
        }
    }

    var count: Int {
        switch self {
        case .comic(_, let pages): pages.count
        case .pdf(let document): document.pageCount
        }
    }

    func image(at index: Int) -> CGImage? {
        switch self {
        case .comic(let archive, let pages):
            return (try? archive.data(for: pages[index])).flatMap(PhotoPreparer().decode)
        case .pdf(let document):
            guard let page = document.page(at: index) else { return nil }
            let box = page.bounds(for: .cropBox)
            let isSideways = page.rotation % 180 != 0
            let size = isSideways ? CGSize(width: box.height, height: box.width) : box.size
            // Sharp when zoomed in, and enough detail to read footnotes.
            let scale = min(3, 2600 / max(size.width, size.height, 1))
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            format.opaque = true
            let pixels = CGSize(width: size.width * scale, height: size.height * scale)
            return UIGraphicsImageRenderer(size: pixels, format: format).image { context in
                UIColor.white.setFill()
                context.fill(CGRect(origin: .zero, size: pixels))
                context.cgContext.translateBy(x: 0, y: pixels.height)
                context.cgContext.scaleBy(x: scale, y: -scale)
                page.draw(with: .cropBox, to: context.cgContext)
            }.cgImage
        }
    }
}

/// The pages of a comic or a PDF, each translated in place when it is about to be read.
@Observable
final class PagedReaderModel {
    private(set) var count = 0
    private(set) var blocks: [Int: [TranslatedBlock]] = [:]
    private(set) var working: Set<Int> = []
    private(set) var failure: TranslationFailure?
    private(set) var problem: String?
    /// How much of the translated copy has been written.
    private(set) var exportProgress: Double?

    @ObservationIgnored private let library: BookLibrary
    @ObservationIgnored private let id: UUID
    @ObservationIgnored private let bridge: WebBridge
    @ObservationIgnored private var preferences: Preferences
    @ObservationIgnored private var source: PageSource?
    @ObservationIgnored private let images = NSCache<NSNumber, UIImage>()
    @ObservationIgnored private var tasks: [Int: Task<Void, Never>] = [:]

    init(_ id: UUID, library: BookLibrary, center: TranslationCenter, preferences: Preferences) {
        self.id = id
        self.library = library
        self.preferences = preferences
        bridge = WebBridge(center: center, preferences: preferences)
        images.countLimit = 8
    }

    private var book: BookRecord? { library.book(id) }

    func open() async {
        guard source == nil, let book else { return }
        let file = library.file(of: book)
        do {
            let source = try await Task.detached { try PageSource(file) }.value
            self.source = source
            count = source.count
        } catch {
            problem = error.localizedDescription
        }
    }

    func image(at index: Int) async -> UIImage? {
        if let known = images.object(forKey: index as NSNumber) { return known }
        guard let source, index < count else { return nil }
        let image = await Task.detached(priority: .userInitiated) { source.image(at: index).map { UIImage(cgImage: $0) } }.value
        if let image { images.setObject(image, forKey: index as NSNumber) }
        return image
    }

    func apply(_ preferences: Preferences) {
        let isSame = (preferences.target, preferences.source, preferences.engine, preferences.activeGlossary)
            == (self.preferences.target, self.preferences.source, self.preferences.engine, self.preferences.activeGlossary)
        self.preferences = preferences
        guard !isSame else { return }
        forget()
        Task { await bridge.apply(preferences) }
    }

    func setStyle(_ style: LayoutStyle) {
        guard let book, book.style != style else { return }
        library.update(id) { $0.style = style }
        for page in 0..<count { try? FileManager.default.removeItem(at: library.pageFile(page, of: book, target: preferences.target)) }
        forget()
    }

    private func forget() {
        tasks.values.forEach { $0.cancel() }
        tasks = [:]
        blocks = [:]
        working = []
        failure = nil
    }

    /// Translates the page on screen, and the next one so that it is ready.
    func show(_ index: Int) {
        guard count > 0 else { return }
        library.update(id) {
            $0.place = .init(chapter: 0, part: index)
            $0.progress = Double(index + 1) / Double(count)
        }
        // Pages left behind are not worth waiting for.
        for (page, task) in tasks where abs(page - index) > 2 {
            task.cancel()
            tasks[page] = nil
        }
        for page in [index, index + 1] where page < count { translate(page) }
    }

    func retry(_ index: Int) {
        failure = nil
        blocks[index] = nil
        translate(index)
    }

    private func translate(_ index: Int) {
        guard blocks[index] == nil, tasks[index] == nil else { return }
        tasks[index] = Task {
            working.insert(index)
            await work(on: index)
            working.remove(index)
            tasks[index] = nil
        }
    }

    private func work(on index: Int) async {
        guard let book else { return }
        let file = library.pageFile(index, of: book, target: preferences.target)
        if let stored = (try? Data(contentsOf: file)).flatMap({ try? JSONDecoder().decode(BookLibrary.TranslatedPage.self, from: $0) }) {
            blocks[index] = stored.blocks
            return
        }
        guard let image = await image(at: index)?.cgImage else { return }
        do {
            let result = try await bridge.translatedBlocks(of: image, style: book.style ?? .document)
            guard !Task.isCancelled else { return }
            blocks[index] = result
            failure = nil
            if result.isEmpty || result.contains(where: { $0.translation != nil }) {
                try? JSONEncoder().encode(BookLibrary.TranslatedPage(blocks: result)).write(to: file, options: .atomic)
            }
        } catch {
            let problem = TranslationFailure(networkError: error)
            if problem != .cancelled { failure = problem }
        }
    }

    /// Writes every page, translated, into a new PDF.
    func export() async -> URL? {
        guard let source, let book, exportProgress == nil else { return nil }
        exportProgress = 0
        defer { exportProgress = nil }
        let url = URL.temporaryDirectory.appending(path: "\(book.title.replacing("/", with: " ").prefix(80)) (\(preferences.target.code)).pdf")
        guard let context = CGContext(url as CFURL, mediaBox: nil, nil) else { return nil }
        for index in 0..<source.count {
            if blocks[index] == nil { await work(on: index) }
            guard failure == nil, !Task.isCancelled else { return nil }
            let blocks = blocks[index] ?? []
            let page = await Task.detached { source.image(at: index).map { BlockArtist().render($0, with: blocks) } }.value
            guard let image = page?.jpegData(compressionQuality: 0.85).flatMap(UIImage.init(data:))?.cgImage else { continue }
            var box = CGRect(x: 0, y: 0, width: CGFloat(image.width) / 2, height: CGFloat(image.height) / 2)
            context.beginPage(mediaBox: &box)
            context.draw(image, in: box)
            context.endPage()
            exportProgress = Double(index + 1) / Double(source.count)
        }
        context.closePDF()
        return url
    }
}
