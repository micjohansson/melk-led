import AppKit
import SwiftUI

struct ServiceControls: View {
    @Bindable var store: SyncStore
    @Bindable var automation: SyncAutomation
    @State private var launchMessage = ""

    static var releaseLabel: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "Development"
        let channel = Bundle.main.object(forInfoDictionaryKey: "MelkReleaseLabel") as? String ?? ""
        return "\(version) · \(channel)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Button("Start LED API") { startAPI() }
                Button("Check API") { Task { await store.refreshDevices() } }.disabled(store.busy)
                Text(store.apiStatus).font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button(store.poweringOff ? "Turning lights off…" : "Turn all lights off") { automation.turnOffLights() }
                    .disabled(store.poweringOff)
            }
            Text("Turn all lights off stops sync and disables this session’s sync API control, then sends Off to every configured controller. Stop sync keeps the last colour.")
                .font(.caption).foregroundStyle(.secondary)
            if !launchMessage.isEmpty { Text(launchMessage).font(.caption).textSelection(.enabled) }
        }
    }

    private func startAPI() {
        let launcher = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/MelkLED/Start LED API.command")
        guard FileManager.default.fileExists(atPath: launcher.path) else {
            launchMessage = "Install the local beta to connect its API launcher. See Help → Beta guide."
            return
        }
        launchMessage = NSWorkspace.shared.open(launcher)
            ? "API launcher opened in Terminal. Click Check API once it is ready."
            : "Could not open the API launcher. Reinstall the beta to repair it."
    }
}
