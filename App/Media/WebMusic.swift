import Foundation
import CryptoKit

/// Альбом или концерт из Архива Интернета. Песни загружаются, когда его открывают.
struct WebAlbum: Codable, Identifiable, Equatable, Hashable {
    var id: String
    var title: String
    var artist = ""
    var year = ""
    var cover: String { "https://archive.org/services/img/" + id }
    var page: String { "https://archive.org/details/" + id }
}

struct WebResult {
    var songs: [Track] = []
    var albums: [WebAlbum] = []
}

enum WebSource: String, CaseIterable, Identifiable {
    case audius, archive, incompetech, commons
    var id: String { rawValue }
    var title: String {
        switch self {
        case .audius: return "Audius"
        case .archive: return "Архив Интернета"
        case .incompetech: return "Incompetech"
        case .commons: return "Викисклад"
        }
    }
}

enum WebError: LocalizedError {
    case text(String)
    var errorDescription: String? { if case .text(let t) = self { return t }; return nil }
}

/// Поиск по открытым каталогам, где авторы сами разрешили слушать музыку. Наружу уходит только текст поиска.
enum WebMusic {
    // MARK: Общее

    /// Один и тот же адрес всегда даёт один номер, поэтому видно, что песня уже есть в медиатеке.
    static func uuid(_ text: String) -> UUID {
        let h = Array(SHA256.hash(data: Data(text.utf8)))
        return UUID(uuid: (h[0], h[1], h[2], h[3], h[4], h[5], h[6], h[7], h[8], h[9], h[10], h[11], h[12], h[13], h[14], h[15]))
    }

    static func make(_ source: WebSource, key: String, title: String, artist: String, album: String = "", number: Int = 0,
                     duration: Double, format: String, info: WebInfo) -> Track {
        Track(id: uuid(source.rawValue + ":" + key), title: title, artist: artist, album: album, number: number,
              file: "", format: format, duration: duration, web: info)
    }

    static func url(_ base: String, _ query: [(String, String)]) -> URL {
        var c = URLComponents(string: base)!
        c.queryItems = query.map { URLQueryItem(name: $0.0, value: $0.1) }
        // Плюс в запросе сервер понял бы как пробел.
        c.percentEncodedQuery = c.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return c.url!
    }

    /// Каталоги бесплатные и иногда перегружены, поэтому одна неудача ещё не ошибка.
    static func get(_ url: URL, tries: Int = 3, busy: String? = nil) async throws -> Data {
        var last: Error = URLError(.badServerResponse)
        for n in 0..<tries {
            if n > 0 { try await Task.sleep(nanoseconds: UInt64(n) * 1_200_000_000) }
            var r = URLRequest(url: url, timeoutInterval: 20)
            r.setValue("Tembr/2.2", forHTTPHeaderField: "User-Agent")
            do {
                let (data, response) = try await URLSession.shared.data(for: r)
                let code = (response as? HTTPURLResponse)?.statusCode ?? 0
                if code == 200 {
                    if let busy, String(decoding: data.prefix(300), as: UTF8.self).contains(busy) { continue }
                    return data
                }
                if code == 404 { throw WebError.text("По этой ссылке ничего нет.") }
            } catch {
                if Task.isCancelled { throw CancellationError() }
                if error is WebError { throw error }
                last = error
            }
        }
        throw last
    }

    /// Длина в каталогах бывает «215.3», «3:35» и «00:03:35».
    static func seconds(_ text: String) -> Double {
        text.split(separator: ":").reduce(0.0) { sum, part in sum * 60 + (Double(part) ?? 0) }
    }

    static func plain(_ html: String) -> String {
        var s = html.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        for (a, b) in [("&amp;", "&"), ("&quot;", "\""), ("&#039;", "'"), ("&#39;", "'"), ("&lt;", "<"), ("&gt;", ">"), ("&nbsp;", " ")] {
            s = s.replacingOccurrences(of: a, with: b)
        }
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func search(_ source: WebSource, _ text: String, page: Int) async throws -> WebResult {
        switch source {
        case .audius:
            let u = url("https://api.audius.co/v1/tracks/search", [("query", text), ("limit", "30"), ("offset", String(page * 30)), ("app_name", "Tembr")])
            return WebResult(songs: try audius(await get(u)))
        case .archive:
            return WebResult(albums: try archive(await get(archiveURL(text, page: page))))
        case .incompetech:
            guard page == 0 else { return WebResult() }
            return WebResult(songs: incompetech(try await pieces(), matching: text))
        case .commons:
            let u = url("https://commons.wikimedia.org/w/api.php", [
                ("action", "query"), ("generator", "search"), ("gsrsearch", "filetype:audio " + text), ("gsrnamespace", "6"),
                ("gsrlimit", "20"), ("gsroffset", String(page * 20)), ("prop", "imageinfo"), ("iiprop", "url|size|extmetadata|mime"),
                ("format", "json"), ("formatversion", "2")])
            return WebResult(songs: try commons(await get(u, tries: 4, busy: "too-busy")))
        }
    }

    /// Популярное за месяц. Пустой жанр означает все жанры.
    static func popular(genre: String) async throws -> [Track] {
        var q = [("time", "month"), ("limit", "40"), ("app_name", "Tembr")]
        if !genre.isEmpty { q.append(("genre", genre)) }
        return try audius(await get(url("https://api.audius.co/v1/tracks/trending", q)))
    }

    /// Сначала то, где слова запроса есть в названии или у автора; источники чередуются.
    static func merge(_ lists: [[Track]], query: String) -> [Track] {
        let words = query.lowercased().split(separator: " ").map(String.init)
        var mixed: [Track] = []
        let longest = lists.map(\.count).max() ?? 0
        for i in 0..<longest {
            for list in lists where i < list.count { mixed.append(list[i]) }
        }
        func matches(_ t: Track) -> Bool {
            let text = (t.title + " " + t.artist).lowercased()
            return words.allSatisfy { text.contains($0) }
        }
        return mixed.filter(matches) + mixed.filter { !matches($0) }
    }

    // MARK: Audius

    private struct AudiusList: Decodable { let data: [AudiusTrack]? }
    private struct AudiusOne: Decodable { let data: AudiusTrack? }
    private struct AudiusTrack: Decodable {
        struct User: Decodable { let name: String? }
        struct Access: Decodable { let stream: Bool?, download: Bool? }
        struct Art: Decodable {
            let small: String?, large: String?
            enum CodingKeys: String, CodingKey { case small = "150x150", large = "480x480" }
        }
        let id: String, title: String?, duration: Double?, user: User?, artwork: Art?, license: String?, permalink: String?
        let is_downloadable: Bool?, is_stream_gated: Bool?, is_download_gated: Bool?, is_available: Bool?, is_delete: Bool?, access: Access?

        var track: Track? {
            guard is_delete != true, is_available != false, is_stream_gated != true, access?.stream != false else { return nil }
            let base = "https://api.audius.co/v1/tracks/" + id
            let allowed = is_downloadable == true && is_download_gated != true && access?.download != false
            let info = WebInfo(source: WebSource.audius.title, stream: base + "/stream?app_name=Tembr",
                               download: allowed ? base + "/download?app_name=Tembr" : "",
                               cover: artwork?.large ?? artwork?.small ?? "", license: license ?? "",
                               page: "https://audius.co" + (permalink ?? ""))
            return WebMusic.make(.audius, key: id, title: WebMusic.plain(title ?? "Без названия"), artist: user?.name ?? "",
                                 duration: duration ?? 0, format: "MP3", info: info)
        }
    }
    static func audius(_ data: Data) throws -> [Track] {
        (try JSONDecoder().decode(AudiusList.self, from: data).data ?? []).compactMap(\.track)
    }

    // MARK: Архив Интернета

    /// Поля Архива бывают строкой, числом или списком.
    static func text(_ value: Any?) -> String {
        if let s = value as? String { return s }
        if let n = value as? NSNumber { return n.stringValue }
        if let a = value as? [Any] { return a.map { text($0) }.joined(separator: ", ") }
        return ""
    }

    /// Скобки, кавычки и двоеточия в запросе Архив считает командами, поэтому оставляем только слова.
    static func words(_ query: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(.whitespaces)
        return String(String.UnicodeScalarView(query.unicodeScalars.map { allowed.contains($0) ? $0 : " " }))
            .split(separator: " ").joined(separator: " ").lowercased()
    }

    static func archiveURL(_ query: String, page: Int) -> URL {
        let clean = words(query)
        let q = "(title:(\(clean)) OR creator:(\(clean)) OR subject:(\(clean))) AND mediatype:audio"
            + " AND (collection:netlabels OR collection:etree OR licenseurl:*creativecommons*)"
            + " AND -collection:(librivoxaudio OR podcasts OR audio_bookspoetry OR oldtimeradio OR stream_only OR audio_religion OR audio_news)"
            + " AND -access-restricted-item:true"
        return url("https://archive.org/advancedsearch.php", [
            ("q", q), ("fl[]", "identifier"), ("fl[]", "title"), ("fl[]", "creator"), ("fl[]", "year"),
            ("rows", "20"), ("page", String(page + 1)), ("sort[]", "downloads desc"), ("output", "json")])
    }

    static func archive(_ data: Data) throws -> [WebAlbum] {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let response = root["response"] as? [String: Any], let docs = response["docs"] as? [[String: Any]] else {
            throw URLError(.cannotParseResponse)
        }
        return docs.compactMap { d in
            let id = text(d["identifier"])
            guard !id.isEmpty else { return nil }
            let title = text(d["title"])
            return WebAlbum(id: id, title: title.isEmpty ? id : title, artist: text(d["creator"]), year: text(d["year"]))
        }
    }

    static func album(_ id: String) async throws -> (album: WebAlbum, songs: [Track]) {
        let safe = id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? id
        guard let u = URL(string: "https://archive.org/metadata/" + safe) else { throw URLError(.badURL) }
        return try archiveItem(await get(u), id: id)
    }

    static func archiveItem(_ data: Data, id: String) throws -> (album: WebAlbum, songs: [Track]) {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let files = root["files"] as? [[String: Any]] else { throw WebError.text("Этого альбома больше нет в Архиве.") }
        let meta = root["metadata"] as? [String: Any] ?? [:]
        let named = text(meta["title"])
        let album = WebAlbum(id: id, title: named.isEmpty ? id : named, artist: text(meta["creator"]), year: text(meta["year"]))

        func stem(_ name: String) -> String { (name as NSString).deletingPathExtension }
        func ext(_ name: String) -> String { (name as NSString).pathExtension.lowercased() }
        // Одну песню Архив хранит в нескольких форматах. Собираем их вместе по имени исходного файла.
        var order: [String] = []
        var groups: [String: [[String: Any]]] = [:]
        for f in files {
            let name = text(f["name"])
            guard ["mp3", "ogg", "flac", "wav", "m4a", "opus", "aif", "aiff"].contains(ext(name)), text(f["private"]) != "true" else { continue }
            let original = text(f["original"])
            let key = original.isEmpty || text(f["source"]) == "original" ? stem(name) : stem(original)
            if groups[key] == nil { order.append(key) }
            groups[key, default: []].append(f)
        }

        func rank(_ f: [String: Any]) -> Int {
            let name = text(f["name"])
            if name.lowercased().hasSuffix("_64kb.mp3") { return 5 }
            switch ext(name) {
            case "mp3": return text(f["source"]) == "original" ? 0 : 1
            case "ogg", "m4a", "opus": return 2
            case "flac": return 3
            default: return 4
            }
        }
        func link(_ f: [String: Any]) -> String {
            let path = (id + "/" + text(f["name"])).addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? ""
            return "https://archive.org/download/" + path.replacingOccurrences(of: ";", with: "%3B")
        }

        var songs: [Track] = []
        for key in order {
            let list = (groups[key] ?? []).sorted { rank($0) < rank($1) }
            guard let best = list.first else { continue }
            func value(_ field: String) -> String {
                for f in list { let v = text(f[field]); if !v.isEmpty { return v } }
                return ""
            }
            let loss = list.first { ["flac", "wav", "aif", "aiff"].contains(ext(text($0["name"]))) }
            let name = text(best["name"])
            let title = value("title")
            let artist = value("creator").isEmpty ? value("artist") : value("creator")
            let info = WebInfo(source: WebSource.archive.title, stream: link(best), download: link(best), lossless: loss.map(link) ?? "",
                               cover: album.cover, license: text(meta["licenseurl"]), page: album.page)
            let number = Int(value("track").prefix { $0.isNumber }) ?? 0
            songs.append(make(.archive, key: id + "/" + key, title: title.isEmpty ? (key as NSString).lastPathComponent : title,
                              artist: artist.isEmpty ? album.artist : artist, album: album.title, number: number,
                              duration: seconds(value("length")), format: ext(name).uppercased(), info: info))
        }
        if songs.allSatisfy({ $0.number > 0 }), Set(songs.map(\.number)).count == songs.count { songs.sort { $0.number < $1.number } }
        else { songs.sort { $0.web!.stream.localizedStandardCompare($1.web!.stream) == .orderedAscending } }
        return (album, songs)
    }

    // MARK: Incompetech

    private struct Piece: Decodable { let title: String, filename: String, length: String?, instruments: String?, feel: String?, description: String? }

    /// Каталог небольшой и отдаётся одним файлом, поэтому храним его неделю.
    private static func pieces() async throws -> Data {
        let cache = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("incompetech.json")
        let saved = try? Data(contentsOf: cache)
        let date = (try? FileManager.default.attributesOfItem(atPath: cache.path))?[.modificationDate] as? Date
        if let saved, let date, Date().timeIntervalSince(date) < 7 * 86_400 { return saved }
        guard let u = URL(string: "https://incompetech.com/music/royalty-free/pieces.json") else { throw URLError(.badURL) }
        do {
            let fresh = try await get(u, tries: 2)
            _ = try JSONDecoder().decode([Piece].self, from: fresh)
            try? fresh.write(to: cache, options: .atomic)
            return fresh
        } catch {
            if let saved { return saved }
            throw error
        }
    }

    static func incompetech(_ data: Data, matching query: String) -> [Track] {
        let words = query.lowercased().split(separator: " ").map(String.init)
        guard !words.isEmpty, let all = try? JSONDecoder().decode([Piece].self, from: data) else { return [] }
        let found = all.filter { p in
            let text = [p.title, p.feel ?? "", p.instruments ?? "", p.description ?? "", "Kevin MacLeod"].joined(separator: " ").lowercased()
            return words.allSatisfy { text.contains($0) }
        }
        return found.prefix(40).map { p in
            let name = p.filename.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? p.filename
            let link = "https://incompetech.com/music/royalty-free/mp3-royaltyfree/" + name
            let info = WebInfo(source: WebSource.incompetech.title, stream: link, download: link, license: "CC BY 4.0", page: "https://incompetech.com/music/royalty-free/music.html")
            return make(.incompetech, key: p.filename, title: p.title, artist: "Kevin MacLeod", duration: seconds(p.length ?? ""), format: "MP3", info: info)
        }
    }

    // MARK: Викисклад

    static func commons(_ data: Data) throws -> [Track] {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw URLError(.cannotParseResponse) }
        if root["error"] != nil { throw URLError(.badServerResponse) }
        let pages = (root["query"] as? [String: Any])?["pages"] as? [[String: Any]] ?? []
        let sorted = pages.sorted { ($0["index"] as? Int ?? 0) < ($1["index"] as? Int ?? 0) }
        return sorted.compactMap { p in
            guard let i = (p["imageinfo"] as? [[String: Any]])?.first else { return nil }
            let link = text(i["url"]).components(separatedBy: "?")[0]
            let ext = (link as NSString).pathExtension.lowercased()
            let duration = (i["duration"] as? NSNumber)?.doubleValue ?? 0
            // Короткие файлы там почти всегда произношение слов, а не музыка.
            guard MusicLibrary.extensions.contains(ext), duration >= 30 else { return nil }
            let meta = i["extmetadata"] as? [String: Any] ?? [:]
            func field(_ name: String) -> String { plain(text((meta[name] as? [String: Any])?["value"])) }
            var title = text(p["title"])
            if let colon = title.firstIndex(of: ":") { title = String(title[title.index(after: colon)...]) }
            title = (title as NSString).deletingPathExtension
            let info = WebInfo(source: WebSource.commons.title, stream: link, download: link, license: field("LicenseShortName"), page: text(i["descriptionurl"]))
            return make(.commons, key: link, title: title, artist: String(field("Artist").prefix(80)), duration: duration, format: ext.uppercased(), info: info)
        }
    }

    // MARK: Песня одним запросом

    /// Викисклад ограничивает частоту запросов, а плеер делает их несколько подряд. Такую песню берём целиком.
    static func needsWholeFile(_ t: Track) -> Bool { t.web?.source == WebSource.commons.title }

    static func cacheFile(_ t: Track) -> URL {
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("WebSongs", isDirectory: true)
        return dir.appendingPathComponent(t.id.uuidString + "." + t.format.lowercased())
    }

    /// Сервер просит подождать: сколько секунд, он пишет в ответе.
    static func pause(_ response: HTTPURLResponse?, attempt: Int) -> Double {
        let asked: Double = Double(response?.value(forHTTPHeaderField: "Retry-After") ?? "") ?? 0
        return min(max(asked, Double(attempt) * 1.5), 15)
    }

    static func fetchWhole(_ t: Track) async throws -> URL {
        let target = cacheFile(t)
        if FileManager.default.fileExists(atPath: target.path) { return target }
        guard let link = URL(string: t.web?.stream ?? "") else { throw URLError(.badURL) }
        var r = URLRequest(url: link, timeoutInterval: 30)
        r.setValue("Tembr/2.2", forHTTPHeaderField: "User-Agent")
        for attempt in 1...5 {
            let (file, response) = try await URLSession.shared.download(for: r)
            let http = response as? HTTPURLResponse
            if http?.statusCode == 200 {
                let dir = target.deletingLastPathComponent()
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                try? FileManager.default.removeItem(at: target)
                try FileManager.default.moveItem(at: file, to: target)
                trim(dir)
                return target
            }
            try? FileManager.default.removeItem(at: file)
            guard http?.statusCode == 429 || http?.statusCode == 503 else { break }
            try await Task.sleep(nanoseconds: UInt64(pause(http, attempt: attempt) * 1_000_000_000))
        }
        throw URLError(.badServerResponse)
    }

    /// Держим не больше 30 последних песен.
    private static func trim(_ dir: URL) {
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        func date(_ u: URL) -> Date { (try? u.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast }
        for old in files.sorted(by: { date($0) > date($1) }).dropFirst(30) { try? FileManager.default.removeItem(at: old) }
    }

    // MARK: Ссылки

    enum Link { case song(Track), album(String) }

    static func isLink(_ text: String) -> Bool {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return (t.hasPrefix("http://") || t.hasPrefix("https://")) && URL(string: t)?.host != nil
    }

    static func open(_ raw: String) async throws -> Link {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let link = URL(string: text), let host = link.host?.lowercased() else { throw WebError.text("Это не похоже на ссылку.") }
        let parts = link.pathComponents.filter { $0 != "/" }
        if host.hasSuffix("archive.org"), parts.count == 2, ["details", "metadata", "embed", "download"].contains(parts[0]) { return .album(parts[1]) }
        if host == "audius.co" || host == "www.audius.co" {
            let u = url("https://api.audius.co/v1/resolve", [("url", text), ("app_name", "Tembr")])
            guard let one = try? JSONDecoder().decode(AudiusOne.self, from: await get(u, tries: 2)), let t = one.data?.track else {
                throw WebError.text("По этой ссылке Audius нет открытой песни.")
            }
            return .song(t)
        }
        var ext = link.pathExtension.lowercased()
        if !MusicLibrary.extensions.contains(ext) {
            // Расширения в ссылке нет: спрашиваем у сервера, звук ли это.
            var r = URLRequest(url: link, timeoutInterval: 15)
            r.httpMethod = "HEAD"
            let type = (try? await URLSession.shared.data(for: r))?.1.mimeType?.lowercased() ?? ""
            guard type.hasPrefix("audio/") || type == "application/ogg" else {
                throw WebError.text("Здесь нет открытого аудиофайла. Подойдёт прямая ссылка на MP3, FLAC и другие файлы, страница Audius или archive.org. YouTube, Spotify, ВКонтакте и Яндекс Музыка скачивать песни не разрешают.")
            }
            ext = ["audio/flac": "flac", "audio/x-flac": "flac", "audio/ogg": "ogg", "application/ogg": "ogg", "audio/wav": "wav", "audio/x-wav": "wav",
                   "audio/mp4": "m4a", "audio/x-m4a": "m4a", "audio/aac": "aac"][type] ?? "mp3"
        }
        let name = (link.lastPathComponent as NSString).deletingPathExtension
        let info = WebInfo(source: host, stream: text, download: text, page: text)
        return .song(Track(id: uuid("link:" + text), title: name.isEmpty ? host : name, file: "", format: ext.uppercased(), web: info))
    }
}
