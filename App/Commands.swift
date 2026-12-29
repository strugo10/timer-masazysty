import SwiftUI
import UIKit

/// Czynności wspólne dla przycisków, gestów i poleceń głosowych.
@MainActor
final class Commands: ObservableObject {
    struct Pending: Identifiable {
        let index: Int
        let preset: TimerPreset
        var id: Int { index }
    }

    /// Timer, który ma zastąpić trwającą sesję.
    @Published var replacement: Pending?
    @Published var confirmsStop = false
    /// Duży timer lub stoper, na który po uruchomieniu ma przejść fokus VoiceOvera.
    private(set) var awaited: Favorite?
    /// Timer, stoper lub dyktowanie, na którym ostatnio był fokus VoiceOvera.
    var focused: GestureTarget.Item? { didSet { if case .timer(let index)? = focused { focusedTimer = index } } }
    private var focusedTimer: Int?
    /// Gesty VoiceOvera na kafelkach z czasem, ustawiane przez ekran główny.
    var magicTap: (() -> Void)?
    var escape: (() -> Void)?

    let dictation = Dictation()
    private let store: TimerStore
    private let session: MassageSession
    private let stopwatches: StopwatchStore
    private let speaker = Speaker()

    init(store: TimerStore, session: MassageSession, stopwatches: StopwatchStore) {
        self.store = store
        self.session = session
        self.stopwatches = stopwatches
        GestureControl.shared.perform = { [weak self] in self?.perform($0) }
        BandControl.isTiming = { [weak session, weak stopwatches] in session?.running != nil || stopwatches?.running.isEmpty == false }
        GestureControl.shared.title = { [weak self] in self?.title($0) ?? "" }
    }

    // MARK: Timery

    func start(_ index: Int, _ preset: TimerPreset? = nil) {
        let pending = Pending(index: index, preset: preset ?? store[index])
        if session.running == nil { run(pending) } else { replacement = pending }
    }

    func run(_ pending: Pending) {
        if pending.index != TimerPreset.dictated { store.selected = pending.index }
        show(.timer(pending.index))
        Task {
            await session.start(pending.preset, index: pending.index)
            if session.running != nil {
                say("Rozpoczęto, \(pending.preset.name.map { $0 + ", " } ?? "")\(pending.preset.spoken)", after: 0.6)
            }
        }
    }

    /// Po uruchomieniu z ekranu głównego otwiera się karta, na której timer lub stoper widać w powiększeniu.
    private func show(_ item: Favorite) {
        let navigator = Navigator.shared
        let tab: Navigator.Tab = if case .timer = item { .timers } else { .stopwatches }
        guard UIApplication.shared.applicationState == .active, [.main, tab].contains(navigator.tab), navigator.path.isEmpty else { return }
        awaited = item
        navigator.tab = tab
        Task {
            try? await Task.sleep(for: .seconds(2))
            if awaited == item { awaited = nil }
        }
    }

    /// Uruchamia albo zatrzymuje stoper wybrany na ekranie.
    func toggleWatch(_ index: Int) {
        if !stopwatches[index].isRunning { show(.stopwatch(index)) }
        stopwatches.toggle(index)
    }

    func activate(_ favorite: Favorite) {
        switch favorite {
        case .timer(let index): toggle(index)
        case .stopwatch(let index): toggleWatch(index)
        }
    }

    func toggle(_ index: Int) {
        guard let running = session.running else { return start(index) }
        guard running.index == index else { return start(index) }
        if running.isPaused { Task { await session.resume() } } else { session.pause() }
    }

    /// Bez pytania, od razu.
    func stop() {
        guard session.running != nil else { return say("Żaden timer nie trwa") }
        session.stop()
        say("Zatrzymano")
    }

    func tellLeft() {
        guard let text = leftText else { return say("Żaden timer nie trwa") }
        say(text)
    }

    private var leftText: String? {
        session.running.map { "\($0.isPaused ? "Wstrzymany, pozostało" : "Pozostało") \(spokenTime($0.left(at: Date())))" }
    }

    /// Czas wszystkiego, co trwa: najpierw timera, potem stoperów. Wskazany stoper jest pierwszy, także zatrzymany.
    func tellAll() {
        var watches = stopwatches.running, texts: [String] = []
        if case .stopwatch(let index)? = focused {
            watches.removeAll { $0 == index }
            texts.append(stopwatches.text(index))
        }
        // Sam timer nie wymaga nazwy, ale obok stopera już tak.
        if let running = session.running, let left = leftText {
            texts.append(watches.isEmpty && texts.isEmpty ? left : "\(store.title(running.index)): \(left.prefix(1).lowercased() + left.dropFirst())")
        }
        texts += watches.map { stopwatches.text($0) }
        say(texts.isEmpty ? "Żaden timer ani stoper nie trwa" : texts.joined(separator: ". "))
    }

    func extend(_ seconds: Int) {
        guard session.running != nil else { return say("Żaden timer nie trwa") }
        Task {
            await session.extend(by: seconds)
            tellLeft()
        }
    }

    // MARK: Dyktowanie

    func dictate() {
        if dictation.isListening { return dictation.finish() }
        Task {
            switch await dictation.listen(for: named.map(\.name)) {
            case .cancelled: break
            case .failed(let reason): say(reason)
            case .heard(let text):
                let saved = named
                guard let command = VoiceCommand.parse(text, names: saved.map(\.name)) else { return say("Nie rozumiem: \(text)") }
                if case .saved(let place) = command { launch(saved[place].item) } else { perform(command) }
            }
        }
    }

    /// Wszystko, co można uruchomić po nazwie. Timer bez nazwy uruchamia się po długości.
    private var named: [(name: String, item: Favorite)] {
        store.items.compactMap { index in store[index].name.map { ($0, .timer(index)) } } + stopwatches.items.map { (stopwatches.title($0), .stopwatch($0)) }
            // Stoper z własną nazwą reaguje też na numer.
            + stopwatches.items.filter { stopwatches[$0].name != nil }.map { ("Stoper \($0 + 1)", .stopwatch($0)) }
    }

    /// Polecenie głosowe tylko uruchamia, więc niczego trwającego nie zatrzymuje.
    private func launch(_ item: Favorite) {
        switch item {
        case .timer(let index):
            if let running = session.running, running.index == index {
                if running.isPaused { Task { await session.resume() } } else { tellLeft() }
            } else {
                start(index)
            }
        case .stopwatch(let index): if stopwatches[index].isRunning { stopwatches.tell(index) } else { toggleWatch(index) }
        }
    }

    private func perform(_ command: VoiceCommand) {
        switch command {
        case .saved: break
        case .unknown(let name): say("Nie ma timera ani stopera o nazwie: \(name)")
        case .timer(let seconds): dictated(seconds, isAlarm: false)
        case .alarm(let hour, let minute):
            guard let seconds = VoiceCommand.seconds(until: hour, minute, from: Date()) else { return say("Nie rozumiem godziny") }
            dictated(seconds, isAlarm: true)
        case .extend(let seconds): extend(seconds)
        case .stop: stop()
        case .pause: if session.running?.isPaused == false { session.pause() } else { tellLeft() }
        case .resume: if session.running?.isPaused == true { Task { await session.resume() } } else { tellLeft() }
        case .left: tellAll()
        case .clock: ClockEngine.shared.tellNow()
        }
    }

    private func dictated(_ seconds: Int, isAlarm: Bool) {
        // Gdy taki czas ma już gotowy timer, rusza on, razem ze swoimi ustawieniami.
        if !isAlarm, let same = store.index(ofSeconds: seconds) { return start(same) }
        let index = TimerPreset.dictated
        store[index].setTime(seconds)
        store.hasDictated = true
        var preset = store[index]
        // Na budzik o godzinie nie wolno zaspać, więc dzwoni alarm systemowy.
        if isAlarm { preset.endsWithAlarm = true }
        start(index, preset)
    }

    // MARK: Gesty

    private func perform(_ target: GestureTarget) {
        switch (target.item, target.action) {
        case (.timer(let index), .toggle):
            // Gest nie ma jak zapytać, czy zakończyć inny timer.
            if let running = session.running, running.index != index { say("Trwa inny timer: \(store.title(running.index))") } else { toggle(index) }
        case (.timer(let index), .stop): if session.running?.index == index { stop() }
        case (.timer, .tell), (.anyTimer, .tell): tellLeft()
        case (.anyTimer, .stop): stop()
        case (.anyTimer, _): toggle(session.running?.index ?? focusedTimer ?? store.selected)
        case (.anyStopwatch, .toggle): stopwatches.toggle(watch)
        case (.anyStopwatch, .lap): stopwatches.lap(watch)
        case (.anyStopwatch, .reset): stopwatches.reset(watch)
        case (.anyStopwatch, _): tellWatches()
        case (.stopwatch(let index), .toggle): stopwatches.toggle(index)
        case (.stopwatch(let index), .lap): stopwatches.lap(index)
        case (.stopwatch(let index), .tell): stopwatches.tell(index)
        case (.stopwatch(let index), .reset): stopwatches.reset(index)
        case (.dictation, _): dictate()
        case (.bandQuestion, _): BandHub.shared.ask()
        case (.focused, _): tellAll()
        case (.testPanel, .letters): PadTest.shared.open(.anyLetter)
        case (.testPanel, _): PadTest.shared.open(.anyGesture)
        case (.music, .ask): BandHub.shared.ask(aboutMusic: true)
        case (.music, let action): if let problem = MusicControl.shared.perform(action) { say(problem) }
        case (.phone, _): PhoneFinder.shared.toggle()
        case (.panel, _): GestureControl.shared.togglePanel()
        case (.clock, .toggle): toggleClock()
        case (.clock, _): ClockEngine.shared.tellNow()
        default: break
        }
    }

    /// Stoper, którego dotyczy wspólny gest: ten z fokusem, a bez niego ostatnio używany.
    private var watch: Int {
        if case .stopwatch(let index)? = focused { return index }
        return stopwatches.active ?? stopwatches.selected
    }

    /// Wszystkie biegnące stopery, zaczynając od wskazanego, który może też stać.
    private func tellWatches() {
        let others = stopwatches.running.filter { $0 != watch }
        say(([watch] + others).map { stopwatches.text($0) }.joined(separator: ". "))
    }

    func toggleClock() {
        let clock = ClockEngine.shared, on = !clock.settings.isOn
        clock.setOn(on)
        say(on ? "Zapowiedzi włączone. \(clock.nextText)" : "Zapowiedzi wyłączone", after: 0.5)
    }

    private func title(_ item: GestureTarget.Item) -> String {
        switch item {
        case .timer(let index): store.title(index)
        case .stopwatch(let index): stopwatches.title(index)
        case .dictation: "Dyktowanie"
        case .clock: "Zegar"
        case .anyTimer: "Każdy timer"
        case .anyStopwatch: "Każdy stoper"
        case .focused: "Timery i stopery"
        case .panel: "Panel palców"
        case .testPanel: "Panel dotykowy"
        case .music: "Muzyka"
        case .phone: "iPhone"
        case .bandQuestion: "Opaska"
        }
    }

    func say(_ text: String, after delay: Double = 0.2) { speaker.say(text, after: delay, always: true) }
}
