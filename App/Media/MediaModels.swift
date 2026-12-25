import Foundation

struct Track: Codable, Identifiable, Equatable, Hashable {
    var id = UUID()
    var title: String
    var artist = ""
    var album = ""
    var number = 0
    var file: String
    var format: String
    var duration = 0.0
    var sampleRate = 0
    var added = Date()
    var favorite = false
    var plays = 0
    /// Откуда песня взята. Если файла на телефоне нет (file пустой), она играет из интернета.
    var web: WebInfo?

    var isOnline: Bool { file.isEmpty }
    var artistName: String { artist.isEmpty ? "Неизвестный исполнитель" : artist }
    var albumName: String { album.isEmpty ? "Без альбома" : album }
    static let lossless: Set<String> = ["FLAC", "ALAC", "WAV", "AIFF", "AIF", "APE", "WV", "TTA", "DSF", "DFF", "CAF"]
    var qualityText: String {
        var parts = [format]
        if sampleRate > 0 { parts.append(String(format: "%g кГц", Double(sampleRate) / 1000).replacingOccurrences(of: ".", with: ",")) }
        if Self.lossless.contains(format) { parts.append("без потерь") }
        if isOnline { parts.append("из интернета") }
        return parts.joined(separator: ", ")
    }
}

/// Адреса и сведения о песне из интернет-каталога.
struct WebInfo: Codable, Equatable, Hashable {
    var source: String
    var stream: String
    /// Пусто, если автор не разрешил скачивание.
    var download = ""
    /// Файл без потерь, если каталог его хранит.
    var lossless = ""
    var cover = ""
    var license = ""
    var page = ""
    /// Дата видео: нужна, когда скачанный файл попадает в медиатеку.
    var published: String?
}

struct Playlist: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var tracks: [UUID] = []
}

struct Station: Codable, Identifiable, Equatable, Hashable {
    var id: String
    var name: String
    var url: String
    var codec = ""
    var bitrate = 0
    var country = ""
    var tags = ""
    var icon = ""

    var details: String {
        var parts: [String] = []
        if !country.isEmpty { parts.append(country) }
        if !codec.isEmpty, codec != "UNKNOWN" { parts.append(bitrate > 0 ? "\(codec) \(bitrate) кбит/с" : codec) }
        let genre = tags.split(separator: ",").prefix(2).joined(separator: ", ")
        if !genre.isEmpty { parts.append(genre) }
        return parts.joined(separator: ", ")
    }
}

enum RepeatMode: String, Codable, CaseIterable { case off, all, one, single }

struct EqualizerPreset: Identifiable {
    let name: String
    let bands: [Double]
    var id: String { name }

    static let all: [EqualizerPreset] = [
        .init(name: "Ровный", bands: [0, 0, 0, 0, 0, 0, 0, 0, 0, 0]),
        .init(name: "Больше баса", bands: [7, 6, 5, 3, 1, 0, 0, 0, 0, 0]),
        .init(name: "Больше высоких", bands: [0, 0, 0, 0, 0, 1, 3, 5, 6, 7]),
        .init(name: "Голос", bands: [-3, -2, 0, 2, 4, 4, 3, 1, 0, -1]),
        .init(name: "Рок", bands: [5, 4, 2, -1, -2, 0, 2, 4, 5, 5]),
        .init(name: "Поп", bands: [-1, 1, 3, 4, 3, 1, 0, 0, 1, 1]),
        .init(name: "Классика", bands: [3, 2, 1, 0, 0, 0, 0, 1, 2, 3]),
        .init(name: "Электронная", bands: [6, 5, 2, 0, -2, 1, 1, 3, 5, 6]),
        .init(name: "Джаз", bands: [3, 2, 1, 2, -1, -1, 0, 1, 2, 3]),
        .init(name: "Тихая громкость", bands: [6, 4, 1, 0, 0, 0, 0, 2, 4, 5])
    ]
}

struct MediaPrefs: Codable, Equatable {
    var equalizerOn = false
    var bands = [Double](repeating: 0, count: 10)
    var preamp = 0.0
    var normalize = "none"
    var speed = 1.0
    /// Настройка версий до 2.10, при запуске переносится в playOrder.
    var shuffle = false
    var playOrder = PlayOrder.straight
    var repeatMode = RepeatMode.off
    var fadeOnSleep = true
    var pauseOnUnplug = true
    var matchSampleRate = true
    var trackSort = "title"
    var webSource = ""
    var webLossless = false
    var webWifiOnly = false
    var radioBuffer = 3.0
    var radioReconnect = true
    var radioWifiOnly = false
    var radioCountry = "RU"
    var radioOrder = "clickcount"
    var radioMinBitrate = 0
    /// Где показывать полоску с тем, что играет: always везде, own только на своей вкладке, never нигде.
    var miniBar = "always"
    /// Что делает крестик на полоске: hide убирает, а звук остаётся, stop ещё и останавливает.
    var miniClose = "hide"
}
