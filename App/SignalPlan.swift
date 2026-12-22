/// Jeden sygnał w trakcie sesji.
struct Signal {
    let minute: Int
    /// Liczba wibracji: 1 co 5 min, 2 co 10 min, 3 co 15 min. Zero to krótkie stuknięcie dla innego odstępu.
    let pulses: Int
}

/// System sygnałów: każda wibracja oznacza 5 minut. Gdy odstępy się pokrywają,
/// wygrywa dłuższy, więc w 30. minucie przychodzą trzy wibracje, a nie dwie.
enum SignalPlan {
    static let marks = [5, 10, 15]
    static let otherIntervals = [1, 2, 20, 30]
    /// Koniec sesji ma o jedną wibrację więcej niż najdłuższy odstęp.
    static let endPulses = 4
    /// iOS przechowuje najwyżej 64 zaplanowane powiadomienia na aplikację.
    static let maxRequests = 64

    static func signals(total: Int, marks: [Int], other: Int) -> [Signal] {
        (1..<max(1, total)).compactMap { minute in
            if let mark = marks.filter({ minute % $0 == 0 }).max() {
                return Signal(minute: minute, pulses: mark / 5)
            }
            return other > 0 && minute % other == 0 ? Signal(minute: minute, pulses: 0) : nil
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
