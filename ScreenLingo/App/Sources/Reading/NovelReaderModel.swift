import Foundation
import ScreenLingoCore
import ScreenLingoKit
import Observation

/// The chapter on screen and its translation, which stays a little ahead of the reader.
@Observable
final class NovelReaderModel {
    let source: any NovelSource
    private(set) var chapter: BookChapter?
    private(set) var translations: [Int: String] = [:]
    private(set) var failure: TranslationFailure?
    private(set) var problem: String?
    /// The paragraph being read aloud.
    private(set) var spoken: Int?

    @ObservationIgnored private let center: TranslationCenter
    @ObservationIgnored private var preferences: Preferences
    @ObservationIgnored private var requested: Set<Int> = []
    @ObservationIgnored private var tasks: [Task<Void, Never>] = []
    /// How often in a row a failed translation was asked for again.
    @ObservationIgnored private var repeats = 0
    @ObservationIgnored private var isRepeating = false

    private static let group = 12
    private static let mostRepeats = 3

    init(source: any NovelSource, center: TranslationCenter, preferences: Preferences) {
        self.source = source
        self.center = center
        self.preferences = preferences
    }

    var canGoForward: Bool { source.place.chapter + 1 < source.chapterTitles.count }

    func open(_ index: Int, at part: Int = 0) async {
        stopSpeaking()
        forgetTranslations()
        problem = nil
        chapter = nil
        do {
            chapter = try await source.chapter(index)
            source.place = .init(chapter: index, part: part)
            reach(part)
        } catch {
            problem = String(localized: "This chapter could not be loaded.")
        }
    }

    func apply(_ preferences: Preferences) {
        let old = self.preferences
        self.preferences = preferences
        let isSame = (old.target, old.engine, old.tone, old.activeGlossary) ==
            (preferences.target, preferences.engine, preferences.tone, preferences.activeGlossary)
            && old.glossaries == preferences.glossaries
        guard !isSame else { return }
        forgetTranslations()
        reach(source.place.part)
    }

    func retry() {
        failure = nil
        requested = Set(translations.keys)
        reach(source.place.part)
    }

    /// Called as paragraphs come into view: has them and the next ones translated.
    func reach(_ part: Int) {
        guard let chapter else { return }
        let end = min(chapter.parts.count, part + Self.group * 2)
        let open = (max(0, part - 2)..<max(end, 0)).filter { !requested.contains($0) && chapter.parts[$0].text != nil }
        guard let first = open.first, first <= part + Self.group || part == 0 else { return }
        requested.formUnion(open)
        for start in stride(from: 0, to: open.count, by: Self.group) {
            let group = open[start..<min(start + Self.group, open.count)]
            tasks.append(Task { await translate(Array(group), of: chapter) })
        }
    }

    private func translate(_ parts: [Int], of chapter: BookChapter) async {
        let segments = parts.compactMap { part in chapter.parts[part].text.map { Segment(id: part, text: $0) } }
        let recent = ((parts.first ?? 0) - 3..<(parts.first ?? 0)).compactMap { part -> TranslatedPair? in
            guard part >= 0, let text = chapter.parts[part].text, let translation = translations[part] else { return nil }
            return TranslatedPair(source: text, target: translation)
        }
        let request = preferences.request(
            segments, kind: .novel, source: preferences.source ?? source.language, recent: recent
        )
        for await event in center.translator.events(for: request) {
            guard !Task.isCancelled else { return }
            switch event {
            case .texts(let texts, _):
                translations.merge(texts) { $1 }
                repeats = 0
            case .failure(let failure, _): self.failure = failure
            case .detected: break
            }
        }
        // What did not arrive may be asked for again when the reader comes back to it.
        requested.subtract(parts.filter { translations[$0] == nil })
        if let failure, failure.isPassing, parts.contains(where: { translations[$0] == nil }) { repeatLater(after: failure.cooldown) }
    }

    /// Nobody should have to tap a button because the network was gone for a moment.
    private func repeatLater(after pause: TimeInterval) {
        guard !isRepeating, repeats < Self.mostRepeats else { return }
        isRepeating = true
        repeats += 1
        tasks.append(Task { [weak self] in
            try? await Task.sleep(for: .seconds(pause))
            guard !Task.isCancelled, let self else { return }
            isRepeating = false
            if failure != nil { retry() }
        })
    }

    private func forgetTranslations() {
        tasks.forEach { $0.cancel() }
        tasks = []
        requested = []
        translations = [:]
        failure = nil
        repeats = 0
        isRepeating = false
    }

    // MARK: Reading aloud

    func toggleSpeaking() {
        if spoken == nil { speak(from: source.place.part) } else { stopSpeaking() }
    }

    func stopSpeaking() {
        guard spoken != nil else { return }
        spoken = nil
        Speaker.shared.stop()
    }

    private func speak(from part: Int) {
        guard let chapter else { return }
        guard let next = (part..<max(part, chapter.parts.count)).first(where: { chapter.parts[$0].text != nil }) else {
            spoken = nil
            guard canGoForward else { return }
            Task {
                await open(source.place.chapter + 1)
                speak(from: 0)
            }
            return
        }
        spoken = next
        source.place.part = next
        reach(next)
        Task { [weak self] in
            guard let self else { return }
            // The voice may catch up with the translation; give it a moment before using the original.
            for _ in 0..<40 where translations[next] == nil && failure == nil { try? await Task.sleep(for: .milliseconds(250)) }
            guard spoken == next else { return }
            let text = translations[next] ?? chapter.parts[next].text ?? ""
            Speaker.shared.speak(text, in: preferences.target) { [weak self] in
                guard self?.spoken == next else { return }
                self?.speak(from: next + 1)
            }
        }
    }

    // MARK: Story

    /// Collects names and terms of this chapter so that they are translated the same everywhere.
    func collectTerms() async throws -> Glossary {
        let text = (chapter?.parts ?? []).compactMap(\.text).joined(separator: "\n")
        return try await center.assistant().glossary(from: String(text.prefix(24_000)))
    }
}
