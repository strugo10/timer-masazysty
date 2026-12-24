import Foundation

// Próby rozpoznawania na sztucznych ruchach. Uruchamia je GitHub Actions przed kompilacją.
var failures = 0
func check(_ condition: Bool, _ name: String) {
    print(condition ? "OK   \(name)" : "BŁĄD \(name)")
    if !condition { failures += 1 }
}

let dt = 0.01
let gravities: [Gesture.Pose: Vector] = [
    .screenUp: Vector(x: 0, y: 0, z: -1), .screenDown: Vector(x: 0, y: 0, z: 1),
    .leftEdge: Vector(x: -1, y: 0, z: 0), .rightEdge: Vector(x: 1, y: 0, z: 0)
]

func play(_ samples: [MotionSample], expected: Gesture?) -> (order: String, attempts: [Attempt]) {
    var recognizer = GestureRecognizer(expected: expected)
    var order = "", attempts: [Attempt] = []
    for sample in samples {
        for event in recognizer.add(sample) {
            switch event {
            case .reached: order += "1"
            case .finished(let attempt): order += "2"; attempts.append(attempt)
            }
        }
    }
    return (order, attempts)
}

func recognized(_ attempts: [Attempt]) -> String {
    guard attempts.count == 1, case .recognized(let gesture) = attempts[0].outcome else { return "-" }
    return gesture.id
}

func still(_ seconds: Double, gravity: Vector, fingers: Int = 0) -> [MotionSample] {
    Array(repeating: MotionSample(gravity: gravity, dt: dt, fingers: fingers), count: Int(seconds / dt))
}

/// Obrót do `peak` stopni, przytrzymanie i powrót do `end`, z telefonem leżącym na początku ekranem w górę.
func turn(peak: Double, end: Double = 0, time: Double = 0.4, hold: Double = 0.1,
          fingers: (Double) -> Int = { _ in 0 }) -> [MotionSample] {
    var samples = still(0.6, gravity: gravities[.screenUp]!, fingers: fingers(0))
    var angle = 0.0, t = 0.0
    while t < time * 2 + hold + 1 {
        let rate = t < time ? peak / time : t < time + hold ? 0 : t < time * 2 + hold ? (end - peak) / time : 0
        angle += rate * dt
        let a = angle * .pi / 180
        samples.append(MotionSample(rate: Vector(x: rate * 0.1, y: rate, z: 0),
                                    gravity: Vector(x: sin(a), y: 0, z: -cos(a)), dt: dt, fingers: fingers(t)))
        t += dt
    }
    return samples
}

/// Odchylenie z pionu o `peak` stopni w podaną stronę i powrót.
func tilt(_ direction: Gesture.Direction, peak: Double, time: Double = 0.5) -> [MotionSample] {
    var samples = still(0.6, gravity: TiltTracker.vertical)
    var t = 0.0
    while t < time * 2 + 1 {
        let angle = (t < time ? t / time : max(0, 2 - t / time)) * peak
        let rate = t < time ? peak / time : t < time * 2 ? -peak / time : 0
        let a = angle * .pi / 180
        let sample: MotionSample = switch direction {
        case .forward: MotionSample(rate: Vector(x: -rate), gravity: Vector(x: 0, y: -cos(a), z: -sin(a)))
        case .back: MotionSample(rate: Vector(x: rate), gravity: Vector(x: 0, y: -cos(a), z: sin(a)))
        case .left: MotionSample(rate: Vector(z: rate), gravity: Vector(x: -sin(a), y: -cos(a), z: 0))
        case .right: MotionSample(rate: Vector(z: -rate), gravity: Vector(x: sin(a), y: -cos(a), z: 0))
        }
        samples.append(sample)
        t += dt
    }
    return samples
}

/// Dźgnięcie na `distance` metrów w czasie `time`, przerwa i powrót. `bias` udaje błąd czujnika w g.
func stab(_ pose: Gesture.Pose, distance: Double, time: Double = 0.3, pause: Double = 0,
          fingers: Int = 0, bias: Double = 0) -> [MotionSample] {
    var samples = still(0.6, gravity: gravities[pose]!, fingers: fingers)
    // Pełny okres sinusa: rozpędzenie i hamowanie do zera na zadanej drodze.
    let force = 2 * Double.pi * distance / (time * time) / 9.81
    var t = 0.0
    while t < time * 2 + pause + 1 {
        let a = t < time ? sin(2 * .pi * t / time) * force
            : t < time + pause ? 0
            : t < time * 2 + pause ? -sin(2 * .pi * (t - time - pause) / time) * force : 0
        samples.append(MotionSample(rate: Vector(x: 5, y: 8, z: 3), gravity: gravities[pose]!,
                                    acceleration: Vector(x: 0.02, y: a + bias, z: 0.02), dt: dt, fingers: fingers))
        t += dt
    }
    return samples
}

func samples(for gesture: Gesture) -> [MotionSample] {
    switch gesture.motion {
    case .turn(let right, let angle): turn(peak: Double(right ? angle : -angle), fingers: { _ in gesture.fingers })
    case .tilt(let direction): tilt(direction, peak: 90)
    case .stab(let pose): stab(pose, distance: 0.08, fingers: gesture.fingers)
    }
}

func outcome(_ samples: [MotionSample], _ expected: Gesture) -> Attempt.Outcome? {
    let attempts = play(samples, expected: expected).attempts
    return attempts.first?.outcome
}

func turnGesture(_ right: Bool, _ angle: Int, fingers: Int = 0) -> Gesture {
    Gesture(fingers: fingers, motion: .turn(right: right, angle: angle))
}

check(Gesture.all.count == 28 && Set(Gesture.all.map(\.id)).count == 28, "28 różnych gestów")
for gesture in Gesture.all {
    let one = play(samples(for: gesture), expected: gesture)
    check(recognized(one.attempts) == gesture.id && one.order == "12", gesture.name)
    let any = play(samples(for: gesture), expected: nil)
    check(recognized(any.attempts) == gesture.id && any.order == "12", "wszystkie gesty: \(gesture.name)")
}

let right90 = turnGesture(true, 90), left90 = turnGesture(false, 90), right180 = turnGesture(true, 180)
check(recognized(play(turn(peak: 170, end: 30), expected: right180).attempts) == "0P180", "niedokładny powrót ze 180")
check(recognized(play(turn(peak: -80, end: 15), expected: left90).attempts) == "0L90", "niedokładny powrót z 90")
check(recognized(play(turn(peak: 90, time: 0.12, hold: 0), expected: right90).attempts) == "0P90", "szybki obrót")
check(recognized(play(turn(peak: 90, fingers: { $0 < 0.6 ? 2 : 1 }), expected: right90).attempts) == "2P90", "palec oderwany pod koniec")
check(play(turn(peak: 100), expected: right180).order == "2", "za mały kąt dla 180 nie daje etapu 1")
check(play(turn(peak: 25), expected: right90).attempts.isEmpty, "drobny ruch pominięty")
check(outcome(turn(peak: 45), right90) == .small, "za mały obrót")
check(outcome(turn(peak: 90, hold: 8), right90) == .noReturn, "obrót bez powrotu")
check(play(turn(peak: 45), expected: nil).attempts.isEmpty, "wszystkie gesty: nieudany obrót pominięty")

let forward = Gesture(fingers: 0, motion: .tilt(.forward))
check(outcome(tilt(.forward, peak: 45), forward) == .small, "za małe odchylenie")
check(recognized(play(tilt(.left, peak: 110, time: 0.25), expected: nil).attempts) == "0OL", "szybkie, duże odchylenie")

let push = Gesture(fingers: 0, motion: .stab(.screenUp))
for (distance, time) in [(0.05, 0.2), (0.05, 0.3), (0.1, 0.25), (0.1, 0.45)] {
    for bias in [-0.02, 0, 0.02] {
        let result = play(stab(.screenUp, distance: distance, time: time, bias: bias), expected: push)
        check(recognized(result.attempts) == "0DG", "dźgnięcie \(Int(distance * 100)) cm w \(time) s, błąd \(bias) g")
    }
}
check(recognized(play(stab(.leftEdge, distance: 0.08, pause: 0.5), expected: nil).attempts) == "0DL", "dźgnięcie z przerwą")
check(outcome(stab(.screenUp, distance: -0.08), push) == .backwards, "najpierw w tył")
check(play(stab(.screenUp, distance: 0.01), expected: nil).attempts.isEmpty, "drgnięcie 1 cm pominięte")
check(play(still(5, gravity: gravities[.screenUp]!), expected: nil).attempts.isEmpty, "bezruch")

func calibrate(_ samples: [MotionSample]) -> String {
    var calibrator = Calibrator()
    for sample in samples {
        switch calibrator.add(sample) {
        case .waiting: continue
        case .done(let upright): return "kąt \(Int(upright.angle(to: TiltTracker.vertical).rounded()))"
        case .failed: return "nieudana"
        }
    }
    return "trwa"
}
let lean = 10 * Double.pi / 180
check(calibrate(still(2, gravity: Vector(x: 0, y: -cos(lean), z: -sin(lean)))) == "kąt 10", "kalibracja przy lekkim pochyleniu")
check(calibrate(still(25, gravity: gravities[.screenUp]!)) == "nieudana", "kalibracja na leżąco odrzucona")

let sample = play(samples(for: Gesture(fingers: 1, motion: .stab(.rightEdge))), expected: nil).attempts[0]
let stabLine = GestureLog.line(number: 2, inBackground: true, expected: nil, attempt: sample)
print(stabLine)
let turnSample = play(turn(peak: 180, fingers: { _ in 3 }), expected: nil).attempts[0]
let line = GestureLog.line(number: 1, inBackground: false, expected: turnGesture(true, 180, fingers: 3), attempt: turnSample)
print(line)
print(GestureLog.line(number: 3, inBackground: false, expected: forward,
                      attempt: play(tilt(.forward, peak: 90), expected: forward).attempts[0]))
// Różne próby, żeby kompresja nie miała zbyt łatwo.
var generator = SystemRandomNumberGenerator()
func randomLine(_ number: Int) -> String {
    var value = 0
    let trace = (0..<25).map { _ in value += Int.random(in: -2...3, using: &generator); return "\(value)" }
    return "\(number);2P180;OK;y\(Int.random(in: 60...210));x\(Int.random(in: 0...60));z\(Int.random(in: -40...60));p2-2;t\(Int.random(in: 300...900))-\(Int.random(in: 300...900));" + trace.joined(separator: ",")
}
func unpack(_ url: URL) -> String {
    let body = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.last?.value ?? ""
    var text = (body.components(separatedBy: "```").dropFirst().first ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        .replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
    while text.count % 4 != 0 { text += "=" }
    guard let data = Data(base64Encoded: text), let plain = try? (data as NSData).decompressed(using: .lzma) else { return "" }
    return String(decoding: plain as Data, as: UTF8.self)
}
for count in [1, 100, 600] {
    let lines = (1...count).map(randomLine)
    let urls = GestureLog.issueURLs(header: "Nagłówek", lines: lines)
    print("Prób: \(count), zgłoszeń: \(urls.count), najdłuższy adres: \(urls.map(\.absoluteString.count).max() ?? 0)")
    check(urls.allSatisfy { $0.absoluteString.count <= GestureLog.maxURLLength }, "długość adresu, \(count) prób")
    check(urls.map(unpack).joined(separator: "\n") == lines.joined(separator: "\n"), "cały log po rozpakowaniu, \(count) prób")
    if count == 100 { check(urls.count == 1, "100 prób w jednym zgłoszeniu") }
}
check(GestureLog.issueURLs(header: "", lines: []).isEmpty, "pusty log")
print("PAKIET " + GestureLog.packed([line, stabLine]))

// Timery, sygnały i dźwięki.
func marks(_ minute: Int) -> String { SignalPlan.elapsed(minute).map(\.rawValue).joined() }
check([5, 10, 25, 17, 60, 95].map(marks) == ["k", "d", "ddk", "dkmm", "g", "gdddk"], "minuty zapisane długimi i krótkimi")
var preset = TimerPreset(minutes: 31)
preset.intervals = [.init(minutes: 2), .init(minutes: 5, sound: .kalimba), .init(minutes: 15, sound: .gong)]
preset.finishPercent = 0
let planned = SignalPlan.signals(for: preset)
check(planned.map(\.minute) == [2, 4, 5, 6, 8, 10, 12, 14, 15, 16, 18, 20, 22, 24, 25, 26, 28, 30], "minuty z trzech interwałów")
check(planned.first { $0.minute == 30 }?.sound == .gong && planned.first { $0.minute == 10 }?.sound == .kalimba, "dźwięk dłuższego interwału")
preset.system = .interval
check(SignalPlan.signals(for: preset).filter { [2, 5, 15, 30].contains($0.minute) }.map(\.marks.count) == [1, 1, 3, 3], "system interwałów")
check(SignalPlan.valid([10, 10, 30], total: 30) == [10, 0, 0], "powtórzony i za długi interwał pominięty")
check(SignalPlan.valid([1, 0, 5], total: 239) == [0, 0, 5], "interwał przekraczający limit powiadomień pominięty")
check(SignalPlan.valid([1, 5, 10], total: 60) == [1, 5, 10], "co minutę przez godzinę")
check(TimerPreset.defaults.map(\.finishSeconds) == [45, 90, 180], "finisz 5 procent")
check([45, 90, 180, 135].map(shortTime) == ["45 s", "1,5 min", "3 min", "2 min 15 s"], "zapis czasu finiszu")
var early = TimerPreset(minutes: 30)
early.intervals[0].minutes = 1
early.finishPercent = 10
check(!SignalPlan.signals(for: early).contains { $0.minute == 27 } && SignalPlan.signals(for: early).count == 28, "finisz zastępuje sygnał z tej samej chwili")
check([1, 2, 5, 22, 30, 60, 61, 92, 120, 239].map(spokenDuration) == ["1 minuta", "2 minuty", "5 minut", "22 minuty", "30 minut", "60 minut", "1 godzina 1 minuta", "1 godzina 32 minuty", "2 godziny", "3 godziny 59 minut"], "odmiana czasu")
let copy = try JSONDecoder().decode([TimerPreset].self, from: JSONEncoder().encode([preset, early]))
check(copy == [preset, early], "zapis ustawień timerów")

// Opaska.
let band = BandSettings()
check(BandVibration(on: 600, off: 300, count: 2).bytes == [255, 88, 2, 44, 1, 2], "polecenie wibracji")
check(BandPlan.signal(SignalPlan.elapsed(25), band) == [BandVibration(on: 600, off: 300, count: 2), BandVibration(on: 200, off: 300, count: 1, rest: 1000)], "25 minut na opasce")
let bandEvents = BandPlan.events(for: TimerPreset(minutes: 30), band)
check(bandEvents.map(\.second) == [600, 1200, 1710, 1800], "kolejność wibracji w sesji")
check(try JSONDecoder().decode(BandSettings.self, from: JSONEncoder().encode(band)) == band, "zapis ustawień opaski")

func file(_ name: String) -> Data { FileManager.default.contents(atPath: "App/Sounds/\(name).wav") ?? Data() }
for sound in EndSound.allCases {
    let data = file(sound.rawValue)
    let most = EndSound.maxRepeats(of: data)
    let seconds = Wav.seconds(EndSound.repeated(data, times: most))
    check(data.count > 44 && most >= 2 && seconds < 30, "\(sound.name): do \(most) powtórzeń, \(Int(seconds)) s")
}
for sound in SignalSound.allCases where sound != .none {
    check(SignalMark.allCases.allSatisfy { abs(Wav.seconds(file(sound.noteName($0))) - $0.length) < 0.01 }, "nuty: \(sound.name)")
}
let longest = Wav.joined(SignalPlan.elapsed(179).map { file(SignalSound.gong.noteName($0)) })
check(longest.map { Wav.seconds($0) < 10 } == true, "najdłuższy sygnał")

// Diagnostyka mimowolnych gestów.
var stats = GestureStats()
stats.seconds = 7200
for (gesture, times) in [("0L90", 3), ("0DG", 1)] {
    let motion = samples(for: Gesture.all.first { $0.id == gesture }!)
    for index in 0..<times { stats.add(play(motion, expected: nil).attempts[0], locked: index == 0) }
}
check(stats.ranking.prefix(2).map(\.id) == ["0L90", "0DG"] && stats.ranking.count == 12, "ranking gestów")
check(GestureStats.describe(stats.ranking[0]) == "3 razy, 1,5 na godzinę, na zablokowanym ekranie 1", "opis w raporcie")
print(stats.report(disabled: ["0L90"]))

exit(failures == 0 ? 0 : 1)
