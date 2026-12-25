import SwiftUI
import AVKit

/// Кнопка выбора колонки, наушников или AirPlay.
struct RoutePicker: UIViewRepresentable {
    var white = false
    func makeUIView(context: Context) -> AVRoutePickerView {
        let v = AVRoutePickerView()
        v.tintColor = white ? .white : .label
        v.activeTintColor = white ? .white : .systemIndigo
        return v
    }
    func updateUIView(_ v: AVRoutePickerView, context: Context) {}
}

struct DeckView: View {
    @EnvironmentObject private var deck: Deck
    @EnvironmentObject private var music: MusicLibrary
    @EnvironmentObject private var radio: RadioStore
    @Environment(\.dismiss) private var dismiss
    @State private var dragging: Double?
    @State private var showSettings = false
    @State private var showEqualizer = false
    @State private var showQueue = false
    @State private var showModes = false
    @State private var showVisual = false
    @State private var showVisualSettings = false
    @State private var touched = Date()
    @EnvironmentObject private var visual: VisualStore
    private let tick = Timer.publish(every: 1, on: .main, in: .common).autoconnect()
    private var isCovered: Bool { showVisual || showVisualSettings || showSettings || showEqualizer || showQueue || showModes || dragging != nil }

    var body: some View {
        GeometryReader { g in
            ScrollView {
                VStack(spacing: 20) {
                    HStack {
                        icon("chevron.down", "Закрыть") { dismiss() }
                        Spacer()
                        Menu {
                            Button { showVisual = true } label: { Label("Открыть на весь экран", systemImage: "arrow.up.left.and.arrow.down.right") }
                            Toggle(isOn: $visual.prefs.onDeck) { Label("Вместо обложки", systemImage: "sparkles.rectangle.stack") }
                            Button { showVisualSettings = true } label: { Label("Цвета и настройки", systemImage: "paintpalette") }
                        } label: { Image(systemName: "sparkles").font(.title3).frame(width: 48, height: 48) }
                        .accessibilityLabel("Заставка")
                        RoutePicker().frame(width: 44, height: 44).accessibilityLabel("Выбрать устройство")
                        icon("gearshape", "Настройки звука") { showSettings = true }
                    }
                    Button { showVisual = true } label: {
                        ZStack {
                            let side: CGFloat = min(g.size.width - 80, g.size.height * 0.4)
                            if visual.prefs.onDeck && !showVisual { VisualCard(size: side) } else { DeckArt(size: side) }
                        }
                        .contentShape(Rectangle())
                        .shadow(color: .black.opacity(0.2), radius: 12, y: 6)
                    }
                    .buttonStyle(.plain).accessibilityLabel("Открыть заставку на весь экран")
                    heading
                    if let t = deck.track, let web = t.web, t.isOnline { online(t, web) }
                    if deck.canSeek { slider }
                    controls
                    options
                    if deck.station != nil, !deck.airHistory.isEmpty { history }
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 12)
                .frame(minHeight: g.size.height, alignment: .top)
            }
        }
        .simultaneousGesture(TapGesture().onEnded { touched = Date() })
        .onChange(of: isCovered) { _ in touched = Date() }
        .onReceive(tick) { _ in
            let wait = visual.prefs.auto
            if wait > 0, !isCovered, deck.isActive, Date().timeIntervalSince(touched) > Double(wait) { showVisual = true }
        }
        .onAppear { if ProcessInfo.processInfo.arguments.contains(where: { $0.hasPrefix("-visual") }) { showVisual = true } }
        .fullScreenCover(isPresented: $showVisual) { VisualScreen() }
        .sheet(isPresented: $showVisualSettings) { NavigationStack { VisualSettings().sheetTitle("Заставка") } }
        .sheet(isPresented: $showSettings) { NavigationStack { MediaSettings(isRadio: deck.station != nil).sheetTitle("Настройки звука") } }
        .sheet(isPresented: $showEqualizer) { NavigationStack { EqualizerView().sheetTitle("Эквалайзер") } }
        .sheet(isPresented: $showQueue) {
            NavigationStack {
                QueueList().sheetTitle("Очередь")
            }
        }
        .sheet(isPresented: $showModes) { NavigationStack { PlayModes().sheetTitle("Режим") }.presentationDetents([.medium, .large]) }
        .onAppear { if ProcessInfo.processInfo.arguments.contains("-playModes") { showModes = true } }
        .alert("Воспроизведение", isPresented: Binding(get: { deck.errorText != nil }, set: { if !$0 { deck.errorText = nil } })) {
            Button("Понятно", role: .cancel) {}
        } message: { Text(deck.errorText ?? "") }
    }

    private var heading: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 4) {
                if let t = deck.track {
                    Text(t.title).font(.title2.bold()).lineLimit(2)
                    Text(t.artistName).font(.title3).foregroundStyle(.secondary).lineLimit(1)
                    Text(t.qualityText).font(.caption).foregroundStyle(.secondary)
                } else if let s = deck.station {
                    Text(s.name).font(.title2.bold()).lineLimit(2)
                    Text(status).font(.title3).foregroundStyle(.secondary).lineLimit(2)
                    Text(s.details).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            if let t = deck.track {
                icon(t.favorite ? "heart.fill" : "heart", t.favorite ? "Убрать из избранного" : "В избранное") { music.addOnline(t); music.toggleFavorite(t.id) }
            } else if let s = deck.station {
                icon(radio.isFavorite(s) ? "heart.fill" : "heart", radio.isFavorite(s) ? "Убрать из избранного" : "В избранное") { radio.toggle(s) }
            }
        }
    }

    private func online(_ t: Track, _ web: WebInfo) -> some View {
        HStack {
            Label(web.license.isEmpty || web.license.hasPrefix("http") ? web.source : "\(web.source), \(web.license)", systemImage: "globe")
                .font(.caption).foregroundStyle(.secondary).lineLimit(2)
            Spacer()
            if !Downloads.canDownload(t) { Text("Автор разрешил только слушать").font(.caption).foregroundStyle(.secondary) }
            DownloadButton(track: t)
        }
    }

    private var status: String {
        if deck.isActive && deck.isBuffering { return "Подключаюсь…" }
        return deck.onAir.isEmpty ? (deck.isActive ? "Прямой эфир" : "Остановлено") : deck.onAir
    }

    private var slider: some View {
        let length = max(deck.duration, 0.1)
        return VStack(spacing: 2) {
            Slider(value: Binding(get: { min(dragging ?? deck.time, length) }, set: { dragging = $0 }), in: 0...length) { editing in
                if !editing, let d = dragging { deck.seek(to: d); dragging = nil }
            }
            .accessibilityLabel("Место в песне")
            HStack {
                Text(clock(dragging ?? deck.time))
                Spacer()
                Text("−" + clock(length - (dragging ?? deck.time)))
            }
            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
        }
    }

    private var controls: some View {
        HStack {
            if deck.canSeek {
                Button { deck.setOrder(deck.prefs.playOrder.isRandom ? .straight : .shuffle) } label: {
                    Image(systemName: "shuffle").font(.title3).frame(width: 44, height: 44).foregroundStyle(deck.prefs.playOrder.isRandom ? Color.accentColor : .secondary)
                }
                .accessibilityLabel(deck.prefs.playOrder.isRandom ? "Не перемешивать" : "Перемешать")
                Spacer()
            }
            icon("backward.fill", "Назад", .title) { deck.previous() }
            Spacer()
            Button { deck.toggle() } label: {
                ZStack {
                    Circle().fill(.tint).frame(width: 72, height: 72)
                    if deck.isActive && deck.isBuffering { ProgressView().tint(.white) }
                    else { Image(systemName: deck.isActive ? (deck.canSeek ? "pause.fill" : "stop.fill") : "play.fill").font(.title).foregroundStyle(.white) }
                }
            }
            .accessibilityLabel(deck.isActive ? "Пауза" : "Слушать")
            Spacer()
            icon("forward.fill", "Дальше", .title) { deck.next() }
            if deck.canSeek {
                Spacer()
                Button {
                    deck.prefs.repeatMode = deck.prefs.repeatMode == .off ? .all : deck.prefs.repeatMode == .all ? .one : .off
                } label: {
                    Image(systemName: deck.prefs.repeatMode == .off ? "repeat" : deck.prefs.repeatMode.icon).font(.title3).frame(width: 44, height: 44)
                        .foregroundStyle(deck.prefs.repeatMode == .off ? .secondary : Color.accentColor)
                }
                .accessibilityLabel("Повтор: " + deck.prefs.repeatMode.title)
            }
        }
    }

    private var options: some View {
        VStack(spacing: 8) {
            if deck.canSeek {
                Button { showModes = true } label: { chip("\(deck.prefs.playOrder.short), \(deck.prefs.repeatMode.short)", deck.prefs.playOrder.icon) }
                    .accessibilityLabel("Режим: \(deck.prefs.playOrder.title), \(deck.prefs.repeatMode.title)")
            }
            tools
        }
    }

    private var tools: some View {
        HStack(spacing: 8) {
            Button { showEqualizer = true } label: { chip(deck.prefs.equalizerOn ? "Звук: вкл." : "Эквалайзер", "slider.vertical.3") }
            Menu {
                Button("Выключить") { deck.setSleep(.off) }
                if deck.canSeek { Button("До конца песни") { deck.setSleep(.endOfChapter) } }
                ForEach([10, 15, 30, 45, 60, 90, 120], id: \.self) { m in Button("\(m) минут") { deck.setSleep(.minutes(m)) } }
            } label: { chip(sleepText, "moon.zzz") }
            if deck.canSeek { Button { showQueue = true } label: { chip("Очередь", "list.bullet") } }
        }
    }

    private var sleepText: String {
        switch deck.sleep {
        case .off: return "Сон"
        case .endOfChapter: return "Песня"
        case .minutes: return clock(Double(deck.sleepRemaining))
        }
    }

    private var history: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Звучало в эфире").font(.headline)
            ForEach(deck.airHistory, id: \.self) { t in Text(t).font(.subheadline).foregroundStyle(.secondary).textSelection(.enabled) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func icon(_ name: String, _ label: String, _ font: Font = .title3, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: name).font(font).frame(width: 48, height: 48) }.accessibilityLabel(label)
    }
    private func chip(_ text: String, _ image: String) -> some View {
        Label(text, systemImage: image).font(.subheadline.weight(.medium)).lineLimit(1).minimumScaleFactor(0.8)
            .frame(maxWidth: .infinity, minHeight: 40).background(Color.primary.opacity(0.07), in: Capsule())
    }
}

struct EqualizerView: View {
    @EnvironmentObject private var deck: Deck
    private let names = ["60", "170", "310", "600", "1к", "3к", "6к", "12к", "14к", "16к"]

    var body: some View {
        Form {
            Section {
                Toggle("Включить эквалайзер", isOn: $deck.prefs.equalizerOn)
            } footer: { Text("Когда эквалайзер выключен, звук идёт без изменений.") }
            Section("Готовые режимы") {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack {
                        ForEach(EqualizerPreset.all) { p in
                            Button(p.name) {
                                deck.prefs.bands = p.bands
                                // Запас по громкости, чтобы усиление полос не искажало звук.
                                deck.prefs.preamp = -(p.bands.max() ?? 0) / 2
                                deck.prefs.equalizerOn = true
                            }
                            .buttonStyle(.bordered)
                            .tint(deck.prefs.bands == p.bands && deck.prefs.equalizerOn ? .accentColor : .secondary)
                        }
                    }
                }
            }
            Section("Полосы, дБ") {
                row("Общая", $deck.prefs.preamp)
                ForEach(names.indices, id: \.self) { i in
                    row(names[i] + " Гц", Binding(get: { deck.prefs.bands[i] }, set: { deck.prefs.bands[i] = $0; deck.prefs.equalizerOn = true }))
                }
            }
        }
    }

    private func row(_ name: String, _ value: Binding<Double>) -> some View {
        HStack {
            Text(name).font(.subheadline).frame(width: 66, alignment: .leading)
            Slider(value: value, in: -12...12, step: 1).accessibilityLabel(name)
            Text(String(format: "%+.0f", value.wrappedValue)).font(.caption.monospacedDigit()).frame(width: 34, alignment: .trailing)
        }
    }
}

struct MediaSettings: View {
    let isRadio: Bool
    @EnvironmentObject private var deck: Deck

    var body: some View {
        Form {
            OutputSection()
            MiniBarSection()
            Section { NavigationLink("Заставка и цвета") { VisualSettings().navigationTitle("Заставка") } }
            Section("Звук") {
                NavigationLink { EqualizerView().navigationTitle("Эквалайзер") } label: {
                    HStack { Text("Эквалайзер"); Spacer(); Text(deck.prefs.equalizerOn ? "Включён" : "Выключен").foregroundStyle(.secondary) }
                }
                if !isRadio {
                    Picker("Выравнивать громкость", selection: $deck.prefs.normalize) {
                        Text("Нет").tag("none"); Text("Для каждой песни").tag("track"); Text("По альбомам").tag("album")
                    }
                    Toggle("Частота как у файла", isOn: $deck.prefs.matchSampleRate)
                }
            }
            if isRadio {
                Section {
                    VStack(alignment: .leading) {
                        Text("Запас эфира: \(Int(deck.prefs.radioBuffer)) с")
                        Slider(value: $deck.prefs.radioBuffer, in: 1...15, step: 1).accessibilityLabel("Запас эфира")
                    }
                    Toggle("Подключаться снова при обрыве", isOn: $deck.prefs.radioReconnect)
                    Toggle("Только через Wi-Fi", isOn: $deck.prefs.radioWifiOnly)
                } header: { Text("Радио") } footer: { Text("Большой запас спасает от пауз при слабом интернете, но станция включается дольше.") }
            } else {
                Section("Воспроизведение") {
                    VStack(alignment: .leading) {
                        HStack {
                            Text("Скорость: \(speedText(deck.prefs.speed))")
                            Spacer()
                            if deck.prefs.speed != 1 { Button("Сбросить") { deck.prefs.speed = 1 } }
                        }
                        Slider(value: $deck.prefs.speed, in: 0.5...2, step: 0.05).accessibilityLabel("Скорость")
                    }
                    NavigationLink { PlayModes().navigationTitle("Режим") } label: {
                        HStack { Text("Порядок и повтор"); Spacer(); Text(deck.prefs.playOrder.short).foregroundStyle(.secondary) }
                    }
                }
            }
            if !isRadio {
                Section {
                    Toggle("Скачивать без потерь, если есть", isOn: $deck.prefs.webLossless)
                    Toggle("Только через Wi-Fi", isOn: $deck.prefs.webWifiOnly)
                } header: { Text("Музыка из интернета") } footer: { Text("Файлы без потерь (FLAC, WAV) в несколько раз больше, чем MP3. Они есть в основном в Архиве Интернета.") }
            }
            Section("Удобство") {
                Toggle("Плавно затихать по таймеру сна", isOn: $deck.prefs.fadeOnSleep)
                Toggle("Пауза, когда наушники отключены", isOn: $deck.prefs.pauseOnUnplug)
            }
            if !isRadio {
                Section { } footer: {
                    Text("Файлы хранятся и играют без перекодирования. FLAC, ALAC и WAV звучат без потерь через провод или внешний ЦАП. Наушники Bluetooth сжимают звук сами, это нельзя отключить в приложении. Выравнивание громкости работает для песен с метками ReplayGain.")
                }
            }
        }
    }
}
