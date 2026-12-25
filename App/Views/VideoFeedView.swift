import SwiftUI

/// Лента рекомендаций: крупные карточки, которые подбираются под зрителя.
struct VideoFeedView: View {
    @ObservedObject var feed: VideoFeed
    @ObservedObject private var taste = Taste.shared
    @EnvironmentObject private var cinema: Cinema
    @State private var opened: WebVideoItem?
    @State private var interests = false

    private var language: String { cinema.prefs.webLanguage }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 22) {
                if taste.model.isEmpty { welcome } else {
                    Button { interests = true } label: { Label("Мои интересы", systemImage: "slider.horizontal.3") }.buttonStyle(.bordered)
                }
                ForEach(feed.cards) { c in
                    card(c).onAppear { if c.id == feed.cards.last?.id { Task { await feed.more(language: language) } } }
                }
                footer
            }
            .padding(.horizontal).padding(.vertical, 10)
        }
        .refreshable { await feed.refresh(language: language) }
        // Отдельная задача: уход с вкладки не должен обрывать загрузку на полпути.
        .onAppear {
            if feed.cards.isEmpty, !feed.loading { reload() }
            if ProcessInfo.processInfo.arguments.contains("-videoInterests") { interests = true }
        }
        .navigationDestination(isPresented: Binding(get: { opened != nil }, set: { if !$0 { opened = nil } })) {
            if let opened { WebVideoPage(item: opened) }
        }
        .sheet(isPresented: $interests, onDismiss: reload) { NavigationStack { TasteView().sheetTitle("Мои интересы") } }
    }

    private func reload() { Task { await feed.refresh(language: language) } }

    private var welcome: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Что вам интересно?").font(.title3.weight(.semibold))
            Text("Выберите темы, и лента подстроится. Дальше она учится по тому, что вы смотрите.").font(.subheadline).foregroundStyle(.secondary)
            Button("Выбрать темы") { interests = true }.buttonStyle(.borderedProminent)
        }
        .padding().frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func card(_ c: VideoFeed.Card) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Button { opened = c.item } label: {
                Color.clear.aspectRatio(16 / 9, contentMode: .fit)
                    .overlay { GeometryReader { g in WideArt(link: c.item.cover, width: g.size.width) } }
                    .overlay(alignment: .bottomTrailing) {
                        if c.item.duration > 0 {
                            Text(clock(c.item.duration)).font(.caption.monospacedDigit().weight(.medium)).foregroundStyle(.white)
                                .padding(.horizontal, 6).padding(.vertical, 3).background(.black.opacity(0.65), in: RoundedRectangle(cornerRadius: 6)).padding(8)
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous)).contentShape(Rectangle())
            }
            .buttonStyle(.plain).accessibilityLabel(c.item.title)
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(c.item.title).font(.headline).lineLimit(2)
                    Text([c.item.author, c.item.year, VideoSource(rawValue: c.item.source)?.title ?? ""].filter { !$0.isEmpty }.joined(separator: ", "))
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    Label(text(c.reason), systemImage: "sparkles").font(.caption).foregroundStyle(.tint).lineLimit(1)
                }
                .contentShape(Rectangle()).onTapGesture { opened = c.item }
                Spacer(minLength: 0)
                Menu {
                    Button { taste.model.more(c.item) } label: { Label("Больше такого", systemImage: "hand.thumbsup") }
                    Button { taste.model.less(c.item); withAnimation { feed.remove(c.id) } } label: { Label("Не интересно", systemImage: "hand.thumbsdown") }
                    if !c.item.author.isEmpty, c.item.source != VideoSource.nasa.rawValue {
                        Button(role: .destructive) { taste.model.block(c.item.author); withAnimation { feed.removeAuthor(c.item.author) } } label: { Label("Не показывать автора", systemImage: "person.slash") }
                    }
                } label: { Image(systemName: "ellipsis").frame(width: 40, height: 36).contentShape(Rectangle()) }
                .accessibilityLabel("Настроить рекомендации")
            }
        }
    }

    private func text(_ r: TasteModel.Reason) -> String {
        switch r {
        case .author(let a): return "Вам нравится автор: \(a)"
        case .tag(let t): return "Вас интересует: \(t)"
        case .category(let c): return "Ваша тема: \(VideoCategory.find(c)?.title ?? "")"
        case .fresh: return "Попробуйте новое"
        }
    }

    @ViewBuilder private var footer: some View {
        if feed.loading { ProgressView().frame(maxWidth: .infinity).padding() }
        else if let error = feed.error {
            VStack(spacing: 10) {
                Text(error).foregroundStyle(.secondary).multilineTextAlignment(.center)
                Button("Повторить") { if feed.cards.isEmpty { reload() } else { Task { await feed.more(language: language) } } }.buttonStyle(.bordered)
            }
            .frame(maxWidth: .infinity)
        } else if feed.finished {
            Button("Обновить ленту", action: reload).buttonStyle(.bordered).frame(maxWidth: .infinity)
        }
    }
}

struct TasteView: View {
    @ObservedObject private var taste = Taste.shared
    @EnvironmentObject private var cinema: Cinema
    @State private var resetting = false

    var body: some View {
        Form {
            Section {
                ForEach(VideoCategory.all) { c in
                    Button { taste.toggle(c.id) } label: {
                        HStack {
                            Label(c.title, systemImage: c.icon).foregroundStyle(.primary)
                            Spacer()
                            if taste.model.chosen.contains(c.id) { Image(systemName: "checkmark").foregroundStyle(.tint) }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).accessibilityAddTraits(taste.model.chosen.contains(c.id) ? .isSelected : [])
                }
            } header: { Text("Темы") }
            learned("Что лента узнала о ваших темах", "t:")
            learned("Любимые авторы", "a:")
            if !taste.model.blocked.isEmpty {
                Section("Скрытые авторы") {
                    ForEach(taste.model.blocked, id: \.self) { a in
                        HStack { Text(a); Spacer(); Button("Вернуть") { taste.model.blocked.removeAll { $0 == a } }.buttonStyle(.borderless) }
                    }
                }
            }
            Section {
                Picker("Язык видео", selection: $cinema.prefs.webLanguage) { Text("Сначала русский").tag("ru"); Text("Любой").tag("") }
                Toggle("Учитывать, что я смотрю", isOn: $taste.model.learns)
                Button("Сбросить рекомендации", role: .destructive) { resetting = true }
            } footer: { Text("Ваши вкусы хранятся только на этом iPhone. Каталогам отправляются обычные запросы: категория, тема или имя автора.") }
        }
        .confirmationDialog("Забыть темы, авторов и просмотренное в ленте?", isPresented: $resetting, titleVisibility: .visible) {
            Button("Сбросить", role: .destructive) { taste.reset() }
        }
    }

    @ViewBuilder private func learned(_ title: String, _ prefix: String) -> some View {
        let list = taste.model.top(prefix, 10)
        if !list.isEmpty {
            Section(title) {
                ForEach(list, id: \.self) { Text($0) }
                    .onDelete { set in for n in set { taste.model.scores[prefix + list[n]] = nil } }
            }
        }
    }
}
