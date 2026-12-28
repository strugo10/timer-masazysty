import CoreMotion
import SwiftUI

/// Test panelu dotykowego: ruchy telefonu z palcami na ekranie, zsuwanie, gesty TalkBacka i pisanie liter.
@MainActor
final class PadTest: ObservableObject {
    /// Jeden na całą aplikację, bo panel otwiera się też gestem.
    static let shared = PadTest()

    /// Co jest ćwiczone na panelu.
    enum Item: Hashable, Identifiable {
        case anyGesture, motion(Gesture), touch(TouchGesture)
        case anyLetter, allLetters

        var id: String {
            switch self {
            case .anyGesture: "WSZ"
            case .motion(let gesture): gesture.id
            case .touch(let gesture): gesture.id
            case .anyLetter: "LIT"
            case .allLetters: "ABC"
            }
        }

        var name: String {
            switch self {
            case .anyGesture: "Dowolny gest"
            case .motion(let gesture): PadTest.name(gesture)
            case .touch(let gesture): gesture.name
            case .anyLetter: "Dowolna litera"
            case .allLetters: "Litery po kolei, od A do Z"
            }
        }

        var detail: String? {
            guard case .touch(let gesture) = self else { return nil }
            return gesture.talkBack.map { "W TalkBacku: \($0)" }
        }

        var isLetters: Bool { self == .anyLetter || self == .allLetters }

        /// Ile palców trzeba położyć.
        var fingers: Int? {
            switch self {
            case .motion(let gesture): gesture.fingers
            case .touch(let gesture): gesture.fingers
            default: nil
            }
        }

        /// Trzymane palce mogą zostać, gdy sam ruch wykonuje telefon.
        var isPhoneMove: Bool {
            guard case .motion(let gesture) = self else { return false }
            return gesture.motion.kind != .pinch
        }
    }

    struct Group: Identifiable {
        let id: String
        let items: [Item]
    }

    static let groups: [Group] =
        (Gesture.groups.filter { $0.gestures.contains { $0.fingers > 0 } } + Gesture.pinchGroups).map { Group(id: $0.id, items: $0.gestures.map(Item.motion)) }
        + TouchGesture.groups.map { Group(id: $0.id, items: $0.gestures.map(Item.touch)) }

    /// Kolejność przycisku Następny.
    private static let order: [Item] = groups.flatMap(\.items)

    static let linesKey = "padTestLog"
    static let legend = "nr;zadanie;wynik;szczegóły. Zadanie: WSZ=dowolny gest, LIT=dowolna litera, LIT-A=litera A. "
        + "Kody: 2S3=2 palce, potrójne stuknięcie, T=z przytrzymaniem; 1M-GP=przesunięcie w górę i w prawo; 2ZS, 2RO=zsunięcie, rozsunięcie. "
        + "Litery: podobieństwo trzech najlepszych, mniej=lepiej, potem punkty kresek 0-99."

    /// Otwarty panel; brak oznacza listę.
    @Published private(set) var task: Item?
    @Published private(set) var status = ""
    @Published private(set) var lines: [String] = UserDefaults.standard.stringArray(forKey: linesKey) ?? []
    @Published private(set) var counts: [String: Int] = [:]
    @Published private(set) var fingers = 0
    /// Bieżące kreski litery, do rysowania.
    @Published private(set) var strokes: [[CGPoint]] = []

    private let window = PanelWindow()
    private let motion = CMMotionManager()
    private let haptics = Haptics()
    private let sounds = SoundPlayer()
    private let speaker = Speaker()
    private var recognizer = GestureRecognizer()
    private var touches = TouchGestureTracker()
    private var lastTimestamp: TimeInterval?
    private var lastTurn = -Double.infinity
    /// Która litera jest teraz w kolejce.
    private var letterIndex = 0
    private var clock: Task<Void, Never>?
    private var lastLift = 0.0
    private var most = 0
    private var background: NSObjectProtocol?
    /// Podaje liczbę palców, gdy leżą spokojnie.
    private var counting: Task<Void, Never>?

    /// Tyle sekund po oderwaniu palca kończy literę, żeby zdążyć z następną kreską.
    private static let letterPause = 1.0

    private init() { for line in lines { count(line) } }

    func clear() {
        lines = []
        counts = [:]
        UserDefaults.standard.removeObject(forKey: Self.linesKey)
    }

    var attempts: Int { lines.count }

    private var now: Double { ProcessInfo.processInfo.systemUptime }

    // MARK: Panel

    func open(_ new: Item) {
        GestureControl.shared.closePanel()
        guard window.show(PadTestPanel(test: self)) else { return }
        // Zwykłe gesty milczą tylko przy otwartym panelu, a nie na samej liście.
        GestureMonitor.shared.suspend(.padTest)
        // Dzięki temu dźwięki słychać także w trybie cichym.
        KeepAlive.add(.test)
        background = NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.close() }
        }
        letterIndex = 0
        haptics.prepare()
        ScreenAwake.set(.test, true)
        sounds.play("panelWlaczony")
        begin(new, after: 1)
        clock?.cancel()
        clock = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(80))
                self?.tick()
            }
        }
    }

    private func begin(_ new: Item, after delay: Double = 0.2) {
        task = new
        strokes = []
        touches.reset()
        if case .motion(let gesture) = new, new.isPhoneMove { recognizer = GestureRecognizer(expected: gesture) } else { recognizer = GestureRecognizer() }
        startMotion()
        switch new {
        case .anyGesture: say("Panel otwarty. Wykonaj dowolny gest, a powiem, co odczytałam", after: delay)
        case .anyLetter: say("Panel otwarty. Napisz literę jednym palcem i oderwij go. Po sekundzie powiem, co odczytałam", after: delay)
        case .allLetters: say("Panel otwarty. Pisz jednym palcem. Pierwsza litera: \(LetterRecognizer.spoken(LetterRecognizer.letters[letterIndex]))", after: delay)
        case .motion, .touch: say("Wykonaj: \(new.name)", after: delay)
        }
    }

    func close() {
        guard task != nil else { return }
        window.hide()
        counting?.cancel()
        if let background { NotificationCenter.default.removeObserver(background) }
        background = nil
        // Najpierw zwykłe gesty przejmują czuwanie, bo w tle nie dałoby się go zacząć od nowa.
        GestureMonitor.shared.unsuspend(.padTest)
        KeepAlive.remove(.test)
        clock?.cancel()
        motion.stopDeviceMotionUpdates()
        task = nil
        fingers = 0
        strokes = []
        ScreenAwake.set(.test, false)
        sounds.play("panelWylaczony")
        say("Panel zamknięty", after: 0.8)
    }

    /// Następny gest z listy albo następna litera.
    func next() {
        guard let task else { return }
        defer { window.focusPad() }
        switch task {
        case .allLetters:
            letterIndex = (letterIndex + 1) % LetterRecognizer.letters.count
            strokes = []
            say("Litera: \(LetterRecognizer.spoken(LetterRecognizer.letters[letterIndex]))")
        case .motion, .touch:
            let index = Self.order.firstIndex(of: task) ?? -1
            begin(Self.order[(index + 1) % Self.order.count])
        case .anyGesture, .anyLetter: break
        }
    }

    var hasNext: Bool { task != .anyGesture && task != .anyLetter }

    // MARK: Dotyk

    func touched(_ count: Int) {
        guard let task else { return }
        defer { fingers = count }
        most = fingers == 0 ? count : max(most, count)
        counting?.cancel()
        // Przy pisaniu dźwięki palców by przeszkadzały.
        guard !task.isLetters, count > fingers else { return }
        sounds.play("palce\(min(count, 5))")
        haptics.playFingers(count)
        // Szybki gest poda liczbę palców razem z wynikiem.
        guard count > 1 || task.isPhoneMove else { return }
        counting = Task { [weak self] in
            try? await Task.sleep(for: .seconds(0.5))
            if !Task.isCancelled { self?.say(Gesture.fingersName(count), after: 0) }
        }
    }

    func moved(_ finger: Int, _ point: CGPoint, _ phase: UITouch.Phase, _ time: Double) {
        guard let task else { return }
        if task.isLetters { return write(finger, point, phase, time) }
        switch phase {
        case .began: touches.began(finger, at: point, time: time)
        case .moved: touches.moved(finger, to: point)
        case .ended:
            guard let outcome = touches.ended(finger, at: point, time: time) else { return }
            // Palce trzymane podczas ruchu telefonu to nie przytrzymanie.
            guard !task.isPhoneMove, time - lastTurn > 1 else { return }
            switch outcome {
            case .recognized(let gesture): finish(gesture.id, gesture.name)
            case .unclear: finish("NIEJASNE", nil)
            }
        default: touches.reset()
        }
    }

    func pinched(_ pinch: PinchTracker.Pinch) {
        guard let task, !task.isLetters, now - lastTurn > 0.3 else { return }
        touches.cancel()
        // Ruch telefonu jest teraz ćwiczony, więc drobne przesunięcie palców się nie liczy.
        guard !task.isPhoneMove else { return }
        let gesture = Gesture(fingers: pinch.fingers, motion: .pinch(open: pinch.open))
        finish(gesture.id, Self.name(gesture))
    }

    func interrupted() {
        touches.reset()
        guard let task, !task.isLetters, most > 0 else { return }
        append(expected: task.id, result: "PRZERWANE", detail: "palce \(most)")
        say("System iPhone'a przerwał dotyk. Palców: \(most)", after: 0.4)
    }

    private func tick() {
        guard let task else { return }
        if task.isLetters {
            if !strokes.isEmpty, fingers == 0, now - lastLift >= Self.letterPause { finishLetter() }
        } else if let gesture = touches.tick(time: now), !task.isPhoneMove {
            finish(gesture.id, gesture.name)
        }
    }

    // MARK: Ruch telefonu

    private func startMotion() {
        motion.stopDeviceMotionUpdates()
        lastTimestamp = nil
        guard task?.isLetters == false, motion.isDeviceMotionAvailable else { return }
        motion.deviceMotionUpdateInterval = 0.01
        motion.startDeviceMotionUpdates(to: .main) { [weak self] data, _ in
            guard let data else { return }
            let sample = MotionSample(data), timestamp = data.timestamp
            MainActor.assumeIsolated { self?.handle(sample, timestamp) }
        }
    }

    private func handle(_ reading: MotionSample, _ timestamp: TimeInterval) {
        defer { lastTimestamp = timestamp }
        // Przy ćwiczeniu stuknięć i przesunięć telefon może się trochę ruszać.
        guard let lastTimestamp, let task, task == .anyGesture || task.isPhoneMove else { return }
        var sample = reading
        sample.dt = timestamp - lastTimestamp
        sample.fingers = fingers
        if sample.rate.length > 90 { lastTurn = now }
        for event in recognizer.add(sample) {
            switch event {
            case .reached:
                if fingers > 0 {
                    sounds.play("etap1")
                    haptics.playTurn()
                }
            case .finished(let attempt):
                // Ruch bez palców nie należy do tego testu, ale przy ćwiczeniu mówi, że palce nie dotarły.
                guard attempt.maxFingers > 0 || task.isPhoneMove else { continue }
                // Oderwanie palców po ruchu telefonu nie jest już osobnym gestem.
                touches.cancel()
                let detail = (attempt.metrics + ["p\(attempt.minFingers)-\(attempt.maxFingers)", "t\(attempt.outMs)-\(attempt.backMs)"]).joined(separator: ",")
                switch attempt.outcome {
                case .recognized(let gesture): finish(gesture.id, Self.name(gesture), detail: detail)
                case .small, .noReturn, .backwards, .turned:
                    guard task.isPhoneMove else { continue }
                    let failure: (code: String, message: String) = switch attempt.outcome {
                    case .small: ("MALY", "Za mały ruch")
                    case .noReturn: ("BRAK_POWROTU", "Brak powrotu")
                    case .backwards: ("NAJPIERW_W_TYL", "Najpierw do przodu")
                    default: ("OBROT", "Telefon się obrócił")
                    }
                    append(expected: task.id, result: failure.code, detail: detail)
                    say(failure.message, after: 0.4)
                }
            }
        }
    }

    // MARK: Wynik gestu

    /// Np. 2 palce, obrót w lewo o 90.
    nonisolated static func name(_ gesture: Gesture) -> String {
        "\(Gesture.fingersName(gesture.fingers)), \(gesture.reportName.prefix(1).lowercased() + gesture.reportName.dropFirst())"
    }

    private func finish(_ id: String, _ name: String?, detail: String = "") {
        guard let task else { return }
        counting?.cancel()
        let isGood = id == task.id
        append(expected: task.id, result: isGood ? "OK" : id, detail: detail)
        guard let name else { return say("Nie rozpoznaję tego gestu, \(Gesture.fingersName(most))", after: 0.3) }
        sounds.play("etap2")
        haptics.playReturn()
        say(task == .anyGesture ? name : isGood ? "Dobrze, \(Gesture.fingersName(task.fingers ?? most))" : "Wyszło: \(name)", after: 0.4)
    }

    // MARK: Litery

    private var pen: Int?

    private func write(_ finger: Int, _ point: CGPoint, _ phase: UITouch.Phase, _ time: Double) {
        switch phase {
        case .began:
            guard pen == nil else { return }
            pen = finger
            strokes.append([point])
        case .moved:
            guard pen == finger, !strokes.isEmpty else { return }
            strokes[strokes.count - 1].append(point)
        default:
            guard pen == finger else { return }
            pen = nil
            lastLift = time
        }
    }

    private func finishLetter() {
        let written = strokes
        strokes = []
        let points = written.flatMap { $0 }
        let xs = points.map(\.x), ys = points.map(\.y)
        guard let left = xs.min(), let right = xs.max(), let top = ys.min(), let bottom = ys.max(),
              max(right - left, bottom - top) >= LetterRecognizer.smallest else { return say("Za małe. Napisz literę większą") }
        let expected = task == .allLetters ? LetterRecognizer.letters[letterIndex] : nil
        let result = LetterRecognizer.recognize(written)
        let best = result.matches.prefix(3).map { "\($0.letter)\(Int($0.distance * 1000))" }.joined(separator: ",")
        append(expected: expected.map { "LIT-\($0)" } ?? "LIT", result: result.letter.map { $0 == expected ? "OK" : String($0) } ?? "NIEJASNE",
               detail: "\(best);\(LetterRecognizer.log(written))")
        var message: String
        if let letter = result.letter {
            sounds.play("etap2")
            haptics.playReturn()
            message = "Rozpoznałam: \(LetterRecognizer.spoken(letter))"
            if let expected, letter == expected { message = "Dobrze" } else if let second = result.second { message += ". Podobna też do \(second)" }
        } else {
            message = "Nie rozpoznaję tej litery"
        }
        if expected != nil {
            letterIndex += 1
            guard letterIndex < LetterRecognizer.letters.count else {
                letterIndex = 0
                return say("\(message). To była ostatnia litera. Możesz zacząć od nowa albo zamknąć panel", after: 0.3)
            }
            message += ". Teraz \(LetterRecognizer.spoken(LetterRecognizer.letters[letterIndex]))"
        }
        say(message, after: 0.3)
    }

    // MARK: Log

    private func append(expected: String, result: String, detail: String) {
        let line = "\(lines.count + 1);\(expected);\(result);\(detail)"
        lines.append(line)
        if lines.count > 1000 { lines.removeFirst(lines.count - 1000) }
        count(line)
        UserDefaults.standard.set(lines, forKey: Self.linesKey)
    }

    private func count(_ line: String) {
        let fields = line.split(separator: ";", omittingEmptySubsequences: false)
        guard fields.count > 2 else { return }
        let id = fields[1].hasPrefix("LIT-") ? "ABC" : String(fields[1])
        counts[id, default: 0] += 1
    }

    private func say(_ text: String, after delay: Double = 0.2) {
        status = text
        speaker.say(text, after: delay, always: true)
    }
}

/// Lista gestów i liter do sprawdzenia. Wybrana pozycja otwiera panel na cały ekran.
struct PadTestView: View {
    @EnvironmentObject private var phone: GestureTest
    @ObservedObject private var test = PadTest.shared

    var body: some View {
        List {
            Section {
                row(.anyGesture)
                row(.anyLetter)
                row(.allLetters)
            } footer: {
                Text("Wybrana pozycja otwiera panel na cały ekran. Pozostałe pozycje sprawdzają jeden gest, a przycisk Następny na panelu przechodzi do kolejnego.")
            }
            ForEach(PadTest.groups) { group in
                Section(group.id) { ForEach(group.items) { row($0) } }
            }
            Section {
                Button("Wyniki i wysyłanie: ekran Testy") { Navigator.shared.open(.tests) }
            } header: {
                Text("Zapisane próby: \(test.attempts)")
            }
        }
        .navigationTitle("Panel dotykowy")
        .navigationBarTitleDisplayMode(.inline)
        .contextHelp(.padTest)
        .onAppear {
            // Dwa testy naraz odpowiadałyby na ten sam ruch.
            phone.stop()
        }
        .onDisappear { test.close() }
        .task {
            // Zrzut ekranu w symulatorze.
            guard ProcessInfo.processInfo.arguments.contains("-panelTestu") else { return }
            try? await Task.sleep(for: .seconds(2))
            test.open(.anyLetter)
        }
    }

    private func row(_ task: PadTest.Item) -> some View {
        TestRow(title: task.name, detail: task.detail, count: test.counts[task.id] ?? 0, isSelected: nil) { test.open(task) }
    }
}

/// Przyciski są u góry, a całą resztę zajmuje panel, na którym dotyk trafia prosto do aplikacji.
private struct PadTestPanel: View {
    @ObservedObject var test: PadTest

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button("Zamknij") { test.close() }.frame(minHeight: 44)
                Spacer()
                if test.hasNext { Button("Następny") { test.next() }.frame(minHeight: 44) }
            }
            .font(.headline)
            .padding(.horizontal)
            VStack(spacing: 4) {
                if let task = test.task { Text(task.name).font(.headline).accessibilityAddTraits(.isHeader) }
                Text(test.status).foregroundStyle(Color.secondary)
            }
            .multilineTextAlignment(.center)
            .padding(.horizontal)
            .padding(.bottom, 8)
            TouchPad(onChange: { count, _ in test.touched(count) }, onScrub: { if test.task?.isLetters == false { test.close() } },
                     onPinch: { test.pinched($0) }, onInterrupt: { test.interrupted() }, onTouch: { test.moved($0, $1, $2, $3) })
                .background(Color(.secondarySystemBackground))
                .overlay {
                    ZStack {
                        if test.task?.isLetters == true {
                            Path { path in
                                for stroke in test.strokes { path.addLines(stroke) }
                            }
                            .stroke(Color.primary, style: StrokeStyle(lineWidth: 10, lineCap: .round, lineJoin: .round))
                        } else {
                            Text("\(test.fingers)").font(.system(size: 120, weight: .bold, design: .rounded)).foregroundStyle(Color.primary)
                        }
                    }
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }
                .ignoresSafeArea(edges: .bottom)
        }
        .background(Color(.systemBackground))
        .defersSystemGestures(on: .all)
        .accessibilityAction(.escape) { test.close() }
    }
}
