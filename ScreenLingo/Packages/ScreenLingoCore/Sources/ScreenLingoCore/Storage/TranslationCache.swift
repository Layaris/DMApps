import Foundation

/// Remembers translations, so that a screen seen twice is paid for once.
public actor TranslationCache {
    public struct Key: Hashable, Sendable {
        let digest: UInt64

        /// - Parameter variant: everything else that changes the outcome, such as tone and glossary.
        public init(text: String, engine: String, target: Language, variant: String = "") {
            var hash = StableHash()
            for part in [engine, target.code, variant, text.trimmingCharacters(in: .whitespacesAndNewlines)] {
                hash.combine(part)
            }
            digest = hash.value
        }
    }

    private struct Entry: Codable {
        var text: String
        var use: UInt64
    }

    private var entries: [UInt64: Entry] = [:]
    private var clock: UInt64 = 0
    private let capacity: Int
    private let file: URL?
    private var hasChanges = false

    public init(capacity: Int = 20_000, file: URL? = nil) {
        self.capacity = capacity
        self.file = file
        if let file, let data = try? Data(contentsOf: file),
           let stored = try? PropertyListDecoder().decode([UInt64: Entry].self, from: data) {
            entries = stored
            clock = stored.values.map(\.use).max() ?? 0
        }
    }

    public var count: Int { entries.count }

    public func text(for key: Key) -> String? {
        guard entries[key.digest] != nil else { return nil }
        clock += 1
        entries[key.digest]?.use = clock
        return entries[key.digest]?.text
    }

    public func store(_ text: String, for key: Key) {
        clock += 1
        entries[key.digest] = Entry(text: text, use: clock)
        hasChanges = true
        if entries.count > capacity { trim() }
    }

    public func clear() {
        entries = [:]
        hasChanges = true
        save()
    }

    /// Writes the cache to disk. Called when the app leaves the foreground, not on every change.
    public func save() {
        guard hasChanges, let file else { return }
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        guard let data = try? encoder.encode(entries) else { return }
        try? FileManager.default.createDirectory(
            at: file.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        if (try? data.write(to: file, options: .atomic)) != nil { hasChanges = false }
    }

    private func trim() {
        let keep = entries.sorted { $0.value.use > $1.value.use }.prefix(capacity * 4 / 5)
        entries = Dictionary(uniqueKeysWithValues: keep.map { ($0.key, $0.value) })
    }
}

/// FNV-1a. Unlike `Hasher` it gives the same value on every launch.
public struct StableHash: Sendable {
    public private(set) var value: UInt64 = 0xcbf2_9ce4_8422_2325

    public init() {}

    public mutating func combine(_ text: String) {
        for byte in text.utf8 { mix(byte) }
        mix(0xFF)
    }

    public static func hex(_ text: String) -> String {
        var hash = StableHash()
        hash.combine(text)
        return String(hash.value, radix: 16)
    }

    private mutating func mix(_ byte: UInt8) {
        value = (value ^ UInt64(byte)) &* 0x100_0000_01b3
    }
}
