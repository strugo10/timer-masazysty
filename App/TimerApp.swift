import SwiftUI

@main
struct TimerApp: App {
    @StateObject private var store = TimerStore()
    @StateObject private var session = MassageSession()
    @StateObject private var gestureTest = GestureTest()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(store)
                .environmentObject(session)
                .environmentObject(gestureTest)
                .onChange(of: scenePhase) { old, phase in
                    if phase == .background {
                        gestureTest.enteredBackground()
                        GestureMonitor.shared.restart()
                    }
                    if phase == .active, old != .active {
                        session.appBecameActive()
                        gestureTest.becameActive()
                        GestureMonitor.shared.restart()
                    }
                }
        }
    }
}
