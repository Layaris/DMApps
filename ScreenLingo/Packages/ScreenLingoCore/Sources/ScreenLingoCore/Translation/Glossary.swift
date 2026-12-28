import Foundation

/// Names and terms that are always translated the same way.
public struct Glossary: Sendable, Hashable, Codable {
    public struct Entry: Sendable, Hashable, Codable, Identifiable {
        public var id: UUID
        public var source: String
        public var target: String

        public init(id: UUID = UUID(), source: String, target: String) {
            self.id = id
            self.source = source
            self.target = target
        }
    }

    public var entries: [Entry]

    public init(entries: [Entry] = []) {
        self.entries = entries
    }

    public var isEmpty: Bool { entries.isEmpty }

    /// The entries that occur in a text, longest first so that a full name wins over its parts.
    public func entries(in text: String) -> [Entry] {
        entries
            .filter { !$0.source.isEmpty && !$0.target.isEmpty && Self.range(of: $0.source, in: text) != nil }
            .sorted { $0.source.count > $1.source.count }
    }

    /// Writes the terms into the source text. Engines that take no instructions carry foreign
    /// names over untouched, which makes this the most dependable way to give them a glossary.
    public func apply(to text: String) -> String {
        entries(in: text).reduce(text) { text, entry in
            var text = text
            var start = text.startIndex
            while let range = Self.range(of: entry.source, in: text, from: start) {
                let offset = text.distance(from: text.startIndex, to: range.lowerBound)
                text.replaceSubrange(range, with: entry.target)
                start = text.index(text.startIndex, offsetBy: offset + entry.target.count)
            }
            return text
        }
    }

    /// Reads `source, target` lines, separated by a comma, a tab, a semicolon or an equals sign.
    public static func parse(_ text: String) -> Glossary {
        let entries = text.split(whereSeparator: \.isNewline).compactMap { line -> Entry? in
            for separator in ["\t", "=", ";", ","] {
                let parts = line.split(separator: separator, maxSplits: 1).map {
                    $0.trimmingCharacters(in: CharacterSet(charactersIn: " \""))
                }
                if parts.count == 2, !parts[0].isEmpty, !parts[1].isEmpty {
                    return Entry(source: parts[0], target: parts[1])
                }
            }
            return nil
        }
        return Glossary(entries: entries)
    }

    public var plainText: String {
        entries.map { "\($0.source)\t\($0.target)" }.joined(separator: "\n")
    }

    /// Finds a term as a whole word where the script has words, anywhere where it does not.
    private static func range(
        of term: String, in text: String, from start: String.Index? = nil
    ) -> Range<String.Index>? {
        var searchRange = (start ?? text.startIndex)..<text.endIndex
        while let range = text.range(of: term, options: [.caseInsensitive], range: searchRange) {
            let before = range.lowerBound > text.startIndex ? text[text.index(before: range.lowerBound)] : " "
            let after = range.upperBound < text.endIndex ? text[range.upperBound] : " "
            if !(isWordLetter(before) && isWordLetter(text[range.lowerBound]))
                && !(isWordLetter(after) && isWordLetter(text[text.index(before: range.upperBound)])) {
                return range
            }
            guard range.upperBound < text.endIndex else { return nil }
            searchRange = range.upperBound..<text.endIndex
        }
        return nil
    }

    private static func isWordLetter(_ character: Character) -> Bool {
        let profile = ScriptProfile(String(character))
        return profile.latin > 0 || profile.other[.cyrillic] != nil || profile.other[.greek] != nil
            || profile.digits > 0
    }
}
