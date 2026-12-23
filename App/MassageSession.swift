import SwiftUI
import UserNotifications

/// Sposób zasygnalizowania końca sesji.
enum EndSignal: String {
    case gong   // powiadomienie z łagodnym dźwiękiem
    case alarm  // systemowy alarm, dzwoni aż do wyłączenia
}

/// Stan sesji. Czas liczony jest z daty końca, więc nie zależy od tego,
/// czy aplikacja działa w tle.
@MainActor
final class MassageSession: NSObject, ObservableObject {
    /// Odstęp między powtórzonymi wibracjami na zablokowanym ekranie, w sekundach.
    private static let pulseGap = 1.5

    @Published private(set) var startDate: Date?
    @Published private(set) var endDate: Date?
    @Published private(set) var isStarting = false
    @Published private(set) var justFinished = false
    @Published var warning: String?

    private let defaults = UserDefaults.standard
    private let center = UNUserNotificationCenter.current()
    private let haptics = Haptics()
    private let sounds = SoundPlayer()
    private var finishTask: Task<Void, Never>?
    private var previewTask: Task<Void, Never>?

    var isRunning: Bool { endDate != nil }

    override init() {
        super.init()
        center.delegate = self
        Self.migrateIntervals(defaults)
        startDate = defaults.object(forKey: "startDate") as? Date
        endDate = defaults.object(forKey: "endDate") as? Date
        if let endDate, endDate <= Date() {
            clear()
        } else {
            watchForEnd()
        }
    }

    func start(total: Int, signals: [Signal], intervalSound: Bool,
               endSignal: EndSignal, endSound: EndSound, endRepeats: Int, keepScreenOn: Bool) async {
        guard !isRunning, !isStarting else { return }
        isStarting = true
        defer { isStarting = false }
        warning = nil
        justFinished = false
        previewTask?.cancel()
        sounds.stop()

        let allowed = (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
        if !allowed {
            warning = "Powiadomienia są wyłączone. Bez nich sygnały nie przyjdą przy zablokowanym ekranie. Włącz je w Ustawieniach iPhone'a."
        }
        let alarmAllowed = endSignal == .alarm ? await EndAlarm.requestPermission() : false

        let start = Date()
        let end = start.addingTimeInterval(Double(total) * 60)
        center.removeAllPendingNotificationRequests()
        center.removeAllDeliveredNotifications()

        for signal in signals {
            let content = UNMutableNotificationContent()
            content.title = "Minęło \(signal.minute) min"
            content.body = "Do końca sesji: \(total - signal.minute) min"
            content.sound = intervalSound
                ? UNNotificationSound(named: UNNotificationSoundName("ding.wav"))
                : Self.vibrationOnly
            content.userInfo = ["pulses": signal.pulses, "sound": intervalSound]
            await add(content, id: "signal-\(signal.minute)", at: start.addingTimeInterval(Double(signal.minute) * 60))
        }

        var alarmScheduled = false
        if alarmAllowed {
            alarmScheduled = await EndAlarm.schedule(at: end)
        }
        if !alarmScheduled {
            let content = UNMutableNotificationContent()
            content.title = "Koniec sesji"
            content.body = "Minęło \(total) min."
            content.sound = UNNotificationSound(named: UNNotificationSoundName(endSound.prepare(repeats: endRepeats)))
            await add(content, id: "end", at: end)
            // Gong jest ostatni, żeby kolejne wibracje go nie ucięły.
            for index in 1..<SignalPlan.endPulses {
                await addPulse(id: "pulse-end-\(index)", at: end.addingTimeInterval(-Double(index) * Self.pulseGap))
            }
            if endSignal == .alarm {
                warning = "Nie udało się ustawić alarmu, więc koniec zasygnalizuje zwykłe powiadomienie. Sprawdź zgodę na alarmy w Ustawieniach iPhone'a."
            }
        }

        // Powtórzone wibracje dostają tylko te miejsca, które zostały po sygnałach i końcu.
        var free = SignalPlan.maxRequests - signals.count - SignalPlan.endPulses
        for signal in signals where signal.pulses > 1 {
            guard free >= signal.pulses - 1 else { break }
            free -= signal.pulses - 1
            let time = start.addingTimeInterval(Double(signal.minute) * 60)
            for index in 1..<signal.pulses {
                await addPulse(id: "pulse-\(signal.minute)-\(index)", at: time.addingTimeInterval(Double(index) * Self.pulseGap))
            }
        }

        startDate = start
        endDate = end
        defaults.set(alarmScheduled, forKey: "endsWithAlarm")
        defaults.set(endSound.rawValue, forKey: "sessionEndSound")
        defaults.set(endRepeats, forKey: "sessionEndRepeats")
        defaults.set(start, forKey: "startDate")
        defaults.set(end, forKey: "endDate")
        UIApplication.shared.isIdleTimerDisabled = keepScreenOn
        haptics.play(pulses: 1)
        watchForEnd()
    }

    func stop() {
        center.removeAllPendingNotificationRequests()
        EndAlarm.cancel()
        clear()
    }

    /// Pokazuje, jak wibruje wybrany interwał. Czeka chwilę, żeby szybkie przeglądanie listy nie nakładało wibracji.
    func preview(pulses: Int) {
        preview(after: 0.5) { $0.haptics.play(pulses: pulses) }
    }

    /// Odtwarza dźwięk końca; opóźnienie pozwala VoiceOverowi przeczytać nazwę.
    func preview(_ sound: EndSound, repeats: Int, after delay: Double = 0) {
        sounds.stop()
        preview(after: delay) { $0.sounds.play(sound, repeats: repeats) }
    }

    private func preview(after delay: Double, _ action: @escaping @MainActor (MassageSession) -> Void) {
        previewTask?.cancel()
        previewTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, let self else { return }
            action(self)
        }
    }

    /// Starsze wersje trzymały interwały jako osobne przełączniki.
    private static func migrateIntervals(_ defaults: UserDefaults) {
        guard defaults.object(forKey: "interval1") == nil else { return }
        var intervals = [("mark5", 5, false), ("mark10", 10, true), ("mark15", 15, false)]
            .filter { defaults.object(forKey: $0.0) as? Bool ?? $0.2 }.map { $0.1 }
        let other = defaults.integer(forKey: "otherInterval")
        if other > 0 { intervals.append(other) }
        for index in 0..<3 {
            defaults.set(index < intervals.count ? intervals[index] : 0, forKey: "interval\(index + 1)")
        }
    }

    func appBecameActive() {
        if let endDate, endDate <= Date() {
            justFinished = true
            clear()
        } else {
            watchForEnd()
        }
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
        let trigger = UNTimeIntervalNotificationTrigger(
            timeInterval: max(1, date.timeIntervalSinceNow), repeats: false)
        try? await center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
    }

    private func watchForEnd() {
        finishTask?.cancel()
        guard let endDate else { return }
        finishTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(0, endDate.timeIntervalSinceNow)))
            guard !Task.isCancelled, let self else { return }
            self.finish()
        }
    }

    /// Koniec przy otwartej aplikacji. Na zablokowanym ekranie sygnał daje powiadomienie,
    /// więc po odblokowaniu nie wolno go powtarzać.
    private func finish() {
        guard let endDate else { return }
        let onTime = Date().timeIntervalSince(endDate) < 2
        let visible = UIApplication.shared.applicationState != .background
        if onTime, visible, !defaults.bool(forKey: "endsWithAlarm") {
            let sound = defaults.string(forKey: "sessionEndSound").flatMap(EndSound.init) ?? .gong
            sounds.play(sound, repeats: max(1, defaults.integer(forKey: "sessionEndRepeats")))
            haptics.play(pulses: SignalPlan.endPulses)
        }
        justFinished = true
        clear()
    }

    private func clear() {
        finishTask?.cancel()
        finishTask = nil
        startDate = nil
        endDate = nil
        defaults.removeObject(forKey: "startDate")
        defaults.removeObject(forKey: "endDate")
        UIApplication.shared.isIdleTimerDisabled = false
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
        if request.identifier == "end" {
            await finish()
        } else {
            let info = request.content.userInfo
            await playSignal(pulses: info["pulses"] as? Int ?? 1, sound: info["sound"] as? Bool ?? false)
        }
        return [.banner, .list]
    }

    private func playSignal(pulses: Int, sound: Bool) {
        if sound { sounds.play("ding") }
        haptics.play(pulses: pulses)
    }
}
