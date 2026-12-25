import SwiftUI
import UniformTypeIdentifiers

struct LibraryView: View {
    @EnvironmentObject private var library: Library
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var player: Player
    @EnvironmentObject private var router: Router

    private enum Sheet: Identifiable { case settings, paste, apple, edit(BookMeta)
        var id: String {
            switch self {
            case .settings: return "settings"
            case .paste: return "paste"
            case .apple: return "apple"
            case .edit(let b): return b.id.uuidString
            }
        }
    }

    @State private var query = ""
    @State private var picking = false
    @State private var pickFolder = false
    @State private var sheet: Sheet?
    @State private var toDelete: BookMeta?

    @State private var selecting = false
    @State private var picked: Set<UUID> = []
    @State private var deletePicked = false

    private var filter: BookFilter { BookFilter(settings.prefs.bookFilter) }

    /// Поиск идёт по всей библиотеке, какая бы полка ни была открыта.
    private var shown: [BookMeta] {
        let list = query.isEmpty ? library.books.filter(filter.contains) : library.books.filter {
            $0.title.localizedCaseInsensitiveContains(query) || $0.author.localizedCaseInsensitiveContains(query)
        }
        return (BookSort(rawValue: settings.prefs.sort) ?? .recent).arrange(list, reversed: settings.prefs.sortReversed)
    }

    private var groups: [BookGroup] {
        var mode = settings.prefs.bookGroups
        // На одной полке делить по полкам нечего.
        if mode == "shelf", query.isEmpty, case .shelf = filter { mode = "none" }
        return BookGroup.make(shown, by: mode)
    }

    private var current: BookMeta? {
        library.books.filter { $0.lastOpened != nil && $0.shelf == .reading }.max { $0.lastOpened! < $1.lastOpened! }
    }
    private var showsCurrent: Bool { query.isEmpty && !selecting && (filter == .all || filter == .shelf(.reading)) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    if let s = library.importing { importCard(s) }
                    if showsCurrent, let b = current { continueCard(b) }
                    if library.books.isEmpty { emptyState } else {
                        if query.isEmpty { chips }
                        if shown.isEmpty { nothing }
                        books
                    }
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 24)
            }
            .navigationTitle(selecting ? (picked.isEmpty ? "Выберите книги" : "Выбрано: \(picked.count)") : "Библиотека")
            .searchable(text: $query, prompt: "Название или автор")
            .toolbar { toolbar }
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 6) {
                    if let u = library.undo { undoBar(u) }
                    if selecting { pickedBar } else { NowBar() }
                }
                .animation(.easeOut(duration: 0.2), value: library.undo)
            }
        }
        .fileImporter(isPresented: $picking, allowedContentTypes: pickFolder ? [.folder] : [.item],
                      allowsMultipleSelection: !pickFolder) { result in
            switch result {
            case .success(let urls): library.importFiles(urls)
            case .failure(let e): library.message = e.localizedDescription
            }
        }
        .sheet(item: $sheet) { s in
            switch s {
            case .settings: SettingsView()
            case .paste: PasteView()
            case .apple: AppleBooksHelp()
            case .edit(let b): EditView(book: b)
            }
        }
        .alert("Библиотека", isPresented: Binding(get: { library.message != nil }, set: { if !$0 { library.message = nil } })) {
            Button("Понятно", role: .cancel) {}
        } message: { Text(library.message ?? "") }
        .confirmationDialog("Удалить книгу «\(toDelete?.title ?? "")»?", isPresented: Binding(get: { toDelete != nil }, set: { if !$0 { toDelete = nil } }),
                            titleVisibility: .visible, presenting: toDelete) { b in
            Button("Удалить", role: .destructive) { player.close(ifBook: b.id); library.delete(b.id) }
        } message: { _ in Text("Прогресс и закладки тоже удалятся.") }
        .confirmationDialog("Удалить выбранные книги: \(picked.count)?", isPresented: $deletePicked, titleVisibility: .visible) {
            Button("Удалить", role: .destructive) {
                for id in picked { player.close(ifBook: id); library.delete(id) }
                endSelecting()
            }
        } message: { Text("Прогресс и закладки тоже удалятся.") }
        .onAppear {
            if ProcessInfo.processInfo.arguments.contains(where: { $0.hasPrefix("-shelves") }) { showDemo() }
            // Аргумент нужен для снимков экрана при автоматической сборке.
            if ProcessInfo.processInfo.arguments.contains("-openReader"), let b = library.books.first { open(b) }
        }
    }

    private func open(_ b: BookMeta) {
        player.open(b)
        if player.book?.id == b.id { router.reader = true } else { library.message = player.errorText }
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            if selecting {
                Button(picked.count == shown.count ? "Снять все" : "Выбрать все") {
                    picked = picked.count == shown.count ? [] : Set(shown.map(\.id))
                }
            } else {
                Button { sheet = .settings } label: { Image(systemName: "gearshape") }.accessibilityLabel("Настройки")
            }
        }
        ToolbarItemGroup(placement: .topBarTrailing) {
            if selecting { Button("Готово") { endSelecting() }.fontWeight(.semibold) } else { viewMenu; addMenu }
        }
    }

    private var viewMenu: some View {
        Menu {
            Picker("Порядок", selection: $settings.prefs.sort) {
                ForEach(BookSort.allCases) { Text($0.title).tag($0.rawValue) }
            }
            .pickerStyle(.inline)
            Toggle("В обратном порядке", isOn: $settings.prefs.sortReversed)
            Picker(selection: $settings.prefs.bookGroups) {
                Text("По полкам").tag("shelf"); Text("По авторам").tag("author"); Text("Не разделять").tag("none")
            } label: { Label("Разделы", systemImage: "square.stack") }
            .pickerStyle(.menu)
            Picker(selection: $settings.prefs.bookList) {
                Label("Обложки", systemImage: "square.grid.2x2").tag(false)
                Label("Список", systemImage: "list.bullet").tag(true)
            } label: { Label("Вид", systemImage: "eye") }
            .pickerStyle(.menu)
            Button { startSelecting() } label: { Label("Выбрать несколько", systemImage: "checkmark.circle") }.disabled(library.books.isEmpty)
        } label: { Image(systemName: "arrow.up.arrow.down") }.accessibilityLabel("Порядок и вид")
    }

    private var addMenu: some View {
            Menu {
                Button { pickFolder = false; picking = true } label: { Label("Выбрать файлы", systemImage: "doc") }
                Button { pickFolder = true; picking = true } label: { Label("Добавить папку", systemImage: "folder") }
                Button { sheet = .apple } label: { Label("Из Apple Books", systemImage: "book") }
                Button { sheet = .paste } label: { Label("Вставить текст", systemImage: "doc.on.clipboard") }
            } label: { Image(systemName: "plus") }.accessibilityLabel("Добавить книгу")
    }

    private func importCard(_ s: Library.ImportState) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Добавляю книгу \(s.index) из \(s.total)").font(.subheadline.weight(.semibold))
                Spacer()
                Button("Отменить") { library.cancelImport() }.font(.subheadline)
            }
            Text(s.name).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            if s.fraction > 0 { ProgressView(value: s.fraction) } else { ProgressView().frame(maxWidth: .infinity) }
        }
        .padding(14)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func continueCard(_ b: BookMeta) -> some View {
        Button { open(b); player.play() } label: {
            HStack(spacing: 16) {
                CoverView(book: b).frame(width: 78)
                VStack(alignment: .leading, spacing: 5) {
                    Text(b.title).font(.headline).lineLimit(2)
                    if b.chapterTitles.indices.contains(b.position.chapter) {
                        Text(b.chapterTitles[b.position.chapter]).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                    }
                    ProgressView(value: b.progress).padding(.top, 4)
                    Label("Продолжить, \(Int(b.progress * 100))%", systemImage: "play.fill")
                        .font(.subheadline.weight(.semibold)).foregroundStyle(.tint).padding(.top, 2)
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .padding(14)
            .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    // MARK: Полки

    private var chips: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(BookFilter.list) { f in
                        let count = library.books.filter(f.contains).count
                        // Отложенные и избранное появляются, когда в них что-то есть.
                        if count > 0 || f == filter || (f != .shelf(.later) && f != .favorite) { chip(f, count) }
                    }
                }
                .padding(.horizontal, 18)
            }
            .padding(.horizontal, -18)
            .onAppear { proxy.scrollTo(filter.id) }
        }
    }

    private func chip(_ f: BookFilter, _ count: Int) -> some View {
        let on = f == filter
        return Button {
            withAnimation(.easeOut(duration: 0.2)) { settings.prefs.bookFilter = f.id }
            picked = []
        } label: {
            HStack(spacing: 6) {
                Text(f.title).fontWeight(.semibold)
                Text("\(count)").monospacedDigit().opacity(0.65)
            }
            .font(.subheadline)
            .foregroundStyle(on ? Color.white : Color.primary)
            .padding(.horizontal, 14)
            .frame(height: 38)
            .background(on ? Color.indigo : Color(.secondarySystemBackground), in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .id(f.id)
        .accessibilityLabel("\(f.title), книг: \(count)")
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private var nothing: some View {
        var text = "Ничего не найдено"
        if query.isEmpty {
            if case .shelf(let s) = filter { text = s.empty } else { text = "Нажмите «…» у книги и выберите «В избранное»." }
        }
        return Text(text).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: .infinity).padding(.top, 50)
    }

    @ViewBuilder private var books: some View {
        if settings.prefs.bookList {
            LazyVStack(alignment: .leading, spacing: 14) {
                ForEach(groups) { g in Section { ForEach(g.books) { row($0) } } header: { header(g) } }
            }
        } else {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 104, maximum: 180), spacing: 18, alignment: .top)], alignment: .leading, spacing: 22) {
                ForEach(groups) { g in Section { ForEach(g.books) { cell($0) } } header: { header(g) } }
            }
        }
    }

    @ViewBuilder private func header(_ g: BookGroup) -> some View {
        if !g.title.isEmpty {
            HStack(spacing: 8) {
                Text(g.title).font(.title3.weight(.bold))
                Text("\(g.books.count)").font(.subheadline).foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
        }
    }

    // MARK: Книга

    private func cell(_ b: BookMeta) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Button { tap(b) } label: {
                VStack(alignment: .leading, spacing: 5) {
                    cover(b)
                    Text(b.title).font(.footnote.weight(.semibold)).lineLimit(2).multilineTextAlignment(.leading)
                }
            }
            .buttonStyle(.plain)
            HStack(spacing: 0) {
                Text(status(b)).font(.caption2).foregroundStyle(.secondary).lineLimit(2)
                Spacer(minLength: 2)
                if !selecting { more(b) }
            }
        }
        .contextMenu { if !selecting { actions(b) } }
    }

    private func row(_ b: BookMeta) -> some View {
        HStack(spacing: 14) {
            Button { tap(b) } label: {
                HStack(spacing: 14) {
                    cover(b).frame(width: 58)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(b.title).font(.subheadline.weight(.semibold)).lineLimit(2)
                        if !b.author.isEmpty { Text(b.author).font(.footnote).foregroundStyle(.secondary).lineLimit(1) }
                        Text(status(b)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    .multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if !selecting { more(b) }
        }
        .contextMenu { if !selecting { actions(b) } }
    }

    private func cover(_ b: BookMeta) -> some View {
        let shelf = b.shelf, small = settings.prefs.bookList
        return CoverView(book: b)
            .overlay(alignment: .bottom) {
                if shelf == .reading || shelf == .later, b.progress > 0.001 {
                    GeometryReader { g in
                        ZStack(alignment: .leading) {
                            Rectangle().fill(.black.opacity(0.45))
                            Rectangle().fill(.tint).frame(width: g.size.width * b.progress)
                        }
                    }
                    .frame(height: 5)
                    .clipShape(RoundedRectangle(cornerRadius: 2.5))
                    .padding(small ? 4 : 7)
                }
            }
            .overlay(alignment: .topTrailing) {
                if selecting {
                    badge(picked.contains(b.id) ? "checkmark.circle.fill" : "circle", picked.contains(b.id) ? .indigo : .black.opacity(0.35), small)
                } else if shelf == .done { badge("checkmark.circle.fill", .green, small) }
                else if shelf == .later { badge("clock.fill", .orange, small) }
            }
            .overlay(alignment: .topLeading) { if b.isFavorite, !small { badge("heart.circle.fill", .pink, small) } }
            .opacity(selecting && !picked.contains(b.id) ? 0.7 : 1)
    }

    private func badge(_ icon: String, _ color: Color, _ small: Bool) -> some View {
        Image(systemName: icon).symbolRenderingMode(.palette).foregroundStyle(.white, color)
            .font(small ? .body : .title2).shadow(color: .black.opacity(0.3), radius: 2)
            .padding(small ? 3 : 6)
    }

    private func status(_ b: BookMeta) -> String {
        let full = Double(b.totalLength) / 15 / max(0.1, settings.prefs.speed)
        let percent = "\(Int(b.progress * 100))%"
        switch b.shelf {
        case .done:
            guard let d = b.finishedAt else { return "Прослушана" }
            return "Прослушана " + d.formatted(.dateTime.day().month(.abbreviated).year().locale(Locale(identifier: "ru")))
        case .reading: return "\(percent), ещё \(timeText(full * (1 - b.progress)))"
        case .new: return "\(b.format), \(timeText(full))"
        case .later: return b.progress > 0.001 ? "Отложена, \(percent)" : "Отложена"
        }
    }

    private func more(_ b: BookMeta) -> some View {
        Menu { actions(b) } label: {
            Image(systemName: "ellipsis").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                .frame(width: 34, height: 34).contentShape(Rectangle())
        }
        .accessibilityLabel("Действия с книгой «\(b.title)»")
    }

    @ViewBuilder private func actions(_ b: BookMeta) -> some View {
        if b.shelf != .done { Button { open(b); player.play() } label: { Label("Слушать", systemImage: "play") } }
        if b.shelf == .done || b.progress > 0.001 {
            Button { player.restart(b); if player.book?.id == b.id { router.reader = true } } label: { Label("Слушать с начала", systemImage: "arrow.counterclockwise") }
        }
        Section {
            ForEach([BookShelf.done, .reading, .later, .new].filter { $0 != b.shelf }) { s in
                Button { withAnimation { library.mark([b.id], s) } } label: { Label(s.action, systemImage: s.icon) }
            }
        }
        Section {
            Button { library.setFavorite([b.id], !b.isFavorite) } label: {
                Label(b.isFavorite ? "Убрать из избранного" : "В избранное", systemImage: b.isFavorite ? "heart.slash" : "heart")
            }
            Button { sheet = .edit(b) } label: { Label("Изменить название", systemImage: "pencil") }
            Button { startSelecting(); picked = [b.id] } label: { Label("Выбрать несколько", systemImage: "checkmark.circle") }
            Button(role: .destructive) { toDelete = b } label: { Label("Удалить", systemImage: "trash") }
        }
    }

    // MARK: Выбор нескольких

    private func tap(_ b: BookMeta) {
        guard selecting else { return open(b) }
        if picked.remove(b.id) == nil { picked.insert(b.id) }
    }
    private func startSelecting() { picked = []; withAnimation { selecting = true } }
    private func endSelecting() { withAnimation { selecting = false }; picked = [] }

    private var pickedBar: some View {
        HStack(spacing: 10) {
            Menu {
                ForEach([BookShelf.new, .later, .reading, .done]) { s in
                    Button { library.mark(picked, s); endSelecting() } label: { Label(s.title, systemImage: s.icon) }
                }
            } label: { Label("Перенести", systemImage: "books.vertical").frame(maxWidth: .infinity, minHeight: 30) }
            .buttonStyle(.borderedProminent)
            Button {
                let all = library.books.filter { picked.contains($0.id) }.allSatisfy(\.isFavorite)
                library.setFavorite(picked, !all)
                endSelecting()
            } label: { Image(systemName: "heart").frame(width: 30, height: 30) }
            .buttonStyle(.bordered).accessibilityLabel("Избранное")
            Button(role: .destructive) { deletePicked = true } label: { Image(systemName: "trash").frame(width: 30, height: 30) }
                .buttonStyle(.bordered).accessibilityLabel("Удалить")
        }
        .disabled(picked.isEmpty)
        .padding(12)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .padding(.horizontal, 12)
        .padding(.bottom, 4)
    }

    private func undoBar(_ u: Library.Undo) -> some View {
        HStack {
            Text(u.text).font(.subheadline).lineLimit(1)
            Spacer(minLength: 8)
            Button("Отменить") { withAnimation { library.undoMark() } }.font(.subheadline.weight(.semibold))
        }
        .padding(.horizontal, 16)
        .frame(height: 46)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .padding(.horizontal, 12)
        .task(id: u.id) {
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            if !Task.isCancelled { library.forgetUndo(u.id) }
        }
    }

    /// Книги для снимков экрана при автоматической сборке.
    private func showDemo() {
        let demo: [(String, String, BookShelf, Double, Int)] = [
            ("Мёртвые души", "Николай Гоголь", .reading, 0.62, 9000), ("Белые ночи", "Фёдор Достоевский", .reading, 0.18, 3000),
            ("Капитанская дочка", "Александр Пушкин", .new, 0, 5000), ("Палата № 6", "Антон Чехов", .new, 0, 2500),
            ("Герой нашего времени", "Михаил Лермонтов", .done, 0.4, 6000), ("Отцы и дети", "Иван Тургенев", .later, 0.1, 8000)
        ]
        for (title, author, shelf, part, size) in demo {
            let text = String(repeating: "Проба текста. ", count: size)
            guard let b = try? library.add(ParsedBook(title: title, author: author, language: "ru", chapters: [Chapter(title: "Глава 1", paragraphs: [text])]), format: "FB2") else { continue }
            library.setPosition(Position(chapter: 0, sentence: 0, fraction: part), for: b.id)
            library.markOpened(b.id)
            library.mark([b.id], shelf)
            if title == "Белые ночи" { library.setFavorite([b.id], true) }
        }
        if ProcessInfo.processInfo.arguments.contains("-shelvesList") {
            settings.prefs.bookList = true
            startSelecting()
            picked = Set(library.books.prefix(2).map(\.id))
        }
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            Image(systemName: "headphones").font(.system(size: 48)).foregroundStyle(.tint)
            Text("Добавьте первую книгу").font(.title3.weight(.semibold))
            Text("EPUB, FB2, PDF, MOBI, AZW3, DOCX, ODT, RTF, HTML или TXT").font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
            Button("Выбрать файлы") { pickFolder = false; picking = true }.buttonStyle(.borderedProminent).controlSize(.large)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 80)
    }
}

struct PasteView: View {
    @EnvironmentObject private var library: Library
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var text = ""

    var body: some View {
        NavigationStack {
            Form {
                TextField("Название", text: $title)
                Section("Текст") { TextEditor(text: $text).frame(minHeight: 280) }
            }
            .navigationTitle("Свой текст")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Добавить") { library.addText(title: title, text: text); dismiss() }
                        .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
}

struct EditView: View {
    let book: BookMeta
    @EnvironmentObject private var library: Library
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var author = ""

    var body: some View {
        NavigationStack {
            Form {
                TextField("Название", text: $title)
                TextField("Автор", text: $author)
            }
            .navigationTitle("О книге")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Сохранить") { library.rename(book.id, title: title, author: author); dismiss() }.disabled(title.isEmpty)
                }
            }
            .onAppear { title = book.title; author = book.author }
        }
        .presentationDetents([.medium])
    }
}

struct AppleBooksHelp: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section("Как передать книгу") {
                    Label("Откройте приложение «Книги» и найдите книгу в медиатеке.", systemImage: "1.circle")
                    Label("Нажмите «…» под обложкой и выберите «Поделиться».", systemImage: "2.circle")
                    Label("Выберите «Тембр». Если его нет, нажмите «Сохранить в Файлы» и добавьте файл через плюс.", systemImage: "3.circle")
                }
                Section {
                    Button("Открыть «Книги»") { if let u = URL(string: "ibooks://") { UIApplication.shared.open(u) } }
                } footer: {
                    Text("iOS не даёт другим приложениям читать медиатеку «Книг» напрямую, поэтому книги передаются по одной. Купленные в Apple Books книги защищены DRM и слушаются только там. Для них «Поделиться» отправляет ссылку, а не файл.")
                }
            }
            .navigationTitle("Из Apple Books")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Готово") { dismiss() } } }
        }
    }
}
