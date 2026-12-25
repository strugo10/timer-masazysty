import SwiftUI
import UniformTypeIdentifiers

/// Bezpośrednie sterowanie wibracją przez Bluetooth: eksperyment dla opasek Xiaomi.
struct BandAdvancedView: View {
    @ObservedObject private var link = BandLink.shared
    @State private var settings = BandSettings.current
    @State private var speaker = Speaker()
    @State private var hasKey = BandKey.load() != nil
    @State private var choosingFolder = false
    /// Kilka urządzeń na koncie, użytkownik wybiera opaskę.
    @State private var candidates: [BandKeyFile.Found] = []

    var body: some View {
        Form {
            Section {
                Toggle("Steruj opaską bezpośrednio", isOn: Binding(
                    get: { settings.mode == .direct },
                    set: { settings.mode = $0 ? .direct : .notifications }
                ))
            } footer: {
                Text("Eksperyment dla opasek Xiaomi i Redmi. Pozwala ustawić długość i rytm wibracji. Aplikacja producenta może przejąć opaskę, więc podczas prób i sesji najlepiej ją zamknąć. Nie zamykaj tiny timer w przełączniku aplikacji. W czasie sesji dźwięki przy otwartej aplikacji słychać także w trybie cichym. Zwykłe powiadomienia też wibrują na opasce; gdy sterowanie zadziała, możesz je wyłączyć w aplikacji producenta.")
            }
            if settings.mode == .direct { direct }
        }
        .navigationTitle("Zaawansowane")
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(isPresented: $choosingFolder, allowedContentTypes: [.folder]) { result in
            if case .success(let folder) = result { Task { await searchKey(in: folder) } }
        }
        .onAppear {
            // Pomiar mógł zmienić ustawienia.
            settings = .current
            if settings.mode == .direct { link.connect() }
        }
        .onChange(of: settings) { old, new in BandView.save(new, replacing: old) }
    }

    @ViewBuilder private var direct: some View {
        Section {
            LabeledContent("Stan opaski", value: link.state.text)
            Button(link.state.isPending ? "Łączenie z opaską" : "Połącz ponownie") {
                speaker.say("Szukam opaski")
                Task { speaker.say(await link.reconnect().text) }
            }
            .disabled(link.state.isPending)
            Button("Sprawdź interwał 25 minut") {
                report(link.play(BandPlan.signal(SignalPlan.elapsed(25), settings), series: BandPlan.signalSeries(SignalPlan.elapsed(25), settings)))
            }
            Button("Sprawdź finisz") {
                report(link.play(BandPlan.finish(settings), series: BandPlan.finishSeries(settings)))
            }
            Button("Sprawdź koniec") {
                report(link.play(BandPlan.end(settings), series: BandPlan.endSeries(settings)))
            }
            if !link.log.isEmpty {
                Button("Kopiuj raport połączenia") {
                    UIPasteboard.general.string = ([Self.version, "Klucz: \(hasKey ? "zapisany" : "brak")", "Sposób: \(settings.method?.name ?? "bez testu")", link.state.text] + link.log).joined(separator: "\n")
                    speaker.say("Skopiowano")
                }
            }
        } footer: {
            Text("Raport zawiera przebieg łączenia i nazwy urządzeń Bluetooth połączonych z iPhone'em. Klucza w nim nie ma.")
        }
        Section {
            LabeledContent("Klucz opaski", value: hasKey ? "Zapisany" : "Brak")
            Button("Znajdź klucz w plikach Mi Fitness") { choosingFolder = true }
            ForEach(candidates, id: \.self) { found in
                Button("Użyj klucza: \(found.name)") { use(found.key) }
            }
            Button("Wklej klucz ze schowka") { pasteKey() }
            if hasKey {
                Button("Usuń klucz", role: .destructive) {
                    BandKey.delete()
                    hasKey = false
                    speaker.say("Usunięto klucz")
                }
            }
        } footer: {
            Text("Nowsze opaski, np. Redmi Band Pro, wpuszczają tylko z kluczem. Aplikacja Mi Fitness ma go w swoim folderze. Po stuknięciu „Znajdź klucz” wybierz Przeglądaj, Na moim iPhonie, Mi Fitness, a potem Otwórz. Tiny timer niczego tam nie zmienia i nic nie wysyła. Klucz zmienia się po usunięciu opaski z aplikacji Xiaomi. Jest przechowywany tylko na tym iPhonie.")
        }
        BandMethodTest(method: $settings.method, speaker: speaker)
        if settings.method == .call { buzzes } else { lengths }
    }

    @ViewBuilder private var buzzes: some View {
        Section {
            Button("Sprawdź rytm, serie po 2, 3 i 4") { report(link.play(series: [2, 3, 4])) }
            ChoiceRow(title: "Bzyknięcia na dziesięć minut", options: BandSettings.buzzCounts, selection: value(\.longBuzzes, 3)) { "\($0)" }
            ChoiceRow(title: "Bzyknięcia w serii na koniec", options: BandSettings.buzzCounts, selection: value(\.endBuzzes, 4)) { "\($0)" }
            ChoiceRow(title: "Przerwa między seriami", options: BandSettings.seriesPauses.filter { $0 >= (settings.timing == nil ? 800 : 300) }, selection: Binding(
                get: { BandSettings.seriesPauses.first { $0 >= settings.seriesPause } ?? 2000 }, set: { settings.pause = $0 }), text: Self.seconds)
            ChoiceRow(title: "Powtórzenia sygnału interwału", options: BandSettings.repeatOptions, selection: $settings.repeats) {
                $0 == 1 ? "1 raz" : "\($0) razy"
            }
            if let timing = settings.timing {
                LabeledContent("Zmierzony rytm", value: "co \(Self.seconds(timing.period)), długość \(Self.seconds(timing.buzz))")
                Button("Usuń zmierzony rytm", role: .destructive) { settings.timing = nil }
            } else {
                ChoiceRow(title: "Rytm opaski", options: BandSettings.rhythms, selection: value(\.rhythm, 750), text: Self.seconds)
            }
            ChoiceRow(title: "Poprawka czasu", options: BandSettings.trims, selection: value(\.trim, 0), text: Self.seconds)
        } header: {
            Text("Serie bzyknięć")
        } footer: {
            Text("Piątka i minuta to jedno bzyknięcie, finisz to pary. Jeśli ostatnie bzyknięcie jest ucięte we wszystkich seriach, zwiększ poprawkę czasu, a jeśli bywa dodatkowe, zmniejsz ją. Jeśli krótkie serie wychodzą dobrze, a długie nie, zmień rytm. Liczbę serii na finisz i koniec ustawia się na poprzednim ekranie.")
        }
    }

    /// Ustawienie, które w starszym zapisie nie istnieje.
    private func value(_ path: WritableKeyPath<BandSettings, Int?>, _ initial: Int) -> Binding<Int> {
        Binding(get: { settings[keyPath: path] ?? initial }, set: { settings[keyPath: path] = $0 })
    }

    @ViewBuilder private var lengths: some View {
        Section {
            ChoiceRow(title: "Krótka wibracja", options: BandSettings.shorts, selection: $settings.short, text: Self.seconds)
            ChoiceRow(title: "Długa wibracja", options: BandSettings.longs, selection: $settings.long, text: Self.seconds)
            ChoiceRow(title: "Przerwa między wibracjami", options: BandSettings.pauses, selection: $settings.pause, text: Self.seconds)
            ChoiceRow(title: "Powtórzenia sygnału interwału", options: BandSettings.repeatOptions, selection: $settings.repeats) {
                $0 == 1 ? "1 raz" : "\($0) razy"
            }
        } footer: {
            Text("Przy sposobie „Jak powiadomienie” długości nie działają. Przy połączeniu i szukaniu najkrótszy odcinek to 0,4 s. Liczbę wibracji na finisz (tutaj są to szybkie pary) i na koniec ustawia się na poprzednim ekranie. Zmiany działają od następnego rozpoczęcia lub wznowienia sesji.")
        }
    }

    private func report(_ sent: Bool) {
        guard sent else { return speaker.say(link.state.text) }
        Task { speaker.say(await link.result()) }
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
        hasKey = BandKey.save(key)
        guard hasKey else { return speaker.say("Nie udało się zapisać klucza") }
        speaker.say("Zapisano klucz. Łączę z opaską")
        Task { speaker.say(await link.reconnect().text) }
    }

    private static var version: String {
        let info = Bundle.main.infoDictionary
        return "tiny timer \(info?["CFBundleShortVersionString"] as? String ?? "?") (\(info?["CFBundleVersion"] as? String ?? "?"))"
    }

    /// Np. 0,25 s.
    private static func seconds(_ milliseconds: Int) -> String {
        "\((Double(milliseconds) / 1000).formatted(.number.locale(Locale(identifier: "pl")))) s"
    }
}
