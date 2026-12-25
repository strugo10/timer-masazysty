import SwiftUI

/// Wibracje na opasce lub zegarku dowolnej firmy, przez powiadomienia.
struct BandView: View {
    @EnvironmentObject private var session: MassageSession
    @State private var settings = BandSettings.current
    @State private var speaker = Speaker()

    var body: some View {
        Form {
            Section {
                Toggle("Wibracje na opasce", isOn: Binding(
                    get: { settings.mode != .off },
                    set: { settings.mode = $0 ? .notifications : .off }
                ))
            } footer: {
                Text(settings.mode == .direct
                     ? "Włączone jest sterowanie bezpośrednie z ekranu „Zaawansowane”. Gdy opaska nie jest połączona przy rozpoczęciu sesji, sygnały idą przez powiadomienia według ustawień poniżej."
                     : "Działa z opaskami i zegarkami, które pokazują powiadomienia z iPhone'a. Każde powiadomienie to jedna wibracja, więc sygnały rozróżnia się po ich liczbie. Długość wibracji ustala sama opaska.")
            }
            if settings.mode != .off {
                Section {
                    ChoiceRow(title: "Wibracje przy interwale", options: BandSettings.signalCounts, selection: $settings.signalCount) {
                        $0 == 0 ? "Tyle, ile elementów ma sygnał" : "\($0)"
                    }
                    ChoiceRow(title: "Wibracje na finisz", options: BandSettings.counts, selection: $settings.finishCount) { "\($0)" }
                    ChoiceRow(title: "Wibracje na koniec", options: BandSettings.counts, selection: $settings.endCount) { "\($0)" }
                    ChoiceRow(title: "Odstęp między wibracjami", options: BandSettings.gaps, selection: $settings.gap) { "\($0) s" }
                } footer: {
                    Text("Każda dodatkowa wibracja to osobne powiadomienie na iPhonie. Przy bardzo gęstych interwałach może zabraknąć na nie miejsca. Zmiany działają od następnego rozpoczęcia lub wznowienia sesji.")
                }
                Section {
                    ForEach(BandSignal.allCases, id: \.self) { signal in
                        Button("\(signal.name), \(vibrationsText(settings.count(for: signal)))") {
                            Task { speaker.say(await session.sendBandTest(signal, settings)) }
                        }
                    }
                } header: {
                    Text("Próby przez powiadomienia")
                } footer: {
                    Text("Po stuknięciu zablokuj telefon. Pierwsza wibracja przyjdzie po 10 sekundach, a ostatniej towarzyszy dźwięk na iPhonie. Gdy opaska gubi wibracje, zwiększ odstęp.")
                }
                Section {
                    Text("1. Połącz opaskę z iPhone'em w aplikacji jej producenta.")
                    Text("2. W Ustawieniach iPhone'a wybierz Bluetooth, Więcej informacji przy opasce i włącz „Udostępniaj powiadomienia systemowe”. Niektóre opaski nie mają tej pozycji.")
                    Text("3. W aplikacji producenta włącz powiadomienia z aplikacji, a na liście zaznacz tiny timer. Jeśli go tam nie ma, najpierw wyślij próbę.")
                    Text("4. Wyłącz na opasce tryb Nie przeszkadzać, a na czas sesji także tryb skupienia na iPhonie.")
                } header: {
                    Text("Gdy opaska nie wibruje")
                }
            }
            Section {
                ChoiceRow(title: "Tempo zegara", options: [1, 2, 3, 4, 5], selection: $session.testSpeed) { speedText($0) }
                if settings.mode == .direct {
                    NavigationLink("Pomiar wibracji iPhone'em") { BandMeasureView() }
                }
            } header: {
                Text("Testy")
            } footer: {
                Text("Przyspieszony zegar dotyczy następnych sesji na ekranie głównym i wyłącza się po zamknięciu aplikacji. Pomiar wymaga sterowania bezpośredniego z ekranu „Zaawansowane”.")
            }
            Section {
                NavigationLink("Zaawansowane") { BandAdvancedView() }
            }
        }
        .navigationTitle("Opaska")
        .navigationBarTitleDisplayMode(.inline)
        // Tryb mógł się zmienić na ekranie zaawansowanym.
        .onAppear { settings = .current }
        .onChange(of: settings) { old, new in BandView.save(new, replacing: old) }
    }

    static func save(_ new: BandSettings, replacing old: BandSettings) {
        BandSettings.current = new
        guard old.mode != new.mode else { return }
        if new.mode == .direct { BandLink.shared.connect() } else { BandLink.shared.disconnect() }
    }
}
