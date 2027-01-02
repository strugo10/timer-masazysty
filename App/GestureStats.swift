import Foundation

/// Rozpoznaje, że telefon jest w kieszeni. Zaczyna się od kilku sekund portem ładowania do góry,
/// a kończy, gdy telefon znów jest trzymany portem w dół.
struct PocketWatch {
    enum Change { case entered, left }

    static let enterTime = 3.0, leaveTime = 1.5
    /// Najwięcej stopni od pozycji odwróconej na początku i od zwykłej na końcu.
    static let enterWithin = 30.0, leaveWithin = 45.0
    /// Ruchy przy wkładaniu i wyjmowaniu są celowe, więc tyle sekund z obu stron się nie liczy.
    static let margin = 5.0
    /// Po takim czasie w zupełnym bezruchu telefon leży na stole, a nie w kieszeni.
    static let restTime = 60.0

    private(set) var isInside = false
    /// Sekundy od włożenia.
    private(set) var time = 0.0
    /// Ostatni pobyt skończył się odłożeniem, a nie wyjęciem.
    private(set) var endedByRest = false
    private var held = 0.0, rest = 0.0

    var counts: Bool { isInside && time >= Self.margin }

    mutating func add(_ sample: MotionSample) -> Change? {
        let angle = sample.gravity.angle(to: TiltTracker.vertical)
        let isTarget = isInside ? angle < Self.leaveWithin : angle > 180 - Self.enterWithin
        held = isTarget ? held + sample.dt : 0
        guard isInside else {
            guard held >= Self.enterTime else { return nil }
            isInside = true
            time = 0
            held = 0
            rest = 0
            return .entered
        }
        time += sample.dt
        rest = sample.rate.length < 1.5 && sample.acceleration.length < 0.02 ? rest + sample.dt : 0
        guard held >= Self.leaveTime || rest >= Self.restTime else { return nil }
        leave(byRest: rest >= Self.restTime)
        return .left
    }

    /// Także z zewnątrz, na przykład po odblokowaniu telefonu.
    mutating func leave(byRest: Bool = false) {
        isInside = false
        endedByRest = byRest
        held = 0
    }
}

/// Wyniki diagnostyki: które gesty wywołały się same, gdy telefon był w kieszeni.
struct GestureStats: Codable {
    struct Count: Codable {
        var total = 0
        var locked = 0
    }

    struct Entry: Identifiable {
        let gesture: Gesture
        let count: Count
        let perHour: Double
        var id: String { gesture.id }
    }

    static let maxLines = 1000
    /// Gesty bez palców: tylko one mogą się wywołać na zablokowanym ekranie.
    static let gestures = Gesture.all.filter { $0.fingers == 0 }

    /// Czas, w którym czujniki naprawdę działały.
    var seconds = 0.0
    var lockedSeconds = 0.0
    /// Ile razy telefon trafił do kieszeni.
    var stays = 0
    private(set) var counts: [String: Count] = [:]
    /// Pomiary bez godzin, przydatne do poprawiania progów.
    private(set) var lines: [String] = []

    var total: Int { counts.values.reduce(0) { $0 + $1.total } }

    mutating func add(_ attempt: Attempt, locked: Bool) {
        guard case .recognized(let gesture) = attempt.outcome else { return }
        // Bez panelu dotyku liczy się sam ruch.
        let id = Gesture(fingers: 0, motion: gesture.motion).id
        counts[id, default: Count()].total += 1
        if locked { counts[id, default: Count()].locked += 1 }
        if lines.count < Self.maxLines {
            lines.append(GestureLog.line(number: total, inBackground: locked, expected: nil, attempt: attempt))
        }
    }

    /// Od najczęstszego do tych, które nie wystąpiły ani razu.
    var ranking: [Entry] {
        let hours = seconds / 3600
        return Self.gestures.enumerated().map { index, gesture in
            let count = counts[gesture.id] ?? Count()
            return (index, Entry(gesture: gesture, count: count, perHour: hours > 0 ? Double(count.total) / hours : 0))
        }
        .sorted { ($1.1.count.total, $0.0) < ($0.1.count.total, $1.0) }
        .map { $0.1 }
    }

    static func number(_ value: Double) -> String {
        value >= 10 ? "\(Int(value.rounded()))" : String(format: "%.1f", value).replacingOccurrences(of: ".", with: ",")
    }

    static func time(_ seconds: Double) -> String {
        let minutes = Int(seconds / 60)
        return minutes < 60 ? "\(minutes) min" : "\(minutes / 60) godz. \(minutes % 60) min"
    }

    static func describe(_ entry: Entry) -> String {
        guard entry.count.total > 0 else { return "ani razu" }
        let times = entry.count.total == 1 ? "1 raz" : "\(entry.count.total) razy"
        return "\(times), \(number(entry.perHour)) na godzinę, na zablokowanym ekranie \(entry.count.locked)"
    }

    var summary: String {
        "Zbadany czas w kieszeni: \(Self.time(seconds)), w tym z zablokowanym ekranem \(Self.time(lockedSeconds)). Włożenia do kieszeni: \(stays). Mimowolne gesty: \(total)."
    }

    func report(disabled: Set<String>) -> String {
        var rows = ["Raport mimowolnych gestów w kieszeni", summary, ""]
        for (index, entry) in ranking.enumerated() {
            let state = disabled.contains(entry.id) ? " (wyłączony)" : ""
            rows.append("\(index + 1). \(entry.gesture.reportName): \(Self.describe(entry))\(state)")
        }
        return rows.joined(separator: "\n")
    }
}
