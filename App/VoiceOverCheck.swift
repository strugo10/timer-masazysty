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
        // Trwający timer: wznowienie, trzy sekundy i zatrzymanie. Ostatni wiersz porównuje się ze zrzutem ekranu.
        guard let timer = elements().first(where: { $0.accessibilityValue?.hasPrefix("wstrzymany") == true }) else { return report("koniec") }
        report("przed: \(describe(timer))")
        _ = timer.accessibilityActivate()
        try? await Task.sleep(for: .seconds(3.4))
        if let running = elements().first(where: { $0.accessibilityValue?.hasPrefix("trwa") == true }) {
            report("biegnie: \(describe(running))")
            _ = running.accessibilityActivate()
            report("tuż po zatrzymaniu: \(describe(running))")
        }
        try? await Task.sleep(for: .seconds(1))
        report("zatrzymany: \(elements().filter { $0.accessibilityValue?.hasPrefix("wstrzymany") == true }.map(describe).joined(separator: " "))")
        report("koniec")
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
