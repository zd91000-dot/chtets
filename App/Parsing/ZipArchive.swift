import Foundation
import Compression

/// Минимальное чтение ZIP (методы stored и deflate). Достаточно для EPUB, DOCX, ODT, FB2.ZIP.
struct ZipArchive {
    struct Entry {
        let name: String
        let method: Int
        let compressedSize: Int
        let size: Int
        let offset: Int
        let encrypted: Bool
    }

    private let bytes: [UInt8]
    let entries: [Entry]
    private let index: [String: Int]
    private static let maxEntrySize = 400_000_000

    init?(data: Data) {
        let b = [UInt8](data)
        guard b.count > 22 else { return nil }
        // Конец центрального каталога ищем с конца: после него может быть комментарий.
        var eocd = -1
        var i = b.count - 22
        let limit = max(0, b.count - 22 - 65_535)
        while i >= limit {
            if b[i] == 0x50, b[i + 1] == 0x4B, b[i + 2] == 5, b[i + 3] == 6 { eocd = i; break }
            i -= 1
        }
        guard eocd >= 0 else { return nil }
        let count = b.le16(eocd + 10)
        var p = b.le32(eocd + 16)
        var list: [Entry] = []
        for _ in 0..<count {
            guard p + 46 <= b.count, b.le32(p) == 0x0201_4B50 else { break }
            let nameLen = b.le16(p + 28), extra = b.le16(p + 30), comment = b.le16(p + 32)
            guard p + 46 + nameLen <= b.count else { break }
            let nameData = Data(b[(p + 46)..<(p + 46 + nameLen)])
            let name = String(data: nameData, encoding: .utf8)
                ?? String(data: nameData, encoding: TextDecoding.cp866) ?? ""
            list.append(Entry(name: name, method: b.le16(p + 10), compressedSize: b.le32(p + 20),
                              size: b.le32(p + 24), offset: b.le32(p + 42),
                              encrypted: b.le16(p + 8) & 1 == 1))
            p += 46 + nameLen + extra + comment
        }
        guard !list.isEmpty else { return nil }
        // Книга-папка, упакованная системой, лежит внутри ещё одной папки: убираем этот уровень.
        let marker = "/META-INF/container.xml"
        if let deep = list.first(where: { $0.name.hasSuffix(marker) })?.name {
            let prefix = String(deep.dropLast(marker.count - 1))
            list = list.map { e in
                e.name.hasPrefix(prefix)
                    ? Entry(name: String(e.name.dropFirst(prefix.count)), method: e.method, compressedSize: e.compressedSize,
                            size: e.size, offset: e.offset, encrypted: e.encrypted) : e
            }
        }
        bytes = b
        entries = list
        var map: [String: Int] = [:]
        for (n, e) in list.enumerated() where map[e.name.lowercased()] == nil { map[e.name.lowercased()] = n }
        index = map
    }

    func contains(_ name: String) -> Bool { index[name.lowercased()] != nil }

    func read(_ name: String) -> Data? {
        guard let n = index[name.lowercased()] else { return nil }
        return read(entries[n])
    }

    func read(_ e: Entry) -> Data? {
        let o = e.offset
        guard !e.encrypted, o + 30 <= bytes.count, bytes.le32(o) == 0x0403_4B50 else { return nil }
        let start = o + 30 + bytes.le16(o + 26) + bytes.le16(o + 28)
        guard start + e.compressedSize <= bytes.count, e.size <= Self.maxEntrySize else { return nil }
        if e.size == 0 { return Data() }
        if e.method == 0 { return Data(bytes[start..<(start + e.compressedSize)]) }
        guard e.method == 8 else { return nil }
        var out = [UInt8](repeating: 0, count: e.size)
        let written = bytes.withUnsafeBufferPointer { src in
            out.withUnsafeMutableBufferPointer { dst in
                compression_decode_buffer(dst.baseAddress!, e.size, src.baseAddress! + start,
                                          e.compressedSize, nil, COMPRESSION_ZLIB)
            }
        }
        return written > 0 ? Data(out[0..<written]) : nil
    }
}

extension Array where Element == UInt8 {
    func le16(_ i: Int) -> Int { i + 2 <= count ? Int(self[i]) | Int(self[i + 1]) << 8 : 0 }
    func le32(_ i: Int) -> Int { le16(i) | le16(i + 2) << 16 }
    func be16(_ i: Int) -> Int { i + 2 <= count ? Int(self[i]) << 8 | Int(self[i + 1]) : 0 }
    func be32(_ i: Int) -> Int { be16(i) << 16 | be16(i + 2) }
    func ascii(_ i: Int, _ n: Int) -> String {
        i + n <= count ? String(decoding: self[i..<(i + n)], as: UTF8.self) : ""
    }
}
