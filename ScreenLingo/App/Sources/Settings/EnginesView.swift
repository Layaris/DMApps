import ScreenLingoCore
import ScreenLingoKit
import SwiftUI

struct EnginesView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        Form {
            Section {
                ForEach(EngineChoice.allCases) { engine in
                    Button { model.preferences.engine = engine } label: { row(engine) }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(model.preferences.engine == engine ? .isSelected : [])
                }
            }
            EngineSetup(engine: model.preferences.engine).id(model.preferences.engine)
            if model.preferences.engine != .onDevice {
                Section {
                    Toggle("Show a draft at once", isOn: $model.preferences.showsDraft).tint(.marker)
                } footer: {
                    Text("Apple Translate answers immediately, and \(model.preferences.engine.name) replaces its text a moment later.")
                }
            }
        }
        .navigationTitle("Engine")
        .animation(.smooth, value: model.preferences.engine)
    }

    private func row(_ engine: EngineChoice) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(engine.name)
                Text(engine.summary).font(.footnote).foregroundStyle(.secondary)
            }
            Spacer()
            if model.preferences.engine == engine {
                Image(systemName: "checkmark").fontWeight(.semibold).accessibilityHidden(true)
            }
        }
        .contentShape(.rect)
    }
}

/// The key, the model and a test for one engine.
struct EngineSetup: View {
    let engine: EngineChoice

    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL
    @State private var key = ""
    @State private var outcome: Outcome?
    @FocusState private var isEditing: Bool

    private enum Outcome: Equatable { case testing, works, failed(String) }

    var body: some View {
        if engine.needsKey || engine == .custom {
            @Bindable var model = model
            Section {
                if engine == .custom {
                    Picker("Format", selection: $model.preferences.customFormat) {
                        Text(verbatim: "OpenAI").tag(ServerFormat.openAI)
                        Text(verbatim: "Anthropic").tag(ServerFormat.anthropic)
                    }
                    TextField("http://192.168.1.10:11434/v1", text: $model.preferences.customServer)
                        .keyboardType(.URL).accessibilityLabel("Address")
                    TextField("Model", text: $model.preferences.customModel)
                }
                HStack {
                    SecureField(engine == .custom ? "API key, if it needs one" : "API key", text: $key)
                        .focused($isEditing).submitLabel(.done).onSubmit(test)
                    if key.isEmpty {
                        PasteButton(payloadType: String.self) { strings in
                            Task { @MainActor in
                                key = strings.first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                                test()
                            }
                        }
                        .labelStyle(.titleOnly).buttonBorderShape(.capsule).tint(.gray)
                    } else {
                        Button("Remove the key", systemImage: "xmark.circle.fill") {
                            key = ""
                            store()
                            outcome = nil
                        }
                        .labelStyle(.iconOnly).foregroundStyle(.secondary).buttonStyle(.plain)
                    }
                }
                if let name = modelName {
                    LabeledContent("Model") {
                        TextField("Model", text: name).multilineTextAlignment(.trailing)
                    }
                }
                Button(action: test) {
                    HStack {
                        Text("Check that it works")
                        Spacer()
                        switch outcome {
                        case .testing: ProgressView()
                        case .works: Image(systemName: "checkmark.circle.fill").accessibilityLabel("It works")
                        default: EmptyView()
                        }
                    }
                }
                .disabled(engine.needsKey && key.isEmpty || outcome == .testing)
                if case .failed(let message) = outcome {
                    Text(message).font(.subheadline).foregroundStyle(.red)
                }
            } header: {
                Text(engine.name)
            } footer: {
                VStack(alignment: .leading, spacing: 8) {
                    Text("The key stays in the Keychain of this iPhone and is sent to the provider only.")
                    if let page = engine.keyPage {
                        Button("Where to get a key") { openURL(page) }
                            .font(.footnote.weight(.semibold)).buttonStyle(.plain).underline()
                    }
                }
            }
            .textInputAutocapitalization(.never).autocorrectionDisabled()
            .onAppear { key = SecretStore().key(for: engine) }
            .onChange(of: isEditing) { _, isEditing in if !isEditing { store() } }
            .onDisappear(perform: store)
        }
    }

    private var modelName: Binding<String>? {
        @Bindable var model = model
        switch engine {
        case .claude: return $model.preferences.claudeModel
        case .openAI: return $model.preferences.openAIModel
        case .gemini: return $model.preferences.geminiModel
        default: return nil
        }
    }

    private func store() {
        let secrets = SecretStore()
        let clean = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard secrets.key(for: engine) != clean else { return }
        if secrets.setKey(clean, for: engine) {
            model.keysDidChange()
        } else {
            outcome = .failed(String(localized: "The key could not be saved in the Keychain."))
        }
    }

    private func test() {
        store()
        guard !key.isEmpty || engine == .custom else { return }
        outcome = .testing
        Task {
            do {
                await model.center.apply(model.preferences)
                try await model.center.test(engine)
                outcome = .works
            } catch {
                outcome = .failed(TranslationFailure(networkError: error).message)
            }
        }
    }
}
