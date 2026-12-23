import XCTest
import PDFKit
@testable import BookVoice

final class ParserTests: XCTestCase {
    private func book(_ name: String) throws -> ParsedBook {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "Fixtures", withExtension: nil)).appendingPathComponent(name)
        return try BookParser.parse(url: url)
    }

    func testEPUB() throws {
        let b = try book("book.epub")
        XCTAssertEqual(b.title, "Тестовая книга")
        XCTAssertEqual(b.author, "Иван Автор")
        XCTAssertEqual(b.chapters.map(\.title), ["Первая", "Вторая"])
        XCTAssertEqual(b.chapters[0].paragraphs, ["Первая", "Привет, мир!"])
        XCTAssertEqual(b.chapters[1].paragraphs, ["Вторая", "Конец & начало.", "Продолжение второй."])
    }

    func testFB2() throws {
        for name in ["book.fb2", "book.fb2.zip"] {
            let b = try book(name)
            XCTAssertEqual(b.title, "Старая кодировка")
            XCTAssertEqual(b.author, "Анна Тестова")
            XCTAssertEqual(b.chapters.map(\.paragraphs), [["Глава 1", "Первый абзац книги."], ["Глава 2", "Второй абзац."]])
        }
    }

    func testDOCX() throws {
        let b = try book("book.docx")
        XCTAssertEqual(b.chapters.map(\.title), ["Раз", "Два"])
        XCTAssertEqual(b.chapters[1].paragraphs, ["Два", "Текст два."])
    }

    func testMOBI() throws {
        let b = try book("book.mobi")
        XCTAssertEqual(b.title, "Книга Kindle")
        XCTAssertEqual(b.chapters.map(\.title), ["Начало", "Конец"])
        XCTAssertEqual(b.chapters[0].paragraphs.last, "Текст книги Kindle.")
    }

    func testPalmDocBackReference() {
        // "abc", затем ссылка: расстояние 3, длина 3; затем пробел + "d".
        let pair = 0x8000 | (3 << 3) | 0
        let out = MobiBook.palmDoc([0x61, 0x62, 0x63, UInt8(pair >> 8), UInt8(pair & 0xFF), 0xE4])
        XCTAssertEqual(String(decoding: out, as: UTF8.self), "abcabc d")
    }

    func testKOI8Text() throws {
        let b = try book("koi8.txt")
        XCTAssertEqual(b.chapters.map(\.title), ["Глава 1", "Глава 2"])
        XCTAssertTrue(b.chapters[0].paragraphs[1].hasPrefix("Это обычный русский"))
        XCTAssertEqual(b.language, "ru")
    }

    private func pdf(asImage: Bool) -> Data {
        let page = CGRect(x: 0, y: 0, width: 595, height: 842)
        let draw = {
            ("Глава 1" as NSString).draw(at: CGPoint(x: 50, y: 60), withAttributes: [.font: UIFont.systemFont(ofSize: 24)])
            ("Это проверка распознавания текста." as NSString).draw(at: CGPoint(x: 50, y: 120), withAttributes: [.font: UIFont.systemFont(ofSize: 20)])
        }
        return UIGraphicsPDFRenderer(bounds: page).pdfData { c in
            c.beginPage()
            if asImage {
                UIGraphicsImageRenderer(size: page.size).image { ctx in
                    UIColor.white.setFill(); ctx.fill(page); draw()
                }.draw(in: page)
            } else { draw() }
        }
    }

    func testPDFText() throws {
        let b = try BookParser.parse(data: pdf(asImage: false), ext: "pdf", name: "x") { _ in }
        let text = b.chapters.flatMap(\.paragraphs).joined(separator: " ")
        let raw = PDFDocument(data: pdf(asImage: false))?.page(at: 0)?.string ?? "nil"
        XCTAssertTrue(text.contains("проверка распознавания"), "text=\(text.debugDescription) raw=\(raw.debugDescription)")
    }

    func testPDFScan() throws {
        let b = try BookParser.parse(data: pdf(asImage: true), ext: "pdf", name: "x") { _ in }
        XCTAssertTrue(b.chapters.flatMap(\.paragraphs).joined(separator: " ").lowercased().contains("проверка"))
    }

    func testGlyphRepair() {
        XCTAssertEqual(GlyphRepair.fix("теĸст ĸ чаю, мoлoкo, Wi-Fi и SMSка"), "текст к чаю, молоко, Wi-Fi и SMSка")
        XCTAssertEqual(GlyphRepair.fix("мои\u{306}"), "мой")
        XCTAssertEqual(GlyphRepair.fix("a cop"), "a cop")
    }

    func testODT() throws {
        let b = try book("book.odt")
        XCTAssertEqual(b.chapters.map(\.title), ["Раз", "Два"])
        XCTAssertEqual(b.chapters[0].paragraphs, ["Раз", "Текст один."])
    }

    func testHTML() throws {
        let b = try book("book.html")
        XCTAssertEqual(b.title, "Моя страница")
        XCTAssertEqual(b.chapters.map(\.paragraphs), [["Раз", "Один < два."], ["Два", "Конец."]])
    }

    func testRTF() throws {
        let b = try book("book.rtf")
        XCTAssertEqual(b.chapters.map(\.title), ["Глава 1", "Глава 2"])
        XCTAssertEqual(b.chapters[1].paragraphs.last, "Конец.")
    }

    func testAZW3SkipsStyles() throws {
        let b = try book("book.azw3")
        XCTAssertEqual(b.chapters.map(\.title), ["Начало", "Конец"])
        XCTAssertEqual(b.chapters[1].paragraphs, ["Конец", "Последние слова."])
    }

    func testRunningHeadsAndHyphens() {
        var pages = (1...6).map { ["Автор", "строка \($0)", "\($0)"] }
        PDFBook.removeRunningHeads(&pages)
        XCTAssertEqual(pages[2], ["строка 3"])
        XCTAssertEqual(TextLines.join(["пере-", "нос слова"]), "перенос слова")
    }

    func testDamagedFiles() {
        XCTAssertThrowsError(try BookParser.parse(data: Data("PK\u{3}\u{4}мусор".utf8), ext: "epub", name: "x") { _ in })
        XCTAssertThrowsError(try BookParser.parse(data: Data("AT&TFORM".utf8), ext: "djvu", name: "x") { _ in })
    }
}

final class SpeechTests: XCTestCase {
    func testSentences() {
        let text = "Привет! Как дела? " + String(repeating: "слово, ", count: 100)
        let s = SentenceSplitter.split([text, "Конец."])
        XCTAssertEqual(s[0].text.trimmingCharacters(in: .whitespaces), "Привет!")
        XCTAssertTrue(s.allSatisfy { $0.text.count <= SentenceSplitter.maxLength })
        XCTAssertEqual(s.filter { $0.paragraph == 0 }.map(\.text).joined(), text)
        XCTAssertEqual(s.last?.paragraph, 1)
    }

    func testPronunciation() {
        let r = [PronunciationRule(from: "США", to: "сэ шэ а")]
        XCTAssertEqual(SpokenText.prepare("В США и т. д.", language: "ru", rules: r), "В сэ шэ а и так далее")
    }

    func testEveryNeuralVoiceSpeaks() async throws {
        XCTAssertEqual(VoiceCatalog.neural().count, 6)
        for v in VoiceCatalog.neuralAll {
            let text = v.language == "ru" ? "Добрый вечер, это проверка голоса." : "Good evening, this is a voice test."
            let b = await NeuralTTS.shared.synthesize(text, voice: v.key, speed: 1, pause: 0)
            let buffer = try XCTUnwrap(b, v.key)
            let seconds = Double(buffer.frameLength) / buffer.format.sampleRate
            XCTAssertTrue((1...6).contains(seconds), "\(v.key): \(seconds)")
            let peak = (0..<Int(buffer.frameLength)).map { abs(buffer.floatChannelData![0][$0]) }.max()!
            XCTAssertGreaterThan(peak, 0.05, v.key)
        }
    }
}

@MainActor
final class PlayerTests: XCTestCase {
    func testPlaysThroughAndSaves() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let library = Library(root: dir), settings = AppSettings()
        let meta = try library.add(ParsedBook(title: "Т", language: "ru", chapters: [
            Chapter(title: "А", paragraphs: ["Раз.", "Два."]), Chapter(title: "Б", paragraphs: ["Три.", "Четыре."])
        ]), format: "TXT")
        let player = Player(library: library, settings: settings)
        player.open(meta)
        player.play()
        XCTAssertTrue(player.isPlaying)
        for _ in 0..<300 where player.isPlaying { try await Task.sleep(nanoseconds: 100_000_000) }
        XCTAssertNil(player.errorText)
        XCTAssertFalse(player.isPlaying)
        XCTAssertEqual(player.chapterIndex, 1)
        XCTAssertEqual(library.books[0].progress, 1, accuracy: 0.001)
        library.saveNow()
        XCTAssertEqual(Library(root: dir).books.first?.position, library.books[0].position)
    }

    func testBookmarksAndSeek() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let library = Library(root: dir)
        let meta = try library.add(ParsedBook(title: "Т", language: "ru", chapters: [
            Chapter(title: "А", paragraphs: ["Раз.", "Два.", "Три."])]), format: "TXT")
        let player = Player(library: library, settings: AppSettings())
        player.open(meta)
        player.go(paragraph: 2)
        player.addBookmark()
        XCTAssertEqual(library.books[0].bookmarks.first?.snippet, "Три.")
        player.seek(fraction: 0)
        XCTAssertEqual(player.sentenceIndex, 0)
    }
}
