import Foundation

public enum TextSimilarity {
    /// The letters and digits of a text, folded so that OCR noise in punctuation, case and
    /// spacing does not make two readings of the same label look different.
    public static func fingerprint(_ text: String) -> String {
        let folded = text.precomposedStringWithCompatibilityMapping.lowercased()
        return String(String.UnicodeScalarView(folded.unicodeScalars.filter { $0.properties.isAlphabetic || $0.properties.numericType != nil }))
    }

    /// 1 for equal texts, 0 for unrelated ones.
    public static func ratio(_ a: String, _ b: String) -> Double {
        if a == b { return 1 }
        let left = Array(a.unicodeScalars), right = Array(b.unicodeScalars)
        let longest = max(left.count, right.count)
        guard longest > 0, !left.isEmpty, !right.isEmpty else { return 0 }
        // Lengths alone can already rule a match out.
        if Double(min(left.count, right.count)) / Double(longest) < 0.4 { return 0 }
        return 1 - Double(distance(left, right)) / Double(longest)
    }

    private static func distance(_ a: [Unicode.Scalar], _ b: [Unicode.Scalar]) -> Int {
        var previous = Array(0...b.count)
        var current = previous
        for i in 1...a.count {
            current[0] = i
            for j in 1...b.count {
                let substitution = previous[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1)
                current[j] = min(substitution, previous[j] + 1, current[j - 1] + 1)
            }
            swap(&previous, &current)
        }
        return previous[b.count]
    }
}
