#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

public enum EngineChoice: String, Codable, Sendable, CaseIterable, Identifiable {
    case onDevice, appleIntelligence, claude, openAI, gemini, deepL, google, custom

    public var id: String { rawValue }

    public var needsKey: Bool {
        switch self {
        case .onDevice, .appleIntelligence, .custom: false
        default: true
        }
    }

    /// Whether the engine can also explain words, summarise and read menus.
    public var isLanguageModel: Bool {
        [.claude, .openAI, .gemini, .custom].contains(self)
    }
}

/// The way a server of one's own wants to be asked.
public enum ServerFormat: String, Codable, Sendable, CaseIterable, Identifiable {
    case openAI, anthropic
    public var id: String { rawValue }
}

public struct NamedGlossary: Codable, Sendable, Hashable, Identifiable {
    public var id: UUID
    public var name: String
    public var glossary: Glossary
    /// What the story is about and who is in it.
    public var story: String

    public init(id: UUID = UUID(), name: String, glossary: Glossary = Glossary(), story: String = "") {
        self.id = id
        self.name = name
        self.glossary = glossary
        self.story = story
    }
}

public struct Preferences: Codable, Sendable, Equatable {
    public enum LiveScope: String, Codable, Sendable, CaseIterable, Identifiable {
        case nearWindow, wholeScreen, fixedArea, clipboard, network
        public var id: String { rawValue }
    }

    public enum WindowShape: String, Codable, Sendable, CaseIterable, Identifiable {
        case wide, square, tall
        public var id: String { rawValue }

        /// Width divided by height.
        public var aspectRatio: Double {
            switch self {
            case .wide: 16.0 / 9
            case .square: 1.15
            case .tall: 3.0 / 4
            }
        }
    }

    public enum WindowContent: String, Codable, Sendable, CaseIterable, Identifiable {
        /// Large lines of text.
        case lines
        /// The screen itself, with the translation in the place of the text.
        case picture
        public var id: String { rawValue }
    }

    public enum WindowTheme: String, Codable, Sendable, CaseIterable, Identifiable {
        case ink, paper, contrast
        public var id: String { rawValue }
    }

    public struct Live: Codable, Sendable, Equatable {
        public var scope = LiveScope.wholeScreen
        public var shape = WindowShape.wide
        public var content = WindowContent.lines
        public var theme = WindowTheme.ink
        /// 1 is the regular size.
        public var textScale = 1.0
        public var showsOriginal = true
        /// The fixed area, as shares of the screen.
        public var area = CGRect(x: 0, y: 0.6, width: 1, height: 0.25)
        /// Puts the translation of a copied text in its place, ready to paste.
        public var replacesCopied = false

        public init() {}
    }

    public struct Voice: Codable, Sendable, Equatable {
        public var source = Language.english
        public var partner = Language.english
        public var separatesSpeakers = false
        /// Without transcripts there is nothing to keep a recording with.
        public var keepsTranscripts = true
        /// The newest ones that stay; `nil` for all of them.
        public var transcriptLimit: Int?
        public var keepsRecording = true
        /// The system's name for an input; `nil` leaves the choice to iOS.
        public var microphone: String?
        public var readsAloud = false
        /// 1 is the regular speed of the voices.
        public var speechRate = 1.0
        public var showsOriginal = true
        public var textScale = 1.0

        public init() {}
    }

    public struct Images: Codable, Sendable, Equatable {
        public var keepsPhotos = true
        /// Screens translated with one press are mostly read once.
        public var keepsScreenshots = false
        /// The newest ones that stay; `nil` for all of them.
        public var limit: Int?

        public init() {}
    }

    public struct Reader: Codable, Sendable, Equatable {
        public enum Font: String, Codable, Sendable, CaseIterable, Identifiable {
            case system, serif, rounded
            public var id: String { rawValue }
        }
        public enum Theme: String, Codable, Sendable, CaseIterable, Identifiable {
            case automatic, paper, night
            public var id: String { rawValue }
        }

        public var font = Font.serif
        public var theme = Theme.automatic
        public var textScale = 1.0
        public var showsOriginal = false
        public var pageMode = PageMode.both
        public var translatesImages = false
        public var blocksAds = true
        public var comicStyle = LayoutStyle.manga

        public init() {}
    }

    public enum PageMode: String, Codable, Sendable, CaseIterable, Identifiable {
        case both, only
        public var id: String { rawValue }
    }

    public var target: Language
    /// `nil` recognises the language of each text.
    public var source: Language?
    public var engine = EngineChoice.onDevice
    /// Shows the on-device translation while the chosen engine is working.
    public var showsDraft = true
    public var tone = Tone.automatic
    public var claudeModel = "claude-haiku-5-5"
    public var openAIModel = "gpt-6-luna"
    public var geminiModel = "gemini-3.1-flash-lite"
    public var customServer = ""
    public var customModel = ""
    public var customFormat = ServerFormat.openAI
    /// What the reader always wants from a language model, in their own words.
    public var instructions = ""
    public var glossaries: [NamedGlossary] = []
    public var activeGlossary: UUID?
    /// In US dollars; `nil` for no limit.
    public var monthlyLimit: Double? = 20
    public var homeCurrency: String
    public var hasSeenWelcome = false
    public var live = Live()
    public var voice = Voice()
    public var images = Images()
    public var reader = Reader()

    public init(target: Language = .english, homeCurrency: String = "EUR") {
        self.target = target
        self.homeCurrency = homeCurrency
    }

    public var glossary: NamedGlossary? {
        activeGlossary.flatMap { id in glossaries.first { $0.id == id } }
    }

    // MARK: Storage

    /// Reads stored preferences. Fields that an older version did not know keep their defaults,
    /// and a value that no longer makes sense costs that field alone.
    public static func decode(_ data: Data, defaults: Preferences) -> Preferences {
        guard let stored = try? JSONValue.parse(data),
              let base = try? JSONValue.parse(JSONEncoder().encode(defaults)) else { return defaults }
        return merge(stored, into: base)
    }

    private static func merge(_ stored: JSONValue, into base: JSONValue) -> Preferences {
        func decode(_ value: JSONValue) -> Preferences? {
            (try? value.encoded()).flatMap { try? JSONDecoder().decode(Preferences.self, from: $0) }
        }
        if let whole = decode(overlay(stored, on: base)) { return whole }
        var result = base
        guard case .object(let fields) = stored, case .object(var current) = base else {
            return decode(base) ?? Preferences()
        }
        for (key, value) in fields {
            let old = current[key]
            current[key] = old.map { overlay(value, on: $0) } ?? value
            if decode(.object(current)) == nil { current[key] = old } else { result = .object(current) }
        }
        return decode(result) ?? Preferences()
    }

    private static func overlay(_ top: JSONValue, on bottom: JSONValue) -> JSONValue {
        guard case .object(let a) = top, case .object(let b) = bottom else { return top }
        return .object(b.merging(a) { old, new in overlay(new, on: old) })
    }
}
