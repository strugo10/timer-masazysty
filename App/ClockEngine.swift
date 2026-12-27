import AVFoundation
import CallKit
import UIKit
import UserNotifications

/// Gadający zegar. Aplikacja czuwa w tle i sama mówi, gra i steruje opaską.
/// Gdyby iOS ją zamknął, najbliższe zapowiedzi przychodzą jako powiadomienia.
@MainActor
final class ClockEngine: ObservableObject {
    static let shared = ClockEngine()
    /// Powiadomienia zapasowe. Mniej więcej sześć godzin przy zapowiedziach co kwadrans.
    private static let backups = 24
    private static let prefix = "clock-"

    @Published var settings = ClockSettings.current {
        didSet {
            guard settings != oldValue else { return }
            ClockSettings.current = settings
            restart()
        }
    }

    private let center = UNUserNotificationCenter.current()
    private let player = SoundPlayer()
    private let speech = AVSpeechSynthesizer()
    private let calls = CXCallObserver()
    private var loop: Task<Void, Never>?
    private var backup: Task<Void, Never>?
    private var sample: Task<Void, Never>?
    private var talking: Task<Void, Never>?
    private var sessionRuns = false

    var next: ClockPlan.Slot? { ClockPlan.slots(after: Date(), count: 1, settings).first }

    /// Np. Następny sygnał o 15:15.
    var nextText: String {
        next.map { "Następny sygnał o \(ClockPlan.digits(hour: $0.hour, minute: $0.minute))" } ?? "Nie wybrano żadnych godzin"
    }

    /// Wołać przy otwartej aplikacji, bo w tle iOS nie pozwala zacząć czuwania.
    func restart() {
        loop?.cancel()
        loop = nil
        scheduleBackup()
        guard settings.isOn else { return KeepAlive.remove(.clock) }
        KeepAlive.add(.clock)
        if settings.band, BandSettings.current.mode == .direct { BandLink.shared.connect() }
        loop = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let slot = ClockPlan.slots(after: Date(), count: 1, self.settings).first
                let left = slot.map { $0.date.timeIntervalSinceNow - 4 } ?? 60
                // Krótkie odcinki, bo zegar telefonu lub strefa czasowa mogą się zmienić.
                if left > 0 {
                    try? await Task.sleep(for: .seconds(min(left, 60)))
                    continue
                }
                guard let slot else { continue }
                await self.announce(slot)
            }
        }
    }

    func setOn(_ on: Bool) {
        settings.isOn = on
        if on { Task { _ = try? await center.requestAuthorization(options: [.alert, .sound]) } }
    }

    /// Timer kasuje wszystkie powiadomienia i potrzebuje ich limitu dla siebie.
    func sessionChanged(isRunning: Bool) {
        sessionRuns = isRunning
        scheduleBackup()
    }

    // MARK: Zapowiedź

    private func announce(_ slot: ClockPlan.Slot) async {
        let id = Self.id(slot.date)
        // Pomiar opaski słucha mikrofonem, więc zegar milczy.
        let isMuted = KeepAlive.recording || sessionRuns && !settings.duringSession
        center.removePendingNotificationRequests(withIdentifiers: [id])
        // W trakcie sesji opaska należy do timera, żeby sygnały się nie mieszały.
        let band = BandSettings.current, toBand = settings.band && !isMuted && !sessionRuns && band.mode != .off
        if toBand, band.mode == .direct, BandLink.shared.state == .ready {
            let beats = ClockPlan.beats(hour: slot.hour, minute: slot.minute, band)
            await sleep(until: slot.date, lead: beats.first == .short ? 0 : band.wakeLead)
            if Task.isCancelled { return }
            BandLink.shared.play(beats)
        } else if toBand {
            if band.mode == .direct { BandLink.shared.connect() }
            // Opaska wibruje na powiadomienia iPhone'a, a dźwięk odtwarza aplikacja.
            await add(slot, id: "band-clock", sound: "silence.wav")
        }
        await sleep(until: slot.date)
        if Task.isCancelled { return }
        if !isMuted, slot.date.timeIntervalSinceNow > -20 { sound(hour: slot.hour, minute: slot.minute, settings) }
        // Następna zapowiedź jest szukana dopiero po tej.
        try? await Task.sleep(for: .seconds(1))
        if !Task.isCancelled { scheduleBackup() }
    }

    private func sleep(until date: Date, lead: Double = 0) async {
        try? await Task.sleep(for: .seconds(max(0, date.timeIntervalSinceNow - lead)))
    }

    /// Rozmowy telefonicznej zegar nie zagłusza.
    private func sound(hour: Int, minute: Int, _ settings: ClockSettings) {
        guard !calls.calls.contains(where: { !$0.hasEnded }) else { return }
        talking?.cancel()
        speech.stopSpeaking(at: .immediate)
        var wait = 0.0
        if settings.way == .sounds || settings.way == .both,
           let file = settings.sound.prepare(hour: hour, minute: minute - minute % 15, strikes: settings.strikes && settings.way == .sounds) {
            wait = player.play(file: file, volume: Float(settings.volume) / 100)
        }
        guard settings.way == .voice || settings.way == .both else { return }
        talking = Task {
            try? await Task.sleep(for: .seconds(wait))
            if !Task.isCancelled { say(ClockPlan.text(hour: hour, minute: minute, settings), settings) }
        }
    }

    private func say(_ text: String, _ settings: ClockSettings) {
        let utterance = AVSpeechUtterance(string: text)
        settings.applyVoice(to: utterance)
        speech.speak(utterance)
    }

    // MARK: Próby

    /// Aktualny czas wybranym sposobem. Przy samej wibracji podaje go głos, żeby nie było ciszy.
    func tellNow() {
        let now = Calendar.current.dateComponents([.hour, .minute], from: Date())
        var settings = self.settings
        settings.way = .voice
        preview(hour: now.hour ?? 0, minute: now.minute ?? 0, settings, after: 0)
    }

    /// Opóźnienie daje VoiceOverowi czas na odczytanie nowej wartości.
    func preview(hour: Int, minute: Int, _ settings: ClockSettings, after delay: Double) {
        sample?.cancel()
        stopSound()
        sample = Task {
            try? await Task.sleep(for: .seconds(delay))
            if !Task.isCancelled { sound(hour: hour, minute: minute, settings) }
        }
    }

    func stopSound() {
        talking?.cancel()
        player.stop()
        speech.stopSpeaking(at: .immediate)
    }

    // MARK: Powiadomienia zapasowe

    private static func id(_ date: Date) -> String { prefix + "\(Int(date.timeIntervalSince1970))" }

    private func scheduleBackup() {
        let old = backup, settings = self.settings, isWanted = self.settings.isOn && !sessionRuns
        old?.cancel()
        backup = Task {
            await old?.value
            let pending = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix(Self.prefix) }
            center.removePendingNotificationRequests(withIdentifiers: pending)
            guard isWanted else { return }
            // Najbliższą chwilą zajmuje się już aplikacja.
            for slot in ClockPlan.slots(after: Date().addingTimeInterval(5), count: Self.backups, settings) {
                if Task.isCancelled { return }
                let file = settings.way == .band ? nil : settings.sound.prepare(hour: slot.hour, minute: slot.minute, strikes: settings.strikes && settings.way == .sounds)
                await add(slot, id: Self.id(slot.date), sound: file ?? "silence.wav")
            }
        }
    }

    private func add(_ slot: ClockPlan.Slot, id: String, sound: String) async {
        let content = UNMutableNotificationContent()
        content.title = ClockPlan.digits(hour: slot.hour, minute: slot.minute)
        content.body = ClockPlan.text(hour: slot.hour, minute: slot.minute, settings)
        content.threadIdentifier = "clock"
        content.sound = UNNotificationSound(named: UNNotificationSoundName(sound))
        let left = slot.date.timeIntervalSinceNow
        guard left > 0 else { return }
        try? await center.add(UNNotificationRequest(identifier: id, content: content,
                                                    trigger: UNTimeIntervalNotificationTrigger(timeInterval: left, repeats: false)))
    }
}

extension ClockSettings {
    /// Głos z ustawień aplikacji, wspólny dla zegara i wszystkich komunikatów syntezatora.
    func applyVoice(to utterance: AVSpeechUtterance) {
        utterance.voice = voice.flatMap { AVSpeechSynthesisVoice(identifier: $0) } ?? AVSpeechSynthesisVoice(language: "pl-PL")
        utterance.rate = AVSpeechUtteranceMinimumSpeechRate
            + Float(rate) / 100 * (AVSpeechUtteranceMaximumSpeechRate - AVSpeechUtteranceMinimumSpeechRate)
        utterance.volume = Float(speech) / 100
    }
}
