import AVFoundation

struct VoiceOption: Identifiable, Equatable {
    enum Kind { case neural, system }
    let id: String
    let name: String
    let language: String
    let detail: String
    let kind: Kind
    let rank: Int
}

enum VoiceCatalog {
    struct Neural { let key, name, language, detail: String }

    static let neuralAll: [Neural] = [
        .init(key: "irina", name: "Ирина", language: "ru", detail: "женский"),
        .init(key: "dmitri", name: "Дмитрий", language: "ru", detail: "мужской"),
        .init(key: "ruslan", name: "Руслан", language: "ru", detail: "мужской"),
        .init(key: "denis", name: "Денис", language: "ru", detail: "мужской"),
        .init(key: "amy", name: "Amy", language: "en", detail: "женский"),
        .init(key: "ryan", name: "Ryan", language: "en", detail: "мужской")
    ]

    static var folder: URL? { Bundle.main.url(forResource: "Voices", withExtension: nil) }

    static func modelFolder(_ key: String) -> URL? {
        guard let f = folder?.appendingPathComponent(key),
              FileManager.default.fileExists(atPath: f.appendingPathComponent("model.onnx").path) else { return nil }
        return f
    }

    static func neural() -> [VoiceOption] {
        neuralAll.filter { modelFolder($0.key) != nil }.map {
            VoiceOption(id: "neural:" + $0.key, name: $0.name, language: $0.language,
                        detail: "Нейроголос, \($0.detail)", kind: .neural, rank: 10)
        }
    }

    static func system() -> [VoiceOption] {
        AVSpeechSynthesisVoice.speechVoices().filter { v in
            if #available(iOS 17.0, *) { return !v.voiceTraits.contains(.isNoveltyVoice) }
            return true
        }.map { v in
            let (label, rank): (String, Int)
            switch v.quality {
            case .premium: (label, rank) = ("Премиум", 3)
            case .enhanced: (label, rank) = ("Улучшенный", 2)
            default: (label, rank) = ("Стандартный", 1)
            }
            let region = Locale(identifier: "ru").localizedString(forIdentifier: v.language) ?? v.language
            return VoiceOption(id: v.identifier, name: v.name, language: String(v.language.prefix(2)),
                               detail: "\(label), \(region)", kind: .system, rank: rank)
        }.sorted { ($1.rank, $0.name) < ($0.rank, $1.name) }
    }

    /// Голос по умолчанию: нейроголос нужного языка, затем лучший системный.
    static func defaultID(for language: String) -> String {
        if let n = neural().first(where: { $0.language == language }) { return n.id }
        if let s = system().first(where: { $0.language == language }) { return s.id }
        return neural().first?.id ?? system().first?.id ?? ""
    }

    static func exists(_ id: String) -> Bool {
        if id.hasPrefix("neural:") { return modelFolder(String(id.dropFirst(7))) != nil }
        return AVSpeechSynthesisVoice(identifier: id) != nil
    }

    static func name(_ id: String) -> String {
        if id.hasPrefix("neural:") { return neuralAll.first { "neural:" + $0.key == id }?.name ?? "Голос" }
        return AVSpeechSynthesisVoice(identifier: id)?.name ?? "Голос"
    }
}
