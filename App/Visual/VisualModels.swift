import SwiftUI
import UIKit

struct VisualScene: Identifiable, Equatable {
    let id: Int
    let name: String
    /// Тема фотографий, для рисованных заставок пусто.
    var theme = ""
    static let drawn: [VisualScene] = ["Столбики", "Неоновое кольцо", "Шёлковые волны", "Осциллограф", "Огни студии", "Северное сияние", "Лавовая лампа",
        "Полёт к звёздам", "Закат на море", "Боке", "Жидкие краски", "Туннель", "Салют", "Калейдоскоп", "Дождь за окном", "Туманность", "Пластинка",
        "Живая обложка", "Стрелочные индикаторы", "Сфера"].enumerated().map { VisualScene(id: $0.offset, name: $0.element) }
    static let nature: [VisualScene] = [("Пальмы и пляжи", "beach"), ("Снежные горы", "snow"), ("Лыжи", "ski"), ("Горные дороги", "roads"), ("Восходы и закаты", "sunset"),
        ("Леса и озёра", "forest"), ("Море и вода", "sea"), ("Голуби", "doves"), ("Животные", "animals"), ("Небо севера", "aurora"), ("Вся природа", "all"), ("Мои фото", "own"), ("Моё видео", "video")]
        .enumerated().map { VisualScene(id: 20 + $0.offset, name: $0.element.0, theme: $0.element.1) }
    static let all: [VisualScene] = drawn + nature
    var isPhoto: Bool { !theme.isEmpty && theme != "video" }
    static func named(_ id: Int) -> VisualScene { all.indices.contains(id) ? all[id] : all[0] }
}

struct VisualPalette: Identifiable {
    let id: String
    let name: String
    let colors: [UInt32]
    static let all: [VisualPalette] = [
        .init(id: "timbre", name: "Тембр", colors: [0x5C40F2, 0xF2479E, 0xFFA840]), .init(id: "aurora", name: "Сияние", colors: [0x19E68C, 0x1FA8F2, 0x9940F2]),
        .init(id: "ocean", name: "Океан", colors: [0x0D66E6, 0x1AD1E0, 0x8CF2D9]), .init(id: "fire", name: "Огонь", colors: [0xF22E14, 0xFF8C14, 0xFFE066]),
        .init(id: "neon", name: "Неон", colors: [0xFF14A6, 0x14E6FF, 0x8C33FF]), .init(id: "forest", name: "Лес", colors: [0x1F9E4D, 0xB3E040, 0x147373]),
        .init(id: "gold", name: "Золото", colors: [0xE6AD33, 0xFFEBB3, 0x994D14]), .init(id: "ice", name: "Лёд", colors: [0x99D9FF, 0xF2FAFF, 0x4080E6]),
        .init(id: "sakura", name: "Сакура", colors: [0xFF8CB3, 0xFFD9E6, 0xB366D9]), .init(id: "studio", name: "Студия", colors: [0x26D94D, 0xF2D926, 0xF2331F]),
        .init(id: "mono", name: "Белый", colors: [0xFFFFFF, 0x9EA6B3, 0xDBE0EB])
    ]
}

struct SavedPalette: Codable, Equatable, Identifiable {
    var id = "my-" + UUID().uuidString
    var name: String
    var colors: [UInt32]
}

struct VisualPrefs: Codable, Equatable {
    /// Показывать заставку на экране плеера вместо обложки.
    var onDeck = false
    var scene = 0
    /// Имя палитры, cover (цвета обложки) или custom.
    var palette = "timbre"
    var custom: [UInt32] = [0x5C40F2, 0xF2479E, 0xFFA840]
    var saved: [SavedPalette] = []
    /// Свои цвета для каждой заставки: номер заставки и имя палитры.
    var separate = false
    var byScene: [String: String] = [:]
    /// Сдвиг оттенка в градусах, насыщенность и скорость перелива.
    var hue = 0.0
    var saturation = 1.0
    var flow = 0.0
    var back: UInt32 = 0x101830
    var backPower = 0.0
    var textColor: UInt32 = 0xFFFFFF
    /// Фотографии: сколько секунд держать, эффект (-1 подходящий к снимку, 0 нет), рисунок звука поверх, окраска палитрой, движение камеры, затемнение.
    var photoEvery = 20
    var photoEffect = -1
    var photoOverlay = 1
    var photoTint = 0.0
    var photoMotion = 1.0
    var photoDim = 0.25
    var power = 1.0
    var speed = 1.0
    var light = 1.0
    var bars = 32
    /// 0 нет, -1 с каждой новой песней, иначе минуты.
    var change = 0
    var shuffle = false
    var info = "always"
    var infoPlace = "bottom"
    var infoSize = "normal"
    var showCover = true
    var showClock = false
    var keepAwake = true
    /// Через сколько секунд заставка сама раскроется на весь экран, 0 никогда.
    var auto = 0
    var smooth = true
    /// Чёткость: max все точки экрана, balance чуть меньше, save бережёт заряд.
    var sharp = "max"
    /// Когда слушать интернет-звук второй раз ради заставки: wifi, always, never.
    var listen = "wifi"
}

@MainActor
final class VisualStore: ObservableObject {
    @Published var prefs: VisualPrefs { didSet { if prefs != oldValue { Stored.save(prefs, "visualPrefs") } } }
    init() { prefs = Stored.load("visualPrefs", fallback: VisualPrefs()) }

    func step(_ d: Int) {
        let n = VisualScene.all.count
        var s = prefs.scene
        for _ in 0..<n {
            s = ((s + d) % n + n) % n
            if NatureStore.shared.isReady(VisualScene.named(s)) { break }
        }
        prefs.scene = s
    }
    /// Автоматическая смена заставки.
    func advance() {
        if prefs.shuffle { prefs.scene = VisualScene.all.filter { $0.id != prefs.scene && NatureStore.shared.isReady($0) }.map(\.id).randomElement() ?? 0 } else { step(1) }
    }
    func reset() {
        let old = prefs
        prefs = VisualPrefs()
        // Сохранённые палитры человек создавал сам, сброс их не трогает.
        prefs.scene = old.scene
        prefs.saved = old.saved
    }

    /// Палитра, которая действует для выбранной сейчас заставки.
    var palette: String {
        get { prefs.separate ? prefs.byScene[String(prefs.scene)] ?? prefs.palette : prefs.palette }
        set { if prefs.separate { prefs.byScene[String(prefs.scene)] = newValue } else { prefs.palette = newValue } }
    }
    func swatches(_ id: String) -> [UInt32] {
        if id == "custom" { return prefs.custom }
        if let mine = prefs.saved.first(where: { $0.id == id }) { return mine.colors }
        return (VisualPalette.all.first { $0.id == id } ?? VisualPalette.all[0]).colors
    }
    /// Начинаем править: свои цвета получают то, что сейчас на экране.
    func setCustom(_ i: Int, _ hex: UInt32) {
        if palette != "custom" {
            prefs.custom = palette == "cover" ? prefs.custom : swatches(palette)
            palette = "custom"
        }
        if prefs.custom.indices.contains(i) { prefs.custom[i] = hex }
    }
    func randomColors() {
        let start = Double.random(in: 0..<1), gap = Double.random(in: 0.12...0.38)
        prefs.custom = (0..<3).map { i in
            Self.hex(Color(hue: (start + gap * Double(i)).truncatingRemainder(dividingBy: 1), saturation: Double.random(in: 0.55...0.95), brightness: Double.random(in: 0.85...1)))
        }
        palette = "custom"
    }
    func savePalette(_ name: String) {
        let text = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let new = SavedPalette(name: text.isEmpty ? "Моя \(prefs.saved.count + 1)" : text, colors: prefs.custom)
        prefs.saved.append(new)
        palette = new.id
    }
    func deletePalette(_ id: String) {
        prefs.saved.removeAll { $0.id == id }
        if prefs.palette == id { prefs.palette = "timbre" }
        prefs.byScene = prefs.byScene.filter { $0.value != id }
    }

    /// Поворот оттенка и насыщенность с сохранением яркости.
    nonisolated static func adjust(_ c: SIMD3<Float>, hue: Double, saturation: Double) -> SIMD3<Float> {
        let a = Float(hue.truncatingRemainder(dividingBy: 360) * .pi / 180), k = Float(saturation)
        let y = 0.299 * c.x + 0.587 * c.y + 0.114 * c.z
        let i = 0.596 * c.x - 0.274 * c.y - 0.322 * c.z
        let q = 0.211 * c.x - 0.523 * c.y + 0.312 * c.z
        let i2 = (i * cos(a) - q * sin(a)) * k, q2 = (i * sin(a) + q * cos(a)) * k
        let r = y + 0.956 * i2 + 0.621 * q2, g = y - 0.272 * i2 - 0.647 * q2, b = y - 1.106 * i2 + 1.703 * q2
        return SIMD3(min(max(r, 0), 1), min(max(g, 0), 1), min(max(b, 0), 1))
    }

    func colors(_ cover: UIImage?) -> [SIMD3<Float>] {
        if palette == "cover", let cover, let found = Self.dominant(cover) { return found }
        let list = swatches(palette)
        return (0..<3).map { Self.rgb(list.indices.contains($0) ? list[$0] : 0xFFFFFF) }
    }

    nonisolated static func rgb(_ hex: UInt32) -> SIMD3<Float> {
        SIMD3(Float((hex >> 16) & 255) / 255, Float((hex >> 8) & 255) / 255, Float(hex & 255) / 255)
    }
    nonisolated static func hex(_ c: Color) -> UInt32 {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(c).getRed(&r, green: &g, blue: &b, alpha: &a)
        func byte(_ v: CGFloat) -> UInt32 { UInt32((min(max(v, 0), 1) * 255).rounded()) }
        return byte(r) << 16 | byte(g) << 8 | byte(b)
    }
    nonisolated static func color(_ hex: UInt32) -> Color {
        let v = rgb(hex)
        return Color(red: Double(v.x), green: Double(v.y), blue: Double(v.z))
    }

    nonisolated static func pixels(_ image: UIImage, side: Int) -> [UInt8]? {
        guard let cg = image.cgImage else { return nil }
        var data = [UInt8](repeating: 0, count: side * side * 4)
        let done: Bool = data.withUnsafeMutableBytes { raw in
            guard let c = CGContext(data: raw.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            c.interpolationQuality = side > 100 ? .high : .medium
            c.draw(cg, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        return done ? data : nil
    }

    /// Три самых ярких и непохожих цвета обложки.
    nonisolated static func dominant(_ image: UIImage) -> [SIMD3<Float>]? {
        guard let data = pixels(image, side: 12) else { return nil }
        var all: [(color: SIMD3<Float>, score: Float)] = []
        for i in stride(from: 0, to: data.count, by: 4) {
            let c = SIMD3<Float>(Float(data[i]) / 255, Float(data[i + 1]) / 255, Float(data[i + 2]) / 255)
            all.append((c, (c.max() - c.min()) * 1.5 + c.max() * 0.5))
        }
        all.sort { $0.score > $1.score }
        var picked: [SIMD3<Float>] = []
        for limit: Float in [0.45, 0.25, 0.1, -1] {
            for item in all where picked.count < 3 {
                let far: Bool = picked.allSatisfy { p in
                    let d = p - item.color
                    return (d * d).sum().squareRoot() > limit
                }
                if far { picked.append(item.color) }
            }
        }
        // Тёмная обложка не должна гасить заставку.
        return picked.map { c in
            let top = max(c.max(), 0.02)
            return top < 0.6 ? c * (0.6 / top) : c
        }
    }
}
