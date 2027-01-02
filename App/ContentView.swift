import SwiftUI

/// Cztery karty na dole ekranu: główna, timery, stopery i reszta.
struct ContentView: View {
    @EnvironmentObject private var store: TimerStore
    @EnvironmentObject private var session: MassageSession
    @EnvironmentObject private var stopwatches: StopwatchStore
    @EnvironmentObject private var commands: Commands

    @ObservedObject private var navigator = Navigator.shared
    @AppStorage(Appearance.key) private var appearance = Appearance.dark

    init() {
        // Argumenty uruchomienia pozwalają zrobić zrzuty ekranów w symulatorze.
        let arguments = ProcessInfo.processInfo.arguments
        guard arguments.count > 1 else { return }
        let routes: [String: Route] = ["-gesty": .gestures, "-znaki": .writing, "-gestyDol": .gestures, "-diagnostyka": .diagnostics, "-testy": .tests, "-wyniki": .results,
                                       "-testGestow": .gestureTest, "-testPanelu": .padTest, "-opaski": .bands, "-zegar": .clock, "-ustawienia": .timer(1),
                                       "-stoperUstawienia": .stopwatch(0), "-aplikacja": .appSettings, "-ulubione": .favorites]
        let tabs: [String: Navigator.Tab] = ["-timery": .timers, "-stopery": .stopwatches, "-wiecej": .more]
        if let tab = arguments.compactMap({ tabs[$0] }).first { Navigator.shared.tab = tab }
        if let route = arguments.compactMap({ routes[$0] }).first {
            Navigator.shared.tab = .more
            Navigator.shared.path = [route]
        }
        #if DEBUG
        if arguments.contains("-start") { _ = BandHub.shared.addSample() }
        for (name, route) in [("-opaska", Route.band), ("-pomiar", Route.measure), ("-przyciski", Route.bandInput)] where arguments.contains(name) {
            Navigator.shared.tab = .more
            Navigator.shared.path = [route(BandHub.shared.addSample())]
        }
        #endif
        if let name = UserDefaults.standard.string(forKey: "tarcza"), let face = ClockSettings.Face(rawValue: name) { ClockEngine.shared.settings.face = face }
    }

    var body: some View {
        TabView(selection: $navigator.tab) {
            tab(.main, "Główny", "house.fill") { MainPage(open: { navigator.open($0) }) }
            tab(.timers, "Timery", "timer") { TimersPage(open: { navigator.open($0) }) }
            tab(.stopwatches, "Stopery", "stopwatch.fill") { StopwatchPage(open: { navigator.open($0) }) }
            tab(.more, "Więcej", "ellipsis.circle.fill") { MorePage() }
        }
        .preferredColorScheme(appearance.scheme)
        .background(WindowPinch().accessibilityHidden(true))
        // Kafelki z czasem same odbierają te gesty, bo są elementami UIKit.
        .onAppear { connectGestures() }
        .accessibilityAction(.magicTap) { magicTap() }
        .asksToRestore()
        .task { if ProcessInfo.processInfo.arguments.contains("-panel") { GestureControl.shared.openPanel() } }
        #if DEBUG
        .task {
            guard ProcessInfo.processInfo.arguments.contains("-dzwonek") else { return }
            // Otwarcie aplikacji wyłącza dzwonek, więc musi się najpierw skończyć.
            try? await Task.sleep(for: .seconds(6))
            PhoneFinder.shared.toggle()
        }
        #endif
        .confirmationDialog("Zakończyć timer przed czasem?", isPresented: $commands.confirmsStop, titleVisibility: .visible) {
            Button("Zakończ", role: .destructive) { session.stop() }
            Button("Wróć", role: .cancel) {}
        }
        .confirmationDialog("Trwa inny timer. Zakończyć go i zacząć nowy?",
                            isPresented: Binding(get: { commands.replacement != nil }, set: { if !$0 { commands.replacement = nil } }),
                            titleVisibility: .visible, presenting: commands.replacement) { pending in
            Button("Zacznij \(pending.preset.name ?? pending.preset.text)", role: .destructive) { commands.run(pending) }
            Button("Wróć", role: .cancel) {}
        }
    }

    private func tab<Page: View>(_ tab: Navigator.Tab, _ title: String, _ image: String, @ViewBuilder page: () -> Page) -> some View {
        NavigationStack(path: navigator.binding(tab)) {
            page().navigationDestination(for: Route.self) { destination($0) }
        }
        .tabItem { Label(title, systemImage: image) }
        .tag(tab)
    }

    @ViewBuilder private func destination(_ route: Route) -> some View {
        switch route {
        case .timer(let index): SettingsPage(index: index)
        case .stopwatch(let index): StopwatchSettings(index: index)
        case .favorites: FavoritesView()
        case .clock: ClockView()
        case .gestures: GestureMonitorView()
        case .writing: WritingView()
        case .appSettings: AppSettingsView()
        case .signing: HelpContent(page: .signing)
        case .bands: BandsView()
        case .band(let id): BandPage(id: id) { BandView(link: $0) }
        case .tests: TestsView()
        case .results: ResultsView()
        case .padTest: PadTestView()
        case .gestureTest: GestureTestView()
        case .diagnostics: DiagnosticsView()
        case .bandInput(let id): BandPage(id: id) { BandInputView(link: $0) }
        case .measure(let id): BandPage(id: id) { BandMeasureView(link: $0) }
        }
    }

    /// Na karcie głównej dyktowanie, a dalej wskazany timer lub stoper.
    private func magicTap() {
        switch navigator.tab {
        case .main, .more: commands.dictate()
        case .stopwatches:
            if case .stopwatch(let index)? = commands.focused { commands.toggleWatch(index) } else { commands.toggleWatch(stopwatches.selected) }
        case .timers:
            if let running = session.running { return commands.toggle(running.index) }
            if case .timer(let index)? = commands.focused { return commands.start(index) }
            commands.start(store.selected)
        }
    }

    private func connectGestures() {
        commands.magicTap = { magicTap() }
        commands.escape = { navigator.tab = .main }
    }
}

/// Ekran jednej opaski. Usunięta opaska zostawia tylko wyjaśnienie.
struct BandPage<Content: View>: View {
    @ObservedObject private var hub = BandHub.shared
    let id: String
    @ViewBuilder let content: (BandLink) -> Content

    var body: some View { if let link = hub.link(id) { content(link) } else { Text("Tej opaski nie ma już na liście.") } }
}

/// Ulubione, zegar i dyktowanie. Trwający timer nie zasłania zegara, bo powiększa się na karcie Timery.
struct MainPage: View {
    let open: (Route) -> Void

    var body: some View {
        VStack(spacing: 12) {
            TimerNotices()
            FavoritesTile(open: open).frame(maxHeight: 190)
            ClockButton(open: open)
            DictationButton(open: open).frame(maxHeight: 100)
        }
        .padding()
        .navigationTitle("tricky timer")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .topBarLeading) { BandBatteryButton(open: open) } }
        .contextHelp(.main)
    }
}

struct TimerNotices: View {
    @EnvironmentObject private var session: MassageSession

    var body: some View {
        if let warning = session.warning { WarningView(text: warning) }
        if session.testSpeed > 1 {
            Button("Zegar testowy, \(speedText(session.testSpeed)). Wyłącz") { session.testSpeed = 1 }
                .buttonStyle(.bordered)
        }
    }
}

/// Trzy ulubione timery lub stopery obok siebie. Następne trzy wybiera się tak jak tarcze zegara: trzema palcami, a bez VoiceOvera jednym.
private struct FavoritesTile: View {
    private static let visible = 3

    @EnvironmentObject private var store: TimerStore
    @EnvironmentObject private var stopwatches: StopwatchStore
    @AppStorage("favoritePage") private var saved = 0
    let open: (Route) -> Void

    private var count: Int { store.favorites.count }
    private var pages: Int { max(1, (count + Self.visible - 1) / Self.visible) }
    private var page: Int { min(max(0, saved), pages - 1) }

    /// Na ostatniej stronie też są trzy, więc jej początek może powtarzać poprzednią.
    private func start(_ page: Int) -> Int { max(0, min(page * Self.visible, count - Self.visible)) }

    var body: some View {
        if store.favorites.isEmpty {
            Button { open(.favorites) } label: {
                Text("Brak ulubionych. Dodaj timer lub stoper").font(.title2.bold()).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .buttonStyle(.bordered)
        } else {
            VStack(spacing: 4) {
                HStack(spacing: 8) {
                    // Miejsca są stałe, więc fokus zostaje na tym samym przycisku.
                    ForEach(0..<min(Self.visible, count), id: \.self) { slot in
                        let place = start(page) + slot, favorite = store.favorites[place]
                        TileButton(item: favorite, size: .favorite, open: open, extra: extra(favorite), position: "\(place + 1) z \(count)", onScroll: scroll)
                    }
                }
                if pages > 1 { Text("Strona \(page + 1) z \(pages)").font(.subheadline.bold()).accessibilityHidden(true) }
            }
        }
    }

    /// Dalej jest się w kółko, jak przy tarczach.
    private func scroll(_ step: Int) -> String {
        let next = (page + step + pages) % pages, first = start(next)
        saved = next
        return "\(store.favorites[first..<min(first + Self.visible, count)].map(title).joined(separator: ", ")). Strona \(next + 1) z \(pages)"
    }

    private func title(_ favorite: Favorite) -> String {
        switch favorite {
        case .timer(let number): store[number].name ?? store[number].spoken
        case .stopwatch(let number): stopwatches.title(number)
        }
    }

    private func extra(_ favorite: Favorite) -> [TileAction] {
        func move(_ step: Int) {
            store.move(favorite, by: step)
            if let place = store.favorites.firstIndex(of: favorite), !(start(page)..<start(page) + Self.visible).contains(place) { saved = place / Self.visible }
        }
        var list: [TileAction] = []
        if store.canMove(favorite, by: -1) { list.append(TileAction("Przesuń na wcześniejsze miejsce") { move(-1) }) }
        if store.canMove(favorite, by: 1) { list.append(TileAction("Przesuń na dalsze miejsce") { move(1) }) }
        return list + [TileAction("Lista ulubionych") { open(.favorites) }]
    }
}

/// Bateria używanych opasek, na pasku ekranu głównego.
private struct BandBatteryButton: View {
    @ObservedObject private var hub = BandHub.shared
    let open: (Route) -> Void

    var body: some View {
        if !hub.used.isEmpty {
            Button { open(.bands) } label: {
                HStack(spacing: 4) {
                    Image(systemName: hub.missing.isEmpty ? "applewatch" : "applewatch.slash")
                    Text(hub.used.map { $0.state == .ready ? $0.battery.map { "\($0.level)%" } ?? "?" : "–" }.joined(separator: " "))
                }
                .font(.subheadline.bold())
            }
            .accessibilityLabel("Bateria opaski")
            .accessibilityValue(hub.used.map { BandHub.batteryText($0, $0.battery) }.joined(separator: ". "))
            .accessibilityHint("Otwiera ekran opasek")
        }
    }
}

/// Kolejność i skład ulubionych.
struct FavoritesView: View {
    @EnvironmentObject private var store: TimerStore
    @EnvironmentObject private var stopwatches: StopwatchStore
    @ObservedObject private var trash = Trash.shared

    var body: some View {
        List {
            if let last = trash.last { Button("Przywróć: \(last.title)") { trash.restoreLast() } }
            Section("Na ekranie głównym") {
                if store.favorites.isEmpty { Text("Brak") }
                ForEach(store.favorites, id: \.self) { favorite in
                    HStack {
                        Text(title(favorite))
                        Spacer()
                        Button("Wyżej", systemImage: "arrow.up") { store.move(favorite, by: -1) }.disabled(!store.canMove(favorite, by: -1))
                        Button("Niżej", systemImage: "arrow.down") { store.move(favorite, by: 1) }.disabled(!store.canMove(favorite, by: 1))
                        Button("Usuń", systemImage: "star.slash") { store.toggleFavorite(favorite, title: title(favorite)) }
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(title(favorite))
                    .accessibilityActions {
                        if store.canMove(favorite, by: -1) { Button("Wyżej") { store.move(favorite, by: -1) } }
                        if store.canMove(favorite, by: 1) { Button("Niżej") { store.move(favorite, by: 1) } }
                        Button("Usuń z ulubionych") { store.toggleFavorite(favorite, title: title(favorite)) }
                    }
                }
            }
            Section("Dodaj timer") { rows(store.items.map { .timer($0) }) }
            Section("Dodaj stoper") { rows(stopwatches.items.map { .stopwatch($0) }) }
        }
        .navigationTitle("Ulubione")
        .navigationBarTitleDisplayMode(.inline)
        .contextHelp(.main)
    }

    @ViewBuilder private func rows(_ all: [Favorite]) -> some View {
        let free = all.filter { !store.favorites.contains($0) }
        if free.isEmpty { Text("Wszystkie są już w ulubionych") }
        ForEach(free, id: \.self) { favorite in Button(title(favorite)) { store.toggleFavorite(favorite, title: title(favorite)) }.accessibilityHint("Dodaje do ulubionych") }
    }

    private func title(_ favorite: Favorite) -> String {
        switch favorite {
        case .timer(let number): (store[number].name.map { "\($0), " } ?? "") + store[number].text
        case .stopwatch(let number): stopwatches.title(number)
        }
    }
}

private struct ClockButton: View {
    @EnvironmentObject private var commands: Commands
    @ObservedObject private var clock = ClockEngine.shared
    let open: (Route) -> Void

    var body: some View {
        TimelineView(.everyMinute) { context in
            VStack(spacing: 6) {
                ClockFaceView(face: clock.settings.face ?? .analog, date: max(context.date, .now))
                Label(clock.settings.isOn ? "Zapowiedzi włączone" : "Zapowiedzi wyłączone",
                      systemImage: clock.settings.isOn ? "bell.fill" : "bell.slash").font(.headline)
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
        [
            TileAction("Podaj godzinę") { clock.tellNow() },
            TileAction("Zmień tarczę") { commands.say(changeFace(by: 1)) },
            TileAction("Ustawienia zegara") { open(.clock) }
        ]
    }
}

/// Dyktuje nowy timer albo polecenie, także uruchomienie zapisanego timera po nazwie.
private struct DictationButton: View {
    @EnvironmentObject private var store: TimerStore
    @EnvironmentObject private var session: MassageSession
    @EnvironmentObject private var commands: Commands
    @EnvironmentObject private var dictation: Dictation
    let open: (Route) -> Void

    private var preset: TimerPreset { store[TimerPreset.dictated] }

    var body: some View {
        TimerTile(color: store.color(TimerPreset.dictated), progress: nil, isActive: dictation.isListening) {
            VStack(spacing: 4) {
                if dictation.isListening {
                    Label("Słucham", systemImage: "waveform").font(.title2.bold())
                    Text(dictation.text).lineLimit(2)
                } else {
                    Label("Podyktuj polecenie", systemImage: "mic.fill").font(.title2.bold())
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
            label: { "Podyktuj polecenie" },
            value: { store.hasDictated && session.running == nil ? "ostatni timer: \(store[TimerPreset.dictated].spoken)" : "" },
            hint: session.running == nil ? "Po sygnale powiedz na przykład: ustaw timer na 1 godzinę i 35 minut, albo uruchom i nazwę timera"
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
