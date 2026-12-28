import ScreenLingoCore
import ScreenLingoKit
import SwiftUI

/// A text and its translation, for the panels that open over other apps.
struct QuickTranslation: View {
    let text: String
    /// Puts the translation in the place of the selected text, where the app allows it.
    var onReplace: ((String) -> Void)?

    @State private var preferences = TranslationCenter.storedPreferences()
    @State private var center: TranslationCenter?
    @State private var translation = ""
    @State private var isFinal = false
    @State private var detected: Language?
    @State private var failure: TranslationFailure?
    @State private var hasCopied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            LanguageBar(source: $preferences.source, target: $preferences.target, detected: detected)
            if translation.isEmpty, failure == nil {
                ProgressView().frame(maxWidth: .infinity)
            } else {
                Text(translation)
                    .font(.title3.weight(.semibold))
                    .opacity(isFinal ? 1 : 0.65)
                    .textSelection(.enabled)
                    .written(in: preferences.target)
            }
            if let failure { FailureRow(failure: failure) }
            Text(text).font(.callout).foregroundStyle(.secondary).textSelection(.enabled).written(in: detected)
            if !translation.isEmpty {
                HStack(spacing: 10) {
                    Button(hasCopied ? "Copied" : "Copy") {
                        UIPasteboard.general.string = translation
                        hasCopied = true
                    }
                    .buttonStyle(.quiet)
                    if let onReplace { Button("Replace") { onReplace(translation) }.buttonStyle(.marker) }
                }
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .task(id: [preferences.source?.code, preferences.target.code]) { await translate() }
    }

    private func translate() async {
        let center = center ?? TranslationCenter(preferences: preferences)
        self.center = center
        await center.start()
        translation = ""
        failure = nil
        isFinal = false
        let request = preferences.request([Segment(id: 0, text: text)], kind: .message)
        for await event in center.translator.events(for: request) {
            switch event {
            case .texts(let texts, let stage):
                translation = texts[0] ?? translation
                isFinal = stage == .final
            case .detected(let language): detected = language
            case .failure(let failure, _): self.failure = failure
            }
        }
        isFinal = true
        await center.cache.save()
    }
}
