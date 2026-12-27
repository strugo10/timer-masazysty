import Foundation

/// Timery ze wszystkich ekranów, nazwy ekranów i wybór, zapamiętane w telefonie.
@MainActor
final class TimerStore: ObservableObject {
    @Published var presets: [TimerPreset] {
        didSet {
            if let data = try? JSONEncoder().encode(presets) { defaults.set(data, forKey: "presets") }
        }
    }
    /// Wybrany timer na każdym ekranie.
    @Published private var selections: [Int] {
        didSet { defaults.set(selections, forKey: "selections") }
    }
    /// Ekran timerów, który jest otwarty.
    @Published var page = 0
    @Published private(set) var pageNames: [String]
    /// Czy podyktowano już jakiś timer.
    @Published var hasDictated: Bool {
        didSet { defaults.set(hasDictated, forKey: "hasDictated") }
    }

    static let stopwatchPage = TimerPreset.pages
    private static let names = ["tricky timer", "Praca", "Kuchnia", "Stopery"]

    var selected: Int {
        get { selections[page] }
        set {
            guard newValue < TimerPreset.dictated else { return }
            selections[newValue / TimerPreset.count] = newValue
        }
    }

    func isSelected(_ index: Int) -> Bool { selections.contains(index) }

    func title(_ index: Int) -> String {
        presets[index].name ?? (index == TimerPreset.dictated ? "Podyktowany timer" : "Timer \(presets[index].text)")
    }

    func color(_ index: Int) -> TileColor { presets[index].color ?? TileColor.timers[index] }
    func style(_ index: Int) -> TileStyle { presets[index].style ?? TileStyle.standard(index) }
    var colors: [TileColor] { presets.indices.map(color) }

    /// Pierwszy timer o takim czasie, od ekranu głównego.
    func index(ofSeconds seconds: Int) -> Int? { presets.prefix(TimerPreset.dictated).firstIndex { $0.totalSeconds == seconds } }

    /// Pusta nazwa przywraca domyślną.
    func rename(_ page: Int, to name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        pageNames[page] = name.isEmpty ? Self.names[page] : String(name.prefix(30))
        defaults.set(pageNames, forKey: "pageNames")
    }

    private let defaults = UserDefaults.standard

    init() {
        let defaults = UserDefaults.standard
        let saved = defaults.data(forKey: "presets").flatMap { try? JSONDecoder().decode([TimerPreset].self, from: $0) }
        let first = saved ?? Self.migrated(defaults)
        // Do wersji 3.7 były tylko trzy timery z ekranu głównego.
        presets = Array((first + TimerPreset.all.dropFirst(first.count)).prefix(TimerPreset.all.count))
        let starts = (0..<TimerPreset.pages).map { $0 * TimerPreset.count }
        if let old = defaults.array(forKey: "selections") as? [Int], old.count == starts.count {
            selections = old
        } else {
            let main = saved == nil ? 1 : defaults.integer(forKey: "selectedPreset")
            selections = [min(max(0, main), TimerPreset.count - 1)] + starts.dropFirst()
        }
        let names = defaults.stringArray(forKey: "pageNames") ?? []
        pageNames = names.count == Self.names.count ? names : Self.names
        // Do wersji 4.3 aplikacja nazywała się inaczej, a nazwa zapisywała się razem z innymi ekranami.
        if pageNames[0] == "tiny timer" { pageNames[0] = Self.names[0] }
        hasDictated = defaults.bool(forKey: "hasDictated")
    }

    /// Wersja 1 miała jedne ustawienia dla wszystkich czasów, więc przejmuje je każdy timer.
    private static func migrated(_ defaults: UserDefaults) -> [TimerPreset] {
        TimerPreset.defaults.map { preset in
            var preset = preset
            if defaults.object(forKey: "interval1") != nil {
                let sound: SignalSound = defaults.bool(forKey: "intervalSound") ? .dzwonek : .none
                preset.intervals = (1...3).map { .init(minutes: defaults.integer(forKey: "interval\($0)"), sound: sound) }
            }
            preset.endsWithAlarm = defaults.string(forKey: "endSignal") == "alarm"
            preset.endSound = defaults.string(forKey: "endSound").flatMap { EndSound(rawValue: $0) } ?? .gong
            preset.endRepeats = max(1, defaults.integer(forKey: "endRepeats"))
            preset.keepScreenOn = defaults.bool(forKey: "keepScreenOn")
            return preset
        }
    }
}
