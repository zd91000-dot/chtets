import SwiftUI
import UIKit

@MainActor
final class VideoSearch: ObservableObject {
    @Published private(set) var items: [WebVideoItem] = []
    @Published private(set) var direct: [Video] = []
    @Published private(set) var loading = false
    @Published private(set) var failed: [VideoSource] = []
    @Published private(set) var error: String?
    @Published private(set) var canLoadMore = false
    @Published private(set) var history: [String]
    private var page = 0
    private var done = ""

    struct Request: Equatable { var query: String; var source: String; var shelf: String; var sort = "popular"; var language = ""; var only = false; var attempt = 0 }

    init() { history = Stored.load("videoHistory", fallback: ["q": [String]()])["q"] ?? [] }

    func clearHistory() { history = []; Stored.save(["q": history], "videoHistory") }
    private func remember(_ q: String) {
        guard q.count > 1 else { return }
        history.removeAll { $0.caseInsensitiveCompare(q) == .orderedSame }
        history = Array(([q] + history).prefix(12))
        Stored.save(["q": history], "videoHistory")
    }

    func run(_ r: Request) async {
        let q = r.query.trimmingCharacters(in: .whitespacesAndNewlines)
        let key = "\(q)|\(q.isEmpty ? "\(r.shelf)|\(r.sort)|\(r.language)" : "\(r.source)|\(r.only ? r.language : "")")|\(r.attempt)"
        if key == done { return }
        done = ""
        loading = true
        if !q.isEmpty {
            try? await Task.sleep(nanoseconds: 600_000_000)
            if Task.isCancelled { return }
        }
        items = []; direct = []; failed = []; error = nil; canLoadMore = false; page = 0
        if WebMusic.isLink(q) {
            do { direct = try await WebVideo.open(link: q) } catch {
                if Task.isCancelled { return }
                self.error = (error as? WebError)?.errorDescription ?? "Ссылка не открылась. Проверьте её и интернет."
            }
            loading = false
            done = key
            return
        }
        await load(r, q)
        if !Task.isCancelled { done = key; if !q.isEmpty, !items.isEmpty { remember(q); Taste.shared.searched(q) } }
    }

    func more(_ r: Request) async {
        guard !loading else { return }
        page += 1
        await load(r, r.query.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private func load(_ r: Request, _ q: String) async {
        loading = true
        failed = []
        let p = page, before = items.count
        if q.isEmpty {
            do { append(try await WebVideo.shelf(r.shelf, sort: VideoSort(rawValue: r.sort) ?? .popular, language: r.only || (VideoCategory.find(r.shelf)?.tube ?? 0) > 0 ? r.language : "", page: p)) } catch {
                if Task.isCancelled { return }
                self.error = "Каталог не ответил. Проверьте интернет."
            }
        } else {
            let strict = r.only ? r.language : ""
            let sources = VideoSource(rawValue: r.source).map { [$0] } ?? VideoSource.allCases
            // Каждый каталог показываем сразу, как только он ответил.
            await withTaskGroup(of: (VideoSource, [WebVideoItem]?).self) { group in
                for s in sources { group.addTask { (s, try? await WebVideo.search(s, q, language: strict, page: p)) } }
                for await (s, found) in group {
                    if Task.isCancelled { return }
                    if let found { append(found) } else { failed.append(s) }
                }
            }
            if Task.isCancelled { return }
            if failed.count == sources.count { error = "Каталоги не отвечают. Проверьте интернет." }
        }
        loading = false
        canLoadMore = items.count > before
    }

    private func append(_ new: [WebVideoItem]) {
        var known = Set(items.map(\.id))
        items += new.filter { known.insert($0.id).inserted }
    }
}

struct WebVideoView: View {
    @Binding var query: String
    @ObservedObject var search: VideoSearch
    @EnvironmentObject private var cinema: Cinema
    @EnvironmentObject private var videos: VideoLibrary
    @State private var attempt = 0
    @State private var opened: WebVideoItem?
    @State private var showDownloads = false

    private var isEmptyQuery: Bool { query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var request: VideoSearch.Request { .init(query: query, source: cinema.prefs.source, shelf: category.id, sort: sort.rawValue, language: cinema.prefs.webLanguage, only: cinema.prefs.onlyLanguage, attempt: attempt) }
    private var category: VideoCategory { VideoCategory.find(cinema.prefs.category) ?? VideoCategory.all[0] }
    private var sort: VideoSort { VideoSort(rawValue: cinema.prefs.webSort).flatMap { category.sorts.contains($0) ? $0 : nil } ?? .popular }

    var body: some View {
        List {
            VideoDownloadsRow(downloads: videos.downloads) { showDownloads = true }
            if isEmptyQuery { start } else {
                LanguageMenu().listRowSeparator(.hidden)
                chips([("", "Везде")] + VideoSource.allCases.map { ($0.rawValue, $0.title) }, selected: cinema.prefs.source) { cinema.prefs.source = $0 }
            }
            ForEach(search.direct) { VideoRow(video: $0, list: search.direct) }
            ForEach(search.items) { i in
                HStack(spacing: 4) {
                    Button { opened = i } label: { row(i) }.buttonStyle(.plain)
                    WebHeart(item: i)
                }
            }
            footer
        }
        .listStyle(.plain)
        .task(id: request) { await search.run(request) }
        .navigationDestination(isPresented: Binding(get: { opened != nil }, set: { if !$0 { opened = nil } })) {
            if let opened { WebVideoPage(item: opened) }
        }
        .sheet(isPresented: $showDownloads) { NavigationStack { VideoDownloadsView(downloads: videos.downloads).sheetTitle("Загрузки") } }
    }

    @ViewBuilder private var start: some View {
        Button {
            let board = UIPasteboard.general
            query = (board.url?.absoluteString ?? board.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        } label: { Label("Вставить ссылку на видео", systemImage: "link") }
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
        VStack(alignment: .leading, spacing: 10) {
            Text("Категории").font(.headline)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHGrid(rows: [GridItem(.fixed(38)), GridItem(.fixed(38)), GridItem(.fixed(38))], spacing: 8) {
                    ForEach(VideoCategory.all) { c in CategoryChip(category: c, on: c.id == category.id) { cinema.prefs.category = c.id } }
                }
            }
            .frame(height: 130)
            HStack {
                Text(category.title).font(.headline).lineLimit(1)
                Spacer()
                LanguageMenu()
                Menu {
                    Picker("Порядок", selection: Binding(get: { sort.rawValue }, set: { cinema.prefs.webSort = $0 })) { ForEach(category.sorts) { Text($0.name).tag($0.rawValue) } }
                } label: { Label(sort.name, systemImage: "arrow.up.arrow.down").font(.subheadline) }
            }
        }
        .listRowSeparator(.hidden)
    }

    /// Список урезан языком: при пустом или коротком ответе предлагаем остальные.
    private var isLimited: Bool { !cinema.prefs.webLanguage.isEmpty && (cinema.prefs.onlyLanguage || isEmptyQuery && category.tube > 0) }
    private func anyLanguage() { cinema.prefs.webLanguage = "" }

    @ViewBuilder private var footer: some View {
        if search.loading { ProgressView().frame(maxWidth: .infinity).listRowSeparator(.hidden) }
        else if let error = search.error {
            VStack(spacing: 10) {
                Text(error).foregroundStyle(.secondary).multilineTextAlignment(.center)
                Button("Повторить") { attempt += 1 }.buttonStyle(.bordered)
            }
            .frame(maxWidth: .infinity).listRowSeparator(.hidden)
        } else if search.items.isEmpty && search.direct.isEmpty && isLimited {
            VStack(spacing: 10) {
                Text("Язык «\(VideoLanguage.title(cinema.prefs.webLanguage))»: здесь ничего нет.").foregroundStyle(.secondary)
                Button("Показать на всех языках", action: anyLanguage).buttonStyle(.bordered)
            }
            .frame(maxWidth: .infinity).listRowSeparator(.hidden)
        } else if search.items.isEmpty && search.direct.isEmpty {
            Text("Ничего не найдено. Здесь ищутся видео, открытые для всех. Старые фильмы лучше искать латиницей, например «Chaplin».").foregroundStyle(.secondary).listRowSeparator(.hidden)
        } else {
            if search.canLoadMore { Button("Показать ещё") { Task { await search.more(request) } }.frame(maxWidth: .infinity).listRowSeparator(.hidden) }
            else if isLimited { Button("Показать на всех языках", action: anyLanguage).frame(maxWidth: .infinity).listRowSeparator(.hidden) }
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

    private func row(_ i: WebVideoItem) -> some View {
        HStack(spacing: 12) {
            ZStack(alignment: .bottomTrailing) {
                WideArt(link: i.cover, width: 136)
                if i.duration > 0 {
                    Text(clock(i.duration)).font(.caption2.monospacedDigit().weight(.medium)).foregroundStyle(.white)
                        .padding(.horizontal, 5).padding(.vertical, 2).background(.black.opacity(0.65), in: RoundedRectangle(cornerRadius: 5)).padding(5)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text(i.title).font(.subheadline.weight(.medium)).lineLimit(2)
                Text([i.author, VideoSource(rawValue: i.source)?.title ?? ""].filter { !$0.isEmpty }.joined(separator: ", ")).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                Text(i.dateText).font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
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

/// Выбор языка видео из интернета. Действует на ленту, категории и поиск.
struct LanguageMenu: View {
    @EnvironmentObject private var cinema: Cinema
    var body: some View {
        Menu {
            Picker("Язык", selection: $cinema.prefs.webLanguage) {
                Text("Все языки").tag("")
                ForEach(VideoLanguage.all, id: \.code) { Text($0.title).tag($0.code) }
            }
            if !cinema.prefs.webLanguage.isEmpty { Toggle("Только этот язык", isOn: $cinema.prefs.onlyLanguage) }
        } label: { Label(VideoLanguage.title(cinema.prefs.webLanguage), systemImage: "globe").font(.subheadline).lineLimit(1) }
        .accessibilityLabel("Язык видео: \(VideoLanguage.title(cinema.prefs.webLanguage))")
    }
}

/// Сердечко на карточке: добавляет видео в избранное, не открывая его.
struct WebHeart: View {
    let item: WebVideoItem
    @EnvironmentObject private var videos: VideoLibrary
    @State private var working = false

    var body: some View {
        let on = videos.saved(item)?.favorite ?? false
        Button {
            if let v = videos.saved(item) { videos.toggleFavorite(v); return }
            working = true
            Task {
                do {
                    let found = try await WebVideo.open(item)
                    guard let v = found.first else { throw WebError.text("Видео не открылось.") }
                    Taste.shared.model.opened(item, videos: found.map(\.id))
                    if videos.video(v.id)?.favorite != true { videos.toggleFavorite(v) }
                } catch { videos.message = "Не удалось добавить в избранное. Проверьте интернет или попробуйте позже." }
                working = false
            }
        } label: {
            Group { if working { ProgressView() } else { Image(systemName: on ? "heart.fill" : "heart").foregroundStyle(on ? Color.pink : Color.secondary) } }
                .frame(width: 36, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.borderless).disabled(working).accessibilityLabel(on ? "Убрать из избранного" : "В избранное")
    }
}

struct CategoryChip: View {
    let category: VideoCategory
    let on: Bool
    let tap: () -> Void
    var body: some View {
        Button(action: tap) {
            Label(category.title, systemImage: category.icon).font(.subheadline).lineLimit(1).padding(.horizontal, 12).frame(height: 36)
                .foregroundStyle(on ? Color.white : Color.primary)
                .background(on ? Color.accentColor : Color(.secondarySystemFill), in: Capsule())
        }
        .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
    }
}

struct WebVideoPage: View {
    let item: WebVideoItem
    @EnvironmentObject private var cinema: Cinema
    @EnvironmentObject private var videos: VideoLibrary
    @EnvironmentObject private var router: Router
    @State private var found: [Video] = []
    @State private var error: String?
    @State private var attempt = 0

    var body: some View {
        List {
            GeometryReader { g in
                Button { if let v = found.first { play(v, nil) } } label: {
                    ZStack {
                        WideArt(link: item.cover, width: g.size.width)
                        if found.isEmpty && error == nil { ProgressView().controlSize(.large) }
                        else if !found.isEmpty { Image(systemName: "play.circle.fill").font(.system(size: 62)).symbolRenderingMode(.palette).foregroundStyle(Color.white, Color.black.opacity(0.5)) }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain).accessibilityLabel("Смотреть")
            }
            .aspectRatio(16 / 9, contentMode: .fit)
            .listRowSeparator(.hidden)
            VStack(alignment: .leading, spacing: 4) {
                Text(item.title).font(.headline)
                if !item.dateText.isEmpty { Text(item.dateText).font(.subheadline).foregroundStyle(.secondary) }
                Text([item.author, VideoSource(rawValue: item.source)?.title ?? ""].filter { !$0.isEmpty }.joined(separator: ", ")).font(.subheadline).foregroundStyle(.secondary)
                if let page = URL(string: item.page) { Link("Открыть страницу", destination: page).font(.caption) }
            }
            .listRowSeparator(.hidden)
            if let error {
                VStack(spacing: 10) {
                    Text(error).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    Button("Повторить") { attempt += 1 }.buttonStyle(.bordered)
                }
                .frame(maxWidth: .infinity).listRowSeparator(.hidden)
            }
            if found.count == 1, let v = found.first { single(v) }
            else if !found.isEmpty { Section("Части: \(found.count)") { ForEach(found) { VideoRow(video: $0, list: found) } } }
            if !item.about.isEmpty { Section("Описание") { Text(item.about).font(.subheadline).textSelection(.enabled) } }
        }
        .listStyle(.plain)
        .navigationTitle(item.title).navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) { NowBar() }
        .task(id: attempt) {
            guard found.isEmpty else { return }
            error = nil
            do {
                found = try await WebVideo.open(item)
                Taste.shared.model.opened(item, videos: found.map(\.id))
            } catch {
                if Task.isCancelled { return }
                self.error = (error as? WebError)?.errorDescription ?? "Видео не открылось. Проверьте интернет или попробуйте позже."
            }
        }
    }

    @ViewBuilder private func single(_ v: Video) -> some View {
        HStack(spacing: 12) {
            Button { play(v, nil) } label: { Label("Смотреть", systemImage: "play.fill").frame(maxWidth: .infinity) }.buttonStyle(.borderedProminent)
            Button { videos.toggleFavorite(v) } label: {
                let on = videos.video(v.id)?.favorite ?? false
                Label(on ? "В избранном" : "В избранное", systemImage: on ? "heart.fill" : "heart").frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
        }
        .controlSize(.large).listRowSeparator(.hidden)
        Section("Качество") {
            ForEach(v.variants ?? [], id: \.url) { q in
                HStack {
                    Button { play(v, q) } label: {
                        HStack {
                            Text(q.label)
                            if q.size > 0 { Text(sizeText(q.size)).foregroundStyle(.secondary) }
                            Spacer()
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    if !q.download.isEmpty { VideoDownloadButton(video: v, downloads: videos.downloads, variant: q) }
                }
            }
            if WebVideo.ticket(v, limit: 0) == nil { Text("Автор разрешил только смотреть, без скачивания.").font(.caption).foregroundStyle(.secondary) }
        }
    }

    private func play(_ v: Video, _ q: VideoVariant?) {
        Taste.shared.started += 1
        cinema.play(v, in: found, variant: q)
        router.cinema = true
    }
}

struct VideoDownloadsRow: View {
    @ObservedObject var downloads: Downloads
    let open: () -> Void
    var body: some View {
        if !downloads.items.isEmpty {
            Button(action: open) {
                HStack {
                    Label(downloads.active > 0 ? "Скачивается: \(downloads.active)" : "Не скачалось: \(downloads.items.count)", systemImage: "arrow.down.circle.fill")
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }
}

struct VideoDownloadsView: View {
    @ObservedObject var downloads: Downloads
    @EnvironmentObject private var videos: VideoLibrary

    var body: some View {
        List {
            ForEach(downloads.items) { i in
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(i.track.title).lineLimit(1)
                        Spacer()
                        if let v = videos.video(i.id) { VideoDownloadButton(video: v, downloads: downloads) }
                        else { Button("Убрать") { downloads.cancel(i.id) }.buttonStyle(.borderless) }
                    }
                    status(i)
                }
            }
            if downloads.items.isEmpty { Text("Всё скачано. Видео лежат в разделе «Мои».").foregroundStyle(.secondary) }
            else { Button("Отменить всё", role: .destructive) { downloads.cancelAll() } }
        }
        .listStyle(.plain)
    }

    @ViewBuilder private func status(_ i: Downloads.Item) -> some View {
        switch i.state {
        case .waiting: Text("В очереди").font(.caption).foregroundStyle(.secondary)
        case .loading(let part): ProgressView(value: min(max(part, 0), 1))
        case .saving: Text("Добавляю в «Мои»").font(.caption).foregroundStyle(.secondary)
        case .failed(let text): Text(text).font(.caption).foregroundStyle(.red)
        }
    }
}
