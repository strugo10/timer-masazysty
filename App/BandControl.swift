import SwiftUI

/// Przyciski opaski sterują aplikacją. Działa tylko przy sterowaniu przez Bluetooth.
@MainActor
final class BandControl: ObservableObject {
    static let shared = BandControl()

    private static let key = "bandButtons"
    private static let pause = 1.0
    /// Na opasce wybiera się czynność, a nie konkretny timer, bo ekran jest mały.
    static let options: [GestureTarget?] = [
        nil, GestureTarget(item: .focused, action: .toggle), GestureTarget(item: .focused, action: .stop),
        GestureTarget(item: .focused, action: .tell), GestureTarget(item: .focused, action: .lap),
        GestureTarget(item: .clock, action: .tell), GestureTarget(item: .dictation, action: .dictate)
    ]

    @Published private(set) var targets: [String: GestureTarget] {
        didSet { if let data = try? JSONEncoder().encode(targets) { UserDefaults.standard.set(data, forKey: Self.key) } }
    }
    private let sounds = SoundPlayer()
    private var lastDone = Date.distantPast

    private init() {
        targets = UserDefaults.standard.data(forKey: Self.key).flatMap { try? JSONDecoder().decode([String: GestureTarget].self, from: $0) }
            ?? [BandButton.findPhone.rawValue: GestureTarget(item: .focused, action: .tell)]
    }

    func binding(_ button: BandButton) -> Binding<GestureTarget?> {
        Binding(get: { self.targets[button.rawValue] }, set: { self.targets[button.rawValue] = $0 })
    }

    /// Ekran muzyki na opasce potrzebuje odpowiedzi tylko wtedy, gdy jego przyciski coś robią.
    var usesMusic: Bool { [BandButton.play, .next, .previous].contains { targets[$0.rawValue] != nil } }

    /// Zwraca nazwę wykonanej czynności.
    @discardableResult
    func handle(_ event: BandEvent) -> String? {
        guard let button = BandButton(event), let target = targets[button.rawValue], !KeepAlive.recording,
              Date().timeIntervalSince(lastDone) > Self.pause else { return nil }
        lastDone = Date()
        sounds.play("etap2")
        GestureControl.shared.perform?(target)
        return target.name
    }
}

/// Wybór czynności dla przycisków opaski.
struct BandButtonRows: View {
    @ObservedObject private var control = BandControl.shared

    var body: some View {
        Section {
            ForEach(BandButton.allCases, id: \.self) { button in
                ChoiceRow(title: button.name, options: BandControl.options, selection: control.binding(button)) { $0?.name ?? "Brak" }
            }
        } header: {
            Text("Przyciski opaski sterują aplikacją")
        } footer: {
            Text("Czynność dotyczy timera, który trwa. Które przyciski działają na Twojej opasce, pokaże test.")
        }
    }
}
