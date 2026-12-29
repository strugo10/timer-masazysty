import SwiftUI

struct BandMeasureView: View {
    @EnvironmentObject private var store: TimerStore
    @EnvironmentObject private var session: MassageSession
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    @ObservedObject private var link: BandLink
    @StateObject private var measure: BandMeasure
    @State private var confirmClear = false
    /// Ostatnio uruchomiony pomiar, który powtarza magiczne stuknięcie.
    @State private var last = BandMeasure.Kind.place
    @AppStorage("measureSpeed") private var speed = 5.0
    @State private var speaker = Speaker()
    /// Część raportu otwarta w przeglądarce, która po powrocie ma być już na GitHubie.
    @State private var opened: Int?
    /// Timer do testu.
    @State private var chosen: Int?

    init(link: BandLink) {
        self.link = link
        _measure = StateObject(wrappedValue: BandMeasure(link: link))
    }

    private var timer: Int { chosen ?? (store.items.contains(store.selected) ? store.selected : store.items.first ?? TimerPreset.dictated) }
    private var preset: TimerPreset { store[timer] }

    var body: some View {
        Form {
            Section {
                LabeledContent("Stan", value: measure.status)
                LabeledContent("Opaska", value: link.state.text)
                if measure.ringing {
                    Button("Wyłącz sygnał końca") { measure.stop() }
                }
                if measure.kind != nil {
                    Button("Zatrzymaj", role: .destructive) { measure.stop() }
                }
            } footer: {
                Text(measure.placement == .under ? "Połóż iPhone'a na zdjętej opasce i poczekaj na melodię."
                     : "Zapnij opaskę wokół iPhone'a, około dwóch centymetrów nad dolną krawędzią, tarczą na plecach telefonu. Połóż go na miękkim i poczekaj na melodię.")
            }
            Section {
                if link.isHuami { button("Dobierz wibracje", .all) }
                ChoiceRow(title: "Ułożenie", options: BandMeasure.Placement.allCases, selection: $measure.placement) { $0.name }
                if store.items.count > 1 { ChoiceRow(title: "Timer do testu", options: store.items, selection: Binding(get: { timer }, set: { chosen = $0 })) { store.title($0) } }
                button("Test timera \(preset.text), \(speedText(speed).lowercased())", .session)
                button("Test zegara, godziny i kwadranse", .clock)
                // Plan testów powstał dla opasek z kluczem.
                if !link.isHuami { button("Pełny test automatyczny", .auto) }
            }
            if !measure.results.isEmpty {
                Section("Wyniki, od najnowszego") {
                    ForEach(Array(measure.results.enumerated()), id: \.offset) { Text($0.element) }
                }
            }
            if !measure.lines.isEmpty, measure.kind == nil { sending }
            Section {
                DisclosureGroup("Więcej pomiarów") {
                    button("Szukaj najlepszego miejsca", .place)
                    if !link.isHuami { button("Zmierz rytm opaski", .all) }
                }
                DisclosureGroup("Ustawienia pomiarów") {
                    ChoiceRow(title: "Tempo testu timera", options: [1, 2, 3, 4, 5], selection: $speed) { speedText($0) }
                    ChoiceRow(title: "Tempo zegara na ekranie głównym", options: [1, 2, 3, 4, 5], selection: $session.testSpeed) { speedText($0) }
                    ChoiceRow(title: "Czujnik", options: BandMeasure.Sensor.allCases, selection: $measure.sensor) { $0.name }
                    ChoiceRow(title: "Czułość", options: BandMeasure.positions, selection: $measure.position) { Self.sensitivity($0) }
                }
                NavigationLink("Wysyłanie bez zatwierdzania: ustawienia aplikacji", value: Route.appSettings)
            }
        }
        .navigationTitle("Wibracje: \(link.name)")
        .navigationBarTitleDisplayMode(.inline)
        .contextHelp(.measure)
        .magicTap { start(last) }
        .task {
            if BandSettings.current.mode == .direct { link.connect() }
        }
        .onDisappear { measure.stop() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background, measure.kind == .place || measure.kind == .all { measure.stop() }
            if phase == .active, let part = opened {
                opened = nil
                Task { await confirm(part) }
            }
        }
        .onChange(of: measure.pendingURL) { _, url in
            guard url != nil else { return }
            measure.pendingURL = nil
            send(0)
        }
    }

    @ViewBuilder private var sending: some View {
        let urls = measure.issueURLs
        Section {
            ForEach(urls.indices, id: \.self) { index in
                Button(urls.count == 1 ? "Wyślij wyniki na GitHub" : "Wyślij część \(index + 1) z \(urls.count) na GitHub") {
                    send(index)
                }
            }
            DisclosureGroup("Inne sposoby i czyszczenie") {
                Button("Kopiuj ostatnie wyniki") { measure.copyLast() }
                ShareLink("Udostępnij ostatnie wyniki", item: measure.lastLog)
                if !link.log.isEmpty {
                    Button("Kopiuj raport połączenia") { UIPasteboard.general.string = ([link.state.text] + link.log).joined(separator: "\n") }
                }
                Button("Wyczyść wyniki", role: .destructive) { confirmClear = true }
                    .confirmationDialog("Usunąć wszystkie pomiary?", isPresented: $confirmClear, titleVisibility: .visible) {
                        Button("Usuń", role: .destructive) { measure.clear() }
                        Button("Wróć", role: .cancel) {}
                    }
            }
        } header: {
            Text("Wysyłanie")
        } footer: {
            Text("Raport jest publiczny i trzeba go zatwierdzić na stronie, która się otworzy.")
        }
    }

    private func button(_ title: String, _ kind: BandMeasure.Kind) -> some View {
        Button(measure.kind == kind ? "Zatrzymaj: \(kind.rawValue)" : title) { start(kind) }
            .disabled(measure.kind != nil && measure.kind != kind || measure.kind == nil && session.running != nil)
    }

    private func send(_ part: Int) {
        guard measure.issueURLs.indices.contains(part) else { return }
        measure.copyLast()
        opened = part
        openURL(measure.issueURLs[part])
    }

    /// Sprawdza po powrocie, czy zgłoszenie zostało zatwierdzone, i od razu otwiera następną część.
    private func confirm(_ part: Int) async {
        let urls = measure.issueURLs
        guard urls.indices.contains(part),
              let title = URLComponents(url: urls[part], resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "title" })?.value else { return }
        var isOnline = false
        for _ in 0..<3 {
            try? await Task.sleep(for: .seconds(3))
            guard let titles = await GitHubReport.recentTitles() else { continue }
            isOnline = true
            guard titles.contains(title) else { continue }
            guard part + 1 < urls.count else { return speaker.say("Raport dotarł na GitHub") }
            speaker.say("Część \(part + 1) dotarła. Otwieram następną")
            try? await Task.sleep(for: .seconds(3))
            return send(part + 1)
        }
        speaker.say(isOnline
                    ? "Raportu nie ma na GitHubie. Stuknij Wyślij wyniki na GitHub, a na stronie wybierz Create"
                    : "Nie mogę sprawdzić, czy raport dotarł, bo nie ma połączenia z GitHubem")
    }

    private func start(_ kind: BandMeasure.Kind) {
        if measure.kind != nil || measure.ringing { return measure.stop() }
        guard session.running == nil else { return speaker.say("Trwa timer. Zakończ go, a potem zacznij test") }
        last = kind
        measure.start(kind, preset: preset, speed: speed, in: session)
    }

    private static func sensitivity(_ position: Double) -> String {
        switch position {
        case 0: "Automatyczna"
        case 0.7: "Najmniejsza"
        case 0.6: "Mniejsza"
        case 0.4: "Większa"
        case 0.3: "Największa"
        default: "Średnia"
        }
    }
}

func speedText(_ speed: Double) -> String {
    speed == 1 ? "Zwykłe" : "\(Int(speed)) razy szybciej"
}
