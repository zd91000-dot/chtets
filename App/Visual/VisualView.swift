import SwiftUI
import MetalKit

/// Сборка шейдеров и данные для них.
enum VisualShader {
    static let device = MTLCreateSystemDefaultDevice()
    private static var ready: MTLRenderPipelineState?

    static let head = """
    #include <metal_stdlib>
    using namespace metal;
    #define vec2 float2
    #define vec3 float3
    #define vec4 float4
    struct Uni { float2 res; float time, style, bass, level, beat, left, right, bars, light, pad; float4 c1, c2, c3, c4; float4 p1, p2, p3, p4; float sp[64]; float pk[64]; float wv[128]; };
    constexpr sampler smp(filter::linear, mip_filter::linear, address::clamp_to_edge, max_anisotropy(4));
    #define ARG , constant Uni& U, texture2d<float> cov, texture2d<float> nxt, texture2d<float> pla, texture2d<float> plb
    #define PASS , U, cov, nxt, pla, plb
    #define SP(i) U.sp[i]
    #define PK(i) U.pk[i]
    #define WV(i) U.wv[i]
    #define NEXT(q) nxt.sample(smp, (q), bias(-0.6)).rgb
    #define COVER(q) cov.sample(smp, (q), bias(-0.6)).rgb
    #define COVERL(q, l) cov.sample(smp, (q), level(l)).rgb
    #define NEXTL(q, l) nxt.sample(smp, (q), level(l)).rgb
    #define COVERW float(cov.get_width())
    #define NEXTW float(nxt.get_width())
    #define PLAN(q) pla.sample(smp, (q), level(0.0)).rgb
    #define PLANB(q) plb.sample(smp, (q), level(0.0)).rgb
    static float mod(float x, float y) { return x - y * floor(x / y); }
    static float atan(float y, float x) { return atan2(y, x); }
    static float sstep(float a, float b, float x) { float t = clamp((x - a) / (b - a), 0.0, 1.0); return t * t * (3.0 - 2.0 * t); }
    #define smoothstep sstep

    """
    static let tail = """

    struct V { float4 p [[position]]; };
    vertex V vmain(uint i [[vertex_id]]) { V o; o.p = float4(float(i % 2) * 4.0 - 1.0, float(i / 2) * 4.0 - 1.0, 0.0, 1.0); return o; }
    fragment float4 fmain(V in [[stage_in]], constant Uni& U [[buffer(0)]], texture2d<float> cov [[texture(0)]], texture2d<float> nxt [[texture(1)]],
                          texture2d<float> pla [[texture(2)]], texture2d<float> plb [[texture(3)]]) {
        float3 c = scene(float2(in.p.x, U.res.y - in.p.y), U, cov, nxt, pla, plb);
        // Поверх видео рисунок прозрачный: видно только то, что светится.
        if (int(U.style + 0.5) == 21) { return float4(min(c, 1.0), clamp(max(c.r, max(c.g, c.b)), 0.0, 1.0)); }
        return float4(c, 1.0);
    }
    """

    static func pipeline(_ device: MTLDevice) throws -> MTLRenderPipelineState {
        if let ready { return ready }
        guard let file = Bundle.main.url(forResource: "scenes", withExtension: "txt") else { throw CocoaError(.fileNoSuchFile) }
        let library = try device.makeLibrary(source: head + String(contentsOf: file, encoding: .utf8) + tail, options: nil)
        let d = MTLRenderPipelineDescriptor()
        d.vertexFunction = library.makeFunction(name: "vmain")
        d.fragmentFunction = library.makeFunction(name: "fmain")
        d.colorAttachments[0].pixelFormat = .bgra8Unorm
        let state = try device.makeRenderPipelineState(descriptor: d)
        ready = state
        return state
    }

    static func flatPlan(_ device: MTLDevice) -> MTLTexture? {
        let t = device.makeTexture(descriptor: .texture2DDescriptor(pixelFormat: .rgba8Unorm, width: 1, height: 1, mipmapped: false))
        t?.replace(region: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0, withBytes: [UInt8](arrayLiteral: 56, 0, 0, 255), bytesPerRow: 4)
        return t
    }

    static func uniforms(_ look: VisualRenderer.Look, _ s: SoundPicture, size: CGSize, time: Double, photo: [Float] = [Float](repeating: 0, count: 16)) -> [Float] {
        var u: [Float] = [Float(size.width), Float(size.height), Float(time), Float(look.scene), s.bass, s.level, s.beat, s.left, s.right,
                          Float(look.bars), Float(look.light), 0]
        for i in 0..<3 {
            let c = look.colors.indices.contains(i) ? look.colors[i] : SIMD3<Float>(1, 1, 1)
            u += [c.x, c.y, c.z, 1]
        }
        u += [look.back.x, look.back.y, look.back.z, Float(look.backPower)]
        u += photo
        return u + s.bands + s.peaks + s.wave
    }
}

/// Рисует заставку на видеокарте. Если телефон не успевает, сначала снижается частота кадров и только потом чёткость.
final class VisualRenderer: NSObject, MTKViewDelegate {
    struct Look { var scene = 0; var speed = 1.0; var light = 1.0; var bars = 32; var colors: [SIMD3<Float>] = []
                  var back = SIMD3<Float>(0, 0, 0); var backPower = 0.0; var hue = 0.0; var flow = 0.0; var saturation = 1.0
                  var every = 20.0; var effect = -1; var overlay = 0; var tint = 0.0; var motion = 1.0; var dim = 0.0; var sharp = "max"; var fps = 60 }

    var look = Look()
    private let sound: () -> SoundPicture
    private let queue: MTLCommandQueue?
    private var state: MTLRenderPipelineState?
    private var cover: MTLTexture?
    /// Пустая карта планов для своих фотографий.
    private var flat: MTLTexture?
    private(set) var slides: NatureSlides?
    private var time = Double.random(in: 5...60)
    private var last = 0.0
    private var scale: CGFloat = 0
    private var rate = 60
    private var kind = ""
    private var slow = 0
    private var fast = 0
    private var cost = 0.0
    /// Насколько цвета уже перетекли по кругу, в градусах.
    private var flowed = 0.0

    init(sound: @escaping () -> SoundPicture) {
        self.sound = sound
        queue = VisualShader.device?.makeCommandQueue()
        super.init()
        guard let device = VisualShader.device else { return }
        slides = NatureSlides(device)
        flat = VisualShader.flatPlan(device)
        // Сборка шейдеров занимает доли секунды, экран её ждать не должен.
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let made = try? VisualShader.pipeline(device)
            DispatchQueue.main.async { self?.state = made }
        }
        setCover(nil)
    }

    func setCover(_ image: UIImage?) {
        guard let device = VisualShader.device else { return }
        // Обложка видна крупно на пластинке и в «Живой обложке».
        let side = image == nil ? 256 : 1024
        var data = image.flatMap { VisualStore.pixels($0, side: side) } ?? []
        if data.isEmpty {
            // Без обложки: мягкий переход цветов палитры.
            data = [UInt8](repeating: 255, count: side * side * 4)
            let c = look.colors.count == 3 ? look.colors : [SIMD3(0.36, 0.25, 0.95), SIMD3(0.95, 0.28, 0.62), SIMD3(1, 0.66, 0.25)]
            for y in 0..<side { for x in 0..<side {
                let k = Float(x + y) / Float(2 * side)
                let v = k < 0.5 ? c[0] + (c[1] - c[0]) * (k * 2) : c[1] + (c[2] - c[1]) * (k * 2 - 1)
                let at = (y * side + x) * 4
                data[at] = UInt8(min(v.x, 1) * 255); data[at + 1] = UInt8(min(v.y, 1) * 255); data[at + 2] = UInt8(min(v.z, 1) * 255)
            } }
        }
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: side, height: side, mipmapped: true)
        guard let t = device.makeTexture(descriptor: d) else { return }
        t.replace(region: MTLRegionMake2D(0, 0, side, side), mipmapLevel: 0, withBytes: data, bytesPerRow: side * 4)
        if let b = queue?.makeCommandBuffer(), let mips = b.makeBlitCommandEncoder() {
            mips.generateMipmaps(for: t)
            mips.endEncoding()
            b.commit()
        }
        cover = t
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        let now = CACurrentMediaTime()
        time += min(now - last, 0.1) * look.speed
        let before = last
        last = now
        fit(view)
        guard let state, let cover, let flat, let pass = view.currentRenderPassDescriptor, let buffer = queue?.makeCommandBuffer(),
              let e = buffer.makeRenderCommandEncoder(descriptor: pass) else { return }
        var shown = look
        flowed += min(max(now - before, 0), 0.1) * look.flow * 40
        shown.colors = look.colors.map { VisualStore.adjust($0, hue: look.hue + flowed, saturation: look.saturation) }
        let scene = VisualScene.named(look.scene)
        var first = cover, second = cover, firstPlan = flat, secondPlan = flat
        var photo: [Float] = [Float](repeating: 0, count: 16)
        photo[9] = Float(max(look.effect, 0)); photo[10] = Float(look.overlay); photo[11] = Float(look.tint); photo[12] = Float(look.motion); photo[13] = Float(look.dim)
        if scene.theme == "video" { shown.scene = 21 }
        if scene.isPhoto, let slides {
            shown.scene = 20
            let blend = slides.update(now, every: look.every)
            func put(_ s: NatureSlides.Slide, _ at: Int) {
                photo[at] = Float(s.texture.width) / Float(max(s.texture.height, 1))
                photo[at + 1] = Float(now - s.started) * Float(look.speed) + 7
                photo[at + 2] = Float(s.photo.focus)
                photo[at + 3] = Float(s.photo.water)
            }
            if let c = slides.current { first = c.texture; second = c.texture; firstPlan = c.plan ?? flat; secondPlan = firstPlan; photo[14] = c.photo.sway; photo[15] = photo[14]; put(c, 0); put(c, 4) } else { photo[0] = 1; photo[4] = 1; photo[2] = 0.5; photo[6] = 0.5 }
            if let n = slides.next { second = n.texture; secondPlan = n.plan ?? flat; photo[15] = n.photo.sway; put(n, 4) }
            photo[8] = blend
            if look.effect < 0 { photo[9] = Float((blend > 0.5 ? slides.next : slides.current)?.photo.effect ?? 0) }
        }
        let u = VisualShader.uniforms(shown, sound(), size: view.drawableSize, time: time, photo: photo)
        e.setRenderPipelineState(state)
        e.setFragmentBytes(u, length: u.count * 4, index: 0)
        e.setFragmentTexture(first, index: 0)
        e.setFragmentTexture(second, index: 1)
        e.setFragmentTexture(firstPlan, index: 2)
        e.setFragmentTexture(secondPlan, index: 3)
        e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        e.endEncoding()
        if let d = view.currentDrawable { buffer.present(d) }
        buffer.addCompletedHandler { [weak self] b in
            let spent = b.gpuEndTime - b.gpuStartTime
            DispatchQueue.main.async { self?.cost = spent }
        }
        buffer.commit()
    }

    /// Держит нагрузку на видеокарту в пределах, чтобы движение оставалось ровным.
    private func fit(_ view: MTKView) {
        let native = view.window?.screen.nativeScale ?? 3
        let range = Self.range(look.sharp, native: native, isPhoto: look.scene >= 20)
        if scale == 0 || kind != look.sharp + "\(look.scene >= 20)" { scale = range.top; kind = look.sharp + "\(look.scene >= 20)"; rate = look.fps }
        rate = min(rate, look.fps)
        let budget = 1 / Double(max(rate, 1))
        if cost > budget * 0.8 { slow += 1; fast = 0 } else if cost < budget * 0.3 { fast += 1; slow = 0 } else { slow = 0; fast = 0 }
        if slow > 8 {
            slow = 0
            if rate > 30 { rate = 30 } else { scale = max(range.low, scale * 0.88) }
        }
        if fast > 240 {
            fast = 0
            if scale < range.top { scale = min(range.top, scale * 1.12) } else if cost < 0.3 / Double(look.fps) { rate = look.fps }
        }
        if view.preferredFramesPerSecond != rate { view.preferredFramesPerSecond = rate }
        let size = CGSize(width: max(1, (view.bounds.width * scale).rounded()), height: max(1, (view.bounds.height * scale).rounded()))
        if abs(view.drawableSize.width - size.width) > 1 || abs(view.drawableSize.height - size.height) > 1 { view.drawableSize = size }
    }

    /// Сколько точек рисовать на одну точку интерфейса. Картины рисуются быстро, им всегда достаётся полный экран.
    static func range(_ sharp: String, native: CGFloat, isPhoto: Bool) -> (low: CGFloat, top: CGFloat) {
        switch sharp {
        case "save": return (min(1, native), isPhoto ? min(2, native) : min(1.5, native))
        case "balance": return (min(1.4, native), isPhoto ? native : min(2.2, native))
        default: return (isPhoto ? native : min(2, native), native)
        }
    }
}

struct VisualView: UIViewRepresentable {
    let ear: Ear
    let prefs: VisualPrefs
    let colors: [SIMD3<Float>]
    let cover: UIImage?
    var scene: Int?

    @MainActor
    final class Box {
        let renderer: VisualRenderer
        let ear: Ear
        var cover: UIImage?
        init(_ ear: Ear) {
            self.ear = ear
            renderer = VisualRenderer { MainActor.assumeIsolated { ear.frame() } }
        }
    }

    func makeCoordinator() -> Box { Box(ear) }

    func makeUIView(context: Context) -> MTKView {
        let v = MTKView(frame: .zero, device: VisualShader.device)
        v.colorPixelFormat = .bgra8Unorm
        v.framebufferOnly = true
        v.autoResizeDrawable = false
        v.backgroundColor = .black
        v.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        v.isUserInteractionEnabled = false
        v.delegate = context.coordinator.renderer
        ear.open()
        return v
    }

    func updateUIView(_ v: MTKView, context: Context) {
        let box = context.coordinator
        ear.listen = prefs.listen
        ear.power = prefs.power
        let recolored = box.renderer.look.colors != colors
        box.renderer.look = .init(scene: scene ?? prefs.scene, speed: prefs.speed, light: prefs.light, bars: prefs.bars, colors: colors,
                                  back: VisualStore.rgb(prefs.back), backPower: prefs.backPower, hue: prefs.hue, flow: prefs.flow, saturation: prefs.saturation,
                                  every: Double(prefs.photoEvery), effect: prefs.photoEffect, overlay: prefs.photoOverlay, tint: prefs.photoTint, motion: prefs.photoMotion, dim: prefs.photoDim, sharp: prefs.sharp, fps: prefs.smooth ? 60 : 30)
        let shownScene = VisualScene.named(scene ?? prefs.scene)
        v.isOpaque = shownScene.theme != "video"
        v.backgroundColor = v.isOpaque ? .black : .clear
        v.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: v.isOpaque ? 1 : 0)
        if shownScene.isPhoto {
            let store = NatureStore.shared
            box.renderer.slides?.set(shownScene.theme + (shownScene.theme == "own" ? "\(store.own.map(\.lastPathComponent))" : ""), store.photos(shownScene))
        }
        if box.cover !== cover || (cover == nil && recolored) { box.cover = cover; box.renderer.setCover(cover) }
    }

    static func dismantleUIView(_ v: MTKView, coordinator: Box) {
        v.isPaused = true
        v.delegate = nil
        coordinator.ear.close()
    }
}
