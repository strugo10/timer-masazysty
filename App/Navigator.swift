import SwiftUI

/// Miejsce w aplikacji, do którego można przejść.
enum Route: Hashable {
    case timer(Int), stopwatch(Int), clock, band, advanced, measure, bandInput, gestures, gestureTest
    case appSettings, signing
    /// Wszystkie testy w jednym miejscu, ze wspólnym wysyłaniem wyników.
    case tests, padTest, diagnostics
    /// Test wibracji timera albo zegara; rusza od razu.
    case timerTest, clockTest
}

/// Wspólna nawigacja, żeby menu działało tak samo na każdym ekranie.
@MainActor
final class Navigator: ObservableObject {
    static let shared = Navigator()

    @Published var path: [Route] = []
    /// Jeden z czterech ekranów głównych.
    @Published var page = 0

    private init() {}

    func open(_ route: Route) { if path != [route] { path = [route] } }

    func show(page new: Int) {
        path = []
        page = new
    }
}

/// Menu z przejściami do wszystkich części aplikacji.
struct AppMenu: View {
    @EnvironmentObject private var store: TimerStore

    var body: some View {
        Menu("Menu") {
            Section("Ekrany") {
                ForEach(store.pageNames.indices, id: \.self) { index in
                    Button(store.pageNames[index]) { Navigator.shared.show(page: index) }
                }
            }
            Section("Funkcje") {
                item("Gadający zegar", .clock)
                item("Opaska", .band)
                item("Gesty", .gestures)
                Button("Panel palców") { GestureControl.shared.openPanel() }
            }
            Section("Testy") {
                item("Wszystkie testy i wysyłanie wyników", .tests)
                item("Mimowolne gesty, diagnostyka", .diagnostics)
            }
            Section("Aplikacja") {
                item("Ustawienia aplikacji", .appSettings)
                item("Instalacja i podpisywanie", .signing)
            }
        }
        .menuOrder(.fixed)
        .accessibilityHint("Przechodzi do innych części aplikacji")
    }

    private func item(_ title: String, _ route: Route) -> some View { Button(title) { Navigator.shared.open(route) } }
}
