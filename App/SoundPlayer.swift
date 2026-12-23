import AVFoundation

/// Dźwięki odtwarzane przez samą aplikację. Zwykle szanują tryb cichy i nie przerywają muzyki.
@MainActor
final class SoundPlayer {
    private var player: AVAudioPlayer?
    /// Pętla ciszy. Dopóki gra, iOS nie usypia aplikacji w tle.
    private var loop: AVAudioPlayer?

    func play(_ name: String) {
        guard let url = Bundle.main.url(forResource: name, withExtension: "wav") else { return }
        play(url)
    }

    func play(_ sound: EndSound, repeats: Int) {
        let name = sound.prepare(repeats: repeats)
        let library = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Sounds/\(name)")
        if repeats > 1, FileManager.default.fileExists(atPath: library.path) {
            play(library)
        } else {
            play(sound.rawValue)
        }
    }

    func stop() {
        player?.stop()
        player = nil
    }

    private func play(_ url: URL) {
        if loop == nil {
            try? AVAudioSession.sharedInstance().setCategory(.ambient)
            try? AVAudioSession.sharedInstance().setActive(true)
        }
        player = try? AVAudioPlayer(contentsOf: url)
        player?.play()
    }

    /// Wołać przy otwartej aplikacji: w tle iOS nie pozwala włączyć dźwięku.
    /// W tym trybie dźwięki słychać także przy wyciszonym telefonie.
    func keepAlive() {
        guard let url = Bundle.main.url(forResource: "silence", withExtension: "wav") else { return }
        try? AVAudioSession.sharedInstance().setCategory(.playback, options: .mixWithOthers)
        try? AVAudioSession.sharedInstance().setActive(true)
        if loop == nil {
            loop = try? AVAudioPlayer(contentsOf: url)
            loop?.numberOfLoops = -1
        }
        loop?.play()
    }

    func stopKeepingAlive() {
        loop?.stop()
        loop = nil
    }
}
