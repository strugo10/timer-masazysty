import CoreMotion
import SwiftUI
import UserNotifications

/// Gesty, których użytkownik nie chce używać, bo wywołują się same.
@MainActor
final class DisabledGestures: ObservableObject {
    static let shared = DisabledGestures()
    private static let key = "disabledGestures"

    @Published var ids: Set<String> {
        didSet { UserDefaults.standard.set(Array(ids), forKey: Self.key) }
    }

    private init() {
        ids = Set(UserDefaults.standard.stringArray(forKey: Self.key) ?? [])
    }

    func contains(_ gesture: Gesture) -> Bool { ids.contains(gesture.id) }

    func contains(all motions: [Gesture.Motion]) -> Bool {
        !motions.isEmpty && motions.allSatisfy { ids.contains(Gesture(fingers: 0, motion: $0).id) }
    }
}

/// Diagnostyka: liczy gesty, które wywołują się same, gdy telefon jest w kieszeni. Poza nią tylko czeka na włożenie.
@MainActor
final class GestureMonitor: ObservableObject {
    static let shared = GestureMonitor()
    nonisolated static let watchdogID = "monitor-watchdog"

    private static let onKey = "monitorOn"
    /// Wyniki do wersji 6.2 mieszały gesty celowe z mimowolnymi, więc zostały pod starym kluczem monitorStats.
    private static let statsKey = "pocketStats"
    /// Co tyle sekund zapisuje wynik i przesuwa powiadomienie o przerwaniu.
    private static let saveEvery = 60.0
    private static let watchdogDelay = 600.0
    /// Do wykrycia pozycji wystarczą rzadsze odczyty, a zużywają mniej baterii.
    private static let waitingInterval = 0.1, countingInterval = 0.02

    @Published private(set) var isOn: Bool
    @Published private(set) var stats: GestureStats
    /// Testy wstrzymują diagnostykę i zwykłe gesty, żeby celowe ruchy niczego nie uruchamiały.
    enum Suspension { case phoneTest, padTest, measure }
    private var suspensions: Set<Suspension> = []

    private let motion = CMMotionManager()
    private var recognizer = GestureRecognizer()
    private var lastTimestamp: TimeInterval?
    private var unsaved = 0.0, unsavedLocked = 0.0, sinceSave = 0.0
    @Published private(set) var isInPocket = false
    private var pocket = PocketWatch()
    /// Gesty czekają kilka sekund, bo ostatnie przed wyjęciem telefonu nie są mimowolne.
    private var pending: [(attempt: Attempt, locked: Bool, time: Double)] = []
    private let sounds = SoundPlayer()

    private init() {
        let defaults = UserDefaults.standard
        isOn = defaults.bool(forKey: Self.onKey)
        stats = defaults.data(forKey: Self.statsKey)
            .flatMap { try? JSONDecoder().decode(GestureStats.self, from: $0) } ?? GestureStats()
        // Odblokowany albo otwarty telefon nie jest już w kieszeni.
        for name in [UIApplication.protectedDataDidBecomeAvailableNotification, UIApplication.didBecomeActiveNotification] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { GestureMonitor.shared.leavePocket() }
            }
        }
    }

    private func leavePocket(silently: Bool = false) {
        guard pocket.isInside else { return }
        pocket.leave()
        pocketChanged(.left, silently: silently)
    }

    private func pocketChanged(_ change: PocketWatch.Change, silently: Bool) {
        isInPocket = change == .entered
        pending = []
        if isInPocket {
            recognizer = GestureRecognizer()
            stats.stays += 1
        }
        save()
        motion.deviceMotionUpdateInterval = isInPocket ? Self.countingInterval : Self.waitingInterval
        // W trybie nagrywania dźwięk zmieniłby ustawienia mikrofonu.
        if !silently, !KeepAlive.recording { sounds.play(isInPocket ? "panelWlaczony" : "panelWylaczony") }
    }

    func start() {
        isOn = true
        UserDefaults.standard.set(true, forKey: Self.onKey)
        Task {
            _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
            renewWatchdog()
        }
        restart()
    }

    func stop() {
        leavePocket(silently: true)
        save()
        isOn = false
        UserDefaults.standard.set(false, forKey: Self.onKey)
        motion.stopDeviceMotionUpdates()
        lastTimestamp = nil
        KeepAlive.remove(.diagnostics)
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [Self.watchdogID])
    }

    func clear() {
        stats = GestureStats()
        save()
    }

    func suspend(_ reason: Suspension) {
        suspensions.insert(reason)
        GestureControl.shared.isSuspended = true
        guard isOn else { return }
        leavePocket(silently: true)
        save()
        motion.stopDeviceMotionUpdates()
        lastTimestamp = nil
    }

    func unsuspend(_ reason: Suspension) {
        guard suspensions.remove(reason) != nil, suspensions.isEmpty else { return }
        GestureControl.shared.isSuspended = false
        restart()
    }

    /// Uruchamia czujniki od nowa: także po powrocie do aplikacji i przy przejściu do tła.
    func restart() {
        guard isOn, suspensions.isEmpty, motion.isDeviceMotionAvailable else { return }
        KeepAlive.add(.diagnostics)
        renewWatchdog()
        motion.stopDeviceMotionUpdates()
        lastTimestamp = nil
        recognizer = GestureRecognizer()
        motion.deviceMotionUpdateInterval = pocket.isInside ? Self.countingInterval : Self.waitingInterval
        motion.startDeviceMotionUpdates(to: .main) { [weak self] data, _ in
            guard let data else { return }
            let sample = MotionSample(data)
            let timestamp = data.timestamp
            MainActor.assumeIsolated { self?.handle(sample, timestamp: timestamp) }
        }
    }

    /// Jeśli iOS uśpi aplikację, nikt nie przesunie tego powiadomienia i użytkownik dowie się o przerwie.
    func renewWatchdog() {
        guard isOn else { return }
        let content = UNMutableNotificationContent()
        content.title = "Diagnostyka gestów przerwana"
        content.body = "iPhone uśpił aplikację. Otwórz ją, a diagnostyka ruszy dalej."
        content.sound = .default
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: Self.watchdogDelay, repeats: false)
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: Self.watchdogID, content: content, trigger: trigger))
    }

    private func handle(_ reading: MotionSample, timestamp: TimeInterval) {
        defer { lastTimestamp = timestamp }
        guard let lastTimestamp else { return }
        var sample = reading
        sample.dt = timestamp - lastTimestamp
        // Przerwa w odczytach nie liczy się do zbadanego czasu.
        guard sample.dt > 0, sample.dt < 0.5 else { return }
        sinceSave += sample.dt
        if sinceSave >= Self.saveEvery {
            save()
            renewWatchdog()
        }
        if let change = pocket.add(sample) {
            // Telefon odłożony na stół kończy po cichu, bo nikt na to nie czeka.
            return pocketChanged(change, silently: change == .left && pocket.endedByRest)
        }
        guard pocket.counts else { return }
        unsaved += sample.dt
        if isLocked { unsavedLocked += sample.dt }
        for case .finished(let attempt) in recognizer.add(sample) {
            if case .recognized = attempt.outcome { pending.append((attempt, isLocked, pocket.time)) }
        }
        while let first = pending.first, pocket.time - first.time >= PocketWatch.margin {
            stats.add(first.attempt, locked: first.locked)
            pending.removeFirst()
            save()
        }
    }

    /// iOS zabezpiecza pliki kilka sekund po zablokowaniu telefonu z kodem.
    private var isLocked: Bool { !UIApplication.shared.isProtectedDataAvailable }

    private func save() {
        stats.seconds += unsaved
        stats.lockedSeconds += unsavedLocked
        unsaved = 0
        unsavedLocked = 0
        sinceSave = 0
        if let data = try? JSONEncoder().encode(stats) { UserDefaults.standard.set(data, forKey: Self.statsKey) }
    }
}

extension MotionSample {
    init(_ data: CMDeviceMotion) {
        let rate = data.rotationRate, gravity = data.gravity, acceleration = data.userAcceleration
        self.init(rate: Vector(x: rate.x, y: rate.y, z: rate.z) * (180 / .pi),
                  gravity: Vector(x: gravity.x, y: gravity.y, z: gravity.z),
                  acceleration: Vector(x: acceleration.x, y: acceleration.y, z: acceleration.z))
    }
}

struct GestureMonitorView: View {
    @ObservedObject private var control = GestureControl.shared
    @ObservedObject private var background = GestureControl.shared.backgroundLog
    @State private var confirmClear = false
    @State private var speaker = Speaker()

    private func remove(_ id: String, _ name: String) {
        control.remove(id)
        speaker.say("Usunięto: \(name)", after: 0.5)
    }

    var body: some View {
        List {
            Section {
                if control.list.isEmpty { Text("Brak. Gesty przypisuje się niżej na tym ekranie albo w ustawieniach timera, stopera, zegara i dyktowania.") }
                ForEach(control.list, id: \.id) { entry in
                    HStack {
                        VStack(alignment: .leading) {
                            Text(entry.gesture).font(.headline)
                            Text(entry.action).foregroundStyle(.secondary)
                        }
                        .accessibilityElement(children: .combine)
                        .accessibilityAction(named: "Usuń") { remove(entry.id, entry.gesture) }
                        Spacer()
                        Button("Usuń", role: .destructive) { remove(entry.id, entry.gesture) }
                            .buttonStyle(.borderless)
                            .frame(minHeight: 44)
                            .accessibilityLabel("Usuń: \(entry.gesture)")
                    }
                }
                if !control.list.isEmpty {
                    Button("Usuń wszystkie przypisania", role: .destructive) { confirmClear = true }
                        .confirmationDialog("Usunąć wszystkie przypisane gesty?", isPresented: $confirmClear, titleVisibility: .visible) {
                            Button("Usuń wszystkie", role: .destructive) { control.clear() }
                            Button("Wróć", role: .cancel) {}
                        }
                }
                NavigationLink("Kiedy działają gesty: ustawienia aplikacji", value: Route.appSettings)
            } header: {
                Text("Przypisane gesty")
            }
            Section("Gesty poza aplikacją") {
                Text(control.scope.name)
                if let last = background.lines.last { Text("Ostatnio: \(last.prefix(1).lowercased() + last.dropFirst())") }
            }
            GestureRows(item: .anyTimer, title: "Gesty wspólne dla timerów")
            GestureRows(item: .anyStopwatch, title: "Gesty wspólne dla stoperów")
            GestureRows(item: .focused, title: "Timery i stopery razem")
            GestureRows(item: .panel, title: "Panel palców")
            GestureRows(item: .testPanel, title: "Panel testowy")
            GestureRows(item: .bandCare, title: "Opaski")
            GestureRows(item: .phone, title: "Szukanie iPhone'a")
            GestureRows(item: .music, title: "Muzyka")
            MusicAccessRow()
            Section {
                NavigationLink("Znaki pisane na panelu", value: Route.writing)
                Button("Otwórz panel palców") { control.openPanel() }
            }
        }
        .defaultScrollAnchor(ProcessInfo.processInfo.arguments.contains("-gestyDol") ? .bottom : .top)
        .navigationTitle("Gesty")
        .navigationBarTitleDisplayMode(.inline)
        .contextHelp(.gestures)
    }
}

/// Diagnostyka mimowolnych gestów: włącznik, raport i wyłączanie gestów, które przeszkadzają.
struct DiagnosticsView: View {
    @ObservedObject private var monitor = GestureMonitor.shared
    @ObservedObject private var disabled = DisabledGestures.shared
    @Environment(\.openURL) private var openURL
    @State private var confirmClear = false

    /// Gest częstszy niż raz na godzinę przeszkadza w codziennym używaniu.
    private static let oftenPerHour = 1.0

    private var often: [String] {
        monitor.stats.ranking.filter { $0.perHour > Self.oftenPerHour }.map(\.id)
    }

    var body: some View {
        List {
            Section {
                Toggle("Licz mimowolne gesty w kieszeni", isOn: Binding(
                    get: { monitor.isOn }, set: { $0 ? monitor.start() : monitor.stop() }))
                if monitor.isOn { Text(monitor.isInPocket ? "Trwa liczenie" : "Czeka na włożenie do kieszeni") }
            } footer: {
                Text("Przed włożeniem do kieszeni zablokuj iPhone'a i trzymaj go przez 3 sekundy portem ładowania do góry. Usłyszysz dźwięk i zacznie się liczenie. Kończy je przytrzymanie wyjętego iPhone'a portem w dół albo odblokowanie. Gesty wykonane poza kieszenią się nie liczą.")
            }
            if monitor.stats.seconds > 0 {
                Section {
                    Text(monitor.stats.summary)
                    if often.contains(where: { !disabled.ids.contains($0) }) {
                        Button("Wyłącz gesty częstsze niż raz na godzinę") { disabled.ids.formUnion(often) }
                    }
                    ForEach(monitor.stats.ranking) { entry in
                        Toggle(isOn: Binding(
                            get: { !disabled.ids.contains(entry.id) },
                            set: { if $0 { disabled.ids.remove(entry.id) } else { disabled.ids.insert(entry.id) } })) {
                            VStack(alignment: .leading) {
                                Text(entry.gesture.reportName).font(.headline)
                                Text(GestureStats.describe(entry)).foregroundStyle(.secondary)
                            }
                        }
                    }
                } header: {
                    Text("Raport, od najczęstszych")
                }
                Section {
                    ShareLink("Udostępnij raport", item: monitor.stats.report(disabled: disabled.ids))
                    Button("Wyślij raport na GitHub") { openURL(reportURL) }
                    Button("Wyczyść wyniki", role: .destructive) { confirmClear = true }
                        .confirmationDialog("Usunąć wyniki diagnostyki?", isPresented: $confirmClear, titleVisibility: .visible) {
                            Button("Usuń", role: .destructive) { monitor.clear() }
                            Button("Wróć", role: .cancel) {}
                        }
                } footer: {
                    Text("Zgłoszenie na GitHubie jest publiczne.")
                }
            }
        }
        .navigationTitle("Mimowolne gesty")
        .navigationBarTitleDisplayMode(.inline)
        .contextHelp(.diagnostics)
    }

    /// Raport z tyloma pomiarami, ile zmieści się w jednym zgłoszeniu.
    private var reportURL: URL {
        var lines = monitor.stats.lines
        let header = monitor.stats.report(disabled: disabled.ids)
        while true {
            if let url = GestureLog.issueURL(header: header, lines: lines, title: "Raport mimowolnych gestów") { return url }
            if lines.isEmpty { return URL(string: "https://github.com/strugo10/timer-masazysty/issues")! }
            lines = Array(lines.suffix(lines.count * 3 / 4))
        }
    }
}
