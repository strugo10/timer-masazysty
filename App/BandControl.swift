import SwiftUI

/// Przyciski i ruchy opaski sterują aplikacją. Działa tylko przy sterowaniu przez Bluetooth.
@MainActor
final class BandControl: ObservableObject {
    static let shared = BandControl()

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

    private static let key = "bandButtons", answersKey = "bandAnswers", scopeKey = "waveScope", stepsKey = "waveSteps"
    private static let pause = 1.0
    /// Tyle sekund opaska bzyczy, czekając na odpowiedź.
    private static let askTime = 12.0
    static let ask = GestureTarget(item: .bandQuestion, action: .ask)

    /// Na opasce wybiera się czynność, a nie konkretny timer, bo ekran jest mały.
    private static let basic: [GestureTarget?] = [
        nil, GestureTarget(item: .focused, action: .toggle), GestureTarget(item: .focused, action: .stop),
        GestureTarget(item: .focused, action: .tell), GestureTarget(item: .focused, action: .lap),
        GestureTarget(item: .clock, action: .tell), GestureTarget(item: .dictation, action: .dictate)
    ]

    /// Pytania nie da się zadać podczas innego bzyczenia.
    static func options(for button: BandButton) -> [GestureTarget?] {
        (BandButton.signal + BandButton.answers).contains(button) ? basic : basic + [ask]
    }

    @Published private(set) var targets: [String: GestureTarget] {
        didSet {
            save()
            refresh()
        }
    }
    @Published var waveScope: WaveScope {
        didSet {
            UserDefaults.standard.set(waveScope.rawValue, forKey: Self.scopeKey)
            refresh()
        }
    }
    @Published var waveSteps: Int {
        didSet {
            UserDefaults.standard.set(waveSteps, forKey: Self.stepsKey)
            waves = WaveTracker(needed: waveSteps)
        }
    }
    /// Czy trwa timer lub stoper; ustawia Commands.
    var isTiming: () -> Bool = { false }

    private let sounds = SoundPlayer()
    private var lastDone = Date.distantPast
    private var waves: WaveTracker
    private var worn: Bool?
    private var isCounting = false
    private var question: Task<Void, Never>?

    private init() {
        let defaults = UserDefaults.standard
        var saved = defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode([String: GestureTarget].self, from: $0) }
            ?? [BandButton.findPhone.rawValue: GestureTarget(item: .focused, action: .tell)]
        // Pytanie na opasce doszło w wersji 5.3 i od razu ma gotowe odpowiedzi.
        let isNew = !defaults.bool(forKey: Self.answersKey)
        if isNew {
            saved[BandButton.wave.rawValue] = Self.ask
            saved[BandButton.answerReject.rawValue] = GestureTarget(item: .focused, action: .toggle)
            saved[BandButton.answerIgnore.rawValue] = GestureTarget(item: .focused, action: .tell)
            defaults.set(true, forKey: Self.answersKey)
        }
        targets = saved
        waveScope = defaults.string(forKey: Self.scopeKey).flatMap { WaveScope(rawValue: $0) } ?? .timing
        let steps = defaults.object(forKey: Self.stepsKey) as? Int ?? 10
        waveSteps = steps
        waves = WaveTracker(needed: steps)
        if isNew { save() }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(targets) { UserDefaults.standard.set(data, forKey: Self.key) }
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
            guard let steps = live.steps, waves.add(steps: steps, time: ProcessInfo.processInfo.systemUptime) else { return nil }
            return perform(.wave)
        }
        guard var button = BandButton(event) else { return nil }
        if button == .putOn || button == .takenOff {
            // Opaska potrafi powtórzyć ten sam stan.
            guard worn != (button == .putOn) else { return nil }
            worn = button == .putOn
        }
        if question != nil, button == .reject || button == .ignore {
            endQuestion()
            button = button == .reject ? .answerReject : .answerIgnore
        }
        return perform(button)
    }

    private func perform(_ button: BandButton) -> String? {
        guard let target = targets[button.rawValue], !KeepAlive.recording, Date().timeIntervalSince(lastDone) > Self.pause else { return nil }
        lastDone = Date()
        sounds.play("etap2")
        GestureControl.shared.perform?(target)
        return target.name
    }

    // MARK: Pytanie

    /// Opaska bzyczy jak przy połączeniu, a stuknięcie w dół lub w górę ekranu wybiera czynność.
    func askOnBand() {
        let link = BandLink.shared
        guard question == nil, link.state == .ready, !link.isPlaying else { return }
        let low = targets[BandButton.answerReject.rawValue]?.name ?? "nic", high = targets[BandButton.answerIgnore.rawValue]?.name ?? "nic"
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
        waves = WaveTracker(needed: waveSteps)
        refresh()
    }

    /// Włącza lub wyłącza odczyt kroków, zależnie od ustawień i od tego, czy coś trwa.
    func refresh() {
        let isWanted = targets[BandButton.wave.rawValue] != nil && BandSettings.current.mode == .direct && (waveScope == .always || isTiming())
        if isWanted { KeepAlive.add(.wave) } else { KeepAlive.remove(.wave) }
        // Test przycisków sam steruje odczytem.
        guard isWanted != isCounting, BandLink.shared.onEvent == nil else { return }
        if BandLink.shared.request(.live(isWanted)) { isCounting = isWanted }
    }
}

/// Wybór czynności dla przycisków i ruchów opaski.
struct BandButtonRows: View {
    @ObservedObject private var control = BandControl.shared

    var body: some View {
        Section {
            rows(BandButton.moves)
            if control.targets[BandButton.wave.rawValue] != nil {
                ChoiceRow(title: "Kiedy działa machanie", options: BandControl.WaveScope.allCases, selection: $control.waveScope) { $0.name }
                ChoiceRow(title: "Ile machnięć", options: WaveTracker.stepOptions, selection: $control.waveSteps) { "około \($0)" }
            }
        } header: {
            Text("Opaska: ruch i noszenie")
        } footer: {
            Text("Opaska liczy machnięcia jak kroki, więc początek marszu też działa jak machanie. Pierwszy odczyt przychodzi po 2-3 sekundach i zwykle od razu pokazuje około 6, więc wartości od 2 do 5 działają podobnie do siebie.")
        }
        Section {
            rows(BandButton.answers)
        } header: {
            Text("Opaska: odpowiedź na pytanie")
        } footer: {
            Text("Czynność Zapytaj na opasce włącza bzyczenie na 12 sekund. W tym czasie stuknij w dół albo w górę jej ekranu.")
        }
        Section {
            rows(BandButton.signal)
        } header: {
            Text("Opaska: podczas sygnału timera")
        } footer: {
            Text("Stuknięcie zawsze kończy bzyczenie. Tu wybierasz, co jeszcze ma zrobić.")
        }
        Section {
            rows(BandButton.others)
        } header: {
            Text("Opaska: pozostałe przyciski")
        }
    }

    private func rows(_ buttons: [BandButton]) -> some View {
        ForEach(buttons, id: \.self) { button in
            ChoiceRow(title: button.name, options: BandControl.options(for: button), selection: control.binding(button)) { $0?.name ?? "Brak" }
        }
    }
}
