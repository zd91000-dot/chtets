import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Держит картинку движка и раскладывает её по экрану.
final class ScreenBox: UIView {
    var video: UIView? {
        didSet {
            guard video !== oldValue else { return }
            oldValue?.removeFromSuperview()
            if let video { addSubview(video) }
        }
    }
    var fill = false { didSet { if fill != oldValue { setNeedsLayout() } } }
    var size = CGSize.zero { didSet { if size != oldValue { setNeedsLayout() } } }

    override func layoutSubviews() {
        super.layoutSubviews()
        clipsToBounds = true
        guard let video else { return }
        var box = bounds
        if fill, size.width > 0, size.height > 0 {
            let k = max(bounds.width / size.width, bounds.height / size.height)
            let w = size.width * k, h = size.height * k
            box = CGRect(x: (bounds.width - w) / 2, y: (bounds.height - h) / 2, width: w, height: h)
        }
        video.frame = box
    }
}

struct ScreenView: UIViewRepresentable {
    let video: UIView
    let fill: Bool
    let size: CGSize
    func makeUIView(context: Context) -> ScreenBox { ScreenBox() }
    func updateUIView(_ box: ScreenBox, context: Context) {
        box.video = video
        box.fill = fill
        box.size = size
    }
}

struct CinemaView: View {
    @EnvironmentObject private var cinema: Cinema
    @Environment(\.dismiss) private var dismiss
    @State private var controls = true
    @State private var locked = false
    @State private var touched = Date()
    @State private var dragging: Double?
    @State private var hint: (icon: String, text: String)?
    @State private var hintID = 0
    @State private var gesture: Gesture?
    @State private var startValue = 0.0
    @State private var settings = false
    @State private var picking = false
    @ObservedObject private var turn = ScreenTurn.shared

    /// Для снимка экрана при автоматической сборке.
    private static let pinned = ProcessInfo.processInfo.arguments.contains("-videoPlay")

    private enum Gesture { case seek, light, sound }
    private let tick = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        GeometryReader { g in
            ZStack {
                Color.black
                ScreenView(video: cinema.screen, fill: cinema.prefs.aspect == "fill", size: cinema.size)
                Color.clear.contentShape(Rectangle())
                    .gesture(taps(g.size))
                    .simultaneousGesture(drags(g.size))
                    .simultaneousGesture(MagnificationGesture().onEnded { k in
                        guard !locked else { return }
                        cinema.prefs.aspect = k > 1 ? "fill" : "fit"
                        show("arrow.up.left.and.arrow.down.right", k > 1 ? "Во весь экран" : "Вписать")
                    })
                if cinema.isActive && cinema.isBuffering { ProgressView().controlSize(.large).tint(.white) }
                if let hint { hintView(hint.icon, hint.text) }
                if controls { panel.padding(.horizontal, max(16, g.safeAreaInsets.leading)).padding(.vertical, 12).padding(.top, g.safeAreaInsets.top).padding(.bottom, g.safeAreaInsets.bottom) }
            }
            .ignoresSafeArea()
        }
        .background(Color.black.ignoresSafeArea())
        .foregroundStyle(.white)
        .tint(.white)
        .statusBarHidden(!controls)
        .persistentSystemOverlays(controls ? .automatic : .hidden)
        .preferredColorScheme(.dark)
        .onReceive(tick) { _ in
            let busy = settings || picking || dragging != nil || !cinema.isActive
            if controls, !busy, !Self.pinned, Date().timeIntervalSince(touched) > 4 { withAnimation { controls = false } }
        }
        .onAppear { turn.open(cinema.prefs.turn, video: cinema.size) }
        .onDisappear { cinema.close(); turn.close() }
        .onChange(of: cinema.size) { turn.fit($0) }
        .onChange(of: cinema.prefs.turn) { turn.use($0, video: cinema.size) }
        .sheet(isPresented: $settings) { NavigationStack { VideoSettings(live: true).sheetTitle("Настройки видео") }.tint(.indigo) }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.item]) { r in if case .success(let u) = r { cinema.addSubtitles(u) } }
        .alert("Видео", isPresented: Binding(get: { cinema.errorText != nil }, set: { if !$0 { cinema.errorText = nil } })) {
            Button("Понятно", role: .cancel) {}
        } message: { Text(cinema.errorText ?? "") }
    }

    // MARK: Жесты

    private func taps(_ size: CGSize) -> some SwiftUI.Gesture {
        SpatialTapGesture(count: 2).onEnded { t in
            guard !locked else { return }
            let back = t.location.x < size.width / 2
            cinema.skip(seconds: back ? -1 : 1)
            show(back ? "gobackward" : "goforward", "\(cinema.prefs.skip) с")
        }
        .exclusively(before: TapGesture().onEnded {
            touched = Date()
            withAnimation(.easeInOut(duration: 0.2)) { controls.toggle() }
        })
    }

    private func drags(_ size: CGSize) -> some SwiftUI.Gesture {
        DragGesture(minimumDistance: 18)
            .onChanged { d in
                // У краёв экрана жесты принадлежат iOS.
                guard !locked, cinema.prefs.gestures, d.startLocation.y > 50, d.startLocation.y < size.height - 110 else { return }
                if gesture == nil {
                    if abs(d.translation.width) > abs(d.translation.height) { gesture = .seek; startValue = cinema.time }
                    else if d.startLocation.x < size.width / 2 { gesture = .light; startValue = Double(UIScreen.main.brightness) }
                    else { gesture = .sound; startValue = Double(cinema.prefs.volume) }
                }
                let up = -Double(d.translation.height / max(size.height, 1))
                switch gesture {
                case .seek:
                    guard cinema.canSeek else { return }
                    let to = min(max(0, startValue + Double(d.translation.width / max(size.width, 1)) * 180), cinema.duration)
                    dragging = to
                    show(to < startValue ? "backward.fill" : "forward.fill", clock(to))
                case .light:
                    let v = min(max(0.02, startValue + up * 1.2), 1)
                    UIScreen.main.brightness = CGFloat(v)
                    show("sun.max.fill", "\(Int(v * 100)) %")
                case .sound:
                    let v = Int(min(max(0, startValue + up * 200), 200))
                    cinema.prefs.volume = v
                    show(v == 0 ? "speaker.slash.fill" : "speaker.wave.2.fill", "\(v) %")
                case nil: break
                }
            }
            .onEnded { _ in
                if gesture == .seek, let to = dragging { cinema.seek(to: to) }
                dragging = nil
                gesture = nil
            }
    }

    private func show(_ icon: String, _ text: String) {
        hint = (icon, text)
        hintID += 1
        let mine = hintID
        Task {
            try? await Task.sleep(nanoseconds: 900_000_000)
            if mine == hintID { hint = nil }
        }
    }
    private func hintView(_ icon: String, _ text: String) -> some View {
        VStack(spacing: 6) { Image(systemName: icon).font(.title); Text(text).font(.headline.monospacedDigit()) }
            .padding(18).background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .allowsHitTesting(false)
    }

    // MARK: Кнопки

    @ViewBuilder private var panel: some View {
        if locked {
            VStack {
                Spacer()
                Button { locked = false; touched = Date() } label: { Label("Разблокировать", systemImage: "lock.open.fill").padding(12).background(.black.opacity(0.5), in: Capsule()) }
            }
        } else {
            VStack {
                top
                Spacer()
                middle
                Spacer()
                bottom
            }
        }
    }

    private var top: some View {
        HStack(spacing: 4) {
            button("xmark", "Закрыть") { dismiss() }
            VStack(alignment: .leading, spacing: 1) {
                Text(cinema.video?.title ?? "").font(.subheadline.weight(.semibold)).lineLimit(1)
                if let v = cinema.video { Text(v.isOnline ? (v.web?.source ?? "") + (cinema.variant.map { ", " + $0.label } ?? "") : v.details).font(.caption).opacity(0.75).lineLimit(1) }
            }
            Spacer(minLength: 4)
            RoutePicker().frame(width: 40, height: 44).accessibilityLabel("Выбрать устройство для звука")
            button("lock", "Заблокировать экран") { locked = true }
            button("gearshape", "Настройки видео") { settings = true }
        }
        .background(shade)
    }

    private var middle: some View {
        HStack(spacing: 26) {
            button("backward.end.fill", "Предыдущее", .title3) { cinema.previous() }
            button("gobackward", "Назад на \(cinema.prefs.skip) секунд", .title) { cinema.skip(seconds: -1) }
            Button { touched = Date(); cinema.toggle() } label: {
                Image(systemName: cinema.isActive ? "pause.fill" : "play.fill").font(.system(size: 34)).frame(width: 74, height: 74)
                    .background(.black.opacity(0.45), in: Circle())
            }
            .accessibilityLabel(cinema.isActive ? "Пауза" : "Смотреть")
            button("goforward", "Вперёд на \(cinema.prefs.skip) секунд", .title) { cinema.skip(seconds: 1) }
            button("forward.end.fill", "Следующее", .title3) { cinema.next() }.disabled(!cinema.hasNext).opacity(cinema.hasNext ? 1 : 0.35)
        }
    }

    private var bottom: some View {
        let length = max(cinema.duration, 0.1)
        return VStack(spacing: 4) {
            if cinema.canSeek {
                HStack(spacing: 10) {
                    Text(clock(dragging ?? cinema.time))
                    Slider(value: Binding(get: { min(dragging ?? cinema.time, length) }, set: { dragging = $0; touched = Date() }), in: 0...length) { editing in
                        if !editing, let d = dragging { cinema.seek(to: d); dragging = nil }
                    }
                    .accessibilityLabel("Место в видео")
                    Text("−" + clock(length - (dragging ?? cinema.time)))
                }
                .font(.caption.monospacedDigit())
            }
            HStack(spacing: 0) {
                tracks
                quality
                speed
                shape
                timer
                Spacer(minLength: 0)
                Button { touched = Date(); turn.toggle() } label: {
                    Label(turn.isWide ? "Вертикально" : "Повернуть", systemImage: turn.isWide ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                        .labelStyle(TurnLabel(wide: turn.isWide)).padding(.horizontal, 12).frame(height: 40)
                        .background(.white.opacity(0.22), in: Capsule()).contentShape(Capsule())
                }
                .accessibilityLabel(turn.isWide ? "Показать вертикально" : "Повернуть экран горизонтально")
                .contextMenu { TurnPicker(turn: $cinema.prefs.turn) }
            }
        }
        .background(shade)
    }

    private var shade: some View { Color.black.opacity(0.35).blur(radius: 14).padding(-14).allowsHitTesting(false) }

    private var tracks: some View {
        Menu {
            Menu("Звук") {
                ForEach(cinema.audioTracks) { t in
                    Button { cinema.setAudio(t.id) } label: { mark(t.name, t.id == cinema.audioTrack) }
                }
            }
            Menu("Субтитры") {
                Button { cinema.setSubtitle(-1) } label: { mark("Выключены", cinema.subtitle < 0) }
                ForEach(cinema.subtitles) { t in
                    Button { cinema.setSubtitle(t.id) } label: { mark(t.name, t.id == cinema.subtitle) }
                }
                Button { picking = true } label: { Label("Добавить из файла", systemImage: "folder") }
            }
        } label: { icon("captions.bubble") }
        .accessibilityLabel("Звук и субтитры")
    }

    @ViewBuilder private var quality: some View {
        if let v = cinema.video, v.isOnline, let list = v.variants, list.count > 1 {
            Menu {
                ForEach(list, id: \.url) { q in
                    Button { cinema.setVariant(q) } label: { mark(q.size > 0 ? "\(q.label), \(sizeText(q.size))" : q.label, q == cinema.variant) }
                }
            } label: { icon("4k.tv") }
            .accessibilityLabel("Качество")
        }
    }

    private var speed: some View {
        Menu {
            ForEach([0.25, 0.5, 0.75, 1, 1.25, 1.5, 1.75, 2, 3], id: \.self) { v in
                Button { cinema.prefs.speed = v } label: { mark(speedText(v), abs(v - cinema.prefs.speed) < 0.01) }
            }
        } label: { icon("speedometer") }
        .accessibilityLabel("Скорость")
    }

    private var shape: some View {
        Menu {
            ForEach([("fit", "Вписать"), ("fill", "Во весь экран"), ("16:9", "Растянуть 16:9"), ("4:3", "Растянуть 4:3")], id: \.0) { a in
                Button { cinema.prefs.aspect = a.0 } label: { mark(a.1, cinema.prefs.aspect == a.0) }
            }
        } label: { icon("aspectratio") }
        .accessibilityLabel("Размер картинки")
    }

    private var timer: some View {
        Menu {
            Button("Выключить") { cinema.setSleep(.off) }
            Button("До конца видео") { cinema.setSleep(.endOfChapter) }
            ForEach([15, 30, 45, 60, 90, 120], id: \.self) { m in Button("\(m) минут") { cinema.setSleep(.minutes(m)) } }
        } label: { icon(cinema.sleep == .off ? "moon.zzz" : "moon.zzz.fill") }
        .accessibilityLabel("Таймер сна")
    }

    private func mark(_ text: String, _ on: Bool) -> some View {
        Label { Text(text) } icon: { if on { Image(systemName: "checkmark") } }
    }
    private func icon(_ name: String) -> some View { Image(systemName: name).font(.title3).frame(width: 46, height: 44).contentShape(Rectangle()) }
    private func button(_ name: String, _ label: String, _ font: Font = .title3, _ action: @escaping () -> Void) -> some View {
        Button { touched = Date(); action() } label: { Image(systemName: name).font(font).frame(width: 46, height: 46).contentShape(Rectangle()) }.accessibilityLabel(label)
    }
}

/// На узком экране рядом со значком не хватает места для подписи.
private struct TurnLabel: LabelStyle {
    let wide: Bool
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 6) { configuration.icon.font(.body.weight(.semibold)); if wide { configuration.title.font(.footnote.weight(.semibold)) } }
    }
}

struct TurnPicker: View {
    @Binding var turn: String
    var body: some View {
        Picker("Поворот экрана", selection: $turn) {
            Text("Сам, по видео и наклону").tag("auto"); Text("По наклону телефона").tag("tilt")
            Text("Всегда горизонтально").tag("wide"); Text("Всегда вертикально").tag("tall")
        }
    }
}

struct VideoSettings: View {
    var live = false
    @EnvironmentObject private var cinema: Cinema

    var body: some View {
        Form {
            OutputSection()
            Section("Просмотр") {
                Toggle("Продолжать с места остановки", isOn: $cinema.prefs.resume)
                Toggle("Включать следующее видео", isOn: $cinema.prefs.autoNext)
                Toggle("Повторять одно видео", isOn: $cinema.prefs.repeatOne)
                Toggle("Звук при заблокированном экране", isOn: $cinema.prefs.background)
                TurnPicker(turn: $cinema.prefs.turn)
                Toggle("Жесты яркости, громкости и перемотки", isOn: $cinema.prefs.gestures)
                Picker("Шаг перемотки", selection: $cinema.prefs.skip) { ForEach([5, 10, 15, 30, 60], id: \.self) { Text("\($0) с").tag($0) } }
                slider("Скорость", speedText(cinema.prefs.speed), $cinema.prefs.speed, 0.25...4, 0.05, 1)
            }
            Section {
                Toggle("Своя настройка картинки", isOn: $cinema.prefs.pictureOn)
                if cinema.prefs.pictureOn {
                    slider("Яркость", percent(cinema.prefs.brightness), $cinema.prefs.brightness, 0.5...1.5, 0.05, 1)
                    slider("Контраст", percent(cinema.prefs.contrast), $cinema.prefs.contrast, 0.5...1.5, 0.05, 1)
                    slider("Насыщенность", percent(cinema.prefs.saturation), $cinema.prefs.saturation, 0...2, 0.05, 1)
                }
                Toggle("Убирать полосы (деинтерлейс)", isOn: $cinema.prefs.deinterlace)
                Toggle("Аппаратное ускорение", isOn: $cinema.prefs.hardware)
            } header: { Text("Картинка") } footer: { Text("Деинтерлейс нужен для старых DVD и записей с телевизора. Ускорение выключайте, только если видео идёт с искажениями: без него быстрее садится батарея.") }
            Section("Звук") {
                slider("Громкость", "\(cinema.prefs.volume) %", Binding(get: { Double(cinema.prefs.volume) }, set: { cinema.prefs.volume = Int($0) }), 0...200, 5, 100)
                Picker("Язык озвучки", selection: $cinema.prefs.audioLanguage) {
                    Text("Как в файле").tag(""); Text("Русский").tag("ru,rus"); Text("Английский").tag("en,eng")
                }
                if live { slider("Сдвиг звука", delay(cinema.audioDelay), Binding(get: { cinema.audioDelay }, set: { cinema.setAudioDelay($0) }), -5...5, 0.1, 0) }
            }
            Section("Субтитры") {
                Toggle("Показывать субтитры", isOn: $cinema.prefs.subtitlesOn)
                Picker("Размер", selection: $cinema.prefs.subtitleSize) {
                    Text("Мелкий").tag(20); Text("Обычный").tag(16); Text("Крупный").tag(12); Text("Очень крупный").tag(9)
                }
                Picker("Кодировка", selection: $cinema.prefs.subtitleEncoding) {
                    Text("Русская Windows").tag("Windows-1251"); Text("Русская KOI8-R").tag("KOI8-R"); Text("Западная").tag("Windows-1252")
                }
                if live { slider("Сдвиг субтитров", delay(cinema.subtitleDelay), Binding(get: { cinema.subtitleDelay }, set: { cinema.setSubtitleDelay($0) }), -10...10, 0.1, 0) }
            }
            Section {
                LanguageFields()
                Toggle("Обновлять ленту после просмотра", isOn: $cinema.prefs.feedAfterWatch)
                Toggle("Сохранять историю просмотров", isOn: $cinema.prefs.keepHistory)
            } header: { Text("Язык, лента и история") } footer: { Text("Язык действует на ленту, категории и поиск. С переключателем «Только этот язык» остальные видео не показываются совсем.") }
            if !live { MiniBarSection() }
            Section {
                Picker("Качество просмотра", selection: $cinema.prefs.quality) {
                    Text("Авто").tag(0); Text("До 4K").tag(2160); Text("До 1080p").tag(1080); Text("До 720p").tag(720); Text("До 480p").tag(480)
                }
                Picker("Качество скачивания", selection: $cinema.prefs.downloadQuality) {
                    Text("Лучшее").tag(9999); Text("До 1080p").tag(1080); Text("До 720p").tag(720); Text("До 480p").tag(480)
                }
                slider("Запас", "\(Int(cinema.prefs.buffer)) с", $cinema.prefs.buffer, 1...15, 1, 3)
                Toggle("Только через Wi-Fi", isOn: $cinema.prefs.wifiOnly)
            } header: { Text("Видео из интернета") } footer: { Text("Час видео 1080p занимает примерно 1–2 ГБ трафика. Большой запас спасает от пауз при слабом интернете.") }
        }
    }

    private func percent(_ v: Double) -> String { "\(Int((v * 100).rounded())) %" }
    private func delay(_ v: Double) -> String { String(format: "%+.1f с", v).replacingOccurrences(of: ".", with: ",") }
    private func slider(_ title: String, _ value: String, _ binding: Binding<Double>, _ range: ClosedRange<Double>, _ step: Double, _ normal: Double) -> some View {
        VStack(alignment: .leading) {
            HStack {
                Text("\(title): \(value)")
                Spacer()
                if abs(binding.wrappedValue - normal) > step / 2 { Button("Сбросить") { binding.wrappedValue = normal }.buttonStyle(.borderless) }
            }
            Slider(value: binding, in: range, step: step).accessibilityLabel(title)
        }
    }
}
