import SwiftUI
import UIKit

/// Ostatnio usunięte timery, stopery i ulubione. Przywraca je potrząśnięcie telefonem, dopóki aplikacja działa.
@MainActor
final class Trash: ObservableObject {
    static let shared = Trash()

    struct Entry {
        let title: String
        let restore: () -> Void
    }

    private static let limit = 30

    @Published private(set) var entries: [Entry] = []
    /// Pytanie po potrząśnięciu.
    @Published var asks = false

    private let speaker = Speaker()

    var last: Entry? { entries.last }

    /// Od razu mówi, co usunięto i jak to cofnąć.
    func add(_ title: String, restore: @escaping () -> Void) {
        entries = entries.suffix(Self.limit - 1) + [Entry(title: title, restore: restore)]
        speaker.say("Usunięto: \(title). Potrząśnij, aby przywrócić", after: 0.6, always: true)
    }

    /// Od ostatnio usuniętego.
    func restoreLast() {
        guard let entry = entries.popLast() else { return }
        entry.restore()
        speaker.say("Przywrócono: \(entry.title)", after: 0.6, always: true)
    }

    /// Wyłączenie potrząśnięcia w Ustawieniach iPhone'a obowiązuje też tutaj.
    func shaken() { if !entries.isEmpty, UIAccessibility.isShakeToUndoEnabled { asks = true } }
}

extension View {
    /// Pytanie jak przy systemowym cofaniu.
    func asksToRestore() -> some View { modifier(RestoreQuestion()) }
}

private struct RestoreQuestion: ViewModifier {
    @ObservedObject private var trash = Trash.shared

    func body(content: Content) -> some View {
        content.alert("Przywrócić usunięte?", isPresented: $trash.asks) {
            Button("Przywróć") { trash.restoreLast() }
            Button("Anuluj", role: .cancel) {}
        } message: {
            Text(trash.last?.title ?? "")
        }
    }
}

extension UIWindow {
    override open func motionEnded(_ motion: UIEvent.EventSubtype, with event: UIEvent?) {
        super.motionEnded(motion, with: event)
        if motion == .motionShake { Trash.shared.shaken() }
    }

    /// Przesunięcie trzema palcami, którego nie przyjął żaden element ani lista, przechodzi na sąsiednią kartę.
    override open func accessibilityScroll(_ direction: UIAccessibilityScrollDirection) -> Bool {
        windowLevel == .normal && Navigator.shared.scroll(direction) || super.accessibilityScroll(direction)
    }
}
