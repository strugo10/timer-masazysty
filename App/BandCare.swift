import Foundation

/// Kiedy przypomnieć o ładowaniu: raz po zejściu do progu i ponownie co kolejne pięć procent.
struct BatteryReminder: Codable, Equatable {
    static let limits = [0, 5, 10, 15, 20, 30]
    static let step = 5

    /// Poziom przy ostatnim przypomnieniu.
    private(set) var last: Int?

    /// Prawda, gdy trzeba przypomnieć. `limit` zero wyłącza przypomnienia.
    mutating func add(level: Int, isCharging: Bool, limit: Int) -> Bool {
        // Naładowana opaska zaczyna od nowa. Zapas chroni przed wahaniem wokół progu.
        if isCharging || level > limit + Self.step { last = nil }
        guard limit > 0, !isCharging, level <= limit else { return false }
        if let last, level > last - Self.step { return false }
        last = level
        return true
    }
}

/// Rozpoznaje machanie ręką po liczniku kroków i odróżnia je od marszu.
struct WaveTracker {
    /// Co robić, gdy ręka macha, bo użytkownik idzie.
    enum Walk: String, CaseIterable {
        /// Jeden sygnał na początku ruchu, a następny dopiero po przerwie.
        case once
        /// Sygnał tylko wtedy, gdy ręka szybko się zatrzyma. Marsz nie daje żadnego.
        case short
        /// Po każdej krótkiej przerwie, tak jak do wersji 6.0.
        case every

        var name: String {
            switch self {
            case .once: "Raz, na początku marszu"
            case .short: "Wcale, liczy się tylko krótkie machanie"
            case .every: "Po każdym zatrzymaniu ręki"
            }
        }
    }

    static let stepOptions = [2, 3, 4, 5, 6, 10, 15, 20]
    /// Ile sekund bez marszu, zanim machanie zadziała ponownie.
    static let restOptions = [10, 20, 30, 60, 120, 300]
    /// Tyle sekund bez nowych kroków zaczyna liczenie od zera.
    static let gap = 8.0
    /// Tyle sekund spokoju kończy krótkie machanie.
    static let stop = 4.0
    /// Dłuższy ruch to już marsz.
    static let longest = 15.0
    /// Tyle kroków w czasie przerwy nie przeszkadza: to zwykłe ruchy ręki.
    static let stray = 2

    let needed: Int
    let walk: Walk
    let rest: Double
    private var last: Int?
    private var recent: [(time: Double, steps: Int)] = []
    private var began = 0.0, lastChange = -Double.infinity
    private var count = 0
    private var isArmed = true
    /// Krótkie machanie czeka, aż ręka się zatrzyma. Trzeba wtedy wołać `tick`.
    private(set) var isPending = false

    init(needed: Int = 10, walk: Walk = .once, rest: Double = 30) {
        self.needed = needed
        self.walk = walk
        self.rest = walk == .every ? Self.gap : rest
    }

    /// Prawda w chwili, gdy machanie ma wykonać czynność.
    mutating func add(steps: Int, time: Double) -> Bool {
        defer { last = steps }
        guard let last, steps > last else { return false }
        recent.removeAll { time - $0.time > rest }
        if !isArmed, !isPending {
            let isCalm = walk == .every ? time - lastChange > rest : recent.reduce(0) { $0 + $1.steps } <= Self.stray
            if isCalm {
                isArmed = true
                count = 0
            }
        }
        if time - lastChange > Self.gap { count = 0 }
        if count == 0 { began = time }
        lastChange = time
        count += steps - last
        recent.append((time, steps - last))
        if isPending {
            if time - began > Self.longest { isPending = false }
            return false
        }
        guard isArmed, count >= needed else { return false }
        isArmed = false
        isPending = walk == .short
        return !isPending
    }

    /// Prawda, gdy krótkie machanie właśnie się skończyło.
    mutating func tick(time: Double) -> Bool {
        guard isPending, time - lastChange >= Self.stop else { return false }
        isPending = false
        return true
    }
}
