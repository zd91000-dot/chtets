import SwiftUI

@MainActor
final class Router: ObservableObject {
    @Published var tab = 0
    @Published var reader = false
    @Published var deck = false
    @Published var cinema = false
}

struct RootView: View {
    @EnvironmentObject private var router: Router
    @EnvironmentObject private var deck: Deck

    var body: some View {
        TabView(selection: $router.tab) {
            RadioView().tabItem { Label("Радио", systemImage: "antenna.radiowaves.left.and.right") }.tag(2)
            LibraryView().tabItem { Label("Книги", systemImage: "books.vertical") }.tag(0)
            MusicView().tabItem { Label("Музыка", systemImage: "music.note") }.tag(1)
            VideoView().tabItem { Label("Видео", systemImage: "play.rectangle") }.tag(3)
        }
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
        if deck.item != nil, hub.kind == .deck || player.book == nil { DeckBar { router.deck = true } }
        else { MiniPlayer { router.reader = true } }
    }
}

struct DeckBar: View {
    @EnvironmentObject private var deck: Deck
    let open: () -> Void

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
