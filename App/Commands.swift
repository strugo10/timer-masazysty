import SwiftUI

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
        GestureControl.shared.title = { [weak self] in self?.title($0) ?? "" }
    }

    // MARK: Timery

    func start(_ index: Int, _ preset: TimerPreset? = nil) {
        let pending = Pending(index: index, preset: preset ?? store.presets[index])
        if session.running == nil { run(pending) } else { replacement = pending }
    }

    func run(_ pending: Pending) {
        store.selected = pending.index
        Task {
            await session.start(pending.preset, index: pending.index)
            if session.running != nil { say("Rozpoczęto, \(pending.preset.spoken)", after: 0.6) }
        }
    }

    func toggle(_ index: Int) {
        guard let running = session.running else { return start(index) }
        guard running.index == index else { return say("Trwa inny timer: \(store.title(running.index))") }
        if running.isPaused { Task { await session.resume() } } else { session.pause() }
    }

    /// Bez pytania, od razu.
    func stop() {
        guard session.running != nil else { return say("Żaden timer nie trwa") }
        session.stop()
        say("Zatrzymano")
    }

    func tellLeft() {
        guard let running = session.running else { return say("Żaden timer nie trwa") }
        say("\(running.isPaused ? "Wstrzymany, pozostało" : "Pozostało") \(spokenTime(running.left(at: Date())))")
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
            switch await dictation.listen() {
            case .cancelled: break
            case .failed(let reason): say(reason)
            case .heard(let text):
                guard let command = VoiceCommand.parse(text) else { return say("Nie rozumiem: \(text)") }
                perform(command)
            }
        }
    }

    private func perform(_ command: VoiceCommand) {
        switch command {
        case .timer(let seconds): dictated(seconds, isAlarm: false)
        case .alarm(let hour, let minute):
            guard let seconds = VoiceCommand.seconds(until: hour, minute, from: Date()) else { return say("Nie rozumiem godziny") }
            dictated(seconds, isAlarm: true)
        case .extend(let seconds): extend(seconds)
        case .stop: stop()
        case .pause: if session.running?.isPaused == false { session.pause() } else { tellLeft() }
        case .resume: if session.running?.isPaused == true { Task { await session.resume() } } else { tellLeft() }
        case .left: tellLeft()
        case .clock: ClockEngine.shared.tellNow()
        }
    }

    private func dictated(_ seconds: Int, isAlarm: Bool) {
        let index = TimerPreset.dictated
        store.presets[index].setTime(seconds)
        store.hasDictated = true
        var preset = store.presets[index]
        // Na budzik o godzinie nie wolno zaspać, więc dzwoni alarm systemowy.
        if isAlarm { preset.endsWithAlarm = true }
        start(index, preset)
    }

    // MARK: Gesty

    private func perform(_ target: GestureTarget) {
        switch (target.item, target.action) {
        case (.timer(let index), .toggle): toggle(index)
        case (.timer(let index), .stop): if session.running?.index == index { stop() }
        case (.timer(let index), .tell): if session.running?.index == index { tellLeft() }
        case (.stopwatch(let index), .toggle): stopwatches.toggle(index)
        case (.stopwatch(let index), .lap): stopwatches.lap(index)
        case (.stopwatch(let index), .tell): stopwatches.tell(index)
        case (.stopwatch(let index), .reset): stopwatches.reset(index)
        case (.dictation, _): dictate()
        case (.clock, .toggle): toggleClock()
        case (.clock, _): ClockEngine.shared.tellNow()
        default: break
        }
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
        }
    }

    func say(_ text: String, after delay: Double = 0.2) { speaker.say(text, after: delay, always: true) }
}
