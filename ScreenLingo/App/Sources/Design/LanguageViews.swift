import ScreenLingoCore
import ScreenLingoKit
import SwiftUI

/// From which language into which: the same bar at the top of every kind of translation.
struct LanguageBar: View {
    @Binding var source: Language?
    @Binding var target: Language
    /// Shown while the source is recognised automatically.
    var detected: Language?
    /// Whether the source may be left to the app to recognise.
    var allowsAutomatic = true
    var onSwap: (() -> Void)?

    @State private var choosing: Side?
    private enum Side: String, Identifiable { case source, target; var id: String { rawValue } }

    var body: some View {
        HStack(spacing: 4) {
            side(sourceTitle, note: source == nil && detected != nil ? "Detected" : nil, .source)
                .accessibilityLabel(Text("From \(sourceTitle)"))
            if let onSwap {
                Button("Swap languages", systemImage: "arrow.left.arrow.right", action: onSwap)
                    .labelStyle(.iconOnly)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 44, height: 44)
                    .contentShape(.rect)
                    .buttonStyle(.plain)
                    .disabled((source ?? detected) == nil)
            } else {
                Image(systemName: "arrow.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 44)
                    .accessibilityHidden(true)
            }
            side(target.localName, .target)
                .accessibilityLabel(Text("Into \(target.localName)"))
        }
        .sheet(item: $choosing) { side in
            switch side {
            case .source:
                LanguagePicker(title: "Translate from", selection: $source, allowsAutomatic: allowsAutomatic)
            case .target:
                LanguagePicker(
                    title: "Translate into", selection: Binding { target } set: { target = $0 ?? target },
                    allowsAutomatic: false
                )
            }
        }
    }

    private var sourceTitle: String { (source ?? detected)?.localName ?? String(localized: "Any language") }

    /// Each side stands at its own margin, with the arrows that mark a choice everywhere in iOS.
    private func side(_ title: String, note: LocalizedStringKey? = nil, _ side: Side) -> some View {
        Button { choosing = side } label: {
            HStack(spacing: 6) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.subheadline.weight(.semibold)).lineLimit(2).minimumScaleFactor(0.8)
                    if let note { Text(note).font(.caption).foregroundStyle(.secondary) }
                }
                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: side == .source ? .leading : .trailing)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}

extension Language {
    /// The name in the language of the interface.
    var localName: String { name(in: Locale.current) }
}

struct LanguagePicker: View {
    let title: LocalizedStringKey
    @Binding var selection: Language?
    var allowsAutomatic = true

    @Environment(\.dismiss) private var dismiss
    @AppStorage("recentLanguages") private var recentCodes = ""
    @State private var search = ""

    var body: some View {
        NavigationStack {
            List {
                if allowsAutomatic, search.isEmpty {
                    Section {
                        row(nil, name: String(localized: "Recognise automatically"), detail: nil)
                    } footer: {
                        Text("Choosing a language makes reading more accurate, above all for Japanese and Chinese.")
                    }
                }
                if search.isEmpty, !recents.isEmpty {
                    Section("Recent") { ForEach(recents, id: \.self) { row($0) } }
                }
                Section { ForEach(results, id: \.self) { row($0) } }
            }
            .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always))
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark") { dismiss() }
                }
            }
            .overlay { if results.isEmpty { ContentUnavailableView.search(text: search) } }
        }
        .presentationDetents([.large])
    }

    private var recents: [Language] { recentCodes.split(separator: ",").map { Language(String($0)) } }

    private var results: [Language] {
        let sorted = Language.catalog.sorted { $0.localName.localizedStandardCompare($1.localName) == .orderedAscending }
        guard !search.isEmpty else { return sorted }
        return sorted.filter {
            $0.localName.localizedStandardContains(search) || $0.nativeName.localizedStandardContains(search)
        }
    }

    private func row(_ language: Language) -> some View {
        row(language, name: language.localName, detail: language.nativeName)
    }

    private func row(_ language: Language?, name: String, detail: String?) -> some View {
        Button {
            selection = language
            if let language {
                recentCodes = ([language] + recents.filter { $0 != language }).prefix(4).map(\.code).joined(separator: ",")
            }
            dismiss()
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(name)
                    if let detail, detail.caseInsensitiveCompare(name) != .orderedSame {
                        Text(detail).font(.footnote).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if selection == language {
                    Image(systemName: "checkmark").fontWeight(.semibold).accessibilityHidden(true)
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selection == language ? .isSelected : [])
    }
}
