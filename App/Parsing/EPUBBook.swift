import Foundation

enum EPUBBook {
    private struct TocItem { let title: String; let file: String; let anchor: String? }

    static func parse(_ zip: ZipArchive, name: String) throws -> ParsedBook {
        if zip.contains("META-INF/rights.xml") || zip.contains("META-INF/sinf.xml") { throw BookError.drm }
        guard let container = zip.read("META-INF/container.xml").flatMap(XNode.parse),
              let opfPath = container.find("rootfile")?.attrs["full-path"],
              let opf = zip.read(opfPath).flatMap(XNode.parse),
              let manifest = opf.find("manifest"), let spine = opf.find("spine")
        else { throw BookError.damaged }

        let meta = opf.find("metadata")
        let base = (opfPath as NSString).deletingLastPathComponent
        var items: [String: XNode] = [:]
        for i in manifest.all("item") { if let id = i.attrs["id"] { items[id] = i } }
        func path(_ n: XNode?) -> String? { n?.attrs["href"].map { resolve($0, base: base).path } }

        var toc: [TocItem] = []
        if let nav = path(items.values.first { ($0.attrs["properties"] ?? "").contains("nav") }),
           let root = zip.read(nav).flatMap(XNode.parse) {
            toc = readNav(root, base: (nav as NSString).deletingLastPathComponent)
        }
        if toc.isEmpty,
           let ncx = path(spine.attrs["toc"].flatMap { items[$0] }
                          ?? items.values.first { $0.attrs["media-type"] == "application/x-dtbncx+xml" }),
           let map = zip.read(ncx).flatMap(XNode.parse)?.find("navMap") {
            readNCX(map, base: (ncx as NSString).deletingLastPathComponent, into: &toc)
        }

        var chapters: [Chapter] = []
        var unreadable = 0
        for ref in spine.all("itemref") {
            guard let file = path(items[ref.attrs["idref"] ?? ""]) else { continue }
            guard let data = zip.read(file) else { unreadable += 1; continue }
            let html = HTMLExtractor(TextDecoding.decode(data))
            let blocks = html.blocks
            guard !blocks.isEmpty else { continue }
            let entries = toc.filter { $0.file.lowercased() == file.lowercased() }
            var cuts: [(Int, String)] = []
            for e in entries {
                let at = e.anchor.flatMap { html.anchors[$0] } ?? 0
                if at < blocks.count, !cuts.contains(where: { $0.0 == at }) { cuts.append((at, e.title)) }
            }
            cuts.sort { $0.0 < $1.0 }
            let firstCut = cuts.first?.0 ?? blocks.count
            if firstCut > 0 {
                let lead = blocks[..<firstCut].map(\.text)
                if !toc.isEmpty, !chapters.isEmpty { chapters[chapters.count - 1].paragraphs += lead }
                else {
                    let heading = blocks[..<firstCut].first(where: \.isHeading)?.text
                    chapters.append(Chapter(title: heading ?? (chapters.isEmpty ? "Начало" : "Часть \(chapters.count + 1)"),
                                            paragraphs: lead))
                }
            }
            for (n, cut) in cuts.enumerated() {
                let end = n + 1 < cuts.count ? cuts[n + 1].0 : blocks.count
                chapters.append(Chapter(title: cut.1, paragraphs: blocks[cut.0..<end].map(\.text)))
            }
        }
        // В защищённых книгах текст зашифрован и после «чтения» пуст.
        if chapters.isEmpty { throw zip.contains("META-INF/encryption.xml") || unreadable > 0 ? BookError.drm : BookError.empty }

        let coverID = meta?.all("meta").first { $0.attrs["name"] == "cover" }?.attrs["content"]
        let coverItem = items.values.first { ($0.attrs["properties"] ?? "").contains("cover-image") }
            ?? coverID.flatMap { items[$0] }
            ?? items.values.first { ($0.attrs["media-type"] ?? "").hasPrefix("image/")
                && ($0.attrs["href"] ?? "").lowercased().contains("cover") }
        return ParsedBook(title: HTMLExtractor.clean(meta?.first("title")?.fullText ?? name),
                          author: (meta?.all("creator") ?? []).map { HTMLExtractor.clean($0.fullText) }.joined(separator: ", "),
                          language: meta?.first("language")?.fullText,
                          chapters: chapters,
                          cover: path(coverItem).flatMap { zip.read($0) })
    }

    static func resolve(_ href: String, base: String) -> (path: String, anchor: String?) {
        let split = href.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
        let file = split[0].removingPercentEncoding ?? split[0]
        var parts = file.hasPrefix("/") ? [] : base.split(separator: "/").map(String.init)
        for c in file.split(separator: "/") {
            if c == ".." { _ = parts.popLast() } else if c != "." { parts.append(String(c)) }
        }
        return (parts.joined(separator: "/"), split.count > 1 ? split[1].removingPercentEncoding : nil)
    }

    private static func readNCX(_ node: XNode, base: String, into out: inout [TocItem]) {
        for p in node.all("navPoint") {
            if let src = p.first("content")?.attrs["src"] {
                let r = resolve(src, base: base)
                out.append(TocItem(title: HTMLExtractor.clean(p.first("navLabel")?.fullText ?? ""), file: r.path, anchor: r.anchor))
            }
            readNCX(p, base: base, into: &out)
        }
    }

    private static func readNav(_ root: XNode, base: String) -> [TocItem] {
        var navs: [XNode] = []
        func collect(_ n: XNode, _ tag: String, _ out: inout [XNode]) {
            for c in n.children { if c.name == tag { out.append(c) }; collect(c, tag, &out) }
        }
        collect(root, "nav", &navs)
        guard let nav = navs.first(where: { $0.attrs["type"] == "toc" }) ?? navs.first else { return [] }
        var links: [XNode] = []
        collect(nav, "a", &links)
        return links.compactMap { a in
            guard let href = a.attrs["href"] else { return nil }
            let r = resolve(href, base: base)
            return TocItem(title: HTMLExtractor.clean(a.fullText), file: r.path, anchor: r.anchor)
        }
    }
}
