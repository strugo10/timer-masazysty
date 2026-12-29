import Foundation

struct Vector {
    var x = 0.0, y = 0.0, z = 0.0

    var length: Double { (x * x + y * y + z * z).squareRoot() }
    var largest: Double { max(abs(x), abs(y), abs(z)) }

    static func + (a: Vector, b: Vector) -> Vector { Vector(x: a.x + b.x, y: a.y + b.y, z: a.z + b.z) }
    static func * (a: Vector, k: Double) -> Vector { Vector(x: a.x * k, y: a.y * k, z: a.z * k) }

    func dot(_ b: Vector) -> Double { x * b.x + y * b.y + z * b.z }

    /// Kąt między wektorami w stopniach.
    func angle(to b: Vector) -> Double {
        let lengths = length * b.length
        guard lengths > 0 else { return 0 }
        return acos(max(-1, min(1, dot(b) / lengths))) * 180 / .pi
    }
}

/// Jeden odczyt czujników w osiach telefonu: x w prawo, y do góry, z od ekranu.
struct MotionSample {
    /// Stopnie na sekundę.
    var rate = Vector()
    /// Kierunek grawitacji, długość około 1.
    var gravity = Vector(x: 0, y: 0, z: -1)
    /// Przyspieszenie bez grawitacji, w g.
    var acceleration = Vector()
    var dt = 0.01
    var fingers = 0
}

/// Zbiera to, co wspólne dla każdej próby: czas, palce i przebieg.
private struct Recording {
    static let maxTrace = 70

    let step: Double
    private(set) var time = 0.0
    private var next = 0.0
    private var fingers: [Int: Int] = [:]
    private var trace: [Int] = []

    init(step: Double) { self.step = step }

    mutating func add(_ value: Double, fingers count: Int, dt: Double) {
        time += dt
        fingers[count, default: 0] += 1
        if time >= next, trace.count < Self.maxTrace {
            trace.append(Int(value.rounded()))
            next += step
        }
    }

    /// Liczy się ta liczba palców, która była na ekranie najdłużej.
    var held: Int { fingers.max { ($0.value, $0.key) < ($1.value, $1.key) }?.key ?? 0 }

    func attempt(_ kind: Gesture.Kind, _ outcome: Attempt.Outcome, metrics: [String], turnTime: Double) -> Attempt {
        Attempt(kind: kind, outcome: outcome, metrics: metrics,
                minFingers: fingers.keys.min() ?? 0, maxFingers: fingers.keys.max() ?? 0,
                outMs: Int(turnTime * 1000), backMs: Int((time - turnTime) * 1000), trace: trace)
    }
}

/// Rozpoznaje obroty, odchylenia i pchnięcia. Każdy rodzaj śledzony jest osobno.
struct GestureRecognizer {
    enum Event {
        /// Etap 1: telefon doszedł do celu. Podaje gesty, które mogą z tego wyjść.
        case reached([Gesture.Motion])
        /// Etap 2: telefon wrócił albo próba się nie udała.
        case finished(Attempt)
    }

    /// Wybrany gest; brak oznacza rozpoznawanie wszystkich.
    private(set) var expected: Gesture?
    private var turn: TurnTracker
    private var tilt: TiltTracker
    private var stab = StabTracker()

    init(expected: Gesture? = nil, upright: Vector = TiltTracker.vertical) {
        self.expected = expected
        var angle = 90
        if case .turn(_, let expectedAngle)? = expected?.motion { angle = expectedAngle }
        turn = TurnTracker(targetAngle: angle)
        tilt = TiltTracker(upright: upright)
    }

    mutating func add(_ sample: MotionSample) -> [Event] {
        guard sample.dt > 0, sample.dt < 0.5 else {
            self = GestureRecognizer(expected: expected, upright: tilt.upright)
            return []
        }
        let found: [(Gesture.Kind, Event?)] = [
            (.turn, turn.add(sample)), (.tilt, tilt.add(sample)), (.stab, stab.add(sample))
        ]
        return found.compactMap { kind, event -> Event? in
            switch event {
            case nil:
                return nil
            case .reached:
                return expected == nil || expected?.motion.kind == kind ? event : nil
            case .finished(let attempt):
                if case .recognized = attempt.outcome { return event }
                // Nieudane próby mają sens tylko wtedy, gdy wiadomo, co miało wyjść.
                return expected?.motion.kind == kind ? event : nil
            }
        }
    }
}

/// Obrót wokół dłuższej osi. Kąt powstaje z sumowania prędkości żyroskopu,
/// więc działa tak samo przy telefonie leżącym i trzymanym pionowo.
struct TurnTracker {
    static let startAngle = 20.0
    static let ignoredBelow = 35.0
    /// Progi sprawdzone na 213 próbach: obroty o 90 dawały 60-132, a o 180 dawały 139-211 stopni.
    static let threshold90 = 60.0
    static let threshold180 = 135.0
    static let timeout = 6.0

    private enum Phase { case idle, turning, settling }

    let targetAngle: Int
    private var phase = Phase.idle
    private var angle = Vector(), peak = Vector()
    private var quiet = 0.0, peakTime = 0.0
    private var reached = false
    private var recording = Recording(step: 0.05)

    init(targetAngle: Int) { self.targetAngle = targetAngle }

    mutating func add(_ sample: MotionSample) -> GestureRecognizer.Event? {
        angle = angle + sample.rate * sample.dt
        let speed = sample.rate.length
        switch phase {
        case .idle:
            quiet = speed < 15 ? quiet + sample.dt : 0
            if abs(angle.y) >= Self.startAngle {
                phase = .turning
                peak = Vector()
                peakTime = 0
                reached = false
                recording = Recording(step: 0.05)
                return follow(sample)
            }
            // W spoczynku bieżące położenie staje się nowym zerem.
            if quiet >= 0.3 { angle = Vector(); quiet = 0 }
            return nil
        case .turning:
            return follow(sample)
        case .settling:
            quiet = speed < 30 ? quiet + sample.dt : 0
            if quiet >= 0.2 { angle = Vector(); quiet = 0; phase = .idle }
            return nil
        }
    }

    private mutating func follow(_ sample: MotionSample) -> GestureRecognizer.Event? {
        recording.add(angle.y / 10, fingers: sample.fingers, dt: sample.dt)
        if abs(angle.y) > abs(peak.y) { peak.y = angle.y; peakTime = recording.time }
        if abs(angle.x) > abs(peak.x) { peak.x = angle.x }
        if abs(angle.z) > abs(peak.z) { peak.z = angle.z }

        // Z dużego obrotu trudniej wrócić dokładnie, więc dopuszczalna różnica rośnie z kątem.
        if angle.y * peak.y <= 0 || abs(angle.y) < max(15, abs(peak.y) * 0.25) {
            settle()
            guard abs(peak.y) >= Self.ignoredBelow else { return nil }
            guard abs(peak.y) >= Self.threshold90, abs(peak.y) > max(abs(peak.x), abs(peak.z)) else {
                return finish(.small)
            }
            let angle = abs(peak.y) >= Self.threshold180 ? 180 : 90
            return finish(.recognized(Gesture(fingers: recording.held, motion: .turn(right: peak.y > 0, angle: angle))))
        }
        if recording.time > Self.timeout {
            settle()
            return abs(peak.y) >= Self.ignoredBelow ? finish(.noReturn) : nil
        }
        if !reached, abs(angle.y) >= (targetAngle == 180 ? Self.threshold180 : Self.threshold90) {
            reached = true
            return .reached([90, 180].map { .turn(right: angle.y > 0, angle: $0) })
        }
        return nil
    }

    private mutating func settle() {
        phase = .settling
        quiet = 0
    }

    private func finish(_ outcome: Attempt.Outcome) -> GestureRecognizer.Event {
        .finished(recording.attempt(.turn, outcome,
                                    metrics: ["y\(Int(peak.y))", "x\(Int(peak.x))", "z\(Int(peak.z))"],
                                    turnTime: peakTime))
    }
}

/// Odchylenie z pozycji pionowej. Kąt liczony jest od kierunku grawitacji zapisanego przy kalibracji.
struct TiltTracker {
    static let vertical = Vector(x: 0, y: -1, z: 0)
    static let uprightWithin = 20.0
    static let startAngle = 25.0
    static let ignoredBelow = 35.0
    static let threshold = 60.0
    static let timeout = 6.0

    private enum Phase { case waiting, ready, tilting }

    let upright: Vector
    private var phase = Phase.waiting
    private var still = 0.0
    private var peak = 0.0, peakTime = 0.0, spin = 0.0, spinPeak = 0.0
    private var direction = Gesture.Direction.forward
    private var reached = false
    private var recording = Recording(step: 0.05)

    init(upright: Vector) { self.upright = upright }

    mutating func add(_ sample: MotionSample) -> GestureRecognizer.Event? {
        let angle = sample.gravity.angle(to: upright)
        switch phase {
        case .waiting:
            still = angle < Self.uprightWithin ? still + sample.dt : 0
            if still >= 0.2 { phase = .ready }
            return nil
        case .ready:
            guard angle >= Self.startAngle else { return nil }
            phase = .tilting
            peak = 0; peakTime = 0; spin = 0; spinPeak = 0
            reached = false
            recording = Recording(step: 0.05)
        case .tilting:
            break
        }

        recording.add(angle / 10, fingers: sample.fingers, dt: sample.dt)
        spin += sample.rate.y * sample.dt
        spinPeak = max(spinPeak, abs(spin))
        if angle > peak {
            peak = angle
            peakTime = recording.time
            direction = Self.direction(of: sample.gravity, from: upright)
        }
        if angle < max(Self.uprightWithin, peak * 0.25) {
            wait()
            guard peak >= Self.ignoredBelow else { return nil }
            guard peak >= Self.threshold else { return finish(.small) }
            guard spinPeak < 60 else { return finish(.turned) }
            return finish(.recognized(Gesture(fingers: recording.held, motion: .tilt(direction))))
        }
        if recording.time > Self.timeout {
            wait()
            return peak >= Self.ignoredBelow ? finish(.noReturn) : nil
        }
        if !reached, angle >= Self.threshold {
            reached = true
            return .reached([.tilt(direction)])
        }
        return nil
    }

    /// Dokąd przesunęła się grawitacja: w przód leży ekranem w górę, w prawo stoi na prawej krawędzi.
    private static func direction(of gravity: Vector, from upright: Vector) -> Gesture.Direction {
        let x = gravity.x - upright.x, z = gravity.z - upright.z
        if abs(z) >= abs(x) { return z < 0 ? .forward : .back }
        return x < 0 ? .left : .right
    }

    private mutating func wait() {
        phase = .waiting
        still = 0
    }

    private func finish(_ outcome: Attempt.Outcome) -> GestureRecognizer.Event {
        .finished(recording.attempt(.tilt, outcome, metrics: ["k\(Int(peak))", direction.rawValue, "s\(Int(spinPeak))"],
                                    turnTime: peakTime))
    }
}

/// Pchnięcie do przodu lub do tyłu i powrót. Prędkość powstaje z sumowania przyspieszenia
/// i zeruje się w każdym bezruchu, więc błąd czujnika nie narasta.
struct StabTracker {
    /// Prędkości w metrach na sekundę, droga w metrach.
    static let startSpeed = 0.12
    static let requiredSpeed = 0.18
    static let minDistance = 0.02
    static let maxRotation = 35.0
    static let timeout = 2.5

    private enum Phase { case waiting, ready, there, back }

    private var phase = Phase.waiting
    private var quiet = 0.0
    private var pose: Gesture.Pose?
    private var push = Gesture.Push.forward
    /// Dodatnia w kierunku pierwszego ruchu, a przed jego początkiem do przodu.
    private var speed = 0.0
    private var distance = 0.0, maxSpeed = 0.0, minSpeed = 0.0, farthest = 0.0, turnTime = 0.0
    private var rotation = Vector()
    private var recording = Recording(step: 0.02)

    /// iOS podaje przyspieszenie z odwrotnym znakiem: ruch w stronę górnej krawędzi daje wartość ujemną.
    /// Pionowo trzymany telefon porusza się w poprzek ekranu, a w innych pozycjach wzdłuż dłuższej osi.
    static func forward(_ acceleration: Vector, _ pose: Gesture.Pose?) -> Double { pose == .upright ? acceleration.z : -acceleration.y }

    mutating func add(_ sample: MotionSample) -> GestureRecognizer.Event? {
        let still = sample.acceleration.length < 0.08 && sample.rate.length < 40
        quiet = still ? quiet + sample.dt : 0

        if phase == .waiting || phase == .ready {
            if quiet >= 0.12 {
                pose = Self.pose(sample.gravity)
                phase = pose == nil ? .waiting : .ready
                speed = 0
                rotation = Vector()
                push = .forward
                return nil
            }
            guard phase == .ready else { return nil }
        }

        speed += Self.forward(sample.acceleration, pose) * (push == .forward ? 1 : -1) * 9.81 * sample.dt
        rotation = rotation + sample.rate * sample.dt

        if phase == .ready {
            guard rotation.largest < Self.maxRotation else { phase = .waiting; return nil }
            guard abs(speed) >= Self.startSpeed else { return nil }
            recording = Recording(step: 0.02)
            distance = 0; maxSpeed = 0; minSpeed = 0; farthest = 0; turnTime = 0
            if speed < 0 {
                push = .back
                speed = -speed
            }
            phase = .there
        }

        recording.add(speed * 20, fingers: sample.fingers, dt: sample.dt)
        distance += speed * sample.dt
        farthest = max(farthest, distance)
        guard rotation.largest < Self.maxRotation else { return finish(.turned) }
        guard recording.time < Self.timeout else { return finish(phase == .back ? .noReturn : .small) }

        if phase == .there {
            maxSpeed = max(maxSpeed, speed)
            guard speed <= maxSpeed * 0.25 || quiet >= 0.12 else { return nil }
            guard maxSpeed >= Self.requiredSpeed, farthest >= Self.minDistance else { return finish(.small) }
            phase = .back
            turnTime = recording.time
            return .reached(pose.map { [.stab($0, push)] } ?? [])
        }
        // Przy zatrzymaniu na końcu ruchu błąd prędkości wraca do zera.
        if quiet >= 0.12, minSpeed > -Self.startSpeed { speed = 0 }
        minSpeed = min(minSpeed, speed)
        guard minSpeed <= -Self.startSpeed, speed >= minSpeed * 0.25 || quiet >= 0.12, let pose else { return nil }
        return finish(.recognized(Gesture(fingers: recording.held, motion: .stab(pose, push))))
    }

    private static func pose(_ gravity: Vector) -> Gesture.Pose? {
        if gravity.z < -0.75 { return .screenUp }
        if gravity.z > 0.75 { return .screenDown }
        if gravity.x < -0.75 { return .leftEdge }
        if gravity.x > 0.75 { return .rightEdge }
        if gravity.y < -0.75 { return .upright }
        return nil
    }

    private mutating func finish(_ outcome: Attempt.Outcome) -> GestureRecognizer.Event {
        phase = .waiting
        quiet = 0
        let metrics = ["v\(Int(maxSpeed * 100))", "w\(Int(minSpeed * 100))", "d\(Int(farthest * 1000))"]
        return .finished(recording.attempt(.stab, outcome, metrics: metrics, turnTime: turnTime))
    }
}

/// Kalibracja: telefon ma postać pionowo i bez ruchu przez sekundę.
struct Calibrator {
    enum Result { case waiting, done(Vector), failed }

    static let holdTime = 1.0
    static let timeout = 20.0
    static let maxLean = 35.0

    private var time = 0.0, held = 0.0
    private var sum = Vector()

    mutating func add(_ sample: MotionSample) -> Result {
        time += sample.dt
        if sample.rate.length < 12, sample.gravity.angle(to: TiltTracker.vertical) < Self.maxLean {
            held += sample.dt
            sum = sum + sample.gravity
        } else {
            held = 0
            sum = Vector()
        }
        if held >= Self.holdTime { return .done(sum * (1 / sum.length)) }
        return time >= Self.timeout ? .failed : .waiting
    }
}
