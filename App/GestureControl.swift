import CoreMotion
import SwiftUI

/// Co wykonuje gest: element ekranu i jego czynność.
struct GestureTarget: Codable, Hashable {
    enum Item: Codable, Hashable {
        case timer(Int), stopwatch(Int), dictation, clock

        var actions: [Action] {
            switch self {
            case .timer: [.toggle, .stop, .tell]
            case .stopwatch: [.toggle, .lap, .tell, .reset]
            case .dictation: [.dictate]
            case .clock: [.tell, .toggle]
            }
        }
    }

    enum Action: String, Codable {
        case toggle, stop, tell, lap, reset, dictate
    }

    let item: Item
    let action: Action

    var name: String {
        switch (item, action) {
        case (.clock, .toggle): "Włącz lub wyłącz zapowiedzi"
        case (.clock, _): "Podaj godzinę"
        case (.stopwatch, .toggle): "Uruchom lub zatrzymaj"
        case (_, .toggle): "Rozpocznij, wstrzymaj lub wznów"
        case (_, .stop): "Zatrzymaj bez potwierdzania"
        case (.timer, .tell): "Podaj pozostały czas"
        case (_, .tell): "Podaj czas"
        case (_, .lap): "Międzyczas"
        case (_, .reset): "Wyzeruj"
        case (_, .dictate): "Podyktuj timer"
        }
    }
}

/// Gesty telefonu przypisane do czynności. Działają bez palców na ekranie, bo te zajmuje VoiceOver.
@MainActor
final class GestureControl: ObservableObject {
    static let shared = GestureControl()
    private static let key = "gestureTargets", backgroundKey = "gesturesWork", pause = 1.0

    @Published private(set) var targets: [String: GestureTarget] {
        didSet {
            if let data = try? JSONEncoder().encode(targets) { UserDefaults.standard.set(data, forKey: Self.key) }
            restart()
        }
    }
    @Published var worksInBackground = UserDefaults.standard.bool(forKey: GestureControl.backgroundKey) {
        didSet {
            UserDefaults.standard.set(worksInBackground, forKey: Self.backgroundKey)
            restart()
        }
    }
    /// Test gestów i pomiar opaski wyłączają sterowanie.
    var isSuspended = false { didSet { restart() } }
    var perform: ((GestureTarget) -> Void)?
    var title: ((GestureTarget.Item) -> String)?

    private let motion = CMMotionManager()
    private var recognizer = GestureRecognizer()
    private var lastTimestamp: TimeInterval?
    private var lastDone = Date.distantPast

    private init() {
        targets = UserDefaults.standard.data(forKey: Self.key)
            .flatMap { try? JSONDecoder().decode([String: GestureTarget].self, from: $0) } ?? [:]
    }

    // MARK: Przypisania

    private static let gestures = Gesture.all.filter { $0.fingers == 0 }

    func gesture(for target: GestureTarget) -> String? { targets.first { $0.value == target }?.key }

    /// Tylko wolne gesty, żeby przeglądanie listy nie odebrało gestu innej czynności.
    func options(for target: GestureTarget) -> [String?] {
        let free = Self.gestures.map(\.id).filter { id in
            targets[id] == target || targets[id] == nil && !DisabledGestures.shared.ids.contains(id)
        }
        return [nil] + free.map { Optional($0) }
    }

    func assign(_ gesture: String?, to target: GestureTarget) {
        var new = targets.filter { $0.value != target }
        if let gesture { new[gesture] = target }
        targets = new
    }

    func clear() { targets = [:] }

    static func name(_ id: String?) -> String { gestures.first { $0.id == id }?.reportName ?? "Brak" }

    /// Przypisane gesty w stałej kolejności.
    var list: [(id: String, gesture: String, action: String)] {
        Self.gestures.compactMap { gesture in
            targets[gesture.id].map { (gesture.id, gesture.reportName, "\(title?($0.item) ?? ""): \($0.name)") }
        }
    }

    // MARK: Nasłuch

    /// Wołać także przy przejściu do tła i z powrotem, bo odczyty potrafią się wtedy urwać.
    func restart() {
        motion.stopDeviceMotionUpdates()
        lastTimestamp = nil
        let isWanted = !targets.isEmpty && !isSuspended
        if isWanted, worksInBackground { KeepAlive.add(.gestures) } else { KeepAlive.remove(.gestures) }
        let isVisible = UIApplication.shared.applicationState != .background
        guard isWanted, worksInBackground || isVisible, motion.isDeviceMotionAvailable else { return }
        recognizer = GestureRecognizer()
        motion.deviceMotionUpdateInterval = 0.01
        motion.startDeviceMotionUpdates(to: .main) { [weak self] data, _ in
            guard let data else { return }
            let sample = MotionSample(data), timestamp = data.timestamp
            MainActor.assumeIsolated { self?.handle(sample, timestamp) }
        }
    }

    private func handle(_ reading: MotionSample, _ timestamp: TimeInterval) {
        defer { lastTimestamp = timestamp }
        guard let lastTimestamp else { return }
        var sample = reading
        sample.dt = timestamp - lastTimestamp
        for case .finished(let attempt) in recognizer.add(sample) {
            guard case .recognized(let gesture) = attempt.outcome, let target = targets[gesture.id],
                  !KeepAlive.recording, Date().timeIntervalSince(lastDone) > Self.pause else { continue }
            lastDone = Date()
            perform?(target)
        }
    }
}

/// Wybór gestów dla jednego timera, stopera, zegara albo dyktowania.
struct GestureRows: View {
    @ObservedObject private var control = GestureControl.shared
    let item: GestureTarget.Item

    var body: some View {
        Section {
            ForEach(item.actions, id: \.self) { action in
                let target = GestureTarget(item: item, action: action)
                ChoiceRow(title: target.name, options: control.options(for: target),
                          selection: Binding(get: { control.gesture(for: target) }, set: { control.assign($0, to: target) })) {
                    GestureControl.name($0)
                }
            }
        } header: {
            Text("Gesty telefonu")
        } footer: {
            Text("Na liście są tylko wolne gesty.")
        }
    }
}
