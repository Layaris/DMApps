import Foundation

public enum TranscriptFormat: String, Sendable, CaseIterable, Identifiable {
    case text, markdown, srt, vtt, json

    public var id: String { rawValue }

    public var fileExtension: String {
        switch self {
        case .text: "txt"
        case .markdown: "md"
        default: rawValue
        }
    }
}

public enum TranscriptContent: String, Sendable, CaseIterable, Identifiable {
    case both, original, translation

    public var id: String { rawValue }
}

public enum TranscriptExporter {
    public static func export(
        _ transcript: Transcript, as format: TranscriptFormat, content: TranscriptContent = .both
    ) -> String {
        switch format {
        case .text: text(transcript, content)
        case .markdown: markdown(transcript, content)
        case .srt: subtitles(transcript, content, isWebVTT: false)
        case .vtt: subtitles(transcript, content, isWebVTT: true)
        case .json: json(transcript)
        }
    }

    private static func texts(_ line: TranscriptLine, _ content: TranscriptContent) -> [String] {
        switch content {
        case .original: [line.text]
        case .translation: [line.translation ?? line.text]
        case .both: [line.text, line.translation].compactMap(\.self)
        }
    }

    private static func speaker(_ line: TranscriptLine, in transcript: Transcript) -> String? {
        line.speaker.map { transcript.speakerNames[$0] ?? "\($0)" }
    }

    private static func text(_ transcript: Transcript, _ content: TranscriptContent) -> String {
        transcript.lines.map { line in
            let head = ["[\(Timecode.short(line.start))]", speaker(line, in: transcript).map { "\($0):" }]
                .compactMap(\.self).joined(separator: " ")
            return ([head] + texts(line, content)).joined(separator: "\n")
        }.joined(separator: "\n\n") + "\n"
    }

    private static func markdown(_ transcript: Transcript, _ content: TranscriptContent) -> String {
        var parts = ["# \(transcript.title)", transcript.date.formatted(.iso8601.year().month().day())]
        if let summary = transcript.summary { parts.append(summary) }
        parts += transcript.lines.map { line in
            let name = speaker(line, in: transcript).map { " **\($0)**" } ?? ""
            let star = line.isStarred ? " ★" : ""
            let texts = texts(line, content)
            let translation = texts.count > 1 ? "\n> \(texts[1])" : ""
            return "`\(Timecode.short(line.start))`\(name)\(star)  \n\(texts[0])\(translation)"
        }
        parts += transcript.notes.map { "- `\(Timecode.short($0.time))` \($0.text)" }
        return parts.joined(separator: "\n\n") + "\n"
    }

    private static func subtitles(
        _ transcript: Transcript, _ content: TranscriptContent, isWebVTT: Bool
    ) -> String {
        let separator = isWebVTT ? "." : ","
        let cues = transcript.lines.enumerated().map { index, line in
            let end = max(line.end, line.start + 0.8)
            let times = "\(Timecode.full(line.start, separator: separator)) --> \(Timecode.full(end, separator: separator))"
            return (["\(index + 1)", times] + texts(line, content)).joined(separator: "\n")
        }
        return (isWebVTT ? "WEBVTT\n\n" : "") + cues.joined(separator: "\n\n") + "\n"
    }

    private static func json(_ transcript: Transcript) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return (try? encoder.encode(transcript)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
    }
}

/// Reads SRT and WebVTT files.
public enum SubtitleParser {
    public static func lines(from text: String) -> [TranscriptLine] {
        let blocks = text.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n").components(separatedBy: "\n\n")
        return blocks.compactMap { block in
            let rows = block.split(separator: "\n").map(String.init)
            guard let index = rows.firstIndex(where: { $0.contains("-->") }) else { return nil }
            let times = rows[index].components(separatedBy: "-->").map {
                $0.trimmingCharacters(in: .whitespaces).prefix { !$0.isWhitespace }
            }
            guard times.count == 2, let start = Timecode.parse(times[0]), let end = Timecode.parse(times[1]) else {
                return nil
            }
            let content = rows.dropFirst(index + 1).joined(separator: "\n")
                .replacingOccurrences(of: "<[^>]+>|\\{\\\\[^}]*\\}", with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return content.isEmpty ? nil : TranscriptLine(start: start, end: end, text: content)
        }
    }
}
