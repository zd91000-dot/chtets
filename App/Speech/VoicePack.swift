import Foundation

/// Быстрые голоса лежат в приложении сжатыми (scripts/pack_voice.py): число занимает 1 байт вместо 4.
/// Перед чтением нужный голос разворачивается во временную папку, хранится только последний.
enum VoicePack {
    private static let block = 32

    static var folder: URL { FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("Voice", isDirectory: true) }

    /// Готовый к загрузке файл модели.
    static func model(_ key: String, in source: URL) -> URL? {
        let pack = source.appendingPathComponent("model.pack"), fm = FileManager.default
        guard let data = try? Data(contentsOf: pack, options: .alwaysMapped), let total = size(data) else { return nil }
        let out = folder.appendingPathComponent("\(key)-\(data.count).onnx")
        if let have = (try? fm.attributesOfItem(atPath: out.path))?[.size] as? Int, have == total { return out }
        guard let model = unpack(data) else { return nil }
        try? fm.removeItem(at: folder)
        do {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            try model.write(to: out, options: .atomic)
        } catch { return nil }
        return out
    }

    private static func size(_ d: Data) -> Int? {
        guard d.count > 16, d.prefix(4).elementsEqual("TVP1".utf8) else { return nil }
        return d.withUnsafeBytes { Int($0.loadUnaligned(fromByteOffset: 4, as: UInt32.self)) }
    }

    static func unpack(_ d: Data) -> Data? {
        guard let total = size(d) else { return nil }
        var out = Data(count: total)
        let ok: Bool = out.withUnsafeMutableBytes { to in
            d.withUnsafeBytes { from in
                guard let dst = to.baseAddress, let src = from.baseAddress else { return false }
                var i = 8, o = 0
                while i + 8 <= from.count {
                    let plain = Int(from.loadUnaligned(fromByteOffset: i, as: UInt32.self))
                    let count = Int(from.loadUnaligned(fromByteOffset: i + 4, as: UInt32.self))
                    i += 8
                    guard i + plain <= from.count, o + plain <= total else { return false }
                    memcpy(dst + o, src + i, plain)
                    i += plain
                    o += plain
                    if count == 0 { return o == total }
                    let blocks = (count + block - 1) / block, numbers = i + blocks * 4
                    guard numbers + blocks * block <= from.count, o + count * 4 <= total else { return false }
                    let q = src.advanced(by: numbers).assumingMemoryBound(to: Int8.self)
                    for b in 0..<blocks {
                        let k = from.loadUnaligned(fromByteOffset: i + b * 4, as: Float.self)
                        for n in (b * block)..<min(count, (b + 1) * block) {
                            (dst + o + n * 4).storeBytes(of: Float(q[n]) * k, as: Float.self)
                        }
                    }
                    i = numbers + blocks * block
                    o += count * 4
                }
                return false
            }
        }
        return ok ? out : nil
    }
}
