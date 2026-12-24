import SwiftUI

struct PlaylistPage: View {
    let id: UUID
    @EnvironmentObject private var music: MusicLibrary
    @EnvironmentObject private var downloads: Downloads
    @EnvironmentObject private var deck: Deck
    @State private var adding: AddSource?
    @State private var picking = false
    @State private var renaming = false
    @State private var name = ""

    private var playlist: Playlist? { music.playlists.first { $0.id == id } }

    var body: some View {
        let tracks: [Track] = playlist.map(music.tracks(in:)) ?? []
        let online: [Track] = tracks.filter { $0.isOnline && Downloads.canDownload($0) }
        VStack(spacing: 0) {
            if let s = music.importing {
                HStack {
                    ProgressView()
                    Text("Добавляю \(s.done) из \(s.total): \(s.name)").font(.caption).lineLimit(1)
                    Spacer()
                }
                .padding(.horizontal).padding(.vertical, 6)
            }
            if tracks.isEmpty { empty } else { TrackList(tracks: tracks, playlist: id) }
        }
        .navigationTitle(playlist?.name ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if !tracks.isEmpty { EditButton() }
                Menu { sources } label: { Image(systemName: "plus") }.accessibilityLabel("Добавить песни")
                Menu {
                    Button { name = playlist?.name ?? ""; renaming = true } label: { Label("Переименовать", systemImage: "pencil") }
                    if !online.isEmpty {
                        Button { downloads.start(online, prefs: deck.prefs) } label: { Label("Скачать из интернета: \(online.count)", systemImage: "arrow.down.circle") }
                    }
                } label: { Image(systemName: "ellipsis.circle") }.accessibilityLabel("Действия с плейлистом")
            }
        }
        .safeAreaInset(edge: .bottom) { NowBar() }
        .sheet(item: $adding) { AddSongsView(playlist: id, source: $0) }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.item], allowsMultipleSelection: true) { r in
            switch r {
            case .success(let urls): music.importFiles(urls, to: id)
            case .failure(let e): music.message = e.localizedDescription
            }
        }
        .alert("Название плейлиста", isPresented: $renaming) {
            TextField("Название", text: $name)
            Button("Отмена", role: .cancel) {}
            Button("Сохранить") { music.renamePlaylist(id, name.trimmingCharacters(in: .whitespacesAndNewlines)) }
        }
    }

    @ViewBuilder private var sources: some View {
        Button { adding = .library } label: { Label("Из медиатеки", systemImage: "music.note.list") }
        Button { adding = .web } label: { Label("Из интернета", systemImage: "globe") }
        Button { picking = true } label: { Label("Из файлов", systemImage: "folder") }
    }

    private var empty: some View {
        VStack(spacing: 12) {
            Image(systemName: "text.badge.plus").font(.system(size: 44)).foregroundStyle(.tint)
            Text("Добавьте песни").font(.title3.weight(.semibold))
            Text("Можно смешивать файлы, песни из интернета и медиатеки.").font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
            VStack(spacing: 10) { sources }
                .buttonStyle(.bordered).controlSize(.large)
        }
        .padding(30)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

enum AddSource: Int, Identifiable {
    case library, web
    var id: Int { rawValue }
}

/// Выбор песен для плейлиста: нажатие добавляет, повторное убирает.
struct AddSongsView: View {
    let playlist: UUID
    @State var source: AddSource
    @EnvironmentObject private var music: MusicLibrary
    @EnvironmentObject private var deck: Deck
    @Environment(\.dismiss) private var dismiss
    @StateObject private var search = WebSearch()
    @State private var query = ""
    @State private var attempt = 0

    private struct Request: Equatable { let query: String; let web: Bool; let attempt: Int }
    private var count: Int { music.playlists.first { $0.id == playlist }?.tracks.count ?? 0 }
    private var hint: String { source == .web ? "Песня, автор, жанр или ссылка" : "Песня или исполнитель" }

    private var library: [Track] {
        let all = music.tracks.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        if query.isEmpty { return all }
        return all.filter { $0.title.localizedCaseInsensitiveContains(query) || $0.artist.localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("Откуда", selection: $source) { Text("Медиатека").tag(AddSource.library); Text("Интернет").tag(AddSource.web) }
                    .pickerStyle(.segmented).padding(.horizontal).padding(.vertical, 8)
                List { if source == .library { mine } else { web } }.listStyle(.plain)
            }
            .navigationTitle("Песен: \(count)").navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: hint)
            .autocorrectionDisabled()
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Готово") { dismiss() } } }
        }
        .task(id: Request(query: query, web: source == .web, attempt: attempt)) {
            if source == .web { await search.run(query, source: "", force: attempt > 0) }
        }
        .task { await search.loadPopular("") }
    }

    @ViewBuilder private var mine: some View {
        let list = library
        ForEach(list) { PickRow(track: $0, playlist: playlist) }
        if list.isEmpty {
            Text(query.isEmpty ? "В медиатеке пока нет песен. Найдите их во вкладке «Интернет»." : "Ничего не найдено.")
                .foregroundStyle(.secondary).listRowSeparator(.hidden)
        }
    }

    @ViewBuilder private var web: some View {
        if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            Text("Популярное за месяц").font(.headline).listRowSeparator(.hidden)
            ForEach(search.popular[""] ?? []) { PickRow(track: $0, playlist: playlist) }
            if search.popularError { Text("Список не загрузился. Проверьте интернет.").foregroundStyle(.secondary) }
        } else {
            ForEach(search.songs) { PickRow(track: $0, playlist: playlist) }
            ForEach(search.albums) { a in
                NavigationLink { PickAlbum(album: a, playlist: playlist) } label: {
                    HStack(spacing: 12) {
                        WebArt(link: a.cover, size: 46, icon: "square.stack")
                        VStack(alignment: .leading, spacing: 2) {
                            Text(a.title).lineLimit(1)
                            Text(a.artist.isEmpty ? "Альбом" : "Альбом, " + a.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                }
            }
            if search.loading { ProgressView().frame(maxWidth: .infinity).listRowSeparator(.hidden) }
            else if let error = search.error {
                Text(error).foregroundStyle(.secondary).listRowSeparator(.hidden)
                Button("Повторить") { attempt += 1 }
            } else if search.songs.isEmpty && search.albums.isEmpty {
                Text("Ничего не найдено. Попробуйте написать латиницей.").foregroundStyle(.secondary).listRowSeparator(.hidden)
            } else if search.canLoadMore { Button("Показать ещё") { Task { await search.more() } }.frame(maxWidth: .infinity) }
        }
    }
}

struct PickAlbum: View {
    let album: WebAlbum
    let playlist: UUID
    @EnvironmentObject private var music: MusicLibrary
    @State private var songs: [Track] = []
    @State private var loading = true

    var body: some View {
        List {
            if !songs.isEmpty {
                Button { for t in songs { music.put(t, in: playlist) } } label: { Label("Добавить весь альбом", systemImage: "plus.circle.fill") }
            }
            ForEach(songs) { PickRow(track: $0, playlist: playlist) }
            if loading { ProgressView().frame(maxWidth: .infinity).listRowSeparator(.hidden) }
            else if songs.isEmpty { Text("Альбом не загрузился. Вернитесь назад и откройте его снова.").foregroundStyle(.secondary) }
        }
        .listStyle(.plain)
        .navigationTitle(album.title).navigationBarTitleDisplayMode(.inline)
        .task {
            guard songs.isEmpty else { return }
            loading = true
            songs = (try? await WebMusic.album(album.id).songs) ?? []
            loading = false
        }
    }
}

struct PickRow: View {
    let track: Track
    let playlist: UUID
    @EnvironmentObject private var music: MusicLibrary
    @EnvironmentObject private var deck: Deck

    private var chosen: Bool { music.playlists.first { $0.id == playlist }?.tracks.contains(track.id) ?? false }
    private var playing: Bool { deck.track?.id == track.id && deck.isActive }

    var body: some View {
        HStack(spacing: 12) {
            Button { if deck.track?.id == track.id { deck.toggle() } else { deck.play(track, in: [track]) } } label: {
                TrackArt(track: track, size: 46)
                    .overlay {
                        Image(systemName: playing ? "pause.circle.fill" : "play.circle.fill")
                            .font(.title2).symbolRenderingMode(.palette).foregroundStyle(Color.white, Color.black.opacity(0.45))
                    }
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(playing ? "Пауза" : "Послушать")
            Button(action: toggle) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(track.title).lineLimit(1)
                        Text("\(track.artistName), \(track.isOnline ? track.web?.source ?? "" : track.format)").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    Image(systemName: chosen ? "checkmark.circle.fill" : "plus.circle").font(.title2).foregroundStyle(.tint)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(chosen ? "Убрать из плейлиста" : "Добавить в плейлист")
        }
    }

    private func toggle() {
        if chosen { music.editPlaylist(playlist) { $0.removeAll { $0 == track.id } } } else { music.put(track, in: playlist) }
    }
}
