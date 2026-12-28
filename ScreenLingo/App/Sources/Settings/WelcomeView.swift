import ScreenLingoCore
import ScreenLingoKit
import SwiftUI

/// Two questions before the first translation: into which language, and with which engine.
struct WelcomeView: View {
    @Environment(AppModel.self) private var model
    @State private var isChoosingLanguage = false
    @State private var isChoosingEngine = false

    var body: some View {
        @Bindable var model = model
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 36) {
                    Specimen().padding(.top, 24)
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Read any screen in your language").font(.largeTitle.weight(.bold))
                        Text("Apps, games, videos, menus, books and voices. Nothing to copy, and no daily limits.")
                            .font(.title3).foregroundStyle(.secondary)
                    }
                    VStack(spacing: 0) {
                        choice("Translate into", value: model.preferences.target.localName) { isChoosingLanguage = true }
                        Divider()
                        choice("Engine", value: model.preferences.engine.name) { isChoosingEngine = true }
                    }
                }
                .padding(.horizontal, 24)
                .frame(maxWidth: 560)
                .frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
            .actionBar { Button("Start") { model.preferences.hasSeenWelcome = true }.buttonStyle(.marker) }
            .navigationDestination(isPresented: $isChoosingEngine) { EnginesView() }
            .sheet(isPresented: $isChoosingLanguage) {
                LanguagePicker(
                    title: "Translate into",
                    selection: Binding { model.preferences.target } set: { model.preferences.target = $0 ?? model.preferences.target },
                    allowsAutomatic: false
                )
            }
        }
        .tint(.primary)
        .interactiveDismissDisabled()
    }

    private func choice(_ title: LocalizedStringKey, value: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(title)
                Spacer()
                Text(value).foregroundStyle(.secondary)
                Image(systemName: "chevron.forward").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary).accessibilityHidden(true)
            }
            .frame(minHeight: 52)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}

/// A real sentence and its translation, marked the way the app marks what it has read.
private struct Specimen: View {
    @State private var isMarked = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(verbatim: "次の駅で降りてください")
                .font(.system(size: 30, weight: .medium))
                .minimumScaleFactor(0.6).lineLimit(1)
                .foregroundStyle(isMarked ? Color.onMarker : .primary)
                .padding(.horizontal, 10).padding(.vertical, 6)
                .background(alignment: .leading) {
                    Rectangle().fill(.marker).scaleEffect(x: isMarked ? 1 : 0, anchor: .leading)
                }
                .padding(.leading, -10)
            Text("Please get off at the next station").font(.title2.weight(.semibold)).opacity(isMarked ? 1 : 0)
        }
        .accessibilityHidden(true)
        .onAppear {
            guard !reduceMotion else { return isMarked = true }
            withAnimation(.smooth(duration: 0.7).delay(0.4)) { isMarked = true }
        }
    }
}
