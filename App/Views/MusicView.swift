import SwiftUI

struct TrackRow: View {
    let track: Track
    let list: [Track]
    var playlist: UUID?
    @EnvironmentObject private var deck: Deck
    @EnvironmentObject private var music: MusicLibrary
    @EnvironmentObject private var downloads: Downloads
    @State private var editing = false
    @State private var naming = false
    @State private var name = ""

    /// Песня из интернета после скачивания та же самая, поэтому смотрим её состояние в медиатеке.
    private var saved: Track? { music.track(track.id) }
    private var isFavorite: Bool { saved?.favorite ?? track.favorite }

    var body: some View {
        HStack(spacing: 8) {
            Button { deck.play(track, in: list) } label: {
                HStack(spacing: 12) {
                    TrackArt(track: track, size: 46)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(track.title).lineLimit(1).foregroundStyle(deck.track?.id == track.id ? Color.accentColor : .primary)
                        Text("\(track.artistName), \(track.isOnline ? track.web?.source ?? "" : track.format)").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    if isFavorite { Image(systemName: "heart.fill").font(.caption).foregroundStyle(.tint) }
                    if track.duration > 0 { Text(clock(track.duration)).font(.caption.monospacedDigit()).foregroundStyle(.secondary) }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if track.web != nil, track.isOnline || downloads.item(track.id) != nil { DownloadButton(track: track) }
            Menu { actions } label: { Image(systemName: "ellipsis").frame(width: 32, height: 44) }.accessibilityLabel("Действия с песней")
        }
        .sheet(isPresented: $editing) { TrackEditor(track: track) }
        .alert("Новый плейлист", isPresented: $naming) {
            TextField("Название", text: $name)
            Button("Отмена", role: .cancel) {}
            Button("Создать") { music.addOnline(track); music.createPlaylist(name.isEmpty ? "Плейлист" : name, with: track.id); name = "" }
        }
    }

    @ViewBuilder private var actions: some View {
        Button { deck.playNext(track) } label: { Label("Играть следующей", systemImage: "text.line.first.and.arrowtriangle.forward") }
        Button { music.addOnline(track); music.toggleFavorite(track.id) } label: {
            Label(isFavorite ? "Убрать из избранного" : "В избранное", systemImage: isFavorite ? "heart.slash" : "heart")
        }
        Menu {
            ForEach(music.playlists) { p in Button(p.name) { music.addOnline(track); music.add(track.id, to: p.id) } }
            Button { naming = true } label: { Label("Новый плейлист", systemImage: "plus") }
        } label: { Label("Добавить в плейлист", systemImage: "text.badge.plus") }
        if let page = URL(string: track.web?.page ?? "") {
            Link(destination: page) { Label("Страница песни", systemImage: "safari") }
            ShareLink(item: page) { Label("Поделиться", systemImage: "square.and.arrow.up") }
        }
        if saved != nil { Button { editing = true } label: { Label("Изменить данные", systemImage: "pencil") } }
        if let playlist {
            Button { music.editPlaylist(playlist) { $0.removeAll { $0 == track.id } } } label: { Label("Убрать из плейлиста", systemImage: "minus.circle") }
        }
        if let saved {
            Button(role: .destructive) { deck.stopIfPlaying(track.id); music.delete(track.id) } label: {
                Label(saved.isOnline ? "Удалить из медиатеки" : "Удалить файл", systemImage: "trash")
            }
        }
    }
}

struct TrackEditor: View {
    let track: Track
    @EnvironmentObject private var music: MusicLibrary
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var artist = ""
    @State private var album = ""

    var body: some View {
        NavigationStack {
            Form {
                TextField("Название", text: $title)
                TextField("Исполнитель", text: $artist)
                TextField("Альбом", text: $album)
                Text(track.qualityText).foregroundStyle(.secondary)
            }
            .navigationTitle("О песне").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Сохранить") { music.rename(track.id, title: title, artist: artist, album: album); dismiss() }.disabled(title.isEmpty)
                }
            }
        }
        .onAppear { title = track.title; artist = track.artist; album = track.album }
    }
}

/// Список песен с кнопками «Слушать» и «Перемешать».
struct TrackList: View {
    let tracks: [Track]
    var playlist: UUID?
    @State private var modes = false
    @EnvironmentObject private var deck: Deck
    @EnvironmentObject private var music: MusicLibrary

    var body: some View {
        List {
            if !tracks.isEmpty {
                HStack(spacing: 12) {
                    Button { deck.playAll(tracks) } label: { Label("Слушать", systemImage: "play.fill").frame(maxWidth: .infinity) }
                    Button { deck.shufflePlay(tracks) } label: { Label("Перемешать", systemImage: "shuffle").lineLimit(1).minimumScaleFactor(0.8).frame(maxWidth: .infinity) }
                    Button { modes = true } label: { Image(systemName: "slider.horizontal.3") }.accessibilityLabel("Порядок и повтор")
                }
                .buttonStyle(.bordered).controlSize(.large).listRowSeparator(.hidden)
            }
            if let playlist {
                ForEach(tracks) { TrackRow(track: $0, list: tracks, playlist: playlist) }
                    .onMove { a, b in music.editPlaylist(playlist) { $0.move(fromOffsets: a, toOffset: b) } }
                    .onDelete { set in
                        let gone = Set(set.map { tracks[$0].id })
                        music.editPlaylist(playlist) { $0.removeAll { gone.contains($0) } }
                    }
            } else { ForEach(tracks) { TrackRow(track: $0, list: tracks) } }
            if tracks.isEmpty, playlist == nil { Text("Здесь пока нет песен.").foregroundStyle(.secondary).listRowSeparator(.hidden) }
        }
        .listStyle(.plain)
        .sheet(isPresented: $modes) { NavigationStack { PlayModes().sheetTitle("Режим") }.presentationDetents([.medium, .large]) }
    }
}

struct MusicView: View {
    @EnvironmentObject private var music: MusicLibrary
    @EnvironmentObject private var deck: Deck
    @State private var section = 0
    @State private var query = ""
    @State private var picking = false
    @State private var pickFolder = false
    @StateObject private var web = WebSearch()
    @State private var opened: UUID?
    @State private var settings = false
    @State private var naming = false
    @State private var name = ""

    private var hint: String { section == 4 ? "Песня, автор, жанр или ссылка" : "Песня, исполнитель, альбом" }

    private var sorted: [Track] {
        let q = query
        let list = q.isEmpty ? music.tracks : music.tracks.filter {
            $0.title.localizedCaseInsensitiveContains(q) || $0.artist.localizedCaseInsensitiveContains(q) || $0.album.localizedCaseInsensitiveContains(q)
        }
        switch deck.prefs.trackSort {
        case "added": return list.sorted { $0.added > $1.added }
        case "plays": return list.sorted { $0.plays > $1.plays }
        case "artist": return list.sorted { ($0.artistName, $0.album, $0.number) < ($1.artistName, $1.album, $1.number) }
        default: return list.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("Раздел", selection: $section) {
                    Text("Песни").tag(0); Text("Альбомы").tag(1); Text("Авторы").tag(2); Text("Списки").tag(3); Text("Онлайн").tag(4)
                }
                .pickerStyle(.segmented).padding(.horizontal).padding(.vertical, 8)
                if let s = music.importing {
                    HStack {
                        ProgressView()
                        Text("Добавляю \(s.done) из \(s.total): \(s.name)").font(.caption).lineLimit(1)
                        Spacer()
                        Button("Отменить") { music.cancelImport() }.font(.caption)
                    }
                    .padding(.horizontal).padding(.bottom, 8)
                }
                if section < 3, !query.isEmpty {
                    Button { section = 4 } label: { Label("Искать «\(query)» в интернете", systemImage: "globe").lineLimit(1).frame(maxWidth: .infinity) }
                        .buttonStyle(.bordered).padding(.horizontal).padding(.bottom, 8)
                }
                if music.tracks.isEmpty && section < 3 { empty } else { content }
            }
            .navigationTitle("Музыка")
            .navigationDestination(isPresented: Binding(get: { opened != nil }, set: { if !$0 { opened = nil } })) {
                if let opened { PlaylistPage(id: opened) }
            }
            .searchable(text: $query, prompt: hint)
            .autocorrectionDisabled()
            .onAppear {
                let args = ProcessInfo.processInfo.arguments
                if args.contains("-web") { section = 4 }
                if args.contains("-playlist"), opened == nil { section = 3; opened = music.playlists.first?.id ?? music.createPlaylist("Мой плейлист") }
                if args.contains("-webSearch") { section = 4; query = "piano" }
            }
            .toolbar { toolbar }
            .safeAreaInset(edge: .bottom) { NowBar() }
        }
        .fileImporter(isPresented: $picking, allowedContentTypes: pickFolder ? [.folder] : [.item], allowsMultipleSelection: !pickFolder) { r in
            switch r {
            case .success(let urls): music.importFiles(urls)
            case .failure(let e): music.message = e.localizedDescription
            }
        }
        .sheet(isPresented: $settings) { NavigationStack { MediaSettings(isRadio: false).sheetTitle("Настройки музыки") } }
        .alert("Музыка", isPresented: Binding(get: { music.message != nil }, set: { if !$0 { music.message = nil } })) {
            Button("Понятно", role: .cancel) {}
        } message: { Text(music.message ?? "") }
        .alert("Новый плейлист", isPresented: $naming) {
            TextField("Название", text: $name)
            Button("Отмена", role: .cancel) {}
            Button("Создать") { opened = music.createPlaylist(name.isEmpty ? "Плейлист" : name); name = "" }
        }
    }

    @ViewBuilder private var content: some View {
        switch section {
        case 1: groups(Dictionary(grouping: sorted, by: \.albumName), subtitle: { $0.first?.artistName ?? "" })
        case 2: groups(Dictionary(grouping: sorted, by: \.artistName), subtitle: { "Песен: \($0.count)" })
        case 3: playlists
        case 4: WebMusicView(query: $query, search: web)
        default: TrackList(tracks: sorted)
        }
    }

    private func groups(_ map: [String: [Track]], subtitle: @escaping ([Track]) -> String) -> some View {
        List(map.keys.sorted { $0.localizedStandardCompare($1) == .orderedAscending }, id: \.self) { key in
            let list = (map[key] ?? []).sorted { ($0.album, $0.number, $0.title) < ($1.album, $1.number, $1.title) }
            NavigationLink { TrackList(tracks: list).navigationTitle(key).navigationBarTitleDisplayMode(.inline).safeAreaInset(edge: .bottom) { NowBar() } } label: {
                HStack(spacing: 12) {
                    if let t = list.first(where: { music.cover($0) != nil }) ?? list.first { TrackArt(track: t, size: 54) }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(key).lineLimit(1)
                        Text(subtitle(list)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
            }
        }
        .listStyle(.plain)
    }

    private var playlists: some View {
        List {
            NavigationLink { TrackList(tracks: sorted.filter(\.favorite)).navigationTitle("Избранное").safeAreaInset(edge: .bottom) { NowBar() } } label: {
                Label("Избранное", systemImage: "heart.fill")
            }
            NavigationLink { TrackList(tracks: Array(music.tracks.sorted { $0.plays > $1.plays }.filter { $0.plays > 0 }.prefix(50))).navigationTitle("Часто слушаю").safeAreaInset(edge: .bottom) { NowBar() } } label: {
                Label("Часто слушаю", systemImage: "flame.fill")
            }
            ForEach(music.playlists) { p in
                NavigationLink { PlaylistPage(id: p.id) } label: {
                    HStack { Label(p.name, systemImage: "music.note.list"); Spacer(); Text("\(p.tracks.count)").foregroundStyle(.secondary) }
                }
            }
            .onDelete { set in for id in set.map({ music.playlists[$0].id }) { music.deletePlaylist(id) } }
            Button { naming = true } label: { Label("Новый плейлист", systemImage: "plus") }
        }
        .listStyle(.plain)
    }

    private var empty: some View {
        VStack(spacing: 14) {
            Image(systemName: "music.note.house").font(.system(size: 46)).foregroundStyle(.tint)
            Text("Добавьте свою музыку").font(.title3.weight(.semibold))
            Text("MP3, FLAC, ALAC, WAV, AAC, OGG, Opus, APE, WMA, DSD и другие форматы").font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
            Button("Выбрать файлы") { pickFolder = false; picking = true }.buttonStyle(.borderedProminent).controlSize(.large)
            Button("Найти в интернете") { section = 4 }.buttonStyle(.bordered).controlSize(.large)
        }
        .padding(30)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Button { settings = true } label: { Image(systemName: "gearshape") }.accessibilityLabel("Настройки музыки")
        }
        ToolbarItemGroup(placement: .topBarTrailing) {
            Menu {
                Picker("Сортировка", selection: $deck.prefs.trackSort) {
                    Text("По названию").tag("title"); Text("По исполнителю").tag("artist")
                    Text("Сначала новые").tag("added"); Text("Часто слушаю").tag("plays")
                }
            } label: { Image(systemName: "arrow.up.arrow.down") }.accessibilityLabel("Сортировка")
            Menu {
                Button { pickFolder = false; picking = true } label: { Label("Выбрать файлы", systemImage: "doc") }
                Button { pickFolder = true; picking = true } label: { Label("Добавить папку", systemImage: "folder") }
                Button { section = 4 } label: { Label("Найти в интернете", systemImage: "globe") }
                Button { naming = true } label: { Label("Новый плейлист", systemImage: "text.badge.plus") }
            } label: { Image(systemName: "plus") }.accessibilityLabel("Добавить музыку")
        }
    }
}
