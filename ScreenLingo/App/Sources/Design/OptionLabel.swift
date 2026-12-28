import SwiftUI

/// A row of a list: a symbol, what the row does, and a line about it.
struct OptionLabel: View {
    let title: LocalizedStringKey
    let detail: LocalizedStringKey
    let symbol: String

    /// Symbols grow with the text, and so does the column they stand in.
    @ScaledMetric(relativeTo: .body) private var column = 28

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: symbol).frame(width: column).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(detail).font(.footnote).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .contentShape(.rect)
    }
}
