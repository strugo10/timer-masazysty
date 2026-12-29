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
    /// Nagłówek, po którym skacze pokrętło VoiceOvera.
    var isHeader = false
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
        if isHeader { traits.insert(.header) }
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

        /// Próba w symulatorze, w którym nie ma VoiceOvera.
        static var isTested = false
        private var lastTouch = 0.0, lastRead = 0.0
        private var hasVoiceOver = false, isTime = false
        private var state: String?
        private var refresh: Task<Void, Never>?

        private var isVoiceOver: Bool { UIAccessibility.isVoiceOverRunning || Self.isTested }
        private var now: Double { ProcessInfo.processInfo.systemUptime }

        /// Zawsze bieżąca wartość. Zapamiętywanie jej między dotknięciami sprawiało, że VoiceOver czytał stary czas.
        private func read(_ text: String, _ what: String) -> String {
            lastRead = now
            if isTime, hasVoiceOver { VoiceOverLog.add("\(what): \(text)") }
            return text
        }

        /// Start, zatrzymanie albo inna nagła zmiana, także wywołana gestem.
        func changed(to new: String?) {
            isTime = new != nil
            let isSame = state == new, isFirst = state == nil
            state = new
            guard isTime, !isSame, !isFirst, isVoiceOver, hasVoiceOver else { return }
            // Od razu, żeby komunikat o zmianie, który przychodzi chwilę później, zabrzmiał w całości.
            readAgain("zmiana")
        }

        /// VoiceOver pamięta tekst elementu, na którym już stoi. To każe mu pobrać go od nowa.
        private func readAgain(_ reason: String) {
            VoiceOverLog.add("odśwież, \(reason)")
            UIAccessibility.post(notification: .layoutChanged, argument: self)
        }

        /// Ponowne dotknięcie tego samego elementu. Jeśli VoiceOver nie pytał ostatnio o czas, mówi stary.
        private func touched() {
            let time = now, isNew = time - lastTouch > 0.7
            lastTouch = time
            guard isNew, isTime, hasVoiceOver else { return }
            VoiceOverLog.add("dotyk")
            refresh?.cancel()
            refresh = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(0.35))
                guard !Task.isCancelled, let self, self.hasVoiceOver, self.window != nil, self.now - self.lastRead > 1.2 else { return }
                self.readAgain("dotyk")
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
                read(label(), "nazwa")
            }
            set {}
        }
        override var accessibilityValue: String? {
            get {
                read(adjusted ?? value(), "wartość")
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
            return true
        }

        override func accessibilityElementDidBecomeFocused() {
            hasVoiceOver = true
            if isTime { VoiceOverLog.add("fokus") }
            onFocus()
        }

        override func accessibilityElementDidLoseFocus() {
            hasVoiceOver = false
            if isTime { VoiceOverLog.add("koniec fokusu") }
            refresh?.cancel()
        }

        /// Fałsz oddaje gest ekranom, które przewijają się w górę i w dół.
        override func accessibilityScroll(_ direction: UIAccessibilityScrollDirection) -> Bool {
            // Element bez własnego przewijania oddaje ruch w bok kartom.
            guard let onScroll else { return Navigator.shared.scroll(direction) }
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

/// Ostatnie pytania VoiceOvera o elementy z czasem. Trafiają do raportu, bo symulator nie ma VoiceOvera.
@MainActor
enum VoiceOverLog {
    private(set) static var lines: [String] = []
    private static var last = ""

    static func add(_ text: String) {
        // Kilka takich samych pytań pod rząd niczego nie wnosi.
        guard text != last else { return }
        last = text
        lines.append(String(format: "%.1f ", ProcessInfo.processInfo.systemUptime.truncatingRemainder(dividingBy: 10_000)) + text)
        if lines.count > 160 { lines.removeFirst(lines.count - 160) }
    }

    static func clear() { lines = [] }
}
