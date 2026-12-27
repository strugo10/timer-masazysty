import Foundation

/// Stuknięcia i przesunięcia jednym lub kilkoma palcami, takie jak w TalkBacku na Androidzie.
struct TouchGesture: Hashable, Identifiable {
    enum Direction: String, CaseIterable {
        case up = "G", down = "D", left = "L", right = "P"

        var name: String {
            switch self {
            case .up: "w górę"
            case .down: "w dół"
            case .left: "w lewo"
            case .right: "w prawo"
            }
        }

        var opposite: Direction {
            switch self {
            case .up: .down
            case .down: .up
            case .left: .right
            case .right: .left
            }
        }
    }

    enum Shape: Hashable {
        /// Z przytrzymaniem: palce zostają na ekranie po ostatnim stuknięciu.
        case tap(count: Int, hold: Bool)
        /// Jeden kierunek albo dwa bez odrywania palca.
        case swipe([Direction])
    }

    let fingers: Int
    let shape: Shape

    /// Kod do logu, np. 2S3: dwa palce, potrójne stuknięcie; 1M-GP: jeden palec w górę, potem w prawo.
    var id: String {
        switch shape {
        case .tap(let count, let hold): "\(fingers)S\(count)\(hold ? "T" : "")"
        case .swipe(let directions): "\(fingers)M-\(directions.map(\.rawValue).joined())"
        }
    }

    var shapeName: String {
        switch shape {
        case .tap(1, true): return "przytrzymanie"
        case .tap(let count, let hold):
            return ["stuknięcie", "podwójne stuknięcie", "potrójne stuknięcie"][min(3, count) - 1] + (hold ? " z przytrzymaniem" : "")
        case .swipe(let directions):
            guard directions.count > 1 else { return "przesunięcie \(directions[0].name)" }
            return directions[1] == directions[0].opposite ? "przesunięcie \(directions[0].name) i z powrotem"
                : "przesunięcie \(directions[0].name), potem \(directions[1].name)"
        }
    }

    var name: String { "\(Gesture.fingersName(fingers)), \(shapeName)" }

    /// Co ten gest robi w TalkBacku bez zmian w ustawieniach.
    var talkBack: String? { Self.meanings[id] }

    private static let meanings = [
        "1S2": "uruchamia element", "1S2T": "przytrzymuje element",
        "1M-P": "następny element", "1M-L": "poprzedni element",
        "1M-G": "zmienia wartość lub przechodzi wstecz", "1M-D": "zmienia wartość lub przechodzi dalej",
        "1M-GD": "następny element sterujący czytaniem", "1M-DG": "poprzedni element sterujący czytaniem",
        "1M-PL": "suwak w górę", "1M-LP": "suwak w dół",
        "1M-GL": "ekran główny", "1M-DL": "wstecz", "1M-LG": "ostatnie aplikacje", "1M-PD": "powiadomienia",
        "1M-DP": "menu TalkBacka", "1M-PG": "polecenia głosowe", "1M-LD": "szukanie na ekranie",
        "2S1": "wstrzymuje lub wznawia mowę", "2S2": "odtwarza lub wstrzymuje media", "2S3": "czyta od następnego elementu",
        "2M-G": "przewija", "2M-D": "przewija", "2M-L": "przewija w bok", "2M-P": "przewija w bok",
        "3S1": "menu TalkBacka", "3S1T": "szukanie na ekranie",
        "3M-G": "poprzedni element sterujący czytaniem", "3M-D": "następny element sterujący czytaniem",
        "4S1": "ćwiczenie gestów", "4S2": "pomoc TalkBacka"
    ]

    struct Group: Identifiable {
        let id: String
        let gestures: [TouchGesture]
    }

    /// Główne gesty TalkBacka, od najprostszych.
    static let groups: [Group] = {
        func taps(_ fingers: Int, _ list: [(Int, Bool)]) -> [TouchGesture] {
            list.map { TouchGesture(fingers: fingers, shape: .tap(count: $0.0, hold: $0.1)) }
        }
        func swipes(_ fingers: Int) -> [TouchGesture] {
            Direction.allCases.map { TouchGesture(fingers: fingers, shape: .swipe([$0])) }
        }
        let back = Direction.allCases.map { TouchGesture(fingers: 1, shape: .swipe([$0, $0.opposite])) }
        let angles = Direction.allCases.flatMap { first in
            Direction.allCases.filter { $0 != first && $0 != first.opposite }.map { TouchGesture(fingers: 1, shape: .swipe([first, $0])) }
        }
        return [
            Group(id: "TalkBack: 1 palec, stuknięcia i przesunięcia", gestures: taps(1, [(2, false), (2, true), (3, false)]) + swipes(1)),
            Group(id: "TalkBack: 1 palec, tam i z powrotem", gestures: back),
            Group(id: "TalkBack: 1 palec, przesunięcia pod kątem", gestures: angles),
            Group(id: "TalkBack: 2 palce", gestures: taps(2, [(1, false), (2, false), (2, true), (3, false)]) + swipes(2)),
            Group(id: "TalkBack: 3 palce", gestures: taps(3, [(1, false), (1, true), (2, false), (3, false)]) + swipes(3)),
            Group(id: "TalkBack: 4 palce", gestures: taps(4, [(1, false), (2, false)]) + swipes(4))
        ]
    }()

    static let all = groups.flatMap(\.gestures)
}

/// Rozpoznaje te gesty z położeń palców. Bez UIKit, żeby dało się go sprawdzić w testach.
struct TouchGestureTracker {
    enum Outcome: Equatable {
        case recognized(TouchGesture)
        /// Palce coś zrobiły, ale nie jest to żaden znany gest.
        case unclear
    }

    /// Mniejszy ruch to jeszcze stuknięcie, w punktach ekranu.
    static let slop = 30.0
    /// Dłuższe dotknięcie to przytrzymanie.
    static let holdTime = 0.5
    /// Tyle sekund czeka na następne stuknięcie.
    static let nextTap = 0.35
    /// Tyle razy droga przez róg jest dłuższa od prostej, gdy przesunięcie ma dwa kierunki.
    static let bend = 1.15

    private var paths: [Int: [CGPoint]] = [:]
    private var active: Set<Int> = []
    private var began = 0.0
    private var most = 0
    private var isBlocked = false
    private var pending: (fingers: Int, count: Int, time: Double)?

    var isTouching: Bool { !active.isEmpty }

    mutating func began(_ id: Int, at point: CGPoint, time: Double) {
        if active.isEmpty {
            paths = [:]
            began = time
            most = 0
            isBlocked = false
        }
        active.insert(id)
        paths[id] = [point]
        most = max(most, active.count)
    }

    mutating func moved(_ id: Int, to point: CGPoint) { paths[id]?.append(point) }

    /// Wynik po oderwaniu ostatniego palca. Stuknięcia czekają jeszcze na `tick`, bo mogą być następne.
    mutating func ended(_ id: Int, at point: CGPoint, time: Double) -> Outcome? {
        guard active.remove(id) != nil else { return nil }
        paths[id]?.append(point)
        guard active.isEmpty else { return nil }
        guard !isBlocked else {
            pending = nil
            return nil
        }
        let moved = paths.values.filter { Self.reach($0) >= Self.slop }
        guard moved.isEmpty else {
            pending = nil
            // Większość palców ma się przesuwać, a nie leżeć.
            guard moved.count * 2 > most, let longest = moved.max(by: { Self.reach($0) < Self.reach($1) }),
                  let directions = Self.directions(longest) else { return .unclear }
            return .recognized(TouchGesture(fingers: most, shape: .swipe(directions)))
        }
        let count = pending?.fingers == most ? (pending?.count ?? 0) + 1 : 1
        pending = nil
        if time - began >= Self.holdTime { return .recognized(TouchGesture(fingers: most, shape: .tap(count: min(3, count), hold: true))) }
        if count >= 3 { return .recognized(TouchGesture(fingers: most, shape: .tap(count: 3, hold: false))) }
        pending = (most, count, time)
        return nil
    }

    /// Wołać regularnie: oddaje stuknięcia, po których nie przyszło następne.
    mutating func tick(time: Double) -> TouchGesture? {
        guard active.isEmpty, let done = pending, time - done.time >= Self.nextTap else { return nil }
        pending = nil
        return TouchGesture(fingers: done.fingers, shape: .tap(count: done.count, hold: false))
    }

    /// Te palce należą do innego gestu, np. obrotu telefonu albo zsunięcia.
    mutating func cancel() {
        isBlocked = true
        pending = nil
    }

    /// System przerwał dotyk, więc nie wiadomo, które palce zostały.
    mutating func reset() { self = TouchGestureTracker() }

    // MARK: Kształt

    private static func distance(_ a: CGPoint, _ b: CGPoint) -> Double { hypot(Double(a.x - b.x), Double(a.y - b.y)) }

    /// Najdalszy punkt od początku.
    private static func reach(_ path: [CGPoint]) -> Double { path.map { distance($0, path[0]) }.max() ?? 0 }

    private static func direction(_ from: CGPoint, _ to: CGPoint) -> TouchGesture.Direction {
        let x = Double(to.x - from.x), y = Double(to.y - from.y)
        return abs(x) > abs(y) ? (x > 0 ? .right : .left) : (y > 0 ? .down : .up)
    }

    /// Jeden kierunek albo dwa, gdy droga ma wyraźny róg. Nil przy ruchu, który nie układa się w żadne z nich.
    static func directions(_ path: [CGPoint]) -> [TouchGesture.Direction]? {
        guard let start = path.first, let end = path.last,
              let corner = path.max(by: { distance(start, $0) + distance($0, end) < distance(start, $1) + distance($1, end) }) else { return nil }
        let first = distance(start, corner), second = distance(corner, end), straight = distance(start, end)
        let length = zip(path, path.dropFirst()).reduce(0) { $0 + distance($1.0, $1.1) }
        // Zygzak i kółko są dużo dłuższe niż droga przez jeden róg.
        guard length <= (first + second) * 1.45 + 20 else { return nil }
        guard first + second > straight * bend, min(first, second) >= max(25, max(first, second) * 0.25) else {
            return straight >= slop ? [direction(start, end)] : [direction(start, corner)]
        }
        let one = direction(start, corner), two = direction(corner, end)
        return one == two ? [direction(start, end)] : [one, two]
    }
}
