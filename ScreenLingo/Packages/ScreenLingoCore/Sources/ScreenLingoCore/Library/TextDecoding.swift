import Foundation

/// Reads text files whose encoding nobody wrote down.
public enum TextDecoding {
    public static func string(from data: Data) -> String {
        if data.starts(with: [0xEF, 0xBB, 0xBF]) { return String(decoding: data.dropFirst(3), as: UTF8.self) }
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]) {
            if let text = String(data: data, encoding: .utf16) { return text }
        }
        if let text = String(data: data, encoding: .utf8) { return text }
        // Several East Asian encodings accept the same bytes. The right one yields common characters.
        let candidates = [String.Encoding.japaneseEUC, .shiftJIS, gb18030, eucKR, big5]
            .compactMap { String(data: data, encoding: $0) }
        if let best = candidates.max(by: { plausibility($0) < plausibility($1) }), plausibility(best) > 0.6 {
            return best
        }
        return String(data: data, encoding: .windowsCP1252) ?? String(decoding: data, as: UTF8.self)
    }

    private static let gb18030 = String.Encoding(rawValue: 0x8000_0632)
    private static let eucKR = String.Encoding(rawValue: 0x8000_0940)
    private static let big5 = String.Encoding(rawValue: 0x8000_0A03)

    private static func plausibility(_ text: String) -> Double {
        var good = 0.0, total = 0.0
        for scalar in text.unicodeScalars.prefix(4000) where scalar.value > 0x7F {
            total += 1
            switch scalar.value {
            case 0x3041...0x3096, 0x30A1...0x30FC, 0xAC00...0xD7A3: good += 1
            case 0x4E00...0x9FFF: good += common.contains(scalar) ? 1 : 0.62
            case 0x3000...0x303F, 0xFF00...0xFF60, 0x2010...0x2026: good += 0.9
            case 0xFF61...0xFF9F: good += 0.05
            default: break
            }
        }
        return total == 0 ? 0 : good / total
    }

    private static let common = Set(
        "的一是不了在人有我他这這个個们們中来來上大为為和国國地到以说說时時要就出会會可也你对對生能而子那得于着下自之年过過发發后後作里日本今見行言話思彼女私何方手前家間事気物心目者".unicodeScalars
    )
}
