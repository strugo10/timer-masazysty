import SwiftUI

/// Ustawienia i próby opaski.
struct BandView: View {
    @EnvironmentObject private var session: MassageSession
    @ObservedObject private var link = BandLink.shared
    @State private var settings = BandSettings.current
    @State private var speaker = Speaker()
    @State private var hasKey = BandKey.load() != nil

    var body: some View {
        Form {
            Section {
                ChoiceRow(title: "Opaska", options: BandSettings.Mode.allCases, selection: $settings.mode) { $0.name }
            } footer: {
                Text(explanation)
            }
            switch settings.mode {
            case .off: EmptyView()
            case .notifications: notifications
            case .direct: direct
            }
        }
        .navigationTitle("Opaska")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { if settings.mode == .direct { link.connect() } }
        .onChange(of: settings) { old, new in
            BandSettings.current = new
            guard old.mode != new.mode else { return }
            if new.mode == .direct { link.connect() } else { link.disconnect() }
        }
    }

    private var explanation: String {
        switch settings.mode {
        case .off:
            "Aplikacja nie wysyła niczego dodatkowego dla opaski."
        case .notifications:
            "Opaska wibruje przy każdym powiadomieniu z iPhone'a. Potrzebne są dwie rzeczy. W Ustawieniach iPhone'a: Bluetooth, Więcej informacji przy opasce, Udostępniaj powiadomienia systemowe. W aplikacji Xiaomi: powiadomienia dla tiny timer. Długość i rytm pojedynczej wibracji ustala opaska, a tutaj wybierasz liczbę wibracji."
        case .direct:
            "Aplikacja sama steruje wibracją, więc możesz ustawić jej długość i rytm. Gdy połączenie nie działa przy rozpoczęciu sesji, sygnały idą przez powiadomienia. Aplikacja Xiaomi może przejąć opaskę, więc podczas prób i sesji najlepiej ją zamknąć. Nie zamykaj tiny timer w przełączniku aplikacji. W czasie sesji dźwięki przy otwartej aplikacji słychać także w trybie cichym."
        }
    }

    @ViewBuilder private var notifications: some View {
        Section {
            ChoiceRow(title: "Wibracje przy interwale", options: BandSettings.signalCounts, selection: $settings.signalCount) {
                $0 == 0 ? "Tyle, ile elementów ma sygnał" : "\($0)"
            }
            counts
            ChoiceRow(title: "Odstęp między wibracjami", options: BandSettings.gaps, selection: $settings.gap) { "\($0) s" }
        } footer: {
            Text("Każda dodatkowa wibracja to osobne powiadomienie na iPhonie. Przy bardzo gęstych interwałach może zabraknąć na nie miejsca. Zmiany działają od następnego rozpoczęcia lub wznowienia sesji.")
        }
        Section {
            Button("Wyślij próbne powiadomienie za 10 sekund") {
                Task { speaker.say(await session.sendBandTest()) }
            }
        } footer: {
            Text("Zablokuj telefon zaraz po stuknięciu. Usłyszysz dźwięk na iPhonie, a opaska powinna zawibrować. Jeśli słychać tylko dźwięk, włącz tiny timer na liście powiadomień z aplikacji w aplikacji Xiaomi. Jeśli opaska nie wibruje przy żadnej aplikacji, sprawdź udostępnianie powiadomień w ustawieniach Bluetooth.")
        }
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
            counts
        } footer: {
            Text("Zmiany działają od następnego rozpoczęcia lub wznowienia sesji.")
        }
    }

    @ViewBuilder private var counts: some View {
        ChoiceRow(title: settings.mode == .direct ? "Pary wibracji na finisz" : "Wibracje na finisz",
                  options: BandSettings.counts, selection: $settings.finishCount) { "\($0)" }
        ChoiceRow(title: "Wibracje na koniec", options: BandSettings.counts, selection: $settings.endCount) { "\($0)" }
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
