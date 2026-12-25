import Foundation

enum VideoDate {
    /// «2024-03-05T10:00:00Z» → «5 марта 2024», «1936» → «1936 год».
    static func text(_ raw: String) -> String {
        let p = raw.prefix(10).split(separator: "-").compactMap { Int($0) }
        guard let year = p.first, (1850...2100).contains(year) else { return "" }
        guard p.count == 3, (1...12).contains(p[1]), (1...31).contains(p[2]) else { return "\(year) год" }
        let months = ["января", "февраля", "марта", "апреля", "мая", "июня", "июля", "августа", "сентября", "октября", "ноября", "декабря"]
        return "\(p[2]) \(months[p[1] - 1]) \(year)"
    }
    static func text(_ d: Date) -> String { text(iso(d)) }
    static func iso(_ d: Date) -> String {
        let c = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: d)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }
}

/// Один вариант качества видео из интернета.
struct VideoVariant: Codable, Equatable, Hashable {
    var height: Int
    var label: String
    var url: String
    /// Размер в байтах, если каталог его сообщает.
    var size = 0.0
    /// Поток сам подстраивает качество под скорость интернета.
    var isAdaptive = false
    var download = ""
}

struct Video: Codable, Identifiable, Equatable, Hashable {
    var id = UUID()
    var title: String
    var author = ""
    var file = ""
    var format = ""
    var duration = 0.0
    var width = 0
    var height = 0
    var size = 0.0
    var added = Date()
    var favorite = false
    var position = 0.0
    var watched = false
    var seenAt: Date?
    /// Когда видео снято или опубликовано: 2024-03-05 или только год.
    var published: String?
    /// Файлы субтитров, которые лежат рядом с видео.
    var subtitles: [String] = []
    /// Ссылка на файл, который остаётся в другом приложении и не копируется.
    var bookmark: Data?
    var web: WebInfo?
    var variants: [VideoVariant]?
    var subtitleLinks: [String]?

    var isOnline: Bool { file.isEmpty && bookmark == nil }
    var progress: Double { duration > 0 ? min(1, position / duration) : 0 }

    var qualityName: String {
        // Широкоэкранное кино бывает 1920×800, поэтому смотрим и на ширину.
        let h = max(height, width * 9 / 16)
        switch h {
        case 2000...: return "4K"
        case 1300...: return "1440p"
        case 1000...: return "1080p"
        case 650...: return "720p"
        case 1...: return "\(height)p"
        default: return ""
        }
    }
    /// Дата под названием. У старых записей без даты показываем, когда их добавили.
    var dateText: String {
        let known = VideoDate.text(published ?? "")
        if !known.isEmpty || isOnline { return known }
        return "Добавлено " + VideoDate.text(added)
    }
    var details: String {
        var parts: [String] = []
        if isOnline { parts.append(web?.source ?? "") } else { parts.append(format) }
        parts.append(qualityName)
        if size > 0 { parts.append(sizeText(size)) }
        return parts.filter { !$0.isEmpty }.joined(separator: ", ")
    }
}

func sizeText(_ bytes: Double) -> String {
    let mb = bytes / 1_048_576
    if mb < 1024 { return "\(max(1, Int(mb.rounded()))) МБ" }
    return String(format: "%.1f ГБ", mb / 1024).replacingOccurrences(of: ".", with: ",")
}

struct VideoPrefs: Codable, Equatable {
    var speed = 1.0
    var aspect = "fit"
    var resume = true
    var autoNext = true
    var repeatOne = false
    var skip = 10
    var background = true
    var hardware = true
    var deinterlace = false
    var gestures = true
    /// Поворот экрана: tilt по наклону и кнопке, auto сразу по форме ролика, wide и tall всегда одинаково.
    var turn = "tilt"
    /// Прежнее значение по умолчанию (auto) один раз заменяется на tilt.
    var turnRenewed = false
    var volume = 100
    var subtitlesOn = true
    var subtitleSize = 16
    var subtitleEncoding = "Windows-1251"
    var audioLanguage = ""
    var pictureOn = false
    var brightness = 1.0
    var contrast = 1.0
    var saturation = 1.0
    /// 0 означает «Авто».
    var quality = 0
    var downloadQuality = 1080
    var wifiOnly = false
    var buffer = 3.0
    var sort = "added"
    var source = ""
    var category = "films"
    var webSort = "popular"
    /// Пусто: видео на любом языке.
    var webLanguage = "ru"
    /// Показывать только этот язык. Если выключено, он идёт первым, а остальные добавляются, когда видео кончились.
    var onlyLanguage = true
    /// После просмотра собирать ленту заново.
    var feedAfterWatch = true
    var keepHistory = true

    /// Настройки, для которых движок нужно запустить заново.
    var engine: String { "\(subtitleSize)|\(subtitleEncoding)|\(audioLanguage)|\(hardware)" }
}
