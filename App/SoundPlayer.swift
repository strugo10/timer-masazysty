import AVFoundation

/// Dźwięki przy otwartej aplikacji. Kategoria ambient szanuje tryb cichy
/// i nie przerywa muzyki.
final class SoundPlayer {
    private var player: AVAudioPlayer?

    func play(_ name: String) {
        guard let url = Bundle.main.url(forResource: name, withExtension: "wav") else { return }
        try? AVAudioSession.sharedInstance().setCategory(.ambient)
        try? AVAudioSession.sharedInstance().setActive(true)
        player = try? AVAudioPlayer(contentsOf: url)
        player?.play()
    }
}
