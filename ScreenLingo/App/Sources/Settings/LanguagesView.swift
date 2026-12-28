import ScreenLingoCore
import ScreenLingoKit
import SwiftUI
import Translation

/// Downloads what the iPhone needs to translate without a connection.
struct LanguagesView: View {
    @Environment(AppModel.self) private var model
    @State private var languages: [Language] = []
    @State private var status: [Language: LanguageAvailability.Status] = [:]
    @State private var configuration: TranslationSession.Configuration?
    @State private var downloading: Language?
    @State private var isLoaded = false

    var body: some View {
        @Bindable var model = model
        List {
            Section {
                LabeledContent("Into") { Text(model.preferences.target.localName) }
            } footer: {
                Text("Each language is downloaded once and takes about 100 MB. iPhone asks for confirmation.")
            }
            Section("From") {
                ForEach(languages, id: \.self) { language in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(language.localName)
                            Text(language.nativeName).font(.footnote).foregroundStyle(.secondary)
                        }
                        Spacer()
                        switch status[language] {
                        case .installed:
                            Image(systemName: "checkmark").foregroundStyle(.secondary).accessibilityLabel("Downloaded")
                        case .supported where downloading == language: ProgressView()
                        case .supported:
                            Button("Download") { download(language) }.buttonStyle(.bordered).buttonBorderShape(.capsule)
                                .disabled(downloading != nil)
                        default: EmptyView()
                        }
                    }
                }
            }
        }
        .overlay {
            if !isLoaded { ProgressView() } else if languages.isEmpty {
                ContentUnavailableView(
                    "Not available", systemImage: "translate",
                    description: Text("This device does not offer Apple Translate.")
                )
            }
        }
        .navigationTitle("Languages on this iPhone")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: model.preferences.target) { await load() }
        .translationTask(configuration) { session in
            nonisolated(unsafe) let session = session
            // The system shows its own sheet; cancelling it is not a failure.
            try? await session.prepareTranslation()
            if let language = downloading {
                status[language] = await AppleTranslator.status(from: language, to: model.preferences.target)
            }
            downloading = nil
            model.keysDidChange()
        }
    }

    private func load() async {
        let target = model.preferences.target
        status = [:]
        let supported = await AppleTranslator.supportedLanguages().filter { $0 != target }
        guard !Task.isCancelled else { return }
        languages = supported.sorted { $0.localName.localizedStandardCompare($1.localName) == .orderedAscending }
        isLoaded = true
        // Asking about each takes a moment, so the answers appear in the list one by one.
        for language in languages {
            let state = await AppleTranslator.status(from: language, to: target)
            guard !Task.isCancelled else { return }
            if state == .unsupported { languages.removeAll { $0 == language } } else { status[language] = state }
        }
    }

    private func download(_ language: Language) {
        downloading = language
        let next = TranslationSession.Configuration(
            source: language.locale, target: model.preferences.target.locale, preferredStrategy: .lowLatency
        )
        // Asking again for the same pair, after a refusal, needs a push to run once more.
        if configuration == next { configuration?.invalidate() } else { configuration = next }
    }
}
