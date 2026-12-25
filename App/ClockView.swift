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
                Toggle("Gadający zegar", isOn: Binding(get: { clock.settings.isOn }, set: { clock.setOn($0) }))
                Button("Podaj godzinę") { clock.tellNow() }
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
                if usesVoice {
                    ChoiceRow(title: "Głos", options: [nil] + voices.map { Optional($0.identifier) }, selection: choice(\.voice), hint: Self.hint, activate: { listen() }) { name(of: $0) }
                    ChoiceRow(title: "Prędkość głosu", options: ClockSettings.rates, selection: choice(\.rate), hint: Self.hint, activate: { listen() }) { "\($0) procent" }
                    ChoiceRow(title: "Sposób mówienia", options: ClockSettings.Style.allCases, selection: choice(\.style), hint: Self.hint, activate: { listen() }) { $0.name }
                    ChoiceRow(title: "Zegar", options: [true, false], selection: choice(\.is24h), hint: Self.hint, activate: { listen() }) { $0 ? "24-godzinny" : "12-godzinny" }
                }
                if clock.settings.way != .band {
                    ChoiceRow(title: "Głośność", options: ClockSettings.volumes, selection: choice(\.volume), hint: Self.hint, activate: { listen() }) { "\($0) procent" }
                    Button("Posłuchaj pełnej godziny") { clock.preview(hour: 15, minute: 0, clock.settings, after: 0) }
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

/// Dół ekranu głównego, gdy nie trwa sesja.
struct ClockBar: View {
    @ObservedObject private var clock = ClockEngine.shared
    @State private var speaker = Speaker()
    let settings: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Button(action: toggle) {
                Text(clock.settings.isOn ? "Zegar włączony" : "Włącz zegar").font(.title2.bold()).frame(maxWidth: .infinity, minHeight: 64)
            }
            .buttonStyle(.borderedProminent)
            .tint(clock.settings.isOn ? Color(red: 0, green: 0.42, blue: 0.45) : Color(red: 0.3, green: 0.3, blue: 0.33))
            .accessibilityLabel("Gadający zegar")
            .accessibilityValue(clock.settings.isOn ? "Włączony" : "Wyłączony")
            .accessibilityHint(clock.settings.isOn ? "Stuknij dwukrotnie, aby wyłączyć" : "Stuknij dwukrotnie, aby włączyć")
            .accessibilityActions {
                Button("Podaj godzinę") { clock.tellNow() }
                Button("Ustawienia zegara", action: settings)
            }
            Button(action: settings) {
                Image(systemName: "gearshape.fill").font(.title2).frame(minWidth: 44, minHeight: 64)
            }
            .buttonStyle(.bordered)
            .accessibilityLabel("Ustawienia zegara")
        }
    }

    private func toggle() {
        let on = !clock.settings.isOn
        clock.setOn(on)
        speaker.say(on ? "Zegar włączony. \(clock.nextText)" : "Zegar wyłączony", after: 0.5)
    }
}
