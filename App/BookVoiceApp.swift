import SwiftUI

@main
struct BookVoiceApp: App {
    @StateObject private var library: Library
    @StateObject private var settings: AppSettings
    @StateObject private var player: Player
    @StateObject private var deck: Deck
    @StateObject private var music: MusicLibrary
    @StateObject private var radio: RadioStore
    @StateObject private var downloads: Downloads
    @StateObject private var videos: VideoLibrary
    @StateObject private var cinema: Cinema
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var router = Router()
    @Environment(\.scenePhase) private var phase

    init() {
        let l = Library(), s = AppSettings()
        _library = StateObject(wrappedValue: l)
        _settings = StateObject(wrappedValue: s)
        _player = StateObject(wrappedValue: Player(library: l, settings: s))
        let m = MusicLibrary(), r = RadioStore()
        _music = StateObject(wrappedValue: m)
        _downloads = StateObject(wrappedValue: Downloads(music: m))
        let v = VideoLibrary()
        _videos = StateObject(wrappedValue: v)
        _cinema = StateObject(wrappedValue: Cinema(library: v))
        _radio = StateObject(wrappedValue: r)
        _deck = StateObject(wrappedValue: Deck(music: m, radio: r))
        if !UserDefaults.standard.bool(forKey: "sampleAdded") {
            UserDefaults.standard.set(true, forKey: "sampleAdded")
            l.addText(title: "Быстрый старт", text: Library.sample)
        }
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(library)
                .environmentObject(settings)
                .environmentObject(player)
                .environmentObject(deck)
                .environmentObject(music)
                .environmentObject(radio)
                .environmentObject(downloads)
                .environmentObject(videos)
                .environmentObject(cinema)
                .environmentObject(router)
                .tint(.indigo)
                .onOpenURL { url in
                    if VideoLibrary.isVideo(url) { router.tab = 3; videos.importFiles([url]) }
                    else if MusicLibrary.isAudio(url) { router.tab = 1; music.importFiles([url]) } else { router.tab = 0; library.importFiles([url]) }
                }
        }
        .onChange(of: phase) { p in if p != .active { library.saveNow(); deck.remember(); cinema.saveNow() } }
    }
}
