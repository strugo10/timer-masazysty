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
    @AppStorage("mark5") private var mark5 = false
    @AppStorage("mark10") private var mark10 = true
    @AppStorage("mark15") private var mark15 = false
    @AppStorage("otherInterval") private var other = 0
    @AppStorage("intervalSound") private var intervalSound = false
    @AppStorage("endSignal") private var endSignal = EndSignal.gong
    @AppStorage("keepScreenOn") private var keepScreenOn = false

    @State private var choosingTime = false
    /// Argument uruchomienia pozwala zrobić zrzut tego ekranu w symulatorze.
    @State private var testingGestures = ProcessInfo.processInfo.arguments.contains("-testGestow")

    private let presets = [15, 30, 60]

    private var marks: [Int] {
        zip(SignalPlan.marks, [mark5, mark10, mark15]).filter { $1 && $0 < total }.map { $0.0 }
    }

    private var otherIntervals: [Int] {
        SignalPlan.otherIntervals.filter {
            $0 < total && SignalPlan.fits(SignalPlan.signals(total: total, marks: marks, other: $0))
        }
    }

    /// Zapamiętany odstęp może nie pasować do nowego czasu sesji.
    private var validOther: Int { otherIntervals.contains(other) ? other : 0 }

    private var signals: [Signal] {
        SignalPlan.signals(total: total, marks: marks, other: validOther)
    }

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
                markToggle(5, isOn: $mark5)
                markToggle(10, isOn: $mark10)
                markToggle(15, isOn: $mark15)
                Picker("Inny odstęp", selection: Binding(get: { validOther }, set: { other = $0 })) {
                    Text("Brak").tag(0)
                    ForEach(otherIntervals, id: \.self) { Text("\($0) min").tag($0) }
                }
                Toggle("Dźwięk oprócz wibracji", isOn: $intervalSound)
            } header: {
                Text("Sygnały w trakcie")
            } footer: {
                Text("Każda wibracja to 5 minut. Możesz włączyć kilka odstępów, a gdy się pokryją, poczujesz dłuższy. Koniec z gongiem to 4 wibracje."
                     + (SignalPlan.fitsAllPulses(signals) ? "" : " Przy tak długiej sesji i zablokowanym ekranie ostatnie sygnały mogą mieć tylko jedną wibrację."))
            }
            Section {
                Picker("Na koniec", selection: $endSignal) {
                    Text("Łagodny gong").tag(EndSignal.gong)
                    Text("Alarm").tag(EndSignal.alarm)
                }
            } header: {
                Text("Koniec sesji")
            } footer: {
                Text(endSignal == .gong
                     ? "Gong zabrzmi raz. W trybie cichym poczujesz tylko wibracje."
                     : "Alarm dzwoni do wyłączenia, także w trybie cichym.")
            }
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
                                        endSignal: endSignal, keepScreenOn: keepScreenOn)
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

    private func markToggle(_ minutes: Int, isOn: Binding<Bool>) -> some View {
        let pulses = minutes / 5
        return Toggle(isOn: isOn) {
            Text("Co \(minutes) min")
            Text(minutes < total ? (pulses == 1 ? "1 wibracja" : "\(pulses) wibracje") : "Sesja jest za krótka")
        }
        .disabled(minutes >= total)
        .onChange(of: isOn.wrappedValue) { _, on in
            if on { session.preview(pulses: pulses) }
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
