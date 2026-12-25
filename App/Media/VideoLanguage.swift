import Foundation

/// Языки, по которым каталоги умеют отбирать видео.
enum VideoLanguage {
    static let all: [(code: String, title: String)] = [
        ("ru", "Русский"), ("uk", "Украинский"), ("en", "Английский"), ("de", "Немецкий"), ("fr", "Французский"), ("es", "Испанский"),
        ("it", "Итальянский"), ("pt", "Португальский"), ("pl", "Польский"), ("tr", "Турецкий"), ("zh", "Китайский"), ("ja", "Японский")]
    /// Архив Интернета записывает язык по-разному: кодом или словом.
    private static let archive = ["ru": "rus OR Russian", "uk": "ukr OR Ukrainian", "en": "eng OR English", "de": "ger OR deu OR German", "fr": "fre OR fra OR French", "es": "spa OR Spanish",
                                  "it": "ita OR Italian", "pt": "por OR Portuguese", "pl": "pol OR Polish", "tr": "tur OR Turkish", "zh": "chi OR zho OR Chinese", "ja": "jpn OR Japanese"]

    /// Авторы иногда отмечают русским и ролики на других языках. У настоящих русских видео название или описание написано кириллицей.
    static func fits(_ i: WebVideoItem, _ code: String) -> Bool {
        guard code == "ru" || code == "uk" else { return true }
        func share(_ s: String) -> Double {
            let letters = s.unicodeScalars.filter { $0.properties.isAlphabetic }
            return letters.isEmpty ? 0 : Double(letters.filter { (0x400...0x52F).contains($0.value) }.count) / Double(letters.count)
        }
        return share(i.title) > 0.3 || share(String(i.about.prefix(300))) > 0.5
    }

    static func title(_ code: String) -> String { all.first { $0.code == code }?.title ?? "Все языки" }
    static func clause(_ code: String) -> String { archive[code].map { " AND language:(\($0))" } ?? "" }
}
