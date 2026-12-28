import Foundation
import ScreenLingoCore
import ScreenLingoKit
import Observation

nonisolated struct Phrase: Codable, Identifiable, Sendable, Hashable {
    var id = UUID()
    var date = Date.now
    var source: String
    var translation: String
    var from: Language?
    var to: Language
    var isStarred = false
}

/// The texts translated by hand. Starred ones stay, the others make room after a while.
@Observable
final class PhraseLibrary {
    static let shared = PhraseLibrary()

    private(set) var phrases: [Phrase]
    @ObservationIgnored private let store = RecordStore<Phrase>(
        folder: SharedContainer.folder.appending(path: "Phrases", directoryHint: .isDirectory)
    )

    init() { phrases = store.all().sorted { $0.date > $1.date } }

    func add(_ phrase: Phrase) {
        // Typing on produces longer versions of the same text: keep the last one.
        if let last = phrases.first, !last.isStarred, phrase.source.hasPrefix(last.source), last.to == phrase.to {
            delete(last)
        }
        if let same = phrases.first(where: { $0.source == phrase.source && $0.to == phrase.to }) {
            var new = phrase
            new.isStarred = same.isStarred
            delete(same)
            insert(new)
        } else {
            insert(phrase)
        }
        phrases.filter { !$0.isStarred }.dropFirst(100).forEach(delete)
    }

    func toggleStar(_ phrase: Phrase) {
        guard let index = phrases.firstIndex(where: { $0.id == phrase.id }) else { return }
        phrases[index].isStarred.toggle()
        try? store.save(phrases[index])
    }

    func delete(_ phrase: Phrase) {
        phrases.removeAll { $0.id == phrase.id }
        store.delete(phrase.id)
    }

    private func insert(_ phrase: Phrase) {
        phrases.insert(phrase, at: 0)
        try? store.save(phrase)
    }
}
