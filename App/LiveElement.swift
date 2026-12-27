import SwiftUI
import UIKit

/// Czynność pod przytrzymaniem i w czynnościach VoiceOvera.
struct TileAction {
    let title: String
    let run: () -> Void

    init(_ title: String, _ run: @escaping () -> Void) {
        self.title = title
        self.run = run
    }
}

/// Dotyk i VoiceOver dla kafelka, który sam jest tylko rysunkiem.
/// SwiftUI przekazuje VoiceOverowi wartość z opóźnieniem, więc zmieniający się czas bywał nieaktualny.
/// Ten element liczy wartość dopiero w chwili, gdy VoiceOver o nią pyta.
struct LiveElement: UIViewRepresentable {
    @EnvironmentObject private var commands: Commands
    let label: () -> String
    let value: () -> String
    var hint = ""
    var isSelected = false
    var actions: [TileAction] = []
    let activate: () -> Void
    var onFocus: () -> Void = {}
    /// Czy zaraz po pokazaniu przejąć fokus.
    var takesFocus = false

    func makeUIView(context: Context) -> ElementView {
        let view = ElementView()
        update(view)
        if takesFocus {
            Task { @MainActor [weak view] in
                try? await Task.sleep(for: .milliseconds(400))
                if let view, view.window != nil { UIAccessibility.post(notification: .layoutChanged, argument: view) }
            }
        }
        return view
    }

    func updateUIView(_ view: ElementView, context: Context) { update(view) }

    private func update(_ view: ElementView) {
        view.label = label
        view.value = value
        view.activate = activate
        view.onFocus = onFocus
        view.commands = commands
        view.accessibilityHint = hint
        view.accessibilityTraits = isSelected ? [.button, .selected] : .button
        view.set(actions)
    }

    final class ElementView: UIView, UIContextMenuInteractionDelegate {
        var label: () -> String = { "" }
        var value: () -> String = { "" }
        var activate: () -> Void = {}
        var onFocus: () -> Void = {}
        weak var commands: Commands?
        private var actions: [TileAction] = []

        init() {
            super.init(frame: .zero)
            isAccessibilityElement = true
            backgroundColor = .clear
            addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapped)))
            addInteraction(UIContextMenuInteraction(delegate: self))
        }

        required init?(coder: NSCoder) { nil }

        /// Lista dla VoiceOvera zmienia się tylko wtedy, gdy są w niej inne czynności, żeby nie gubić miejsca przy wybieraniu.
        func set(_ new: [TileAction]) {
            let isSame = new.map(\.title) == actions.map(\.title)
            actions = new
            if isSame, accessibilityCustomActions != nil { return }
            accessibilityCustomActions = new.map(\.title).map { title in
                UIAccessibilityCustomAction(name: title) { [weak self] _ in
                    guard let action = self?.actions.first(where: { $0.title == title }) else { return false }
                    action.run()
                    return true
                }
            }
        }

        @objc private func tapped() { activate() }

        override var accessibilityLabel: String? { get { label() } set {} }
        override var accessibilityValue: String? { get { value() } set {} }

        override func accessibilityActivate() -> Bool {
            activate()
            return true
        }

        override func accessibilityElementDidBecomeFocused() { onFocus() }

        override func accessibilityPerformMagicTap() -> Bool {
            guard let magicTap = commands?.magicTap else { return false }
            magicTap()
            return true
        }

        override func accessibilityPerformEscape() -> Bool {
            guard let escape = commands?.escape else { return false }
            escape()
            return true
        }

        func contextMenuInteraction(_ interaction: UIContextMenuInteraction, configurationForMenuAtLocation location: CGPoint) -> UIContextMenuConfiguration? {
            guard !actions.isEmpty else { return nil }
            return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
                UIMenu(children: (self?.actions ?? []).map { action in UIAction(title: action.title) { _ in action.run() } })
            }
        }
    }
}
