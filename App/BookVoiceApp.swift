import SwiftUI

@main
struct BookVoiceApp: App {
    @StateObject private var library: Library
    @StateObject private var settings: AppSettings
    @StateObject private var player: Player
    @Environment(\.scenePhase) private var phase

    init() {
        let l = Library(), s = AppSettings()
        _library = StateObject(wrappedValue: l)
        _settings = StateObject(wrappedValue: s)
        _player = StateObject(wrappedValue: Player(library: l, settings: s))
        if !UserDefaults.standard.bool(forKey: "sampleAdded") {
            UserDefaults.standard.set(true, forKey: "sampleAdded")
            l.addText(title: "Быстрый старт", text: Library.sample)
        }
    }

    var body: some Scene {
        WindowGroup {
            LibraryView()
                .environmentObject(library)
                .environmentObject(settings)
                .environmentObject(player)
                .tint(.indigo)
                .onOpenURL { library.importFiles([$0]) }
        }
        .onChange(of: phase) { p in if p != .active { library.saveNow() } }
    }
}
