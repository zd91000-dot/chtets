import XCTest
import Metal
@testable import BookVoice

@MainActor
final class VisualTests: XCTestCase {
    private func tone(_ hz: Double, count: Int, volume: Float = 0.5) -> [Float] {
        (0..<count).map { volume * Float(sin(2 * Double.pi * hz * Double($0) / SoundRing.rate)) }
    }

    func testAnalyzerFindsTone() {
        let a = SoundAnalyzer()
        for hz in [120.0, 1000, 8000] {
            let s = a.spectrum(tone(hz, count: SoundAnalyzer.window))
            let top = s.indices.max { s[$0] < s[$1] } ?? 0
            XCTAssertLessThan(abs(log2(Double(SoundAnalyzer.edge(top)) / hz)), 0.35, "\(hz) Гц в полосе \(top)")
        }
        let loud = tone(1000, count: 2048), quiet = [Float](repeating: 0, count: 2048)
        for _ in 0..<60 { a.feed(left: loud, right: quiet, power: 1, dt: 1 / 60) }
        XCTAssertGreaterThan(a.picture.level, 0.01)
        XCTAssertGreaterThan(a.picture.left, a.picture.right + 0.3)
        for _ in 0..<240 { a.idle(time: 1, playing: false, power: 1, dt: 1 / 60) }
        XCTAssertLessThan(a.picture.bands.max() ?? 1, 0.15, "на паузе полосы опускаются")
    }

    func testRingKeepsTime() {
        let ring = SoundRing()
        var data = [Int16](repeating: 0, count: 8000)
        for i in 0..<4000 { data[i * 2] = Int16(i); data[i * 2 + 1] = Int16(-i) }
        ring.write(data, frames: 4000, ahead: 0, now: 100)
        let end = 100 + 4000 / SoundRing.rate
        let part = ring.read(100, at: end)
        XCTAssertEqual(Double(part?.left.last ?? 0) * 32768, 3999, accuracy: 1)
        XCTAssertEqual(Double(part?.right.last ?? 0) * 32768, -3999, accuracy: 1)
        XCTAssertEqual(Double(ring.read(100, at: end - 1000 / SoundRing.rate)?.left.last ?? 0) * 32768, 2999, accuracy: 1)
        XCTAssertNil(ring.read(100, at: end + 1), "звука из будущего нет")
    }

    func testColors() {
        let same = VisualStore.adjust(SIMD3(0.3, 0.6, 0.9), hue: 360, saturation: 1)
        XCTAssertEqual(same.x, 0.3, accuracy: 0.02)
        XCTAssertEqual(same.z, 0.9, accuracy: 0.02)
        let gray = VisualStore.adjust(SIMD3(1, 0, 0), hue: 0, saturation: 0)
        XCTAssertEqual(gray.x, gray.z, accuracy: 0.01)
        XCTAssertEqual(VisualStore.hex(VisualStore.color(0x5C40F2)), 0x5C40F2)

        let v = VisualStore(), before = v.prefs
        defer { v.prefs = before }
        v.prefs = VisualPrefs()
        v.palette = "fire"
        v.setCustom(1, 0x00FF00)
        XCTAssertEqual(v.palette, "custom")
        XCTAssertEqual(v.prefs.custom, [0xF22E14, 0x00FF00, 0xFFE066], "правка начинается с выбранной палитры")
        v.savePalette("Моя")
        XCTAssertEqual(v.swatches(v.palette), v.prefs.custom)
        v.prefs.separate = true
        v.step(1)
        v.palette = "ice"
        v.step(-1)
        XCTAssertNotEqual(v.palette, "ice")
        v.reset()
        XCTAssertEqual(v.prefs.saved.count, 1, "сброс не удаляет свои палитры")
        v.palette = v.prefs.saved[0].id
        v.deletePalette(v.prefs.saved[0].id)
        XCTAssertEqual(v.palette, "timbre")
        v.prefs.scene = 0
        v.step(-1)
        XCTAssertEqual(v.prefs.scene, VisualScene.all.count - 1)
    }

    /// Каждая заставка собирается и рисует не пустой экран.
    func testEverySceneDraws() throws {
        guard let device = VisualShader.device else { throw XCTSkip("Нет видеокарты") }
        let state = try VisualShader.pipeline(device)
        let w = 90, h = 160
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: w, height: h, mipmapped: false)
        d.usage = [.renderTarget, .shaderRead]
        let target = try XCTUnwrap(device.makeTexture(descriptor: d))
        let c = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: 2, height: 2, mipmapped: false)
        let cover = try XCTUnwrap(device.makeTexture(descriptor: c))
        cover.replace(region: MTLRegionMake2D(0, 0, 2, 2), mipmapLevel: 0, withBytes: [UInt8](repeating: 180, count: 16), bytesPerRow: 8)
        let queue = try XCTUnwrap(device.makeCommandQueue())
        let out = try XCTUnwrap(device.makeBuffer(length: w * h * 4, options: .storageModeShared))
        var sound = SoundPicture()
        for i in 0..<64 { sound.bands[i] = 0.7 - Float(i) / 128; sound.peaks[i] = 0.8 }
        sound.bass = 0.5; sound.level = 0.5; sound.left = 0.5; sound.right = 0.6
        var dark: [String] = []
        for s in VisualScene.all {
            var look = VisualRenderer.Look()
            look.scene = s.id
            look.colors = [SIMD3(0.36, 0.25, 0.95), SIMD3(0.95, 0.28, 0.62), SIMD3(1, 0.66, 0.25)]
            let u = VisualShader.uniforms(look, sound, size: CGSize(width: w, height: h), time: 31.7)
            XCTAssertEqual(u.count, 284)
            let pass = MTLRenderPassDescriptor()
            pass.colorAttachments[0].texture = target
            pass.colorAttachments[0].loadAction = .clear
            pass.colorAttachments[0].storeAction = .store
            let b = try XCTUnwrap(queue.makeCommandBuffer())
            let e = try XCTUnwrap(b.makeRenderCommandEncoder(descriptor: pass))
            e.setRenderPipelineState(state)
            e.setFragmentBytes(u, length: u.count * 4, index: 0)
            e.setFragmentTexture(cover, index: 0)
            e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            e.endEncoding()
            let copy = try XCTUnwrap(b.makeBlitCommandEncoder())
            copy.copy(from: target, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(), sourceSize: MTLSize(width: w, height: h, depth: 1),
                      to: out, destinationOffset: 0, destinationBytesPerRow: w * 4, destinationBytesPerImage: w * h * 4)
            copy.endEncoding()
            b.commit()
            b.waitUntilCompleted()
            let bytes = UnsafeBufferPointer(start: out.contents().assumingMemoryBound(to: UInt8.self), count: w * h * 4)
            var top = 0
            for i in stride(from: 0, to: bytes.count, by: 4) { top = max(top, Int(max(bytes[i], bytes[i + 1], bytes[i + 2]))) }
            if top < 90 { dark.append("\(s.name) \(top)") }
        }
        XCTAssertTrue(dark.isEmpty, "\(dark)")
        for s in VisualScene.all { XCTAssertNotNil(UIImage(named: "scene-\(s.id).jpg"), s.name) }
    }

    /// Заставка слышит ту же песню и идёт вровень с ней.
    func testEarHearsSong() async throws {
        let dir = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "Video", withExtension: nil))
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ear-" + UUID().uuidString)
        let music = MusicLibrary(root: root)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        // Дорожка на 40 секунд с ровным тоном 440 Гц.
        try FileManager.default.copyItem(at: dir.appendingPathComponent("long.mp4"), to: root.appendingPathComponent("long.m4a"))
        let deck = Deck(music: music, radio: RadioStore())
        deck.prefs = MediaPrefs()
        let t = Track(id: UUID(), title: "Тон", artist: "", file: "long.m4a", format: "M4A", duration: 40)
        let ear = Ear(deck: deck)
        print("WEB заставка: функции движка \(SilentReader.isAvailable ? "найдены" : "НЕ найдены")")
        XCTAssertTrue(SilentReader.isAvailable)
        ear.open()
        deck.play(t, in: [t])
        var live = 0, good = 0
        for _ in 0..<360 {
            let p = ear.frame()
            if ear.isLive {
                live += 1
                let top = p.bands.indices.max { p.bands[$0] < p.bands[$1] } ?? 0
                if abs(log2(Double(SoundAnalyzer.edge(top)) / 440)) < 0.35 { good += 1 }
            }
            try await Task.sleep(nanoseconds: 33_000_000)
        }
        print("WEB заставка: живых кадров \(live) из 360, верных \(good), опережение \(String(format: "%.2f", ear.lead)) с")
        XCTAssertNil(deck.errorText)
        XCTAssertGreaterThan(live, 150)
        XCTAssertGreaterThan(good * 10, live * 8)
        XCTAssertGreaterThan(ear.lead, -0.2)
        XCTAssertLessThan(ear.lead, 1.8)
        deck.pause()
        _ = ear.frame()
        try await Task.sleep(nanoseconds: 100_000_000)
        _ = ear.frame()
        XCTAssertFalse(ear.isLive)
        ear.close()
    }

    func testOutputIsKnown() {
        AudioOutput.shared.refresh()
        XCTAssertFalse(AudioOutput.shared.name.isEmpty)
        XCTAssertEqual(AudioOutput.describe(.bluetoothA2DP).text, "Bluetooth")
    }
}
