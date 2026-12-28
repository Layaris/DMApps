import Foundation

/// A language ScreenLingo can read from or translate into, identified by a BCP 47 tag.
public struct Language: Hashable, Sendable, Codable, Identifiable {
    public let code: String

    public init(_ code: String) {
        self.code = Language.canonicalCode(code)
    }

    public init(from decoder: any Decoder) throws {
        self.init(try decoder.singleValueContainer().decode(String.self))
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(code)
    }

    public var id: String { code }

    /// The primary subtag: `zh` for `zh-Hant`.
    public var base: String {
        code.split(separator: "-").first.map(String.init) ?? code
    }

    public var script: WritingScript {
        Language.scripts[base] ?? .latin
    }

    public var isRightToLeft: Bool {
        ["ar", "he", "fa", "ur"].contains(base)
    }

    /// Whether words are written without spaces, so text is joined and measured by character.
    public var isUnspaced: Bool {
        ["ja", "zh", "th", "lo", "km", "my"].contains(base)
    }

    /// The name of the language in the language itself.
    public var nativeName: String {
        if let fixed = Language.fixedNames[code] { return fixed.native }
        let name = Locale(identifier: code).localizedString(forIdentifier: code) ?? code
        return name.prefix(1).uppercased() + name.dropFirst()
    }

    /// The name of the language in the given locale.
    public func name(in locale: Locale = .current) -> String {
        let name = locale.localizedString(forIdentifier: code) ?? code
        return name.prefix(1).uppercased() + name.dropFirst()
    }

    /// An English name, used when talking to translation models.
    public var englishName: String {
        if let fixed = Language.fixedNames[code] { return fixed.english }
        return Locale(identifier: "en").localizedString(forIdentifier: code) ?? code
    }

    /// Two tags are interchangeable when they share the base language and do not disagree on script.
    public func matches(_ other: Language) -> Bool {
        guard base == other.base else { return false }
        if base == "zh" { return code == other.code || code == "zh" || other.code == "zh" }
        return true
    }
}

extension Language {
    public static let english = Language("en")
    public static let italian = Language("it")
    public static let japanese = Language("ja")
    public static let korean = Language("ko")
    public static let simplifiedChinese = Language("zh-Hans")
    public static let traditionalChinese = Language("zh-Hant")

    /// Languages offered in pickers. Every one can be written by the AI engines; the on-device
    /// engine supports a subset that the system reports at run time.
    public static let catalog: [Language] = [
        "it", "en", "ja", "ko", "zh-Hans", "zh-Hant", "es", "fr", "de", "pt-BR", "pt-PT", "ru",
        "uk", "pl", "nl", "tr", "ar", "he", "fa", "hi", "bn", "ur", "th", "vi", "id", "ms", "fil",
        "el", "cs", "sk", "hu", "ro", "bg", "hr", "sr", "sl", "da", "sv", "nb", "fi", "et", "lv",
        "lt", "ca", "sw", "ta", "te",
    ].map(Language.init)

    private static let scripts: [String: WritingScript] = [
        "ja": .japanese, "ko": .hangul, "zh": .han, "ru": .cyrillic, "uk": .cyrillic,
        "bg": .cyrillic, "sr": .cyrillic, "ar": .arabic, "fa": .arabic, "ur": .arabic,
        "he": .hebrew, "el": .greek, "th": .thai, "hi": .devanagari, "mr": .devanagari,
        "bn": .bengali, "ta": .tamil, "te": .telugu,
    ]

    private static let fixedNames: [String: (native: String, english: String)] = [
        "zh-Hans": ("简体中文", "Simplified Chinese"),
        "zh-Hant": ("繁體中文", "Traditional Chinese"),
        "pt-BR": ("Português (Brasil)", "Brazilian Portuguese"),
        "pt-PT": ("Português (Portugal)", "European Portuguese"),
        "nb": ("Norsk", "Norwegian"),
        "fil": ("Filipino", "Filipino"),
    ]

    private static func canonicalCode(_ raw: String) -> String {
        let parts = raw.replacingOccurrences(of: "_", with: "-").split(separator: "-").map(String.init)
        guard let first = parts.first?.lowercased() else { return "en" }
        let rest = parts.dropFirst()
        switch first {
        case "zh", "yue":
            let tags = Set(rest.map { $0.lowercased() })
            let isTraditional = !tags.isDisjoint(with: ["hant", "tw", "hk", "mo"]) || first == "yue"
            return isTraditional && !tags.contains("hans") ? "zh-Hant" : "zh-Hans"
        case "pt":
            return rest.contains { $0.uppercased() == "PT" } ? "pt-PT" : "pt-BR"
        case "no": return "nb"
        case "iw": return "he"
        case "tl": return "fil"
        default: return first
        }
    }
}
