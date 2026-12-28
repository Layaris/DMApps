import Foundation
import ScreenLingoCore
import ScreenLingoKit

/// Translates the lines of a transcript that is already written, such as imported subtitles.
struct TranscriptTranslator {
    let center: TranslationCenter
    let library: TranscriptLibrary
    let preferences: Preferences

    /// - Parameter onlyMissing: leaves lines alone that have a translation.
    func translate(_ id: UUID, into target: Language, onlyMissing: Bool) async throws {
        guard let transcript = library.transcript(id) else { return }
        let lines = transcript.lines.filter { !onlyMissing || $0.translation == nil }
        let kind: TextKind = transcript.origin == .file ? .subtitles : .speech
        var recent: [TranslatedPair] = []
        // Groups are large enough to give the engine context and small enough to show progress.
        for start in stride(from: 0, to: lines.count, by: 40) {
            try Task.checkCancellation()
            let group = lines[start..<min(start + 40, lines.count)]
            let segments = group.enumerated().map { Segment(id: $0.offset, text: $0.element.text) }
            var request = preferences.request(segments, kind: kind, source: group.first?.language, recent: recent)
            request.target = target
            let texts = try await center.translator.translate(request)
            library.update(id) { transcript in
                transcript.target = target
                for (offset, line) in group.enumerated() {
                    guard let text = texts[offset],
                          let index = transcript.lines.firstIndex(where: { $0.id == line.id }) else { continue }
                    transcript.lines[index].translation = text
                }
            }
            recent = group.enumerated().suffix(6).compactMap { offset, line in
                texts[offset].map { TranslatedPair(source: line.text, target: $0) }
            }
        }
        await center.cache.save()
    }
}
