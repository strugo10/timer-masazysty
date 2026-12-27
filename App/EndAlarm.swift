import ActivityKit
import AlarmKit
import SwiftUI

struct MassageAlarmMetadata: AlarmMetadata {}

/// Alarm systemowy na koniec sesji. Przebija się przez tryb cichy i skupienie.
@MainActor
enum EndAlarm {
    private static let key = "alarmID"

    static func requestPermission() async -> Bool {
        let manager = AlarmManager.shared
        if manager.authorizationState == .notDetermined {
            _ = try? await manager.requestAuthorization()
        }
        return manager.authorizationState == .authorized
    }

    static func schedule(at date: Date) async -> Bool {
        cancel()
        let id = UUID()
        let attributes = AlarmAttributes(
            presentation: AlarmPresentation(alert: AlarmPresentation.Alert(title: "Koniec sesji")),
            metadata: MassageAlarmMetadata(),
            tintColor: Color(TileColor.accent))
        let configuration = AlarmManager.AlarmConfiguration.alarm(
            schedule: .fixed(date),
            attributes: attributes,
            sound: .default)
        do {
            _ = try await AlarmManager.shared.schedule(id: id, configuration: configuration)
            UserDefaults.standard.set(id.uuidString, forKey: key)
            return true
        } catch {
            return false
        }
    }

    static func cancel() {
        guard let text = UserDefaults.standard.string(forKey: key), let id = UUID(uuidString: text) else { return }
        try? AlarmManager.shared.cancel(id: id)
        UserDefaults.standard.removeObject(forKey: key)
    }
}
