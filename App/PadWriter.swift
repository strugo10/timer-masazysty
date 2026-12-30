import Foundation

/// Zbiera kreski pisane jednym palcem. Kończy znak, gdy palec przez chwilę nie wraca. Bez UIKit, żeby dało się go sprawdzić w testach.
struct PadWriter {
    /// Tyle sekund po oderwaniu palca kończy znak, żeby zdążyć z następną kreską.
    static let pause = 1.0
    /// Dopiero dłuższy ruch jest kreską, a krótszy zwykłym położeniem palca.
    static let slop = 20.0

    /// Przy samym pisaniu dłoń oparta o ekran nie przeszkadza. Na wspólnym panelu drugi palec oznacza inny gest.
    let ignoresOthers: Bool
    private(set) var strokes: [[CGPoint]] = []
    /// Kiedy zaczął się bieżący znak.
    private(set) var began = 0.0
    private var touching: Set<Int> = []
    private var pen: Int?
    private var lastLift = 0.0
    private var isBlocked = false

    init(ignoresOthers: Bool = false) { self.ignoresOthers = ignoresOthers }

    /// Czy palec już coś narysował, a nie tylko leży.
    var hasInk: Bool {
        strokes.contains { stroke in
            guard let first = stroke.first else { return false }
            return stroke.contains { hypot(Double($0.x - first.x), Double($0.y - first.y)) > Self.slop }
        }
    }

    mutating func began(_ finger: Int, at point: CGPoint, time: Double) {
        touching.insert(finger)
        if touching.count > 1, !ignoresOthers { return cancel() }
        guard pen == nil, !isBlocked else { return }
        if strokes.isEmpty { began = time }
        pen = finger
        strokes.append([point])
    }

    mutating func moved(_ finger: Int, to point: CGPoint) {
        guard pen == finger, !strokes.isEmpty else { return }
        strokes[strokes.count - 1].append(point)
    }

    mutating func ended(_ finger: Int, time: Double) {
        touching.remove(finger)
        if pen == finger {
            pen = nil
            lastLift = time
        }
        if touching.isEmpty { isBlocked = false }
    }

    /// Palce robią coś innego. Pisać można znowu po oderwaniu wszystkich.
    mutating func cancel() {
        strokes = []
        pen = nil
        isBlocked = !touching.isEmpty
    }

    /// Gotowy znak, oddawany raz.
    mutating func take(time: Double) -> [[CGPoint]]? {
        guard touching.isEmpty, !strokes.isEmpty, time - lastLift >= Self.pause else { return nil }
        defer { strokes = [] }
        return strokes
    }
}
