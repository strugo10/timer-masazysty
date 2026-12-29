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
    /// Przyspieszenie zegara do testów. Brak oznacza zwykłe tempo.
    var speed: Double?

    var isPaused: Bool { resumed == nil }
    var rate: Double { speed ?? 1 }
    var end: Date? { resumed.map { date(of: preset.seconds, resumed: $0) } }

    /// Kiedy zegar sesji dojdzie do podanej sekundy.
    func date(of second: Double, resumed: Date) -> Date { resumed.addingTimeInterval((second - elapsed) / rate) }

    func elapsed(at date: Date) -> Double {
        min(preset.seconds, elapsed + (resumed.map { max(0, date.timeIntervalSince($0)) } ?? 0) * rate)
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
    /// Tempo zegara dla następnych sesji. Nie jest zapamiętywane, żeby nie przyspieszyć prawdziwej sesji.
    @Published var testSpeed = 1.0

    private let defaults = UserDefaults.standard
    private let center = UNUserNotificationCenter.current()
    private let haptics = Haptics()
    private let sounds = SoundPlayer()
    private let speaker = Speaker()
    private var finishTask: Task<Void, Never>?
    private var previewTask: Task<Void, Never>?
    private var bandTask: Task<Void, Never>?
    private var bandByNotifications = false
    /// Zatrzymanie w trakcie planowania powiadomień unieważnia to planowanie.
    private var runID = UUID()
    /// Test nagrywa opaskę mikrofonem, więc iPhone nie gra wtedy sygnałów.
    var isQuiet = false

    override init() {
        super.init()
        center.delegate = self
        // Od wersji 2.3 podstawą są powiadomienia, a sterowanie bezpośrednie włącza się osobno.
        if !defaults.bool(forKey: "bandAdvanced") {
            defaults.set(true, forKey: "bandAdvanced")
            if BandSettings.current.mode == .direct { BandSettings.current.mode = .notifications }
        }
        running = defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(RunningSession.self, from: $0) }
        ClockEngine.shared.sessionChanged(isRunning: running != nil)
        if let end = running?.end, end <= Date() { clear() } else { watchForEnd() }
    }

    // MARK: Sterowanie

    func start(_ preset: TimerPreset, index: Int) async {
        guard !isBusy else { return }
        if running != nil { stop() }
        warning = nil
        await run(RunningSession(index: index, preset: preset))
        if running != nil, !isQuiet { haptics.play(.five) }
    }

    func pause() {
        guard !isBusy, var session = running, !session.isPaused else { return }
        session.elapsed = session.elapsed(at: Date())
        session.resumed = nil
        session.alarmScheduled = false
        cancelScheduled()
        stopBand()
        finishTask?.cancel()
        save(session)
        ScreenAwake.set(.session, false)
        haptics.play(.minute)
        speaker.say("Wstrzymano, pozostało \(shortTime(session.left(at: Date())))")
    }

    func resume() async {
        guard !isBusy, let session = running, session.isPaused else { return }
        await run(session)
        guard running?.isPaused == false else { return }
        haptics.play(.five)
        speaker.say("Wznowiono")
    }

    /// Wydłuża trwający lub wstrzymany timer.
    func extend(by seconds: Int) async {
        guard !isBusy, let session = running else { return }
        var preset = session.preset
        preset.setTime(min(preset.totalSeconds + seconds, VoiceCommand.longest))
        var longer = RunningSession(index: session.index, preset: preset)
        longer.elapsed = session.elapsed(at: Date())
        if session.isPaused { save(longer) } else { await run(longer) }
    }

    func stop() {
        runID = UUID()
        cancelScheduled()
        stopBand()
        clear()
    }

    func appBecameActive() {
        // Wyniki testów, które czekały na internet.
        Task { await GitHubReport.flush() }
        if let end = running?.end, end <= Date() { clear() } else { watchForEnd() }
        ScreenAwake.set(.session, running?.end != nil && running?.preset.keepScreenOn == true)
        ClockEngine.shared.restart()
        BandHub.shared.refresh()
        GestureControl.shared.becameActive()
        // Połączenie musi być gotowe, zanim zacznie się sesja.
        if BandSettings.current.mode == .direct { BandHub.shared.connect() }
        // Po ponownym uruchomieniu aplikacji w trakcie sesji.
        if bandTask == nil, !isBusy { startBand() }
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
        let id = UUID()
        runID = id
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
        session.speed = testSpeed > 1 ? testSpeed : nil
        let end = session.date(of: preset.seconds, resumed: now)
        cancelScheduled()
        stopBand()
        let band = BandSettings.current
        // Niepołączona opaska dostaje sygnały zapasową drogą.
        bandByNotifications = band.mode == .notifications || band.mode == .direct && !BandHub.shared.isReady
        let bandPulses = bandByNotifications
        // Aplikacja sama steruje opaską i gra dźwięki, a powiadomienia są tylko w zapasie.
        let direct = band.mode == .direct && !bandByNotifications
        center.removeAllDeliveredNotifications()

        func date(_ seconds: Double) -> Date? {
            seconds > session.elapsed + session.rate ? session.date(of: seconds, resumed: now) : nil
        }

        let signals = SignalPlan.signals(for: preset).filter { date(Double($0.minute) * 60) != nil }
        for signal in signals {
            guard let time = date(Double(signal.minute) * 60) else { continue }
            let content = UNMutableNotificationContent()
            content.title = "Minęło \(signal.minute) min"
            content.body = "Do końca sesji: \(shortTime(preset.totalSeconds - signal.minute * 60))"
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
        if session.alarmScheduled {
            // Alarm systemowy nie jest powiadomieniem, więc opaska potrzebuje własnych.
            if bandPulses {
                for index in 0..<band.endCount where index == 0 || free > 0 {
                    if index > 0 { free -= 1 }
                    await addPulse(id: "band-end-\(index)", at: end.addingTimeInterval(-Double(index * band.gap)), text: "Koniec sesji")
                }
            }
        } else {
            let content = UNMutableNotificationContent()
            content.title = "Koniec sesji"
            content.body = "Minęło: \(preset.text)."
            let file = preset.endSound.prepare(repeats: preset.endRepeats)
            content.sound = UNNotificationSound(named: UNNotificationSoundName(file))
            content.userInfo = ["file": file]
            await add(content, id: "end", at: end)
            // Dźwięk końca jest ostatni, żeby kolejne wibracje go nie ucięły.
            let pulses = bandPulses && band.endCount > 1 ? band.endCount : SignalPlan.endPulses
            for index in 1..<pulses where free > 0 && !direct {
                free -= 1
                await addPulse(index, of: "end", at: end, text: "Koniec sesji", band: bandPulses && band.endCount > 1 ? band : nil)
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
            let pulses = bandPulses && band.finishCount > 1 ? band.finishCount : SignalPlan.finishPulses
            for index in 1..<pulses where free > 0 && !direct {
                free -= 1
                await addPulse(index, of: "finish", at: time, text: "Finisz", band: bandPulses && band.finishCount > 1 ? band : nil)
            }
        }

        for signal in signals where !direct {
            let wanted = band.signalCount == 0 ? signal.lockedPulses : band.signalCount
            let toBand = bandPulses && wanted > 1
            let pulses = toBand ? wanted : signal.lockedPulses
            guard pulses > 1 else { continue }
            guard free >= pulses - 1, let time = date(Double(signal.minute) * 60) else { break }
            free -= pulses - 1
            // Wibracje przychodzą przed sygnałem z dźwiękiem, żeby go nie ucięły.
            for index in 1..<pulses {
                await addPulse(index, of: "\(signal.minute)", at: time, text: "Zaraz \(signal.minute) min", band: toBand ? band : nil)
            }
        }

        // Znak na opasce, że zegar ruszył.
        if bandPulses, free > 0 { await addPulse(id: "band-start", at: Date().addingTimeInterval(1.5), text: "Rozpoczęto") }

        guard runID == id else {
            cancelScheduled()
            // Zegar odzyskuje swoje powiadomienia zapasowe.
            return ClockEngine.shared.sessionChanged(isRunning: false)
        }
        save(session)
        ScreenAwake.set(.session, preset.keepScreenOn)
        watchForEnd()
        startBand(started: true)
    }

    private func cancelScheduled() {
        center.removeAllPendingNotificationRequests()
        EndAlarm.cancel()
        // Diagnostyka gestów ma własne powiadomienie, które właśnie zniknęło.
        GestureMonitor.shared.renewWatchdog()
        BandHub.shared.renewAlerts()
    }

    /// Powiadomienie bez dźwięku nie wibruje, dlatego odtwarzany jest plik z ciszą.
    private static var vibrationOnly: UNNotificationSound {
        UNNotificationSound(named: UNNotificationSoundName("silence.wav"))
    }

    /// Sama wibracja: bez treści iOS nie pokazuje kolejnego banera, a VoiceOver nic nie czyta.
    /// Z treścią trafia też na opaskę, która puste powiadomienia pomija.
    private func addPulse(id: String, at date: Date, text: String = "") async {
        let content = UNMutableNotificationContent()
        content.title = text
        // Opaska może pominąć powiadomienie bez treści.
        if !text.isEmpty { content.body = "Wibracja dla opaski" }
        content.threadIdentifier = "pulse"
        content.sound = Self.vibrationOnly
        await add(content, id: id, at: date)
    }

    /// Wibracja numer `index` przed głównym powiadomieniem.
    private func addPulse(_ index: Int, of name: String, at date: Date, text: String, band: BandSettings?) async {
        if let band {
            await addPulse(id: "band-\(name)-\(index)", at: date.addingTimeInterval(-Double(index * band.gap)), text: text)
        } else {
            await addPulse(id: "pulse-\(name)-\(index)", at: date.addingTimeInterval(-Double(index) * Self.pulseGap))
        }
    }

    private func add(_ content: UNNotificationContent, id: String, at date: Date) async {
        guard date.timeIntervalSinceNow > 0 else { return }
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: date.timeIntervalSinceNow, repeats: false)
        try? await center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
    }

    // MARK: Opaska

    /// Próbny sygnał z prawdziwą liczbą wibracji, pierwsza po 10 sekundach. Zwraca komunikat dla użytkownika.
    func sendBandTest(_ signal: BandSignal, _ band: BandSettings) async -> String {
        guard (try? await center.requestAuthorization(options: [.alert, .sound])) == true else {
            return "Powiadomienia tricky timer są wyłączone w Ustawieniach iPhone'a"
        }
        // Opaska dostaje tylko to, co iPhone pokazuje w Centrum powiadomień.
        let settings = await center.notificationSettings()
        if settings.notificationCenterSetting != .enabled || settings.lockScreenSetting != .enabled {
            return "W Ustawieniach iPhone'a, w powiadomieniach tricky timer, włącz ekran blokady i centrum powiadomień"
        }
        if settings.scheduledDeliverySetting == .enabled {
            return "Powiadomienia tricky timer trafiają do podsumowania. Ustaw w Ustawieniach iPhone'a dostarczanie natychmiastowe"
        }
        let ids = (0..<6).map { "band-test-\($0)" }
        center.removePendingNotificationRequests(withIdentifiers: ids)
        let count = band.count(for: signal)
        let first = Date().addingTimeInterval(10)
        for index in 0..<count - 1 {
            await addPulse(id: ids[index], at: first.addingTimeInterval(Double(index * band.gap)), text: "Próba opaski, \(index + 1) z \(count)")
        }
        // Zwykły dźwięk pokazuje, że powiadomienia przyszły na telefon, nawet gdy opaska milczy.
        let content = UNMutableNotificationContent()
        content.title = "Próba opaski, \(count) z \(count)"
        content.body = "Opaska powinna teraz zawibrować."
        content.sound = .default
        await add(content, id: ids[count - 1], at: first.addingTimeInterval(Double((count - 1) * band.gap)))
        return "Zablokuj telefon. Za 10 sekund \(vibrationsText(count))"
    }

    /// Tryb bezpośredni: aplikacja czuwa w tle i sama wysyła wibracje.
    /// `started`: zegar właśnie ruszył, więc opaska daje krótki znak.
    private func startBand(started: Bool = false) {
        bandTask?.cancel()
        bandTask = nil
        let hub = BandHub.shared
        guard BandSettings.current.mode == .direct, !bandByNotifications, let session = running, let resumed = session.resumed else { return }
        KeepAlive.add(.band)
        hub.connect()
        if started { hub.play { _ in [.buzzes(1)] } }
        let preset = session.preset
        // Chwile są wspólne, a wibracje każda opaska ma własne.
        func beats(_ id: String, _ settings: BandSettings) -> [BandBeat] { BandPlan.events(for: preset, settings).first { $0.id == id }?.beats ?? [] }
        let events = BandPlan.events(for: preset, .current).filter { $0.second > session.elapsed(at: Date()) + session.rate }
        bandTask = Task { [weak self] in
            for event in events {
                let date = session.date(of: event.second, resumed: resumed)
                try? await Task.sleep(for: .seconds(max(0, date.timeIntervalSinceNow - 3)))
                guard !Task.isCancelled, let self else { return }
                // Bez opaski zostaje powiadomienie. Po uśpieniu aplikacji spóźnione sygnały tylko by myliły.
                guard hub.isReady, date.timeIntervalSinceNow > 0 else {
                    hub.connect()
                    continue
                }
                // Opaska wibruje też na powiadomienia iPhone'a, więc to o tej samej chwili znika.
                self.center.removePendingNotificationRequests(withIdentifiers: [event.id])
                hub.play(at: date) { beats(event.id, $0) }
                try? await Task.sleep(for: .seconds(max(0, date.timeIntervalSinceNow)))
                guard !Task.isCancelled else { return }
                self.playInstead(of: event.id, session)
            }
            // Ostatnie wibracje muszą zdążyć wyjść, zanim iOS uśpi aplikację.
            let last = hub.ready.map { BandPlan.duration(beats("end", $0.settings), $0.settings) }.max() ?? 0
            try? await Task.sleep(for: .milliseconds(last + 4000))
            guard !Task.isCancelled else { return }
            KeepAlive.remove(.band)
            self?.bandTask = nil
        }
    }

    /// Dźwięk zamiast usuniętego powiadomienia. Wibracje iPhone'a działają tylko przy otwartej aplikacji.
    private func playInstead(of id: String, _ session: RunningSession) {
        guard !isQuiet else { return }
        let preset = session.preset, isActive = UIApplication.shared.applicationState == .active
        if id == "finish" {
            sounds.play(file: preset.finishSound.prepare(repeats: 1))
            if isActive { haptics.playFinish() }
        } else if id == "end" {
            guard !session.alarmScheduled else { return }
            sounds.play(file: preset.endSound.prepare(repeats: preset.endRepeats))
            if isActive { haptics.playEnd() }
        } else if let signal = SignalPlan.signals(for: preset).first(where: { "signal-\($0.minute)" == id }) {
            if let file = signal.sound.prepare(signal.marks) { sounds.play(file: file) }
            if isActive { haptics.play(signal.marks) }
        }
    }

    private func stopBand() {
        guard let bandTask else { return }
        bandTask.cancel()
        self.bandTask = nil
        BandHub.shared.silence()
        KeepAlive.remove(.band)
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
        let direct = bandTask != nil && BandHub.shared.isReady
        if onTime, !direct, UIApplication.shared.applicationState == .active, !session.alarmScheduled {
            sounds.play(file: session.preset.endSound.prepare(repeats: session.preset.endRepeats))
            haptics.playEnd()
        }
        clear()
    }

    private func save(_ session: RunningSession) {
        running = session
        ClockEngine.shared.sessionChanged(isRunning: true)
        BandHub.shared.refresh()
        if let data = try? JSONEncoder().encode(session) { defaults.set(data, forKey: Self.key) }
    }

    private func clear() {
        finishTask?.cancel()
        finishTask = nil
        running = nil
        ClockEngine.shared.sessionChanged(isRunning: false)
        BandHub.shared.refresh()
        defaults.removeObject(forKey: Self.key)
        ScreenAwake.set(.session, false)
    }
}

extension MassageSession: UNUserNotificationCenterDelegate {
    /// Stuknięcie, przycisk albo usunięcie powiadomienia o szukaniu iPhone'a wyłącza jego dzwonek.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        guard response.notification.request.identifier == PhoneFinder.notification else { return }
        await PhoneFinder.shared.stop()
    }

    /// Wywoływane, gdy sygnał przychodzi przy otwartej aplikacji.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        let request = notification.request
        // Przy otwartej aplikacji dźwięk i wibracje odtwarza ona sama.
        if request.identifier.hasPrefix("pulse-") || request.identifier.hasPrefix("clock-") { return [] }
        // Bez pokazania powiadomienia opaska by go nie dostała.
        if request.identifier.hasPrefix("band-") { return [.banner, .list] }
        if request.identifier == GestureMonitor.watchdogID { return [] }
        if request.identifier.hasPrefix("opaska-") { return [.banner, .list, .sound] }
        if request.identifier == PhoneFinder.notification { return [.banner, .list] }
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
