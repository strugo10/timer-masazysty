import SwiftUI

struct BandMeasureView: View {
    @EnvironmentObject private var store: TimerStore
    @EnvironmentObject private var session: MassageSession
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    @ObservedObject private var link = BandLink.shared
    @StateObject private var measure = BandMeasure()
    @State private var confirmClear = false
    /// Ostatnio uruchomiony pomiar, który powtarza magiczne stuknięcie.
    @State private var last = BandMeasure.Kind.place
    @AppStorage("measureSpeed") private var speed = 5.0
    @State private var hasToken = GitHubReport.token != nil
    @State private var speaker = Speaker()
    /// Część raportu otwarta w przeglądarce, która po powrocie ma być już na GitHubie.
    @State private var opened: Int?
    /// Test wybrany na ekranie głównym rusza od razu.
    var startsTest = false

    private var preset: TimerPreset { store.presets[store.selected] }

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
                Text("Połóż iPhone'a na zdjętej opasce i poczekaj na melodię.")
            }
            Section {
                button("Test automatyczny", .auto)
                NavigationLink("Test przycisków i ruchów opaski") { BandInputView() }.disabled(measure.kind != nil)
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
                    button("Test sesji \(preset.text), \(speedText(speed).lowercased())", .session)
                    button("Zmierz rytm opaski", .all)
                }
                DisclosureGroup("Ustawienia pomiarów") {
                    ChoiceRow(title: "Tempo testu sesji", options: [1, 2, 3, 4, 5], selection: $speed) { speedText($0) }
                    ChoiceRow(title: "Tempo zegara na ekranie głównym", options: [1, 2, 3, 4, 5], selection: $session.testSpeed) { speedText($0) }
                    ChoiceRow(title: "Czujnik", options: BandMeasure.Sensor.allCases, selection: $measure.sensor) { $0.name }
                    ChoiceRow(title: "Czułość", options: BandMeasure.positions, selection: $measure.position) { Self.sensitivity($0) }
                }
                DisclosureGroup("Wysyłanie bez zatwierdzania") {
                    LabeledContent("Token GitHuba", value: hasToken ? "Zapisany" : "Brak")
                    if hasToken {
                        Button("Usuń token", role: .destructive) {
                            GitHubReport.save(nil)
                            hasToken = false
                        }
                    } else {
                        Button("Utwórz token na GitHubie") { openURL(GitHubReport.tokenPage) }
                        Button("Wklej token ze schowka") { pasteToken() }
                    }
                }
            }
        }
        .navigationTitle("Pomiary i testy")
        .navigationBarTitleDisplayMode(.inline)
        .contextHelp(.measure)
        .accessibilityAction(.magicTap) { start(last) }
        .task {
            if BandSettings.current.mode == .direct { link.connect() }
            guard startsTest, measure.kind == nil else { return }
            for _ in 0..<40 where link.state != .ready { try? await Task.sleep(for: .milliseconds(250)) }
            if !Task.isCancelled { start(.auto) }
        }
        .onDisappear { measure.stop() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background, measure.kind != .session, measure.kind != .auto { measure.stop() }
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

    private func pasteToken() {
        guard let token = GitHubReport.token(in: UIPasteboard.general.string ?? "") else { return speaker.say("W schowku nie ma tokenu GitHuba") }
        GitHubReport.save(token)
        Task {
            hasToken = await GitHubReport.tokenWorks()
            if hasToken { UIPasteboard.general.string = "" } else { GitHubReport.save(nil) }
            speaker.say(hasToken ? "Gotowe. Wyniki będą wysyłane same" : "GitHub odrzucił token albo nie ma internetu")
        }
    }

    private func start(_ kind: BandMeasure.Kind) {
        if measure.kind != nil || measure.ringing { return measure.stop() }
        guard session.running == nil else { return }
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
