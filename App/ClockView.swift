import AVFoundation
import SwiftUI

/// Ustawienia gadającego zegara.
struct ClockView: View {
    @ObservedObject private var clock = ClockEngine.shared
    @ObservedObject private var link = BandLink.shared
    @State private var speaker = Speaker()
    @State private var voices: [AVSpeechSynthesisVoice] = []

    private static let hint = "Stuknij dwukrotnie, aby posłuchać"
    private var usesVoice: Bool { [.voice, .both].contains(clock.settings.way) }
    private var usesSounds: Bool { [.sounds, .both].contains(clock.settings.way) }

    var body: some View {
        Form {
            Section {
                Toggle("Zapowiedzi godzin", isOn: Binding(get: { clock.settings.isOn }, set: { clock.setOn($0) }))
                Button("Podaj godzinę") { clock.tellNow() }
                ChoiceRow(title: "Tarcza na ekranie głównym", options: ClockSettings.Face.allCases,
                          selection: Binding(get: { clock.settings.face ?? .analog }, set: { clock.settings.face = $0 })) { $0.name }
            } footer: {
                if clock.settings.isOn { Text(clock.nextText) }
            }
            Section("Kiedy") {
                Toggle("Pełne godziny", isOn: $clock.settings.hours)
                ChoiceRow(title: "Kwadranse", options: ClockSettings.Quarters.allCases, selection: $clock.settings.quarters) { $0.name }
                ChoiceRow(title: "Od godziny", options: Array(0..<24), selection: $clock.settings.from) { "\($0):00" }
                ChoiceRow(title: "Do godziny", options: Array(0..<24), selection: $clock.settings.to) {
                    $0 == clock.settings.from ? "Całą dobę" : "\($0):00"
                }
                Toggle("Także podczas sesji timera", isOn: $clock.settings.duringSession)
            }
            Section("Jak") {
                ChoiceRow(title: "Sposób", options: ClockSettings.Way.allCases, selection: choice(\.way), hint: Self.hint, activate: { listen() }) { $0.name }
                if usesSounds {
                    ChoiceRow(title: "Zestaw dźwięków", options: ClockSound.allCases, selection: choice(\.sound), hint: Self.hint, activate: { listen() }) { $0.name }
                    if clock.settings.way == .sounds {
                        Toggle("Wybijanie liczby godzin", isOn: $clock.settings.strikes)
                    }
                }
                if usesSounds {
                    ChoiceRow(title: "Głośność dźwięków", options: ClockSettings.volumes,
                              selection: Binding(get: { clock.settings.volume }, set: {
                                  // Głos zachowuje swoją głośność, także gdy dotąd była wspólna.
                                  clock.settings.voiceVolume = clock.settings.speech
                                  clock.settings.volume = $0
                                  listen(after: 1.5)
                              }), hint: Self.hint, activate: { listen() }) { "\($0) procent" }
                }
                if usesVoice {
                    ChoiceRow(title: "Głos", options: [nil] + voices.map { Optional($0.identifier) }, selection: choice(\.voice), hint: Self.hint, activate: { listen() }) { name(of: $0) }
                    ChoiceRow(title: "Prędkość głosu", options: ClockSettings.rates, selection: choice(\.rate), hint: Self.hint, activate: { listen() }) { "\($0) procent" }
                    ChoiceRow(title: "Głośność głosu", options: ClockSettings.volumes,
                              selection: Binding(get: { clock.settings.speech }, set: {
                                  clock.settings.voiceVolume = $0
                                  listen(after: 1.5)
                              }), hint: Self.hint, activate: { listen() }) { "\($0) procent" }
                    ChoiceRow(title: "Sposób mówienia", options: ClockSettings.Style.allCases, selection: choice(\.style), hint: Self.hint, activate: { listen() }) { $0.name }
                    ChoiceRow(title: "Zegar", options: [true, false], selection: choice(\.is24h), hint: Self.hint, activate: { listen() }) { $0 ? "24-godzinny" : "12-godzinny" }
                }
                if clock.settings.way != .band {
                    Button("Posłuchaj siódmej rano") { clock.preview(hour: 7, minute: 0, clock.settings, after: 0) }
                    Button("Posłuchaj siódmej wieczorem") { clock.preview(hour: 19, minute: 0, clock.settings, after: 0) }
                    Button("Posłuchaj dwunastej w południe") { clock.preview(hour: 12, minute: 0, clock.settings, after: 0) }
                    Button("Posłuchaj kwadransa") { listen(after: 0) }
                }
            }
            Section {
                Toggle("Wibracje na opasce", isOn: $clock.settings.band)
                if clock.settings.band, BandSettings.current.mode == .direct {
                    Button("Wypróbuj godzinę siódmą") { vibrate(hour: 7, minute: 0) }
                    Button("Wypróbuj trzeci kwadrans") { vibrate(hour: 7, minute: 45) }
                }
            } header: {
                Text("Opaska")
            } footer: {
                switch BandSettings.current.mode {
                case .off: Text("Wibracje są wyłączone na ekranie Opaska.")
                case .notifications: Text("Przez powiadomienia każda zapowiedź to jedna wibracja.")
                case .direct: Text("Godzina: piątki, potem jedynki. Kwadrans: stuknięcie i od jednego do trzech bzyknięć.")
                }
            }
            GestureRows(item: .clock)
        }
        .navigationTitle("Gadający zegar")
        .navigationBarTitleDisplayMode(.inline)
        .contextHelp(.clock)
        .onAppear {
            voices = AVSpeechSynthesisVoice.speechVoices().filter { $0.language.hasPrefix("pl") }.sorted { $0.name < $1.name }
            if clock.settings.band, BandSettings.current.mode == .direct { link.connect() }
        }
        .onDisappear { clock.stopSound() }
    }

    /// Zmiana wartości od razu daje próbkę.
    private func choice<Value>(_ path: WritableKeyPath<ClockSettings, Value>) -> Binding<Value> {
        Binding(get: { clock.settings[keyPath: path] }, set: {
            clock.settings[keyPath: path] = $0
            listen(after: 1.5)
        })
    }

    private func listen(after delay: Double = 0) { clock.preview(hour: 15, minute: 15, clock.settings, after: delay) }

    private func name(of identifier: String?) -> String {
        guard let identifier, let voice = voices.first(where: { $0.identifier == identifier }) else { return "Domyślny polski" }
        return switch voice.quality {
        case .premium: "\(voice.name), premium"
        case .enhanced: "\(voice.name), ulepszony"
        default: voice.name
        }
    }

    private func vibrate(hour: Int, minute: Int) {
        guard link.play(ClockPlan.beats(hour: hour, minute: minute, .current)) else { return speaker.say(link.state.text) }
        Task { speaker.say(await link.result()) }
    }
}
