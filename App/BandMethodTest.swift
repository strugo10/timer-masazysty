import SwiftUI

/// Kolejne sposoby wywołania wibracji. Po każdej próbie użytkownik mówi, co poczuł, i z tego wynika ustawienie.
struct BandMethodTest: View {
    @ObservedObject private var link = BandLink.shared
    @Binding var method: BandMethod?
    let speaker: Speaker

    struct Step {
        let method: BandMethod
        let segments: [BandSegment]
        let name: String
    }

    enum Feeling: String, CaseIterable {
        case none = "Nic"
        case short = "Krótka wibracja"
        case long = "Długa lub powtarzana wibracja"
    }

    static let steps = [
        Step(method: .call, segments: [BandSegment(vibrate: true, ms: 3000)], name: "połączenie, 3 sekundy"),
        Step(method: .call, segments: [BandSegment(vibrate: true, ms: 600)], name: "połączenie, pół sekundy"),
        Step(method: .find, segments: [BandSegment(vibrate: true, ms: 3000)], name: "szukanie opaski, 3 sekundy"),
        Step(method: .find, segments: [BandSegment(vibrate: true, ms: 600)], name: "szukanie opaski, pół sekundy"),
        Step(method: .notification, segments: [BandSegment(vibrate: true, ms: 200)], name: "powiadomienie"),
        Step(method: .pattern, segments: (0..<3).flatMap { _ in
            [BandSegment(vibrate: true, ms: 1000), BandSegment(vibrate: false, ms: 500)]
        }, name: "własny wzór")
    ]

    @State private var step: Int?
    @State private var asking = false
    /// Czy pytanie zamknął któryś z przycisków, a nie gest.
    @State private var answered = false
    @State private var feelings: [Feeling] = []

    var body: some View {
        Section {
            Button(step.map { "Trwa próba \($0 + 1) z \(Self.steps.count)" } ?? "Wykryj sposób wibracji") { start() }
                .disabled(step != nil || link.state != .ready)
                .confirmationDialog("Co zrobiła opaska?", isPresented: $asking, titleVisibility: .visible) {
                    ForEach(Feeling.allCases, id: \.self) { feeling in
                        Button(feeling.rawValue) { answer(feeling) }
                    }
                    Button("Powtórz próbę") { repeatStep() }
                    Button("Przerwij test", role: .cancel) { stop() }
                }
                .onChange(of: asking) { _, shown in
                    if shown { answered = false } else { closed() }
                }
            ChoiceRow(title: "Sposób wibracji", options: BandMethod.allCases,
                      selection: Binding(get: { method ?? .pattern }, set: { method = $0 })) { $0.name }
        } footer: {
            Text("Test trwa około minuty i wymaga stanu „Połączona”. Opaska dostaje po kolei \(Self.steps.count) prób, a po każdej wybierasz, co było czuć. Na ekranie opaski może się na chwilę pojawić połączenie od „tiny timer”; nikt nie dzwoni. Tiny timer sam ustawi najlepszy sposób.")
        }
    }

    private func start() {
        feelings = []
        link.note("--- Test sposobów wibracji")
        link.askDevice()
        run(0)
    }

    private func run(_ index: Int) {
        step = index
        let current = Self.steps[index]
        speaker.say("Próba \(index + 1) z \(Self.steps.count), \(current.name)")
        Task {
            // Komunikat ma wybrzmieć przed wibracją.
            try? await Task.sleep(for: .seconds(3))
            guard step == index else { return }
            link.note("Próba \(index + 1): \(current.name)")
            link.test(current.segments, current.method)
            try? await Task.sleep(for: .milliseconds(current.segments.map(\.ms).reduce(0, +) + 1500))
            if step == index { asking = true }
        }
    }

    private func repeatStep() {
        answered = true
        guard let step else { return }
        run(step)
    }

    private func answer(_ feeling: Feeling) {
        answered = true
        guard let step else { return }
        link.note("Odpowiedź \(step + 1): \(feeling.rawValue)")
        feelings.append(feeling)
        if step + 1 < Self.steps.count { return run(step + 1) }
        self.step = nil
        let results = zip(Self.steps, feelings).filter { $1 != .none }.map(\.0.method).filter { $0 != .pattern || !link.patternRefused }
        guard let best = BandMethod.best(results) else {
            link.note("Wynik testu: żaden sposób nie działa")
            return speaker.say("Żaden sposób nie zadziałał. Skopiuj raport połączenia i wyślij go autorowi")
        }
        method = best
        link.note("Wynik testu: \(best.name)")
        speaker.say("Gotowe. Ustawiono sposób: \(best.name)")
    }

    /// Akcja przycisku może przyjść tuż po zamknięciu pytania.
    private func closed() {
        Task {
            try? await Task.sleep(for: .milliseconds(500))
            if !answered, step != nil { stop() }
        }
    }

    private func stop() {
        answered = true
        step = nil
        link.silence()
        link.note("Test przerwany")
    }
}
