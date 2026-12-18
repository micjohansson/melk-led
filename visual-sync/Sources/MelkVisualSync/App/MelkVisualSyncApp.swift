import AppKit
import SwiftUI

@main
struct MelkVisualSyncApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var store: SyncStore
    @State private var automation: SyncAutomation

    init() {
        let state = SyncStore()
        _store = State(initialValue: state)
        _automation = State(initialValue: SyncAutomation(store: state))
    }

    var body: some Scene {
        WindowGroup("Melk Visual Sync", id: "main") {
            ContentView(store: store, automation: automation)
        }
        .defaultSize(width: 850, height: 740)
        .commands {
            CommandMenu("Sync") {
                Button("Stop sync") { automation.stop() }
                    .keyboardShortcut(".", modifiers: .command)
                    .disabled(!automation.canStop)
                Button("Turn all lights off") { automation.turnOffLights() }
                    .disabled(store.poweringOff || store.stoppingAPI)
            }
            CommandGroup(replacing: .help) {
                Button("Beta guide") {
                    if let guide = Bundle.main.url(forResource: "BetaGuide", withExtension: "txt") {
                        NSWorkspace.shared.open(guide)
                    }
                }
            }
            CommandGroup(replacing: .newItem) {}
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}
