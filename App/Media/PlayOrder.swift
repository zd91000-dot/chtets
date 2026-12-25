import Foundation

/// В каком порядке идут песни списка.
enum PlayOrder: String, Codable, CaseIterable, Identifiable {
    case straight, reverse, shuffle, mixed, albums, fresh, rare, loved
    var id: String { rawValue }

    var title: String {
        switch self {
        case .straight: return "По порядку"
        case .reverse: return "В обратном порядке"
        case .shuffle: return "Вперемешку"
        case .mixed: return "Вперемешку, авторы чередуются"
        case .albums: return "Альбомы вперемешку"
        case .fresh: return "Сначала новые"
        case .rare: return "Сначала редкие"
        case .loved: return "Сначала любимые"
        }
    }
    /// Короткая подпись для кнопки.
    var short: String {
        switch self {
        case .reverse: return "В обратном"
        case .mixed: return "Чередование"
        case .albums: return "Альбомы"
        case .fresh: return "Новые"
        case .rare: return "Редкие"
        case .loved: return "Любимые"
        default: return title
        }
    }
    var about: String {
        switch self {
        case .straight: return "Как в списке, сверху вниз"
        case .reverse: return "Как в списке, снизу вверх"
        case .shuffle: return "Случайно, каждая песня по одному разу"
        case .mixed: return "Случайно, но один исполнитель не идёт подряд"
        case .albums: return "Альбомы случайно, песни внутри по порядку"
        case .fresh: return "От недавно добавленных к старым"
        case .rare: return "От тех, что вы слушали меньше всего"
        case .loved: return "Избранное, затем то, что слушаете чаще"
        }
    }
    var icon: String {
        switch self {
        case .straight: return "arrow.down"
        case .reverse: return "arrow.up"
        case .shuffle: return "shuffle"
        case .mixed: return "person.2"
        case .albums: return "square.stack"
        case .fresh: return "sparkles"
        case .rare: return "leaf"
        case .loved: return "heart"
        }
    }
    var isRandom: Bool { self == .shuffle || self == .mixed || self == .albums }

    /// Раскладывает список. first – песня, которую выбрали: она звучит первой, а в прямом и обратном порядке остаётся на своём месте.
    func arrange(_ list: [Track], first: Track?) -> [Track] {
        let rest = list.filter { $0.id != first?.id }
        let head = first.map { [$0] } ?? []
        switch self {
        case .straight: return list
        case .reverse: return list.reversed()
        case .shuffle: return head + rest.shuffled()
        case .mixed: return head + Self.alternate(rest, after: first.map(Self.artist))
        case .albums: return Self.byAlbums(list, first: first)
        case .fresh: return head + Self.stable(rest) { $0.added > $1.added }
        case .rare: return head + Self.stable(rest) { $0.plays < $1.plays }
        case .loved: return head + Self.stable(rest) { $0.favorite != $1.favorite ? $0.favorite : $0.plays > $1.plays }
        }
    }

    /// Песни без исполнителя считаются разными авторами.
    private static func artist(_ t: Track) -> String { t.artist.isEmpty ? t.id.uuidString : t.artist.lowercased() }

    /// Сортировка, которая не меняет местами равные песни.
    private static func stable(_ list: [Track], _ before: (Track, Track) -> Bool) -> [Track] {
        list.enumerated().sorted { a, b in
            if before(a.element, b.element) { return true }
            if before(b.element, a.element) { return false }
            return a.offset < b.offset
        }.map(\.element)
    }

    private static func alternate(_ list: [Track], after: String?) -> [Track] {
        var groups = Dictionary(grouping: list.shuffled(), by: artist)
        var last = after, left = list.count, out: [Track] = []
        while left > 0 {
            let others = groups.filter { $0.key != last }
            let choice: String
            // Автора, у которого осталась половина песен, откладывать нельзя: иначе в конце он пойдёт подряд.
            if let big = others.max(by: { $0.value.count < $1.value.count }), big.value.count * 2 >= left { choice = big.key }
            else if let t = others.values.flatMap({ $0 }).randomElement() { choice = artist(t) }
            else { choice = groups.keys.first! }
            out.append(groups[choice]!.removeLast())
            if groups[choice]!.isEmpty { groups[choice] = nil }
            last = choice
            left -= 1
        }
        return out
    }

    private static func byAlbums(_ list: [Track], first: Track?) -> [Track] {
        func key(_ t: Track) -> String { t.album.isEmpty ? t.id.uuidString : t.album.lowercased() }
        let groups = Dictionary(grouping: list, by: key).mapValues { stable($0) { $0.number < $1.number } }
        var keys = groups.keys.shuffled()
        if let first, let i = keys.firstIndex(of: key(first)) { keys.insert(keys.remove(at: i), at: 0) }
        return keys.flatMap { groups[$0] ?? [] }
    }
}

extension RepeatMode {
    var title: String {
        switch self {
        case .off: return "Без повтора"
        case .all: return "Весь список по кругу"
        case .one: return "Одна песня по кругу"
        case .single: return "Одна песня и стоп"
        }
    }
    var short: String {
        switch self {
        case .off: return "без повтора"
        case .all: return "по кругу"
        case .one: return "повтор песни"
        case .single: return "одна и стоп"
        }
    }
    var about: String {
        switch self {
        case .off: return "Музыка закончится вместе со списком"
        case .all: return "После последней песни список начнётся снова"
        case .one: return "Песня повторяется, пока вы не переключите"
        case .single: return "После каждой песни музыка останавливается"
        }
    }
    var icon: String {
        switch self { case .off: return "arrow.right.to.line"; case .all: return "repeat"; case .one: return "repeat.1"; case .single: return "1.circle" }
    }
}
