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
                speech.speak(utterance)
            }
        }
    }

    func stop() {
        pending?.cancel()
        speech.stopSpeaking(at: .immediate)
    }
}
