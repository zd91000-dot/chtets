import Foundation

enum FB2Book {
    static func parse(_ data: Data, name: String) -> ParsedBook {
        guard let root = XNode.parse(data), let fb = root.first("FictionBook") else {
            // Нестрогий XML: теряем метаданные, но текст читаем.
            let blocks = HTMLExtractor(TextDecoding.decode(data), fb2: true).blocks
            return ParsedBook(title: name, chapters: Chapterizer.split(blocks, title: name))
        }
        let info = fb.first("description")?.first("title-info")
        let authors = (info?.all("author") ?? []).map { a in
            ["first-name", "middle-name", "last-name"].compactMap { a.first($0)?.fullText }
                .map(HTMLExtractor.clean).filter { !$0.isEmpty }.joined(separator: " ")
        }.filter { !$0.isEmpty }

        var chapters: [Chapter] = []
        for body in fb.all("body") where !["notes", "comments", "footnotes"].contains(body.attrs["name"] ?? "") {
            section(body, fallback: "Начало", into: &chapters)
        }
        var cover: Data?
        if let href = info?.first("coverpage")?.find("image")?.attrs["href"] {
            let id = href.hasPrefix("#") ? String(href.dropFirst()) : href
            if let bin = fb.all("binary").first(where: { $0.attrs["id"] == id }) {
                cover = Data(base64Encoded: bin.fullText, options: .ignoreUnknownCharacters)
            }
        }
        return ParsedBook(title: HTMLExtractor.clean(info?.first("book-title")?.fullText ?? name),
                          author: authors.joined(separator: ", "),
                          language: info?.first("lang")?.fullText, chapters: chapters, cover: cover)
    }

    private static func section(_ node: XNode, fallback: String, into out: inout [Chapter]) {
        let titleLines = node.first("title").map { t in t.all("p").map { HTMLExtractor.clean(plain($0)) }.filter { !$0.isEmpty } } ?? []
        let title = titleLines.joined(separator: ". ")
        var paras = titleLines
        var nested: [XNode] = []
        for c in node.children where c.name != "title" {
            if c.name == "section" { nested.append(c) } else { collect(c, into: &paras) }
        }
        if !paras.isEmpty {
            if title.isEmpty, let last = out.indices.last, node.name == "section" { out[last].paragraphs += paras }
            else { out.append(Chapter(title: title.isEmpty ? fallback : title, paragraphs: paras)) }
        }
        for s in nested { section(s, fallback: "Часть \(out.count + 1)", into: &out) }
    }

    private static func collect(_ n: XNode, into out: inout [String]) {
        switch n.name {
        case "#text", "image", "empty-line": return
        case "p", "v", "subtitle", "text-author", "date", "td", "th":
            let t = HTMLExtractor.clean(plain(n))
            if !t.isEmpty { out.append(t) }
        default: for c in n.children { collect(c, into: &out) }
        }
    }

    /// Текст без номеров сносок.
    private static func plain(_ n: XNode) -> String {
        if n.name == "#text" { return n.text }
        if n.name == "a", n.attrs["type"] == "note" { return "" }
        return n.children.map(plain).joined()
    }
}
