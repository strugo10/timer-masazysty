import Foundation

/// Ustawienia opaski, wspólne dla wszystkich timerów.
struct BandSettings: Codable, Equatable {
    enum Mode: String, CaseIterable, Codable {
        case off, notifications, direct
    }

    var mode = Mode.notifications
    /// Polecenie wibracji w trybie bezpośrednim. Nil oznacza, że nie było testu; opcjonalne, żeby odczytać starszy zapis.
    var method: BandMethod?
    /// Liczba wibracji przy interwale w trybie powiadomień. Zero oznacza tyle, ile elementów ma sygnał.
    var signalCount = 1
    var finishCount = 2
    var endCount = 3
    /// Odstęp między powiadomieniami, w sekundach.
    var gap = 3
    /// Długości w trybie bezpośrednim, w milisekundach.
    var short = 200
    var long = 600
    var pause = 300
    /// Ile razy powtórzyć cały sygnał interwału w trybie bezpośrednim.
    var repeats = 1

    static let signalCounts = [1, 2, 3, 4, 0]
    static let counts = Array(1...6)
    static let gaps = [2, 3, 4, 5]
    static let shorts = [100, 150, 200, 250, 300, 400, 500]
    static let longs = [400, 600, 800, 1000, 1200, 1500]
    static let pauses = [100, 200, 300, 400, 500, 700, 1000]
    static let repeatOptions = [1, 2, 3]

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

/// Seria jednakowych wibracji opaski. Czasy w milisekundach.
struct BandVibration: Equatable {
    var on: Int
    var off: Int
    var count: Int
    /// Dodatkowa przerwa przed następną serią.
    var rest = 0

    var duration: Int { (on + off) * count + rest }

    /// Polecenie dla opasek Mi Band 2-4: znacznik, długość i przerwa (od młodszego bajtu), liczba.
    var bytes: [UInt8] {
        [0xFF, UInt8(on & 255), UInt8(on >> 8 & 255), UInt8(off & 255), UInt8(off >> 8 & 255), UInt8(count)]
    }
}

/// Zamienia sygnały sesji na wibracje opaski w trybie bezpośrednim.
enum BandPlan {
    struct Event: Equatable {
        /// Sekunda sesji.
        let second: Double
        let vibrations: [BandVibration]
    }

    static func signal(_ marks: [SignalMark], _ settings: BandSettings) -> [BandVibration] {
        var once: [BandVibration] = []
        for mark in marks {
            let on = switch mark {
            case .hour: settings.long * 2
            case .ten: settings.long
            case .five: settings.short
            case .minute: max(50, settings.short / 2)
            }
            if once.last?.on == on { once[once.count - 1].count += 1 } else {
                once.append(BandVibration(on: on, off: settings.pause, count: 1))
            }
        }
        if !once.isEmpty { once[once.count - 1].rest = 1000 }
        return Array(repeating: once, count: settings.repeats).flatMap { $0 }
    }

    /// Cały sygnał jako jeden wzór, na przemian wibracja i przerwa, bez ciszy na końcu.
    static func segments(_ vibrations: [BandVibration]) -> [BandSegment] {
        var output: [BandSegment] = []
        for vibration in vibrations {
            for _ in 0..<vibration.count {
                output += [BandSegment(vibrate: true, ms: vibration.on), BandSegment(vibrate: false, ms: vibration.off)]
            }
            if !output.isEmpty { output[output.count - 1].ms += vibration.rest }
        }
        return Array(output.dropLast())
    }

    /// Finisz: szybkie pary, żeby nie pomylić go z interwałem.
    static func finish(_ settings: BandSettings) -> [BandVibration] {
        Array(repeating: BandVibration(on: settings.short, off: 100, count: 2, rest: 400), count: settings.finishCount)
    }

    static func end(_ settings: BandSettings) -> [BandVibration] {
        [BandVibration(on: settings.long * 2, off: settings.pause, count: settings.endCount)]
    }

    /// Wszystkie sygnały sesji po kolei; ostatni to koniec.
    static func events(for preset: TimerPreset, _ settings: BandSettings) -> [Event] {
        var events = SignalPlan.signals(for: preset).map {
            Event(second: Double($0.minute) * 60, vibrations: signal($0.marks, settings))
        }
        if preset.finishPercent > 0 {
            events.append(Event(second: preset.seconds - Double(preset.finishSeconds), vibrations: finish(settings)))
        }
        events.append(Event(second: preset.seconds, vibrations: end(settings)))
        return events.sorted { $0.second < $1.second }
    }
}
