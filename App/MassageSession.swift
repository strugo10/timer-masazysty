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
    /// iOS przechowuje najwyżej 64 zaplanowane powiadomienia na aplikację.
    static let maxSignals = 60

    @Published private(set) var startDate: Date?
    @Published private(set) var endDate: Date?
    @Published private(set) var isStarting = false
    @Published private(set) var justFinished = false
    @Published var warning: String?

    private let defaults = UserDefaults.standard
    private let center = UNUserNotificationCenter.current()
    private let haptics = Haptics()
    private var finishTask: Task<Void, Never>?

    var isRunning: Bool { endDate != nil }

    override init() {
        super.init()
        center.delegate = self
        startDate = defaults.object(forKey: "startDate") as? Date
        endDate = defaults.object(forKey: "endDate") as? Date
        if let endDate, endDate <= Date() {
            clear()
        } else {
            watchForEnd()
        }
    }

    /// Minuty, w których ma przyjść sygnał pośredni (bez samego końca).
    nonisolated static func signalMinutes(total: Int, interval: Int) -> [Int] {
        guard interval > 0, interval < total else { return [] }
        return Array(stride(from: interval, to: total, by: interval).prefix(maxSignals))
    }

    func start(total: Int, interval: Int, intervalSound: Bool,
               endSignal: EndSignal, keepScreenOn: Bool) async {
        guard !isRunning, !isStarting else { return }
        isStarting = true
        defer { isStarting = false }
        warning = nil
        justFinished = false

        let allowed = (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
        if !allowed {
            warning = "Powiadomienia są wyłączone. Bez nich sygnały nie przyjdą przy zablokowanym ekranie. Włącz je w Ustawieniach iPhone'a."
        }
        let alarmAllowed = endSignal == .alarm ? await EndAlarm.requestPermission() : false

        let start = Date()
        let end = start.addingTimeInterval(Double(total) * 60)
        center.removeAllPendingNotificationRequests()
        center.removeAllDeliveredNotifications()

        for minute in Self.signalMinutes(total: total, interval: interval) {
            let content = UNMutableNotificationContent()
            content.title = "Minęło \(minute) min"
            content.body = "Do końca sesji: \(total - minute) min"
            // Powiadomienie bez dźwięku nie wibruje, dlatego w trybie
            // „tylko wibracja” odtwarzany jest plik z ciszą.
            content.sound = intervalSound
                ? .default
                : UNNotificationSound(named: UNNotificationSoundName("silence.wav"))
            await add(content, id: "signal-\(minute)", at: start.addingTimeInterval(Double(minute) * 60))
        }

        var alarmScheduled = false
        if alarmAllowed {
            alarmScheduled = await EndAlarm.schedule(at: end)
        }
        if !alarmScheduled {
            let content = UNMutableNotificationContent()
            content.title = "Koniec sesji"
            content.body = "Minęło \(total) min."
            content.sound = UNNotificationSound(named: UNNotificationSoundName("gong.wav"))
            await add(content, id: "end", at: end)
            if endSignal == .alarm {
                warning = "Nie udało się ustawić alarmu, więc koniec zasygnalizuje zwykłe powiadomienie. Sprawdź zgodę na alarmy w Ustawieniach iPhone'a."
            }
        }

        startDate = start
        endDate = end
        defaults.set(start, forKey: "startDate")
        defaults.set(end, forKey: "endDate")
        UIApplication.shared.isIdleTimerDisabled = keepScreenOn
        haptics.play(taps: 1)
        watchForEnd()
    }

    func stop() {
        center.removeAllPendingNotificationRequests()
        EndAlarm.cancel()
        clear()
    }

    func appBecameActive() {
        if let endDate, endDate <= Date() {
            justFinished = true
            clear()
        } else {
            watchForEnd()
        }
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
            self.haptics.play(taps: 3)
            self.justFinished = true
            self.clear()
        }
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
        guard request.identifier != "end" else { return [.banner, .list, .sound] }
        await playIntervalHaptic()
        return request.content.sound == .default ? [.banner, .list, .sound] : [.banner, .list]
    }

    private func playIntervalHaptic() {
        haptics.play(taps: 1)
    }
}
