import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var model
    @State private var settings: SettingsRequest?

    private struct SettingsRequest: Identifiable {
        var place: SettingsPlace?
        let id = UUID()
    }

    var body: some View {
        @Bindable var model = model
        TabView(selection: $model.tab) {
            Tab("Screen", systemImage: "rectangle.inset.filled.badge.record", value: .screen) { LiveView() }
            Tab("Images", systemImage: "photo", value: .images) { ImagesView() }
            Tab("Voice", systemImage: "waveform", value: .voice) { VoiceView() }
            Tab("Read", systemImage: "book", value: .reading) { ReadingView() }
            Tab("Text", systemImage: "character.cursor.ibeam", value: .text) { TextView() }
        }
        .tabViewStyle(.sidebarAdaptable)
        .tabBarMinimizeBehavior(.onScrollDown)
        .tint(.primary)
        .background { WindowAnchor(window: model.window).frame(width: 2, height: 2) }
        .environment(\.openSettings, OpenSettingsAction { settings = SettingsRequest(place: $0) })
        .onChange(of: model.screenshot, initial: true) { _, document in ScreenshotPresenter.show(document, model) }
        .sheet(item: $settings) { SettingsView(start: $0.place).environment(model) }
        .fullScreenCover(isPresented: Binding { !model.preferences.hasSeenWelcome } set: { _ in }) {
            WelcomeView().environment(model)
        }
    }
}

/// Keeps the layer the floating window shows inside the app's own window, as iOS requires.
private struct WindowAnchor: UIViewRepresentable {
    let window: FloatingWindow

    func makeUIView(context: Context) -> UIView { window.anchor }
    func updateUIView(_ view: UIView, context: Context) {}
}
