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

/// Кнопка поверх видео. Свой стиль нужен, чтобы настройка iPhone «Формы кнопок» не добавляла подложки и не раздвигала ряд за край экрана.
private struct PlayerKey: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.contentShape(Rectangle()).opacity(configuration.isPressed ? 0.5 : 1).scaleEffect(configuration.isPressed ? 0.9 : 1)
    }
}

/// Серая «таблетка» с действием под видео.
private struct PillKey: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.subheadline.weight(.medium)).lineLimit(1).padding(.horizontal, 14).frame(height: 38)
            .foregroundStyle(Color.primary).background(Color(.secondarySystemFill), in: Capsule()).opacity(configuration.isPressed ? 0.6 : 1)
    }
}

/// Экран просмотра. Прямо: видео сверху, под ним название, действия и что смотреть дальше. Стрелки разворачивают видео на весь экран.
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
    @State private var menu = false
    @State private var picking = false
    /// Развёрнуто без поворота: для вертикальных роликов и iPad.
    @State private var tallFull = false
    @State private var jump: (back: Bool, seconds: Int, at: Date)?
    @GestureState private var holding = false
    @ObservedObject private var turn = ScreenTurn.shared

    /// Для снимка экрана при автоматической сборке.
    private static let pinned = ProcessInfo.processInfo.arguments.contains("-videoPlay")

    private enum Gesture { case seek, light, sound, pull }
    private let tick = Timer.publish(every: 0.5, on: .main, in: .common).autoconnect()

    var body: some View {
        GeometryReader { g in
            let full = tallFull || g.size.width > g.size.height
            VStack(spacing: 0) {
                stage(full: full, edges: g.safeAreaInsets)
                    .frame(maxWidth: .infinity).frame(height: full ? nil : Self.height(width: g.size.width, screen: g.size.height, video: cinema.size))
                if !full { CinemaPage().frame(maxHeight: .infinity) }
            }
            .ignoresSafeArea(edges: full ? .all : [])
        }
        .background(Color.black.ignoresSafeArea())
        .statusBarHidden((tallFull || turn.isWide) && !controls)
        .persistentSystemOverlays((tallFull || turn.isWide) && !controls ? .hidden : .automatic)
        .preferredColorScheme(.dark)
        .onReceive(tick) { _ in
            let busy = menu || picking || dragging != nil || !cinema.isActive
            if controls, !busy, !Self.pinned, Date().timeIntervalSince(touched) > 3.5 { withAnimation { controls = false } }
            if let j = jump, Date().timeIntervalSince(j.at) > 0.8 { withAnimation { jump = nil } }
        }
        .onAppear { turn.open(cinema.prefs.turn, video: cinema.size) }
        .onDisappear { cinema.boost = false; cinema.close(); turn.close() }
        .onChange(of: cinema.size) { turn.fit($0) }
        .onChange(of: cinema.prefs.turn) { turn.use($0, video: cinema.size) }
        .onChange(of: holding) { cinema.boost = $0 }
        .sheet(isPresented: $menu, onDismiss: { touched = Date() }) { CinemaMenu(lock: { locked = true; menu = false }, addFile: { menu = false; DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { picking = true } }) }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.item]) { r in if case .success(let u) = r { cinema.addSubtitles(u) } }
        .alert("Видео", isPresented: Binding(get: { cinema.errorText != nil }, set: { if !$0 { cinema.errorText = nil } })) {
            Button("Понятно", role: .cancel) {}
        } message: { Text(cinema.errorText ?? "") }
    }

    /// Высота видео над страницей: по форме ролика, но не больше половины экрана.
    static func height(width: CGFloat, screen: CGFloat, video: CGSize) -> CGFloat {
        let ratio = video.width > 0 && video.height > 0 ? video.height / video.width : 9 / 16
        return min(max(width * ratio, width * 0.42), max(width * 9 / 16, screen * 0.55))
    }

    // MARK: Видео

    private func stage(full: Bool, edges: EdgeInsets) -> some View {
        GeometryReader { g in
            ZStack {
                Color.black
                ScreenView(video: cinema.screen, fill: full && cinema.prefs.aspect == "fill", size: cinema.size)
                if cinema.time <= 0, let link = cinema.video?.web?.cover, !link.isEmpty {
                    AsyncImage(url: URL(string: link)) { $0.resizable().scaledToFit() } placeholder: { Color.clear }.allowsHitTesting(false)
                }
                Color.clear.contentShape(Rectangle())
                    .gesture(taps(g.size))
                    .simultaneousGesture(drags(g.size, full))
                    .simultaneousGesture(hold)
                    .simultaneousGesture(MagnificationGesture().onEnded { k in
                        guard !locked, full else { return }
                        cinema.prefs.aspect = k > 1 ? "fill" : "fit"
                        show("arrow.up.left.and.arrow.down.right", k > 1 ? "Во весь экран" : "Вписать")
                    })
                if controls && !locked { Color.black.opacity(0.42).allowsHitTesting(false) }
                if let j = jump { jumpView(j.back, j.seconds) }
                if let hint { hintView(hint.icon, hint.text) }
                if holding && !locked {
                    Label("Скорость 2×", systemImage: "forward.fill").font(.system(size: 14, weight: .semibold)).padding(.horizontal, 12).padding(.vertical, 7)
                        .background(.black.opacity(0.6), in: Capsule()).frame(maxHeight: .infinity, alignment: .top).padding(.top, full ? 40 : 10).allowsHitTesting(false)
                }
                panel(full: full)
                    .padding(.leading, full ? max(12, edges.leading) : 4).padding(.trailing, full ? max(12, edges.trailing) : 4)
                    .padding(.top, full ? max(8, edges.top) : 0).padding(.bottom, full ? max(10, edges.bottom) : 0)
                    .frame(width: g.size.width, height: g.size.height)
                // Прямо полоска времени лежит на нижнем крае видео и видна всегда.
                if !full, cinema.canSeek, !locked {
                    Scrubber(time: cinema.time, length: cinema.duration, dragging: $dragging, big: controls) { cinema.seek(to: $0); touched = Date() }
                        .frame(maxHeight: .infinity, alignment: .bottom).offset(y: 11)
                }
            }
            .frame(width: g.size.width, height: g.size.height)
        }
        .foregroundStyle(.white)
        .tint(.white)
        .zIndex(1)
    }

    @ViewBuilder private func panel(full: Bool) -> some View {
        if locked {
            if controls {
                Button { locked = false; touched = Date() } label: {
                    Label("Разблокировать", systemImage: "lock.open.fill").font(.system(size: 15, weight: .semibold)).padding(.horizontal, 16).frame(height: 44).background(.black.opacity(0.6), in: Capsule())
                }
                .buttonStyle(PlayerKey()).frame(maxHeight: .infinity, alignment: .bottom)
            }
        } else if controls {
            ZStack {
                VStack(spacing: 0) { top(full); Spacer(minLength: 0); bottom(full) }
                middle(full)
                if let d = dragging {
                    Text(clock(d)).font(.system(size: 20, weight: .semibold).monospacedDigit()).padding(.horizontal, 12).padding(.vertical, 6)
                        .background(.black.opacity(0.7), in: Capsule()).frame(maxHeight: .infinity, alignment: .bottom).padding(.bottom, 56).allowsHitTesting(false)
                }
            }
            .transition(.opacity)
        }
    }

    private func top(_ full: Bool) -> some View {
        HStack(spacing: 0) {
            key(full ? "arrow.down.right.and.arrow.up.left" : "chevron.down", full ? "Свернуть" : "Закрыть") { if full { resize(full) } else { dismiss() } }
            if full { Text(cinema.video?.title ?? "").font(.system(size: 16, weight: .semibold)).lineLimit(1).padding(.leading, 4) }
            Spacer(minLength: 8)
            RoutePicker(white: true).frame(width: 44, height: 44).accessibilityLabel("Выбрать устройство")
            key(cinema.subtitle >= 0 ? "captions.bubble.fill" : "captions.bubble", "Субтитры") {
                if cinema.subtitles.isEmpty { show("captions.bubble", "Субтитров нет") }
                else if cinema.subtitle >= 0 { cinema.setSubtitle(-1); show("captions.bubble", "Субтитры выключены") }
                else if let s = cinema.subtitles.first { cinema.setSubtitle(s.id); show("captions.bubble.fill", "Субтитры: " + s.name) }
            }
            key("gearshape", "Настройки видео") { menu = true }
        }
    }

    private func middle(_ full: Bool) -> some View {
        HStack(spacing: full ? 56 : 34) {
            key("backward.end.fill", "Предыдущее", 24) { cinema.previous() }
            Button { touched = Date(); cinema.toggle() } label: {
                ZStack {
                    if cinema.isActive && cinema.isBuffering { ProgressView().controlSize(.large).tint(.white) }
                    else { Image(systemName: cinema.isActive ? "pause.fill" : "play.fill").font(.system(size: full ? 40 : 34)) }
                }
                .frame(width: 72, height: 72).background(.black.opacity(0.35), in: Circle())
            }
            .buttonStyle(PlayerKey()).accessibilityLabel(cinema.isActive ? "Пауза" : "Смотреть")
            key("forward.end.fill", "Следующее", 24) { cinema.next() }.disabled(!cinema.hasNext).opacity(cinema.hasNext ? 1 : 0.35)
        }
    }

    private func bottom(_ full: Bool) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                if cinema.canSeek {
                    Text(clock(dragging ?? cinema.time)) + Text(" / " + clock(cinema.duration)).foregroundColor(.white.opacity(0.7))
                }
                if cinema.prefs.speed != 1 { Text(speedText(cinema.prefs.speed)).padding(.horizontal, 6).background(.white.opacity(0.2), in: Capsule()) }
                Spacer(minLength: 0)
                key(full ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right", full ? "Свернуть" : "Во весь экран") { resize(full) }
            }
            .font(.system(size: 13, weight: .medium).monospacedDigit()).padding(.leading, 8)
            if full, cinema.canSeek {
                Scrubber(time: cinema.time, length: cinema.duration, dragging: $dragging, big: true) { cinema.seek(to: $0); touched = Date() }
            }
        }
        .padding(.bottom, full ? 0 : 6)
    }

    /// Стрелки: широкое видео поворачивает экран, вертикальное разворачивается прямо.
    private func resize(_ full: Bool) {
        if tallFull { withAnimation { tallFull = false }; if turn.isWide { turn.toggle() }; return }
        let tall = cinema.size.height > cinema.size.width
        if UIDevice.current.userInterfaceIdiom == .phone, turn.isWide || !tall { turn.toggle() }
        else if !full { withAnimation { tallFull = true } }
    }

    // MARK: Жесты

    private func taps(_ size: CGSize) -> some SwiftUI.Gesture {
        SpatialTapGesture(count: 2).onEnded { leap($0.location.x < size.width / 2) }
        .exclusively(before: SpatialTapGesture().onEnded { t in
            // Пока видна отметка перемотки, каждое касание той же стороны добавляет ещё шаг.
            let back = t.location.x < size.width / 2
            if let j = jump, j.back == back { leap(back); return }
            touched = Date()
            withAnimation(.easeInOut(duration: 0.2)) { controls.toggle() }
        })
    }
    private func leap(_ back: Bool) {
        guard !locked, cinema.canSeek else { return }
        cinema.skip(seconds: back ? -1 : 1)
        let before = jump?.back == back ? jump?.seconds ?? 0 : 0
        jump = (back, before + cinema.prefs.skip, Date())
    }

    /// Удержание пальца ускоряет видео вдвое, пока палец не отпустят.
    private var hold: some SwiftUI.Gesture {
        LongPressGesture(minimumDuration: 0.45, maximumDistance: 12).sequenced(before: DragGesture(minimumDistance: 0))
            .updating($holding) { v, on, _ in if case .second(true, _) = v, !locked, cinema.isActive { on = true } }
    }

    private func drags(_ size: CGSize, _ full: Bool) -> some SwiftUI.Gesture {
        DragGesture(minimumDistance: 18)
            .onChanged { d in
                guard !locked, !holding else { return }
                if gesture == nil {
                    // У краёв экрана жесты принадлежат iOS.
                    if full, d.startLocation.y < 40 || d.startLocation.y > size.height - 40 { return }
                    let middle = d.startLocation.x > size.width * 0.33 && d.startLocation.x < size.width * 0.67
                    if abs(d.translation.width) > abs(d.translation.height) {
                        guard cinema.prefs.gestures, cinema.canSeek else { return }
                        gesture = .seek; startValue = cinema.time
                    } else if !full || middle || !cinema.prefs.gestures { gesture = .pull }
                    else if d.startLocation.x < size.width / 2 { gesture = .light; startValue = Double(UIScreen.main.brightness) }
                    else { gesture = .sound; startValue = Double(cinema.prefs.volume) }
                }
                let up = -Double(d.translation.height / max(size.height, 1))
                switch gesture {
                case .seek:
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
                case .pull, nil: break
                }
            }
            .onEnded { d in
                if gesture == .seek, let to = dragging { cinema.seek(to: to) }
                if gesture == .pull {
                    // Вверх – на весь экран, вниз – свернуть, а из маленького окна закрыть.
                    if d.translation.height < -50, !full { resize(false) }
                    else if d.translation.height > 60 { if full { resize(true) } else { dismiss() } }
                }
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
        HStack(spacing: 8) { Image(systemName: icon); Text(text).monospacedDigit().lineLimit(1) }.font(.system(size: 16, weight: .semibold))
            .padding(.horizontal, 14).padding(.vertical, 9).background(.black.opacity(0.7), in: Capsule())
            .frame(maxHeight: .infinity, alignment: .top).padding(.top, 48).allowsHitTesting(false)
    }
    private func jumpView(_ back: Bool, _ seconds: Int) -> some View {
        GeometryReader { g in
            VStack(spacing: 6) {
                Image(systemName: back ? "backward.fill" : "forward.fill").font(.system(size: 24))
                Text("\(seconds) с").font(.system(size: 14, weight: .semibold).monospacedDigit())
            }
            .frame(width: g.size.width * 0.4, height: g.size.height).background(.white.opacity(0.16))
            .clipShape(Ellipse().scale(x: 1.5, y: 1.6, anchor: back ? .trailing : .leading))
            .frame(maxWidth: .infinity, alignment: back ? .leading : .trailing)
        }
        .allowsHitTesting(false)
    }

    private func key(_ name: String, _ label: String, _ size: CGFloat = 19, _ action: @escaping () -> Void) -> some View {
        Button { touched = Date(); action() } label: { Image(systemName: name).font(.system(size: size, weight: .medium)).frame(width: 44, height: 44) }
            .buttonStyle(PlayerKey()).accessibilityLabel(label)
    }
}

/// Красная полоска времени. Толще, пока её тянут.
struct Scrubber: View {
    let time: Double
    let length: Double
    @Binding var dragging: Double?
    let big: Bool
    let seek: (Double) -> Void

    var body: some View {
        GeometryReader { g in
            let part = length > 0 ? min(max((dragging ?? time) / length, 0), 1) : 0
            let thick: CGFloat = dragging != nil ? 6 : 3
            ZStack(alignment: .leading) {
                Rectangle().fill(.white.opacity(0.3)).frame(height: thick)
                Rectangle().fill(Color.red).frame(width: g.size.width * part, height: thick)
                if big || dragging != nil {
                    let side: CGFloat = dragging != nil ? 18 : 12
                    Circle().fill(Color.red).frame(width: side, height: side).offset(x: min(max(g.size.width * part - side / 2, 0), g.size.width - side))
                }
            }
            .frame(height: g.size.height)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { d in dragging = Self.place(d.location.x, width: g.size.width, length: length) }
                .onEnded { d in dragging = nil; seek(Self.place(d.location.x, width: g.size.width, length: length)) })
        }
        .frame(height: 22)
        .accessibilityElement()
        .accessibilityLabel("Место в видео").accessibilityValue(clock(time))
        .accessibilityAdjustableAction { seek(time + ($0 == .increment ? 15 : -15)) }
    }
    static func place(_ x: CGFloat, width: CGFloat, length: Double) -> Double { min(max(Double(x / max(width, 1)), 0), 1) * length }
}

/// Нижняя шторка с настройками текущего видео.
private struct CinemaMenu: View {
    let lock: () -> Void
    let addFile: () -> Void
    @EnvironmentObject private var cinema: Cinema

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if let list = cinema.video?.variants, cinema.video?.isOnline == true, list.count > 1 {
                        Picker(selection: Binding(get: { cinema.variant?.url ?? "" }, set: { u in if let q = list.first(where: { $0.url == u }) { cinema.setVariant(q) } })) {
                            ForEach(list, id: \.url) { q in Text(q.size > 0 ? "\(q.label), \(sizeText(q.size))" : q.label).tag(q.url) }
                        } label: { Label("Качество", systemImage: "slider.horizontal.3") }
                    }
                    Picker(selection: $cinema.prefs.speed) {
                        ForEach(speeds, id: \.self) { Text($0 == 1 ? "Обычная" : speedText($0)).tag($0) }
                    } label: { Label("Скорость", systemImage: "speedometer") }
                    Picker(selection: Binding(get: { cinema.subtitle }, set: { cinema.setSubtitle($0) })) {
                        Text("Выключены").tag(Int32(-1))
                        ForEach(cinema.subtitles) { Text($0.name).tag($0.id) }
                    } label: { Label("Субтитры", systemImage: "captions.bubble") }
                    Button(action: addFile) { Label("Субтитры из файла", systemImage: "folder") }
                    if cinema.audioTracks.count > 1 {
                        Picker(selection: Binding(get: { cinema.audioTrack }, set: { cinema.setAudio($0) })) {
                            ForEach(cinema.audioTracks) { Text($0.name).tag($0.id) }
                        } label: { Label("Звуковая дорожка", systemImage: "waveform") }
                    }
                }
                Section {
                    Picker(selection: $cinema.prefs.aspect) {
                        Text("Вписать").tag("fit"); Text("Во весь экран").tag("fill"); Text("Растянуть 16:9").tag("16:9"); Text("Растянуть 4:3").tag("4:3")
                    } label: { Label("Размер картинки", systemImage: "aspectratio") }
                    TurnPicker(turn: $cinema.prefs.turn)
                    Toggle(isOn: $cinema.prefs.repeatOne) { Label("Повторять видео", systemImage: "repeat") }
                    Menu {
                        Button("Выключить") { cinema.setSleep(.off) }
                        Button("До конца видео") { cinema.setSleep(.endOfChapter) }
                        ForEach([15, 30, 45, 60, 90, 120], id: \.self) { m in Button("\(m) минут") { cinema.setSleep(.minutes(m)) } }
                    } label: { Label(cinema.sleep == .off ? "Таймер сна" : "Таймер сна включён", systemImage: cinema.sleep == .off ? "moon.zzz" : "moon.zzz.fill") }
                    Button(action: lock) { Label("Заблокировать экран", systemImage: "lock") }
                }
                Section { NavigationLink { VideoSettings(live: true).navigationTitle("Все настройки").navigationBarTitleDisplayMode(.inline) } label: { Label("Все настройки", systemImage: "gearshape") } }
            }
            .sheetTitle("Настройки")
        }
        .tint(.indigo)
        .presentationDetents([.medium, .large])
    }

    private var speeds: [Double] {
        let usual = [0.25, 0.5, 0.75, 1, 1.25, 1.5, 1.75, 2, 3]
        return usual.contains(cinema.prefs.speed) ? usual : (usual + [cinema.prefs.speed]).sorted()
    }
}

/// Страница под видео: название, действия, очередь и рекомендации.
private struct CinemaPage: View {
    @EnvironmentObject private var cinema: Cinema
    @EnvironmentObject private var videos: VideoLibrary
    @StateObject private var feed = VideoFeed()
    @State private var opening: String?

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                if let v = cinema.video {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(v.title).font(.headline).lineLimit(3)
                        Text([v.dateText, v.author, v.isOnline ? v.web?.source ?? "" : v.details].filter { !$0.isEmpty }.joined(separator: " · ")).font(.footnote).foregroundStyle(.secondary).lineLimit(2)
                    }
                    actions(v)
                }
                if !next.isEmpty {
                    HStack {
                        Text("Далее").font(.headline)
                        Spacer()
                        Toggle("Автовоспроизведение", isOn: $cinema.prefs.autoNext).font(.footnote).fixedSize()
                    }
                    ForEach(next.prefix(30)) { VideoRow(video: $0, list: cinema.queue) }
                }
                if cinema.video?.isOnline == true {
                    Text("Рекомендации").font(.headline)
                    if feed.cards.isEmpty {
                        if feed.loading { ProgressView().frame(maxWidth: .infinity).padding() }
                        else if let e = feed.error { Text(e).font(.footnote).foregroundStyle(.secondary) }
                    }
                    ForEach(feed.cards) { card($0) }
                }
            }
            .padding(.horizontal, 14).padding(.top, 18).padding(.bottom, 30)
        }
        .background(Color(.systemBackground))
        .tint(.indigo)
        .task(id: cinema.video?.isOnline == true) {
            if cinema.video?.isOnline == true, feed.cards.isEmpty { await feed.refresh(language: cinema.prefs.webLanguage, only: cinema.prefs.onlyLanguage) }
        }
    }

    private var next: [Video] {
        guard let v = cinema.video, let i = cinema.queue.firstIndex(where: { $0.id == v.id }) else { return [] }
        return Array(cinema.queue[(i + 1)...])
    }

    private func actions(_ v: Video) -> some View {
        let on = videos.video(v.id)?.favorite ?? false
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Button { videos.toggleFavorite(v) } label: { Label(on ? "В избранном" : "В избранное", systemImage: on ? "heart.fill" : "heart") }.buttonStyle(PillKey())
                if v.isOnline, WebVideo.ticket(v, limit: 0) != nil {
                    HStack(spacing: 0) { VideoDownloadButton(video: v, downloads: videos.downloads); Text("Скачать").font(.subheadline.weight(.medium)).padding(.trailing, 6) }
                        .padding(.horizontal, 8).frame(height: 38).background(Color(.secondarySystemFill), in: Capsule())
                }
                if let page = URL(string: v.web?.page ?? ""), page.scheme != nil { ShareLink(item: page) { Label("Поделиться", systemImage: "square.and.arrow.up") }.buttonStyle(PillKey()) }
            }
        }
    }

    private func card(_ c: VideoFeed.Card) -> some View {
        Button { open(c.item) } label: {
            HStack(spacing: 12) {
                ZStack {
                    WideArt(link: c.item.cover, width: 140)
                    if opening == c.id { Color.black.opacity(0.5); ProgressView().tint(.white) }
                }
                .frame(width: 140, height: 140 * 9 / 16).clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                VStack(alignment: .leading, spacing: 3) {
                    Text(c.item.title).font(.subheadline.weight(.medium)).lineLimit(2)
                    Text(c.item.author).lineLimit(1).font(.caption).foregroundStyle(.secondary)
                    Text([c.item.dateText, c.item.duration > 0 ? clock(c.item.duration) : ""].filter { !$0.isEmpty }.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(opening != nil)
    }

    private func open(_ i: WebVideoItem) {
        opening = i.id
        let before = cinema.video?.id
        Task {
            do {
                let found = try await WebVideo.open(i)
                Taste.shared.model.opened(i, videos: found.map(\.id))
                // Пока видео открывалось, могли выбрать другое.
                if let v = found.first, cinema.video?.id == before { Taste.shared.started += 1; cinema.play(v, in: found) }
            } catch { cinema.errorText = "Видео не открылось. Попробуйте другое." }
            opening = nil
        }
    }
}

struct TurnPicker: View {
    @Binding var turn: String
    var body: some View {
        Picker("Поворот экрана", selection: $turn) {
            Text("Как в YouTube: наклон и стрелки").tag("tilt"); Text("Сразу по форме видео").tag("auto")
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
