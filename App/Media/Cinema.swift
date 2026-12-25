import Foundation
import AVFoundation
import MediaPlayer
import Network
import UIKit
import MobileVLCKit

struct MediaTrack: Identifiable, Equatable {
    let id: Int32
    let name: String
}

/// Отработавшие плееры. Движок при удалении ждёт свои потоки, а те могут ждать главный поток,
/// поэтому последнюю ссылку отпускаем только в стороне от него: иначе приложение зависает.
enum Retired {
    private final class Box: @unchecked Sendable {
        var player: VLCMediaPlayer?
        init(_ p: VLCMediaPlayer) { player = p }
    }
    private static let queue = DispatchQueue(label: "app.chtets.retired", qos: .utility, attributes: .concurrent)

    static func take(_ player: VLCMediaPlayer) {
        player.stop()
        let box = Box(player)
        queue.asyncAfter(deadline: .now() + 0.5) { check(box, 0) }
    }
    private static func check(_ box: Box, _ n: Int) {
        let stopped: Bool = box.player.map { !$0.isPlaying && $0.state == .stopped } ?? true
        if stopped || n > 40 { box.player = nil } else { queue.asyncAfter(deadline: .now() + 0.5) { check(box, n + 1) } }
    }
}

/// Видеоплеер на движке VLC: сам декодирует все распространённые форматы, без установки кодеков.
@MainActor
final class Cinema: NSObject, ObservableObject, AudioSource {
    @Published private(set) var video: Video?
    @Published private(set) var queue: [Video] = []
    @Published private(set) var isActive = false
    @Published private(set) var isBuffering = false
    @Published private(set) var time = 0.0
    @Published private(set) var duration = 0.0
    @Published private(set) var size = CGSize.zero
    @Published private(set) var audioTracks: [MediaTrack] = []
    @Published private(set) var subtitles: [MediaTrack] = []
    @Published private(set) var audioTrack: Int32 = -1
    @Published private(set) var subtitle: Int32 = -1
    @Published private(set) var audioDelay = 0.0
    @Published private(set) var subtitleDelay = 0.0
    @Published private(set) var variant: VideoVariant?
    @Published private(set) var sleep = SleepMode.off
    @Published private(set) var sleepRemaining = 0
    @Published var errorText: String?
    @Published var prefs: VideoPrefs {
        didSet {
            guard prefs != oldValue else { return }
            Stored.save(prefs, "videoPrefs")
            library.keepsHistory = prefs.keepHistory
            if prefs.engine != oldValue.engine { if isActive { begin(at: time) } else { started = false } }
            else { applyPicture() }
        }
    }

    let library: VideoLibrary
    /// Сюда движок рисует картинку.
    let screen = UIView()
    private var vlc: VLCMediaPlayer
    private var opened: URL?
    private var poll: Task<Void, Never>?
    private var sleepTask: Task<Void, Never>?
    private var started = false
    private var heard = false
    private var silentTicks = 0
    private var drops = 0
    private var waitingSince = Date()
    private var retryAt: Date?
    private var lastSaved = Date.distantPast
    private var hiddenTrack: Int32?
    private var pendingSubtitle = false
    private(set) var trace: [String] = []
    private func note(_ s: String) {
        #if DEBUG
        if trace.last != s { trace.append(s) }
        #endif
    }
    private let network = NWPathMonitor()
    private var expensive = false

    var usesSkipButtons: Bool { true }
    var canSeek: Bool { duration > 0 }
    /// Движок открыл окно для картинки.
    var hasPicture: Bool { vlc.hasVideoOut }

    init(library: VideoLibrary) {
        self.library = library
        var p = Stored.load("videoPrefs", fallback: VideoPrefs())
        if !p.turnRenewed { p.turnRenewed = true; if p.turn == "auto" { p.turn = "tilt" } }
        prefs = p
        vlc = Cinema.makePlayer(p)
        super.init()
        library.keepsHistory = p.keepHistory
        screen.backgroundColor = .black
        screen.isUserInteractionEnabled = false
        network.pathUpdateHandler = { [weak self] path in
            let e = path.isExpensive
            Task { @MainActor in self?.expensive = e }
        }
        network.start(queue: .global(qos: .utility))
        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(wentAway), name: UIApplication.didEnterBackgroundNotification, object: nil)
        nc.addObserver(self, selector: #selector(cameBack), name: UIApplication.willEnterForegroundNotification, object: nil)
    }

    private static func makePlayer(_ p: VideoPrefs) -> VLCMediaPlayer {
        var o = ["--freetype-rel-fontsize=\(p.subtitleSize)", "--subsdec-encoding=\(p.subtitleEncoding)"]
        if !p.audioLanguage.isEmpty { o.append("--audio-language=" + p.audioLanguage) }
        return VLCMediaPlayer(options: o)
    }

    /// Как и в плеере музыки: stop() асинхронный, поэтому каждому запуску нужен чистый плеер.
    private func renew() {
        let old = vlc
        vlc = Self.makePlayer(prefs)
        started = false
        Retired.take(old)
    }

    deinit { Retired.take(vlc) }

    // MARK: Запуск

    /// Выбирает вариант: не выше желаемого качества, а если таких нет, самый скромный.
    nonisolated static func choose(_ list: [VideoVariant], limit: Int) -> VideoVariant? {
        if limit == 0, let auto = list.first(where: \.isAdaptive) { return auto }
        let fixed = list.filter { !$0.isAdaptive }
        let top = limit == 0 ? 1080 : limit
        let fits = fixed.filter { $0.height <= top }.sorted { $0.height > $1.height }
        return fits.first ?? fixed.min { $0.height < $1.height } ?? list.first
    }

    func play(_ v: Video, in list: [Video], variant chosen: VideoVariant? = nil) {
        saveNow()
        queue = list
        start(v, chosen)
    }

    private func start(_ v: Video, _ chosen: VideoVariant? = nil) {
        let current = library.video(v.id) ?? v
        video = current
        variant = current.isOnline ? chosen ?? Self.choose(v.variants ?? [], limit: prefs.quality) : nil
        drops = 0
        audioDelay = 0
        subtitleDelay = 0
        duration = current.duration
        note(current.title)
        let saved = library.position(current)
        // Последние секунды досматривать незачем, начинаем сначала.
        let from = prefs.resume && saved > 5 && (duration <= 0 || saved < duration - 15) ? saved : 0
        begin(at: from)
    }

    func setVariant(_ v: VideoVariant) {
        variant = v
        begin(at: time)
    }

    private func closeFile() {
        opened?.stopAccessingSecurityScopedResource()
        opened = nil
    }

    private func begin(at seconds: Double) {
        guard let video else { return }
        poll?.cancel()
        renew()
        closeFile()
        time = seconds
        retryAt = nil
        size = .zero
        audioTracks = []
        subtitles = []
        hiddenTrack = nil
        let media: VLCMedia
        if video.isOnline {
            guard !(prefs.wifiOnly && expensive) else { fail("В настройках видео включено «Только через Wi-Fi»."); return }
            guard let link = URL(string: variant?.url ?? video.web?.stream ?? "") else { fail("Неверный адрес видео."); return }
            media = VLCMedia(url: link)
            media.addOption(":network-caching=\(Int(prefs.buffer * 1000))")
            media.addOption(":http-user-agent=Tembr/2.11")
            if variant?.isAdaptive == true, prefs.quality > 0 { media.addOption(":adaptive-maxheight=\(prefs.quality)") }
        } else {
            guard let file = library.url(video) else { fail("Файл «\(video.title)» не найден. Возможно, его переместили или удалили."); return }
            if video.bookmark != nil, file.startAccessingSecurityScopedResource() { opened = file }
            guard FileManager.default.fileExists(atPath: file.path) else { closeFile(); fail("Файл «\(video.title)» не найден. Возможно, его переместили или удалили."); return }
            media = VLCMedia(url: file)
        }
        if seconds > 0 { media.addOption(":start-time=\(Int(seconds))") }
        if !prefs.hardware { media.addOption(":codec=avcodec,all") }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .moviePlayback)
            try session.setActive(true)
        } catch { fail("Не удалось включить звук: \(error.localizedDescription)"); return }
        AudioHub.shared.take(self, kind: .video)
        vlc.drawable = screen
        vlc.media = media
        vlc.play()
        started = true
        heard = false
        silentTicks = 0
        pendingSubtitle = true
        waitingSince = Date()
        isActive = true
        isBuffering = true
        applyPicture()
        keepAwake()
        startPolling()
        updateNowPlaying()
    }

    /// Временное ускорение, пока палец удерживают на видео.
    var boost = false { didSet { if boost != oldValue { vlc.rate = rate } } }
    private var rate: Float { boost ? Float(max(2, prefs.speed)) : Float(prefs.speed) }

    private func applyPicture() {
        vlc.rate = rate
        vlc.audio?.volume = Int32(prefs.volume)
        switch prefs.aspect {
        case "16:9", "4:3":
            let text = strdup(prefs.aspect)
            vlc.videoAspectRatio = text
            free(text)
        default: vlc.videoAspectRatio = nil
        }
        vlc.setDeinterlaceFilter(prefs.deinterlace ? "yadif" : nil)
        let f = vlc.adjustFilter
        f.isEnabled = prefs.pictureOn
        if prefs.pictureOn {
            f.brightness.value = NSNumber(value: Float(prefs.brightness))
            f.contrast.value = NSNumber(value: Float(prefs.contrast))
            f.saturation.value = NSNumber(value: Float(prefs.saturation))
        }
    }

    private func fail(_ text: String) {
        errorText = text
        isActive = false
        isBuffering = false
        keepAwake()
        updateNowPlaying()
    }

    private func keepAwake() { UIApplication.shared.isIdleTimerDisabled = isActive }

    // MARK: Управление

    func toggle() { isActive ? pause() : play() }

    func play() {
        guard video != nil, !isActive else { return }
        guard started, vlc.state == .paused else { begin(at: time); return }
        try? AVAudioSession.sharedInstance().setActive(true)
        AudioHub.shared.take(self, kind: .video)
        vlc.play()
        isActive = true
        silentTicks = 0
        keepAwake()
        startPolling()
        updateNowPlaying()
    }

    func pause() {
        guard isActive else { return }
        isActive = false
        isBuffering = false
        retryAt = nil
        poll?.cancel()
        if heard, vlc.canPause { vlc.pause() } else { vlc.stop(); started = false }
        saveNow()
        keepAwake()
        updateNowPlaying()
    }

    /// Закрывает экран просмотра и освобождает движок.
    func close() {
        saveNow()
        poll?.cancel()
        renew()
        closeFile()
        setSleep(.off)
        isActive = false
        isBuffering = false
        keepAwake()
        AudioHub.shared.release(self)
    }

    func next() { step(1) }
    func previous() { if time > 5 { seek(to: 0) } else { step(-1) } }
    var hasNext: Bool { neighbour(1) != nil }

    private func neighbour(_ d: Int) -> Video? {
        guard let video, let i = queue.firstIndex(where: { $0.id == video.id }), queue.indices.contains(i + d) else { return nil }
        return queue[i + d]
    }
    private func step(_ d: Int) {
        guard let v = neighbour(d) else { if d < 0 { seek(to: 0) }; return }
        saveNow()
        start(v)
    }

    func seek(to s: Double) {
        guard duration > 0 else { return }
        let target = max(0, min(s, duration - 1))
        time = target
        if started, heard { vlc.time = VLCTime(int: Int32(target * 1000)) } else if isActive { begin(at: target) }
        updateNowPlaying()
    }
    func skip(seconds: Double) { seek(to: time + (seconds < 0 ? -Double(prefs.skip) : Double(prefs.skip))) }

    // MARK: Дорожки

    func setAudio(_ id: Int32) { vlc.currentAudioTrackIndex = id; audioTrack = id }
    func setSubtitle(_ id: Int32) {
        vlc.currentVideoSubTitleIndex = id
        subtitle = id
        prefs.subtitlesOn = id >= 0
    }
    func setAudioDelay(_ s: Double) { audioDelay = s; vlc.currentAudioPlaybackDelay = Int((s * 1_000_000).rounded()) }
    func setSubtitleDelay(_ s: Double) { subtitleDelay = s; vlc.currentVideoSubTitleDelay = Int((s * 1_000_000).rounded()) }

    func addSubtitles(_ file: URL) {
        guard let video else { return }
        do {
            library.addOnline(video)
            let place = try library.addSubtitles(file, to: video.id)
            _ = vlc.addPlaybackSlave(place, type: .subtitle, enforce: true)
            prefs.subtitlesOn = true
        } catch { errorText = "Субтитры не добавились: \(error.localizedDescription)" }
    }

    private func readTracks() {
        func list(_ names: [Any], _ ids: [Any]) -> [MediaTrack] {
            zip(names, ids).compactMap { pair in
                guard let id = pair.1 as? NSNumber, id.int32Value >= 0 else { return nil }
                return MediaTrack(id: id.int32Value, name: (pair.0 as? String) ?? "Дорожка")
            }
        }
        let a = list(vlc.audioTrackNames, vlc.audioTrackIndexes), s = list(vlc.videoSubTitlesNames, vlc.videoSubTitlesIndexes)
        if a != audioTracks { audioTracks = a }
        if s != subtitles { subtitles = s }
        if vlc.currentAudioTrackIndex != audioTrack { audioTrack = vlc.currentAudioTrackIndex }
        if vlc.currentVideoSubTitleIndex != subtitle { subtitle = vlc.currentVideoSubTitleIndex }
        let now = Self.upright(vlc.media) ?? vlc.videoSize
        if now != size, now.width > 0 {
            size = now
            if let video { library.learn(video.id, size: now) }
        }
    }

    /// Ролики с телефона хранятся лёжа с пометкой «повернуть». Для них возвращает размер, как видит зритель.
    private static func upright(_ media: VLCMedia?) -> CGSize? {
        for t in (media?.tracksInformation ?? []).compactMap({ $0 as? [String: Any] }) {
            guard let turn = t[VLCMediaTracksInformationVideoOrientation] as? NSNumber, turn.intValue >= 4,
                  let w = t[VLCMediaTracksInformationVideoWidth] as? NSNumber, let h = t[VLCMediaTracksInformationVideoHeight] as? NSNumber, w.intValue > 0 else { continue }
            return CGSize(width: h.doubleValue, height: w.doubleValue)
        }
        return nil
    }

    // MARK: Наблюдение за движком

    private func startPolling() {
        poll?.cancel()
        poll = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 250_000_000)
                guard let self, !Task.isCancelled else { return }
                self.tick()
            }
        }
    }

    private func tick() {
        guard isActive, let video else { return }
        if let at = retryAt {
            if Date() >= at { begin(at: time) }
            return
        }
        let state = vlc.state
        if vlc.isPlaying { heard = true }
        note("\(state.rawValue)\(vlc.isPlaying ? "+" : "-")")
        if !heard, state == .stopped { vlc.play() }
        silentTicks = !heard || vlc.isPlaying || state == .paused ? 0 : silentTicks + 1
        if state == .ended || silentTicks > 8 || (state == .stopped && heard) {
            if video.isOnline, duration > 0, time < duration - 15, resumeWeb() { return }
            ended()
            return
        }
        let limit: Double = video.isOnline ? 45 : 15
        if state == .error || (!heard && Date().timeIntervalSince(waitingSince) > limit) {
            if video.isOnline, state == .error, resumeWeb() { return }
            vlc.stop()
            started = false
            fail(video.isOnline ? "Видео не загрузилось. Проверьте интернет или выберите другое качество." : "Не удалось воспроизвести файл.")
            return
        }
        guard vlc.isPlaying else { return }
        let ms = Double(vlc.time.intValue) / 1000
        if ms > 0 {
            if isBuffering {
                isBuffering = false
                drops = 0
                // Пока звук не пошёл, движок пропускает громкость мимо ушей.
                vlc.rate = rate
                vlc.audio?.volume = Int32(prefs.volume)
                updateNowPlaying()
            }
            time = ms
        }
        if let l = vlc.media?.length.intValue, l > 0, abs(duration - Double(l) / 1000) > 1 { duration = Double(l) / 1000 }
        readTracks()
        if pendingSubtitle, vlc.hasVideoOut || time > 1 {
            pendingSubtitle = false
            let own = library.subtitleFiles(library.video(video.id) ?? video)
            let links = (video.subtitleLinks ?? []).compactMap { URL(string: $0) }
            for u in own + links { _ = vlc.addPlaybackSlave(u, type: .subtitle, enforce: prefs.subtitlesOn) }
            if !prefs.subtitlesOn { vlc.currentVideoSubTitleIndex = -1 }
        }
        if Date().timeIntervalSince(lastSaved) > 10 { saveNow() }
    }

    private func resumeWeb() -> Bool {
        guard drops < 3 else { return false }
        drops += 1
        isBuffering = true
        silentTicks = 0
        retryAt = Date().addingTimeInterval(Double(drops))
        return true
    }

    private func ended() {
        guard let video else { return }
        library.note(video, position: 0, duration: duration, finished: true)
        if sleep == .endOfChapter { setSleep(.off) }
        else if prefs.repeatOne { time = 0; begin(at: 0); return }
        else if prefs.autoNext, let n = neighbour(1) { start(n); return }
        poll?.cancel()
        vlc.stop()
        started = false
        isActive = false
        isBuffering = false
        time = 0
        keepAwake()
        updateNowPlaying()
    }

    func saveNow() {
        guard let video, heard, time > 0 else { return }
        lastSaved = Date()
        library.note(video, position: time, duration: duration)
        Taste.shared.watched(video.id, position: time, duration: duration)
    }

    // MARK: Фон

    @objc private func wentAway() {
        saveNow()
        guard isActive else { return }
        guard prefs.background else { pause(); return }
        // Рисовать в фоне iOS запрещает, поэтому оставляем только звук.
        let track = vlc.currentVideoTrackIndex
        if track >= 0 { hiddenTrack = track; vlc.currentVideoTrackIndex = -1 }
    }

    @objc private func cameBack() {
        guard let track = hiddenTrack else { return }
        hiddenTrack = nil
        vlc.currentVideoTrackIndex = track
    }

    // MARK: Таймер сна

    func setSleep(_ mode: SleepMode) {
        sleepTask?.cancel()
        sleep = mode
        sleepRemaining = 0
        guard case .minutes(let m) = mode else { return }
        let end = Date().addingTimeInterval(Double(m) * 60)
        sleepRemaining = m * 60
        sleepTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard let self, !Task.isCancelled else { return }
                self.sleepRemaining = max(0, Int(end.timeIntervalSinceNow))
                if self.sleepRemaining == 0 { self.sleep = .off; self.pause(); return }
            }
        }
    }

    private func updateNowPlaying() {
        guard AudioHub.shared.current === self, let video else { return }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: video.title, MPMediaItemPropertyArtist: video.author,
            MPMediaItemPropertyPlaybackDuration: duration, MPNowPlayingInfoPropertyElapsedPlaybackTime: time,
            MPNowPlayingInfoPropertyPlaybackRate: isActive ? prefs.speed : 0.0
        ]
        if let i = library.cover(video.id) { info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: i.size) { _ in i } }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }
}
