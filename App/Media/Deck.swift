import Foundation
import AVFoundation
import MediaPlayer
import Network
import SwiftUI
import MobileVLCKit

/// Плеер музыки и радио. Движок VLC декодирует все распространённые форматы, включая FLAC, APE, OGG, Opus, WMA и DSD.
@MainActor
final class Deck: NSObject, ObservableObject, AudioSource {
    enum Item: Equatable {
        case track(Track), station(Station)
        var label: String { switch self { case .track(let t): return t.format; case .station(let s): return s.name } }
    }

    @Published private(set) var item: Item?
    @Published private(set) var isActive = false
    @Published private(set) var isBuffering = false
    @Published private(set) var time = 0.0
    @Published private(set) var duration = 0.0
    /// Название песни, которое передаёт радиостанция.
    @Published private(set) var onAir = ""
    @Published private(set) var airHistory: [String] = []
    @Published private(set) var queue: [Track] = []
    @Published private(set) var sleep = SleepMode.off
    @Published private(set) var sleepRemaining = 0
    @Published var errorText: String?
    @Published var prefs: MediaPrefs {
        didSet {
            Stored.save(prefs, "mediaPrefs")
            guard prefs != oldValue else { return }
            AudioHub.shared.pauseOnUnplug = prefs.pauseOnUnplug
            if prefs.normalize != oldValue.normalize { rebuild() }
            applySound()
        }
    }

    let music: MusicLibrary
    let radio: RadioStore
    private var vlc: VLCMediaPlayer
    /// Порядок, в котором песни прозвучат на самом деле.
    @Published private(set) var order: [Track] = []
    private var poll: Task<Void, Never>?
    private var sleepTask: Task<Void, Never>?
    private var started = false
    private var retries = 0
    private var retryAt: Date?
    private var pendingSeek = 0.0
    private var waitingSince = Date()
    private var silentTicks = 0
    /// Движок уже начал играть. Время для этого не годится: на коротких файлах VLC может его не сообщить.
    private var heard = false
    private var restarted = false
    /// Сколько раз подряд обрывалась песня из интернета.
    private var drops = 0
    private var askedCover: UUID?
    private var fetching: Task<Void, Never>?
    private var isWeb: Bool { track?.isOnline ?? false }
    /// Журнал состояний движка для тестов.
    private(set) var trace: [String] = []
    private func note(_ s: String) {
        #if DEBUG
        if trace.last != s { trace.append(s) }
        #endif
    }
    private let network = NWPathMonitor()
    private var expensive = false
    var isExpensive: Bool { expensive }

    struct Listening { let url: URL; let isWeb: Bool; let options: [String] }
    /// Откуда сейчас идёт звук: заставка слушает тот же источник.
    private(set) var listening: Listening?
    /// Место в песне по часам движка, без сглаживания.
    var engineTime: Double { Double(vlc.time.intValue) / 1000 }

    var usesSkipButtons: Bool { false }
    var canSeek: Bool { if case .track = item { return true }; return false }
    var track: Track? { if case .track(let t) = item { return music.tracks.first { $0.id == t.id } ?? t }; return nil }
    var station: Station? { if case .station(let s) = item { return s }; return nil }

    init(music: MusicLibrary, radio: RadioStore) {
        self.music = music
        self.radio = radio
        var p = Stored.load("mediaPrefs", fallback: MediaPrefs())
        if p.shuffle { p.shuffle = false; p.playOrder = .shuffle }
        prefs = p
        vlc = Self.makePlayer(p)
        super.init()
        AudioHub.shared.pauseOnUnplug = p.pauseOnUnplug
        network.pathUpdateHandler = { [weak self] path in
            let e = path.isExpensive
            Task { @MainActor in self?.expensive = e }
        }
        network.start(queue: .global(qos: .utility))
        restore()
    }

    private static func makePlayer(_ p: MediaPrefs) -> VLCMediaPlayer {
        // Выравнивание громкости по меткам ReplayGain, записанным в самих файлах.
        p.normalize == "none" ? VLCMediaPlayer() : VLCMediaPlayer(options: ["--audio-replay-gain-mode=" + p.normalize])
    }

    private func rebuild() {
        let was = isActive, at = time
        renew()
        if was { begin(at: canSeek ? at : 0) }
    }

    /// Останавливает звук и готовит чистый плеер. stop() в VLC асинхронный: если запустить новую песню
    /// в том же плеере, запоздавшая остановка оборвёт её. Старый плеер нельзя освобождать до полной остановки.
    private func renew() {
        let old = vlc
        old.stop()
        vlc = Self.makePlayer(prefs)
        started = false
        Task { @MainActor in
            for _ in 0..<100 {
                try? await Task.sleep(nanoseconds: 200_000_000)
                if !old.isPlaying, old.state == .stopped { break }
            }
            withExtendedLifetime(old) {}
        }
    }

    private func applySound() {
        if prefs.equalizerOn {
            let eq = VLCAudioEqualizer()
            eq.preAmplification = Float(prefs.preamp)
            for (i, b) in eq.bands.enumerated() where i < prefs.bands.count { b.amplification = Float(prefs.bands[i]) }
            vlc.equalizer = eq
        } else { vlc.equalizer = nil }
        if case .track = item { vlc.rate = Float(prefs.speed) }
    }

    // MARK: Запуск

    func play(_ t: Track, in list: [Track]) {
        queue = list
        order = arranged(t)
        start(.track(t))
    }

    func shufflePlay(_ list: [Track]) {
        guard let t = list.randomElement() else { return }
        if !prefs.playOrder.isRandom { prefs.playOrder = .shuffle }
        play(t, in: list)
    }

    /// Кнопка «Слушать»: весь список в выбранном порядке. Случайный порядок она выключает, для него есть «Перемешать».
    func playAll(_ list: [Track]) {
        if prefs.playOrder.isRandom { prefs.playOrder = .straight }
        guard let t = prefs.playOrder.arrange(list.map(fresh), first: nil).first else { return }
        play(t, in: list)
    }

    /// Песня из очереди: порядок остаётся прежним.
    func jump(to t: Track) { if order.contains(where: { $0.id == t.id }) { start(.track(t)) } }
    func moveInOrder(_ from: IndexSet, _ to: Int) { order.move(fromOffsets: from, toOffset: to) }
    func removeFromOrder(_ set: IndexSet) {
        let gone = Set(set.map { order[$0].id }).subtracting([track?.id].compactMap { $0 })
        order.removeAll { gone.contains($0.id) }
        queue.removeAll { gone.contains($0.id) }
    }

    /// В списке могла остаться старая копия песни, а порядку нужны свежие прослушивания и избранное.
    private func fresh(_ t: Track) -> Track { music.track(t.id) ?? t }
    private func arranged(_ t: Track) -> [Track] { prefs.playOrder.arrange(queue.map(fresh), first: fresh(t)) }

    func playNext(_ t: Track) {
        guard let now = track else { play(t, in: [t]); return }
        order.removeAll { $0.id == t.id && $0.id != now.id }
        if let i = order.firstIndex(where: { $0.id == now.id }), t.id != now.id { order.insert(t, at: i + 1) }
        if !queue.contains(where: { $0.id == t.id }) { queue.append(t) }
    }

    func play(_ s: Station) {
        guard !(prefs.radioWifiOnly && expensive) else {
            errorText = "В настройках радио включено «Только через Wi-Fi»."
            return
        }
        radio.played(s)
        airHistory = []
        Task { await RadioCatalog.countClick(s.id) }
        start(.station(s))
    }

    private func start(_ new: Item) {
        item = new
        retries = 0
        restarted = false
        drops = 0
        note(new.label)
        begin(at: 0)
        if case .track(let t) = new { music.countPlay(t.id) }
    }

    private func begin(at seconds: Double) {
        guard let item else { return }
        poll?.cancel()
        fetching?.cancel()
        renew()
        onAir = ""
        time = seconds
        retryAt = nil
        let media: VLCMedia
        switch item {
        case .track(let chosen):
            // Песню могли скачать, пока она стояла в очереди: тогда играем файл с телефона.
            let t = music.track(chosen.id) ?? chosen
            if t.isOnline {
                guard !(prefs.webWifiOnly && expensive) else { fail("В настройках музыки включено «Только через Wi-Fi»."); return }
                guard let link = URL(string: t.web?.stream ?? "") else { fail("Неверный адрес песни."); return }
                var url = link
                if WebMusic.needsWholeFile(t) {
                    url = WebMusic.cacheFile(t)
                    guard FileManager.default.fileExists(atPath: url.path) else { fetch(t, from: seconds); return }
                }
                media = VLCMedia(url: url)
                media.addOption(":network-caching=3000")
                // Викисклад ограничивает безымянные плееры, поэтому представляемся своим именем.
                media.addOption(":http-user-agent=Tembr/2.10")
            } else {
                let url = music.url(t)
                guard FileManager.default.fileExists(atPath: url.path) else { fail("Файл «\(t.title)» не найден."); return }
                media = VLCMedia(url: url)
            }
            duration = t.duration
        case .station(let s):
            guard let url = URL(string: s.url) else { fail("Неверный адрес станции."); return }
            media = VLCMedia(url: url)
            media.addOption(":network-caching=\(Int(prefs.radioBuffer * 1000))")
            duration = 0
        }
        media.addOption(":no-video")
        switch item {
        case .station(let s):
            listening = URL(string: s.url).map { Listening(url: $0, isWeb: true, options: [":network-caching=\(Int(prefs.radioBuffer * 1000))"]) }
        case .track(let chosen):
            let t = music.track(chosen.id) ?? chosen
            let link: URL? = !t.isOnline ? music.url(t) : WebMusic.needsWholeFile(t) ? WebMusic.cacheFile(t) : URL(string: t.web?.stream ?? "")
            listening = link.map { Listening(url: $0, isWeb: !$0.isFileURL, options: $0.isFileURL ? [] : [":network-caching=3000", ":http-user-agent=Tembr/2.10"]) }
        }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default)
            // Частота выхода как у файла: iPhone и внешний ЦАП не пересчитывают звук лишний раз.
            if case .track(let t) = item, prefs.matchSampleRate, t.sampleRate > 0 { try? session.setPreferredSampleRate(Double(t.sampleRate)) }
            try session.setActive(true)
        } catch { fail("Не удалось включить звук: \(error.localizedDescription)"); return }
        AudioHub.shared.take(self, kind: .deck)
        vlc.media = media
        vlc.play()
        applySound()
        vlc.audio?.volume = 100
        started = true
        isActive = true
        isBuffering = true
        waitingSince = Date()
        silentTicks = 0
        heard = false
        pendingSeek = seconds
        startPolling()
        updateNowPlaying()
    }

    /// Скачивает песню во временную папку и сразу включает её.
    private func fetch(_ t: Track, from seconds: Double) {
        duration = t.duration
        AudioHub.shared.take(self, kind: .deck)
        isActive = true
        isBuffering = true
        updateNowPlaying()
        let app = UIApplication.shared
        var pass = UIBackgroundTaskIdentifier.invalid
        pass = app.beginBackgroundTask { app.endBackgroundTask(pass) }
        fetching = Task {
            let file = try? await WebMusic.fetchWhole(t)
            if !Task.isCancelled, isActive, track?.id == t.id {
                if file != nil { begin(at: seconds) } else { fail("Песня не загрузилась из интернета. Попробуйте ещё раз чуть позже.") }
            }
            app.endBackgroundTask(pass)
        }
    }

    private func fail(_ text: String) {
        errorText = text
        isActive = false
        isBuffering = false
        updateNowPlaying()
    }

    func toggle() { isActive ? pause() : play() }

    func play() {
        guard item != nil, !isActive else { return }
        if started, canSeek, vlc.state == .paused {
            try? AVAudioSession.sharedInstance().setActive(true)
            AudioHub.shared.take(self, kind: .deck)
            vlc.play()
            isActive = true
            startPolling()
            updateNowPlaying()
        } else { begin(at: canSeek ? time : 0) }
    }

    func pause() {
        isActive = false
        isBuffering = false
        retryAt = nil
        poll?.cancel()
        // Радио останавливаем совсем, чтобы не тратить трафик и потом слушать прямой эфир.
        if canSeek { if vlc.canPause { vlc.pause() } else { vlc.stop(); started = false } }
        else { vlc.stop(); started = false }
        remember()
        updateNowPlaying()
    }

    func next() { step(1, manual: true) }

    func previous() {
        if canSeek, time > 4 { seek(to: 0) } else { step(-1, manual: true) }
    }

    private func step(_ d: Int, manual: Bool) {
        if let s = station {
            // На радио кнопки листают избранное.
            let list = radio.favorites
            guard !list.isEmpty else { return }
            let i = list.firstIndex { $0.id == s.id }
            play(list[i.map { ($0 + d + list.count) % list.count } ?? 0])
            return
        }
        guard let t = track, let i = order.firstIndex(where: { $0.id == t.id }) else { return }
        if !manual, prefs.repeatMode == .one { start(.track(t)); return }
        if !manual, prefs.repeatMode == .single { finish(); return }
        let n = i + d
        if order.indices.contains(n) { start(.track(order[n])) }
        else if d > 0, prefs.repeatMode == .all, prefs.playOrder.isRandom, order.count > 2 {
            // Новый круг перемешивается заново, но только что сыгравшая песня первой не идёт.
            guard let first = queue.filter({ $0.id != t.id }).randomElement() else { return }
            order = arranged(first)
            start(.track(first))
        } else if prefs.repeatMode == .all || (manual && prefs.repeatMode == .one) { start(.track(order[(n + order.count) % order.count])) }
        else if manual, d < 0 { seek(to: 0) }
        else { finish() }
    }

    private func finish() {
        poll?.cancel()
        vlc.stop()
        started = false
        isActive = false
        isBuffering = false
        time = 0
        updateNowPlaying()
    }

    func setOrder(_ o: PlayOrder) {
        prefs.playOrder = o
        if let t = track { order = arranged(t) }
    }

    func seek(to s: Double) {
        guard canSeek, duration > 0 else { return }
        let target = max(0, min(s, duration - 0.5))
        time = target
        if started { vlc.time = VLCTime(int: Int32(target * 1000)) }
        updateNowPlaying()
    }

    func skip(seconds: Double) { seek(to: time + seconds) }

    func stopIfPlaying(_ id: UUID) {
        order.removeAll { $0.id == id }
        queue.removeAll { $0.id == id }
        if track?.id == id { finish(); item = nil }
    }

    // MARK: Наблюдение за движком

    private func startPolling() {
        poll?.cancel()
        poll = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 300_000_000)
                guard let self, !Task.isCancelled else { return }
                self.tick()
            }
        }
    }

    private func tick() {
        guard isActive else { return }
        if let at = retryAt {
            if Date() >= at { begin(at: canSeek ? time : 0) }
            return
        }
        let state = vlc.state
        if vlc.isPlaying { heard = true }
        note("\(state.rawValue)\(vlc.isPlaying ? "+" : "-")")
        // VLC назначает файл плееру асинхронно, и первая команда play может прийти раньше него и потеряться.
        // Повторная команда уже играющему плееру не мешает.
        if !heard, state == .stopped { vlc.play() }
        // Событие о конце песни может потеряться: две секунды без звука после начала тоже означают конец.
        silentTicks = !heard || vlc.isPlaying || state == .paused ? 0 : silentTicks + 1
        if state == .ended || silentTicks > 6 || (state == .stopped && heard) {
            if station != nil { reconnect() }
            else if isWeb, duration > 0, time < duration - 8, resumeWeb() { return }
            else if sleep == .endOfChapter { setSleep(.off); finish() }
            else { step(1, manual: false) }
            return
        }
        if state == .error {
            if station != nil { reconnect() }
            else if isWeb { if !resumeWeb() { fail("Песня не загрузилась из интернета. Проверьте связь или выберите другую.") } }
            else { fail("Не удалось воспроизвести файл.") }
            return
        }
        if !heard, station == nil, !isWeb, !restarted, Date().timeIntervalSince(waitingSince) > 4 {
            restarted = true
            note("restart")
            begin(at: time)
            return
        }
        // Файл или станция так и не зазвучали: не ждём бесконечно.
        let limit: Double = station != nil ? 20 + prefs.radioBuffer : (isWeb ? 30 : 12)
        if station == nil ? !heard : isBuffering, Date().timeIntervalSince(waitingSince) > limit {
            if station != nil { reconnect() }
            else if isWeb { vlc.stop(); started = false; fail("Песня не загрузилась из интернета. Проверьте связь или выберите другую.") }
            else { vlc.stop(); started = false; fail("Не удалось воспроизвести файл.") }
            return
        }
        let ms = Double(vlc.time.intValue) / 1000
        if vlc.isPlaying, ms > 0 {
            if pendingSeek > 0 { let s = pendingSeek; pendingSeek = 0; vlc.time = VLCTime(int: Int32(s * 1000)); return }
            if isBuffering { isBuffering = false; retries = 0; updateNowPlaying() }
            if canSeek { time = ms }
        }
        if duration <= 0, canSeek, let l = vlc.media?.length.intValue, l > 0 { duration = Double(l) / 1000 }
        if station != nil, let title = vlc.media?.metaData.nowPlaying?.trimmingCharacters(in: .whitespacesAndNewlines),
           !title.isEmpty, title != onAir {
            onAir = title
            airHistory.removeAll { $0 == title }
            airHistory.insert(title, at: 0)
            if airHistory.count > 30 { airHistory.removeLast() }
            updateNowPlaying()
        }
    }

    /// Связь оборвалась посреди песни: продолжаем с того же места, но не больше трёх раз.
    private func resumeWeb() -> Bool {
        guard drops < 3 else { return false }
        drops += 1
        isBuffering = true
        silentTicks = 0
        retryAt = Date().addingTimeInterval(Double(drops))
        return true
    }

    private func reconnect() {
        guard prefs.radioReconnect, retries < 6 else { vlc.stop(); started = false; fail("Станция не отвечает. Попробуйте другую."); return }
        retries += 1
        isBuffering = true
        retryAt = Date().addingTimeInterval(Double(retries))
    }

    // MARK: Таймер сна

    func setSleep(_ mode: SleepMode) {
        sleepTask?.cancel()
        sleep = mode
        sleepRemaining = 0
        if isActive { vlc.audio?.volume = 100 }
        guard case .minutes(let m) = mode else { return }
        let end = Date().addingTimeInterval(Double(m) * 60)
        sleepRemaining = m * 60
        sleepTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard let self, !Task.isCancelled else { return }
                let left = max(0, Int(end.timeIntervalSinceNow))
                self.sleepRemaining = left
                if self.prefs.fadeOnSleep, left < 20, self.isActive { self.vlc.audio?.volume = Int32(5 * left) }
                if left == 0 {
                    self.sleep = .off
                    self.pause()
                    self.vlc.audio?.volume = 100
                    return
                }
            }
        }
    }

    // MARK: Последняя песня и экран блокировки

    private struct Last: Codable { var track: UUID?; var station: Station?; var time = 0.0; var queue: [UUID] = []; var web: [Track]? }

    func remember() {
        guard item != nil else { return }
        // Песни из интернета, которых нет в медиатеке, запоминаем целиком.
        let web = queue.filter { $0.isOnline && music.track($0.id) == nil }
        Stored.save(Last(track: track?.id, station: station, time: time, queue: queue.map(\.id), web: Array(web.prefix(200))), "mediaLast")
    }

    private func restore() {
        let last = Stored.load("mediaLast", fallback: Last())
        if let s = last.station { item = .station(s) }
        else if let id = last.track, let t = music.track(id) ?? last.web?.first(where: { $0.id == id }) {
            queue = last.queue.compactMap { q in music.track(q) ?? last.web?.first { $0.id == q } }
            order = arranged(t)
            item = .track(t)
            time = last.time
            duration = t.duration
        }
    }

    private func loadCover(_ t: Track) {
        guard askedCover != t.id, let url = URL(string: t.web?.cover ?? "") else { return }
        askedCover = t.id
        Task {
            guard let (data, _) = try? await URLSession.shared.data(from: url), let i = UIImage(data: data) else { return }
            music.keepCover(i, for: t.id)
            if track?.id == t.id { updateNowPlaying() }
        }
    }

    private func updateNowPlaying() {
        guard AudioHub.shared.current === self else { return }
        var info: [String: Any] = [MPNowPlayingInfoPropertyPlaybackRate: isActive ? prefs.speed : 0.0]
        if let t = track {
            info[MPMediaItemPropertyTitle] = t.title
            info[MPMediaItemPropertyArtist] = t.artist
            info[MPMediaItemPropertyAlbumTitle] = t.album
            info[MPMediaItemPropertyPlaybackDuration] = duration
            info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = time
            if let i = music.cover(t) { info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: i.size) { _ in i } } else { loadCover(t) }
        } else if let s = station {
            info[MPMediaItemPropertyTitle] = onAir.isEmpty ? s.name : onAir
            info[MPMediaItemPropertyArtist] = s.name
            info[MPNowPlayingInfoPropertyIsLiveStream] = true
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }
}
