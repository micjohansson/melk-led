import Foundation
import AppKit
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
    private(set) var rememberControl = false
    private(set) var working = false
    @ObservationIgnored let store: SyncStore
    @ObservationIgnored private let client = AutomationClient()
    @ObservationIgnored private var pollTask: Task<Void, Never>?
    @ObservationIgnored private var workTask: Task<Void, Never>?
    @ObservationIgnored private var session: String?
    @ObservationIgnored private var remoteCommand: String?
    @ObservationIgnored private var generation = UUID()
    @ObservationIgnored private var controlGeneration = UUID()
    @ObservationIgnored private let consent = ControlConsent()
    @ObservationIgnored private var setupTask: Task<Void, Never>?
    @ObservationIgnored private var setupGeneration = UUID()
    @ObservationIgnored private var automaticRestoreSuspended = false
    @ObservationIgnored private let appliedCommands = AppliedControlCommands()

    init(store: SyncStore) {
        self.store = store
        rememberControl = consent.remembered
    }

    func setRememberControl(_ enabled: Bool) {
        consent.remembered = enabled
        rememberControl = enabled
        if enabled { restoreRememberedControl(explicit: true) }
        else { disableControl() }
    }

    func handleSetupURL(_ url: URL) {
        if ControlConsent.isStopAPI(url) {
            let launcher = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Application Support/MelkLED/Stop LED API.app")
            guard FileManager.default.fileExists(atPath: launcher.path) else {
                bridgeMessage = "Reinstall the beta to repair the local Stop API launcher."
                return
            }
            stopAPI { NSWorkspace.shared.open(launcher) }
            return
        }
        guard consent.permitsSetup(url) else {
            bridgeMessage = "Setup cannot grant API access. Enable Remember API control approval in this app first."
            return
        }
        restoreRememberedControl(explicit: true)
    }

    func restoreRememberedControl(explicit: Bool = false) {
        guard (!automaticRestoreSuspended || explicit), rememberControl, !controlEnabled,
              setupTask == nil, !store.stoppingAPI, !store.poweringOff else { return }
        automaticRestoreSuspended = false
        let id = UUID()
        setupGeneration = id
        setupTask = Task { [weak self] in
            guard let self else { return }
            defer { if self.setupGeneration == id { self.setupTask = nil } }
            if self.store.sources.isEmpty { await self.store.refreshSources() }
            guard !Task.isCancelled, self.setupGeneration == id, self.rememberControl else { return }
            guard !self.store.sources.isEmpty else {
                self.bridgeMessage = "Remembered control could not list capture sources. Check Screen Recording access and Refresh sources."
                return
            }
            self.setControl(true)
        }
    }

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
            repeat {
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
                guard !Task.isCancelled, self.controlGeneration == controlId else { break }
                self.session = nil
                self.stopRemoteWork()
                if !self.rememberControl {
                    self.bridgeMessage = "API control disconnected: \(error.localizedDescription). Enable it again after reconnecting."
                    break
                }
                self.bridgeMessage = "Waiting for LED API; remembered approval allows reconnecting. \(error.localizedDescription)"
                do { try await Task.sleep(for: .seconds(1)) } catch { break }
              }
            } while !Task.isCancelled && self.controlGeneration == controlId && self.rememberControl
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
        automaticRestoreSuspended = true
        setupGeneration = UUID()
        setupTask?.cancel(); setupTask = nil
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
        if appliedCommands.contains(command.id) {
            Task { try? await client.acknowledge(session: token, command: command.id, error: nil) }
            return
        }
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
                case "save_current":
                    guard !self.store.loadingProfile, !self.store.stopping else {
                        throw SyncError.message("Wait for the current operation before saving.")
                    }
                    let formatter = DateFormatter()
                    formatter.locale = Locale(identifier: "en_US_POSIX")
                    formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
                    let name = "Deck " + formatter.string(from: Date())
                    let profile = try self.store.profile(name: name)
                    let saved = try await self.client.save(profile, creating: true)
                    self.appliedCommands.apply(id: command.id) {}
                    try Task.checkCancellation()
                    await self.refreshProfiles()
                    self.profileMessage = "Saved " + saved.name
                case "load":
                    guard let profile = command.profile else { throw SyncError.message("Missing profile") }
                    try await self.store.applyProfile(profile)
                    try Task.checkCancellation()
                    self.selectedProfile = profile.id; self.profileName = profile.name
                case "start_current":
                    try self.appliedCommands.apply(id: command.id) {
                        guard self.store.canStart else { throw SyncError.message("Load a profile or choose a source before Start.") }
                        self.store.start()
                    }
                case "toggle_output":
                    try self.appliedCommands.apply(id: command.id) { try self.store.toggleOutput() }
                case "toggle_dimming":
                    self.appliedCommands.apply(id: command.id) { self.store.followBrightness.toggle() }
                case "toggle_sampling":
                    self.appliedCommands.apply(id: command.id) {
                        self.store.samplingMode = self.store.samplingMode == .average ? .dominant : .average
                    }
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
                case "adjust_settings":
                    guard let adjustments = command.adjustments else { throw SyncError.message("Missing dial adjustments") }
                    try self.appliedCommands.apply(id: command.id) {
                        try self.store.applyAdjustments(adjustments)
                    }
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
