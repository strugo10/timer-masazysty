/// Jeden sygnał w trakcie sesji.
struct Signal {
    let minute: Int
    /// Liczba wibracji: 1 co 5 min, 2 co 10 min, 3 co 15 min. Zero to krótkie stuknięcie dla innego interwału.
    let pulses: Int
}

/// System sygnałów: każda wibracja oznacza 5 minut. Gdy interwały się pokrywają,
/// wygrywa dłuższy, więc w 30. minucie przychodzą trzy wibracje, a nie dwie.
enum SignalPlan {
    static let marks = [5, 10, 15]
    static let intervals = [1, 2, 5, 10, 15, 20, 30]
    /// Koniec sesji ma o jedną wibrację więcej niż najdłuższy interwał.
    static let endPulses = 4
    /// iOS przechowuje najwyżej 64 zaplanowane powiadomienia na aplikację.
    static let maxRequests = 64

    static func signals(total: Int, intervals: [Int]) -> [Signal] {
        (1..<max(1, total)).compactMap { minute in
            let hits = intervals.filter { $0 > 0 && minute % $0 == 0 }
            guard !hits.isEmpty else { return nil }
            return Signal(minute: minute, pulses: hits.map(pulses).max() ?? 0)
        }
    }

    static func pulses(_ interval: Int) -> Int {
        marks.contains(interval) ? interval / 5 : 0
    }

    /// Zamienia na zero interwały, które się powtarzają albo nie pasują do czasu sesji.
    static func valid(_ intervals: [Int], total: Int) -> [Int] {
        // Dłuższe mają pierwszeństwo, bo zajmują mniej powiadomień.
        var kept: [Int] = []
        for interval in intervals.sorted(by: >) where interval > 0 && interval < total && !kept.contains(interval) {
            if fits(signals(total: total, intervals: kept + [interval])) { kept.append(interval) }
        }
        return intervals.map { interval in
            guard let index = kept.firstIndex(of: interval) else { return 0 }
            kept.remove(at: index)
            return interval
        }
    }

    /// Czy każdy sygnał dostanie swoje powiadomienie.
    static func fits(_ signals: [Signal]) -> Bool {
        signals.count + endPulses <= maxRequests
    }

    /// Czy zmieszczą się też wszystkie powtórzone wibracje.
    static func fitsAllPulses(_ signals: [Signal]) -> Bool {
        signals.reduce(endPulses) { $0 + max(1, $1.pulses) } <= maxRequests
    }
}
