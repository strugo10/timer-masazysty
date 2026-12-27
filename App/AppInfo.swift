import UIKit

enum AppInfo {
    /// Np. 3.6 (24).
    static let version: String = {
        let info = Bundle.main.infoDictionary
        return "\(info?["CFBundleShortVersionString"] as? String ?? "?") (\(info?["CFBundleVersion"] as? String ?? "?"))"
    }()

    /// Pierwszy wiersz logów: wersja, telefon i system.
    @MainActor static var header: String {
        var system = utsname()
        uname(&system)
        let model = withUnsafeBytes(of: &system.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        return "Timer \(version), \(model), iOS \(UIDevice.current.systemVersion), "
            + "VoiceOver \(UIAccessibility.isVoiceOverRunning ? "tak" : "nie")"
    }
}
