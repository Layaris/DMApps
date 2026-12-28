import CoreGraphics
import Foundation
import ScreenLingoCore
import ScreenLingoKit
import Observation
import UIKit

/// One or more pictures translated together.
nonisolated struct ImageRecord: Codable, Identifiable, Sendable, Hashable {
    struct Page: Codable, Sendable, Hashable, Identifiable {
        var id = UUID()
        var blocks: [TranslatedBlock] = []
        var fileName: String { "\(id.uuidString).jpg" }
    }

    var id = UUID()
    var date = Date.now
    var pages: [Page] = []
    var source: Language?
    var target: Language
    var style = LayoutStyle.document
    var keyPoints: KeyPoints?
    var menu: RestaurantMenu?
    var order = Order()

    var title: String {
        if let title = keyPoints?.title, !title.isEmpty { return title }
        let blocks = pages.flatMap(\.blocks)
        let largest = blocks.max { $0.glyphSize < $1.glyphSize }
        return largest.map { $0.translation ?? $0.source } ?? String(localized: "No text")
    }

    var sourceText: String { pages.map { $0.blocks.map(\.source).joined(separator: "\n") }.joined(separator: "\n\n") }
    var translatedText: String {
        pages.map { $0.blocks.map { $0.translation ?? $0.source }.joined(separator: "\n") }.joined(separator: "\n\n")
    }
}

/// The pictures translated so far, newest first.
@Observable
final class ImageLibrary {
    private(set) var records: [ImageRecord] = []
    @ObservationIgnored let store = RecordStore<ImageRecord>(
        folder: SharedContainer.folder.appending(path: "Images", directoryHint: .isDirectory)
    )
    @ObservationIgnored private let thumbnails = NSCache<NSString, UIImage>()

    init() {
        let store = store
        Task {
            let stored = await Task.detached { store.all() }.value
            // A picture opened from another app may be here before the others were read.
            let known = Set(records.map(\.id))
            records = (records + stored.filter { !known.contains($0.id) }).sorted { $0.date > $1.date }
        }
    }

    func save(_ record: ImageRecord, images: [CGImage] = []) {
        // The list asks for the thumbnail at once, when the file may not be written yet.
        if let page = record.pages.first, let image = images.first {
            thumbnails.setObject(Self.reduced(UIImage(cgImage: image)), forKey: page.fileName as NSString)
        }
        if let index = records.firstIndex(where: { $0.id == record.id }) {
            records[index] = record
        } else {
            records.insert(record, at: 0)
        }
        let store = store
        Task.detached {
            try? store.save(record)
            let folder = store.attachments(record.id)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            for (page, image) in zip(record.pages, images) {
                let data = PhotoPreparer.jpeg(image, longestSide: max(image.width, image.height), quality: 0.85)
                try? data?.write(to: folder.appending(path: page.fileName))
            }
        }
    }

    /// Deletes the oldest ones beyond the limit.
    func keepNewest(_ limit: Int?) {
        guard let limit else { return }
        records.dropFirst(limit).forEach(delete)
    }

    func delete(_ record: ImageRecord) {
        records.removeAll { $0.id == record.id }
        store.delete(record.id)
    }

    func image(_ page: ImageRecord.Page, of record: ImageRecord) async -> CGImage? {
        let file = store.attachments(record.id).appending(path: page.fileName)
        return await Task.detached {
            (try? Data(contentsOf: file)).flatMap { UIImage(data: $0)?.cgImage }
        }.value
    }

    func thumbnail(of record: ImageRecord) async -> UIImage? {
        guard let page = record.pages.first else { return nil }
        let key = page.fileName as NSString
        if let known = thumbnails.object(forKey: key) { return known }
        let file = store.attachments(record.id).appending(path: page.fileName)
        let image = await Task.detached {
            UIImage(contentsOfFile: file.path(percentEncoded: false)).map(Self.reduced)
        }.value
        if let image { thumbnails.setObject(image, forKey: key) }
        return image
    }

    private nonisolated static func reduced(_ image: UIImage) -> UIImage {
        let scale = min(1, 180 / min(image.size.width, image.size.height))
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        return image.preparingThumbnail(of: size) ?? image
    }
}
