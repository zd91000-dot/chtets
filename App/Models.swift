import Foundation

/// Абзац или заголовок, полученный из файла книги.
struct Block: Equatable {
    var text: String
    var isHeading = false
}

struct Chapter: Codable, Equatable {
    var title: String
    var paragraphs: [String]
    var length: Int { paragraphs.reduce(0) { $0 + $1.utf16.count } }
}

/// Результат разбора файла.
struct ParsedBook {
    var title: String
    var author: String = ""
    var language: String?
    var chapters: [Chapter]
    var cover: Data?
}

struct Position: Codable, Equatable {
    var chapter = 0
    var sentence = 0
    /// Доля прочитанного внутри главы, 0...1.
    var fraction = 0.0
}

struct Bookmark: Codable, Identifiable, Equatable {
    var id = UUID()
    var position: Position
    var chapterTitle: String
    var snippet: String
    var date = Date()
}

struct BookMeta: Codable, Identifiable, Equatable {
    var id = UUID()
    var title: String
    var author: String
    var language: String
    var format: String
    var added = Date()
    var lastOpened: Date?
    var chapterTitles: [String]
    var chapterLengths: [Int]
    var position = Position()
    var bookmarks: [Bookmark] = []
    // Новые поля только необязательные: иначе список книг из прежней версии не прочитается.
    /// Отметка BookShelf, которую поставил человек или плеер.
    var mark: String?
    var finishedAt: Date?
    var favorite: Bool?

    var totalLength: Int { max(1, chapterLengths.reduce(0, +)) }

    var progress: Double {
        guard position.chapter < chapterLengths.count else { return 0 }
        let before = chapterLengths[..<position.chapter].reduce(0, +)
        let inside = Double(chapterLengths[position.chapter]) * position.fraction
        return min(1, (Double(before) + inside) / Double(totalLength))
    }
}

enum BookError: LocalizedError {
    case unsupported(String), drm, empty, damaged, locked, legacyDoc

    var errorDescription: String? {
        switch self {
        case .unsupported(let ext): return "Формат «\(ext)» не поддерживается."
        case .drm: return "Книга защищена DRM (куплена в магазине). Такие файлы открываются только в приложении магазина."
        case .empty: return "В файле не найден текст."
        case .damaged: return "Файл повреждён или имеет неизвестную структуру."
        case .locked: return "PDF защищён паролем. Снимите пароль и добавьте файл снова."
        case .legacyDoc: return "Старый формат DOC не поддерживается. Сохраните файл как DOCX или PDF."
        }
    }
}
