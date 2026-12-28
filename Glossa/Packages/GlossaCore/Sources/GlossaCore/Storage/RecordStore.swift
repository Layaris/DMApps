import Foundation

/// Keeps records as one JSON file each, so a damaged file costs one record and not the library.
public struct RecordStore<Record: Codable & Identifiable & Sendable>: Sendable where Record.ID == UUID {
    public let folder: URL

    public init(folder: URL) {
        self.folder = folder
    }

    public func all() -> [Record] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "json" }.compactMap { file in
            (try? Data(contentsOf: file)).flatMap { try? Self.decoder.decode(Record.self, from: $0) }
        }
    }

    public func save(_ record: Record) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Self.encoder.encode(record).write(to: file(record.id), options: .atomic)
    }

    public func delete(_ id: UUID) {
        try? FileManager.default.removeItem(at: file(id))
        try? FileManager.default.removeItem(at: attachments(id))
    }

    /// A folder for the pictures and recordings that belong to a record.
    public func attachments(_ id: UUID) -> URL {
        folder.appending(path: id.uuidString, directoryHint: .isDirectory)
    }

    private func file(_ id: UUID) -> URL { folder.appending(path: "\(id.uuidString).json") }

    private static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = .sortedKeys
        return encoder
    }

    private static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
