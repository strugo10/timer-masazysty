import SwiftUI

/// Bezpośrednie sterowanie wibracją przez Bluetooth: eksperyment dla opasek Xiaomi.
struct BandAdvancedView: View {
    @ObservedObject private var link = BandLink.shared
    @State private var settings = BandSettings.current
    @State private var speaker = Speaker()
    @State private var hasKey = BandKey.load() != nil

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
        .onAppear { if settings.mode == .direct { link.connect() } }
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
            Button("Sprawdź interwał 25 minut") { test(BandPlan.signal(SignalPlan.elapsed(25), settings)) }
            Button("Sprawdź finisz") { test(BandPlan.finish(settings)) }
            Button("Sprawdź koniec") { test(BandPlan.end(settings)) }
            Button("Sprawdź „Znajdź opaskę”") { report(link.playFind()) }
            if !link.log.isEmpty {
                Button("Kopiuj raport połączenia") {
                    UIPasteboard.general.string = ([Self.version, "Klucz: \(hasKey ? "zapisany" : "brak")", link.state.text] + link.log).joined(separator: "\n")
                    speaker.say("Skopiowano")
                }
            }
        } footer: {
            Text("Raport zawiera przebieg łączenia i nazwy urządzeń Bluetooth połączonych z iPhone'em. Klucza w nim nie ma.")
        }
        Section {
            LabeledContent("Klucz opaski", value: hasKey ? "Zapisany" : "Brak")
            Button("Wklej klucz ze schowka") { pasteKey() }
            if hasKey {
                Button("Usuń klucz", role: .destructive) {
                    BandKey.delete()
                    hasKey = false
                    speaker.say("Usunięto klucz")
                }
            }
        } footer: {
            Text("Nowsze opaski, np. Redmi Band Pro, wpuszczają tylko z kluczem: 32 znaki, cyfry i litery od a do f. Klucz zmienia się po usunięciu opaski z aplikacji Xiaomi. Jest przechowywany tylko na tym iPhonie.")
        }
        Section {
            ChoiceRow(title: "Krótka wibracja", options: BandSettings.shorts, selection: $settings.short, text: Self.seconds)
            ChoiceRow(title: "Długa wibracja", options: BandSettings.longs, selection: $settings.long, text: Self.seconds)
            ChoiceRow(title: "Przerwa między wibracjami", options: BandSettings.pauses, selection: $settings.pause, text: Self.seconds)
            ChoiceRow(title: "Powtórzenia sygnału interwału", options: BandSettings.repeatOptions, selection: $settings.repeats) {
                $0 == 1 ? "1 raz" : "\($0) razy"
            }
        } footer: {
            Text("Liczbę wibracji na finisz (tutaj są to szybkie pary) i na koniec ustawia się na poprzednim ekranie. Zmiany działają od następnego rozpoczęcia lub wznowienia sesji.")
        }
    }

    private func test(_ vibrations: [BandVibration]) {
        report(link.play(vibrations))
    }

    private func report(_ sent: Bool) {
        guard sent else { return speaker.say(link.state.text) }
        Task { speaker.say(await link.result()) }
    }

    private func pasteKey() {
        guard let key = BandCrypto.key(from: UIPasteboard.general.string ?? "") else {
            return speaker.say("W schowku nie ma jednego klucza o długości 32 znaków")
        }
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
