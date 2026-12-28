import SwiftUI

/// Osobne okno nad całą aplikacją dla pól, na których dotyk nie należy do VoiceOvera ani do gestów systemowych, jak cofanie.
@MainActor
final class PanelWindow {
    private var window: UIWindow?
    private weak var previous: UIWindow?
    private var focusing: Task<Void, Never>?

    var isOpen: Bool { window != nil }

    /// Fałsz, gdy aplikacja jest w tle.
    func show(_ content: some View) -> Bool {
        guard window == nil, let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first(where: { $0.activationState != .background })
        else { return false }
        previous = scene.keyWindow
        let new = UIWindow(windowScene: scene), host = UIHostingController(rootView: content)
        host.view.accessibilityViewIsModal = true
        new.windowLevel = .alert + 1
        new.overrideUserInterfaceStyle = Appearance.current.style
        new.rootViewController = host
        new.makeKeyAndVisible()
        window = new
        focusPad()
        return true
    }

    /// Fokus od razu na polu dotyku. Dopóki jest na innym elemencie, VoiceOver nie oddaje aplikacji gestów z tego pola.
    func focusPad() {
        focusing?.cancel()
        focusing = Task { [weak self] in
            for (attempt, delay) in [0.1, 0.5, 0.8].enumerated() {
                try? await Task.sleep(for: .seconds(delay))
                guard !Task.isCancelled, let window = self?.window, let pad = Self.pad(in: window), !pad.accessibilityElementIsFocused() else { return }
                UIAccessibility.post(notification: attempt == 0 ? .screenChanged : .layoutChanged, argument: pad)
            }
        }
    }

    static func pad(in view: UIView) -> TouchPad.PadView? {
        if let pad = view as? TouchPad.PadView { return pad }
        return view.subviews.lazy.compactMap { pad(in: $0) }.first
    }

    func hide() {
        guard window != nil else { return }
        focusing?.cancel()
        window?.isHidden = true
        window = nil
        previous?.makeKey()
        UIAccessibility.post(notification: .screenChanged, argument: nil)
    }
}
