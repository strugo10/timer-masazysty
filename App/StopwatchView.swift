import SwiftUI

struct StopwatchSettings: View {
    @EnvironmentObject private var store: StopwatchStore
    let index: Int

    private var watch: Stopwatch { store[index] }

    var body: some View {
        Form {
            Section {
                NameField(title: "Nazwa", placeholder: "Stoper \(index + 1)", name: store.binding(index, \.name))
                ColorRow(color: Binding(get: { store.color(index) }, set: { store.binding(index, \.color).wrappedValue = $0 }))
                ChoiceRow(title: "Podawaj czas głosem", options: Stopwatch.everyOptions, selection: store.binding(index, \.every)) {
                    $0 == 0 ? "Nie" : $0 < 60 ? "Co \($0) sekund" : $0 == 60 ? "Co minutę" : "Co \($0 / 60) \($0 == 120 ? "minuty" : "minut")"
                }
                if watch.every > 0, BandSettings.current.mode == .direct {
                    Toggle("Wtedy też wibracja opaski", isOn: store.binding(index, \.onBand))
                }
            }
            GestureRows(item: .stopwatch(index))
            Section("Międzyczasy") {
                if watch.laps.isEmpty { Text("Brak") }
                ForEach(Array(zip(watch.laps, watch.lapLengths).enumerated()), id: \.offset) { number, lap in
                    LabeledContent("\(number + 1). \(Stopwatch.text(lap.1))", value: "razem \(Stopwatch.text(lap.0))")
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("\(number + 1), \(Stopwatch.spoken(lap.1)), razem \(Stopwatch.spoken(lap.0))")
                }
                if !watch.laps.isEmpty {
                    Button("Kopiuj") { UIPasteboard.general.string = store.report(index) }
                    ShareLink("Udostępnij", item: store.report(index))
                }
            }
        }
        .navigationTitle(store.title(index))
        .navigationBarTitleDisplayMode(.inline)
        .contextHelp(.stopwatch)
    }
}

/// Nazwa, która po wyczyszczeniu wraca do domyślnej.
struct NameField: View {
    let title: String
    let placeholder: String
    @Binding var name: String?

    var body: some View {
        LabeledContent(title) {
            TextField(placeholder, text: Binding(get: { name ?? "" }, set: { name = $0.isEmpty ? nil : String($0.prefix(40)) }))
                .multilineTextAlignment(.trailing)
                .submitLabel(.done)
                .accessibilityLabel(title)
        }
    }
}
