import Foundation
import UIKit

/// Загрузка песен и видео. Работает и тогда, когда приложение свёрнуто или экран заблокирован.
@MainActor
final class Downloads: NSObject, ObservableObject {
    struct Item: Identifiable, Equatable {
        enum State: Equatable { case waiting, loading(Double), saving, failed(String) }
        var track: Track
        var state: State
        var id: UUID { track.id }
        var isFailed: Bool { if case .failed = state { return true }; return false }
    }

    nonisolated static let musicID = "app.chtets.reader.music"
    /// iOS передаёт его, когда будит приложение ради законченных загрузок.
    static var wakeUp: [String: () -> Void] = [:]

    @Published private(set) var items: [Item] = []
    var active: Int { items.filter { !$0.isFailed }.count }

    private let sessionID: String
    nonisolated private let known: Set<String>
    private let has: (UUID) -> Bool
    private let store: (URL, Track) async throws -> Void
    private var session: URLSession!
    private var shown: [UUID: Date] = [:]
    private var savingNow = 0
    private var tries: [UUID: Int] = [:]
    private var eventsDone = false

    convenience init(music: MusicLibrary, background: Bool = true) {
        self.init(sessionID: Downloads.musicID, background: background, known: MusicLibrary.extensions,
                  has: { id in music.track(id).map { !$0.isOnline } ?? false },
                  save: { file, t in _ = try await music.importOne(file, web: t) })
    }

    init(sessionID: String, background: Bool, known: Set<String>, has: @escaping (UUID) -> Bool, save: @escaping (URL, Track) async throws -> Void) {
        self.sessionID = sessionID
        self.known = known
        self.has = has
        self.store = save
        super.init()
        let c = background ? URLSessionConfiguration.background(withIdentifier: sessionID) : .default
        c.httpMaximumConnectionsPerHost = 2
        c.timeoutIntervalForRequest = 60
        c.httpAdditionalHeaders = ["User-Agent": "Tembr/2.12"]
        if background { c.sessionSendsLaunchEvents = true }
        session = URLSession(configuration: c, delegate: self, delegateQueue: .main)
        // Загрузки, начатые до перезапуска приложения, снова появляются в списке.
        session.getAllTasks { tasks in
            let found = tasks.filter { $0.state == .running || $0.state == .suspended }.compactMap { Self.track($0) }
            Task { @MainActor [weak self] in
                for t in found { self?.set(t, .waiting, onlyNew: true) }
            }
        }
    }

    nonisolated private static func track(_ task: URLSessionTask) -> Track? {
        task.taskDescription.flatMap { try? JSONDecoder().decode(Track.self, from: Data($0.utf8)) }
    }

    func item(_ id: UUID) -> Item? { items.first { $0.id == id } }

    nonisolated static func canDownload(_ t: Track) -> Bool { !(t.web?.download ?? "").isEmpty }

    nonisolated static func address(_ t: Track, lossless: Bool) -> URL? {
        guard let w = t.web else { return nil }
        return URL(string: lossless && !w.lossless.isEmpty ? w.lossless : w.download)
    }

    func start(_ t: Track, prefs: MediaPrefs) {
        if has(t.id) { return }
        if let i = item(t.id), !i.isFailed { return }
        guard let url = Self.address(t, lossless: prefs.webLossless) else { return }
        var r = URLRequest(url: url)
        r.allowsExpensiveNetworkAccess = !prefs.webWifiOnly
        r.allowsCellularAccess = !prefs.webWifiOnly
        let task = session.downloadTask(with: r)
        task.taskDescription = (try? JSONEncoder().encode(t)).map { String(decoding: $0, as: UTF8.self) }
        set(t, .waiting)
        task.resume()
    }

    func start(_ list: [Track], prefs: MediaPrefs) {
        for t in list where Self.canDownload(t) { start(t, prefs: prefs) }
    }

    func cancel(_ id: UUID) {
        items.removeAll { $0.id == id }
        session.getAllTasks { tasks in
            for t in tasks where Self.track(t)?.id == id { t.cancel() }
        }
    }

    func cancelAll() { for i in items { cancel(i.id) } }

    private func set(_ t: Track, _ state: Item.State, onlyNew: Bool = false) {
        if let i = items.firstIndex(where: { $0.id == t.id }) {
            if !onlyNew { items[i].state = state }
        } else { items.append(Item(track: t, state: state)) }
    }

    /// Сервер ответил «слишком часто»: ждём и пробуем снова, не беспокоя пользователя.
    private func retry(_ t: Track, _ request: URLRequest?, _ response: HTTPURLResponse?) {
        let n = (tries[t.id] ?? 0) + 1
        tries[t.id] = n
        guard n < 6, let request else { tries[t.id] = nil; set(t, .failed("Сервер занят. Попробуйте позже.")); return }
        set(t, .waiting)
        Task {
            try? await Task.sleep(nanoseconds: UInt64(WebMusic.pause(response, attempt: n) * 1_000_000_000))
            guard item(t.id) != nil else { return } // загрузку отменили
            let task = session.downloadTask(with: request)
            task.taskDescription = (try? JSONEncoder().encode(t)).map { String(decoding: $0, as: UTF8.self) }
            task.resume()
        }
    }

    private func save(_ file: URL, _ t: Track) {
        tries[t.id] = nil
        savingNow += 1
        set(t, .saving)
        Task {
            do {
                try await store(file, t)
                items.removeAll { $0.id == t.id }
            } catch { set(t, .failed(error.localizedDescription)) }
            try? FileManager.default.removeItem(at: file)
            savingNow -= 1
            finishWakeUp()
        }
    }

    private func finishWakeUp() {
        guard eventsDone, savingNow == 0 else { return }
        eventsDone = false
        Self.wakeUp.removeValue(forKey: sessionID)?()
    }

    /// Расширение берём из имени, которое прислал сервер, потом из адреса, потом из каталога.
    nonisolated static func fileExtension(suggested: String?, url: URL?, format: String, known: Set<String> = MusicLibrary.extensions) -> String {
        for name in [suggested ?? "", url?.lastPathComponent ?? ""] {
            let e = (name as NSString).pathExtension.lowercased()
            if known.contains(e) { return e }
        }
        let f = format.lowercased()
        return known.contains(f) ? f : (known.contains("mp4") ? "mp4" : "mp3")
    }
}

extension Downloads: URLSessionDownloadDelegate {
    // Очередь делегата главная, поэтому обращаться к состоянию здесь безопасно.
    nonisolated func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                                totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard let t = Self.track(downloadTask) else { return }
        let part = totalBytesExpectedToWrite > 0 ? Double(totalBytesWritten) / Double(totalBytesExpectedToWrite) : 0
        MainActor.assumeIsolated {
            guard self.item(t.id) != nil, Date().timeIntervalSince(self.shown[t.id] ?? .distantPast) > 0.3 else { return }
            self.shown[t.id] = Date()
            self.set(t, .loading(part))
        }
    }

    nonisolated func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard let t = Self.track(downloadTask) else { return }
        let response = downloadTask.response as? HTTPURLResponse
        let code = response?.statusCode ?? 0
        if code == 429 || code == 503 {
            let request = downloadTask.originalRequest
            MainActor.assumeIsolated { if self.item(t.id) != nil { self.retry(t, request, response) } }
            return
        }
        let type = response?.mimeType?.lowercased() ?? ""
        // Файл исчезнет сразу после выхода отсюда, поэтому переносим его немедленно.
        let ext = Self.fileExtension(suggested: response?.suggestedFilename, url: downloadTask.originalRequest?.url, format: t.format, known: known)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + "." + ext)
        let good = (200..<300).contains(code) && !type.hasPrefix("text/") && (try? FileManager.default.moveItem(at: location, to: file)) != nil
        MainActor.assumeIsolated {
            if good { self.save(file, t) }
            else { self.set(t, .failed(code == 403 || code == 401 ? "Автор закрыл скачивание." : "Сервер не отдал файл. Попробуйте позже.")) }
        }
    }

    nonisolated func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error, let t = Self.track(task), (error as? URLError)?.code != .cancelled else { return }
        MainActor.assumeIsolated { self.set(t, .failed("Загрузка прервалась. Проверьте интернет.")) }
    }

    nonisolated func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        MainActor.assumeIsolated {
            self.eventsDone = true
            self.finishWakeUp()
        }
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask { ScreenTurn.allowed }
    func application(_ application: UIApplication, handleEventsForBackgroundURLSession identifier: String, completionHandler: @escaping () -> Void) {
        Downloads.wakeUp[identifier] = completionHandler
    }
}
