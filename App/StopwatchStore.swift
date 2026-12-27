import SwiftUI

/// Trzy niezależne stopery i ich komunikaty.
@MainActor
final class StopwatchStore: ObservableObject {
    @Published private(set) var watches: [Stopwatch]
    /// Ostatnio używany; dotyczy go stuknięcie dwa razy dwoma palcami.
    @Published var selected = 0

    private static let key = "stopwatches"
    private let speaker = Speaker()
    private let haptics = Haptics()
    private var calls: [Int: Task<Void, Never>] = [:]

    init() {
        let saved = UserDefaults.standard.data(forKey: Self.key).flatMap { try? JSONDecoder().decode([Stopwatch].self, from: $0) }
        watches = saved?.count == Stopwatch.count ? saved! : Array(repeating: Stopwatch(), count: Stopwatch.count)
    }

    func title(_ index: Int) -> String { watches[index].name ?? "Stoper \(index + 1)" }

    func color(_ index: Int) -> TileColor { watches[index].color ?? TileColor.stopwatches[index] }
    var colors: [TileColor] { watches.indices.map(color) }

    func binding<Value>(_ index: Int, _ path: WritableKeyPath<Stopwatch, Value>) -> Binding<Value> {
        Binding(get: { self.watches[index][keyPath: path] }, set: { value in self.change(index) { $0[keyPath: path] = value } })
    }

    private func change(_ index: Int, _ action: (inout Stopwatch) -> Void) {
        action(&watches[index])
        if let data = try? JSONEncoder().encode(watches) { UserDefaults.standard.set(data, forKey: Self.key) }
        watch(index)
        BandControl.shared.refresh()
    }

    // MARK: Czynności

    func toggle(_ index: Int) {
        selected = index
        let now = Date(), isRunning = watches[index].isRunning, isNew = watches[index].elapsed == 0
        change(index) { if isRunning { $0.stop(at: now) } else { $0.start(at: now) } }
        haptics.play(isRunning ? .minute : .five)
        say(isRunning ? "Zatrzymano, \(Stopwatch.spoken(watches[index].elapsed))" : isNew ? "Start" : "Wznowiono")
    }

    func lap(_ index: Int) {
        guard watches[index].isRunning else { return say("Stoper nie biegnie") }
        selected = index
        let now = Date()
        var length = 0.0
        change(index) { length = $0.lap(at: now) }
        haptics.play(.minute)
        say("Międzyczas \(watches[index].laps.count), \(Stopwatch.spoken(length))")
    }

    func reset(_ index: Int) {
        guard !watches[index].isEmpty else { return say("Stoper jest wyzerowany") }
        let now = Date()
        change(index) { $0.reset(at: now) }
        say("Wyzerowano")
    }

    func undoReset(_ index: Int) {
        change(index) { $0.undoReset() }
        say("Przywrócono \(Stopwatch.spoken(watches[index].elapsed))")
    }

    func tell(_ index: Int) { say(text(index)) }

    /// Np. Stoper 1, 2 minuty 5,3 sekundy.
    func text(_ index: Int) -> String {
        let watch = watches[index]
        return "\(title(index)), \(Stopwatch.spoken(watch.time(at: Date())))\(watch.isRunning ? "" : ", zatrzymany")"
    }

    var running: [Int] { watches.indices.filter { watches[$0].isRunning } }
    /// Stoper, którego dotyczy czynność bez wskazania: ostatnio używany, jeśli biegnie, albo pierwszy z biegnących.
    var active: Int? { running.contains(selected) ? selected : running.first }

    private func say(_ text: String) { speaker.say(text, always: true) }

    /// Lista międzyczasów do skopiowania.
    func report(_ index: Int) -> String {
        let watch = watches[index]
        let laps = zip(watch.laps, watch.lapLengths).enumerated().map { "\($0 + 1). \(Stopwatch.text($1.1)), razem \(Stopwatch.text($1.0))" }
        return (["\(title(index)): \(Stopwatch.text(watch.time(at: Date())))"] + laps).joined(separator: "\n")
    }

    // MARK: Podawanie czasu

    /// Wołać przy otwartej aplikacji, bo w tle iOS nie pozwala zacząć czuwania.
    func resume() { watches.indices.forEach(watch) }

    private func watch(_ index: Int) {
        calls[index]?.cancel()
        calls[index] = nil
        if watches.contains(where: { $0.isRunning && $0.every > 0 }) { KeepAlive.add(.stopwatch) } else { KeepAlive.remove(.stopwatch) }
        guard watches[index].isRunning, watches[index].every > 0 else { return }
        calls[index] = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let watch = self.watches[index], now = watch.time(at: Date())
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
        let running = watches.filter(\.isRunning).count
        speaker.say((running > 1 ? title(index) + ", " : "") + spokenTime(seconds), after: 0, always: true)
        let band = BandSettings.current
        guard watches[index].onBand, band.mode == .direct, BandLink.shared.state == .ready, !BandLink.shared.isPlaying else { return }
        let marks = seconds % 60 == 0 ? SignalPlan.elapsed(seconds / 60) : []
        BandLink.shared.play(marks.isEmpty ? [.short] : BandPlan.signal(marks, band))
    }
}
