import Foundation

/// Gest: liczba palców na ekranie, kierunek i kąt obrotu wokół dłuższej osi telefonu.
struct TurnGesture: Hashable, Identifiable {
    let fingers: Int
    /// W prawo: prawa krawędź telefonu idzie w dół.
    let right: Bool
    let angle: Int

    /// Krótki kod do logu, np. 2P180: dwa palce, w prawo, 180 stopni.
    var id: String { "\(fingers)\(right ? "P" : "L")\(angle)" }

    var name: String {
        "\(Self.fingersName(fingers)), \(right ? "prawo" : "lewo") \(angle)"
    }

    static func fingersName(_ count: Int) -> String {
        switch count {
        case 0: "Bez palca"
        case 1: "1 palec"
        case 2...4: "\(count) palce"
        default: "\(count) palców"
        }
    }

    static let all: [TurnGesture] = (0...3).flatMap { fingers in
        [90, 180].flatMap { angle in
            [false, true].map { TurnGesture(fingers: fingers, right: $0, angle: angle) }
        }
    }
}

/// Jedna próba zmierzona przez rozpoznawanie.
struct TurnAttempt {
    enum Outcome { case recognized(TurnGesture), tooSmall, noReturn }

    let outcome: Outcome
    /// Największe wychylenie w stopniach; plus oznacza prawo.
    let peak: Double
    /// Największe obroty wokół pozostałych osi: krótszej (x) i prostopadłej do ekranu (z).
    let peakX: Double
    let peakZ: Double
    let minFingers: Int
    let maxFingers: Int
    /// Czas od początku ruchu do największego wychylenia i od niego do końca, w milisekundach.
    let outMs: Int
    let backMs: Int
    /// Przebieg obrotu co 50 ms, w dziesiątkach stopni.
    let trace: [Int]
}

/// Rozpoznaje obrót i powrót na podstawie żyroskopu. Kąt powstaje z sumowania prędkości,
/// więc działa tak samo przy telefonie leżącym i trzymanym pionowo.
struct GestureRecognizer {
    enum Event {
        /// Etap 1: telefon doszedł do kąta wybranego gestu.
        case reached
        /// Etap 2: telefon wrócił albo próba się nie udała.
        case finished(TurnAttempt)
    }

    static let startAngle = 20.0
    static let ignoredBelow = 35.0
    static let threshold90 = 60.0
    static let threshold180 = 135.0
    static let timeout = 6.0

    private enum Phase { case idle, turning, settling }

    /// Kąt wybranego gestu: od niego zależy, kiedy zgłosić etap 1.
    var targetAngle = 90

    private var phase = Phase.idle
    private var x = 0.0, y = 0.0, z = 0.0
    private var quiet = 0.0
    private var time = 0.0, peakTime = 0.0, nextTrace = 0.0
    private var peak = 0.0, peakX = 0.0, peakZ = 0.0
    private var reached = false
    private var fingerCounts: [Int: Int] = [:]
    private var trace: [Int] = []

    mutating func reset() {
        self = GestureRecognizer(targetAngle: targetAngle)
    }

    init(targetAngle: Int = 90) {
        self.targetAngle = targetAngle
    }

    /// Prędkości w stopniach na sekundę, `dt` w sekundach.
    mutating func add(rateX: Double, rateY: Double, rateZ: Double, dt: Double, fingers: Int) -> Event? {
        guard dt > 0, dt < 0.5 else { reset(); return nil }
        x += rateX * dt
        y += rateY * dt
        z += rateZ * dt
        let speed = (rateX * rateX + rateY * rateY + rateZ * rateZ).squareRoot()

        switch phase {
        case .idle:
            quiet = speed < 15 ? quiet + dt : 0
            if abs(y) >= Self.startAngle {
                phase = .turning
                time = 0; peakTime = 0; nextTrace = 0
                peak = 0; peakX = 0; peakZ = 0
                reached = false
                fingerCounts = [:]
                trace = []
                return follow(dt: 0, fingers: fingers)
            }
            // W spoczynku bieżące położenie staje się nowym zerem.
            if quiet >= 0.3 { zero() }
            return nil
        case .turning:
            return follow(dt: dt, fingers: fingers)
        case .settling:
            quiet = speed < 30 ? quiet + dt : 0
            if quiet >= 0.2 { zero(); phase = .idle }
            return nil
        }
    }

    private mutating func zero() {
        x = 0; y = 0; z = 0; quiet = 0
    }

    private mutating func follow(dt: Double, fingers: Int) -> Event? {
        time += dt
        fingerCounts[fingers, default: 0] += 1
        if abs(y) > abs(peak) { peak = y; peakTime = time }
        if abs(x) > abs(peakX) { peakX = x }
        if abs(z) > abs(peakZ) { peakZ = z }
        if time >= nextTrace {
            trace.append(Int((y / 10).rounded()))
            nextTrace += 0.05
        }

        // Z dużego obrotu trudniej wrócić dokładnie, więc dopuszczalna różnica rośnie z kątem.
        let returned = y * peak <= 0 || abs(y) < max(15, abs(peak) * 0.25)
        if returned {
            phase = .settling
            quiet = 0
            guard abs(peak) >= Self.ignoredBelow else { return nil }
            guard abs(peak) >= Self.threshold90 else { return .finished(attempt(.tooSmall)) }
            // Liczy się ta liczba palców, która była na ekranie najdłużej.
            let held = fingerCounts.max { ($0.value, $0.key) < ($1.value, $1.key) }?.key ?? 0
            let gesture = TurnGesture(fingers: held, right: peak > 0,
                                      angle: abs(peak) >= Self.threshold180 ? 180 : 90)
            return .finished(attempt(.recognized(gesture)))
        }
        if time > Self.timeout {
            phase = .settling
            quiet = 0
            return abs(peak) >= Self.ignoredBelow ? .finished(attempt(.noReturn)) : nil
        }
        if !reached, abs(y) >= (targetAngle == 180 ? Self.threshold180 : Self.threshold90) {
            reached = true
            return .reached
        }
        return nil
    }

    private func attempt(_ outcome: TurnAttempt.Outcome) -> TurnAttempt {
        TurnAttempt(outcome: outcome, peak: peak, peakX: peakX, peakZ: peakZ,
                    minFingers: fingerCounts.keys.min() ?? 0, maxFingers: fingerCounts.keys.max() ?? 0,
                    outMs: Int(peakTime * 1000), backMs: Int((time - peakTime) * 1000), trace: trace)
    }
}
