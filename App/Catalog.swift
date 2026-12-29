import Foundation

/// Nagłówek z timerami albo stoperami pod spodem.
struct CatalogSection: Codable, Equatable, Identifiable {
    let id: Int
    var name: String
    var isOpen = true
    var items: [Int] = []
}

/// Kolejność i podział na nagłówki. Same timery i stopery są zapisane osobno, pod swoimi numerami.
struct Catalog: Codable, Equatable {
    var sections: [CatalogSection]

    /// Wszystko po kolei, od pierwszego nagłówka.
    var items: [Int] { sections.flatMap(\.items) }

    func section(of item: Int) -> Int? { sections.firstIndex { $0.items.contains(item) } }
    private func index(_ section: Int) -> Int? { sections.firstIndex { $0.id == section } }

    /// Najmniejszy wolny numer. Numery zajęte przez coś innego są pomijane.
    static func free(_ used: [Int], from start: Int = 0) -> Int {
        var number = start
        while used.contains(number) { number += 1 }
        return number
    }

    static func clean(_ name: String) -> String { String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(40)) }

    // MARK: Nagłówki

    /// Nowy nagłówek trafia pod wskazany albo na koniec.
    @discardableResult
    mutating func addSection(_ name: String, after section: Int? = nil) -> Int {
        let new = CatalogSection(id: Self.free(sections.map(\.id)), name: name)
        let place = section.flatMap(index).map { $0 + 1 } ?? sections.count
        sections.insert(new, at: place)
        return new.id
    }

    mutating func rename(_ section: Int, _ name: String) {
        guard let index = index(section), !Self.clean(name).isEmpty else { return }
        sections[index].name = Self.clean(name)
    }

    mutating func toggle(_ section: Int) { if let index = index(section) { sections[index].isOpen.toggle() } }

    func canMove(section: Int, by step: Int) -> Bool { index(section).map { sections.indices.contains($0 + step) } ?? false }

    mutating func move(section: Int, by step: Int) {
        guard let index = index(section), sections.indices.contains(index + step) else { return }
        sections.swapAt(index, index + step)
    }

    /// Bez zawartości: jej elementy przechodzą pod sąsiedni nagłówek. Ostatniego nagłówka z zawartością nie da się tak usunąć.
    @discardableResult
    mutating func removeKeeping(_ section: Int) -> Bool {
        guard let index = index(section) else { return false }
        let items = sections[index].items
        guard !items.isEmpty else { sections.remove(at: index); return true }
        guard sections.count > 1 else { return false }
        if index > 0 { sections[index - 1].items += items } else { sections[1].items = items + sections[1].items }
        sections.remove(at: index)
        return true
    }

    /// Razem z zawartością. Zwraca usunięte elementy.
    mutating func removeWhole(_ section: Int) -> [Int] {
        guard let index = index(section) else { return [] }
        return sections.remove(at: index).items
    }

    // MARK: Elementy

    mutating func add(_ item: Int, to section: Int) {
        guard let index = index(section) else { return }
        sections[index].items.append(item)
        sections[index].isOpen = true
    }

    mutating func remove(_ item: Int) { for index in sections.indices { sections[index].items.removeAll { $0 == item } } }

    /// Miejsce, na które można wrócić po usunięciu.
    struct Place { let section: Int, name: String, index: Int }

    func place(of item: Int) -> Place? {
        guard let section = section(of: item), let index = sections[section].items.firstIndex(of: item) else { return nil }
        return Place(section: sections[section].id, name: sections[section].name, index: index)
    }

    /// Gdy nagłówka już nie ma, powstaje na nowo.
    mutating func insert(_ item: Int, at place: Place) {
        let section = index(place.section) ?? index(addSection(place.name)) ?? 0
        sections[section].items.insert(item, at: min(place.index, sections[section].items.count))
        sections[section].isOpen = true
    }

    /// Cały usunięty nagłówek. `items` mogą mieć nowe numery.
    mutating func insert(_ section: CatalogSection, items: [Int], at index: Int) {
        let id = self.index(section.id) == nil ? section.id : Self.free(sections.map(\.id))
        sections.insert(CatalogSection(id: id, name: section.name, items: items), at: min(index, sections.count))
    }

    func canMove(item: Int, by step: Int) -> Bool {
        guard let section = section(of: item), let place = sections[section].items.firstIndex(of: item) else { return false }
        return sections[section].items.indices.contains(place + step)
    }

    mutating func move(item: Int, by step: Int) {
        guard canMove(item: item, by: step), let section = section(of: item), let place = sections[section].items.firstIndex(of: item) else { return }
        sections[section].items.swapAt(place, place + step)
    }

    mutating func move(item: Int, to section: Int) {
        guard let index = index(section), self.section(of: item) != index else { return }
        remove(item)
        add(item, to: section)
    }
}

/// Timer albo stoper na pasku ulubionych ekranu głównego.
enum Favorite: Codable, Hashable {
    case timer(Int), stopwatch(Int)

    /// Na początek po dwa timery z każdego nagłówka i dwa stopery.
    static func standard(timers: Catalog, stopwatches: Catalog) -> [Favorite] {
        timers.sections.flatMap { $0.items.prefix(2).map { Favorite.timer($0) } } + stopwatches.items.prefix(2).map { Favorite.stopwatch($0) }
    }
}
