import SwiftUI

@main
struct TimerApp: App {
    @StateObject private var store: TimerStore
    @StateObject private var session: MassageSession
    @StateObject private var stopwatches: StopwatchStore
    @StateObject private var commands: Commands
    @StateObject private var gestureTest = GestureTest()
    @Environment(\.scenePhase) private var scenePhase

    init() {
        let stopwatches = StopwatchStore(), store = TimerStore(stopwatches: stopwatches.catalog), session = MassageSession()
        let commands = Commands(store: store, session: session, stopwatches: stopwatches)
        _store = StateObject(wrappedValue: store)
        _session = StateObject(wrappedValue: session)
        _stopwatches = StateObject(wrappedValue: stopwatches)
        _commands = StateObject(wrappedValue: commands)
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(store)
                .environmentObject(session)
                .environmentObject(gestureTest)
                .environmentObject(stopwatches)
                .environmentObject(commands)
                .environmentObject(commands.dictation)
                .task {
                    #if DEBUG
                    await VoiceOverCheck.runIfAsked()
                    #endif
                }
                .onChange(of: scenePhase) { old, phase in
                    if phase == .background {
                        gestureTest.enteredBackground()
                        GestureMonitor.shared.restart()
                        GestureControl.shared.enteredBackground()
                    }
                    if phase == .active, old != .active {
                        session.appBecameActive()
                        stopwatches.resume()
                        gestureTest.becameActive()
                        GestureMonitor.shared.restart()
                    }
                }
        }
    }
}
