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
    /// Machnięcie w górę (1) lub w dół (-1). Zwraca nową wartość albo nic, gdy dalej już się nie da.
    var onAdjust: ((Int) -> String?)?
    /// Dla elementów z czasem: opis stanu, który zmienia się przy starcie i zatrzymaniu, ale nie co sekundę.
    var timeState: String?
    /// Czy zaraz po pokazaniu przejąć fokus.
    var takesFocus = false
    @Environment(\.screenMagicTap) private var screenMagicTap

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
        view.onAdjust = onAdjust
        view.magicTap = screenMagicTap
        view.adjusted = nil
        var traits: UIAccessibilityTraits = onAdjust == nil ? .button : .adjustable
        if isSelected { traits.insert(.selected) }
        // Od początku, bo VoiceOver pamięta też cechy. Dzięki temu pyta o czas od nowa.
        if timeState != nil { traits.insert(.updatesFrequently) }
        view.accessibilityTraits = traits
        view.changed(to: timeState)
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
        var onAdjust: ((Int) -> String?)?
        /// Wartość po machnięciu, dopóki ekran się nie odświeży. VoiceOver pyta o nią od razu.
        var adjusted: String?
        /// Czynność ekranu ustawień; bez niej działa ta z ekranu głównego.
        var magicTap: (() -> Void)?
        weak var commands: Commands?

        /// To, co element mówi VoiceOverowi.
        private struct Reading: Equatable { let label: String?, value: String? }

        /// Próba w symulatorze, w którym nie ma VoiceOvera.
        static var isTested = false
        /// Czy VoiceOver przy dotknięciu pyta aplikację, co jest pod palcem. Wiadomo to po pierwszym takim pytaniu.
        private static var seesTouches = false
        /// Biegnący czas podany przy ostatnim dotknięciu. Bez tego VoiceOver mógłby mówić o każdej sekundzie.
        private var frozen: Reading?
        private var frozenAt = 0.0, lastTouch = 0.0
        private var hasVoiceOver = false, isTime = false
        private var state: String?
        /// Ile razy VoiceOver zapytał o wartość.
        private var reads = 0
        private var refresh: Task<Void, Never>?

        private var isVoiceOver: Bool { UIAccessibility.isVoiceOverRunning || Self.isTested }
        private var now: Double { ProcessInfo.processInfo.systemUptime }
        private var live: Reading { Reading(label: label(), value: adjusted ?? value()) }

        private var reading: Reading {
            guard isTime, hasVoiceOver else { return live }
            // Gdy nie wiadomo o dotknięciach, wartość sama się odświeża.
            if let frozen, Self.seesTouches || now - frozenAt < 3 { return frozen }
            return freeze()
        }

        @discardableResult
        private func freeze() -> Reading {
            let new = live
            frozen = new
            frozenAt = now
            return new
        }

        /// Start, zatrzymanie albo inna nagła zmiana, także wywołana gestem.
        func changed(to new: String?) {
            isTime = new != nil
            let isSame = state == new
            state = new
            guard isTime, !isSame, isVoiceOver else { return }
            freeze()
            // Komunikat o zmianie ma najpierw wybrzmieć.
            if hasVoiceOver, !Self.seesTouches { readAgain(after: 4) }
        }

        /// VoiceOver przy ponownym dotknięciu tego samego elementu potrafi powtórzyć zapamiętaną wartość.
        /// Jeśli po dotknięciu nie zapyta o nową, trzeba mu kazać przeczytać element od nowa.
        private func touched() {
            let time = now, isNew = time - lastTouch > 0.7
            lastTouch = time
            guard isNew else { return }
            Self.seesTouches = true
            freeze()
            if hasVoiceOver { readAgain(after: 0.35) }
        }

        private func readAgain(after delay: Double) {
            let before = reads
            refresh?.cancel()
            refresh = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(delay))
                guard !Task.isCancelled, let self, self.hasVoiceOver, self.window != nil, self.reads == before else { return }
                self.freeze()
                UIAccessibility.post(notification: .layoutChanged, argument: self)
            }
        }

        override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
            let isInside = super.point(inside: point, with: event)
            if isInside, isVoiceOver { touched() }
            return isInside
        }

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
                    self?.frozen = nil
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

        override var accessibilityLabel: String? {
            get {
                reads += 1
                return reading.label
            }
            set {}
        }
        override var accessibilityValue: String? {
            get {
                reads += 1
                return reading.value
            }
            set {}
        }

        override func accessibilityIncrement() { adjust(1) }
        override func accessibilityDecrement() { adjust(-1) }

        private func adjust(_ step: Int) {
            guard let new = onAdjust?(step) else { return }
            adjusted = new
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(1))
                if self?.adjusted == new { self?.adjusted = nil }
            }
        }

        override func accessibilityActivate() -> Bool {
            refresh?.cancel()
            activate()
            // VoiceOver czyta element zaraz po stuknięciu, zanim odświeży się ekran.
            frozen = nil
            return true
        }

        override func accessibilityElementDidBecomeFocused() {
            hasVoiceOver = true
            freeze()
            onFocus()
        }

        override func accessibilityElementDidLoseFocus() {
            hasVoiceOver = false
            frozen = nil
            refresh?.cancel()
        }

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
            guard let magicTap = magicTap ?? commands?.magicTap else { return false }
            magicTap()
            return true
        }

        override func accessibilityPerformEscape() -> Bool {
            // Na ekranie ustawień potarcie dwoma palcami cofa o jeden ekran.
            if !Navigator.shared.path.isEmpty {
                Navigator.shared.path.removeLast()
                return true
            }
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

private struct ScreenMagicTap: EnvironmentKey {
    static let defaultValue: (() -> Void)? = nil
}

extension EnvironmentValues {
    var screenMagicTap: (() -> Void)? {
        get { self[ScreenMagicTap.self] }
        set { self[ScreenMagicTap.self] = newValue }
    }
}

extension View {
    /// Dwa stuknięcia dwoma palcami na całym ekranie, także z fokusem na elementach UIKit.
    func magicTap(_ action: @escaping () -> Void) -> some View {
        accessibilityAction(.magicTap, action).environment(\.screenMagicTap, action)
    }
}
