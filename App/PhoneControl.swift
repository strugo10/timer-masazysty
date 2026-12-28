import AVFoundation
import MediaPlayer
import SwiftUI
import UserNotifications

/// Dzwoni, żeby dało się znaleźć iPhone'a, także w trybie cichym.
@MainActor
final class PhoneFinder {
    static let shared = PhoneFinder()

    /// Tyle sekund dzwoni.
    private static let length = 20.0
    private static let notification = "finder"

    private var player: AVAudioPlayer?
    private var ending: Task<Void, Never>?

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
        player = try? AVAudioPlayer(contentsOf: url)
        player?.numberOfLoops = -1
        let isPlaying = player?.play() ?? false
        AudioServicesPlaySystemSound(kSystemSoundID_Vibrate)
        // W tle iOS czasem nie pozwala zacząć dźwięku, więc zostaje powiadomienie.
        if !isPlaying { notify() }
        ending = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.length))
            if !Task.isCancelled { self?.stop() }
        }
    }

    func stop() {
        guard ending != nil else { return }
        ending?.cancel()
        ending = nil
        player?.stop()
        player = nil
        KeepAlive.remove(.finder)
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [Self.notification])
    }

    private func notify() {
        let content = UNMutableNotificationContent()
        content.title = "Tu jest iPhone"
        content.sound = UNNotificationSound(named: UNNotificationSoundName("dzwonek.wav"))
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: Self.notification, content: content, trigger: nil))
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
