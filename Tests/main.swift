import Foundation

// Próby rozpoznawania na sztucznych ruchach. Uruchamia je GitHub Actions przed kompilacją.
var failures = 0
func check(_ condition: Bool, _ name: String) {
    print(condition ? "OK   \(name)" : "BŁĄD \(name)")
    if !condition { failures += 1 }
}

/// Obrót do `peak` stopni, przytrzymanie i powrót do `end`; palce podaje funkcja czasu.
func run(target: Int, peak: Double, end: Double = 0, turn: Double = 0.4, hold: Double = 0.1,
         fingers: (Double) -> Int = { _ in 0 }) -> (order: String, attempts: [TurnAttempt]) {
    var recognizer = GestureRecognizer(targetAngle: target)
    let dt = 0.01
    var order = "", attempts: [TurnAttempt] = []
    var t = -0.5
    while t < turn * 2 + hold + 1 {
        let rate = t < 0 ? 0 : t < turn ? peak / turn : t < turn + hold ? 0
            : t < turn * 2 + hold ? (end - peak) / turn : 0
        switch recognizer.add(rateX: rate * 0.1, rateY: rate, rateZ: 0, dt: dt, fingers: fingers(t)) {
        case .reached: order += "1"
        case .finished(let attempt): order += "2"; attempts.append(attempt)
        case nil: break
        }
        t += dt
    }
    return (order, attempts)
}

func recognized(_ attempts: [TurnAttempt]) -> String {
    guard attempts.count == 1, case .recognized(let gesture) = attempts[0].outcome else { return "-" }
    return gesture.id
}

check(TurnGesture.all.count == 16 && Set(TurnGesture.all.map(\.id)).count == 16, "16 różnych gestów")
for gesture in TurnGesture.all {
    let result = run(target: gesture.angle, peak: Double(gesture.right ? gesture.angle : -gesture.angle),
                     fingers: { _ in gesture.fingers })
    check(recognized(result.attempts) == gesture.id && result.order == "12", gesture.name)
}
check(recognized(run(target: 180, peak: 170, end: 30).attempts) == "0P180", "niedokładny powrót ze 180")
check(recognized(run(target: 90, peak: -80, end: 15).attempts) == "0L90", "niedokładny powrót z 90")
check(recognized(run(target: 90, peak: 90, turn: 0.12, hold: 0).attempts) == "0P90", "szybki ruch")
check(recognized(run(target: 90, peak: 90, fingers: { $0 < 0.6 ? 2 : 1 }).attempts) == "2P90", "palec oderwany pod koniec")
check(run(target: 180, peak: 100).order == "2", "za mały kąt dla 180 nie daje etapu 1")
check(run(target: 90, peak: 25).attempts.isEmpty, "drobny ruch pominięty")
let small = run(target: 90, peak: 45).attempts
if small.count == 1, case .tooSmall = small[0].outcome { check(true, "za mały obrót") } else { check(false, "za mały obrót") }
let held = run(target: 90, peak: 90, hold: 8).attempts
if let first = held.first, case .noReturn = first.outcome { check(true, "brak powrotu") } else { check(false, "brak powrotu") }

let sample = run(target: 180, peak: 180, fingers: { _ in 3 }).attempts[0]
let line = GestureLog.line(number: 1, expected: TurnGesture(fingers: 3, right: true, angle: 180), attempt: sample)
print(line)
let urls = GestureLog.issueURLs(header: "Nagłówek", lines: Array(repeating: line, count: 150))
print("Części: \(urls.count), najdłuższy adres: \(urls.map(\.absoluteString.count).max() ?? 0)")
check(!urls.isEmpty && urls.allSatisfy { $0.absoluteString.count <= GestureLog.maxURLLength }, "długość adresów")
let bodies = urls.compactMap { URLComponents(url: $0, resolvingAgainstBaseURL: false)?.queryItems?.last?.value }
check(bodies.reduce(0) { $0 + $1.components(separatedBy: "\n1;3P180").count - 1 } == 150, "wszystkie próby w częściach")
check(GestureLog.issueURLs(header: "", lines: []).isEmpty, "pusty log")

exit(failures == 0 ? 0 : 1)
