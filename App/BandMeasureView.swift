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
    @State private var speed = 5.0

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
                Text("Zdejmij opaskę, połóż ją na miękkim, na przykład na złożonym ręczniku, i połóż na niej iPhone'a. Zamknij Mi Fitness i wstrzymaj muzykę. Po uruchomieniu niczego nie trzeba dotykać. Gdy weźmiesz iPhone'a do ręki, pomiar się wstrzyma, a po odłożeniu sam ruszy dalej i powtórzy przerwaną próbę. Po zakończeniu gra powtarzana melodia, rosnąca, gdy się udało, a opadająca, gdy nie. Milknie, gdy podniesiesz iPhone'a lub w niego stukniesz, i wtedy słychać wynik. Stuknięcie dwoma palcami dwa razy zatrzymuje lub powtarza ostatni pomiar.")
            }
            Section {
                button("Szukaj najlepszego miejsca", .place)
                button("Zrób wszystkie pomiary, około \(12 + Int((Double(preset.minutes) / speed).rounded(.up))) min", .everything)
            } header: {
                Text("Pomiary")
            } footer: {
                Text("Przy szukaniu miejsca im wyższy ton, tym lepszy odczyt; podwójny ton to najlepsze miejsce do tej pory, a krótki niski dźwięk oznacza ruch telefonu. Wszystkie pomiary ustawiają czułość i rytm, sprawdzają trzy rodzaje wibracji, sygnały i cały timer wybrany na ekranie głównym. Najlepiej włączyć tryb samolotowy z włączonym Bluetoothem i zadbać o ciszę. Mikrofon mierzy tylko siłę drgań, dźwięk nie jest nagrywany.")
            }
            Section {
                DisclosureGroup("Pojedyncze pomiary") {
                    button("Ustaw czułość", .sensitivity)
                    button("Zmierz rytm i ustaw wibracje", .all)
                    button("Sprawdź trzy rodzaje wibracji", .lengths)
                    button("Sprawdź sygnały: 27 minut, finisz, koniec", .signals)
                    button("Zmierz timer \(durationText(preset.minutes))", .timer)
                }
                DisclosureGroup("Ustawienia testów") {
                    ChoiceRow(title: "Tempo timera w pomiarach", options: [1, 2, 3, 4, 5], selection: $speed) { speedText($0) }
                    ChoiceRow(title: "Tempo zegara na ekranie głównym", options: [1, 2, 3, 4, 5], selection: $session.testSpeed) { speedText($0) }
                    ChoiceRow(title: "Czujnik", options: BandMeasure.Sensor.allCases, selection: $measure.sensor) { $0.name }
                    ChoiceRow(title: "Czułość", options: BandMeasure.positions, selection: $measure.position) { Self.sensitivity($0) }
                }
            } footer: {
                Text("Przyspieszony zegar na ekranie głównym wyłącza się po zamknięciu aplikacji.")
            }
            if !measure.results.isEmpty {
                Section("Wyniki, od najnowszego") {
                    ForEach(Array(measure.results.enumerated()), id: \.offset) { Text($0.element) }
                }
            }
            if !measure.lines.isEmpty, measure.kind == nil { sending }
        }
        .navigationTitle("Pomiary i testy")
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityAction(.magicTap) { start(last) }
        .onAppear { if BandSettings.current.mode == .direct { link.connect() } }
        .onDisappear { measure.stop() }
        .onChange(of: scenePhase) { _, phase in if phase == .background { measure.stop() } }
    }

    @ViewBuilder private var sending: some View {
        let urls = measure.issueURLs
        Section {
            ForEach(Array(urls.enumerated()), id: \.offset) { index, url in
                Button(urls.count == 1 ? "Wyślij wyniki na GitHub" : "Wyślij część \(index + 1) z \(urls.count) na GitHub") {
                    measure.copyLast()
                    openURL(url)
                }
            }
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
        } header: {
            Text("Wysyłanie")
        } footer: {
            Text("Na GitHub trafia tylko ostatni pomiar; wyłącz przedtem tryb samolotowy. Zgłoszenie jest publiczne. Zawiera pomiary, model iPhone'a i opaski oraz wersję iOS, bez klucza i nazw urządzeń. Trzeba je jeszcze zatwierdzić na stronie, która się otworzy.")
        }
    }

    private func button(_ title: String, _ kind: BandMeasure.Kind) -> some View {
        Button(measure.kind == kind ? "Zatrzymaj: \(kind.rawValue)" : title) { start(kind) }
            .disabled(measure.kind != nil && measure.kind != kind || session.running?.isPaused == false)
    }

    private func start(_ kind: BandMeasure.Kind) {
        guard session.running?.isPaused != false else { return }
        last = kind
        measure.start(kind, preset: preset, speed: speed)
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
