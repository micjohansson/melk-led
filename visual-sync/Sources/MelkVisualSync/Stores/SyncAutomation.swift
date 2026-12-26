import Foundation
import Observation
import SyncCore

@MainActor
@Observable
final class SyncAutomation {
    var profiles: [SyncProfile] = []
    var selectedProfile = ""
    var profileName = ""
    private(set) var profileMessage = "Connect to the updated API to load profiles."
    private(set) var bridgeMessage = "API control is off."
    private(set) var controlEnabled = false
    private(set) var working = false
    @ObservationIgnored let store: SyncStore
    @ObservationIgnored private let client = AutomationClient()
    @ObservationIgnored private var pollTask: Task<Void, Never>?
    @ObservationIgnored private var workTask: Task<Void, Never>?
    @ObservationIgnored private var session: String?
    @ObservationIgnored private var remoteCommand: String?
    @ObservationIgnored private var generation = UUID()
    @ObservationIgnored private var controlGeneration = UUID()

    init(store: SyncStore) { self.store = store }

    var canStop: Bool { !store.stopping && !store.poweringOff && !store.stoppingAPI && (store.running || working) }

    func stopAPI(using launch: @escaping () -> Bool) {
        guard !store.stoppingAPI, !store.poweringOff, !store.loadingDevices, !store.loadingSources else { return }
        disableControl()
        stop()
        store.stopAPI(using: launch)
    }

    func turnOffLights() {
        guard !store.poweringOff, !store.stoppingAPI else { return }
        // Drop the mailbox lease as well as local work: a queued remote Start
        // must not arrive just after Off and relight the controllers.
        disableControl()
        stop()
        store.turnOffAllLights()
    }

    func refreshProfiles() async {
        do {
            profiles = try await client.profiles().sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            if !profiles.contains(where: { $0.id == selectedProfile }) { selectedProfile = profiles.first?.id ?? "" }
            profileMessage = profiles.isEmpty ? "No saved profiles. Choose a source and save the current setup." : "\(profiles.count) saved profiles."
        } catch { profileMessage = "Could not load profiles. Restart the updated LED API. \(error.localizedDescription)" }
    }

    func save(creating: Bool) {
        guard !working, !store.busy else { return }
        beginWork {
            let profile = try self.store.profile(name: self.profileName, id: creating ? UUID().uuidString.lowercased() : self.selectedProfile)
            let saved = try await self.client.save(profile, creating: creating)
            try Task.checkCancellation()
            await self.refreshProfiles()
            self.selectedProfile = saved.id
            self.profileMessage = "Saved \(saved.name)."
        }
    }

    func deleteSelected() {
        guard !working, !store.busy, !selectedProfile.isEmpty else { return }
        let id = selectedProfile
        beginWork {
            try await self.client.delete(id)
            try Task.checkCancellation()
            await self.refreshProfiles()
        }
    }

    func loadSelected(start: Bool) {
        guard let profile = profiles.first(where: { $0.id == selectedProfile }), !store.busy, !working else { return }
        beginWork {
            try await self.store.applyProfile(profile)
            try Task.checkCancellation()
            self.profileName = profile.name
            if start { self.store.start() }
        }
    }

    private func beginWork(_ operation: @escaping @MainActor () async throws -> Void) {
        guard !working else { return }
        working = true
        let id = UUID()
        generation = id
        workTask = Task { [weak self] in
            guard let self else { return }
            defer { if self.generation == id { self.working = false; self.workTask = nil; self.remoteCommand = nil } }
            do { try await operation() }
            catch { if !Task.isCancelled { self.profileMessage = error.localizedDescription } }
        }
    }

    func stop() {
        generation = UUID()
        workTask?.cancel()
        workTask = nil
        working = false
        remoteCommand = nil
        store.stop()
    }

    func setControl(_ enabled: Bool) {
        if !enabled { disableControl(); return }
        guard !controlEnabled, !store.sources.isEmpty else {
            bridgeMessage = "Refresh capture sources before enabling API control."
            return
        }
        controlEnabled = true
        let controlId = UUID()
        controlGeneration = controlId
        bridgeMessage = "Connecting API control…"
        pollTask = Task { [weak self] in
            guard let self else { return }
            do {
                let token = try await self.client.register()
                guard self.controlGeneration == controlId, !Task.isCancelled else {
                    Task { try? await self.client.disconnect(session: token) }
                    return
                }
                self.session = token
                try Task.checkCancellation()
                while !Task.isCancelled {
                    let summaries = self.store.sources.map { SourceSummary(id: $0.id, label: $0.label, reference: $0.reference) }
                    let command = try await self.client.poll(session: token, status: self.store.companionStatus, sources: summaries)
                    try Task.checkCancellation()
                    self.bridgeMessage = "API control is available on localhost:8765."
                    if let command { self.receive(command, token: token) }
                    else if self.remoteCommand != nil { self.stopRemoteWork() }
                    try await Task.sleep(for: .milliseconds(500))
                }
            } catch {
                if !Task.isCancelled, self.controlGeneration == controlId { self.bridgeMessage = "API control disconnected: \(error.localizedDescription). Enable it again after reconnecting." }
            }
            if self.controlGeneration == controlId {
                self.controlEnabled = false
                self.session = nil
                self.stopRemoteWork()
            }
        }
    }

    private func stopRemoteWork() {
        if remoteCommand != nil {
            generation = UUID()
            workTask?.cancel(); workTask = nil; working = false; remoteCommand = nil
        }
    }

    func disableControl() {
        controlGeneration = UUID()
        controlEnabled = false
        pollTask?.cancel(); pollTask = nil
        stopRemoteWork()
        if let token = session {
            Task { try? await client.disconnect(session: token) }
        }
        session = nil
        bridgeMessage = "API control is off. Local sync can continue."
    }

    private func receive(_ command: BridgeCommand, token: String) {
        if remoteCommand == command.id { return }
        if command.action == "stop" {
            stop()
            Task { try? await client.acknowledge(session: token, command: command.id, error: nil) }
            return
        }
        if command.action == "lights_off" { stop() }
        guard !working else {
            Task { try? await client.acknowledge(session: token, command: command.id, error: "The app is busy with another operation") }
            return
        }
        beginWork {
            var failure: String?
            do {
                switch command.action {
                case "lights_off":
                    // Keep this explicitly opted-in API session usable for the
                    // next deliberate Stream Deck Start. UI Off still disables it.
                    try await self.store.powerOffAndWait()
                case "start":
                    guard let profile = command.profile else { throw SyncError.message("Missing profile") }
                    try await self.store.applyProfile(profile)
                    try Task.checkCancellation()
                    self.selectedProfile = profile.id; self.profileName = profile.name
                    self.store.start()
                    guard self.store.running else { throw SyncError.message("Sync could not start") }
                case "settings":
                    guard let settings = command.settings else { throw SyncError.message("Missing settings") }
                    self.store.applySettings(settings)
                case "refresh_sources":
                    guard !self.store.busy else { throw SyncError.message("Stop before refreshing sources") }
                    await self.store.refreshSources()
                    if let error = self.store.errorMessage { throw SyncError.message(error) }
                default: throw SyncError.message("Unknown command")
                }
            } catch {
                if Task.isCancelled { return }
                failure = error.localizedDescription
            }
            if !Task.isCancelled { try? await self.client.acknowledge(session: token, command: command.id, error: failure) }
        }
        remoteCommand = command.id
    }
}
