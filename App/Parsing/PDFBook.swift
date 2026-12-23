import Foundation
import PDFKit
import Vision
import UIKit

enum PDFBook {
    static func parse(_ data: Data, name: String, progress: @escaping @Sendable (Double) -> Void) throws -> ParsedBook {
        guard let doc = PDFDocument(data: data) else { throw BookError.damaged }
        if doc.isLocked, !doc.unlock(withPassword: "") { throw BookError.locked }

        var pages: [[String]] = []
        for i in 0..<doc.pageCount {
            try Task.checkCancellation()
            autoreleasepool {
                guard let page = doc.page(at: i) else { pages.append([]); return }
                var text = page.string ?? ""
                // Скан без текстового слоя: распознаём изображение страницы.
                if text.filter(\.isLetter).count < 15 { text = recognize(page) ?? text }
                pages.append(GlyphRepair.fix(text).components(separatedBy: .newlines).map(HTMLExtractorText.squash).filter { !$0.isEmpty })
            }
            progress(Double(i + 1) / Double(max(1, doc.pageCount)))
        }
        removeRunningHeads(&pages)

        let attrs = doc.documentAttributes ?? [:]
        var title = (attrs[PDFDocumentAttribute.titleAttribute] as? String ?? "").trimmingCharacters(in: .whitespaces)
        if title.count < 3 || title.lowercased().hasPrefix("microsoft word") || title.lowercased().hasPrefix("untitled") { title = name }

        let marks = outline(doc)
        var chapters: [Chapter] = []
        if marks.count >= 2 {
            var starts = marks
            if starts[0].page > 0 { starts.insert((0, "Начало"), at: 0) }
            for (n, s) in starts.enumerated() {
                let end = n + 1 < starts.count ? starts[n + 1].page : pages.count
                guard s.page < end else { continue }
                chapters.append(Chapter(title: s.title, paragraphs: TextLines.paragraphs(pages[s.page..<end].flatMap { $0 })))
            }
        } else {
            let paras = TextLines.paragraphs(pages.flatMap { $0 })
            chapters = Chapterizer.split(paras.map { Block(text: $0) }, title: title)
        }
        let cover = doc.page(at: 0)?.thumbnail(of: CGSize(width: 500, height: 750), for: .cropBox).jpegData(compressionQuality: 0.8)
        return ParsedBook(title: title, author: attrs[PDFDocumentAttribute.authorAttribute] as? String ?? "",
                          chapters: chapters, cover: cover)
    }

    private static func outline(_ doc: PDFDocument) -> [(page: Int, title: String)] {
        guard var root = doc.outlineRoot else { return [] }
        while root.numberOfChildren == 1, let only = root.child(at: 0), only.numberOfChildren > 0 { root = only }
        var out: [(page: Int, title: String)] = []
        for i in 0..<root.numberOfChildren {
            guard let c = root.child(at: i), let page = c.destination?.page else { continue }
            let n = doc.index(for: page)
            guard n != NSNotFound, n >= 0, n < doc.pageCount else { continue }
            if let last = out.last, last.page >= n { continue }
            out.append((n, HTMLExtractorText.squash(c.label.map(GlyphRepair.fix) ?? "Часть \(i + 1)")))
        }
        return out
    }

    /// Убирает колонтитулы и номера страниц, иначе они звучат посреди фраз.
    static func removeRunningHeads(_ pages: inout [[String]]) {
        func key(_ s: String) -> String { s.filter { !$0.isNumber }.trimmingCharacters(in: .whitespaces).lowercased() }
        func isNumber(_ s: String) -> Bool { s.count < 12 && s.contains(where: \.isNumber) && !s.contains(where: \.isLetter) }
        var counts: [String: Int] = [:]
        for p in pages {
            for k in Set([p.first, p.last].compactMap { $0 }.map(key)) where !k.isEmpty { counts[k, default: 0] += 1 }
        }
        let limit = max(4, pages.count / 5)
        func isHead(_ s: String) -> Bool { isNumber(s) || counts[key(s), default: 0] >= limit }
        for i in pages.indices {
            for _ in 0..<2 {
                if let f = pages[i].first, isHead(f) { pages[i].removeFirst() }
                if let l = pages[i].last, isHead(l) { pages[i].removeLast() }
            }
        }
    }

    private static func recognize(_ page: PDFPage) -> String? {
        let bounds = page.bounds(for: .cropBox)
        guard bounds.width > 0, bounds.height > 0 else { return nil }
        let scale = 1900 / max(bounds.width, 1)
        let image = page.thumbnail(of: CGSize(width: bounds.width * scale, height: bounds.height * scale), for: .cropBox)
        guard let cg = image.cgImage else { return nil }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        let supported = (try? request.supportedRecognitionLanguages()) ?? []
        let wanted = ["ru-RU", "uk-UA", "en-US"].filter(supported.contains)
        if !wanted.isEmpty { request.recognitionLanguages = wanted }
        try? VNImageRequestHandler(cgImage: cg).perform([request])
        return request.results?.compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
    }
}
