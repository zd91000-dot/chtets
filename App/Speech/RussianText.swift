import Foundation

/// Переводит в слова то, что голос не умеет читать: числа, даты, века, единицы, сокращения и латиницу.
/// Падеж и род определяются по соседним словам, как это делает диктор.
enum RussianText {
    enum Case: Int { case nom, gen, dat, acc, ins, pre }
    enum Gender: Int { case m, f, n, pl }

    // MARK: Числа словами

    private static let small = ["", "один", "два", "три", "четыре", "пять", "шесть", "семь", "восемь", "девять", "десять", "одиннадцать", "двенадцать",
                                "тринадцать", "четырнадцать", "пятнадцать", "шестнадцать", "семнадцать", "восемнадцать", "девятнадцать"]
    private static let one: [[String]] = [["один", "одного", "одному", "один", "одним", "одном"], ["одна", "одной", "одной", "одну", "одной", "одной"],
                                          ["одно", "одного", "одному", "одно", "одним", "одном"], ["одни", "одних", "одним", "одни", "одними", "одних"]]
    private static let low: [Int: [String]] = [2: ["два", "двух", "двум", "два", "двумя", "двух"], 3: ["три", "трёх", "трём", "три", "тремя", "трёх"],
                                               4: ["четыре", "четырёх", "четырём", "четыре", "четырьмя", "четырёх"]]
    private static let scales: [(one: [String], many: [String], few: String)] = [
        (["тысяча", "тысячи", "тысяче", "тысячу", "тысячей", "тысяче"], ["тысяч", "тысяч", "тысячам", "тысяч", "тысячами", "тысячах"], "тысячи"),
        (["миллион", "миллиона", "миллиону", "миллион", "миллионом", "миллионе"], ["миллионов", "миллионов", "миллионам", "миллионов", "миллионами", "миллионах"], "миллиона"),
        (["миллиард", "миллиарда", "миллиарду", "миллиард", "миллиардом", "миллиарде"], ["миллиардов", "миллиардов", "миллиардам", "миллиардов", "миллиардами", "миллиардах"], "миллиарда"),
        (["триллион", "триллиона", "триллиону", "триллион", "триллионом", "триллионе"], ["триллионов", "триллионов", "триллионам", "триллионов", "триллионами", "триллионах"], "триллиона")
    ]

    /// «пять» → «пяти», «пятью».
    private static func soft(_ w: String, _ c: Case) -> String {
        if c == .nom || c == .acc { return w }
        let stem = String(w.dropLast())
        if w == "восемь" { return c == .ins ? "восемью" : "восьми" }
        return c == .ins ? w + "ю" : stem + "и"
    }

    private static func tens(_ d: Int, _ c: Case) -> String {
        let plain = c == .nom || c == .acc
        switch d {
        case 2: return soft("двадцать", c)
        case 3: return soft("тридцать", c)
        case 4: return plain ? "сорок" : "сорока"
        case 9: return plain ? "девяносто" : "девяноста"
        default:
            if plain { return small[d] + "десят" }
            return c == .ins ? soft(small[d], .ins) + "десятью" : soft(small[d], .gen) + "десяти"
        }
    }

    private static func hundreds(_ d: Int, _ c: Case) -> String {
        let plain = c == .nom || c == .acc
        if d == 1 { return plain ? "сто" : "ста" }
        if plain { return d == 2 ? "двести" : small[d] + (d < 5 ? "ста" : "сот") }
        let digit = low[d]?[c == .pre ? Case.gen.rawValue : c.rawValue] ?? soft(small[d], c)
        switch c {
        case .dat: return digit + "стам"
        case .ins: return digit + "стами"
        case .pre: return digit + "стах"
        default: return digit + "сот"
        }
    }

    private static func triple(_ n: Int, _ c: Case, _ g: Gender) -> [String] {
        var out: [String] = []
        if n >= 100 { out.append(hundreds(n / 100, c)) }
        var r = n % 100
        if r >= 20 { out.append(tens(r / 10, c)); r %= 10 }
        if r == 1 { out.append(one[g.rawValue][c.rawValue]) }
        else if let l = low[r] { out.append(r == 2 && g == .f && (c == .nom || c == .acc) ? "две" : l[c.rawValue]) }
        else if r > 4 { out.append(soft(small[r], c)) }
        return out
    }

    static func cardinal(_ n: Int, _ c: Case = .nom, _ g: Gender = .m) -> String {
        if n == 0 { return ["ноль", "нуля", "нулю", "ноль", "нулём", "нуле"][c.rawValue] }
        var out: [String] = [], left = n, groups: [Int] = []
        while left > 0 { groups.append(left % 1000); left /= 1000 }
        guard groups.count <= scales.count + 1 else { return digits(String(n)) }
        for i in groups.indices.reversed() where groups[i] > 0 {
            if i == 0 { out += triple(groups[0], c, g); continue }
            let k = groups[i], s = scales[i - 1]
            // «Тысяча девятьсот», а не «одна тысяча девятьсот».
            if k > 1 || i > 1 && out.isEmpty == false { out += triple(k, c, i == 1 ? .f : .m) }
            out.append(form(k, one: s.one[c.rawValue], few: c == .nom || c == .acc ? s.few : s.many[c.rawValue], many: s.many[c.rawValue]))
        }
        return out.joined(separator: " ")
    }

    static func form(_ n: Int, one: String, few: String, many: String) -> String {
        let t = n % 100, d = n % 10
        if (11...14).contains(t) { return many }
        return d == 1 ? one : (2...4).contains(d) ? few : many
    }

    static func digits(_ s: String) -> String { s.compactMap { $0.wholeNumberValue }.map { $0 == 0 ? "ноль" : small[$0] }.joined(separator: " ") }

    private static let stems: [Int: String] = [1: "перв", 2: "втор", 4: "четвёрт", 5: "пят", 6: "шест", 7: "седьм", 8: "восьм", 9: "девят", 10: "десят", 40: "сороков", 90: "девяност",
                                               100: "сот", 1000: "тысячн", 1_000_000: "миллионн"]
    private static let endings: [[String]] = [["ый", "ого", "ому", "ый", "ым", "ом"], ["ая", "ой", "ой", "ую", "ой", "ой"],
                                              ["ое", "ого", "ому", "ое", "ым", "ом"], ["ые", "ых", "ым", "ые", "ыми", "ых"]]
    private static let third: [[String]] = [["третий", "третьего", "третьему", "третий", "третьим", "третьем"], ["третья", "третьей", "третьей", "третью", "третьей", "третьей"],
                                            ["третье", "третьего", "третьему", "третье", "третьим", "третьем"], ["третьи", "третьих", "третьим", "третьи", "третьими", "третьих"]]

    static func ordinal(_ n: Int, _ c: Case = .nom, _ g: Gender = .m) -> String {
        guard n > 0 else { return "нулев" + (c == .nom && g == .m ? "ой" : endings[g.rawValue][c.rawValue]) }
        let last: Int
        if n % 100 > 0, n % 100 < 20 { last = n % 100 } else if n % 10 > 0 { last = n % 10 } else if n % 100 > 0 { last = n % 100 }
        else if n % 1000 > 0 { last = n % 1000 } else { last = n }
        let head = n - last > 0 ? cardinal(n - last) + " " : ""
        if last == 3 { return head + third[g.rawValue][c.rawValue] }
        var stem = stems[last] ?? ""
        if stem.isEmpty {
            if last < 20 { stem = String(small[last].dropLast()) }
            else if last == 20 || last == 30 { stem = String(tens(last / 10, .nom).dropLast()) }
            else if last < 100 { stem = soft(small[last / 10], .gen) + "десят" }
            else if last < 1000 { stem = (low[last / 100]?[1] ?? soft(small[last / 100], .gen)) + "сот" }
            else {
                // «Двухтысячный», «пятитысячный»; для редких чисел читаем обычным числом.
                guard last % 1000 == 0, last / 1000 < 20 else { return cardinal(n, c) }
                stem = (low[last / 1000]?[1] ?? soft(small[last / 1000], .gen)) + "тысячн"
            }
        }
        let hard = [2, 6, 7, 8, 40].contains(last) && g == .m && (c == .nom || c == .acc)
        return head + stem + (hard ? "ой" : endings[g.rawValue][c.rawValue])
    }

    static func roman(_ s: String) -> Int? {
        let v: [Character: Int] = ["I": 1, "V": 5, "X": 10, "L": 50, "C": 100, "D": 500, "M": 1000]
        guard s.range(of: "^M{0,3}(CM|CD|D?C{0,3})(XC|XL|L?X{0,3})(IX|IV|V?I{0,3})$", options: .regularExpression) != nil, !s.isEmpty else { return nil }
        let n = s.compactMap { v[$0] }
        return n.indices.reduce(0) { $0 + (($1 + 1 < n.count && n[$1] < n[$1 + 1]) ? -n[$1] : n[$1]) }
    }

    // MARK: Замены

    private struct Match {
        let groups: [String], before: String, after: String
        subscript(_ i: Int) -> String { groups[i] }
        /// Последнее слово перед местом замены.
        var previous: String { String(before.split { !$0.isLetter && !$0.isNumber }.last ?? "").lowercased() }
        /// Следующее слово, если между ними только пробел.
        var next: String { after.hasPrefix(" ") || after.hasPrefix("\u{a0}") ? String(after.dropFirst().prefix { $0.isLetter || $0 == "\u{301}" }).lowercased() : "" }
    }

    private static var cache: [String: NSRegularExpression] = [:]
    private static let lock = NSLock()

    private static func sub(_ text: inout String, _ pattern: String, _ make: (Match) -> String?) {
        lock.lock()
        let known = cache[pattern]
        let rx = known ?? (try? NSRegularExpression(pattern: pattern))
        if known == nil { cache[pattern] = rx }
        lock.unlock()
        guard let rx else { return }
        let ns = text as NSString, found = rx.matches(in: text, range: NSRange(location: 0, length: ns.length))
        guard !found.isEmpty else { return }
        var out = "", at = 0
        for m in found {
            let g = (0..<m.numberOfRanges).map { m.range(at: $0).location == NSNotFound ? "" : ns.substring(with: m.range(at: $0)) }
            let start = max(0, m.range.location - 60), end = m.range.location + m.range.length
            let info = Match(groups: g, before: ns.substring(with: NSRange(location: start, length: m.range.location - start)),
                             after: ns.substring(with: NSRange(location: end, length: min(40, ns.length - end))))
            out += ns.substring(with: NSRange(location: at, length: m.range.location - at)) + (make(info) ?? g[0])
            at = end
        }
        text = out + ns.substring(from: at)
    }

    private static let genPreps: Set<String> = ["без", "до", "от", "из", "для", "около", "более", "менее", "свыше", "больше", "меньше", "после", "против", "у", "среди", "кроме", "порядка", "с", "со", "старше", "младше", "выше", "ниже"]
    private static let softFemale: Set<String> = ["ночь", "дочь", "часть", "дверь", "мысль", "вещь", "кровать", "площадь", "тетрадь", "жизнь", "роль", "цель", "связь", "степень", "область", "лошадь", "кость", "осень", "смерть", "очередь", "речь"]
    private static let months = "января|февраля|марта|апреля|мая|июня|июля|августа|сентября|октября|ноября|декабря"

    /// Падеж числа по предлогу и окончанию следующего слова.
    private static func guess(_ m: Match) -> Case {
        let n = m.next, p = m.previous
        if n.hasSuffix("ами") || n.hasSuffix("ями") || n.hasSuffix("ьми") { return .ins }
        if ["в", "во", "на", "о", "об", "при"].contains(p), n.hasSuffix("ах") || n.hasSuffix("ях") { return .pre }
        if ["к", "ко", "по", "благодаря"].contains(p), n.hasSuffix("ам") || n.hasSuffix("ям") { return .dat }
        if ["к", "ко"].contains(p) { return .dat }
        return genPreps.contains(p) ? .gen : .nom
    }

    private static func gender(_ n: Int, _ noun: String, _ c: Case) -> (Gender, Case) {
        let last = n % 100 == 11 || n % 100 == 12 ? 0 : n % 10
        if last == 1 {
            if noun.hasSuffix("у") || noun.hasSuffix("ю"), c == .nom { return (.f, .acc) }
            if noun.hasSuffix("а") || noun.hasSuffix("я") || softFemale.contains(noun) { return (c == .gen ? .m : .f, c) }
            if noun.hasSuffix("ы") || noun.hasSuffix("и") || noun.hasSuffix("ой") || noun.hasSuffix("ей") { return (.f, c) }
            if noun.hasSuffix("о") || noun.hasSuffix("е"), c == .nom { return (.n, c) }
        }
        if last == 2, noun.hasSuffix("ы") || noun.hasSuffix("и") || noun.hasSuffix("ые") || noun.hasSuffix("ие") { return (.f, c) }
        return (.m, c)
    }

    private static func number(_ s: String) -> Int? { s.count <= 13 ? Int(s) : nil }

    private static func plain(_ s: String, _ m: Match) -> String {
        guard let n = number(s), s.count < 2 || !s.hasPrefix("0") else { return digits(s) }
        let (g, c) = gender(n, m.next, guess(m))
        return cardinal(n, c, g)
    }

    /// Единицы: «5 км» → «пять километров».
    private static let units: [String: (String, String, String, Gender)] = [
        "км": ("километр", "километра", "километров", .m), "м": ("метр", "метра", "метров", .m), "см": ("сантиметр", "сантиметра", "сантиметров", .m),
        "мм": ("миллиметр", "миллиметра", "миллиметров", .m), "кг": ("килограмм", "килограмма", "килограммов", .m), "г": ("грамм", "грамма", "граммов", .m),
        "мг": ("миллиграмм", "миллиграмма", "миллиграммов", .m), "т": ("тонна", "тонны", "тонн", .f), "л": ("литр", "литра", "литров", .m), "мл": ("миллилитр", "миллилитра", "миллилитров", .m),
        "ч": ("час", "часа", "часов", .m), "мин": ("минута", "минуты", "минут", .f), "сек": ("секунда", "секунды", "секунд", .f), "руб": ("рубль", "рубля", "рублей", .m),
        "коп": ("копейка", "копейки", "копеек", .f), "га": ("гектар", "гектара", "гектаров", .m), "км/ч": ("километр в час", "километра в час", "километров в час", .m),
        "₽": ("рубль", "рубля", "рублей", .m), "$": ("доллар", "доллара", "долларов", .m), "€": ("евро", "евро", "евро", .m), "£": ("фунт", "фунта", "фунтов", .m),
        "%": ("процент", "процента", "процентов", .m), "°": ("градус", "градуса", "градусов", .m), "°C": ("градус", "градуса", "градусов", .m), "°С": ("градус", "градуса", "градусов", .m),
        "тыс": ("тысяча", "тысячи", "тысяч", .f), "млн": ("миллион", "миллиона", "миллионов", .m), "млрд": ("миллиард", "миллиарда", "миллиардов", .m)
    ]

    private static func measured(_ value: String, _ unit: String, _ m: Match) -> String? {
        guard let u = units[unit] else { return nil }
        if let f = fraction(value) { return f + " " + u.1 }
        guard let n = number(value) else { return nil }
        let c: Case = genPreps.contains(m.previous) ? .gen : ["к", "ко"].contains(m.previous) ? .dat : .nom
        if c == .gen { return cardinal(n, .gen, u.3) + " " + form(n, one: u.1, few: u.2, many: u.2) }
        return cardinal(n, .nom, u.3) + " " + form(n, one: u.0, few: u.1, many: u.2)
    }

    private static func fraction(_ s: String) -> String? {
        let p = s.replacingOccurrences(of: ".", with: ",").split(separator: ",", omittingEmptySubsequences: false).map(String.init)
        guard p.count == 2, let a = number(p[0]), let b = number(p[1]), !p[1].isEmpty else { return nil }
        guard p[1].count <= 3 else { return cardinal(a) + " запятая " + digits(p[1]) }
        let names = [("десятая", "десятых"), ("сотая", "сотых"), ("тысячная", "тысячных")][p[1].count - 1]
        return cardinal(a, .nom, .f) + " " + form(a, one: "целая", few: "целых", many: "целых") + " " + cardinal(b, .nom, .f) + " " + form(b, one: names.0, few: names.1, many: names.1)
    }

    private static func yearCase(_ word: String) -> (Case, Gender) {
        switch word {
        case "года": return (.gen, .m)
        case "году": return (.pre, .m)
        case "годом": return (.ins, .m)
        case "годе": return (.pre, .m)
        case "годы": return (.nom, .pl)
        case "годов": return (.gen, .pl)
        case "годах": return (.pre, .pl)
        case "годам": return (.dat, .pl)
        case "годами": return (.ins, .pl)
        default: return (.nom, .m)
        }
    }

    /// Падеж и род по наращению: «5-го», «20-х», «3-я».
    private static func suffixed(_ n: Int, _ s: String, _ m: Match) -> String? {
        switch s {
        case "й", "ый", "ой", "ий":
            // «в 5-й школе», но «5-й дом».
            let n2 = m.next
            return ordinal(n, .nom, .m) == "" ? nil : (n2.hasSuffix("е") || n2.hasSuffix("и") || n2.hasSuffix("ы") || n2.hasSuffix("ой")) ? ordinal(n, .gen, .f) : ordinal(n)
        case "я", "ая", "ья": return ordinal(n, .nom, .f)
        case "е", "ое", "ье": return ["годы", "роды", "классы"].contains(m.next) ? ordinal(n, .nom, .pl) : ordinal(n, .nom, .n)
        case "го", "ого", "его": return ordinal(n, .gen)
        case "му", "ому", "ему": return ordinal(n, .dat)
        case "ю", "ую", "ью": return ordinal(n, .acc, .f)
        case "х", "ых", "их": return ordinal(n, .gen, .pl)
        case "м", "ом", "ем": return ordinal(n, ["в", "во", "на", "о", "об", "при"].contains(m.previous) ? .pre : .ins)
        case "ми", "ыми": return ordinal(n, .ins, .pl)
        case "ти", "и": return cardinal(n, .gen)
        case "мя", "ю-": return cardinal(n, .ins)
        default: return nil
        }
    }

    private static let queens: Set<String> = ["екатерина", "елизавета", "анна", "мария", "виктория", "маргарита", "изабелла", "елена", "христина", "вильгельмина"]
    private static let rulers = "екатерин|елизавет|мари|виктори|маргарит|изабелл|христин|вильгельмин|петр|пётр|павел|павл|никола|александр|людовик|генрих|карл|фридрих|вильгельм|георг|эдуард|ричард|яков|франциск|филипп|наполеон|иоанн|иван|васили|бенедикт|пий|пия|рамзес|рамсес|григори|фёдор|федор|лев|льв|оттон|отто|густав|сигизмунд|якоб|хуан|альфонс|климент|урбан|иннокенти|людвиг|максимилиан|леопольд|абдул|мехмед|тутмос|птолеме|клеопатр"

    /// Порядковое после имени: «Пётр I» → «Пётр Первый», «Екатерине II» → «Екатерине Второй».
    private static func ruler(_ name: String, _ n: Int) -> String {
        let w = name.lowercased()
        let female = queens.contains { w.hasPrefix($0.dropLast()) } || w.hasPrefix("клеопатр")
        if female {
            if w.hasSuffix("у") || w.hasSuffix("ю") { return ordinal(n, .acc, .f) }
            return ordinal(n, w.hasSuffix("а") || w.hasSuffix("ия") ? .nom : .gen, .f)
        }
        if w.hasSuffix("ом") || w.hasSuffix("ем") || w.hasSuffix("ём") { return ordinal(n, .ins) }
        if w.hasSuffix("а") || w.hasSuffix("я") { return ordinal(n, .gen) }
        if w.hasSuffix("у") || w.hasSuffix("ю") { return ordinal(n, .dat) }
        if w.hasSuffix("е") { return ordinal(n, .pre) }
        return ordinal(n)
    }

    private static let letters: [Character: String] = [
        "А": "а", "Б": "бэ", "В": "вэ", "Г": "гэ", "Д": "дэ", "Е": "е", "Ё": "ё", "Ж": "жэ", "З": "зэ", "И": "и", "Й": "и", "К": "ка", "Л": "эл", "М": "эм", "Н": "эн", "О": "о", "П": "пэ",
        "Р": "эр", "С": "эс", "Т": "тэ", "У": "у", "Ф": "эф", "Х": "ха", "Ц": "цэ", "Ч": "че", "Ш": "ша", "Щ": "ща", "Ъ": "", "Ы": "ы", "Ь": "", "Э": "э", "Ю": "ю", "Я": "я"]
    private static let notShort: Set<String> = ["НЕ", "НИ", "НА", "НО", "ДА", "ОН", "ТЫ", "МЫ", "ВЫ", "ИЛИ", "ЭТО", "ЧТО", "КТО", "КАК", "ВСЕ", "ВСЁ", "ЕГО", "ЕЁ", "ОНА", "ОНИ", "ОНО", "МНЕ", "НЕТ", "ЕЩЕ", "ЕЩЁ", "ТАК", "ГДЕ", "БЕЗ", "ПО", "ДО", "ОТ", "ЗА",
                                                "ИЗ", "ВО", "СО", "КО", "ЖЕ", "БЫ", "ЛИ", "ИМ", "ИХ", "ЕЙ", "ЕМУ", "УЖЕ", "ООН", "ОБА", "ОБЕ", "ПРО", "ПРИ", "ДЛЯ", "ТРИ", "ДВА", "ДВЕ", "СТО", "ОБ", "ТО", "ТА", "ТЕ", "ЭТА", "ЭТИ", "ТОТ", "АГА", "ОГО", "ЭЙ", "АХ", "ОХ", "АД", "УМ", "ЯД", "БОГ"]

    private static func abbreviation(_ w: String) -> String? {
        if w == "США" { return "сэ шэ а" }
        if w == "ФРГ" { return "фэ эр гэ" }
        let isVowel = w.map { "АЕЁИОУЫЭЮЯ".contains($0) }
        if isVowel.contains(true) {
            guard w.count <= 3, !notShort.contains(w) else { return nil }
            // «МИД», «ВУЗ», «ГАИ» читаются словом, «МГУ», «ЕГЭ», «АТС» по буквам.
            if w.count == 3, !isVowel[0], isVowel[1] { return nil }
        }
        return w.compactMap { letters[$0] }.filter { !$0.isEmpty }.joined(separator: " ")
    }

    private static let short: [(String, String)] = [
        (#"(?<!\p{L})т\.\s?н\."#, "так называемый"), (#"(?<!\p{L})до н\.\s?э\."#, "до нашей эры"), (#"(?<!\p{L})н\.\s?э\."#, "нашей эры"), (#"(?<!\p{L})ул\.\s?(?=\p{Lu})"#, "улица "),
        (#"(?<!\p{L})им\.\s?(?=\p{Lu})"#, "имени "), (#"(?<!\p{L})проф\.\s?"#, "профессор "), (#"(?<!\p{L})акад\.\s?(?=\p{Lu})"#, "академик "), (#"(?<!\p{L})г-н(?!\p{L})"#, "господин"), (#"(?<!\p{L})г-на(?!\p{L})"#, "господина"),
        (#"(?<!\p{L})г-ну(?!\p{L})"#, "господину"), (#"(?<!\p{L})г-жа(?!\p{L})"#, "госпожа"), (#"(?<!\p{L})г-жи(?!\p{L})"#, "госпожи"), (#"(?<!\p{L})г-же(?!\p{L})"#, "госпоже"), (#"(?<!\p{L})напр\."#, "например"), (#"(?<!\p{L})стр\.\s?(?=\d)"#, "страница "),
        (#"(?<!\p{L})гл\.\s?(?=[\dIVX])"#, "глава "), (#"(?<!\p{L})рис\.\s?(?=\d)"#, "рисунок "), (#"(?<![\p{L}\d]\s?)(?<!\p{L})г\.\s?(?=\p{Lu}\p{Ll})"#, "город "), (#"(?<!\p{L})св\.\s?(?=\p{Lu})"#, "святой ")
    ]

    static func expand(_ source: String, latin: Bool = false) -> String {
        var t = source.replacingOccurrences(of: "\u{a0}", with: " ").replacingOccurrences(of: "\u{202f}", with: " ")
        if t.range(of: #"[0-9A-Za-z.%$€£₽°\-]|[А-ЯЁ]{2}"#, options: .regularExpression) == nil { return t }
        // Века и века сокращённо.
        sub(&t, #"(?<![\p{L}\d])([IVXLC]+)\s*(?:[-–—]\s*([IVXLC]+)\s*)?(век\p{L}*|вв?\.|столети\p{L}*)"#) { m in
            guard let a = roman(m[1]) else { return nil }
            var word = m[3].lowercased()
            let inside = ["в", "во", "о"].contains(m.previous), pair = !m[2].isEmpty
            if word == "в." { word = inside ? "веке" : ["к", "ко"].contains(m.previous) ? "веку" : "века" }
            if word == "вв." { word = inside ? "веках" : "веков" }
            let neuter = word.hasPrefix("столет")
            let c: Case
            if word.hasSuffix("ом") || word.hasSuffix("ем") { c = .ins } else if word.hasSuffix("ах") || word.hasSuffix("ях") || word == "веке" || word == "столетии" { c = .pre }
            else if word == "века" || word == "столетия" || word.hasSuffix("ов") || word.hasSuffix("ий") { c = .gen } else if word == "веку" || word == "столетию" || word.hasSuffix("ам") { c = .dat } else { c = .nom }
            let g: Gender = neuter ? .n : .m
            let first = ordinal(a, c, g)
            guard pair, let b = roman(m[2]) else { return first + " " + word }
            return first + " и " + ordinal(b, c, g) + " " + word
        }
        // Правители и главы.
        sub(&t, #"(?<!\p{L})(\p{Lu}\p{Ll}+)\s+([IVX]+)(?![\p{L}\d])"#) { m in
            guard m[1].range(of: "^(\(rulers))", options: [.regularExpression, .caseInsensitive]) != nil, let n = roman(m[2]) else { return nil }
            return m[1] + " " + ruler(m[1], n)
        }
        sub(&t, #"(?<!\p{L})([Гг]лав|[Чч]аст|[Кк]ниг|[Тт]ом|[Рр]аздел|[Аа]кт|[Сс]цен|[Дд]ейств|[Пп]есн)(\p{L}{0,3})\s+([IVXLC]+|\d{1,3})(?![\p{L}\d]|[.,]\d|-\p{L})"#) { m in
            guard let n = Int(m[3]) ?? roman(m[3]), n > 0 else { return nil }
            let w = m[1].lowercased(), end = m[2].lowercased()
            let g: Gender = ["глав", "част", "книг", "сцен", "песн"].contains(w) ? .f : w == "действ" ? .n : .m
            let c: Case
            if g == .f { c = ["а", "ь", "я"].contains(end) ? .nom : end == "у" ? .acc : .gen }
            else { c = ["", "ие"].contains(end) ? .nom : ["а", "ия"].contains(end) ? .gen : ["е", "ии"].contains(end) ? .pre : ["у", "ию"].contains(end) ? .dat : .ins }
            return m[1] + m[2] + " " + ordinal(n, c, g)
        }
        sub(&t, #"(?<![\p{L}\d])([IVXLC]{2,})(?![\p{L}\d])"#) { m in roman(m[1]).map { ordinal($0) } }
        // Разряды через пробел: 450 000.
        sub(&t, #"(?<![\d.,])\d{1,3}(?: \d{3})+(?!\d)"#) { $0[0].replacingOccurrences(of: " ", with: "") }
        // Годы и десятилетия.
        sub(&t, #"(?<!\d)(\d{4})\s*[-–—]\s*(\d{4})\s*(годах|годов|годы|гг\.)"#) { m in
            guard let a = Int(m[1]), let b = Int(m[2]) else { return nil }
            let inside = ["в", "во"].contains(m.previous), word = m[3] == "гг." ? (inside ? "годах" : "годы") : m[3]
            let (c, _) = yearCase(word)
            return ordinal(a, c) + " – " + ordinal(b, c) + " " + word
        }
        sub(&t, #"(?<!\d)(\d{1,2}0)(?:-(?:е|х|м|ми|ые|ых|ым))?\s+(годы|годов|годах|годам|годами)(?!\p{L})"#) { m in Int(m[1]).map { let (c, g) = yearCase(m[2]); return ordinal($0, c, g) + " " + m[2] } }
        sub(&t, #"(?<!\d)(\d{3,4})(?:-(?:го|м|й|му))?\s*(года|году|годом|годе|год|г\.)(?!\p{L})"#) { m in
            guard let n = Int(m[1]) else { return nil }
            let toward = ["к", "ко"].contains(m.previous)
            let word = m[2] == "г." ? (["в", "во"].contains(m.previous) || toward ? "году" : "года") : m[2]
            return ordinal(n, toward ? .dat : yearCase(word).0) + " " + word
        }
        // Даты: 24 июня.
        sub(&t, #"(?<!\d)(\d{1,2})(?:-го)?\s*[-–—]\s*(\d{1,2})(?:-го)?\s+(\#(months))(?!\p{L})"#) { m in Int(m[1]).flatMap { a in Int(m[2]).map { ordinal(a, .gen) + " – " + ordinal($0, .gen) + " " + m[3] } } }
        sub(&t, #"(?<!\d)(\d{1,2})(?:-го|-е|-му)?\s+(\#(months))(?!\p{L})"#) { m in Int(m[1]).map { ordinal($0, ["к", "ко"].contains(m.previous) ? .dat : .gen) + " " + m[2] } }
        sub(&t, #"(?<!\d)(\d{1,2})\.(\d{1,2})\.(\d{4})(?!\d)"#) { m in
            guard let d = Int(m[1]), let k = Int(m[2]), let y = Int(m[3]), (1...31).contains(d), (1...12).contains(k) else { return nil }
            return ordinal(d, .gen) + " " + months.split(separator: "|")[k - 1] + " " + ordinal(y, .gen) + " года"
        }
        // Время.
        sub(&t, #"(?<![\d:])([01]?\d|2[0-3]):([0-5]\d)(?![\d:])"#) { m in
            guard let h = Int(m[1]), let k = Int(m[2]) else { return nil }
            return cardinal(h) + " " + (k == 0 ? "ноль ноль" : k < 10 ? "ноль " + cardinal(k) : cardinal(k))
        }
        for (p, v) in short { sub(&t, p) { _ in v } }
        // Инициалы: «А. С. Пушкин» без остановок на точках.
        sub(&t, #"(?<!\p{L})([А-ЯЁ])\.\s?(?=\p{Lu})"#) { m in letters[Character(m[1])].map { $0 + " " } }
        // Порядковые с наращением и деньги.
        sub(&t, #"(?<!\d)(\d{1,4})-(ый|ой|ий|ая|ья|ое|ье|ого|его|ому|ему|ую|ью|ых|их|ом|ем|ми|ыми|й|я|е|го|му|ю|х|м|ти|и|мя)(?!\p{L})"#) { m in Int(m[1]).flatMap { suffixed($0, m[2], m) } }
        sub(&t, #"([$€£])\s?(\d+(?:[.,]\d+)?)"#) { m in measured(m[2], m[1], m) }
        sub(&t, #"(?<![\d.,])(\d+(?:[.,]\d+)?)\s?(км/ч|км|мм|см|кг|мг|мл|мин|сек|руб|коп|тыс|млн|млрд|га|°[CС]|[%°$€£₽]|[мгтлч](?=[\s.,;:!?)]|$))(\.)?(?!\p{L})"#) { m in
            guard let s = measured(m[1], m[2], m) else { return nil }
            // Точка после сокращения бывает и концом фразы.
            let end = m[3].isEmpty ? "" : (m.after.trimmingCharacters(in: .whitespaces).first.map { $0.isUppercase } ?? true) ? "." : ""
            return s + end
        }
        // Промежутки, дроби и остальные числа.
        sub(&t, #"(?<![\d.,])(\d{1,4})\s?[-–—]\s?(\d{1,4})(?![\d]|[.,]\d)"#) { m in
            guard let a = Int(m[1]), let b = Int(m[2]), a < b else { return nil }
            return plain(m[1], m) + " – " + plain(m[2], m)
        }
        sub(&t, #"(?<![\d.,])\d+[.,]\d+(?![\d]|[.,]\d)"#) { m in fraction(m[0]) }
        sub(&t, #"\d+"#) { m in
            let left = m.before.last.map { $0.isLetter } ?? false, right = m.after.first?.isLetter ?? false
            return (left ? " " : "") + plain(m[0], m) + (right ? " " : "")
        }
        // Сокращения заглавными, но не крик и не заголовок.
        if t.contains(where: { $0.isLowercase }) {
            sub(&t, #"(?<![\p{L}-])[А-ЯЁ]{2,5}(?!\p{L})"#) { m in abbreviation(m[0]) }
        }
        if latin { sub(&t, #"[A-Za-zÀ-ž]+(?:['’][A-Za-z]+)?"#) { Latin.say($0[0]) } }
        for (a, b) in [("&", " и "), ("+", " плюс "), ("=", " равно "), ("§", " параграф "), ("%", " процентов ")] where t.contains(a) { t = t.replacingOccurrences(of: a, with: b) }
        return t.replacingOccurrences(of: " {2,}", with: " ", options: .regularExpression)
    }
}

/// Иностранные слова русскими буквами, чтобы голос не пропускал их.
enum Latin {
    private static let known: [String: String] = [
        "google": "гугл", "youtube": "ютуб", "iphone": "айфон", "ipad": "айпад", "windows": "виндоус", "apple": "эппл", "microsoft": "майкрософт", "facebook": "фейсбук", "twitter": "твиттер", "whatsapp": "вотсап",
        "telegram": "телеграм", "internet": "интернет", "ok": "окей", "okay": "окей", "the": "зэ", "and": "энд", "of": "оф", "new": "нью", "york": "йорк", "times": "таймс", "john": "джон", "james": "джеймс", "george": "джордж",
        "michael": "майкл", "love": "лав", "you": "ю", "life": "лайф", "time": "тайм", "house": "хаус", "home": "хоум", "one": "уан", "two": "ту", "bmw": "бэ эм вэ", "mercedes": "мерседес", "toyota": "тойота", "coca": "кока",
        "cola": "кола", "wifi": "вай фай", "wi": "вай", "fi": "фай", "online": "онлайн", "email": "имейл", "mail": "мейл", "web": "веб", "site": "сайт", "www": "вэ вэ вэ", "com": "ком", "ru": "ру", "mr": "мистер", "mrs": "миссис",
        "monsieur": "месьё", "madame": "мадам", "merci": "мерси", "bonjour": "бонжур", "oui": "уи", "non": "нон", "et": "э", "de": "дэ", "la": "ля", "le": "лё", "a": "а", "i": "ай", "my": "май", "is": "из", "it": "ит", "in": "ин", "to": "ту",
        "for": "фо", "on": "он", "no": "ноу", "yes": "йес", "hello": "хеллоу", "good": "гуд", "world": "уорлд", "music": "мьюзик", "rock": "рок", "jazz": "джаз", "blues": "блюз", "windowsxp": "виндоус икс пи", "netflix": "нетфликс", "jeep": "джип"]
    private static let names: [Character: String] = ["a": "эй", "b": "би", "c": "си", "d": "ди", "e": "и", "f": "эф", "g": "джи", "h": "эйч", "i": "ай", "j": "джей", "k": "кей", "l": "эл", "m": "эм", "n": "эн", "o": "оу", "p": "пи", "q": "кью", "r": "ар",
                                                     "s": "эс", "t": "ти", "u": "ю", "v": "ви", "w": "дабл ю", "x": "икс", "y": "уай", "z": "зет"]
    private static let pairs: [(String, String)] = [
        ("tion", "шн"), ("sch", "ш"), ("tch", "ч"), ("igh", "ай"), ("ough", "о"), ("sh", "ш"), ("ch", "ч"), ("th", "т"), ("ph", "ф"), ("ck", "к"), ("kh", "х"), ("zh", "ж"), ("gh", "г"), ("wh", "у"), ("qu", "кв"), ("oo", "у"), ("ee", "и"), ("ea", "и"),
        ("ou", "ау"), ("ow", "оу"), ("ai", "ей"), ("ay", "ей"), ("ey", "ей"), ("ei", "ей"), ("oa", "оу"), ("au", "о"), ("ew", "ью"), ("ya", "я"), ("yu", "ю"), ("yo", "йо"), ("ju", "джу"), ("ce", "се"), ("ci", "си"), ("cy", "си"), ("ge", "дже"), ("gi", "джи")]
    private static let single: [Character: String] = ["a": "а", "b": "б", "c": "к", "d": "д", "e": "е", "f": "ф", "g": "г", "h": "х", "i": "и", "j": "дж", "k": "к", "l": "л", "m": "м", "n": "н", "o": "о", "p": "п", "q": "к", "r": "р", "s": "с", "t": "т",
                                                      "u": "у", "v": "в", "w": "в", "x": "кс", "y": "и", "z": "з"]

    static func say(_ word: String) -> String {
        let w = word.folding(options: [.diacriticInsensitive], locale: Locale(identifier: "en")).lowercased().filter { $0.isLetter }
        if let k = known[w] { return k }
        let upper = word.allSatisfy { !$0.isLetter || $0.isUppercase }
        if w.count == 1 || upper && (w.count <= 3 || !w.contains { "aeiouy".contains($0) }) { return w.compactMap { names[$0] }.joined(separator: " ") }
        var s = w, out = ""
        // Немое «e» на конце: Kate, stone.
        if s.count > 3, s.hasSuffix("e"), !s.hasSuffix("ee") { s.removeLast() }
        while !s.isEmpty {
            if out.isEmpty, s.hasPrefix("e"), !s.hasPrefix("ee"), !s.hasPrefix("ea") { out = "э"; s.removeFirst(); continue }
            if let p = pairs.first(where: { s.hasPrefix($0.0) }) { out += p.1; s.removeFirst(p.0.count); continue }
            let c = s.removeFirst()
            if let next = s.first, next == c, !"aeiou".contains(c) { continue }
            out += single[c] ?? ""
        }
        return out
    }
}
