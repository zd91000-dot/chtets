import Foundation
import NaturalLanguage

struct Sentence: Equatable {
    let paragraph: Int
    /// Диапазон в UTF-16 внутри абзаца.
    let range: NSRange
    let text: String
    let endsParagraph: Bool
}

enum SentenceSplitter {
    static let maxLength = 280

    static func split(_ paragraphs: [String]) -> [Sentence] {
        let tokenizer = NLTokenizer(unit: .sentence)
        var out: [Sentence] = []
        for (p, text) in paragraphs.enumerated() {
            tokenizer.string = text
            var ranges: [Range<String.Index>] = []
            tokenizer.enumerateTokens(in: text.startIndex..<text.endIndex) { r, _ in
                ranges += pieces(r, in: text)
                return true
            }
            if ranges.isEmpty, !text.isEmpty { ranges = pieces(text.startIndex..<text.endIndex, in: text) }
            for (i, r) in ranges.enumerated() {
                out.append(Sentence(paragraph: p, range: NSRange(r, in: text), text: String(text[r]),
                                    endsParagraph: i == ranges.count - 1))
            }
        }
        return out
    }

    /// Очень длинные предложения делим по знакам препинания, чтобы не ждать синтеза.
    private static func pieces(_ r: Range<String.Index>, in text: String) -> [Range<String.Index>] {
        var out: [Range<String.Index>] = []
        var start = r.lowerBound
        while text.distance(from: start, to: r.upperBound) > maxLength {
            let hard = text.index(start, offsetBy: maxLength)
            let window = text[start..<hard]
            let cut = window.lastIndex { ";:".contains($0) } ?? window.lastIndex { ",—".contains($0) }
                ?? window.lastIndex(of: " ")
            var end = cut.map { text.index(after: $0) } ?? hard
            if text.distance(from: start, to: end) < 40 { end = hard }
            out.append(start..<end)
            start = end
        }
        if start < r.upperBound { out.append(start..<r.upperBound) }
        return out
    }
}

struct PronunciationRule: Codable, Identifiable, Equatable {
    var id = UUID()
    var from: String
    var to: String
}

enum SpokenText {
    private static let abbreviations: [(String, String)] = [
        (#"\bт\.\s?е\."#, "то есть"), (#"\bт\.\s?д\."#, "так далее"), (#"\bт\.\s?п\."#, "тому подобное"),
        (#"\bт\.\s?к\."#, "так как"), (#"\bи др\."#, "и другие"), (#"\bсм\."#, "смотри"), (#"№\s?"#, "номер ")
    ]

    static func prepare(_ text: String, language: String, rules: [PronunciationRule]) -> String {
        var t = text
        for r in rules where !r.from.isEmpty {
            // Заменяем целые слова, чтобы правило не портило другие.
            let p = #"(?<![\p{L}\p{N}])"# + NSRegularExpression.escapedPattern(for: r.from) + #"(?![\p{L}\p{N}])"#
            t = t.replacingOccurrences(of: p, with: NSRegularExpression.escapedTemplate(for: stressed(r.to)),
                                       options: [.regularExpression, .caseInsensitive])
        }
        t = removeSilentMarks(t)
        if language == "ru" {
            for (p, v) in abbreviations {
                t = t.replacingOccurrences(of: p, with: v, options: [.regularExpression, .caseInsensitive])
            }
        }
        return t
    }

    /// В словаре ударение удобно писать плюсом перед гласной: «Ал+ёна», «зв+онит».
    static func stressed(_ s: String) -> String {
        s.replacingOccurrences(of: #"\+([аоуыэиеяюАОУЫЭИЕЯЮ])"#, with: "$1\u{301}", options: .regularExpression)
            .replacingOccurrences(of: #"\+([ёЁ])"#, with: "$1", options: .regularExpression)
    }

    private static let silent = Set("\"«»„“”‟‹›‚‘`´*_#~^|<>{}[]•●■◆\\\u{2028}\u{FFFC}")

    /// Кавычки, обратная черта и служебные знаки остаются на экране, но вслух не произносятся.
    static func removeSilentMarks(_ s: String) -> String {
        let c = Array(s)
        var out = ""
        for (i, ch) in c.enumerated() {
            if silent.contains(ch) { continue }
            if ch == "'" || ch == "’" {
                // Апостроф внутри слова нужен: don't, д’Артаньян.
                let inside = i > 0 && i + 1 < c.count && c[i - 1].isLetter && c[i + 1].isLetter
                if !inside { continue }
            }
            if ch.unicodeScalars.contains(where: { $0.properties.isEmojiPresentation }) { continue }
            out.append(ch)
        }
        return out
    }

    /// Переводит позицию слова из произносимого текста в исходный.
    /// Работает, если символы только удалялись; иначе nil.
    static func originalRange(_ r: NSRange, spoken: String, original: String) -> NSRange? {
        if spoken == original { return r }
        let s = Array(spoken.utf16), o = Array(original.utf16)
        var j = 0
        var map: [Int] = []
        for unit in s {
            while j < o.count, o[j] != unit { j += 1 }
            guard j < o.count else { return nil }
            map.append(j)
            j += 1
        }
        guard r.length > 0, r.location >= 0, r.location + r.length <= map.count else { return nil }
        let start = map[r.location], end = map[r.location + r.length - 1] + 1
        return NSRange(location: start, length: end - start)
    }

    static func isSpeakable(_ s: String) -> Bool { s.contains { $0.isLetter || $0.isNumber } }

    /// Шкала AVSpeech нелинейна: 0.5 соответствует обычной скорости.
    static func systemRate(_ speed: Double) -> Float {
        Float(max(0.1, min(1, speed <= 1 ? 0.5 * speed : 0.5 + (speed - 1) * 0.125)))
    }
}
