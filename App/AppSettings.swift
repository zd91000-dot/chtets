import SwiftUI

enum ReaderTheme: String, Codable, CaseIterable, Identifiable {
    case system, light, sepia, dark
    var id: String { rawValue }
    var title: String {
        switch self {
        case .system: return "Авто"
        case .light: return "Светлая"
        case .sepia: return "Сепия"
        case .dark: return "Тёмная"
        }
    }
    var background: Color {
        switch self {
        case .system: return Color(.systemBackground)
        case .light: return .white
        case .sepia: return Color(red: 0.97, green: 0.93, blue: 0.85)
        case .dark: return Color(red: 0.07, green: 0.07, blue: 0.08)
        }
    }
    var text: Color {
        switch self {
        case .system: return .primary
        case .light: return Color(white: 0.1)
        case .sepia: return Color(red: 0.27, green: 0.2, blue: 0.13)
        case .dark: return Color(white: 0.88)
        }
    }
    var scheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light, .sepia: return .light
        case .dark: return .dark
        }
    }
}

enum ReaderFont: String, Codable, CaseIterable, Identifiable {
    case serif, standard, rounded
    var id: String { rawValue }
    var title: String { self == .serif ? "С засечками" : self == .standard ? "Обычный" : "Округлый" }
    var design: Font.Design { self == .serif ? .serif : self == .standard ? .default : .rounded }
}

struct Prefs: Codable, Equatable {
    var speed = 1.0
    var pitch = 1.0
    var voices: [String: String] = [:]
    var theme = ReaderTheme.system
    var font = ReaderFont.serif
    var fontSize = 19.0
    var lineSpacing = 8.0
    var autoScroll = true
    var highlight = true
    var keepAwake = false
    var rules: [PronunciationRule] = []
    var sort = "recent"
    var sortReversed = false
    /// Библиотека: что показано, как сгруппировано («shelf», «author», «none»), сеткой или списком.
    var bookFilter = "all"
    var bookGroups = "shelf"
    var bookList = false
    /// Расставлять ударения для нейроголосов.
    var stress = true
    /// Размах интонации дикторов и разные голоса героя и автора.
    var expression = 1.15
    var dialogue = true
    var style: Silero.Style { .init(expression: expression, dialogue: dialogue) }
    var backdropOn = false
    var backdrop = "piano"
    var backdropVolume = 0.35
}

@MainActor
final class AppSettings: ObservableObject {
    @Published var prefs: Prefs {
        didSet { Stored.save(prefs, "prefs") }
    }

    init() {
        prefs = Stored.load("prefs", fallback: Prefs())
    }

    func voice(for language: String) -> String {
        if let v = prefs.voices[language], VoiceCatalog.exists(v) { return v }
        return VoiceCatalog.defaultID(for: language)
    }
}
