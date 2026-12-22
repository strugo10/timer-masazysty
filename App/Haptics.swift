import CoreHaptics

/// Własne wzory wibracji. iOS pozwala na nie tylko przy otwartej aplikacji.
final class Haptics {
    private var engine: CHHapticEngine?

    func play(taps: Int) {
        guard CHHapticEngine.capabilitiesForHardware().supportsHaptics else { return }
        do {
            let engine = try self.engine ?? CHHapticEngine()
            self.engine = engine
            engine.isAutoShutdownEnabled = true
            try engine.start()
            let events = (0..<taps).map { index in
                CHHapticEvent(
                    eventType: .hapticContinuous,
                    parameters: [
                        CHHapticEventParameter(parameterID: .hapticIntensity, value: 1),
                        CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.4)
                    ],
                    relativeTime: Double(index) * 0.7,
                    duration: 0.4)
            }
            let pattern = try CHHapticPattern(events: events, parameters: [])
            try engine.makePlayer(with: pattern).start(atTime: CHHapticTimeImmediate)
        } catch {
            engine = nil
        }
    }
}
