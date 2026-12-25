import SwiftUI

struct ReaderView: View {
    @EnvironmentObject private var player: Player
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var library: Library
    @Environment(\.dismiss) private var dismiss

    private enum Sheet: String, Identifiable { case contents, voice, speed, look, search, export, backdrop
        var id: String { rawValue }
    }
    @State private var sheet: Sheet?
    @State private var bookmarked = false

    private var theme: ReaderTheme { settings.prefs.theme }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            text
            PlayerPanel(showVoice: { sheet = .voice }, showSpeed: { sheet = .speed },
                        showBackdrop: { sheet = .backdrop })
        }
        .background(theme.background.ignoresSafeArea())
        .foregroundStyle(theme.text)
        .preferredColorScheme(theme.scheme)
        .sheet(item: $sheet) { s in
            switch s {
            case .contents: ContentsView()
            case .voice: VoicePicker(language: player.language)
            case .speed: SpeedView().presentationDetents([.medium])
            case .look: LookView().presentationDetents([.medium, .large])
            case .search: SearchView()
            case .backdrop: NavigationStack { BackdropFields().sheetTitle("Фон при чтении") }.presentationDetents([.medium, .large])
            case .export: ExportView().presentationDetents([.medium])
            }
        }
        .alert("Озвучка", isPresented: Binding(get: { player.errorText != nil }, set: { if !$0 { player.errorText = nil } })) {
            Button("Понятно", role: .cancel) {}
        } message: { Text(player.errorText ?? "") }
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = settings.prefs.keepAwake
            if ProcessInfo.processInfo.arguments.contains("-backdrop") { settings.prefs.backdropOn = true; sheet = .backdrop }
        }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
    }

    private var topBar: some View {
        HStack(spacing: 4) {
            icon("chevron.down", "Закрыть") { dismiss() }
            VStack(spacing: 1) {
                Text(player.book?.title ?? "").font(.subheadline.weight(.semibold)).lineLimit(1)
                Text("Осталось \(timeText(player.bookRemaining))").font(.caption).opacity(0.6)
            }
            .frame(maxWidth: .infinity)
            icon("list.bullet", "Содержание") { sheet = .contents }
            Menu {
                if let b = player.book.flatMap({ library.book($0.id) }) {
                    let done = b.shelf == .done
                    Button { library.mark([b.id], done ? .reading : .done) } label: {
                        Label(done ? "Снять отметку «Прослушана»" : BookShelf.done.action, systemImage: done ? "arrow.uturn.backward" : "checkmark.circle")
                    }
                    Button { library.setFavorite([b.id], !b.isFavorite) } label: {
                        Label(b.isFavorite ? "Убрать из избранного" : "В избранное", systemImage: b.isFavorite ? "heart.slash" : "heart")
                    }
                }
                Button { player.addBookmark(); bookmarked.toggle() } label: { Label("Добавить закладку", systemImage: "bookmark") }
                Button { sheet = .search } label: { Label("Поиск по книге", systemImage: "magnifyingglass") }
                Button { sheet = .look } label: { Label("Вид текста", systemImage: "textformat.size") }
                Button { sheet = .export } label: { Label("Сохранить главу в аудио", systemImage: "square.and.arrow.down") }
            } label: { Image(systemName: "ellipsis.circle").font(.title3).frame(width: 44, height: 44) }
                .accessibilityLabel("Ещё")
        }
        .padding(.horizontal, 6)
    }

    private func icon(_ name: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: name).font(.title3).frame(width: 44, height: 44) }.accessibilityLabel(label)
    }

    private var text: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: settings.prefs.fontSize * 0.75) {
                    let current = player.currentSentence
                    ForEach(Array((player.chapter?.paragraphs ?? []).enumerated()), id: \.offset) { i, p in
                        let active = current?.paragraph == i
                        ParagraphView(text: p, isTitle: i == 0 && player.chapter?.title.hasPrefix(p) == true,
                                      sentence: active && settings.prefs.highlight ? current?.range : nil,
                                      word: active && settings.prefs.highlight ? player.wordRange : nil,
                                      size: settings.prefs.fontSize, spacing: settings.prefs.lineSpacing,
                                      font: settings.prefs.font)
                            .equatable()
                            .contentShape(Rectangle())
                            .onTapGesture { player.go(paragraph: i); if !player.isPlaying { player.play() } }
                            .accessibilityAddTraits(.isButton)
                            .id(i)
                    }
                }
                .padding(.horizontal, 22)
                .padding(.vertical, 18)
            }
            .id(player.chapterIndex)
            .onAppear { jump(proxy, animated: false) }
            .onChange(of: player.chapterIndex) { _ in DispatchQueue.main.async { jump(proxy, animated: false) } }
            .onChange(of: player.currentSentence?.paragraph) { _ in if settings.prefs.autoScroll { jump(proxy, animated: true) } }
        }
    }

    private func jump(_ proxy: ScrollViewProxy, animated: Bool) {
        guard let p = player.currentSentence?.paragraph else { return }
        let anchor = UnitPoint(x: 0.5, y: p == 0 ? 0 : 0.25)
        if animated { withAnimation(.easeInOut(duration: 0.4)) { proxy.scrollTo(p, anchor: anchor) } }
        else { proxy.scrollTo(p, anchor: anchor) }
    }
}

struct ParagraphView: View, Equatable {
    let text: String
    let isTitle: Bool
    let sentence: NSRange?
    let word: NSRange?
    let size: Double
    let spacing: Double
    let font: ReaderFont

    var body: some View {
        Text(styled)
            .font(.system(size: isTitle ? size * 1.35 : size, weight: isTitle ? .bold : .regular, design: font.design))
            .lineSpacing(spacing)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var styled: AttributedString {
        var a = AttributedString(text)
        if let sentence, let r = Range(sentence, in: a) { a[r].backgroundColor = Color.indigo.opacity(0.2) }
        if let word, let r = Range(word, in: a) { a[r].backgroundColor = Color.indigo.opacity(0.5) }
        return a
    }
}

struct PlayerPanel: View {
    @EnvironmentObject private var player: Player
    @EnvironmentObject private var settings: AppSettings
    let showVoice: () -> Void
    let showSpeed: () -> Void
    let showBackdrop: () -> Void
    @State private var dragging: Double?

    var body: some View {
        VStack(spacing: 10) {
            VStack(spacing: 2) {
                Slider(value: Binding(get: { dragging ?? player.chapterFraction }, set: { dragging = $0 }), in: 0...1) { editing in
                    if !editing, let d = dragging { player.seek(fraction: d); dragging = nil }
                }
                .accessibilityLabel("Место в главе")
                HStack {
                    Text(clock(player.chapterDuration * (dragging ?? player.chapterFraction)))
                    Spacer()
                    Text("Глава \(player.chapterIndex + 1) из \(max(1, player.chapters.count))")
                    Spacer()
                    Text("−" + clock(player.chapterDuration * (1 - (dragging ?? player.chapterFraction))))
                }
                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
            HStack {
                control("backward.end.fill", "Предыдущая глава", .title3) { player.previousChapter() }
                Spacer()
                control("gobackward.15", "Назад", .title) { player.skip(seconds: -15) }
                Spacer()
                Button { player.toggle() } label: {
                    ZStack {
                        Circle().fill(.tint).frame(width: 68, height: 68)
                        if player.isPlaying && player.isPreparing { ProgressView().tint(.white) }
                        else { Image(systemName: player.isPlaying ? "pause.fill" : "play.fill").font(.title).foregroundStyle(.white) }
                    }
                }
                .accessibilityLabel(player.isPlaying ? "Пауза" : "Слушать")
                Spacer()
                control("goforward.15", "Вперёд", .title) { player.skip(seconds: 15) }
                Spacer()
                control("forward.end.fill", "Следующая глава", .title3) { player.nextChapter() }
            }
            HStack(spacing: 8) {
                chip(speedText(settings.prefs.speed), "speedometer", action: showSpeed)
                chip(VoiceCatalog.name(player.voiceID), "waveform", action: showVoice)
                Menu {
                    Button("Выключить") { player.setSleep(.off) }
                    Button("До конца главы") { player.setSleep(.endOfChapter) }
                    ForEach([5, 10, 15, 30, 45, 60, 90], id: \.self) { m in Button("\(m) минут") { player.setSleep(.minutes(m)) } }
                } label: { chipLabel(sleepText, "moon.zzz") }
                    .accessibilityLabel("Таймер сна, \(sleepText)")
                Button(action: showBackdrop) {
                    Image(systemName: "music.note").font(.subheadline.weight(.medium)).frame(width: 44, height: 40)
                        .background(settings.prefs.backdropOn ? Color.accentColor.opacity(0.25) : Color.primary.opacity(0.07), in: Capsule())
                }
                .accessibilityLabel(settings.prefs.backdropOn ? "Фон при чтении включён" : "Фон при чтении выключен")
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 12)
        .padding(.bottom, 8)
        .background(.regularMaterial)
    }

    private var sleepText: String {
        switch player.sleep {
        case .off: return "Сон"
        case .endOfChapter: return "Глава"
        case .minutes: return clock(Double(player.sleepRemaining))
        }
    }

    private func control(_ image: String, _ label: String, _ font: Font, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: image).font(font).frame(width: 48, height: 48) }.accessibilityLabel(label)
    }
    private func chip(_ text: String, _ image: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { chipLabel(text, image) }
    }
    private func chipLabel(_ text: String, _ image: String) -> some View {
        Label(text, systemImage: image).font(.footnote.weight(.medium)).lineLimit(1).minimumScaleFactor(0.7).padding(.horizontal, 6)
            .frame(maxWidth: .infinity, minHeight: 40)
            .background(Color.primary.opacity(0.07), in: Capsule())
    }
}
