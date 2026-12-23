import Foundation

enum OfficeBook {
    static func docx(_ zip: ZipArchive, name: String) throws -> ParsedBook {
        guard let body = zip.read("word/document.xml").flatMap(XNode.parse)?.find("body") else { throw BookError.damaged }
        var blocks: [Block] = []
        func text(_ n: XNode) -> String {
            switch n.name {
            case "t": return n.fullText
            case "tab", "br", "cr": return " "
            case "noBreakHyphen": return "-"
            case "del", "instrText", "pPr", "rPr", "Fallback": return ""
            default: return n.children.map(text).joined()
            }
        }
        func walk(_ n: XNode) {
            for c in n.children {
                if c.name == "p" {
                    let t = HTMLExtractor.clean(text(c))
                    guard !t.isEmpty else { continue }
                    let style = (c.first("pPr")?.first("pStyle")?.attrs["val"] ?? "").lowercased()
                    let heading = style.hasPrefix("heading") || style == "title" || ["1", "2", "3"].contains(style)
                    blocks.append(Block(text: t, isHeading: heading && t.count < 200))
                } else { walk(c) }
            }
        }
        walk(body)
        let core = zip.read("docProps/core.xml").flatMap(XNode.parse)
        let title = HTMLExtractor.clean(core?.find("title")?.fullText ?? "")
        return ParsedBook(title: title.isEmpty ? name : title,
                          author: HTMLExtractor.clean(core?.find("creator")?.fullText ?? ""),
                          chapters: Chapterizer.split(blocks, title: title.isEmpty ? name : title))
    }

    static func odt(_ zip: ZipArchive, name: String) throws -> ParsedBook {
        guard let body = zip.read("content.xml").flatMap(XNode.parse)?.find("text") else { throw BookError.damaged }
        var blocks: [Block] = []
        func text(_ n: XNode) -> String {
            switch n.name {
            case "#text": return n.text
            case "s", "tab", "line-break": return " "
            case "note", "annotation": return ""
            default: return n.children.map(text).joined()
            }
        }
        func walk(_ n: XNode) {
            for c in n.children {
                if c.name == "p" || c.name == "h" {
                    let t = HTMLExtractor.clean(text(c))
                    if !t.isEmpty { blocks.append(Block(text: t, isHeading: c.name == "h")) }
                } else if c.name != "tracked-changes" { walk(c) }
            }
        }
        walk(body)
        let meta = zip.read("meta.xml").flatMap(XNode.parse)
        let title = HTMLExtractor.clean(meta?.find("title")?.fullText ?? "")
        return ParsedBook(title: title.isEmpty ? name : title,
                          author: HTMLExtractor.clean(meta?.find("creator")?.fullText ?? ""),
                          chapters: Chapterizer.split(blocks, title: title.isEmpty ? name : title))
    }
}
