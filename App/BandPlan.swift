import Foundation

/// Ustawienia opaski, wspólne dla wszystkich timerów.
struct BandSettings: Codable, Equatable {
    enum Mode: String, CaseIterable, Codable {
        case off, notifications, direct
    }

    var mode = Mode.notifications
    /// Tryb bezpośredni. Pola dodane później są opcjonalne, żeby odczytać starszy zapis.
    var style: BandStyle?
    /// Ile bzyknięć ma dziesiątka i sygnał końca oraz ile trwa długa wibracja, w milisekundach.
    var longBuzzes: Int?
    var endBuzzes: Int?
    var longWave: Int?
    /// Przerwa między elementami sygnału, w milisekundach.
    var pause = 500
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
    static let buzzCounts = [2, 3, 4, 5, 6]
    static let longWaves = [1000, 1500, 2000, 3000]
    /// Średnia wibracja: wyraźnie dłuższa od krótkiej (0,1 s) i wyraźnie krótsza od długiej.
    static let middleWave = 700
    static let pauses = [300, 500, 700, 800, 1000, 1500, 2000]

    /// Jak długo ma trwać połączenie, żeby opaska bzyknęła dokładnie tyle razy. Koniec wypada w środku przerwy.
    func callLength(buzzes: Int) -> Int {
        max(100, usedTiming.length(buzzes: buzzes) + (trim ?? 0))
    }

    var usedTiming: BandTiming { timing ?? .typical }

    /// O ile sekund wcześniej zacząć, żeby po obudzeniu opaski sygnał przyszedł na czas.
    var wakeLead: Double { wake != BandWake.none ? 1.5 : 0 }

    private static let key = "band"

    static var current: BandSettings {
        get {
            UserDefaults.standard.data(forKey: key)
                .flatMap { try? JSONDecoder().decode(BandSettings.self, from: $0) } ?? BandSettings()
        }
        set {
            if let data = try? JSONEncoder().encode(newValue) { UserDefaults.standard.set(data, forKey: key) }
        }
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
        case .long(let length): length > BandSettings.middleWave ? "długa" : "średnia"
        }
    }
}

/// Jak zapisać minuty wibracją.
enum BandStyle: String, CaseIterable, Codable {
    case mixed, series, lengths

    var name: String {
        switch self {
        case .mixed: "Stuknięcie i serie"
        case .series: "Serie bzyknięć"
        case .lengths: "Trzy długości, niepewne"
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
        let count = settings.longBuzzes ?? 3, length = settings.longWave ?? 2000
        return marks.map { mark in
            switch (settings.style ?? .series, mark) {
            case (.series, .hour): .buzzes(count * 2)
            case (.series, .ten): .buzzes(count)
            case (.series, _): .buzzes(1)
            case (.lengths, .five): .long(BandSettings.middleWave)
            case (.lengths, .hour): .long(length * 2)
            case (.lengths, .ten): .long(length)
            case (.lengths, .minute), (.mixed, .minute): .short
            case (.mixed, .five): .buzzes(2)
            case (.mixed, .ten): .buzzes(settings.longBuzzes ?? 5)
            case (.mixed, .hour): .buzzes(12)
            }
        }
    }

    /// Pary, żeby nie pomylić finiszu z interwałem.
    static func finish(_ settings: BandSettings) -> [BandBeat] {
        // Pojedyncza para to pięć minut.
        if settings.style == .mixed { return Array(repeating: .buzzes(2), count: max(2, settings.finishCount)) }
        return settings.style == .lengths
            ? Array(repeating: .long(BandSettings.middleWave), count: settings.finishCount * 2)
            : Array(repeating: .buzzes(2), count: settings.finishCount)
    }

    static func end(_ settings: BandSettings) -> [BandBeat] {
        // Jeden długi dzwonek nie pomyli się z dziesiątkami.
        if settings.style == .mixed { return [.buzzes(settings.endCount * (settings.endBuzzes ?? 6))] }
        // Długie na koniec są o sekundę dłuższe, żeby nie pomylić ich z dziesiątkami.
        return Array(repeating: settings.style == .lengths ? .long((settings.longWave ?? 2000) + 1000) : .buzzes(settings.endBuzzes ?? 4),
              count: settings.endCount)
    }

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
