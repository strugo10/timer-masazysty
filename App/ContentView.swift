import SwiftUI

/// Cztery ekrany obok siebie: główny, dwa zestawy timerów i stopery. Przechodzi się między nimi przesunięciem
/// w lewo lub w prawo, z VoiceOverem trzema palcami.
struct ContentView: View {
    @EnvironmentObject private var store: TimerStore
    @EnvironmentObject private var session: MassageSession
    @EnvironmentObject private var stopwatches: StopwatchStore
    @EnvironmentObject private var commands: Commands

    @State private var page: Int
    @State private var route: Route?
    @State private var newName: String?
    @State private var speaker = Speaker()

    enum Route: Hashable {
        case timer(Int), stopwatch(Int), clock, band, advanced, measure, gestures, gestureTest
    }

    init() {
        // Argumenty uruchomienia pozwalają zrobić zrzuty ekranów w symulatorze.
        let arguments = ProcessInfo.processInfo.arguments
        let routes: [String: Route] = ["-diagnostyka": .gestures, "-testGestow": .gestureTest, "-opaska": .band, "-zaawansowane": .advanced,
                                       "-pomiar": .measure, "-zegar": .clock, "-ustawienia": .timer(1), "-stoperUstawienia": .stopwatch(0)]
        _route = State(initialValue: arguments.compactMap { routes[$0] }.first)
        _page = State(initialValue: arguments.contains("-kuchnia") ? 2 : arguments.contains("-stopery") ? TimerStore.stopwatchPage : 0)
    }

    var body: some View {
        NavigationStack {
            TabView(selection: $page) {
                MainPage(open: { route = $0 }).tag(0)
                ForEach(1..<TimerPreset.pages, id: \.self) { number in
                    TimersPage(page: number, open: { route = $0 }).tag(number)
                }
                StopwatchPage(settings: { route = .stopwatch($0) }).tag(TimerStore.stopwatchPage)
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .navigationTitle(store.pageNames[page])
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Button(store.pageNames[page]) { newName = store.pageNames[page] }
                        .font(.headline)
                        .foregroundStyle(Color.primary)
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityHint("Stuknij dwukrotnie, aby zmienić nazwę ekranu")
                }
                if page == 0 {
                    ToolbarItem(placement: .topBarLeading) { Button("Opaska") { route = .band } }
                    ToolbarItem(placement: .topBarTrailing) { Button("Gesty") { route = .gestures } }
                }
            }
            .contextHelp(page == TimerStore.stopwatchPage ? .stopwatch : .main)
            .navigationDestination(item: $route) { destination($0) }
            .navigationDestination(isPresented: Binding(get: { session.testRequest != nil }, set: { if !$0 { session.testRequest = nil } })) {
                BandMeasureView(startsTest: true)
            }
            .onChange(of: page) { _, new in pageChanged(new) }
        }
        .accessibilityAction(.magicTap) { magicTap() }
        .accessibilityAction(.escape) { page = 0 }
        .alert("Nazwa ekranu", isPresented: Binding(get: { newName != nil }, set: { if !$0 { newName = nil } })) {
            TextField("Nazwa", text: Binding(get: { newName ?? "" }, set: { newName = $0 }))
            Button("Zapisz") { store.rename(page, to: newName ?? "") }
            Button("Domyślna") { store.rename(page, to: "") }
            Button("Anuluj", role: .cancel) {}
        }
        .confirmationDialog("Zakończyć timer przed czasem?", isPresented: $commands.confirmsStop, titleVisibility: .visible) {
            Button("Zakończ", role: .destructive) { session.stop() }
            Button("Wróć", role: .cancel) {}
        }
        .confirmationDialog("Trwa inny timer. Zakończyć go i zacząć nowy?",
                            isPresented: Binding(get: { commands.replacement != nil }, set: { if !$0 { commands.replacement = nil } }),
                            titleVisibility: .visible, presenting: commands.replacement) { pending in
            Button("Zacznij \(pending.preset.text)", role: .destructive) { commands.run(pending) }
            Button("Wróć", role: .cancel) {}
        }
    }

    @ViewBuilder private func destination(_ route: Route) -> some View {
        switch route {
        case .timer(let index): SettingsPage(index: index)
        case .stopwatch(let index): StopwatchSettings(index: index)
        case .clock: ClockView()
        case .band: BandView()
        case .advanced: BandAdvancedView()
        case .measure: BandMeasureView()
        case .gestures: GestureMonitorView()
        case .gestureTest: GestureTestView()
        }
    }

    /// Trwający timer ma pierwszeństwo na ekranach timerów, a na ekranie stoperów ostatnio używany stoper.
    private func magicTap() {
        if page == TimerStore.stopwatchPage { return stopwatches.toggle(stopwatches.selected) }
        commands.toggle(session.running?.index ?? store.selected)
    }

    private func pageChanged(_ page: Int) {
        if page < TimerPreset.pages { store.page = page }
        speaker.say("\(store.pageNames[page]), ekran \(page + 1) z \(store.pageNames.count)", after: 0.7)
    }
}

/// Trzy timery w rzędzie, zegar i dyktowanie.
struct MainPage: View {
    let open: (ContentView.Route) -> Void

    var body: some View {
        VStack(spacing: 12) {
            TimerNotices()
            HStack(spacing: 8) {
                ForEach(0..<TimerPreset.count, id: \.self) { TimerButton(index: $0, isSmall: true, open: open) }
            }
            .frame(maxHeight: 170)
            ClockButton(open: open)
            DictationButton(open: open).frame(maxHeight: 120)
        }
        .padding()
    }
}

/// Dodatkowy zestaw trzech timerów.
struct TimersPage: View {
    let page: Int
    let open: (ContentView.Route) -> Void

    var body: some View {
        VStack(spacing: 12) {
            TimerNotices()
            ForEach(0..<TimerPreset.count, id: \.self) { TimerButton(index: page * TimerPreset.count + $0, isSmall: false, open: open) }
        }
        .padding()
    }
}

private struct TimerNotices: View {
    @EnvironmentObject private var session: MassageSession

    var body: some View {
        if let warning = session.warning { WarningView(text: warning) }
        if session.testSpeed > 1 {
            Button("Zegar testowy, \(speedText(session.testSpeed)). Wyłącz") { session.testSpeed = 1 }
                .buttonStyle(.bordered)
        }
    }
}

/// Kolory różnią się też jasnością, więc odróżni je osoba niewidząca barw.
struct TileColors {
    let background: Color
    let text: Color

    static let all = [
        TileColors(background: Color(red: 1, green: 0.83, blue: 0), text: .black),
        TileColors(background: Color(red: 0.04, green: 0.31, blue: 0.7), text: .white),
        TileColors(background: Color(red: 0.62, green: 0, blue: 0.2), text: .white)
    ]
    static let dictation = TileColors(background: Color(red: 0, green: 0.36, blue: 0.2), text: .white)
}

struct ActiveBorder: View {
    let color: Color

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 20).strokeBorder(Color.primary, lineWidth: 4)
            RoundedRectangle(cornerRadius: 16).inset(by: 4).strokeBorder(color, lineWidth: 3)
        }
    }
}

/// Kafelek, który z upływem czasu od góry do dołu zmienia kolory na odwrotne.
struct TimerTile<Content: View>: View {
    let colors: TileColors
    /// Jaka część czasu minęła. Brak oznacza, że timer nie trwa.
    let progress: Double?
    var isSelected = false
    @ViewBuilder let content: () -> Content

    var body: some View {
        ZStack {
            layer(colors.background, colors.text)
            if let progress {
                layer(colors.text, colors.background)
                    .mask(alignment: .top) {
                        GeometryReader { area in Rectangle().frame(height: area.size.height * min(1, max(0, progress))) }
                    }
            }
        }
        .overlay {
            if progress != nil {
                ActiveBorder(color: colors.background)
            } else if isSelected {
                RoundedRectangle(cornerRadius: 20).inset(by: 5).strokeBorder(colors.text, lineWidth: 5)
            }
        }
        .contentShape(RoundedRectangle(cornerRadius: 20))
    }

    private func layer(_ background: Color, _ text: Color) -> some View {
        content()
            .padding(8)
            .foregroundStyle(text)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(background, in: RoundedRectangle(cornerRadius: 20))
    }
}

/// Przycisk timera. Stuknięcie wybiera, a przytrzymanie lub czynności VoiceOvera dają resztę.
struct TimerButton: View {
    @EnvironmentObject private var store: TimerStore
    @EnvironmentObject private var session: MassageSession
    @EnvironmentObject private var commands: Commands
    let index: Int
    /// Trzy w rzędzie na ekranie głównym.
    let isSmall: Bool
    let open: (ContentView.Route) -> Void

    private var preset: TimerPreset { store.presets[index] }
    private var isSelected: Bool { store.isSelected(index) }
    private var running: RunningSession? { session.running?.index == index ? session.running : nil }

    var body: some View {
        TimelineView(.periodic(from: .now, by: running?.isPaused == false ? 1 : 3600)) { context in
            let now = max(context.date, .now), left = running?.left(at: now)
            Button(action: select) {
                TimerTile(colors: TileColors.all[index % TimerPreset.count], progress: running?.progress(at: now), isSelected: isSelected) {
                    VStack(spacing: 4) {
                        if let name = preset.name { Text(name).font(isSmall ? .headline : .title3.bold()).lineLimit(isSmall ? 2 : 1) }
                        Text(left.map(countdown) ?? preset.text)
                            .font(.system(size: isSmall ? 34 : 54, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .multilineTextAlignment(.center)
                            .minimumScaleFactor(0.4)
                            .lineLimit(isSmall && left == nil ? 2 : 1)
                        if let running {
                            Image(systemName: running.isPaused ? "pause.fill" : "hourglass").font(.title2.bold())
                        } else if isSelected {
                            Image(systemName: "checkmark.circle.fill").font(.title2)
                        }
                    }
                }
            }
            .buttonStyle(.plain)
            .contextMenu { actions }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(preset.name.map { "\($0), \(preset.spoken)" } ?? preset.spoken)
            .accessibilityValue(running?.status(at: now) ?? "")
            .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { select() }
            .accessibilityActions { actions }
        }
    }

    @ViewBuilder private var actions: some View {
        if let running {
            RunningActions(running: running)
        } else {
            Button("Rozpocznij") { commands.start(index) }
            if session.running == nil, BandSettings.current.mode == .direct {
                Button("Test") {
                    select()
                    session.testRequest = index
                }
            }
        }
        Button("Ustawienia timera") { open(.timer(index)) }
    }

    private func select() { store.selected = index }
}

/// Czynności trwającego timera.
private struct RunningActions: View {
    @EnvironmentObject private var commands: Commands
    let running: RunningSession

    var body: some View {
        Button(running.isPaused ? "Wznów" : "Wstrzymaj") { commands.toggle(running.index) }
        Button("Zatrzymaj bez potwierdzania") { commands.stop() }
        Button("Zakończ") { commands.confirmsStop = true }
        Button("Dodaj minutę") { commands.extend(60) }
    }
}

private struct ClockButton: View {
    @EnvironmentObject private var commands: Commands
    @ObservedObject private var clock = ClockEngine.shared
    let open: (ContentView.Route) -> Void

    var body: some View {
        TimelineView(.everyMinute) { context in
            let now = Calendar.current.dateComponents([.hour, .minute], from: max(context.date, .now))
            Button { commands.toggleClock() } label: {
                VStack(spacing: 6) {
                    ClockFaceView(face: clock.settings.face ?? .analog, date: max(context.date, .now))
                    Label(clock.settings.isOn ? "Zapowiedzi włączone" : "Zapowiedzi wyłączone",
                          systemImage: clock.settings.isOn ? "bell.fill" : "bell.slash").font(.headline)
                }
                .foregroundStyle(Color.primary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .contextMenu { actions }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Zegar, \(ClockPlan.digits(hour: now.hour ?? 0, minute: now.minute ?? 0))")
            .accessibilityValue(clock.settings.isOn ? "Zapowiedzi włączone" : "Zapowiedzi wyłączone")
            .accessibilityHint(clock.settings.isOn ? "Stuknij dwukrotnie, aby wyłączyć" : "Stuknij dwukrotnie, aby włączyć")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { commands.toggleClock() }
            .accessibilityActions { actions }
        }
    }

    @ViewBuilder private var actions: some View {
        Button("Podaj godzinę") { clock.tellNow() }
        Button("Zmień tarczę") {
            let all = ClockSettings.Face.allCases, now = all.firstIndex(of: clock.settings.face ?? .analog) ?? 0
            let next = all[(now + 1) % all.count]
            clock.settings.face = next
            commands.say("Tarcza: \(next.name)")
        }
        Button("Ustawienia zegara") { open(.clock) }
    }
}

/// Dyktuje nowy timer, a gdy podyktowany trwa, pokazuje jego czas.
private struct DictationButton: View {
    @EnvironmentObject private var store: TimerStore
    @EnvironmentObject private var session: MassageSession
    @EnvironmentObject private var commands: Commands
    @EnvironmentObject private var dictation: Dictation
    let open: (ContentView.Route) -> Void

    private var preset: TimerPreset { store.presets[TimerPreset.dictated] }
    private var running: RunningSession? { session.running?.index == TimerPreset.dictated ? session.running : nil }

    var body: some View {
        TimelineView(.periodic(from: .now, by: running?.isPaused == false ? 1 : 3600)) { context in
            let now = max(context.date, .now)
            Button(action: tap) {
                TimerTile(colors: TileColors.dictation, progress: running?.progress(at: now)) {
                    VStack(spacing: 4) {
                        if dictation.isListening {
                            Label("Słucham", systemImage: "waveform").font(.title2.bold())
                            Text(dictation.text).lineLimit(2)
                        } else if let running {
                            Text(countdown(running.left(at: now))).font(.system(size: 44, weight: .bold, design: .rounded)).monospacedDigit()
                            Image(systemName: running.isPaused ? "pause.fill" : "hourglass").font(.title2.bold())
                        } else {
                            Label("Podyktuj timer", systemImage: "mic.fill").font(.title2.bold())
                            if store.hasDictated { Text("Ostatni: \(preset.text)") }
                        }
                    }
                }
            }
            .buttonStyle(.plain)
            .contextMenu { actions }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(running == nil ? "Podyktuj timer" : "Podyktowany timer, \(preset.spoken)")
            .accessibilityValue(running?.status(at: now) ?? (store.hasDictated ? "ostatni: \(preset.spoken)" : ""))
            .accessibilityHint(running == nil ? "Po sygnale powiedz na przykład: ustaw timer na 1 godzinę i 35 minut" : "Stuknij dwukrotnie, aby usłyszeć pozostały czas")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { tap() }
            .accessibilityActions { actions }
        }
    }

    private func tap() {
        if running == nil || dictation.isListening { commands.dictate() } else { commands.tellLeft() }
    }

    @ViewBuilder private var actions: some View {
        if let running {
            RunningActions(running: running)
            Button("Podyktuj polecenie") { commands.dictate() }
        } else if store.hasDictated {
            Button("Rozpocznij ponownie, \(preset.text)") { commands.start(TimerPreset.dictated) }
        }
        Button("Ustawienia dyktowanego timera") { open(.timer(TimerPreset.dictated)) }
    }
}

extension RunningSession {
    func progress(at date: Date) -> Double { preset.seconds > 0 ? elapsed(at: date) / preset.seconds : 1 }

    func status(at date: Date) -> String {
        "\(isPaused ? "wstrzymany" : "trwa")\(rate > 1 ? ", \(speedText(rate))" : ""), pozostało \(shortCount(left(at: date)))"
    }

    private func shortCount(_ left: Int) -> String {
        left >= 3600 ? "\(left / 3600) godz. \(left / 60 % 60) min" : "\(left / 60) min \(left % 60) s"
    }
}

/// Np. 4:05 albo 1:04:05.
private func countdown(_ left: Int) -> String {
    left >= 3600 ? String(format: "%d:%02d:%02d", left / 3600, left / 60 % 60, left % 60) : String(format: "%d:%02d", left / 60, left % 60)
}

/// Wybór własnego czasu: pokrętła, zmiana dopiero po zatwierdzeniu.
struct TimePickerView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var hours: Int
    @State private var minutes: Int
    @State private var seconds: Int
    private let onConfirm: (Int) -> Void

    /// Czas w sekundach.
    init(total: Int, onConfirm: @escaping (Int) -> Void) {
        _hours = State(initialValue: min(23, total / 3600))
        _minutes = State(initialValue: total / 60 % 60)
        _seconds = State(initialValue: total % 60)
        self.onConfirm = onConfirm
    }

    var body: some View {
        NavigationStack {
            VStack {
                HStack(spacing: 0) {
                    wheel("Godziny", unit: "godz.", range: 0..<24, selection: $hours)
                    wheel("Minuty", unit: "min", range: 0..<60, selection: $minutes)
                    wheel("Sekundy", unit: "s", range: 0..<60, selection: $seconds)
                }
                Button {
                    onConfirm(hours * 3600 + minutes * 60 + seconds)
                    dismiss()
                } label: {
                    Text("Zatwierdź").font(.title2.bold()).frame(maxWidth: .infinity, minHeight: 60)
                }
                .buttonStyle(.borderedProminent)
                .tint(Color(red: 0, green: 0.42, blue: 0.45))
                .disabled(hours == 0 && minutes == 0 && seconds == 0)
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
