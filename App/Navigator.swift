import SwiftUI

/// Miejsce w aplikacji, do którego można przejść. Ekrany opaski mają jej numer, bo opasek może być kilka.
enum Route: Hashable {
    case timer(Int), stopwatch(Int), favorites, clock, gestures, appSettings, signing
    case bands, band(String)
    /// Wszystkie testy w jednym miejscu, ze wspólnym wysyłaniem wyników.
    case tests, results, padTest, gestureTest, diagnostics
    case bandInput(String), measure(String)
}

/// Wspólna nawigacja: karta na dole ekranu i to, co jest na niej otwarte.
@MainActor
final class Navigator: ObservableObject {
    static let shared = Navigator()

    enum Tab: Hashable, CaseIterable { case main, timers, stopwatches, more }

    @Published var tab = Tab.main
    @Published private var paths: [Tab: [Route]] = [:]

    /// Ekrany otwarte na bieżącej karcie.
    var path: [Route] {
        get { paths[tab] ?? [] }
        set { paths[tab] = newValue }
    }

    func binding(_ tab: Tab) -> Binding<[Route]> { Binding(get: { self.paths[tab] ?? [] }, set: { self.paths[tab] = $0 }) }

    private init() {}

    func open(_ route: Route) { if path.last != route { path.append(route) } }
}

/// Karta Więcej: wszystko poza timerami i stoperami.
struct MorePage: View {
    var body: some View {
        List {
            Section("Funkcje") {
                NavigationLink("Gadający zegar", value: Route.clock)
                NavigationLink("Opaski", value: Route.bands)
                NavigationLink("Gesty", value: Route.gestures)
                Button("Otwórz panel palców") { GestureControl.shared.openPanel() }
                NavigationLink("Ulubione na ekranie głównym", value: Route.favorites)
            }
            Section("Sprawdzanie") {
                NavigationLink("Testy i wysyłanie wyników", value: Route.tests)
            }
            Section("Aplikacja") {
                NavigationLink("Ustawienia aplikacji", value: Route.appSettings)
                NavigationLink("Instalacja i podpisywanie", value: Route.signing)
                LabeledContent("Wersja", value: AppInfo.version)
            }
        }
        .navigationTitle("Więcej")
        .navigationBarTitleDisplayMode(.inline)
        .contextHelp(.more)
    }
}
