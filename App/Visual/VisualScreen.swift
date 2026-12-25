import SwiftUI
import UIKit

/// Что сейчас звучит: название, автор и обложка для песни или станции.
@MainActor
final class NowCover: ObservableObject {
    @Published private(set) var image: UIImage?
    private var key = ""

    func update(_ deck: Deck) async {
        if let t = deck.track {
            let link = t.web?.cover ?? ""
            let id = t.id.uuidString
            if let i = deck.music.cover(t) { image = i; key = id; return }
            await load(link, id)
        } else if let s = deck.station { await load(s.icon, s.id) } else { image = nil; key = "" }
    }
    private func load(_ link: String, _ id: String) async {
        guard key != id else { return }
        key = id
        image = nil
        guard let u = URL(string: link), let d = try? await URLSession.shared.data(from: u).0, let i = UIImage(data: d) else { return }
        if key == id { image = i }
    }
}

extension Deck {
    var nowTitle: String { track?.title ?? (onAir.isEmpty ? station?.name ?? "" : onAir) }
    var nowAuthor: String { track?.artistName ?? (onAir.isEmpty ? "Прямой эфир" : station?.name ?? "") }
    /// Меняется с каждой песней, в том числе в эфире.
    var nowKey: String { (track?.id.uuidString ?? station?.id ?? "") + onAir }
}

/// Заставка на весь экран.
struct VisualScreen: View {
    @EnvironmentObject private var deck: Deck
    @EnvironmentObject private var visual: VisualStore
    @EnvironmentObject private var ear: Ear
    @Environment(\.dismiss) private var dismiss
    @StateObject private var now = NowCover()
    @State private var controls = true
    @State private var touched = Date()
    @State private var changed = Date()
    @State private var settings = false
    @State private var showName = false
    private let tick = Timer.publish(every: 1, on: .main, in: .common).autoconnect()
    private static let pinned = ProcessInfo.processInfo.arguments.contains("-visualMenu")

    private var showInfo: Bool { visual.prefs.info == "always" || (visual.prefs.info == "touch" && controls) }

    var body: some View {
        GeometryReader { g in
            ZStack {
                VisualView(ear: ear, prefs: visual.prefs, colors: visual.colors(now.image), cover: now.image)
                Color.clear.contentShape(Rectangle())
                    .gesture(TapGesture(count: 2).onEnded { deck.toggle() }.exclusively(before: TapGesture().onEnded {
                        touched = Date()
                        withAnimation(.easeInOut(duration: 0.25)) { controls.toggle() }
                    }))
                    .simultaneousGesture(DragGesture(minimumDistance: 40).onEnded { d in
                        if abs(d.translation.width) > abs(d.translation.height) { step(d.translation.width < 0 ? 1 : -1) }
                        else if d.translation.height > 90 { dismiss() }
                    })
                    .accessibilityLabel("Заставка \(VisualScene.named(visual.prefs.scene).name)")
                overlay.padding(.top, max(g.safeAreaInsets.top, 16)).padding(.bottom, max(g.safeAreaInsets.bottom, 16))
                    .padding(.horizontal, max(g.safeAreaInsets.leading, 20))
            }
            .ignoresSafeArea()
        }
        .background(Color.black.ignoresSafeArea())
        .foregroundStyle(.white).tint(.white)
        .statusBarHidden(!controls)
        .persistentSystemOverlays(controls ? .automatic : .hidden)
        .preferredColorScheme(.dark)
        .task(id: deck.nowKey + "\(deck.isBuffering)") { await now.update(deck) }
        .onReceive(tick) { _ in
            if controls, !settings, !Self.pinned, Date().timeIntervalSince(touched) > 5 { withAnimation { controls = false } }
            let every = visual.prefs.change
            if every > 0, !settings, Date().timeIntervalSince(changed) >= Double(every) * 60 { changed = Date(); withAnimation { visual.advance() } }
        }
        .onChange(of: deck.nowKey) { _ in if visual.prefs.change == -1, !settings { visual.advance() } }
        .onAppear {
            if visual.prefs.keepAwake { UIApplication.shared.isIdleTimerDisabled = true }
            if ProcessInfo.processInfo.arguments.contains("-visualSettings") { settings = true }
        }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
        .sheet(isPresented: $settings) {
            NavigationStack { VisualSettings().sheetTitle("Заставка") }.tint(.indigo).presentationDetents([.medium, .large])
        }
    }

    private func step(_ d: Int) {
        visual.step(d)
        touched = Date()
        changed = Date()
        withAnimation { showName = true }
        let mine = visual.prefs.scene
        Task {
            try? await Task.sleep(nanoseconds: 1_600_000_000)
            if mine == visual.prefs.scene { withAnimation { showName = false } }
        }
    }

    private var overlay: some View {
        VStack(spacing: 0) {
            if controls { top }
            if visual.prefs.showClock { ClockText().padding(.top, controls ? 8 : 24) }
            if showInfo, visual.prefs.infoPlace == "top" { info.padding(.top, 16) }
            Spacer(minLength: 0)
            if showName, !controls { Text(VisualScene.named(visual.prefs.scene).name).font(.headline).padding(.horizontal, 16).padding(.vertical, 9).background(.black.opacity(0.4), in: Capsule()) }
            if showInfo, visual.prefs.infoPlace == "center" { info }
            Spacer(minLength: 0)
            if showInfo, visual.prefs.infoPlace == "bottom" { info.padding(.bottom, controls ? 14 : 4) }
            if controls { bottom }
        }
    }

    private var info: some View {
        let big = visual.prefs.infoSize == "large", small = visual.prefs.infoSize == "small"
        let titleFont: Font = big ? .title.bold() : small ? .subheadline.weight(.semibold) : .title3.weight(.semibold)
        let side: CGFloat = big ? 84 : small ? 38 : 58
        return HStack(spacing: 14) {
            if visual.prefs.showCover, let i = now.image {
                Image(uiImage: i).resizable().scaledToFill().frame(width: side, height: side).clipShape(RoundedRectangle(cornerRadius: side * 0.16, style: .continuous))
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(deck.nowTitle).font(titleFont).lineLimit(2)
                Text(deck.nowAuthor).font(big ? .title3 : .subheadline).opacity(0.8).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(VisualStore.color(visual.prefs.textColor))
        .shadow(color: .black.opacity(0.75), radius: 6)
        .shadow(color: .black.opacity(0.4), radius: 18)
        .accessibilityElement(children: .combine)
    }

    private var top: some View {
        HStack(spacing: 4) {
            button("xmark", "Закрыть заставку") { dismiss() }
            Spacer()
            button("chevron.left", "Предыдущая заставка") { step(-1) }
            Text(VisualScene.named(visual.prefs.scene).name).font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
            button("chevron.right", "Следующая заставка") { step(1) }
            Spacer()
            RoutePicker().frame(width: 42, height: 44).accessibilityLabel("Выбрать устройство")
            button("paintpalette", "Цвета и настройки заставки") { settings = true }
        }
        .background(.black.opacity(0.35), in: Capsule())
    }

    private var bottom: some View {
        HStack(spacing: 34) {
            button("backward.fill", "Назад", .title2) { deck.previous() }
            Button { touched = Date(); deck.toggle() } label: {
                Group {
                    if deck.isActive && deck.isBuffering { ProgressView().tint(.white) }
                    else { Image(systemName: deck.isActive ? (deck.canSeek ? "pause.fill" : "stop.fill") : "play.fill").font(.title) }
                }
                .frame(width: 64, height: 64).background(.white.opacity(0.18), in: Circle())
            }
            .accessibilityLabel(deck.isActive ? "Пауза" : "Слушать")
            button("forward.fill", "Дальше", .title2) { deck.next() }
        }
        .padding(.horizontal, 26).padding(.vertical, 6).background(.black.opacity(0.35), in: Capsule())
    }

    private func button(_ name: String, _ label: String, _ font: Font = .title3, _ action: @escaping () -> Void) -> some View {
        Button { touched = Date(); action() } label: { Image(systemName: name).font(font).frame(width: 42, height: 44).contentShape(Rectangle()) }.accessibilityLabel(label)
    }
}

private struct ClockText: View {
    var body: some View {
        TimelineView(.everyMinute) { t in
            Text(t.date, format: .dateTime.hour().minute()).font(.system(size: 62, weight: .thin, design: .rounded)).monospacedDigit().shadow(color: .black.opacity(0.6), radius: 8)
        }
    }
}

/// Заставка вместо обложки на экране плеера.
struct VisualCard: View {
    let size: CGFloat
    @EnvironmentObject private var deck: Deck
    @EnvironmentObject private var visual: VisualStore
    @EnvironmentObject private var ear: Ear
    @StateObject private var now = NowCover()

    var body: some View {
        VisualView(ear: ear, prefs: visual.prefs, colors: visual.colors(now.image), cover: now.image)
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: size * 0.08, style: .continuous))
            .task(id: deck.nowKey + "\(deck.isBuffering)") { await now.update(deck) }
    }
}

struct VisualSettings: View {
    @EnvironmentObject private var visual: VisualStore
    @State private var naming = false
    @State private var name = ""

    var body: some View {
        Form {
            Section("Заставка") {
                ScrollViewReader { reader in
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 10) { ForEach(VisualScene.all) { s in tile(s).id(s.id) } }.padding(.vertical, 4)
                    }
                    .onAppear { reader.scrollTo(visual.prefs.scene, anchor: .center) }
                }
                Toggle("Вместо обложки в плеере", isOn: $visual.prefs.onDeck)
                Picker("Менять заставку", selection: $visual.prefs.change) {
                    Text("Нет").tag(0); Text("С каждой песней").tag(-1)
                    ForEach([1, 3, 5, 10, 30], id: \.self) { Text("Раз в \($0) мин").tag($0) }
                }
                if visual.prefs.change != 0 { Toggle("В случайном порядке", isOn: $visual.prefs.shuffle) }
            }
            colors
            Section("Движение") {
                slider("Отклик на звук", $visual.prefs.power, 0.3...2, 1)
                slider("Скорость", $visual.prefs.speed, 0.2...3, 1)
                slider("Яркость", $visual.prefs.light, 0.3...1.5, 1)
                if [0, 4].contains(visual.prefs.scene) {
                    Stepper("Столбиков: \(visual.prefs.bars)", value: $visual.prefs.bars, in: 12...64, step: 4)
                }
                Toggle("Плавность 60 кадров", isOn: $visual.prefs.smooth)
            }
            Section("Что звучит") {
                Picker("Название", selection: $visual.prefs.info) { Text("Всегда").tag("always"); Text("По касанию").tag("touch"); Text("Скрыто").tag("never") }
                if visual.prefs.info != "never" {
                    Picker("Место", selection: $visual.prefs.infoPlace) { Text("Вверху").tag("top"); Text("В центре").tag("center"); Text("Внизу").tag("bottom") }
                    Picker("Размер", selection: $visual.prefs.infoSize) { Text("Мелкий").tag("small"); Text("Обычный").tag("normal"); Text("Крупный").tag("large") }
                    Toggle("Маленькая обложка", isOn: $visual.prefs.showCover)
                    ColorPicker("Цвет надписи", selection: color(\.textColor), supportsOpacity: false)
                }
                Toggle("Часы", isOn: $visual.prefs.showClock)
            }
            Section {
                Picker("Включать саму", selection: $visual.prefs.auto) {
                    Text("Нет").tag(0); Text("Через 15 с").tag(15); Text("Через 30 с").tag(30); Text("Через минуту").tag(60); Text("Через 3 минуты").tag(180)
                }
                Toggle("Не гасить экран", isOn: $visual.prefs.keepAwake)
                Picker("Отклик для интернета", selection: $visual.prefs.listen) {
                    Text("Только по Wi-Fi").tag("wifi"); Text("Всегда").tag("always"); Text("Выключен").tag("never")
                }
            } header: { Text("Удобство") } footer: {
                Text("Чтобы заставка двигалась под радио и песни из интернета, приложение получает их второй раз, и трафик удваивается. Без этого она движется плавно сама. На радио движение может немного расходиться со звуком.")
            }
            Section { Button("Вернуть обычные настройки", role: .destructive) { visual.reset() } }
        }
        .alert("Название палитры", isPresented: $naming) {
            TextField("Моя палитра", text: $name)
            Button("Отмена", role: .cancel) {}
            Button("Сохранить") { visual.savePalette(name) }
        }
    }

    private var colors: some View {
        Section {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    swatch("cover", "Из обложки", nil)
                    ForEach(visual.prefs.saved) { p in
                        swatch(p.id, p.name, p.colors).contextMenu { Button(role: .destructive) { visual.deletePalette(p.id) } label: { Label("Удалить палитру", systemImage: "trash") } }
                    }
                    ForEach(VisualPalette.all) { swatch($0.id, $0.name, $0.colors) }
                }
                .padding(.vertical, 4)
            }
            ForEach(0..<3, id: \.self) { i in
                ColorPicker("Цвет \(i + 1)", selection: Binding(
                    get: { VisualStore.color(shown[i]) }, set: { visual.setCustom(i, VisualStore.hex($0)) }), supportsOpacity: false)
            }
            HStack {
                Button { visual.randomColors() } label: { Label("Случайные", systemImage: "dice") }
                Spacer()
                if visual.palette == "custom" { Button { name = ""; naming = true } label: { Label("Сохранить", systemImage: "square.and.arrow.down") } }
            }
            .buttonStyle(.borderless)
            slider("Оттенок", $visual.prefs.hue, -180...180, 0, unit: "°")
            slider("Насыщенность", $visual.prefs.saturation, 0...2, 1)
            slider("Перелив цветов", $visual.prefs.flow, 0...1, 0)
            ColorPicker("Цвет фона", selection: color(\.back), supportsOpacity: false)
            slider("Сила фона", $visual.prefs.backPower, 0...1, 0)
            Toggle("Свои цвета для каждой заставки", isOn: $visual.prefs.separate)
        } header: { Text("Цвета") } footer: { Text("Чтобы удалить свою палитру, нажмите на неё и удерживайте.") }
    }

    private var shown: [UInt32] {
        let list = visual.palette == "cover" ? visual.prefs.custom : visual.swatches(visual.palette)
        return list.count == 3 ? list : VisualPalette.all[0].colors
    }

    private func color(_ path: WritableKeyPath<VisualPrefs, UInt32>) -> Binding<Color> {
        Binding(get: { VisualStore.color(visual.prefs[keyPath: path]) }, set: { visual.prefs[keyPath: path] = VisualStore.hex($0) })
    }

    private func tile(_ s: VisualScene) -> some View {
        let on: Bool = visual.prefs.scene == s.id
        return Button { visual.prefs.scene = s.id } label: {
            VStack(spacing: 5) {
                Group {
                    if let i = UIImage(named: "scene-\(s.id).jpg") { Image(uiImage: i).resizable().scaledToFill() } else { Color.black }
                }
                .frame(width: 84, height: 112).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(on ? Color.accentColor : Color.clear, lineWidth: 3))
                Text(s.name).font(.caption2).lineLimit(2).multilineTextAlignment(.center).foregroundStyle(on ? Color.accentColor : Color.primary)
                    .frame(width: 84, height: 28, alignment: .top)
            }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func swatch(_ id: String, _ name: String, _ colors: [UInt32]?) -> some View {
        let on: Bool = visual.palette == id
        return Button { visual.palette = id } label: {
            VStack(spacing: 5) {
                ZStack {
                    if let colors { Circle().fill(LinearGradient(colors: colors.map(VisualStore.color), startPoint: .topLeading, endPoint: .bottomTrailing)) }
                    else { Circle().fill(Color(.tertiarySystemFill)); Image(systemName: "photo") }
                }
                .frame(width: 44, height: 44).padding(3)
                .overlay(Circle().strokeBorder(on ? Color.accentColor : Color.clear, lineWidth: 2.5))
                Text(name).font(.caption2).lineLimit(1).frame(width: 62)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Палитра \(name)").accessibilityAddTraits(on ? .isSelected : [])
    }

    private func slider(_ title: String, _ value: Binding<Double>, _ range: ClosedRange<Double>, _ normal: Double, unit: String = "%") -> some View {
        let shown: Int = Int((unit == "%" ? value.wrappedValue * 100 : value.wrappedValue).rounded())
        return VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text("\(title): \(shown)\(unit == "%" ? " %" : unit)")
                Spacer()
                if abs(value.wrappedValue - normal) > 0.01 { Button("Сбросить") { value.wrappedValue = normal }.buttonStyle(.borderless).font(.subheadline) }
            }
            Slider(value: value, in: range).accessibilityLabel(title)
        }
    }
}
