import SwiftUI

/// Cztery ekrany obok siebie: główny, dwa zestawy timerów i stopery. Przechodzi się między nimi przesunięciem
/// w lewo lub w prawo, z VoiceOverem trzema palcami.
struct ContentView: View {
    @EnvironmentObject private var store: TimerStore
    @EnvironmentObject private var session: MassageSession
    @EnvironmentObject private var stopwatches: StopwatchStore
    @EnvironmentObject private var commands: Commands

    @ObservedObject private var navigator = Navigator.shared
    @State private var newName: String?
    @State private var speaker = Speaker()
    @AppStorage(Appearance.key) private var appearance = Appearance.dark

    private var page: Int { navigator.page }

    init() {
        // Argumenty uruchomienia pozwalają zrobić zrzuty ekranów w symulatorze.
        let arguments = ProcessInfo.processInfo.arguments
        guard arguments.count > 1 else { return }
        let routes: [String: Route] = ["-gesty": .gestures, "-diagnostyka": .diagnostics, "-testy": .tests, "-testGestow": .gestureTest, "-testPanelu": .padTest, "-opaska": .band, "-zaawansowane": .advanced,
                                       "-pomiar": .measure, "-przyciski": .bandInput, "-zegar": .clock, "-ustawienia": .timer(1), "-stoperUstawienia": .stopwatch(0),
                                       "-aplikacja": .appSettings]
        if let route = arguments.compactMap({ routes[$0] }).first { Navigator.shared.path = [route] }
        if arguments.contains("-kuchnia") { Navigator.shared.page = 2 }
        if arguments.contains("-stopery") { Navigator.shared.page = TimerStore.stopwatchPage }
        if let name = UserDefaults.standard.string(forKey: "tarcza"), let face = ClockSettings.Face(rawValue: name) { ClockEngine.shared.settings.face = face }
    }

    var body: some View {
        NavigationStack(path: $navigator.path) {
            TabView(selection: $navigator.page) {
                MainPage(open: { navigator.open($0) }).tag(0)
                ForEach(1..<TimerPreset.pages, id: \.self) { number in
                    TimersPage(page: number, open: { navigator.open($0) }).tag(number)
                }
                StopwatchPage(settings: { navigator.open(.stopwatch($0)) }).tag(TimerStore.stopwatchPage)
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
            }
            .contextHelp(page == TimerStore.stopwatchPage ? .stopwatch : .main)
            .navigationDestination(for: Route.self) { destination($0) }
            .onChange(of: session.testRequest) { _, new in if new != nil { navigator.open(.timerTest) } }
            .onChange(of: navigator.path) { _, new in if !new.contains(.timerTest) { session.testRequest = nil } }
            .onChange(of: page) { _, new in pageChanged(new) }
        }
        .preferredColorScheme(appearance.scheme)
        .background(WindowPinch().accessibilityHidden(true))
        // Kafelki z czasem same odbierają te gesty, bo są elementami UIKit.
        .onAppear { connectGestures() }
        .onChange(of: page) { connectGestures() }
        .accessibilityAction(.magicTap) { magicTap() }
        .accessibilityAction(.escape) { navigator.page = 0 }
        .task { if ProcessInfo.processInfo.arguments.contains("-panel") { GestureControl.shared.openPanel() } }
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
        case .bandInput: BandInputView()
        case .gestures: GestureMonitorView()
        case .gestureTest: GestureTestView()
        case .appSettings: AppSettingsView()
        case .signing: HelpContent(page: .signing).appMenu()
        case .timerTest: BandMeasureView(starts: .session)
        case .clockTest: BandMeasureView(starts: .clock)
        case .tests: TestsView()
        case .padTest: PadTestView()
        case .diagnostics: DiagnosticsView()
        }
    }

    /// Na ekranie głównym zawsze dyktowanie, a dalej wskazany timer lub stoper.
    private func magicTap() {
        switch page {
        case 0: commands.dictate()
        case TimerStore.stopwatchPage:
            if case .stopwatch(let index)? = commands.focused { stopwatches.toggle(index) } else { stopwatches.toggle(stopwatches.selected) }
        default:
            if let running = session.running { return commands.toggle(running.index) }
            if case .timer(let index)? = commands.focused, index / TimerPreset.count == page { return commands.start(index) }
            commands.start(store.selected)
        }
    }

    private func connectGestures() {
        commands.magicTap = { magicTap() }
        commands.escape = { navigator.page = 0 }
    }

    private func pageChanged(_ page: Int) {
        if page < TimerPreset.pages { store.page = page }
        speaker.say("\(store.pageNames[page]), ekran \(page + 1) z \(store.pageNames.count)", after: 0.7)
    }
}

/// Trzy timery w rzędzie, zegar i dyktowanie. Trwający timer, także z innego ekranu, zajmuje środek.
struct MainPage: View {
    @EnvironmentObject private var session: MassageSession
    let open: (Route) -> Void

    var body: some View {
        let running = session.running?.index
        VStack(spacing: 12) {
            TimerNotices()
            HStack(spacing: 8) {
                ForEach((0..<TimerPreset.count).filter { $0 != running }, id: \.self) { TimerButton(index: $0, size: .small, open: open) }
                if running != nil { ClockButton(isSmall: true, open: open) }
            }
            .frame(maxHeight: running == nil ? 170 : 120)
            if let running {
                TimerButton(index: running, size: .hero, open: open)
            } else {
                ClockButton(isSmall: false, open: open)
            }
            DictationButton(open: open).frame(maxHeight: running == nil ? 120 : 80)
        }
        .padding()
    }
}

/// Dodatkowy zestaw trzech timerów. Trwający jest duży, a dwa pozostałe małe nad nim.
struct TimersPage: View {
    @EnvironmentObject private var session: MassageSession
    let page: Int
    let open: (Route) -> Void

    var body: some View {
        let all = (0..<TimerPreset.count).map { page * TimerPreset.count + $0 }
        VStack(spacing: 12) {
            TimerNotices()
            if let running = session.running?.index, all.contains(running) {
                HStack(spacing: 8) {
                    ForEach(all.filter { $0 != running }, id: \.self) { TimerButton(index: $0, size: .small, open: open) }
                }
                .frame(maxHeight: 130)
                TimerButton(index: running, size: .hero, open: open)
            } else {
                ForEach(all, id: \.self) { TimerButton(index: $0, size: .large, open: open) }
            }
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

/// Przycisk timera. Stuknięcie wybiera, a trwający timer wstrzymuje i wznawia. Resztę dają przytrzymanie i czynności VoiceOvera.
struct TimerButton: View {
    /// Trzy w rzędzie, trzy na cały ekran albo jeden trwający na środku.
    enum Size { case small, large, hero }

    @EnvironmentObject private var store: TimerStore
    @EnvironmentObject private var session: MassageSession
    @EnvironmentObject private var commands: Commands
    let index: Int
    let size: Size
    let open: (Route) -> Void

    private var preset: TimerPreset { store.presets[index] }
    private var isSelected: Bool { store.isSelected(index) }
    private var running: RunningSession? { session.running?.index == index ? session.running : nil }
    /// Duży timer może trwać dłużej, niż mówią ustawienia, bo dodano mu minuty.
    private var shown: TimerPreset { running?.preset ?? preset }

    var body: some View {
        // Cyfry zmieniają się równo z sekundami sesji, więc ekran i VoiceOver podają to samo.
        TimelineView(.periodic(from: running?.tickStart ?? .now, by: running?.isPaused == false ? 1 : 3600)) { context in
            let now = max(context.date, .now)
            TimerFace(style: store.style(index), color: store.color(index), progress: running?.progress(at: now), isSelected: isSelected,
                      direction: index == TimerPreset.dictated ? .right : nil, tick: running?.left(at: now) ?? 0) {
                face(running?.left(at: now))
            }
        }
        .accessibilityHidden(true)
        .overlay { element }
    }

    private var element: some View {
        let store = store, session = session, commands = commands, index = index
        // Po starcie przycisk zmienia miejsce, więc fokus idzie za nim.
        let wasFocused = commands.focused == .timer(index) || commands.focused == .dictation && index == TimerPreset.dictated
        return LiveElement(
            label: {
                let preset = store.presets[index]
                let shown = session.running?.index == index ? session.running?.preset ?? preset : preset
                let running = session.running?.index == index ? session.running : nil
                // Najpierw to, co widać na ekranie, czyli pozostały czas, a nie ustawiona długość.
                let time = running.map { $0.spokenLeft(at: Date()) } ?? shown.spoken
                return preset.name.map { "\($0), \(time)" } ?? time
            },
            value: { session.running?.index == index ? session.running?.status ?? "" : "" },
            hint: running.map { "Stuknij dwukrotnie, aby \($0.isPaused ? "wznowić" : "wstrzymać")" } ?? "",
            isSelected: isSelected, actions: actions, activate: tap,
            onFocus: { commands.focused = .timer(index) }, timeState: running.map { "\($0.isPaused) \($0.preset.totalSeconds)" } ?? "",
            takesFocus: size == .hero && wasFocused)
    }

    private func face(_ left: Int?) -> some View {
        let isRing = store.style(index) == .ring
        return VStack(spacing: size == .hero ? 8 : 2) {
            if let name = preset.name {
                Text(name).font(size == .small ? .headline : .title2.bold()).lineLimit(size == .small ? 1 : 2).minimumScaleFactor(0.6)
            }
            Text(left.map(countdown) ?? preset.text)
                .font(.system(size: size == .hero ? 84 : size == .large ? 54 : 34, weight: .bold, design: .rounded))
                .monospacedDigit()
                .multilineTextAlignment(.center)
                .minimumScaleFactor(0.3)
                .lineLimit(size != .hero && left == nil && (isRing || size == .small && store.style(index) == .block) ? 2 : 1)
            if let running {
                Image(systemName: running.isPaused ? "pause.fill" : "hourglass").font(size == .hero ? .largeTitle.bold() : .title2.bold())
            } else if isSelected, store.style(index) == .block {
                Image(systemName: "checkmark.circle.fill").font(.title2)
            }
        }
    }

    private var actions: [TileAction] {
        var list: [TileAction] = []
        if let running {
            let commands = commands
            list = [
                TileAction(running.isPaused ? "Wznów" : "Wstrzymaj") { commands.toggle(running.index) },
                TileAction("Zatrzymaj bez potwierdzania") { commands.stop() },
                TileAction("Zakończ") { commands.confirmsStop = true },
                TileAction("Dodaj minutę") { commands.extend(60) }
            ]
        } else {
            list.append(TileAction("Rozpocznij") { commands.start(index) })
            if session.running == nil, BandSettings.current.mode == .direct {
                list.append(TileAction("Test wibracji, iPhone na opasce") {
                    select()
                    session.testRequest = index
                })
            }
        }
        list.append(TileAction("Ustawienia timera") { open(.timer(index)) })
        return list
    }

    private func tap() { if running == nil { select() } else { commands.toggle(index) } }

    private func select() {
        store.selected = index
        commands.focused = .timer(index)
    }
}

private struct ClockButton: View {
    @EnvironmentObject private var commands: Commands
    @ObservedObject private var clock = ClockEngine.shared
    /// Obok trwającego timera zostaje tylko mała tarcza.
    let isSmall: Bool
    let open: (Route) -> Void

    var body: some View {
        TimelineView(.everyMinute) { context in
            VStack(spacing: 6) {
                ClockFaceView(face: clock.settings.face ?? .analog, date: max(context.date, .now))
                if !isSmall {
                    Label(clock.settings.isOn ? "Zapowiedzi włączone" : "Zapowiedzi wyłączone",
                          systemImage: clock.settings.isOn ? "bell.fill" : "bell.slash").font(.headline)
                }
            }
            .foregroundStyle(Color.primary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .accessibilityHidden(true)
        .overlay {
            LiveElement(
                label: {
                    let now = Calendar.current.dateComponents([.hour, .minute], from: Date())
                    return "Zegar, \(ClockPlan.digits(hour: now.hour ?? 0, minute: now.minute ?? 0))"
                },
                value: { ClockEngine.shared.settings.isOn ? "Zapowiedzi włączone" : "Zapowiedzi wyłączone" },
                hint: clock.settings.isOn ? "Stuknij dwukrotnie, aby wyłączyć" : "Stuknij dwukrotnie, aby włączyć",
                actions: actions, activate: { commands.toggleClock() }, onScroll: { changeFace(by: $0) },
                timeState: "\(clock.settings.isOn)")
        }
    }

    private func changeFace(by step: Int) -> String {
        let next = (clock.settings.face ?? .analog).moved(by: step)
        clock.settings.face = next
        return "Tarcza: \(next.name)"
    }

    private var actions: [TileAction] {
        var list = [
            TileAction("Podaj godzinę") { clock.tellNow() },
            TileAction("Zmień tarczę") { commands.say(changeFace(by: 1)) }
        ]
        if !isSmall, BandSettings.current.mode == .direct { list.append(TileAction("Test wibracji, iPhone na opasce") { open(.clockTest) }) }
        list.append(TileAction("Ustawienia zegara") { open(.clock) })
        return list
    }
}

/// Dyktuje nowy timer albo polecenie. Podyktowany timer pokazuje się na środku ekranu jako pasek postępu.
private struct DictationButton: View {
    @EnvironmentObject private var store: TimerStore
    @EnvironmentObject private var session: MassageSession
    @EnvironmentObject private var commands: Commands
    @EnvironmentObject private var dictation: Dictation
    let open: (Route) -> Void

    private var preset: TimerPreset { store.presets[TimerPreset.dictated] }
    private var title: String { session.running == nil ? "Podyktuj timer" : "Podyktuj polecenie" }

    var body: some View {
        TimerTile(color: store.color(TimerPreset.dictated), progress: nil, isActive: dictation.isListening) {
            VStack(spacing: 4) {
                if dictation.isListening {
                    Label("Słucham", systemImage: "waveform").font(.title2.bold())
                    Text(dictation.text).lineLimit(2)
                } else {
                    Label(title, systemImage: "mic.fill").font(.title2.bold())
                    if store.hasDictated, session.running == nil { Text("Ostatni: \(preset.text)") }
                }
            }
        }
        .accessibilityHidden(true)
        .overlay { element }
    }

    private var element: some View {
        let store = store, session = session, commands = commands
        return LiveElement(
            label: { session.running == nil ? "Podyktuj timer" : "Podyktuj polecenie" },
            value: { store.hasDictated && session.running == nil ? "ostatni: \(store.presets[TimerPreset.dictated].spoken)" : "" },
            hint: session.running == nil ? "Po sygnale powiedz na przykład: ustaw timer na 1 godzinę i 35 minut"
                : "Po sygnale powiedz na przykład: wstrzymaj albo dodaj 5 minut",
            actions: actions, activate: { commands.dictate() }, onFocus: { commands.focused = .dictation })
    }

    private var actions: [TileAction] {
        var list: [TileAction] = []
        if store.hasDictated, session.running?.index != TimerPreset.dictated {
            list.append(TileAction("Rozpocznij ponownie, \(preset.text)") { commands.start(TimerPreset.dictated) })
        }
        list.append(TileAction("Ustawienia dyktowanego timera") { open(.timer(TimerPreset.dictated)) })
        return list
    }
}

extension RunningSession {
    func progress(at date: Date) -> Double { preset.seconds > 0 ? elapsed(at: date) / preset.seconds : 1 }

    /// Ten sam czas, który widać na przycisku.
    func spokenLeft(at date: Date) -> String {
        let left = left(at: date)
        return "\(left >= 3600 ? "\(left / 3600) godz. " : "")\(left / 60 % 60) min \(left % 60) s"
    }

    /// Np. wstrzymany, timer na 15 minut.
    var status: String { "\(isPaused ? "wstrzymany" : "trwa")\(rate > 1 ? ", \(speedText(rate).lowercased())" : ""), timer na \(preset.spoken)" }

    /// Chwila, od której liczone co sekundę odświeżenia ekranu wypadają tuż po zmianie pozostałego czasu.
    var tickStart: Date? {
        resumed.map { $0.addingTimeInterval((elapsed.rounded(.up) - elapsed) / rate + 0.02 - 1) }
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
                .tint(Color(TileColor.accent))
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
