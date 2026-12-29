import SwiftUI
import UniformTypeIdentifiers

/// Wszystkie opaski: sposób działania, lista połączonych przez Bluetooth i ustawienia powiadomień dla dowolnej firmy.
struct BandsView: View {
    @EnvironmentObject private var session: MassageSession
    @ObservedObject private var hub = BandHub.shared
    @State private var settings = BandSettings.current
    @State private var speaker = Speaker()

    var body: some View {
        Form {
            Section {
                ChoiceRow(title: "Wibracje na opaskach", options: [.off, .notifications, .direct], selection: $settings.mode) { Self.name($0) }
            } footer: {
                Text(Self.footer(settings.mode))
            }
            switch settings.mode {
            case .off: EmptyView()
            case .notifications: notifications
            case .direct:
                bands
                reminders
            }
        }
        .navigationTitle("Opaski")
        .navigationBarTitleDisplayMode(.inline)
        .contextHelp(.band)
        .onAppear { if settings.mode == .direct { hub.connect() } }
        .onChange(of: settings) { old, new in
            BandSettings.current = new
            guard old.mode != new.mode else { return }
            if new.mode == .direct { hub.connect() } else { hub.disconnectAll() }
            hub.refresh()
        }
    }

    private static func name(_ mode: BandSettings.Mode) -> String {
        switch mode {
        case .off: "Wyłączone"
        case .notifications: "Przez powiadomienia"
        case .direct: "Przez Bluetooth"
        }
    }

    private static func footer(_ mode: BandSettings.Mode) -> String {
        switch mode {
        case .off: "Opaski nie dostają żadnych sygnałów."
        case .notifications: "Działa z każdą opaską i zegarkiem, które pokazują powiadomienia z iPhone'a."
        case .direct: "Każda opaska ma własne wibracje, przyciski i testy. Kilka może działać naraz."
        }
    }

    @ViewBuilder private var bands: some View {
        Section {
            ForEach(hub.links, id: \.id) { BandRow(link: $0) }
            if hub.links.isEmpty { LabeledContent("Opaski", value: hub.state == .idle ? "Brak" : hub.state.text) }
            Button("Szukaj opasek") {
                speaker.say("Szukam opasek")
                hub.searchForNew()
                Task {
                    try? await Task.sleep(for: .seconds(13))
                    let names = hub.links.map { "\($0.name): \($0.state.text)" }
                    speaker.say(names.isEmpty ? BandLink.State.notFound.text : names.joined(separator: ". "))
                }
            }
        } header: {
            Text("Moje opaski")
        } footer: {
            Text("Najpierw połącz opaskę z iPhone'em w aplikacji jej producenta. Potem pojawi się tutaj sama.")
        }
    }

    private var reminders: some View {
        Section {
            ChoiceRow(title: "Niski stan baterii", options: BatteryReminder.limits, selection: $hub.lowBattery) { $0 == 0 ? "Wyłączone" : "Od \($0) procent" }
            ChoiceRow(title: "Rozłączona opaska", options: BandHub.lostOptions, selection: $hub.lostAfter) { $0 == 0 ? "Wyłączone" : "Po \($0) min" }
        } header: {
            Text("Przypomnienia o opaskach")
        } footer: {
            Text("Przychodzą jako powiadomienia. O rozłączeniu słychać też przy rozpoczynaniu timera. Dotyczą tylko opasek, których używasz.")
        }
    }

    @ViewBuilder private var notifications: some View {
        Section("Sygnały") {
            ChoiceRow(title: "Wibracje przy interwale", options: BandSettings.signalCounts, selection: $settings.signalCount) {
                $0 == 0 ? "Tyle, ile elementów ma sygnał" : "\($0)"
            }
            ChoiceRow(title: "Wibracje na finisz", options: BandSettings.counts, selection: $settings.finishCount) { "\($0)" }
            ChoiceRow(title: "Wibracje na koniec", options: BandSettings.counts, selection: $settings.endCount) { "\($0)" }
            ChoiceRow(title: "Odstęp między wibracjami", options: BandSettings.gaps, selection: $settings.gap) { "\($0) s" }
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
}

private struct BandRow: View {
    @ObservedObject var link: BandLink
    @ObservedObject private var hub = BandHub.shared

    var body: some View {
        NavigationLink(value: Route.band(link.id)) {
            VStack(alignment: .leading) {
                Text(link.name).font(.headline)
                Text(hub.isOn(link) ? link.state.text + (link.battery.map { ", bateria \($0.spoken)" } ?? "") : "Wyłączona").font(.subheadline).foregroundStyle(Color.secondary)
            }
        }
    }
}

/// Jedna opaska połączona przez Bluetooth: połączenie, wibracje, przyciski i jej testy.
struct BandView: View {
    @ObservedObject var link: BandLink
    @ObservedObject private var hub = BandHub.shared
    @State private var speaker = Speaker()
    @State private var hasKey = false
    @State private var choosingFolder = false
    @State private var confirmsRemoval = false
    @State private var confirmsRestart = false
    /// Kilka urządzeń na koncie, użytkownik wybiera opaskę.
    @State private var candidates: [BandKeyFile.Found] = []

    private var settings: BandSettings { link.settings }

    var body: some View {
        Form {
            Section {
                LabeledContent("Stan", value: hub.isOn(link) ? link.state.text : "Wyłączona")
                if hub.isOn(link) { LabeledContent("Bateria", value: link.battery?.spoken ?? "Brak odczytu") }
                Toggle("Używaj tej opaski", isOn: Binding(get: { hub.isOn(link) }, set: { hub.set(link, on: $0) }))
            }
            if hub.isOn(link) {
                Section {
                    Button(link.isCalled ? "Zakończ przywoływanie" : "Przywołaj opaskę") { if !link.callBand() { speaker.say(link.state.text) } }
                } footer: {
                    Text("Opaska wibruje przez 15 sekund, żeby dało się ją znaleźć.")
                }
                vibrations
                Section {
                    NavigationLink("Test przycisków i ruchów", value: Route.bandInput(link.id))
                    NavigationLink("Test wibracji, iPhone na opasce", value: Route.measure(link.id))
                } header: {
                    Text("Testy tej opaski")
                } footer: {
                    if link.isHuami, settings.way == nil { Text("Zacznij od testu wibracji, pozycja Dobierz wibracje. Aplikacja sprawdzi, co ta opaska przyjmuje.") }
                }
                BandButtonRows(control: link.control)
            }
            connection
            if hub.isOn(link) { advanced }
        }
        .navigationTitle(link.name)
        .navigationBarTitleDisplayMode(.inline)
        .contextHelp(.bandDevice)
        .fileImporter(isPresented: $choosingFolder, allowedContentTypes: [.folder]) { result in
            if case .success(let folder) = result { Task { await searchKey(in: folder) } }
        }
        .onAppear {
            hasKey = link.hasKey
            link.connect()
            link.request(.battery)
        }
    }

    // MARK: Wibracje

    @ViewBuilder private var vibrations: some View {
        Section {
            row("Wibracja na minutę", BandSettings.minuteOptions, \.minute, \.minuteBuzzes)
            row("Wibracja na pięć minut", settings.fiveOptions, \.five, \.fiveBuzzes)
            row("Wibracja na dziesięć minut", settings.tenOptions, \.ten, \.longBuzzes)
            ChoiceRow(title: "Wibracja na finisz", options: BandSettings.counts, selection: $link.settings.finishCount, hint: Self.hint,
                      activate: { test(BandPlan.finish(settings)) }) { BandSettings.finishText($0) }
            ChoiceRow(title: "Wibracja na koniec", options: settings.endOptions,
                      selection: Binding(get: { settings.ending }, set: { link.settings.endLength = $0 }), hint: Self.hint,
                      activate: { test(BandPlan.end(settings)) }) { settings.endText($0) }
            ChoiceRow(title: "Przerwa między częściami sygnału", options: BandSettings.pauses, selection: $link.settings.pause, text: Self.seconds)
            if link.isHuami {
                ChoiceRow(title: "Sposób wibracji", options: BandHuami.Way.allCases,
                          selection: Binding(get: { settings.way ?? .pattern }, set: { link.settings.way = $0 }), hint: Self.hint,
                          activate: { test([.buzzes(3)]) }) { $0.name }
            }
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
                link.settings.minuteBuzzes = nil
                link.settings.fiveBuzzes = nil
                link.settings.longBuzzes = nil
                link.settings.endLength = nil
                link.settings.finishCount = 2
                link.settings.pause = 700
                speaker.say("Przywrócono domyślne wibracje")
            }
        }
    }

    private static let hint = "Stuknij dwukrotnie, aby wypróbować"

    private func row(_ title: String, _ options: [Int], _ used: KeyPath<BandSettings, Int>, _ saved: WritableKeyPath<BandSettings, Int?>) -> some View {
        ChoiceRow(title: title, options: options,
                  selection: Binding(get: { link.settings[keyPath: used] }, set: { link.settings[keyPath: saved] = $0 }), hint: Self.hint,
                  activate: { test([BandPlan.beat(link.settings[keyPath: used])]) }) { BandSettings.text($0) }
    }

    private func test(_ beats: [BandBeat]) {
        guard link.play(beats) else { return speaker.say(link.state.text) }
        Task { speaker.say(await link.result()) }
    }

    /// Np. 0,5 s.
    private static func seconds(_ milliseconds: Int) -> String {
        "\((Double(milliseconds) / 1000).formatted(.number.locale(Locale(identifier: "pl")))) s"
    }

    // MARK: Zaawansowane

    private var advanced: some View {
        Section {
            if link.isHuami {
                Button("Uruchom opaskę ponownie") { confirmsRestart = true }
                    .confirmationDialog("Uruchomić opaskę ponownie?", isPresented: $confirmsRestart, titleVisibility: .visible) {
                        Button("Uruchom ponownie") {
                            speaker.say(link.restart() ? "Wysłano polecenie. Opaska wróci po około minucie" : "Ta opaska nie przyjmuje teraz tego polecenia", after: 0.6)
                        }
                        Button("Wróć", role: .cancel) {}
                    }
            }
        } header: {
            Text("Zaawansowane")
        } footer: {
            Text(link.isHuami ? "Dane i ustawienia opaski zostają. Połączenie wraca samo." : "Tej opaski nie da się uruchomić ponownie z aplikacji. Zrobisz to w jej menu: Ustawienia, potem Uruchom ponownie.")
        }
    }

    // MARK: Połączenie

    private var connection: some View {
        Section {
            if let family = link.family { LabeledContent("Rodzaj", value: family.name) }
            Button(link.state.isPending ? "Łączenie z opaską" : "Połącz ponownie") {
                speaker.say("Łączę z opaską")
                Task { speaker.say(await link.reconnect().text) }
            }
            .disabled(link.state.isPending || !hub.isOn(link))
            LabeledContent("Klucz opaski", value: hasKey ? "Zapisany" : link.isHuami ? "Brak, zwykle niepotrzebny" : "Brak")
            if hasKey {
                Button("Usuń klucz", role: .destructive) {
                    BandKey.delete(link.id)
                    hasKey = false
                    speaker.say("Usunięto klucz")
                }
            } else {
                if !link.isHuami { Button("Znajdź klucz w plikach Mi Fitness") { choosingFolder = true } }
                ForEach(candidates, id: \.self) { found in
                    Button("Użyj klucza: \(found.name)") { use(found.key) }
                }
                Button("Wklej klucz ze schowka") { pasteKey() }
            }
            if !link.log.isEmpty {
                Button("Kopiuj raport połączenia") {
                    UIPasteboard.general.string = (["\(AppInfo.header), \(link.name)", link.state.text] + link.log).joined(separator: "\n")
                    speaker.say("Skopiowano")
                }
            }
            Button("Usuń opaskę z listy", role: .destructive) { confirmsRemoval = true }
                .confirmationDialog("Usunąć opaskę razem z jej ustawieniami i kluczem?", isPresented: $confirmsRemoval, titleVisibility: .visible) {
                    Button("Usuń", role: .destructive) {
                        Navigator.shared.path.removeAll { $0 == .band(link.id) }
                        hub.remove(link)
                    }
                    Button("Wróć", role: .cancel) {}
                }
        } header: {
            Text("Połączenie")
        } footer: {
            Text("Usunięta opaska wróci na listę, jeśli nadal jest połączona z iPhone'em. Żeby jej tylko nie używać, wyłącz ją na górze ekranu.")
        }
    }

    private func pasteKey() {
        guard let key = BandCrypto.key(from: UIPasteboard.general.string ?? "") else {
            return speaker.say("W schowku nie ma jednego klucza o długości 32 znaków")
        }
        use(key)
    }

    private func searchKey(in folder: URL) async {
        speaker.say("Szukam klucza")
        let result = await Task.detached {
            let allowed = folder.startAccessingSecurityScopedResource()
            defer { if allowed { folder.stopAccessingSecurityScopedResource() } }
            return BandKeyFile.search(folder)
        }.value
        result.notes.forEach(link.note)
        candidates = []
        switch result.keys.count {
        case 0: speaker.say("Nie znaleziono klucza w tym folderze. Szczegóły są w raporcie połączenia")
        case 1: use(result.keys[0].key)
        default:
            candidates = result.keys
            speaker.say("Znaleziono kilka urządzeń. Wybierz opaskę z listy pod przyciskiem")
        }
    }

    private func use(_ key: [UInt8]) {
        candidates = []
        hasKey = BandKey.save(key, for: link.id)
        guard hasKey else { return speaker.say("Nie udało się zapisać klucza") }
        speaker.say("Zapisano klucz. Łączę z opaską")
        Task { speaker.say(await link.reconnect().text) }
    }
}
