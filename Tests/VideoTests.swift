import XCTest
@testable import BookVoice

@MainActor
final class VideoTests: XCTestCase {
    private var root = FileManager.default.temporaryDirectory

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("lib-" + UUID().uuidString)
    }

    private func folder() throws -> URL { try XCTUnwrap(Bundle(for: Self.self).url(forResource: "Video", withExtension: nil)) }
    private func library() -> VideoLibrary { VideoLibrary(root: root, background: false) }
    private func player(_ lib: VideoLibrary) -> Cinema {
        let c = Cinema(library: lib)
        c.prefs = VideoPrefs()
        return c
    }
    private func wait(_ seconds: Double, until done: () -> Bool) async throws {
        let end = Date().addingTimeInterval(seconds)
        while !done(), Date() < end { try await Task.sleep(nanoseconds: 100_000_000) }
    }
    private func online(_ link: String, _ title: String, height: Int = 360) -> Video {
        let one = VideoVariant(height: height, label: "\(height)p", url: link, download: link)
        return Video(id: WebMusic.uuid(link), title: title, duration: 0, web: WebInfo(source: "Тест", stream: link), variants: [one])
    }

    /// Каждый формат добавляется в приложение и действительно играет.
    func testEveryFormat() async throws {
        executionTimeAllowance = 540
        let lib = library()
        let all = try FileManager.default.contentsOfDirectory(at: try folder(), includingPropertiesForKeys: nil)
            .filter { VideoLibrary.isVideo($0) && !$0.lastPathComponent.hasPrefix("long") }
        XCTAssertGreaterThan(all.count, 19)
        let cinema = player(lib)
        var bad: [String] = []
        var bare: [String] = []
        for f in all {
            do {
                let v = try await lib.importOne(f)
                // MPG, VOB, TS и OGV раскрывают кадр на ходу: их размер проверяем после просмотра.
                let late: Bool = ["mpg", "vob", "ts", "m2ts", "ogv"].contains(f.pathExtension)
                if !late, v.width != 176 || v.height != 144 { bad.append("\(f.lastPathComponent): кадр \(v.width)×\(v.height)") }
                if lib.cover(v.id) == nil { bare.append(f.lastPathComponent) }
                var top = 0.0
                cinema.play(v, in: [v])
                try await wait(15) { top = max(top, cinema.time); return top > 1 || cinema.errorText != nil }
                if top <= 1 { bad.append("\(f.lastPathComponent): \(cinema.errorText ?? "не играет") \(cinema.trace.suffix(6))") }
                if late {
                    try await wait(3) { lib.video(v.id)?.width == 176 }
                    if lib.video(v.id)?.width != 176 || lib.video(v.id)?.height != 144 { bad.append("\(f.lastPathComponent): кадр после просмотра \(lib.video(v.id)?.width ?? -1)") }
                }
                cinema.errorText = nil
            } catch { bad.append("\(f.lastPathComponent): \(error.localizedDescription)") }
        }
        cinema.close()
        print("WEB форматы: \(all.count), не прошли: \(bad.count)")
        XCTAssertTrue(bad.isEmpty, bad.joined(separator: "; "))
        XCTAssertLessThan(bare.count, 4, "без кадра: \(bare)")
    }

    /// Ролик, снятый телефоном вертикально, хранится лёжа. Приложение должно считать его высоким.
    func testPhoneVideoIsTall() async throws {
        let lib = library()
        let v = try await lib.importOne(try folder().appendingPathComponent("long-turned.mp4"))
        let cinema = player(lib)
        cinema.prefs.repeatOne = true
        cinema.play(v, in: [v])
        try await wait(15) { cinema.size.width > 0 }
        XCTAssertEqual(cinema.size, CGSize(width: 144, height: 176))
        cinema.close()
    }

    func testTurnRule() {
        let film = CGSize(width: 1920, height: 1080), clip = CGSize(width: 1080, height: 1920)
        var r = TurnRule()
        r.start("auto", video: .zero)
        XCTAssertEqual(r.side, .portrait)
        r.fit(film)
        XCTAssertEqual(r.side, .landscapeRight)
        // Телефон держат прямо: фильм остаётся горизонтальным, пока телефон не наклонят.
        r.tilt(x: 0, y: -1)
        XCTAssertEqual(r.side, .landscapeRight)
        r.tilt(x: 1, y: 0)
        XCTAssertEqual(r.side, .landscapeLeft)
        r.tilt(x: 0.5, y: -0.5)
        XCTAssertEqual(r.side, .landscapeLeft)
        r.tilt(x: 0, y: -1)
        XCTAssertEqual(r.side, .portrait)
        r.toggle()
        XCTAssertEqual(r.side, .landscapeRight)
        r.toggle()
        r.fit(film)
        XCTAssertEqual(r.side, .portrait, "выбор кнопкой важнее размера ролика")
        r.start("auto", video: clip)
        XCTAssertEqual(r.side, .portrait)
        r.start("wide", video: clip)
        r.tilt(x: -1, y: 0)
        r.tilt(x: 0, y: -1)
        XCTAssertEqual(r.side, .landscapeRight)
        r.start("tall", video: film)
        r.tilt(x: -1, y: 0)
        XCTAssertEqual(r.side, .portrait)
    }

    /// Экран действительно поворачивается и возвращается обратно.
    func testScreenTurns() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        guard UIDevice.current.userInterfaceIdiom == .phone else { throw XCTSkip("Только iPhone") }
        let turn = ScreenTurn.shared
        turn.open("auto", video: CGSize(width: 1920, height: 1080))
        try await wait(8) { scene.interfaceOrientation.isLandscape }
        XCTAssertTrue(scene.interfaceOrientation.isLandscape)
        XCTAssertTrue(turn.isWide)
        turn.toggle()
        try await wait(8) { scene.interfaceOrientation == .portrait }
        XCTAssertEqual(scene.interfaceOrientation, .portrait)
        turn.toggle()
        try await wait(8) { scene.interfaceOrientation.isLandscape }
        turn.close()
        try await wait(8) { scene.interfaceOrientation == .portrait && ScreenTurn.allowed == .allButUpsideDown }
        XCTAssertEqual(scene.interfaceOrientation, .portrait)
        XCTAssertEqual(ScreenTurn.allowed, .allButUpsideDown)
    }

    func testTracksAndSubtitles() async throws {
        let lib = library(), dir = try folder()
        let v = try await lib.importOne(dir.appendingPathComponent("tracks.mkv"))
        let cinema = player(lib)
        cinema.prefs.repeatOne = true
        cinema.play(v, in: [v])
        try await wait(15) { cinema.audioTracks.count == 2 && cinema.subtitles.count == 1 }
        XCTAssertEqual(cinema.audioTracks.count, 2)
        XCTAssertEqual(cinema.subtitles.count, 1)
        cinema.addSubtitles(dir.appendingPathComponent("clip.srt"))
        try await wait(10) { cinema.subtitles.count == 2 }
        XCTAssertEqual(cinema.subtitles.count, 2)
        XCTAssertNil(cinema.errorText)
        XCTAssertEqual(lib.video(v.id)?.subtitles.count, 1)
        cinema.close()
    }

    /// Субтитры, выбранные вместе с фильмом, находят его по имени.
    func testSubtitlesFindMovie() async throws {
        let lib = library(), dir = try folder()
        lib.importFiles([dir.appendingPathComponent("clip.srt"), dir.appendingPathComponent("clip.mp4")])
        try await wait(20) { lib.importing == nil && lib.videos.first?.subtitles.count == 1 }
        XCTAssertEqual(lib.videos.first?.subtitles.count, 1)
        XCTAssertNil(lib.message)
        XCTAssertTrue(VideoLibrary.fits("серия 1.ru", "серия 1"))
        XCTAssertFalse(VideoLibrary.fits("серия 10", "серия 1"))
    }

    func testResumeSeekAndQueue() async throws {
        let lib = library(), dir = try folder()
        let long = try await lib.importOne(dir.appendingPathComponent("long.mp4"))
        let short = try await lib.importOne(dir.appendingPathComponent("clip.mp4"))
        XCTAssertEqual(long.duration, 40, accuracy: 1)
        let cinema = player(lib)
        cinema.play(long, in: [long, short])
        try await wait(15) { cinema.time > 0.5 }
        cinema.seek(to: 20)
        try await wait(10) { cinema.time > 21 && cinema.time < 30 }
        XCTAssertGreaterThan(cinema.time, 20.5)
        cinema.pause()
        XCTAssertFalse(cinema.isActive)
        cinema.close()
        XCTAssertGreaterThan(library().video(long.id)?.position ?? 0, 20)
        // Второй запуск продолжает с того же места.
        cinema.play(long, in: [long, short])
        try await wait(15) { cinema.time > 22 }
        XCTAssertGreaterThan(cinema.time, 19)
        cinema.seek(to: 38)
        try await wait(20) { cinema.video?.id == short.id }
        XCTAssertEqual(cinema.video?.id, short.id, cinema.trace.joined(separator: " "))
        XCTAssertEqual(lib.video(long.id)?.watched, true)
        cinema.close()
    }

    func testLibraryKeepsFiles() async throws {
        let lib = library(), dir = try folder()
        let source = FileManager.default.temporaryDirectory.appendingPathComponent("src-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        let film = source.appendingPathComponent("Кино.mp4")
        try FileManager.default.copyItem(at: dir.appendingPathComponent("clip.mp4"), to: film)
        // Без копирования файл остаётся на месте, и удаление из списка его не трогает.
        let linked = try await lib.importOne(film, copy: false)
        XCTAssertFalse(linked.isOnline)
        XCTAssertEqual(lib.url(linked)?.lastPathComponent, "Кино.mp4")
        lib.delete(linked.id)
        XCTAssertTrue(FileManager.default.fileExists(atPath: film.path))
        let web = online("http://a/1.mp4", "Сеть")
        lib.toggleFavorite(web)
        lib.rename(web.id, "Новое имя")
        XCTAssertEqual(library().video(web.id)?.title, "Новое имя")
        lib.delete(web.id)
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.path))
        let junk = source.appendingPathComponent("bad.mp4")
        try Data("не видео".utf8).write(to: junk)
        do { try await lib.importOne(junk); XCTFail("принят испорченный файл") } catch {}
        XCTAssertTrue(lib.videos.isEmpty)
    }

    func testStreamAndDownload() async throws {
        let data = try Data(contentsOf: try folder().appendingPathComponent("long.mp4"))
        let server = try MiniServer(files: ["film.mp4": data])
        defer { server.stop() }
        let lib = library()
        let v = online(server.link("film.mp4"), "Фильм")
        let cinema = player(lib)
        cinema.play(v, in: [v])
        try await wait(20) { cinema.time > 1 || cinema.errorText != nil }
        XCTAssertGreaterThan(cinema.time, 1, "\(cinema.errorText ?? "") \(cinema.trace)")
        cinema.close()
        lib.addOnline(v)
        let ticket = try XCTUnwrap(WebVideo.ticket(v, limit: 720))
        lib.downloads.start(ticket, prefs: MediaPrefs())
        try await wait(30) { lib.downloads.active == 0 }
        let saved = try XCTUnwrap(lib.video(v.id))
        XCTAssertFalse(saved.isOnline, "\(lib.downloads.items)")
        XCTAssertEqual(saved.title, "Фильм")
        XCTAssertEqual(saved.height, 360)
        XCTAssertEqual(lib.videos.count, 1)
    }

    func testChoice() {
        let auto = VideoVariant(height: 0, label: "Авто", url: "a", isAdaptive: true)
        let list = [2160, 1080, 720, 360].map { VideoVariant(height: $0, label: "\($0)", url: "\($0)") }
        XCTAssertEqual(Cinema.choose([auto] + list, limit: 0)?.isAdaptive, true)
        XCTAssertEqual(Cinema.choose(list, limit: 0)?.height, 1080)
        XCTAssertEqual(Cinema.choose([auto] + list, limit: 900)?.height, 720)
        XCTAssertEqual(Cinema.choose(list, limit: 144)?.height, 360)
        XCTAssertEqual(Cinema.choose(list, limit: 9999)?.height, 2160)
        XCTAssertNil(Cinema.choose([], limit: 0))
    }

    // MARK: Разбор ответов каталогов

    func testPeerTube() throws {
        let json = #"{"data":[{"uuid":"u1","name":"Фильм","duration":60,"url":"https://t.org/videos/watch/u1","thumbnailUrl":"https://t.org/1.jpg","channel":{"displayName":"Канал"}},{"uuid":"u2","name":"Эфир","url":"https://t.org/w/u2","isLive":true},{"uuid":"u3","nsfw":true,"url":"https://t.org/w/u3"}]}"#
        let items = try WebVideo.peertube(Data(json.utf8))
        XCTAssertEqual(items.map(\.title), ["Фильм"])
        XCTAssertEqual(items[0].key, "t.org/u1")
        let one = #"{"uuid":"u1","name":"Фильм","duration":60,"downloadEnabled":false,"files":[],"previewPath":"/p.jpg","streamingPlaylists":[{"playlistUrl":"https://t.org/m.m3u8","files":[{"resolution":{"id":720},"size":100,"fileUrl":"https://t.org/720.mp4","hasAudio":true},{"resolution":{"id":1080},"fileUrl":"https://t.org/1080.mp4","hasAudio":false},{"resolution":{"id":0},"fileUrl":"https://t.org/a.mp4"}]}]}"#
        let v = try WebVideo.peertubeVideo(Data(one.utf8), host: "t.org", item: items[0])
        XCTAssertEqual(v.variants?.map(\.height), [0, 720])
        XCTAssertEqual(v.web?.cover, "https://t.org/p.jpg")
        XCTAssertNil(WebVideo.ticket(v, limit: 0), "автор запретил скачивание")
    }

    func testArchiveAndNASA() throws {
        let item = #"{"metadata":{"title":"Кино"},"files":[{"name":"a b.avi","source":"original","height":"480","width":"640","size":"900","length":"61"},{"name":"a b.mp4","source":"derivative","original":"a b.avi","height":"480","size":"300","length":"61"},{"name":"a b.ogv","source":"derivative","original":"a b.avi","height":"300","size":"200"},{"name":"a b.srt","source":"original"},{"name":"a b.jpg","source":"derivative","original":"a b.avi"}]}"#
        let v = try WebVideo.archiveItem(Data(item.utf8), id: "x1")
        XCTAssertEqual(v.count, 1)
        XCTAssertEqual(v[0].title, "Кино")
        XCTAssertEqual(v[0].duration, 61)
        XCTAssertEqual(v[0].variants?.map(\.height), [480, 480, 300])
        XCTAssertEqual(v[0].variants?.first?.url, "https://archive.org/download/x1/a%20b.mp4")
        XCTAssertEqual(v[0].subtitleLinks?.count, 1)
        XCTAssertThrowsError(try WebVideo.archiveItem(Data(#"{}"#.utf8), id: "x2"))
        let q = WebVideo.archiveURL("title:(a)", page: 0).absoluteString.removingPercentEncoding ?? ""
        XCTAssertTrue(q.contains("collection:(feature_films"), q)
        let links = ["http://images.org/v/My File~orig.mp4", "http://images.org/v/My File~medium.mp4", "http://images.org/v/My File.vtt"]
        let nasa = WebVideoItem(source: "nasa", key: "k", title: "Луна")
        let n = try WebVideo.nasaVideo(JSONSerialization.data(withJSONObject: links), item: nasa)
        XCTAssertEqual(n.variants?.map(\.url), ["https://images.org/v/My%20File~orig.mp4", "https://images.org/v/My%20File~medium.mp4"])
        XCTAssertEqual(n.subtitleLinks?.count, 1)
    }

    func testLinks() async throws {
        let v = try await WebVideo.open(link: " https://site.org/My%20Film.mkv ")
        XCTAssertEqual(v.first?.title, "My Film")
        XCTAssertNotNil(WebVideo.ticket(v[0], limit: 1080))
        let live = try await WebVideo.open(link: "https://site.org/live/tv.m3u8")
        XCTAssertNil(WebVideo.ticket(live[0], limit: 1080), "поток целиком не скачать")
    }

    private func item(_ key: String, _ category: String, author: String = "", tags: [String] = [], title: String = "x") -> WebVideoItem {
        WebVideoItem(source: "peertube", key: key, title: title, author: author, category: category, tags: tags)
    }

    func testTasteLearns() {
        var m = TasteModel()
        XCTAssertEqual(Set(m.categories { 0 }).count, 4)
        let id = UUID()
        m.opened(item("1", "science", author: "Лаборатория", tags: ["Физика"]), videos: [id])
        let start = m.weight("science")
        XCTAssertGreaterThan(start, 0)
        XCTAssertFalse(m.watched(id, position: 10, duration: 600))
        XCTAssertTrue(m.watched(id, position: 70, duration: 600))
        XCTAssertFalse(m.watched(id, position: 80, duration: 600), "ступень считается один раз")
        XCTAssertTrue(m.watched(id, position: 500, duration: 600))
        XCTAssertGreaterThan(m.weight("science"), start)
        XCTAssertEqual(m.categories { 0 }.first, "science")
        XCTAssertEqual(m.top("t:", 1), ["физика"])
        // Просмотренное не повторяется, знакомая тема выше незнакомой, причина понятна.
        let list = m.pick([item("1", "science"), item("2", "sport"), item("3", "science", author: "Лаборатория")], count: 5)
        XCTAssertEqual(list.map(\.key), ["3", "2"])
        XCTAssertEqual(m.score(list[0]).reason, .author("Лаборатория"))
        XCTAssertEqual(m.score(list[1]).reason, .fresh)
        m.block("Лаборатория")
        XCTAssertEqual(m.pick(list, count: 5).map(\.key), ["2"])
        for _ in 0..<5 { m.less(item("9", "sport")) }
        for _ in 0..<20 { XCTAssertFalse(m.categories { Double.random(in: 0..<1) }.contains("sport")) }
        let before = m.weight("science")
        m.age(to: Date().addingTimeInterval(30 * 86400))
        XCTAssertLessThan(m.weight("science"), before)
        m.learns = false
        let off = m.scores
        m.opened(item("7", "music"), videos: [UUID()])
        XCTAssertEqual(m.scores, off)
    }

    /// Одна любимая тема не занимает всю ленту.
    func testFeedIsVaried() {
        var m = TasteModel()
        m.chosen = ["science"]
        let found = (0..<20).map { item("s\($0)", "science", author: "А\($0)") } + (0..<5).map { item("m\($0)", "music", author: "Б\($0)") }
        let list = m.pick(found, count: 10)
        XCTAssertEqual(list.first?.category, "science")
        XCTAssertTrue(list.contains { $0.category == "music" })
        XCTAssertGreaterThan(list.filter { $0.category == "science" }.count, 4)
    }

    func testCategoryQueries() throws {
        XCTAssertEqual(Set(VideoCategory.all.map(\.id)).count, VideoCategory.all.count)
        for c in VideoCategory.all { XCTAssertEqual([c.tube > 0, !c.archive.isEmpty, !c.nasa.isEmpty].filter { $0 }.count, 1, c.id) }
        let q = WebVideo.tubeQuery(15, .new, "ru")
        XCTAssertTrue(q.contains { $0 == ("sort", "-publishedAt") } && q.contains { $0 == ("languageOneOf[]", "ru") })
        XCTAssertEqual(q.filter { $0.0 == "licenceOneOf[]" }.count, 7)
        let data = Data(#"{"response":{"docs":[{"identifier":"a","subject":"Noir; Crime"},{"identifier":"b","subject":["Space"]}]}}"#.utf8)
        XCTAssertEqual(WebVideo.subjects(data), ["a": ["Noir", "Crime"], "b": ["Space"]])
    }

    /// Настоящие каталоги: каждая категория, порядок и лента.
    func testLiveCategoriesAndFeed() async throws {
        executionTimeAllowance = 400
        var report: [String] = [], empty: [String] = []
        for c in VideoCategory.all {
            let n = (try? await WebVideo.shelf(c.id, page: 0))?.count ?? -1
            report.append("\(c.id) \(n)")
            if n == 0 { empty.append(c.id) }
        }
        for s in [VideoSort.new, .long, .short] { report.append("\(s.rawValue) \((try? await WebVideo.shelf("science", sort: s, language: "ru", page: 0))?.count ?? -1)") }
        for s in [VideoSort.new, .old, .title] { report.append("\(s.rawValue) \((try? await WebVideo.shelf("films", sort: s, page: 0))?.first?.year ?? "-")") }
        let taste = Taste()
        let saved = taste.model
        defer { taste.model = saved }
        taste.model = TasteModel(chosen: ["space", "cartoons"])
        let feed = VideoFeed(taste: taste)
        await feed.refresh(language: "ru")
        let first = feed.cards.count
        await feed.more(language: "ru")
        report.append("лента \(first), дальше \(feed.cards.count)")
        print("WEB категории " + report.joined(separator: "; "))
        XCTAssertEqual(empty, [])
        try XCTSkipIf(first == 0 && feed.error != nil, "Каталоги недоступны со сборочной машины")
        XCTAssertGreaterThan(first, 5)
        XCTAssertGreaterThan(feed.cards.count, first)
        XCTAssertEqual(Set(feed.cards.map(\.id)).count, feed.cards.count)
    }

    func testLanguageFilter() {
        XCTAssertEqual(VideoLanguage.clause("ru"), " AND language:(rus OR Russian)")
        XCTAssertEqual(VideoLanguage.clause(""), "")
        XCTAssertEqual(VideoLanguage.title("ru"), "Русский")
        let foreign = WebVideoItem(source: "peertube", key: "a", title: "Project Promotion [English]")
        XCTAssertFalse(VideoLanguage.fits(foreign, "ru"))
        XCTAssertTrue(VideoLanguage.fits(foreign, "en"))
        XCTAssertTrue(VideoLanguage.fits(WebVideoItem(source: "peertube", key: "b", title: "KDE: история проекта"), "ru"))
        var model = TasteModel()
        XCTAssertFalse(model.categories(language: "ru") { 0.5 }.contains { !(VideoCategory.find($0)?.nasa ?? "").isEmpty })
        model.chosen = ["space"]
        XCTAssertFalse(model.categories(language: "ru") { 0 }.contains("space"))
        XCTAssertTrue(model.categories { 0 }.contains("space"))
    }

    func testVideoDates() {
        XCTAssertEqual(VideoDate.text("2024-03-05T10:00:00.000Z"), "5 марта 2024")
        XCTAssertEqual(VideoDate.text("1936"), "1936 год")
        XCTAssertEqual(VideoDate.text("нет"), "")
        let web = WebInfo(source: "Тест", stream: "https://a.b/c.mp4")
        let v = Video(title: "a", published: "2020-01-02", web: web, variants: [VideoVariant(height: 0, label: "", url: "https://a.b/c.mp4", download: "https://a.b/c.mp4")])
        XCTAssertEqual(WebVideo.ticket(v, limit: 0)?.web?.published, "2020-01-02", "дата сохраняется при скачивании")
        XCTAssertTrue(Video(title: "a", file: "a.mp4").dateText.hasPrefix("Добавлено "))
        XCTAssertEqual(WebVideoItem(source: "archive", key: "a", title: "a", year: "1925").dateText, "1925 год")
    }

    func testPlayerLayout() {
        let film = CGSize(width: 1920, height: 1080), clip = CGSize(width: 1080, height: 1920)
        XCTAssertEqual(CinemaView.height(width: 390, screen: 760, video: film), 390 * 9 / 16, accuracy: 1)
        XCTAssertEqual(CinemaView.height(width: 390, screen: 760, video: .zero), 390 * 9 / 16, accuracy: 1)
        XCTAssertEqual(CinemaView.height(width: 390, screen: 760, video: clip), 760 * 0.55, accuracy: 1)
        XCTAssertEqual(Scrubber.place(195, width: 390, length: 100), 50, accuracy: 0.01)
        XCTAssertEqual(Scrubber.place(-20, width: 390, length: 100), 0)
        XCTAssertEqual(Scrubber.place(900, width: 390, length: 100), 100)
    }

    func testMiniBar() {
        XCTAssertTrue(NowBar.visible(home: 2, tab: 3, mode: "always", hidden: []))
        XCTAssertFalse(NowBar.visible(home: 2, tab: 3, mode: "always", hidden: [2]))
        XCTAssertFalse(NowBar.visible(home: 2, tab: 3, mode: "own", hidden: []))
        XCTAssertTrue(NowBar.visible(home: 2, tab: 2, mode: "own", hidden: []))
        XCTAssertFalse(NowBar.visible(home: 2, tab: 2, mode: "never", hidden: []))
    }

    /// Только русский язык, подборки вперёд и назад, обновление после просмотра.
    func testLiveFeedInOneLanguage() async throws {
        executionTimeAllowance = 300
        let taste = Taste()
        let saved = taste.model
        defer { taste.model = saved }
        taste.model = TasteModel(chosen: ["science", "travel"])
        let feed = VideoFeed(taste: taste)
        await feed.refresh(language: "ru", only: true)
        let first = feed.cards.map(\.id)
        print("WEB лента только на русском: \(first.count); " + feed.cards.prefix(4).map(\.item.title).joined(separator: " | "))
        try XCTSkipIf(first.isEmpty && feed.error != nil, "Каталоги недоступны со сборочной машины")
        XCTAssertGreaterThan(first.count, 5)
        XCTAssertFalse(feed.canGoBack)
        let idle = await feed.refreshAfterWatching(language: "ru", only: true)
        XCTAssertFalse(idle)
        taste.started += 1
        let changed = await feed.refreshAfterWatching(language: "ru", only: true)
        XCTAssertTrue(changed)
        let second = feed.cards.map(\.id)
        try XCTSkipIf(second == first && feed.error != nil, "Каталоги перестали отвечать")
        XCTAssertTrue(Set(first).isDisjoint(with: second))
        feed.back()
        XCTAssertEqual(feed.cards.map(\.id), first)
        XCTAssertTrue(feed.canGoForward)
        feed.forward()
        XCTAssertEqual(feed.cards.map(\.id), second)
        let films = try await WebVideo.search(.archive, "film", language: "ru", page: 0)
        print("WEB архив на русском: \(films.count)")
    }

    /// Настоящие каталоги: поиск и просмотр первых найденных видео.
    func testLiveVideoCatalogs() async throws {
        executionTimeAllowance = 540
        let lib = library()
        let cinema = player(lib)
        var report: [String] = []
        var tried = 0, played = 0
        for s in VideoSource.allCases {
            do {
                let found = try await WebVideo.search(s, s == .archive ? "chaplin" : "moon", page: 0)
                report.append("\(s.title): \(found.count)")
                for i in found.prefix(2) {
                    guard let v = try? await WebVideo.open(i).first else { report.append("не открылось: \(i.title)"); continue }
                    tried += 1
                    cinema.errorText = nil
                    cinema.play(v, in: [v])
                    try await wait(40) { cinema.time > 0.5 || cinema.errorText != nil }
                    let ok: Bool = cinema.time > 0.5
                    if ok { played += 1 }
                    report.append("\(ok ? "идёт" : "молчит"): \(i.title.prefix(40)) \(cinema.variant?.label ?? "")")
                }
            } catch { report.append("\(s.title): \(error.localizedDescription)") }
        }
        cinema.close()
        print("WEB видео " + report.joined(separator: "; "))
        try XCTSkipIf(tried == 0, "Каталоги недоступны со сборочной машины")
        XCTAssertGreaterThanOrEqual(played * 2, tried)
    }
}
