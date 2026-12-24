import AVFoundation

/// Тихий фон под голосом: музыка или звуки природы. Играет только вместе с книгой.
@MainActor
final class Backdrop: ObservableObject {
    static let shared = Backdrop()

    struct Sound: Identifiable {
        let id, title, icon: String
        let isMusic: Bool
    }
    static let sounds: [Sound] = [
        .init(id: "piano", title: "Тихое пианино", icon: "pianokeys", isMusic: true),
        .init(id: "strings", title: "Тёплые струны", icon: "music.quarternote.3", isMusic: true),
        .init(id: "harp", title: "Арфа", icon: "music.note", isMusic: true),
        .init(id: "space", title: "Ночное небо", icon: "sparkles", isMusic: true),
        .init(id: "mystery", title: "Тайна", icon: "theatermasks", isMusic: true),
        .init(id: "rain", title: "Дождь", icon: "cloud.rain", isMusic: false),
        .init(id: "sea", title: "Море", icon: "water.waves", isMusic: false),
        .init(id: "fire", title: "Камин", icon: "flame", isMusic: false),
        .init(id: "night", title: "Летняя ночь", icon: "moon.stars", isMusic: false)
    ]
    /// Запись повторяется с плавным переходом такой длины.
    static let overlap = 4.0

    @Published private(set) var playing: String?
    private(set) var current: AVAudioPlayer?
    private var fading: [AVAudioPlayer] = []
    private var loop: Task<Void, Never>?
    private var preview: Task<Void, Never>?
    private var level: Float = 0

    static func url(_ id: String) -> URL? { Bundle.main.url(forResource: "Backdrops/" + id, withExtension: "m4a") }

    /// Ползунок сделан плавнее в тихой части, где слышна каждая ступень.
    static func gain(_ volume: Double) -> Float { Float(pow(min(1, max(0, volume)), 1.5)) }

    /// Подстраивает фон под настройки и состояние чтения.
    func follow(_ prefs: Prefs, reading: Bool) {
        preview?.cancel()
        guard reading, prefs.backdropOn else { stop(); return }
        start(prefs.backdrop, volume: prefs.backdropVolume)
    }

    /// Даёт послушать фон, пока книга на паузе.
    func sample(_ prefs: Prefs) {
        preview?.cancel()
        AudioHub.shared.pauseAll()
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
        try? AVAudioSession.sharedInstance().setActive(true)
        start(prefs.backdrop, volume: prefs.backdropVolume)
        preview = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 10_000_000_000)
            if !Task.isCancelled { self?.stop() }
        }
    }

    func setVolume(_ volume: Double) {
        level = Self.gain(volume)
        current?.setVolume(level, fadeDuration: 0.2)
    }

    private func start(_ id: String, volume: Double) {
        if playing == id, current?.isPlaying == true { setVolume(volume); return }
        stop()
        level = Self.gain(volume)
        guard launch(id, fade: 1.5) else { return }
        playing = id
        loop = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 500_000_000)
                guard let self, !Task.isCancelled else { return }
                guard let p = self.current else { continue }
                if !p.isPlaying || p.duration - p.currentTime <= Self.overlap {
                    self.release(p, fade: Self.overlap - 0.5)
                    if !self.launch(id, fade: Self.overlap - 0.5) { self.stop(); return }
                }
            }
        }
    }

    func stop() {
        loop?.cancel()
        loop = nil
        playing = nil
        if let p = current { release(p, fade: 0.8) }
        current = nil
    }

    private func launch(_ id: String, fade: Double) -> Bool {
        guard let url = Self.url(id), let p = try? AVAudioPlayer(contentsOf: url) else { return false }
        p.volume = 0
        guard p.play() else { return false }
        p.setVolume(level, fadeDuration: fade)
        current = p
        return true
    }

    private func release(_ p: AVAudioPlayer, fade: Double) {
        fading.append(p)
        p.setVolume(0, fadeDuration: fade)
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64((fade + 0.1) * 1_000_000_000))
            p.stop()
            self?.fading.removeAll { $0 === p }
        }
    }
}
