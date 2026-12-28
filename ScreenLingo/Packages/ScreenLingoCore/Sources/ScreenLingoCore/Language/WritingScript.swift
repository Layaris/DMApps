import Foundation

public enum WritingScript: String, Sendable, Codable, CaseIterable {
    case latin, japanese, han, hangul, cyrillic, greek, arabic, hebrew, thai, devanagari
    case bengali, tamil, telugu
}

/// Counts which scripts a text is made of. It settles the languages a script alone gives away
/// (Japanese, Korean, Thai…) without a statistical model, which needs longer text to be reliable.
public struct ScriptProfile: Sendable, Equatable {
    public private(set) var latin = 0
    public private(set) var kana = 0
    public private(set) var han = 0
    public private(set) var hangul = 0
    public private(set) var other: [WritingScript: Int] = [:]
    public private(set) var digits = 0

    public init(_ text: some StringProtocol) {
        for scalar in text.unicodeScalars { count(scalar) }
    }

    public var letters: Int { latin + kana + han + hangul + other.values.reduce(0, +) }

    /// Nothing worth translating: digits, punctuation, symbols, emoji.
    public var hasNoLetters: Bool { letters == 0 }

    /// The language the script proves, or `nil` when several languages share it.
    public var provenLanguage: Language? {
        guard letters > 0 else { return nil }
        if kana > 0, kana + han >= latin { return .japanese }
        if hangul * 2 >= letters { return .korean }
        guard let (script, count) = other.max(by: { $0.value < $1.value }), count * 2 > letters else {
            return nil
        }
        switch script {
        case .thai: return Language("th")
        case .greek: return Language("el")
        case .hebrew: return Language("he")
        case .bengali: return Language("bn")
        case .tamil: return Language("ta")
        case .telugu: return Language("te")
        default: return nil
        }
    }

    public var dominant: WritingScript? {
        guard letters > 0 else { return nil }
        var counts = other
        counts[.latin] = latin
        counts[.hangul] = hangul
        if kana > 0 { counts[.japanese] = kana + han } else { counts[.han] = han }
        return counts.max { ($0.value, $1.key.rawValue) < ($1.value, $0.key.rawValue) }?.key
    }

    private mutating func count(_ scalar: Unicode.Scalar) {
        switch scalar.value {
        case 0x30...0x39: digits += 1
        case 0xD7, 0xF7: break
        case 0x41...0x5A, 0x61...0x7A, 0xC0...0x24F, 0x1E00...0x1EFF: latin += 1
        // The prolonged sound mark and the middle dot are left out: OCR reads them into other text.
        case 0x3041...0x3096, 0x30A1...0x30FA, 0xFF66...0xFF9D: kana += 1
        case 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xF900...0xFAFF, 0x20000...0x2FA1F: han += 1
        case 0xAC00...0xD7A3, 0x1100...0x11FF, 0x3130...0x318F: hangul += 1
        case 0x370...0x3FF, 0x1F00...0x1FFF: other[.greek, default: 0] += 1
        case 0x400...0x52F: other[.cyrillic, default: 0] += 1
        case 0x590...0x5FF: other[.hebrew, default: 0] += 1
        case 0x600...0x6FF, 0x750...0x77F, 0xFB50...0xFDFF, 0xFE70...0xFEFE:
            other[.arabic, default: 0] += 1
        case 0x900...0x97F: other[.devanagari, default: 0] += 1
        case 0x980...0x9FF: other[.bengali, default: 0] += 1
        case 0xB80...0xBFF: other[.tamil, default: 0] += 1
        case 0xC00...0xC7F: other[.telugu, default: 0] += 1
        case 0xE00...0xE7F: other[.thai, default: 0] += 1
        default: break
        }
    }
}

/// Finds the language of a text. The app supplies a statistical recogniser for ambiguous scripts.
public struct LanguageDetector: Sendable {
    public typealias Recognizer = @Sendable (_ text: String, _ hints: [Language]) -> Language?

    private let recognizer: Recognizer?

    public init(recognizer: Recognizer? = nil) {
        self.recognizer = recognizer
    }

    public func language(of text: String, hints: [Language] = []) -> Language? {
        let profile = ScriptProfile(text)
        if profile.hasNoLetters { return nil }
        if let proven = profile.provenLanguage { return proven }
        // Kanji-only labels are common in Japanese interfaces: believe the hint over the statistics.
        if profile.dominant == .han {
            if hints.contains(.japanese) { return .japanese }
            if let chinese = hints.first(where: { $0.base == "zh" }) { return chinese }
            return ChineseVariant.language(of: text)
        }
        if let guess = recognizer?(text, hints) { return guess }
        return hints.first { $0.script == profile.dominant }
    }
}

/// Tells Simplified from Traditional Chinese by characters that exist in only one of them.
enum ChineseVariant {
    private static let simplified = Set("们这个来时对会说国过学发经东车长门问间见听书开关电话语请让还没马鸟鱼风飞习乐买卖")
    private static let traditional = Set("們這個來時對會說國過學發經東車長門問間見聽書開關電話語請讓還沒馬鳥魚風飛習樂買賣")

    static func language(of text: String) -> Language {
        var balance = 0
        for character in text {
            if simplified.contains(character) { balance += 1 }
            if traditional.contains(character) { balance -= 1 }
        }
        return balance < 0 ? .traditionalChinese : .simplifiedChinese
    }
}
