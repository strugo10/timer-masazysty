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
    .leftEdge: Vector(x: -1, y: 0, z: 0), .rightEdge: Vector(x: 1, y: 0, z: 0),
    .upright: Vector(x: 0, y: -1, z: 0)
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
func tilt(_ direction: Gesture.Direction, peak: Double, time: Double = 0.5, fingers: Int = 0) -> [MotionSample] {
    var samples = still(0.6, gravity: TiltTracker.vertical, fingers: fingers)
    var t = 0.0
    while t < time * 2 + 1 {
        let angle = (t < time ? t / time : max(0, 2 - t / time)) * peak
        let rate = t < time ? peak / time : t < time * 2 ? -peak / time : 0
        let a = angle * .pi / 180
        var sample: MotionSample = switch direction {
        case .forward: MotionSample(rate: Vector(x: -rate), gravity: Vector(x: 0, y: -cos(a), z: -sin(a)))
        case .back: MotionSample(rate: Vector(x: rate), gravity: Vector(x: 0, y: -cos(a), z: sin(a)))
        case .left: MotionSample(rate: Vector(z: rate), gravity: Vector(x: -sin(a), y: -cos(a), z: 0))
        case .right: MotionSample(rate: Vector(z: -rate), gravity: Vector(x: sin(a), y: -cos(a), z: 0))
        }
        sample.fingers = fingers
        samples.append(sample)
        t += dt
    }
    return samples
}

/// Pchnięcie do tyłu na `distance` metrów w czasie `time`, przerwa i powrót. Ujemna droga to pchnięcie do przodu. `bias` udaje błąd czujnika w g.
/// Znak przyspieszenia taki jak w iPhonie: odwrotny do ruchu.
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
                                    acceleration: pose == .upright ? Vector(x: 0.02, y: 0.02, z: -a - bias) : Vector(x: 0.02, y: a + bias, z: 0.02), dt: dt, fingers: fingers))
        t += dt
    }
    return samples
}

func samples(for gesture: Gesture) -> [MotionSample] {
    switch gesture.motion {
    case .turn(let right, let angle): turn(peak: Double(right ? angle : -angle), fingers: { _ in gesture.fingers })
    case .tilt(let direction): tilt(direction, peak: 90, fingers: gesture.fingers)
    case .stab(let pose, let push): stab(pose, distance: push == .back ? 0.08 : -0.08, fingers: gesture.fingers)
    case .pinch: []
    }
}

func outcome(_ samples: [MotionSample], _ expected: Gesture) -> Attempt.Outcome? {
    let attempts = play(samples, expected: expected).attempts
    return attempts.first?.outcome
}

func turnGesture(_ right: Bool, _ angle: Int, fingers: Int = 0) -> Gesture {
    Gesture(fingers: fingers, motion: .turn(right: right, angle: angle))
}

check(Gesture.all.count == 46 && Set(Gesture.all.map(\.id)).count == 46 && Set(Gesture.all.map(\.name)).count == 46, "46 różnych gestów")
for gesture in Gesture.all {
    let one = play(samples(for: gesture), expected: gesture)
    check(recognized(one.attempts) == gesture.id && one.order == "12", gesture.name)
    let any = play(samples(for: gesture), expected: nil)
    check(recognized(any.attempts) == gesture.id && any.order == "12", "wszystkie gesty: \(gesture.name)")
}

// Zsuwanie i rozsuwanie palców.
/// Palce równo na okręgu o podanym promieniu.
func fingersAt(_ count: Int, _ radius: Double, x: Double = 200, y: Double = 400) -> [CGPoint] {
    (0..<count).map { index -> CGPoint in
        let angle = Double(index) / Double(count) * 2 * Double.pi
        return CGPoint(x: x + cos(angle) * radius, y: y + sin(angle) * radius)
    }
}
/// Kolejne położenia co 10 ms.
func pinches(_ frames: [[CGPoint]]) -> [String] {
    var tracker = PinchTracker()
    return frames.enumerated().compactMap { index, points in
        tracker.update(points, time: Double(index) * 0.01).map { Gesture(fingers: $0.fingers, motion: .pinch(open: $0.open)).id }
    }
}
func hold(_ points: [CGPoint], _ count: Int = 15) -> [[CGPoint]] { Array(repeating: points, count: count) }
func slide(_ fingers: Int, from: Double, to: Double) -> [[CGPoint]] { (0...30).map { fingersAt(fingers, from + (to - from) * Double($0) / 30) } }
check(Gesture.pinches.map(\.id) == ["2RO", "2ZS", "3RO", "3ZS", "4RO", "4ZS", "5RO", "5ZS"] && Set((Gesture.all + Gesture.pinches).map(\.id)).count == 54, "osiem gestów palców")
for count in 2...5 {
    check(pinches(hold(fingersAt(count, 60)) + slide(count, from: 60, to: 120) + [[]]) == ["\(count)RO"], "rozsunięcie, palce: \(count)")
    check(pinches(hold(fingersAt(count, 120)) + slide(count, from: 120, to: 60) + [[]]) == ["\(count)ZS"], "zsunięcie, palce: \(count)")
    check(pinches(hold(fingersAt(count, 80)) + (0...30).map { fingersAt(count, 80, x: 200 + Double($0) * 5) } + [[]]).isEmpty, "samo przesunięcie, palce: \(count)")
    // Palce lądują co 40 ms, a po trzymaniu odrywają się po kolei.
    let all = fingersAt(count, 90)
    let landing = (1...count).flatMap { hold(Array(all.prefix($0)), 4) }, lifting = (1..<count).reversed().flatMap { hold(Array(all.prefix($0)), 20) }
    check(pinches(landing + hold(all, 30) + lifting + [[]]).isEmpty, "dokładanie i zdejmowanie po kolei, palce: \(count)")
    let moved = fingersAt(count, 150)
    let after = (1..<count).reversed().flatMap { hold(Array(moved.prefix($0)), 20) }
    check(pinches(landing + hold(all) + slide(count, from: 90, to: 150) + after + [[]]) == ["\(count)RO"], "gest i zdejmowanie po kolei, palce: \(count)")
}
check(pinches(hold(fingersAt(2, 60)) + slide(2, from: 60, to: 120) + slide(2, from: 120, to: 50) + slide(2, from: 50, to: 130) + [[]]) == ["2RO"], "bez powtórzenia przed oderwaniem palców")
check(pinches(hold(fingersAt(2, 60)) + slide(2, from: 60, to: 120) + [[]] + hold(fingersAt(2, 120)) + slide(2, from: 120, to: 60)) == ["2RO", "2ZS"], "następny gest po oderwaniu")
for count in 3...5 {
    let moving = (0...30).map { fingersAt(count, 110 - Double($0) * 1.2, y: 400 - Double($0) * 3) }
    check(pinches(hold(fingersAt(count, 110)) + moving + [[]]) == ["\(count)ZS"], "zsunięcie z ruchem w górę, palce: \(count)")
}
let scrub = (0...60).map { step -> [CGPoint] in
    // Potarcie w bok i z powrotem, z palcami trochę zmieniającymi odległość.
    let t = Double(step) / 60
    return fingersAt(2, 50 + 14 * sin(t * 9), x: 200 + 70 * sin(t * 4 * .pi))
}
check(pinches(hold(fingersAt(2, 50)) + scrub + [[]]).isEmpty, "potarcie to nie zsunięcie")
check(pinches(hold(fingersAt(2, 40)) + slide(2, from: 40, to: 52) + [[]]).isEmpty, "za mała zmiana")
var broken = PinchTracker()
for (index, points) in hold(fingersAt(3, 60)).enumerated() { _ = broken.update(points, time: Double(index) * 0.01) }
broken.cancel()
check(slide(3, from: 60, to: 140).enumerated().allSatisfy { broken.update($1, time: 1 + Double($0) * 0.01) == nil }, "przerwany dotyk")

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

let push = Gesture(fingers: 0, motion: .stab(.screenUp, .back))
for (distance, time) in [(0.05, 0.2), (0.05, 0.3), (0.1, 0.25), (0.1, 0.45)] {
    for bias in [-0.02, 0, 0.02] {
        let result = play(stab(.screenUp, distance: distance, time: time, bias: bias), expected: push)
        check(recognized(result.attempts) == "0DG", "pchnięcie \(Int(distance * 100)) cm w \(time) s, błąd \(bias) g")
    }
}
check(recognized(play(stab(.leftEdge, distance: 0.08, pause: 0.5), expected: nil).attempts) == "0DL", "pchnięcie z przerwą")
check(recognized(play(stab(.screenUp, distance: -0.08), expected: push).attempts) == "0FG", "pchnięcie w drugą stronę")
check(recognized(play(stab(.upright, distance: -0.1, bias: 0.02), expected: nil).attempts) == "0FP", "pionowo do przodu z błędem czujnika")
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

let sample = play(samples(for: Gesture(fingers: 1, motion: .stab(.rightEdge, .back))), expected: nil).attempts[0]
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
let named = GestureLog.issueURLs(header: "", lines: ["a", "b"], topics: ["Panel", "Zegar"]) { $0.joined(separator: "+") }
check(named.count == 1 && named[0].absoluteString.contains("title=Panel%2BZegar&"), "nazwa zgłoszenia z tematów")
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
let bandEvents = BandPlan.events(for: TimerPreset(minutes: 30), band)
check(BandPlan.signal(SignalPlan.elapsed(16), band) == [.buzzes(5), .buzzes(2), .short], "sygnał z części")
check(BandPlan.end(band) == [.buzzes(7)] && BandPlan.finish(band) == [.short, .buzzes(2), .buzzes(2)], "koniec i finisz")
check(band.endText(7) == "5 s, 7 bzyknięć" && [0, 1, 2, 5].map(BandSettings.text) == ["Krótkie stuknięcie", "1 bzyknięcie", "2 bzyknięcia", "5 bzyknięć"], "opis wibracji")
var three = band
three.minuteBuzzes = 1
three.fiveBuzzes = 1
three.longBuzzes = 2
check([three.minute, three.five, three.ten, three.ending] == [1, 2, 3, 7] && three.fiveOptions == [2, 3, 4], "sygnały zawsze różne")
for five in 1...4 {
    three.fiveBuzzes = five
    for ten in 2...8 {
        three.longBuzzes = ten
        check(three.fiveOptions.contains(three.five) && three.tenOptions.contains(three.ten) && three.endOptions.contains(three.ending), "wybór \(five) i \(ten)")
    }
}
check([2, 3, 4].map(band.callLength) == [900, 1620, 2340], "czas połączenia")
check(bandEvents.map(\.second) == [600, 1200, 1710, 1800], "kolejność wibracji w sesji")
check(BandSignal.allCases.map { band.count(for: $0) } == [1, 2, 3], "liczba wibracji w próbach")
var byMarks = band
byMarks.signalCount = 0
check(byMarks.count(for: .interval) == 3, "wibracje według sygnału 25 minut")
check([1, 3, 6].map(vibrationsText) == ["1 wibracja", "3 wibracje", "6 wibracji"], "odmiana wibracji")
check((try? JSONDecoder().decode(BandSettings.self, from: Data(#"{"mode":"direct","signalCount":1,"finishCount":2,"endCount":3,"gap":3,"short":200,"long":600,"pause":300,"repeats":1}"#.utf8)))?.mode == .direct, "odczyt starszych ustawień opaski")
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

// Opaski Xiaomi z kluczem. Wzorce policzono niezależnie, biblioteką cryptography w Pythonie.
func hex(_ bytes: [UInt8]) -> String { bytes.map { String(format: "%02x", $0) }.joined() }
let secret = [UInt8](0..<16), phoneNonce = [UInt8](16..<32), bandNonce = [UInt8](32..<48)
let bandKeys = BandCrypto.sessionKeys(secret: secret, phone: phoneNonce, band: bandNonce)
check(hex(bandKeys.fromBand + bandKeys.toBand + bandKeys.fromBandNonce + bandKeys.toBandNonce) == "d738074e6570abb50d001db70f497a37923e295e02aecb7619a8e1b9f574c9888676d22523869a15", "klucze sesji")
check(BandCrypto.key(from: "KEY: 0x000102030405060708090A0B0C0D0E0F\n") == secret, "klucz w tekście")
check(BandCrypto.key(from: "0001020304") == nil, "za krótki klucz")
/// Udaje opaskę: potwierdza pakiety, loguje i odszyfrowuje polecenia.
func bandTalk(secret bandSecret: [UInt8], maxWrite: Int, status: Int? = nil, order: (BandSession) -> Void = { $0.begin(.call, time: "20261224T231500") }) -> (events: [BandSession.Event], packet: [UInt8], command: [UInt8]) {
    var events: [BandSession.Event] = [], outbox: [(BandSession.Channel, [UInt8])] = []
    let keys = BandCrypto.sessionKeys(secret: bandSecret, phone: phoneNonce, band: bandNonce)
    let session = BandSession(secret: secret, phone: phoneNonce, maxWrite: maxWrite,
                              send: { outbox.append(($0, $1)) }, report: { events.append($0) })
    var packet: [UInt8] = [], command: [UInt8] = [], parts: [UInt8] = [], count = 0, sealed = false
    func body(_ data: [UInt8], _ encrypted: Bool) {
        if encrypted {
            let index = UInt16(data[0]) | UInt16(data[1]) << 8
            command = BandCrypto.decrypt(keys.toBand, nonce: BandCrypto.nonce(keys.toBandNonce, index), Array(data.dropFirst(2)))
            if let status {
                let reply = Proto.number(1, 2) + Proto.number(2, 59) + Proto.number(100, status)
                session.receive(.fromBand, [0, 0, 2, 1] + BandCrypto.encrypt(keys.fromBand, nonce: BandCrypto.nonce(keys.fromBandNonce, 0), reply))
            }
        } else if Proto.parse(data)?.number(2) == 26 {
            let reply = Proto.bytes(1, bandNonce) + Proto.bytes(2, BandCrypto.hmac(keys.fromBand, bandNonce + phoneNonce))
            session.receive(.fromBand, [0, 0, 2, 2] + Proto.number(1, 1) + Proto.number(2, 26) + Proto.bytes(3, Proto.bytes(31, reply)))
        } else {
            let plain = Proto.number(1, 1) + Proto.number(2, 27)
            session.receive(.fromBand, [0, 0, 2, 1] + BandCrypto.encrypt(keys.fromBand, nonce: BandCrypto.nonce(keys.fromBandNonce, 0), plain))
        }
    }
    func answer() {
        while !outbox.isEmpty {
            let (channel, data) = outbox.removeFirst()
            guard channel == .toBand else { continue }
            check(data.count <= maxWrite, "długość pakietu")
            if data[0] > 0 {
                parts += data.dropFirst(2)
                if Int(data[0]) == count { session.receive(.toBand, [0, 0, 1, 0]); body(parts, sealed) }
            } else if data[2] == 0 {
                count = Int(data[4]); sealed = data[3] == 1; parts = []
                session.receive(.toBand, [0, 0, 1, 1])
            } else if data[2] == 2 {
                packet = data
                session.receive(.toBand, [0, 0, 3, 0])
                body(Array(data.dropFirst(4)), data[3] == 1)
            }
        }
    }
    session.start(); answer()
    if events.contains(.ready) { order(session); answer() }
    return (events, packet, command)
}
let talk = bandTalk(secret: secret, maxWrite: 182)
check(talk.events.contains(.ready) && talk.events.last == .accepted("początek połączenia"), "logowanie i wibracja")
check(hex(talk.packet) == "000002010100b82c6528b5a9e12f1b0e47d57656e30f12bbada5106112358c0959574b34eebe1c374191f0c0eb7cf6fae2a61d8ad2b09977442f3ec8d5f788df63f9ac5b63bf2d2f2a59bcd04666a18b2103", "zaszyfrowane polecenie wibracji")
check(hex(talk.command) == "080710004a421a400a3e0a0570686f6e65120570686f6e651a0c747269636b792074696d657222002a075379676e61c582320f323032363132323454323331353030380040015800", "treść polecenia wibracji")
let split = bandTalk(secret: secret, maxWrite: 20)
check(split.events.last == .accepted("początek połączenia") && split.command == talk.command, "polecenie w częściach")
check(bandTalk(secret: secret, maxWrite: 182, status: 1).events.contains(.unsupported("2/59, status 1")), "odmowa wzoru")
let call = talk.command
let callText = Proto.parse(call)?.bytes(9).flatMap(Proto.parse)?.bytes(3).flatMap(Proto.parse)?.bytes(1).flatMap(Proto.parse)
check(Proto.parse(call)?.number(1) == 7 && callText?.number(8) == 1 && callText?.bytes(1) == Array("phone".utf8), "początek połączenia")
check(hex(bandTalk(secret: secret, maxWrite: 182) { $0.end(.call) }.command) == "080710014a0f220d0a0b0800120570686f6e652200", "koniec połączenia")
check(bandTalk(secret: phoneNonce, maxWrite: 182).events.last == .wrongKey, "zły klucz")

// Zdarzenia z opaski, zapisane tak, jak opisuje je Gadgetbridge.
func event(_ type: Int, _ subtype: Int, _ body: [UInt8] = []) -> BandEvent? {
    Proto.parse(Proto.number(1, type) + Proto.number(2, subtype) + body).flatMap { BandEvent($0) }
}
func musicKey(_ key: Int, _ volume: Int? = nil) -> BandEvent? {
    event(18, 2, Proto.bytes(20, Proto.bytes(2, Proto.number(1, key) + (volume.map { Proto.number(2, $0) } ?? []))))
}
check(event(7, 2) == .reject && event(7, 5) == .ignore && event(18, 0) == .musicOpened, "dotknięcia połączenia i muzyki")
check([0, 1, 3, 4].map { musicKey($0) } == [.key(.play), .key(.pause), .key(.previous), .key(.next)], "przyciski muzyki")
check(musicKey(5, 100) == .key(.louder) && musicKey(5, 0) == .key(.quieter) && musicKey(9) == .other(18, 2), "głośność z opaski")
check(event(2, 17, Proto.bytes(4, Proto.number(5, 0))) == .findPhone && event(2, 17, Proto.bytes(4, Proto.number(5, 1))) == .findPhoneEnded, "szukanie telefonu")
check(event(2, 78, Proto.bytes(4, Proto.bytes(48, Proto.number(1, 0) + Proto.number(3, 1) + Proto.number(4, 0)))) == .state(BandState(worn: true, charging: false, isAnswer: true))
      && event(2, 79, Proto.bytes(4, Proto.bytes(49, Proto.number(2, 2)))) == .state(BandState(worn: false)), "opaska na ręce i zdjęta")
check(event(8, 47, Proto.bytes(10, Proto.bytes(39, Proto.number(1, 1234) + Proto.number(3, 7) + Proto.number(4, 70)))) == .live(BandLive(steps: 1234, activity: 7, pulse: 70)), "liczniki ruchu")
check(event(7, 0, Proto.number(100, 0)) == nil && event(2, 1, Proto.bytes(4, [])) == nil && event(9, 9) == .other(9, 9), "odpowiedzi to nie dotknięcia")
check(hex(bandTalk(secret: secret, maxWrite: 182) { $0.ask(.endFindPhone) }.command) == "0802101122022801" && hex(BandRequest.live(true).body) == "0808102d"
      && Proto.parse(BandRequest.music(isPlaying: true).body)?.bytes(20) != nil, "prośby do opaski")
check(event(10, 3, Proto.bytes(12, [])) == .weather && BandButton(.state(BandState(worn: false))) == .takenOff && BandButton(.state(BandState(worn: true))) == .putOn
      && BandButton(.state(BandState(worn: true, isAnswer: true))) == nil && BandButton(.state(BandState(charging: true))) == nil, "założenie i zdjęcie opaski")
check(Set(BandButton.signal + BandButton.answers + BandButton.moves + BandButton.others) == Set(BandButton.allCases), "każdy przycisk opaski jest na liście")
/// Ile razy machanie zadziałało dla kolejnych odczytów: sekunda i licznik kroków.
func waves(_ readings: [(Double, Int)], _ walk: WaveTracker.Walk = .every, rest: Double = 30) -> Int {
    var tracker = WaveTracker(needed: 10, walk: walk, rest: rest), fired = 0
    for (index, reading) in readings.enumerated() {
        if tracker.add(steps: reading.1, time: reading.0) { fired += 1 }
        let next = index + 1 < readings.count ? readings[index + 1].0 : reading.0 + 10
        for time in stride(from: reading.0 + 0.5, to: next, by: 0.5) where tracker.tick(time: time) { fired += 1 }
    }
    return fired
}
/// Marsz: dwa kroki na sekundę od podanej chwili.
func walk(_ from: Int, _ to: Int, base: Int = 0) -> [(Double, Int)] { (from...to).map { (Double($0), 5000 + base + ($0 - from) * 2) } }
let strollWithStop = walk(0, 60) + walk(75, 130, base: 121), longStop = walk(0, 60) + walk(100, 130, base: 121)
check(waves(strollWithStop) == 2 && waves(strollWithStop, .once) == 1 && waves(longStop, .once) == 2, "marsz z postojem: raz, a po długiej przerwie ponownie")
check(waves(strollWithStop, .short) == 0 && waves(walk(0, 7), .short) == 1 && waves(walk(0, 7) + walk(60, 67, base: 15), .short) == 2, "krótkie machanie działa, marsz nie")
let stray = walk(0, 60) + [(70, 5121), (85, 5122)] + walk(95, 130, base: 122)
check(waves(stray, .once) == 2 && waves(walk(0, 60) + [(68, 5126), (80, 5132)] + walk(92, 120, base: 132), .once) == 1, "przypadkowe ruchy nie psują przerwy, dreptanie tak")
// Opaska przysyła kroki rzadko, dużymi porcjami.
check(waves((0...12).map { (Double($0) * 10, 700 + $0 * 18) }, .once) == 1, "rzadkie odczyty podczas marszu")

var reminder = BatteryReminder()
let levels = [40, 21, 20, 19, 16, 15, 14, 9].map { reminder.add(level: $0, isCharging: false, limit: 20) }
check(levels == [false, false, true, false, false, true, false, true], "przypomnienia o baterii")
check(!reminder.add(level: 9, isCharging: true, limit: 20) && reminder.add(level: 9, isCharging: false, limit: 20) && !reminder.add(level: 3, isCharging: false, limit: 0), "ładowanie zaczyna od nowa")
let powered = Proto.bytes(4, Proto.bytes(2, Proto.bytes(1, Proto.number(1, 72) + Proto.number(2, 1))))
check(event(2, 1, powered) == .battery(BandBattery(level: 72, isCharging: true)!) && BandBattery(level: 101) == nil, "bateria opaski Xiaomi")
check(BandHuami.battery([0x0F, 64, 0, 1]) == BandBattery(level: 64, isCharging: false) && BandHuami.battery([0x0F]) == nil, "bateria opaski Huami")
check(hex(BandRequest.findBand(true).body) == "0802101222022800" && hex(BandRequest.battery.body) == "08021001", "przywołanie opaski")
check(waves((0...20).map { (Double($0), 5000 + $0 * 2) }) == 1, "machanie raz na ciąg ruchu")
check(waves((0...60).map { (Double($0), 5000 + $0 / 10) }) == 0, "pojedyncze kroki to nie machanie")
check(waves((0...8).map { (Double($0), 100 + $0 * 2) } + [(9, 116), (20, 116)] + (21...30).map { (Double($0), 116 + ($0 - 20) * 2) }) == 2, "drugie machanie po przerwie")
check(waves([(0, 9000), (1, 3), (2, 5)]) == 0, "wyzerowanie licznika o północy")
check(BandButton(.key(.pause)) == .play && BandButton(.reject) == .reject && BandButton(.dismissed) == nil, "przyciski z czynnościami")

// Klucz z plików Mi Fitness: jedna baza cała w -wal, druga z danymi w osobnym pliku.
let fromFiles = BandKeyFile.search(URL(fileURLWithPath: "Tests/MiFitness"))
print(fromFiles.notes.joined(separator: "\n"))
check(fromFiles.keys.map { hex($0.key) } == ["00112233445566778899aabbccddeeff", "ffeeddccbbaa99887766554433221100"], "klucze z plików Mi Fitness")
check(fromFiles.keys.first?.name == "Redmi Band Pro – łazienka", "nazwa opaski z plików")
check(BandKeyFile.search(URL(fileURLWithPath: "App")).keys.isEmpty, "folder bez kluczy")

// Pomiar wibracji: sztuczna opaska bzyka co 0,75 s przez 0,3 s, silnikiem 190 Hz, obok głosu i szumu.
var random = SystemRandomNumberGenerator()
func recording(_ starts: [Double], length: Double, loudness: Double = 0.01) -> [VibrationChannel: [VibrationFrame]] {
    let rate = 48000.0
    let samples = (0..<Int(length * rate)).map { index -> Float in
        let t = Double(index) / rate
        let on = starts.contains { t >= $0 && t < $0 + 0.3 }
        return Float((on ? sin(2 * .pi * 190 * t) * loudness : 0) + sin(2 * .pi * 1200 * t) * 0.01 + Double.random(in: -0.002...0.002, using: &random))
    }
    var bands = MicrophoneBands(rate: rate), output: [VibrationChannel: [VibrationFrame]] = [:]
    for start in stride(from: 0, to: samples.count, by: 4800) {
        Array(samples[start..<min(start + 4800, samples.count)]).withUnsafeBufferPointer {
            for (channel, frame) in bands.add($0, time: Double(start) / rate) { output[channel, default: []].append(frame) }
        }
    }
    return output
}
let quietBand = recording([], length: 3)
let found = VibrationAnalysis.calibrations(silence: quietBand, signal: recording([0.2, 0.95, 1.7, 2.45, 3.2], length: 4))
print(found.map { "\($0.channel.rawValue) \(Int($0.decibels)) dB" }.joined(separator: ", "))
let vibration = found[0]
check(vibration.channel != .high && vibration.isUsable, "wybór pasma mikrofonu")
let heard = VibrationAnalysis.buzzes(recording([0.5, 1.25, 2.0, 4.0, 4.75], length: 6)[vibration.channel]!, threshold: vibration.threshold(0.5))
check(heard.count == 5 && zip(heard, [0.5, 1.25, 2.0, 4.0, 4.75]).allSatisfy { abs($0.start - $1) < 0.05 && abs($0.length - 0.3) < 0.08 }, "bzyknięcia z dźwięku")
check(VibrationAnalysis.groups(heard, gap: 1.1).map(\.count) == [3, 2], "podział na serie")
check(VibrationAnalysis.buzzes(quietBand[vibration.channel]!, threshold: vibration.threshold(0.5)).isEmpty, "cisza bez bzyknięć")
func callTrial(_ jitter: Double) -> CallTrial {
    CallTrial(began: 10, endSent: 15, ended: 15.2, buzzes: (0..<6).map { Buzz(start: 10.2 + jitter + Double($0) * 0.75, end: 10.5 + jitter + Double($0) * 0.75) })
}
let measured = VibrationAnalysis.timing([callTrial(0), callTrial(0.05), callTrial(-0.05)])
check(measured == BandTiming(first: 200, period: 750, buzz: 300, lag: 200), "zmierzony rytm")
// Dwa bzyknięcia: drugie kończy się po 1250 ms, trzecie zaczyna po 1700. Koniec odebrany w chwili 1080 działa około 1330.
check(measured?.length(buzzes: 2) == 900, "czas połączenia ze zmierzonego rytmu")
// Serie w rytmie Redmi Band Pro z obcymi dźwiękami pomiędzy, jak w prawdziwych pomiarach.
func seriesFrames(_ text: String, to end: Double = 8) -> [VibrationFrame] {
    let loud = text.split(separator: " ").map { $0.split(separator: "+").map { Double($0)! / 1000 } }
    return stride(from: -1.0, to: end, by: 0.01).map { t in
        VibrationFrame(time: 100 + t, value: loud.contains { t >= $0[0] && t < $0[0] + $0[1] } ? 1 : 0.05)
    }
}
func reading(_ text: String, _ expected: Int) -> SeriesReading {
    SeriesReading(seriesFrames(text), start: 100, limit: 105, expected: expected, timing: .typical, threshold: 0.3)
}
check(reading("66+320 846+320 1636+320", 3).good, "równa seria")
let foreign = reading("-400+170 66+320 540+80 846+320 1636+320 2700+160 3896+300", 3)
check(foreign.good && foreign.counted == 3, "obce dźwięki obok serii")
check(reading("74+320 854+320 1500+460", 3).good, "obcy dźwięk zlany z bzyknięciem")
let cutSeries = reading("40+320 820+320 1600+120", 2)
check(!cutSeries.good && cutSeries.error == 1, "za długie połączenie")
let lateSeries = reading("780+320 1560+320", 3)
check(!lateSeries.good && lateSeries.counted == 2 && lateSeries.error == -1, "spóźniona seria")
check(reading("0+2500", 3).noisy, "zagłuszona seria")
check(reading("", 2).counted == 0, "milcząca opaska")
// Powiadomienie iPhone'a dokłada krótką wibrację po właściwej.
let doubled = [Buzz(start: 100.05, end: 100.36), Buzz(start: 101.2, end: 101.31), Buzz(start: 98.5, end: 98.8)]
let loudFrames = stride(from: 98.0, to: 103, by: 0.01).map { VibrationFrame(time: $0, value: $0 < 99 ? 0.1 : 1) }
check(VibrationAnalysis.extras(doubled, frames: loudFrames, beats: [.buzzes(1)], starts: [100], timing: .typical, loudness: 0.5) == [doubled[1]], "dodatkowa wibracja")
let tail = [Buzz(start: 100.03, end: 100.35), Buzz(start: 100.81, end: 100.88)]
check(VibrationAnalysis.extras(tail, frames: loudFrames, beats: [.buzzes(1)], starts: [100], timing: .typical, loudness: 2) == [tail[1]], "ucięte bzyknięcie po sygnale")
check(VibrationAnalysis.extras(tail, frames: loudFrames, beats: [.buzzes(2)], starts: [100], timing: .typical, loudness: 0).isEmpty, "para bez dodatkowych")
let renewed = SeriesReading([Buzz(start: 100.05, end: 100.36), Buzz(start: 100.45, end: 101.1)], start: 100, limit: 103, beat: .long(1000))
check(renewed.good && renewed.length == 1050 && !SeriesReading([Buzz(start: 100.05, end: 100.36)], start: 100, limit: 103, beat: .long(1000)).good, "długa wibracja")
check(SeriesReading([Buzz(start: 100.4, end: 100.51)], start: 100, limit: 103, beat: .short).good, "krótka wibracja")

var meter = ToneMeter(rate: 48000), quietMeter = meter
func tone(_ meter: inout ToneMeter, _ loudness: Double) -> [[Double]] {
    (0..<Int(48000 * 2)).map { Float(sin(2 * .pi * 300 * Double($0) / 48000) * loudness + Double.random(in: -0.002...0.002, using: &random)) }
        .withUnsafeBufferPointer { meter.add($0, time: 0) }.map(\.levels)
}
let motor = ToneMeter.motor(silence: tone(&quietMeter, 0), signal: tone(&meter, 0.005))
check(motor?.tone == 300, "ton silnika opaski")
check(VibrationAnalysis.timing([callTrial(0)]) == nil, "za mało prób rytmu")
check(Tone.wav([1000, 2000], length: 0.1).count == 44 + 4 * 4410, "ton potwierdzenia")

// Plan testów opaski.
let plan = try JSONDecoder().decode(TestPlan.self, from: FileManager.default.contents(atPath: "App/plan.json") ?? Data())
func allSteps(_ steps: [TestPlan.Step]) -> [TestPlan.Step] { steps.flatMap { [$0] + allSteps($0.steps ?? []) } }
check(allSteps(plan.steps).allSatisfy { step in
    (step.beats == nil || TestPlan.beats(step.beats!) != nil) && JSONValue.merged(TimerPreset(minutes: 15), step.timer) != nil
        && (step.variants ?? []).allSatisfy { JSONValue.merged(BandSettings(), $0) != nil }
}, "plan testów")
check(TestPlan.beats("k,d700,3") == [.short, .long(700), .buzzes(3)] && TestPlan.beats("d9") == nil, "sygnał z planu")
check(JSONValue.merged(three, .object(["fiveBuzzes": .empty, "pause": .number(900)])).map { $0.fiveBuzzes == nil && $0.pause == 900 && $0.endCount == 3 } == true, "zmiana ustawień z planu")
check(TestScore(good: 5, total: 6).isBetter(than: TestScore(good: 5, total: 6, extras: 2)), "porównanie wyników")

// Gadający zegar.
var clock = ClockSettings()
func spoken(_ hour: Int, _ minute: Int) -> String { ClockPlan.text(hour: hour, minute: minute, clock) }
check([spoken(15, 0), spoken(15, 15), spoken(15, 30), spoken(14, 45)] ==
      ["Godzina piętnasta", "Kwadrans po piętnastej", "Wpół do szesnastej", "Za kwadrans piętnasta"], "zegar mówi")
check([spoken(0, 0), spoken(0, 15), spoken(23, 30), spoken(23, 45), spoken(2, 15), spoken(22, 30), spoken(15, 7)] ==
      ["Północ", "Kwadrans po północy", "Wpół do północy", "Za kwadrans północ", "Kwadrans po drugiej", "Wpół do dwudziestej trzeciej",
       "Piętnasta zero 7"], "zegar mówi, wyjątki")
clock.is24h = false
clock.style = .digital
check(spoken(15, 45) == "Trzecia 45" && spoken(12, 0) == "Godzina dwunasta", "zegar 12-godzinny")
var warsaw = Calendar(identifier: .gregorian)
warsaw.timeZone = TimeZone(identifier: "Europe/Warsaw")!
let evening = warsaw.date(from: DateComponents(year: 2026, month: 12, day: 25, hour: 21, minute: 45))!
func times(_ settings: ClockSettings, _ count: Int) -> [String] {
    ClockPlan.slots(after: evening, count: count, settings, calendar: warsaw).map { ClockPlan.digits(hour: $0.hour, minute: $0.minute) }
}
check(times(ClockSettings(), 3) == ["22:00", "7:00", "7:15"], "pora dnia zegara")
clock.quarters = .half
clock.from = 22
clock.to = 6
check(times(clock, 3) == ["22:00", "22:30", "23:00"] && !ClockPlan.isActive(hour: 6, minute: 30, clock), "zegar przez północ")
clock.hours = false
clock.quarters = .none
check(times(clock, 1).isEmpty, "zegar bez godzin")
check(ClockPlan.beats(hour: 19, minute: 0, band) == [.buzzes(2), .short, .short] && ClockPlan.beats(hour: 0, minute: 0, band) == [.buzzes(2), .buzzes(2), .short, .short]
      && ClockPlan.beats(hour: 7, minute: 45, band) == [.short, .buzzes(3)], "zegar na opasce")
check([1, 4, 5, 7, 9, 10, 12, 19, 0].map(ClockPlan.strikes) == [[1], [1, 1, 1, 1], [5], [5, 1, 1], [5, 1, 1, 1, 1], [10], [10, 1, 1], [5, 1, 1], [10, 1, 1]], "uderzenia jak rzymskie cyfry")
check(ClockSound.kuranty.parts(hour: 12, minute: 0, strikes: true) == ["zegar-kuranty-p", "zegar-kuranty-10", "zegar-kuranty-b", "zegar-kuranty-k"]
      && ClockSound.kuranty.parts(hour: 5, minute: 0, strikes: true) == ["zegar-kuranty-g", "zegar-kuranty-5k"]
      && [0, 11, 12, 23].map { ClockSound.kalimba.parts(hour: $0, minute: 0, strikes: false)[0].last! } == ["g", "g", "p", "p"], "dwunasta dźwiękami, rano i po południu")
for sound in ClockSound.allCases {
    for (hour, minute) in [(12, 0), (1, 0), (5, 0), (9, 0), (10, 0), (7, 15), (7, 30), (7, 45)] {
        let files = sound.parts(hour: hour, minute: minute, strikes: true).compactMap { FileManager.default.contents(atPath: "App/Sounds/\($0).wav") }
        let joined = Wav.joined(files)
        check(files.count == (minute == 0 ? ClockPlan.strikes(hour).count + 1 : 1) && joined.map { Wav.seconds($0) < 29 } == true, "dźwięk zegara \(sound.rawValue) \(hour):\(minute)")
    }
}
check(JSONValue.merged(ClockSettings(), .object(["rate": .number(50)])).map { $0.rate == 50 && $0.from == 7 } == true, "zapis zegara")

check(ClockSettings().speech == 100 && JSONValue.merged(ClockSettings(), .object(["volume": .number(40)]))?.speech == 40
      && JSONValue.merged(ClockSettings(), .object(["volume": .number(40), "voiceVolume": .number(90)])).map { $0.speech == 90 && $0.volume == 40 } == true, "osobna głośność głosu")

// Polecenia głosowe.
for (text, seconds) in [("Ustaw timer na 1 godzinę i 35 minut", 5700), ("ustaw timer na godzinę", 3600), ("półtorej godziny", 5400),
                        ("trzydzieści pięć minut", 2100), ("kwadrans", 900), ("trzy kwadranse", 2700), ("pół godziny", 1800),
                        ("godzinę i pół", 5400), ("dwie i pół minuty", 150), ("Nastaw minutnik na 90 sekund.", 90), ("1,5 godziny", 5400),
                        ("timer 10", 600), ("1 godzinę 35", 5700), ("3 minuty 30", 210), ("5min", 300), ("na 3 minuty i 20 sekund", 200)] {
    check(VoiceCommand.parse(text) == .timer(seconds: seconds), "polecenie: \(text)")
}
for (text, hour, minute) in [("ustaw alarm na 15:30", 15, 30), ("alarm o 7", 7, 0), ("obudź mnie o siódmej trzydzieści", 7, 30),
                             ("alarm na dwudziestą pierwszą piętnaście", 21, 15), ("o wpół do ósmej", 7, 30), ("o 8 wieczorem", 20, 0), ("alarm o 7.45", 7, 45)] {
    check(VoiceCommand.parse(text) == .alarm(hour: hour, minute: minute), "alarm: \(text)")
}
check(VoiceCommand.parse("Dodaj 5 minut") == .extend(seconds: 300) && VoiceCommand.parse("przedłuż o minutę") == .extend(seconds: 60)
      && VoiceCommand.parse("Zatrzymaj timer") == .stop && VoiceCommand.parse("ile zostało") == .left && VoiceCommand.parse("która godzina") == .clock
      && VoiceCommand.parse("dzień dobry") == nil, "pozostałe polecenia")
check(VoiceCommand.seconds(until: 22, 0, from: evening, calendar: warsaw) == 900 && VoiceCommand.seconds(until: 21, 0, from: evening, calendar: warsaw) == 83700, "ile do godziny")

// Czas timera z sekundami i nowe ekrany.
var egg = TimerPreset.plain(4)
egg.setTime(275)
check(egg.text == "4 min 35 s" && egg.spoken == "4 minuty 35 sekund" && egg.seconds == 275 && SignalPlan.signals(for: egg).isEmpty, "timer z sekundami")
egg.setTime(45)
check(egg.text == "45 s" && egg.intervalOptions(0) == [0] && BandPlan.events(for: egg, band).map(\.second) == [45], "timer krótszy niż minuta")
check(TimerPreset.all.count == TimerPreset.dictated + 1, "timery na wszystkich ekranach")

// Kolory.
for color in TileColor.allCases {
    let text = [color.rgb, color.inverse].map { max(TileColor.contrast($0, [0, 0, 0]), TileColor.contrast($0, [1, 1, 1])) }
    check(text.min()! >= 4.5 && TileColor.contrast(color.rgb, color.inverse) >= 3, "kontrast: \(color.name)")
    check(TileColor.isClear(color.onBlack, on: [0, 0, 0]) && TileColor.isClear(color.onWhite, on: [1, 1, 1]), "ramka na czarnym i białym tle, także po odwróceniu: \(color.name)")
}
check(TileColor.contrast(TileColor.accent, [1, 1, 1]) >= 4.5, "główny przycisk")
let standard = TileColor.timers + TileColor.stopwatches
check(Set(standard).count == standard.count && TileColor.timers.count == TimerPreset.all.count, "różne kolory na start")
check(TileColor.free(own: .yellow, used: standard) == [.yellow, .white, .navy, .gray, .beige, .mint, .olive], "zajęte kolory wypadają z listy")

// Wygląd.
check((0..<TimerPreset.all.count).map(TileStyle.standard) == [.ring, .hourglass, .candle] + Array(repeating: .block, count: 7), "wygląd na start")
check(abs(TileStyle.topLevel(1) - 0.16) < 0.01 && TileStyle.topLevel(0) == 1 && TileStyle.bottomLevel(0) == 0 && (0.4..<1).contains(TileStyle.bottomLevel(1))
      && TileStyle.topLevel(0.5) < TileStyle.topLevel(0.2), "piasek w klepsydrze")
check(TileStyle.eclipseDistance(0) > 2 && TileStyle.eclipseDistance(1) < 0.001 && abs(TileStyle.eclipseDistance(0.5) - 0.808) < 0.01, "zaćmienie")

// Tarcze zegara: wskazówki i cyfry wyraźne w środku i na brzegu, także po odwróceniu kolorów.
for face in ClockSettings.Face.allCases {
    for isDark in [true, false] {
        guard let colors = face.colors(isDark: isDark) else { continue }
        let lines = [colors.text, colors.hour, colors.minute] + (colors.ring.map { [$0] } ?? ClockSettings.Face.rainbow(isDark: isDark))
        check(lines.allSatisfy { TileColor.isClear($0, on: colors.inner) && TileColor.isClear($0, on: colors.outer) }, "kontrast tarczy: \(face.name), \(isDark ? "ciemna" : "jasna")")
        check((TileColor.luminance(colors.outer) < 0.2) == isDark, "jasność tarczy: \(face.name)")
    }
}
check(ClockSettings.Face.analog.moved(by: -1) == .digitalRainbow && ClockSettings.Face.digitalRainbow.moved(by: 1) == .analog
      && Set(ClockSettings.Face.allCases.map(\.name)).count == 10 && ClockSettings.Face.rainbow(isDark: false).count == 12, "przewijanie tarcz w kółko")

// Stoper.
var stopwatch = Stopwatch()
stopwatch.start(at: evening)
check(stopwatch.lap(at: evening.addingTimeInterval(65.5)) == 65.5 && stopwatch.lap(at: evening.addingTimeInterval(100)) == 34.5, "międzyczasy")
stopwatch.stop(at: evening.addingTimeInterval(120))
stopwatch.start(at: evening.addingTimeInterval(500))
check(stopwatch.time(at: evening.addingTimeInterval(510)) == 130 && stopwatch.lapLengths == [65.5, 34.5], "wznowienie stopera")
stopwatch.every = 60
check(stopwatch.nextCall(after: 0) == 60 && stopwatch.nextCall(after: 60) == 120 && stopwatch.nextCall(after: 59.99) == 120, "kiedy podać czas")
stopwatch.reset(at: evening.addingTimeInterval(510))
check(stopwatch.isEmpty && stopwatch.laps.isEmpty, "wyzerowanie")
stopwatch.undoReset()
check(stopwatch.elapsed == 130 && stopwatch.laps.count == 2 && !stopwatch.isRunning, "cofnięcie wyzerowania")
check(Stopwatch.text(65.5) == "1:05,5" && Stopwatch.text(3725) == "1:02:05,0" && Stopwatch.spoken(125.25) == "2 minuty 5,2 sekundy" && spokenTime(3602) == "60 minut 2 sekundy", "zapis stopera")

// Pomoc.
check(HelpPage.allCases.allSatisfy { page in
    guard case .heading? = page.blocks.first, page.blocks.count > 4 else { return false }
    return !page.blocks.contains { block in
        switch block { case .link(let title, let url): title.isEmpty || url.scheme != "https"; case .heading(let text), .item(let text), .paragraph(let text): text.isEmpty || text.hasPrefix("#") || text.hasPrefix(">") || text.hasPrefix("-") || text.hasPrefix(" ") }
    }
}, "pomoc z nagłówkami")

// Diagnostyka mimowolnych gestów.
var stats = GestureStats()
stats.seconds = 7200
for (gesture, times) in [("0L90", 3), ("0DG", 1)] {
    let motion = samples(for: Gesture.all.first { $0.id == gesture }!)
    for index in 0..<times { stats.add(play(motion, expected: nil).attempts[0], locked: index == 0) }
}
check(stats.ranking.prefix(2).map(\.id) == ["0L90", "0DG"] && stats.ranking.count == 18, "ranking gestów")
check(GestureStats.describe(stats.ranking[0]) == "3 razy, 1,5 na godzinę, na zablokowanym ekranie 1", "opis w raporcie")
print(stats.report(disabled: ["0L90"]))

// Telefon w kieszeni.
let inverted = Vector(x: 0, y: 1, z: 0), walking = Vector(x: 0.1, y: 0, z: 0)
func carried(_ seconds: Double, _ gravity: Vector, acceleration: Vector = walking) -> [MotionSample] {
    Array(repeating: MotionSample(gravity: gravity, acceleration: acceleration, dt: 0.02), count: Int((seconds / 0.02).rounded()))
}
func pocket(_ samples: [MotionSample]) -> (log: String, watch: PocketWatch) {
    var watch = PocketWatch(), log = ""
    for sample in samples { if let change = watch.add(sample) { log += change == .entered ? "1" : "0" } }
    return (log, watch)
}
let lying = gravities[.screenUp]!, sitting = Vector(x: 0, y: 0.1, z: -1), reading = Vector(x: 0, y: -0.8, z: -0.6)
check(pocket(carried(2.5, inverted) + carried(5, lying)).log == "", "za krótko portem do góry")
check(pocket(carried(20, reading) + carried(20, lying)).log == "", "zwykłe trzymanie to nie kieszeń")
check(pocket(carried(3.5, inverted)).log == "1" && !pocket(carried(3.5, inverted)).watch.counts, "włożenie do kieszeni")
check(pocket(carried(9, inverted)).watch.counts, "liczenie po włożeniu")
check(pocket(carried(4, inverted) + carried(90, sitting) + carried(4, inverted)).log == "1", "siedzenie z telefonem w kieszeni")
check(pocket(carried(10, inverted) + carried(2, reading)).log == "10", "wyjęcie z kieszeni")
let putDown = pocket(carried(10, inverted) + carried(61, lying, acceleration: Vector()))
check(putDown.log == "10" && putDown.watch.endedByRest, "telefon odłożony na stół")

// Gesty palcami z listy TalkBacka.
func path(_ points: [(Double, Double)], steps: Int = 12) -> [CGPoint] {
    zip(points, points.dropFirst()).flatMap { a, b in
        (0...steps).map { step in
            let part = Double(step) / Double(steps)
            return CGPoint(x: a.0 + (b.0 - a.0) * part, y: a.1 + (b.1 - a.1) * part)
        }
    }
}

/// Palce przyłożone jeden po drugim, prowadzone tą samą drogą i oderwane jeden po drugim.
func touch(_ tracker: inout TouchGestureTracker, fingers: Int, _ points: [CGPoint], from time: Double, lasting: Double) -> TouchGestureTracker.Outcome? {
    func at(_ finger: Int, _ point: CGPoint) -> CGPoint { CGPoint(x: point.x + CGFloat(finger * 70), y: point.y + CGFloat(finger % 2 * 20)) }
    for finger in 0..<fingers { tracker.began(finger, at: at(finger, points[0]), time: time + Double(finger) * 0.02) }
    for point in points { for finger in 0..<fingers { tracker.moved(finger, to: at(finger, point)) } }
    var outcome: TouchGestureTracker.Outcome?
    for finger in 0..<fingers { outcome = tracker.ended(finger, at: at(finger, points[points.count - 1]), time: time + lasting + Double(finger) * 0.02) ?? outcome }
    return outcome
}

func ends(_ directions: [TouchGesture.Direction], length: Double) -> [(Double, Double)] {
    var points = [(200.0, 400.0)]
    for direction in directions {
        let last = points[points.count - 1]
        switch direction {
        case .up: points.append((last.0 + 8, last.1 - length))
        case .down: points.append((last.0 - 8, last.1 + length))
        case .left: points.append((last.0 - length, last.1 + 10))
        case .right: points.append((last.0 + length, last.1 - 10))
        }
    }
    return points
}

for gesture in TouchGesture.all {
    var tracker = TouchGestureTracker(), found: TouchGesture?
    switch gesture.shape {
    case .swipe(let directions):
        if case .recognized(let result)? = touch(&tracker, fingers: gesture.fingers, path(ends(directions, length: 120)), from: 0, lasting: 0.3) { found = result }
    case .tap(let count, let hold):
        for number in 1...count {
            let start = Double(number) * 0.3, isLast = number == count
            check(tracker.tick(time: start) == nil, "stuknięcie nie kończy się za wcześnie: \(gesture.name)")
            if case .recognized(let result)? = touch(&tracker, fingers: gesture.fingers, path([(200, 400), (204, 397)]), from: start, lasting: hold && isLast ? 0.8 : 0.1) { found = result }
        }
        if found == nil { found = tracker.tick(time: 5) }
    }
    check(found == gesture, "gest palcami: \(gesture.name), wyszło \(found?.name ?? "nic")")
}
check(Set(TouchGesture.all.map(\.id) + Gesture.all.map(\.id) + Gesture.pinches.map(\.id)).count == TouchGesture.all.count + Gesture.all.count + Gesture.pinches.count
      && Set(TouchGesture.all.map(\.name)).count == TouchGesture.all.count, "różne kody i nazwy gestów")
var zigzag = TouchGestureTracker()
check(touch(&zigzag, fingers: 2, path([(100, 300), (250, 300), (100, 300), (250, 300), (100, 300)]), from: 0, lasting: 0.8) == .unclear, "zygzak to nie przesunięcie")
var held = TouchGestureTracker()
held.began(1, at: CGPoint(x: 0, y: 0), time: 0)
held.cancel()
check(held.ended(1, at: CGPoint(x: 0, y: 0), time: 1) == nil && held.tick(time: 5) == nil, "palce trzymane podczas obrotu telefonu")

// Litery: same wzory, a potem krzywo napisane, w innym miejscu, wielkości i proporcjach.
for kind in LetterRecognizer.Kind.allCases {
    for sample in LetterRecognizer.samples(kind) {
        let large = sample.strokes.map { $0.map { CGPoint(x: $0.x * 3, y: $0.y * 3) } }
        check(LetterRecognizer.recognize(large, kinds: [kind]).letter == sample.letter, "wzór znaku \(sample.letter)")
    }
    check(Set(LetterRecognizer.samples(kind).map(\.letter)).union(kind == .symbols ? [".", ","] : []) == Set(kind.characters), "wzory: \(kind.rawValue)")
}
check(Set(LetterRecognizer.all).count == LetterRecognizer.all.count && Set(LetterRecognizer.all.map(LetterRecognizer.spoken)).count == LetterRecognizer.all.count, "różne znaki i nazwy")

// Prawdziwe próby użytkownika z wersji 5.6, których nie ma we wzorach.
var realGood = 0, realTotal = 0, realAll = 0
for line in try String(contentsOfFile: "Tests/proby-liter.txt", encoding: .utf8).split(separator: "\n") {
    let drawn = LetterRecognizer.read(String(line.dropFirst(2)))
    realTotal += 1
    if LetterRecognizer.recognize(drawn).letter == line.first { realGood += 1 }
    if LetterRecognizer.recognize(drawn, kinds: LetterRecognizer.Kind.allCases).letter == line.first { realAll += 1 }
}
print("Prawdziwe litery: \(realGood) z \(realTotal), wśród wszystkich znaków: \(realAll)")
check(realTotal > 100 && Double(realGood) >= Double(realTotal) * 0.95 && Double(realAll) >= Double(realTotal) * 0.9, "prawdziwe próby liter")

let circle: [[CGPoint]] = [(0...24).map { (step: Int) -> CGPoint in
    let angle = Double(step) * Double.pi / 12
    return CGPoint(x: 150 + 80 * cos(angle), y: 150 + 110 * sin(angle))
}]
let anyKind = LetterRecognizer.Kind.allCases
check(LetterRecognizer.recognize(circle, kinds: anyKind).letter == "O" && LetterRecognizer.recognize(circle, kinds: anyKind, preferred: ["0"]).letter == "0", "zero wygrywa z O, gdy ma czynność")
let touchDot = [[CGPoint(x: 50, y: 50)]], twoDots = [[CGPoint(x: 50, y: 50)], [CGPoint(x: 55, y: 200)]]
func symbol(_ strokes: [[CGPoint]]) -> Character? { LetterRecognizer.recognize(strokes, kinds: [.symbols]).letter }
let commaStroke = [[CGPoint(x: 80, y: 50), CGPoint(x: 60, y: 120)]], slashStroke = [[CGPoint(x: 180, y: 50), CGPoint(x: 80, y: 300)]]
check(symbol(touchDot) == "." && symbol(twoDots) == ":", "kropka i dwukropek")
check(symbol(commaStroke) == "," && symbol(slashStroke) == "/", "przecinek i ukośnik")
// Nauka: kształt, którego nie ma we wzorach.
let odd: [[CGPoint]] = [path([(0, 0), (120, 20), (10, 90), (130, 130), (60, 260)])]
let learned: [Character: [[[CGPoint]]]] = ["Q": [LetterRecognizer.read(LetterRecognizer.log(odd))]]
check(LetterRecognizer.recognize(odd).letter != "Q" && LetterRecognizer.recognize(odd, own: learned).letter == "Q", "nauka własnego pisma")

// Pisanie na wspólnym panelu.
var pad = PadWriter()
pad.began(1, at: CGPoint(x: 10, y: 10), time: 0)
pad.moved(1, to: CGPoint(x: 14, y: 12))
check(!pad.hasInk, "spokojny palec nie pisze")
pad.moved(1, to: CGPoint(x: 90, y: 12))
pad.ended(1, time: 1)
check(pad.hasInk && pad.take(time: 1.5) == nil && pad.take(time: 2.1)?.count == 1 && pad.take(time: 9) == nil, "znak kończy się po sekundzie i raz")
pad.began(1, at: CGPoint(x: 0, y: 0), time: 10)
pad.moved(1, to: CGPoint(x: 0, y: 90))
pad.began(2, at: CGPoint(x: 50, y: 0), time: 10.2)
pad.moved(1, to: CGPoint(x: 0, y: 190))
pad.ended(1, time: 10.5)
pad.ended(2, time: 10.6)
check(!pad.hasInk && pad.take(time: 20) == nil, "drugi palec to gest, a nie pisanie")
pad.began(3, at: CGPoint(x: 0, y: 0), time: 21)
pad.moved(3, to: CGPoint(x: 0, y: 90))
pad.ended(3, time: 21.4)
check(pad.take(time: 23) != nil, "po geście znowu można pisać")
var palm = PadWriter(ignoresOthers: true)
palm.began(1, at: CGPoint(x: 0, y: 0), time: 0)
palm.began(2, at: CGPoint(x: 9, y: 9), time: 0.1)
palm.moved(1, to: CGPoint(x: 0, y: 90))
palm.ended(1, time: 1)
palm.ended(2, time: 1)
check(palm.take(time: 3)?.count == 1, "oparta dłoń nie przeszkadza w samym pisaniu")
var letterTotal = 0, letterGood = 0
var letterErrors: [String] = []
for sample in LetterRecognizer.samples(.letters) {
    for (angle, slant, width) in [(-8.0, 0.1, 0.7), (6.0, -0.12, 0.9), (0.0, 0.2, 0.6), (9.0, 0.0, 1.1), (-5.0, 0.15, 0.8)] {
        let turn = angle * .pi / 180
        let written = sample.strokes.enumerated().map { index, stroke in
            stroke.map { point -> CGPoint in
                let y = Double(point.y) * 2 + Double(index) * 8, x = Double(point.x) * 2 * width + slant * y + 5 * sin(y / 30)
                return CGPoint(x: 60 + x * cos(turn) - y * sin(turn), y: 250 + x * sin(turn) + y * cos(turn))
            }
        }
        let letter = LetterRecognizer.recognize(written).letter
        letterTotal += 1
        if letter == sample.letter { letterGood += 1 } else { letterErrors.append("\(sample.letter)>\(letter.map(String.init) ?? "-")") }
    }
}
print("Litery: \(letterGood) z \(letterTotal), pomyłki: \(letterErrors.joined(separator: " "))")
check(Double(letterGood) >= Double(letterTotal) * 0.9, "krzywo napisane litery")
check(LetterRecognizer.recognize([path([(0, 0), (90, 40), (10, 80), (100, 120), (0, 160), (90, 200), (0, 240)])]).letter.map { $0 != "A" } ?? true, "zygzak to nie A")
check(LetterRecognizer.recognize([]).letter == nil && LetterRecognizer.spoken("A") == "A jak Adam" && LetterRecognizer.spoken("X") == "X", "brak litery i nazwy")
// MARK: Wersja 6.0

let names = ["gotowanie jajek", "Stoper 1", "Stoper 2", "Masaż pleców", "Jajka 5 minut"]
for (text, place) in [("Uruchom gotowanie jajek", 0), ("wystartuj gotowania jajek", 0), ("rozpocznij timer gotowanie jajek", 0), ("gotowanie jajek", 0),
                      ("uruchom stoper dwa", 2), ("włącz stoper drugi", 2), ("uruchom masaże pleców", 3), ("uruchom jajka 5 minut", 4)] {
    check(VoiceCommand.parse(text, names: names) == .saved(place), "nazwa: \(text)")
}
check(VoiceCommand.parse("uruchom 30 minut", names: names) == .timer(seconds: 1800) && VoiceCommand.parse("włącz timer 15 minut", names: names) == .timer(seconds: 900), "uruchomienie po czasie")
check(VoiceCommand.parse("uruchom zupę", names: names) == .unknown("zupę") && VoiceCommand.parse("uruchom stoper 12", names: names) == .unknown("stoper 12"), "nieznana nazwa")
check(VoiceCommand.parse("jaka jest bateria opaski", names: names) == .battery && VoiceCommand.parse("ile baterii ma opaska") == .battery && VoiceCommand.parse("znajdź opaskę") == .findBand, "opaska głosem")
check(VoiceCommand.parse("wyłącz", names: names) == .stop && VoiceCommand.parse("alarm o 15:30", names: names) == .alarm(hour: 15, minute: 30), "nazwy nie zasłaniają poleceń")

var catalog = Catalog(sections: [CatalogSection(id: 0, name: "Praca", items: [0, 1, 2]), CatalogSection(id: 1, name: "Kuchnia", items: [3, 4])])
check(Favorite.standard(timers: catalog, stopwatches: Catalog(sections: [CatalogSection(id: 0, name: "Stopery", items: [0, 1, 2])]))
      == [.timer(0), .timer(1), .timer(3), .timer(4), .stopwatch(0), .stopwatch(1)], "ulubione na start")
catalog.move(item: 0, by: 1)
catalog.move(item: 4, to: 0)
check(catalog.items == [1, 0, 2, 4, 3] && !catalog.canMove(item: 3, by: 1), "kolejność timerów")
check(catalog.addSection("Dom", after: 0) == 2 && catalog.sections.map(\.name) == ["Praca", "Dom", "Kuchnia"], "nowy nagłówek")
check(catalog.removeKeeping(0) && catalog.sections.map(\.items) == [[1, 0, 2, 4], [3]], "nagłówek bez utraty timerów")
check(catalog.removeWhole(2) == [1, 0, 2, 4] || catalog.removeWhole(1) == [3], "nagłówek z zawartością")
var trash = Catalog(sections: [CatalogSection(id: 0, name: "Praca", items: [0, 1, 2]), CatalogSection(id: 1, name: "Kuchnia", items: [3])])
let wholeTrash = trash, middle = trash.place(of: 1)!
trash.remove(1)
trash.insert(1, at: middle)
check(trash == wholeTrash, "przywrócenie timera na miejsce")
let kitchen = trash.sections[1]
trash.insert(kitchen, items: trash.removeWhole(1), at: 1)
check(trash == wholeTrash, "przywrócenie nagłówka z zawartością")
_ = trash.removeWhole(0)
trash.insert(1, at: middle)
check(trash.sections.map(\.name) == ["Kuchnia", "Praca"] && trash.items == [3, 1], "przywrócenie, gdy nagłówka już nie ma")
check(!Catalog(sections: [CatalogSection(id: 0, name: "A", items: [1])]).canMove(section: 0, by: 1) && Catalog.free([0, 1, 3]) == 2, "wolny numer")
check(TileColor.free(own: .red, used: TileColor.allCases) == TileColor.allCases && TileColor.next(used: [.yellow], number: 0) == .blue, "kolory przy wielu timerach")

check(BandHuami.pattern(on: 280, off: 270, count: 5) == [0xFF, 24, 1, 14, 1, 5], "wzór wibracji Huami")
check(BandHuami.call("ż") == [3, 1, 0xC5, 0xBC] && BandHuami.message(String(repeating: "ż", count: 200)).count <= 102, "napis na opasce Huami")
check(BandHuami.event([7]) == .reject && BandHuami.event([9]) == .ignore && BandHuami.event([8]) == .findPhone && BandHuami.event([0xFE, 3]) == .key(.next)
      && BandHuami.event([6]) == .state(BandState(worn: false)) && BandHuami.event([1]) == nil && BandHuami.event([]) == nil, "zdarzenia Huami")
check(BandHuami.live([12, 0x10, 0x27, 0, 0]) == BandLive(steps: 10_000) && BandHuami.live([12]) == nil, "kroki Huami")
let number = Array(UInt8(0)..<16)
check(BandHuami.login([0x10, 0x82, 1] + number) { $0.reversed() } == .answer([0x83, 0] + number.reversed())
      && BandHuami.login([0x10, 0x83, 1]) { $0 } == .done && BandHuami.login([0x10, 0x83, 7]) { $0 } == .refused, "logowanie Huami")
var ownBand = BandSettings.huami
ownBand.way = .mild
check(try JSONDecoder().decode(BandSettings.self, from: JSONEncoder().encode(ownBand)) == ownBand, "zapis ustawień opaski Huami")

check(LetterRecognizer.log([[CGPoint(x: 10, y: 10), CGPoint(x: 10, y: 110)]]) == "0,0 0,99 0,99", "litera w logu")

// Machanie z małymi progami.
for needed in WaveTracker.stepOptions {
    var waves = WaveTracker(needed: needed)
    _ = waves.add(steps: 100, time: 0)
    let fired = (1...25).first { waves.add(steps: 100 + $0, time: Double($0) * 0.6) }
    check(fired == needed, "próg machania \(needed)")
}

exit(failures == 0 ? 0 : 1)
