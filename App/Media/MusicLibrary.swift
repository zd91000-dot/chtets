import Foundation
import AVFoundation
import UIKit
import MobileVLCKit

@MainActor
final class MusicLibrary: ObservableObject {
    nonisolated static let extensions: Set<String> = [
        "mp3", "mp2", "m4a", "m4b", "m4r", "aac", "alac", "flac", "wav", "wave", "aif", "aiff", "aifc", "caf", "ogg", "oga",
        "opus", "spx", "wma", "ape", "wv", "tta", "dsf", "dff", "mka", "mpc", "ac3", "eac3", "dts", "amr", "au", "snd", "weba"
    ]
    static func isAudio(_ url: URL) -> Bool { extensions.contains(url.pathExtension.lowercased()) }

    @Published private(set) var tracks: [Track] = []
    @Published private(set) var playlists: [Playlist] = []
    @Published private(set) var importing: (name: String, done: Int, total: Int)?
    @Published var message: String?

    private struct Disk: Codable { var tracks: [Track]; var playlists: [Playlist] }
    private let root: URL
    private let covers = NSCache<NSString, UIImage>()
    private var task: Task<Void, Never>?
    private var queue: [(url: URL, playlist: UUID?)] = []

    init(root: URL? = nil) {
        self.root = root ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Music", isDirectory: true)
        try? FileManager.default.createDirectory(at: self.root, withIntermediateDirectories: true)
        let index = self.root.appendingPathComponent("music.json")
        guard let d = try? Data(contentsOf: index) else { return }
        if let disk = try? JSONDecoder().decode(Disk.self, from: d) { tracks = disk.tracks; playlists = disk.playlists }
        else { try? FileManager.default.moveItem(at: index, to: self.root.appendingPathComponent("music-\(Int(Date().timeIntervalSince1970)).bak")) }
    }

    func url(_ t: Track) -> URL { root.appendingPathComponent(t.file) }

    func cover(_ t: Track) -> UIImage? {
        let key = t.id.uuidString as NSString
        if let i = covers.object(forKey: key) { return i }
        guard let i = UIImage(contentsOfFile: root.appendingPathComponent(t.id.uuidString + ".jpg").path) else { return nil }
        covers.setObject(i, forKey: key)
        return i
    }

    /// Обложка песни из интернета, пока её файла нет на телефоне.
    func keepCover(_ i: UIImage, for id: UUID) { covers.setObject(i, forKey: id.uuidString as NSString) }

    private func save() {
        if let d = try? JSONEncoder().encode(Disk(tracks: tracks, playlists: playlists)) {
            try? d.write(to: root.appendingPathComponent("music.json"), options: .atomic)
        }
    }

    // MARK: Изменения

    func toggleFavorite(_ id: UUID) { edit(id) { $0.favorite.toggle() } }
    func countPlay(_ id: UUID) { edit(id) { $0.plays += 1 } }
    func rename(_ id: UUID, title: String, artist: String, album: String) {
        edit(id) { $0.title = title; $0.artist = artist; $0.album = album }
    }
    private func edit(_ id: UUID, _ change: (inout Track) -> Void) {
        guard let i = tracks.firstIndex(where: { $0.id == id }) else { return }
        change(&tracks[i])
        save()
    }

    func track(_ id: UUID) -> Track? { tracks.first { $0.id == id } }

    /// Сохраняет песню в медиатеке без скачивания: она будет играть из интернета.
    func addOnline(_ t: Track) {
        guard t.web != nil, track(t.id) == nil else { return }
        var copy = t
        copy.file = ""
        copy.added = Date()
        tracks.append(copy)
        save()
    }

    func delete(_ id: UUID) {
        guard let t = track(id) else { return }
        // У песни из интернета файла нет, и пустое имя указывало бы на всю папку с музыкой.
        if !t.file.isEmpty { try? FileManager.default.removeItem(at: url(t)) }
        try? FileManager.default.removeItem(at: root.appendingPathComponent(id.uuidString + ".jpg"))
        tracks.removeAll { $0.id == id }
        for i in playlists.indices { playlists[i].tracks.removeAll { $0 == id } }
        save()
    }

    @discardableResult
    func createPlaylist(_ name: String, with track: UUID? = nil) -> UUID {
        let p = Playlist(name: name, tracks: track.map { [$0] } ?? [])
        playlists.append(p)
        save()
        return p.id
    }
    /// Плейлист из готового списка. Песни из интернета сначала попадают в медиатеку без скачивания.
    @discardableResult
    func createPlaylist(_ name: String, songs: [Track]) -> UUID {
        let id = createPlaylist(name)
        for t in songs { put(t, in: id) }
        return id
    }
    func put(_ t: Track, in playlist: UUID) {
        addOnline(t)
        guard track(t.id) != nil else { return }
        add(t.id, to: playlist)
    }
    func renamePlaylist(_ id: UUID, _ name: String) {
        guard !name.isEmpty, let i = playlists.firstIndex(where: { $0.id == id }) else { return }
        playlists[i].name = name
        save()
    }
    func deletePlaylist(_ id: UUID) { playlists.removeAll { $0.id == id }; save() }
    func add(_ track: UUID, to playlist: UUID) {
        guard let i = playlists.firstIndex(where: { $0.id == playlist }), !playlists[i].tracks.contains(track) else { return }
        playlists[i].tracks.append(track)
        save()
    }
    func editPlaylist(_ id: UUID, _ change: (inout [UUID]) -> Void) {
        guard let i = playlists.firstIndex(where: { $0.id == id }) else { return }
        change(&playlists[i].tracks)
        save()
    }
    func tracks(in p: Playlist) -> [Track] {
        let map = Dictionary(uniqueKeysWithValues: tracks.map { ($0.id, $0) })
        return p.tracks.compactMap { map[$0] }
    }

    // MARK: Импорт

    /// Если указан плейлист, каждая добавленная песня сразу попадает и в него.
    func importFiles(_ urls: [URL], to playlist: UUID? = nil) {
        queue += urls.map { (url: $0, playlist: playlist) }
        guard task == nil else { return }
        task = Task {
            var added = 0, done = 0
            var failures: [String] = []
            while !queue.isEmpty, !Task.isCancelled {
                let (url, playlist) = queue.removeFirst()
                let scoped = url.startAccessingSecurityScopedResource()
                let files = Self.expand(url)
                if files.isEmpty { failures.append("\(url.lastPathComponent): музыка не найдена.") }
                for (n, f) in files.enumerated() where !Task.isCancelled {
                    done += 1
                    importing = (f.lastPathComponent, done, done + files.count - n - 1 + queue.count)
                    do { let t = try await importOne(f); added += 1; if let playlist { add(t.id, to: playlist) } }
                    catch { failures.append("\(f.lastPathComponent): \(error.localizedDescription)") }
                }
                if scoped { url.stopAccessingSecurityScopedResource() }
            }
            queue = []
            importing = nil
            task = nil
            if !failures.isEmpty {
                message = (added > 0 ? "Добавлено: \(added).\n\n" : "") + failures.prefix(6).joined(separator: "\n\n")
            }
        }
    }

    func cancelImport() { task?.cancel() }

    private static func expand(_ url: URL) -> [URL] {
        var dir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &dir), dir.boolValue else { return isAudio(url) ? [url] : [] }
        let e = FileManager.default.enumerator(at: url, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
        return (e?.compactMap { $0 as? URL } ?? []).filter(isAudio).sorted { $0.path < $1.path }
    }

    @discardableResult
    func importOne(_ source: URL, web: Track? = nil) async throws -> Track {
        let id = web?.id ?? UUID()
        if let have = track(id), !have.isOnline { return have }
        let ext = source.pathExtension.lowercased()
        let target = root.appendingPathComponent(id.uuidString + "." + ext)
        if web != nil { try? FileManager.default.removeItem(at: target) } // остаток прерванной загрузки
        // Файл копируется без перекодирования: качество остаётся исходным.
        try await Task.detached(priority: .userInitiated) {
            var coordError: NSError?
            var copyError: Error?
            NSFileCoordinator().coordinate(readingItemAt: source, options: .withoutChanges, error: &coordError) { u in
                do { try FileManager.default.copyItem(at: u, to: target) } catch { copyError = error }
            }
            if let e = copyError { throw e }
            if let e = coordError { throw e }
        }.value

        var track = Track(id: id, title: source.deletingPathExtension().lastPathComponent, file: target.lastPathComponent, format: ext.uppercased())
        let media = VLCMedia(url: target)
        _ = media.parse(options: VLCMediaParsingOptions(rawValue: 2)) // обложка и теги из самого файла
        for _ in 0..<80 where media.parsedStatus.rawValue == 0 { try? await Task.sleep(nanoseconds: 100_000_000) }
        let meta = media.metaData
        func clean(_ s: String?) -> String { (s ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
        let title = clean(meta.title)
        if !title.isEmpty, title != target.lastPathComponent { track.title = title }
        track.artist = clean(meta.artist)
        track.album = clean(meta.album)
        track.number = Int(meta.trackNumber)
        track.duration = Double(media.length.intValue) / 1000
        var hasAudio = false
        for info in media.tracksInformation.compactMap({ $0 as? [String: Any] })
        where info[VLCMediaTracksInformationType] as? String == VLCMediaTracksInformationTypeAudio {
            hasAudio = true
            track.sampleRate = (info[VLCMediaTracksInformationAudioRate] as? NSNumber)?.intValue ?? 0
        }
        guard hasAudio else {
            try? FileManager.default.removeItem(at: target)
            throw NSError(domain: "Music", code: 1, userInfo: [NSLocalizedDescriptionKey: "Не удалось прочитать звук. Файл повреждён или защищён."])
        }
        var artwork = meta.artwork
        if let web {
            // Каталог знает название и автора точнее, чем метки в файле.
            track.title = web.title
            if !web.artist.isEmpty { track.artist = web.artist }
            if !web.album.isEmpty { track.album = web.album }
            if web.number > 0 { track.number = web.number }
            if track.duration <= 0 { track.duration = web.duration }
            track.web = web.web
            if artwork == nil, let link = web.web?.cover, let url = URL(string: link),
               let (data, _) = try? await URLSession.shared.data(for: URLRequest(url: url, timeoutInterval: 15)) {
                artwork = UIImage(data: data)
            }
        }
        if let art = artwork, art.size.width > 0 {
            let scale = min(1, 900 / max(art.size.width, art.size.height))
            let size = CGSize(width: art.size.width * scale, height: art.size.height * scale)
            let f = UIGraphicsImageRendererFormat()
            f.scale = 1
            let jpeg = UIGraphicsImageRenderer(size: size, format: f).jpegData(withCompressionQuality: 0.88) { _ in
                art.draw(in: CGRect(origin: .zero, size: size))
            }
            try? jpeg.write(to: root.appendingPathComponent(id.uuidString + ".jpg"))
        }
        if let i = tracks.firstIndex(where: { $0.id == id }) {
            // Песня уже была в медиатеке без файла: избранное, плейлисты и счётчик сохраняются.
            track.favorite = tracks[i].favorite
            track.plays = tracks[i].plays
            track.added = tracks[i].added
            tracks[i] = track
        } else { tracks.append(track) }
        save()
        return track
    }
}
