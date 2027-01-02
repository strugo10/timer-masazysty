#if DEBUG
import UIKit

/// Próba w symulatorze, uruchamiana argumentem `-sprawdzVO`: co elementy oddają VoiceOverowi.
/// Symulator nie mówi, więc aplikacja pyta o etykiety i wartości sama, w tej samej kolejności co VoiceOver.
@MainActor
enum VoiceOverCheck {
    static func runIfAsked() async {
        guard ProcessInfo.processInfo.arguments.contains("-sprawdzVO") else { return }
        try? await Task.sleep(for: .seconds(5))
        for element in elements() where element.accessibilityTraits.contains(.adjustable) { await adjust(element) }
        if ProcessInfo.processInfo.arguments.contains("-panelTestu") {
            let pads = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows).compactMap { PanelWindow.pad(in: $0) }
            report("\(pads.count == 1 ? "DOBRZE" : "ŹLE") panel dotyku do ustawienia fokusu: \(pads.count)")
        }
        if ProcessInfo.processInfo.arguments.contains("-sprawdzDzwonek") { await ring() }
        // Trwający timer zatrzymuje się podwójnym stuknięciem. Ostatni wiersz porównuje się ze zrzutem ekranu.
        if let running = elements().first(where: { $0.accessibilityValue?.contains(", trwa") == true }) {
            report("biegnie: \(describe(running))")
            await touch(running)
            _ = running.accessibilityActivate()
            report("\(running.accessibilityValue?.contains(", wstrzymany") == true ? "DOBRZE" : "ŹLE") tuż po zatrzymaniu: \(describe(running))")
        }
        try? await Task.sleep(for: .seconds(1))
        report("zatrzymany: \(elements().filter { $0.accessibilityValue?.contains(", wstrzymany") == true }.map(describe).joined(separator: " "))")
        // Trzy palce w bok na zwykłym elemencie zmieniają kartę, a z powrotem wracają.
        if Navigator.shared.path.isEmpty, let element = elements().first(where: { $0.accessibilityTraits.contains(.header) }) {
            let before = Navigator.shared.tab
            _ = element.accessibilityScroll(.left)
            let next = Navigator.shared.tab
            _ = element.accessibilityScroll(.right)
            report("\(next != before && Navigator.shared.tab == before ? "DOBRZE" : "ŹLE") karty trzema palcami: \(before.name) -> \(next.name)")
            try? await Task.sleep(for: .seconds(1))
        }
        report("koniec")
    }

    /// Dzwonek da się wyłączyć drugim naciśnięciem na opasce, a bez niego kończy się sam.
    private static func ring() async {
        let finder = PhoneFinder.shared, band = BandControl(id: "proba")
        func windows() -> Int { UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows).filter { $0.windowLevel > .alert && !$0.isHidden }.count }
        let before = windows()
        for event in [BandEvent.findPhone, .findPhoneEnded] {
            finder.toggle()
            try? await Task.sleep(for: .seconds(0.5))
            _ = band.handle(event)
            let isKept = finder.isRinging && windows() == before + 1
            try? await Task.sleep(for: .seconds(2))
            _ = band.handle(event)
            report("\(isKept && !finder.isRinging && windows() == before ? "DOBRZE" : "ŹLE") dzwonek wyłączony z opaski: \(event.name)")
            try? await Task.sleep(for: .seconds(1))
        }
        finder.toggle()
        try? await Task.sleep(for: .seconds(18))
        let isLong = finder.isRinging
        try? await Task.sleep(for: .seconds(4))
        report("\(isLong && !finder.isRinging && windows() == before ? "DOBRZE" : "ŹLE") dzwonek kończy się sam")
    }

    /// Fokus stoi na elemencie, a czas biegnie: każde pytanie ma dostać nową wartość, także bez dotknięcia.
    private static func touch(_ element: UIView) async {
        LiveElement.ElementView.isTested = true
        element.accessibilityElementDidBecomeFocused()
        let first = element.accessibilityValue
        _ = element.point(inside: CGPoint(x: 10, y: 10), with: nil)
        try? await Task.sleep(for: .seconds(3))
        let second = element.accessibilityValue
        report("\(second != first ? "DOBRZE" : "ŹLE") ponowne dotknięcie: \(first ?? "") -> \(second ?? "")")
    }

    private static func adjust(_ element: UIView) async {
        let before = element.accessibilityValue
        element.accessibilityIncrement()
        var now = element.accessibilityValue
        if now == before {
            element.accessibilityDecrement()
            now = element.accessibilityValue
        }
        // Po tym czasie wartość pochodzi już z odświeżonego ekranu.
        try? await Task.sleep(for: .seconds(1.3))
        let later = element.accessibilityValue
        report("\(now != before && now == later ? "DOBRZE" : "ŹLE") \(element.accessibilityLabel ?? ""): \(before ?? "") -> \(now ?? "") -> \(later ?? "")")
    }

    private static func describe(_ view: UIView) -> String { "[\(view.accessibilityLabel ?? "")] [\(view.accessibilityValue ?? "")]" }

    private static func report(_ text: String) {
        print("VO \(text)")
        fflush(stdout)
    }

    private static func elements() -> [UIView] {
        func all(_ view: UIView) -> [UIView] { (view is LiveElement.ElementView ? [view] : []) + view.subviews.flatMap(all) }
        return UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows).flatMap(all)
    }
}
#endif
