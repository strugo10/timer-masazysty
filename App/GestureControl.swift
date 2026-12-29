import CoreMotion
import SwiftUI

/// Co wykonuje gest: element ekranu i jego czynność.
struct GestureTarget: Codable, Hashable {
    enum Item: Codable, Hashable {
        case timer(Int), stopwatch(Int), dictation, clock
        /// Wspólne dla wszystkich timerów i osobno dla wszystkich stoperów.
        case anyTimer, anyStopwatch
        /// Wszystko, co trwa. Nazwa została z czasu, gdy gesty uniwersalne były jedne dla timerów i stoperów.
        case focused
        /// Panel do gestów z palcami i panel testów.
        case panel, testPanel
        /// Muzyka w iPhonie i dźwięk, po którym da się go znaleźć.
        case music, phone
        /// Opaska bzyczy i czeka na jedno z dwóch stuknięć.
        case bandQuestion
        /// Bateria i przywołanie opasek.
        case bandCare

        var actions: [Action] {
            switch self {
            case .timer, .anyTimer: [.toggle, .stop, .tell]
            case .stopwatch, .anyStopwatch: [.toggle, .lap, .tell, .reset]
            case .dictation: [.dictate]
            case .clock: [.tell, .toggle]
            case .focused: [.tell]
            case .panel: [.toggle]
            case .testPanel: [.toggle, .letters]
            case .music: [.toggle, .next, .previous]
            case .phone: [.ring]
            case .bandQuestion: [.ask]
            case .bandCare: [.tell, .ring]
            }
        }
    }

    enum Action: String, Codable {
        case toggle, stop, tell, lap, reset, dictate, ask, next, previous, ring, letters
    }

    let item: Item
    let action: Action

    var name: String {
        switch (item, action) {
        case (.clock, .toggle): "Włącz lub wyłącz zapowiedzi"
        case (.clock, _): "Podaj godzinę"
        case (.panel, _): "Otwórz lub zamknij panel palców"
        case (.testPanel, .letters): "Otwórz panel dotykowy do pisania liter"
        case (.testPanel, _): "Otwórz panel dotykowy, dowolny gest"
        case (.music, .toggle): "Odtwarzaj lub wstrzymaj muzykę"
        case (.music, .next): "Następny utwór"
        case (.music, .previous): "Poprzedni utwór"
        case (.music, _): "Zapytaj na opasce o muzykę"
        case (.bandCare, .ring): "Przywołaj opaskę"
        case (.bandCare, _): "Podaj stan baterii opaski"
        case (.focused, _): "Podaj czas wszystkiego, co trwa"
        case (.stopwatch, .toggle), (.anyStopwatch, .toggle): "Uruchom lub zatrzymaj"
        case (_, .toggle): "Rozpocznij, wstrzymaj lub wznów"
        case (_, .stop): "Zatrzymaj bez potwierdzania"
        case (.timer, .tell), (.anyTimer, .tell): "Podaj pozostały czas"
        case (_, .tell): "Podaj czas"
        case (_, .lap): "Międzyczas"
        case (_, .reset): "Wyzeruj"
        case (_, .dictate): "Podyktuj timer"
        case (_, .ask): "Zapytaj na opasce"
        case (_, .ring): "Zadzwoń na iPhonie, żeby go znaleźć"
        case (_, .next), (_, .previous), (_, .letters): ""
        }
    }

    /// Na wspólnej liście czynności trzeba powiedzieć, czego dotyczą.
    var fullName: String {
        switch item {
        case .anyTimer: "Timer: \(name.prefix(1).lowercased() + name.dropFirst())"
        case .anyStopwatch: "Stoper: \(name.prefix(1).lowercased() + name.dropFirst())"
        default: name
        }
    }
}

/// Gesty telefonu przypisane do czynności. Gesty z palcami wykonuje się na panelu, bo resztę ekranu obsługuje VoiceOver.
@MainActor
final class GestureControl: ObservableObject {
    static let shared = GestureControl()

    /// Kiedy gesty bez palców działają poza otwartą aplikacją.
    enum Scope: String, CaseIterable {
        case open, afterLock, always

        var name: String {
            switch self {
            case .open: "Tylko przy otwartej aplikacji"
            case .afterLock: "Także po zablokowaniu, jeśli tricky timer był na wierzchu"
            case .always: "Zawsze, także w innych aplikacjach"
            }
        }
    }

    private static let key = "gestureTargets", scopeKey = "gestureScope", panelKey = "panelGestureSaved", splitKey = "gesturesSplit", manyKey = "manyFingers"
    private static let pause = 1.0
    /// Po tylu sekundach bez dotyku panel sam się zamyka.
    private static let panelTime = 60.0

    @Published private(set) var targets: [String: GestureTarget] {
        didSet {
            if let data = try? JSONEncoder().encode(targets) { UserDefaults.standard.set(data, forKey: Self.key) }
            restart()
        }
    }
    @Published var scope: Scope {
        didSet {
            UserDefaults.standard.set(scope.rawValue, forKey: Self.scopeKey)
            restart()
        }
    }
    /// Czy pięć palców dociera do aplikacji na tym iPhonie. Ich gesty pojawiają się na listach dopiero po udanej próbie na panelu.
    @Published private(set) var manyFingers: Set<Int> {
        didSet { UserDefaults.standard.set(Array(manyFingers), forKey: Self.manyKey) }
    }
    /// Próba: panel mówi, ile palców było na ekranie i czy system przerwał dotyk.
    @Published var tellsFingers = false
    /// Wynik ostatniej próby, do przeczytania na ekranie gestów.
    @Published private(set) var fingersResult = ""
    @Published private(set) var isPanelOpen = false
    @Published private(set) var fingers = 0
    /// Test gestów i pomiar opaski wyłączają sterowanie.
    var isSuspended = false {
        didSet {
            restart()
            // Test zamknięty dopiero przy wyjściu z aplikacji już nie blokuje gestów.
            if inBackground { logBackground() }
        }
    }
    var perform: ((GestureTarget) -> Void)?
    var title: ((GestureTarget.Item) -> String)?

    private let motion = CMMotionManager()
    private let sounds = SoundPlayer()
    private let haptics = Haptics()
    private let speaker = Speaker()
    private var recognizer = GestureRecognizer()
    private var lastTimestamp: TimeInterval?
    private var lastDone = Date.distantPast
    private var inBackground = false
    private var lockWatch: Task<Void, Never>?
    private var panelTimeout: Task<Void, Never>?
    /// Osobne okno, żeby panel otwierał się nad każdym ekranem, także nad pomocą i oknami wyboru.
    private let panel = PanelWindow()

    private init() {
        let defaults = UserDefaults.standard
        var saved = defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode([String: GestureTarget].self, from: $0) } ?? [:]
        // Wersja 5.6 rozdzieliła gesty timerów i stoperów, a wszystkie dotychczasowe przypisania wyzerowano na życzenie.
        if !defaults.bool(forKey: Self.splitKey) {
            defaults.set(true, forKey: Self.splitKey)
            saved = [:]
            defaults.removeObject(forKey: Self.key)
        }
        if !defaults.bool(forKey: Self.panelKey) {
            defaults.set(true, forKey: Self.panelKey)
            let back = Gesture(fingers: 0, motion: .tilt(.back)).id
            if saved[back] == nil, !saved.values.contains(where: { $0.item == .panel }) {
                saved[back] = GestureTarget(item: .panel, action: .toggle)
                // W inicjalizatorze didSet nie działa, więc zapis jest osobno.
                if let data = try? JSONEncoder().encode(saved) { defaults.set(data, forKey: Self.key) }
            }
        }
        targets = saved
        manyFingers = Set(defaults.array(forKey: Self.manyKey) as? [Int] ?? [])
        // W wersji 4.0 był tylko przełącznik działania na zablokowanym ekranie.
        scope = defaults.string(forKey: Self.scopeKey).flatMap { Scope(rawValue: $0) }
            ?? (defaults.bool(forKey: "gesturesWork") ? .always : .afterLock)
    }

    // MARK: Przypisania

    /// Od gestów bez palców, bo są najprostsze.
    private static let gestures = (0...3).flatMap { count in Gesture.all.filter { $0.fingers == count } } + Gesture.pinches

    private static func gesture(_ id: String) -> Gesture? { gestures.first { $0.id == id } }

    func gesture(for target: GestureTarget) -> String? { targets.first { $0.value == target }?.key }

    /// Gest uniwersalny, który wykonuje tę samą czynność na tym timerze lub stoperze.
    func universalGesture(for target: GestureTarget) -> String? {
        switch target.item {
        case .timer: gesture(for: GestureTarget(item: .anyTimer, action: target.action))
        case .stopwatch: gesture(for: GestureTarget(item: .anyStopwatch, action: target.action))
        default: nil
        }
    }

    /// Tylko wolne gesty, żeby przeglądanie listy nie odebrało gestu innej czynności.
    func options(for target: GestureTarget) -> [String?] {
        // Panel służy do gestów z palcami, więc sam otwiera się bez nich.
        let known = Self.gestures.filter { (![.panel, .testPanel].contains(target.item) || $0.fingers == 0) && ($0.fingers < 5 || manyFingers.contains($0.fingers) || targets[$0.id] == target) }
        let free = known.map(\.id).filter { id in
            targets[id] == target || targets[id] == nil && !DisabledGestures.shared.ids.contains(id)
        }
        return [nil] + free.map { Optional($0) }
    }

    func assign(_ gesture: String?, to target: GestureTarget) {
        var new = targets.filter { $0.value != target }
        if let gesture { new[gesture] = target }
        targets = new
    }

    func remove(_ gesture: String) { targets[gesture] = nil }

    /// Gesty usuwanego timera lub stopera, do przywrócenia razem z nim.
    func gestures(of item: GestureTarget.Item) -> [String: GestureTarget.Action] { targets.filter { $0.value.item == item }.mapValues(\.action) }

    /// Gest zajęty w międzyczasie przez coś innego zostaje tam, gdzie jest.
    func restore(_ saved: [String: GestureTarget.Action], to item: GestureTarget.Item) {
        guard !saved.isEmpty else { return }
        targets.merge(saved.mapValues { GestureTarget(item: item, action: $0) }) { old, _ in old }
    }

    /// Usunięty timer albo stoper nie blokuje już gestów.
    func forget(_ item: GestureTarget.Item) { if targets.values.contains(where: { $0.item == item }) { targets = targets.filter { $0.value.item != item } } }
    func clear() { targets = [:] }

    static func name(_ id: String?) -> String {
        guard let gesture = id.flatMap(gesture) else { return "Brak" }
        return gesture.reportName + (gesture.fingers > 0 ? ", \(Gesture.fingersName(gesture.fingers))" : "")
    }

    var panelGesture: String { Self.name(gesture(for: GestureTarget(item: .panel, action: .toggle))) }

    /// Przypisane gesty w stałej kolejności.
    var list: [(id: String, gesture: String, action: String)] {
        Self.gestures.compactMap { gesture in
            guard let target = targets[gesture.id] else { return nil }
            return (gesture.id, Self.name(gesture.id), "\(title?(target.item) ?? ""): \(target.name)")
        }
    }

    /// W tle nie ma dotyku, więc liczą się tylko gesty bez palców.
    private var worksInBackground: Bool {
        scope != .open && targets.contains { ![.panel, .testPanel].contains($0.value.item) && Self.gesture($0.key)?.fingers == 0 }
    }

    // MARK: Panel palców

    func togglePanel() { if isPanelOpen { closePanel() } else { openPanel() } }

    func openPanel() {
        guard !isPanelOpen, !inBackground, panel.show(FingerPanel()) else { return }
        isPanelOpen = true
        fingers = 0
        most = 0
        isAfterPinch = false
        sounds.play("panelWlaczony")
        speaker.say("Panel palców. Połóż palce i wykonaj gest. Zamyka go potarcie dwoma palcami", after: 0.8, always: true)
        restart()
        waitForTouch()
    }

    func closePanel() {
        guard isPanelOpen else { return }
        isPanelOpen = false
        tellsFingers = false
        fingers = 0
        panel.hide()
        counting?.cancel()
        panelTimeout?.cancel()
        speaker.stop()
        sounds.play("panelWylaczony")
        restart()
    }

    func touched(_ count: Int) {
        guard isPanelOpen, count != fingers else { return }
        fingers = count
        most = max(most, count)
        waitForTouch()
        defer {
            if count == 0 {
                most = 0
                isAfterPinch = false
                isAfterGesture = false
            }
        }
        counting?.cancel()
        // Odrywanie palców po geście nie może zagłuszyć jego wyniku.
        guard !isAfterPinch else { return }
        speaker.stop()
        sounds.play(count == 0 ? "palceBrak" : "palce\(min(count, 5))")
        haptics.playFingers(count)
        if count == 0 {
            if tellsFingers { tellFingers(interrupted: false) } else if !isAfterGesture { tellCount(most, after: 0.5) }
        } else {
            tellCount(count, after: 0.6)
        }
    }

    /// Mówi, ile palców widzi ekran: gdy leżą spokojnie i gdy oderwały się bez gestu.
    private func tellCount(_ count: Int, after delay: Double) {
        counting = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            if !Task.isCancelled { self?.speaker.say(Gesture.fingersName(count), after: 0, always: true) }
        }
    }

    private var counting: Task<Void, Never>?
    /// Te same palce wykonały już gest telefonem.
    private var isAfterGesture = false

    /// Najwięcej palców od przyłożenia do oderwania wszystkich.
    private var most = 0
    private var isAfterPinch = false
    /// Kiedy telefon ostatnio szybko się obracał.
    private var lastTurn = Date.distantPast

    /// System przerwał dotyk, na przykład własnym gestem.
    func interrupted() {
        guard isPanelOpen, tellsFingers, most > 0 else { return }
        tellFingers(interrupted: true)
        // Zaraz przyjdzie jeszcze zwykłe oderwanie palców.
        isAfterPinch = true
    }

    private func tellFingers(interrupted: Bool) {
        fingersResult = "Najwięcej naraz: \(Gesture.fingersName(most).lowercased())" + (interrupted ? ". System przerwał dotyk" : "")
        speaker.say(fingersResult, after: 0.4, always: true)
    }

    /// Gest zsunięcia lub rozsunięcia na panelu.
    func pinched(_ pinch: PinchTracker.Pinch) {
        // Palce trzymane podczas obrotu telefonu trochę się przesuwają.
        guard isPanelOpen, Date().timeIntervalSince(lastTurn) > 0.3 else { return }
        if pinch.fingers > 3 { manyFingers.insert(pinch.fingers) }
        let gesture = Gesture(fingers: pinch.fingers, motion: .pinch(open: pinch.open))
        isAfterPinch = true
        if tellsFingers {
            fingersResult = Self.name(gesture.id)
            sounds.play("etap2")
            speaker.say(fingersResult, after: 0.4, always: true)
        } else {
            recognized(gesture)
        }
    }

    /// Poza panelem działają tylko dwa palce i tylko bez VoiceOvera, bo z nim dotyk należy do niego.
    var allowsWindowPinch: Bool {
        !UIAccessibility.isVoiceOverRunning && !isPanelOpen && !isSuspended && !inBackground
            && Gesture.pinches.contains { $0.fingers == 2 && targets[$0.id] != nil }
    }

    /// Fałsz, gdy gest nie ma czynności, więc dotyk zostaje przy ekranie.
    func pinchedInWindow(_ pinch: PinchTracker.Pinch) -> Bool {
        let gesture = Gesture(fingers: pinch.fingers, motion: .pinch(open: pinch.open))
        guard allowsWindowPinch, targets[gesture.id] != nil else { return false }
        recognized(gesture)
        return true
    }

    /// Wspólne dla ruchów telefonu i gestów na ekranie: dźwięk, wibracja, czynność i przerwa przed następnym gestem.
    private func recognized(_ gesture: Gesture) {
        guard !KeepAlive.recording, Date().timeIntervalSince(lastDone) > Self.pause else { return }
        counting?.cancel()
        isAfterGesture = fingers > 0
        if let target = targets[gesture.id] {
            lastDone = Date()
            sounds.play("etap2")
            if !inBackground { haptics.playReturn() }
            perform?(target)
        } else if isPanelOpen, gesture.fingers > 0 {
            lastDone = Date()
            speaker.say("Gest bez przypisania: \(gesture.reportName), \(Gesture.fingersName(gesture.fingers).lowercased())", always: true)
        }
        if isPanelOpen { waitForTouch() }
    }

    private func waitForTouch() {
        panelTimeout?.cancel()
        panelTimeout = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.panelTime))
            guard !Task.isCancelled else { return }
            self?.closePanel()
            self?.speaker.say("Panel palców zamknięty", always: true)
        }
    }

    // MARK: Nasłuch

    func becameActive() {
        inBackground = false
        backgroundLog.finish()
        restart()
    }

    func enteredBackground() {
        inBackground = true
        closePanel()
        restart()
        logBackground()
    }

    private func logBackground() {
        backgroundLog.begin(targets.isEmpty ? "brak przypisanych gestów" : isSuspended ? "trwał test" : !worksInBackground ? "wyłączone w ustawieniach" : nil, scope: scope)
    }

    /// Co działo się z gestami poza aplikacją.
    let backgroundLog = BackgroundLog()

    /// Odczyty potrafią się urwać przy przejściu do tła i z powrotem, więc zawsze zaczynają się od nowa.
    private func restart() {
        lockWatch?.cancel()
        stopMotion()
        let isWanted = !targets.isEmpty && !isSuspended
        // Czuwanie trzeba zacząć przy otwartej aplikacji, bo w tle iOS na to nie pozwala.
        if isWanted, worksInBackground { KeepAlive.add(.gestures) } else { KeepAlive.remove(.gestures) }
        guard isWanted, worksInBackground || !inBackground, motion.isDeviceMotionAvailable else { return }
        recognizer = GestureRecognizer()
        motion.deviceMotionUpdateInterval = inBackground ? 0.02 : 0.01
        motion.startDeviceMotionUpdates(to: .main) { [weak self] data, _ in
            guard let data else { return }
            let sample = MotionSample(data), timestamp = data.timestamp
            MainActor.assumeIsolated { self?.handle(sample, timestamp) }
        }
        if inBackground, scope == .afterLock { watchLock() }
    }

    private func stopMotion() {
        motion.stopDeviceMotionUpdates()
        lastTimestamp = nil
    }

    /// iOS nie mówi wprost, czy ekran zablokowano, czy otwarto inną aplikację. Zablokowany telefon po kilku
    /// sekundach zabezpiecza pliki, a samo spojrzenie Face ID odblokowuje je tylko na chwilę.
    private func watchLock() {
        lockWatch = Task { [weak self] in
            var unlocked = 0, limit = 16
            while unlocked < limit {
                try? await Task.sleep(for: .seconds(2))
                if Task.isCancelled { return }
                if UIApplication.shared.isProtectedDataAvailable { unlocked += 2 } else { unlocked = 0; limit = 30 }
            }
            self?.stopMotion()
            self?.backgroundLog.stop("telefon nie został zablokowany")
            KeepAlive.remove(.gestures)
        }
    }

    private func handle(_ reading: MotionSample, _ timestamp: TimeInterval) {
        defer { lastTimestamp = timestamp }
        guard let lastTimestamp else { return }
        if inBackground, backgroundLog.sampled() { KeepAlive.resume() }
        var sample = reading
        sample.dt = timestamp - lastTimestamp
        sample.fingers = isPanelOpen ? fingers : 0
        if sample.rate.length > 90 { lastTurn = Date() }
        for case .finished(let attempt) in recognizer.add(sample) {
            if case .recognized(let gesture) = attempt.outcome { recognized(gesture) }
        }
    }
}

/// Zapisuje, czy gesty działały poza aplikacją i kiedy przestały. Przetrwa też zamknięcie aplikacji przez iOS.
@MainActor
final class BackgroundLog: ObservableObject {
    private struct Stay: Codable {
        let start: Date
        let scope: String
        var last: Date?
        var off: String?
        /// Kiedy aplikacja sama przestała nasłuchiwać.
        var ended: Date?
    }

    static let key = "backgroundGestures"
    private static let stayKey = "backgroundStay"
    /// Co tyle sekund zapisuje, że gesty jeszcze działają.
    private static let saveEvery = 20.0

    @Published private(set) var lines = UserDefaults.standard.stringArray(forKey: key) ?? []
    private var stay: Stay?

    init() {
        // Niedokończony wpis oznacza, że aplikacja została zamknięta w tle.
        guard let data = UserDefaults.standard.data(forKey: Self.stayKey), let old = try? JSONDecoder().decode(Stay.self, from: data) else { return }
        add(old, until: nil)
    }

    func begin(_ off: String?, scope: GestureControl.Scope) {
        stay = Stay(start: Date(), scope: scope.name, off: off)
        save()
    }

    func stop(_ reason: String) {
        stay?.off = reason
        stay?.ended = Date()
        save()
    }

    /// Prawda co kilkanaście sekund, gdy trzeba też sprawdzić czuwanie.
    func sampled() -> Bool {
        guard let last = stay?.last ?? stay?.start, stay?.last == nil || Date().timeIntervalSince(last) >= Self.saveEvery else { return false }
        stay?.last = Date()
        save()
        return true
    }

    func clear() {
        lines = []
        UserDefaults.standard.removeObject(forKey: Self.key)
    }

    func finish() {
        guard let stay else { return }
        self.stay = nil
        add(stay, until: Date())
    }

    private func save() {
        if let stay, let data = try? JSONEncoder().encode(stay) { UserDefaults.standard.set(data, forKey: Self.stayKey) }
    }

    private func add(_ stay: Stay, until end: Date?) {
        UserDefaults.standard.removeObject(forKey: Self.stayKey)
        func minutes(_ date: Date) -> String {
            let seconds = Int(date.timeIntervalSince(stay.start))
            return seconds < 60 ? "\(seconds) s" : "\(seconds / 60) min"
        }
        // Krótkie wyjścia niczego nie mówią.
        if let end, end.timeIntervalSince(stay.start) < 20 { return }
        let result: String
        if let off = stay.off {
            result = (stay.ended.map { "gesty działały \(minutes($0)), potem wyłączone" } ?? "gesty nie działały") + ": \(off)"
        } else if let last = stay.last {
            if let end, end.timeIntervalSince(last) < Self.saveEvery * 2 { result = "gesty działały cały czas" } else { result = "gesty przestały działać po \(minutes(last))" }
        } else {
            result = "czujnik ruchu nie zadziałał"
        }
        lines.append("Poza aplikacją \(end.map(minutes) ?? "aż do zamknięcia aplikacji"), \(result). Ustawienie: \(stay.scope)")
        lines = Array(lines.suffix(30))
        UserDefaults.standard.set(lines, forKey: Self.key)
    }
}

/// Wybór gestów dla jednego timera, stopera, zegara albo dyktowania.
struct GestureRows: View {
    @ObservedObject private var control = GestureControl.shared
    let item: GestureTarget.Item
    var title = "Gesty telefonu"

    private var hasUniversal: Bool {
        item.actions.contains { control.universalGesture(for: GestureTarget(item: item, action: $0)) != nil }
    }

    var body: some View {
        Section {
            ForEach(item.actions, id: \.self) { action in
                let target = GestureTarget(item: item, action: action), universal = control.universalGesture(for: target)
                ChoiceRow(title: target.name, options: control.options(for: target),
                          selection: Binding(get: { control.gesture(for: target) }, set: { control.assign($0, to: target) })) {
                    // Brak własnego gestu nie znaczy, że czynność nie ma żadnego.
                    if $0 == nil, let universal { "Uniwersalny: \(GestureControl.name(universal))" } else { GestureControl.name($0) }
                }
            }
        } header: {
            Text(title)
        } footer: {
            switch item {
            case .anyTimer: Text("Dotyczą trwającego timera, a gdy żaden nie trwa, tego, na którym ostatnio był fokus. Nigdy nie ruszają stoperów.")
            case .anyStopwatch: Text("Dotyczą stopera, na którym jest fokus, a na zablokowanym ekranie i bez fokusu tego, który biegnie. Wyzeruj za każdym razem zeruje następny stoper. Gest z ustawień jednego stopera działa tylko na niego. Podaj czas mówi tylko o biegnących.")
            case .focused: Text("Najpierw timer, potem każdy biegnący stoper.")
            case .testPanel: Text("Panel dotykowy na razie tylko mówi, co rozpoznał: stuknięcia, przesunięcia i litery. Zamyka go przycisk Zamknij.")
            case .bandCare: Text("Dotyczą wszystkich opasek połączonych przez Bluetooth. Przywołana opaska wibruje 15 sekund, a ta sama czynność drugi raz ją ucisza.")
            case .phone: Text("Dzwoni przez 20 sekund. Ta sama czynność drugi raz kończy dzwonienie.")
            case .music: Text("Steruje aplikacją Muzyka firmy Apple. Innymi odtwarzaczami iOS nie pozwala sterować z naszej aplikacji.")
            case .panel: Text("Na panelu wykonuje się gesty z jednym palcem lub kilkoma. Bez VoiceOvera zsuwanie i rozsuwanie dwóch palców działa też na zwykłych ekranach.")
            default:
                Text((hasUniversal ? "Uniwersalny to gest z ekranu Gesty, osobny dla timerów i osobny dla stoperów. Działa też tutaj, a własny gest możesz do niego dodać. " : "")
                     + "Na liście są tylko wolne gesty. Gesty z palcami wykonuje się na panelu palców. Otwiera go \(control.panelGesture == "Brak" ? "przycisk Otwórz panel palców na karcie Więcej" : "gest: \(control.panelGesture)").")
            }
        }
    }
}
