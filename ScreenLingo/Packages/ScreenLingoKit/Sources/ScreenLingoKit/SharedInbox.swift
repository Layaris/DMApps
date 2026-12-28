import Foundation

/// Hands things over from the extensions to the app. They cannot open it with a large picture in
/// the address, so they leave the content in the common folder.
public enum SharedInbox {
    public enum Item: Sendable {
        case text(String)
        case page(URL)
        case images([Data])
        case file(URL)
        /// Something to start, asked for by a control, a widget or a shortcut.
        case action(Action)
    }

    public enum Action: String, Sendable, CaseIterable {
        case startScreen, startCaptions, takePhoto
    }

    private struct Manifest: Codable {
        enum Kind: String, Codable { case text, page, images, file, action }
        var kind: Kind
        var value = ""
        var files: [String] = []
    }

    private static var folder: URL { SharedContainer.folder.appending(path: "Inbox", directoryHint: .isDirectory) }
    private static var manifest: URL { folder.appending(path: "item.json") }

    public static func put(_ item: Item) throws {
        try? FileManager.default.removeItem(at: folder)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let content: Manifest
        switch item {
        case .text(let text): content = Manifest(kind: .text, value: text)
        case .page(let url): content = Manifest(kind: .page, value: url.absoluteString)
        case .images(let images):
            let names = images.indices.map { "image-\($0)" }
            for (name, data) in zip(names, images) { try data.write(to: folder.appending(path: name)) }
            content = Manifest(kind: .images, files: names)
        case .file(let url):
            let name = url.lastPathComponent
            try FileManager.default.copyItem(at: url, to: folder.appending(path: name))
            content = Manifest(kind: .file, files: [name])
        case .action(let action): content = Manifest(kind: .action, value: action.rawValue)
        }
        try JSONEncoder().encode(content).write(to: manifest, options: .atomic)
    }

    /// Takes what is waiting. A file stays where it is until the next thing arrives.
    public static func take() -> Item? {
        guard let data = try? Data(contentsOf: manifest),
              let content = try? JSONDecoder().decode(Manifest.self, from: data) else { return nil }
        try? FileManager.default.removeItem(at: manifest)
        let files = content.files.map { folder.appending(path: $0) }
        switch content.kind {
        case .text: return .text(content.value)
        case .page: return URL(string: content.value).map(Item.page)
        case .images:
            let images = files.compactMap { try? Data(contentsOf: $0) }
            files.forEach { try? FileManager.default.removeItem(at: $0) }
            return images.isEmpty ? nil : .images(images)
        case .file: return files.first.map(Item.file)
        case .action: return Action(rawValue: content.value).map(Item.action)
        }
    }
}
