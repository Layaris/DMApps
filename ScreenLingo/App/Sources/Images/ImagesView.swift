import ScreenLingoCore
import ScreenLingoKit
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers
import VisionKit

struct ImagesView: View {
    @Environment(AppModel.self) private var model
    @State private var path: [ImageDocument] = []
    @State private var photos: [PhotosPickerItem] = []
    @State private var isScanning = false
    @State private var isPickingPhotos = false
    @State private var isPickingFiles = false
    @State private var search = ""

    var body: some View {
        @Bindable var model = model
        NavigationStack(path: $path) {
            List {
                if search.isEmpty {
                    Section {
                        LanguageBar(source: $model.preferences.source, target: $model.preferences.target)
                            .listRowInsets(.init())
                            .listRowBackground(Color.clear)
                    }
                    sources
                }
                history
            }
            .listSectionSpacing(20)
            .navigationTitle("Images")
            .toolbar { SettingsButton() }
            .navigationDestination(for: ImageDocument.self) { ImageResultView(document: $0) }
            .searchable(text: $search, prompt: "Search the texts in your images")
        }
        .photosPicker(isPresented: $isPickingPhotos, selection: $photos, maxSelectionCount: 12, matching: .images)
        .onChange(of: photos) { _, items in
            guard !items.isEmpty else { return }
            photos = []
            Task { await open(items) }
        }
        .fullScreenCover(isPresented: $isScanning) {
            DocumentCamera { pages in open(pages, arePhotos: true) }.ignoresSafeArea()
        }
        .fileImporter(isPresented: $isPickingFiles, allowedContentTypes: [.image], allowsMultipleSelection: true) { result in
            let data = ((try? result.get()) ?? []).compactMap { url -> Data? in
                let isScoped = url.startAccessingSecurityScopedResource()
                defer { if isScoped { url.stopAccessingSecurityScopedResource() } }
                return try? Data(contentsOf: url)
            }
            open(data, arePhotos: false)
        }
        .onChange(of: model.incoming, initial: true) { _, incoming in
            switch incoming {
            case .images(let data):
                model.incoming = nil
                open(data, arePhotos: false)
            case .camera:
                model.incoming = nil
                isScanning = VNDocumentCameraViewController.isSupported
            default: break
            }
        }
        .dropDestination(for: Data.self) { data, _ in
            open(data, arePhotos: false)
            return !data.isEmpty
        }
    }

    private var sources: some View {
        Section {
            if VNDocumentCameraViewController.isSupported {
                Button { isScanning = true } label: { Label("Take a photo", systemImage: "camera") }
            }
            Button { isPickingPhotos = true } label: { Label("Choose from Photos", systemImage: "photo.on.rectangle") }
            Button { isPickingFiles = true } label: { Label("Choose from Files", systemImage: "folder") }
            PasteButton(supportedContentTypes: [.image]) { providers in
                Task {
                    var data: [Data] = []
                    for provider in providers { if let image = await provider.imageData() { data.append(image) } }
                    open(data, arePhotos: false)
                }
            }
            .buttonBorderShape(.capsule)
            .tint(.secondary)
        } footer: {
            Text("Pages are straightened, and screenshots that continue one another are joined into one.")
        }
    }

    @ViewBuilder private var history: some View {
        let records = model.images.records.filter { record in
            search.isEmpty || record.sourceText.localizedStandardContains(search)
                || record.translatedText.localizedStandardContains(search)
        }
        if !records.isEmpty {
            Section(search.isEmpty ? "Earlier" : "Found") {
                ForEach(records) { record in
                    Button {
                        path.append(ImageDocument(
                            record, preferences: model.preferences, center: model.center, library: model.images
                        ))
                    } label: {
                        ImageRow(record: record)
                    }
                    .buttonStyle(.plain)
                }
                .onDelete { offsets in offsets.map { records[$0] }.forEach(model.images.delete) }
            }
        } else if !search.isEmpty {
            ContentUnavailableView.search(text: search).listRowBackground(Color.clear)
        }
    }

    private func open(_ items: [PhotosPickerItem]) async {
        var data: [Data] = []
        for item in items { if let image = try? await item.loadTransferable(type: Data.self) { data.append(image) } }
        open(data, arePhotos: false)
    }

    private func open(_ data: [Data], arePhotos: Bool) {
        guard !data.isEmpty else { return }
        path = [ImageDocument(
            data, arePhotos: arePhotos, preferences: model.preferences, center: model.center, library: model.images
        )]
    }
}

private struct ImageRow: View {
    let record: ImageRecord
    @Environment(AppModel.self) private var model
    @State private var thumbnail: UIImage?

    var body: some View {
        HStack(spacing: 14) {
            Rectangle().fill(.fill.tertiary)
                .overlay { if let thumbnail { Image(uiImage: thumbnail).resizable().scaledToFill() } }
                .frame(width: 48, height: 62)
                .clipShape(.rect(cornerRadius: 8, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(record.title).lineLimit(2)
                HStack(spacing: 6) {
                    Text(record.date, format: .dateTime.day().month().hour().minute())
                    if record.pages.count > 1 { Text("· \(record.pages.count) pages") }
                }
                .font(.footnote).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .contentShape(.rect)
        .task { thumbnail = await model.images.thumbnail(of: record) }
    }
}

extension NSItemProvider {
    /// The first picture the provider carries, in the format it was stored in.
    func imageData() async -> Data? {
        await withCheckedContinuation { continuation in
            _ = loadDataRepresentation(for: .image) { data, _ in continuation.resume(returning: data) }
        }
    }
}

/// The system camera for pages: it finds the edges and takes several in a row.
private struct DocumentCamera: UIViewControllerRepresentable {
    let onFinish: ([Data]) -> Void
    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> VNDocumentCameraViewController {
        let controller = VNDocumentCameraViewController()
        controller.delegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: VNDocumentCameraViewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, VNDocumentCameraViewControllerDelegate {
        private let parent: DocumentCamera
        init(_ parent: DocumentCamera) { self.parent = parent }

        func documentCameraViewController(
            _ controller: VNDocumentCameraViewController, didFinishWith scan: VNDocumentCameraScan
        ) {
            let pages = (0..<scan.pageCount).compactMap { scan.imageOfPage(at: $0).jpegData(compressionQuality: 0.9) }
            parent.dismiss()
            parent.onFinish(pages)
        }

        func documentCameraViewControllerDidCancel(_ controller: VNDocumentCameraViewController) { parent.dismiss() }

        func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFailWithError error: any Error) {
            parent.dismiss()
        }
    }
}
