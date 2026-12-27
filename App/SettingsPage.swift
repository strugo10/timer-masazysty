import SwiftUI

/// Ustawienia jednego timera.
struct SettingsPage: View {
    @EnvironmentObject private var store: TimerStore
    @EnvironmentObject private var session: MassageSession
    let index: Int
    @State private var choosingTime = false
    @AppStorage(Appearance.key) private var appearance = Appearance.dark
    @AppStorage(ProgressDirection.key) private var direction = ProgressDirection.down

    private static let names = ["pierwszy", "drugi", "trzeci"]
    private static let namesOf = ["pierwszego", "drugiego", "trzeciego"]

    /// Koniec to albo jeden z dźwięków, albo alarm systemowy.
    private enum End: Hashable { case sound(EndSound), alarm }

    private var preset: TimerPreset { store.presets[index] }

    var body: some View {
        Form {
            Section {
                if index != TimerPreset.dictated {
                    NameField(title: "Nazwa", placeholder: "Bez nazwy", name: binding(\.name))
                }
                time
                ColorRow(color: Binding(get: { store.color(index) }, set: { store.presets[index].color = $0 }))
                ChoiceRow(title: "Wygląd", options: TileStyle.allCases,
                          selection: Binding(get: { store.style(index) }, set: { store.presets[index].style = $0 })) { $0.name }
                if store.style(index) == .block, index != TimerPreset.dictated {
                    ChoiceRow(title: "Postęp koloru we wszystkich prostokątach", options: ProgressDirection.allCases, selection: $direction) { $0.name }
                }
                ForEach(0..<3) { interval($0) }
                ChoiceRow(title: "Znaczenie sygnałów", options: SignalSystem.allCases, selection: binding(\.system),
                          hint: preset.system.explanation) { $0.name }
            } footer: {
                Text(preset.system.explanation).accessibilityHidden(true)
            }
            Section {
                ChoiceRow(title: "Finisz", options: TimerPreset.finishPercents, selection: binding(\.finishPercent),
                          hint: "Ostrzega, że zbliża się koniec") {
                    preset.finishText(percent: $0)
                }
                if preset.finishPercent > 0 {
                    ChoiceRow(title: "Dźwięk finiszu", options: EndSound.allCases,
                              selection: binding(\.finishSound) { session.preview($0, repeats: 1, after: 1.2) },
                              hint: "Stuknij dwukrotnie, aby posłuchać",
                              activate: { session.preview(preset.finishSound, repeats: 1, after: 0) }) { $0.name }
                }
                ChoiceRow(title: "Dźwięk końca", options: EndSound.allCases.map { End.sound($0) } + [End.alarm], selection: end,
                          hint: "Stuknij dwukrotnie, aby posłuchać",
                          activate: { if !preset.endsWithAlarm { session.preview(preset.endSound, repeats: repeats, after: 0) } }) {
                    switch $0 {
                    case .sound(let sound): sound.name
                    case .alarm: "Alarm systemowy, dzwoni do wyłączenia"
                    }
                }
                if !preset.endsWithAlarm {
                    ChoiceRow(title: "Powtórzenia końca", options: Array(1...preset.endSound.maxRepeats),
                              selection: Binding(get: { repeats }, set: { store.presets[index].endRepeats = $0 })) {
                        $0 == 1 ? "1 raz" : "\($0) razy"
                    }
                }
                Toggle("Nie wygaszaj ekranu", isOn: binding(\.keepScreenOn))
            }
            Section("Cała aplikacja") {
                ChoiceRow(title: "Kolory aplikacji", options: Appearance.allCases, selection: $appearance) { $0.name }
            }
            GestureRows(item: .timer(index))
            if index == TimerPreset.dictated { GestureRows(item: .dictation) }
        }
        .navigationTitle(store.title(index))
        .navigationBarTitleDisplayMode(.inline)
        .contextHelp(.timer)
        .sheet(isPresented: $choosingTime) {
            TimePickerView(total: preset.totalSeconds) { store.presets[index].setTime($0) }
        }
    }

    private var repeats: Int { min(preset.endRepeats, preset.endSound.maxRepeats) }

    /// Machnięcie zmienia czas o 5 minut, a podwójne stuknięcie otwiera pokrętła z dokładnością do minuty.
    private var time: some View {
        Button { choosingTime = true } label: {
            HStack {
                Text("Czas").foregroundStyle(Color.primary)
                Spacer()
                Text(preset.text).foregroundStyle(Color.secondary)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Czas")
        .accessibilityValue(preset.spoken)
        .accessibilityHint("Stuknij dwukrotnie, aby ustawić godziny, minuty i sekundy")
        .accessibilityAction { choosingTime = true }
        .accessibilityAdjustableAction { direction in
            let minutes = preset.minutes, seconds = preset.totalSeconds
            switch direction {
            case .increment: store.presets[index].setTime(min(TimerPreset.longest / 5 * 5, (minutes / 5 + 1) * 5) * 60)
            // Poniżej pięciu minut co minutę, bo skok do pięciu wydłużałby krótki timer.
            case .decrement:
                let part = seconds > 300 ? 300 : 60
                if seconds > 60 { store.presets[index].setTime((seconds - 1) / part * part) }
            @unknown default: break
            }
        }
    }

    @ViewBuilder private func interval(_ slot: Int) -> some View {
        let current = preset.validIntervals[slot]
        ChoiceRow(title: "Interwał \(Self.names[slot])", options: preset.intervalOptions(slot),
                  selection: Binding(get: { current.minutes }, set: {
                      store.presets[index].intervals[slot].minutes = $0
                      if $0 > 0 { session.preview(marks($0), sound: .none, after: 0.5) }
                  })) { $0 == 0 ? "Brak" : "Co \($0) min" }
        if current.minutes > 0 {
            ChoiceRow(title: "Dźwięk interwału \(Self.namesOf[slot])", options: SignalSound.allCases,
                      selection: Binding(get: { current.sound }, set: {
                          store.presets[index].intervals[slot].sound = $0
                          session.preview(marks(current.minutes), sound: $0, after: 1)
                      }),
                      hint: "Stuknij dwukrotnie, aby posłuchać",
                      activate: { session.preview(marks(current.minutes), sound: current.sound, after: 0) }) { $0.name }
        }
    }

    /// Pierwszy sygnał danego interwału.
    private func marks(_ minutes: Int) -> [SignalMark] {
        preset.system == .elapsed ? SignalPlan.elapsed(minutes) : SignalPlan.interval(minutes)
    }

    private var end: Binding<End> {
        Binding(get: { preset.endsWithAlarm ? .alarm : .sound(preset.endSound) }, set: { choice in
            switch choice {
            case .alarm:
                store.presets[index].endsWithAlarm = true
            case .sound(let sound):
                store.presets[index].endsWithAlarm = false
                store.presets[index].endSound = sound
                session.preview(sound, repeats: 1, after: 1.2)
            }
        })
    }

    private func binding<Value>(_ path: WritableKeyPath<TimerPreset, Value>,
                                changed: @escaping (Value) -> Void = { _ in }) -> Binding<Value> {
        Binding(get: { store.presets[index][keyPath: path] }, set: {
            store.presets[index][keyPath: path] = $0
            changed($0)
        })
    }
}
