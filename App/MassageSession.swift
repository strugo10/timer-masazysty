import SwiftUI
import UserNotifications

/// Trwająca lub wstrzymana sesja. Czas liczony jest z dat, więc nie zależy od tego,
/// czy aplikacja działa w tle.
struct RunningSession: Codable {
    let index: Int
    let preset: TimerPreset
    /// Czas sprzed ostatniego wznowienia, w sekundach.
    var elapsed = 0.0
    /// Brak oznacza pauzę.
    var resumed: Date?
    var alarmScheduled = false

    var isPaused: Bool { resumed == nil }
    var end: Date? { resumed?.addingTimeInterval(preset.seconds - elapsed) }

    func elapsed(at date: Date) -> Double {
        min(preset.seconds, elapsed + (resumed.map { max(0, date.timeIntervalSince($0)) } ?? 0))
    }

    func left(at date: Date) -> Int { Int((preset.seconds - elapsed(at: date)).rounded(.up)) }
}

@MainActor
final class MassageSession: NSObject, ObservableObject {
    /// Odstęp między powtórzonymi wibracjami na zablokowanym ekranie, w sekundach.
    private static let pulseGap = 1.5
    private static let key = "runningSession"

    @Published private(set) var running: RunningSession?
    /// Trwa ustawianie powiadomień.
    @Published private(set) var isBusy = false
    @Published var warning: String?

    private let defaults = UserDefaults.standard
    private let center = UNUserNotificationCenter.current()
    private let haptics = Haptics()
    private let sounds = SoundPlayer()
    private let speaker = Speaker()
    private var finishTask: Task<Void, Never>?
    private var previewTask: Task<Void, Never>?

    override init() {
        super.init()
        center.delegate = self
        running = defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(RunningSession.self, from: $0) }
        if let end = running?.end, end <= Date() { clear() } else { watchForEnd() }
    }

    // MARK: Sterowanie

    func start(_ preset: TimerPreset, index: Int) async {
        guard !isBusy else { return }
        if running != nil { stop() }
        warning = nil
        await run(RunningSession(index: index, preset: preset))
        if running != nil { haptics.play(.five) }
    }

    func pause() {
        guard !isBusy, var session = running, !session.isPaused else { return }
        session.elapsed = session.elapsed(at: Date())
        session.resumed = nil
        session.alarmScheduled = false
        cancelScheduled()
        finishTask?.cancel()
        save(session)
        ScreenAwake.set(.session, false)
        haptics.play(.minute)
        speaker.say("Wstrzymano, pozostało \(shortTime(session.left(at: Date())))")
    }

    func resume() async {
        guard !isBusy, let session = running, session.isPaused else { return }
        await run(session)
        haptics.play(.five)
        speaker.say("Wznowiono")
    }

    func stop() {
        cancelScheduled()
        clear()
    }

    /// Główny przycisk i gest VoiceOvera „magiczne stuknięcie”.
    func toggle(_ preset: TimerPreset, index: Int) async {
        guard let running else { return await start(preset, index: index) }
        if running.isPaused { await resume() } else { pause() }
    }

    func appBecameActive() {
        if let end = running?.end, end <= Date() { clear() } else { watchForEnd() }
        ScreenAwake.set(.session, running?.end != nil && running?.preset.keepScreenOn == true)
    }

    // MARK: Podgląd w ustawieniach

    /// Czeka chwilę, żeby szybkie przeglądanie listy nie nakładało sygnałów, a VoiceOver zdążył przeczytać nazwę.
    func preview(_ marks: [SignalMark], sound: SignalSound, after delay: Double) {
        preview(after: delay) {
            if let file = sound.prepare(marks) { $0.sounds.play(file: file) }
            $0.haptics.play(marks)
        }
    }

    func preview(_ sound: EndSound, repeats: Int, after delay: Double) {
        preview(after: delay) { $0.sounds.play(file: sound.prepare(repeats: repeats)) }
    }

    private func preview(after delay: Double, _ action: @escaping @MainActor (MassageSession) -> Void) {
        previewTask?.cancel()
        sounds.stop()
        previewTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, let self else { return }
            action(self)
        }
    }

    // MARK: Powiadomienia

    /// Planuje wszystko, co zostało do końca, licząc od teraz.
    private func run(_ planned: RunningSession) async {
        isBusy = true
        defer { isBusy = false }
        previewTask?.cancel()
        sounds.stop()

        let allowed = (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
        if !allowed {
            warning = "Powiadomienia są wyłączone. Bez nich sygnały nie przyjdą przy zablokowanym ekranie. Włącz je w Ustawieniach iPhone'a."
        }
        var session = planned
        let preset = session.preset
        let alarmAllowed = preset.endsWithAlarm ? await EndAlarm.requestPermission() : false

        let now = Date()
        session.resumed = now
        let end = now.addingTimeInterval(preset.seconds - session.elapsed)
        cancelScheduled()
        center.removeAllDeliveredNotifications()

        func date(_ seconds: Double) -> Date? {
            seconds > session.elapsed + 1 ? now.addingTimeInterval(seconds - session.elapsed) : nil
        }

        let signals = SignalPlan.signals(for: preset).filter { date(Double($0.minute) * 60) != nil }
        for signal in signals {
            guard let time = date(Double(signal.minute) * 60) else { continue }
            let content = UNMutableNotificationContent()
            content.title = "Minęło \(signal.minute) min"
            content.body = "Do końca sesji: \(preset.minutes - signal.minute) min"
            let file = signal.sound.prepare(signal.marks)
            content.sound = file.map { UNNotificationSound(named: UNNotificationSoundName($0)) } ?? Self.vibrationOnly
            content.userInfo = ["marks": signal.marks.map(\.rawValue), "file": file ?? ""]
            await add(content, id: "signal-\(signal.minute)", at: time)
        }

        // Powtórzone wibracje dostają te miejsca, które zostały po sygnałach, finiszu i końcu.
        var free = SignalPlan.maxRequests - signals.count - 2

        if preset.endsWithAlarm, alarmAllowed {
            session.alarmScheduled = await EndAlarm.schedule(at: end)
        }
        if !session.alarmScheduled {
            let content = UNMutableNotificationContent()
            content.title = "Koniec sesji"
            content.body = "Minęło \(preset.minutes) min."
            let file = preset.endSound.prepare(repeats: preset.endRepeats)
            content.sound = UNNotificationSound(named: UNNotificationSoundName(file))
            content.userInfo = ["file": file]
            await add(content, id: "end", at: end)
            // Dźwięk końca jest ostatni, żeby kolejne wibracje go nie ucięły.
            for index in 1..<SignalPlan.endPulses where free > 0 {
                free -= 1
                await addPulse(id: "pulse-end-\(index)", at: end.addingTimeInterval(-Double(index) * Self.pulseGap))
            }
            if preset.endsWithAlarm {
                warning = "Nie udało się ustawić alarmu, więc koniec zasygnalizuje zwykłe powiadomienie. Sprawdź zgodę na alarmy w Ustawieniach iPhone'a."
            }
        }

        if preset.finishPercent > 0, let time = date(preset.seconds - Double(preset.finishSeconds)) {
            let content = UNMutableNotificationContent()
            content.title = "Finisz"
            content.body = "Do końca sesji: \(shortTime(preset.finishSeconds))"
            let file = preset.finishSound.prepare(repeats: 1)
            content.sound = UNNotificationSound(named: UNNotificationSoundName(file))
            content.userInfo = ["file": file]
            await add(content, id: "finish", at: time)
            if free > 0 {
                free -= 1
                await addPulse(id: "pulse-finish", at: time.addingTimeInterval(-Self.pulseGap))
            }
        }

        for signal in signals where signal.lockedPulses > 1 {
            guard free >= signal.lockedPulses - 1, let time = date(Double(signal.minute) * 60) else { break }
            free -= signal.lockedPulses - 1
            // Wibracje przychodzą przed sygnałem z dźwiękiem, żeby go nie ucięły.
            for index in 1..<signal.lockedPulses {
                await addPulse(id: "pulse-\(signal.minute)-\(index)", at: time.addingTimeInterval(-Double(index) * Self.pulseGap))
            }
        }

        save(session)
        ScreenAwake.set(.session, preset.keepScreenOn)
        watchForEnd()
    }

    private func cancelScheduled() {
        center.removeAllPendingNotificationRequests()
        EndAlarm.cancel()
        // Diagnostyka gestów ma własne powiadomienie, które właśnie zniknęło.
        GestureMonitor.shared.renewWatchdog()
    }

    /// Powiadomienie bez dźwięku nie wibruje, dlatego odtwarzany jest plik z ciszą.
    private static var vibrationOnly: UNNotificationSound {
        UNNotificationSound(named: UNNotificationSoundName("silence.wav"))
    }

    /// Sama wibracja: bez treści iOS nie pokazuje kolejnego banera, a VoiceOver nic nie czyta.
    private func addPulse(id: String, at date: Date) async {
        let content = UNMutableNotificationContent()
        content.sound = Self.vibrationOnly
        await add(content, id: id, at: date)
    }

    private func add(_ content: UNNotificationContent, id: String, at date: Date) async {
        guard date.timeIntervalSinceNow > 0 else { return }
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: date.timeIntervalSinceNow, repeats: false)
        try? await center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
    }

    // MARK: Koniec

    private func watchForEnd() {
        finishTask?.cancel()
        guard let end = running?.end else { return }
        finishTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(0, end.timeIntervalSinceNow)))
            guard !Task.isCancelled, let self else { return }
            self.finish()
        }
    }

    /// Koniec przy otwartej aplikacji. Na zablokowanym ekranie sygnał daje powiadomienie,
    /// więc po odblokowaniu nie wolno go powtarzać.
    private func finish() {
        guard let session = running, let end = session.end else { return }
        let onTime = abs(Date().timeIntervalSince(end)) < 2
        if onTime, UIApplication.shared.applicationState == .active, !session.alarmScheduled {
            sounds.play(file: session.preset.endSound.prepare(repeats: session.preset.endRepeats))
            haptics.playEnd()
        }
        clear()
    }

    private func save(_ session: RunningSession) {
        running = session
        if let data = try? JSONEncoder().encode(session) { defaults.set(data, forKey: Self.key) }
    }

    private func clear() {
        finishTask?.cancel()
        finishTask = nil
        running = nil
        defaults.removeObject(forKey: Self.key)
        ScreenAwake.set(.session, false)
    }
}

extension MassageSession: UNUserNotificationCenterDelegate {
    /// Wywoływane, gdy sygnał przychodzi przy otwartej aplikacji.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        let request = notification.request
        // Przy otwartej aplikacji dźwięk i wibracje odtwarza ona sama.
        if request.identifier.hasPrefix("pulse-") { return [] }
        if request.identifier == GestureMonitor.watchdogID { return [] }
        let info = request.content.userInfo
        let file = info["file"] as? String ?? ""
        switch request.identifier {
        case "end": await finish()
        case "finish": await playFinish(file: file)
        default: await playSignal(marks: (info["marks"] as? [String] ?? []).compactMap { SignalMark(rawValue: $0) }, file: file)
        }
        return [.banner, .list]
    }

    private func playSignal(marks: [SignalMark], file: String) {
        if !file.isEmpty { sounds.play(file: file) }
        haptics.play(marks)
    }

    private func playFinish(file: String) {
        sounds.play(file: file)
        haptics.playFinish()
    }
}
