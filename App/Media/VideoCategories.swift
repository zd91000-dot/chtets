import Foundation

/// Категория видео из интернета и то, где её искать.
struct VideoCategory: Identifiable, Equatable {
    let id: String, title: String, icon: String
    /// Номер категории PeerTube.
    var tube = 0
    /// Запрос к Архиву Интернета.
    var archive = ""
    var nasa = ""

    var sorts: [VideoSort] { tube > 0 ? [.popular, .new, .long, .short] : nasa.isEmpty ? [.popular, .new, .old, .title] : [.popular, .new] }

    static let all: [VideoCategory] = [
        .init(id: "films", title: "Классика кино", icon: "film", archive: "collection:feature_films AND -title:(sex OR nude OR erotic)"),
        .init(id: "comedy", title: "Кинокомедии", icon: "theatermasks", archive: "collection:feature_films AND subject:comedy"),
        .init(id: "fantasy", title: "Фантастика", icon: "sparkles", archive: "collection:feature_films AND subject:(\"sci-fi\" OR \"science fiction\")"),
        .init(id: "crime", title: "Детективы", icon: "magnifyingglass", archive: "collection:feature_films AND subject:(noir OR mystery OR detective OR crime)"),
        .init(id: "horror", title: "Ужасы", icon: "moon.stars", archive: "collection:feature_films AND subject:horror"),
        .init(id: "western", title: "Вестерны", icon: "sun.dust", archive: "collection:feature_films AND subject:western"),
        .init(id: "cartoons", title: "Мультфильмы", icon: "paintpalette", archive: "collection:(animationandcartoons OR classic_cartoons)"),
        .init(id: "silent", title: "Немое кино", icon: "speaker.slash", archive: "collection:silent_films"),
        .init(id: "retro", title: "Ретро-хроника", icon: "clock.arrow.circlepath", archive: "collection:prelinger"),
        .init(id: "space", title: "Космос", icon: "moon", nasa: "space station"),
        .init(id: "earth", title: "Земля из космоса", icon: "globe.europe.africa", nasa: "earth from space"),
        .init(id: "science", title: "Наука и техника", icon: "atom", tube: 15),
        .init(id: "learn", title: "Обучение", icon: "graduationcap", tube: 13),
        .init(id: "howto", title: "Своими руками", icon: "wrench.and.screwdriver", tube: 12),
        .init(id: "nature", title: "Животные", icon: "pawprint", tube: 16),
        .init(id: "travel", title: "Путешествия", icon: "airplane", tube: 6),
        .init(id: "music", title: "Музыка", icon: "music.note", tube: 1),
        .init(id: "art", title: "Искусство", icon: "paintbrush", tube: 4),
        .init(id: "games", title: "Игры", icon: "gamecontroller", tube: 7),
        .init(id: "sport", title: "Спорт", icon: "figure.run", tube: 5),
        .init(id: "cars", title: "Транспорт", icon: "car", tube: 3),
        .init(id: "food", title: "Кулинария", icon: "fork.knife", tube: 18),
        .init(id: "humor", title: "Юмор", icon: "face.smiling", tube: 9),
        .init(id: "news", title: "Новости и общество", icon: "newspaper", tube: 11)
    ]
    static func find(_ id: String) -> VideoCategory? { all.first { $0.id == id } }
}

enum VideoSort: String, CaseIterable, Identifiable {
    case popular, new, old, long, short, title
    var id: String { rawValue }
    var name: String {
        switch self {
        case .popular: return "Популярные"
        case .new: return "Сначала новые"
        case .old: return "Сначала старые"
        case .long: return "Сначала длинные"
        case .short: return "Сначала короткие"
        case .title: return "По названию"
        }
    }
    var tube: String {
        switch self {
        case .new: return "-publishedAt"
        case .long: return "-duration"
        case .short: return "duration"
        default: return "-views"
        }
    }
    var archive: String {
        switch self {
        case .new: return "year desc"
        case .old: return "year asc"
        case .title: return "titleSorter asc"
        default: return "downloads desc"
        }
    }
}
