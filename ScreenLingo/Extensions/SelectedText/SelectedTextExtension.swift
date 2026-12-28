import ExtensionKit
import SwiftUI
import TranslationUIProvider

/// Answers "Translate" in the menu of selected text, once ScreenLingo is the default translation app.
@main
struct SelectedTextExtension: TranslationUIProviderExtension {
    var body: some TranslationUIProviderExtensionScene {
        TranslationUIProviderSelectedTextScene { context in
            SelectedTextView(context: context)
        }
    }
}

private struct SelectedTextView: View {
    let context: any TranslationUIProviderContext

    var body: some View {
        let text = context.inputText.map { String($0.characters) } ?? ""
        ScrollView {
            if text.isEmpty {
                ContentUnavailableView("No text selected", systemImage: "character.cursor.ibeam")
            } else if context.allowsReplacement {
                QuickTranslation(text: text) { context.finish(translation: AttributedString($0)) }
            } else {
                QuickTranslation(text: text)
            }
        }
    }
}
