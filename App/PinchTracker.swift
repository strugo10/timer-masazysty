import Foundation

/// Rozpoznaje zsunięcie i rozsunięcie od dwóch do pięciu palców. Bez UIKit, żeby dało się go sprawdzić w testach.
struct PinchTracker {
    struct Limits {
        /// Średnia odległość palców od ich środka względem początkowej.
        let open, close: Double
        /// Najmniejsza zmiana tej odległości, w punktach ekranu.
        let change: Double
        /// Ile razy środek palców może przesunąć się dalej, niż zmieniła się ich odległość.
        var drift = 1.6
    }

    struct Pinch: Equatable {
        let fingers: Int
        let open: Bool
    }

    /// Osobno dla każdej liczby palców, bo przy czterech i pięciu jest mniej miejsca na ruch.
    static let limits: [Int: Limits] = [
        2: Limits(open: 1.25, close: 0.8, change: 20, drift: 2),
        // Zsuwane palce wędrują razem w górę lub w dół. Potarcie, które zamyka panel, robi się dwoma, więc tu można pozwolić na więcej.
        3: Limits(open: 1.2, close: 0.85, change: 18, drift: 3),
        4: Limits(open: 1.2, close: 0.85, change: 18, drift: 3), 5: Limits(open: 1.2, close: 0.85, change: 18, drift: 3)
    ]
    /// Tyle sekund po dołożeniu palca zaczyna się pomiar, bo palce nie dotykają ekranu równocześnie.
    static let settling = 0.1

    private var count = 0
    private var readyAt = 0.0
    private var start: (center: CGPoint, spread: Double)?
    private var drift = 0.0, change = 0.0
    /// Po rozpoznaniu, oderwaniu palca lub przerwaniu trzeba oderwać wszystkie palce.
    private var isBlocked = false

    /// Palce wyraźnie się zsuwają lub rozsuwają, więc nie jest to potarcie.
    var isPinching: Bool { !isBlocked && abs(change) >= 12 && abs(change) * (Self.limits[count]?.drift ?? 1.6) > drift }

    /// Położenia wszystkich palców na ekranie po każdej zmianie. Zwraca gest tylko raz, w chwili rozpoznania.
    mutating func update(_ points: [CGPoint], time: Double) -> Pinch? {
        guard !points.isEmpty else {
            self = PinchTracker()
            return nil
        }
        guard !isBlocked else { return nil }
        if points.count < count {
            isBlocked = true
            return nil
        }
        if points.count > count {
            count = points.count
            readyAt = time + Self.settling
            start = nil
            drift = 0
            change = 0
            return nil
        }
        guard let limits = Self.limits[count] else { return nil }
        let center = Self.center(points), spread = Self.spread(points, center)
        guard let start else {
            if time >= readyAt { self.start = (center, spread) }
            return nil
        }
        drift = max(drift, Self.distance(center, start.center))
        change = spread - start.spread
        guard abs(change) >= limits.change, abs(change) * limits.drift > drift, start.spread > 0 else { return nil }
        let ratio = spread / start.spread
        guard ratio >= limits.open || ratio <= limits.close else { return nil }
        isBlocked = true
        return Pinch(fingers: count, open: ratio > 1)
    }

    /// System przerwał dotyk albo palce robią coś innego.
    mutating func cancel() { isBlocked = true }

    private static func center(_ points: [CGPoint]) -> CGPoint {
        var x = 0.0, y = 0.0
        for point in points {
            x += Double(point.x)
            y += Double(point.y)
        }
        return CGPoint(x: x / Double(points.count), y: y / Double(points.count))
    }

    private static func distance(_ a: CGPoint, _ b: CGPoint) -> Double {
        let x = Double(a.x - b.x), y = Double(a.y - b.y)
        return (x * x + y * y).squareRoot()
    }

    private static func spread(_ points: [CGPoint], _ center: CGPoint) -> Double {
        var sum = 0.0
        for point in points { sum += distance(point, center) }
        return sum / Double(points.count)
    }
}
