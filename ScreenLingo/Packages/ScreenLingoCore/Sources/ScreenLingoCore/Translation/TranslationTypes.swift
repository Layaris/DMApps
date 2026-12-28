import Foundation

/// One piece of text to translate, with an identifier that comes back with its translation.
public struct Segment: Sendable, Hashable, Codable, Identifiable {
    public var id: Int
    public var text: String

    public init(id: Int, text: String) {
        self.id = id
        self.text = text
    }
}

/// What the text is, so that the translation sounds right in its place.
public enum TextKind: String, Sendable, Codable, CaseIterable {
    case screen, message, article, subtitles, speech, comic, novel, menu
}

public enum Tone: String, Sendable, Codable, CaseIterable {
    case automatic, natural, literal, formal, casual
}

public struct TranslationRequest: Sendable, Equatable {
    public var segments: [Segment]
    /// `nil` lets the engine recognise the language.
    public var source: Language?
    public var target: Language
    public var kind: TextKind
    public var tone: Tone
    public var glossary: Glossary
    /// Background the reader wrote: who the characters are, what the series is about.
    public var story: String
    /// How the reader always wants to be translated for, in their own words.
    public var wishes: String
    /// Pairs translated just before, for names and pronouns that carry over.
    public var recent: [TranslatedPair]
    /// Whether a reader is waiting on every tenth of a second.
    public var isLive: Bool

    public init(
        segments: [Segment], source: Language? = nil, target: Language, kind: TextKind = .screen,
        tone: Tone = .automatic, glossary: Glossary = Glossary(), story: String = "", wishes: String = "",
        recent: [TranslatedPair] = [], isLive: Bool = false
    ) {
        self.segments = segments
        self.source = source
        self.target = target
        self.kind = kind
        self.tone = tone
        self.glossary = glossary
        self.story = story
        self.wishes = wishes
        self.recent = recent
        self.isLive = isLive
    }
}

extension TranslationRequest {
    /// Web pages mark links and emphasis with numbered tags: `Read <1>the guide</1>`. Language
    /// models carry them over; the other engines would translate them or scatter them.
    public var withoutTags: TranslationRequest {
        guard segments.contains(where: { $0.text.contains("</") }) else { return self }
        var copy = self
        for index in copy.segments.indices {
            copy.segments[index].text = copy.segments[index].text
                .replacingOccurrences(of: #"</?\d+>"#, with: "", options: .regularExpression)
        }
        return copy
    }
}

public struct TranslatedPair: Sendable, Hashable, Codable {
    public var source: String
    public var target: String

    public init(source: String, target: String) {
        self.source = source
        self.target = target
    }
}

public struct TranslationResult: Sendable, Equatable {
    /// Translations by segment identifier. An engine may leave some out.
    public var texts: [Int: String]
    public var detectedSource: Language?
    public var usage: Usage

    public init(texts: [Int: String], detectedSource: Language? = nil, usage: Usage = Usage()) {
        self.texts = texts
        self.detectedSource = detectedSource
        self.usage = usage
    }
}

public protocol TranslationEngine: Sendable {
    /// Identifies the engine and its settings; translations are cached under it.
    var identifier: String { get }
    /// Whether the text leaves the device.
    var isOnDevice: Bool { get }
    func translate(_ request: TranslationRequest) async throws -> TranslationResult
}
