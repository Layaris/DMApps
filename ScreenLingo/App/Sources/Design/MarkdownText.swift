import SwiftUI

/// Sets what a language model writes: paragraphs, short lists and bold words.
struct MarkdownText: View {
    private let lines: [Line]

    init(_ text: String) {
        lines = text.split(whereSeparator: \.isNewline).compactMap(Line.init)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(lines.indices, id: \.self) { index in
                let line = lines[index]
                if let marker = line.marker {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(verbatim: marker).foregroundStyle(.secondary).monospacedDigit()
                        Text(line.text)
                    }
                    .accessibilityElement(children: .combine)
                } else {
                    Text(line.text).fontWeight(line.isHeading ? .semibold : nil)
                }
            }
        }
        .textSelection(.enabled)
    }

    private struct Line {
        /// The bullet or the number of an item of a list.
        var marker: String?
        var isHeading = false
        var text: AttributedString

        init?(_ source: Substring) {
            var words = source.drop { $0.isWhitespace }
            if let item = words.prefixMatch(of: #/(?:[-*•]|(\d{1,3}[.)]))\s+/#) {
                marker = item.1.map { String($0) } ?? "•"
                words = words[item.range.upperBound...]
            } else if let heading = words.prefixMatch(of: #/\#{1,6}\s+/#) {
                isHeading = true
                words = words[heading.range.upperBound...]
            }
            guard !words.isEmpty else { return nil }
            let inline = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
            text = (try? AttributedString(markdown: String(words), options: inline)) ?? AttributedString(String(words))
        }
    }
}
