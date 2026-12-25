import Foundation

/// Языки, по которым каталоги умеют отбирать видео.
enum VideoLanguage {
    static let all: [(code: String, title: String)] = [
        ("ru", "Русский"), ("uk", "Украинский"), ("en", "Английский"), ("de", "Немецкий"), ("fr", "Французский"), ("es", "Испанский"),
        ("it", "Итальянский"), ("pt", "Португальский"), ("pl", "Польский"), ("tr", "Турецкий"), ("zh", "Китайский"), ("ja", "Японский")]
    /// Архив Интернета записывает язык по-разному: кодом или словом.
    private static let archive = ["ru": "rus OR Russian", "uk": "ukr OR Ukrainian", "en": "eng OR English", "de": "ger OR deu OR German", "fr": "fre OR fra OR French", "es": "spa OR Spanish",
                                  "it": "ita OR Italian", "pt": "por OR Portuguese", "pl": "pol OR Polish", "tr": "tur OR Turkish", "zh": "chi OR zho OR Chinese", "ja": "jpn OR Japanese"]

    static func title(_ code: String) -> String { all.first { $0.code == code }?.title ?? "Все языки" }
    static func clause(_ code: String) -> String { archive[code].map { " AND language:(\($0))" } ?? "" }
}
