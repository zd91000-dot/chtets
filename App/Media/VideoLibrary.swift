import Foundation
import UIKit
import AVFoundation
import MobileVLCKit

@MainActor
final class VideoLibrary: ObservableObject {
    nonisolated static let extensions: Set<String> = [
        "mp4", "m4v", "mov", "qt", "mkv", "webm", "avi", "divx", "xvid", "wmv", "asf", "flv", "f4v", "mpg", "mpeg", "mpe", "m1v", "m2v", "mpv",
        "ts", "mts", "m2ts", "m2t", "tp", "trp", "vob", "vro", "3gp", "3g2", "3gpp", "ogv", "ogm", "rm", "rmvb", "mxf", "dv", "nsv", "nut",
        "amv", "gxf", "h264", "h265", "264", "265", "hevc", "ivf", "wtv", "dvr-ms", "bik", "roq", "y4m", "mjpg", "mjpeg", "evo", "tod", "mod"
    ]
    nonisolated static let subtitleExtensions: Set<String> = ["srt", "ass", "ssa", "sub", "vtt", "smi", "txt", "idx", "ttml"]
    nonisolated static func isVideo(_ url: URL) -> Bool { extensions.contains(url.pathExtension.lowercased()) }

    @Published private(set) var videos: [Video] = []
    @Published private(set) var recent: [Video] = []
    /// История просмотров. Выключается в настройках видео.
    var keepsHistory = true
    @Published private(set) var importing: (name: String, done: Int, total: Int)?
    @Published var message: String?
    private(set) var downloads: Downloads!

    private struct Disk: Codable { var videos: [Video]; var recent: [Video] }
    private let root: URL
    private let covers = NSCache<NSString, UIImage>()
    private var task: Task<Void, Never>?
    private var queue: [(url: URL, copy: Bool)] = []

    init(root: URL? = nil, background: Bool = true) {
        self.root = root ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Video", isDirectory: true)
        try? FileManager.default.createDirectory(at: self.root, withIntermediateDirectories: true)
        let index = self.root.appendingPathComponent("video.json")
        if let d = try? Data(contentsOf: index) {
            if let disk = try? JSONDecoder().decode(Disk.self, from: d) { videos = disk.videos; recent = disk.recent }
            else { try? FileManager.default.moveItem(at: index, to: self.root.appendingPathComponent("video-\(Int(Date().timeIntervalSince1970)).bak")) }
        }
        downloads = Downloads(
            sessionID: "app.chtets.reader.video", background: background, known: Self.extensions,
            has: { [weak self] id in self?.video(id).map { !$0.isOnline } ?? false },
            save: { [weak self] file, ticket in
                _ = try await self?.importOne(file, copy: true, ticket: ticket)
                Taste.shared.model.like(ticket.id, 3)
            })
    }

    func video(_ id: UUID) -> Video? { videos.first { $0.id == id } }
    var totalSize: Double { videos.filter { !$0.file.isEmpty }.reduce(0) { $0 + $1.size } }

    /// Адрес файла. Для файла из другого приложения вызывающий сам открывает и закрывает доступ.
    func url(_ v: Video) -> URL? {
        if !v.file.isEmpty { return root.appendingPathComponent(v.file) }
        guard let mark = v.bookmark else { return nil }
        var stale = false
        return try? URL(resolvingBookmarkData: mark, options: [], relativeTo: nil, bookmarkDataIsStale: &stale)
    }

    func subtitleFiles(_ v: Video) -> [URL] { v.subtitles.map { root.appendingPathComponent($0) } }

    func cover(_ id: UUID) -> UIImage? {
        let key = id.uuidString as NSString
        if let i = covers.object(forKey: key) { return i }
        guard let i = UIImage(contentsOfFile: root.appendingPathComponent(id.uuidString + ".jpg").path) else { return nil }
        covers.setObject(i, forKey: key)
        return i
    }

    private func save() {
        if let d = try? JSONEncoder().encode(Disk(videos: videos, recent: recent)) {
            try? d.write(to: root.appendingPathComponent("video.json"), options: .atomic)
        }
    }

    // MARK: Изменения

    private func edit(_ id: UUID, _ change: (inout Video) -> Void) {
        if let i = videos.firstIndex(where: { $0.id == id }) { change(&videos[i]) }
        if let i = recent.firstIndex(where: { $0.id == id }) { change(&recent[i]) }
        save()
    }
    func rename(_ id: UUID, _ title: String) { if !title.isEmpty { edit(id) { $0.title = title } } }
    func toggleFavorite(_ v: Video) {
        addOnline(v)
        edit(v.id) { $0.favorite.toggle() }
        Taste.shared.model.like(v.id, video(v.id)?.favorite == true ? 4 : -4)
    }
    func setWatched(_ id: UUID, _ on: Bool) { edit(id) { $0.watched = on; $0.position = 0 } }

    /// Запоминает место просмотра и поднимает видео в «Недавние».
    func note(_ v: Video, position: Double, duration: Double, finished: Bool = false) {
        var copy = video(v.id) ?? recent.first { $0.id == v.id } ?? v
        copy.position = finished ? 0 : position
        copy.seenAt = Date()
        if duration > 0 { copy.duration = duration }
        if finished { copy.watched = true }
        if let i = videos.firstIndex(where: { $0.id == v.id }) { videos[i] = copy }
        recent.removeAll { $0.id == v.id }
        if keepsHistory {
            recent.insert(copy, at: 0)
            if recent.count > 300 { recent.removeLast(recent.count - 300) }
        }
        save()
    }
    /// Размер кадра некоторых файлов становится известен только при просмотре.
    func learn(_ id: UUID, size: CGSize) {
        guard let v = video(id), v.width == 0 else { return }
        edit(id) { $0.width = Int(size.width); $0.height = Int(size.height) }
    }
    func position(_ v: Video) -> Double { video(v.id)?.position ?? recent.first { $0.id == v.id }?.position ?? 0 }
    /// Сохранённое видео, которое нашли в каталоге.
    func saved(_ i: WebVideoItem) -> Video? { i.page.isEmpty ? nil : videos.first { $0.web?.page == i.page } }
    func clearRecent() { recent = []; save() }
    func forget(_ id: UUID) { recent.removeAll { $0.id == id }; save() }

    func addOnline(_ v: Video) {
        guard v.isOnline, video(v.id) == nil else { return }
        videos.append(v)
        save()
    }

    func delete(_ id: UUID) {
        guard let v = video(id) else { return }
        // Пустое имя указывало бы на всю папку, поэтому удаляем только названные файлы.
        for name in [v.file] + v.subtitles where !name.isEmpty { try? FileManager.default.removeItem(at: root.appendingPathComponent(name)) }
        try? FileManager.default.removeItem(at: root.appendingPathComponent(id.uuidString + ".jpg"))
        covers.removeObject(forKey: id.uuidString as NSString)
        videos.removeAll { $0.id == id }
        recent.removeAll { $0.id == id }
        save()
    }

    /// Прикладывает файл субтитров к видео и возвращает его место.
    func addSubtitles(_ source: URL, to id: UUID) throws -> URL {
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        let name = id.uuidString + "-" + source.lastPathComponent
        let target = root.appendingPathComponent(name)
        if FileManager.default.fileExists(atPath: target.path) { try FileManager.default.removeItem(at: target) }
        try FileManager.default.copyItem(at: source, to: target)
        edit(id) { if !$0.subtitles.contains(name) { $0.subtitles.append(name) } }
        return target
    }

    // MARK: Импорт

    /// copy = false оставляет файл на прежнем месте: удобно для больших фильмов.
    func importFiles(_ urls: [URL], copy: Bool = true) {
        queue += urls.map { (url: $0, copy: copy) }
        guard task == nil else { return }
        task = Task {
            var added = 0, done = 0
            var failures: [String] = []
            while !queue.isEmpty, !Task.isCancelled {
                let (url, copy) = queue.removeFirst()
                let scoped = url.startAccessingSecurityScopedResource()
                let (files, subs) = Self.expand(url)
                // Субтитры, выбранные вместе с фильмом, находят его по имени.
                for s in subs { attach(s) }
                if files.isEmpty && subs.isEmpty { failures.append("\(url.lastPathComponent): видео не найдено.") }
                for (n, f) in files.enumerated() where !Task.isCancelled {
                    done += 1
                    importing = (f.lastPathComponent, done, done + files.count - n - 1 + queue.count)
                    do { try await importOne(f, copy: copy); added += 1 } catch { failures.append("\(f.lastPathComponent): \(error.localizedDescription)") }
                }
                for s in subs { attach(s) }
                if scoped { url.stopAccessingSecurityScopedResource() }
            }
            queue = []
            waitingSubs = []
            importing = nil
            task = nil
            if !failures.isEmpty { message = (added > 0 ? "Добавлено: \(added).\n\n" : "") + failures.prefix(6).joined(separator: "\n\n") }
        }
    }
    func cancelImport() { task?.cancel() }

    private var waitingSubs: [URL] = []
    private var names: [UUID: String] = [:]

    /// «серия 1.ru» подходит к «серия 1», а «серия 10» нет.
    nonisolated static func fits(_ sub: String, _ movie: String) -> Bool {
        guard sub.hasPrefix(movie) else { return false }
        guard let next = sub.dropFirst(movie.count).first else { return true }
        return !next.isLetter && !next.isNumber
    }

    private func attach(_ sub: URL) {
        let stem = sub.deletingPathExtension().lastPathComponent.lowercased()
        guard let id = names.filter({ Self.fits(stem, $0.value) }).max(by: { $0.value.count < $1.value.count })?.key else {
            // Фильм ещё не добавлен: откладываем копию, доступ к исходному файлу скоро закроется.
            let keep = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
            try? FileManager.default.createDirectory(at: keep, withIntermediateDirectories: true)
            let copy = keep.appendingPathComponent(sub.lastPathComponent)
            if (try? FileManager.default.copyItem(at: sub, to: copy)) != nil { waitingSubs.append(copy) }
            return
        }
        _ = try? addSubtitles(sub, to: id)
    }

    private static func expand(_ url: URL) -> (videos: [URL], subs: [URL]) {
        var dir: ObjCBool = false
        var all = [url]
        if FileManager.default.fileExists(atPath: url.path, isDirectory: &dir), dir.boolValue {
            let e = FileManager.default.enumerator(at: url, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
            all = (e?.compactMap { $0 as? URL } ?? []).sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
        }
        return (all.filter(isVideo), all.filter { subtitleExtensions.contains($0.pathExtension.lowercased()) })
    }

    private struct Info { var duration = 0.0, width = 0, height = 0, hasVideo = false }

    private func inspect(_ url: URL) async -> Info {
        let media = VLCMedia(url: url)
        _ = media.parse(options: VLCMediaParsingOptions(rawValue: 0))
        for _ in 0..<100 where media.parsedStatus.rawValue == 0 { try? await Task.sleep(nanoseconds: 100_000_000) }
        var info = Self.read(media, nil)
        if info.hasVideo, info.width > 0 { return info }
        // MPG, VOB и TS раскрывают дорожки только на ходу: запускаем файл без звука и без картинки.
        let player = VLCMediaPlayer(options: ["--no-audio"])
        let live = VLCMedia(url: url)
        player.media = live
        player.play()
        for _ in 0..<50 {
            try? await Task.sleep(nanoseconds: 100_000_000)
            let now = Self.read(live, player)
            if now.hasVideo { info = now.duration > 0 ? now : Info(duration: info.duration, width: now.width, height: now.height, hasVideo: true) }
            if info.hasVideo, info.width > 0 { break }
            if player.state == .error || player.state == .ended { break }
        }
        Retired.take(player)
        return info
    }

    private static func read(_ media: VLCMedia, _ player: VLCMediaPlayer?) -> Info {
        var info = Info()
        info.duration = max(0, Double(media.length.intValue) / 1000)
        for t in media.tracksInformation.compactMap({ $0 as? [String: Any] })
        where t[VLCMediaTracksInformationType] as? String == VLCMediaTracksInformationTypeVideo {
            info.hasVideo = true
            info.width = (t[VLCMediaTracksInformationVideoWidth] as? NSNumber)?.intValue ?? 0
            info.height = (t[VLCMediaTracksInformationVideoHeight] as? NSNumber)?.intValue ?? 0
        }
        if let size = player?.videoSize, info.width == 0, size.width > 0 { info.width = Int(size.width); info.height = Int(size.height) }
        return info
    }

    @discardableResult
    func importOne(_ source: URL, copy: Bool = true, ticket: Track? = nil) async throws -> Video {
        let id = ticket?.id ?? UUID()
        if let have = video(id), !have.isOnline { return have }
        let ext = source.pathExtension.lowercased()
        let own = source.path.hasPrefix(FileManager.default.temporaryDirectory.path) || source.path.contains("/Documents/Inbox/")
        var v = Video(id: id, title: source.deletingPathExtension().lastPathComponent, format: ext.uppercased())
        var place = source
        // Дату файла читаем до копирования: у копии она будет сегодняшней.
        let born = (try? source.resourceValues(forKeys: [.creationDateKey, .contentModificationDateKey])).flatMap { [$0.creationDate, $0.contentModificationDate].compactMap { $0 }.min() }
        if copy {
            let target = root.appendingPathComponent(id.uuidString + "." + ext)
            try? FileManager.default.removeItem(at: target)
            // Файл не перекодируется. Временный файл переносим, чтобы фильм не занимал место дважды.
            try await Task.detached(priority: .userInitiated) {
                if own { try FileManager.default.moveItem(at: source, to: target); return }
                var coordError: NSError?
                var copyError: Error?
                NSFileCoordinator().coordinate(readingItemAt: source, options: .withoutChanges, error: &coordError) { u in
                    do { try FileManager.default.copyItem(at: u, to: target) } catch { copyError = error }
                }
                if let e = copyError { throw e }
                if let e = coordError { throw e }
            }.value
            place = target
            v.file = target.lastPathComponent
            // Фильмы не должны забивать резервную копию iCloud.
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? place.setResourceValues(values)
        } else { v.bookmark = try source.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil) }

        let info = await inspect(place)
        guard info.hasVideo else {
            if copy { try? FileManager.default.removeItem(at: place) }
            throw NSError(domain: "Video", code: 1, userInfo: [NSLocalizedDescriptionKey: "Не удалось прочитать видео. Файл повреждён или защищён."])
        }
        v.duration = info.duration
        v.width = info.width
        v.height = info.height
        v.size = ((try? FileManager.default.attributesOfItem(atPath: place.path))?[.size] as? NSNumber)?.doubleValue ?? 0
        var shot: Date?
        if let item = try? await AVURLAsset(url: place).load(.creationDate) { shot = try? await item.load(.dateValue) }
        v.published = (shot ?? born).map(VideoDate.iso)
        if let t = ticket {
            v.published = t.web?.published
            v.title = t.title
            v.author = t.artist
            v.web = t.web
            if v.duration <= 0 { v.duration = t.duration }
        }
        if let art = await VideoThumbnail.make(place, duration: v.duration) {
            try? art.jpegData(compressionQuality: 0.82)?.write(to: root.appendingPathComponent(id.uuidString + ".jpg"))
        }
        if let i = videos.firstIndex(where: { $0.id == id }) {
            v.favorite = videos[i].favorite
            v.position = videos[i].position
            v.watched = videos[i].watched
            v.subtitleLinks = videos[i].subtitleLinks
            videos[i] = v
        } else { videos.append(v) }
        if let i = recent.firstIndex(where: { $0.id == id }) { v.position = recent[i].position; recent[i] = v }
        save()
        let stem = source.deletingPathExtension().lastPathComponent.lowercased()
        names[id] = stem
        for s in waitingSubs where Self.fits(s.deletingPathExtension().lastPathComponent.lowercased(), stem) { _ = try? addSubtitles(s, to: id) }
        waitingSubs.removeAll { Self.fits($0.deletingPathExtension().lastPathComponent.lowercased(), stem) }
        return video(id) ?? v
    }
}

/// Кадр из видео для списка. Если движок не ответил за отведённое время, остаётся значок.
@MainActor
final class VideoThumbnail: NSObject, VLCMediaThumbnailerDelegate {
    private var done: CheckedContinuation<UIImage?, Never>?
    private var maker: VLCMediaThumbnailer?

    static func make(_ url: URL, duration: Double) async -> UIImage? {
        let worker = VideoThumbnail()
        let image: UIImage? = await withCheckedContinuation { c in
            worker.done = c
            let m = VLCMediaThumbnailer(media: VLCMedia(url: url), andDelegate: worker)
            m.thumbnailWidth = 480
            m.thumbnailHeight = 0
            m.snapshotPosition = duration > 60 ? 0.12 : 0.3
            worker.maker = m
            m.fetchThumbnail()
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 12_000_000_000)
                worker.finish(nil)
            }
        }
        return image
    }

    private func finish(_ image: UIImage?) {
        done?.resume(returning: image)
        done = nil
        maker = nil
    }

    nonisolated func mediaThumbnailerDidTimeOut(_ mediaThumbnailer: VLCMediaThumbnailer) {
        Task { @MainActor in self.finish(nil) }
    }
    nonisolated func mediaThumbnailer(_ mediaThumbnailer: VLCMediaThumbnailer, didFinishThumbnail thumbnail: CGImage) {
        let image = UIImage(cgImage: thumbnail)
        Task { @MainActor in self.finish(image) }
    }
}
