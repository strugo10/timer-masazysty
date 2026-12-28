import SwiftUI

/// Wyniki wszystkich testów w jednym raporcie. Każdy test zapisuje swoje próby osobno, a tu są zbierane.
@MainActor
enum TestLog {
    static let title = "Wyniki testów"
    static let bandInputKey = "bandInputLog", measureKey = "measureLog"

    struct Part {
        let title: String
        let legend: String
        let lines: [String]
    }

    static func parts() -> [Part] {
        func saved(_ key: String) -> [String] { UserDefaults.standard.stringArray(forKey: key) ?? [] }
        let stats = GestureMonitor.shared.stats
        return [
            Part(title: "Panel dotykowy", legend: PadTest.legend, lines: saved(PadTest.linesKey)),
            Part(title: "Ruchy telefonu", legend: GestureLog.legend, lines: saved(GestureTest.linesKey)),
            Part(title: "Przyciski i ruchy opaski", legend: "Czas w sekundach od początku.", lines: saved(bandInputKey)),
            Part(title: "Wibracje opaski", legend: BandMeasure.legend, lines: saved(measureKey)),
            Part(title: "Gesty poza aplikacją", legend: "", lines: saved(BackgroundLog.key)),
            // Same liczby, bo pomiary z wielu godzin wysyła się z ekranu diagnostyki.
            Part(title: "Mimowolne gesty", legend: "", lines: stats.seconds > 0
                 ? stats.report(disabled: DisabledGestures.shared.ids).components(separatedBy: "\n").dropFirst().filter { !$0.isEmpty } : [])
        ].filter { !$0.lines.isEmpty }
    }

    static var header: String { "\(AppInfo.header), opaska \(BandLink.shared.model ?? "nieznana")" }

    static func lines(_ parts: [Part]) -> [String] {
        parts.flatMap { ["=== \($0.title)"] + ($0.legend.isEmpty ? [] : [$0.legend]) + $0.lines }
    }

    /// Diagnostyka mimowolnych gestów zostaje, bo zbiera się godzinami.
    static func clear(_ phone: GestureTest) {
        for key in [PadTest.linesKey, bandInputKey, measureKey] { UserDefaults.standard.removeObject(forKey: key) }
        GestureControl.shared.backgroundLog.clear()
        phone.clear()
    }
}

/// Wszystkie testy w jednym miejscu i jedno wysyłanie wyników.
struct TestsView: View {
    @EnvironmentObject private var phone: GestureTest
    @ObservedObject private var monitor = GestureMonitor.shared
    @Environment(\.openURL) private var openURL
    @State private var parts: [TestLog.Part] = []
    @State private var urls: [URL] = []
    @State private var hasToken = false
    @State private var isSending = false
    @State private var confirmClear = false
    @State private var speaker = Speaker()

    private var isDirect: Bool { BandSettings.current.mode == .direct }
    private var text: String { ([TestLog.header] + TestLog.lines(parts)).joined(separator: "\n") }

    var body: some View {
        List {
            Section {
                link("Mimowolne gesty", monitor.isOn ? "Diagnostyka trwa. \(monitor.stats.summary)" : "Które gesty wywołują się same w ciągu dnia. Teraz wyłączone", .diagnostics)
                link("Panel dotykowy", "Obroty z palcami, zsuwanie, gesty TalkBacka i pisanie liter", .padTest)
                link("Ruchy telefonu", "Obroty, odchylenia i dźgnięcia bez palców na ekranie", .gestureTest)
            } header: {
                Text("Gesty")
            }
            Section {
                link("Przyciski i ruchy opaski", "Machanie, odrzucanie połączenia, zdjęcie z ręki", .bandInput)
                link("Wibracje timera", "iPhone leży na opasce i liczy jej bzyknięcia", .measure)
                link("Wibracje zegara", "To samo dla godzin i kwadransów. Rusza od razu", .clockTest)
            } header: {
                Text("Opaska")
            } footer: {
                if !isDirect { Text("Te testy wymagają sterowania przez Bluetooth. Włącza się je na ekranie Opaska.") }
            }
            .disabled(!isDirect)
            results
        }
        .navigationTitle("Testy")
        .navigationBarTitleDisplayMode(.inline)
        .contextHelp(.tests)
        .onAppear { refresh() }
    }

    private func link(_ title: String, _ detail: String, _ route: Route) -> some View {
        NavigationLink(value: route) {
            VStack(alignment: .leading) {
                Text(title).font(.headline)
                Text(detail).font(.subheadline).foregroundStyle(Color.secondary)
            }
        }
    }

    private var results: some View {
        Section {
            if parts.isEmpty { Text("Nie ma jeszcze żadnych wyników.") }
            ForEach(parts, id: \.title) { LabeledContent($0.title, value: "wpisy: \($0.lines.count)") }
            if !parts.isEmpty {
                if hasToken {
                    Button(isSending ? "Wysyłam" : "Wyślij wszystkie wyniki na GitHub") { send() }.disabled(isSending)
                } else {
                    ForEach(urls.indices, id: \.self) { index in
                        Button(urls.count == 1 ? "Wyślij wszystkie wyniki na GitHub" : "Wyślij część \(index + 1) z \(urls.count) na GitHub") {
                            UIPasteboard.general.string = text
                            openURL(urls[index])
                        }
                    }
                }
                Button("Kopiuj wszystkie wyniki") {
                    UIPasteboard.general.string = text
                    speaker.say("Skopiowano")
                }
                ShareLink("Udostępnij wszystkie wyniki", item: text)
                Button("Wyczyść wyniki", role: .destructive) { confirmClear = true }
                    .confirmationDialog("Usunąć wyniki wszystkich testów? Diagnostyka mimowolnych gestów zostanie.", isPresented: $confirmClear, titleVisibility: .visible) {
                        Button("Usuń", role: .destructive) { clear() }
                        Button("Wróć", role: .cancel) {}
                    }
            }
        } header: {
            Text("Wyniki")
        } footer: {
            Text("Raport na GitHubie jest publiczny. Nie ma w nim tętna ani klucza opaski."
                 + (hasToken ? " Po wysłaniu lista się wyczyści." : " Bez tokenu trzeba go zatwierdzić na stronie przyciskiem Create, a po wysłaniu wyczyścić tutaj."))
        }
    }

    private func refresh() {
        parts = TestLog.parts()
        hasToken = GitHubReport.token != nil
        urls = hasToken ? [] : GestureLog.issueURLs(header: TestLog.header, lines: TestLog.lines(parts), title: TestLog.title)
    }

    private func clear() {
        TestLog.clear(phone)
        refresh()
        speaker.say("Wyczyszczono")
    }

    private func send() {
        isSending = true
        let lines = TestLog.lines(parts)
        Task {
            let sent = await GitHubReport.send(title: TestLog.title, header: TestLog.header, lines: lines)
            isSending = false
            // Bez sieci raport czeka w kolejce, więc i tak nie trzeba go wysyłać drugi raz.
            TestLog.clear(phone)
            refresh()
            speaker.say(sent ? "Wyniki wysłane" : "Wyniki wyślę, gdy wróci internet")
        }
    }
}
