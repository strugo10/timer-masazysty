import Accessibility
import AVFoundation
import AudioToolbox
import CoreMotion
import SwiftUI

/// Tymczasowy test gestów: mierzy ruchy telefonu i zapisuje je do logu.
@MainActor
final class GestureTest: ObservableObject {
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
    private let speech = AVSpeechSynthesizer()
    private var recognizer = GestureRecognizer()
    private var calibrator: Calibrator?
    private var upright: Vector?
    private var lastTimestamp: TimeInterval?
    private var backgroundSince: Date?
    private var backgroundSamples = 0
    private var interruptions: Task<Void, Never>?
    private var announcement: Task<Void, Never>?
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

    var header: String {
        var system = utsname()
        uname(&system)
        let model = withUnsafeBytes(of: &system.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        return "Timer \(version), \(model), iOS \(UIDevice.current.systemVersion), "
            + "VoiceOver \(UIAccessibility.isVoiceOverRunning ? "tak" : "nie")"
    }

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

    func start() {
        UIApplication.shared.isIdleTimerDisabled = true
        haptics.prepare()
        updateKeepAlive()
        interruptions = Task { [weak self] in
            // Po rozmowie telefonicznej pętla ciszy musi ruszyć od nowa.
            for await note in NotificationCenter.default.notifications(named: AVAudioSession.interruptionNotification) {
                let type = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
                if type == AVAudioSession.InterruptionType.ended.rawValue { self?.updateKeepAlive() }
            }
        }
        startMotion()
    }

    func stop() {
        motion.stopDeviceMotionUpdates()
        lastTimestamp = nil
        backgroundSince = nil
        interruptions?.cancel()
        announcement?.cancel()
        fingerReport?.cancel()
        speech.stopSpeaking(at: .immediate)
        sounds.stopKeepingAlive()
        UIApplication.shared.isIdleTimerDisabled = false
    }

    func enteredBackground() {
        fingers = 0
        guard worksInBackground else { return }
        backgroundSince = Date()
        backgroundSamples = 0
        startMotion()
    }

    func becameActive() {
        if let since = backgroundSince {
            append(GestureLog.backgroundLine(seconds: Date().timeIntervalSince(since), samples: backgroundSamples))
            backgroundSince = nil
        }
        haptics.prepare()
        updateKeepAlive()
        startMotion()
    }

    private func updateKeepAlive() {
        if worksInBackground { sounds.keepAlive() } else { sounds.stopKeepingAlive() }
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
            let degrees = 180 / Double.pi
            let rate = data.rotationRate, gravity = data.gravity, acceleration = data.userAcceleration
            let sample = MotionSample(
                rate: Vector(x: rate.x, y: rate.y, z: rate.z) * degrees,
                gravity: Vector(x: gravity.x, y: gravity.y, z: gravity.z),
                acceleration: Vector(x: acceleration.x, y: acceleration.y, z: acceleration.z))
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
            case .reached:
                fingerReport?.cancel()
                sounds.play("etap1")
                if isActive { haptics.playTurn() } else { vibrate(times: 1) }
            case .finished(let attempt):
                finish(attempt)
            }
        }
    }

    private func finish(_ attempt: Attempt) {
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
        isActive && gesture == Gesture(fingers: 0, motion: .turn(right: false, angle: 90))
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

    /// Przerwa pozwala wybrzmieć dźwiękowi, zanim odezwie się mowa.
    private func say(_ message: String, after delay: Double = 0.2) {
        status = message
        announcement?.cancel()
        announcement = Task {
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            if isActive {
                var text = AttributedString(message)
                text.accessibilitySpeechAnnouncementPriority = .high
                AccessibilityNotification.Announcement(text).post()
            } else {
                // VoiceOver nie czyta komunikatów aplikacji, która jest w tle.
                speech.stopSpeaking(at: .immediate)
                let utterance = AVSpeechUtterance(string: message)
                utterance.voice = AVSpeechSynthesisVoice(language: "pl-PL")
                speech.speak(utterance)
            }
        }
    }
}

struct GestureTestView: View {
    @StateObject private var test = GestureTest()
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    @State private var confirmClear = false

    var body: some View {
        GeometryReader { geometry in
            VStack(spacing: 0) {
                list
                if test.panelVisible {
                    TouchPad { test.touched($0, nearTop: $1) }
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
        .defersSystemGestures(on: .bottom)
        .onAppear { test.start() }
        .onDisappear { test.stop() }
        .onChange(of: scenePhase) { old, phase in
            if phase == .background { test.enteredBackground() }
            if phase == .active, old != .active { test.becameActive() }
        }
    }

    private var list: some View {
        List {
            Section { Text(test.status).font(.headline) }
            Section {
                radio(nil, title: "Wszystkie gesty", label: "Wszystkie gesty")
                Button("Kalibruj pozycję pionową") { test.calibrate() }
                Toggle("Działaj w tle i na zablokowanym ekranie", isOn: $test.worksInBackground)
            } footer: {
                Text("W tle działają gesty bez palców, dopóki nie wyjdziesz z tego ekranu. Zużywa to baterię, a dźwięki słychać wtedy także w trybie cichym.")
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
            Text("Wysyłanie otwiera nowe zgłoszenie w aplikacji GitHub. Zgłoszenie jest publiczne i zawiera tylko ruchy telefonu, jego model i wersję iOS. Gdyby opis był pusty, wklej go: log jest w schowku.")
        }
    }
}

/// Pole, które liczy palce. Przy włączonym VoiceOverze dotyk trafia prosto do aplikacji.
struct TouchPad: UIViewRepresentable {
    let onChange: (_ fingers: Int, _ nearTop: Bool) -> Void

    func makeUIView(context: Context) -> PadView {
        let view = PadView()
        view.isMultipleTouchEnabled = true
        view.backgroundColor = .clear
        view.isAccessibilityElement = true
        view.accessibilityLabel = "Panel dotyku"
        view.accessibilityTraits = .allowsDirectInteraction
        view.accessibilityDirectTouchOptions = .silentOnTouch
        view.onChange = onChange
        return view
    }

    func updateUIView(_ view: PadView, context: Context) {
        view.onChange = onChange
    }

    final class PadView: UIView {
        /// Pas przy górnym brzegu, z którego palec łatwo zsuwa się poza panel.
        private static let margin = 40.0

        var onChange: ((Int, Bool) -> Void)?
        private var active: Set<UITouch> = []

        private func report() {
            onChange?(active.count, active.contains { $0.location(in: self).y < Self.margin })
        }

        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
            active.formUnion(touches)
            report()
        }

        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
            active.subtract(touches)
            report()
        }

        override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
            active.subtract(touches)
            report()
        }
    }
}
