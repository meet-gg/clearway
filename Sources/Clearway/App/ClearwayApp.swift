import SwiftUI
import ClearwayCore

@main
struct ClearwayApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @StateObject private var state = AppState.shared
    @StateObject private var settings = AppSettings.shared

    var body: some Scene {
        WindowGroup("Clearway", id: "main") {
            RootView()
                .environmentObject(state)
                .frame(minWidth: 1100, minHeight: 720)
        }
        .windowStyle(.hiddenTitleBar)
        .commands { AppCommands(state: state) }

        Settings {
            SettingsView().environmentObject(state)
        }

        MenuBarExtra(isInserted: Binding(
            get: { settings.showMenuBar },
            // MenuBarExtra writes this back on every update; only publish real changes or it recurses.
            set: { if $0 != settings.showMenuBar { settings.showMenuBar = $0 } }
        )) {
            MenuBarPanel().environmentObject(state)
        } label: {
            MenuBarLabel().environmentObject(state)
        }
        .menuBarExtraStyle(.window)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        if let dir = SelfTest.outputDir {
            Task { @MainActor in await SelfTest.run(dir) }
            return
        }
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        Task { @MainActor in
            SmartCareScheduler.shared.start()
            AppUpdater.shared.start()
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}

/// Menu commands as a concrete type (an inline builder here crashed optimized builds at launch).
struct AppCommands: Commands {
    let state: AppState

    var body: some Commands {
        CommandGroup(after: .appInfo) {
            Button("Check for Updates…") { Task { @MainActor in await AppUpdater.shared.check(userInitiated: true) } }
            Button("Command Bar…") { state.showCommandBar = true }.keyboardShortcut("k", modifiers: .command)
        }
        CommandMenu("Go") {
            ForEach(Tool.allCases) { t in
                Button(t.title) { state.selection = t }
            }
        }
    }
}
