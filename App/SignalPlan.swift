/// Jeden sygnał w trakcie sesji.
struct Signal: Equatable {
    let minute: Int
    let sound: SignalSound
    let marks: [SignalMark]

    /// Na zablokowanym ekranie wszystkie wibracje są jednakowe, więc zostaje ich liczba.
    /// Pojedyncze minuty pominięte, bo trwałyby zbyt długo.
    var lockedPulses: Int { max(1, marks.filter { $0 != .minute }.count) }
}

/// Rozkład sygnałów w sesji i podział limitu powiadomień.
enum SignalPlan {
    static let intervals = [1, 2, 5, 10, 15, 20, 30]
    static let endPulses = 4
    static let finishPulses = 2
    /// iOS przechowuje najwyżej 64 zaplanowane powiadomienia na aplikację.
    /// Jedno zostaje dla diagnostyki gestów.
    static let maxRequests = 63

    static func signals(for preset: TimerPreset) -> [Signal] {
        let intervals = preset.validIntervals.filter { $0.minutes > 0 }.sorted { $0.minutes > $1.minutes }
        return (1..<max(1, preset.minutes)).compactMap { minute in
            // Gdy interwały się pokrywają, wygrywa dłuższy.
            guard let longest = intervals.first(where: { minute % $0.minutes == 0 }) else { return nil }
            // Finisz zastępuje sygnał, który wypadłby w tej samej chwili.
            if preset.finishPercent > 0, (preset.minutes - minute) * 60 == preset.finishSeconds { return nil }
            let marks = preset.system == .elapsed ? elapsed(minute) : interval(longest.minutes)
            return Signal(minute: minute, sound: longest.sound, marks: marks)
        }
    }

    /// Ile minut minęło: godziny, dziesiątki, piątka i pojedyncze minuty.
    static func elapsed(_ minute: Int) -> [SignalMark] {
        let rest = minute % 60
        return Array(repeating: .hour, count: minute / 60)
            + Array(repeating: .ten, count: rest / 10)
            + Array(repeating: .five, count: rest % 10 / 5)
            + Array(repeating: .minute, count: rest % 5)
    }

    static func interval(_ minutes: Int) -> [SignalMark] {
        [5, 10, 15].contains(minutes) ? Array(repeating: .five, count: minutes / 5) : [.minute]
    }

    /// Zamienia na zero interwały, które się powtarzają albo nie pasują do czasu sesji.
    static func valid(_ intervals: [Int], total: Int) -> [Int] {
        // Dłuższe mają pierwszeństwo, bo zajmują mniej powiadomień.
        var kept: [Int] = []
        for interval in intervals.sorted(by: >) where interval > 0 && interval < total && !kept.contains(interval) {
            let minutes = (1..<total).filter { minute in (kept + [interval]).contains { minute % $0 == 0 } }
            // Oprócz sygnałów muszą się zmieścić finisz i koniec.
            if minutes.count + 2 <= maxRequests { kept.append(interval) }
        }
        return intervals.map { interval in
            guard let index = kept.firstIndex(of: interval) else { return 0 }
            kept.remove(at: index)
            return interval
        }
    }
}
