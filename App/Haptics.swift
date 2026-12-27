import CoreHaptics

/// Własne wzory wibracji. iOS pozwala na nie tylko przy otwartej aplikacji.
final class Haptics {
    private var engine: CHHapticEngine?

    /// Sygnał z długich i krótkich elementów, w tym samym rytmie co dźwięk.
    func play(_ marks: [SignalMark]) {
        var time = 0.0
        perform(marks.map { mark in
            defer { time += mark.length }
            return Self.buzz(at: time, duration: mark.buzz, intensity: mark == .minute ? 0.8 : 1, sharpness: 0.4)
        })
    }

    func play(_ mark: SignalMark) { play([mark]) }

    /// Finisz: trzy szybkie pary.
    func playFinish() {
        perform([0, 0.15, 0.6, 0.75, 1.2, 1.35].map { Self.buzz(at: $0, duration: 0.09, intensity: 1, sharpness: 0.6) })
    }

    /// Koniec: cztery mocne wibracje.
    func playEnd() {
        perform((0..<4).map { Self.buzz(at: Double($0) * 0.7, duration: 0.4, intensity: 1, sharpness: 0.4) })
    }

    /// Test gestów, etap 1: jedno ostre stuknięcie.
    func playTurn() {
        perform([CHHapticEvent(eventType: .hapticTransient, parameters: [
            CHHapticEventParameter(parameterID: .hapticIntensity, value: 1),
            CHHapticEventParameter(parameterID: .hapticSharpness, value: 1)
        ], relativeTime: 0)])
    }

    /// Test gestów: tyle lekkich stuknięć, ile palców leży na panelu.
    /// Pięć palców to stuknięcie i długa wibracja, bo pięć stuknięć łatwo pomylić z czterema.
    func playFingers(_ count: Int) {
        if count >= 5 {
            return perform([Self.buzz(at: 0, duration: 0.05, intensity: 0.7, sharpness: 0.5), Self.buzz(at: 0.12, duration: 0.35, intensity: 0.9, sharpness: 0.3)])
        }
        perform((0..<count).map { index in
            CHHapticEvent(eventType: .hapticTransient, parameters: [
                CHHapticEventParameter(parameterID: .hapticIntensity, value: 0.7),
                CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.5)
            ], relativeTime: Double(index) * 0.12)
        })
    }

    /// Test gestów, etap 2: dwa miękkie drgnięcia.
    func playReturn() {
        perform([0, 0.2].map { Self.buzz(at: $0, duration: 0.12, intensity: 0.9, sharpness: 0.1) })
    }

    /// Uruchamia silnik wcześniej, żeby pierwsza wibracja się nie spóźniła.
    func prepare() {
        perform([])
    }

    private static func buzz(at time: Double, duration: Double, intensity: Float, sharpness: Float) -> CHHapticEvent {
        CHHapticEvent(eventType: .hapticContinuous, parameters: [
            CHHapticEventParameter(parameterID: .hapticIntensity, value: intensity),
            CHHapticEventParameter(parameterID: .hapticSharpness, value: sharpness)
        ], relativeTime: time, duration: duration)
    }

    private func perform(_ events: [CHHapticEvent]) {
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
