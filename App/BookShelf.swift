import Foundation

/// Полка, на которой стоит книга.
enum BookShelf: String, CaseIterable, Identifiable {
    case reading, new, later, done
    var id: String { rawValue }

    var title: String {
        switch self {
        case .reading: return "Слушаю"
        case .new: return "Новые"
        case .later: return "Отложенные"
        case .done: return "Прослушанные"
        }
    }
    var icon: String {
        switch self {
        case .reading: return "headphones"
        case .new: return "sparkles"
        case .later: return "clock"
        case .done: return "checkmark.circle"
        }
    }
    /// Надпись кнопки, которая переносит книгу сюда.
    var action: String {
        switch self {
        case .reading: return "Перенести в «Слушаю»"
        case .new: return "Вернуть в новые"
        case .later: return "Отложить"
        case .done: return "Отметить прослушанной"
        }
    }
    var empty: String {
        switch self {
        case .reading: return "Включите любую книгу, и она появится здесь."
        case .new: return "Новых книг нет. Добавьте книгу кнопкой «плюс»."
        case .later: return "Нажмите «…» у книги и выберите «Отложить»."
        case .done: return "Дослушанные книги попадают сюда сами. Отметить книгу можно и вручную: «…» → «Отметить прослушанной»."
        }
    }
}

extension BookMeta {
    /// Отметка важнее прогресса. Без отметки полка определяется по месту в книге.
    var shelf: BookShelf {
        if let m = mark.flatMap(BookShelf.init(rawValue:)) { return m }
        return progress >= 0.995 ? .done : progress > 0.001 ? .reading : .new
    }
    var isFavorite: Bool { favorite == true }
}

/// Что показать в библиотеке: полку, избранное или всё.
enum BookFilter: Hashable, Identifiable {
    case all, favorite, shelf(BookShelf)

    static let list: [BookFilter] = [.all, .shelf(.reading), .shelf(.new), .shelf(.done), .shelf(.later), .favorite]

    init(_ raw: String) { self = raw == "favorite" ? .favorite : BookShelf(rawValue: raw).map { .shelf($0) } ?? .all }
    var id: String {
        switch self {
        case .all: return "all"
        case .favorite: return "favorite"
        case .shelf(let s): return s.rawValue
        }
    }
    var title: String {
        switch self {
        case .all: return "Все"
        case .favorite: return "Избранное"
        case .shelf(let s): return s.title
        }
    }
    func contains(_ b: BookMeta) -> Bool {
        switch self {
        case .all: return true
        case .favorite: return b.isFavorite
        case .shelf(let s): return b.shelf == s
        }
    }
}

enum BookSort: String, CaseIterable, Identifiable {
    case recent, added, title, author, progress, short, finished
    var id: String { rawValue }

    var title: String {
        switch self {
        case .recent: return "Недавно открытые"
        case .added: return "Недавно добавленные"
        case .title: return "По названию"
        case .author: return "По автору"
        case .progress: return "Почти дослушанные"
        case .short: return "Сначала короткие"
        case .finished: return "Недавно дослушанные"
        }
    }

    func arrange(_ books: [BookMeta], reversed: Bool = false) -> [BookMeta] {
        let sorted: [BookMeta]
        switch self {
        case .recent: sorted = books.sorted { ($0.lastOpened ?? $0.added) > ($1.lastOpened ?? $1.added) }
        case .added: sorted = books.sorted { $0.added > $1.added }
        case .title: sorted = books.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        case .author:
            // Книги без автора в конце, книги одного автора по названию.
            sorted = books.sorted { a, b in
                if a.author.isEmpty != b.author.isEmpty { return b.author.isEmpty }
                let c = a.author.localizedStandardCompare(b.author)
                return c == .orderedSame ? a.title.localizedStandardCompare(b.title) == .orderedAscending : c == .orderedAscending
            }
        case .progress: sorted = books.sorted { Self.left($0) > Self.left($1) }
        case .short: sorted = books.sorted { $0.totalLength < $1.totalLength }
        case .finished: sorted = books.sorted { ($0.finishedAt ?? .distantPast) > ($1.finishedAt ?? .distantPast) }
        }
        return reversed ? sorted.reversed() : sorted
    }

    /// Прослушанные книги уже не «почти дослушанные», поэтому они в конце.
    private static func left(_ b: BookMeta) -> Double { b.shelf == .done ? -1 : b.progress }
}

struct BookGroup: Identifiable {
    var title: String
    var books: [BookMeta]
    var id: String { title }

    /// Порядок книг внутри группы сохраняется.
    static func make(_ books: [BookMeta], by mode: String) -> [BookGroup] {
        switch mode {
        case "shelf":
            return BookShelf.allCases.compactMap { s in
                let list = books.filter { $0.shelf == s }
                return list.isEmpty ? nil : BookGroup(title: s.title, books: list)
            }
        case "author":
            let names = Dictionary(grouping: books) { $0.author.isEmpty ? "Без автора" : $0.author }
            return names.map { BookGroup(title: $0.key, books: $0.value) }.sorted {
                if ($0.title == "Без автора") != ($1.title == "Без автора") { return $1.title == "Без автора" }
                return $0.title.localizedStandardCompare($1.title) == .orderedAscending
            }
        default: return books.isEmpty ? [] : [BookGroup(title: "", books: books)]
        }
    }
}
