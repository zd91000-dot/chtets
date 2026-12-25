import SwiftUI
import MetalKit
import AVFoundation
import ImageIO

/// Снимок природы и то, как его оживлять.
struct NaturePhoto: Codable, Equatable {
    var file: String
    var theme: String
    /// Где по горизонтали главное: на узком экране снимок обрезается вокруг этой точки.
    var focus: Double
    /// До какой высоты снизу (0...1) на снимке вода.
    var water: Double
    var effect: Int
    var title: String
    var author: String
    var license: String
    var page: String

    var url: URL? { file.hasPrefix("/") ? URL(fileURLWithPath: file) : Bundle.main.url(forResource: "Nature/" + file, withExtension: nil) }

    static let bundled: [NaturePhoto] = {
        guard let u = Bundle.main.url(forResource: "Nature/photos", withExtension: "json"), let d = try? Data(contentsOf: u) else { return [] }
        return (try? JSONDecoder().decode([NaturePhoto].self, from: d)) ?? []
    }()
}

/// Свои фотографии и видео для заставки.
@MainActor
final class NatureStore: ObservableObject {
    static let shared = NatureStore()
    @Published private(set) var own: [URL] = []
    @Published private(set) var video: URL?
    @Published var message: String?
    let root: URL

    init(root: URL? = nil) {
        self.root = root ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Visual", isDirectory: true)
        try? FileManager.default.createDirectory(at: self.root, withIntermediateDirectories: true)
        reload()
    }

    private func reload() {
        let all = ((try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []).sorted { $0.lastPathComponent < $1.lastPathComponent }
        own = all.filter { $0.pathExtension == "jpg" }
        video = all.last { $0.lastPathComponent.hasPrefix("video-") }
    }

    /// Уменьшает снимок до размера экрана и сохраняет у себя.
    @discardableResult
    func add(_ data: Data) -> Bool {
        let name = String(format: "%.0f-", Date().timeIntervalSince1970 * 1000) + String(UUID().uuidString.prefix(6)) + ".jpg"
        guard let image = Self.shrink(data), let jpg = UIImage(cgImage: image).jpegData(compressionQuality: 0.88),
              (try? jpg.write(to: root.appendingPathComponent(name))) != nil else { return false }
        reload()
        return true
    }
    func remove(_ url: URL) {
        try? FileManager.default.removeItem(at: url)
        reload()
    }
    func setVideo(_ from: URL) {
        let new = root.appendingPathComponent("video-\(Int(Date().timeIntervalSince1970)).\(from.pathExtension.isEmpty ? "mov" : from.pathExtension)")
        let old = video
        do {
            try FileManager.default.moveItem(at: from, to: new)
            if let old, old != new { try? FileManager.default.removeItem(at: old) }
        } catch { message = "Видео не удалось сохранить. Проверьте свободное место." }
        reload()
    }
    func removeVideo() {
        if let video { try? FileManager.default.removeItem(at: video) }
        reload()
    }

    nonisolated static func shrink(_ data: Data, side: Int = 2400) -> CGImage? {
        guard let s = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: side]
        return CGImageSourceCreateThumbnailAtIndex(s, 0, options as CFDictionary)
    }

    func photos(_ scene: VisualScene) -> [NaturePhoto] {
        switch scene.theme {
        case "": return []
        case "own": return own.map { NaturePhoto(file: $0.path, theme: "own", focus: 0.5, water: 0, effect: 3, title: "", author: "", license: "", page: "") }
        case "all": return NaturePhoto.bundled
        default: return NaturePhoto.bundled.filter { $0.theme == scene.theme }
        }
    }
    /// Пустые «Мои фото» и «Моё видео» при листании пропускаются.
    func isReady(_ scene: VisualScene) -> Bool {
        if scene.theme.isEmpty { return true }
        return scene.theme == "video" ? video != nil : !photos(scene).isEmpty
    }
}

/// Показ снимков по кругу с наплывом. Следующий снимок готовится заранее.
final class NatureSlides {
    struct Slide { let photo: NaturePhoto; let texture: MTLTexture; let started: Double }
    static let fade = 2.6

    private let device: MTLDevice
    private let loader: MTKTextureLoader
    private var key = ""
    private var order: [NaturePhoto] = []
    private var at = 0
    private var loading = false
    private var failures = 0
    private var ready: (photo: NaturePhoto, texture: MTLTexture)?
    private(set) var current: Slide?
    private(set) var next: Slide?

    init(_ device: MTLDevice) {
        self.device = device
        loader = MTKTextureLoader(device: device)
    }

    func set(_ key: String, _ photos: [NaturePhoto]) {
        guard key != self.key else { return }
        self.key = key
        order = photos.shuffled()
        at = 0
        failures = 0
        loading = false
        ready = nil
        next = nil
        // Прежний снимок остаётся на экране, пока не готов новый.
        if photos.isEmpty { current = nil } else { load() }
    }

    private func load() {
        guard !loading, ready == nil, !order.isEmpty, failures < order.count else { return }
        loading = true
        let photo = order[at % order.count], mine = key
        at += 1
        guard let url = photo.url else { loading = false; failures += 1; return }
        let options: [MTKTextureLoader.Option: Any] = [.SRGB: false, .generateMipmaps: true, .textureStorageMode: NSNumber(value: MTLStorageMode.private.rawValue)]
        loader.newTexture(URL: url, options: options) { [weak self] texture, _ in
            DispatchQueue.main.async {
                guard let self, self.key == mine else { return }
                self.loading = false
                if let texture { self.ready = (photo, texture); self.failures = 0 } else { self.failures += 1 }
            }
        }
    }

    /// every: сколько секунд держать снимок, 0 не менять. Возвращает долю наплыва.
    func update(_ time: Double, every: Double) -> Float {
        if let n = next {
            let k = (time - n.started) / Self.fade
            if k < 1 { return Float(max(k, 0)) }
            current = n
            next = nil
        }
        guard let c = current else {
            if let r = ready { current = Slide(photo: r.photo, texture: r.texture, started: time); ready = nil } else { load() }
            return 0
        }
        let foreign: Bool = !order.contains(c.photo)
        if order.count > 1 || foreign {
            let due: Bool = foreign || (every > 0 && time - c.started > every)
            if ready == nil, foreign || (every > 0 && time - c.started > every - 6) { load() }
            if due, let r = ready { next = Slide(photo: r.photo, texture: r.texture, started: time); ready = nil }
        }
        return 0
    }
}

/// Своё видео под рисунком заставки: без звука и по кругу.
struct LoopingVideo: UIViewRepresentable {
    let url: URL

    final class Screen: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var player: AVQueuePlayer?
        var looper: AVPlayerLooper?
        var url: URL?
        var watch: NSObjectProtocol?

        func show(_ url: URL) {
            guard url != self.url, let layer = layer as? AVPlayerLayer else { return }
            self.url = url
            let p = AVQueuePlayer()
            p.isMuted = true
            p.allowsExternalPlayback = false
            p.preventsDisplaySleepDuringVideoPlayback = false
            looper = AVPlayerLooper(player: p, templateItem: AVPlayerItem(url: url))
            layer.videoGravity = .resizeAspectFill
            layer.player = p
            player = p
            p.play()
            if watch == nil {
                watch = NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in self?.player?.play() }
            }
        }
        func stop() {
            player?.pause()
            looper?.disableLooping()
            if let watch { NotificationCenter.default.removeObserver(watch) }
            watch = nil
        }
    }

    func makeUIView(context: Context) -> Screen { let v = Screen(); v.backgroundColor = .black; v.isUserInteractionEnabled = false; v.show(url); return v }
    func updateUIView(_ v: Screen, context: Context) { v.show(url) }
    static func dismantleUIView(_ v: Screen, coordinator: ()) { v.stop() }
}

/// Кто снял фотографии: этого требуют их лицензии.
struct NatureCredits: View {
    var body: some View {
        List(NaturePhoto.bundled, id: \.file) { p in
            VStack(alignment: .leading, spacing: 3) {
                Text(p.title)
                Text("\(p.author) · \(p.license)").font(.footnote).foregroundStyle(.secondary)
                if let u = URL(string: p.page) { Link("Открыть на Викискладе", destination: u).font(.footnote) }
            }
        }
        .navigationTitle("Авторы фотографий")
        .overlay { if NaturePhoto.bundled.isEmpty { Text("Фотографий нет").foregroundStyle(.secondary) } }
    }
}
