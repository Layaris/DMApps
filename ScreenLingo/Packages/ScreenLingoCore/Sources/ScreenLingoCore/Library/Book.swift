import Foundation

/// A piece of a chapter, in the order it is read.
public enum BookPart: Sendable, Hashable, Codable {
    case heading(String)
    case paragraph(String)
    /// Path of a picture inside the book's archive.
    case image(String)

    public var text: String? {
        switch self {
        case .heading(let text), .paragraph(let text): text
        case .image: nil
        }
    }
}

public struct BookChapter: Sendable, Hashable, Codable, Identifiable {
    public var id: Int
    public var title: String
    public var parts: [BookPart]

    public init(id: Int, title: String, parts: [BookPart]) {
        self.id = id
        self.title = title
        self.parts = parts
    }
}

public struct Book: Sendable, Hashable {
    public var title: String
    public var author: String?
    public var language: Language?
    public var cover: String?
    public var chapters: [BookChapter]
}

public enum EPUBReader {
    public static func book(in archive: ZipArchive, fallbackTitle: String) throws -> Book {
        let container = try text("META-INF/container.xml", archive)
        guard let packagePath = Markup.tokens(container).firstAttribute("full-path", of: "rootfile") else {
            throw ArchiveError.damaged
        }
        let package = Markup.tokens(try text(packagePath, archive))
        let root = folder(of: packagePath)

        var manifest: [String: (path: String, type: String, properties: String)] = [:]
        var spine: [String] = []
        var coverID: String?
        for case .open(let name, let attributes, _) in package {
            switch name {
            case "item":
                guard let id = attributes["id"], let href = attributes["href"] else { continue }
                manifest[id] = (
                    resolve(href, in: root), attributes["media-type"] ?? "", attributes["properties"] ?? ""
                )
            case "itemref":
                if attributes["linear"] != "no", let id = attributes["idref"] { spine.append(id) }
            case "meta" where attributes["name"] == "cover": coverID = attributes["content"]
            default: break
            }
        }

        let titles = chapterTitles(manifest.values.map { $0 }, archive)
        var chapters: [BookChapter] = []
        for item in spine.compactMap({ manifest[$0] }) {
            guard let source = try? text(item.path, archive) else { continue }
            let parts = HTMLText.parts(source, folder: folder(of: item.path))
            guard !parts.isEmpty else { continue }
            let heading = parts.lazy.compactMap { if case .heading(let text) = $0 { text } else { nil } }.first
            let id = chapters.count
            chapters.append(BookChapter(id: id, title: titles[item.path] ?? heading ?? "\(id + 1)", parts: parts))
        }
        guard !chapters.isEmpty else { throw ArchiveError.damaged }
        let cover = manifest.values.first { $0.properties.contains("cover-image") }?.path
            ?? coverID.flatMap { manifest[$0]?.path }
        return Book(
            title: package.text(of: "title") ?? fallbackTitle, author: package.text(of: "creator"),
            language: package.text(of: "language").map { Language($0) }, cover: cover, chapters: chapters
        )
    }

    /// Titles from the table of contents, by file: `nav` in EPUB 3, `ncx` in EPUB 2.
    private static func chapterTitles(
        _ items: [(path: String, type: String, properties: String)], _ archive: ZipArchive
    ) -> [String: String] {
        var titles: [String: String] = [:]
        func add(_ title: String, _ href: String, _ base: String) {
            let title = title.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            let path = resolve(href, in: base)
            if !title.isEmpty, titles[path] == nil { titles[path] = title }
        }
        if let nav = items.first(where: { $0.properties.split(separator: " ").contains("nav") }),
           let source = try? text(nav.path, archive) {
            var href: String?, title = ""
            for token in Markup.tokens(source) {
                switch token {
                case .open("a", let attributes, _): (href, title) = (attributes["href"], "")
                case .text(let text): title += text
                case .close("a"):
                    if let href { add(title, href, folder(of: nav.path)) }
                    href = nil
                default: break
                }
            }
        }
        if titles.isEmpty, let ncx = items.first(where: { $0.type.contains("ncx") }),
           let source = try? text(ncx.path, archive) {
            var title = "", isLabel = false
            for token in Markup.tokens(source) {
                switch token {
                case .open("text", _, _): (isLabel, title) = (true, "")
                case .close("text"): isLabel = false
                case .text(let text) where isLabel: title += text
                case .open("content", let attributes, _):
                    if let href = attributes["src"] { add(title, href, folder(of: ncx.path)) }
                default: break
                }
            }
        }
        return titles
    }

    private static func text(_ path: String, _ archive: ZipArchive) throws -> String {
        TextDecoding.string(from: try archive.data(for: path))
    }

    static func folder(of path: String) -> String {
        path.split(separator: "/").dropLast().joined(separator: "/")
    }

    static func resolve(_ href: String, in folder: String) -> String {
        let path = href.prefix { $0 != "#" && $0 != "?" }
        let decoded = String(path).removingPercentEncoding ?? String(path)
        var parts = decoded.hasPrefix("/") ? [] : folder.split(separator: "/").map(String.init)
        for part in decoded.split(separator: "/") {
            switch part {
            case ".": break
            case "..": _ = parts.popLast()
            default: parts.append(String(part))
            }
        }
        return parts.joined(separator: "/")
    }
}

extension [Markup.Token] {
    fileprivate func firstAttribute(_ key: String, of tag: String) -> String? {
        for case .open(tag, let attributes, _) in self { if let value = attributes[key] { return value } }
        return nil
    }

    fileprivate func text(of tag: String) -> String? {
        guard let start = firstIndex(where: { if case .open(tag, _, _) = $0 { true } else { false } }) else {
            return nil
        }
        var result = ""
        for token in self[index(after: start)...] {
            if case .text(let text) = token { result += text }
            if case .close(tag) = token { break }
        }
        let trimmed = result.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

/// Turns a page of HTML into headings, paragraphs and pictures.
public enum HTMLText {
    private static let blocks: Set<String> = [
        "p", "div", "section", "article", "li", "ul", "ol", "blockquote", "br", "hr", "tr", "table",
        "td", "h1", "h2", "h3", "h4", "h5", "h6", "body", "figure", "figcaption", "dt", "dd", "pre",
    ]
    private static let hidden: Set<String> = ["head", "script", "style", "rt", "rp", "nav", "template"]

    public static func parts(_ html: String, folder: String = "") -> [BookPart] {
        var parts: [BookPart] = []
        var text = ""
        var heading = false
        var hiddenDepth = 0

        func flush() {
            // Line breaks in the source are layout, not content; the ideographic space is content.
            let clean = text.split { $0 == " " || $0 == "\n" || $0 == "\t" || $0 == "\r" || $0 == "\r\n" }
                .joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
            if !clean.isEmpty { parts.append(heading ? .heading(clean) : .paragraph(clean)) }
            text = ""
        }
        for token in Markup.tokens(html) {
            switch token {
            case .open(let name, let attributes, let isEmpty):
                if hidden.contains(name), !isEmpty { hiddenDepth += 1 }
                guard hiddenDepth == 0 else { continue }
                if blocks.contains(name) { flush() }
                if name.count == 2, name.first == "h", name.last?.isNumber == true { heading = true }
                if name == "img" || name == "image", let source = attributes["src"] ?? attributes["href"],
                   !source.hasPrefix("data:"), !source.contains("://") {
                    flush()
                    parts.append(.image(EPUBReader.resolve(source, in: folder)))
                }
            case .close(let name):
                if hidden.contains(name) { hiddenDepth = max(0, hiddenDepth - 1) }
                if blocks.contains(name) { flush() }
                if name.count == 2, name.first == "h" { heading = false }
            case .text(let piece):
                if hiddenDepth == 0 { text += piece }
            }
        }
        flush()
        return parts
    }
}

/// Splits a plain text novel into chapters.
public enum PlainTextBook {
    public static func book(_ text: String, title: String) -> Book {
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        var chapters: [BookChapter] = []
        var heading: String?
        var parts: [BookPart] = []

        func close() {
            guard !parts.isEmpty || heading != nil else { return }
            let id = chapters.count
            let head = heading.map { [BookPart.heading($0)] } ?? []
            chapters.append(BookChapter(id: id, title: heading ?? title, parts: head + parts))
            (heading, parts) = (nil, [])
        }
        for line in lines {
            if isHeading(line) {
                close()
                heading = line
            } else {
                parts.append(.paragraph(line))
                // A book without recognisable chapters is still cut into readable portions.
                if heading == nil, parts.count >= 250 { close() }
            }
        }
        close()
        return Book(title: title, author: nil, language: nil, cover: nil, chapters: chapters)
    }

    static func isHeading(_ line: String) -> Bool {
        guard line.count <= 60 else { return false }
        let pattern = "^(第\\s*[0-9０-９〇零一二三四五六七八九十百千两]+\\s*[章话話回节節卷部]"
            + "|제?\\s*\\d+\\s*[화장회부]"
            + "|(chapter|capitolo|chapitre|kapitel|cap[ií]tulo|глава|part|parte)\\s+[\\divxlc]+"
            + "|(prologue|epilogue|prologo|epilogo|プロローグ|エピローグ|序章|终章|終章))(\\b|\\s|[:：.\\-—]|$)"
        return line.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
    }
}

/// The pages of a comic in a CBZ archive.
public enum ComicReader {
    public static func pages(in archive: ZipArchive) -> [String] {
        archive.entries.map(\.path).filter { path in
            let name = path.split(separator: "/").last ?? ""
            let kind = path.split(separator: ".").last?.lowercased() ?? ""
            return !name.hasPrefix(".") && !path.hasPrefix("__MACOSX")
                && ["jpg", "jpeg", "png", "webp", "gif", "avif", "heic", "bmp"].contains(kind)
        }.sorted(by: naturallyPrecedes)
    }

    /// Page 2 comes before page 10.
    static func naturallyPrecedes(_ a: String, _ b: String) -> Bool {
        let left = chunks(a), right = chunks(b)
        for (x, y) in zip(left, right) where x != y {
            if let m = Int(x), let n = Int(y), m != n { return m < n }
            return x < y
        }
        return left.count < right.count
    }

    private static func chunks(_ text: String) -> [String] {
        text.lowercased().reduce(into: [String]()) { chunks, character in
            if let last = chunks.last?.last, last.isNumber == character.isNumber {
                chunks[chunks.count - 1].append(character)
            } else {
                chunks.append(String(character))
            }
        }
    }
}
