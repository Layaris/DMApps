import ScreenLingoCore
import NaturalLanguage
import SwiftUI

/// A text whose words can be tapped to look them up.
struct TappableText: View {
    let text: String
    let language: Language?

    @State private var selected: Word?

    struct Word: Identifiable, Hashable {
        var text: String
        var sentence: String
        var range: Range<Int>
        var id: Int { range.lowerBound }
    }

    var body: some View {
        Text(attributed)
            .tint(.primary)
            .written(in: language)
            .environment(\.openURL, OpenURLAction { url in
                guard let start = url.host().flatMap(Int.init) else { return .systemAction }
                selected = words.first { $0.range.lowerBound == start }
                return .handled
            })
            .sheet(item: $selected) { word in
                WordSheet(word: word.text, sentence: word.sentence, language: language)
            }
            .accessibilityLabel(text)
            .accessibilityHint("Double-tap to look up words")
    }

    private var words: [Word] {
        let tokenizer = NLTokenizer(unit: .word)
        tokenizer.string = text
        if let language { tokenizer.setLanguage(NLLanguage(language.code)) }
        let sentences = NLTokenizer(unit: .sentence)
        sentences.string = text
        return tokenizer.tokens(for: text.startIndex..<text.endIndex).compactMap { range in
            guard !ScriptProfile(text[range]).hasNoLetters else { return nil }
            let start = text.distance(from: text.startIndex, to: range.lowerBound)
            let sentence = sentences.tokenRange(at: range.lowerBound)
            return Word(
                text: String(text[range]), sentence: String(text[sentence]).trimmingCharacters(in: .whitespacesAndNewlines),
                range: start..<start + text.distance(from: range.lowerBound, to: range.upperBound)
            )
        }
    }

    private var attributed: AttributedString {
        var result = AttributedString(text)
        for word in words {
            let start = result.index(result.startIndex, offsetByCharacters: word.range.lowerBound)
            let end = result.index(start, offsetByCharacters: word.range.count)
            result[start..<end].link = URL(string: "word://\(word.range.lowerBound)")
            if word == selected {
                result[start..<end].backgroundColor = .marker
                result[start..<end].foregroundColor = .onMarker
            }
        }
        return result
    }
}

/// What a word means in the sentence it was found in.
struct WordSheet: View {
    let word: String
    let sentence: String
    let language: Language?

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var card: WordCard?
    @State private var translation: String?
    @State private var failure: TranslationFailure?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    heading
                    if let card { details(card) } else if let translation {
                        Text(translation).font(.title3)
                    } else if failure == nil {
                        ProgressView().frame(maxWidth: .infinity)
                    }
                    if let failure { FailureRow(failure: failure) }
                    Divider()
                    Text(sentence).font(.callout).foregroundStyle(.secondary).written(in: language)
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark") { dismiss() }
                }
                if let language, Speaker.hasVoice(for: language) {
                    ToolbarItem { SpeakButton(text: word, language: language) }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .task { await load() }
    }

    private var heading: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(card?.lemma ?? word).font(.largeTitle.bold()).written(in: language)
            HStack(spacing: 8) {
                if let reading = card?.reading, !reading.isEmpty { Text(reading) }
                if let part = card?.partOfSpeech, !part.isEmpty { Text(part).italic() }
            }
            .foregroundStyle(.secondary)
        }
        .textSelection(.enabled)
    }

    @ViewBuilder private func details(_ card: WordCard) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(card.meanings.enumerated()), id: \.offset) { index, meaning in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    if card.meanings.count > 1 {
                        Text(index + 1, format: .number).foregroundStyle(.secondary).monospacedDigit()
                    }
                    Text(meaning).font(.title3)
                }
            }
        }
        if !card.note.isEmpty { Text(card.note) }
        if !card.example.source.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text(card.example.source).written(in: language)
                Text(card.example.target).foregroundStyle(.secondary)
            }
        }
    }

    private func load() async {
        do {
            card = try await model.center.assistant().explain(word, in: sentence, source: language)
        } catch {
            // Without a language model the plain translation of the word is still worth having.
            translation = try? await model.center.translator.translate(
                word, from: language, to: model.preferences.target, kind: .screen
            )
            if translation == nil { failure = TranslationFailure(networkError: error) }
        }
    }
}

struct SpeakButton: View {
    let text: String
    let language: Language
    private let speaker = Speaker.shared

    var body: some View {
        let isSpeaking = speaker.current == text
        Button(isSpeaking ? "Stop" : "Listen", systemImage: isSpeaking ? "stop.fill" : "speaker.wave.2") {
            speaker.toggle(text, in: language)
        }
        .contentTransition(.symbolEffect(.replace))
    }
}
