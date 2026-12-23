import Accessibility
import CoreMotion
import SwiftUI

/// Tymczasowy test gestów: mierzy ruchy telefonu i zapisuje je do logu.
@MainActor
final class GestureTest: ObservableObject {
    @Published private(set) var selected: TurnGesture?
    @Published private(set) var status = "Wybierz gest, a potem wykonaj ruch."
    @Published private(set) var lines: [String]
    @Published private(set) var counts: [String: Int] = [:]

    /// Liczba palców na polu dotyku.
    var fingers = 0

    private static let linesKey = "gestureLog"
    private let motion = CMMotionManager()
    private let haptics = Haptics()
    private let sounds = SoundPlayer()
    private var recognizer = GestureRecognizer()
    private var lastTimestamp: TimeInterval?

    init() {
        lines = UserDefaults.standard.stringArray(forKey: Self.linesKey) ?? []
        for line in lines { count(line) }
    }

    var header: String {
        var system = utsname()
        uname(&system)
        let model = withUnsafeBytes(of: &system.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        return "Timer \(version), \(model), iOS \(UIDevice.current.systemVersion), "
            + "VoiceOver \(UIAccessibility.isVoiceOverRunning ? "tak" : "nie")"
    }

    var issueURLs: [URL] { GestureLog.issueURLs(header: header, lines: lines) }
    var fullLog: String { ([header, GestureLog.legend] + lines).joined(separator: "\n") }

    func start() {
        UIApplication.shared.isIdleTimerDisabled = true
        haptics.prepare()
        guard motion.isDeviceMotionAvailable else {
            status = "To urządzenie nie ma czujnika ruchu."
            return
        }
        guard !motion.isDeviceMotionActive else { return }
        motion.deviceMotionUpdateInterval = 0.01
        motion.startDeviceMotionUpdates(to: .main) { [weak self] data, _ in
            guard let data else { return }
            let rate = data.rotationRate
            let timestamp = data.timestamp
            MainActor.assumeIsolated {
                self?.handle(x: rate.x, y: rate.y, z: rate.z, timestamp: timestamp)
            }
        }
    }

    func stop() {
        motion.stopDeviceMotionUpdates()
        lastTimestamp = nil
        recognizer.reset()
        UIApplication.shared.isIdleTimerDisabled = false
    }

    func select(_ gesture: TurnGesture) {
        selected = gesture
        recognizer = GestureRecognizer(targetAngle: gesture.angle)
        status = "Wybrano: \(gesture.name). Wykonaj ruch."
    }

    func clear() {
        lines = []
        counts = [:]
        UserDefaults.standard.removeObject(forKey: Self.linesKey)
        status = "Log wyczyszczony."
    }

    func copyLog() {
        UIPasteboard.general.string = fullLog
    }

    private func handle(x: Double, y: Double, z: Double, timestamp: TimeInterval) {
        defer { lastTimestamp = timestamp }
        guard let selected, let lastTimestamp else { return }
        let degrees = 180 / Double.pi
        let event = recognizer.add(rateX: x * degrees, rateY: y * degrees, rateZ: z * degrees,
                                   dt: timestamp - lastTimestamp, fingers: fingers)
        switch event {
        case .reached:
            sounds.play("etap1")
            haptics.playTurn()
        case .finished(let attempt):
            finish(attempt, expected: selected)
        case nil:
            break
        }
    }

    private func finish(_ attempt: TurnAttempt, expected: TurnGesture) {
        switch attempt.outcome {
        case .recognized(let gesture):
            sounds.play("etap2")
            haptics.playReturn()
            status = gesture == expected ? "Dobrze" : "Wyszło: \(gesture.name)"
        case .tooSmall:
            status = "Za mały obrót"
        case .noReturn:
            status = "Brak powrotu"
        }
        let line = GestureLog.line(number: lines.count + 1, expected: expected, attempt: attempt)
        lines.append(line)
        count(line)
        UserDefaults.standard.set(lines, forKey: Self.linesKey)
        // Krótka przerwa, żeby mowa nie zagłuszyła dźwięku etapu 2.
        let message = status
        Task {
            try? await Task.sleep(for: .milliseconds(350))
            AccessibilityNotification.Announcement(message).post()
        }
    }

    private func count(_ line: String) {
        let fields = line.split(separator: ";")
        if fields.count > 1 { counts[String(fields[1]), default: 0] += 1 }
    }
}

struct GestureTestView: View {
    @StateObject private var test = GestureTest()
    @Environment(\.openURL) private var openURL
    @State private var confirmClear = false

    var body: some View {
        VStack(spacing: 0) {
            List {
                Section { Text(test.status).font(.headline) }
                ForEach(0..<4) { fingers in
                    Section(TurnGesture.fingersName(fingers)) {
                        ForEach(TurnGesture.all.filter { $0.fingers == fingers }) { row($0) }
                    }
                }
                logSection
            }
            TouchPad { test.fingers = $0 }
                .frame(height: 260)
                .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 16))
                .overlay {
                    Text("Tu trzymaj palce").foregroundStyle(.secondary)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
                .padding()
        }
        .navigationTitle("Test gestów")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { test.start() }
        .onDisappear { test.stop() }
    }

    private func row(_ gesture: TurnGesture) -> some View {
        let selected = test.selected == gesture
        let count = test.counts[gesture.id] ?? 0
        return Button { test.select(gesture) } label: {
            HStack {
                Image(systemName: selected ? "largecircle.fill.circle" : "circle").foregroundStyle(.tint)
                Text("\(gesture.right ? "Prawo" : "Lewo") \(gesture.angle)")
                Spacer()
                if count > 0 { Text("\(count)").foregroundStyle(.secondary) }
            }
            .frame(minHeight: 32)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(gesture.name)
        .accessibilityValue(count > 0 ? "Próby: \(count)" : "")
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { test.select(gesture) }
    }

    @ViewBuilder private var logSection: some View {
        let urls = test.issueURLs
        Section {
            ForEach(Array(urls.enumerated()), id: \.offset) { index, url in
                Button(urls.count == 1 ? "Wyślij log na GitHub" : "Wyślij część \(index + 1) z \(urls.count) na GitHub") {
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
            Text("Log, próby: \(test.lines.count)")
        } footer: {
            Text("Wysyłanie otwiera nowe zgłoszenie w aplikacji GitHub. Zgłoszenie jest publiczne i zawiera tylko ruchy telefonu, jego model i wersję iOS. Gdyby opis był pusty, wklej go: log jest w schowku.")
        }
    }
}

/// Pole, które liczy palce. Przy włączonym VoiceOverze dotyk trafia prosto do aplikacji.
struct TouchPad: UIViewRepresentable {
    let onChange: (Int) -> Void

    func makeUIView(context: Context) -> PadView {
        let view = PadView()
        view.isMultipleTouchEnabled = true
        view.backgroundColor = .clear
        view.isAccessibilityElement = true
        view.accessibilityLabel = "Pole na palce"
        view.accessibilityTraits = .allowsDirectInteraction
        view.accessibilityDirectTouchOptions = .silentOnTouch
        view.onChange = onChange
        return view
    }

    func updateUIView(_ view: PadView, context: Context) {
        view.onChange = onChange
    }

    final class PadView: UIView {
        var onChange: ((Int) -> Void)?
        private var active: Set<UITouch> = []

        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
            active.formUnion(touches)
            onChange?(active.count)
        }

        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
            active.subtract(touches)
            onChange?(active.count)
        }

        override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
            active.subtract(touches)
            onChange?(active.count)
        }
    }
}
