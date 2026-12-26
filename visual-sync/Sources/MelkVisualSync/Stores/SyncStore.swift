import Foundation
import Observation
import SyncCore

@MainActor
@Observable
final class SyncStore {
    var sources: [CaptureSource] = []
    var selectedSource = "" { didSet { if !loadingProfile && !running { activeProfileId = nil } } }
    var aliases: [String] = []
    var leftTargets: Set<LightTarget> = [] { didSet { if !loadingProfile && !running { activeProfileId = nil } } }
    var rightTargets: Set<LightTarget> = [] { didSet { if !loadingProfile && !running { activeProfileId = nil } } }
    var groups: [String: [String]] = [:]
    var sendToLights = false { didSet { if !loadingProfile && !running { activeProfileId = nil } } }
    var brightness = 20.0
    var followBrightness = false
    var smoothing = 0.65
    var cropInset = 0.0
    var samplingMode: SamplingMode = .average
    var saturation = 1.0
    private(set) var palette: Palette?
    private(set) var running = false
    private(set) var stopping = false
    private(set) var loadingSources = false
    private(set) var loadingDevices = false
    private(set) var status = "Choose a source to preview its left and right colours."
    private(set) var errorMessage: String?
    private(set) var completedFrames = 0
    private(set) var achievedHz = 0.0
    private(set) var loadingProfile = false
    private(set) var activeProfileId: String?
    private(set) var phase = "idle"
    private(set) var poweringOff = false
    private(set) var stoppingAPI = false
    private(set) var apiStatus = "API not checked"

    @ObservationIgnored private let capture = CaptureService()
    @ObservationIgnored private let api = LightAPI()
    private var configuredDevices: [String: String] = [:]
    @ObservationIgnored private var runTask: Task<Void, Never>?
    @ObservationIgnored private var powerOffTask: Task<Void, Never>?
    @ObservationIgnored private var apiStopTask: Task<Void, Never>?

    var busy: Bool { running || stopping || poweringOff || stoppingAPI || loadingProfile || loadingSources || loadingDevices }

    var settings: SyncSettings {
        SyncSettings(brightness: brightness, followBrightness: followBrightness, smoothing: smoothing, cropInset: cropInset, samplingMode: samplingMode, saturation: saturation)
    }

    var companionStatus: CompanionStatus {
        CompanionStatus(running: running, stopping: stopping, loading: loadingProfile || poweringOff || stoppingAPI,
            profileId: activeProfileId, sourceId: selectedSource.isEmpty ? nil : selectedSource,
            message: status, error: errorMessage, sendToLights: sendToLights, phase: stoppingAPI ? "stopping_api" : (poweringOff ? "turning_off" : (loadingProfile ? "loading_profile" : phase)),
            settings: settings, updates: completedFrames, updatesPerSecond: achievedHz)
    }

    func applySettings(_ patch: SettingsPatch) {
        if let value = patch.samplingMode { samplingMode = value }
        if let value = patch.saturation { saturation = value }
        if let value = patch.brightness { brightness = value }
        if let value = patch.followBrightness { followBrightness = value }
        if let value = patch.smoothing { smoothing = value }
        if let value = patch.cropInset { cropInset = value }
    }

    func toggleOutput() throws {
        guard !busy else { throw SyncError.message("Stop sync before changing Lights/Preview output.") }
        let loadedProfile = activeProfileId
        sendToLights.toggle()
        activeProfileId = loadedProfile
    }

    func applyAdjustments(_ adjustments: [SettingsAdjustment]) throws {
        guard !stopping, !poweringOff, !stoppingAPI, !loadingProfile else {
            throw SyncError.message("Wait until the current operation finishes before adjusting dials.")
        }
        var updated = settings
        for adjustment in adjustments {
            try updated.adjust(field: adjustment.field, steps: adjustment.steps)
        }
        brightness = updated.brightness
        saturation = updated.saturation
        smoothing = updated.smoothing
        cropInset = updated.cropInset
    }

    func profile(name: String, id: String = UUID().uuidString.lowercased()) throws -> SyncProfile {
        guard let source = sources.first(where: { $0.id == selectedSource }) else {
            throw SyncError.message("Choose and refresh a capture source before saving a profile.")
        }
        return SyncProfile(id: id, name: name, source: source.reference, settings: settings,
            leftTargets: Array(leftTargets), rightTargets: Array(rightTargets), sendToLights: sendToLights)
    }

    func applyProfile(_ profile: SyncProfile) async throws {
        guard !busy else { throw SyncError.message("Stop the current run before loading a profile.") }
        loadingProfile = true
        defer { loadingProfile = false }
        let refreshed = try await capture.sources()
        try Task.checkCancellation()
        let sourceId = try profile.source.resolve(in: refreshed.map(\.reference))
        let config = try await api.devices()
        try Task.checkCancellation()
        if profile.sendToLights {
            _ = try LightMapping(left: profile.leftTargets, right: profile.rightTargets,
                                 devices: config.devices, groups: config.groups)
        }
        sources = refreshed
        selectedSource = sourceId
        configuredDevices = config.devices
        aliases = config.devices.keys.sorted()
        groups = config.groups
        leftTargets = Set(profile.leftTargets)
        rightTargets = Set(profile.rightTargets)
        sendToLights = profile.sendToLights
        brightness = profile.settings.brightness
        followBrightness = profile.settings.followBrightness
        smoothing = profile.settings.smoothing
        cropInset = profile.settings.cropInset
        samplingMode = profile.settings.samplingMode
        saturation = profile.settings.saturation
        activeProfileId = profile.id
        errorMessage = nil
        phase = "idle"
        status = "Loaded profile: \(profile.name)."
    }
    var canStart: Bool {
        !busy && !loadingSources && !loadingDevices && !selectedSource.isEmpty
            && (!sendToLights || mappingIssue == nil)
    }

    private func mapping(using devices: [String: String], groups: [String: [String]]) throws -> LightMapping {
        func ordered(_ targets: Set<LightTarget>) -> [LightTarget] {
            targets.sorted { String(describing: $0) < String(describing: $1) }
        }
        return try LightMapping(left: ordered(leftTargets), right: ordered(rightTargets), devices: devices, groups: groups)
    }

    var mappingIssue: String? {
        do { _ = try mapping(using: configuredDevices, groups: groups); return nil }
        catch { return error.localizedDescription }
    }

    func refreshSources() async {
        guard !busy, !loadingSources else { return }
        loadingSources = true
        errorMessage = nil
        defer { loadingSources = false }
        do {
            sources = try await capture.sources()
            if !sources.contains(where: { $0.id == selectedSource }) {
                selectedSource = sources.first?.id ?? ""
            }
            status = sources.isEmpty ? "No sources found. Open a window, then refresh." : "Select a display or window, then start a preview."
            phase = "idle"
        } catch {
            errorMessage = "Could not list sources: \(error.localizedDescription) Allow Screen Recording in System Settings, then reopen this app if needed."
        }
    }

    func refreshDevices() async {
        guard !busy, !loadingDevices else { return }
        loadingDevices = true
        defer { loadingDevices = false }
        do {
            let configuration = try await api.devices()
            aliases = configuration.devices.keys.sorted()
            configuredDevices = configuration.devices
            groups = configuration.groups
            let available = Set(aliases.map(LightTarget.device) + groups.keys.map(LightTarget.group))
            leftTargets.formIntersection(available)
            rightTargets.formIntersection(available)
            if leftTargets.isEmpty, let first = aliases.first { leftTargets = [.device(first)] }
            if rightTargets.isEmpty, let next = aliases.first(where: { !leftTargets.contains(.device($0)) }) {
                rightTargets = [.device(next)]
            }
            errorMessage = nil
            phase = "idle"
            status = "LED API connected. Check the left and right assignments."
            apiStatus = "API connected at last check"
        } catch {
            apiStatus = "API unavailable at last check"
            errorMessage = "Could not reach the LED API. Start LED API, then reconnect. \(error.localizedDescription)"
        }
    }

    func start() {
        guard canStart, let source = sources.first(where: { $0.id == selectedSource }) else { return }
        let output = sendToLights
        running = true
        phase = "starting"
        errorMessage = nil
        palette = nil
        completedFrames = 0
        achievedHz = 0
        status = output ? "Connecting lights… Stop is available while connecting." : "Starting preview…"
        runTask = Task { [weak self] in
            guard let self else { return }
            defer {
                self.running = false
                self.stopping = false
                self.runTask = nil
            }
            do {
                // Confirm usable capture before powering on any lights.
                let firstCapture = try await CaptureRetry.frame(capture: {
                    let fresh = try await self.capture.refreshedSource(source)
                    return try await self.capture.image(from: fresh)
                }, isRetryable: CaptureService.isRetryable, paused: self.capturePaused)
                try Task.checkCancellation()
                self.phase = "starting"
                self.status = output ? "Connecting lights…" : "Starting preview…"
                self.palette = try PaletteSampler.sample(firstCapture.value, inset: self.cropInset, mode: self.samplingMode).saturated(by: self.saturation)
                var mapping: LightMapping?
                var fixedBrightness: Int?
                if output {
                    let config = try await self.api.devices()
                    let selectedMapping = try self.mapping(using: config.devices, groups: config.groups)
                    let initialLevel = self.followBrightness ? 0 : Int(self.brightness)
                    try await self.api.prepare(selectedMapping, brightness: initialLevel)
                    fixedBrightness = self.followBrightness ? nil : initialLevel
                    mapping = selectedMapping
                }
                try Task.checkCancellation()
                self.status = output ? "Syncing selected source at up to 5 updates/sec." : "Preview only — no light commands are being sent."
                self.phase = output ? "running" : "previewing"
                var activeSource = source
                // Connection setup may take seconds; don't smooth against a stale preflight sample.
                self.palette = nil
                var previousSample: Palette?
                var previousMode = self.samplingMode
                let began = ProcessInfo.processInfo.systemUptime
                var firstCompletion: TimeInterval?
                var firstCompletionCount = 0
                var nextSourceCheck = began + 2
                while !Task.isCancelled {
                    var frameStart = ProcessInfo.processInfo.systemUptime
                    var refresh = frameStart >= nextSourceCheck
                    let captured = try await CaptureRetry.frame(capture: {
                        if refresh {
                            activeSource = try await self.capture.refreshedSource(source)
                            nextSourceCheck = ProcessInfo.processInfo.systemUptime + 2
                        }
                        return try await self.capture.image(from: activeSource)
                    }, isRetryable: CaptureService.isRetryable, paused: { error in
                        refresh = true
                        self.capturePaused(error)
                    })
                    if captured.recovered {
                        // A long pause must not consume the next frame's pacing
                        // budget and cause two back-to-back output pairs.
                        frameStart = ProcessInfo.processInfo.systemUptime
                        previousSample = nil
                        firstCompletion = nil
                        self.achievedHz = 0
                        self.phase = output ? "running" : "previewing"
                        self.status = output ? "Capture resumed. Syncing selected source at up to 5 updates/sec." : "Capture resumed. Preview only — no light commands are being sent."
                    }
                    try Task.checkCancellation()
                    // Snapshot live controls once per frame, before any API await.
                    let inset = self.cropInset, retention = self.smoothing
                    let follow = self.followBrightness, level = Int(self.brightness)
                    let mode = self.samplingMode, saturation = self.saturation
                    if mode != previousMode { previousSample = nil; previousMode = mode }
                    let sample = try PaletteSampler.sample(captured.value, inset: inset, mode: mode)
                    let filtered = sample.smoothed(from: previousSample, retention: retention, blackIsImmediate: follow)
                    previousSample = filtered
                    let smoothed = filtered.saturated(by: saturation)
                    self.palette = smoothed
                    if let mapping {
                        if !follow, fixedBrightness != level {
                            try await self.api.setBrightness(level, for: mapping)
                        }
                        try await self.api.send(smoothed, to: mapping, followingBrightness: follow ? level : nil)
                        fixedBrightness = follow ? nil : level
                    }
                    try Task.checkCancellation()
                    self.completedFrames += 1
                    let completed = ProcessInfo.processInfo.systemUptime
                    if let firstCompletion {
                        self.achievedHz = Double(self.completedFrames - firstCompletionCount) / max(0.001, completed - firstCompletion)
                    } else {
                        firstCompletion = completed
                        firstCompletionCount = self.completedFrames
                    }
                    let remaining = 0.2 - (ProcessInfo.processInfo.systemUptime - frameStart)
                    if remaining > 0 { try await Task.sleep(for: .seconds(remaining)) }
                }
                self.status = "Stopped. Lights keep their last colour and brightness."
                self.phase = "idle"
            } catch {
                if Task.isCancelled {
                    self.status = "Stopped. Lights keep their last colour and brightness."
                    self.phase = "idle"
                } else {
                    self.status = "Sync stopped after an error. No further updates will be sent."
                    self.phase = "error"
                    self.errorMessage = error.localizedDescription
                }
            }
        }
    }

    private func capturePaused(_ error: Error) {
        phase = "paused"
        achievedHz = 0
        status = "Capture paused. Retrying the same source every second; lights hold their last colour. Stop cancels retries. \(error.localizedDescription)"
    }

    func turnOffAllLights() {
        guard !poweringOff, !stoppingAPI else { return }
        poweringOff = true
        let previousRun = runTask
        stop()
        status = "Stopping sync before turning all configured lights off…"
        errorMessage = nil
        powerOffTask = Task { [weak self] in
            guard let self else { return }
            defer { self.poweringOff = false; self.powerOffTask = nil }
            await previousRun?.value
            self.status = "Turning all configured lights off…"
            do {
                try await self.api.turnOffAll()
                self.phase = "idle"
                self.status = "Off commands completed for all configured lights. Sync is stopped."
            } catch {
                self.phase = "error"
                self.status = "Sync is stopped. Could not confirm all lights are off."
                self.errorMessage = error.localizedDescription
            }
        }
    }

    func powerOffAndWait() async throws {
        guard !stoppingAPI else { throw SyncError.message("The LED API is stopping.") }
        turnOffAllLights()
        await powerOffTask?.value
        try Task.checkCancellation()
        if let errorMessage { throw SyncError.message(errorMessage) }
    }

    func stopAPI(using launch: @escaping () -> Bool) {
        guard !stoppingAPI, !poweringOff, !loadingDevices, !loadingSources else { return }
        stoppingAPI = true
        let previousRun = runTask
        stop()
        status = "Stopping sync before stopping the LED API…"
        errorMessage = nil
        apiStopTask = Task { [weak self] in
            guard let self else { return }
            defer { self.stoppingAPI = false; self.apiStopTask = nil }
            do {
                try await ServiceShutdown.stop(settle: { await previousRun?.value }, launch: {
                    self.status = "Stopping the LED API…"
                    return launch()
                }, confirmedStopped: { try await self.api.confirmsStopped() })
                self.apiStatus = "API stopped"
                self.phase = "idle"
                self.errorMessage = nil
                self.status = "LED API stopped. Sync is stopped; lights keep their last state."
            } catch {
                self.phase = "error"
                self.status = "Sync is stopped. API shutdown could not be confirmed."
                self.errorMessage = error.localizedDescription
            }
        }
    }

    func stop() {
        guard running else { return }
        stopping = true
        phase = "stopping"
        status = "Stopping…"
        runTask?.cancel()
    }
}
