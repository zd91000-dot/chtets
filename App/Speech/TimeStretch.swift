import Accelerate

/// Меняет темп речи без изменения высоты голоса (алгоритм WSOLA).
/// Модели синтеза путают слова на крайних скоростях, поэтому им даётся безопасный темп,
/// а остальное досчитывается здесь.
enum TimeStretch {
    static let safe = 0.7...1.25

    /// rate < 1 замедляет, rate > 1 ускоряет.
    static func apply(_ x: [Float], rate: Double, sampleRate: Double) -> [Float] {
        let hop = Int(sampleRate * 0.015)
        let search = Int(sampleRate * 0.010)
        guard abs(rate - 1) > 0.01, x.count > hop * 4 else { return x }
        let input = [Float](repeating: 0, count: search) + x + [Float](repeating: 0, count: hop * 3 + search * 2)
        let frames = Int(Double(x.count) / rate) / hop
        var out = [Float](repeating: 0, count: (frames + 2) * hop)
        let window = (0..<(hop * 2)).map { Float(0.5 - 0.5 * cos(Double.pi * Double($0) / Double(hop))) }
        var previous = search

        input.withUnsafeBufferPointer { src in
            let p = src.baseAddress!
            for k in 0..<frames {
                let target = search + Int(Double(k * hop) * rate)
                guard target + search + hop * 2 <= input.count else { break }
                var best = target
                if k > 0 {
                    // Ищем место, которое лучше всего продолжает уже записанный звук.
                    let natural = p + previous + hop
                    var bestScore = -Float.greatestFiniteMagnitude
                    var c = max(0, target - search)
                    while c <= target + search {
                        var dot: Float = 0, energy: Float = 0
                        vDSP_dotpr(natural, 1, p + c, 1, &dot, vDSP_Length(hop))
                        vDSP_svesq(p + c, 1, &energy, vDSP_Length(hop))
                        let score = dot / (energy + 1e-6).squareRoot()
                        if score > bestScore { bestScore = score; best = c }
                        c += 3
                    }
                }
                let at = k * hop
                for i in 0..<(hop * 2) { out[at + i] += p[best + i] * window[i] }
                // Начало первого кадра не с чем складывать: берём его без сглаживания.
                if k == 0 { for i in 0..<hop { out[i] = p[best + i] } }
                previous = best
            }
        }
        out.removeLast(hop)
        return out
    }
}
