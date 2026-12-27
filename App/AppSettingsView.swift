import AVFoundation
import SwiftUI

/// Ustawienia wspólne dla całej aplikacji.
struct AppSettingsView: View {
    @EnvironmentObject private var store: TimerStore
    @ObservedObject private var clock = ClockEngine.shared
    @ObservedObject private var control = GestureControl.shared
    @Environment(\.openURL) private var openURL
    @AppStorage(Appearance.key) private var appearance = Appearance.dark
    @AppStorage(ProgressDirection.key) private var direction = ProgressDirection.down
    @State private var voices: [AVSpeechSynthesisVoice] = []
    @State private var names: [String] = []
    @State private var hasToken = GitHubReport.token != nil
    @State private var speaker = Speaker()

    private static let hint = "Stuknij dwukrotnie, aby posłuchać"

    var body: some View {
        Form {
            Section("Wygląd") {
                ChoiceRow(title: "Kolory aplikacji", options: Appearance.allCases, selection: $appearance) { $0.name }
                ChoiceRow(title: "Postęp koloru w prostokątach", options: ProgressDirection.allCases, selection: $direction) { $0.name }
            }
            Section {
                ChoiceRow(title: "Głos", options: [nil] + voices.map { Optional($0.identifier) }, selection: choice(\.voice), hint: Self.hint,
                          activate: { listen(after: 0) }) { name(of: $0) }
                ChoiceRow(title: "Prędkość głosu", options: ClockSettings.rates, selection: choice(\.rate), hint: Self.hint, activate: { listen(after: 0) }) { "\($0) procent" }
                ChoiceRow(title: "Głośność głosu", options: ClockSettings.volumes,
                          selection: Binding(get: { clock.settings.speech }, set: {
                              clock.settings.voiceVolume = $0
                              listen(after: 1.5)
                          }), hint: Self.hint, activate: { listen(after: 0) }) { "\($0) procent" }
            } header: {
                Text("Głos aplikacji")
            } footer: {
                Text("Tym głosem mówi zegar, a także stoper i gesty, gdy ekran jest zablokowany albo VoiceOver wyłączony. Głos VoiceOvera zmienia się w Ustawieniach iPhone'a.")
            }
            Section {
                ForEach(names.indices, id: \.self) { index in
                    // Tekst z pola zostaje osobno, bo zapisana nazwa traci spację na końcu i w trakcie pisania by ją zjadała.
                    NameField(title: "Ekran \(index + 1)", placeholder: store.pageNames[index],
                              name: Binding(get: { names[index].isEmpty ? nil : names[index] }, set: {
                                  names[index] = $0 ?? ""
                                  store.rename(index, to: $0 ?? "")
                              }))
                }
            } header: {
                Text("Nazwy ekranów")
            } footer: {
                Text("Pusta nazwa przywraca domyślną.")
            }
            Section("Gesty telefonu") {
                ChoiceRow(title: "Kiedy działają gesty bez palców", options: GestureControl.Scope.allCases, selection: $control.scope) { $0.name }
            }
            Section {
                LabeledContent("Token GitHuba", value: hasToken ? "Zapisany" : "Brak")
                if hasToken {
                    Button("Usuń token", role: .destructive) {
                        GitHubReport.save(nil)
                        hasToken = false
                    }
                } else {
                    Button("Utwórz token na GitHubie") { openURL(GitHubReport.tokenPage) }
                    Button("Wklej token ze schowka") { pasteToken() }
                }
            } header: {
                Text("Wysyłanie raportów")
            } footer: {
                Text("Z tokenem wyniki testów wysyłają się same, bez zatwierdzania na stronie.")
            }
            Section("O aplikacji") {
                LabeledContent("Wersja", value: AppInfo.version)
                NavigationLink("Instalacja i podpisywanie", value: Route.signing)
            }
        }
        .navigationTitle("Ustawienia aplikacji")
        .navigationBarTitleDisplayMode(.inline)
        .contextHelp(.appSettings)
        .onAppear {
            names = store.pageNames
            voices = AVSpeechSynthesisVoice.speechVoices().filter { $0.language.hasPrefix("pl") }.sorted { $0.name < $1.name }
        }
        .onDisappear { clock.stopSound() }
    }

    /// Zmiana od razu daje próbkę.
    private func choice<Value>(_ path: WritableKeyPath<ClockSettings, Value>) -> Binding<Value> {
        Binding(get: { clock.settings[keyPath: path] }, set: {
            clock.settings[keyPath: path] = $0
            listen(after: 1.5)
        })
    }

    private func listen(after delay: Double) {
        var settings = clock.settings
        settings.way = .voice
        clock.preview(hour: 15, minute: 15, settings, after: delay)
    }

    private func name(of identifier: String?) -> String {
        guard let identifier, let voice = voices.first(where: { $0.identifier == identifier }) else { return "Domyślny polski" }
        return switch voice.quality {
        case .premium: "\(voice.name), premium"
        case .enhanced: "\(voice.name), ulepszony"
        default: voice.name
        }
    }

    private func pasteToken() {
        guard let token = GitHubReport.token(in: UIPasteboard.general.string ?? "") else { return speaker.say("W schowku nie ma tokenu GitHuba") }
        GitHubReport.save(token)
        Task {
            hasToken = await GitHubReport.tokenWorks()
            if hasToken { UIPasteboard.general.string = "" } else { GitHubReport.save(nil) }
            speaker.say(hasToken ? "Gotowe. Wyniki będą wysyłane same" : "GitHub odrzucił token albo nie ma internetu")
        }
    }
}
