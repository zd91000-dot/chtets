import Foundation

/// Свои голоса: файлы настроек для Supertonic, созданные на компьютере. Хранятся только на телефоне.
enum MyVoices {
    struct Voice: Codable, Equatable, Identifiable {
        var id: String
        var name: String
        var ttl: [Float]
        var dp: [Float]
        var key: String { MyVoices.prefix + id }
    }

    enum Failure: LocalizedError {
        case format
        var errorDescription: String? { "Это не файл голоса. Нужен файл JSON, созданный для «Тембра» или Supertonic 3." }
    }

    static let prefix = "mine-"
    /// Размеры настроек голоса Supertonic 3.
    static let ttlDims: [Int64] = [50, 256], dpDims: [Int64] = [8, 16]

    static func isMine(_ key: String) -> Bool { key.hasPrefix(prefix) }

    static var folder: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("MyVoices", isDirectory: true)

    static func all() -> [Voice] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "json" }
            .compactMap { try? JSONDecoder().decode(Voice.self, from: Data(contentsOf: $0)) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private static func file(_ id: String) -> URL { folder.appendingPathComponent(id + ".json") }

    static func voice(_ key: String) -> Voice? {
        guard isMine(key), let d = try? Data(contentsOf: file(String(key.dropFirst(prefix.count)))) else { return nil }
        return try? JSONDecoder().decode(Voice.self, from: d)
    }

    static func exists(_ key: String) -> Bool {
        isMine(key) && FileManager.default.fileExists(atPath: file(String(key.dropFirst(prefix.count))).path)
    }

    /// Разбирает файл стиля Supertonic: вложенные списки чисел в style_ttl и style_dp.
    static func parse(_ data: Data, fallback: String) throws -> Voice {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw Failure.format }
        func numbers(_ name: String, _ count: Int64) throws -> [Float] {
            guard let part = root[name] as? [String: Any], let raw = part["data"] else { throw Failure.format }
            var out: [Float] = []
            func walk(_ v: Any) {
                if let list = v as? [Any] { list.forEach(walk) } else if let n = v as? NSNumber { out.append(n.floatValue) }
            }
            walk(raw)
            guard out.count == Int(count), out.allSatisfy({ $0.isFinite && abs($0) < 100 }) else { throw Failure.format }
            return out
        }
        let name = (root["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return Voice(id: UUID().uuidString, name: name.isEmpty ? fallback : String(name.prefix(40)),
                     ttl: try numbers("style_ttl", ttlDims[0] * ttlDims[1]), dp: try numbers("style_dp", dpDims[0] * dpDims[1]))
    }

    @discardableResult
    static func add(_ url: URL) throws -> Voice {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        guard size < 5_000_000 else { throw Failure.format }
        var v = try parse(Data(contentsOf: url), fallback: "Мой голос")
        // Тот же голос второй раз не добавляется.
        if let same = all().first(where: { $0.ttl == v.ttl && $0.dp == v.dp }) { v.id = same.id }
        try save(v)
        return v
    }

    static func save(_ v: Voice) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try JSONEncoder().encode(v).write(to: file(v.id), options: .atomic)
    }

    static func delete(_ v: Voice) { try? FileManager.default.removeItem(at: file(v.id)) }

    /// Файл voice.bin с одним голосом в том виде, в каком его читает sherpa-onnx.
    static func binary(_ v: Voice) -> Data {
        var d = Data()
        for n in [1] + ttlDims + [1] + dpDims { withUnsafeBytes(of: Int64(n).littleEndian) { d.append(contentsOf: $0) } }
        v.ttl.withUnsafeBytes { d.append(contentsOf: $0) }
        v.dp.withUnsafeBytes { d.append(contentsOf: $0) }
        return d
    }

    static func model(_ key: String) -> URL? {
        guard let v = voice(key) else { return nil }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("my-voice.bin")
        do { try binary(v).write(to: url, options: .atomic) } catch { return nil }
        return url
    }
}
