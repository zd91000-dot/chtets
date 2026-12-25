import SwiftUI
import MetalKit
import AVFoundation
import ImageIO

/// Пейзаж заставки и то, как его оживлять. Встроенные пейзажи рассчитаны программой scripts/nature.
struct NaturePhoto: Codable, Equatable {
    var file: String
    var theme: String
    /// Где по горизонтали главное: на узком экране снимок обрезается вокруг этой точки.
    var focus: Double
    /// До какой высоты снизу (0...1) на снимке вода.
    var water: Double
    var effect: Int

    /// Карта планов рядом с картиной: глубина, вода и небо.
    var planURL: URL? { file.hasPrefix("/") ? nil : Bundle.main.url(forResource: "Nature/" + (file as NSString).deletingPathExtension + "-plan", withExtension: "png") }
    var sway: Float { theme == "beach" ? 1 : 0 }

    var url: URL? { file.hasPrefix("/") ? URL(fileURLWithPath: file) : Bundle.main.url(forResource: "Nature/" + file, withExtension: nil) }

    static let bundled: [NaturePhoto] = {
        guard let u = Bundle.main.url(forResource: "Nature/scenes", withExtension: "json"), let d = try? Data(contentsOf: u) else { return [] }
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
        guard let image = Self.shrink(data), let jpg = UIImage(cgImage: image).jpegData(compressionQuality: 0.92),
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

    nonisolated static func shrink(_ data: Data, side: Int = 3600) -> CGImage? {
        guard let s = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: side]
        return CGImageSourceCreateThumbnailAtIndex(s, 0, options as CFDictionary)
    }

    func photos(_ scene: VisualScene) -> [NaturePhoto] {
        switch scene.theme {
        case "": return []
        case "own": return own.map { NaturePhoto(file: $0.path, theme: "own", focus: 0.5, water: 0, effect: 3) }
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
    struct Slide { let photo: NaturePhoto; let texture: MTLTexture; let plan: MTLTexture?; let started: Double }
    static let fade = 2.6

    private let device: MTLDevice
    private let queue: MTLCommandQueue?
    private var key = ""
    private var order: [NaturePhoto] = []
    private var at = 0
    private var loading = false
    private var failures = 0
    private var ready: (photo: NaturePhoto, texture: MTLTexture, plan: MTLTexture?)?
    private(set) var current: Slide?
    private(set) var next: Slide?

    init(_ device: MTLDevice) {
        self.device = device
        queue = device.makeCommandQueue()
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
        guard let queue else { return }
        // Картина в полном разрешении раскрывается в фоне, чтобы заставка не дёргалась.
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let texture = Self.texture(url, queue)
            let plan = photo.planURL.flatMap { Self.texture($0, queue) }
            DispatchQueue.main.async {
                guard let self, self.key == mine else { return }
                self.loading = false
                if let texture { self.ready = (photo, texture, plan); self.failures = 0 } else { self.failures += 1 }
            }
        }
    }

    /// Раскладывает картинку в точки с известным порядком цветов: MTKTextureLoader у WebP путал красный с синим.
    static func texture(_ url: URL, _ queue: MTLCommandQueue) -> MTLTexture? {
        guard let data = try? Data(contentsOf: url), let image = NatureStore.shrink(data) else { return nil }
        let w = image.width, h = image.height
        guard let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue) else { return nil }
        c.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: w, height: h, mipmapped: true)
        guard let bytes = c.data, let t = queue.device.makeTexture(descriptor: d) else { return nil }
        t.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: bytes, bytesPerRow: w * 4)
        guard let b = queue.makeCommandBuffer(), let mips = b.makeBlitCommandEncoder() else { return nil }
        mips.generateMipmaps(for: t)
        mips.endEncoding()
        b.commit()
        b.waitUntilCompleted()
        return t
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
            if let r = ready { current = Slide(photo: r.photo, texture: r.texture, plan: r.plan, started: time); ready = nil } else { load() }
            return 0
        }
        let foreign: Bool = !order.contains(c.photo)
        if order.count > 1 || foreign {
            let due: Bool = foreign || (every > 0 && time - c.started > every)
            if ready == nil, foreign || (every > 0 && time - c.started > every - 6) { load() }
            if due, let r = ready { next = Slide(photo: r.photo, texture: r.texture, plan: r.plan, started: time); ready = nil }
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
