import Foundation

/// Znaczenie sygnałów w trakcie sesji.
enum SignalSystem: String, CaseIterable, Codable {
    /// Ile minut minęło: długi to 10 minut, krótki 5, stuknięcie 1.
    case elapsed
    /// Który interwał minął: każdy krótki sygnał to 5 minut interwału.
    case interval

    var name: String {
        switch self {
        case .elapsed: "Ile minut minęło"
        case .interval: "Który interwał minął"
        }
    }

    var explanation: String {
        switch self {
        case .elapsed: "Długi sygnał to 10 minut, krótki 5, a lekkie stuknięcie 1. Bardzo długi to godzina. Na przykład 25 minut to dwa długie i jeden krótki."
        case .interval: "Jeden krótki sygnał to interwał 5 minut, dwa to 10, trzy to 15. Inne interwały mają jedno lekkie stuknięcie."
        }
    }
}

/// Jeden z trzech timerów ze wszystkimi ustawieniami.
struct TimerPreset: Codable, Equatable {
    struct Interval: Codable, Equatable {
        /// Zero oznacza brak.
        var minutes = 0
        var sound = SignalSound.none
    }

    var minutes: Int
    var intervals = [Interval(minutes: 10), Interval(), Interval()]
    var system = SignalSystem.elapsed
    /// Zero oznacza brak finiszu.
    var finishPercent = 5
    var finishSound = EndSound.wibrafon
    var endsWithAlarm = false
    var endSound = EndSound.gong
    var endRepeats = 1
    var keepScreenOn = false

    static let count = 3
    static let defaults = [15, 30, 60].map { TimerPreset(minutes: $0) }
    static let longest = 239
    static let finishPercents = [0, 5, 10, 15, 20, 25]

    var seconds: Double { Double(minutes) * 60 }

    /// Ile sekund przed końcem przychodzi finisz.
    func finishSeconds(percent: Int) -> Int { Int((seconds * Double(percent) / 100).rounded()) }

    var finishSeconds: Int { finishSeconds(percent: finishPercent) }

    /// Interwały, które pasują do czasu sesji; pozostałe liczą się jak brak.
    var validIntervals: [Interval] {
        zip(intervals, SignalPlan.valid(intervals.map(\.minutes), total: minutes)).map {
            Interval(minutes: $1, sound: $0.sound)
        }
    }

    /// Wartości, które można ustawić w danym interwale, żeby pasowały do pozostałych.
    func intervalOptions(_ index: Int) -> [Int] {
        let current = validIntervals.map(\.minutes)
        return [0] + SignalPlan.intervals.filter { option in
            var changed = current
            changed[index] = option
            return SignalPlan.valid(changed, total: minutes) == changed
        }
    }

    func finishText(percent: Int) -> String {
        percent == 0 ? "Brak" : "\(shortTime(finishSeconds(percent: percent))) przed końcem, \(percent) procent"
    }
}

/// Np. 45 s, 1,5 min, 3 min, 2 min 15 s.
func shortTime(_ seconds: Int) -> String {
    let minutes = seconds / 60, rest = seconds % 60
    if minutes == 0 { return "\(rest) s" }
    if rest == 0 { return "\(minutes) min" }
    return rest == 30 ? "\(minutes),5 min" : "\(minutes) min \(rest) s"
}

/// Pełna forma dla VoiceOvera, np. 1 godzina 32 minuty.
func spokenDuration(_ total: Int) -> String {
    func form(_ count: Int, _ one: String, _ few: String, _ many: String) -> String {
        if count == 1 { return "1 \(one)" }
        let isFew = (2...4).contains(count % 10) && !(12...14).contains(count % 100)
        return "\(count) \(isFew ? few : many)"
    }
    let minutes = form(total % 60, "minuta", "minuty", "minut")
    if total <= 60 { return form(total, "minuta", "minuty", "minut") }
    let hours = form(total / 60, "godzina", "godziny", "godzin")
    return total % 60 == 0 ? hours : "\(hours) \(minutes)"
}
