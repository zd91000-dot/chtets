import Foundation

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
    /// Поворот экрана: auto по ролику и наклону, tilt по наклону, wide и tall всегда одинаково.
    var turn = "auto"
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
