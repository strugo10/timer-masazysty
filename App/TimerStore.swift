import Foundation

/// Trzy timery i wybór jednego z nich, zapamiętane w telefonie.
@MainActor
final class TimerStore: ObservableObject {
    @Published var presets: [TimerPreset] {
        didSet {
            if let data = try? JSONEncoder().encode(presets) { defaults.set(data, forKey: "presets") }
        }
    }
    @Published var selected: Int {
        didSet { defaults.set(selected, forKey: "selectedPreset") }
    }

    private let defaults = UserDefaults.standard

    init() {
        let defaults = UserDefaults.standard
        if let data = defaults.data(forKey: "presets"),
           let saved = try? JSONDecoder().decode([TimerPreset].self, from: data), saved.count == TimerPreset.count {
            presets = saved
            selected = min(max(0, defaults.integer(forKey: "selectedPreset")), TimerPreset.count - 1)
        } else {
            let old = Self.migrated(defaults)
            presets = old
            selected = old.firstIndex { $0.minutes == defaults.integer(forKey: "total") } ?? 1
        }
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
