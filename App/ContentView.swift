import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var session: MassageSession

    var body: some View {
        NavigationStack {
            if let start = session.startDate, let end = session.endDate {
                RunningView(start: start, end: end)
            } else {
                SetupView()
            }
        }
        .tint(.teal)
    }
}

struct SetupView: View {
    @EnvironmentObject private var session: MassageSession
    @AppStorage("total") private var total = 30
    @AppStorage("interval1") private var interval1 = 10
    @AppStorage("interval2") private var interval2 = 0
    @AppStorage("interval3") private var interval3 = 0
    @AppStorage("intervalSound") private var intervalSound = false
    @AppStorage("endSignal") private var endSignal = EndSignal.gong
    @AppStorage("endSound") private var endSound = EndSound.gong
    @AppStorage("endRepeats") private var endRepeats = 1
    @AppStorage("keepScreenOn") private var keepScreenOn = false

    @State private var choosingTime = false
    /// Argument uruchomienia pozwala zrobić zrzut tego ekranu w symulatorze.
    @State private var testingGestures = ProcessInfo.processInfo.arguments.contains("-testGestow")

    private let presets = [15, 30, 60]

    /// Zapamiętany interwał może nie pasować do nowego czasu sesji, wtedy liczy się jak brak.
    private var intervals: [Int] { SignalPlan.valid([interval1, interval2, interval3], total: total) }

    private var signals: [Signal] { SignalPlan.signals(total: total, intervals: intervals) }

    private var repeats: Int { min(endRepeats, endSound.maxRepeats) }

    var body: some View {
        Form {
            if session.justFinished {
                Section { Label("Sesja zakończona", systemImage: "checkmark.circle.fill") }
            }
            if let warning = session.warning {
                Section { WarningView(text: warning) }
            }
            Section("Czas sesji") {
                HStack(spacing: 12) {
                    ForEach(presets, id: \.self) { minutes in
                        TimeButton(title: "\(minutes) min", selected: total == minutes) { total = minutes }
                    }
                }
                TimeButton(title: presets.contains(total) ? "Własny czas" : "Własny czas: \(durationText(total))",
                           selected: !presets.contains(total)) { choosingTime = true }
            }
            Section {
                intervalRow("Interwał", index: 0, stored: $interval1)
                intervalRow("Drugi interwał", index: 1, stored: $interval2)
                intervalRow("Trzeci interwał", index: 2, stored: $interval3)
                Toggle("Dźwięk oprócz wibracji", isOn: $intervalSound)
            } header: {
                Text("Sygnały w trakcie")
            } footer: {
                Text("Każda wibracja to 5 minut. Możesz ustawić do trzech interwałów, a gdy się pokryją, poczujesz dłuższy. Koniec to 4 wibracje."
                     + (SignalPlan.fitsAllPulses(signals) ? "" : " Przy tak długiej sesji i zablokowanym ekranie ostatnie sygnały mogą mieć tylko jedną wibrację."))
            }
            Section {
                ChoiceRow(title: "Na koniec", options: [EndSignal.gong, .alarm], selection: $endSignal) {
                    $0 == .gong ? "Wybrany dźwięk" : "Alarm systemowy"
                }
                if endSignal == .gong {
                    ChoiceRow(title: "Dźwięk", options: EndSound.allCases, selection: $endSound) { $0.name }
                    ChoiceRow(title: "Powtórzenia", options: Array(1...endSound.maxRepeats),
                              selection: Binding(get: { repeats }, set: { endRepeats = $0 })) {
                        $0 == 1 ? "1 raz" : "\($0) razy"
                    }
                    Button("Posłuchaj") { session.preview(endSound, repeats: repeats) }
                }
            } header: {
                Text("Koniec sesji")
            } footer: {
                Text(endSignal == .gong
                     ? "W trybie cichym poczujesz tylko wibracje."
                     : "Alarm dzwoni do wyłączenia, także w trybie cichym. Ma dźwięk systemowy.")
            }
            .onChange(of: endSound) { session.preview(endSound, repeats: 1, after: 1.2) }
            Section {
                Toggle("Nie wygaszaj ekranu", isOn: $keepScreenOn)
            }
            Section {
                Button("Test gestów") { testingGestures = true }
            }
        }
        .navigationTitle("Timer masażu")
        .navigationDestination(isPresented: $testingGestures) { GestureTestView() }
        .safeAreaInset(edge: .bottom) {
            Button {
                Task {
                    await session.start(total: total, signals: signals, intervalSound: intervalSound,
                                        endSignal: endSignal, endSound: endSound, endRepeats: repeats,
                                        keepScreenOn: keepScreenOn)
                }
            } label: {
                Text("Rozpocznij \(durationText(total))").font(.title2.bold()).frame(maxWidth: .infinity, minHeight: 60)
            }
            .buttonStyle(.borderedProminent)
            .tint(Color(red: 0, green: 0.42, blue: 0.45))
            .disabled(session.isStarting)
            .padding()
        }
        .sheet(isPresented: $choosingTime) {
            TimePickerView(total: total) { total = $0 }
        }
    }

    private func intervalRow(_ title: String, index: Int, stored: Binding<Int>) -> some View {
        let current = intervals
        // Tylko interwały, które pasują do czasu sesji i do pozostałych pozycji.
        let options = [0] + SignalPlan.intervals.filter { option in
            var changed = current
            changed[index] = option
            return SignalPlan.valid(changed, total: total) == changed
        }
        return ChoiceRow(title: title, options: options,
                         selection: Binding(get: { current[index] }, set: { value in
                             stored.wrappedValue = value
                             if value > 0 { session.preview(pulses: SignalPlan.pulses(value)) }
                         })) { minutes in
            switch SignalPlan.pulses(minutes) {
            case _ where minutes == 0: "Brak"
            case 0: "Co \(minutes) min, stuknięcie"
            case 1: "Co \(minutes) min, 1 wibracja"
            case let pulses: "Co \(minutes) min, \(pulses) wibracje"
            }
        }
    }
}

func durationText(_ total: Int) -> String {
    let hours = total / 60, minutes = total % 60
    if hours == 0 || total == 60 { return "\(total) min" }
    return minutes == 0 ? "\(hours) godz." : "\(hours) godz. \(minutes) min"
}

struct TimeButton: View {
    let title: String
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.headline)
                .frame(maxWidth: .infinity, minHeight: 52)
                .foregroundStyle(selected ? Color.white : Color.primary)
                .background(selected ? Color(red: 0, green: 0.42, blue: 0.45) : Color(.tertiarySystemFill),
                            in: RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Wybór własnego czasu: pokrętła godzin i minut, zmiana dopiero po zatwierdzeniu.
struct TimePickerView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var hours: Int
    @State private var minutes: Int
    private let onConfirm: (Int) -> Void

    init(total: Int, onConfirm: @escaping (Int) -> Void) {
        _hours = State(initialValue: min(3, total / 60))
        _minutes = State(initialValue: total % 60)
        self.onConfirm = onConfirm
    }

    var body: some View {
        NavigationStack {
            VStack {
                HStack(spacing: 0) {
                    wheel("Godziny", unit: "godz.", range: 0..<4, selection: $hours)
                    wheel("Minuty", unit: "min", range: 0..<60, selection: $minutes)
                }
                Button {
                    onConfirm(hours * 60 + minutes)
                    dismiss()
                } label: {
                    Text("Zatwierdź").font(.title2.bold()).frame(maxWidth: .infinity, minHeight: 60)
                }
                .buttonStyle(.borderedProminent)
                .tint(Color(red: 0, green: 0.42, blue: 0.45))
                .disabled(hours == 0 && minutes == 0)
            }
            .padding()
            .navigationTitle("Własny czas")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Anuluj") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func wheel(_ title: String, unit: String, range: Range<Int>, selection: Binding<Int>) -> some View {
        Picker(title, selection: selection) {
            ForEach(range, id: \.self) { Text("\($0) \(unit)").tag($0) }
        }
        .pickerStyle(.wheel)
        .accessibilityLabel(title)
        .frame(maxWidth: .infinity)
        .clipped()
    }
}

struct RunningView: View {
    @EnvironmentObject private var session: MassageSession
    let start: Date
    let end: Date
    @State private var confirmStop = false

    var body: some View {
        VStack(spacing: 28) {
            if let warning = session.warning { WarningView(text: warning) }
            Spacer()
            TimelineView(.periodic(from: start, by: 1)) { context in
                let left = max(0, Int(end.timeIntervalSince(context.date).rounded(.up)))
                VStack(spacing: 24) {
                    Text(String(format: "%d:%02d", left / 60, left % 60))
                        .font(.system(size: 88, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .minimumScaleFactor(0.5)
                        .lineLimit(1)
                    ProgressView(value: min(1, max(0, 1 - Double(left) / end.timeIntervalSince(start))))
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Pozostało")
                .accessibilityValue("\(left / 60) min \(left % 60) s")
                .accessibilityAddTraits(.updatesFrequently)
            }
            Text("Koniec o \(end.formatted(date: .omitted, time: .shortened))")
                .font(.title3)
            Spacer()
            Button(role: .destructive) { confirmStop = true } label: {
                Text("Zakończ").font(.title2.bold()).frame(maxWidth: .infinity, minHeight: 60)
            }
            .buttonStyle(.bordered)
            .confirmationDialog("Zakończyć sesję przed czasem?", isPresented: $confirmStop, titleVisibility: .visible) {
                Button("Zakończ sesję", role: .destructive) { session.stop() }
                Button("Wróć", role: .cancel) {}
            }
        }
        .padding()
        .navigationTitle("Sesja trwa")
    }
}

struct WarningView: View {
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(text, systemImage: "exclamationmark.triangle")
            if let url = URL(string: UIApplication.openSettingsURLString) {
                Link("Otwórz Ustawienia", destination: url)
            }
        }
    }
}
