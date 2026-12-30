import Foundation

/// Timery pod nagłówkami, timer dyktowany i ulubione, zapamiętane w telefonie. Każdy timer ma stały numer.
@MainActor
final class TimerStore: ObservableObject {
    @Published private var timers: [Int: TimerPreset] { didSet { save(timers, "timers") } }
    @Published var catalog: Catalog { didSet { save(catalog, "timerCatalog") } }
    /// Pasek na ekranie głównym.
    @Published var favorites: [Favorite] { didSet { save(favorites, "favorites") } }
    /// Ostatnio używany; dotyczą go czynności bez wskazania timera.
    @Published var selected: Int { didSet { defaults.set(selected, forKey: "selectedTimer") } }
    /// Czy podyktowano już jakiś timer.
    @Published var hasDictated: Bool { didSet { defaults.set(hasDictated, forKey: "hasDictated") } }

    private let defaults = UserDefaults.standard

    subscript(index: Int) -> TimerPreset {
        get { timers[index] ?? TimerPreset(minutes: 10) }
        set { timers[index] = newValue }
    }

    var items: [Int] { catalog.items }

    func title(_ index: Int) -> String { self[index].name ?? (index == TimerPreset.dictated ? "Podyktowany timer" : "Timer \(self[index].text)") }
    func color(_ index: Int) -> TileColor { self[index].color ?? TileColor.timers[index % TileColor.timers.count] }
    func style(_ index: Int) -> TileStyle { self[index].style ?? TileStyle.standard(index) }
    var colors: [TileColor] { (items + [TimerPreset.dictated]).map(color) }

    /// Pierwszy timer o takim czasie, od pierwszego nagłówka.
    func index(ofSeconds seconds: Int) -> Int? { items.first { self[$0].totalSeconds == seconds } }

    // MARK: Lista

    /// Nowy timer na 10 minut, bez interwałów. Zwraca jego numer.
    func add(to section: Int, used: [TileColor]) -> Int {
        let index = Catalog.free(Array(timers.keys) + [TimerPreset.dictated])
        var preset = TimerPreset.plain(10)
        preset.color = TileColor.next(used: used, number: index)
        timers[index] = preset
        catalog.add(index, to: section)
        return index
    }

    /// Zwraca czynność, która przywraca timer razem z ulubionym i gestami i podaje jego numer. Miejsce na liście przywraca już sama lista.
    func remove(_ index: Int) -> () -> Int {
        let old = self[index], gestures = GestureControl.shared.gestures(of: .timer(index)), place = favorites.firstIndex(of: .timer(index))
        defer { erase(index) }
        return { [self] in
            // Numer mógł już dostać nowy timer.
            let number = timers[index] == nil ? index : Catalog.free(Array(timers.keys) + [TimerPreset.dictated])
            timers[number] = old
            if let place { favorites.insert(.timer(number), at: min(place, favorites.count)) }
            GestureControl.shared.restore(gestures, to: .timer(number))
            return number
        }
    }

    private func erase(_ index: Int) {
        catalog.remove(index)
        timers[index] = nil
        favorites.removeAll { $0 == .timer(index) }
        if selected == index { selected = items.first ?? TimerPreset.dictated }
        GestureControl.shared.forget(.timer(index))
    }

    // MARK: Ulubione

    /// `title` mówi, co przywróci potrząśnięcie.
    func toggleFavorite(_ favorite: Favorite, title: String) {
        guard let place = favorites.firstIndex(of: favorite) else { return favorites.append(favorite) }
        favorites.remove(at: place)
        Trash.shared.add("\(title), z ulubionych") { [self] in
            if !favorites.contains(favorite) { favorites.insert(favorite, at: min(place, favorites.count)) }
        }
    }

    func canMove(_ favorite: Favorite, by step: Int) -> Bool { favorites.firstIndex(of: favorite).map { favorites.indices.contains($0 + step) } ?? false }

    func move(_ favorite: Favorite, by step: Int) {
        guard let place = favorites.firstIndex(of: favorite), favorites.indices.contains(place + step) else { return }
        favorites.swapAt(place, place + step)
    }

    // MARK: Zapis

    private func save<Value: Encodable>(_ value: Value, _ key: String) { if let data = try? JSONEncoder().encode(value) { defaults.set(data, forKey: key) } }

    init(stopwatches: Catalog) {
        let defaults = UserDefaults.standard
        func load<Value: Decodable>(_ type: Value.Type, _ key: String) -> Value? { defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(type, from: $0) } }
        let names = defaults.stringArray(forKey: "pageNames") ?? []
        let start: [Int: TimerPreset], list: Catalog
        if let saved = load([Int: TimerPreset].self, "timers"), let order = load(Catalog.self, "timerCatalog") {
            start = saved
            list = order
        } else {
            // Do wersji 5.6 było dziewięć timerów na trzech ekranach i jeden dyktowany.
            let old = load([TimerPreset].self, "presets") ?? []
            let all = Array((old + TimerPreset.all.dropFirst(old.count)).prefix(TimerPreset.all.count))
            start = Dictionary(uniqueKeysWithValues: all.enumerated().map { ($0.offset, $0.element) })
            let count = TimerPreset.count
            list = Catalog(sections: ["Podstawowe", "Praca", "Kuchnia"].enumerated().map { number, name in
                let own = names.indices.contains(number) && !["tricky timer", "tiny timer"].contains(names[number]) ? names[number] : name
                return CatalogSection(id: number, name: own, items: Array(number * count..<(number + 1) * count))
            })
        }
        timers = start
        catalog = list
        favorites = load([Favorite].self, "favorites") ?? Favorite.standard(timers: list, stopwatches: stopwatches)
        selected = defaults.object(forKey: "selectedTimer") as? Int ?? list.items.first ?? TimerPreset.dictated
        hasDictated = defaults.bool(forKey: "hasDictated")
        // Zapis od razu, bo timery i ich kolejność muszą być w pamięci razem.
        save(start, "timers")
        save(list, "timerCatalog")
        save(favorites, "favorites")
    }
}
