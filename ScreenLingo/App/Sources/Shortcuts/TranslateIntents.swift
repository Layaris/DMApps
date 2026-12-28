import AppIntents
import ScreenLingoCore
import ScreenLingoKit
import SwiftUI
import UniformTypeIdentifiers

/// Shows a screenshot over the whole screen, translated in place. The shortcut that takes the
/// screenshot first is assigned to the Action button, Back Tap or a control.
struct TranslateScreenshotIntent: AppIntent {
    static let title: LocalizedStringResource = "Translate a screenshot in place"
    static let description = IntentDescription("Shows a screenshot over the whole screen, with its texts translated where they stand.")
    static let supportedModes: IntentModes = .foreground(.immediate)

    @Parameter(title: "Screenshot", supportedContentTypes: [.image])
    var image: IntentFile

    static var parameterSummary: some ParameterSummary { Summary("Translate \(\.$image) in place") }

    @MainActor func perform() async throws -> some IntentResult {
        AppModel.make().translateScreenshot(image.data)
        return .result()
    }
}

/// Translates a screenshot without leaving the app that is open.
struct TranslateImageIntent: AppIntent {
    static let title: LocalizedStringResource = "Translate an image"
    static let description = IntentDescription("Reads the text in a screenshot or a photo and shows it translated.")
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Image", supportedContentTypes: [.image])
    var image: IntentFile

    static var parameterSummary: some ParameterSummary { Summary("Translate \(\.$image)") }

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<String> & ShowsSnippetView {
        let preferences = TranslationCenter.storedPreferences()
        let center = TranslationCenter(preferences: preferences)
        await center.start()
        guard let picture = PhotoPreparer().decode(image.data) else { throw ReadingError.noPicture }

        let reader = ImageTranslator(
            recognizer: TextRecognizer(languages: preferences.source.map { [$0] } ?? []), style: .interface
        )
        var blocks = try await reader.read(picture).filter { !ScriptProfile($0.source).hasNoLetters }
        guard !blocks.isEmpty else { throw ReadingError.noText }
        let segments = blocks.map { Segment(id: $0.id, text: $0.source) }
        let texts = try await center.translator.translate(preferences.request(segments, kind: .screen))
        for index in blocks.indices { blocks[index].translation = texts[blocks[index].id] }

        let record = ImageRecord(
            pages: [ImageRecord.Page(blocks: blocks)], source: preferences.source, target: preferences.target,
            style: .interface
        )
        if preferences.images.keepsScreenshots {
            (AppModel.shared?.images ?? ImageLibrary()).save(record, images: [picture])
        }
        await center.cache.save()
        return .result(value: record.translatedText) { SnippetView(blocks: blocks, target: preferences.target) }
    }

    enum ReadingError: Error, CustomLocalizedStringResourceConvertible {
        case noPicture, noText

        var localizedStringResource: LocalizedStringResource {
            switch self {
            case .noPicture: "This file is not a picture."
            case .noText: "There is no text in this picture."
            }
        }
    }
}

struct TranslateTextIntent: AppIntent {
    static let title: LocalizedStringResource = "Translate a text"
    static let description = IntentDescription("Translates a text with the engine chosen in ScreenLingo.")
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Text", inputOptions: String.IntentInputOptions(multiline: true))
    var text: String

    static var parameterSummary: some ParameterSummary { Summary("Translate \(\.$text)") }

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let preferences = TranslationCenter.storedPreferences()
        let center = TranslationCenter(preferences: preferences)
        await center.start()
        let request = preferences.request([Segment(id: 0, text: text)], kind: .message)
        let translation = try await center.translator.translate(request)[0] ?? text
        return .result(value: translation, dialog: "\(translation)")
    }
}

/// The translations over the app that is open: the largest texts first, since there is room for few.
private struct SnippetView: View {
    let blocks: [TranslatedBlock]
    let target: Language

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(shown) { block in
                VStack(alignment: .leading, spacing: 1) {
                    Text(block.translation ?? block.source).font(.body.weight(.medium)).lineLimit(4)
                    Text(block.source).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            if blocks.count > shown.count {
                Text("\(blocks.count - shown.count) more in ScreenLingo").font(.footnote).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
    }

    private var shown: [TranslatedBlock] {
        let limit = 9
        guard blocks.count > limit else { return blocks }
        // Labels and buttons give way to sentences; what is left stays in reading order.
        let chosen = Set(blocks.sorted { $0.source.count > $1.source.count }.prefix(limit).map(\.id))
        return blocks.filter { chosen.contains($0.id) }
    }
}

struct ScreenLingoShortcuts: AppShortcutsProvider {
    static let shortcutTileColor = ShortcutTileColor.yellow

    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: StartScreenIntent(), phrases: ["Translate the screen with \(.applicationName)"],
            shortTitle: "Translate the screen", systemImageName: "pip"
        )
        AppShortcut(
            intent: StartCaptionsIntent(), phrases: ["Start captions with \(.applicationName)"],
            shortTitle: "Captions", systemImageName: "captions.bubble"
        )
        AppShortcut(
            intent: TakePhotoIntent(), phrases: ["Photograph and translate with \(.applicationName)"],
            shortTitle: "Photograph and translate", systemImageName: "camera"
        )
    }
}
