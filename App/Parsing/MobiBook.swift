import Foundation

/// MOBI / PRC / AZW / AZW3 без DRM.
enum MobiBook {
    static func parse(_ data: Data, name: String) throws -> ParsedBook {
        let b = [UInt8](data)
        let count = b.be16(76)
        guard count > 1, 78 + count * 8 <= b.count else { throw BookError.damaged }
        var offsets = (0..<count).map { b.be32(78 + $0 * 8) }
        offsets.append(b.count)
        func record(_ i: Int) -> [UInt8]? {
            guard i >= 0, i < count, offsets[i] <= offsets[i + 1], offsets[i + 1] <= b.count else { return nil }
            return Array(b[offsets[i]..<offsets[i + 1]])
        }
        guard let head = record(0), head.count >= 16 else { throw BookError.damaged }
        guard head.be16(12) == 0 else { throw BookError.drm }

        let compression = head.be16(0)
        let textRecords = head.be16(8)
        let isMobi = head.ascii(16, 4) == "MOBI"
        let headerLen = isMobi ? head.be32(20) : 0
        let utf8 = isMobi && head.be32(28) == 65001
        let extra = headerLen >= 228 ? head.be16(242) : 0

        var huff: HuffReader?
        if compression == 17480 {
            let first = head.be32(112), n = head.be32(116)
            guard let h = record(first), n > 1, n < 1000 else { throw BookError.damaged }
            huff = HuffReader(huff: h, cdics: (1..<n).compactMap { record(first + $0) })
            if huff == nil { throw BookError.damaged }
        } else if compression != 1 && compression != 2 { throw BookError.damaged }

        var raw: [UInt8] = []
        guard textRecords >= 1 else { throw BookError.empty }
        for i in 1...textRecords {
            guard var r = record(i) else { break }
            r.removeLast(min(r.count, trailing(r, flags: extra)))
            switch compression {
            case 1: raw += r
            case 2: raw += palmDoc(r)
            default: raw += huff!.unpack(r)
            }
        }
        // В AZW3 после HTML идут стили и SVG: берём только первый поток.
        if isMobi, head.be32(36) == 8, let fdst = record(head.be32(192)), fdst.ascii(0, 4) == "FDST" {
            let end = fdst.be32(16)
            if end > 0, end < raw.count { raw.removeLast(raw.count - end) }
        }
        let text = utf8 ? String(decoding: raw, as: UTF8.self) : TextDecoding.decode(Data(raw))

        var title = name, author = "", language: String?, cover: Data?
        if isMobi {
            let o = head.be32(84), n = head.be32(88)
            if n > 0, n < 2000, o + n <= head.count { title = TextDecoding.decode(Data(head[o..<(o + n)])) }
            if head.be32(128) & 0x40 != 0, head.ascii(16 + headerLen, 4) == "EXTH" {
                var p = 16 + headerLen + 12
                for _ in 0..<min(500, head.be32(16 + headerLen + 8)) {
                    let type = head.be32(p), len = head.be32(p + 4)
                    guard len >= 8, p + len <= head.count else { break }
                    let value = Array(head[(p + 8)..<(p + len)])
                    switch type {
                    case 100: author += (author.isEmpty ? "" : ", ") + TextDecoding.decode(Data(value))
                    case 503: title = TextDecoding.decode(Data(value))
                    case 524: language = String(decoding: value, as: UTF8.self)
                    case 201: cover = record(head.be32(108) + value.be32(0)).map { Data($0) }
                    default: break
                    }
                    p += len
                }
            }
        }
        let html = text.range(of: "<[a-zA-Z/]", options: .regularExpression) != nil
        let blocks = html ? HTMLExtractor(text).blocks
                          : text.components(separatedBy: .newlines).map { Block(text: HTMLExtractorText.squash($0)) }.filter { !$0.text.isEmpty }
        return ParsedBook(title: HTMLExtractor.clean(title), author: HTMLExtractor.clean(author), language: language,
                          chapters: Chapterizer.split(blocks, title: title), cover: cover)
    }

    private static func trailing(_ d: [UInt8], flags: Int) -> Int {
        var total = 0
        var f = flags >> 1
        while f != 0 {
            if f & 1 == 1 {
                var size = d.count - total, shift = 0, value = 0
                while size > 0 {
                    let v = Int(d[size - 1])
                    value |= (v & 0x7F) << shift
                    shift += 7
                    size -= 1
                    if v & 0x80 != 0 || shift >= 28 { break }
                }
                total += value
            }
            f >>= 1
        }
        if flags & 1 == 1, total >= 0, d.count - total - 1 >= 0 { total += Int(d[d.count - total - 1] & 3) + 1 }
        return max(0, total)
    }

    static func palmDoc(_ d: [UInt8]) -> [UInt8] {
        var out: [UInt8] = []
        out.reserveCapacity(4096)
        var i = 0
        while i < d.count {
            let c = Int(d[i]); i += 1
            switch c {
            case 1...8:
                let end = min(d.count, i + c)
                out += d[i..<end]
                i = end
            case 0, 9...0x7F: out.append(UInt8(c))
            case 0xC0...: out.append(0x20); out.append(UInt8(c ^ 0x80))
            default:
                guard i < d.count else { return out }
                let pair = c << 8 | Int(d[i]); i += 1
                let distance = (pair >> 3) & 0x7FF
                guard distance > 0, distance <= out.count else { continue }
                for _ in 0..<((pair & 7) + 3) { out.append(out[out.count - distance]) }
            }
        }
        return out
    }
}

/// Распаковка HUFF/CDIC.
final class HuffReader {
    private var table: [(len: Int, term: Bool, max: UInt64)] = []
    private var minCode = [UInt64](repeating: 0, count: 33)
    private var maxCode = [UInt64](repeating: 0, count: 33)
    private var dict: [(bytes: [UInt8], done: Bool)] = []

    init?(huff: [UInt8], cdics: [[UInt8]]) {
        guard huff.ascii(0, 4) == "HUFF" else { return nil }
        let o1 = huff.be32(8), o2 = huff.be32(12)
        guard o1 + 1024 <= huff.count, o2 + 256 <= huff.count else { return nil }
        for i in 0..<256 {
            let v = huff.be32(o1 + i * 4)
            let len = v & 0x1F
            guard len > 0 else { return nil }
            table.append((len, v & 0x80 != 0, (UInt64(v >> 8) + 1) << UInt64(32 - len) &- 1))
        }
        maxCode[0] = (1 << 32) - 1
        for i in 0..<32 {
            let shift = UInt64(31 - i)
            minCode[i + 1] = UInt64(huff.be32(o2 + i * 8)) << shift
            maxCode[i + 1] = (UInt64(huff.be32(o2 + i * 8 + 4)) + 1) << shift &- 1
        }
        for c in cdics {
            guard c.ascii(0, 4) == "CDIC" else { return nil }
            let phrases = c.be32(8), bits = c.be32(12)
            guard bits < 24 else { return nil }
            for i in 0..<max(0, min(1 << bits, phrases - dict.count)) {
                let off = c.be16(16 + i * 2)
                let len = c.be16(16 + off)
                let from = 18 + off, to = from + (len & 0x7FFF)
                guard to <= c.count else { return nil }
                dict.append((Array(c[from..<to]), len & 0x8000 != 0))
            }
        }
    }

    func unpack(_ input: [UInt8], depth: Int = 0) -> [UInt8] {
        guard depth < 32 else { return [] }
        var left = input.count * 8
        let d = input + [UInt8](repeating: 0, count: 12)
        var pos = 0, n = 32
        func word(_ p: Int) -> UInt64 { UInt64(d.be32(p)) << 32 | UInt64(d.be32(p + 4)) }
        var x = word(0)
        var out: [UInt8] = []
        while true {
            if n <= 0 { pos += 4; x = word(pos); n += 32 }
            let code = (x >> UInt64(n)) & 0xFFFF_FFFF
            var (len, term, top) = table[Int(code >> 24)]
            if !term {
                while len < 32, code < minCode[len] { len += 1 }
                top = maxCode[len]
            }
            n -= len
            left -= len
            if left < 0 { break }
            guard top >= code else { break }
            let r = Int((top - code) >> UInt64(32 - len))
            guard r < dict.count else { break }
            if !dict[r].done {
                let source = dict[r].bytes
                dict[r] = ([], true)
                dict[r] = (unpack(source, depth: depth + 1), true)
            }
            out += dict[r].bytes
        }
        return out
    }
}
