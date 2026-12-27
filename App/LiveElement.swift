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
    /// Przesunięcie trzema palcami: 1 w lewo, czyli następna wartość, -1 w prawo. Bez tego przewija się ekran.
    var onScroll: ((Int) -> String)?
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
        view.onScroll = onScroll
        view.accessibilityHint = hint
        view.accessibilityTraits = isSelected ? [.button, .selected] : .button
        view.set(actions)
    }

    final class ElementView: UIView, UIContextMenuInteractionDelegate {
        var label: () -> String = { "" }
        var value: () -> String = { "" }
        var activate: () -> Void = {}
        var onFocus: () -> Void = {}
        /// Bez tej czynności przesunięcie palcem należy do ekranów.
        var onScroll: ((Int) -> String)? {
            didSet {
                left.isEnabled = onScroll != nil
                right.isEnabled = onScroll != nil
            }
        }
        weak var commands: Commands?
        private var actions: [TileAction] = []
        private let left = UISwipeGestureRecognizer(), right = UISwipeGestureRecognizer()

        init() {
            super.init(frame: .zero)
            isAccessibilityElement = true
            backgroundColor = .clear
            addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapped)))
            addInteraction(UIContextMenuInteraction(delegate: self))
            for (swipe, direction) in [(left, UISwipeGestureRecognizer.Direction.left), (right, .right)] {
                swipe.direction = direction
                swipe.addTarget(self, action: #selector(swiped))
                addGestureRecognizer(swipe)
            }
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

        @objc private func swiped(_ swipe: UISwipeGestureRecognizer) { _ = onScroll?(swipe.direction == .left ? 1 : -1) }

        /// Ekrany przewijają się dopiero wtedy, gdy przesunięcie nie należy do tego elementu.
        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard window != nil, onScroll != nil else { return }
            var parent = superview
            while let view = parent {
                if let scroll = view as? UIScrollView {
                    scroll.panGestureRecognizer.require(toFail: left)
                    scroll.panGestureRecognizer.require(toFail: right)
                }
                parent = view.superview
            }
        }

        override var accessibilityLabel: String? { get { label() } set {} }
        override var accessibilityValue: String? { get { value() } set {} }

        override func accessibilityActivate() -> Bool {
            activate()
            return true
        }

        override func accessibilityElementDidBecomeFocused() { onFocus() }

        /// Fałsz oddaje gest ekranom, które przewijają się tak jak dotąd.
        override func accessibilityScroll(_ direction: UIAccessibilityScrollDirection) -> Bool {
            guard let onScroll else { return false }
            let step: Int
            switch direction {
            case .left, .next: step = 1
            case .right, .previous: step = -1
            default: return false
            }
            UIAccessibility.post(notification: .pageScrolled, argument: onScroll(step))
            return true
        }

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
