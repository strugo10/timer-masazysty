import CoreHaptics

/// Własne wzory wibracji. iOS pozwala na nie tylko przy otwartej aplikacji.
final class Haptics {
    private var engine: CHHapticEngine?

    /// Zero oznacza jedno krótkie, lekkie stuknięcie.
    func play(pulses: Int) {
        let light = pulses == 0
        play((0..<max(1, pulses)).map { index in
            Self.buzz(at: Double(index) * 0.7, duration: light ? 0.1 : 0.4, intensity: light ? 0.7 : 1, sharpness: 0.4)
        })
    }

    /// Test gestów, etap 1: jedno ostre stuknięcie.
    func playTurn() {
        play([CHHapticEvent(eventType: .hapticTransient, parameters: [
            CHHapticEventParameter(parameterID: .hapticIntensity, value: 1),
            CHHapticEventParameter(parameterID: .hapticSharpness, value: 1)
        ], relativeTime: 0)])
    }

    /// Test gestów: tyle lekkich stuknięć, ile palców leży na panelu.
    func playFingers(_ count: Int) {
        play((0..<count).map { index in
            CHHapticEvent(eventType: .hapticTransient, parameters: [
                CHHapticEventParameter(parameterID: .hapticIntensity, value: 0.7),
                CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.5)
            ], relativeTime: Double(index) * 0.12)
        })
    }

    /// Test gestów, etap 2: dwa miękkie drgnięcia.
    func playReturn() {
        play([0, 0.2].map { Self.buzz(at: $0, duration: 0.12, intensity: 0.9, sharpness: 0.1) })
    }

    /// Uruchamia silnik wcześniej, żeby pierwsza wibracja się nie spóźniła.
    func prepare() {
        play([])
    }

    private static func buzz(at time: Double, duration: Double, intensity: Float, sharpness: Float) -> CHHapticEvent {
        CHHapticEvent(eventType: .hapticContinuous, parameters: [
            CHHapticEventParameter(parameterID: .hapticIntensity, value: intensity),
            CHHapticEventParameter(parameterID: .hapticSharpness, value: sharpness)
        ], relativeTime: time, duration: duration)
    }

    private func play(_ events: [CHHapticEvent]) {
        guard CHHapticEngine.capabilitiesForHardware().supportsHaptics else { return }
        do {
            let engine = try self.engine ?? CHHapticEngine()
            self.engine = engine
            engine.isAutoShutdownEnabled = true
            // Bez tego silnik wibracji przejmuje dźwięk i potrafi zagłuszyć gong.
            engine.playsHapticsOnly = true
            try engine.start()
            guard !events.isEmpty else { return }
            let pattern = try CHHapticPattern(events: events, parameters: [])
            try engine.makePlayer(with: pattern).start(atTime: CHHapticTimeImmediate)
        } catch {
            engine = nil
        }
    }
}
