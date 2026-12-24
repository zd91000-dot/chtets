import XCTest
import Network
@testable import BookVoice

/// Крошечный сервер внутри теста: загрузка и воспроизведение проверяются без внешнего интернета.
final class MiniServer {
    private let listener: NWListener
    private(set) var port: UInt16 = 0

    init(files: [String: Data]) throws {
        listener = try NWListener(using: .tcp, on: .any)
        listener.newConnectionHandler = { c in
            c.start(queue: .global())
            MiniServer.serve(c, files)
        }
        let ready = DispatchSemaphore(value: 0)
        listener.stateUpdateHandler = { s in if case .ready = s { ready.signal() } }
        listener.start(queue: .global())
        _ = ready.wait(timeout: .now() + 10)
        port = listener.port?.rawValue ?? 0
    }

    func stop() { listener.cancel() }
    func link(_ name: String) -> String { "http://127.0.0.1:\(port)/\(name)" }

    private static let lock = NSLock()
    private static var asked: [String: Int] = [:]
    /// Первые два запроса такой сервер отклоняет, как это делает перегруженный Викисклад.
    private static func isBusy(_ name: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        asked[name, default: 0] += 1
        return asked[name]! <= 2
    }

    private static func type(_ name: String) -> String {
        if name.hasSuffix("flac") { return "audio/flac" }
        return name.hasSuffix("mp4") ? "video/mp4" : "audio/mpeg"
    }

    private static func serve(_ c: NWConnection, _ files: [String: Data]) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { data, _, _, _ in
            let text = String(decoding: data ?? Data(), as: UTF8.self)
            let lines: [String] = text.components(separatedBy: "\r\n")
            let first: [String] = lines[0].components(separatedBy: " ")
            let name: String = first.count > 1 ? String(first[1].dropFirst()) : ""
            var head = "HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
            var body = Data()
            if name.hasPrefix("busy"), MiniServer.isBusy(name) {
                head = "HTTP/1.1 429 Too Many Requests\r\nRetry-After: 1\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
                c.send(content: Data(head.utf8), contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in })
                return
            }
            if let file = files[name] {
                var from = 0
                if let range = lines.first(where: { $0.lowercased().hasPrefix("range: bytes=") }) {
                    let digits: String = String(range.dropFirst(13).prefix { $0.isNumber })
                    from = min(Int(digits) ?? 0, file.count)
                }
                body = file.subdata(in: from..<file.count)
                let status: String = from > 0 ? "206 Partial Content" : "200 OK"
                head = "HTTP/1.1 \(status)\r\nContent-Type: \(MiniServer.type(name))\r\nAccept-Ranges: bytes\r\nContent-Length: \(body.count)\r\n"
                if from > 0 { head += "Content-Range: bytes \(from)-\(file.count - 1)/\(file.count)\r\n" }
                head += "Connection: close\r\n\r\n"
            }
            var answer = Data(head.utf8)
            if first[0] != "HEAD" { answer.append(body) }
            c.send(content: answer, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in
                DispatchQueue.global().asyncAfter(deadline: .now() + 5) { c.cancel() }
            })
        }
    }
}

@MainActor
final class WebMusicTests: XCTestCase {
    private var root = FileManager.default.temporaryDirectory

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    }

    private func audio(_ ext: String, long: Bool) throws -> Data {
        let dir = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "Audio", withExtension: nil))
        let all = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
        let file = try XCTUnwrap(all.first { $0.pathExtension == ext && $0.lastPathComponent.hasPrefix("long") == long })
        return try Data(contentsOf: file)
    }

    private func online(_ link: String, _ title: String, download: Bool = true) -> Track {
        let info = WebInfo(source: "Тест", stream: link, download: download ? link : "")
        return Track(id: WebMusic.uuid(link), title: title, artist: "Автор", file: "", format: "MP3", duration: 4, web: info)
    }

    // MARK: Разбор ответов каталогов

    func testAudius() throws {
        let json = #"{"data":[{"id":"A1","title":"Песня &amp; ночь","duration":76,"is_downloadable":true,"license":null,"permalink":"/a/b","user":{"name":"Маша"},"artwork":{"150x150":"https://x/1.jpg","480x480":"https://x/4.jpg"}},{"id":"B2","title":"Только слушать","duration":10,"is_downloadable":false,"user":{"name":"Б"}},{"id":"C3","title":"Платная","duration":10,"is_stream_gated":true}]}"#
        let s = try WebMusic.audius(Data(json.utf8))
        XCTAssertEqual(s.map(\.title), ["Песня & ночь", "Только слушать"])
        XCTAssertEqual(s[0].web?.cover, "https://x/4.jpg")
        XCTAssertTrue(Downloads.canDownload(s[0]))
        XCTAssertFalse(Downloads.canDownload(s[1]))
        XCTAssertTrue(s[0].isOnline)
        XCTAssertEqual(try WebMusic.audius(Data(json.utf8))[0].id, s[0].id)
    }

    func testArchive() throws {
        let list = #"{"response":{"docs":[{"identifier":"x1","title":["Альбом"],"creator":["А","Б"],"year":2010},{"identifier":"x2"}]}}"#
        let a = try WebMusic.archive(Data(list.utf8))
        XCTAssertEqual(a.map(\.title), ["Альбом", "x2"])
        XCTAssertEqual(a[0].artist, "А, Б")
        XCTAssertEqual(a[0].year, "2010")
        let item = #"{"metadata":{"title":"Диск","creator":"Группа"},"files":[{"name":"02 b.flac","source":"original","track":"2/9","title":"Вторая","length":"61.5"},{"name":"02 b.mp3","source":"derivative","original":"02 b.flac"},{"name":"01 a.mp3","source":"original","track":"1","title":"Первая","length":"3:05"},{"name":"01 a_64kb.mp3","source":"derivative","original":"01 a.mp3"},{"name":"01 a.ogg","source":"derivative","original":"01 a.mp3"},{"name":"cover.jpg","source":"original"}]}"#
        let (album, songs) = try WebMusic.archiveItem(Data(item.utf8), id: "disk1")
        XCTAssertEqual(album.title, "Диск")
        XCTAssertEqual(songs.map(\.title), ["Первая", "Вторая"])
        XCTAssertEqual(songs.map(\.duration), [185, 61.5])
        XCTAssertEqual(songs[0].web?.stream, "https://archive.org/download/disk1/01%20a.mp3")
        XCTAssertEqual(songs[1].web?.stream, "https://archive.org/download/disk1/02%20b.mp3")
        XCTAssertEqual(Downloads.address(songs[1], lossless: true)?.absoluteString, "https://archive.org/download/disk1/02%20b.flac")
        XCTAssertEqual(Downloads.address(songs[0], lossless: true)?.pathExtension, "mp3")
        XCTAssertEqual(songs[0].artist, "Группа")
        // Знаки, которые Архив считает командами, в запрос не попадают.
        let q = WebMusic.archiveURL("a:b (c) \"d\"", page: 0).absoluteString.removingPercentEncoding ?? ""
        XCTAssertTrue(q.contains("title:(a b c d)"), q)
    }

    func testIncompetechAndCommons() throws {
        let pieces = #"[{"title":"Sergio's Dustbin","filename":"Sergio's Dustbin.mp3","length":"00:02:31","feel":"Bright","instruments":"Tuba"},{"title":"Other","filename":"Other.mp3","length":null}]"#
        let s = WebMusic.incompetech(Data(pieces.utf8), matching: "TUBA bright")
        XCTAssertEqual(s.map(\.title), ["Sergio's Dustbin"])
        XCTAssertEqual(s[0].duration, 151)
        XCTAssertNotNil(URL(string: s[0].web?.stream ?? ""))
        let wiki = #"{"query":{"pages":[{"title":"File:Два.ogg","index":2,"imageinfo":[{"url":"https://u/b/%D0%94.ogg?utm=1","duration":100,"extmetadata":{"Artist":{"value":"<a href='x'>Иван</a>"},"LicenseShortName":{"value":"CC0"}}}]},{"title":"File:Раз.ogg","index":1,"imageinfo":[{"url":"https://u/a.ogg","duration":275.2}]},{"title":"File:Слово.ogg","index":3,"imageinfo":[{"url":"https://u/c.ogg","duration":1.2}]}]}}"#
        let w = try WebMusic.commons(Data(wiki.utf8))
        XCTAssertEqual(w.map(\.title), ["Раз", "Два"])
        XCTAssertEqual(w[1].artist, "Иван")
        XCTAssertEqual(w[1].web?.stream, "https://u/b/%D0%94.ogg")
        XCTAssertThrowsError(try WebMusic.commons(Data(#"{"error":{"code":"x"}}"#.utf8)))
    }

    func testMergeAndLinks() async throws {
        let a = [online("http://a/1", "Дождь"), online("http://a/2", "Moonlight Sonata")]
        let b = [online("http://b/1", "Ветер")]
        XCTAssertEqual(WebMusic.merge([a, b], query: "sonata").map(\.title), ["Moonlight Sonata", "Дождь", "Ветер"])
        XCTAssertTrue(WebMusic.isLink(" https://site.org/a.mp3 "))
        XCTAssertFalse(WebMusic.isLink("Бетховен"))
        guard case .song(let t) = try await WebMusic.open("https://site.org/My%20Song.flac") else { return XCTFail("не песня") }
        XCTAssertEqual(t.title, "My Song")
        XCTAssertEqual(t.format, "FLAC")
        guard case .album(let id) = try await WebMusic.open("https://archive.org/details/DWK123") else { return XCTFail("не альбом") }
        XCTAssertEqual(id, "DWK123")
        XCTAssertEqual(Downloads.fileExtension(suggested: "song.wav", url: URL(string: "https://a/download"), format: "MP3"), "wav")
        XCTAssertEqual(Downloads.fileExtension(suggested: "download.txt", url: URL(string: "https://a/download"), format: "MP3"), "mp3")
    }

    // MARK: Медиатека, воспроизведение, загрузка

    func testOnlineTrackInLibrary() throws {
        let lib = MusicLibrary(root: root)
        let t = online("http://a/1", "Дождь")
        lib.addOnline(t)
        lib.addOnline(t)
        lib.toggleFavorite(t.id)
        XCTAssertEqual(lib.tracks.count, 1)
        // После перезапуска песня остаётся на месте.
        let again = MusicLibrary(root: root)
        XCTAssertEqual(again.track(t.id)?.favorite, true)
        XCTAssertEqual(again.track(t.id)?.web?.stream, "http://a/1")
        // Удаление песни без файла не должно задеть папку с музыкой.
        let other = root.appendingPathComponent("other.mp3")
        try Data([1]).write(to: other)
        again.delete(t.id)
        XCTAssertTrue(again.tracks.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: other.path))
    }

    /// В одном плейлисте живут песня из файла и песня из интернета.
    func testMixedPlaylist() async throws {
        let lib = MusicLibrary(root: root)
        let web = online("http://a/1", "Из сети")
        let id = lib.createPlaylist("Смешанный", songs: [web])
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mp3")
        try audio("mp3", long: false).write(to: file)
        lib.importFiles([file], to: id)
        for _ in 0..<100 where lib.playlists[0].tracks.count < 2 { try await Task.sleep(nanoseconds: 100_000_000) }
        let list = lib.tracks(in: lib.playlists[0])
        XCTAssertEqual(list.map(\.isOnline), [true, false])
        lib.put(web, in: id)
        XCTAssertEqual(lib.playlists[0].tracks.count, 2, "повтор не добавляется")
        lib.renamePlaylist(id, "Дорога")
        let again = MusicLibrary(root: root)
        XCTAssertEqual(again.playlists.first?.name, "Дорога")
        XCTAssertEqual(again.playlists.first?.tracks, list.map(\.id))
        // Обычный импорт плейлист не трогает.
        lib.importFiles([file])
        for _ in 0..<100 where lib.tracks.count < 3 { try await Task.sleep(nanoseconds: 100_000_000) }
        XCTAssertEqual(lib.tracks.count, 3)
        XCTAssertEqual(lib.playlists[0].tracks.count, 2)
    }

    func testOldLibraryOpens() throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let old = #"{"tracks":[{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","title":"Старая","artist":"","album":"","number":0,"file":"a.mp3","format":"MP3","duration":1,"sampleRate":44100,"added":1,"favorite":true,"plays":3}],"playlists":[]}"#
        try Data(old.utf8).write(to: root.appendingPathComponent("music.json"))
        let lib = MusicLibrary(root: root)
        XCTAssertEqual(lib.tracks.map(\.title), ["Старая"])
        XCTAssertEqual(lib.tracks.first?.isOnline, false)
    }

    func testStreamsQueue() async throws {
        let server = try MiniServer(files: ["one.mp3": try audio("mp3", long: true), "two.flac": try audio("flac", long: true)])
        defer { server.stop() }
        let deck = Deck(music: MusicLibrary(root: root), radio: RadioStore())
        deck.prefs = MediaPrefs()
        let list = [online(server.link("one.mp3"), "Первая"), online(server.link("two.flac"), "Вторая")]
        deck.play(list[0], in: list)
        var reached: [String: Double] = [:]
        for _ in 0..<500 where deck.isActive {
            if let t = deck.track { reached[t.title] = max(reached[t.title] ?? 0, deck.time) }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        let log: String = deck.trace.joined(separator: " ") + " \(reached)"
        XCTAssertNil(deck.errorText, log)
        XCTAssertFalse(deck.isActive, log)
        XCTAssertGreaterThan(reached["Первая"] ?? 0, 2.5, log)
        XCTAssertGreaterThan(reached["Вторая"] ?? 0, 2.5, log)
    }

    func testBusyServer() async throws {
        let song = try audio("mp3", long: true)
        let server = try MiniServer(files: ["busy1.mp3": song, "busy2.mp3": song])
        defer { server.stop() }
        let lib = MusicLibrary(root: root)
        let downloads = Downloads(music: lib, background: false)
        let first = online(server.link("busy1.mp3"), "Загрузка")
        downloads.start(first, prefs: MediaPrefs())
        for _ in 0..<200 where downloads.active > 0 { try await Task.sleep(nanoseconds: 100_000_000) }
        XCTAssertEqual(lib.track(first.id)?.isOnline, false)
        XCTAssertTrue(downloads.items.isEmpty)
        var second = online(server.link("busy2.mp3"), "Воспроизведение")
        second.web?.source = WebSource.commons.title
        let deck = Deck(music: lib, radio: RadioStore())
        deck.prefs = MediaPrefs()
        deck.play(second, in: [second])
        XCTAssertTrue(deck.isActive)
        for _ in 0..<200 where deck.time < 1 && deck.errorText == nil { try await Task.sleep(nanoseconds: 100_000_000) }
        XCTAssertNil(deck.errorText)
        XCTAssertGreaterThanOrEqual(deck.time, 1)
        deck.pause()
        try? FileManager.default.removeItem(at: WebMusic.cacheFile(second))
    }

    func testDownload() async throws {
        let server = try MiniServer(files: ["one.mp3": try audio("mp3", long: true)])
        defer { server.stop() }
        let lib = MusicLibrary(root: root)
        let downloads = Downloads(music: lib, background: false)
        let good = online(server.link("one.mp3"), "Моя песня"), bad = online(server.link("none.mp3"), "Нет такой")
        lib.addOnline(good)
        lib.toggleFavorite(good.id)
        lib.createPlaylist("Список", with: good.id)
        downloads.start([good, bad, online(server.link("closed.mp3"), "Закрытая", download: false)], prefs: MediaPrefs())
        XCTAssertEqual(downloads.items.count, 2)
        for _ in 0..<300 where downloads.active > 0 { try await Task.sleep(nanoseconds: 100_000_000) }
        XCTAssertEqual(downloads.items.map(\.track.title), ["Нет такой"])
        XCTAssertTrue(downloads.items.first?.isFailed ?? false)
        let t = try XCTUnwrap(lib.track(good.id))
        XCTAssertFalse(t.isOnline)
        XCTAssertTrue(FileManager.default.fileExists(atPath: lib.url(t).path))
        XCTAssertEqual(t.title, "Моя песня")
        XCTAssertTrue(t.favorite)
        XCTAssertEqual(lib.tracks(in: lib.playlists[0]).map(\.id), [good.id])
        XCTAssertGreaterThan(t.sampleRate, 8000)
        downloads.start(good, prefs: MediaPrefs())
        XCTAssertNil(downloads.item(good.id), "скачанное не качается повторно")
    }

    /// Настоящие каталоги: поиск, эфирное воспроизведение и загрузка.
    func testLiveCatalogs() async throws {
        var songs: [Track] = []
        var report: [String] = []
        for s in WebSource.allCases {
            do {
                let r = try await WebMusic.search(s, "piano", page: 0)
                report.append("\(s.title): \(r.songs.count) песен, \(r.albums.count) альбомов")
                songs += r.songs.prefix(2)
                if let a = r.albums.first {
                    let inside = try await WebMusic.album(a.id).songs
                    report.append("в «\(a.title)» \(inside.count) песен")
                    songs += inside.prefix(1)
                }
            } catch { report.append("\(s.title): \(error.localizedDescription)") }
        }
        print("WEB " + report.joined(separator: "; "))
        try XCTSkipIf(songs.isEmpty, "Каталоги недоступны со сборочной машины")
        let deck = Deck(music: MusicLibrary(root: root), radio: RadioStore())
        deck.prefs = MediaPrefs()
        var heard: [String] = []
        for t in songs {
            deck.errorText = nil
            deck.play(t, in: [t])
            for _ in 0..<200 where deck.time < 0.5 && deck.errorText == nil { try await Task.sleep(nanoseconds: 100_000_000) }
            let ok: Bool = deck.time >= 0.5
            if ok { heard.append(t.title) }
            print("WEB \(ok ? "играет" : "молчит"): \(t.web?.source ?? "") \(t.title), \(t.format)")
        }
        deck.pause()
        XCTAssertGreaterThanOrEqual(heard.count * 2, songs.count)
    }
}
