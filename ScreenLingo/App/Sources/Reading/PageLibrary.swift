import Foundation
import ScreenLingoCore
import ScreenLingoKit
import Observation

nonisolated struct PageRecord: Codable, Identifiable, Sendable, Hashable {
    var id = UUID()
    var url: URL
    var title: String
    var date = Date.now
    var isSaved = false
}

/// Pages that were saved, and the last ones visited.
@Observable
final class PageLibrary {
    static let shared = PageLibrary()

    private(set) var pages: [PageRecord]
    @ObservationIgnored private let store = RecordStore<PageRecord>(
        folder: SharedContainer.folder.appending(path: "Pages", directoryHint: .isDirectory)
    )

    init() { pages = store.all().sorted { $0.date > $1.date } }

    func isSaved(_ url: URL?) -> Bool { pages.contains { $0.url == url && $0.isSaved } }

    func visit(_ url: URL, title: String) {
        guard url.scheme?.hasPrefix("http") == true else { return }
        var page = pages.first { $0.url == url } ?? PageRecord(url: url, title: title)
        page.title = title.isEmpty ? url.host() ?? url.absoluteString : title
        page.date = .now
        put(page)
        pages.filter { !$0.isSaved }.dropFirst(30).forEach(delete)
    }

    func toggleSaved(_ url: URL) {
        guard var page = pages.first(where: { $0.url == url }) else { return }
        page.isSaved.toggle()
        put(page)
    }

    func delete(_ page: PageRecord) {
        pages.removeAll { $0.id == page.id }
        store.delete(page.id)
    }

    private func put(_ page: PageRecord) {
        pages.removeAll { $0.id == page.id }
        pages.insert(page, at: 0)
        try? store.save(page)
    }
}
