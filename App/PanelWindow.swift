import SwiftUI

/// Osobne okno nad całą aplikacją dla pól, na których dotyk nie należy do VoiceOvera ani do gestów systemowych, jak cofanie.
@MainActor
final class PanelWindow {
    private var window: UIWindow?
    private weak var previous: UIWindow?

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
        UIAccessibility.post(notification: .screenChanged, argument: nil)
        return true
    }

    func hide() {
        guard window != nil else { return }
        window?.isHidden = true
        window = nil
        previous?.makeKey()
        UIAccessibility.post(notification: .screenChanged, argument: nil)
    }
}
