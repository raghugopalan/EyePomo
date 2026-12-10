import SwiftUI

@main
struct EyePomoApp: App {
    @StateObject private var store: Store
    @StateObject private var engine: PomodoroEngine
    @StateObject private var ui = UIState()

    init() {
        let s = Store()
        _store = StateObject(wrappedValue: s)
        _engine = StateObject(wrappedValue: PomodoroEngine(store: s))
    }

    var body: some Scene {
        Window("EyePomo", id: "main") {
            ContentView()
                .environmentObject(store)
                .environmentObject(engine)
                .environmentObject(ui)
                .frame(minWidth: 900, minHeight: 680)
        }
        .windowResizability(.contentMinSize)
        .commands { AppCommands(ui: ui, engine: engine) }

        Settings {
            SettingsView().environmentObject(store)
        }

        MenuBarExtra {
            MenuContent()
                .environmentObject(store)
                .environmentObject(engine)
                .environmentObject(ui)
        } label: {
            HStack(spacing: 4) {
                Image(systemName: engine.phase.isBreak ? "cup.and.saucer.fill" : "eye")
                if engine.phase != .idle {
                    Text(fmtClock(engine.remaining)).monospacedDigit()
                }
            }
        }
    }
}

struct AppCommands: Commands {
    let ui: UIState
    let engine: PomodoroEngine

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("New Project…") { ui.showNew = true }.keyboardShortcut("n")
        }
        CommandMenu("Timer") {
            Button("Start / Pause") { engine.toggle() }.keyboardShortcut(.return, modifiers: .command)
            Button("Skip to Next Phase") { engine.skip() }.keyboardShortcut("s", modifiers: [.command, .shift])
            Button("Reset") { engine.reset() }.keyboardShortcut("r")
            Divider()
            Button("Show Timer") { ui.tab = .timer }.keyboardShortcut("1")
            Button("Show Reports") { ui.tab = .reports }.keyboardShortcut("2")
        }
    }
}
