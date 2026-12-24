import SwiftUI
import UIKit

/// Ищет сразу во всех каталогах и показывает ответы по мере готовности.
@MainActor
final class WebSearch: ObservableObject {
    @Published private(set) var songs: [Track] = []
    @Published private(set) var albums: [WebAlbum] = []
    @Published private(set) var loading = false
    @Published private(set) var failed: [WebSource] = []
    @Published private(set) var error: String?
    @Published private(set) var canLoadMore = false
    @Published private(set) var popular: [String: [Track]] = [:]
    @Published private(set) var popularError = false
    @Published private(set) var history: [String]
    private var text = ""
    private var sources: [WebSource] = []
    private var page = 0
    private var done = ""

    init() { history = Stored.load("webHistory", fallback: ["q": [String]()])["q"] ?? [] }

    func remember(_ q: String) {
        let t = q.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.count > 1, !WebMusic.isLink(t) else { return }
        history.removeAll { $0.caseInsensitiveCompare(t) == .orderedSame }
        history = Array(([t] + history).prefix(12))
        Stored.save(["q": history], "webHistory")
    }
    func clearHistory() { history = []; Stored.save(["q": history], "webHistory") }

    func loadPopular(_ genre: String) async {
        popularError = false
        if popular[genre] != nil { return }
        do {
            let list = try await WebMusic.popular(genre: genre)
            popular[genre] = list
        } catch { if !Task.isCancelled { popularError = true } }
    }

    func run(_ raw: String, source: String, force: Bool = false) async {
        let q = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let key = source + "|" + q
        // Возврат на вкладку не должен повторять уже законченный поиск.
        if key == done, !force { return }
        done = ""
        guard !q.isEmpty else { songs = []; albums = []; failed = []; error = nil; loading = false; canLoadMore = false; return }
        loading = true
        try? await Task.sleep(nanoseconds: 600_000_000)
        if Task.isCancelled { return }
        songs = []; albums = []; failed = []; error = nil; canLoadMore = false
        if WebMusic.isLink(q) {
            do {
                switch try await WebMusic.open(q) {
                case .song(let t): songs = [t]
                case .album(let id): albums = [try await WebMusic.album(id).album]
                }
            } catch {
                if Task.isCancelled { return }
                self.error = (error as? WebError)?.errorDescription ?? "Ссылка не открылась. Проверьте её и интернет."
            }
            loading = false
            done = key
            return
        }
        text = q
        page = 0
        sources = WebSource(rawValue: source).map { [$0] } ?? WebSource.allCases
        await load()
        if !Task.isCancelled { done = key; if !songs.isEmpty || !albums.isEmpty { remember(q) } }
    }

    func more() async {
        guard !loading else { return }
        page += 1
        await load()
    }

    private enum Reply { case found(WebSource, WebResult), failed(WebSource), timeUp }

    private func load() async {
        loading = true
        failed = []
        let q = text, p = page, list = sources
        let before = songs.count + albums.count
        await withTaskGroup(of: Reply.self) { group in
            for s in list {
                group.addTask {
                    do { return .found(s, try await WebMusic.search(s, q, page: p)) } catch { return .failed(s) }
                }
            }
            group.addTask { try? await Task.sleep(nanoseconds: 2_500_000_000); return .timeUp }
            // Ответы первых секунд перемешиваем по точности, опоздавшие дописываем в конец, чтобы список не прыгал.
            var early: [[Track]] = []
            var waiting = list.count
            var published = false
            for await reply in group {
                if Task.isCancelled { group.cancelAll(); return }
                switch reply {
                case .found(_, let r):
                    waiting -= 1
                    let known = Set(albums.map(\.id))
                    albums += r.albums.filter { !known.contains($0.id) }
                    if published { append(WebMusic.merge([r.songs], query: q)) } else { early.append(r.songs) }
                case .failed(let s):
                    waiting -= 1
                    failed.append(s)
                case .timeUp:
                    published = true
                    append(WebMusic.merge(early, query: q))
                }
                if waiting == 0 {
                    if !published { append(WebMusic.merge(early, query: q)) }
                    group.cancelAll()
                    return
                }
            }
        }
        if Task.isCancelled { return }
        loading = false
        canLoadMore = songs.count + albums.count > before
        if failed.count == list.count { error = "Каталоги не отвечают. Проверьте интернет." }
    }

    private func append(_ new: [Track]) {
        var known = Set(songs.map(\.id))
        songs += new.filter { known.insert($0.id).inserted }
    }
}

struct WebMusicView: View {
    @Binding var query: String
    @ObservedObject var search: WebSearch
    @EnvironmentObject private var deck: Deck
    @EnvironmentObject private var downloads: Downloads
    @State private var genre = ""
    @State private var album: WebAlbum?
    @State private var showDownloads = false
    @State private var attempt = 0

    private static let genres = [("", "Все"), ("Electronic", "Электроника"), ("Pop", "Поп"), ("Rock", "Рок"), ("Hip-Hop/Rap", "Хип-хоп"),
                                 ("Classical", "Классика"), ("Jazz", "Джаз"), ("Lo-Fi", "Лоу-фай"), ("Ambient", "Эмбиент"), ("House", "Хаус"),
                                 ("Techno", "Техно"), ("R&B/Soul", "Соул"), ("Acoustic", "Акустика"), ("Metal", "Метал"), ("Folk", "Фолк"),
                                 ("Blues", "Блюз"), ("Latin", "Латино"), ("Soundtrack", "Саундтреки")]

    private struct Request: Equatable { let query, source: String; let attempt: Int }
    private var isEmptyQuery: Bool { query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        List {
            if !downloads.items.isEmpty { downloadsRow }
            if isEmptyQuery { start } else { results }
        }
        .listStyle(.plain)
        .task(id: Request(query: query, source: deck.prefs.webSource, attempt: attempt)) {
            await search.run(query, source: deck.prefs.webSource, force: attempt > 0)
        }
        .task(id: genre) { await search.loadPopular(genre) }
        .navigationDestination(isPresented: Binding(get: { album != nil }, set: { if !$0 { album = nil } })) {
            if let album { WebAlbumPage(album: album) }
        }
        .sheet(isPresented: $showDownloads) { NavigationStack { DownloadsView().sheetTitle("Загрузки") } }
    }

    private var downloadsRow: some View {
        Button { showDownloads = true } label: {
            HStack {
                Label(downloads.active > 0 ? "Скачивается: \(downloads.active)" : "Не скачалось: \(downloads.items.count)", systemImage: "arrow.down.circle.fill")
                Spacer()
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    // MARK: Пока ничего не введено

    @ViewBuilder private var start: some View {
        Button {
            let board = UIPasteboard.general
            query = (board.url?.absoluteString ?? board.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        } label: { Label("Вставить ссылку на песню", systemImage: "link") }
        if !search.history.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Вы искали").font(.headline)
                    Spacer()
                    Button("Очистить") { search.clearHistory() }.font(.subheadline).buttonStyle(.borderless)
                }
                chips(search.history.map { ($0, $0) }, selected: nil) { query = $0 }
            }
            .listRowSeparator(.hidden)
        }
        VStack(alignment: .leading, spacing: 8) {
            Text("Популярное за месяц").font(.headline)
            chips(Self.genres, selected: genre) { genre = $0 }
        }
        .listRowSeparator(.hidden)
        if let list = search.popular[genre] {
            ForEach(list) { TrackRow(track: $0, list: list) }
            if list.isEmpty { note("В этом жанре пока пусто.") }
        } else if search.popularError {
            VStack(spacing: 10) {
                Text("Не удалось загрузить список. Проверьте интернет.").foregroundStyle(.secondary).multilineTextAlignment(.center)
                Button("Повторить") { Task { await search.loadPopular(genre) } }.buttonStyle(.bordered)
            }
            .frame(maxWidth: .infinity).listRowSeparator(.hidden)
        } else { ProgressView().frame(maxWidth: .infinity).listRowSeparator(.hidden) }
    }

    // MARK: Результаты

    @ViewBuilder private var results: some View {
        chips([("", "Везде")] + WebSource.allCases.map { ($0.rawValue, $0.title) }, selected: deck.prefs.webSource) { deck.prefs.webSource = $0 }
            .listRowSeparator(.hidden)
        if !search.albums.isEmpty {
            if search.songs.isEmpty && !search.loading { ForEach(search.albums) { a in Button { album = a } label: { albumRow(a) } } }
            else { shelf }
        }
        ForEach(search.songs) { TrackRow(track: $0, list: search.songs) }
        if search.loading { ProgressView().frame(maxWidth: .infinity).listRowSeparator(.hidden) }
        else if let error = search.error {
            VStack(spacing: 10) {
                Text(error).foregroundStyle(.secondary).multilineTextAlignment(.center)
                Button("Повторить") { attempt += 1 }.buttonStyle(.bordered)
            }
            .frame(maxWidth: .infinity).listRowSeparator(.hidden)
        } else {
            if search.songs.isEmpty && search.albums.isEmpty {
                note("Ничего не найдено. Здесь ищется музыка, которую авторы открыли для всех. Попробуйте написать латиницей, например «Tchaikovsky».")
            } else if search.canLoadMore {
                Button("Показать ещё") { Task { await search.more() } }.frame(maxWidth: .infinity).listRowSeparator(.hidden)
            }
            if !search.failed.isEmpty {
                HStack {
                    Text("Не ответили: " + search.failed.map(\.title).joined(separator: ", ")).font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("Повторить") { attempt += 1 }.font(.caption).buttonStyle(.borderless)
                }
                .listRowSeparator(.hidden)
            }
        }
    }

    private var shelf: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Альбомы и концерты").font(.headline)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 12) {
                    ForEach(search.albums) { a in
                        Button { album = a } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                WebArt(link: a.cover, size: 120, icon: "square.stack")
                                Text(a.title).font(.caption.weight(.medium)).lineLimit(2)
                                Text(a.artist).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                            }
                            .frame(width: 120, alignment: .leading)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .frame(height: 186)
        }
        .listRowSeparator(.hidden)
    }

    private func albumRow(_ a: WebAlbum) -> some View {
        HStack(spacing: 12) {
            WebArt(link: a.cover, size: 54, icon: "square.stack")
            VStack(alignment: .leading, spacing: 2) {
                Text(a.title).lineLimit(2).foregroundStyle(Color.primary)
                Text([a.artist, a.year].filter { !$0.isEmpty }.joined(separator: ", ")).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
        }
        .contentShape(Rectangle())
    }

    private func note(_ text: String) -> some View {
        Text(text).foregroundStyle(.secondary).listRowSeparator(.hidden)
    }

    private func chips(_ list: [(String, String)], selected: String?, pick: @escaping (String) -> Void) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack {
                ForEach(list, id: \.0) { c in
                    Button(c.1) { pick(c.0) }.buttonStyle(.bordered).tint(selected == c.0 ? Color.accentColor : Color.secondary)
                }
            }
        }
    }
}

struct WebAlbumPage: View {
    let album: WebAlbum
    @EnvironmentObject private var deck: Deck
    @EnvironmentObject private var downloads: Downloads
    @EnvironmentObject private var music: MusicLibrary
    @State private var songs: [Track] = []
    @State private var madePlaylist = false
    @State private var loading = true
    @State private var error: String?
    @State private var attempt = 0

    private var left: [Track] { songs.filter { music.track($0.id)?.isOnline ?? true } }

    var body: some View {
        List {
            HStack(spacing: 14) {
                WebArt(link: album.cover, size: 96, icon: "square.stack")
                VStack(alignment: .leading, spacing: 4) {
                    Text(album.title).font(.headline).lineLimit(3)
                    Text([album.artist, album.year].filter { !$0.isEmpty }.joined(separator: ", ")).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                    if let page = URL(string: album.page) { Link("Страница в Архиве", destination: page).font(.caption) }
                }
            }
            .listRowSeparator(.hidden)
            if !songs.isEmpty {
                HStack(spacing: 12) {
                    Button { deck.setShuffle(false); deck.play(songs[0], in: songs) } label: { Label("Слушать", systemImage: "play.fill").frame(maxWidth: .infinity) }
                    Button { downloads.start(left, prefs: deck.prefs) } label: {
                        Label(left.isEmpty ? "Скачано" : "Скачать всё", systemImage: left.isEmpty ? "checkmark" : "arrow.down").frame(maxWidth: .infinity)
                    }
                    .disabled(left.isEmpty)
                }
                .buttonStyle(.bordered).controlSize(.large).listRowSeparator(.hidden)
            }
            if !songs.isEmpty {
                Button {
                    music.createPlaylist(album.title, songs: songs)
                    madePlaylist = true
                } label: { Label(madePlaylist ? "Плейлист создан" : "Сохранить как плейлист", systemImage: madePlaylist ? "checkmark" : "text.badge.plus") }
                    .disabled(madePlaylist)
            }
            ForEach(songs) { TrackRow(track: $0, list: songs) }
            if loading { ProgressView().frame(maxWidth: .infinity).listRowSeparator(.hidden) }
            else if let error {
                VStack(spacing: 10) {
                    Text(error).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    Button("Повторить") { attempt += 1 }.buttonStyle(.bordered)
                }
                .frame(maxWidth: .infinity).listRowSeparator(.hidden)
            } else if songs.isEmpty { Text("В этом альбоме нет открытых песен.").foregroundStyle(.secondary).listRowSeparator(.hidden) }
        }
        .listStyle(.plain)
        .navigationTitle(album.title).navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) { NowBar() }
        .task(id: attempt) {
            guard songs.isEmpty else { return }
            loading = true
            error = nil
            do { songs = try await WebMusic.album(album.id).songs }
            catch {
                if Task.isCancelled { return }
                self.error = (error as? WebError)?.errorDescription ?? "Альбом не загрузился. Проверьте интернет."
            }
            loading = false
        }
    }
}

struct DownloadsView: View {
    @EnvironmentObject private var downloads: Downloads
    @EnvironmentObject private var deck: Deck

    var body: some View {
        List {
            ForEach(downloads.items) { i in
                HStack(spacing: 12) {
                    TrackArt(track: i.track, size: 46)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(i.track.title).lineLimit(1)
                        status(i)
                    }
                    Spacer(minLength: 4)
                    DownloadButton(track: i.track)
                }
            }
            if downloads.items.isEmpty { Text("Всё скачано. Песни лежат в разделе «Песни».").foregroundStyle(.secondary) }
            else {
                if downloads.items.contains(where: \.isFailed) {
                    Button("Повторить неудачные") { downloads.start(downloads.items.filter(\.isFailed).map(\.track), prefs: deck.prefs) }
                }
                Button("Отменить всё", role: .destructive) { downloads.cancelAll() }
            }
        }
        .listStyle(.plain)
    }

    @ViewBuilder private func status(_ i: Downloads.Item) -> some View {
        switch i.state {
        case .waiting: Text("В очереди").font(.caption).foregroundStyle(.secondary)
        case .loading(let part): ProgressView(value: min(max(part, 0), 1))
        case .saving: Text("Добавляю в медиатеку").font(.caption).foregroundStyle(.secondary)
        case .failed(let text): Text(text).font(.caption).foregroundStyle(.red)
        }
    }
}

/// Одна кнопка на все случаи: скачать, отменить, повторить или сохранить без скачивания.
struct DownloadButton: View {
    let track: Track
    @EnvironmentObject private var downloads: Downloads
    @EnvironmentObject private var music: MusicLibrary
    @EnvironmentObject private var deck: Deck

    var body: some View {
        Button(action: tap) { icon.frame(width: 36, height: 44) }
            .buttonStyle(.borderless)
            .disabled(isSaved)
            .accessibilityLabel(label)
    }

    private var item: Downloads.Item? { downloads.item(track.id) }
    private var isSaved: Bool {
        guard item == nil, let t = music.track(track.id) else { return false }
        return !t.isOnline || !Downloads.canDownload(track)
    }

    @ViewBuilder private var icon: some View {
        if let item {
            switch item.state {
            case .loading(let part):
                ZStack {
                    Circle().stroke(Color.secondary.opacity(0.3), lineWidth: 2.5)
                    Circle().trim(from: 0, to: max(0.03, part)).stroke(Color.accentColor, lineWidth: 2.5).rotationEffect(.degrees(-90))
                    Image(systemName: "stop.fill").font(.system(size: 8))
                }
                .frame(width: 22, height: 22)
            case .failed: Image(systemName: "arrow.clockwise.circle").font(.title3).foregroundStyle(.red)
            default: ProgressView()
            }
        } else if let t = music.track(track.id), !t.isOnline { Image(systemName: "checkmark.circle.fill").font(.title3).foregroundStyle(.green) }
        else if Downloads.canDownload(track) { Image(systemName: "arrow.down.circle").font(.title3) }
        else { Image(systemName: isSaved ? "checkmark.icloud" : "plus.circle").font(.title3) }
    }

    private var label: String {
        if let item { return item.isFailed ? "Скачать ещё раз" : "Отменить загрузку" }
        if isSaved { return "Уже в медиатеке" }
        return Downloads.canDownload(track) ? "Скачать" : "Сохранить в медиатеку"
    }

    private func tap() {
        if let item, !item.isFailed { downloads.cancel(track.id) }
        else if Downloads.canDownload(track) { downloads.start(track, prefs: deck.prefs) }
        else { music.addOnline(track) }
    }
}

struct WebArt: View {
    let link: String
    let size: CGFloat
    var icon = "music.note"

    var body: some View {
        AsyncImage(url: URL(string: link)) { image in image.resizable().scaledToFill() } placeholder: {
            ZStack {
                Color(.tertiarySystemFill)
                Image(systemName: icon).font(.system(size: size * 0.36)).foregroundStyle(.secondary)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.14, style: .continuous))
        .accessibilityHidden(true)
    }
}
