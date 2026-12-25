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
    struct Neural { let key, name, detail: String }

    /// Дикторы Silero: пять исходных и четыре смешанных (см. scripts/make_silero.py). Только русский язык.
    static let pro: [Neural] = [
        .init(key: "pro2", name: "Оксана", detail: "женский, самая живая интонация"), .init(key: "pro3", name: "Евгений", detail: "мужской, спокойный"),
        .init(key: "pro4", name: "Инна", detail: "женский, ровный"), .init(key: "pro0", name: "Айдар", detail: "мужской, выразительный"),
        .init(key: "pro1", name: "Майя", detail: "женский, мягкий"), .init(key: "pro8", name: "Тимофей", detail: "мужской, живой"),
        .init(key: "pro5", name: "Лада", detail: "женский, живой"), .init(key: "pro6", name: "Арина", detail: "женский, тёплый"),
        .init(key: "pro7", name: "Злата", detail: "женский, звонкий")
    ]

    /// Голоса Supertonic. Номера 10-31 получены из исходных десяти (см. scripts/mix_voices.py).
    static let live: [Neural] = {
        let women = ["Анна", "Елена", "Мария", "Ольга", "Софья", "Татьяна", "Наталья", "Вера", "Юлия", "Дарья"]
        let men = ["Александр", "Михаил", "Андрей", "Виктор", "Роман", "Сергей", "Николай", "Павел", "Артём", "Борис"]
        let womenIDs = Array(0...4) + Array(10...14), menIDs = Array(5...9) + Array(15...19)
        return zip(menIDs, men).map { Neural(key: "st\($0)", name: $1, detail: "мужской") }
            + zip(womenIDs, women).map { Neural(key: "st\($0)", name: $1, detail: "женский") }
    }()

    /// Голоса с самым большим размахом интонации: 12 дополнительных.
    static let expressive: [Neural] = {
        let women = ["Алина", "Кира", "Полина", "Ксения", "Вероника", "Маргарита"]
        let men = ["Максим", "Кирилл", "Игорь", "Григорий", "Леонид", "Фёдор"]
        return zip(20..., women).map { Neural(key: "st\($0)", name: $1, detail: "женский") }
            + zip(26..., men).map { Neural(key: "st\($0)", name: $1, detail: "мужской") }
    }()

    /// Более простые, зато самые быстрые голоса Piper. Только русский язык.
    static let fast: [Neural] = [
        .init(key: "irina", name: "Ирина", detail: "женский"), .init(key: "dmitri", name: "Дмитрий", detail: "мужской"),
        .init(key: "ruslan", name: "Руслан", detail: "мужской"), .init(key: "denis", name: "Денис", detail: "мужской")
    ]

    static let liveLanguages: Set<String> = [
        "ru", "en", "uk", "de", "fr", "es", "it", "pt", "pl", "cs", "sk", "bg", "nl", "sv", "da", "fi", "el", "hu", "ro", "tr", "ja", "ko"
    ]

    static var folder: URL? { Bundle.main.url(forResource: "Voices", withExtension: nil) }

    private static func label(_ key: String) -> String {
        if proNumber(key) != nil { return "Диктор, " }
        guard let n = liveNumber(key) else { return "Быстрый голос, " }
        return n >= 20 || [1, 2, 5].contains(n) ? "Выразительный голос, " : "Живой голос, "
    }

    static func liveNumber(_ key: String) -> Int32? { key.hasPrefix("st") ? Int32(key.dropFirst(2)) : nil }

    static func isLive(_ key: String) -> Bool { liveNumber(key) != nil || MyVoices.isMine(key) }

    static func proNumber(_ key: String) -> Int? { key.hasPrefix("pro") ? Int(key.dropFirst(3)) : nil }

    static func modelFolder(_ key: String) -> URL? {
        if proNumber(key) != nil {
            guard let f = folder?.appendingPathComponent("silero"), FileManager.default.fileExists(atPath: f.appendingPathComponent("vocoder.onnx").path) else { return nil }
            return f
        }
        if MyVoices.isMine(key), !MyVoices.exists(key) { return nil }
        let isLive = isLive(key)
        guard let f = folder?.appendingPathComponent(isLive ? "supertonic" : key),
              FileManager.default.fileExists(atPath: f.appendingPathComponent(isLive ? "voice.bin" : "model.pack").path) else { return nil }
        return f
    }

    static func neural(for language: String) -> [VoiceOption] {
        let first = liveLanguages.contains(language) ? live + expressive : []
        return ((language == "ru" ? pro : []) + first + (language == "ru" ? fast : [])).filter { modelFolder($0.key) != nil }.map {
            VoiceOption(id: "neural:" + $0.key, name: $0.name, language: language,
                        detail: label($0.key) + $0.detail, kind: .neural, rank: 10)
        }
    }

    /// Свои голоса пользователя. По умолчанию сами не выбираются.
    static func mine(for language: String) -> [VoiceOption] {
        guard liveLanguages.contains(language) else { return [] }
        return MyVoices.all().map {
            VoiceOption(id: "neural:" + $0.key, name: $0.name, language: language, detail: "Свой голос, хранится только на этом телефоне", kind: .neural, rank: 11)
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
        if let n = neural(for: language).first { return n.id }
        if let s = system().first(where: { $0.language == language }) { return s.id }
        return system().first?.id ?? ""
    }

    static func exists(_ id: String) -> Bool {
        if id.hasPrefix("neural:") { return modelFolder(String(id.dropFirst(7))) != nil }
        return AVSpeechSynthesisVoice(identifier: id) != nil
    }

    static func name(_ id: String) -> String {
        if let v = MyVoices.voice(String(id.dropFirst(7))), id.hasPrefix("neural:") { return v.name }
        if id.hasPrefix("neural:") { return (pro + live + expressive + fast).first { "neural:" + $0.key == id }?.name ?? "Голос" }
        return AVSpeechSynthesisVoice(identifier: id)?.name ?? "Голос"
    }
}
