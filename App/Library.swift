import SwiftUI
import UIKit

@MainActor
final class Library: ObservableObject {
    struct ImportState: Equatable { var name: String; var index: Int; var total: Int; var fraction: Double }

    @Published private(set) var books: [BookMeta] = []
    @Published private(set) var importing: ImportState?
    @Published var message: String?
    /// Последняя отметка, которую можно отменить.
    @Published private(set) var undo: Undo?
    struct Undo: Equatable { var id = UUID(); var text: String; var before: [BookMeta] }

    private let root: URL
    private var saveTask: Task<Void, Never>?
    private var importTask: Task<Void, Never>?
    private var queue: [URL] = []
    private let covers = NSCache<NSString, UIImage>()

    init(root: URL? = nil) {
        self.root = root ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Library", isDirectory: true)
        try? FileManager.default.createDirectory(at: self.root, withIntermediateDirectories: true)
        let index = self.root.appendingPathComponent("library.json")
        if let d = try? Data(contentsOf: index) {
            if let list = try? JSONDecoder().decode([BookMeta].self, from: d) {
                books = list.map { b in
                    // Книги, дослушанные в прежних версиях, получают отметку, чтобы не потерять её при открытии.
                    guard b.mark == nil, b.progress >= 0.995 else { return b }
                    var b = b
                    b.mark = BookShelf.done.rawValue
                    b.finishedAt = b.lastOpened
                    return b
                }
            }
            else {
                // Не затираем нечитаемый список: сохраняем копию.
                try? FileManager.default.moveItem(at: index, to: self.root.appendingPathComponent("library-\(Int(Date().timeIntervalSince1970)).bak"))
            }
        }
    }

    // MARK: Файлы

    private func folder(_ id: UUID) -> URL { root.appendingPathComponent(id.uuidString, isDirectory: true) }

    func content(of b: BookMeta) -> [Chapter]? {
        guard let d = try? Data(contentsOf: folder(b.id).appendingPathComponent("content.json")),
              let c = try? JSONDecoder().decode([Chapter].self, from: d), !c.isEmpty else { return nil }
        return c
    }

    func cover(of b: BookMeta) -> UIImage? {
        let key = b.id.uuidString as NSString
        if let i = covers.object(forKey: key) { return i }
        guard let i = UIImage(contentsOfFile: folder(b.id).appendingPathComponent("cover.jpg").path) else { return nil }
        covers.setObject(i, forKey: key)
        return i
    }

    func saveNow() {
        saveTask?.cancel()
        saveTask = nil
        if let d = try? JSONEncoder().encode(books) {
            try? d.write(to: root.appendingPathComponent("library.json"), options: .atomic)
        }
    }

    private func saveSoon() {
        guard saveTask == nil else { return }
        saveTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            if !Task.isCancelled { self?.saveNow() }
        }
    }

    private func change(_ id: UUID, _ edit: (inout BookMeta) -> Void) {
        guard let i = books.firstIndex(where: { $0.id == id }) else { return }
        edit(&books[i])
        saveSoon()
    }

    func setPosition(_ p: Position, for id: UUID) { change(id) { $0.position = p } }
    func markOpened(_ id: UUID) { change(id) { $0.lastOpened = Date() } }

    // MARK: Полки

    func book(_ id: UUID) -> BookMeta? { books.first { $0.id == id } }

    /// Место в книге не меняется, поэтому отметку всегда можно снять без потерь.
    func mark(_ ids: Set<UUID>, _ shelf: BookShelf) {
        let before = books.filter { ids.contains($0.id) && $0.shelf != shelf }
        guard !before.isEmpty else { return }
        for b in before {
            change(b.id) {
                $0.mark = shelf.rawValue
                $0.finishedAt = shelf == .done ? Date() : nil
            }
        }
        undo = Undo(text: before.count == 1 ? "«\(before[0].title)»: \(shelf.title.lowercased())" : "\(shelf.title): \(before.count)", before: before)
    }

    func undoMark() {
        for b in undo?.before ?? [] { change(b.id) { $0.mark = b.mark; $0.finishedAt = b.finishedAt } }
        undo = nil
    }
    func forgetUndo(_ id: UUID) { if undo?.id == id { undo = nil } }

    /// Включили чтение: книга переходит в «Слушаю», с какой бы полки её ни взяли.
    func markListening(_ id: UUID) {
        guard let b = book(id), b.mark != BookShelf.reading.rawValue else { return }
        change(id) { $0.mark = BookShelf.reading.rawValue; $0.finishedAt = nil }
        if undo?.before.contains(where: { $0.id == id }) == true { undo = nil }
    }

    func markFinished(_ id: UUID) { change(id) { $0.mark = BookShelf.done.rawValue; $0.finishedAt = Date() } }
    func setFavorite(_ ids: Set<UUID>, _ on: Bool) { for id in ids { change(id) { $0.favorite = on } } }

    func addBookmark(_ b: Bookmark, to id: UUID) { change(id) { $0.bookmarks.insert(b, at: 0) } }
    func removeBookmark(_ b: UUID, from id: UUID) { change(id) { $0.bookmarks.removeAll { $0.id == b } } }
    func rename(_ id: UUID, title: String, author: String) { change(id) { $0.title = title; $0.author = author } }

    func delete(_ id: UUID) {
        books.removeAll { $0.id == id }
        undo = nil
        try? FileManager.default.removeItem(at: folder(id))
        saveNow()
    }

    // MARK: Импорт

    func importFiles(_ urls: [URL]) {
        queue += urls
        guard importTask == nil else { return }
        importTask = Task {
            var added = 0
            var failures: [String] = []
            var done = 0
            while !queue.isEmpty, !Task.isCancelled {
                let url = queue.removeFirst()
                let scoped = url.startAccessingSecurityScopedResource()
                let files = Self.expand(url)
                for (n, file) in files.enumerated() {
                    if Task.isCancelled { break }
                    done += 1
                    importing = ImportState(name: file.lastPathComponent, index: done,
                                            total: done + (files.count - n - 1) + queue.count, fraction: 0)
                    do { try await importOne(file); added += 1 }
                    catch is CancellationError { break }
                    catch { failures.append("\(file.lastPathComponent): \(error.localizedDescription)") }
                }
                if files.isEmpty { failures.append("\(url.lastPathComponent): книги не найдены.") }
                if scoped { url.stopAccessingSecurityScopedResource() }
            }
            queue = []
            importing = nil
            importTask = nil
            if !failures.isEmpty {
                message = (added > 0 ? "Добавлено книг: \(added).\n\n" : "") + failures.prefix(6).joined(separator: "\n\n")
            }
        }
    }

    func cancelImport() { importTask?.cancel() }

    private static func expand(_ url: URL) -> [URL] {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue else { return [url] }
        // Книги из Apple Books иногда представлены папкой .epub.
        if url.pathExtension.lowercased() == "epub" { return [url] }
        let e = FileManager.default.enumerator(at: url, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles, .skipsPackageDescendants])
        return (e?.compactMap { $0 as? URL } ?? [])
            .filter { BookParser.extensions.contains($0.pathExtension.lowercased()) }
            .sorted { $0.path < $1.path }
    }

    private func importOne(_ url: URL) async throws {
        let update: @Sendable (Double) -> Void = { [weak self] f in
            Task { @MainActor in self?.importing?.fraction = f }
        }
        let work = Task.detached(priority: .userInitiated) { () throws -> (ParsedBook, String) in
            let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: temp) }
            let copy = temp.appendingPathComponent(url.lastPathComponent)
            // Координатор скачивает файл из iCloud, если его ещё нет на телефоне,
            // а папку .epub отдаёт готовым ZIP-архивом.
            var coordError: NSError?
            var copyError: Error?
            NSFileCoordinator().coordinate(readingItemAt: url, options: .forUploading, error: &coordError) { src in
                do { try FileManager.default.copyItem(at: src, to: copy) } catch { copyError = error }
            }
            if let e = copyError ?? coordError { throw e }
            return (try BookParser.parse(url: copy, progress: update), url.pathExtension.uppercased())
        }
        let (book, format) = try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
        try add(book, format: format)
    }

    @discardableResult
    func add(_ book: ParsedBook, format: String) throws -> BookMeta {
        let meta = BookMeta(title: book.title, author: book.author, language: book.language ?? "ru", format: format,
                            chapterTitles: book.chapters.map(\.title), chapterLengths: book.chapters.map(\.length))
        if books.contains(where: { $0.title == meta.title && $0.author == meta.author && $0.chapterLengths == meta.chapterLengths }) {
            throw NSError(domain: "Library", code: 1, userInfo: [NSLocalizedDescriptionKey: "Эта книга уже есть в библиотеке."])
        }
        let dir = folder(meta.id)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try JSONEncoder().encode(book.chapters).write(to: dir.appendingPathComponent("content.json"), options: .atomic)
        if let c = book.cover, let image = UIImage(data: c) {
            let scale = min(1, 700 / max(image.size.width, 1))
            let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            let jpeg = UIGraphicsImageRenderer(size: size, format: format)
                .jpegData(withCompressionQuality: 0.85) { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
            try? jpeg.write(to: dir.appendingPathComponent("cover.jpg"))
        }
        books.insert(meta, at: 0)
        saveNow()
        return meta
    }

    func addText(title: String, text: String) {
        var book = BookParser.parsePlain(text, name: title.isEmpty ? "Заметка" : title, markdown: false)
        book.language = book.language ?? (text.range(of: "[А-Яа-яЁё]", options: .regularExpression) != nil ? "ru" : "en")
        guard !book.chapters.isEmpty else { message = BookError.empty.localizedDescription; return }
        do { try add(book, format: "TXT") } catch { message = error.localizedDescription }
    }

    static let sample = """
    Глава 1. Знакомство

    Добро пожаловать! Это приложение читает книги вслух. Нажмите на кнопку воспроизведения, и текст зазвучит.

    — А если нужен другой голос? — спросите вы.

    — Нажмите на имя голоса внизу экрана. Там же меняются скорость и таймер сна.

    Коснитесь любого абзаца, чтобы начать чтение с него. Экран можно заблокировать: чтение продолжится, а управлять им можно с наушников.

    Глава 2. Как добавить свои книги

    Вернитесь в библиотеку и нажмите на плюс. Подойдут книги в форматах EPUB, FB2, PDF, MOBI, AZW3, DOCX, ODT, RTF, HTML и TXT.

    Сканы в PDF распознаются автоматически. Это занимает некоторое время, поэтому не закрывайте приложение до конца импорта.
    """
}
