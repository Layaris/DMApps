import Foundation

/// One spoken line, in the original and in translation.
public struct TranscriptLine: Sendable, Hashable, Codable, Identifiable {
    public var id: UUID
    /// Seconds from the start of the recording.
    public var start: TimeInterval
    public var end: TimeInterval
    public var text: String
    public var translation: String?
    public var language: Language?
    /// 1 for the first voice heard, 2 for the second, and so on.
    public var speaker: Int?
    public var isStarred: Bool

    public init(
        id: UUID = UUID(), start: TimeInterval, end: TimeInterval, text: String,
        translation: String? = nil, language: Language? = nil, speaker: Int? = nil, isStarred: Bool = false
    ) {
        self.id = id
        self.start = start
        self.end = end
        self.text = text
        self.translation = translation
        self.language = language
        self.speaker = speaker
        self.isStarred = isStarred
    }
}

public struct Transcript: Sendable, Hashable, Codable, Identifiable {
    public enum Origin: String, Sendable, Codable {
        case microphone, phoneAudio, conversation, file
    }

    public struct Note: Sendable, Hashable, Codable, Identifiable {
        public var id: UUID
        public var time: TimeInterval
        public var text: String
        /// File name of a photo taken during the recording.
        public var photo: String?

        public init(id: UUID = UUID(), time: TimeInterval, text: String, photo: String? = nil) {
            self.id = id
            self.time = time
            self.text = text
            self.photo = photo
        }
    }

    public var id: UUID
    public var title: String
    public var date: Date
    public var origin: Origin
    public var target: Language
    public var lines: [TranscriptLine]
    public var notes: [Note]
    public var folder: String?
    public var summary: String?
    /// File name of the recording, when it was kept.
    public var audio: String?
    public var speakerNames: [Int: String]

    public init(
        id: UUID = UUID(), title: String, date: Date = Date(), origin: Origin, target: Language,
        lines: [TranscriptLine] = [], notes: [Note] = [], folder: String? = nil, summary: String? = nil,
        audio: String? = nil, speakerNames: [Int: String] = [:]
    ) {
        self.id = id
        self.title = title
        self.date = date
        self.origin = origin
        self.target = target
        self.lines = lines
        self.notes = notes
        self.folder = folder
        self.summary = summary
        self.audio = audio
        self.speakerNames = speakerNames
    }

    public var duration: TimeInterval { lines.last?.end ?? 0 }

    public func matches(_ query: String) -> Bool {
        let query = query.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return true }
        func has(_ text: String?) -> Bool {
            text?.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) != nil
        }
        return has(title) || has(summary) || lines.contains { has($0.text) || has($0.translation) }
            || notes.contains { has($0.text) }
    }

    /// The text given to a model for summaries and questions.
    public func plainText(limit: Int = 200_000) -> String {
        String(lines.map { line in
            let name = line.speaker.map { "\(speakerNames[$0] ?? "Speaker \($0)"): " } ?? ""
            return "[\(Timecode.short(line.start))] \(name)\(line.text)"
        }.joined(separator: "\n").prefix(limit))
    }
}

public enum Timecode {
    /// `1:05` or `1:02:05`.
    public static func short(_ time: TimeInterval) -> String {
        let seconds = Int(max(0, time))
        let (hours, minutes) = (seconds / 3600, seconds / 60 % 60)
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, minutes, seconds % 60)
            : String(format: "%d:%02d", minutes, seconds % 60)
    }

    static func full(_ time: TimeInterval, separator: String) -> String {
        let milliseconds = Int((max(0, time) * 1000).rounded())
        let seconds = milliseconds / 1000
        return String(
            format: "%02d:%02d:%02d%@%03d", seconds / 3600, seconds / 60 % 60, seconds % 60,
            separator, milliseconds % 1000
        )
    }

    static func parse(_ text: some StringProtocol) -> TimeInterval? {
        let parts = text.replacingOccurrences(of: ",", with: ".").split(separator: ":").map { Double($0) }
        guard (2...3).contains(parts.count), !parts.contains(nil) else { return nil }
        return parts.reduce(0) { $0 * 60 + ($1 ?? 0) }
    }
}
