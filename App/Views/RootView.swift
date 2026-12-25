import SwiftUI

@MainActor
final class Router: ObservableObject {
    @Published var tab = 0
    @Published var reader = false
    @Published var deck = false
    @Published var cinema = false
    /// Полоски, которые убрали крестиком: номер вкладки, откуда звук.
    @Published var hiddenBars: Set<Int> = []
}

struct RootView: View {
    @EnvironmentObject private var router: Router
    @EnvironmentObject private var deck: Deck
    @EnvironmentObject private var player: Player
    @EnvironmentObject private var music: MusicLibrary

    var body: some View {
        TabView(selection: $router.tab) {
            RadioView().tabItem { Label("Радио", systemImage: "antenna.radiowaves.left.and.right") }.tag(2)
            LibraryView().tabItem { Label("Книги", systemImage: "books.vertical") }.tag(0)
            MusicView().tabItem { Label("Музыка", systemImage: "music.note") }.tag(1)
            VideoView().tabItem { Label("Видео", systemImage: "play.rectangle") }.tag(3)
        }
        // Новая станция или новое включение возвращает полоску.
        .onChange(of: deck.station?.id) { _ in router.hiddenBars.remove(2) }
        .onChange(of: deck.isActive) { if $0 { router.hiddenBars.subtract([1, 2]) } }
        .onChange(of: player.isPlaying) { if $0 { router.hiddenBars.remove(0) } }
        .fullScreenCover(isPresented: $router.reader) { ReaderView() }
        .sheet(isPresented: $router.deck) { DeckView() }
        .fullScreenCover(isPresented: $router.cinema) { CinemaView() }
        .alert("Воспроизведение", isPresented: Binding(get: { deck.errorText != nil && !router.deck }, set: { if !$0 { deck.errorText = nil } })) {
            Button("Понятно", role: .cancel) {}
        } message: { Text(deck.errorText ?? "") }
        .onAppear {
            // Аргументы нужны для снимков экрана при автоматической сборке.
            let args = ProcessInfo.processInfo.arguments
            if args.contains("-music") || args.contains("-web") || args.contains("-webSearch") || args.contains("-playlist") { router.tab = 1 }
            if args.contains("-radio") { router.tab = 2 }
            if args.contains(where: { $0.hasPrefix("-visual") }) {
                router.tab = 1
                deck.play()
                router.deck = true
            }
            if args.contains(where: { $0.hasPrefix("-video") }) { router.tab = 3 }
            if let i = args.firstIndex(of: "-playSong"), args.indices.contains(i + 1) {
                router.tab = 1
                Task {
                    guard let t = try? await music.importOne(URL(fileURLWithPath: args[i + 1])) else { return }
                    deck.play(t, in: music.tracks)
                    router.deck = true
                }
            }
        }
    }
}

/// Полоска внизу: показывает то, что звучало последним, книгу или музыку с радио.
struct NowBar: View {
    @EnvironmentObject private var router: Router
    @EnvironmentObject private var player: Player
    @EnvironmentObject private var deck: Deck
    @ObservedObject private var hub = AudioHub.shared

    var body: some View {
        if Self.visible(home: home, tab: router.tab, mode: deck.prefs.miniBar, hidden: router.hiddenBars) {
            Group {
                if home == 0 { MiniPlayer(open: { router.reader = true }, close: close) } else { DeckBar(open: { router.deck = true }, close: close) }
            }
            .gesture(DragGesture(minimumDistance: 20).onEnded { if $0.translation.height > 24 { close() } })
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }

    /// Вкладка, с которой идёт звук: 0 книги, 1 музыка, 2 радио.
    private var home: Int { deck.item != nil && (hub.kind == .deck || player.book == nil) ? (deck.station != nil ? 2 : 1) : 0 }

    static func visible(home: Int, tab: Int, mode: String, hidden: Set<Int>) -> Bool {
        if hidden.contains(home) { return false }
        return mode == "always" || mode == "own" && home == tab
    }

    /// На своей вкладке крестик всегда останавливает звук: иначе управлять им было бы неоткуда.
    private func close() {
        if deck.prefs.miniClose == "stop" || router.tab == home { if home == 0 { player.pause() } else { deck.pause() } }
        withAnimation(.easeOut(duration: 0.2)) { _ = router.hiddenBars.insert(home) }
    }
}

/// Настройка полоски с тем, что играет.
struct MiniBarSection: View {
    @EnvironmentObject private var deck: Deck
    @EnvironmentObject private var router: Router
    var body: some View {
        Section {
            Picker("Показывать", selection: Binding(get: { deck.prefs.miniBar }, set: { deck.prefs.miniBar = $0; router.hiddenBars = [] })) {
                Text("На всех вкладках").tag("always"); Text("Только на своей").tag("own"); Text("Не показывать").tag("never")
            }
            Picker("Крестик", selection: $deck.prefs.miniClose) { Text("Убирает полоску").tag("hide"); Text("Останавливает звук").tag("stop") }
        } header: { Text("Свёрнутый плеер") } footer: { Text("Это полоска внизу с радио, музыкой или книгой. Её можно убрать крестиком или движением вниз, она вернётся при новом включении. «Только на своей»: радио видно на вкладке «Радио», а на видео не мешает.") }
    }
}

struct DeckBar: View {
    @EnvironmentObject private var deck: Deck
    let open: () -> Void
    var close: () -> Void = {}

    var body: some View {
        HStack(spacing: 12) {
            Button(action: open) {
                HStack(spacing: 12) {
                    DeckArt(size: 42)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(deck.track?.title ?? deck.station?.name ?? "").font(.subheadline.weight(.semibold)).lineLimit(1)
                        Text(deck.track?.artistName ?? (deck.onAir.isEmpty ? "Радио" : deck.onAir)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Button { deck.toggle() } label: {
                Group {
                    if deck.isActive && deck.isBuffering { ProgressView() }
                    else { Image(systemName: deck.isActive ? (deck.canSeek ? "pause.fill" : "stop.fill") : "play.fill").font(.title2) }
                }
                .frame(width: 44, height: 44)
            }
            .accessibilityLabel(deck.isActive ? "Пауза" : "Слушать")
            Button { deck.next() } label: { Image(systemName: "forward.fill").font(.title3).frame(width: 40, height: 44) }
                .accessibilityLabel("Дальше")
            Button(action: close) { Image(systemName: "xmark").font(.footnote.weight(.semibold)).foregroundStyle(.secondary).frame(width: 30, height: 44) }
                .accessibilityLabel("Убрать полоску")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .padding(.horizontal, 12)
        .padding(.bottom, 4)
    }
}

struct TrackArt: View {
    let track: Track
    let size: CGFloat
    @EnvironmentObject private var music: MusicLibrary

    var body: some View {
        Group {
            if let i = music.cover(track) { Image(uiImage: i).resizable().scaledToFill() }
            else if let link = track.web?.cover, !link.isEmpty { WebArt(link: link, size: size) }
            else {
                ZStack {
                    Color(.tertiarySystemFill)
                    Image(systemName: "music.note").font(.system(size: size * 0.36)).foregroundStyle(.secondary)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.14, style: .continuous))
        .accessibilityHidden(true)
    }
}

struct StationArt: View {
    let station: Station
    let size: CGFloat

    var body: some View {
        AsyncImage(url: URL(string: station.icon)) { image in
            image.resizable().scaledToFit().background(.white)
        } placeholder: {
            ZStack {
                Color(.tertiarySystemFill)
                Image(systemName: "radio").font(.system(size: size * 0.36)).foregroundStyle(.secondary)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.14, style: .continuous))
        .accessibilityHidden(true)
    }
}

struct DeckArt: View {
    let size: CGFloat
    @EnvironmentObject private var deck: Deck
    var body: some View {
        if let t = deck.track { TrackArt(track: t, size: size) }
        else if let s = deck.station { StationArt(station: s, size: size) }
    }
}
