import SwiftUI

/// Wyniki wszystkich testów w jednym raporcie. Każdy test zapisuje swoje próby osobno, a tu są zbierane.
@MainActor
enum TestLog {
    private nonisolated static let wibracje = "Wibracje opaski"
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
            Part(title: "Panel testowy", legend: PadTest.legend, lines: saved(PadTest.linesKey)),
            Part(title: "Ruchy telefonu", legend: GestureLog.legend, lines: saved(GestureTest.linesKey)),
            Part(title: "Przyciski i ruchy opaski", legend: "Czas w sekundach od początku.", lines: saved(bandInputKey)),
            Part(title: wibracje, legend: BandMeasure.legend, lines: lastRuns(saved(measureKey))),
            Part(title: "VoiceOver", legend: "O co pytał VoiceOver przy timerach i stoperach, czas w sekundach.", lines: VoiceOverLog.lines),
            Part(title: "Gesty poza aplikacją", legend: "", lines: saved(BackgroundLog.key)),
            // Same liczby, bo pomiary z wielu godzin wysyła się z ekranu diagnostyki.
            Part(title: "Mimowolne gesty", legend: "", lines: stats.seconds > 0
                 ? stats.report(disabled: DisabledGestures.shared.ids).components(separatedBy: "\n").dropFirst().filter { !$0.isEmpty } : [])
        ].filter { !$0.lines.isEmpty }
    }

    static var header: String {
        let bands = BandHub.shared.links.map { "\($0.name) (\($0.model ?? "model nieznany"))" }
        return "\(AppInfo.header), opaski: \(bands.isEmpty ? "brak" : bands.joined(separator: ", "))"
    }

    /// Pięć ostatnich dokończonych pomiarów, bo opasek może być kilka. Starsze i przerwane wydłużały raport do kilkunastu części.
    private static func lastRuns(_ lines: [String]) -> [String] {
        var runs: [[String]] = []
        for line in lines { if line.hasPrefix("--- ") || runs.isEmpty { runs.append([line]) } else { runs[runs.count - 1].append(line) } }
        return runs.filter { !($0.last ?? "").contains("Przerwano") }.suffix(5).flatMap { $0 }
    }

    /// Nazwa zgłoszenia mówi, czego dotyczą wpisy, np. „Panel testowy, Test wibracji zegara”.
    nonisolated static func title(_ topics: [String]) -> String {
        var names: [String] = []
        for topic in topics where !names.contains(topic) { names.append(topic) }
        return names.count > 3 ? names.prefix(3).joined(separator: ", ") + " i inne" : names.joined(separator: ", ")
    }

    /// Temat każdego wiersza raportu. Przy wibracjach jest nim nazwa pomiaru.
    nonisolated static func topics(_ lines: [String]) -> [String] {
        var topic = "Wyniki testów"
        return lines.enumerated().map { index, line in
            if line.hasPrefix("=== ") {
                topic = String(line.dropFirst(4))
                if topic == wibracje, let run = lines[index...].prefix(4).first(where: { $0.hasPrefix("--- ") }) { topic = String(run.dropFirst(4)) }
            } else if line.hasPrefix("--- ") {
                topic = String(line.dropFirst(4))
            }
            return topic
        }
    }

    static func lines(_ parts: [Part]) -> [String] {
        parts.flatMap { ["=== \($0.title)"] + ($0.legend.isEmpty ? [] : [$0.legend]) + $0.lines }
    }

    /// Diagnostyka mimowolnych gestów zostaje, bo zbiera się godzinami.
    static func clear(_ phone: GestureTest) {
        for key in [bandInputKey, measureKey] { UserDefaults.standard.removeObject(forKey: key) }
        PadTest.shared.clear()
        VoiceOverLog.clear()
        GestureControl.shared.backgroundLog.clear()
        phone.clear()
    }
}

/// Wszystkie testy w jednym miejscu, podzielone na części. Każda opaska ma własną.
struct TestsView: View {
    @ObservedObject private var monitor = GestureMonitor.shared
    @ObservedObject private var hub = BandHub.shared
    @ObservedObject private var control = GestureControl.shared

    var body: some View {
        List {
            Section("Wyniki") {
                link("Wyniki i wysyłanie", "Zebrane próby ze wszystkich testów", .results)
            }
            Section("Gesty bez dotykania ekranu") {
                link("Mimowolne gesty", monitor.isOn ? "Włączone. \(monitor.stats.summary)" : "Które ruchy zdarzają się same w kieszeni. Teraz wyłączone", .diagnostics)
                link("Ruchy telefonu", "Obroty, odchylenia i pchnięcia", .gestureTest)
            }
            Section {
                link("Panel testowy", "Gesty z palcami i pisanie razem, osobno gesty TalkBacka i nauka pisma", .padTest)
                Button("Próba liczby palców") {
                    control.tellsFingers = true
                    control.openPanel()
                }
                if !control.fingersResult.isEmpty { LabeledContent("Ostatnia próba", value: control.fingersResult) }
            } header: {
                Text("Gesty na ekranie")
            } footer: {
                Text("Próba liczby palców mówi, ile palców widzi iPhone. Gesty pięcioma palcami pojawią się na listach dopiero po udanym zsunięciu lub rozsunięciu.")
            }
            if BandSettings.current.mode == .direct {
                ForEach(hub.links.filter { hub.isOn($0) }, id: \.id) { band in
                    Section("Opaska: \(band.name)") {
                        link("Przyciski i ruchy", "Co opaska przysyła do iPhone'a", .bandInput(band.id))
                        link("Wibracje", "iPhone leży na opasce i mierzy jej wibracje", .measure(band.id))
                    }
                }
            } else {
                Section("Opaski") { Text("Testy opasek wymagają sterowania przez Bluetooth. Włącza się je na karcie Więcej, w pozycji Opaski.") }
            }
        }
        .navigationTitle("Testy")
        .navigationBarTitleDisplayMode(.inline)
        .contextHelp(.tests)
        .onAppear { if BandSettings.current.mode == .direct { hub.connect() } }
    }

    private func link(_ title: String, _ detail: String, _ route: Route) -> some View {
        NavigationLink(value: route) {
            VStack(alignment: .leading) {
                Text(title).font(.headline)
                Text(detail).font(.subheadline).foregroundStyle(Color.secondary)
            }
        }
    }
}

/// Wyniki wszystkich testów i jedno wspólne wysyłanie.
struct ResultsView: View {
    @EnvironmentObject private var phone: GestureTest
    @Environment(\.openURL) private var openURL
    @State private var parts: [TestLog.Part] = []
    @State private var urls: [URL] = []
    @State private var sent: Set<Int> = []
    @State private var hasToken = false
    @State private var isSending = false
    @State private var confirmClear = false
    @State private var speaker = Speaker()

    private var text: String { ([TestLog.header] + TestLog.lines(parts)).joined(separator: "\n") }

    var body: some View {
        List { results }
            .navigationTitle("Wyniki testów")
            .navigationBarTitleDisplayMode(.inline)
            .contextHelp(.tests)
            .onAppear { refresh() }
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
                        Button((sent.contains(index) ? "Otwarta wcześniej: " : "") + (urls.count == 1 ? "Wyślij wszystkie wyniki na GitHub" : "Wyślij część \(index + 1) z \(urls.count) na GitHub")) {
                            sent.insert(index)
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
        } footer: {
            Text("Raport na GitHubie jest publiczny. Nie ma w nim tętna ani klucza opaski."
                 + (hasToken ? " Po wysłaniu lista się wyczyści." : " Bez tokenu trzeba go zatwierdzić na stronie przyciskiem Create, a po wysłaniu wyczyścić tutaj."))
        }
    }

    private func refresh() {
        parts = TestLog.parts()
        hasToken = GitHubReport.token != nil
        let lines = TestLog.lines(parts)
        urls = hasToken ? [] : GestureLog.issueURLs(header: TestLog.header, lines: lines, topics: TestLog.topics(lines), title: TestLog.title)
    }

    private func clear() {
        TestLog.clear(phone)
        sent = []
        refresh()
        speaker.say("Wyczyszczono")
    }

    private func send() {
        isSending = true
        let lines = TestLog.lines(parts)
        Task {
            let sent = await GitHubReport.send(title: TestLog.title(TestLog.topics(lines)), header: TestLog.header, lines: lines)
            isSending = false
            // Bez sieci raport czeka w kolejce, więc i tak nie trzeba go wysyłać drugi raz.
            TestLog.clear(phone)
            refresh()
            speaker.say(sent ? "Wyniki wysłane" : "Wyniki wyślę, gdy wróci internet")
        }
    }
}
