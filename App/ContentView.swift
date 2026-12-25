import SwiftUI

/// Strony obok siebie: ekran główny jest ostatni, a ustawienia timerów leżą na lewo od niego.
/// Dzięki temu przesunięcie trzema palcami w prawo prowadzi do pierwszego timera, potem do kolejnych.
struct ContentView: View {
    @EnvironmentObject private var store: TimerStore
    @EnvironmentObject private var session: MassageSession
    private static let main = TimerPreset.count

    @State private var page = ContentView.main
    @State private var showingGestures: Bool
    @State private var testingGestures: Bool
    @State private var showingBand: Bool
    @State private var showingAdvanced: Bool
    @State private var showingMeasure: Bool
    @State private var showingClock: Bool
    /// Pozycja z czasem na stronie ustawień.
    @AccessibilityFocusState private var settingsFocus: Int?
    @AccessibilityFocusState private var timerFocus: Int?
    @State private var speaker = Speaker()

    init() {
        // Argumenty uruchomienia pozwalają zrobić zrzuty ekranów w symulatorze.
        let arguments = ProcessInfo.processInfo.arguments
        _showingGestures = State(initialValue: arguments.contains("-diagnostyka"))
        _testingGestures = State(initialValue: arguments.contains("-testGestow"))
        _showingBand = State(initialValue: arguments.contains("-opaska"))
        _showingAdvanced = State(initialValue: arguments.contains("-zaawansowane"))
        _showingMeasure = State(initialValue: arguments.contains("-pomiar"))
        _showingClock = State(initialValue: arguments.contains("-zegar"))
        if arguments.contains("-ustawienia") { _page = State(initialValue: 1) }
    }

    var body: some View {
        NavigationStack {
            TabView(selection: $page) {
                ForEach((0..<TimerPreset.count).reversed(), id: \.self) { index in
                    SettingsPage(index: index, focus: $settingsFocus)
                        .accessibilityAction(.escape) { page = Self.main }
                        .tag(index)
                }
                MainPage(page: $page, clock: { showingClock = true }, focus: $timerFocus).tag(Self.main)
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .navigationTitle(page == Self.main ? "tiny timer" : durationText(store.presets[page].minutes))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if page == Self.main {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Opaska") { showingBand = true }
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Gesty") { showingGestures = true }
                    }
                } else {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Wstecz") { page = Self.main }
                    }
                }
            }
            .contextHelp(page == Self.main ? .main : .timer)
            .navigationDestination(isPresented: $showingGestures) { GestureMonitorView() }
            .navigationDestination(isPresented: $showingBand) { BandView() }
            .navigationDestination(isPresented: $showingAdvanced) { BandAdvancedView() }
            .navigationDestination(isPresented: $showingClock) { ClockView() }
            .navigationDestination(isPresented: $showingMeasure) { BandMeasureView() }
            .navigationDestination(isPresented: Binding(get: { session.testRequest != nil }, set: { if !$0 { session.testRequest = nil } })) {
                BandMeasureView(startsTest: true)
            }
            .navigationDestination(isPresented: $testingGestures) { GestureTestView() }
            .onChange(of: page) { old, new in pageChanged(from: old, to: new) }
        }
        .accessibilityAction(.magicTap) {
            Task { await session.toggle(store.presets[store.selected], index: store.selected) }
        }
    }

    /// Przenosi fokus VoiceOvera na czas timera, który wtedy sam się odczyta.
    private func pageChanged(from old: Int, to new: Int) {
        Task {
            try? await Task.sleep(for: .milliseconds(600))
            guard page == new else { return }
            if new == Self.main { timerFocus = old } else { settingsFocus = new }
            guard new != Self.main else { return }
            try? await Task.sleep(for: .milliseconds(600))
            // Gdy fokus się nie przeniósł, czas podaje komunikat.
            if page == new, settingsFocus != new {
                speaker.say("Ustawienia, \(spokenDuration(store.presets[new].minutes))", after: 0)
            }
        }
    }
}

struct MainPage: View {
    @EnvironmentObject private var store: TimerStore
    @EnvironmentObject private var session: MassageSession
    @Binding var page: Int
    let clock: () -> Void
    var focus: AccessibilityFocusState<Int?>.Binding
    @State private var confirmStop = false
    /// Timer, który ma zastąpić trwającą sesję.
    @State private var replacement: Int?

    var body: some View {
        VStack(spacing: 12) {
            if let warning = session.warning { WarningView(text: warning) }
            if session.testSpeed > 1 {
                Button("Zegar testowy, \(speedText(session.testSpeed)). Wyłącz") { session.testSpeed = 1 }
                    .buttonStyle(.bordered)
            }
            ForEach(0..<TimerPreset.count, id: \.self) { index in
                TimerButton(index: index, start: { start(index) }, stop: { confirmStop = true }, settings: { page = index })
                    .accessibilityFocused(focus, equals: index)
            }
            // Sesję zaczyna czynność timera albo stuknięcie dwa razy dwoma palcami.
            if let running = session.running {
                HStack(spacing: 12) {
                    Button {
                        Task { await session.toggle(store.presets[store.selected], index: store.selected) }
                    } label: {
                        Text(running.isPaused ? "Wznów" : "Wstrzymaj").font(.title2.bold()).frame(maxWidth: .infinity, minHeight: 64)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Color(red: 0, green: 0.42, blue: 0.45))
                    Button(role: .destructive) { confirmStop = true } label: {
                        Text("Zakończ").font(.title2.bold()).frame(maxWidth: .infinity, minHeight: 64)
                    }
                    .buttonStyle(.bordered)
                }
                .disabled(session.isBusy)
            } else {
                ClockBar(settings: clock)
            }
        }
        .padding()
        .confirmationDialog("Zakończyć sesję przed czasem?", isPresented: $confirmStop, titleVisibility: .visible) {
            Button("Zakończ sesję", role: .destructive) { session.stop() }
            Button("Wróć", role: .cancel) {}
        }
        .confirmationDialog("Trwa inna sesja. Zakończyć ją i zacząć nową?",
                            isPresented: Binding(get: { replacement != nil }, set: { if !$0 { replacement = nil } }),
                            titleVisibility: .visible, presenting: replacement) { index in
            Button("Zacznij \(durationText(store.presets[index].minutes))", role: .destructive) { run(index) }
            Button("Wróć", role: .cancel) {}
        }
    }

    private func start(_ index: Int) {
        if session.running == nil { run(index) } else { replacement = index }
    }

    private func run(_ index: Int) {
        store.selected = index
        Task { await session.start(store.presets[index], index: index) }
    }
}

/// Duży przycisk timera. Stuknięcie wybiera, a przytrzymanie lub czynności VoiceOvera dają resztę.
struct TimerButton: View {
    @EnvironmentObject private var store: TimerStore
    @EnvironmentObject private var session: MassageSession
    let index: Int
    let start: () -> Void
    let stop: () -> Void
    let settings: () -> Void

    /// Kolory różnią się też jasnością, więc odróżni je osoba niewidząca barw.
    private static let colors: [(background: Color, text: Color)] = [
        (Color(red: 1, green: 0.83, blue: 0), .black),
        (Color(red: 0.04, green: 0.31, blue: 0.7), .white),
        (Color(red: 0.62, green: 0, blue: 0.2), .white)
    ]

    private var minutes: Int { store.presets[index].minutes }
    private var selected: Bool { store.selected == index }
    private var running: RunningSession? { session.running?.index == index ? session.running : nil }

    var body: some View {
        TimelineView(.periodic(from: .now, by: running?.isPaused == false ? 1 : 3600)) { context in
            button(left: running?.left(at: max(context.date, .now)))
        }
    }

    private func button(left: Int?) -> some View {
        let color = Self.colors[index]
        return Button(action: select) {
            VStack(spacing: 4) {
                Text(left.map { String(format: "%d:%02d", $0 / 60, $0 % 60) } ?? durationText(minutes))
                    .font(.system(size: 54, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .minimumScaleFactor(0.5)
                    .lineLimit(1)
                if let running {
                    Text("\(running.isPaused ? "Wstrzymany" : "Trwa"), \(durationText(running.preset.minutes))").font(.title3.bold())
                } else if selected {
                    Label("Wybrany", systemImage: "checkmark.circle.fill").font(.title3.bold())
                }
            }
            .foregroundStyle(color.text)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(color.background, in: RoundedRectangle(cornerRadius: 20))
            .overlay {
                if selected { RoundedRectangle(cornerRadius: 20).inset(by: 5).strokeBorder(color.text, lineWidth: 5) }
            }
            .contentShape(RoundedRectangle(cornerRadius: 20))
        }
        .buttonStyle(.plain)
        .contextMenu { actions }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spokenDuration(minutes))
        .accessibilityValue(status(left: left))
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { select() }
        .accessibilityActions { actions }
    }

    @ViewBuilder private var actions: some View {
        if let running {
            Button(running.isPaused ? "Wznów" : "Wstrzymaj") {
                if running.isPaused { Task { await session.resume() } } else { session.pause() }
            }
            Button("Zakończ", action: stop)
        } else {
            Button("Rozpocznij", action: start)
            if session.running == nil, BandSettings.current.mode == .direct {
                Button("Test") {
                    select()
                    session.testRequest = index
                }
            }
        }
        Button("Ustawienia timera", action: settings)
    }

    private func select() { store.selected = index }

    private func status(left: Int?) -> String {
        guard let running, let left else { return "" }
        return "\(running.isPaused ? "wstrzymany" : "trwa")\(running.rate > 1 ? ", \(speedText(running.rate))" : ""), pozostało \(left / 60) min \(left % 60) s"
    }
}

func durationText(_ total: Int) -> String {
    let hours = total / 60, minutes = total % 60
    if hours == 0 || total == 60 { return "\(total) min" }
    return minutes == 0 ? "\(hours) godz." : "\(hours) godz. \(minutes) min"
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
