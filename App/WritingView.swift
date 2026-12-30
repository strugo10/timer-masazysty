import SwiftUI

/// Czynności dla znaków pisanych palcem na panelu.
struct WritingView: View {
    @EnvironmentObject private var store: TimerStore
    @EnvironmentObject private var stopwatches: StopwatchStore
    @ObservedObject private var control = GestureControl.shared

    /// Wspólne czynności, a po nich każdy timer i stoper.
    private var options: [GestureTarget?] {
        let common: [GestureTarget.Item] = [.focused, .anyTimer, .anyStopwatch, .clock, .bandCare, .phone, .music]
        let timers = store.items.map { GestureTarget(item: .timer($0), action: .toggle) }
        let watches = stopwatches.items.map { GestureTarget(item: .stopwatch($0), action: .toggle) }
        return [nil] + (timers + watches + common.flatMap { item in item.actions.map { GestureTarget(item: item, action: $0) } }).map { Optional($0) }
    }

    var body: some View {
        List {
            Section {
                Button("Otwórz panel palców") { control.openPanel() }
                if !control.written.isEmpty { LabeledContent("Przypisane znaki", value: "\(control.written.count)") }
            } footer: {
                Text("Znak pisze się jednym palcem na panelu palców. Sekunda bez dotyku kończy znak i wykonuje jego czynność.")
            }
            section("Litery", .letters)
            section("Cyfry", .digits)
            section("Znaki", .symbols)
        }
        .navigationTitle("Znaki na panelu")
        .navigationBarTitleDisplayMode(.inline)
        .contextHelp(.writing)
    }

    private func section(_ title: String, _ kind: LetterRecognizer.Kind) -> some View {
        Section(title) {
            ForEach(kind.characters, id: \.self) { character in
                ChoiceRow(title: Self.title(character), options: options, selection: control.binding(character)) { target in
                    target.map { control.describe($0) } ?? "Brak"
                }
            }
        }
    }

    private static func title(_ character: Character) -> String {
        let name = LetterRecognizer.spoken(character)
        return name.prefix(1).uppercased() + name.dropFirst()
    }
}
