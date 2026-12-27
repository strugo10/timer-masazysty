import Accessibility
import AVFoundation
import UIKit

/// Komunikaty głosowe: przez VoiceOver, a gdy aplikacja jest w tle, przez syntezę mowy.
@MainActor
final class Speaker {
    private let speech = AVSpeechSynthesizer()
    private var pending: Task<Void, Never>?

    /// Przerwa pozwala wybrzmieć dźwiękowi, zanim odezwie się mowa.
    /// `always`: bez VoiceOvera mówi synteza, np. po geście.
    func say(_ message: String, after delay: Double = 0.2, always: Bool = false) {
        pending?.cancel()
        pending = Task {
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            if UIApplication.shared.applicationState == .active, UIAccessibility.isVoiceOverRunning || !always {
                var text = AttributedString(message)
                text.accessibilitySpeechAnnouncementPriority = .high
                AccessibilityNotification.Announcement(text).post()
            } else {
                // VoiceOver nie czyta komunikatów aplikacji, która jest w tle.
                speech.stopSpeaking(at: .immediate)
                let utterance = AVSpeechUtterance(string: message)
                utterance.voice = AVSpeechSynthesisVoice(language: "pl-PL")
                // 70 procent pełnej prędkości.
                utterance.rate = AVSpeechUtteranceMinimumSpeechRate
                    + 0.7 * (AVSpeechUtteranceMaximumSpeechRate - AVSpeechUtteranceMinimumSpeechRate)
                utterance.volume = Float(ClockSettings.current.speech) / 100
                speech.speak(utterance)
            }
        }
    }

    /// Mówi przez VoiceOver i czeka do końca wypowiedzi. Bez VoiceOvera czeka tylko chwilę, bo tekst jest na ekranie.
    func sayAndWait(_ message: String, unless isOver: () -> Bool = { false }) async {
        var finished = false
        let observer = NotificationCenter.default.addObserver(forName: UIAccessibility.announcementDidFinishNotification, object: nil, queue: .main) { note in
            // Poprzedni komunikat też może się właśnie skończyć.
            let text = note.userInfo?[UIAccessibility.announcementStringValueUserInfoKey]
            let spoken = (text as? NSAttributedString)?.string ?? text as? String
            if spoken == nil || spoken == message { finished = true }
        }
        defer { NotificationCenter.default.removeObserver(observer) }
        say(message, after: 0.5)
        guard UIAccessibility.isVoiceOverRunning else {
            try? await Task.sleep(for: .seconds(1))
            return
        }
        // Zapas na wolną mowę, gdyby iOS nie zgłosił końca.
        for _ in 0..<Int(40 + Double(message.count) * 0.6) where !finished && !Task.isCancelled && !isOver() {
            try? await Task.sleep(for: .milliseconds(200))
        }
        try? await Task.sleep(for: .milliseconds(300))
    }

    func stop() {
        pending?.cancel()
        speech.stopSpeaking(at: .immediate)
    }
}
