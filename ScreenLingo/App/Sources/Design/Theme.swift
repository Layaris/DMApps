import ScreenLingoCore
import SwiftUI

extension ShapeStyle where Self == Color {
    /// The highlighter. A fill, never a colour for text: on white it could not be read.
    static var marker: Color { Color(red: 1, green: 214 / 255, blue: 10 / 255) }
    /// Text and symbols that sit on the highlighter, in light and dark mode alike.
    static var onMarker: Color { .black }
}

/// The one main action of a screen.
struct MarkerButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .foregroundStyle(isEnabled ? AnyShapeStyle(.onMarker) : AnyShapeStyle(.secondary))
            .frame(maxWidth: .infinity, minHeight: 50)
            .padding(.horizontal, 20)
            .background(isEnabled ? AnyShapeStyle(.marker) : AnyShapeStyle(.fill.tertiary), in: .capsule)
            .opacity(configuration.isPressed ? 0.7 : 1)
            .contentShape(.capsule)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// An action next to the main one.
struct QuietButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .foregroundStyle(.primary)
            .frame(maxWidth: .infinity, minHeight: 50)
            .padding(.horizontal, 20)
            .background(.fill.tertiary, in: .capsule)
            .opacity(configuration.isPressed ? 0.6 : 1)
            .contentShape(.capsule)
    }
}

extension ButtonStyle where Self == MarkerButtonStyle {
    static var marker: MarkerButtonStyle { MarkerButtonStyle() }
}

extension ButtonStyle where Self == QuietButtonStyle {
    static var quiet: QuietButtonStyle { QuietButtonStyle() }
}

extension View {
    /// Keeps the actions of a screen at the bottom, over the content that scrolls under them.
    func actionBar(@ViewBuilder _ content: () -> some View) -> some View {
        safeAreaBar(edge: .bottom) {
            HStack(spacing: 10) { content() }
                .frame(maxWidth: 560)
                .padding(.horizontal, 20)
                .padding(.vertical, 10)
        }
    }

    /// Shows a problem as an alert, and clears it when read.
    func alert(problem: Binding<String?>) -> some View {
        alert(
            "Something went wrong",
            isPresented: Binding { problem.wrappedValue != nil } set: { if !$0 { problem.wrappedValue = nil } }
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(problem.wrappedValue ?? "")
        }
    }

    /// Lays the text out in its own direction, whatever the language of the interface.
    func written(in language: Language?) -> some View {
        environment(\.layoutDirection, language?.isRightToLeft == true ? .rightToLeft : .leftToRight)
            .typesettingLanguage(language.map { .init(languageCode: .init($0.base)) } ?? .init(languageCode: .english),
                                 isEnabled: language != nil)
    }
}

/// A problem with the engines, where the translations would be.
struct FailureRow: View {
    let failure: TranslationFailure
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: failure == .offline ? "wifi.slash" : "exclamationmark.triangle")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 8) {
                Text(failure.message).font(.subheadline)
                if let place = failure.settingsPlace {
                    Button("Open Settings") { openSettings(place) }
                        .font(.subheadline.weight(.semibold))
                        .buttonStyle(.plain)
                        .underline()
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

extension TranslationFailure {
    /// The page of Settings where this can be put right.
    var settingsPlace: SettingsPlace? {
        switch self {
        case .missingKey, .invalidKey, .creditExhausted, .unsupportedPair: .engines
        case .needsDownload: .languages
        case .budgetReached: .usage
        default: nil
        }
    }
}

enum SettingsPlace: Hashable {
    case engines, languages, usage, shortcuts
}

struct OpenSettingsAction {
    var open: (SettingsPlace?) -> Void = { _ in }
    func callAsFunction(_ place: SettingsPlace? = nil) { open(place) }
}

extension EnvironmentValues {
    @Entry var openSettings = OpenSettingsAction()
}

/// Opens the settings from the toolbar of every tab.
struct SettingsButton: ToolbarContent {
    @Environment(\.openSettings) private var openSettings

    var body: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Button("Settings", systemImage: "gearshape") { openSettings() }
        }
    }
}
