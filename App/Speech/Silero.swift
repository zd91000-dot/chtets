import Foundation

/// Профессиональные русские голоса Silero v5 (CC BY-NC-SA 4.0, https://github.com/snakers4/silero-models).
/// Модель сама строит интонацию вопроса, переспроса, выбора и восклицания, ей нужно только указать вид фразы.
/// Класс не потокобезопасен: NeuralTTS вызывает его из одной очереди.
final class Silero {
    struct Style: Equatable {
        /// Размах интонации: 1 как в записи диктора.
        var expression = 1.0
        /// Реплики героев чуть выше, слова автора ниже и быстрее.
        var dialogue = true
    }
    struct Encoded { var ids: [Int64] = [], types: [Int64] = [], pitch: [Float] = [], rate: [Float] = [] }

    static let sampleRate = 48_000.0
    private static let table: [Character: Int64] = {
        var t: [Character: Int64] = [:]
        for (i, c) in "_~|!+,-.:;?абвгдежзийклмнопрстуфхцчшщъыьэюяё–… ".enumerated() { t[c] = Int64(i) }
        return t
    }()
    private static let vowels = Set("аоуыэиеяёю")
    private static let question: Set<String> = Set("""
        кто кого кому кем ком что чего чему чем че чо где куда откуда когда почему зачем как почем отчего насколько сколько скольких скольким сколькими \
        какой какая какое какие какого каких какому каким какими каком какую чей чья чье чьи чьего чьей чьих чьему чьим чьими чьем чью \
        который которая которое которые которого которой которых каков какова каково каковы
        """.split(separator: " ").map(String.init))
    private static let fillers: Set<String> = Set("а ну и так вот слышь слушай скажите скажи пожалуйста вобще вообще типа короче".split(separator: " ").map(String.init))

    private var parts: [UnsafeMutableRawPointer] = []
    private var sine: [Float] = [], cosine: [Float] = []

    deinit { parts.forEach { tv_close($0) } }

    init?(folder: URL) {
        for name in ["duration", "pitch", "acoustic", "vocoder"] {
            guard let m = tv_open(folder.appendingPathComponent(name + ".onnx").path, 2) else { return nil }
            parts.append(m)
        }
        // Таблицы преобразования Фурье дешевле посчитать, чем хранить: это 46 МБ.
        let n = 2400, wave = (0..<n).map { 2 * Double.pi * Double($0) / Double(n) }
        let s = wave.map { Float(sin($0)) }, c = wave.map { Float(cos($0)) }
        sine = [Float](repeating: 0, count: n * n)
        cosine = sine
        sine.withUnsafeMutableBufferPointer { a in
            cosine.withUnsafeMutableBufferPointer { b in
                for i in 0..<n {
                    var k = 0
                    for j in 0..<n {
                        a[i * n + j] = s[k]
                        b[i * n + j] = c[k]
                        k += i
                        if k >= n { k -= n }
                    }
                }
            }
        }
    }

    // MARK: Вид фразы

    /// 0 повествование, 1 «кто, где…», 2 да или нет, 3 выбор, 4 «правда?», 5 восклицание.
    static func kind(_ sentence: String) -> Int64 {
        var s = sentence.replacingOccurrences(of: "+", with: "").replacingOccurrences(of: "ё", with: "е").trimmingCharacters(in: CharacterSet(charactersIn: " –-"))
        if s.range(of: #"\?(!|…|\.\.+)$"#, options: .regularExpression) != nil { while let c = s.last, c != "?" { s.removeLast() } }
        guard s.hasSuffix("?") else { return s.hasSuffix("!") ? 5 : 0 }
        if s.range(of: #"[,\s]+(правда|верно|да|не\s+так\s+ли|не\s+правда\s+ли|разве\s+не\s+так|ведь\s+так|ведь|а)\s*\?$"#, options: .regularExpression) != nil { return 4 }
        let words = s.split { !$0.isLetter }.prefix(8).map(String.init).filter { !fillers.contains($0) }.prefix(4)
        if words.contains(where: question.contains) { return 1 }
        return s.range(of: #"(?<!\p{L})или(?!\p{L})"#, options: .regularExpression) != nil ? 3 : 2
    }

    // MARK: Запись для модели

    /// Модель знает только русские буквы и знаки. Ударение для неё это плюс перед гласной, в том числе в коротких словах.
    static func spelled(_ text: String) -> String {
        var t = text.lowercased().replacingOccurrences(of: "—", with: "–").replacingOccurrences(of: "...", with: "…").replacingOccurrences(of: "\n", with: " ")
        t = t.replacingOccurrences(of: #"\s*\(\s*"#, with: ", ", options: .regularExpression)
            .replacingOccurrences(of: #"\s*\)(?=\s*[\p{L}])"#, with: ", ", options: .regularExpression)
        var out = "", word: [Character] = [], before: Character = " "
        func flush(_ next: Character) {
            guard !word.isEmpty else { return }
            // «á» приходит одним знаком из двух частей: гласная и ударение.
            let marked = word.contains { $0.unicodeScalars.contains("\u{301}") }
            let sounding = word.filter { vowels.contains($0) }.count
            let weak = before == "-" || next == "-" && ["из", "по", "во", "кое"].contains(String(word))
            for c in word {
                if c.unicodeScalars.contains("\u{301}") {
                    out += "+" + String(c.unicodeScalars.first!)
                } else {
                    if !marked, !weak, vowels.contains(c), sounding == 1 || c == "ё" { out += "+" }
                    out.append(c)
                }
            }
            before = word.last!
            word = []
        }
        for c in t {
            if c.isLetter { word.append(c); continue }
            flush(c)
            before = c
            guard table[c] != nil, c != "_", c != "~", c != "|", c != "+" else { if c.isWhitespace, out.last != " " { out.append(" ") }; continue }
            if c == " ", out.last == " " { continue }
            out.append(c)
        }
        flush(" ")
        out = out.filter { table[$0] != nil }.trimmingCharacters(in: CharacterSet(charactersIn: " ,"))
        // Без знака в конце голос обрывает фразу.
        if let last = out.last, last.isLetter { out += "." }
        return out
    }

    static func encode(_ text: String, rate: Double = 1, dialogue: Bool = true) -> Encoded? {
        let t = spelled(text)
        guard t.contains(where: { $0.isLetter }) else { return nil }
        var sentences: [String] = [""]
        for c in t {
            if c == " ", let last = sentences[sentences.count - 1].last, ".!?…".contains(last) {
                sentences[sentences.count - 1].append(c)
                sentences.append("")
            } else { sentences[sentences.count - 1].append(c) }
        }
        let talk = dialogue && (t.hasPrefix("–") || t.hasPrefix("- "))
        var out = Encoded(), hero = true, sign: Character = " ", started = false
        func add(_ id: Int64, _ type: Int64) {
            out.ids.append(id)
            out.types.append(type)
            out.pitch.append(talk ? (hero ? 1.03 : 0.95) : 1)
            out.rate.append(Float(rate * (talk && !hero ? 1.05 : 1)))
        }
        let kinds = sentences.filter { !$0.isEmpty }.map { ($0, kind($0.trimmingCharacters(in: .whitespaces))) }
        add(2, kinds.first?.1 ?? 0)
        for (s, k) in kinds {
            for c in s {
                // «– Привет, – сказал он»: тире после знака переключает героя и автора.
                if c == "–", started, ",.!?…".contains(sign) { hero.toggle() }
                if c != " " { sign = c; started = true }
                if let id = table[c] { add(id, k) }
            }
        }
        add(1, kinds.last?.1 ?? 0)
        return out
    }

    // MARK: Синтез

    private struct Slot { let name: String, kind: Int32, data: UnsafeRawPointer, dims: [Int64] }

    private func run(_ model: Int, _ slots: [Slot]) -> (data: [Float], dims: [Int64])? {
        let names = slots.map { strdup($0.name) }
        defer { names.forEach { free($0) } }
        let inputs = zip(slots, names).map { s, n in
            TVInput(name: UnsafePointer(n), kind: s.kind, data: s.data, dims: (s.dims[0], s.dims.count > 1 ? s.dims[1] : 1, s.dims.count > 2 ? s.dims[2] : 1), rank: Int32(s.dims.count))
        }
        var out: UnsafeMutablePointer<Float>?, size: Int64 = 0
        var dims = [Int64](repeating: 0, count: 4)
        guard tv_run(parts[model], inputs, Int32(inputs.count), &out, &size, &dims) == 0, let out else { return nil }
        defer { tv_free(out) }
        return (Array(UnsafeBufferPointer(start: out, count: Int(size))), dims)
    }

    func say(_ text: String, speaker: Int, rate: Double = 1, style: Style = Style()) -> [Float]? {
        guard let e = Self.encode(text, rate: rate, dialogue: style.dialogue) else { return nil }
        let n = Int64(e.ids.count)
        let who = [Int64(speaker)], focus = [Int64](repeating: 0, count: e.ids.count), mask = [UInt8](repeating: 0, count: e.ids.count)
        return e.ids.withUnsafeBytes { ids in e.types.withUnsafeBytes { types in who.withUnsafeBytes { who in focus.withUnsafeBytes { focus in mask.withUnsafeBytes { mask -> [Float]? in
            let base = [Slot(name: "speaker_ids", kind: 0, data: who.baseAddress!, dims: [1]), Slot(name: "type_ids", kind: 0, data: types.baseAddress!, dims: [1, n]),
                        Slot(name: "focus_mask", kind: 0, data: focus.baseAddress!, dims: [1, n])]
            let plan = base + [Slot(name: "text", kind: 0, data: ids.baseAddress!, dims: [1, n]), Slot(name: "mask", kind: 2, data: mask.baseAddress!, dims: [1, n])]
            guard var length = run(0, plan)?.data, var tone = run(1, plan)?.data, length.count == e.ids.count, tone.count == e.ids.count else { return nil }
            for i in length.indices { length[i] = exp(length[i]) - 1 }
            let middle = tone.reduce(0, +) / Float(tone.count), wide = Float(style.expression)
            for i in tone.indices { tone[i] = middle + (tone[i] - middle) * wide }
            let mel: (data: [Float], dims: [Int64])? = length.withUnsafeBytes { length in tone.withUnsafeBytes { tone in e.rate.withUnsafeBytes { rate in e.pitch.withUnsafeBytes { pitch in
                run(2, base + [Slot(name: "sequence", kind: 0, data: ids.baseAddress!, dims: [1, n]), Slot(name: "durs_rate", kind: 1, data: rate.baseAddress!, dims: [1, n]),
                               Slot(name: "gt_durs", kind: 1, data: length.baseAddress!, dims: [1, n]), Slot(name: "gt_pitch", kind: 1, data: tone.baseAddress!, dims: [1, 1, n]),
                               Slot(name: "pitch_coefs", kind: 1, data: pitch.baseAddress!, dims: [1, n])])
            } } } }
            guard let mel, mel.dims[2] > 0 else { return nil }
            return mel.data.withUnsafeBytes { m in sine.withUnsafeBytes { s in cosine.withUnsafeBytes { c -> [Float]? in
                guard var sound = run(3, [Slot(name: "mel", kind: 1, data: m.baseAddress!, dims: [1, mel.dims[1], mel.dims[2]]),
                                          Slot(name: "istft.sin_b", kind: 1, data: s.baseAddress!, dims: [2400, 2400]),
                                          Slot(name: "istft.cos_b", kind: 1, data: c.baseAddress!, dims: [2400, 2400])])?.data else { return nil }
                let peak = sound.reduce(Float(0)) { max($0, abs($1)) }
                guard peak.isFinite else { return nil }
                if peak > 0.97 { let k = 0.97 / peak; for i in sound.indices { sound[i] *= k } }
                return sound
            } } }
        } } } } }
    }
}
