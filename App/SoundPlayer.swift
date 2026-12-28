import AVFoundation
import UIKit

/// Cicha pętla dźwięku. Dopóki gra, iOS nie usypia aplikacji w tle i czujniki działają.
/// Trwa, póki choć jedna funkcja jej potrzebuje.
@MainActor
enum KeepAlive {
    enum Reason { case test, diagnostics, band, clock, stopwatch, gestures, wave, finder }

    /// Pomiar wibracji używa mikrofonu, więc nie wolno mu zmienić ustawień dźwięku.
    static var recording = false

    private static var reasons: Set<Reason> = []
    private static var loop: AVAudioPlayer?
    private static var watching = false
    private static var retry: Task<Void, Never>?

    static var isOn: Bool { !reasons.isEmpty }

    /// Wołać przy otwartej aplikacji: w tle iOS nie pozwala włączyć dźwięku od zera.
    static func add(_ reason: Reason) {
        reasons.insert(reason)
        watch()
        _ = resume()
    }

    static func remove(_ reason: Reason) {
        reasons.remove(reason)
        guard reasons.isEmpty else { return }
        retry?.cancel()
        loop?.stop()
        loop = nil
    }

    /// Wznawia pętlę, jeśli coś ją zatrzymało.
    @discardableResult
    static func resume() -> Bool {
        guard isOn else { return true }
        if loop?.isPlaying == true { return true }
        if !recording {
            let audio = AVAudioSession.sharedInstance()
            try? audio.setCategory(.playback, options: .mixWithOthers)
            try? audio.setActive(true)
        }
        guard let url = Bundle.main.url(forResource: "silence", withExtension: "wav") else { return false }
        loop = try? AVAudioPlayer(contentsOf: url)
        loop?.numberOfLoops = -1
        return loop?.play() ?? false
    }

    /// Przywraca dźwięk dla zegara i innych funkcji działających w tle, gdy skończy się nagrywanie albo test opaski.
    static func restoreAudio() {
        let audio = AVAudioSession.sharedInstance()
        if isOn {
            try? audio.setCategory(.playback, mode: .default, options: .mixWithOthers)
            try? audio.setActive(true)
            resume()
        } else {
            try? audio.setCategory(.ambient, mode: .default)
        }
    }

    private static func watch() {
        guard !watching else { return }
        watching = true
        for name in [AVAudioSession.interruptionNotification, AVAudioSession.routeChangeNotification,
                     AVAudioSession.mediaServicesWereResetNotification] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { recover() }
            }
        }
    }

    /// Po rozmowie, alarmie czy Siri próbuje do skutku, zanim iOS uśpi aplikację.
    private static func recover() {
        guard isOn else { return }
        retry?.cancel()
        let task = UIApplication.shared.beginBackgroundTask(expirationHandler: nil)
        retry = Task {
            for _ in 0..<12 {
                if Task.isCancelled || resume() { break }
                try? await Task.sleep(for: .seconds(2))
            }
            UIApplication.shared.endBackgroundTask(task)
        }
    }
}

/// Blokada wygaszania ekranu, niezależna dla timera i testu gestów.
@MainActor
enum ScreenAwake {
    enum Reason { case session, test, measure, bandInput }

    private static var reasons: Set<Reason> = []

    static func set(_ reason: Reason, _ on: Bool) {
        if on { reasons.insert(reason) } else { reasons.remove(reason) }
        UIApplication.shared.isIdleTimerDisabled = !reasons.isEmpty
    }
}

/// Dźwięki odtwarzane przez samą aplikację. Zwykle szanują tryb cichy i nie przerywają muzyki.
/// Timer i gesty mają osobne odtwarzacze, więc sobie nie przerywają.
@MainActor
final class SoundPlayer {
    private var player: AVAudioPlayer?

    func play(_ name: String) {
        guard let url = Bundle.main.url(forResource: name, withExtension: "wav") else { return }
        play(url)
    }

    /// Odtwarza plik o nazwie używanej przez powiadomienia: utworzony przez aplikację albo z jej zasobów.
    /// Zwraca długość dźwięku w sekundach.
    @discardableResult
    func play(file name: String, volume: Float = 1) -> Double {
        let created = SoundFolder.url.appendingPathComponent(name)
        if FileManager.default.fileExists(atPath: created.path) {
            play(created, volume: volume)
        } else if let url = Bundle.main.url(forResource: (name as NSString).deletingPathExtension, withExtension: "wav") {
            play(url, volume: volume)
        }
        return player?.isPlaying == true ? player?.duration ?? 0 : 0
    }

    func stop() {
        player?.stop()
        player = nil
    }

    private func play(_ url: URL, volume: Float = 1) {
        if !KeepAlive.isOn, !KeepAlive.recording {
            try? AVAudioSession.sharedInstance().setCategory(.ambient)
            try? AVAudioSession.sharedInstance().setActive(true)
        }
        player = try? AVAudioPlayer(contentsOf: url)
        player?.volume = volume
        player?.play()
    }
}
