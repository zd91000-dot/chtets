import Foundation
import UIKit
import NaturalLanguage

/// Единая точка входа: определяет формат по содержимому, а не только по расширению.
enum BookParser {
    static let extensions: Set<String> = [
        "epub", "fb2", "fbz", "zip", "pdf", "mobi", "azw", "azw3", "prc", "docx", "odt",
        "rtf", "txt", "text", "md", "markdown", "html", "htm", "xhtml"
    ]

    static func parse(url: URL, progress: @escaping @Sendable (Double) -> Void = { _ in }) throws -> ParsedBook {
        let data = try Data(contentsOf: url)
        let ext = url.pathExtension.lowercased()
        var name = url.deletingPathExtension().lastPathComponent
        if name.lowercased().hasSuffix(".fb2") { name = String(name.dropLast(4)) }
        var book = try parse(data: data, ext: ext, name: name, progress: progress)

        book.chapters = book.chapters.compactMap { ch in
            let paras = ch.paragraphs.filter { !$0.isEmpty }
            guard !paras.isEmpty else { return nil }
            let t = ch.title.trimmingCharacters(in: .whitespacesAndNewlines)
            return Chapter(title: t.isEmpty ? String(paras[0].prefix(60)) : t, paragraphs: paras)
        }
        guard book.chapters.contains(where: { $0.length > 0 }) else { throw BookError.empty }
        if book.title.trimmingCharacters(in: .whitespaces).isEmpty { book.title = name }
        // Язык определяем по самому тексту: метаданные часто неверны.
        book.language = detectLanguage(book) ?? book.language.map { String($0.prefix(2)).lowercased() } ?? "ru"
        return book
    }

    static func parse(data: Data, ext: String, name: String,
                      progress: @escaping @Sendable (Double) -> Void) throws -> ParsedBook {
        let b = [UInt8](data.prefix(80))
        if b.starts(with: Array("%PDF".utf8)) || ext == "pdf" { return try PDFBook.parse(data, name: name, progress: progress) }
        if b.starts(with: [0x50, 0x4B]) { return try parseZip(data, name: name, progress: progress) }
        if ["BOOKMOBI", "TEXtREAd"].contains(b.ascii(60, 8)) { return try MobiBook.parse(data, name: name) }
        if b.starts(with: Array("{\\rtf".utf8)) { return try parseRTF(data, name: name) }
        if b.starts(with: [0xD0, 0xCF, 0x11, 0xE0]) { throw BookError.legacyDoc }
        if ["djvu", "djv", "kfx", "lit", "chm", "lrf", "cbr", "cbz", "epub", "docx", "odt"].contains(ext) || b.starts(with: Array("AT&TFORM".utf8)) {
            throw BookError.unsupported(ext.isEmpty ? "djvu" : ext)
        }
        let text = TextDecoding.decode(data)
        let head = text.prefix(3000).lowercased()
        if head.contains("<fictionbook") { return FB2Book.parse(data, name: name) }
        if head.contains("<html") || head.contains("<!doctype html") || ["html", "htm", "xhtml"].contains(ext) {
            let title = text.range(of: #"<title[^>]*>[^<]*"#, options: [.regularExpression, .caseInsensitive])
                .map { HTMLExtractor.clean(String(text[$0].split(separator: ">", maxSplits: 1).last ?? "")) } ?? name
            return ParsedBook(title: title, chapters: Chapterizer.split(HTMLExtractor(text).blocks, title: title))
        }
        guard extensions.contains(ext) || ext.isEmpty else { throw BookError.unsupported(ext) }
        return parsePlain(text, name: name, markdown: ["md", "markdown"].contains(ext))
    }

    private static func parseZip(_ data: Data, name: String,
                                 progress: @escaping @Sendable (Double) -> Void) throws -> ParsedBook {
        guard let zip = ZipArchive(data: data) else { throw BookError.damaged }
        if zip.contains("META-INF/container.xml") { return try EPUBBook.parse(zip, name: name) }
        if zip.contains("word/document.xml") { return try OfficeBook.docx(zip, name: name) }
        if zip.contains("content.xml") { return try OfficeBook.odt(zip, name: name) }
        // Обычный архив: берём первую книгу внутри, вложенные ZIP не раскрываем.
        for e in zip.entries where !e.name.hasPrefix("__MACOSX") {
            let ext = (e.name as NSString).pathExtension.lowercased()
            guard extensions.contains(ext), !["zip", "fbz"].contains(ext), let inner = zip.read(e) else { continue }
            let innerName = ((e.name as NSString).lastPathComponent as NSString).deletingPathExtension
            return try parse(data: inner, ext: ext, name: innerName, progress: progress)
        }
        throw BookError.unsupported("zip")
    }

    private static func parseRTF(_ data: Data, name: String) throws -> ParsedBook {
        let s = try NSAttributedString(data: data, options: [.documentType: NSAttributedString.DocumentType.rtf],
                                       documentAttributes: nil).string
        return parsePlain(s, name: name, markdown: false)
    }

    static func parsePlain(_ text: String, name: String, markdown: Bool) -> ParsedBook {
        let normal = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        let lines = normal.components(separatedBy: "\n")
        let filled = lines.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        let average = filled.isEmpty ? 0 : filled.reduce(0) { $0 + $1.count } / filled.count
        let hasBlank = lines.count > filled.count + filled.count / 20
        let longest = filled.map(\.count).max() ?? 0
        // Текст с жёсткими переносами (короткие строки, абзацы разделены пустой строкой) склеиваем.
        let wrapped = hasBlank && average > 40 && longest < 120

        var blocks: [Block] = []
        var buffer: [String] = []
        func flush() {
            if !buffer.isEmpty { blocks.append(Block(text: TextLines.join(buffer))); buffer = [] }
        }
        for line in lines {
            var t = HTMLExtractorText.squash(line)
            if t.isEmpty { flush(); continue }
            if markdown {
                if t.hasPrefix("#") {
                    flush()
                    t = String(t.drop { $0 == "#" }).trimmingCharacters(in: .whitespaces)
                    if !t.isEmpty { blocks.append(Block(text: t, isHeading: true)) }
                    continue
                }
                t = t.replacingOccurrences(of: #"!\[[^\]]*\]\([^)]*\)"#, with: "", options: .regularExpression)
                    .replacingOccurrences(of: #"\[([^\]]*)\]\([^)]*\)"#, with: "$1", options: .regularExpression)
                    .replacingOccurrences(of: #"[*_`]{1,3}"#, with: "", options: .regularExpression)
                if t.isEmpty { continue }
            }
            buffer.append(t)
            if !wrapped && !markdown { flush() }
        }
        flush()
        return ParsedBook(title: name, chapters: Chapterizer.split(blocks, title: name))
    }

    private static func detectLanguage(_ book: ParsedBook) -> String? {
        let middle = book.chapters[book.chapters.count / 2]
        let sample = String(middle.paragraphs.joined(separator: " ").prefix(3000))
        guard sample.count > 20 else { return nil }
        return NLLanguageRecognizer.dominantLanguage(for: sample).map { String($0.rawValue.prefix(2)) }
    }
}

enum HTMLExtractorText {
    static func squash(_ s: String) -> String {
        s.replacingOccurrences(of: "\u{AD}", with: "").split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}

/// PDF часто отдаёт буквы-двойники: «ĸ» вместо «к», латинскую «o» внутри русского слова,
/// «й» из двух символов. Глазу это незаметно, но голос такие слова читает неправильно.
enum GlyphRepair {
    private static let twins: [Character: Character] = [
        "a": "а", "c": "с", "e": "е", "o": "о", "p": "р", "x": "х", "y": "у", "k": "к", "ĸ": "к",
        "A": "А", "B": "В", "C": "С", "E": "Е", "H": "Н", "K": "К", "M": "М", "O": "О", "P": "Р", "T": "Т", "X": "Х"
    ]

    private static func isCyrillic(_ c: Character) -> Bool {
        c.unicodeScalars.first.map { (0x400...0x4FF).contains($0.value) } ?? false
    }

    static func fix(_ source: String) -> String {
        let s = source.precomposedStringWithCanonicalMapping
        var out = ""
        var word: [Character] = []
        func flush() {
            let foreign = word.filter { !isCyrillic($0) }
            // Меняем только смешанные слова, где каждая чужая буква имеет двойника.
            if !foreign.isEmpty, foreign.allSatisfy({ twins[$0] != nil }),
               foreign.count < word.count || foreign.allSatisfy({ $0 == "ĸ" }) {
                word = word.map { twins[$0] ?? $0 }
            }
            out += String(word)
            word = []
        }
        for c in s { if c.isLetter { word.append(c) } else { flush(); out.append(c) } }
        flush()
        return out
    }
}

/// Сборка абзацев из строк с переносами.
enum TextLines {
    static func join(_ lines: [String]) -> String {
        var out = ""
        for l in lines {
            if out.isEmpty { out = l; continue }
            if out.hasSuffix("-") || out.hasSuffix("\u{AD}") || out.hasSuffix("¬"),
               out.dropLast().last?.isLetter == true, l.first?.isLowercase == true {
                out.removeLast()
                out += l
            } else { out += " " + l }
        }
        return out
    }

    /// Восстанавливает абзацы страницы PDF, где сохранились только концы строк.
    static func paragraphs(_ lines: [String]) -> [String] {
        let lengths = lines.map(\.count).filter { $0 > 20 }.sorted()
        let typical = lengths.isEmpty ? 60 : lengths[lengths.count * 3 / 4]
        var out: [String] = []
        var cur: [String] = []
        var size = 0
        func flush() { if !cur.isEmpty { out.append(join(cur)); cur = []; size = 0 } }
        for l in lines {
            if l.hasPrefix("— ") || l.hasPrefix("– ") || l.hasPrefix("• ") || Chapterizer.looksLikeHeading(l) { flush() }
            cur.append(l)
            size += l.count
            let ends = l.last.map { ".!?…»”\"".contains($0) } ?? false
            if Chapterizer.looksLikeHeading(l) || (ends && (Double(l.count) < Double(typical) * 0.85 || size > 1200)) { flush() }
        }
        flush()
        return out
    }
}
