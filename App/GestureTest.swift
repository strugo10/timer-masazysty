import AudioToolbox
import CoreMotion
import SwiftUI

/// Tymczasowy test gestów: mierzy ruchy telefonu i zapisuje je do logu.
@MainActor
final class GestureTest: ObservableObject {
    @Published private(set) var isOn = false
    /// Wybrany gest; brak oznacza wszystkie.
    @Published private(set) var selected: Gesture?
    @Published private(set) var status = "Wykonaj dowolny gest albo wybierz jeden z listy."
    @Published private(set) var lines: [String]
    @Published private(set) var counts: [String: Int] = [:]
    @Published private(set) var panelVisible = false
    @Published var worksInBackground: Bool {
        didSet {
            UserDefaults.standard.set(worksInBackground, forKey: Self.backgroundKey)
            updateKeepAlive()
        }
    }

    @Published private(set) var issueURLs: [URL] = []

    /// Liczba palców na panelu dotyku.
    private var fingers = 0

    private static let linesKey = "gestureLog2"
    private static let backgroundKey = "gesturesInBackground"
    private let motion = CMMotionManager()
    private let haptics = Haptics()
    private let sounds = SoundPlayer()
    private let speaker = Speaker()
    private var recognizer = GestureRecognizer()
    private var calibrator: Calibrator?
    private var upright: Vector?
    private var lastTimestamp: TimeInterval?
    private var backgroundSince: Date?
    private var backgroundSamples = 0
    private var screenVisible = false
    private var fingerReport: Task<Void, Never>?
    private var lastResult = Date.distantPast

    init() {
        let defaults = UserDefaults.standard
        defaults.removeObject(forKey: "gestureLog")
        lines = defaults.stringArray(forKey: Self.linesKey) ?? []
        worksInBackground = defaults.object(forKey: Self.backgroundKey) as? Bool ?? true
        for line in lines { count(line) }
        issueURLs = GestureLog.issueURLs(header: header, lines: lines)
    }

    private var isActive: Bool { UIApplication.shared.applicationState == .active }

    // MARK: Log

    var attempts: Int { counts.values.reduce(0, +) }

    var header: String { AppInfo.header }

    var fullLog: String { ([header, GestureLog.legend] + lines).joined(separator: "\n") }

    func copyLog() {
        UIPasteboard.general.string = fullLog
    }

    func clear() {
        lines = []
        counts = [:]
        issueURLs = []
        UserDefaults.standard.removeObject(forKey: Self.linesKey)
        status = "Log wyczyszczony."
    }

    private func append(_ line: String) {
        lines.append(line)
        count(line)
        issueURLs = GestureLog.issueURLs(header: header, lines: lines)
        UserDefaults.standard.set(lines, forKey: Self.linesKey)
    }

    private func count(_ line: String) {
        let fields = line.split(separator: ";")
        if fields.count > 3 { counts[String(fields[1]), default: 0] += 1 }
    }

    // MARK: Włączanie i tło

    /// Test trwa niezależnie od timera, a po wyjściu z ekranu tylko wtedy, gdy wolno mu działać w tle.
    func screenAppeared() {
        screenVisible = true
        ScreenAwake.set(.test, true)
        haptics.prepare()
        GestureMonitor.shared.suspend()
        if !isOn { start() }
    }

    func screenDisappeared() {
        screenVisible = false
        ScreenAwake.set(.test, false)
        setPanel(false)
        // Diagnostyka ma pierwszeństwo: nie może liczyć gestów razem z testem.
        if !worksInBackground || GestureMonitor.shared.isOn { stop() } else if isOn { say("Test gestów działa dalej.", after: 1) }
        GestureMonitor.shared.unsuspend()
    }

    func start() {
        isOn = true
        updateKeepAlive()
        startMotion()
    }

    func stop() {
        isOn = false
        motion.stopDeviceMotionUpdates()
        lastTimestamp = nil
        backgroundSince = nil
        fingerReport?.cancel()
        speaker.stop()
        KeepAlive.remove(.test)
    }

    func enteredBackground() {
        fingers = 0
        guard isOn, worksInBackground else { return }
        backgroundSince = Date()
        backgroundSamples = 0
        startMotion()
    }

    func becameActive() {
        guard isOn else { return }
        if let since = backgroundSince {
            append(GestureLog.backgroundLine(seconds: Date().timeIntervalSince(since), samples: backgroundSamples))
            backgroundSince = nil
        }
        haptics.prepare()
        updateKeepAlive()
        startMotion()
    }

    private func updateKeepAlive() {
        if isOn, worksInBackground { KeepAlive.add(.test) } else { KeepAlive.remove(.test) }
    }

    /// Uruchamia czujniki od nowa, bo przy przejściu do tła i z powrotem odczyty potrafią się urwać.
    private func startMotion() {
        guard motion.isDeviceMotionAvailable else {
            status = "To urządzenie nie ma czujnika ruchu."
            return
        }
        motion.stopDeviceMotionUpdates()
        lastTimestamp = nil
        motion.deviceMotionUpdateInterval = 0.01
        motion.startDeviceMotionUpdates(to: .main) { [weak self] data, _ in
            guard let data else { return }
            let sample = MotionSample(data)
            let timestamp = data.timestamp
            MainActor.assumeIsolated { self?.handle(sample, timestamp: timestamp) }
        }
    }

    // MARK: Wybór gestu

    func select(_ gesture: Gesture?) {
        selected = gesture
        calibrator = nil
        resetRecognizer()
        guard let gesture else {
            say("Wszystkie gesty. Powiem, co odczytam.")
            return
        }
        if case .tilt = gesture.motion, upright == nil {
            setPanel(false)
            calibrate()
            return
        }
        let needsPanel = gesture.fingers > 0
        let changed = needsPanel != panelVisible
        setPanel(needsPanel)
        say("Wybrano: \(gesture.name)." + (changed && needsPanel ? " \(Self.panelMessage)" : ""))
    }

    func calibrate() {
        calibrator = Calibrator()
        say("Kalibracja. Trzymaj telefon pionowo, portem ładowania w dół, i nie ruszaj nim.")
    }

    private func resetRecognizer() {
        recognizer = GestureRecognizer(expected: selected, upright: upright ?? TiltTracker.vertical)
    }

    static let panelMessage = "Panel dotyku włączony. Zajmuje dolną połowę ekranu, na całą szerokość."

    private func setPanel(_ visible: Bool) {
        guard visible != panelVisible else { return }
        panelVisible = visible
        fingers = 0
        fingerReport?.cancel()
        sounds.play(visible ? "panelWlaczony" : "panelWylaczony")
    }

    /// Potwierdza palce na panelu: tyle stuknięć, ile palców, a gdy palce się ustalą, także słowami.
    func touched(_ count: Int, nearTop: Bool) {
        let changed = count != fingers
        fingers = count
        fingerReport?.cancel()
        guard count > 0 else {
            // Oderwanie palców sygnalizuje sam dźwięk, żeby nie przerywać odczytu wyniku.
            if changed { sounds.play("palceBrak") }
            return
        }
        if changed {
            sounds.play("palce\(min(count, 4))")
            haptics.playFingers(count)
        }
        fingerReport = Task {
            try? await Task.sleep(for: .milliseconds(450))
            guard !Task.isCancelled, isActive, calibrator == nil, Date().timeIntervalSince(lastResult) > 2 else { return }
            var message = Gesture.fingersName(count)
            if let needed = selected?.fingers, needed > 0 {
                message += needed == count ? ", dobrze" : ", potrzeba \(needed)"
            }
            if nearTop { message += ". Blisko górnego brzegu panelu, przesuń niżej" }
            say(message, after: 0)
        }
    }

    // MARK: Odczyty

    private func handle(_ reading: MotionSample, timestamp: TimeInterval) {
        defer { lastTimestamp = timestamp }
        if backgroundSince != nil { backgroundSamples += 1 }
        guard let lastTimestamp else { return }
        var sample = reading
        sample.dt = timestamp - lastTimestamp
        sample.fingers = fingers

        if calibrator != nil {
            switch calibrator?.add(sample) {
            case .done(let measured):
                calibrator = nil
                upright = measured
                resetRecognizer()
                sounds.play("kalibracja")
                say("Skalibrowano." + (selected.map { " Wykonaj: \($0.motionName)." } ?? ""), after: 0.7)
            case .failed:
                calibrator = nil
                say("Kalibracja nieudana. Telefon ma stać pionowo i bez ruchu przez sekundę.")
            default:
                break
            }
            return
        }

        for event in recognizer.add(sample) {
            switch event {
            case .reached(let motions):
                guard selected != nil || !DisabledGestures.shared.contains(all: motions) else { continue }
                fingerReport?.cancel()
                sounds.play("etap1")
                if isActive { haptics.playTurn() } else { vibrate(times: 1) }
            case .finished(let attempt):
                finish(attempt)
            }
        }
    }

    private func finish(_ attempt: Attempt) {
        // Gesty wyłączone po diagnostyce nie reagują w trybie wszystkich gestów.
        if selected == nil, case .recognized(let gesture) = attempt.outcome, DisabledGestures.shared.contains(gesture) { return }
        let line = GestureLog.line(number: attempts + 1, inBackground: !isActive, expected: selected, attempt: attempt)
        var message: String
        switch attempt.outcome {
        case .recognized(let gesture):
            if isActive { haptics.playReturn() } else { vibrate(times: 2) }
            if selected == nil {
                message = gesture.fingers == 0 ? gesture.motionName : gesture.name
            } else {
                message = gesture == selected ? "Dobrze" : "Wyszło: \(gesture.name)"
            }
            if togglesPanel(gesture) {
                setPanel(!panelVisible)
                message += ". " + (panelVisible ? Self.panelMessage : "Panel dotyku wyłączony.")
            } else {
                sounds.play("etap2")
            }
        case .small: message = "Za mały ruch"
        case .noReturn: message = "Brak powrotu"
        case .backwards: message = "Najpierw do przodu"
        case .turned: message = "Telefon się obrócił"
        }
        append(line)
        fingerReport?.cancel()
        lastResult = Date()
        say(message, after: 0.4)
    }

    /// Próbnie: obrót w lewo o 90 stopni bez palców włącza i wyłącza panel dotyku.
    /// Przy ćwiczeniu gestu z palcami panel zostaje, nawet gdy palce nie trafią w pole.
    private func togglesPanel(_ gesture: Gesture) -> Bool {
        isActive && screenVisible && gesture == Gesture(fingers: 0, motion: .turn(right: false, angle: 90))
            && (selected?.fingers ?? 0) == 0
    }

    // MARK: Informacje zwrotne

    /// Core Haptics nie działa w tle, więc zostaje zwykła wibracja systemowa.
    private func vibrate(times: Int) {
        Task {
            for index in 0..<times {
                if index > 0 { try? await Task.sleep(for: .milliseconds(550)) }
                AudioServicesPlaySystemSound(kSystemSoundID_Vibrate)
            }
        }
    }

    private func say(_ message: String, after delay: Double = 0.2) {
        status = message
        speaker.say(message, after: delay)
    }
}

struct GestureTestView: View {
    @EnvironmentObject private var test: GestureTest
    @Environment(\.openURL) private var openURL
    @State private var confirmClear = false

    var body: some View {
        GeometryReader { geometry in
            VStack(spacing: 0) {
                list
                if test.panelVisible {
                    TouchPad(onChange: { test.touched($0, nearTop: $1) })
                        .frame(height: geometry.size.height / 2)
                        .background(Color(.tertiarySystemFill))
                        .overlay {
                            Text("Panel dotyku").foregroundStyle(.secondary)
                                .allowsHitTesting(false)
                                .accessibilityHidden(true)
                        }
                }
            }
        }
        .navigationTitle("Test gestów")
        .navigationBarTitleDisplayMode(.inline)
        .contextHelp(.gestureTest)
        .defersSystemGestures(on: .bottom)
        .onAppear { test.screenAppeared() }
        .onDisappear { test.screenDisappeared() }
    }

    private var list: some View {
        List {
            Section { Text(test.status).font(.headline) }
            Section {
                Toggle("Test włączony", isOn: Binding(get: { test.isOn }, set: { $0 ? test.start() : test.stop() }))
                radio(nil, title: "Wszystkie gesty", label: "Wszystkie gesty")
                Button("Kalibruj pozycję pionową") { test.calibrate() }
                Toggle("Działaj w tle i poza tym ekranem", isOn: $test.worksInBackground)
            }
            ForEach(Gesture.groups) { group in
                Section(group.id) {
                    ForEach(group.gestures) { gesture in
                        radio(gesture, title: gesture.motionName.prefix(1).uppercased() + gesture.motionName.dropFirst(),
                              label: gesture.name)
                    }
                }
            }
            logSection
        }
    }

    private func radio(_ gesture: Gesture?, title: String, label: String) -> some View {
        let selected = test.selected == gesture
        let count = test.counts[gesture?.id ?? "WSZ"] ?? 0
        return Button { test.select(gesture) } label: {
            HStack {
                Image(systemName: selected ? "largecircle.fill.circle" : "circle").foregroundStyle(.tint)
                Text(title)
                Spacer()
                if count > 0 { Text("\(count)").foregroundStyle(.secondary) }
            }
            .frame(minHeight: 32)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(count > 0 ? "Próby: \(count)" : "")
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { test.select(gesture) }
    }

    @ViewBuilder private var logSection: some View {
        let urls = test.issueURLs
        Section {
            ForEach(Array(urls.enumerated()), id: \.offset) { index, url in
                Button(urls.count == 1 ? "Wyślij cały log na GitHub" : "Wyślij część \(index + 1) z \(urls.count) na GitHub") {
                    test.copyLog()
                    openURL(url)
                }
            }
            if !test.lines.isEmpty {
                Button("Kopiuj cały log") { test.copyLog() }
                Button("Wyczyść log", role: .destructive) { confirmClear = true }
                    .confirmationDialog("Usunąć wszystkie zapisane próby?", isPresented: $confirmClear, titleVisibility: .visible) {
                        Button("Usuń", role: .destructive) { test.clear() }
                        Button("Wróć", role: .cancel) {}
                    }
            }
        } header: {
            Text("Log, próby: \(test.attempts)")
        } footer: {
            Text("Zgłoszenie na GitHubie jest publiczne.")
        }
    }
}

/// Pole, które liczy palce. Przy włączonym VoiceOverze dotyk trafia prosto do aplikacji.
struct TouchPad: UIViewRepresentable {
    let onChange: (_ fingers: Int, _ nearTop: Bool) -> Void
    /// Potarcie dwoma palcami, którego VoiceOver na tym polu nie odbiera.
    var onScrub: (() -> Void)?
    /// Zsunięcie albo rozsunięcie palców.
    var onPinch: ((PinchTracker.Pinch) -> Void)?
    /// System przerwał dotyk.
    var onInterrupt: (() -> Void)?

    func makeUIView(context: Context) -> PadView {
        let view = PadView()
        view.isMultipleTouchEnabled = true
        view.backgroundColor = .clear
        view.isAccessibilityElement = true
        view.accessibilityLabel = "Panel dotyku"
        view.accessibilityTraits = .allowsDirectInteraction
        view.accessibilityDirectTouchOptions = .silentOnTouch
        update(view)
        return view
    }

    func updateUIView(_ view: PadView, context: Context) { update(view) }

    private func update(_ view: PadView) {
        view.onChange = onChange
        view.onScrub = onScrub
        view.onPinch = onPinch
        view.onInterrupt = onInterrupt
    }

    final class PadView: UIView {
        /// Pas przy górnym brzegu, z którego palec łatwo zsuwa się poza panel.
        private static let margin = 40.0

        var onChange: ((Int, Bool) -> Void)?
        var onScrub: (() -> Void)?
        var onPinch: ((PinchTracker.Pinch) -> Void)?
        var onInterrupt: (() -> Void)?
        private var tracker = PinchTracker()
        private var active: Set<UITouch> = []
        /// Zmiany kierunku ruchu w poziomie; dwie oznaczają potarcie.
        private static let scrubLength = 40.0
        private var turns = 0, edge: Double?, isRight: Bool?

        /// Bez tego trzy palce wywołują systemowe cofanie i kopiowanie.
        override var editingInteractionConfiguration: UIEditingInteractionConfiguration { .none }

        /// Prawda, gdy właśnie rozpoznano gest.
        @discardableResult
        private func track(_ event: UIEvent?) -> Bool {
            guard onPinch != nil else { return false }
            let time = event?.timestamp ?? ProcessInfo.processInfo.systemUptime
            guard let pinch = tracker.update(active.map { $0.location(in: self) }, time: time) else { return false }
            resetScrub()
            wasPinched = true
            onPinch?(pinch)
            return true
        }

        /// Po zsunięciu te same palce nie mogą już zamknąć panelu.
        private var wasPinched = false

        private func resetScrub() {
            turns = 0
            edge = nil
            isRight = nil
        }

        override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
            if track(event) { return }
            guard onScrub != nil, active.count == 2, !wasPinched, !tracker.isPinching else { return }
            let x = active.map { $0.location(in: self).x }.reduce(0, +) / 2
            guard let from = edge else { return edge = x }
            if let right = isRight, right ? x > from : x < from {
                // Dalej w tę samą stronę.
                edge = x
            } else if abs(x - from) >= Self.scrubLength {
                if isRight != nil {
                    turns += 1
                    // Zmiana kierunku oznacza potarcie, a nie zsuwanie.
                    tracker.cancel()
                }
                isRight = x > from
                edge = x
                if turns >= 2 {
                    resetScrub()
                    onScrub?()
                }
            }
        }

        private func report() {
            onChange?(active.count, active.contains { $0.location(in: self).y < Self.margin })
        }

        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
            if active.isEmpty { wasPinched = false }
            active.formUnion(touches)
            resetScrub()
            track(event)
            report()
        }

        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
            active.subtract(touches)
            track(event)
            report()
        }

        override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
            onInterrupt?()
            active.subtract(touches)
            if active.isEmpty { tracker = PinchTracker() } else { tracker.cancel() }
            report()
        }
    }
}
