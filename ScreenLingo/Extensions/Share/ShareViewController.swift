import ScreenLingoKit
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Takes texts, pages, pictures and files from the share sheet. A text is translated on the spot;
/// everything else opens in the app.
@objc(ShareViewController)
final class ShareViewController: UIViewController {
    private var hasStarted = false

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
    }

    /// Only now is there a window, which opening the app needs.
    override func viewIsAppearing(_ animated: Bool) {
        super.viewIsAppearing(animated)
        guard !hasStarted else { return }
        hasStarted = true
        Task { await receive() }
    }

    private func receive() async {
        let items = extensionContext?.inputItems.compactMap { $0 as? NSExtensionItem } ?? []
        let providers = items.flatMap { $0.attachments ?? [] }

        let pictures = providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.image.identifier) }
        if !pictures.isEmpty {
            var images: [Data] = []
            for provider in pictures { if let data = await provider.data(for: .image) { images.append(data) } }
            return hand(over: .images(images))
        }
        if let provider = providers.first(where: { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }) {
            for type in [UTType.audiovisualContent, .audio, .epub, .pdf, .plainText, .data]
            where provider.hasItemConformingToTypeIdentifier(type.identifier) {
                if let file = await provider.file(for: type) { return hand(over: .file(file)) }
            }
        }
        for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.audiovisualContent.identifier) {
            if let file = await provider.file(for: .audiovisualContent) { return hand(over: .file(file)) }
        }
        if let provider = providers.first(where: { $0.canLoadObject(ofClass: URL.self) }), let url = await provider.url() {
            return hand(over: .page(url))
        }
        if let provider = providers.first(where: { $0.canLoadObject(ofClass: String.self) }),
           let text = await provider.text(), !text.isEmpty {
            return show(ShareSheet(content: .text(text), onClose: close, onOpen: { [weak self] in self?.hand(over: .text(text)) }))
        }
        show(ShareSheet(content: .nothing, onClose: close, onOpen: {}))
    }

    private func hand(over item: SharedInbox.Item) {
        do {
            try SharedInbox.put(item)
        } catch {
            return show(ShareSheet(content: .nothing, onClose: close, onOpen: {}))
        }
        openApp { [weak self] hasOpened in
            guard let self else { return }
            if hasOpened { close() } else { show(ShareSheet(content: .saved, onClose: close, onOpen: {})) }
        }
    }

    /// iOS may keep a share sheet from opening its app; the panel then says where the content waits.
    private func openApp(_ completion: @escaping (Bool) -> Void) {
        guard let scene = view.window?.windowScene else { return completion(false) }
        scene.open(URL(string: "screenlingo://shared")!, options: nil) { completion($0) }
    }

    private func show(_ sheet: ShareSheet) {
        children.forEach {
            $0.view.removeFromSuperview()
            $0.removeFromParent()
        }
        let host = UIHostingController(rootView: sheet)
        addChild(host)
        host.view.frame = view.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(host.view)
        host.didMove(toParent: self)
    }

    private func close() { extensionContext?.completeRequest(returningItems: nil) }
}

private struct ShareSheet: View {
    enum Content { case text(String), saved, nothing }

    let content: Content
    let onClose: () -> Void
    let onOpen: () -> Void

    var body: some View {
        NavigationStack {
            Group {
                switch content {
                case .text(let text): ScrollView { QuickTranslation(text: text) }
                case .saved:
                    ContentUnavailableView(
                        "Ready in ScreenLingo", systemImage: "checkmark", description: Text("Open ScreenLingo to see the translation.")
                    )
                case .nothing:
                    ContentUnavailableView(
                        "Nothing to translate", systemImage: "doc.questionmark",
                        description: Text("Share a text, a page, a picture, a book or a recording.")
                    )
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close", systemImage: "xmark", action: onClose) }
                if case .text = content { ToolbarItem { Button("Open in ScreenLingo", action: onOpen) } }
            }
        }
    }
}

private extension NSItemProvider {
    func data(for type: UTType) async -> Data? {
        await withCheckedContinuation { continuation in
            _ = loadDataRepresentation(for: type) { data, _ in continuation.resume(returning: data) }
        }
    }

    /// Copies the file, since the system deletes its own as soon as the callback returns.
    func file(for type: UTType) async -> URL? {
        await withCheckedContinuation { continuation in
            _ = loadFileRepresentation(for: type) { url, _, _ in
                guard let url else { return continuation.resume(returning: nil) }
                let copy = URL.temporaryDirectory.appending(path: url.lastPathComponent)
                try? FileManager.default.removeItem(at: copy)
                let hasCopied = (try? FileManager.default.copyItem(at: url, to: copy)) != nil
                continuation.resume(returning: hasCopied ? copy : nil)
            }
        }
    }

    func url() async -> URL? {
        await withCheckedContinuation { continuation in
            _ = loadObject(ofClass: URL.self) { url, _ in continuation.resume(returning: url) }
        }
    }

    func text() async -> String? {
        await withCheckedContinuation { continuation in
            _ = loadObject(ofClass: String.self) { text, _ in continuation.resume(returning: text) }
        }
    }
}
