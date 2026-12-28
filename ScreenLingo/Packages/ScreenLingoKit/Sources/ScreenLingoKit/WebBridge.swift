import CoreGraphics
import Foundation
import ScreenLingoCore

/// Answers the script that translates web pages, in ScreenLingo's browser and in Safari.
public actor WebBridge {
    private let center: TranslationCenter
    private var preferences: Preferences

    public init(center: TranslationCenter, preferences: Preferences) {
        self.center = center
        self.preferences = preferences
    }

    public func apply(_ preferences: Preferences) { self.preferences = preferences }

    /// `nil` keeps the original of a text.
    public func translate(_ texts: [String], kind: TextKind = .article) async throws -> [String?] {
        let segments = texts.enumerated().map { Segment(id: $0.offset, text: $0.element) }
        let answers = try await center.translator.translate(preferences.request(segments, kind: kind))
        return texts.indices.map { answers[$0] }
    }

    public struct Bubble: Codable, Sendable {
        /// Position and size as shares of the picture.
        public var x, y, width, height: Double
        public var text: String
        public var background: String
        public var ink: String
    }

    /// Translates a picture of a page, such as the page of a comic.
    public func image(at url: URL, referer: URL?) async throws -> [Bubble] {
        var request = URLRequest(url: url, timeoutInterval: 30)
        // Many sites only hand out their pictures to their own pages.
        if let referer { request.setValue(referer.absoluteString, forHTTPHeaderField: "Referer") }
        let (data, _) = try await URLSession.shared.data(for: request)
        guard let image = PhotoPreparer().decode(data) else { return [] }
        let blocks = try await translatedBlocks(of: image, style: preferences.reader.comicStyle)
        let size = CGSize(width: image.width, height: image.height)
        return blocks.compactMap { block in
            guard let text = block.translation, text != block.source else { return nil }
            // Lettering needs some air, and vertical text needs width once it lies down.
            var frame = block.frame.insetBy(dx: -block.glyphSize * 0.25, dy: -block.glyphSize * 0.2)
            if block.isVertical, frame.width < frame.height * 0.7 {
                frame = frame.insetBy(dx: (frame.width - frame.height * 0.7) / 2, dy: 0)
            }
            frame = frame.intersection(CGRect(origin: .zero, size: size))
            return Bubble(
                x: frame.minX / size.width, y: frame.minY / size.height,
                width: frame.width / size.width, height: frame.height / size.height,
                text: text, background: Self.css(block.colors.background), ink: Self.css(block.colors.ink)
            )
        }
    }

    public func translatedBlocks(of image: CGImage, style: LayoutStyle) async throws -> [TranslatedBlock] {
        let reader = ImageTranslator(
            recognizer: TextRecognizer(languages: preferences.source.map { [$0] } ?? []), style: style
        )
        var blocks = try await reader.read(image)
        let segments = blocks.filter { !ScriptProfile($0.source).hasNoLetters }.map { Segment(id: $0.id, text: $0.source) }
        guard !segments.isEmpty else { return blocks }
        let kind: TextKind = style == .manga || style == .webtoon ? .comic : .article
        let texts = try await center.translator.translate(preferences.request(segments, kind: kind))
        for index in blocks.indices { blocks[index].translation = texts[blocks[index].id] }
        return blocks
    }

    private static func css(_ color: RGB) -> String { "rgb(\(color.red), \(color.green), \(color.blue))" }
}
