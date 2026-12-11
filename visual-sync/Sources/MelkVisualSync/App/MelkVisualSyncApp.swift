import AppKit
import SwiftUI

@main
struct MelkVisualSyncApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var store = SyncStore()

    var body: some Scene {
        WindowGroup("Melk Visual Sync", id: "main") {
            ContentView(store: store)
        }
        .defaultSize(width: 850, height: 740)
        .commands {
            CommandMenu("Sync") {
                Button("Stop sync") { store.stop() }
                    .keyboardShortcut(".", modifiers: .command)
                    .disabled(!store.running)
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
