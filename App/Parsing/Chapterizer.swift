import Foundation

enum Chapterizer {
    private static let pattern = try! NSRegularExpression(
        pattern: #"^(глава|часть|раздел|пролог|эпилог|предисловие|послесловие|введение|заключение|chapter|part|prologue|epilogue|introduction)(\s|\.|:|$)"#,
        options: .caseInsensitive)

    static func looksLikeHeading(_ s: String) -> Bool {
        guard s.count < 80, !s.hasSuffix(","), !s.hasSuffix(";") else { return false }
        return pattern.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) != nil
    }

    /// Делит сплошной текст на главы: по заголовкам, по словам «Глава N», иначе на равные части.
    static func split(_ source: [Block], title: String) -> [Chapter] {
        var blocks = source
        if blocks.filter(\.isHeading).count < 2 {
            let marks = blocks.indices.filter { looksLikeHeading(blocks[$0].text) }
            if marks.count >= 2 { for i in marks { blocks[i].isHeading = true } }
            else { return chunks(blocks, title: title) }
        }
        var out: [Chapter] = []
        var current = Chapter(title: title, paragraphs: [])
        var onlyHeadings = true
        for b in blocks {
            if b.isHeading {
                if onlyHeadings, !current.paragraphs.isEmpty {
                    // «Глава 1» и её название часто идут двумя заголовками подряд.
                    current.title += ". " + b.text
                } else {
                    if !current.paragraphs.isEmpty { out.append(current) }
                    current = Chapter(title: b.text, paragraphs: [])
                }
                onlyHeadings = true
            } else { onlyHeadings = false }
            current.paragraphs.append(b.text)
        }
        if !current.paragraphs.isEmpty { out.append(current) }
        return out
    }

    private static func chunks(_ blocks: [Block], title: String) -> [Chapter] {
        var out: [Chapter] = []
        var cur: [String] = []
        var size = 0
        for b in blocks {
            cur.append(b.text)
            size += b.text.utf16.count
            if size > 20_000 { out.append(Chapter(title: "", paragraphs: cur)); cur = []; size = 0 }
        }
        if !cur.isEmpty { out.append(Chapter(title: "", paragraphs: cur)) }
        if out.count == 1 { out[0].title = title }
        else { for i in out.indices { out[i].title = "Часть \(i + 1)" } }
        return out
    }
}
