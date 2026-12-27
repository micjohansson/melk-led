import SwiftUI
import SyncCore

struct ProfileControls: View {
    @Bindable var automation: SyncAutomation
    @State private var confirmDelete = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Picker("Profile", selection: $automation.selectedProfile) {
                    Text("Choose a profile").tag("")
                    ForEach(automation.profiles) { profile in
                        Text("\(profile.name) · \(profile.sendToLights ? "Lights" : "Preview")").tag(profile.id)
                    }
                }
                .disabled(automation.working)
                Button("Refresh") { Task { await automation.refreshProfiles() } }.disabled(automation.working)
                Button("Load") { automation.loadSelected(start: false) }.disabled(automation.selectedProfile.isEmpty || automation.working || automation.store.busy)
                Button("Start profile") { automation.loadSelected(start: true) }.disabled(automation.selectedProfile.isEmpty || automation.working || automation.store.busy)
            }
            HStack {
                TextField("Profile name", text: $automation.profileName).textFieldStyle(.roundedBorder)
                Button("Save new") { automation.save(creating: true) }.disabled(automation.profileName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || automation.working || automation.store.busy)
                Button("Update selected") { automation.save(creating: false) }.disabled(automation.selectedProfile.isEmpty || automation.working || automation.store.busy || automation.profileName.isEmpty)
                Button("Delete") { confirmDelete = true }.disabled(automation.selectedProfile.isEmpty || automation.working || automation.store.busy)
            }
            Text(automation.profileMessage).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
            Text("Load applies saved values; Update selected replaces that profile with the current setup. Start profile uses its saved Preview/Lights mode.")
                .font(.caption).foregroundStyle(.secondary)
            Toggle("Allow sync API control for this session", isOn: Binding(get: { automation.controlEnabled }, set: { automation.setControl($0) }))
                .disabled(automation.store.poweringOff || automation.store.stoppingAPI)
            Toggle("Remember API control approval", isOn: Binding(get: { automation.rememberControl }, set: { automation.setRememberControl($0) }))
                .disabled(automation.store.poweringOff || automation.store.stoppingAPI)
            Text("When remembered, opening this app or using Deck Setup enables local API control and refreshes sources when needed. Local apps can start saved capture profiles. No profile starts automatically. Turn this off to revoke remembered approval.")
                .font(.caption).foregroundStyle(.secondary)
            Text("Local API clients can read source/window names, start saved profiles and change settings. Captured images remain in this app.")
                .font(.caption).foregroundStyle(.secondary)
            Text(automation.bridgeMessage).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
        }
        .alert("Delete the selected profile?", isPresented: $confirmDelete) {
            Button("Delete", role: .destructive) { automation.deleteSelected() }
            Button("Cancel", role: .cancel) {}
        } message: { Text("This removes the saved profile. It does not change the lights.") }
        .task { await automation.refreshProfiles() }
    }
}
