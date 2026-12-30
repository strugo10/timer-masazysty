import CoreMotion
import SwiftUI

/// Test panelu: razem ruchy telefonu z palcami, zsuwanie i pisanie, a osobno gesty TalkBacka i nauka pisma.
@MainActor
final class PadTest: ObservableObject {
    /// Jeden na całą aplikację, bo panel otwiera się też gestem.
    static let shared = PadTest()

    /// Co jest ćwiczone na panelu.
    enum Item: Hashable, Identifiable {
        /// Wszystko, co zna panel palców. Gesty TalkBacka są osobno, bo przesunięcia i stuknięcia mylą się z pisaniem i zsuwaniem.
        case anyGesture, motion(Gesture)
        case anyTouch, touch(TouchGesture)
        case anyWriting(LetterRecognizer.Kind), allWriting(LetterRecognizer.Kind)

        /// Kody rodzajów znaków w logu.
        static func code(_ kind: LetterRecognizer.Kind) -> String { kind == .letters ? "LIT" : kind == .digits ? "CYF" : "ZNA" }

        var id: String {
            switch self {
            case .anyGesture: "WSZ"
            case .motion(let gesture): gesture.id
            case .touch(let gesture): gesture.id
            case .anyTouch: "TBK"
            case .anyWriting(let kind): Self.code(kind)
            case .allWriting(let kind): Self.code(kind) + "-"
            }
        }

        var name: String {
            switch self {
            case .anyGesture: "Gesty z palcami i pisanie razem"
            case .anyTouch: "Dowolny gest TalkBacka"
            case .motion(let gesture): PadTest.name(gesture)
            case .touch(let gesture): gesture.name
            case .anyWriting(.letters): "Dowolna litera"
            case .anyWriting(.digits): "Dowolna cyfra"
            case .anyWriting(.symbols): "Dowolny znak"
            case .allWriting(.letters): "Litery po kolei, od A do Z"
            case .allWriting(.digits): "Cyfry po kolei, od 0 do 9"
            case .allWriting(.symbols): "Znaki po kolei"
            }
        }

        var detail: String? {
            if self == .anyGesture { return "Obroty, odchylenia, pchnięcia, zsuwanie i znaki" }
            guard case .touch(let gesture) = self else { return nil }
            return gesture.talkBack.map { "W TalkBacku: \($0)" }
        }

        /// Samo pisanie, bez gestów.
        var writes: LetterRecognizer.Kind? {
            switch self {
            case .anyWriting(let kind), .allWriting(let kind): kind
            default: nil
            }
        }

        /// Znaki do napisania po kolei.
        var sequence: [Character] { if case .allWriting(let kind) = self { kind.characters } else { [] } }

        var isTouch: Bool { if case .touch = self { true } else { self == .anyTouch } }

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
    static let legend = "nr;zadanie;wynik;szczegóły. Zadanie: WSZ=gesty i pisanie razem, TBK=dowolny gest TalkBacka, LIT, CYF, ZNA=dowolna litera, cyfra, znak, LIT-A=litera A. "
        + "Kody: 2S3=2 palce, potrójne stuknięcie, T=z przytrzymaniem; 1M-GP=przesunięcie w górę i w prawo; 2ZS, 2RO=zsunięcie, rozsunięcie. "
        + "Znaki: podobieństwo trzech najlepszych, mniej=lepiej, potem punkty kresek 0-99."

    /// Otwarty panel; brak oznacza listę.
    @Published private(set) var task: Item?
    @Published private(set) var status = ""
    @Published private(set) var lines: [String] = UserDefaults.standard.stringArray(forKey: linesKey) ?? []
    @Published private(set) var counts: [String: Int] = [:]
    @Published private(set) var fingers = 0
    /// Bieżące kreski znaku, do rysowania.
    @Published private(set) var strokes: [[CGPoint]] = []
    private var writer = PadWriter()

    private let window = PanelWindow()
    private let motion = CMMotionManager()
    private let haptics = Haptics()
    private let sounds = SoundPlayer()
    private let speaker = Speaker()
    private var recognizer = GestureRecognizer()
    private var touches = TouchGestureTracker()
    private var lastTimestamp: TimeInterval?
    private var lastTurn = -Double.infinity
    /// Który znak jest teraz w kolejce.
    private var letterIndex = 0
    private var clock: Task<Void, Never>?
    private var most = 0
    private var background: NSObjectProtocol?
    /// Podaje liczbę palców, gdy leżą spokojnie.
    private var counting: Task<Void, Never>?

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
        writer = PadWriter(ignoresOthers: new.writes != nil)
        touches.reset()
        if case .motion(let gesture) = new, new.isPhoneMove { recognizer = GestureRecognizer(expected: gesture) } else { recognizer = GestureRecognizer() }
        startMotion()
        switch new {
        case .anyGesture: say("Panel otwarty. Wykonaj gest z palcami albo napisz znak, a powiem, co odczytałam", after: delay)
        case .anyTouch: say("Panel otwarty. Wykonaj dowolny gest TalkBacka, a powiem, co odczytałam", after: delay)
        case .anyWriting: say("Panel otwarty. Napisz znak jednym palcem i oderwij go. Po sekundzie powiem, co odczytałam", after: delay)
        case .allWriting: say("Panel otwarty. Pisz jednym palcem. Na początek \(LetterRecognizer.spoken(new.sequence[letterIndex]))", after: delay)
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
        case .allWriting:
            letterIndex = (letterIndex + 1) % task.sequence.count
            writer.cancel()
            strokes = []
            say(LetterRecognizer.spoken(task.sequence[letterIndex]))
        case .motion, .touch:
            let index = Self.order.firstIndex(of: task) ?? -1
            begin(Self.order[(index + 1) % Self.order.count])
        case .anyGesture, .anyTouch, .anyWriting: break
        }
    }

    var hasNext: Bool {
        switch task {
        case .motion, .touch, .allWriting: true
        default: false
        }
    }

    // MARK: Dotyk

    func touched(_ count: Int) {
        guard let task else { return }
        defer { fingers = count }
        most = fingers == 0 ? count : max(most, count)
        counting?.cancel()
        // Przy pisaniu dźwięki palców by przeszkadzały.
        guard task.writes == nil, count > fingers else { return }
        // Na wspólnym panelu jeden palec może właśnie zaczynać pisać.
        guard count > 1 || task != .anyGesture else { return }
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
        if task.writes != nil || task == .anyGesture {
            switch phase {
            case .began: writer.began(finger, at: point, time: time)
            case .moved: writer.moved(finger, to: point)
            default:
                writer.ended(finger, time: time)
                if phase == .cancelled { writer.cancel() }
            }
            strokes = task.writes != nil || writer.hasInk ? writer.strokes : []
            return
        }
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
        // Gesty TalkBacka mają własne przesunięcia, więc zsunięcia się wtedy nie liczą.
        guard let task, task.writes == nil, !task.isTouch, now - lastTurn > 0.3 else { return }
        writer.cancel()
        touches.cancel()
        // Ruch telefonu jest teraz ćwiczony, więc drobne przesunięcie palców się nie liczy.
        guard !task.isPhoneMove else { return }
        let gesture = Gesture(fingers: pinch.fingers, motion: .pinch(open: pinch.open))
        finish(gesture.id, Self.name(gesture))
    }

    func interrupted() {
        touches.reset()
        writer = PadWriter(ignoresOthers: task?.writes != nil)
        strokes = []
        guard let task, task.writes == nil, most > 0 else { return }
        append(expected: task.id, result: "PRZERWANE", detail: "palce \(most)")
        say("System iPhone'a przerwał dotyk. Palców: \(most)", after: 0.4)
    }

    private func tick() {
        guard let task else { return }
        if task.writes != nil || task == .anyGesture {
            let began = writer.began
            guard let done = writer.take(time: now) else { return }
            strokes = []
            // Palec trzymany podczas ruchu telefonu niczego nie pisze.
            if task.writes != nil || lastTurn < began { finishWriting(done) }
        } else if let gesture = touches.tick(time: now), !task.isPhoneMove {
            finish(gesture.id, gesture.name)
        }
    }

    // MARK: Ruch telefonu

    private func startMotion() {
        motion.stopDeviceMotionUpdates()
        lastTimestamp = nil
        guard let task, task == .anyGesture || task.isPhoneMove, motion.isDeviceMotionAvailable else { return }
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
                if case .recognized = attempt.outcome { writer.cancel(); strokes = [] }
                let detail = (attempt.metrics + ["p\(attempt.minFingers)-\(attempt.maxFingers)", "t\(attempt.outMs)-\(attempt.backMs)"]).joined(separator: ",")
                switch attempt.outcome {
                case .recognized(let gesture): finish(gesture.id, Self.name(gesture), detail: detail)
                case .small, .noReturn, .turned:
                    guard task.isPhoneMove else { continue }
                    let failure: (code: String, message: String) = switch attempt.outcome {
                    case .small: ("MALY", "Za mały ruch")
                    case .noReturn: ("BRAK_POWROTU", "Brak powrotu")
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
        say(task == .anyGesture || task == .anyTouch ? name : isGood ? "Dobrze, \(Gesture.fingersName(task.fingers ?? most))" : "Wyszło: \(name)", after: 0.4)
    }

    // MARK: Pisanie

    /// Znaki takie jak średnik rozdzielałyby pola logu, więc mają w nim nazwy.
    private static func code(_ character: Character) -> String {
        LetterRecognizer.kind(character) == .symbols ? LetterRecognizer.spoken(character).replacingOccurrences(of: " ", with: "_") : String(character)
    }

    private func finishWriting(_ written: [[CGPoint]]) {
        guard let task else { return }
        let size = LetterRecognizer.size(written), kinds = task.writes.map { [$0] } ?? LetterRecognizer.Kind.allCases
        if max(size.width, size.height) < LetterRecognizer.smallest, task.writes != .symbols {
            // Na wspólnym panelu to zwykłe dotknięcie.
            if task.writes != nil { say("Za małe. Napisz większy znak") }
            return
        }
        let expected = task.sequence.isEmpty ? nil : task.sequence[letterIndex]
        let result = LetterRecognizer.recognize(written, kinds: kinds, own: Handwriting.shared.examples)
        let best = result.matches.prefix(3).map { "\(Self.code($0.letter))\(Int($0.distance * 1000))" }.joined(separator: ",")
        append(expected: expected.map { "\(Item.code(kinds[0]))-\(Self.code($0))" } ?? task.id,
               result: result.letter.map { $0 == expected ? "OK" : Self.code($0) } ?? "NIEJASNE", detail: "\(best);\(LetterRecognizer.log(written))")
        // Wiadomo, co miało wyjść, więc aplikacja uczy się tego kształtu.
        let isLearned = expected.map { Handwriting.shared.learn($0, written, result) } ?? false
        var message: String
        if let letter = result.letter {
            sounds.play("etap2")
            haptics.playReturn()
            message = "Rozpoznałam: \(LetterRecognizer.spoken(letter))"
            if let expected, letter == expected { message = "Dobrze" } else if isLearned { message += ", zapamiętuję poprawkę" }
            else if let second = result.second { message += ". Podobne też: \(LetterRecognizer.spoken(second))" }
        } else {
            message = "Nie rozpoznaję tego znaku" + (isLearned ? ", zapamiętuję go" : "")
        }
        if expected != nil {
            letterIndex += 1
            guard letterIndex < task.sequence.count else {
                letterIndex = 0
                return say("\(message). To był ostatni znak. Możesz zacząć od nowa albo zamknąć panel", after: 0.3)
            }
            message += ". Teraz \(LetterRecognizer.spoken(task.sequence[letterIndex]))"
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
        // Próby po kolei liczą się razem, np. LIT-A i LIT-B.
        let id = ["LIT-", "CYF-", "ZNA-"].first { fields[1].hasPrefix($0) } ?? String(fields[1])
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
    @ObservedObject private var handwriting = Handwriting.shared

    var body: some View {
        List {
            Section {
                row(.anyGesture)
            } footer: {
                Text("To samo, co rozumie panel palców. Każda pozycja otwiera panel na cały ekran. Pozycje niżej sprawdzają jeden gest, a przycisk Następny na panelu przechodzi do kolejnego.")
            }
            Section {
                ForEach(LetterRecognizer.Kind.allCases, id: \.self) { row(.anyWriting($0)) }
                ForEach(LetterRecognizer.Kind.allCases, id: \.self) { row(.allWriting($0)) }
                if handwriting.count > 0 {
                    LabeledContent("Zapamiętane próby pisma", value: "\(handwriting.count)")
                    Button("Zapomnij moje pismo", role: .destructive) { handwriting.forget() }
                }
            } header: {
                Text("Pisanie")
            } footer: {
                Text("Przy próbach po kolei aplikacja uczy się Twojego pisma, bo wie, jaki znak miał powstać.")
            }
            ForEach(PadTest.groups) { group in
                Section(group.id) {
                    if group.id == TouchGesture.groups.first?.id { row(.anyTouch) }
                    ForEach(group.items) { row($0) }
                }
            }
            Section {
                Button("Wyniki i wysyłanie") { Navigator.shared.open(.results) }
            } header: {
                Text("Zapisane próby: \(test.attempts)")
            }
        }
        .navigationTitle("Panel testowy")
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
            test.open(.anyWriting(.letters))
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
            TouchPad(onChange: { count, _ in test.touched(count) }, onScrub: { if test.task?.writes == nil { test.close() } },
                     onPinch: { test.pinched($0) }, onInterrupt: { test.interrupted() }, onTouch: { test.moved($0, $1, $2, $3) })
                .background(Color(.secondarySystemBackground))
                .overlay {
                    ZStack {
                        if test.task?.writes == nil, test.strokes.isEmpty {
                            Text("\(test.fingers)").font(.system(size: 120, weight: .bold, design: .rounded)).foregroundStyle(Color.primary)
                        }
                        PadInk(strokes: test.strokes)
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
