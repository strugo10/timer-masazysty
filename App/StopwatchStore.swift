import SwiftUI

/// Niezależne stopery pod nagłówkami i ich komunikaty. Każdy stoper ma stały numer.
@MainActor
final class StopwatchStore: ObservableObject {
    @Published private(set) var watches: [Int: Stopwatch]
    @Published var catalog: Catalog {
        didSet { if let data = try? JSONEncoder().encode(catalog) { UserDefaults.standard.set(data, forKey: "stopwatchCatalog") } }
    }
    /// Ostatnio używany; dotyczy go stuknięcie dwa razy dwoma palcami.
    @Published var selected = 0

    private static let key = "stopwatchesByNumber"
    private let speaker = Speaker()
    private let haptics = Haptics()
    private var calls: [Int: Task<Void, Never>] = [:]

    init() {
        let defaults = UserDefaults.standard
        func load<Value: Decodable>(_ type: Value.Type, _ key: String) -> Value? { defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(type, from: $0) } }
        if let saved = load([Int: Stopwatch].self, Self.key), let list = load(Catalog.self, "stopwatchCatalog") {
            watches = saved
            catalog = list
        } else {
            // Do wersji 5.6 były trzy stopery na jednym ekranie.
            let old = load([Stopwatch].self, "stopwatches") ?? []
            watches = Dictionary(uniqueKeysWithValues: (0..<Stopwatch.count).map { ($0, old.indices.contains($0) ? old[$0] : Stopwatch()) })
            let names = defaults.stringArray(forKey: "pageNames") ?? []
            catalog = Catalog(sections: [CatalogSection(id: 0, name: names.count == 4 ? names[3] : "Stopery", items: Array(0..<Stopwatch.count))])
        }
        selected = catalog.items.first ?? 0
        // Zapis od razu, bo stopery i ich kolejność muszą być w pamięci razem.
        save()
        if let data = try? JSONEncoder().encode(catalog) { defaults.set(data, forKey: "stopwatchCatalog") }
    }

    subscript(index: Int) -> Stopwatch { watches[index] ?? Stopwatch() }

    var items: [Int] { catalog.items }

    func title(_ index: Int) -> String { self[index].name ?? "Stoper \(index + 1)" }

    func color(_ index: Int) -> TileColor { self[index].color ?? TileColor.stopwatches[index % TileColor.stopwatches.count] }
    var colors: [TileColor] { items.map(color) }

    /// Zwraca numer nowego stopera.
    func add(to section: Int, used: [TileColor]) -> Int {
        let index = Catalog.free(Array(watches.keys))
        change(index) { $0.color = TileColor.next(used: used, number: index) }
        catalog.add(index, to: section)
        return index
    }

    /// Zwraca czynność, która przywraca stoper razem z gestami i podaje jego numer.
    func remove(_ index: Int) -> () -> Int {
        let old = self[index], gestures = GestureControl.shared.gestures(of: .stopwatch(index))
        defer { erase(index) }
        return { [self] in
            let number = watches[index] == nil ? index : Catalog.free(Array(watches.keys))
            change(number) { $0 = old }
            GestureControl.shared.restore(gestures, to: .stopwatch(number))
            return number
        }
    }

    private func erase(_ index: Int) {
        catalog.remove(index)
        change(index) { $0 = Stopwatch() }
        watches[index] = nil
        save()
        if selected == index { selected = items.first ?? 0 }
        GestureControl.shared.forget(.stopwatch(index))
    }

    private func save() { if let data = try? JSONEncoder().encode(watches) { UserDefaults.standard.set(data, forKey: Self.key) } }

    func binding<Value>(_ index: Int, _ path: WritableKeyPath<Stopwatch, Value>) -> Binding<Value> {
        Binding(get: { self[index][keyPath: path] }, set: { value in self.change(index) { $0[keyPath: path] = value } })
    }

    private func change(_ index: Int, _ action: (inout Stopwatch) -> Void) {
        action(&watches[index, default: Stopwatch()])
        save()
        watch(index)
        BandHub.shared.refresh()
    }

    // MARK: Czynności

    func toggle(_ index: Int) {
        selected = index
        let now = Date(), isRunning = self[index].isRunning, isNew = self[index].elapsed == 0
        change(index) { if isRunning { $0.stop(at: now) } else { $0.start(at: now) } }
        haptics.play(isRunning ? .minute : .five)
        say("\(isRunning ? "Zatrzymano, \(Stopwatch.spoken(self[index].elapsed))" : isNew ? "Start" : "Wznowiono"), \(title(index))")
    }

    func lap(_ index: Int) {
        guard self[index].isRunning else { return say("Nie biegnie, \(title(index))") }
        selected = index
        let now = Date()
        var length = 0.0
        change(index) { length = $0.lap(at: now) }
        haptics.play(.minute)
        say("Międzyczas \(self[index].laps.count), \(Stopwatch.spoken(length)), \(title(index))")
    }

    /// `next`: stoper, który wyzeruje następne użycie wspólnego gestu.
    func reset(_ index: Int, next: Int? = nil) {
        guard !self[index].isEmpty else { return say("Już wyzerowany, \(title(index))") }
        let now = Date()
        change(index) { $0.reset(at: now) }
        say("Wyzerowano, \(title(index))" + (next.map { ". Następny: \(title($0))" } ?? ""))
    }

    func undoReset(_ index: Int) {
        change(index) { $0.undoReset() }
        say("Przywrócono \(Stopwatch.spoken(self[index].elapsed)), \(title(index))")
    }

    func tell(_ index: Int) { say(text(index)) }

    /// Np. 2 minuty 5,3 sekundy, Stoper 1. Najpierw czas, bo to o niego pyta gest.
    func text(_ index: Int) -> String {
        let watch = self[index]
        return "\(Stopwatch.spoken(watch.time(at: Date()))), \(title(index))\(watch.isRunning ? "" : ", zatrzymany")"
    }

    var running: [Int] { items.filter { self[$0].isRunning } }
    /// Zatrzymane, ale jeszcze niewyzerowane.
    var stopped: [Int] { items.filter { !self[$0].isRunning && !self[$0].isEmpty } }
    /// Stoper, którego dotyczy czynność bez wskazania: ostatnio używany, jeśli biegnie, albo pierwszy z biegnących.
    var active: Int? { running.contains(selected) ? selected : running.first }

    private func say(_ text: String) { speaker.say(text, always: true) }

    /// Lista międzyczasów do skopiowania.
    func report(_ index: Int) -> String {
        let watch = self[index]
        let laps = zip(watch.laps, watch.lapLengths).enumerated().map { "\($0 + 1). \(Stopwatch.text($1.1)), razem \(Stopwatch.text($1.0))" }
        return (["\(title(index)): \(Stopwatch.text(watch.time(at: Date())))"] + laps).joined(separator: "\n")
    }

    // MARK: Podawanie czasu

    /// Wołać przy otwartej aplikacji, bo w tle iOS nie pozwala zacząć czuwania.
    func resume() { items.forEach(watch) }

    private func watch(_ index: Int) {
        calls[index]?.cancel()
        calls[index] = nil
        if watches.values.contains(where: { $0.isRunning && $0.every > 0 }) { KeepAlive.add(.stopwatch) } else { KeepAlive.remove(.stopwatch) }
        guard self[index].isRunning, self[index].every > 0 else { return }
        calls[index] = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let watch = self[index], now = watch.time(at: Date())
                guard let next = watch.nextCall(after: now) else { return }
                try? await Task.sleep(for: .seconds(next - now))
                if Task.isCancelled { return }
                self.call(index, Int(next.rounded()))
            }
        }
    }

    private func call(_ index: Int, _ seconds: Int) {
        // Pomiar opaski i dyktowanie słuchają mikrofonem.
        guard !KeepAlive.recording else { return }
        speaker.say("\(spokenTime(seconds)), \(title(index))", after: 0, always: true)
        guard self[index].onBand, BandSettings.current.mode == .direct, !BandHub.shared.ready.contains(where: \.isPlaying) else { return }
        let marks = seconds % 60 == 0 ? SignalPlan.elapsed(seconds / 60) : []
        BandHub.shared.play { marks.isEmpty ? [.short] : BandPlan.signal(marks, $0) }
    }
}
