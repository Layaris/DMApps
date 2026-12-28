import ScreenLingoCore
import ScreenLingoKit
import SwiftUI

/// A screen of another app exactly as it was, with its texts translated in place. It covers all of
/// ScreenLingo, so that pressing the button seems to translate the app itself.
struct ScreenshotView: View {
    let document: ImageDocument
    let onClose: () -> Void

    @Environment(AppModel.self) private var model
    @State private var showsOriginal = false
    @State private var opened: TranslatedBlock?

    var body: some View {
        ZoomScrollView(isEdgeToEdge: true) {
            if let image = document.images.first {
                PageView(image: image, blocks: document.record.pages[0].blocks, isTranslated: !showsOriginal) { opened = $0 }
            }
        }
        .ignoresSafeArea()
        .background(.black)
        .overlay(alignment: .bottom) { controls }
        .statusBarHidden()
        .sheet(item: $opened) { block in
            LineSheet(source: block.source, translation: block.translation, language: document.record.source)
        }
    }

    private var controls: some View {
        VStack(spacing: 12) {
            if let message {
                Text(message)
                    .font(.subheadline.weight(.medium))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 18).padding(.vertical, 12)
                    .glassEffect(.regular, in: .rect(cornerRadius: 22))
            }
            GlassEffectContainer(spacing: 10) {
                HStack(spacing: 10) {
                    Button(action: onClose) { icon("xmark") }.accessibilityLabel("Close")
                    Button { showsOriginal.toggle() } label: {
                        HStack(spacing: 8) {
                            if document.phase != .done { ProgressView() }
                            Text(showsOriginal ? "Show the translation" : "Show the original").font(.headline)
                        }
                        .padding(.horizontal, 20)
                        .frame(height: 50)
                        .contentShape(.capsule)
                    }
                    .glassEffect(.regular.interactive(), in: .capsule)
                    Button(action: openInImages) { icon("square.and.arrow.up.on.square") }
                        .accessibilityLabel("Open in Images")
                        .disabled(document.phase != .done)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 12)
        .animation(.smooth, value: document.phase)
    }

    private func icon(_ name: String) -> some View {
        Image(systemName: name).font(.headline).frame(width: 50, height: 50).contentShape(.circle)
            .glassEffect(.regular.interactive(), in: .circle)
    }

    private var message: String? {
        if let failure = document.failure { return failure.message }
        guard document.phase == .done, document.record.pages.allSatisfy(\.blocks.isEmpty) else { return nil }
        return String(localized: "There is no text in this picture.")
    }

    /// Where it can be shared, read as a list or summed up.
    private func openInImages() {
        onClose()
        model.tab = .images
        model.incoming = .document(document)
    }
}

/// Puts a translated screen over everything the app may have open, settings and sheets included,
/// which a view of its own could not do.
enum ScreenshotPresenter {
    private static weak var shown: UIViewController?

    static func show(_ document: ImageDocument?, _ model: AppModel) {
        shown?.presentingViewController?.dismiss(animated: false)
        shown = nil
        guard let document else { return }
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard var top = scenes.lazy.compactMap(\.keyWindow).first?.rootViewController else { return }
        while let next = top.presentedViewController, !next.isBeingDismissed { top = next }
        let view = ScreenshotView(document: document) { model.screenshot = nil }.environment(model).tint(.primary)
        let host = UIHostingController(rootView: view)
        host.modalPresentationStyle = .overFullScreen
        // It replaces the same picture on the screen: moving it in would give that away.
        top.present(host, animated: false)
        shown = host
    }
}
