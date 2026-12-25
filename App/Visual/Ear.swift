import Foundation
import Accelerate
import MobileVLCKit

/// То, что видит заставка: 64 полосы, пики, форма волны и громкость.
struct SoundPicture {
    var bands = [Float](repeating: 0, count: 64)
    var peaks = [Float](repeating: 0, count: 64)
    var wave = [Float](repeating: 0, count: 128)
    var bass: Float = 0
    var level: Float = 0
    var left: Float = 0
    var right: Float = 0
    var beat: Float = 0
}

/// Кольцо последних двух секунд звука. Пишет поток движка, читает экран.
final class SoundRing: @unchecked Sendable {
    static let rate = 44_100.0
    private let lock = NSLock()
    private let size = 1 << 17
    private var left: [Float]
    private var right: [Float]
    private var written = 0
    /// Момент, когда прозвучит последний записанный отсчёт.
    private var endsAt = 0.0

    init() {
        left = [Float](repeating: 0, count: size)
        right = left
    }

    func clear() { lock.lock(); written = 0; endsAt = 0; lock.unlock() }

    /// ahead: через сколько секунд начнёт звучать первый отсчёт.
    func write(_ p: UnsafePointer<Int16>, frames: Int, ahead: Double, now: Double = ProcessInfo.processInfo.systemUptime) {
        lock.lock()
        defer { lock.unlock() }
        for i in 0..<frames {
            let at = (written + i) & (size - 1)
            left[at] = Float(p[i * 2]) / 32768
            right[at] = Float(p[i * 2 + 1]) / 32768
        }
        written += frames
        endsAt = now + ahead + Double(frames) / Self.rate
    }

    /// Окно, которое заканчивается в момент at. nil, если такого звука нет.
    func read(_ count: Int, at: Double) -> (left: [Float], right: [Float])? {
        lock.lock()
        defer { lock.unlock() }
        let last = written - Int(((endsAt - at) * Self.rate).rounded())
        guard last <= written + 2048, last - count >= max(0, written - size) else { return nil }
        let end = min(last, written)
        guard end - count >= 0 else { return nil }
        var l = [Float](repeating: 0, count: count), r = l
        for i in 0..<count {
            let from = (end - count + i) & (size - 1)
            l[i] = left[from]
            r[i] = right[from]
        }
        return (l, r)
    }
}

/// Превращает звук в плавные полосы, как профессиональные анализаторы.
final class SoundAnalyzer {
    static let window = 2048
    private let setup = vDSP_create_fftsetup(11, FFTRadix(kFFTRadix2))!
    private var hann = [Float](repeating: 0, count: SoundAnalyzer.window)
    private var fall = [Float](repeating: 0, count: 64)
    private var gain: Float = 1
    private var slowBass: Float = 0
    private(set) var picture = SoundPicture()

    init() { vDSP_hann_window(&hann, vDSP_Length(Self.window), Int32(vDSP_HANN_NORM)) }
    deinit { vDSP_destroy_fftsetup(setup) }

    /// Границы полосы в герцах: от 35 Гц до 16 кГц с равным шагом на слух.
    static func edge(_ i: Int) -> Float { 35 * pow(16_000 / 35, Float(i) / 64) }

    func spectrum(_ mono: [Float]) -> [Float] {
        let n = Self.window, half = n / 2
        var input = [Float](repeating: 0, count: n)
        vDSP_vmul(mono, 1, hann, 1, &input, 1, vDSP_Length(n))
        var re = [Float](repeating: 0, count: half), im = re, mag = re
        re.withUnsafeMutableBufferPointer { rp in
            im.withUnsafeMutableBufferPointer { ip in
                var split = DSPSplitComplex(realp: rp.baseAddress!, imagp: ip.baseAddress!)
                input.withUnsafeBytes { raw in
                    vDSP_ctoz(raw.bindMemory(to: DSPComplex.self).baseAddress!, 2, &split, 1, vDSP_Length(half))
                }
                vDSP_fft_zrip(setup, &split, 1, 11, FFTDirection(FFT_FORWARD))
                vDSP_zvabs(&split, 1, &mag, 1, vDSP_Length(half))
            }
        }
        let step = Float(SoundRing.rate) / Float(n)
        return (0..<64).map { i in
            let low = Self.edge(i) / step, high = Self.edge(i + 1) / step
            var top: Float = 0
            if high - low < 1.5 {
                // Внизу полосы уже шага анализа, поэтому берём значение между соседними.
                let at = (low + high) / 2, k = Int(at), f = at - Float(k)
                top = mag[k] * (1 - f) + mag[min(k + 1, half - 1)] * f
            } else { for k in Int(low)...min(Int(high), half - 1) { top = max(top, mag[k]) } }
            let db = 20 * log10(top / Float(half) + 1e-7) + Float(i) * 0.28
            return min(max((db + 62) / 56, 0), 1.2)
        }
    }

    func feed(left: [Float], right: [Float], power: Float, dt: Float) {
        var mono = [Float](repeating: 0, count: left.count)
        for i in left.indices { mono[i] = (left[i] + right[i]) / 2 }
        let raw = spectrum(mono)
        // Тихая запись тоже должна двигать картинку: усиление подстраивается медленно.
        let top = raw.max() ?? 0
        if top > 0.05 { gain += (min(max(0.92 / top, 0.7), 2.2) - gain) * min(1, dt * 0.6) }
        settle(raw.map { $0 * gain * power }, dt)
        var start = 0
        // Начинаем волну с перехода через ноль, тогда она не дрожит.
        for i in 1..<900 where mono[i - 1] < 0 && mono[i] >= 0 { start = i; break }
        for i in 0..<128 { picture.wave[i] = min(max(mono[start + i * 8] * gain * power * 1.3, -1), 1) }
        picture.left = needle(picture.left, left, dt)
        picture.right = needle(picture.right, right, dt)
    }

    private func needle(_ old: Float, _ x: [Float], _ dt: Float) -> Float {
        var rms: Float = 0
        vDSP_rmsqv(x, 1, &rms, vDSP_Length(x.count))
        // Стрелка VU: шкала около 26 дБ, инерция около 0,3 секунды.
        let goal = min(max((20 * log10(rms + 1e-6) + 32) / 26, 0), 1)
        return old + (goal - old) * min(1, dt * 7)
    }

    private func settle(_ goal: [Float], _ dt: Float) {
        for i in 0..<64 {
            let g = min(goal[i], 1), v = picture.bands[i]
            picture.bands[i] = g > v ? v + (g - v) * min(1, dt * 28) : max(g, v - dt * (0.5 + v * 2.2))
            if picture.bands[i] >= picture.peaks[i] { picture.peaks[i] = picture.bands[i]; fall[i] = 0 }
            else { fall[i] += dt * 0.9; picture.peaks[i] = max(picture.bands[i], picture.peaks[i] - fall[i] * dt) }
        }
        let bass = picture.bands[0..<14].reduce(0, +) / 14
        slowBass += (bass - slowBass) * min(1, dt * 1.5)
        picture.bass += (min(max(bass * 0.6 + (bass - slowBass) * 2, 0), 1) - picture.bass) * min(1, dt * 14)
        picture.level += (picture.bands.reduce(0, +) / 64 - picture.level) * min(1, dt * 6)
        picture.beat += picture.bass * dt
    }

    /// Плавное движение без звука: на паузе и когда звук разобрать нельзя.
    func idle(time: Double, playing: Bool, power: Float, dt: Float) {
        let t = Float(time.truncatingRemainder(dividingBy: 6283))
        let scale: Float = playing ? 0.55 * power : 0.08
        var goal = [Float](repeating: 0, count: 64)
        for i in 0..<64 {
            let k = Float(i)
            let a = 0.5 + 0.5 * sin(t * 1.9 + k * 0.33), b = 0.5 + 0.5 * sin(t * 2.7 - k * 0.71)
            goal[i] = scale * (1 - k / 110) * (0.35 + 0.65 * a * b)
        }
        settle(goal, dt)
        for i in 0..<128 {
            let k = Float(i)
            picture.wave[i] += (scale * 0.6 * sin(k * 0.21 + t * 3) * sin(k * 0.05 + t) - picture.wave[i]) * min(1, dt * 8)
        }
        let swing = playing ? 0.42 + 0.2 * sin(t * 2.3) : 0
        picture.left += (swing - picture.left) * min(1, dt * 5)
        picture.right += (swing * 0.94 - picture.right) * min(1, dt * 5)
    }
}

/// Второй, беззвучный проигрыватель того же файла: отдаёт отсчёты заставке.
/// Основной звук при этом идёт обычным путём, без обработки.
final class SilentReader: @unchecked Sendable {
    private typealias Handle = UnsafeMutableRawPointer
    private struct API {
        typealias PlayCB = @convention(c) (Handle?, UnsafeRawPointer?, UInt32, Int64) -> Void
        typealias StampCB = @convention(c) (Handle?, Int64) -> Void
        typealias DrainCB = @convention(c) (Handle?) -> Void
        let newMedia: @convention(c) (Handle, UnsafePointer<CChar>) -> Handle?
        let option: @convention(c) (Handle, UnsafePointer<CChar>) -> Void
        let freeMedia: @convention(c) (Handle) -> Void
        let newPlayer: @convention(c) (Handle) -> Handle?
        let callbacks: @convention(c) (Handle, PlayCB?, StampCB?, StampCB?, StampCB?, DrainCB?, Handle?) -> Void
        let format: @convention(c) (Handle, UnsafePointer<CChar>, UInt32, UInt32) -> Void
        let play: @convention(c) (Handle) -> Int32
        let stop: @convention(c) (Handle) -> Void
        let free: @convention(c) (Handle) -> Void
        let time: @convention(c) (Handle) -> Int64
        let rate: @convention(c) (Handle, Float) -> Int32
        let clock: @convention(c) () -> Int64

        init?() {
            // Функции ищем во время работы: если в движке их не окажется, заставка просто станет декоративной.
            _ = VLCLibrary.shared()
            func find<T>(_ name: String, _ type: T.Type) -> T? {
                var p = dlsym(UnsafeMutableRawPointer(bitPattern: -2), name)
                if p == nil, let path = Bundle(for: VLCLibrary.self).executablePath, let lib = dlopen(path, RTLD_LAZY) { p = dlsym(lib, name) }
                return p.map { unsafeBitCast($0, to: type) }
            }
            typealias F = API
            guard let a = find("libvlc_media_new_location", (@convention(c) (Handle, UnsafePointer<CChar>) -> Handle?).self),
                  let b = find("libvlc_media_add_option", (@convention(c) (Handle, UnsafePointer<CChar>) -> Void).self),
                  let c = find("libvlc_media_release", (@convention(c) (Handle) -> Void).self),
                  let d = find("libvlc_media_player_new_from_media", (@convention(c) (Handle) -> Handle?).self),
                  let e = find("libvlc_audio_set_callbacks", (@convention(c) (Handle, F.PlayCB?, F.StampCB?, F.StampCB?, F.StampCB?, F.DrainCB?, Handle?) -> Void).self),
                  let f = find("libvlc_audio_set_format", (@convention(c) (Handle, UnsafePointer<CChar>, UInt32, UInt32) -> Void).self),
                  let g = find("libvlc_media_player_play", (@convention(c) (Handle) -> Int32).self),
                  let h = find("libvlc_media_player_stop", (@convention(c) (Handle) -> Void).self),
                  let i = find("libvlc_media_player_release", (@convention(c) (Handle) -> Void).self),
                  let j = find("libvlc_media_player_get_time", (@convention(c) (Handle) -> Int64).self),
                  let k = find("libvlc_media_player_set_rate", (@convention(c) (Handle, Float) -> Int32).self),
                  let l = find("libvlc_clock", (@convention(c) () -> Int64).self) else { return nil }
            newMedia = a; option = b; freeMedia = c; newPlayer = d; callbacks = e; format = f
            play = g; stop = h; free = i; time = j; rate = k; clock = l
        }
    }
    private static let api = API()
    static var isAvailable: Bool { api != nil }
    private static let queue = DispatchQueue(label: "app.chtets.ear", qos: .utility)

    let ring = SoundRing()
    private var player: Handle?

    init?(url: URL, from seconds: Double, options: [String], speed: Double) {
        let raw: UnsafeMutableRawPointer? = VLCLibrary.shared().instance
        guard let api = Self.api, let instance = raw else { return nil }
        guard let media = api.newMedia(instance, url.absoluteString) else { return nil }
        for o in [":no-video", ":no-spu", ":start-time=\(String(format: "%.3f", max(0, seconds)))"] + options { api.option(media, o) }
        player = api.newPlayer(media)
        api.freeMedia(media)
        guard let player else { return nil }
        let me = Unmanaged.passUnretained(self).toOpaque()
        api.callbacks(player, { me, samples, count, pts in
            guard let me, let samples, count > 0, let api = SilentReader.api else { return }
            let ahead = Double(pts - api.clock()) / 1_000_000
            Unmanaged<SilentReader>.fromOpaque(me).takeUnretainedValue().ring
                .write(samples.assumingMemoryBound(to: Int16.self), frames: Int(count), ahead: min(max(ahead, 0), 2))
        }, nil, nil, { me, _ in
            guard let me else { return }
            Unmanaged<SilentReader>.fromOpaque(me).takeUnretainedValue().ring.clear()
        }, nil, me)
        api.format(player, "S16N", UInt32(SoundRing.rate), 2)
        if speed != 1 { _ = api.rate(player, Float(speed)) }
        _ = api.play(player)
    }

    var time: Double { player.map { Double(Self.api?.time($0) ?? -1) / 1000 } ?? -1 }

    /// Останавливаем не на главном потоке: движок ждёт свои потоки. До конца остановки объект нужен обработчикам.
    func close() {
        guard let p = player, let api = Self.api else { return }
        player = nil
        Self.queue.async {
            api.stop(p)
            api.free(p)
            withExtendedLifetime(self) {}
        }
    }
}

/// Держит беззвучный проигрыватель вровень с основным.
@MainActor
final class Ear: ObservableObject {
    private let deck: Deck
    private var reader: SilentReader?
    private var source: URL?
    private var users = 0
    private let analyzer = SoundAnalyzer()
    private var lastFrame = 0.0
    private var startedAt = 0.0
    private var startedFrom = 0.0
    private var failures = 0
    private var mainMark = (value: -1.0, at: 0.0)
    private var readerMark = (value: -1.0, at: 0.0)
    private var gaps: [Double] = []
    /// Насколько беззвучный проигрыватель впереди основного.
    private(set) var lead = 0.0
    private(set) var isLive = false
    var listen = "wifi"
    var power = 1.0

    init(deck: Deck) { self.deck = deck }
    deinit { reader?.close() }

    func open() { users += 1 }
    func close() {
        users = max(0, users - 1)
        if users == 0 { drop() }
    }

    private func drop() {
        reader?.close()
        reader = nil
        source = nil
        gaps = []
        mainMark = (-1, 0)
        readerMark = (-1, 0)
        isLive = false
    }

    private func follow(_ now: Double) {
        guard users > 0, deck.isActive, !deck.isBuffering, let target = deck.listening,
              !target.isWeb || listen == "always" || (listen == "wifi" && !deck.isExpensive) else { if reader != nil { drop() }; return }
        if source != target.url { failures = 0 }
        if reader == nil || source != target.url {
            guard failures < 4 else { return }
            drop()
            source = target.url
            // Запускаем чуть впереди: отстать и подождать легко, а догнать нельзя.
            startedFrom = deck.canSeek ? deck.engineTime + 0.6 : 0
            startedAt = now
            reader = SilentReader(url: target.url, from: startedFrom, options: target.options, speed: deck.canSeek ? deck.prefs.speed : 1)
            if reader == nil { failures = 9 }
            return
        }
        guard deck.canSeek, let reader else { lead = 0; return }
        // Время движка меняется рывками, поэтому между ними считаем сами.
        let a = deck.engineTime, b = reader.time
        if a != mainMark.value { mainMark = (a, now) }
        if b != readerMark.value { readerMark = (b, now) }
        guard a > 0, b > 0, now - startedAt > 1 else { return }
        let speed = deck.prefs.speed
        gaps.append((b + (now - readerMark.at) * speed) - (a + (now - mainMark.at) * speed))
        if gaps.count > 40 { gaps.removeFirst() }
        guard gaps.count >= 20 else { return }
        let middle = gaps.sorted()[gaps.count / 2] / speed
        lead = middle
        if middle < -0.15 || middle > 1.8 { failures += 1; drop() }
    }

    /// Вызывается на каждый кадр заставки.
    func frame() -> SoundPicture {
        let now = ProcessInfo.processInfo.systemUptime
        let dt = Float(min(max(now - lastFrame, 0.001), 0.1))
        // Две заставки подряд не должны ускорять анализ.
        guard now - lastFrame > 0.004 else { return analyzer.picture }
        lastFrame = now
        follow(now)
        if let part = reader?.ring.read(SoundAnalyzer.window, at: now - max(0, lead)) {
            isLive = true
            analyzer.feed(left: part.left, right: part.right, power: Float(power), dt: dt)
        } else {
            isLive = false
            analyzer.idle(time: now, playing: deck.isActive, power: Float(power), dt: dt)
        }
        return analyzer.picture
    }
}
