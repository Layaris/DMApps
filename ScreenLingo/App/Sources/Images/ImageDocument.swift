import CoreGraphics
import Foundation
import ScreenLingoCore
import ScreenLingoKit
import Observation
import UIKit

/// The pictures on screen, from the moment they arrive until every text on them is translated.
@Observable
final class ImageDocument: Identifiable, Hashable {
    enum Phase: Equatable { case preparing, reading, translating, done }
    /// Where the pictures come from, which decides how they are read and whether they are kept.
    enum Origin { case camera, library, screenshot }

    let id: UUID
    private(set) var record: ImageRecord
    private(set) var images: [CGImage] = []
    private(set) var phase = Phase.preparing
    private(set) var failure: TranslationFailure?
    /// Pages that were cut out of a photograph, with the photograph.
    private(set) var originals: [Int: CGImage] = [:]
    private(set) var isReadingMenu = false
    private(set) var isSummarizing = false

    @ObservationIgnored private let library: ImageLibrary
    @ObservationIgnored private let center: TranslationCenter
    @ObservationIgnored private var preferences: Preferences
    @ObservationIgnored private let origin: Origin
    @ObservationIgnored private var work: Task<Void, Never>?

    /// Starts with new pictures.
    init(
        _ data: [Data], from origin: Origin, preferences: Preferences, center: TranslationCenter, library: ImageLibrary
    ) {
        let record = ImageRecord(source: preferences.source, target: preferences.target)
        self.record = record
        id = record.id
        self.preferences = preferences
        self.center = center
        self.library = library
        self.origin = origin
        work = Task { await prepare(data) }
    }

    /// Opens pictures translated earlier.
    init(_ record: ImageRecord, preferences: Preferences, center: TranslationCenter, library: ImageLibrary) {
        self.record = record
        id = record.id
        self.preferences = preferences
        self.center = center
        self.library = library
        origin = .library
        work = Task {
            for page in record.pages {
                if let image = await library.image(page, of: record) { images.append(image) }
            }
            phase = .done
        }
    }

    nonisolated static func == (a: ImageDocument, b: ImageDocument) -> Bool { a.id == b.id }
    nonisolated func hash(into hasher: inout Hasher) { hasher.combine(id) }

    func close() { work?.cancel() }

    // MARK: Actions

    func setStyle(_ style: LayoutStyle) {
        guard record.style != style else { return }
        record.style = style
        restart()
    }

    func setLanguages(source: Language?, target: Language) {
        guard (source, target) != (record.source, record.target) else { return }
        record.source = source
        record.target = target
        record.menu = nil
        record.keyPoints = nil
        restart()
    }

    /// Goes back to the whole photograph when the page was cut out wrongly.
    func useOriginal(_ index: Int) {
        guard let original = originals.removeValue(forKey: index) else { return }
        images[index] = original
        record.pages[index] = ImageRecord.Page()
        restart()
    }

    func retry() { restart() }

    func summarize() async {
        guard record.keyPoints == nil, !isSummarizing else { return }
        isSummarizing = true
        defer { isSummarizing = false }
        do {
            record.keyPoints = try await center.assistant().keyPoints(of: record.sourceText)
            keep()
        } catch {
            failure = TranslationFailure(networkError: error)
        }
    }

    func readMenu() async {
        guard record.menu == nil, !isReadingMenu else { return }
        isReadingMenu = true
        defer { isReadingMenu = false }
        do {
            let photos = images.compactMap { PhotoPreparer.jpeg($0) }
            record.menu = try await MenuReader(model: center.textModel())
                .read(photos: photos, text: record.sourceText, target: record.target)
            keep()
        } catch {
            failure = TranslationFailure(networkError: error)
        }
    }

    func setOrder(_ order: Order) {
        record.order = order
        keep()
    }

    // MARK: Work

    /// Stores the pictures, if the reader wants pictures of this kind to be stored.
    private func keep(_ images: [CGImage] = []) {
        let isWanted = origin == .screenshot ? preferences.images.keepsScreenshots : preferences.images.keepsPhotos
        guard isWanted || library.records.contains(where: { $0.id == id }) else { return }
        library.save(record, images: images)
        library.keepNewest(preferences.images.limit)
    }

    private func prepare(_ data: [Data]) async {
        let arePhotos = origin == .camera, isScreenshot = origin == .screenshot
        let screenWidth = Int(DeviceScreen.size.width)
        let result = await Task.detached { () -> (images: [CGImage], originals: [Int: CGImage], isScreen: Bool) in
            let preparer = PhotoPreparer()
            var images = data.compactMap(preparer.decode)
            if isScreenshot { return (images, [:], true) }
            let isScreen = !arePhotos && images.allSatisfy { image in
                image.width == screenWidth || CGFloat(image.height) / CGFloat(image.width) > 1.9
            }
            if let joined = preparer.joined(images) { return ([joined], [:], true) }
            var originals: [Int: CGImage] = [:]
            if !isScreen {
                for index in images.indices {
                    guard let page = await preparer.straightened(images[index]) else { continue }
                    originals[index] = images[index]
                    images[index] = page
                }
            }
            return (images, originals, isScreen)
        }.value
        guard !Task.isCancelled else { return }
        images = result.images
        originals = result.originals
        record.style = result.isScreen ? .interface : .document
        record.pages = images.map { _ in ImageRecord.Page() }
        await run()
    }

    private func restart() {
        work?.cancel()
        work = Task { await run() }
    }

    private func run() async {
        failure = nil
        phase = .reading
        let translator = ImageTranslator(
            recognizer: TextRecognizer(languages: record.source.map { [$0] } ?? []), style: record.style
        )
        for index in images.indices {
            let blocks = (try? await translator.read(images[index])) ?? []
            guard !Task.isCancelled else { return }
            record.pages[index].blocks = blocks
        }
        guard record.pages.contains(where: { !$0.blocks.isEmpty }) else {
            phase = .done
            return
        }
        phase = .translating
        for index in record.pages.indices { await translate(index) }
        guard !Task.isCancelled else { return }
        phase = .done
        keep(images)
    }

    private func translate(_ index: Int) async {
        let segments = record.pages[index].blocks
            .filter { !ScriptProfile($0.source).hasNoLetters }
            .map { Segment(id: $0.id, text: $0.source) }
        guard !segments.isEmpty else { return }
        var request = preferences.request(segments, kind: record.style.textKind, source: record.source)
        request.target = record.target
        for await event in center.translator.events(for: request) {
            guard !Task.isCancelled else { return }
            switch event {
            case .texts(let texts, _):
                for position in record.pages[index].blocks.indices {
                    let id = record.pages[index].blocks[position].id
                    if let text = texts[id] { record.pages[index].blocks[position].translation = text }
                }
            case .detected(let language): record.source = record.source ?? language
            case .failure(let failure, _): self.failure = failure
            }
        }
    }
}

private extension LayoutStyle {
    /// What a picture laid out like this says.
    var textKind: TextKind {
        switch self {
        case .manga, .webtoon: .comic
        case .interface: .screen
        case .document: .article
        }
    }
}
