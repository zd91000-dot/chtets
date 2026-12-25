import Foundation

/// Что нравится зрителю. Хранится только на iPhone, наружу уходят лишь обычные запросы к каталогам.
struct TasteModel: Codable, Equatable {
    struct Link: Codable, Equatable { var video: UUID; var keys: [String]; var stage = 0 }
    enum Reason: Equatable { case author(String), tag(String), category(String), fresh }

    /// Учитывать просмотры и поиск.
    var learns = true
    var chosen: [String] = []
    /// Ключи: «c:» категория, «a:» автор, «t:» тема.
    var scores: [String: Double] = [:]
    var seen: [String] = []
    var blocked: [String] = []
    var links: [Link] = []
    var day = Date()

    var isEmpty: Bool { chosen.isEmpty && scores.isEmpty }

    static func words(_ s: String) -> [String] {
        let skip: Set<String> = ["about", "after", "their", "there", "these", "which", "where", "video", "видео", "episode", "серия", "серии", "часть", "выпуск", "фильм", "movie", "official", "после", "перед", "через", "когда", "чтобы", "который", "только", "почему"]
        var out: [String] = []
        for w in s.lowercased().components(separatedBy: CharacterSet.letters.inverted) where w.count > 4 && !skip.contains(w) && !out.contains(w) { out.append(w) }
        return out
    }

    static func keys(_ i: WebVideoItem) -> [String] {
        var out: [String] = []
        if !i.category.isEmpty { out.append("c:" + i.category) }
        // У NASA один автор на всё, он ничего не говорит о вкусе.
        if !i.author.isEmpty, i.source != VideoSource.nasa.rawValue { out.append("a:" + i.author) }
        var topics: [String] = []
        for t in i.tags.map({ $0.lowercased() }) + words(i.title) where t.count > 2 && t.count < 30 && !topics.contains(t) { topics.append(t) }
        return out + topics.prefix(8).map { "t:" + $0 }
    }

    mutating func add(_ keys: [String], _ weight: Double) {
        guard learns || weight < 0 else { return }
        for k in keys {
            // Тема весит меньше: у одного видео их много.
            let part = k.hasPrefix("t:") ? weight * 0.5 : weight
            scores[k] = min(30, max(-15, (scores[k] ?? 0) + part))
        }
        if scores.count > 500 {
            let keep = scores.sorted { abs($0.value) > abs($1.value) }.prefix(400)
            scores = Dictionary(uniqueKeysWithValues: keep.map { ($0.key, $0.value) })
        }
    }

    mutating func see(_ id: String) {
        seen.removeAll { $0 == id }
        seen = Array(([id] + seen).prefix(600))
    }

    mutating func opened(_ i: WebVideoItem, videos: [UUID]) {
        guard learns else { return }
        see(i.id)
        let keys = Self.keys(i)
        add(keys, 1)
        let ids = Set(videos)
        links.removeAll { ids.contains($0.video) }
        links = Array((videos.prefix(30).map { Link(video: $0, keys: keys) } + links).prefix(150))
    }

    /// Чем дольше смотрели, тем сильнее интерес. Каждая ступень считается один раз.
    mutating func watched(_ id: UUID, position: Double, duration: Double) -> Bool {
        guard learns, let n = links.firstIndex(where: { $0.video == id }) else { return false }
        let part = duration > 0 ? position / duration : 0
        let stage = part > 0.6 ? 2 : position > 60 || part > 0.25 ? 1 : 0
        guard stage > links[n].stage else { return false }
        add(links[n].keys, Double(stage - links[n].stage) * 2)
        links[n].stage = stage
        return true
    }

    mutating func like(_ id: UUID, _ weight: Double) {
        if let l = links.first(where: { $0.video == id }) { add(l.keys, weight) }
    }

    mutating func less(_ i: WebVideoItem) { see(i.id); add(Self.keys(i), -3) }
    mutating func more(_ i: WebVideoItem) { add(Self.keys(i), 4) }
    mutating func block(_ author: String) {
        guard !author.isEmpty, !blocked.contains(author) else { return }
        blocked.append(author)
        scores["a:" + author] = nil
    }

    /// Старые увлечения понемногу забываются.
    mutating func age(to now: Date) {
        let days = now.timeIntervalSince(day) / 86400
        guard days >= 1 else { return }
        scores = scores.mapValues { $0 * pow(0.98, days) }.filter { abs($0.value) > 0.2 }
        day = now
    }

    func weight(_ category: String) -> Double { (scores["c:" + category] ?? 0) + (chosen.contains(category) ? 6 : 0) }
    func top(_ prefix: String, _ count: Int, over: Double = 1) -> [String] {
        scores.filter { $0.key.hasPrefix(prefix) && $0.value > over }.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
            .prefix(count).map { String($0.key.dropFirst(2)) }
    }

    static let starters = ["films", "space", "science", "cartoons", "nature", "retro"]

    /// Категории для порции ленты: три любимые и одна для разнообразия.
    func categories(_ random: () -> Double) -> [String] {
        var pool = VideoCategory.all.map { ($0.id, weight($0.id)) }.filter { $0.1 > 0 }
        if pool.isEmpty { pool = Self.starters.filter { weight($0) >= 0 }.map { ($0, 1) } }
        var out: [String] = []
        while out.count < 3, !pool.isEmpty {
            var left = random() * pool.reduce(0) { $0 + $1.1 }
            var n = 0
            while n < pool.count - 1, left >= pool[n].1 { left -= pool[n].1; n += 1 }
            out.append(pool.remove(at: n).0)
        }
        // Новости сами не предлагаются, только если их выбрали или смотрели.
        let rest = VideoCategory.all.map(\.id).filter { !out.contains($0) && $0 != "news" && weight($0) >= 0 }
        if !rest.isEmpty { out.append(rest[min(rest.count - 1, Int(random() * Double(rest.count)))]) }
        return out
    }

    func score(_ i: WebVideoItem) -> (value: Double, reason: Reason) {
        let category = i.category.isEmpty ? 0 : weight(i.category)
        let author = 1.5 * (scores["a:" + i.author] ?? 0)
        var topics = 0.0, best = "", high = 0.0
        for k in Self.keys(i) where k.hasPrefix("t:") {
            let s = scores[k] ?? 0
            topics += s
            if s > high { high = s; best = String(k.dropFirst(2)) }
        }
        topics = min(20, topics)
        let reason: Reason
        if author > 2, author >= topics, author >= category { reason = .author(i.author) }
        else if high > 0.9, topics >= category * 0.5 { reason = .tag(best) }
        else if category > 0 { reason = .category(i.category) }
        else { reason = .fresh }
        return (category + author + topics, reason)
    }

    /// Отбирает лучшее, но не даёт одной теме или автору занять всю ленту.
    func pick(_ found: [WebVideoItem], count: Int, except shown: Set<String> = [], random: () -> Double = { 0 }) -> [WebVideoItem] {
        let gone = shown.union(seen)
        var known = Set<String>()
        var pool = found.filter { !gone.contains($0.id) && !blocked.contains($0.author) && known.insert($0.id).inserted }
            .map { ($0, score($0).value + random() * 4) }
        var out: [WebVideoItem] = [], byCategory: [String: Int] = [:], byAuthor: [String: Int] = [:]
        while out.count < count, !pool.isEmpty {
            func rate(_ p: (WebVideoItem, Double)) -> Double {
                let authors = p.0.source == VideoSource.nasa.rawValue ? 0 : byAuthor[p.0.author] ?? 0
                return p.1 - Double(byCategory[p.0.category] ?? 0) * 3 - Double(authors) * 6
            }
            var n = 0
            for k in pool.indices where rate(pool[k]) > rate(pool[n]) { n = k }
            let i = pool.remove(at: n).0
            byCategory[i.category, default: 0] += 1
            byAuthor[i.author, default: 0] += 1
            out.append(i)
        }
        return out
    }
}

@MainActor
final class Taste: ObservableObject {
    static let shared = Taste()
    @Published var model: TasteModel { didSet { if model != oldValue { Stored.save(model, "videoTaste") } } }

    init() {
        model = Stored.load("videoTaste", fallback: TasteModel())
        model.age(to: Date())
    }

    func watched(_ id: UUID, position: Double, duration: Double) {
        var copy = model
        if copy.watched(id, position: position, duration: duration) { model = copy }
    }
    func searched(_ text: String) { model.add(TasteModel.words(text).prefix(4).map { "t:" + $0 }, 3) }
    func toggle(_ category: String) {
        if model.chosen.contains(category) { model.chosen.removeAll { $0 == category } } else {
            model.chosen.append(category)
            if (model.scores["c:" + category] ?? 0) < 0 { model.scores["c:" + category] = nil }
        }
    }
    func reset() { let on = model.learns; model = TasteModel(); model.learns = on }
}

/// Лента рекомендаций. Собирается порциями из каталогов по вкусам зрителя.
@MainActor
final class VideoFeed: ObservableObject {
    struct Card: Identifiable, Equatable {
        let item: WebVideoItem, reason: TasteModel.Reason
        var id: String { item.id }
    }
    @Published private(set) var cards: [Card] = []
    @Published private(set) var loading = false
    @Published private(set) var error: String?
    @Published private(set) var finished = false
    private let taste: Taste
    private var spare: [WebVideoItem] = []
    private var shown = Set<String>()
    private var pages: [String: Int] = [:]
    private var round = 0
    private var turn = 0

    init(taste: Taste? = nil) { self.taste = taste ?? .shared }

    func refresh(language: String) async {
        turn += 1
        spare = []
        // Уже показанное не повторяем, пока есть что предложить.
        if finished || shown.count > 400 { shown = []; pages = [:] }
        finished = false
        await load(language, replace: true)
        await retry(language, replace: true)
    }
    func more(language: String) async {
        guard !loading, !finished else { return }
        await load(language, replace: false)
        await retry(language, replace: false)
    }
    /// Если порция оказалась пустой, пробует другие темы.
    private func retry(_ language: String, replace: Bool) async {
        let mine = turn
        for _ in 0..<2 where finished && mine == turn && !Task.isCancelled {
            finished = false
            await load(language, replace: replace)
        }
    }
    func remove(_ id: String) { cards.removeAll { $0.id == id } }
    func removeAuthor(_ name: String) { cards.removeAll { $0.item.author == name } }

    private func page(_ key: String) -> Int { let p = pages[key] ?? 0; pages[key] = p + 1; return p }

    private func load(_ language: String, replace: Bool) async {
        let mine = turn
        loading = true
        error = nil
        let model = taste.model
        let sort: VideoSort = round % 3 == 2 ? .new : .popular
        let topics = model.top("t:", 12), authors = model.top("a:", 6, over: 3)
        let categories = model.categories { Double.random(in: 0..<1) }.map { ($0, page("c:\($0):\(sort)")) }
        // Две темы и один автор за порцию, по кругу.
        var words: [(String, Int)] = []
        if !topics.isEmpty {
            for w in Set([topics[round * 2 % topics.count], topics[(round * 2 + 1) % topics.count]]) { words.append((w, page("t:" + w))) }
        }
        let author = authors.isEmpty ? nil : authors[round % authors.count]
        round += 1
        var found: [WebVideoItem] = [], answered = 0
        await withTaskGroup(of: [WebVideoItem]?.self) { group in
            for (id, p) in categories {
                group.addTask {
                    guard let first = try? await WebVideo.shelf(id, sort: sort, language: language, page: p) else { return nil }
                    if !first.isEmpty || language.isEmpty { return first }
                    // На русском в этой теме больше ничего нет.
                    return try? await WebVideo.shelf(id, sort: sort, language: "", page: p)
                }
            }
            for (w, p) in words {
                group.addTask { try? await WebVideo.search(.peertube, w, page: p) }
                group.addTask { try? await WebVideo.search(.archive, w, page: p) }
            }
            if let author { group.addTask { try? await WebVideo.search(.peertube, author, page: 0).filter { $0.author == author } } }
            for await list in group { if let list { answered += 1; found += list } }
        }
        guard mine == turn else { return }
        loading = false
        if Task.isCancelled && found.isEmpty { return }
        let picked = taste.model.pick(spare + found, count: 16, except: shown) { Double.random(in: 0..<1) }
        let used = Set(picked.map(\.id))
        spare = Array((spare + found).filter { !used.contains($0.id) }.suffix(150))
        shown.formUnion(used)
        let new = picked.map { Card(item: $0, reason: taste.model.score($0).reason) }
        if answered == 0 { error = "Каталоги не отвечают. Проверьте интернет." }
        else if new.isEmpty { finished = true }
        if replace { if !new.isEmpty || answered > 0 { cards = new } } else { cards += new }
    }
}
