import Foundation

/// Jeden stoper. Czas liczony jest z dat, więc biegnie także po zamknięciu aplikacji.
struct Stopwatch: Codable, Equatable {
    struct Past: Codable, Equatable {
        let elapsed: Double
        let laps: [Double]
    }

    var name: String?
    var color: TileColor?
    /// Czas sprzed ostatniego wznowienia, w sekundach.
    var elapsed = 0.0
    var started: Date?
    /// Czasy od początku, w chwili każdego międzyczasu.
    var laps: [Double] = []
    /// Co ile sekund podawać czas. Zero oznacza wcale.
    var every = 0
    var onBand = false
    /// Stan sprzed wyzerowania, do cofnięcia pomyłki.
    var past: Past?

    /// Tyle stoperów jest na start.
    static let count = 3
    static let everyOptions = [0, 5, 10, 15, 30, 60, 120, 300, 600]

    var isRunning: Bool { started != nil }
    var isEmpty: Bool { !isRunning && elapsed == 0 }

    func time(at date: Date) -> Double { elapsed + (started.map { max(0, date.timeIntervalSince($0)) } ?? 0) }

    mutating func start(at date: Date) {
        guard started == nil else { return }
        started = date
        past = nil
    }

    mutating func stop(at date: Date) {
        elapsed = time(at: date)
        started = nil
    }

    /// Zwraca czas od poprzedniego międzyczasu.
    mutating func lap(at date: Date) -> Double {
        let now = time(at: date), length = now - (laps.last ?? 0)
        laps.append(now)
        return length
    }

    mutating func reset(at date: Date) {
        past = Past(elapsed: time(at: date), laps: laps)
        elapsed = 0
        started = nil
        laps = []
    }

    mutating func undoReset() {
        guard let past, isEmpty else { return }
        elapsed = past.elapsed
        laps = past.laps
        self.past = nil
    }

    /// Długości kolejnych okrążeń.
    var lapLengths: [Double] { zip(laps, [0] + laps).map { $0 - $1 } }

    /// Kiedy podać czas następnym razem, w sekundach stopera.
    func nextCall(after time: Double) -> Double? {
        every > 0 ? ((time / Double(every) + 0.001).rounded(.down) + 1) * Double(every) : nil
    }

    /// Np. 2:05,3 albo 1:02:05,3.
    static func text(_ time: Double) -> String {
        let tenths = Int(time * 10), seconds = tenths / 10
        let end = String(format: "%02d,%d", seconds % 60, tenths % 10)
        return seconds < 3600 ? "\(seconds / 60):\(end)" : String(format: "%d:%02d:", seconds / 3600, seconds / 60 % 60) + end
    }

    /// Do odczytania z dokładnością do dziesiątej sekundy, np. 2 minuty 5,3 sekundy.
    static func spoken(_ time: Double) -> String {
        let tenths = Int(time * 10)
        if tenths % 10 == 0 { return spokenTime(tenths / 10) }
        let minutes = tenths / 600
        return (minutes > 0 ? spokenDuration(minutes) + " " : "") + "\(tenths / 10 % 60),\(tenths % 10) sekundy"
    }
}
