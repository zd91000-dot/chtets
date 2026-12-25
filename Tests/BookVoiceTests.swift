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

    /// Ответы получены исходной программой Silero Stress. «Аустерли́ца» исправлена вручную: там программа ошибалась, а словарь поправок прав.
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
        let rate: Double = b.format.sampleRate
        let source = b.floatChannelData![0]
        let count = Int(b.frameLength)
        let window = Int(rate * 0.025)
        let hop = Int(rate * 0.01)
        let size: Int = rate > 30000 ? 2048 : 1024
        let half: Int = size / 2
        let dft = vDSP.DFT(count: size, direction: .forward, transformType: .complexComplex, ofType: Float.self)!
        var hann = [Float](repeating: 0, count: window)
        for i in 0..<window {
            let phase: Double = 2.0 * Double.pi * Double(i) / Double(window - 1)
            hann[i] = Float(0.5 - 0.5 * cos(phase))
        }
        func mel(_ f: Double) -> Double { return 2595.0 * log10(1.0 + f / 700.0) }
        let low: Double = mel(100)
        let step: Double = (mel(7000) - low) / 27.0
        var places = [Double](repeating: 0, count: half + 1)
        for i in 0...half {
            let hertz: Double = Double(i) * rate / Double(size)
            places[i] = (mel(hertz) - low) / step
        }
        let zero = [Float](repeating: 0, count: size)
        var energy: [Double] = []
        var bands: [[Double]] = []
        var start = 0
        while start + window < count {
            var part = zero
            for i in 0..<window { part[i] = source[start + i] * hann[i] }
            var re = zero
            var im = zero
            dft.transform(inputReal: part, inputImaginary: zero, outputReal: &re, outputImaginary: &im)
            var sum: Double = 0
            var v = [Double](repeating: 0, count: 26)
            for i in 0...half {
                let r = Double(re[i])
                let m = Double(im[i])
                let e: Double = r * r + m * m
                sum += e
                let at: Double = places[i]
                let left = Int(floor(at))
                let share: Double = at - Double(left)
                if left >= 1 && left <= 26 { v[left - 1] += e * (1.0 - share) }
                if left >= 0 && left <= 25 { v[left] += e * share }
            }
            energy.append(sum)
            bands.append(v)
            start += hop
        }
        let top: Double = energy.max() ?? 0
        let limit: Double = top / 1000.0
        guard let first = energy.firstIndex(where: { $0 > limit }), let last = energy.lastIndex(where: { $0 > limit }) else { return [] }
        var out: [[Double]] = []
        for v in bands[first...last] {
            var row = [Double](repeating: 0, count: 12)
            for k in 0..<26 {
                let value: Double = log(v[k] + 1e-6 * top)
                for c in 0..<12 {
                    let phase: Double = Double.pi * (Double(k) + 0.5) * Double(c) / 26.0
                    row[c] += value * cos(phase)
                }
            }
            out.append(row)
        }
        let n = Double(out.count)
        for c in 0..<12 {
            var mean: Double = 0
            for row in out { mean += row[c] }
            mean /= n
            var spread: Double = 0
            for row in out {
                let d: Double = row[c] - mean
                spread += d * d
            }
            let dev: Double = (spread / n).squareRoot() + 1e-6
            let weight: Double = c == 0 ? 2 : 1
            for i in out.indices { out[i][c] = (out[i][c] - mean) / dev * weight }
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
                for c in 0..<12 {
                    let gap: Double = x[c] - y[c]
                    d += gap * gap
                }
                let side: Double = min(old[j + 1], new[j]) + 0.5
                new[j + 1] = d.squareRoot() + min(side, old[j])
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
            for voice in ["irina", "st2", "pro4"] {
                func lean(_ word: String) async throws -> Double {
                    var sum = 0.0
                    for _ in 0..<2 {
                        let x = try await say(word, voice)
                        for sample in first { sum += distance(x, sample) }
                        for sample in second { sum -= distance(x, sample) }
                    }
                    return sum
                }
                let a = try await lean(one), b = try await lean(two)
                XCTAssertLessThan(a, b, "\(voice): \(one)")
            }
        }
    }

    func testVoices() async throws {
        XCTAssertEqual(VoiceCatalog.neural(for: "ru").count, 45)
        XCTAssertEqual(Set((VoiceCatalog.live + VoiceCatalog.expressive).map(\.key)).count, 32)
        for (key, lang) in (0..<9).map({ ("pro\($0)", "ru") }) + [("st0", "ru"), ("st7", "ru"), ("st10", "ru"), ("st20", "ru"), ("st31", "ru"), ("st5", "en"), ("irina", "ru"), ("dmitri", "ru"), ("ruslan", "ru"), ("denis", "ru")] {
            let text = lang == "ru" ? "Добрый вечер, это проверка голоса." : "Good evening, this is a voice test."
            let made = await NeuralTTS.shared.synthesize(text, voice: key, language: lang, speed: 1, pause: 0)
            let b = try XCTUnwrap(made, key)
            let seconds = Double(b.frameLength) / b.format.sampleRate
            XCTAssertTrue((1...6).contains(seconds), "\(key): \(seconds)")
            let peak = (0..<Int(b.frameLength)).map { abs(b.floatChannelData![0][$0]) }.max()!
            XCTAssertGreaterThan(peak, 0.05, key)
        }
    }

    /// Свой голос: файл Supertonic разбирается, сохраняется и звучит.
    func testMyVoice() async throws {
        let old = MyVoices.folder
        MyVoices.folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { MyVoices.folder = old }
        // Числа берём из первого голоса приложения.
        let bin = try Data(contentsOf: XCTUnwrap(VoiceCatalog.modelFolder("st5")).appendingPathComponent("voice.bin"))
        let head = bin.prefix(48).withUnsafeBytes { p in (0..<6).map { Int(p.loadUnaligned(fromByteOffset: $0 * 8, as: Int64.self)) } }
        XCTAssertEqual([head[1], head[2], head[4], head[5]], [50, 256, 8, 16])
        func floats(_ at: Int, _ n: Int) -> [Float] { bin.withUnsafeBytes { p in (0..<n).map { p.loadUnaligned(fromByteOffset: at + $0 * 4, as: Float.self) } } }
        let ttl = floats(48 + 5 * 12800 * 4, 12800), dp = floats(48 + head[0] * 12800 * 4 + 5 * 128 * 4, 128)
        func nested(_ x: [Float], _ w: Int) -> [[[Double]]] { [stride(from: 0, to: x.count, by: w).map { x[$0..<$0 + w].map(Double.init) }] }
        let json = try JSONSerialization.data(withJSONObject: ["name": "Проба", "style_ttl": ["data": nested(ttl, 256)], "style_dp": ["data": nested(dp, 16)]])
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("voice-\(UUID().uuidString).json")
        try json.write(to: url)
        let v = try MyVoices.add(url)
        XCTAssertEqual(v.name, "Проба")
        XCTAssertEqual(v.ttl, ttl)
        XCTAssertEqual(try MyVoices.add(url).id, v.id, "Повторно не добавляется")
        XCTAssertEqual(MyVoices.all().count, 1)
        XCTAssertEqual(MyVoices.binary(v).count, 48 + 12928 * 4)
        XCTAssertEqual(VoiceCatalog.name("neural:" + v.key), "Проба")
        XCTAssertTrue(VoiceCatalog.exists("neural:" + v.key))
        for key in [v.key, "st0", v.key] {
            let made = await NeuralTTS.shared.synthesize("Добрый вечер, это проверка голоса.", voice: key, speed: 1, pause: 0)
            let b = try XCTUnwrap(made, key)
            XCTAssertTrue((1...6).contains(Double(b.frameLength) / b.format.sampleRate), key)
        }
        MyVoices.delete(v)
        XCTAssertFalse(VoiceCatalog.exists("neural:" + v.key))
        XCTAssertThrowsError(try MyVoices.parse(Data("{}".utf8), fallback: ""))
        XCTAssertThrowsError(try MyVoices.parse(Data(#"{"style_ttl":{"data":[1]},"style_dp":{"data":[1]}}"#.utf8), fallback: ""))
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

    func testRussianText() throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "reading", withExtension: "json"))
        for p in try JSONDecoder().decode([[String]].self, from: Data(contentsOf: url)) { XCTAssertEqual(RussianText.expand(p[0]), p[1]) }
        XCTAssertEqual(RussianText.expand("New York Times", latin: true), "нью йорк таймс")
    }

    func testStressDictionary() {
        XCTAssertEqual(Array(Stress.shared.apply("абелий").unicodeScalars), Array("абе\u{301}лий".unicodeScalars))
        XCTAssertNil(Stress.find("абырвалг", in: Data("аббат 3 -1\nяма 0 -1\n".utf8)))
        XCTAssertEqual(Stress.find("яма", in: Data("аббат 3 -1\nяма 0 -1\n".utf8))?.stress, 0)
    }

    func testSentenceKinds() {
        for (t, k) in [("Он пришёл.", 0), ("Где ты был?", 1), ("Ты придёшь?", 2), ("Чай или кофе?", 3), ("Ты придёшь, правда?", 4), ("Какая радость!", 5), ("Что?!", 1)] {
            XCTAssertEqual(Silero.kind(t.lowercased()), Int64(k), t)
        }
        XCTAssertEqual(Silero.spelled("Кто-то (это он) пришёл"), "кт+о-то, это +он, приш+ёл.")
        let talk = Silero.encode("— Привет, — сказал он.")
        XCTAssertGreaterThan(talk?.pitch.first ?? 0, 1)
        XCTAssertLessThan(talk?.pitch.last ?? 2, 1)
    }

    func testDictorSpeed() async throws {
        func length(_ speed: Double) async -> Double {
            let b = await NeuralTTS.shared.synthesize("Старый дом стоял на самом краю деревни.", voice: "pro2", speed: speed, pause: 0)
            return Double(b?.frameLength ?? 0) / (b?.format.sampleRate ?? 1)
        }
        let normal = await length(1), slow = await length(0.5), fast = await length(2)
        XCTAssertEqual(slow / normal, 2, accuracy: 0.3)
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
        XCTAssertEqual(library.books[0].shelf, .done, "Дослушанная книга отмечается сама")
        XCTAssertNotNil(library.books[0].finishedAt)
        library.saveNow()
        XCTAssertEqual(Library(root: dir).books.first?.position, library.books[0].position)
        XCTAssertEqual(Library(root: dir).books.first?.shelf, .done)
        // Повторное включение дослушанной книги начинает её сначала.
        player.play()
        XCTAssertEqual(player.chapterIndex, 0)
        XCTAssertEqual(library.books[0].shelf, .reading)
        player.pause()
    }

    func testBookShelves() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let library = Library(root: dir)
        func add(_ title: String, _ author: String, _ size: Int) throws -> UUID {
            try library.add(ParsedBook(title: title, author: author, language: "ru",
                                       chapters: [Chapter(title: "А", paragraphs: [String(repeating: "а", count: size)])]), format: "TXT").id
        }
        let a = try add("Яблоко", "Чехов", 100), b = try add("Арбуз", "", 300), c = try add("Вишня", "Бунин", 200)
        XCTAssertTrue(library.books.allSatisfy { $0.shelf == .new })
        library.setPosition(Position(chapter: 0, sentence: 0, fraction: 0.5), for: a)
        XCTAssertEqual(library.book(a)?.shelf, .reading)

        // Отметка сохраняет место в книге, отмена возвращает всё как было.
        library.mark([a, b], .done)
        XCTAssertEqual(library.book(a)?.shelf, .done)
        XCTAssertEqual(library.book(a)?.position.fraction, 0.5)
        XCTAssertEqual(library.undo?.before.count, 2)
        library.undoMark()
        XCTAssertEqual(library.book(a)?.shelf, .reading)
        XCTAssertEqual(library.book(b)?.shelf, .new)
        XCTAssertNil(library.book(b)?.finishedAt)

        library.mark([b], .done)
        library.setFavorite([c], true)
        XCTAssertEqual(BookFilter.list.map { f in library.books.filter(f.contains).count }, [3, 1, 1, 1, 0, 1])
        for f in BookFilter.list { XCTAssertEqual(BookFilter(f.id), f) }

        let list = library.books
        XCTAssertEqual(BookSort.title.arrange(list).map(\.id), [b, c, a])
        XCTAssertEqual(BookSort.title.arrange(list, reversed: true).map(\.id), [a, c, b])
        XCTAssertEqual(BookSort.author.arrange(list).map(\.id), [c, a, b], "Без автора в конце")
        XCTAssertEqual(BookSort.short.arrange(list).map(\.id), [a, c, b])
        XCTAssertEqual(BookSort.progress.arrange(list).map(\.id), [a, c, b])
        XCTAssertEqual(BookSort.finished.arrange(list).first?.id, b)
        XCTAssertEqual(BookGroup.make(list, by: "shelf").map(\.title), ["Слушаю", "Новые", "Прослушанные"])
        XCTAssertEqual(BookGroup.make(list, by: "author").map(\.title), ["Бунин", "Чехов", "Без автора"])

        library.markListening(b)
        XCTAssertEqual(library.book(b)?.shelf, .reading)
        library.saveNow()
        XCTAssertEqual(Library(root: dir).books, library.books)
    }

    /// Список книг из версии 2.10 и старше открывается без потерь.
    func testOldLibraryOpens() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let old = #"""
        [{"id":"5B2E0F0C-0D0E-4B53-9A53-0E6F1B2C3D4E","title":"Т","author":"","language":"ru","format":"TXT","added":700000000,"lastOpened":700000500,
        "chapterTitles":["А"],"chapterLengths":[10],"position":{"chapter":0,"sentence":1,"fraction":1},"bookmarks":[]},
        {"id":"6B2E0F0C-0D0E-4B53-9A53-0E6F1B2C3D4E","title":"У","author":"","language":"ru","format":"TXT","added":700000000,
        "chapterTitles":["А"],"chapterLengths":[10],"position":{"chapter":0,"sentence":0,"fraction":0},"bookmarks":[]}]
        """#
        try Data(old.utf8).write(to: dir.appendingPathComponent("library.json"))
        let books = Library(root: dir).books
        XCTAssertEqual(books.map(\.shelf), [.done, .new])
        XCTAssertEqual(books.first?.finishedAt, books.first?.lastOpened)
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

    private func songs(_ artists: [String]) -> [Track] {
        artists.enumerated().map { i, a in
            Track(title: "\(i)", artist: a, album: "Альбом " + a, number: 100 - i, file: "\(i).mp3", format: "MP3",
                  added: Date(timeIntervalSince1970: Double(i)), favorite: i == 4, plays: [3, 1, 2, 0, 1, 5][i % 6])
        }
    }

    func testPlayOrders() {
        let list = songs(["А", "Б", "А", "В", "Б", "А"]), t = list[2]
        for o in PlayOrder.allCases {
            let r = o.arrange(list, first: t)
            XCTAssertEqual(Set(r.map(\.id)), Set(list.map(\.id)), o.rawValue)
            XCTAssertEqual(r.count, list.count, o.rawValue)
            XCTAssertEqual(o.arrange([], first: nil).count, 0)
            XCTAssertEqual(o.arrange([t], first: t), [t])
        }
        func names(_ o: PlayOrder, _ first: Track?) -> String { o.arrange(list, first: first).map(\.title).joined() }
        XCTAssertEqual(names(.straight, t), "012345")
        XCTAssertEqual(names(.reverse, t), "543210")
        XCTAssertEqual(names(.fresh, nil), "543210")
        XCTAssertEqual(names(.fresh, t), "254310")
        XCTAssertEqual(names(.rare, nil), "314205")
        XCTAssertEqual(names(.loved, nil), "450213")
        for _ in 0..<300 {
            XCTAssertEqual(names(.shuffle, t).first, "2")
            // Альбом выбранной песни идёт первым и целиком, внутри по номерам.
            XCTAssertTrue(names(.albums, t).hasPrefix("520"))
            // Три песни одного автора из шести всегда можно развести.
            let mixed = PlayOrder.mixed.arrange(list, first: t).map(\.artist)
            XCTAssertFalse(zip(mixed, mixed.dropFirst()).contains { $0 == $1 }, "\(mixed)")
        }
        XCTAssertGreaterThan(Set((0..<50).map { _ in names(.shuffle, nil) }).count, 5)
        // Один автор на весь список: чередовать нечего, но песни не теряются.
        XCTAssertEqual(PlayOrder.mixed.arrange(songs(["А", "А", "А"]), first: nil).count, 3)
    }

    /// Режимы на настоящем движке: обратный порядок, «одна и стоп», новый круг, правка очереди.
    func testPlayModes() async throws {
        let lib = library()
        for f in try files() where ["flac", "mp3", "wav", "ogg"].contains(f.pathExtension) { try await lib.importOne(f) }
        let list = lib.tracks
        let deck = Deck(music: lib, radio: RadioStore())
        deck.prefs = MediaPrefs()
        deck.setOrder(.reverse)
        deck.playAll(list)
        XCTAssertEqual(deck.track?.id, list.last?.id)
        for _ in 0..<300 where deck.isActive { try await Task.sleep(nanoseconds: 100_000_000) }
        XCTAssertEqual(deck.trace.filter { $0.first!.isLetter }, list.reversed().map(\.format))

        deck.setOrder(.straight)
        deck.prefs.repeatMode = .single
        deck.playAll(list)
        for _ in 0..<150 where deck.isActive { try await Task.sleep(nanoseconds: 100_000_000) }
        XCTAssertFalse(deck.isActive)
        XCTAssertEqual(deck.track?.id, list[0].id)

        deck.prefs.repeatMode = .all
        deck.shufflePlay(list)
        XCTAssertEqual(deck.prefs.playOrder, .shuffle)
        deck.jump(to: deck.order[3])
        let last = deck.track?.id
        deck.next()
        XCTAssertNotEqual(deck.track?.id, last)
        XCTAssertEqual(deck.order.first?.id, deck.track?.id)
        XCTAssertEqual(Set(deck.order.map(\.id)), Set(list.map(\.id)))

        // Играющую песню убрать из очереди нельзя, остальные можно.
        deck.removeFromOrder(IndexSet([0, 1]))
        XCTAssertEqual(deck.order.count, 3)
        XCTAssertEqual(deck.order.first?.id, deck.track?.id)
        deck.pause()
        deck.prefs = MediaPrefs()
        XCTAssertNil(deck.errorText)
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
