import SwiftUI

struct RadioView: View {
    @EnvironmentObject private var radio: RadioStore
    @EnvironmentObject private var deck: Deck
    @State private var section = 0
    @State private var query = ""
    @State private var genre = ""
    @State private var stations: [Station] = []
    @State private var loading = false
    @State private var end = false
    @State private var error: String?
    @State private var attempt = 0
    @State private var adding = false
    @State private var settings = false

    private let countries = [("RU", "Россия"), ("", "Весь мир"), ("BY", "Беларусь"), ("KZ", "Казахстан"), ("UA", "Украина"), ("AM", "Армения"),
                             ("GE", "Грузия"), ("UZ", "Узбекистан"), ("DE", "Германия"), ("FR", "Франция"), ("IT", "Италия"), ("ES", "Испания"),
                             ("GB", "Великобритания"), ("US", "США"), ("TR", "Турция"), ("IL", "Израиль")]
    private let genres = [("", "Все"), ("pop", "Поп"), ("rock", "Рок"), ("news", "Новости"), ("dance", "Танцы"), ("jazz", "Джаз"),
                          ("classical", "Классика"), ("chanson", "Шансон"), ("80s", "80-е"), ("90s", "90-е"), ("lounge", "Лаунж"),
                          ("chillout", "Чилаут"), ("electronic", "Электроника"), ("metal", "Метал"), ("hip hop", "Хип-хоп"), ("talk", "Разговоры")]

    private struct Filter: Equatable { let query, country, genre, order: String; let bitrate, attempt: Int }
    private var filter: Filter {
        Filter(query: query, country: deck.prefs.radioCountry, genre: genre, order: deck.prefs.radioOrder,
               bitrate: deck.prefs.radioMinBitrate, attempt: attempt)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("Раздел", selection: $section) { Text("Станции").tag(0); Text("Избранное").tag(1); Text("Недавние").tag(2) }
                    .pickerStyle(.segmented).padding(.horizontal).padding(.vertical, 8)
                switch section {
                case 1: favorites
                case 2: saved(radio.recent, "Здесь появятся станции, которые вы слушали.")
                default: catalog
                }
            }
            .navigationTitle("Радио")
            .searchable(text: $query, prompt: "Название станции")
            .toolbar { toolbar }
            .safeAreaInset(edge: .bottom) { NowBar() }
        }
        .task(id: filter) { await reload() }
        .onChange(of: query) { q in if !q.isEmpty { section = 0 } }
        .onAppear { if stations.isEmpty, !radio.favorites.isEmpty { section = 1 } }
        .sheet(isPresented: $adding) { AddStation { radio.toggle($0); section = 1 } }
        .sheet(isPresented: $settings) { NavigationStack { MediaSettings(isRadio: true).sheetTitle("Настройки радио") } }
    }

    private var catalog: some View {
        List {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack {
                    ForEach(genres, id: \.0) { g in
                        Button(g.1) { genre = g.0 }.buttonStyle(.bordered).tint(genre == g.0 ? .accentColor : .secondary)
                    }
                }
            }
            .listRowSeparator(.hidden)
            ForEach(stations) { row($0) }
            if loading { ProgressView().frame(maxWidth: .infinity).listRowSeparator(.hidden) }
            else if let error {
                VStack(spacing: 10) {
                    Text(error).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    Button("Повторить") { attempt += 1 }.buttonStyle(.bordered)
                }
                .frame(maxWidth: .infinity).listRowSeparator(.hidden)
            } else if stations.isEmpty { Text("Станции не найдены. Попробуйте страну «Весь мир».").foregroundStyle(.secondary).listRowSeparator(.hidden) }
            else if !end { Button("Показать ещё") { Task { await more() } }.frame(maxWidth: .infinity).listRowSeparator(.hidden) }
        }
        .listStyle(.plain)
    }

    private var favorites: some View {
        List {
            ForEach(radio.favorites) { row($0) }
                .onMove { radio.favorites.move(fromOffsets: $0, toOffset: $1) }
                .onDelete { radio.favorites.remove(atOffsets: $0) }
            if radio.favorites.isEmpty {
                Text("Нажмите на сердечко рядом со станцией, и она появится здесь. Свою ссылку можно добавить через плюс.").foregroundStyle(.secondary).listRowSeparator(.hidden)
            }
        }
        .listStyle(.plain)
    }

    private func saved(_ list: [Station], _ hint: String) -> some View {
        List {
            ForEach(list) { row($0) }
            if list.isEmpty { Text(hint).foregroundStyle(.secondary).listRowSeparator(.hidden) }
        }
        .listStyle(.plain)
    }

    private func row(_ s: Station) -> some View {
        HStack(spacing: 12) {
            Button { deck.play(s) } label: {
                HStack(spacing: 12) {
                    StationArt(station: s, size: 46)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(s.name).lineLimit(1).foregroundStyle(deck.station?.id == s.id ? Color.accentColor : .primary)
                        Text(s.details).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    if deck.station?.id == s.id, deck.isActive { Image(systemName: "speaker.wave.2.fill").foregroundStyle(.tint) }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Button { radio.toggle(s) } label: { Image(systemName: radio.isFavorite(s) ? "heart.fill" : "heart").frame(width: 40, height: 44) }
                .buttonStyle(.borderless)
                .accessibilityLabel(radio.isFavorite(s) ? "Убрать из избранного" : "В избранное")
        }
    }

    private func reload() async {
        loading = true
        error = nil
        try? await Task.sleep(nanoseconds: 350_000_000)
        if Task.isCancelled { return }
        stations = []
        end = false
        await load(offset: 0)
    }

    private func more() async { loading = true; await load(offset: stations.count) }

    private func load(offset: Int) async {
        let f = filter
        do {
            let new = try await RadioCatalog.search(name: f.query, country: f.country, tag: f.genre, order: f.order, minBitrate: f.bitrate, offset: offset)
            guard f == filter, !Task.isCancelled else { return }
            let known = Set(stations.map(\.id))
            let fresh = new.filter { !known.contains($0.id) }
            stations += fresh
            end = fresh.isEmpty
        } catch {
            if Task.isCancelled || f != filter { return }
            self.error = "Каталог станций недоступен. Проверьте интернет."
        }
        loading = false
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Button { settings = true } label: { Image(systemName: "gearshape") }.accessibilityLabel("Настройки радио")
        }
        ToolbarItemGroup(placement: .topBarTrailing) {
            Menu {
                Picker("Страна", selection: $deck.prefs.radioCountry) { ForEach(countries, id: \.0) { Text($0.1).tag($0.0) } }.pickerStyle(.menu)
                Picker("Качество", selection: $deck.prefs.radioMinBitrate) {
                    Text("Любое").tag(0); Text("От 128 кбит/с").tag(128); Text("От 192 кбит/с").tag(192); Text("От 320 кбит/с").tag(320)
                }.pickerStyle(.menu)
                Picker("Порядок", selection: $deck.prefs.radioOrder) {
                    Text("Популярные").tag("clickcount"); Text("По оценкам").tag("votes"); Text("По качеству").tag("bitrate"); Text("По названию").tag("name")
                }.pickerStyle(.menu)
            } label: { Image(systemName: "line.3.horizontal.decrease.circle") }.accessibilityLabel("Фильтры")
            Button { adding = true } label: { Image(systemName: "plus") }.accessibilityLabel("Добавить свою станцию")
        }
    }
}

struct AddStation: View {
    let add: (Station) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var link = ""
    @State private var busy = false

    private var valid: Bool { URL(string: link.trimmingCharacters(in: .whitespaces))?.scheme?.lowercased().hasPrefix("http") == true }

    var body: some View {
        NavigationStack {
            Form {
                TextField("Название", text: $name)
                Section {
                    TextField("https://…", text: $link).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                } footer: { Text("Адрес потока или файла .m3u, .pls, .m3u8.") }
            }
            .navigationTitle("Своя станция").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Добавить") {
                        busy = true
                        Task {
                            let url = await RadioCatalog.resolve(link.trimmingCharacters(in: .whitespaces))
                            add(Station(id: UUID().uuidString, name: name.isEmpty ? (URL(string: url)?.host ?? "Станция") : name, url: url))
                            dismiss()
                        }
                    }
                    .disabled(!valid || busy)
                }
            }
        }
        .presentationDetents([.medium])
    }
}
