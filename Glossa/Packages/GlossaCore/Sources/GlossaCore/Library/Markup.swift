import Foundation

/// A forgiving reader for the XML and HTML found inside books.
public enum Markup {
    public enum Token: Equatable, Sendable {
        case open(name: String, attributes: [String: String], isEmpty: Bool)
        case close(String)
        case text(String)
    }

    public static func tokens(_ source: String) -> [Token] {
        var tokens: [Token] = []
        let text = Array(source.unicodeScalars)
        var index = 0

        func find(_ pattern: String, from start: Int) -> Int? {
            let wanted = Array(pattern.unicodeScalars)
            guard text.count >= wanted.count else { return nil }
            var position = start
            while position + wanted.count <= text.count {
                if text[position] == wanted[0], text[position..<(position + wanted.count)].elementsEqual(wanted) {
                    return position
                }
                position += 1
            }
            return nil
        }
        func string(_ range: Range<Int>) -> String {
            String(String.UnicodeScalarView(text[range]))
        }

        while index < text.count {
            guard text[index] == "<" else {
                let end = text[index...].firstIndex(of: "<") ?? text.count
                tokens.append(.text(unescape(string(index..<end))))
                index = end
                continue
            }
            if let skipped = [("<!--", "-->"), ("<![CDATA[", "]]>"), ("<?", "?>"), ("<!", ">")].first(where: { pair in
                text[index...].starts(with: pair.0.unicodeScalars)
            }) {
                let start = index + skipped.0.unicodeScalars.count
                let end = find(skipped.1, from: start) ?? text.count
                if skipped.0 == "<![CDATA[" { tokens.append(.text(string(start..<end))) }
                index = min(text.count, end + skipped.1.unicodeScalars.count)
                continue
            }
            guard let end = endOfTag(text, from: index + 1) else {
                tokens.append(.text(string(index..<text.count)))
                break
            }
            if let token = tag(string((index + 1)..<end)) { tokens.append(token) }
            index = end + 1
            // Scripts and styles are not markup until their closing tag.
            if case .open(let name, _, false) = tokens.last, name == "script" || name == "style" {
                index = find("</\(name)", from: index) ?? text.count
            }
        }
        return tokens
    }

    private static func endOfTag(_ text: [Unicode.Scalar], from start: Int) -> Int? {
        var quote: Unicode.Scalar?
        for index in start..<text.count {
            if let open = quote {
                if text[index] == open { quote = nil }
            } else if text[index] == "\"" || text[index] == "'" {
                quote = text[index]
            } else if text[index] == ">" {
                return index
            }
        }
        return nil
    }

    private static func tag(_ content: String) -> Token? {
        var body = Substring(content)
        if body.first == "/" {
            return .close(localName(body.dropFirst().prefix { !$0.isWhitespace }))
        }
        let isEmpty = body.last == "/"
        if isEmpty { body = body.dropLast() }
        let name = body.prefix { !$0.isWhitespace }
        guard name.first?.isLetter == true else { return nil }
        var attributes: [String: String] = [:]
        var rest = body.dropFirst(name.count)
        while true {
            rest = rest.drop { $0.isWhitespace }
            let key = rest.prefix { $0 != "=" && !$0.isWhitespace }
            guard !key.isEmpty else { break }
            rest = rest.dropFirst(key.count).drop { $0.isWhitespace }
            guard rest.first == "=" else {
                attributes[localName(key)] = ""
                continue
            }
            rest = rest.dropFirst().drop { $0.isWhitespace }
            let value: Substring
            if let quote = rest.first, quote == "\"" || quote == "'" {
                value = rest.dropFirst().prefix { $0 != quote }
                rest = rest.dropFirst(value.count + 2)
            } else {
                value = rest.prefix { !$0.isWhitespace }
                rest = rest.dropFirst(value.count)
            }
            attributes[localName(key)] = unescape(String(value))
        }
        return .open(name: localName(name), attributes: attributes, isEmpty: isEmpty)
    }

    private static func localName(_ name: Substring) -> String {
        (name.split(separator: ":").last.map(String.init) ?? "").lowercased()
    }

    private static let entities: [Substring: String] = [
        "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": "\u{A0}",
        "hellip": "…", "mdash": "—", "ndash": "–", "lsquo": "‘", "rsquo": "’", "ldquo": "“",
        "rdquo": "”", "laquo": "«", "raquo": "»", "copy": "©", "shy": "", "ensp": " ", "emsp": " ",
        "agrave": "à", "egrave": "è", "eacute": "é", "igrave": "ì", "ograve": "ò", "ugrave": "ù",
        "ccedil": "ç", "ntilde": "ñ", "auml": "ä", "ouml": "ö", "uuml": "ü", "szlig": "ß",
        "ecirc": "ê", "acirc": "â", "ocirc": "ô", "icirc": "î",
    ]

    public static func unescape(_ text: String) -> String {
        guard text.contains("&") else { return text }
        var result = ""
        var rest = Substring(text)
        while let start = rest.firstIndex(of: "&") {
            result += rest[..<start]
            rest = rest[rest.index(after: start)...]
            guard let end = rest.prefix(12).firstIndex(of: ";") else {
                result += "&"
                continue
            }
            let name = rest[..<end]
            if let value = entities[name] {
                result += value
            } else if name.first == "#", let scalar = scalar(name.dropFirst()) {
                result.unicodeScalars.append(scalar)
            } else {
                result += "&"
                continue
            }
            rest = rest[rest.index(after: end)...]
        }
        return result + rest
    }

    private static func scalar(_ digits: Substring) -> Unicode.Scalar? {
        let value = digits.first == "x" || digits.first == "X"
            ? UInt32(digits.dropFirst(), radix: 16) : UInt32(digits)
        return value.flatMap(Unicode.Scalar.init)
    }
}
