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
                    LabeledContent("Stan opaski", value: link.state.text)
                }
            }
            if settings.mode == .notifications { notifications }
            if settings.mode == .direct {
                direct
                Section { NavigationLink("Test przycisków i ruchów opaski", value: Route.bandInput) }
                BandButtonRows()
            }
            Section {
                NavigationLink("Sterowanie przez Bluetooth", value: Route.advanced)
            }
        }
        .navigationTitle("Opaska")
        .navigationBarTitleDisplayMode(.inline)
        .contextHelp(.band)
        // Tryb mógł się zmienić na ekranie sterowania.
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
            Text("Po stuknięciu zablokuj telefon. Pierwsza wibracja przyjdzie po 10 sekundach.")
        }
    }

    @ViewBuilder private var direct: some View {
        Section {
            row("Wibracja na minutę", BandSettings.minuteOptions, \.minute, \.minuteBuzzes)
            row("Wibracja na pięć minut", settings.fiveOptions, \.five, \.fiveBuzzes)
            row("Wibracja na dziesięć minut", settings.tenOptions, \.ten, \.longBuzzes)
            ChoiceRow(title: "Wibracja na finisz", options: BandSettings.counts, selection: $settings.finishCount, hint: Self.hint,
                      activate: { test(BandPlan.finish(settings)) }) { BandSettings.finishText($0) }
            ChoiceRow(title: "Wibracja na koniec", options: settings.endOptions,
                      selection: Binding(get: { settings.ending }, set: { settings.endLength = $0 }), hint: Self.hint,
                      activate: { test(BandPlan.end(settings)) }) { settings.endText($0) }
            ChoiceRow(title: "Przerwa między częściami sygnału", options: BandSettings.pauses, selection: $settings.pause, text: Self.seconds)
        } header: {
            Text("Wibracje sygnałów")
        } footer: {
            Text("Przykład: 16 minut to wibracja na dziesięć minut, potem na pięć i na minutę.")
        }
        Section("Próby") {
            Button("Wypróbuj sygnał 16 minut") { test(BandPlan.signal(SignalPlan.elapsed(16), settings)) }
            Button("Wypróbuj finisz") { test(BandPlan.finish(settings)) }
            Button("Wypróbuj koniec") { test(BandPlan.end(settings)) }
            Button("Przywróć domyślne wibracje") {
                settings.minuteBuzzes = nil
                settings.fiveBuzzes = nil
                settings.longBuzzes = nil
                settings.endLength = nil
                settings.finishCount = 2
                settings.pause = 700
                speaker.say("Przywrócono domyślne wibracje")
            }
        }
    }

    private static let hint = "Stuknij dwukrotnie, aby wypróbować"

    private func row(_ title: String, _ options: [Int], _ used: KeyPath<BandSettings, Int>, _ saved: WritableKeyPath<BandSettings, Int?>) -> some View {
        ChoiceRow(title: title, options: options,
                  selection: Binding(get: { settings[keyPath: used] }, set: { settings[keyPath: saved] = $0 }), hint: Self.hint,
                  activate: { test([BandPlan.beat(settings[keyPath: used])]) }) { BandSettings.text($0) }
    }

    private func test(_ beats: [BandBeat]) {
        guard link.play(beats) else { return speaker.say(link.state.text) }
        Task { speaker.say(await link.result()) }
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
