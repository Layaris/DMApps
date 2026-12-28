import ScreenLingoCore
import ScreenLingoKit
import SwiftUI

struct SettingsView: View {
    var start: SettingsPlace?

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var path: [SettingsPlace] = []

    var body: some View {
        @Bindable var model = model
        NavigationStack(path: $path) {
            Form {
                Section {
                    NavigationLink(value: SettingsPlace.engines) {
                        LabeledContent("Engine") { Text(model.preferences.engine.name) }
                    }
                    Picker("Style", selection: $model.preferences.tone) {
                        ForEach(Tone.allCases, id: \.self) { Text($0.name).tag($0) }
                    }
                    NavigationLink("Your instructions") { InstructionsView() }
                    NavigationLink("Names and stories") { GlossariesView() }
                    NavigationLink("Languages on this iPhone", value: SettingsPlace.languages)
                } header: {
                    Text("Translation")
                } footer: {
                    Text("The style and your instructions apply to language models. Apple Translate, DeepL and Google ignore them.")
                }
                Section {
                    NavigationLink("Spending", value: SettingsPlace.usage)
                    CurrencyPicker(code: $model.preferences.homeCurrency)
                } footer: {
                    Text("Prices on menus are also shown in this currency.")
                }
                Section {
                    NavigationLink("Action button, Safari and other apps", value: SettingsPlace.shortcuts)
                    NavigationLink("Notifications from other apps") { NotificationsGuide() }
                    NavigationLink("Storage") { StorageView() }
                    NavigationLink("About ScreenLingo") { AboutView() }
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close", systemImage: "xmark") { dismiss() } }
            }
            .navigationDestination(for: SettingsPlace.self) { place in
                switch place {
                case .engines: EnginesView()
                case .languages: LanguagesView()
                case .usage: UsageView()
                case .shortcuts: ShortcutsGuide()
                }
            }
        }
        .tint(.primary)
        .onAppear { if let start, path.isEmpty { path = [start] } }
    }
}

extension EngineChoice {
    var name: String {
        switch self {
        case .onDevice: String(localized: "Apple Translate")
        case .appleIntelligence: "Apple Intelligence"
        case .claude: "Claude"
        case .openAI: "OpenAI"
        case .gemini: "Gemini"
        case .deepL: "DeepL"
        case .google: "Google Translate"
        case .custom: String(localized: "Your own server")
        }
    }

    var summary: String {
        switch self {
        case .onDevice: String(localized: "On the iPhone, without a connection. Free.")
        case .appleIntelligence: String(localized: "On the iPhone, more fluent and slower. Free.")
        case .claude: String(localized: "Follows context, names and style. Needs an API key.")
        case .openAI: String(localized: "Follows context, names and style. Needs an API key.")
        case .gemini: String(localized: "Follows context, names and style. Needs an API key.")
        case .deepL: String(localized: "Dependable for documents. Needs an API key.")
        case .google: String(localized: "The widest choice of languages. Needs an API key.")
        case .custom: String(localized: "Any server that speaks the OpenAI or the Anthropic format, such as Ollama.")
        }
    }

    /// Where the provider hands out keys.
    var keyPage: URL? {
        switch self {
        case .claude: URL(string: "https://platform.claude.com/settings/keys")
        case .openAI: URL(string: "https://platform.openai.com/api-keys")
        case .gemini: URL(string: "https://aistudio.google.com/apikey")
        case .deepL: URL(string: "https://www.deepl.com/your-account/keys")
        case .google: URL(string: "https://console.cloud.google.com/apis/credentials")
        default: nil
        }
    }
}

extension Tone {
    var name: LocalizedStringKey {
        switch self {
        case .automatic: "Suited to the text"
        case .natural: "Natural"
        case .literal: "Literal"
        case .formal: "Formal"
        case .casual: "Casual"
        }
    }
}

private struct CurrencyPicker: View {
    @Binding var code: String

    var body: some View {
        Picker("Your currency", selection: $code) {
            ForEach(Self.sorted, id: \.self) { code in
                Text("\(Locale.current.localizedString(forCurrencyCode: code) ?? code) (\(code))").tag(code)
            }
        }
        .pickerStyle(.navigationLink)
    }

    private static let sorted = Locale.commonISOCurrencyCodes.sorted {
        (Locale.current.localizedString(forCurrencyCode: $0) ?? $0)
            .localizedStandardCompare(Locale.current.localizedString(forCurrencyCode: $1) ?? $1) == .orderedAscending
    }
}

/// What the reader always wants from a language model.
private struct InstructionsView: View {
    @Environment(AppModel.self) private var model
    @State private var text = ""

    var body: some View {
        Form {
            Section {
                TextField("Leave the names of places as they are. Convert prices into euros.", text: $text, axis: .vertical)
                    .lineLimit(5...16)
            } footer: {
                Text("Added to every translation made by Claude, OpenAI, Gemini, or your own server.")
            }
        }
        .navigationTitle("Your instructions")
        .onAppear { text = model.preferences.instructions }
        // Saved on the way out: every change starts translations over.
        .onDisappear { model.preferences.instructions = text.trimmingCharacters(in: .whitespacesAndNewlines) }
    }
}

private struct LimitPicker: View {
    let title: LocalizedStringKey
    @Binding var limit: Int?

    var body: some View {
        Picker(title, selection: $limit) {
            ForEach([30, 100, 200, 500], id: \.self) { Text("The latest \($0)").tag(Int?.some($0)) }
            Text("All of them").tag(Int?.none)
        }
    }
}

private struct StorageView: View {
    @Environment(AppModel.self) private var model
    @State private var count: Int?
    @State private var asks: Wipe?

    private enum Wipe: Identifiable { case images, transcripts, pages; var id: Self { self } }

    var body: some View {
        @Bindable var model = model
        Form {
            Section("Images") {
                Toggle("Keep translated images", isOn: $model.preferences.images.keepsPhotos)
                Toggle("Keep screens translated with one press", isOn: $model.preferences.images.keepsScreenshots)
                LimitPicker(title: "Keep", limit: $model.preferences.images.limit)
                Button("Delete all images", role: .destructive) { asks = .images }
                    .disabled(model.images.records.isEmpty)
            }
            Section {
                Toggle("Keep transcripts", isOn: $model.preferences.voice.keepsTranscripts)
                LimitPicker(title: "Keep", limit: $model.preferences.voice.transcriptLimit)
                Button("Delete all transcripts", role: .destructive) { asks = .transcripts }
                    .disabled(model.transcripts.transcripts.isEmpty)
            } header: {
                Text("Transcripts")
            } footer: {
                Text("Without transcripts there are no recordings either. Transcripts in a folder stay, however many there are.")
            }
            Section {
                LabeledContent("Translations kept") { if let count { Text(count, format: .number) } else { ProgressView() } }
                Button("Forget them") {
                    Task {
                        await model.center.cache.clear()
                        await model.center.cache.save()
                        count = 0
                    }
                }
                .disabled(count == 0)
            } footer: {
                Text("A text that comes back is not translated, or paid for, twice.")
            }
            Section {
                Button("Delete all web pages", role: .destructive) { asks = .pages }
                    .disabled(PageLibrary.shared.pages.isEmpty)
            } footer: {
                Text("Everything stays on this iPhone. Only what you translate goes to the engine you choose: the text, and the photo of a menu.")
            }
        }
        .tint(.marker)
        .navigationTitle("Storage")
        .task { count = await model.center.cache.count }
        .confirmationDialog(
            "This cannot be undone.", isPresented: Binding { asks != nil } set: { if !$0 { asks = nil } },
            titleVisibility: .visible, presenting: asks
        ) { wipe in
            Button("Delete", role: .destructive) {
                switch wipe {
                case .images: model.images.records.forEach(model.images.delete)
                case .transcripts: model.transcripts.transcripts.map(\.id).forEach(model.transcripts.delete)
                case .pages: PageLibrary.shared.pages.forEach(PageLibrary.shared.delete)
                }
            }
        }
    }
}

private struct AboutView: View {
    private var version: String {
        let info = Bundle.main.infoDictionary ?? [:]
        return "\(info["CFBundleShortVersionString"] ?? "1.0") (\(info["CFBundleVersion"] ?? "1"))"
    }

    var body: some View {
        Form {
            LabeledContent("Version", value: version)
            Section {
                Text("ScreenLingo is free software under the MIT licence. It has no accounts, no advertising and no analytics.")
                Text("Exchange rates are the daily reference rates of the European Central Bank.")
            }
        }
        .navigationTitle("About ScreenLingo")
    }
}
