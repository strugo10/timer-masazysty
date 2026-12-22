import CoreHaptics

/// Własne wzory wibracji. iOS pozwala na nie tylko przy otwartej aplikacji.
final class Haptics {
    private var engine: CHHapticEngine?

    /// Zero oznacza jedno krótkie, lekkie stuknięcie.
    func play(pulses: Int) {
        guard CHHapticEngine.capabilitiesForHardware().supportsHaptics else { return }
        do {
            let engine = try self.engine ?? CHHapticEngine()
            self.engine = engine
            engine.isAutoShutdownEnabled = true
            // Bez tego silnik wibracji przejmuje dźwięk i potrafi zagłuszyć gong.
            engine.playsHapticsOnly = true
            try engine.start()
            let light = pulses == 0
            let events = (0..<max(1, pulses)).map { index in
                CHHapticEvent(
                    eventType: .hapticContinuous,
                    parameters: [
                        CHHapticEventParameter(parameterID: .hapticIntensity, value: light ? 0.7 : 1),
                        CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.4)
                    ],
                    relativeTime: Double(index) * 0.7,
                    duration: light ? 0.1 : 0.4)
            }
            let pattern = try CHHapticPattern(events: events, parameters: [])
            try engine.makePlayer(with: pattern).start(atTime: CHHapticTimeImmediate)
        } catch {
            engine = nil
        }
    }
}
