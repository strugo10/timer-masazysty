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
                Text("Eksperyment dla opasek Xiaomi i Redmi. Pozwala rozróżniać sygnały rytmem i długością wibracji. Aplikacja producenta może przejąć opaskę, więc podczas prób i sesji najlepiej ją zamknąć. Nie zamykaj tiny timer w przełączniku aplikacji. W czasie sesji dźwięki przy otwartej aplikacji słychać także w trybie cichym. Zwykłe powiadomienia też wibrują na opasce; gdy sterowanie zadziała, możesz je wyłączyć w aplikacji producenta.")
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
        }
        Section {
            LabeledContent("Klucz opaski", value: hasKey ? "Zapisany" : "Brak")
            if hasKey {
                Button("Usuń klucz", role: .destructive) {
                    BandKey.delete()
                    hasKey = false
                    speaker.say("Usunięto klucz")
                }
            } else {
                Button("Znajdź klucz w plikach Mi Fitness") { choosingFolder = true }
                ForEach(candidates, id: \.self) { found in
                    Button("Użyj klucza: \(found.name)") { use(found.key) }
                }
                Button("Wklej klucz ze schowka") { pasteKey() }
            }
        } footer: {
            Text(hasKey
                 ? "Klucz jest przechowywany tylko na tym iPhonie. Zmienia się po usunięciu opaski z aplikacji Xiaomi."
                 : "Opaska wpuszcza tylko z kluczem. Aplikacja Mi Fitness ma go w swoim folderze. Po stuknięciu „Znajdź klucz” wybierz Przeglądaj, Na moim iPhonie, Mi Fitness, a potem Otwórz. Tiny timer niczego tam nie zmienia i nic nie wysyła.")
        }
        if hasKey {
            Section {
                NavigationLink("Pomiary i testy") { BandMeasureView() }
            } footer: {
                Text("Dopasowanie rytmu do nowej opaski i przyspieszony zegar.")
            }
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
        hasKey = BandKey.save(key)
        guard hasKey else { return speaker.say("Nie udało się zapisać klucza") }
        speaker.say("Zapisano klucz. Łączę z opaską")
        Task { speaker.say(await link.reconnect().text) }
    }
}
