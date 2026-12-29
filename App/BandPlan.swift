import Foundation

/// Ustawienia wibracji, wspólne dla wszystkich timerów. `current` to ustawienia ogólne, a każda opaska połączona przez Bluetooth ma jeszcze własne.
struct BandSettings: Codable, Equatable {
    enum Mode: String, CaseIterable, Codable {
        case off, notifications, direct
    }

    var mode = Mode.notifications
    /// Tryb bezpośredni. Pola dodane później są opcjonalne, żeby odczytać starszy zapis.
    /// Ile bzyknięć ma minuta (zero to krótkie stuknięcie), pięć minut, dziesięć minut i koniec.
    var minuteBuzzes: Int?
    var fiveBuzzes: Int?
    var longBuzzes: Int?
    var endLength: Int?
    /// Przerwa między elementami sygnału, w milisekundach.
    var pause = 700
    /// Rytm zmierzony iPhone'em i poprawka czasu, w milisekundach.
    var timing: BandTiming?
    var trim: Int?
    /// Jak obudzić opaskę po dłuższej ciszy. Bez tego pierwsza seria zaczyna się z opóźnieniem i jest za krótka.
    var wake: BandWake?
    /// Liczba wibracji przy interwale w trybie powiadomień. Zero oznacza tyle, ile elementów ma sygnał.
    var signalCount = 1
    var finishCount = 2
    var endCount = 3
    /// Odstęp między powiadomieniami, w sekundach.
    var gap = 3

    static let signalCounts = [1, 2, 3, 4, 0]
    static let counts = Array(1...6)
    static let gaps = [2, 3, 4, 5]
    static let pauses = [300, 500, 700, 800, 1000, 1500, 2000]

    // Dłuższy czas ma zawsze więcej bzyknięć, więc sygnałów nie da się ustawić tak samo.
    var minute: Int { minuteBuzzes ?? 0 }
    var five: Int { max(fiveBuzzes ?? 2, minute + 1) }
    var ten: Int { max(longBuzzes ?? 5, five + 1) }
    var ending: Int { max(endLength ?? 7, ten + 2) }

    static let minuteOptions = [0, 1]
    var fiveOptions: [Int] { Array(minute + 1...4) }
    var tenOptions: [Int] { Array(five + 1...8) }
    var endOptions: [Int] { Set([4, 5, 6, 7, 8, 10, 12, 15, 18].filter { $0 >= ten + 2 } + [ending]).sorted() }

    /// Np. Krótkie stuknięcie, 5 bzyknięć.
    static func text(_ count: Int) -> String {
        switch count {
        case 0: "Krótkie stuknięcie"
        case 1: "1 bzyknięcie"
        case 2...4: "\(count) bzyknięcia"
        default: "\(count) bzyknięć"
        }
    }

    /// Np. 5 s, 7 bzyknięć.
    func endText(_ count: Int) -> String {
        "\(Int((Double(usedTiming.period * (count - 1) + usedTiming.buzz) / 1000).rounded())) s, \(Self.text(count))"
    }

    static func finishText(_ pairs: Int) -> String {
        "Stuknięcie i \(pairs) \(pairs == 1 ? "para" : pairs < 5 ? "pary" : "par") bzyknięć"
    }

    /// Jak długo ma trwać połączenie, żeby opaska bzyknęła dokładnie tyle razy. Koniec wypada w środku przerwy.
    func callLength(buzzes: Int) -> Int {
        max(100, usedTiming.length(buzzes: buzzes) + (trim ?? 0))
    }

    var usedTiming: BandTiming { timing ?? .typical }

    /// O ile sekund wcześniej zacząć, żeby po obudzeniu opaski sygnał przyszedł na czas.
    var wakeLead: Double { wake != BandWake.none ? 1.5 : 0 }

    /// Sposób wywołania wibracji w opaskach Huami.
    var way: BandHuami.Way?

    private static let key = "band"

    static var current: BandSettings {
        get { load(key) ?? BandSettings() }
        set { newValue.save(key) }
    }

    /// Ustawienia jednej opaski, jeśli już je ma.
    static func own(_ id: String) -> BandSettings? { load("\(key)-\(id)") }
    func saveOwn(_ id: String) { save("\(Self.key)-\(id)") }
    static func removeOwn(_ id: String) { UserDefaults.standard.removeObject(forKey: "\(key)-\(id)") }

    private static func load(_ key: String) -> BandSettings? {
        UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(BandSettings.self, from: $0) }
    }

    private func save(_ key: String) { if let data = try? JSONEncoder().encode(self) { UserDefaults.standard.set(data, forKey: key) } }

    /// Opaska Huami przyjmuje dokładną długość wibracji i nie wymaga budzenia.
    static var huami: BandSettings {
        var settings = BandSettings()
        settings.mode = .direct
        settings.timing = BandHuami.timing
        settings.wake = BandWake.none
        settings.pause = 700
        return settings
    }
}

/// Sposób obudzenia opaski przed pierwszą serią.
enum BandWake: String, Codable {
    /// Pytanie o baterię albo połączenie zakończone, zanim opaska zdąży bzyknąć.
    case none, ping, call

    var name: String {
        switch self {
        case .none: "bez budzenia"
        case .ping: "pytaniem o baterię"
        case .call: "krótkim połączeniem"
        }
    }
}

/// Sygnały, które można wypróbować.
enum BandSignal: String, CaseIterable {
    case interval, finish, end

    var name: String {
        switch self {
        case .interval: "Sprawdź interwał"
        case .finish: "Sprawdź finisz"
        case .end: "Sprawdź koniec"
        }
    }
}

extension BandSettings {
    /// Liczba wibracji w trybie powiadomień. Dla liczby zależnej od sygnału przykładem jest 25 minut.
    func count(for signal: BandSignal) -> Int {
        switch signal {
        case .interval where signalCount == 0:
            Signal(minute: 25, sound: .none, marks: SignalPlan.elapsed(25)).lockedPulses
        case .interval: signalCount
        case .finish: finishCount
        case .end: endCount
        }
    }
}

func vibrationsText(_ count: Int) -> String {
    let form = switch count {
    case 1: "wibracja"
    case 2...4: "wibracje"
    default: "wibracji"
    }
    return "\(count) \(form)"
}

/// Element sygnału na opasce w trybie bezpośrednim.
enum BandBeat: Equatable {
    /// Około 0,1 s.
    case short
    /// Równe bzyknięcia po 0,3 s, jedno po drugim.
    case buzzes(Int)
    /// Jedna ciągła wibracja, w milisekundach.
    case long(Int)

    /// Zapis w logu: k, liczba bzyknięć albo d i długość.
    var code: String {
        switch self {
        case .short: "k"
        case .buzzes(let count): "\(count)"
        case .long(let length): "d\(length)"
        }
    }

    var name: String {
        switch self {
        case .short: "krótka"
        case .buzzes(let count): "\(count)"
        case .long: "długa"
        }
    }
}

/// Zamienia sygnały sesji na wibracje opaski w trybie bezpośrednim.
enum BandPlan {
    struct Event: Equatable {
        /// Sekunda sesji.
        let second: Double
        /// Powiadomienie iPhone'a o tej samej chwili.
        let id: String
        let beats: [BandBeat]
    }

    static func signal(_ marks: [SignalMark], _ settings: BandSettings) -> [BandBeat] {
        marks.map { mark in
            switch mark {
            case .hour: .buzzes(max(12, settings.ten + 2))
            case .ten: .buzzes(settings.ten)
            case .five: .buzzes(settings.five)
            case .minute: beat(settings.minute)
            }
        }
    }

    static func beat(_ count: Int) -> BandBeat { count == 0 ? .short : .buzzes(count) }

    /// Minuty zapisuje się od największych, więc stuknięcie przed bzyknięciami zawsze oznacza finisz.
    static func finish(_ settings: BandSettings) -> [BandBeat] {
        [.short] + Array(repeating: .buzzes(2), count: settings.finishCount)
    }

    static func end(_ settings: BandSettings) -> [BandBeat] { [.buzzes(settings.ending)] }

    /// Przybliżony czas odtwarzania w milisekundach, z zapasem na opóźnienia opaski.
    static func duration(_ beats: [BandBeat], _ settings: BandSettings) -> Int {
        beats.map { beat in
            let length = switch beat {
            case .short: 1000
            case .buzzes(let count): settings.callLength(buzzes: count)
            case .long(let length): length
            }
            return length + settings.pause + 700
        }.reduce(0, +)
    }

    /// Wszystkie sygnały sesji po kolei; ostatni to koniec.
    static func events(for preset: TimerPreset, _ settings: BandSettings) -> [Event] {
        var events = SignalPlan.signals(for: preset).map { Event(second: Double($0.minute) * 60, id: "signal-\($0.minute)", beats: signal($0.marks, settings)) }
        if preset.finishPercent > 0 {
            events.append(Event(second: preset.seconds - Double(preset.finishSeconds), id: "finish", beats: finish(settings)))
        }
        events.append(Event(second: preset.seconds, id: "end", beats: end(settings)))
        return events.sorted { $0.second < $1.second }
    }
}
