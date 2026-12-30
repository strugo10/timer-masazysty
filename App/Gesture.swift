import Foundation

/// Gest: ruch telefonu i liczba palców na ekranie.
struct Gesture: Hashable, Identifiable {
    enum Kind { case turn, tilt, stab, pinch }

    enum Motion: Hashable {
        /// Obrót wokół dłuższej osi. W prawo: prawa krawędź idzie w dół.
        case turn(right: Bool, angle: Int)
        /// Odchylenie o 90 stopni z pozycji pionowej, portem ładowania w dół.
        case tilt(Direction)
        /// Pchnięcie: krótki ruch całym telefonem i powrót. Liczy się kierunek pierwszego ruchu.
        case stab(Pose, Push)
        /// Rozsunięcie albo zsunięcie palców na ekranie. Telefon się nie rusza.
        case pinch(open: Bool)

        var kind: Kind {
            switch self {
            case .turn: .turn
            case .tilt: .tilt
            case .stab: .stab
            case .pinch: .pinch
            }
        }
    }

    enum Direction: String, CaseIterable {
        case forward = "OP", back = "OT", left = "OL", right = "OR"

        var name: String {
            switch self {
            case .forward: "w przód"
            case .back: "w tył"
            case .left: "w lewo"
            case .right: "w prawo"
            }
        }
    }

    /// Do przodu: w stronę górnej krawędzi telefonu, a gdy stoi pionowo, w stronę jego tyłu, czyli od siebie.
    enum Push: String, CaseIterable {
        /// Litery w kodach. D zostało z wersji, w której był tylko ten kierunek.
        case forward = "F", back = "D"

        var name: String { self == .forward ? "do przodu" : "do tyłu" }
    }

    enum Pose: String, CaseIterable {
        case screenUp = "G", screenDown = "D", leftEdge = "L", rightEdge = "R", upright = "P"

        var name: String {
            switch self {
            case .screenUp: "ekran w górę"
            case .screenDown: "ekran w dół"
            case .leftEdge: "na lewej krawędzi"
            case .rightEdge: "na prawej krawędzi"
            case .upright: "telefon pionowo"
            }
        }
    }

    let fingers: Int
    let motion: Motion

    /// Krótki kod do logu, np. 2P180: dwa palce, w prawo, 180 stopni.
    var id: String {
        switch motion {
        case .turn(let right, let angle): "\(fingers)\(right ? "P" : "L")\(angle)"
        case .tilt(let direction): "\(fingers)\(direction.rawValue)"
        case .stab(let pose, let push): "\(fingers)\(push.rawValue)\(pose.rawValue)"
        case .pinch(let open): "\(fingers)\(open ? "RO" : "ZS")"
        }
    }

    /// Nazwa samego ruchu, bez palców.
    var motionName: String {
        switch motion {
        case .turn(let right, let angle): "\(right ? "prawo" : "lewo") \(angle)"
        case .tilt(let direction): "odchylenie \(direction.name)"
        case .stab(let pose, let push): "pchnięcie \(push.name), \(pose.name)"
        case .pinch(let open): open ? "rozsunięcie palców" : "zsunięcie palców"
        }
    }

    /// Pełna nazwa do raportu.
    var reportName: String {
        switch motion {
        case .turn(let right, let angle): "Obrót \(right ? "w prawo" : "w lewo") o \(angle)"
        case .tilt(let direction): "Odchylenie \(direction.name)"
        case .stab(let pose, let push): "Pchnięcie \(push.name), \(pose.name)"
        case .pinch(let open): open ? "Rozsunięcie palców" : "Zsunięcie palców"
        }
    }

    var name: String { "\(Self.fingersName(fingers)), \(motionName)" }

    static func fingersName(_ count: Int) -> String {
        switch count {
        case 0: "Bez palca"
        case 1: "1 palec"
        case 2...4: "\(count) palce"
        default: "\(count) palców"
        }
    }

    struct Group: Identifiable {
        let id: String
        let gestures: [Gesture]
    }

    static let groups: [Group] = turns + tilts + pushes

    private static let turns: [Group] = (0...3).map { fingers in
        Group(id: "Obroty: " + fingersName(fingers).lowercased(), gestures: [90, 180].flatMap { angle in
            [false, true].map { Gesture(fingers: fingers, motion: .turn(right: $0, angle: angle)) }
        })
    }

    /// Z palcami tylko w tył i w przód.
    private static let tilts: [Group] = (0...3).map { (fingers: Int) -> Group in
        let directions: [Direction] = fingers == 0 ? Direction.allCases : [.back, .forward]
        return Group(id: "Odchylenia z pozycji pionowej: " + fingersName(fingers).lowercased(),
                     gestures: directions.map { Gesture(fingers: fingers, motion: .tilt($0)) })
    }

    private static let pushes: [Group] = (0...1).flatMap { (fingers: Int) -> [Group] in
        Push.allCases.map { (push: Push) -> Group in
            Group(id: "Pchnięcia \(push.name): " + fingersName(fingers).lowercased(),
                  gestures: Pose.allCases.map { Gesture(fingers: fingers, motion: .stab($0, push)) })
        }
    }

    /// Ruchy telefonu, które zna czujnik. Korzystają z nich diagnostyka i test gestów.
    static let all = groups.flatMap(\.gestures)

    static let pinchGroups: [Group] = (2...5).map { fingers in
        Group(id: "Zsuwanie i rozsuwanie: " + fingersName(fingers).lowercased(),
              gestures: [true, false].map { Gesture(fingers: fingers, motion: .pinch(open: $0)) })
    }

    /// Gesty na ekranie, tylko do przypisywania czynności.
    static let pinches = pinchGroups.flatMap(\.gestures)
}

/// Jedna próba zmierzona przez rozpoznawanie.
struct Attempt {
    enum Outcome: Equatable {
        case recognized(Gesture)
        case small, noReturn, turned
    }

    let kind: Gesture.Kind
    let outcome: Outcome
    /// Trzy pomiary zależne od rodzaju ruchu, opisane w legendzie logu.
    let metrics: [String]
    let minFingers: Int
    let maxFingers: Int
    /// Czas tam i z powrotem w milisekundach.
    let outMs: Int
    let backMs: Int
    let trace: [Int]
}
