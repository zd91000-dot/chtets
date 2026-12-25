import Foundation

enum VideoSource: String, CaseIterable, Identifiable {
    case peertube, archive, nasa
    var id: String { rawValue }
    var title: String {
        switch self {
        case .peertube: return "PeerTube"
        case .archive: return "Архив Интернета"
        case .nasa: return "NASA"
        }
    }
}

/// Найденное видео. Адреса файлов узнаём, только когда его открывают.
struct WebVideoItem: Codable, Identifiable, Equatable, Hashable {
    var source: String
    var key: String
    var title: String
    var author = ""
    var year = ""
    var duration = 0.0
    var cover = ""
    var page = ""
    var about = ""
    var category = ""
    var tags: [String] = []
    var views = 0
    var published = ""
    var id: String { source + ":" + key }
    /// Полная дата, а если каталог знает только год, то год.
    var date: String { VideoDate.text(published).isEmpty ? year : published }
    var dateText: String { VideoDate.text(date) }
}

/// Открытые видеокаталоги. Наружу уходит только текст поиска.
enum WebVideo {
    static func search(_ source: VideoSource, _ text: String, language: String = "", page: Int) async throws -> [WebVideoItem] {
        switch source {
        case .peertube: return try await sepia([("search", text), ("sort", "-match")] + (language.isEmpty ? [] : [("languageOneOf[]", language)]), page: page)
        case .archive:
            let clean = WebMusic.words(text)
            guard !clean.isEmpty else { return [] }
            return try await archive("(title:(\(clean)) OR subject:(\(clean)) OR creator:(\(clean)))" + VideoLanguage.clause(language), page: page)
        case .nasa:
            guard language.isEmpty || language == "en" else { return [] }
            let u = WebMusic.url("https://images-api.nasa.gov/search", [("q", text), ("media_type", "video"), ("page_size", "30"), ("page", String(page + 1))])
            return try nasa(await WebMusic.get(u))
        }
    }

    static func shelf(_ id: String, sort: VideoSort = .popular, language: String = "", page: Int) async throws -> [WebVideoItem] {
        guard let c = VideoCategory.find(id) else { return [] }
        let order = c.sorts.contains(sort) ? sort : .popular
        var list: [WebVideoItem]
        if c.tube > 0 { list = try await sepia(tubeQuery(c.tube, order, language), page: page) }
        else if !c.nasa.isEmpty {
            guard language.isEmpty || language == "en" else { return [] }
            var q = [("q", c.nasa), ("media_type", "video"), ("page_size", "30"), ("page", String(page + 1))]
            if order == .new { q.append(("year_start", String(Calendar.current.component(.year, from: Date()) - 2))) }
            list = try nasa(await WebMusic.get(WebMusic.url("https://images-api.nasa.gov/search", q)))
            if order == .new { list.sort { $0.published > $1.published } }
        } else { list = try await archive("(" + c.archive + ")" + VideoLanguage.clause(language), sort: order, page: page) }
        for i in list.indices { list[i].category = id }
        return list
    }

    /// Только видео с открытой лицензией: без этого в популярное попадают чужие фильмы и клипы.
    static func tubeQuery(_ category: Int, _ sort: VideoSort, _ language: String) -> [(String, String)] {
        var q = [("categoryOneOf[]", String(category)), ("sort", sort.tube)]
        for n in 1...7 { q.append(("licenceOneOf[]", String(n))) }
        if !language.isEmpty { q.append(("languageOneOf[]", language)) }
        return q
    }

    // MARK: PeerTube

    private static func sepia(_ query: [(String, String)], page: Int) async throws -> [WebVideoItem] {
        let language = query.first { $0.0 == "languageOneOf[]" }?.1 ?? ""
        // Среди «русских» до двух третей роликов на других языках, поэтому берём с запасом.
        let count = ["ru", "uk"].contains(language) ? 80 : 24
        let q = query + [("start", String(page * count)), ("count", String(count)), ("nsfw", "false"), ("isLive", "false")]
        return try peertube(await WebMusic.get(WebMusic.url("https://sepiasearch.org/api/v1/search/videos", q))).filter { VideoLanguage.fits($0, language) }
    }

    private struct TubeList: Decodable { let data: [TubeItem] }
    private struct TubeItem: Decodable {
        struct Person: Decodable { let displayName: String?, host: String? }
        let uuid: String, name: String?, duration: Double?, url: String?, thumbnailUrl: String?, isLive: Bool?, nsfw: Bool?
        let channel: Person?, account: Person?, description: String?
        struct Kind: Decodable { let id: Int? }
        let category: Kind?, tags: [String]?, views: Int?, publishedAt: String?
    }
    static func peertube(_ data: Data) throws -> [WebVideoItem] {
        try JSONDecoder().decode(TubeList.self, from: data).data.compactMap { v in
            guard v.isLive != true, v.nsfw != true, let page = v.url, let host = URL(string: page)?.host else { return nil }
            return WebVideoItem(source: VideoSource.peertube.rawValue, key: host + "/" + v.uuid, title: v.name ?? "Без названия",
                                author: v.channel?.displayName ?? v.account?.displayName ?? host, duration: v.duration ?? 0,
                                cover: v.thumbnailUrl ?? "", page: page, about: WebMusic.plain(v.description ?? ""),
                                category: VideoCategory.all.first { $0.tube > 0 && $0.tube == v.category?.id }?.id ?? "",
                                tags: v.tags ?? [], views: v.views ?? 0, published: v.publishedAt ?? "")
        }
    }

    private struct Tube: Decodable {
        struct Resolution: Decodable { let id: Int?, label: String? }
        struct File: Decodable { let resolution: Resolution?, size: Double?, fileUrl: String?, fileDownloadUrl: String?, hasAudio: Bool?, hasVideo: Bool? }
        struct List: Decodable { let playlistUrl: String?, files: [File]? }
        struct Label: Decodable { let label: String? }
        let uuid: String, name: String?, duration: Double?, downloadEnabled: Bool?, files: [File]?, streamingPlaylists: [List]?
        let publishedAt: String?, originallyPublishedAt: String?
        let licence: Label?, channel: TubeItem.Person?, previewPath: String?, thumbnailPath: String?, description: String?, isLive: Bool?
    }
    static func peertubeVideo(_ data: Data, host: String, item: WebVideoItem?) throws -> Video {
        let v = try JSONDecoder().decode(Tube.self, from: data)
        let allowed = v.downloadEnabled ?? true
        var list: [VideoVariant] = []
        if let auto = v.streamingPlaylists?.first?.playlistUrl {
            list.append(VideoVariant(height: 0, label: "Авто", url: auto, isAdaptive: true))
        }
        let files = (v.files ?? []) + (v.streamingPlaylists ?? []).flatMap { $0.files ?? [] }
        var seen = Set<Int>()
        for f in files {
            // Файлы без звука или без картинки годятся только для потока «Авто».
            guard let h = f.resolution?.id, h > 0, f.hasAudio != false, f.hasVideo != false, let url = f.fileUrl, seen.insert(h).inserted else { continue }
            list.append(VideoVariant(height: h, label: "\(h)p", url: url, size: f.size ?? 0, download: allowed ? f.fileDownloadUrl ?? url : ""))
        }
        guard !list.isEmpty else { throw WebError.text("У этого видео нет открытых файлов.") }
        list.sort { ($0.isAdaptive ? Int.max : $0.height) > ($1.isAdaptive ? Int.max : $1.height) }
        let path = v.previewPath ?? v.thumbnailPath ?? ""
        let cover = path.isEmpty ? item?.cover ?? "" : "https://" + host + path
        let page = item?.page ?? "https://\(host)/videos/watch/\(v.uuid)"
        let info = WebInfo(source: VideoSource.peertube.title, stream: list[0].url, cover: cover, license: v.licence?.label ?? "", page: page)
        return Video(id: WebMusic.uuid("peertube:" + v.uuid), title: v.name ?? item?.title ?? "Видео", author: v.channel?.displayName ?? item?.author ?? host,
                     format: "MP4", duration: v.duration ?? 0, height: list.map(\.height).max() ?? 0,
                     published: v.originallyPublishedAt ?? v.publishedAt ?? item?.published, web: info, variants: list)
    }

    // MARK: Архив Интернета

    /// Только разделы, которые отбирают хранители Архива, и только старое кино. Сериалы целыми сезонами загружают без спроса. В общих загрузках попадаются современные фильмы с выдуманной лицензией.
    static let archiveShelves = "feature_films OR animationandcartoons OR classic_cartoons OR silent_films OR short_films OR prelinger"

    static func archiveURL(_ query: String, sort: VideoSort = .popular, page: Int) -> URL {
        WebMusic.url("https://archive.org/advancedsearch.php", [
            ("q", query + " AND mediatype:movies AND collection:(\(archiveShelves)) AND (year:[1890 TO 1965] OR collection:prelinger) AND -access-restricted-item:true AND -collection:stream_only AND -title:season"),
            ("fl[]", "identifier"), ("fl[]", "title"), ("fl[]", "creator"), ("fl[]", "year"), ("fl[]", "subject"),
            ("rows", "24"), ("page", String(page + 1)), ("sort[]", sort.archive), ("output", "json")])
    }
    private static func archive(_ query: String, sort: VideoSort = .popular, page: Int) async throws -> [WebVideoItem] {
        let data = try await WebMusic.get(archiveURL(query, sort: sort, page: page))
        let topics = subjects(data)
        return try WebMusic.archive(data).map { a in
            WebVideoItem(source: VideoSource.archive.rawValue, key: a.id, title: a.title, author: a.artist, year: a.year, cover: a.cover, page: a.page, tags: topics[a.id] ?? [])
        }
    }

    /// Темы записей Архива: приходят списком или одной строкой через точку с запятой.
    static func subjects(_ data: Data) -> [String: [String]] {
        let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        let docs = (root?["response"] as? [String: Any])?["docs"] as? [[String: Any]] ?? []
        var out: [String: [String]] = [:]
        for d in docs {
            let raw = d["subject"] as? [String] ?? (d["subject"] as? String).map { $0.components(separatedBy: ";") } ?? []
            out[WebMusic.text(d["identifier"])] = raw.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        }
        return out
    }

    static func archiveItem(_ data: Data, id: String) throws -> [Video] {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let files = root["files"] as? [[String: Any]] else { throw WebError.text("Этого видео больше нет в Архиве.") }
        let meta = root["metadata"] as? [String: Any] ?? [:]
        let text = WebMusic.text
        let title = text(meta["title"]).isEmpty ? id : text(meta["title"])
        let author = text(meta["creator"])
        func ext(_ n: String) -> String { (n as NSString).pathExtension.lowercased() }
        func stem(_ n: String) -> String { (n as NSString).deletingPathExtension }
        func link(_ n: String) -> String {
            "https://archive.org/download/" + ((id + "/" + n).addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? "").replacingOccurrences(of: ";", with: "%3B")
        }
        var order: [String] = []
        var groups: [String: [[String: Any]]] = [:]
        var subs: [String] = []
        for f in files where text(f["private"]) != "true" {
            let name = text(f["name"])
            if ["srt", "vtt"].contains(ext(name)) { subs.append(name) }
            guard ["mp4", "mkv", "avi", "mov", "webm", "ogv", "mpg", "mpeg", "m4v", "wmv", "flv"].contains(ext(name)) else { continue }
            let original = text(f["original"])
            // Производный файл может ссылаться на картинку или субтитры, тогда группируем по его собственному имени.
            let key = VideoLibrary.extensions.contains(ext(original)) && text(f["source"]) != "original" ? stem(original) : stem(name)
            if groups[key] == nil { order.append(key) }
            groups[key, default: []].append(f)
        }
        var result: [Video] = []
        for key in order {
            var list: [VideoVariant] = []
            var length = 0.0
            for f in groups[key] ?? [] {
                let name = text(f["name"])
                let height = Int(text(f["height"])) ?? 0
                let size = Double(text(f["size"])) ?? 0
                length = max(length, WebMusic.seconds(text(f["length"])))
                let label = (height > 0 ? "\(height)p " : "") + ext(name).uppercased()
                list.append(VideoVariant(height: height, label: label, url: link(name), size: size, download: link(name)))
            }
            // При равной высоте кадра MP4 удобнее: он меньше и быстрее перематывается.
            func rank(_ v: VideoVariant) -> Int { v.url.lowercased().hasSuffix(".mp4") ? 0 : 1 }
            list.sort { $0.height != $1.height ? $0.height > $1.height : rank($0) < rank($1) }
            guard let best = list.first else { continue }
            let episode = (key as NSString).lastPathComponent
            let own = subs.filter { stem($0).hasPrefix(key) }.map(link)
            let info = WebInfo(source: VideoSource.archive.title, stream: best.url, cover: "https://archive.org/services/img/" + id,
                               license: text(meta["licenseurl"]), page: "https://archive.org/details/" + id)
            result.append(Video(id: WebMusic.uuid("archive:" + id + "/" + key), title: order.count > 1 ? episode : title, author: author.isEmpty ? title : author,
                                format: ext(best.url).uppercased(), duration: length, height: best.height,
                                published: VideoDate.text(text(meta["date"])).isEmpty ? text(meta["year"]) : text(meta["date"]), web: info, variants: list,
                                subtitleLinks: own.isEmpty ? nil : own))
        }
        guard !result.isEmpty else { throw WebError.text("В этой записи Архива нет открытых видео.") }
        return result.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    // MARK: NASA

    static func nasa(_ data: Data) throws -> [WebVideoItem] {
        let root = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        let items = (root?["collection"] as? [String: Any])?["items"] as? [[String: Any]] ?? []
        return items.compactMap { i in
            guard let d = (i["data"] as? [[String: Any]])?.first, let id = d["nasa_id"] as? String else { return nil }
            let links = (i["links"] as? [[String: Any]] ?? []).compactMap { $0["href"] as? String }.filter { $0.lowercased().hasSuffix(".jpg") }
            let cover = links.first { $0.contains("~medium") || $0.contains("~small") } ?? links.first ?? ""
            let year = String(((d["date_created"] as? String) ?? "").prefix(4))
            return WebVideoItem(source: VideoSource.nasa.rawValue, key: id, title: d["title"] as? String ?? id, author: "NASA", year: year,
                                cover: clean(cover), page: "https://images.nasa.gov/details/" + escape(id), about: d["description"] as? String ?? "", category: "space",
                                tags: d["keywords"] as? [String] ?? [], published: d["date_created"] as? String ?? "")
        }
    }

    private static func escape(_ s: String) -> String { s.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? s }
    /// NASA отдаёт адреса с пробелами и без шифрования.
    private static func clean(_ link: String) -> String {
        let secure = link.hasPrefix("http://") ? "https://" + link.dropFirst(7) : link
        guard secure.hasPrefix("https://"), !secure.contains("%") else { return secure }
        return "https://" + escape(String(secure.dropFirst(8)))
    }

    static func nasaVideo(_ data: Data, item: WebVideoItem) throws -> Video {
        let links = (try JSONSerialization.jsonObject(with: data) as? [String] ?? []).map(clean)
        // Точный размер кадра NASA не сообщает, только ступень качества.
        let steps: [(String, Int, String)] = [("~orig", 2160, "Исходное"), ("~large", 1080, "Высокое"), ("~medium", 720, "Среднее"), ("~small", 480, "Низкое"), ("~mobile", 360, "Для телефона")]
        var list: [VideoVariant] = []
        for (mark, height, label) in steps {
            guard let u = links.first(where: { $0.contains(mark + ".") && ["mp4", "mov", "m4v"].contains(($0 as NSString).pathExtension.lowercased()) }) else { continue }
            list.append(VideoVariant(height: height, label: label, url: u, download: u))
        }
        guard let first = list.first else { throw WebError.text("У этого видео нет открытых файлов.") }
        let subs = links.filter { ["srt", "vtt"].contains(($0 as NSString).pathExtension.lowercased()) }
        let info = WebInfo(source: VideoSource.nasa.title, stream: first.url, cover: item.cover, license: "", page: item.page)
        return Video(id: WebMusic.uuid("nasa:" + item.key), title: item.title, author: item.author, format: "MP4", duration: item.duration,
                     published: item.date, web: info, variants: list, subtitleLinks: subs.isEmpty ? nil : Array(subs.prefix(1)))
    }

    // MARK: Открытие

    static func open(_ item: WebVideoItem) async throws -> [Video] {
        switch VideoSource(rawValue: item.source) {
        case .peertube:
            let parts = item.key.components(separatedBy: "/")
            return [try await tube(host: parts[0], id: parts[parts.count - 1], item: item)]
        case .archive:
            guard let u = URL(string: "https://archive.org/metadata/" + escape(item.key)) else { throw URLError(.badURL) }
            return try archiveItem(await WebMusic.get(u), id: item.key)
        case .nasa:
            guard let u = URL(string: "https://images-api.nasa.gov/asset/" + escape(item.key)) else { throw URLError(.badURL) }
            let root = try JSONSerialization.jsonObject(with: await WebMusic.get(u)) as? [String: Any]
            let items = (root?["collection"] as? [String: Any])?["items"] as? [[String: Any]] ?? []
            let links = items.compactMap { $0["href"] as? String }
            return [try nasaVideo(JSONSerialization.data(withJSONObject: links), item: item)]
        case nil: throw URLError(.unsupportedURL)
        }
    }

    private static func tube(host: String, id: String, item: WebVideoItem?) async throws -> Video {
        guard let u = URL(string: "https://\(host)/api/v1/videos/\(escape(id))") else { throw URLError(.badURL) }
        return try peertubeVideo(await WebMusic.get(u, tries: 2), host: host, item: item)
    }

    static func open(link raw: String) async throws -> [Video] {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let link = URL(string: text), let host = link.host?.lowercased() else { throw WebError.text("Это не похоже на ссылку.") }
        let parts = link.pathComponents.filter { $0 != "/" }
        if host.hasSuffix("archive.org"), parts.count == 2, ["details", "metadata", "embed"].contains(parts[0]) {
            return try await open(WebVideoItem(source: VideoSource.archive.rawValue, key: parts[1], title: ""))
        }
        let ext = link.pathExtension.lowercased()
        var good = VideoLibrary.extensions.contains(ext) || ["m3u8", "mpd"].contains(ext)
        if !good, let id = parts.last, parts.first == "w" || (parts.count == 3 && parts[0] == "videos" && parts[1] == "watch"),
           let v = try? await tube(host: host, id: id, item: nil) { return [v] }
        if !good {
            var r = URLRequest(url: link, timeoutInterval: 15)
            r.httpMethod = "HEAD"
            let type = (try? await URLSession.shared.data(for: r))?.1.mimeType?.lowercased() ?? ""
            good = type.hasPrefix("video/") || type.contains("mpegurl") || type == "application/dash+xml"
        }
        guard good else {
            throw WebError.text("Здесь нет открытого видеофайла. Подойдёт прямая ссылка на видео или поток .m3u8, страница PeerTube или archive.org. YouTube, VK Видео, RuTube и онлайн-кинотеатры смотреть через другие программы не разрешают.")
        }
        let live = ["m3u8", "mpd"].contains(ext)
        let name = (link.lastPathComponent as NSString).deletingPathExtension
        let one = VideoVariant(height: 0, label: live ? "Поток" : "Исходное", url: text, download: live ? "" : text)
        return [Video(id: WebMusic.uuid("link:" + text), title: name.isEmpty ? host : name, author: host, format: ext.uppercased(),
                      web: WebInfo(source: host, stream: text, page: text), variants: [one])]
    }

    /// Вариант для скачивания и «билет» для загрузчика.
    static func ticket(_ v: Video, limit: Int, chosen: VideoVariant? = nil) -> Track? {
        let list = (v.variants ?? []).filter { !$0.download.isEmpty }
        guard let one = chosen ?? Cinema.choose(list, limit: limit), !one.download.isEmpty, var web = v.web else { return nil }
        web.download = one.download
        let ext = (URL(string: one.url)?.pathExtension ?? "").uppercased()
        web.published = v.published
        return Track(id: v.id, title: v.title, artist: v.author, file: "", format: ext.isEmpty ? "MP4" : ext, duration: v.duration, web: web)
    }
}
