import AVFoundation
import MediaPlayer
import SwiftUI
import UserNotifications

/// Dzwoni z głośnika iPhone'a, żeby dało się go znaleźć, także w trybie cichym i z podłączonymi słuchawkami.
@MainActor
final class PhoneFinder {
    static let shared = PhoneFinder()

    /// Tyle sekund dzwoni.
    private static let length = 20.0
    /// Numer powiadomienia i jego przycisku; rozpoznaje je też `MassageSession`.
    nonisolated static let notification = "finder"
    nonisolated static let stopAction = "finder-stop"
    /// Przełączenie na głośnik samo zmienia głośność, więc przyciski liczą się dopiero po tylu sekundach.
    private static let volumeDelay = 1.0

    private var player: AVAudioPlayer?
    private var ending: Task<Void, Never>?
    /// Czy dźwięk całego iPhone'a idzie teraz na głośnik.
    private var usesSpeaker = false
    /// Przyciski głośności kończą dzwonienie.
    private var volume: NSKeyValueObservation?

    private init() {
        // Kto otworzył aplikację, ten już znalazł telefon.
        NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { PhoneFinder.shared.stop() }
        }
    }

    func toggle() { if ending == nil { ring() } else { stop() } }

    private func ring() {
        guard !KeepAlive.recording, let url = Bundle.main.url(forResource: "dzwonek", withExtension: "wav") else { return }
        KeepAlive.add(.finder)
        useSpeaker()
        player = try? AVAudioPlayer(contentsOf: url)
        player?.numberOfLoops = -1
        let isPlaying = player?.play() ?? false
        AudioServicesPlaySystemSound(kSystemSoundID_Vibrate)
        // W tle iOS czasem nie pozwala zacząć dźwięku, więc wtedy dzwoni samo powiadomienie.
        notify(withSound: !isPlaying)
        ending = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.volumeDelay))
            guard !Task.isCancelled else { return }
            self?.watchVolume()
            try? await Task.sleep(for: .seconds(Self.length - Self.volumeDelay))
            if !Task.isCancelled { self?.stop() }
        }
    }

    /// Głośnik mimo słuchawek iOS daje tylko aplikacji, która może też nagrywać. Mikrofon zostaje wyłączony.
    private func useSpeaker() {
        let audio = AVAudioSession.sharedInstance()
        do {
            try audio.setCategory(.playAndRecord, mode: .default, options: [.duckOthers, .defaultToSpeaker])
            try audio.setActive(true)
            try audio.overrideOutputAudioPort(.speaker)
            // Do końca dzwonienia nic innego nie może zmienić ustawień dźwięku.
            KeepAlive.recording = true
            usesSpeaker = true
        } catch {
            // Bez zgody systemu dzwoni tam, gdzie idzie reszta dźwięków.
            KeepAlive.restoreAudio()
        }
    }

    private func watchVolume() {
        volume = AVAudioSession.sharedInstance().observe(\.outputVolume, options: [.old, .new]) { @Sendable _, change in
            guard change.oldValue != change.newValue else { return }
            Task { @MainActor in PhoneFinder.shared.stop() }
        }
    }

    func stop() {
        guard ending != nil else { return }
        volume?.invalidate()
        volume = nil
        ending?.cancel()
        ending = nil
        player?.stop()
        player = nil
        KeepAlive.remove(.finder)
        if usesSpeaker {
            usesSpeaker = false
            KeepAlive.recording = false
            try? AVAudioSession.sharedInstance().overrideOutputAudioPort(.none)
            // Słuchawki odzyskują dźwięk.
            KeepAlive.restoreAudio()
        }
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [Self.notification])
    }

    /// Powiadomienie na zablokowanym ekranie, z przyciskiem kończącym dzwonienie.
    private func notify(withSound: Bool) {
        let center = UNUserNotificationCenter.current()
        let stop = UNNotificationAction(identifier: Self.stopAction, title: "Wyłącz dźwięk")
        // Usunięcie powiadomienia też kończy dzwonienie.
        center.setNotificationCategories([UNNotificationCategory(identifier: Self.notification, actions: [stop], intentIdentifiers: [], options: .customDismissAction)])
        let content = UNMutableNotificationContent()
        content.title = "Tu jest iPhone"
        content.body = "Stuknij, aby wyłączyć dźwięk"
        content.categoryIdentifier = Self.notification
        if withSound { content.sound = UNNotificationSound(named: UNNotificationSoundName("dzwonek.wav")) }
        center.add(UNNotificationRequest(identifier: Self.notification, content: content, trigger: nil))
    }
}

/// Steruje aplikacją Muzyka. Odtwarzaczami innych firm iOS nie pozwala sterować.
@MainActor
final class MusicControl: ObservableObject {
    static let shared = MusicControl()

    @Published private(set) var access = MPMediaLibrary.authorizationStatus()

    private init() {}

    private var player: MPMusicPlayerController { .systemMusicPlayer }

    var isPlaying: Bool { access == .authorized && player.playbackState == .playing }
    var track: String? { access == .authorized ? player.nowPlayingItem?.title : nil }

    /// Zwraca wyjaśnienie, gdy się nie udało. Po udanej czynności milczy, żeby nie zagłuszać muzyki.
    func perform(_ action: GestureTarget.Action) -> String? {
        access = MPMediaLibrary.authorizationStatus()
        guard access == .authorized else {
            if access == .notDetermined, UIApplication.shared.applicationState == .active { request() }
            return "Brak dostępu do muzyki. Pozwól na niego na ekranie Gesty, w części Muzyka"
        }
        switch action {
        case .next: player.skipToNextItem()
        case .previous: player.skipToPreviousItem()
        default: if player.playbackState == .playing { player.pause() } else { player.play() }
        }
        return nil
    }

    func request() {
        MPMediaLibrary.requestAuthorization { @Sendable _ in
            Task { @MainActor in MusicControl.shared.access = MPMediaLibrary.authorizationStatus() }
        }
    }
}

/// Zgoda na sterowanie muzyką.
struct MusicAccessRow: View {
    @ObservedObject private var music = MusicControl.shared
    @Environment(\.openURL) private var openURL

    var body: some View {
        Section {
            switch music.access {
            case .authorized: LabeledContent("Dostęp do aplikacji Muzyka", value: "jest")
            case .notDetermined: Button("Pozwól na sterowanie muzyką") { music.request() }
            default:
                Button("Włącz dostęp do muzyki w Ustawieniach iPhone'a") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                }
            }
        }
    }
}
