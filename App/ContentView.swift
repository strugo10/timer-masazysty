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
    @AppStorage("interval") private var interval = 10
    @AppStorage("intervalSound") private var intervalSound = false
    @AppStorage("endSignal") private var endSignal = EndSignal.gong
    @AppStorage("keepScreenOn") private var keepScreenOn = false

    private let presets = [15, 30, 60]

    private var intervals: [Int] {
        [1, 2, 5, 10, 15, 20, 30].filter { $0 < total && total / $0 <= MassageSession.maxSignals }
    }

    /// Zapamiętany odstęp może nie pasować do nowego czasu sesji.
    private var validInterval: Int { intervals.contains(interval) ? interval : 0 }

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
                        Button { total = minutes } label: {
                            Text("\(minutes) min")
                                .font(.headline)
                                .frame(maxWidth: .infinity, minHeight: 52)
                                .foregroundStyle(total == minutes ? Color.white : Color.primary)
                                .background(total == minutes ? Color(red: 0, green: 0.42, blue: 0.45) : Color(.tertiarySystemFill),
                                            in: RoundedRectangle(cornerRadius: 12))
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(total == minutes ? .isSelected : [])
                    }
                }
                Stepper("Własny czas: \(total) min", value: $total, in: 1...180)
            }
            Section {
                Picker("Sygnał co", selection: Binding(get: { validInterval }, set: { interval = $0 })) {
                    Text("Bez sygnałów").tag(0)
                    ForEach(intervals, id: \.self) { Text("\($0) min").tag($0) }
                }
                Toggle("Dźwięk oprócz wibracji", isOn: $intervalSound)
            } header: {
                Text("Sygnały w trakcie")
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
                     ? "Gong zabrzmi raz. W trybie cichym poczujesz tylko wibrację."
                     : "Alarm dzwoni do wyłączenia, także w trybie cichym.")
            }
            Section {
                Toggle("Nie wygaszaj ekranu", isOn: $keepScreenOn)
            }
        }
        .navigationTitle("Timer masażu")
        .safeAreaInset(edge: .bottom) {
            Button {
                Task {
                    await session.start(total: total, interval: validInterval, intervalSound: intervalSound,
                                        endSignal: endSignal, keepScreenOn: keepScreenOn)
                }
            } label: {
                Text("Rozpocznij \(total) min").font(.title2.bold()).frame(maxWidth: .infinity, minHeight: 60)
            }
            .buttonStyle(.borderedProminent)
            .tint(Color(red: 0, green: 0.42, blue: 0.45))
            .disabled(session.isStarting)
            .padding()
        }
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
