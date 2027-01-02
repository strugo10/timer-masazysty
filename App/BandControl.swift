import SwiftUI

/// Przyciski i ruchy jednej opaski sterują aplikacją. Działa tylko przy sterowaniu przez Bluetooth.
@MainActor
final class BandControl: ObservableObject {
    weak var link: BandLink?
    private let id: String

    /// Machanie wymaga ciągłego odczytu kroków, który zużywa baterię opaski.
    enum WaveScope: String, CaseIterable {
        case timing, always

        var name: String {
            switch self {
            case .timing: "Gdy trwa timer lub stoper"
            case .always: "Zawsze, zużywa więcej baterii opaski"
            }
        }
    }

    private static let key = "bandButtons", scopeKey = "waveScope", stepsKey = "waveSteps", walkKey = "waveWalk", restKey = "waveRest"
    private static let pause = 1.0
    /// Tyle sekund opaska bzyczy, czekając na odpowiedź.
    private static let askTime = 12.0
    static let ask = GestureTarget(item: .bandQuestion, action: .ask)

    /// Na opasce wybiera się czynność, a nie konkretny timer, bo ekran jest mały.
    private static let basic: [GestureTarget?] = [
        nil, GestureTarget(item: .anyTimer, action: .toggle), GestureTarget(item: .anyTimer, action: .stop),
        GestureTarget(item: .anyTimer, action: .tell),
        GestureTarget(item: .anyStopwatch, action: .toggle), GestureTarget(item: .anyStopwatch, action: .lap),
        GestureTarget(item: .anyStopwatch, action: .tell), GestureTarget(item: .anyStopwatch, action: .reset),
        GestureTarget(item: .focused, action: .tell),
        GestureTarget(item: .clock, action: .tell), GestureTarget(item: .bandCare, action: .tell), GestureTarget(item: .dictation, action: .dictate),
        GestureTarget(item: .phone, action: .ring), GestureTarget(item: .music, action: .toggle),
        GestureTarget(item: .music, action: .next), GestureTarget(item: .music, action: .previous)
    ]

    /// Pytania nie da się zadać podczas innego bzyczenia.
    static func options(for button: BandButton) -> [GestureTarget?] {
        (BandButton.signal + BandButton.answers).contains(button) ? basic : basic + [ask, GestureTarget(item: .music, action: .ask)]
    }

    @Published private(set) var targets: [String: GestureTarget] {
        didSet {
            save()
            refresh()
        }
    }
    @Published var waveScope: WaveScope {
        didSet {
            UserDefaults.standard.set(waveScope.rawValue, forKey: "\(Self.scopeKey)-\(id)")
            refresh()
        }
    }
    @Published var waveSteps: Int {
        didSet {
            UserDefaults.standard.set(waveSteps, forKey: "\(Self.stepsKey)-\(id)")
            renewWaves()
        }
    }
    /// Co robić, gdy ręka macha podczas marszu.
    @Published var waveWalk: WaveTracker.Walk {
        didSet {
            UserDefaults.standard.set(waveWalk.rawValue, forKey: "\(Self.walkKey)-\(id)")
            renewWaves()
        }
    }
    /// Ile sekund przerwy w marszu, zanim machanie zadziała ponownie.
    @Published var waveRest: Int {
        didSet {
            UserDefaults.standard.set(waveRest, forKey: "\(Self.restKey)-\(id)")
            renewWaves()
        }
    }
    /// Czy trwa timer lub stoper; ustawia Commands.
    static var isTiming: () -> Bool = { false }

    private let sounds = SoundPlayer()
    private var lastDone = Date.distantPast
    private var waves: WaveTracker
    private var worn: Bool?
    private var isCounting = false
    private var question: Task<Void, Never>?
    private var asksAboutMusic = false

    /// Czynności na start, takie jak dotąd.
    private static let standard: [String: GestureTarget] = [
        BandButton.findPhone.rawValue: GestureTarget(item: .phone, action: .ring),
        BandButton.play.rawValue: GestureTarget(item: .music, action: .toggle),
        BandButton.next.rawValue: GestureTarget(item: .music, action: .next),
        BandButton.previous.rawValue: GestureTarget(item: .music, action: .previous),
        BandButton.wave.rawValue: ask,
        BandButton.answerReject.rawValue: GestureTarget(item: .anyTimer, action: .toggle),
        BandButton.answerIgnore.rawValue: GestureTarget(item: .focused, action: .tell)
    ]

    init(id: String) {
        self.id = id
        let defaults = UserDefaults.standard
        /// Własny zapis opaski, a bez niego wspólny z wersji do 5.6, żeby nowa opaska zaczynała tak samo jak stara.
        func saved(_ key: String) -> Any? { defaults.object(forKey: "\(key)-\(id)") ?? defaults.object(forKey: key) }
        targets = (saved(Self.key) as? Data).flatMap { try? JSONDecoder().decode([String: GestureTarget].self, from: $0) } ?? Self.standard
        waveScope = (saved(Self.scopeKey) as? String).flatMap { WaveScope(rawValue: $0) } ?? .timing
        let steps = saved(Self.stepsKey) as? Int ?? 10
        waveSteps = steps
        let walk = (saved(Self.walkKey) as? String).flatMap { WaveTracker.Walk(rawValue: $0) } ?? .once, rest = saved(Self.restKey) as? Int ?? 30
        waveWalk = walk
        waveRest = rest
        waves = WaveTracker(needed: steps, walk: walk, rest: Double(rest))
    }

    private func renewWaves() {
        waiting?.cancel()
        waves = WaveTracker(needed: waveSteps, walk: waveWalk, rest: Double(waveRest))
    }

    /// Po krótkim machaniu opaska już nic nie przysyła, więc koniec ruchu sprawdza zegar.
    private var waiting: Task<Void, Never>?

    private func awaitStop() {
        guard waves.isPending else { return }
        waiting?.cancel()
        waiting = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(500))
                guard !Task.isCancelled, let self, self.waves.isPending else { return }
                if self.waves.tick(time: ProcessInfo.processInfo.systemUptime) { _ = self.perform(.wave) }
            }
        }
    }

    static func remove(_ id: String) { for key in [key, scopeKey, stepsKey, walkKey, restKey] { UserDefaults.standard.removeObject(forKey: "\(key)-\(id)") } }

    private func save() {
        if let data = try? JSONEncoder().encode(targets) { UserDefaults.standard.set(data, forKey: "\(Self.key)-\(id)") }
    }

    func binding(_ button: BandButton) -> Binding<GestureTarget?> {
        Binding(get: { self.targets[button.rawValue] }, set: { self.targets[button.rawValue] = $0 })
    }

    /// Ekran muzyki na opasce potrzebuje odpowiedzi tylko wtedy, gdy jego przyciski coś robią.
    var usesMusic: Bool { [BandButton.play, .next, .previous].contains { targets[$0.rawValue] != nil } }

    // MARK: Zdarzenia

    /// Zwraca nazwę wykonanej czynności.
    @discardableResult
    func handle(_ event: BandEvent) -> String? {
        if case .live(let live) = event {
            guard let steps = live.steps, waves.add(steps: steps, time: ProcessInfo.processInfo.systemUptime) else {
                awaitStop()
                return nil
            }
            return perform(.wave)
        }
        // Drugie naciśnięcie na opasce przychodzi raz jako szukanie, a raz jako jego koniec.
        if event == .findPhone || event == .findPhoneEnded, PhoneFinder.shared.pressedAgain() {
            lastDone = Date()
            return "Koniec dzwonienia"
        }
        guard var button = BandButton(event) else { return nil }
        if button == .putOn || button == .takenOff {
            // Opaska potrafi powtórzyć ten sam stan.
            guard worn != (button == .putOn) else { return nil }
            worn = button == .putOn
        }
        if question != nil, button == .reject || button == .ignore {
            let isMusic = asksAboutMusic
            endQuestion()
            if isMusic {
                return perform(GestureTarget(item: .music, action: button == .reject ? .toggle : .next))
            }
            button = button == .reject ? .answerReject : .answerIgnore
        }
        return perform(button)
    }

    private func perform(_ button: BandButton) -> String? {
        targets[button.rawValue].flatMap { perform($0) }
    }

    private func perform(_ target: GestureTarget) -> String? {
        // Dzwonek blokuje inne czynności, ale wyłączyć musi się dać zawsze.
        if target.item == .phone, PhoneFinder.shared.pressedAgain() {
            lastDone = Date()
            return target.fullName
        }
        guard !KeepAlive.recording, Date().timeIntervalSince(lastDone) > Self.pause else { return nil }
        lastDone = Date()
        // Inny niż dźwięk gestu telefonu, żeby było wiadomo, skąd przyszło polecenie.
        sounds.play("opaska")
        // Pytanie wraca na tę samą opaskę.
        if target == Self.ask { askOnBand() } else if target == GestureTarget(item: .music, action: .ask) { askOnBand(aboutMusic: true) } else {
            GestureControl.shared.perform?(target)
        }
        return target.fullName
    }

    // MARK: Pytanie

    /// Opaska bzyczy jak przy połączeniu, a stuknięcie w dół lub w górę ekranu wybiera czynność.
    /// Pytanie o muzykę ma stałe odpowiedzi, więc zastępuje panel odtwarzacza bez szukania go w menu opaski.
    func askOnBand(aboutMusic: Bool = false) {
        guard question == nil, let link, link.state == .ready, !link.isPlaying else { return }
        asksAboutMusic = aboutMusic
        let low = aboutMusic ? "odtwarzaj lub wstrzymaj" : targets[BandButton.answerReject.rawValue]?.fullName ?? "nic"
        let high = aboutMusic ? "następny utwór" : targets[BandButton.answerIgnore.rawValue]?.fullName ?? "nic"
        question = Task { [weak self] in
            _ = await link.beginCall("Dół: \(low). Góra: \(high)")
            try? await Task.sleep(for: .seconds(Self.askTime))
            guard !Task.isCancelled else { return }
            self?.question = nil
            _ = await link.endCall()
            // Opaska zdarza się pominąć koniec połączenia.
            _ = await link.endCall()
        }
    }

    /// Po odpowiedzi albo gdy sygnał timera zajmuje opaskę.
    @discardableResult
    func endQuestion() -> Bool {
        defer { question = nil }
        question?.cancel()
        return question != nil
    }

    // MARK: Liczenie kroków

    /// Po połączeniu opaska nie pamięta poprzedniej prośby.
    func linkReady() {
        isCounting = false
        renewWaves()
        refresh()
    }

    /// Włącza lub wyłącza odczyt kroków, zależnie od ustawień i od tego, czy coś trwa.
    func refresh() {
        let isWanted = targets[BandButton.wave.rawValue] != nil && BandSettings.current.mode == .direct && (link.map { BandHub.shared.isOn($0) } ?? false) && (waveScope == .always || Self.isTiming())
        wantsWaves = isWanted
        // Czuwanie jest wspólne, więc kończy się dopiero wtedy, gdy nie potrzebuje go żadna opaska.
        if BandHub.shared.links.contains(where: { $0.control.wantsWaves }) { KeepAlive.add(.wave) } else { KeepAlive.remove(.wave) }
        // Test przycisków sam steruje odczytem.
        guard isWanted != isCounting, let link, link.onEvent == nil else { return }
        if link.request(.live(isWanted)) { isCounting = isWanted }
    }

    private var wantsWaves = false
}

/// Wybór czynności dla przycisków i ruchów opaski.
struct BandButtonRows: View {
    @ObservedObject var control: BandControl

    var body: some View {
        Section {
            rows(BandButton.moves)
            if control.targets[BandButton.wave.rawValue] != nil {
                ChoiceRow(title: "Kiedy działa machanie", options: BandControl.WaveScope.allCases, selection: $control.waveScope) { $0.name }
                ChoiceRow(title: "Ile machnięć", options: WaveTracker.stepOptions, selection: $control.waveSteps) { "około \($0)" }
                ChoiceRow(title: "Machanie podczas marszu", options: WaveTracker.Walk.allCases, selection: $control.waveWalk) { $0.name }
                if control.waveWalk != .every {
                    ChoiceRow(title: "Przerwa, po której zadziała znowu", options: WaveTracker.restOptions, selection: $control.waveRest) { spokenTime($0) }
                }
            }
        } header: {
            Text("Ruch i noszenie")
        } footer: {
            Text("Opaska liczy machnięcia jak kroki. Gdy idziesz, aplikacja uznaje to za jeden ciągły ruch i nie powtarza czynności, dopóki nie zrobisz przerwy. Pierwszy odczyt przychodzi po 2-3 sekundach i zwykle od razu pokazuje około 6, więc wartości od 2 do 5 działają podobnie do siebie.")
        }
        Section {
            rows(BandButton.answers)
        } header: {
            Text("Odpowiedź na pytanie")
        } footer: {
            Text("Czynność Zapytaj na opasce włącza bzyczenie na 12 sekund. W tym czasie stuknij w dół albo w górę jej ekranu. Zapytaj na opasce o muzykę działa tak samo, ale dół zawsze odtwarza lub wstrzymuje, a góra przechodzi do następnego utworu.")
        }
        Section {
            rows(BandButton.signal)
        } header: {
            Text("Podczas sygnału timera")
        } footer: {
            Text("Stuknięcie zawsze kończy bzyczenie. Tu wybierasz, co jeszcze ma zrobić.")
        }
        Section {
            rows(BandButton.others)
        } header: {
            Text("Pozostałe przyciski")
        } footer: {
            Text("Szukanie telefonu i ekran muzyki są w menu opaski.")
        }
    }

    private func rows(_ buttons: [BandButton]) -> some View {
        ForEach(buttons, id: \.self) { button in
            ChoiceRow(title: button.name, options: BandControl.options(for: button), selection: control.binding(button)) { $0?.fullName ?? "Brak" }
        }
    }
}
