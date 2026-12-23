import Foundation

/// Открытый каталог станций radio-browser.info. Наружу уходит только текст поиска и номер выбранной станции.
enum RadioCatalog {
    private static let hosts = ["de1.api.radio-browser.info", "fi1.api.radio-browser.info", "all.api.radio-browser.info"]

    struct Raw: Decodable {
        let stationuuid: String, name: String, url: String, url_resolved: String?
        let codec: String?, bitrate: Int?, country: String?, tags: String?, favicon: String?
    }

    static func decode(_ data: Data) throws -> [Station] {
        var seen = Set<String>()
        return try JSONDecoder().decode([Raw].self, from: data).compactMap { r in
            let link = (r.url_resolved?.isEmpty == false ? r.url_resolved! : r.url)
            let name = r.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty, link.lowercased().hasPrefix("http"), seen.insert(link).inserted else { return nil }
            return Station(id: r.stationuuid, name: name, url: link, codec: r.codec ?? "", bitrate: r.bitrate ?? 0,
                           country: r.country ?? "", tags: r.tags ?? "", icon: r.favicon ?? "")
        }
    }

    static func search(name: String, country: String, tag: String, order: String, minBitrate: Int, offset: Int) async throws -> [Station] {
        var q = [URLQueryItem(name: "hidebroken", value: "true"), URLQueryItem(name: "limit", value: "60"),
                 URLQueryItem(name: "offset", value: String(offset)), URLQueryItem(name: "order", value: order),
                 URLQueryItem(name: "reverse", value: order == "name" ? "false" : "true")]
        if !name.isEmpty { q.append(URLQueryItem(name: "name", value: name)) }
        if !country.isEmpty { q.append(URLQueryItem(name: "countrycode", value: country)) }
        if !tag.isEmpty { q.append(URLQueryItem(name: "tag", value: tag)) }
        if minBitrate > 0 { q.append(URLQueryItem(name: "bitrateMin", value: String(minBitrate))) }
        return try decode(try await get("/json/stations/search", q))
    }

    /// Каталог просит отмечать запуск станции: по этим отметкам строится популярность.
    static func countClick(_ id: String) async { _ = try? await get("/json/url/" + id, []) }

    private static func get(_ path: String, _ query: [URLQueryItem]) async throws -> Data {
        var last: Error = URLError(.cannotConnectToHost)
        for host in hosts {
            var c = URLComponents()
            c.scheme = "https"; c.host = host; c.path = path
            if !query.isEmpty { c.queryItems = query }
            guard let url = c.url else { continue }
            var r = URLRequest(url: url, timeoutInterval: 12)
            r.setValue("Chtets/2.0", forHTTPHeaderField: "User-Agent")
            do {
                let (data, response) = try await URLSession.shared.data(for: r)
                if (response as? HTTPURLResponse)?.statusCode == 200 { return data }
                last = URLError(.badServerResponse)
            } catch {
                if Task.isCancelled { throw CancellationError() }
                last = error
            }
        }
        throw last
    }

    /// Ссылки на списки .m3u и .pls превращает в адрес самого потока.
    static func resolve(_ text: String) async -> String {
        guard let url = URL(string: text), ["m3u", "pls"].contains(url.pathExtension.lowercased()),
              let (data, _) = try? await URLSession.shared.data(for: URLRequest(url: url, timeoutInterval: 10)) else { return text }
        return firstStream(in: String(decoding: data.prefix(20_000), as: UTF8.self)) ?? text
    }

    static func firstStream(in list: String) -> String? {
        for line in list.components(separatedBy: .newlines) {
            let t = line.trimmingCharacters(in: .whitespaces)
            let value = t.lowercased().hasPrefix("file") ? String(t.split(separator: "=", maxSplits: 1).last ?? "") : t
            if value.lowercased().hasPrefix("http") { return value }
        }
        return nil
    }
}

@MainActor
final class RadioStore: ObservableObject {
    @Published var favorites: [Station] { didSet { Stored.save(["s": favorites], "radioFavorites") } }
    @Published var recent: [Station] { didSet { Stored.save(["s": recent], "radioRecent") } }

    init() {
        favorites = Stored.load("radioFavorites", fallback: ["s": [Station]()])["s"] ?? []
        recent = Stored.load("radioRecent", fallback: ["s": [Station]()])["s"] ?? []
    }

    func isFavorite(_ s: Station) -> Bool { favorites.contains { $0.id == s.id } }
    func toggle(_ s: Station) {
        if isFavorite(s) { favorites.removeAll { $0.id == s.id } } else { favorites.append(s) }
    }
    func played(_ s: Station) {
        recent.removeAll { $0.id == s.id }
        recent.insert(s, at: 0)
        if recent.count > 30 { recent.removeLast(recent.count - 30) }
    }
}
