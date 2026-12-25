import SwiftUI
import PhotosUI
import CoreTransferable
import UIKit

/// Видео из «Фото». Система отдаёт временный файл, копируем его к себе.
struct PickedMovie: Transferable {
    let url: URL
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .movie) { received in
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let copy = folder.appendingPathComponent(received.file.lastPathComponent)
            try FileManager.default.copyItem(at: received.file, to: copy)
            return PickedMovie(url: copy)
        }
    }
}

struct VideoView: View {
    @EnvironmentObject private var videos: VideoLibrary
    @EnvironmentObject private var cinema: Cinema
    @EnvironmentObject private var router: Router
    @StateObject private var web = VideoSearch()
    @StateObject private var feed = VideoFeed(keeps: true)
    @State private var section = 0
    @State private var query = ""
    @State private var picking = false
    @State private var copying = true
    @State private var folder = false
    @State private var gallery = false
    @State private var photos: [PhotosPickerItem] = []
    @State private var loadingPhotos = false
    @State private var settings = false
    @State private var clearing = false

    private var hint: String { section > 2 ? "Фильм, тема или ссылка" : "Название видео" }

    private var sorted: [Video] {
        let list = query.isEmpty ? videos.videos : videos.videos.filter { $0.title.localizedCaseInsensitiveContains(query) || $0.author.localizedCaseInsensitiveContains(query) }
        switch cinema.prefs.sort {
        case "title": return list.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        case "size": return list.sorted { $0.size > $1.size }
        case "duration": return list.sorted { $0.duration > $1.duration }
        default: return list.sorted { $0.added > $1.added }
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("Раздел", selection: $section) {
                    Text("Мои").tag(0); Text("Лента").tag(4); Text("Онлайн").tag(3); Image(systemName: "heart").accessibilityLabel("Избранное").tag(1); Image(systemName: "clock").accessibilityLabel("История").tag(2)
                }
                .pickerStyle(.segmented).padding(.horizontal).padding(.vertical, 8)
                progress
                content
            }
            .navigationTitle([1: "Избранное", 2: "История"][section] ?? "Видео")
            .searchable(text: $query, prompt: hint)
            .autocorrectionDisabled()
            .toolbar { toolbar }
            .safeAreaInset(edge: .bottom) { NowBar() }
        }
        .fileImporter(isPresented: $picking, allowedContentTypes: folder ? [.folder] : [.item], allowsMultipleSelection: !folder) { r in
            switch r {
            case .success(let urls): videos.importFiles(urls, copy: copying)
            case .failure(let e): videos.message = e.localizedDescription
            }
        }
        .photosPicker(isPresented: $gallery, selection: $photos, matching: .videos)
        .onChange(of: photos) { items in if !items.isEmpty { take(items) } }
        .sheet(isPresented: $settings) { NavigationStack { VideoSettings().sheetTitle("Настройки видео") } }
        .alert("Видео", isPresented: Binding(get: { videos.message != nil }, set: { if !$0 { videos.message = nil } })) {
            Button("Понятно", role: .cancel) {}
        } message: { Text(videos.message ?? "") }
        .onAppear(perform: demo)
    }

    @ViewBuilder private var progress: some View {
        if let s = videos.importing {
            HStack {
                ProgressView()
                Text("Добавляю \(s.done) из \(s.total): \(s.name)").font(.caption).lineLimit(1)
                Spacer()
                Button("Отменить") { videos.cancelImport() }.font(.caption)
            }
            .padding(.horizontal).padding(.bottom, 8)
        } else if loadingPhotos {
            HStack { ProgressView(); Text("Получаю видео из «Фото»").font(.caption); Spacer() }.padding(.horizontal).padding(.bottom, 8)
        }
    }

    @ViewBuilder private var content: some View {
        switch section {
        case 1: list(sorted.filter(\.favorite), "Нажмите «…» рядом с видео и выберите «В избранное».")
        case 2: recents
        case 3: WebVideoView(query: $query, search: web)
        case 4: if query.isEmpty { VideoFeedView(feed: feed) } else { WebVideoView(query: $query, search: web) }
        default: if videos.videos.isEmpty { empty } else { list(sorted, "Ничего не найдено.") }
        }
    }

    private func list(_ items: [Video], _ hint: String) -> some View {
        List {
            ForEach(items) { VideoRow(video: $0, list: items) }
            if items.isEmpty { Text(hint).foregroundStyle(.secondary).listRowSeparator(.hidden) }
            else if section == 0, videos.totalSize > 0 {
                Text("Видео занимают \(sizeText(videos.totalSize))").font(.caption).foregroundStyle(.secondary).listRowSeparator(.hidden)
            }
        }
        .listStyle(.plain)
    }

    /// История по дням: сегодня, вчера, раньше.
    private var days: [(title: String, videos: [Video])] {
        let found = query.isEmpty ? videos.recent : videos.recent.filter { $0.title.localizedCaseInsensitiveContains(query) || $0.author.localizedCaseInsensitiveContains(query) }
        var out: [(title: String, videos: [Video])] = []
        for v in found {
            let title: String
            if let d = v.seenAt {
                if Calendar.current.isDateInToday(d) { title = "Сегодня" } else if Calendar.current.isDateInYesterday(d) { title = "Вчера" }
                else { title = d.formatted(Date.FormatStyle(locale: Locale(identifier: "ru_RU")).day().month(.wide).year()) }
            } else { title = "Раньше" }
            if let n = out.firstIndex(where: { $0.title == title }) { out[n].videos.append(v) } else { out.append((title, [v])) }
        }
        return out
    }

    private var recents: some View {
        List {
            ForEach(days, id: \.title) { day in
                Section(day.title) {
                    ForEach(day.videos) { VideoRow(video: $0, list: [$0]) }
                        .onDelete { set in for id in set.map({ day.videos[$0].id }) { videos.forget(id) } }
                }
            }
            if days.isEmpty {
                Text(!query.isEmpty ? "Ничего не найдено." : cinema.prefs.keepHistory ? "Здесь появится то, что вы смотрели, вместе с местом остановки." : "История выключена в настройках видео.")
                    .foregroundStyle(.secondary).listRowSeparator(.hidden)
            } else if query.isEmpty { Button("Очистить историю", role: .destructive) { clearing = true } }
        }
        .listStyle(.plain)
        .confirmationDialog("Удалить всю историю просмотров?", isPresented: $clearing, titleVisibility: .visible) {
            Button("Очистить", role: .destructive) { videos.clearRecent() }
        }
    }

    private var empty: some View {
        ScrollView {
            VStack(spacing: 14) {
                Image(systemName: "film.stack").font(.system(size: 46)).foregroundStyle(.tint)
                Text("Добавьте видео").font(.title3.weight(.semibold))
                Text("MP4, MKV, AVI, MOV, WebM, WMV, FLV, TS, VOB и другие форматы").font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                VStack(spacing: 10) {
                    Button { pick() } label: { Label("Выбрать файлы", systemImage: "folder").frame(maxWidth: 240) }.buttonStyle(.borderedProminent)
                    Button { gallery = true } label: { Label("Взять из «Фото»", systemImage: "photo.on.rectangle").frame(maxWidth: 240) }.buttonStyle(.bordered)
                    Button { section = 3 } label: { Label("Найти в интернете", systemImage: "globe").frame(maxWidth: 240) }.buttonStyle(.bordered)
                }
                .controlSize(.large)
            }
            .padding(24)
            .frame(maxWidth: .infinity)
        }
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Button { settings = true } label: { Image(systemName: "gearshape") }.accessibilityLabel("Настройки видео")
        }
        ToolbarItemGroup(placement: .topBarTrailing) {
            Menu {
                Picker("Сортировка", selection: $cinema.prefs.sort) {
                    Text("Сначала новые").tag("added"); Text("По названию").tag("title"); Text("По размеру").tag("size"); Text("По длине").tag("duration")
                }
            } label: { Image(systemName: "arrow.up.arrow.down") }.accessibilityLabel("Сортировка")
            Menu {
                Button { pick() } label: { Label("Из файлов", systemImage: "doc") }
                Button { pick(asFolder: true) } label: { Label("Папку целиком", systemImage: "folder") }
                Button { gallery = true } label: { Label("Из «Фото»", systemImage: "photo.on.rectangle") }
                Button { pick(copy: false) } label: { Label("Открыть без копирования", systemImage: "link") }
                Button { section = 3 } label: { Label("Найти в интернете", systemImage: "globe") }
            } label: { Image(systemName: "plus") }.accessibilityLabel("Добавить видео")
        }
    }

    private func pick(copy: Bool = true, asFolder: Bool = false) {
        copying = copy
        folder = asFolder
        picking = true
    }

    private func take(_ items: [PhotosPickerItem]) {
        photos = []
        loadingPhotos = true
        Task {
            var files: [URL] = []
            for i in items { if let m = try? await i.loadTransferable(type: PickedMovie.self) { files.append(m.url) } }
            loadingPhotos = false
            if files.count < items.count { videos.message = "Часть видео не удалось получить из «Фото». Если они хранятся в iCloud, нужен интернет." }
            if !files.isEmpty { videos.importFiles(files) }
        }
    }

    /// Аргументы нужны для снимков экрана при автоматической сборке.
    private func demo() {
        let args = ProcessInfo.processInfo.arguments
        if args.contains("-videoWeb") { section = 3 }
        if args.contains("-videoFeed") || args.contains("-videoInterests") { section = 4 }
        if let i = args.firstIndex(of: "-videoPlay"), args.indices.contains(i + 1), !router.cinema, videos.importing == nil {
            let file = URL(fileURLWithPath: args[i + 1])
            Task {
                guard let v = try? await videos.importOne(file) else { return }
                cinema.play(v, in: [v])
                router.cinema = true
            }
        }
    }
}

struct VideoRow: View {
    let video: Video
    let list: [Video]
    @EnvironmentObject private var videos: VideoLibrary
    @EnvironmentObject private var cinema: Cinema
    @EnvironmentObject private var router: Router
    @State private var renaming = false
    @State private var deleting = false
    @State private var name = ""

    private var saved: Video? { videos.video(video.id) }

    var body: some View {
        HStack(spacing: 8) {
            Button { cinema.play(video, in: list); router.cinema = true } label: {
                HStack(spacing: 12) {
                    VideoArt(video: video, width: 124)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(video.title).font(.subheadline.weight(.medium)).lineLimit(2)
                        Text(video.details).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        if !video.dateText.isEmpty { Text(video.dateText).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                        HStack(spacing: 6) {
                            if video.favorite { Image(systemName: "heart.fill").foregroundStyle(.tint) }
                            if video.watched { Label("Просмотрено", systemImage: "checkmark") }
                            else if video.position > 5 { Text("Осталось " + clock(max(0, video.duration - video.position))) }
                        }
                        .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if video.isOnline, saved?.isOnline ?? true { VideoDownloadButton(video: video, downloads: videos.downloads) }
            Menu { actions } label: { Image(systemName: "ellipsis").frame(width: 32, height: 44) }.accessibilityLabel("Действия с видео")
        }
        .alert("Название видео", isPresented: $renaming) {
            TextField("Название", text: $name)
            Button("Отмена", role: .cancel) {}
            Button("Сохранить") { videos.rename(video.id, name.trimmingCharacters(in: .whitespacesAndNewlines)) }
        }
        .confirmationDialog("Удалить «\(video.title)» из приложения?", isPresented: $deleting, titleVisibility: .visible) {
            Button("Удалить", role: .destructive) { videos.delete(video.id) }
        }
    }

    @ViewBuilder private var actions: some View {
        Button { videos.toggleFavorite(video) } label: {
            Label(video.favorite ? "Убрать из избранного" : "В избранное", systemImage: video.favorite ? "heart.slash" : "heart")
        }
        if video.isOnline, saved == nil { Button { videos.addOnline(video) } label: { Label("Сохранить в «Мои»", systemImage: "plus") } }
        if let s = saved {
            Button { videos.setWatched(s.id, !s.watched) } label: { Label(s.watched ? "Не просмотрено" : "Просмотрено", systemImage: s.watched ? "eye.slash" : "eye") }
            Button { name = s.title; renaming = true } label: { Label("Переименовать", systemImage: "pencil") }
            if !s.file.isEmpty, let u = videos.url(s) { ShareLink(item: u) { Label("Поделиться файлом", systemImage: "square.and.arrow.up") } }
        }
        if let page = URL(string: video.web?.page ?? "") { Link(destination: page) { Label("Страница видео", systemImage: "safari") } }
        if saved != nil { Button(role: .destructive) { deleting = true } label: { Label("Удалить", systemImage: "trash") } }
    }
}

struct VideoArt: View {
    let video: Video
    let width: CGFloat
    @EnvironmentObject private var videos: VideoLibrary

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            if let i = videos.cover(video.id) { Image(uiImage: i).resizable().scaledToFill().frame(width: width, height: width * 9 / 16) }
            else { WideArt(link: video.web?.cover ?? "", width: width) }
            if video.duration > 0 {
                Text(clock(video.duration)).font(.caption2.monospacedDigit().weight(.medium)).foregroundStyle(.white)
                    .padding(.horizontal, 5).padding(.vertical, 2).background(.black.opacity(0.65), in: RoundedRectangle(cornerRadius: 5)).padding(5)
            }
            if video.position > 5 {
                GeometryReader { g in
                    Rectangle().fill(.tint).frame(width: g.size.width * video.progress, height: 3).frame(maxHeight: .infinity, alignment: .bottom)
                }
            }
        }
        .frame(width: width, height: width * 9 / 16)
        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        .accessibilityHidden(true)
    }
}

struct WideArt: View {
    let link: String
    let width: CGFloat
    var body: some View {
        AsyncImage(url: URL(string: link)) { image in image.resizable().scaledToFill() } placeholder: {
            ZStack {
                Color(.tertiarySystemFill)
                Image(systemName: "film").font(.system(size: width * 0.18)).foregroundStyle(.secondary)
            }
        }
        .frame(width: width, height: width * 9 / 16)
        .clipped()
    }
}

struct VideoDownloadButton: View {
    let video: Video
    @ObservedObject var downloads: Downloads
    var variant: VideoVariant?
    @EnvironmentObject private var videos: VideoLibrary
    @EnvironmentObject private var cinema: Cinema

    private var ticket: Track? { WebVideo.ticket(video, limit: cinema.prefs.downloadQuality, chosen: variant) }

    var body: some View {
        if let item = downloads.item(video.id) {
            Button { item.isFailed ? start() : downloads.cancel(video.id) } label: { state(item).frame(width: 36, height: 44) }
                .buttonStyle(.borderless).accessibilityLabel(item.isFailed ? "Скачать ещё раз" : "Отменить загрузку")
        } else if let v = videos.video(video.id), !v.isOnline {
            Image(systemName: "checkmark.circle.fill").font(.title3).foregroundStyle(.green).frame(width: 36, height: 44).accessibilityLabel("Скачано")
        } else if ticket != nil {
            Button(action: start) { Image(systemName: "arrow.down.circle").font(.title3).frame(width: 36, height: 44) }
                .buttonStyle(.borderless).accessibilityLabel("Скачать")
        }
    }

    @ViewBuilder private func state(_ item: Downloads.Item) -> some View {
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
    }

    private func start() {
        guard let t = ticket else { return }
        var p = MediaPrefs()
        p.webWifiOnly = cinema.prefs.wifiOnly
        // Сохраняем и карточку: с ней в «Мои» попадут субтитры и ссылка на страницу.
        videos.addOnline(video)
        downloads.start(t, prefs: p)
    }
}
