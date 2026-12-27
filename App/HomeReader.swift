import Foundation
import HomeKit

/// Czyta układ domu z HomeKit. Tylko odczyt.
final class HomeReader: NSObject, ObservableObject, HMHomeManagerDelegate {
    @Published private(set) var status = "Czekam na odpowiedź HomeKit."

    private let manager = HMHomeManager()
    private var loaded = false

    override init() {
        super.init()
        manager.delegate = self
        refresh()
        // Bez uprawnienia HomeKit może w ogóle nie odpowiedzieć.
        DispatchQueue.main.asyncAfter(deadline: .now() + 15) { [weak self] in
            guard let self, !self.loaded else { return }
            self.status = "HomeKit nie odpowiada od 15 sekund. " + self.permission
        }
    }

    func homeManagerDidUpdateHomes(_ manager: HMHomeManager) {
        DispatchQueue.main.async {
            self.loaded = true
            self.refresh()
        }
    }

    func homeManager(_ manager: HMHomeManager, didUpdate status: HMHomeManagerAuthorizationStatus) {
        DispatchQueue.main.async { self.refresh() }
    }

    /// Czy podpis zawiera uprawnienie HomeKit. Profil jest w pliku, który dodaje instalator.
    private var permission: String {
        guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
              let data = try? Data(contentsOf: url) else { return "Nie mogę sprawdzić uprawnienia HomeKit w podpisie." }
        return data.range(of: Data("com.apple.developer.homekit".utf8)) == nil
            ? "Podpis nie zawiera uprawnienia HomeKit. Włącz je w SideInstaller i zainstaluj aplikację ponownie."
            : "Podpis zawiera uprawnienie HomeKit."
    }

    private func refresh() {
        let access = manager.authorizationStatus
        if access.contains(.restricted) {
            status = "Dostęp do HomeKit jest zablokowany na tym telefonie."
        } else if access.contains(.determined), !access.contains(.authorized) {
            status = "Brak zgody na dostęp do domu. Włącz ją w Ustawieniach, w Prywatność i ochrona, HomeKit. " + permission
        } else if !loaded {
            status = "Czekam na odpowiedź HomeKit."
        } else if manager.homes.isEmpty {
            status = "Nie znalazłam żadnego domu. " + permission
        } else {
            let devices = manager.homes.reduce(0) { $0 + $1.accessories.count }
            let scenes = manager.homes.reduce(0) { $0 + $1.actionSets.count }
            status = "Gotowe. Domy: \(manager.homes.count), urządzenia: \(devices), sceny: \(scenes)."
        }
    }

    func report() -> String {
        var lines = ["Lista HomeKit", status, permission]
        for home in manager.homes {
            lines += ["", "Dom: \(home.name)", "Centrum domowe: \(hub(home.homeHubState))"]
            lines.append("Pokoje: " + list(home.rooms.map(\.name)))
            for accessory in home.accessories.sorted(by: { $0.name < $1.name }) {
                lines += ["", "Urządzenie: \(accessory.name)",
                          "Pokój: \(accessory.room?.name ?? "brak")",
                          "Kategoria: \(accessory.category.localizedDescription)",
                          "Osiągalne: \(accessory.isReachable ? "tak" : "nie")"]
                for service in accessory.services where service.serviceType != HMServiceTypeAccessoryInformation {
                    let features = service.characteristics.map { item in
                        let watched = item.properties.contains(HMCharacteristicPropertySupportsEventNotification)
                        return item.localizedDescription + (watched ? " (zgłasza zmiany)" : "")
                    }
                    lines.append("Usługa \(service.name), \(service.localizedDescription): " + list(features))
                }
            }
            lines += ["", "Sceny: " + list(home.actionSets.map(\.name))]
            lines.append("Automatyzacje: " + list(home.triggers.map { "\($0.name) (\($0.isEnabled ? "włączona" : "wyłączona"))" }))
        }
        return lines.joined(separator: "\n")
    }

    private func list(_ names: [String]) -> String { names.isEmpty ? "brak" : names.joined(separator: ", ") }

    private func hub(_ state: HMHomeHubState) -> String {
        switch state {
        case .connected: return "połączone"
        case .disconnected: return "rozłączone"
        case .notAvailable: return "brak"
        @unknown default: return "nieznane"
        }
    }
}
