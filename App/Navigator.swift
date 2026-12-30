import SwiftUI

/// Miejsce w aplikacji, do którego można przejść. Ekrany opaski mają jej numer, bo opasek może być kilka.
enum Route: Hashable {
    case timer(Int), stopwatch(Int), favorites, clock, gestures, writing, appSettings, signing
    case bands, band(String)
    /// Wszystkie testy w jednym miejscu, ze wspólnym wysyłaniem wyników.
    case tests, results, padTest, gestureTest, diagnostics
    case bandInput(String), measure(String)
}

/// Wspólna nawigacja: karta na dole ekranu i to, co jest na niej otwarte.
@MainActor
final class Navigator: ObservableObject {
    static let shared = Navigator()

    enum Tab: Hashable, CaseIterable {
        case main, timers, stopwatches, more

        var name: String {
            switch self {
            case .main: "Główny"
            case .timers: "Timery"
            case .stopwatches: "Stopery"
            case .more: "Więcej"
            }
        }
    }

    @Published var tab = Tab.main
    @Published private var paths: [Tab: [Route]] = [:]

    /// Ekrany otwarte na bieżącej karcie.
    var path: [Route] {
        get { paths[tab] ?? [] }
        set { paths[tab] = newValue }
    }

    func binding(_ tab: Tab) -> Binding<[Route]> { Binding(get: { self.paths[tab] ?? [] }, set: { self.paths[tab] = $0 }) }

    private init() {}

    /// Trzy palce w lewo to następna karta, w prawo poprzednia, w kółko. Działa tylko na samych kartach, a nie na ekranach otwartych z nich.
    func scroll(_ direction: UIAccessibilityScrollDirection) -> Bool {
        guard path.isEmpty, direction == .left || direction == .right, let place = Tab.allCases.firstIndex(of: tab) else { return false }
        let count = Tab.allCases.count, next = (place + (direction == .left ? 1 : count - 1)) % count
        tab = Tab.allCases[next]
        UIAccessibility.post(notification: .pageScrolled, argument: "\(tab.name), karta \(next + 1) z \(count)")
        return true
    }

    func open(_ route: Route) { if path.last != route { path.append(route) } }
}

/// Karta Więcej: wszystko poza timerami i stoperami.
struct MorePage: View {
    var body: some View {
        List {
            Section("Funkcje") {
                row("Gadający zegar", .clock)
                row("Opaski", .bands)
                row("Gesty", .gestures)
                row("Znaki pisane na panelu", .writing)
                MoreRow(title: "Otwórz panel palców", isLink: false) { GestureControl.shared.openPanel() }
                row("Ulubione na ekranie głównym", .favorites)
            }
            Section("Sprawdzanie") {
                row("Testy i wysyłanie wyników", .tests)
            }
            Section("Aplikacja") {
                row("Ustawienia aplikacji", .appSettings)
                row("Instalacja i podpisywanie", .signing)
                LabeledContent("Wersja", value: AppInfo.version)
            }
        }
        .navigationTitle("Więcej")
        .navigationBarTitleDisplayMode(.inline)
        .contextHelp(.more)
    }

    private func row(_ title: String, _ route: Route) -> some View { MoreRow(title: title) { Navigator.shared.open(route) } }
}

/// Wiersz z własną obsługą VoiceOvera, bo zwykła lista nie oddaje przesunięcia trzema palcami w bok.
private struct MoreRow: View {
    let title: String
    var isLink = true
    let run: () -> Void

    var body: some View {
        HStack {
            Text(title).foregroundStyle(isLink ? Color.primary : Color.accentColor)
            Spacer()
            if isLink { Image(systemName: "chevron.right").font(.footnote.bold()).foregroundStyle(Color.secondary) }
        }
        .frame(minHeight: 32)
        .accessibilityHidden(true)
        .overlay { LiveElement(label: { title }, value: { "" }, activate: run) }
    }
}
