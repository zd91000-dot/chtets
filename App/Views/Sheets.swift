import SwiftUI
import UniformTypeIdentifiers
import AVFoundation

private struct Done: ViewModifier {
    let title: String
    @Environment(\.dismiss) private var dismiss
    func body(content: Content) -> some View {
        content.navigationTitle(title).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Готово") { dismiss() } } }
    }
}
extension View { func sheetTitle(_ t: String) -> some View { modifier(Done(title: t)) } }

struct ContentsView: View {
    @EnvironmentObject private var player: Player
    @EnvironmentObject private var library: Library
    @Environment(\.dismiss) private var dismiss
    @State private var tab = 0

    private var bookmarks: [Bookmark] { library.books.first { $0.id == player.book?.id }?.bookmarks ?? [] }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("", selection: $tab) { Text("Главы").tag(0); Text("Закладки").tag(1) }
                    .pickerStyle(.segmented).padding()
                if tab == 0 { chapters } else { marks }
            }
            .sheetTitle("Содержание")
        }
    }

    private var chapters: some View {
        ScrollViewReader { proxy in
            List(Array(player.chapters.enumerated()), id: \.offset) { i, c in
                Button { player.go(chapter: i); dismiss() } label: {
                    HStack {
                        Text(c.title).fontWeight(i == player.chapterIndex ? .semibold : .regular)
                        Spacer()
                        if i == player.chapterIndex { Image(systemName: "speaker.wave.2.fill").foregroundStyle(.tint) }
                    }
                }
                .foregroundStyle(.primary)
                .id(i)
            }
            .listStyle(.plain)
            .onAppear { proxy.scrollTo(player.chapterIndex, anchor: .center) }
        }
    }

    @ViewBuilder private var marks: some View {
        if bookmarks.isEmpty {
            Text("Закладок пока нет. Добавьте их через меню «…» во время чтения.")
                .foregroundStyle(.secondary).multilineTextAlignment(.center).padding(40).frame(maxHeight: .infinity, alignment: .top)
        } else {
            List {
                ForEach(bookmarks) { b in
                    Button { player.go(chapter: b.position.chapter, sentence: b.position.sentence); dismiss() } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(b.snippet).lineLimit(3)
                            Text(b.chapterTitle).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .foregroundStyle(.primary)
                }
                .onDelete { set in
                    guard let id = player.book?.id else { return }
                    for b in set.map({ bookmarks[$0].id }) { library.removeBookmark(b, from: id) }
                }
            }
            .listStyle(.plain)
        }
    }
}

struct SearchView: View {
    private struct Hit: Identifiable { let id: Int; let chapter: Int; let paragraph: Int; let title: String; let snippet: String }
    @EnvironmentObject private var player: Player
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var hits: [Hit] = []
    @State private var searched = false

    var body: some View {
        NavigationStack {
            List(hits) { h in
                Button {
                    player.go(chapter: h.chapter)
                    player.go(paragraph: h.paragraph)
                    dismiss()
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(h.snippet).lineLimit(3)
                        Text(h.title).font(.caption).foregroundStyle(.secondary)
                    }
                }
                .foregroundStyle(.primary)
            }
            .overlay { if searched && hits.isEmpty { Text("Ничего не найдено").foregroundStyle(.secondary) } }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Слово или фраза")
            .task(id: query) { await search() }
            .sheetTitle("Поиск")
        }
    }

    private func search() async {
        searched = false
        guard query.count > 1 else { hits = []; return }
        try? await Task.sleep(nanoseconds: 300_000_000)
        if Task.isCancelled { return }
        let q = query, chapters = player.chapters
        let found = await Task.detached { () -> [Hit] in
            var out: [Hit] = []
            for (c, ch) in chapters.enumerated() {
                for (p, text) in ch.paragraphs.enumerated() {
                    guard let r = text.range(of: q, options: [.caseInsensitive, .diacriticInsensitive]) else { continue }
                    let from = text.index(r.lowerBound, offsetBy: -40, limitedBy: text.startIndex) ?? text.startIndex
                    out.append(Hit(id: out.count, chapter: c, paragraph: p, title: ch.title,
                                   snippet: (from > text.startIndex ? "…" : "") + String(text[from...].prefix(160))))
                    if out.count >= 200 { return out }
                }
            }
            return out
        }.value
        if !Task.isCancelled { hits = found; searched = true }
    }
}

/// Короткое прослушивание голоса.
@MainActor
final class VoicePreview: ObservableObject {
    @Published private(set) var active: String?
    private let synth = AVSpeechSynthesizer()
    private var audio: AVAudioPlayer?
    private var task: Task<Void, Never>?

    func play(_ v: VoiceOption, prefs: Prefs) {
        stop()
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
        try? AVAudioSession.sharedInstance().setActive(true)
        let text = v.language == "ru" ? "Был поздний вечер 1812 года. Неужели вы всё-таки приехали? Какая радость! Проходите же скорее, на улице холодно…"
                                      : "Hello! This is how I will read your books."
        active = v.id
        task = Task {
            if v.kind == .system {
                let u = AVSpeechUtterance(string: text)
                u.voice = AVSpeechSynthesisVoice(identifier: v.id)
                u.rate = SpokenText.systemRate(prefs.speed)
                u.pitchMultiplier = Float(prefs.pitch)
                synth.speak(u)
                repeat { try? await Task.sleep(nanoseconds: 300_000_000) } while synth.isSpeaking && !Task.isCancelled
            } else if let b = await NeuralTTS.shared.synthesize(text, voice: String(v.id.dropFirst(7)), language: v.language, speed: prefs.speed, pause: 0.2,
                                                                stress: prefs.stress, style: prefs.style),
                      !Task.isCancelled {
                let url = FileManager.default.temporaryDirectory.appendingPathComponent("preview.caf")
                try? FileManager.default.removeItem(at: url)
                do {
                    try AVAudioFile(forWriting: url, settings: b.format.settings).write(from: b)
                    audio = try AVAudioPlayer(contentsOf: url)
                    audio?.play()
                    try? await Task.sleep(nanoseconds: UInt64((audio?.duration ?? 0) * 1_000_000_000))
                } catch {}
            }
            if !Task.isCancelled { active = nil }
        }
    }

    func stop() {
        task?.cancel()
        synth.stopSpeaking(at: .immediate)
        audio?.stop()
        active = nil
    }
}

struct VoicePicker: View {
    let language: String
    /// true, когда экран открыт переходом из настроек, а не отдельным окном.
    var embedded = false
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var player: Player
    @StateObject private var preview = VoicePreview()
    @State private var all: [VoiceOption] = []
    @State private var showOthers = false
    @State private var picking = false
    @State private var failure: String?

    private func reload() { all = VoiceCatalog.mine(for: language) + VoiceCatalog.neural(for: language) + VoiceCatalog.system() }

    var body: some View {
        Group {
            if embedded { list.navigationTitle("Голос").navigationBarTitleDisplayMode(.inline) }
            else { NavigationStack { list.sheetTitle("Голос") } }
        }
        .onAppear(perform: reload)
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            reload()
        }
        .onDisappear { preview.stop() }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.json, .data]) { result in
            do {
                let v = try MyVoices.add(result.get())
                reload()
                choose("neural:" + v.key)
            } catch { failure = error.localizedDescription }
        }
        .alert("Свой голос", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("Понятно", role: .cancel) {}
        } message: { Text(failure ?? "") }
    }

    private func choose(_ id: String) {
        preview.stop()
        settings.prefs.voices[language] = id
        player.reloadVoice()
    }

    /// Удаление голоса: чтение переходит на голос по умолчанию.
    private func remove(_ v: VoiceOption) {
        preview.stop()
        if let mine = MyVoices.voice(String(v.id.dropFirst(7))) { MyVoices.delete(mine) }
        reload()
        player.reloadVoice()
    }

    private var list: some View {
        let selected = settings.voice(for: language)
        return List {
                if language == "ru" {
                    Section { StressToggle() } footer: { Text("Помогает дикторам, живым и быстрым голосам. Голоса iPhone ставят ударения сами.") }
                }
                section("Свой голос", all.filter { $0.detail.hasPrefix("Свой") }, selected)
                section("Дикторы: лучшая русская речь, без интернета", all.filter { $0.detail.hasPrefix("Диктор") }, selected)
                if language == "ru" { ExpressionFields() }
                section("С выражением, работают без интернета", all.filter { $0.detail.hasPrefix("Выразительный") }, selected)
                section("Живые голоса, работают без интернета", all.filter { $0.detail.hasPrefix("Живой") }, selected)
                section("Быстрые голоса", all.filter { $0.detail.hasPrefix("Быстрый") }, selected)
                section("Голоса iPhone", all.filter { $0.kind == .system && $0.language == language }, selected)
                Section {
                    if VoiceCatalog.liveLanguages.contains(language) {
                        Button { picking = true } label: { Label("Добавить свой голос из файла", systemImage: "person.wave.2") }
                    }
                    NavigationLink("Как добавить ещё голоса") { VoiceHelp() }
                    Toggle("Показать другие языки", isOn: $showOthers)
                }
                if showOthers { section("Другие языки", all.filter { $0.language != language }, selected) }
            }
    }

    @ViewBuilder private func section(_ title: String, _ list: [VoiceOption], _ selected: String) -> some View {
        if !list.isEmpty {
            Section(title) {
                ForEach(list) { v in
                    HStack {
                        Button {
                            choose(v.id)
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(v.name)
                                    Text(v.detail).font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                if v.id == selected { Image(systemName: "checkmark").fontWeight(.semibold).foregroundStyle(.tint) }
                            }
                            .contentShape(Rectangle())
                        }
                        .foregroundStyle(.primary)
                        .accessibilityAddTraits(v.id == selected ? .isSelected : [])
                        Button {
                            if preview.active == v.id { preview.stop() }
                            else { AudioHub.shared.pauseAll(); preview.play(v, prefs: settings.prefs) }
                        } label: {
                            Image(systemName: preview.active == v.id ? "stop.circle.fill" : "play.circle").font(.title2).frame(width: 44, height: 44)
                        }
                        .accessibilityLabel("Прослушать голос \(v.name)")
                    }
                    .buttonStyle(.borderless)
                    .swipeActions {
                        if v.detail.hasPrefix("Свой") { Button("Удалить", role: .destructive) { remove(v) } }
                    }
                }
            }
        }
    }
}

struct VoiceHelp: View {
    var body: some View {
        List {
            Section("Бесплатные голоса Apple") {
                Label("Откройте «Настройки» → «Универсальный доступ».", systemImage: "1.circle")
                Label("Выберите «Устный контент» (в новых версиях iOS «Чтение и произнесение»), затем «Голоса» → «Русский».", systemImage: "2.circle")
                Label("Скачайте голос с пометкой «улучшенный» или «премиум».", systemImage: "3.circle")
                Label("Вернитесь сюда: голос появится в списке.", systemImage: "4.circle")
            }
            Section { Text("Голоса Siri Apple не открывает для других приложений.").foregroundStyle(.secondary) }
            Section("О голосах") { Text("Дикторы: Silero Models v5 (CC BY-NC-SA 4.0, только для некоммерческого использования). Живые голоса: Supertonic 3. Быстрые голоса: Piper. Ударения: Silero Stress и словарь RuVoice TTS (CC BY-NC-SA 4.0).").font(.footnote).foregroundStyle(.secondary) }
        }
        .navigationTitle("Ещё голоса")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct SpeedView: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var player: Player

    var body: some View {
        NavigationStack {
            Form {
                Section("Скорость") {
                    Text(speedText(settings.prefs.speed)).font(.system(size: 44, weight: .bold, design: .rounded).monospacedDigit())
                        .frame(maxWidth: .infinity)
                    Slider(value: $settings.prefs.speed, in: 0.3...3, step: 0.05) { editing in if !editing { player.reloadVoice() } }
                        .accessibilityLabel("Скорость")
                    HStack {
                        ForEach([0.5, 0.7, 0.85, 1.0, 1.25, 1.5], id: \.self) { v in
                            Button(speedText(v)) { settings.prefs.speed = v; player.reloadVoice() }
                                .buttonStyle(.bordered).controlSize(.small).frame(maxWidth: .infinity)
                        }
                    }
                    .font(.footnote)
                }
                if !player.voiceID.hasPrefix("neural:") {
                    Section("Высота голоса") {
                        Slider(value: $settings.prefs.pitch, in: 0.7...1.4, step: 0.05) { editing in if !editing { player.reloadVoice() } }
                            .accessibilityLabel("Высота голоса")
                    }
                }
            }
            .sheetTitle("Скорость чтения")
        }
    }
}

struct LookFields: View {
    @EnvironmentObject private var settings: AppSettings
    var body: some View {
        Section("Текст") {
            Picker("Тема", selection: $settings.prefs.theme) { ForEach(ReaderTheme.allCases) { Text($0.title).tag($0) } }
            Picker("Шрифт", selection: $settings.prefs.font) { ForEach(ReaderFont.allCases) { Text($0.title).tag($0) } }
            Stepper("Размер: \(Int(settings.prefs.fontSize))", value: $settings.prefs.fontSize, in: 13...36)
            Stepper("Интервал: \(Int(settings.prefs.lineSpacing))", value: $settings.prefs.lineSpacing, in: 0...20, step: 2)
        }
        Section("Во время чтения") {
            Toggle("Прокручивать за голосом", isOn: $settings.prefs.autoScroll)
            Toggle("Подсвечивать фразу", isOn: $settings.prefs.highlight)
            Toggle("Не гасить экран", isOn: $settings.prefs.keepAwake)
        }
    }
}

struct LookView: View {
    @EnvironmentObject private var settings: AppSettings
    var body: some View {
        NavigationStack { Form { LookFields() }.sheetTitle("Вид текста") }
            .onDisappear { UIApplication.shared.isIdleTimerDisabled = settings.prefs.keepAwake }
    }
}

/// Фон под голосом: включение, выбор и громкость.
struct BackdropFields: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var player: Player
    @ObservedObject private var backdrop = Backdrop.shared

    var body: some View {
        Form {
            Section {
                Toggle("Фон при чтении", isOn: Binding(get: { settings.prefs.backdropOn }, set: { on in
                    settings.prefs.backdropOn = on
                    apply(sample: on)
                }))
                if settings.prefs.backdropOn {
                    HStack {
                        Image(systemName: "speaker.fill").foregroundStyle(.secondary)
                        Slider(value: Binding(get: { settings.prefs.backdropVolume }, set: { v in
                            settings.prefs.backdropVolume = v
                            backdrop.setVolume(v)
                        }), in: 0.05...1) { editing in if !editing, !player.isPlaying { apply(sample: true) } }
                            .accessibilityLabel("Громкость фона")
                        Image(systemName: "speaker.wave.3.fill").foregroundStyle(.secondary)
                    }
                }
            } footer: {
                Text("Фон играет только вместе с книгой и замолкает на паузе. Без интернета тоже работает.")
            }
            if settings.prefs.backdropOn {
                group("Музыка", music: true)
                group("Звуки природы", music: false)
            }
        }
        .onDisappear { if !player.isPlaying { backdrop.stop() } }
    }

    private func group(_ title: String, music: Bool) -> some View {
        Section(title) {
            ForEach(Backdrop.sounds.filter { $0.isMusic == music }) { s in
                Button {
                    settings.prefs.backdrop = s.id
                    apply(sample: true)
                } label: {
                    HStack {
                        Label(s.title, systemImage: s.icon)
                        Spacer()
                        if s.id == settings.prefs.backdrop { Image(systemName: "checkmark").fontWeight(.semibold).foregroundStyle(.tint) }
                    }
                    .contentShape(Rectangle())
                }
                .foregroundStyle(.primary)
                .accessibilityAddTraits(s.id == settings.prefs.backdrop ? .isSelected : [])
            }
        }
    }

    /// Во время чтения меняет фон сразу, на паузе даёт послушать 10 секунд.
    private func apply(sample: Bool) {
        if player.isPlaying || !sample { backdrop.follow(settings.prefs, reading: player.isPlaying) }
        else { backdrop.sample(settings.prefs) }
    }
}

/// Настройки интонации дикторов.
struct ExpressionFields: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var player: Player

    private var title: String {
        switch settings.prefs.expression {
        case ..<0.95: return "спокойная"
        case ..<1.1: return "обычная"
        case ..<1.3: return "живая"
        default: return "яркая"
        }
    }

    var body: some View {
        Section {
            VStack(alignment: .leading) {
                Text("Выразительность: \(title)")
                Slider(value: $settings.prefs.expression, in: 0.7...1.5, step: 0.05) { editing in if !editing { player.reloadVoice() } }
                    .accessibilityLabel("Выразительность").accessibilityValue(title)
            }
            Toggle("Выделять реплики героев", isOn: Binding(get: { settings.prefs.dialogue }, set: { settings.prefs.dialogue = $0; player.reloadVoice() }))
        } header: { Text("Интонация дикторов") } footer: { Text("В диалогах слова героев звучат чуть выше, а слова автора ниже и быстрее.") }
    }
}

struct StressToggle: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var player: Player
    var body: some View {
        Toggle("Расставлять ударения", isOn: Binding(get: { settings.prefs.stress }, set: { settings.prefs.stress = $0; player.reloadVoice() }))
    }
}

struct ExportView: View {
    @EnvironmentObject private var player: Player
    @EnvironmentObject private var settings: AppSettings
    @StateObject private var exporter = AudioExporter()

    var body: some View {
        NavigationStack {
            VStack(spacing: 18) {
                Text(player.chapter?.title ?? "").font(.headline).multilineTextAlignment(.center)
                Text("Глава сохранится в файл M4A выбранным голосом и на текущей скорости.")
                    .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                if let p = exporter.progress {
                    ProgressView(value: p) { Text("Готово \(Int(p * 100))%") }
                    Text("Не закрывайте это окно до конца записи.").font(.footnote).foregroundStyle(.secondary)
                    Button("Отменить") { exporter.cancel() }
                } else if let url = exporter.result {
                    ShareLink(item: url) { Label("Сохранить или отправить", systemImage: "square.and.arrow.up").frame(maxWidth: .infinity) }
                        .buttonStyle(.borderedProminent).controlSize(.large)
                } else {
                    Button {
                        player.pause()
                        if let c = player.chapter {
                            exporter.export(chapter: c, book: player.book?.title ?? "Книга", language: player.language, settings: settings)
                        }
                    } label: { Text("Создать аудиофайл").frame(maxWidth: .infinity) }
                        .buttonStyle(.borderedProminent).controlSize(.large)
                }
                if let e = exporter.error { Text(e).foregroundStyle(.red) }
                Spacer()
            }
            .padding(24)
            .sheetTitle("Глава в аудио")
        }
        .interactiveDismissDisabled(exporter.progress != nil)
        .onDisappear { exporter.cancel() }
    }
}

struct SettingsView: View {
    @EnvironmentObject private var settings: AppSettings
    @State private var from = ""
    @State private var to = ""

    var body: some View {
        NavigationStack {
            Form {
                OutputSection()
                Section("Озвучка") {
                    NavigationLink("Голос для русских книг") { VoicePicker(language: "ru", embedded: true) }
                    NavigationLink("Голос для английских книг") { VoicePicker(language: "en", embedded: true) }
                    NavigationLink("Как добавить ещё голоса") { VoiceHelp() }
                    StressToggle()
                    NavigationLink("Фон при чтении") {
                        BackdropFields().navigationTitle("Фон при чтении").navigationBarTitleDisplayMode(.inline)
                    }
                }
                MiniBarSection()
                Section {
                    ForEach(settings.prefs.rules) { r in Text("\(r.from) → \(r.to)") }
                        .onDelete { settings.prefs.rules.remove(atOffsets: $0) }
                    TextField("Как написано", text: $from)
                    TextField("Как читать", text: $to)
                    Button("Добавить правило") {
                        settings.prefs.rules.append(PronunciationRule(from: from.trimmingCharacters(in: .whitespaces), to: to))
                        from = ""; to = ""
                    }
                    .disabled(from.trimmingCharacters(in: .whitespaces).isEmpty)
                } header: { Text("Словарь произношения") } footer: {
                    Text("Помогает, если имя или термин звучит неправильно. Например: «США» → «сэ шэ а». Чтобы исправить ударение, поставьте плюс перед гласной: «Лоскутово» → «Лоскут+ово».")
                }
                LookFields()
                Section { Text("Книги хранятся только на этом iPhone. Озвучка работает без интернета.").foregroundStyle(.secondary) }
            }
            .sheetTitle("Настройки")
        }
    }
}
