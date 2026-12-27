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
                Text("Dla opasek Xiaomi i Redmi. Potrzebny jest klucz opaski.")
            }
            if settings.mode == .direct { direct }
        }
        .navigationTitle("Sterowanie przez Bluetooth")
        .navigationBarTitleDisplayMode(.inline)
        .contextHelp(.bluetooth)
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
        }
        if hasKey {
            Section {
                NavigationLink("Pomiar wibracji, iPhone na opasce", value: Route.measure)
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
