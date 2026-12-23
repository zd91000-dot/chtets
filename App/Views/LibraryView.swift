import SwiftUI
import UniformTypeIdentifiers

struct LibraryView: View {
    @EnvironmentObject private var library: Library
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var player: Player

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
    @State private var reading = false
    @State private var toDelete: BookMeta?

    private var shown: [BookMeta] {
        let list = query.isEmpty ? library.books : library.books.filter {
            $0.title.localizedCaseInsensitiveContains(query) || $0.author.localizedCaseInsensitiveContains(query)
        }
        switch settings.prefs.sort {
        case "title": return list.sorted { $0.title.localizedCompare($1.title) == .orderedAscending }
        case "author": return list.sorted { $0.author.localizedCompare($1.author) == .orderedAscending }
        case "added": return list.sorted { $0.added > $1.added }
        default: return list.sorted { ($0.lastOpened ?? $0.added) > ($1.lastOpened ?? $1.added) }
        }
    }

    private var current: BookMeta? {
        library.books.filter { $0.lastOpened != nil && $0.progress < 0.995 }.max { $0.lastOpened! < $1.lastOpened! }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    if let s = library.importing { importCard(s) }
                    if query.isEmpty, let b = current { continueCard(b) }
                    if library.books.isEmpty { emptyState }
                    else if shown.isEmpty { Text("Ничего не найдено").foregroundStyle(.secondary).frame(maxWidth: .infinity).padding(.top, 60) }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 104, maximum: 180), spacing: 18, alignment: .top)], spacing: 24) {
                        ForEach(shown) { cell($0) }
                    }
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 24)
            }
            .navigationTitle("Библиотека")
            .searchable(text: $query, prompt: "Название или автор")
            .toolbar { toolbar }
            .safeAreaInset(edge: .bottom) { MiniPlayer { reading = true } }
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
        .fullScreenCover(isPresented: $reading) { ReaderView() }
        .alert("Импорт", isPresented: Binding(get: { library.message != nil }, set: { if !$0 { library.message = nil } })) {
            Button("Понятно", role: .cancel) {}
        } message: { Text(library.message ?? "") }
        .confirmationDialog("Удалить книгу «\(toDelete?.title ?? "")»?", isPresented: Binding(get: { toDelete != nil }, set: { if !$0 { toDelete = nil } }),
                            titleVisibility: .visible, presenting: toDelete) { b in
            Button("Удалить", role: .destructive) { player.close(ifBook: b.id); library.delete(b.id) }
        } message: { _ in Text("Прогресс и закладки тоже удалятся.") }
        .onAppear {
            // Аргумент нужен для снимков экрана при автоматической сборке.
            if ProcessInfo.processInfo.arguments.contains("-openReader"), let b = library.books.first { open(b) }
        }
    }

    private func open(_ b: BookMeta) {
        player.open(b)
        if player.book?.id == b.id { reading = true } else { library.message = player.errorText }
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Button { sheet = .settings } label: { Image(systemName: "gearshape") }.accessibilityLabel("Настройки")
        }
        ToolbarItemGroup(placement: .topBarTrailing) {
            Menu {
                Picker("Сортировка", selection: $settings.prefs.sort) {
                    Text("Недавние").tag("recent")
                    Text("По дате добавления").tag("added")
                    Text("По названию").tag("title")
                    Text("По автору").tag("author")
                }
            } label: { Image(systemName: "arrow.up.arrow.down") }.accessibilityLabel("Сортировка")
            Menu {
                Button { pickFolder = false; picking = true } label: { Label("Выбрать файлы", systemImage: "doc") }
                Button { pickFolder = true; picking = true } label: { Label("Добавить папку", systemImage: "folder") }
                Button { sheet = .apple } label: { Label("Из Apple Books", systemImage: "book") }
                Button { sheet = .paste } label: { Label("Вставить текст", systemImage: "doc.on.clipboard") }
            } label: { Image(systemName: "plus") }.accessibilityLabel("Добавить книгу")
        }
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

    private func cell(_ b: BookMeta) -> some View {
        Button { open(b) } label: {
            VStack(alignment: .leading, spacing: 5) {
                CoverView(book: b)
                Text(b.title).font(.footnote.weight(.semibold)).lineLimit(2).multilineTextAlignment(.leading)
                Text(b.progress > 0.995 ? "Прочитано" : b.progress > 0.001 ? "\(Int(b.progress * 100))%, \(b.format)" : b.format)
                    .font(.caption2).foregroundStyle(.secondary)
            }
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button { open(b); player.play() } label: { Label("Слушать", systemImage: "play") }
            Button { sheet = .edit(b) } label: { Label("Изменить название", systemImage: "pencil") }
            Button(role: .destructive) { toDelete = b } label: { Label("Удалить", systemImage: "trash") }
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
                    Label("Выберите «Чтец». Если его нет, нажмите «Сохранить в Файлы» и добавьте файл через плюс.", systemImage: "3.circle")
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
