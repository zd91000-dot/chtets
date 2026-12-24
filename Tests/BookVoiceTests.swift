import XCTest
import PDFKit
import AVFoundation
import Accelerate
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

    func testStressPlusInDictionary() {
        let r = [PronunciationRule(from: "Лоскутово", to: "Лоскут+ово")]
        XCTAssertEqual(SpokenText.prepare("Лоскутово, 2+2", language: "ru", rules: r), "Лоскуто\u{301}во, 2+2")
        XCTAssertEqual(Stress.shared.apply("Лоскуто\u{301}во"), "Лоскуто\u{301}во")
    }

    /// Ответы получены исходной программой Silero Stress.
    func testStressMatchesOriginal() throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "stress", withExtension: "json"))
        let samples = try JSONDecoder().decode([[String]].self, from: Data(contentsOf: url))
        XCTAssertGreaterThan(samples.count, 20)
        for s in samples {
            let want = s[1].replacingOccurrences(of: #"\+([ёЁ])"#, with: "$1", options: .regularExpression)
                .replacingOccurrences(of: #"\+(.)"#, with: "$1\u{301}", options: .regularExpression)
            XCTAssertEqual(Array(Stress.shared.apply(s[0]).unicodeScalars), Array(want.unicodeScalars), "\(Stress.shared.apply(s[0])) вместо \(want)")
        }
    }

    func testStressCorrections() {
        for (t, want) in [("Все молчали.", "Все молча\u{301}ли."), ("Её глаза блестели.", "Её глаза\u{301} блесте\u{301}ли."), ("Он выпил воды.", "Он вы\u{301}пил воды\u{301}.")] {
            XCTAssertEqual(Array(Stress.shared.apply(t).unicodeScalars), Array(want.unicodeScalars), Stress.shared.apply(t))
        }
        XCTAssertTrue(Stress.shared.apply("Все хорошо.").hasPrefix("Всё"))
        XCTAssertTrue(Stress.shared.apply("Все хорошо.", knowsYo: true).hasPrefix("Все"))
        XCTAssertTrue(Stress.containsYo("Вот и всё."))
        XCTAssertFalse(Stress.containsYo("Всёдорожник"))
    }

    func testStressIsFast() {
        let fresh = Stress(), begin = Date()
        XCTAssertTrue(fresh.load())
        XCTAssertLessThan(Date().timeIntervalSince(begin), 8, "Словари загружаются слишком долго")
        _ = Stress.shared.apply("Замок.")
        let start = Date()
        for _ in 0..<10 { _ = Stress.shared.apply("Старинный замок возвышался над рекой, а ворота были закрыты на тяжёлый замок.") }
        XCTAssertLessThan(Date().timeIntervalSince(start) / 10, 2)
    }

    /// Спектральные признаки звука (MFCC) по кадрам в 10 мс, без тишины по краям.
    private func features(_ b: AVAudioPCMBuffer) -> [[Double]] {
        let rate = b.format.sampleRate, x = (0..<Int(b.frameLength)).map { b.floatChannelData![0][$0] }
        let window = Int(rate * 0.025), hop = Int(rate * 0.01), size = rate > 30000 ? 2048 : 1024
        let dft = vDSP.DFT(count: size, direction: .forward, transformType: .complexComplex, ofType: Float.self)!
        let hann = (0..<window).map { Float(0.5 - 0.5 * cos(2 * Double.pi * Double($0) / Double(window - 1))) }
        func mel(_ f: Double) -> Double { 2595 * log10(1 + f / 700) }
        let low = mel(100), step = (mel(7000) - low) / 27, zero = [Float](repeating: 0, count: size)
        var energy: [Double] = [], bands: [[Double]] = []
        for start in stride(from: 0, to: x.count - window, by: hop) {
            let part = zip(x[start..<(start + window)], hann).map { $0 * $1 } + [Float](repeating: 0, count: size - window)
            let f = dft.transform(real: part, imaginary: zero)
            let power = (0...(size / 2)).map { Double(f.real[$0] * f.real[$0] + f.imaginary[$0] * f.imaginary[$0]) }
            energy.append(power.reduce(0, +))
            var v = [Double](repeating: 0, count: 26)
            for (i, e) in power.enumerated() {
                let at = (mel(Double(i) * rate / Double(size)) - low) / step
                for k in [Int(at.rounded(.down)), Int(at.rounded(.down)) + 1] where (1...26).contains(k) { v[k - 1] += e * max(0, 1 - abs(at - Double(k))) }
            }
            bands.append(v)
        }
        let top = energy.max() ?? 0
        guard let first = energy.firstIndex(where: { $0 > top / 1000 }), let last = energy.lastIndex(where: { $0 > top / 1000 }) else { return [] }
        var out = bands[first...last].map { v in
            (0..<12).map { c in (0..<26).reduce(0.0) { $0 + log(v[$1] + 1e-6 * top) * cos(Double.pi * (Double($1) + 0.5) * Double(c) / 26) } }
        }
        for c in 0..<12 {
            let mean = out.reduce(0) { $0 + $1[c] } / Double(out.count)
            let dev = sqrt(out.reduce(0) { $0 + pow($1[c] - mean, 2) } / Double(out.count)) + 1e-6
            for i in out.indices { out[i][c] = (out[i][c] - mean) / dev * (c == 0 ? 2 : 1) }
        }
        return out
    }

    /// Насколько разным получилось произношение, с поправкой на темп (DTW).
    private func distance(_ a: [[Double]], _ b: [[Double]]) -> Double {
        var old = [Double](repeating: 1e9, count: b.count + 1)
        old[0] = 0
        for x in a {
            var new = [Double](repeating: 1e9, count: b.count + 1)
            for (j, y) in b.enumerated() {
                var d = 0.0
                for c in 0..<12 { d += (x[c] - y[c]) * (x[c] - y[c]) }
                new[j + 1] = sqrt(d) + min(old[j + 1] + 0.5, new[j] + 0.5, old[j])
            }
            old = new
        }
        return old[b.count] / Double(a.count + b.count)
    }

    /// Живой голос с ударением на первый слог должен быть ближе к такому же слову быстрого голоса, чем с ударением на второй.
    /// У быстрых голосов ударение задаётся правилами чтения, поэтому они служат эталоном.
    func testVoicesObeyStress() async throws {
        func say(_ word: String, _ voice: String) async throws -> [[Double]] {
            let made = await NeuralTTS.shared.synthesize(word, voice: voice, speed: 1, pause: 0)
            return features(try XCTUnwrap(made))
        }
        for (one, two) in [("Пи\u{301}ли.", "Пили\u{301}."), ("О\u{301}рган.", "Орга\u{301}н.")] {
            var first: [[[Double]]] = [], second: [[[Double]]] = []
            for _ in 0..<2 {
                first.append(try await say(one, "irina"))
                second.append(try await say(two, "irina"))
            }
            for voice in ["irina", "st2"] {
                func lean(_ word: String) async throws -> Double {
                    var sum = 0.0
                    for _ in 0..<2 {
                        let x = try await say(word, voice)
                        sum += first.reduce(0) { $0 + distance(x, $1) } - second.reduce(0) { $0 + distance(x, $1) }
                    }
                    return sum
                }
                let a = try await lean(one), b = try await lean(two)
                XCTAssertLessThan(a, b, "\(voice): \(one)")
            }
        }
    }

    func testVoices() async throws {
        XCTAssertEqual(VoiceCatalog.neural(for: "ru").count, 36)
        XCTAssertEqual(Set((VoiceCatalog.live + VoiceCatalog.expressive).map(\.key)).count, 32)
        for (key, lang) in [("st0", "ru"), ("st7", "ru"), ("st10", "ru"), ("st20", "ru"), ("st31", "ru"), ("st5", "en"), ("irina", "ru"), ("dmitri", "ru"), ("ruslan", "ru"), ("denis", "ru")] {
            let text = lang == "ru" ? "Добрый вечер, это проверка голоса." : "Good evening, this is a voice test."
            let made = await NeuralTTS.shared.synthesize(text, voice: key, language: lang, speed: 1, pause: 0)
            let b = try XCTUnwrap(made, key)
            let seconds = Double(b.frameLength) / b.format.sampleRate
            XCTAssertTrue((1...6).contains(seconds), "\(key): \(seconds)")
            let peak = (0..<Int(b.frameLength)).map { abs(b.floatChannelData![0][$0]) }.max()!
            XCTAssertGreaterThan(peak, 0.05, key)
        }
    }

    func testSlowSpeechIsLonger() async throws {
        func length(_ speed: Double) async -> Double {
            let b = await NeuralTTS.shared.synthesize("Старый дом стоял на самом краю деревни.", voice: "st5", speed: speed, pause: 0)
            return Double(b?.frameLength ?? 0) / (b?.format.sampleRate ?? 1)
        }
        let normal = await length(1), slow = await length(0.3), fast = await length(2)
        XCTAssertEqual(slow / normal, 1 / 0.3, accuracy: 0.5)
        XCTAssertEqual(fast / normal, 0.5, accuracy: 0.1)
    }

    func testStretchKeepsPitch() {
        let rate = 22_050.0
        let tone = (0..<22_050).map { Float(sin(2 * Double.pi * 200 * Double($0) / rate)) }
        let out = TimeStretch.apply(tone, rate: 0.5, sampleRate: rate)
        XCTAssertEqual(Double(out.count), 44_100, accuracy: 1000)
        let crossings = zip(out, out.dropFirst()).filter { $0 < 0 && $1 >= 0 }.count
        XCTAssertEqual(Double(crossings) / (Double(out.count) / rate), 200, accuracy: 6)
    }

    func testQuotesAreSilent() {
        let original = #"Он сказал: «Привет, "мир"» \\ и д’Артаньян ушёл."#
        let spoken = SpokenText.prepare(original, language: "ru", rules: [])
        XCTAssertFalse(spoken.contains { "«»\"\\".contains($0) }, spoken)
        XCTAssertTrue(spoken.contains("д’Артаньян"))
        let r = (spoken as NSString).range(of: "мир")
        let back = SpokenText.originalRange(r, spoken: spoken, original: original)
        XCTAssertEqual(back, (original as NSString).range(of: "мир"))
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
        for _ in 0..<900 where player.isPlaying { try await Task.sleep(nanoseconds: 100_000_000) }
        XCTAssertNil(player.errorText)
        XCTAssertFalse(player.isPlaying)
        XCTAssertEqual(player.chapterIndex, 1)
        XCTAssertEqual(library.books[0].progress, 1, accuracy: 0.001)
        library.saveNow()
        XCTAssertEqual(Library(root: dir).books.first?.position, library.books[0].position)
    }

    func testBackdropFollowsReading() async throws {
        for s in Backdrop.sounds { XCTAssertNotNil(Backdrop.url(s.id), s.id) }
        XCTAssertEqual(Backdrop.gain(1), 1)
        try AVAudioSession.sharedInstance().setCategory(.playback)
        try AVAudioSession.sharedInstance().setActive(true)
        let b = Backdrop.shared
        var prefs = Prefs()
        b.follow(prefs, reading: true)
        XCTAssertNil(b.playing, "По умолчанию фон выключен")
        prefs.backdropOn = true
        b.follow(prefs, reading: true)
        XCTAssertEqual(b.playing, "piano")
        let first = try XCTUnwrap(b.current)
        XCTAssertTrue(first.isPlaying)
        b.follow(prefs, reading: true)
        XCTAssertTrue(b.current === first, "Перемотка не должна начинать музыку заново")
        // Конец записи: следующая копия подхватывает звук.
        first.currentTime = first.duration - 3
        try await Task.sleep(nanoseconds: 1_500_000_000)
        XCTAssertFalse(b.current === first)
        XCTAssertEqual(b.current?.isPlaying, true)
        prefs.backdrop = "rain"
        b.follow(prefs, reading: true)
        XCTAssertEqual(b.playing, "rain")
        let rain = b.current
        b.follow(prefs, reading: false)
        XCTAssertNil(b.playing)
        try await Task.sleep(nanoseconds: 1_500_000_000)
        XCTAssertEqual(rain?.isPlaying, false)
        XCTAssertFalse(first.isPlaying)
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

@MainActor
final class MediaTests: XCTestCase {
    private func files(long: Bool = false) throws -> [URL] {
        let dir = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "Audio", withExtension: nil))
        return try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("long") == long }.sorted { $0.path < $1.path }
    }
    private func library() -> MusicLibrary {
        MusicLibrary(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
    }

    func testImportsEveryFormat() async throws {
        let list = try files(), lib = library()
        XCTAssertEqual(list.count, 13)
        for f in list {
            let t = try await lib.importOne(f)
            // В TTA длина хранится целыми кадрами по 1,045 с, VLC округляет её вверх.
            XCTAssertEqual(t.duration, 1.5, accuracy: f.pathExtension == "tta" ? 1.05 : 0.3, f.lastPathComponent)
            XCTAssertGreaterThan(t.sampleRate, 8000, f.lastPathComponent)
        }
        XCTAssertEqual(lib.tracks.first { $0.format == "FLAC" }?.artist, "Тест")
        XCTAssertEqual(lib.tracks.first { $0.format == "FLAC" }?.title, "Тон")
    }

    private func playQueue(long: Bool, rounds: Int) async throws {
        let lib = library()
        for f in try files(long: long) where ["flac", "opus", "wma", "mp3"].contains(f.pathExtension) { try await lib.importOne(f) }
        XCTAssertEqual(lib.tracks.count, 4)
        for round in 0..<rounds {
            let deck = Deck(music: lib, radio: RadioStore())
            deck.prefs = MediaPrefs()
            deck.prefs.equalizerOn = round % 2 == 0
            deck.prefs.bands[0] = 6
            deck.play(lib.tracks[0], in: lib.tracks)
            XCTAssertTrue(deck.isActive)
            var reached: [String: Double] = [:]
            for _ in 0..<600 where deck.isActive {
                if let t = deck.track { reached[t.format] = max(reached[t.format] ?? 0, deck.time) }
                try await Task.sleep(nanoseconds: 100_000_000)
            }
            let log = "прогон \(round): " + deck.trace.joined(separator: " ") + " \(reached)"
            XCTAssertNil(deck.errorText, log)
            XCTAssertFalse(deck.isActive, log)
            XCTAssertFalse(deck.trace.contains("restart"), log)
            // Каждая песня сыграла ровно один раз и по порядку.
            XCTAssertEqual(deck.trace.filter { $0.first!.isLetter }, lib.tracks.map(\.format), log)
            if long { for t in lib.tracks { XCTAssertGreaterThan(reached[t.format] ?? 0, 3.5, "\(t.format) \(log)") } }
            deck.prefs = MediaPrefs()
        }
    }
    func testPlaysShortQueue() async throws { try await playQueue(long: false, rounds: 4) }
    func testPlaysSongQueue() async throws { try await playQueue(long: true, rounds: 2) }

    func testQuickSwitchingPlaysLastChosen() async throws {
        let lib = library()
        for f in try files() where ["flac", "mp3", "wav", "ogg"].contains(f.pathExtension) { try await lib.importOne(f) }
        let deck = Deck(music: lib, radio: RadioStore())
        deck.prefs = MediaPrefs()
        deck.prefs.repeatMode = .one
        deck.play(lib.tracks[0], in: lib.tracks)
        try await Task.sleep(nanoseconds: 700_000_000)
        for _ in 0..<3 { deck.next(); try await Task.sleep(nanoseconds: 50_000_000) }
        for _ in 0..<80 where deck.time < 0.3 { try await Task.sleep(nanoseconds: 100_000_000) }
        XCTAssertEqual(deck.track?.id, lib.tracks[3].id)
        XCTAssertGreaterThan(deck.time, 0.2)
        XCTAssertNil(deck.errorText)
        // Пауза и продолжение с того же места.
        deck.pause()
        let at = deck.time
        try await Task.sleep(nanoseconds: 600_000_000)
        XCTAssertEqual(deck.time, at)
        deck.play()
        XCTAssertTrue(deck.isActive)
        deck.pause()
        deck.prefs = MediaPrefs()
    }

    func testBookAndMusicDoNotOverlap() async throws {
        let lib = library()
        try await lib.importOne(try XCTUnwrap(files().first { $0.pathExtension == "wav" }))
        let deck = Deck(music: lib, radio: RadioStore())
        let books = Library(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let player = Player(library: books, settings: AppSettings())
        player.open(try books.add(ParsedBook(title: "Т", language: "ru", chapters: [Chapter(title: "А", paragraphs: ["Раз два три четыре пять."])]), format: "TXT"))
        player.play()
        deck.play(lib.tracks[0], in: lib.tracks)
        XCTAssertFalse(player.isPlaying)
        player.play()
        XCTAssertFalse(deck.isActive)
        player.pause()
    }

    func testRadioCatalogParsing() throws {
        let json = #"[{"stationuuid":"1","name":" Тест ","url":"http://a/b","url_resolved":"","codec":"MP3","bitrate":128,"country":"Russia","tags":"pop,rock,x","favicon":null},{"stationuuid":"2","name":"Дубль","url":"http://a/b"}]"#
        let s = try RadioCatalog.decode(Data(json.utf8))
        XCTAssertEqual(s.map(\.name), ["Тест"])
        XCTAssertEqual(s[0].details, "Russia, MP3 128 кбит/с, pop, rock")
        XCTAssertEqual(RadioCatalog.firstStream(in: "[playlist]\nFile1=http://x/y\n"), "http://x/y")
        XCTAssertEqual(RadioCatalog.firstStream(in: "#EXTM3U\nhttps://x/z"), "https://x/z")
    }

    /// Проверяет настоящий эфир: каталог, поток и приём звука.
    func testLiveRadio() async throws {
        let found = (try? await RadioCatalog.search(name: "", country: "DE", tag: "", order: "clickcount", minBitrate: 0, offset: 0)) ?? []
        try XCTSkipIf(found.isEmpty, "Каталог недоступен со сборочной машины")
        let deck = Deck(music: library(), radio: RadioStore())
        var heard = false
        for s in found.prefix(4) where !heard {
            deck.play(s)
            for _ in 0..<150 where !heard {
                try await Task.sleep(nanoseconds: 100_000_000)
                heard = deck.isActive && !deck.isBuffering
            }
        }
        deck.pause()
        XCTAssertTrue(heard)
    }

    func testSettingsSurviveUpdate() {
        // Настройки старой версии не знают новых полей и не должны сбрасываться.
        let p = Stored.merge(Data(#"{"speed":1.5,"rules":[]}"#.utf8), into: Prefs())
        XCTAssertEqual(p.speed, 1.5)
        XCTAssertEqual(p.fontSize, Prefs().fontSize)
    }
}
