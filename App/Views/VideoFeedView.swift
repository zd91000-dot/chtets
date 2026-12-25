import SwiftUI

/// Лента рекомендаций: крупные карточки, которые подбираются под зрителя.
struct VideoFeedView: View {
    @ObservedObject var feed: VideoFeed
    @ObservedObject private var taste = Taste.shared
    @EnvironmentObject private var cinema: Cinema
    @State private var opened: WebVideoItem?
    @State private var interests = false

    private var language: String { cinema.prefs.webLanguage }
    private var only: Bool { cinema.prefs.onlyLanguage && !language.isEmpty }

    var body: some View {
        ScrollViewReader { scroll in
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 22) {
                controls.id("top")
                if taste.model.isEmpty { welcome }
                ForEach(feed.cards) { c in
                    card(c).onAppear { if c.id == feed.cards.last?.id { Task { await feed.more(language: language, only: only) } } }
                }
                footer
            }
            .padding(.horizontal).padding(.vertical, 10)
        }
        .onChange(of: feed.index) { _ in withAnimation { scroll.scrollTo("top", anchor: .top) } }
        .onChange(of: feed.cards.first?.id) { _ in withAnimation { scroll.scrollTo("top", anchor: .top) } }
        }
        .refreshable { await feed.refresh(language: language, only: only) }
        .onChange(of: "\(language)|\(only)") { _ in feed.forgetBatches(); reload() }
        // Отдельная задача: уход с вкладки не должен обрывать загрузку на полпути.
        .onAppear {
            if feed.cards.isEmpty, !feed.loading { reload() } else { afterWatching() }
            if ProcessInfo.processInfo.arguments.contains("-videoInterests") { interests = true }
        }
        .onChange(of: opened) { if $0 == nil { afterWatching() } }
        .navigationDestination(isPresented: Binding(get: { opened != nil }, set: { if !$0 { opened = nil } })) {
            if let opened { WebVideoPage(item: opened) }
        }
        .sheet(isPresented: $interests, onDismiss: reload) { NavigationStack { TasteView().sheetTitle("Мои интересы") } }
    }

    private func reload() { Task { await feed.refresh(language: language, only: only) } }
    private func afterWatching() {
        guard cinema.prefs.feedAfterWatch, opened == nil else { return }
        Task { _ = await feed.refreshAfterWatching(language: language, only: only) }
    }

    private var controls: some View {
        HStack(spacing: 8) {
            Button { feed.back() } label: { Image(systemName: "chevron.left").frame(width: 24, height: 22) }
                .disabled(!feed.canGoBack).accessibilityLabel("Прошлая подборка")
            Button { if feed.canGoForward { feed.forward() } else { reload() } } label: { Image(systemName: "chevron.right").frame(width: 24, height: 22) }
                .disabled(feed.loading && !feed.canGoForward).accessibilityLabel(feed.canGoForward ? "Следующая подборка" : "Новая подборка")
            Button(action: reload) { Image(systemName: "arrow.clockwise").frame(width: 24, height: 22) }
                .disabled(feed.loading).accessibilityLabel("Обновить ленту")
            Spacer(minLength: 0)
            LanguageMenu()
            Button { interests = true } label: { Image(systemName: "slider.horizontal.3").frame(width: 24, height: 22) }.accessibilityLabel("Мои интересы")
        }
        .buttonStyle(.bordered)
    }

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
                    if !c.item.dateText.isEmpty { Text(c.item.dateText).font(.caption).foregroundStyle(.secondary) }
                    Text([c.item.author, VideoSource(rawValue: c.item.source)?.title ?? ""].filter { !$0.isEmpty }.joined(separator: ", "))
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    Label(text(c.reason), systemImage: "sparkles").font(.caption).foregroundStyle(.tint).lineLimit(1)
                }
                .contentShape(Rectangle()).onTapGesture { opened = c.item }
                Spacer(minLength: 0)
                WebHeart(item: c.item)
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
                Button("Повторить") { if feed.cards.isEmpty { reload() } else { Task { await feed.more(language: language, only: only) } } }.buttonStyle(.bordered)
            }
            .frame(maxWidth: .infinity)
        } else if feed.finished {
            VStack(spacing: 10) {
                if only {
                    Text("Новое на языке «\(VideoLanguage.title(language))» по вашим темам закончилось.").foregroundStyle(.secondary).multilineTextAlignment(.center)
                    Button("Добавить другие языки") { cinema.prefs.onlyLanguage = false }.buttonStyle(.bordered)
                }
                Button("Обновить ленту", action: reload).buttonStyle(.bordered)
            }
            .frame(maxWidth: .infinity)
        }
    }
}

struct LanguageFields: View {
    @EnvironmentObject private var cinema: Cinema
    var body: some View {
        Picker("Язык видео", selection: $cinema.prefs.webLanguage) {
            Text("Все языки").tag("")
            ForEach(VideoLanguage.all, id: \.code) { Text($0.title).tag($0.code) }
        }
        if !cinema.prefs.webLanguage.isEmpty { Toggle("Только этот язык", isOn: $cinema.prefs.onlyLanguage) }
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
                LanguageFields()
                Toggle("Обновлять ленту после просмотра", isOn: $cinema.prefs.feedAfterWatch)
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
