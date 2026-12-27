import AppKit
import SwiftUI
import SyncCore

struct ServiceControls: View {
    @Bindable var store: SyncStore
    @Bindable var automation: SyncAutomation
    @State private var launchMessage = ""

    static var releaseLabel: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "Development"
        let channel = Bundle.main.object(forInfoDictionaryKey: "MelkReleaseLabel") as? String ?? ""
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        return "\(version) · \(channel) (build \(build))"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Button("Start LED API") { startAPI() }
                    .disabled(store.stoppingAPI || store.poweringOff)
                Button(store.stoppingAPI ? "Stopping API…" : "Stop LED API") { stopAPI() }
                    .disabled(store.stoppingAPI || store.poweringOff || store.loadingDevices || store.loadingSources)
                Button("Check API") { Task { await store.refreshDevices() } }.disabled(store.busy)
                Button("API docs") {
                    launchMessage = NSWorkspace.shared.open(LightAPI.baseURL.appendingPathComponent("docs"))
                        ? "API docs opened in your browser. The LED API must be running."
                        : "Could not open API docs. Open http://127.0.0.1:8765/docs in your browser."
                }
                Spacer()
            }
            HStack {
                Text(store.apiStatus).font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button(store.poweringOff ? "Turning lights off…" : "Turn all lights off") { automation.turnOffLights() }
                    .disabled(store.poweringOff || store.stoppingAPI)
            }
            Text("Stop LED API stops sync and leaves the lights at their last state. Turn all lights off stops sync and sends Off to every configured controller. Both disable this session’s sync API control.")
                .font(.caption).foregroundStyle(.secondary)
            if !launchMessage.isEmpty { Text(launchMessage).font(.caption).textSelection(.enabled) }
        }
    }

    private func stopAPI() {
        let launcher = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/MelkLED/Stop LED API.app")
        guard FileManager.default.fileExists(atPath: launcher.path) else {
            launchMessage = "Install the updated beta to connect its Stop LED API launcher. See Help → Beta guide."
            return
        }
        launchMessage = ""
        automation.stopAPI { NSWorkspace.shared.open(launcher) }
    }

    private func startAPI() {
        let launcher = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/MelkLED/Start LED API.app")
        guard FileManager.default.fileExists(atPath: launcher.path) else {
            launchMessage = "Install the local beta to connect its API launcher. See Help → Beta guide."
            return
        }
        launchMessage = NSWorkspace.shared.open(launcher)
            ? "Starting API in the background. Click Check API once it is ready. Logs: ~/Library/Logs/MelkLED/start.log"
            : "Could not open the API launcher. Reinstall the beta to repair it."
        automation.restoreRememberedControl(explicit: true)
    }
}
