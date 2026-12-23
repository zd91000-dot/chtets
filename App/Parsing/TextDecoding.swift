import Foundation

/// Определение кодировки: старые русские книги часто в windows-1251, KOI8-R или CP866.
enum TextDecoding {
    static let cp866 = cf(CFStringEncoding(CFStringEncodings.dosRussian.rawValue))
    static let koi8 = cf(CFStringEncoding(CFStringEncodings.KOI8_R.rawValue))

    private static func cf(_ e: CFStringEncoding) -> String.Encoding {
        String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(e))
    }

    static func decode(_ data: Data) -> String {
        let b = [UInt8](data.prefix(4))
        if b.starts(with: [0xEF, 0xBB, 0xBF]) { return String(decoding: data.dropFirst(3), as: UTF8.self) }
        if b.starts(with: [0xFF, 0xFE]) || b.starts(with: [0xFE, 0xFF]) {
            return String(data: data, encoding: .utf16) ?? ""
        }
        let sample = [UInt8](data.prefix(4000))
        let zeros = sample.enumerated().filter { $0.element == 0 }
        if zeros.count > sample.count / 5 {
            let odd = zeros.filter { $0.offset % 2 == 1 }.count
            let enc: String.Encoding = odd * 2 > zeros.count ? .utf16LittleEndian : .utf16BigEndian
            if let s = String(data: data, encoding: enc) { return s }
        }
        if let s = String(data: data, encoding: .utf8) { return s }
        if let enc = declared(sample), let s = String(data: data, encoding: enc) { return s }

        let probe = Data(data.prefix(20_000))
        let best = [String.Encoding.windowsCP1251, koi8, cp866]
            .map { ($0, score(String(data: probe, encoding: $0) ?? "")) }
            .max { $0.1 < $1.1 }!
        if best.1 > 0.3, let s = String(data: data, encoding: best.0) { return s }
        return String(data: data, encoding: .windowsCP1252)
            ?? String(data: data, encoding: .isoLatin1)
            ?? String(decoding: data, as: UTF8.self)
    }

    /// Доля самых частых строчных русских букв среди не-ASCII символов.
    private static func score(_ s: String) -> Double {
        let common = Set("оеаинтсрвл".unicodeScalars)
        var hits = 0, high = 0
        for u in s.unicodeScalars where u.value > 127 {
            high += 1
            if common.contains(u) { hits += 1 }
        }
        return high == 0 ? 0 : Double(hits) / Double(high)
    }

    private static func declared(_ sample: [UInt8]) -> String.Encoding? {
        let head = String(decoding: sample.prefix(1500), as: UTF8.self)
        guard let m = head.range(of: #"(?:encoding|charset)\s*=\s*["']?[A-Za-z0-9_\-]+"#,
                                 options: [.regularExpression, .caseInsensitive]) else { return nil }
        let name = head[m].split(separator: "=").last!
            .trimmingCharacters(in: CharacterSet(charactersIn: "\"' "))
        let c = CFStringConvertIANACharSetNameToEncoding(name as CFString)
        guard c != kCFStringEncodingInvalidId else { return nil }
        let e = cf(c)
        return e == .utf8 ? nil : e
    }
}
