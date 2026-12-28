import ScreenLingoCore
import ScreenLingoKit
import SwiftUI

struct TextView: View {
    @Environment(AppModel.self) private var model
    @State private var input = ""
    @State private var translation = ""
    @State private var isFinal = false
    @State private var detected: Language?
    @State private var failure: TranslationFailure?
    @FocusState private var isTyping: Bool
    private let library = PhraseLibrary.shared

    var body: some View {
        @Bindable var model = model
        NavigationStack {
            List {
                Section {
                    LanguageBar(
                        source: $model.preferences.source, target: $model.preferences.target, detected: detected, onSwap: swap
                    )
                    .listRowInsets(.init())
                    editor
                    if !translation.isEmpty { result }
                    if let failure { FailureRow(failure: failure) }
                }
                if input.isEmpty { history }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Text")
            .toolbar {
                SettingsButton()
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") { isTyping = false }
                }
            }
        }
        .task(id: Key(text: input, preferences: model.preferences)) { await translate() }
        .onChange(of: model.incoming, initial: true) { _, incoming in
            guard case .text(let text) = incoming else { return }
            model.incoming = nil
            input = text
        }
    }

    private struct Key: Equatable {
        var text: String
        var source: Language?, target: Language, tone: Tone, engine: EngineChoice

        init(text: String, preferences: Preferences) {
            self.text = text
            source = preferences.source
            target = preferences.target
            tone = preferences.tone
            engine = preferences.engine
        }
    }

    private var editor: some View {
        VStack(alignment: .trailing, spacing: 8) {
            TextField("Type or paste a text", text: $input, axis: .vertical)
                .font(.title3)
                .lineLimit(3...14)
                .focused($isTyping)
                .written(in: model.preferences.source ?? detected)
            HStack(spacing: 22) {
                if input.isEmpty {
                    PasteButton(payloadType: String.self) { texts in input = texts.first ?? "" }
                        .buttonBorderShape(.capsule)
                        .labelStyle(.titleAndIcon)
                        .tint(.secondary)
                } else {
                    if let language = model.preferences.source ?? detected { SpeakButton(text: input, language: language) }
                    Button("Clear", systemImage: "xmark") { input = "" }
                }
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
        }
        .padding(.vertical, 4)
    }

    private var result: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(translation)
                .font(.title3.weight(.semibold))
                .opacity(isFinal ? 1 : 0.65)
                .textSelection(.enabled)
                .written(in: model.preferences.target)
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 22) {
                SpeakButton(text: translation, language: model.preferences.target)
                CopyButton(text: translation)
                ShareLink(item: translation)
                Spacer()
                tone
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
        }
        .padding(.vertical, 6)
        .animation(.easeOut(duration: 0.2), value: isFinal)
    }

    private var tone: some View {
        @Bindable var model = model
        return Picker("Tone", selection: $model.preferences.tone) {
            ForEach(Tone.allCases, id: \.self) { Text($0.title).tag($0) }
        }
        .labelsHidden()
        .fixedSize()
    }

    @ViewBuilder private var history: some View {
        let starred = library.phrases.filter(\.isStarred)
        let recent = library.phrases.filter { !$0.isStarred }
        if !starred.isEmpty { Section("Saved") { rows(starred) } }
        if !recent.isEmpty { Section("Recent") { rows(recent) } }
    }

    private func rows(_ phrases: [Phrase]) -> some View {
        ForEach(phrases) { phrase in
            Button { open(phrase) } label: {
                VStack(alignment: .leading, spacing: 3) {
                    Text(phrase.translation).lineLimit(3)
                    Text(phrase.source).font(.footnote).foregroundStyle(.secondary).lineLimit(2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .swipeActions(edge: .leading) {
                Button(phrase.isStarred ? "Unsave" : "Save", systemImage: phrase.isStarred ? "star.slash" : "star") {
                    library.toggleStar(phrase)
                }
                .tint(.gray)
            }
            .swipeActions { Button("Delete", systemImage: "trash", role: .destructive) { library.delete(phrase) } }
        }
    }

    private func open(_ phrase: Phrase) {
        model.preferences.target = phrase.to
        input = phrase.source
    }

    private func swap() {
        guard let source = model.preferences.source ?? detected else { return }
        let oldTarget = model.preferences.target
        if !translation.isEmpty { input = translation }
        model.preferences.source = oldTarget
        model.preferences.target = source
    }

    private func translate() async {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        failure = nil
        guard !text.isEmpty else {
            translation = ""
            detected = nil
            return
        }
        isFinal = false
        // A request for every letter would be money for nothing.
        try? await Task.sleep(for: .milliseconds(450))
        guard !Task.isCancelled else { return }
        // Paragraphs travel separately, so a long text starts to appear sooner.
        let paragraphs = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        let segments = paragraphs.enumerated()
            .filter { !$0.element.trimmingCharacters(in: .whitespaces).isEmpty }
            .map { Segment(id: $0.offset, text: $0.element) }
        var texts: [Int: String] = [:]
        for await event in model.center.translator.events(for: model.preferences.request(segments, kind: .message)) {
            guard !Task.isCancelled else { return }
            switch event {
            case .texts(let new, let stage):
                texts.merge(new) { $1 }
                translation = paragraphs.indices.map { texts[$0] ?? paragraphs[$0] }.joined(separator: "\n")
                if stage == .final { isFinal = true }
            case .detected(let language): detected = language
            case .failure(let failure, _): self.failure = failure
            }
        }
        guard !Task.isCancelled, !texts.isEmpty else { return }
        isFinal = true
        library.add(Phrase(
            source: text, translation: translation, from: model.preferences.source ?? detected, to: model.preferences.target
        ))
    }
}

extension Tone {
    var title: LocalizedStringKey {
        switch self {
        case .automatic: "Automatic tone"
        case .natural: "Natural"
        case .literal: "Literal"
        case .formal: "Formal"
        case .casual: "Casual"
        }
    }
}
