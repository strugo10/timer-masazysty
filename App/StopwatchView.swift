import SwiftUI

/// Ekran trzech stoperów.
struct StopwatchPage: View {
    @EnvironmentObject private var stopwatches: StopwatchStore
    let settings: (Int) -> Void

    var body: some View {
        VStack(spacing: 12) {
            ForEach(0..<Stopwatch.count, id: \.self) { index in
                StopwatchButton(index: index, settings: { settings(index) })
            }
        }
        .padding()
    }
}

/// Stuknięcie uruchamia i zatrzymuje, a reszta jest w czynnościach albo pod przytrzymaniem.
private struct StopwatchButton: View {
    @EnvironmentObject private var store: StopwatchStore
    @EnvironmentObject private var commands: Commands
    let index: Int
    let settings: () -> Void

    private var watch: Stopwatch { store.watches[index] }

    var body: some View {
        TimelineView(.periodic(from: .now, by: watch.isRunning ? 0.1 : 3600)) { context in
            let time = watch.time(at: max(context.date, .now))
            TimerTile(color: store.color(index), progress: nil, isActive: watch.isRunning) {
                VStack(spacing: 4) {
                    Label(store.title(index), systemImage: "stopwatch").font(.title3.bold()).lineLimit(1)
                    Text(Stopwatch.text(time)).font(.system(size: 54, weight: .bold, design: .rounded)).monospacedDigit()
                        .minimumScaleFactor(0.4).lineLimit(1)
                    HStack {
                        Text(watch.isRunning ? "Biegnie" : watch.isEmpty ? "Start" : "Zatrzymany")
                        if !watch.laps.isEmpty { Text("Międzyczasy: \(watch.laps.count)") }
                    }
                    .font(.title3.bold())
                }
            }
        }
        .accessibilityHidden(true)
        .overlay { element }
    }

    private var element: some View {
        let store = store, commands = commands, index = index
        return LiveElement(
            label: { store.title(index) },
            value: { Self.value(store.watches[index]) },
            hint: watch.isRunning ? "Stuknij dwukrotnie, aby zatrzymać" : "Stuknij dwukrotnie, aby uruchomić",
            actions: actions, activate: { store.toggle(index) },
            onFocus: { commands.focused = .stopwatch(index) }, timeState: "\(watch.isRunning) \(watch.elapsed) \(watch.laps.count)")
    }

    private static func value(_ watch: Stopwatch) -> String {
        let time = watch.time(at: Date()), laps = watch.laps.isEmpty ? "" : ", międzyczasy: \(watch.laps.count)"
        return watch.isRunning ? "biegnie, \(spokenTime(Int(time)))\(laps)" : watch.isEmpty ? "wyzerowany" : "zatrzymany, \(Stopwatch.spoken(time))\(laps)"
    }

    private var actions: [TileAction] {
        let store = store, index = index
        var list = [TileAction(watch.isRunning ? "Zatrzymaj" : watch.isEmpty ? "Uruchom" : "Wznów") { store.toggle(index) }]
        if watch.isRunning {
            list.append(TileAction("Międzyczas") { store.lap(index) })
            list.append(TileAction("Podaj czas") { store.tell(index) })
        }
        if !watch.isEmpty { list.append(TileAction("Wyzeruj") { store.reset(index) }) }
        if watch.past != nil, watch.isEmpty { list.append(TileAction("Cofnij wyzerowanie") { store.undoReset(index) }) }
        list.append(TileAction("Ustawienia i międzyczasy", settings))
        return list
    }
}

struct StopwatchSettings: View {
    @EnvironmentObject private var store: StopwatchStore
    let index: Int

    private var watch: Stopwatch { store.watches[index] }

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
