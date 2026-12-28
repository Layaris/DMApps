import Foundation
import ScreenLingoCore
import ScreenLingoKit
import Observation
import UniformTypeIdentifiers

/// Everything that was listened to, newest first.
@Observable
final class TranscriptLibrary {
    private(set) var transcripts: [Transcript] = []
    @ObservationIgnored private let store = RecordStore<Transcript>(
        folder: SharedContainer.folder.appending(path: "Transcripts", directoryHint: .isDirectory)
    )

    init() {
        let store = store
        Task {
            let stored = await Task.detached { store.all() }.value
            // A file opened from another app may have added one before the others were read.
            let known = Set(transcripts.map(\.id))
            transcripts = (transcripts + stored.filter { !known.contains($0.id) }).sorted { $0.date > $1.date }
        }
    }

    var folders: [String] { Set(transcripts.compactMap(\.folder)).sorted() }

    func transcript(_ id: UUID) -> Transcript? { transcripts.first { $0.id == id } }

    func save(_ transcript: Transcript) {
        if let index = transcripts.firstIndex(where: { $0.id == transcript.id }) {
            transcripts[index] = transcript
        } else {
            transcripts.insert(transcript, at: 0)
        }
        let store = store
        Task.detached { try? store.save(transcript) }
    }

    func update(_ id: UUID, _ change: (inout Transcript) -> Void) {
        guard var transcript = transcript(id) else { return }
        change(&transcript)
        save(transcript)
    }

    func delete(_ id: UUID) {
        transcripts.removeAll { $0.id == id }
        store.delete(id)
    }

    /// Deletes the oldest ones beyond the limit. What was put in a folder was put there to stay.
    func keepNewest(_ limit: Int?) {
        guard let limit else { return }
        transcripts.filter { $0.folder == nil }.dropFirst(limit).map(\.id).forEach(delete)
    }

    func file(_ name: String, of id: UUID) -> URL { store.attachments(id).appending(path: name) }

    func add(_ data: Data, as name: String, to id: UUID) {
        let folder = store.attachments(id)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? data.write(to: folder.appending(path: name))
    }

    /// Writes a transcript to a file that can be shared.
    func export(_ transcript: Transcript, as format: TranscriptFormat, _ content: TranscriptContent) throws -> URL {
        let name = transcript.title.components(separatedBy: CharacterSet(charactersIn: "/:\\?%*|\"<>")).joined(separator: " ")
        let url = URL.temporaryDirectory.appending(path: "\(name).\(format.fileExtension)")
        try Data(TranscriptExporter.export(transcript, as: format, content: content).utf8).write(to: url, options: .atomic)
        return url
    }
}
