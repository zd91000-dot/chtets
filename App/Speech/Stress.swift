import Foundation
import Accelerate

/// Расставляет ударения и букву «ё» в русском тексте. Омографы («за́мок» и «замо́к») различает по смыслу фразы.
/// Модель и словари взяты из Silero Stress (лицензия MIT), подготовка: scripts/make_stress.py.
/// Класс не потокобезопасен: NeuralTTS вызывает его из одной очереди.
final class Stress {
    static let shared = Stress()
    static let mark: UnicodeScalar = "\u{301}"

    private struct Header: Decodable {
        let tensors: [String: [Int]]
        let ngramScale, ngramZero, wordScale, wordZero: Float
        let positions: Int
        let homographs: [String: [String]]
        let phrases: [String: [Variant]]
    }
    /// Готовая подсказка: если рядом со словом есть такая фраза, ударение известно без модели.
    private struct Variant: Decodable {
        let index: Int
        let word: String
        let phrases: [String]
        init(from d: Decoder) throws {
            var c = try d.unkeyedContainer()
            index = try c.decode(Int.self)
            word = try c.decode(String.self)
            phrases = try c.decode([String].self)
        }
    }

    private static let size = 312, heads = 12, vowels = Set("аоуыэиеяёю".unicodeScalars)

    private var header: Header?
    private var bytes = Data()
    private var tensors: [String: [Float]] = [:]
    private var grams: [String: Int] = [:]
    private var vocab: [String: Int] = [:]
    private var exceptions: [String: (stress: Int, yo: Int)] = [:]
    private var corrections = Data()
    private var tried = false

    // MARK: Загрузка

    @discardableResult func load() -> Bool {
        if tried { return header != nil }
        tried = true
        guard let root = Bundle.main.url(forResource: "Stress", withExtension: nil) else { return false }
        func lines(_ name: String) throws -> [Substring] {
            try String(contentsOf: root.appendingPathComponent(name), encoding: .utf8).split(separator: "\n", omittingEmptySubsequences: false)
        }
        do {
            bytes = try Data(contentsOf: root.appendingPathComponent("model.bin"), options: .alwaysMapped)
            let h = try JSONDecoder().decode(Header.self, from: Data(contentsOf: root.appendingPathComponent("model.json")))
            for (i, g) in try lines("ngrams.txt").enumerated() { grams[String(g)] = i }
            for (i, g) in try lines("vocab.txt").enumerated() { vocab[String(g)] = i }
            for l in try lines("exceptions.txt") {
                let p = l.split(separator: " ")
                if p.count == 3, let s = Int(p[1]), let y = Int(p[2]) { exceptions[String(p[0])] = (s, y) }
            }
            for (name, place) in h.tensors where name != "ngrams" && name != "words" {
                // Копируем блоком: поэлементное чтение заметно задерживало бы первую фразу.
                var values = [Float](repeating: 0, count: place[1])
                values.withUnsafeMutableBytes { to in
                    bytes.withUnsafeBytes { to.copyMemory(from: UnsafeRawBufferPointer(rebasing: $0[place[0]..<(place[0] + place[1] * 4)])) }
                }
                tensors[name] = values
            }
            corrections = (try? Data(contentsOf: root.appendingPathComponent("corrections.txt"), options: .alwaysMapped)) ?? Data()
            header = h
        } catch { return false }
        return true
    }

    /// Строка сжатой таблицы векторов.
    private func row(_ table: String, _ i: Int, _ width: Int, _ scale: Float, _ zero: Float) -> [Float] {
        let start = (header?.tensors[table]?[0] ?? 0) + i * width
        return bytes.withUnsafeBytes { raw in
            (0..<width).map { (Float(raw.load(fromByteOffset: start + $0, as: Int8.self)) - zero) * scale }
        }
    }

    // MARK: Разметка

    /// После ударной гласной ставит знак «́». Слова, где он уже есть, не меняет.
    /// `knowsYo`: в книге печатают «всё» через «ё», значит «все» нужно читать как написано.
    func apply(_ text: String, knowsYo: Bool = false) -> String {
        guard load() else { return text }
        let source = Array(text.precomposedStringWithCanonicalMapping.unicodeScalars)
        var out: [UnicodeScalar] = []
        var i = 0
        while i < source.count {
            guard Self.isLetter(source[i]) else { out.append(source[i]); i += 1; continue }
            var end = i
            while end < source.count, Self.isLetter(source[end]) || source[end] == Self.mark { end += 1 }
            let word = Array(source[i..<end])
            out += word.contains(Self.mark) ? word : marked(word, at: i, in: source, knowsYo: knowsYo)
            i = end
        }
        var s = String.UnicodeScalarView()
        s.append(contentsOf: out)
        return String(s)
    }

    static func containsYo(_ text: String) -> Bool {
        text.range(of: #"(?<!\p{L})всё(?!\p{L})"#, options: [.regularExpression, .caseInsensitive]) != nil
    }

    private static func isLetter(_ u: UnicodeScalar) -> Bool { (0x410...0x44F).contains(u.value) || u.value == 0x401 || u.value == 0x451 }

    private func marked(_ word: [UnicodeScalar], at start: Int, in source: [UnicodeScalar], knowsYo: Bool) -> [UnicodeScalar] {
        let lower = Array(Self.string(word).lowercased().unicodeScalars)
        let key = Self.string(lower)
        guard lower.count == word.count else { return word }
        if let v = homograph(key, before: source[..<start], after: source[(start + word.count)...], knowsYo: knowsYo) {
            return place(word, stress: v.index, letters: Array(v.word.unicodeScalars))
        }
        if lower.contains("ё") { return word }
        if let e = Self.find(key, in: corrections) ?? exceptions[key] {
            var letters = lower
            if letters.indices.contains(e.yo) { letters[e.yo] = "ё" }
            return place(word, stress: e.stress, letters: letters)
        }
        let positions = lower.indices.filter { Self.vowels.contains(lower[$0]) }
        guard !positions.isEmpty else { return word }
        let (stress, yo) = predict(lower)
        let place0 = stress.index < positions.count ? positions[stress.index] : nil
        var letters = lower
        let es = lower.indices.filter { lower[$0] == "е" }
        if yo.index > 0, yo.index <= es.count, yo.probability > 0.5, es[yo.index - 1] == place0 { letters[es[yo.index - 1]] = "ё" }
        return place(word, stress: stress.probability > 0.5 ? place0 : nil, letters: letters)
    }

    /// Поправки словарей к модели (115 тысяч слов) отсортированы, поэтому ищем делением пополам и не держим их в памяти.
    static func find(_ word: String, in data: Data) -> (stress: Int, yo: Int)? {
        let key = Array(word.utf8)
        return data.withUnsafeBytes { raw -> (Int, Int)? in
            let b = raw.bindMemory(to: UInt8.self)
            var low = 0, high = b.count
            while low < high {
                var start = (low + high) / 2
                while start > low, b[start - 1] != 10 { start -= 1 }
                var i = 0, order = 0
                while order == 0 {
                    let c = start + i < b.count ? b[start + i] : 10
                    if i == key.count { order = c == 32 ? 2 : -1 } else if c == 32 || c == 10 || c < key[i] { order = 1 } else if c > key[i] { order = -1 }
                    i += 1
                }
                var end = start
                while end < b.count, b[end] != 10 { end += 1 }
                if order == 2 {
                    let p = String(decoding: UnsafeBufferPointer(rebasing: b[(start + key.count + 1)..<end]), as: UTF8.self).split(separator: " ").compactMap { Int($0) }
                    return p.count == 2 ? (p[0], p[1]) : nil
                }
                if order == 1 { low = min(end + 1, high) } else { high = start }
            }
            return nil
        }
    }

    /// Возвращает слово с исходным регистром, буквами «ё» и знаком ударения.
    private func place(_ word: [UnicodeScalar], stress: Int?, letters: [UnicodeScalar]) -> [UnicodeScalar] {
        guard letters.count == word.count else { return word }
        let many = letters.filter { Self.vowels.contains($0) }.count > 1
        var out: [UnicodeScalar] = []
        for (i, u) in word.enumerated() {
            if letters[i] == "ё", u == "е" || u == "Е" { out.append(u == "е" ? "ё" : "Ё") } else { out.append(u) }
            // «Ё» и так ударная, а в коротком слове выбирать не из чего.
            if i == stress, many, letters[i] != "ё" { out.append(Self.mark) }
        }
        return out
    }

    private static func string<S: Sequence>(_ s: S) -> String where S.Element == UnicodeScalar {
        var v = String.UnicodeScalarView()
        v.append(contentsOf: s)
        return String(v)
    }

    // MARK: Обычные слова

    private func predict(_ word: [UnicodeScalar]) -> (stress: (index: Int, probability: Float), yo: (index: Int, probability: Float)) {
        let w: [UnicodeScalar] = ["<"] + word + [">"]
        var sum = [Float](repeating: 0, count: 16), count: Float = 0
        for n in 1...w.count {
            for i in 0...(w.count - n) {
                guard let id = grams[Self.string(w[i..<(i + n)])], let h = header else { continue }
                let r = row("ngrams", id, 16, h.ngramScale, h.ngramZero)
                for k in 0..<16 { sum[k] += r[k] }
                count += 1
            }
        }
        if count == 0, let id = grams["UNK"], let h = header { sum = row("ngrams", id, 16, h.ngramScale, h.ngramZero); count = 1 }
        let x = sum.map { $0 / max(1, count) }
        func classify(_ part: String) -> (Int, Float) {
            var v = x
            for layer in [0, 2, 4, 6] {
                v = linear(v, 1, "\(part).\(layer)")
                if layer < 6 { v = v.map { max(0, $0) } }
            }
            let top = v.max() ?? 0, i = v.firstIndex(of: top) ?? 0
            return (i, 1 / v.reduce(0) { $0 + exp($1 - top) })
        }
        return (classify("stress_clf"), classify("yo_clf"))
    }

    // MARK: Омографы

    /// Поправки к модели для частых слов, где она слишком охотно выбирает редкое значение.
    private static let bias: [String: Float] = ["потом": 3, "глаза": 7, "воды": 3, "сестры": 1]
    private static let pluralVerb = "(?:ли|лись|ют|ут|ат|ят|ются|утся|атся|ятся)"
    private static let everybody = try! NSRegularExpression(
        pattern: "^\\s+(?:(?:это|они|мы|вы|вдруг|вокруг|сразу|разом|тут|там|уже|тоже|давно)\\s+)?(?!(?:или|если|ли)(?![а-яё]))[а-яё]*" + pluralVerb + "(?![а-яё])",
        options: .caseInsensitive)

    private func homograph(_ word: String, before: ArraySlice<UnicodeScalar>, after: ArraySlice<UnicodeScalar>, knowsYo: Bool) -> (index: Int, word: String)? {
        guard let h = header else { return nil }
        let variants = h.homographs[word], known = h.phrases[word]
        guard variants != nil || known != nil else { return nil }
        if word == "все" {
            if knowsYo { return (2, "все") }
            let next = Self.string(after.prefix(60))
            if Self.everybody.firstMatch(in: next, range: NSRange(location: 0, length: next.utf16.count)) != nil { return (2, "все") }
        }
        let plain = { (s: ArraySlice<UnicodeScalar>) in Self.string(s.filter { $0 != Self.mark }) }
        let left = String(Self.clean(plain(before), isStart: true).suffix(150))
        let right = String(Self.clean(plain(after), isStart: false).prefix(150))
        let text = (left + " [HOMO] " + word + " [/HOMO] " + right).trimmingCharacters(in: .whitespacesAndNewlines)
        if let known, let v = Self.match(known, word, text) { return (v.index, v.word) }
        guard let variants, variants.count == 2, let logit = context(text) else { return nil }
        let v = variants[logit + (Self.bias[word] ?? 0) > 0 ? 1 : 0]
        guard let plus = v.unicodeScalars.firstIndex(of: "+") else { return nil }
        return (v.unicodeScalars.distance(from: v.unicodeScalars.startIndex, to: plus), v.replacingOccurrences(of: "+", with: ""))
    }

    private static func match(_ variants: [Variant], _ word: String, _ text: String) -> Variant? {
        let t = text.lowercased()
        var best: (start: String.Index, v: Variant)?
        func inWord(_ c: Character) -> Bool { c == "-" || c.unicodeScalars.contains(where: isLetter) }
        for v in variants {
            for p in v.phrases {
                guard let r = t.range(of: p.lowercased()) else { continue }
                if r.lowerBound > t.startIndex, inWord(t[t.index(before: r.lowerBound)]) { continue }
                if r.upperBound < t.endIndex, inWord(t[r.upperBound]) { continue }
                if best == nil || r.lowerBound < best!.start { best = (r.lowerBound, v) }
            }
        }
        return best?.v
    }

    private static func clean(_ s: String, isStart: Bool) -> String {
        var t = s
        for (p, r) in [(#"[^a-zA-Zа-яА-ЯёЁ0-9\s.!?,\-]"#, ""), (#"\s+"#, " "), (#"-{2,}"#, " - "), (#"([.!?])\1+"#, "$1"), (#",{2,}"#, ","),
                       (#"\s+([.,!?])"#, "$1"), (#"([.!?])\1+"#, "$1"), (#",{2,}"#, ","), (#"([.,!?])(?=\S)"#, "$1 "), (#"\s+"#, " ")] {
            t = t.replacingOccurrences(of: p, with: r, options: .regularExpression)
        }
        t = t.trimmingCharacters(in: .whitespacesAndNewlines)
        if isStart {
            t = String(t.drop { " .,!?-".contains($0) })
            return t.prefix(1).uppercased() + t.dropFirst().lowercased()
        }
        guard let last = t.last else { return "" }
        return String(t.prefix(1)) + t.dropFirst().lowercased() + (".!?".contains(last) ? "" : ".")
    }

    /// Номера частей слов для модели.
    private func tokens(_ text: String) -> [Int] {
        var ids = [vocab["[CLS]"] ?? 0]
        for piece in text.split(separator: " ") {
            if piece == "[HOMO]" || piece == "[/HOMO]" { ids.append(vocab[String(piece)] ?? 0); continue }
            var parts: [[Character]] = [], fresh = true
            for c in piece {
                if ".,!?-".contains(c) { parts.append([c]); fresh = true }
                else if fresh { parts.append([c]); fresh = false }
                else { parts[parts.count - 1].append(c) }
            }
            for p in parts {
                var found: [Int] = [], start = 0
                while start < p.count {
                    var end = p.count, id: Int?
                    while end > start {
                        id = vocab[(start > 0 ? "##" : "") + String(p[start..<end])]
                        if id != nil { break }
                        end -= 1
                    }
                    guard let id else { found = [vocab["[UNK]"] ?? 0]; break }
                    found.append(id)
                    start = end
                }
                ids += found
            }
        }
        return ids + [vocab["[SEP]"] ?? 0]
    }

    /// Маленькая языковая модель (BERT, 3 слоя). Больше нуля: ударение второго варианта.
    private func context(_ text: String) -> Float? {
        guard let h = header else { return nil }
        let ids = tokens(text), n = ids.count, d = Self.size
        guard n <= h.positions, let from = ids.firstIndex(of: vocab["[HOMO]"] ?? -1), let to = ids.firstIndex(of: vocab["[/HOMO]"] ?? -1),
              to > from + 1, let positions = tensors["position_embeddings.weight"], let type = tensors["token_type_embeddings.weight"] else { return nil }
        var x: [Float] = []
        x.reserveCapacity(n * d)
        for (i, id) in ids.enumerated() {
            let w = row("words", id, d, h.wordScale, h.wordZero)
            for k in 0..<d { x.append(w[k] + type[k] + positions[i * d + k]) }
        }
        normalize(&x, n, "LayerNorm")
        for l in 0..<3 {
            var a = linear(attention(x, n, "l\(l).attention.self"), n, "l\(l).attention.output.dense")
            for i in a.indices { a[i] += x[i] }
            normalize(&a, n, "l\(l).attention.output.LayerNorm")
            var m = linear(a, n, "l\(l).intermediate.dense")
            for i in m.indices { m[i] = 0.5 * m[i] * (1 + erff(m[i] * 0.70710678)) }
            x = linear(m, n, "l\(l).output.dense")
            for i in x.indices { x[i] += a[i] }
            normalize(&x, n, "l\(l).output.LayerNorm")
        }
        var mean = [Float](repeating: 0, count: d)
        for i in (from + 1)..<to { for k in 0..<d { mean[k] += x[i * d + k] / Float(to - from - 1) } }
        let v = linear(Array(x[(from * d)..<((from + 1) * d)]) + mean, 1, "homo_clf.0").map { max(0, $0) }
        return linear(v, 1, "homo_clf.3").first
    }

    private func attention(_ x: [Float], _ n: Int, _ name: String) -> [Float] {
        let q = linear(x, n, name + ".query"), k = linear(x, n, name + ".key"), v = linear(x, n, name + ".value")
        let d = Self.size, w = d / Self.heads
        var out = [Float](repeating: 0, count: n * d), s = [Float](repeating: 0, count: n * n)
        for head in 0..<Self.heads {
            let o = head * w
            q.withUnsafeBufferPointer { q in k.withUnsafeBufferPointer { k in
                cblas_sgemm(CblasRowMajor, CblasNoTrans, CblasTrans, Int32(n), Int32(n), Int32(w), 1 / sqrtf(Float(w)),
                            q.baseAddress! + o, Int32(d), k.baseAddress! + o, Int32(d), 0, &s, Int32(n))
            } }
            for r in 0..<n {
                let line = r * n..<(r + 1) * n
                let top = s[line].max() ?? 0
                var sum: Float = 0
                for i in line { s[i] = expf(s[i] - top); sum += s[i] }
                for i in line { s[i] /= sum }
            }
            v.withUnsafeBufferPointer { v in out.withUnsafeMutableBufferPointer { out in
                cblas_sgemm(CblasRowMajor, CblasNoTrans, CblasNoTrans, Int32(n), Int32(w), Int32(n), 1,
                            s, Int32(n), v.baseAddress! + o, Int32(d), 0, out.baseAddress! + o, Int32(d))
            } }
        }
        return out
    }

    private func linear(_ x: [Float], _ n: Int, _ name: String) -> [Float] {
        guard let w = tensors[name + ".weight"], let b = tensors[name + ".bias"] else { return x }
        let size = b.count, input = w.count / size
        var out = [Float](repeating: 0, count: n * size)
        for i in 0..<n { for k in 0..<size { out[i * size + k] = b[k] } }
        cblas_sgemm(CblasRowMajor, CblasNoTrans, CblasTrans, Int32(n), Int32(size), Int32(input), 1,
                    x, Int32(input), w, Int32(input), 1, &out, Int32(size))
        return out
    }

    private func normalize(_ x: inout [Float], _ n: Int, _ name: String) {
        guard let w = tensors[name + ".weight"], let b = tensors[name + ".bias"] else { return }
        let d = Self.size
        for i in 0..<n {
            var mean: Float = 0, dev: Float = 0
            for k in 0..<d { mean += x[i * d + k] }
            mean /= Float(d)
            for k in 0..<d { let v = x[i * d + k] - mean; dev += v * v }
            dev = sqrtf(dev / Float(d) + 1e-12)
            for k in 0..<d { x[i * d + k] = (x[i * d + k] - mean) / dev * w[k] + b[k] }
        }
    }
}
