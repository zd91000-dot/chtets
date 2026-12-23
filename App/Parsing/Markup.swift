import Foundation

/// Терпимый к ошибкам разбор HTML: только текст, абзацы, заголовки и якоря.
struct HTMLExtractor {
    private(set) var blocks: [Block] = []
    /// id элемента -> номер блока, который начинается сразу после него.
    private(set) var anchors: [String: Int] = [:]

    private static let blockTags: Set<String> = [
        "p", "div", "br", "li", "ul", "ol", "tr", "table", "blockquote", "section", "article", "body",
        "h1", "h2", "h3", "h4", "h5", "h6", "hr", "dd", "dt", "dl", "pre", "figure", "figcaption",
        "header", "footer", "aside", "nav", "mbp:pagebreak", "title", "subtitle", "v", "stanza", "epigraph", "html"
    ]
    private static let headingTags: Set<String> = ["h1", "h2", "h3"]

    init(_ html: String, fb2: Bool = false) {
        let skipTags: Set<String> = fb2 ? ["description", "binary", "stylesheet"]
                                        : ["script", "style", "head", "svg", "math"]
        let headings: Set<String> = fb2 ? ["title"] : Self.headingTags
        let b = Array(html.utf8)
        var i = 0
        var buf: [UInt8] = []
        var headingDepth = 0

        func find(_ needle: String, from: Int) -> Int? {
            let n = Array(needle.utf8)
            guard b.count >= n.count, from <= b.count - n.count else { return nil }
            var p = from
            while p <= b.count - n.count {
                var ok = true
                for k in 0..<n.count {
                    let c = b[p + k]
                    let lower = (c >= 65 && c <= 90) ? c + 32 : c
                    if lower != n[k] { ok = false; break }
                }
                if ok { return p }
                p += 1
            }
            return nil
        }
        func flush(_ out: inout [Block]) {
            let t = Self.clean(String(decoding: buf, as: UTF8.self))
            buf.removeAll(keepingCapacity: true)
            if !t.isEmpty { out.append(Block(text: t, isHeading: headingDepth > 0)) }
        }

        while i < b.count {
            guard b[i] == 0x3C else { buf.append(b[i]); i += 1; continue }
            if i + 3 < b.count, b[i + 1] == 0x21, b[i + 2] == 0x2D, b[i + 3] == 0x2D {
                i = (find("-->", from: i + 4) ?? b.count - 3) + 3
                continue
            }
            guard i + 1 < b.count else { break }
            let c = b[i + 1]
            let isTag = c == 0x2F || c == 0x21 || c == 0x3F || (c | 0x20 >= 97 && c | 0x20 <= 122)
            guard isTag else { buf.append(b[i]); i += 1; continue }
            // Конец тега с учётом кавычек в атрибутах.
            var j = i + 1
            var quote: UInt8 = 0
            while j < b.count {
                if quote != 0 { if b[j] == quote { quote = 0 } }
                else if (b[j] == 0x22 || b[j] == 0x27) && b[j - 1] == 0x3D { quote = b[j] }
                else if b[j] == 0x3E { break }
                j += 1
            }
            let raw = String(decoding: b[(i + 1)..<min(j, b.count)], as: UTF8.self)
            i = min(j + 1, b.count)
            let closing = raw.hasPrefix("/")
            let selfClosing = raw.hasSuffix("/")
            let body = closing ? String(raw.dropFirst()) : raw
            let name = body.prefix { !$0.isWhitespace && $0 != "/" }.lowercased()

            if !closing, !selfClosing, skipTags.contains(name) {
                if let end = find("</" + name, from: i) { i = end } else { i = b.count }
                continue
            }
            if name == "sup", !closing, !selfClosing, let end = find("</sup", from: i), end - i < 400 {
                // Номера сносок вслух не читаем, а степени вроде м² оставляем.
                if String(decoding: b[i..<end], as: UTF8.self).contains("<a") { i = end }
                continue
            }
            if Self.blockTags.contains(name) { flush(&blocks) }
            if headings.contains(name), !selfClosing {
                headingDepth = max(0, headingDepth + (closing ? -1 : 1))
            }
            if !closing {
                for attr in ["id", "name"] {
                    if let v = Self.attribute(attr, in: body) {
                        if anchors[v] == nil { anchors[v] = blocks.count }
                    }
                }
            }
        }
        flush(&blocks)
    }

    static func attribute(_ name: String, in tag: String) -> String? {
        guard tag.contains(name) else { return nil }
        guard let r = tag.range(of: "\\s\(name)\\s*=\\s*(\"[^\"]*\"|'[^']*')",
                                options: [.regularExpression, .caseInsensitive]) else { return nil }
        guard let eq = tag[r].firstIndex(of: "=") else { return nil }
        return tag[r][tag.index(after: eq)...].trimmingCharacters(in: CharacterSet(charactersIn: "\"' \n\t"))
    }

    /// Раскрывает сущности и схлопывает пробелы.
    static func clean(_ s: String) -> String {
        var t = s.contains("&") ? decodeEntities(s) : s
        if t.contains("\u{AD}") { t = t.replacingOccurrences(of: "\u{AD}", with: "") }
        return t.split(whereSeparator: { $0.isWhitespace || $0 == "\u{FEFF}" || $0 == "\u{200B}" })
            .joined(separator: " ")
    }

    private static let named: [String: String] = [
        "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": " ", "mdash": "—",
        "ndash": "–", "laquo": "«", "raquo": "»", "hellip": "…", "ldquo": "“", "rdquo": "”",
        "lsquo": "‘", "rsquo": "’", "bdquo": "„", "sbquo": "‚", "shy": "", "copy": "©", "reg": "®",
        "trade": "™", "deg": "°", "times": "×", "eacute": "é", "egrave": "è", "agrave": "à",
        "ccedil": "ç", "ouml": "ö", "uuml": "ü", "auml": "ä", "szlig": "ß", "ensp": " ", "emsp": " ",
        "thinsp": " ", "bull": "•", "middot": "·", "sect": "§", "para": "¶", "euro": "€", "numero": "№"
    ]

    static func decodeEntities(_ s: String) -> String {
        var out = ""
        out.reserveCapacity(s.count)
        var rest = Substring(s)
        while let amp = rest.firstIndex(of: "&") {
            out += rest[..<amp]
            let tail = rest[rest.index(after: amp)...]
            guard let semi = tail.prefix(12).firstIndex(of: ";") else {
                out += "&"; rest = tail; continue
            }
            let name = String(tail[..<semi])
            var value = named[name]
            if value == nil, name.hasPrefix("#") {
                let num = name.dropFirst()
                let code = num.lowercased().hasPrefix("x") ? UInt32(num.dropFirst(), radix: 16) : UInt32(num)
                if let code, let u = Unicode.Scalar(code) { value = String(Character(u)) }
            }
            if let value { out += value; rest = tail[tail.index(after: semi)...] }
            else { out += "&"; rest = tail }
        }
        return out + rest
    }
}

/// Простое дерево XML; пространства имён отбрасываются.
final class XNode {
    let name: String
    let attrs: [String: String]
    var children: [XNode] = []
    var text = ""

    init(_ name: String, _ attrs: [String: String] = [:]) { self.name = name; self.attrs = attrs }

    func first(_ n: String) -> XNode? { children.first { $0.name == n } }
    func all(_ n: String) -> [XNode] { children.filter { $0.name == n } }

    /// Поиск в глубину.
    func find(_ n: String) -> XNode? {
        for c in children {
            if c.name == n { return c }
            if let f = c.find(n) { return f }
        }
        return nil
    }

    var fullText: String { name == "#text" ? text : children.map(\.fullText).joined() }

    static func parse(_ data: Data) -> XNode? {
        var s = TextDecoding.decode(data)
        // Текст уже в Unicode, поэтому старое объявление кодировки убираем.
        if let r = s.range(of: #"<\?xml[^>]*\?>"#, options: .regularExpression) { s.removeSubrange(r) }
        s = s.replacingOccurrences(of: "&nbsp;", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        let builder = Builder()
        let parser = XMLParser(data: Data(s.utf8))
        parser.delegate = builder
        parser.shouldResolveExternalEntities = false
        return parser.parse() ? builder.root : nil
    }

    private final class Builder: NSObject, XMLParserDelegate {
        let root = XNode("#root")
        lazy var stack = [root]

        static func local(_ n: String) -> String { n.split(separator: ":").last.map(String.init) ?? n }

        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                    qualifiedName: String?, attributes: [String: String]) {
            var a: [String: String] = [:]
            for (k, v) in attributes { a[Self.local(k)] = v }
            let node = XNode(Self.local(name), a)
            stack.last!.children.append(node)
            stack.append(node)
        }
        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            if stack.count > 1 { stack.removeLast() }
        }
        func parser(_ parser: XMLParser, foundCharacters string: String) { append(string) }
        func parser(_ parser: XMLParser, foundCDATA block: Data) { append(String(decoding: block, as: UTF8.self)) }

        private func append(_ s: String) {
            if let last = stack.last!.children.last, last.name == "#text" { last.text += s; return }
            let t = XNode("#text"); t.text = s
            stack.last!.children.append(t)
        }
    }
}
