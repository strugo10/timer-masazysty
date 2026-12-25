import SwiftUI

/// Wibracje na opasce lub zegarku: przez powiadomienia (dowolna firma) albo bezpośrednio przez Bluetooth (Xiaomi).
struct BandView: View {
    @EnvironmentObject private var session: MassageSession
    @ObservedObject private var link = BandLink.shared
    @State private var settings = BandSettings.current
    @State private var speaker = Speaker()

    var body: some View {
        Form {
            Section {
                Toggle("Wibracje na opasce", isOn: Binding(
                    get: { settings.mode != .off },
                    set: { settings.mode = $0 ? .notifications : .off }
                ))
                if settings.mode == .direct {
                    LabeledContent("Sterowanie bezpośrednie", value: link.state.text)
                }
            } footer: {
                Text(settings.mode == .direct
                     ? "Dźwięki sesji odtwarza sama aplikacja, także przy zablokowanym ekranie i w trybie cichym, a powiadomienia zostają w zapasie, bo opaska wibrowałaby na nie drugi raz. Nie zamykaj tiny timer w przełączniku aplikacji."
                     : "Działa z opaskami i zegarkami, które pokazują powiadomienia z iPhone'a. Każde powiadomienie to jedna wibracja, więc sygnały rozróżnia się po ich liczbie.")
            }
            if settings.mode == .notifications { notifications }
            if settings.mode == .direct { direct }
            Section {
                NavigationLink("Gdy opaska nie wibruje") { BandHelpView() }
                NavigationLink("Zaawansowane") { BandAdvancedView() }
            }
        }
        .navigationTitle("Opaska")
        .navigationBarTitleDisplayMode(.inline)
        // Tryb mógł się zmienić na ekranie zaawansowanym.
        .onAppear {
            settings = .current
            if settings.mode == .direct { link.connect() }
        }
        .onChange(of: settings) { old, new in BandView.save(new, replacing: old) }
    }

    @ViewBuilder private var notifications: some View {
        Section {
            ChoiceRow(title: "Wibracje przy interwale", options: BandSettings.signalCounts, selection: $settings.signalCount) {
                $0 == 0 ? "Tyle, ile elementów ma sygnał" : "\($0)"
            }
            ChoiceRow(title: "Wibracje na finisz", options: BandSettings.counts, selection: $settings.finishCount) { "\($0)" }
            ChoiceRow(title: "Wibracje na koniec", options: BandSettings.counts, selection: $settings.endCount) { "\($0)" }
            ChoiceRow(title: "Odstęp między wibracjami", options: BandSettings.gaps, selection: $settings.gap) { "\($0) s" }
        } header: {
            Text("Sygnały")
        } footer: {
            Text("Zmiany działają od następnego rozpoczęcia lub wznowienia sesji. Przy bardzo gęstych interwałach może zabraknąć miejsca na dodatkowe wibracje.")
        }
        Section {
            ForEach(BandSignal.allCases, id: \.self) { signal in
                Button("\(signal.name), \(vibrationsText(settings.count(for: signal)))") {
                    Task { speaker.say(await session.sendBandTest(signal, settings)) }
                }
            }
        } header: {
            Text("Próby")
        } footer: {
            Text("Po stuknięciu zablokuj telefon. Pierwsza wibracja przyjdzie po 10 sekundach, a ostatniej towarzyszy dźwięk na iPhonie. Gdy opaska gubi wibracje, zwiększ odstęp.")
        }
    }

    @ViewBuilder private var direct: some View {
        Section {
            ChoiceRow(title: "Zapis minut", options: BandStyle.allCases, selection: value(\.style, .series)) { $0.name }
            if settings.style == .lengths {
                ChoiceRow(title: "Długa wibracja", options: BandSettings.longWaves, selection: value(\.longWave, 2000), text: Self.seconds)
            } else {
                ChoiceRow(title: "Bzyknięcia na dziesięć minut", options: BandSettings.buzzCounts, selection: value(\.longBuzzes, settings.style == .mixed ? 5 : 3)) { "\($0)" }
            }
            ChoiceRow(title: "Pary na finisz", options: BandSettings.counts, selection: $settings.finishCount) { "\($0)" }
            ChoiceRow(title: settings.style == .lengths ? "Długie wibracje na koniec" : settings.style == .mixed ? "Długość dzwonka na koniec, serie" : "Serie na koniec", options: BandSettings.counts, selection: $settings.endCount) { "\($0)" }
            if settings.style != .lengths {
                ChoiceRow(title: "Bzyknięcia w serii na koniec", options: BandSettings.buzzCounts, selection: value(\.endBuzzes, settings.style == .mixed ? 6 : 4)) { "\($0)" }
            }
            ChoiceRow(title: "Przerwa między elementami", options: BandSettings.pauses, selection: $settings.pause, text: Self.seconds)
        } header: {
            Text("Sygnały")
        } footer: {
            Text(settings.style == .lengths
                 ? "Dziesięć minut to długa wibracja, pięć średnia (0,7 s), a minuta krótka jak stuknięcie (0,1 s). 27 minut to dwie długie, średnia i dwie krótkie. Finisz to pary średnich, a koniec wibracje o sekundę dłuższe od długiej."
                 : settings.style == .mixed
                 ? "Minuta to krótkie stuknięcie, pięć minut dwa bzyknięcia, a dziesięć dłuższa seria. Finisz to co najmniej dwie pary bzyknięć, a koniec jeden długi dzwonek bez przerw."
                 : "Dziesięć minut to seria bzyknięć, a pięć minut i minuta to pojedyncze. 25 minut to dwie serie i jedno bzyknięcie.")
        }
        Section("Próby") {
            Button("Sprawdź interwał, 27 minut") { test(BandPlan.signal(SignalPlan.elapsed(27), settings)) }
            Button("Sprawdź finisz") { test(BandPlan.finish(settings)) }
            Button("Sprawdź koniec") { test(BandPlan.end(settings)) }
        }
    }

    private func test(_ beats: [BandBeat]) {
        guard link.play(beats) else { return speaker.say(link.state.text) }
        Task { speaker.say(await link.result()) }
    }

    /// Ustawienie, które w starszym zapisie nie istnieje.
    private func value<Value>(_ path: WritableKeyPath<BandSettings, Value?>, _ initial: Value) -> Binding<Value> {
        Binding(get: { settings[keyPath: path] ?? initial }, set: { settings[keyPath: path] = $0 })
    }

    /// Np. 0,5 s.
    private static func seconds(_ milliseconds: Int) -> String {
        "\((Double(milliseconds) / 1000).formatted(.number.locale(Locale(identifier: "pl")))) s"
    }

    static func save(_ new: BandSettings, replacing old: BandSettings) {
        BandSettings.current = new
        guard old.mode != new.mode else { return }
        if new.mode == .direct { BandLink.shared.connect() } else { BandLink.shared.disconnect() }
    }
}

struct BandHelpView: View {
    var body: some View {
        List {
            Text("1. Połącz opaskę z iPhone'em w aplikacji jej producenta.")
            Text("2. W Ustawieniach iPhone'a wybierz Bluetooth, Więcej informacji przy opasce i włącz „Udostępniaj powiadomienia systemowe”. Niektóre opaski nie mają tej pozycji.")
            Text("3. W aplikacji producenta włącz powiadomienia z aplikacji, a na liście zaznacz tiny timer. Jeśli go tam nie ma, najpierw wyślij próbę.")
            Text("4. Wyłącz na opasce tryb Nie przeszkadzać, a na czas sesji także tryb skupienia na iPhonie.")
        }
        .navigationTitle("Gdy opaska nie wibruje")
        .navigationBarTitleDisplayMode(.inline)
    }
}
