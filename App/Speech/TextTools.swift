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
            t = t.replacingOccurrences(of: p, with: NSRegularExpression.escapedTemplate(for: r.to),
                                       options: [.regularExpression, .caseInsensitive])
        }
        if language == "ru" {
            for (p, v) in abbreviations {
                t = t.replacingOccurrences(of: p, with: v, options: [.regularExpression, .caseInsensitive])
            }
        }
        return t
    }

    static func isSpeakable(_ s: String) -> Bool { s.contains { $0.isLetter || $0.isNumber } }

    /// Шкала AVSpeech нелинейна: 0.5 соответствует обычной скорости.
    static func systemRate(_ speed: Double) -> Float {
        Float(max(0.1, min(1, speed <= 1 ? 0.5 * speed : 0.5 + (speed - 1) * 0.125)))
    }
}
