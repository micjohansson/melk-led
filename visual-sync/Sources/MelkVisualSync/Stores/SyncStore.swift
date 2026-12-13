import Foundation
import Observation
import SyncCore

@MainActor
@Observable
final class SyncStore {
    var sources: [CaptureSource] = []
    var selectedSource = ""
    var aliases: [String] = []
    var leftTargets: Set<LightTarget> = []
    var rightTargets: Set<LightTarget> = []
    var groups: [String: [String]] = [:]
    var sendToLights = false
    var brightness = 20.0
    var followBrightness = false
    var smoothing = 0.65
    var cropInset = 0.0
    private(set) var palette: Palette?
    private(set) var running = false
    private(set) var stopping = false
    private(set) var loadingSources = false
    private(set) var loadingDevices = false
    private(set) var status = "Choose a source to preview its left and right colours."
    private(set) var errorMessage: String?
    private(set) var completedFrames = 0
    private(set) var achievedHz = 0.0

    @ObservationIgnored private let capture = CaptureService()
    @ObservationIgnored private let api = LightAPI()
    private var configuredDevices: [String: String] = [:]
    @ObservationIgnored private var runTask: Task<Void, Never>?

    var busy: Bool { running || stopping }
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
            status = "LED API connected. Check the left and right assignments."
        } catch {
            errorMessage = "Could not reach the LED API. Start LED API, then reconnect. \(error.localizedDescription)"
        }
    }

    func start() {
        guard canStart, let source = sources.first(where: { $0.id == selectedSource }) else { return }
        let output = sendToLights
        running = true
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
                let firstImage = try await self.capture.image(from: source)
                try Task.checkCancellation()
                self.palette = try PaletteSampler.sample(firstImage, inset: self.cropInset)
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
                var activeSource = source
                // Connection setup may take seconds; don't smooth against a stale preflight sample.
                self.palette = nil
                let began = ProcessInfo.processInfo.systemUptime
                var firstCompletion: TimeInterval?
                var nextSourceCheck = began + 2
                while !Task.isCancelled {
                    let frameStart = ProcessInfo.processInfo.systemUptime
                    if frameStart >= nextSourceCheck {
                        guard let refreshed = try await self.capture.refreshedSource(source.id) else {
                            throw SyncError.message("The selected source disappeared or was minimised. Refresh sources and choose it again.")
                        }
                        activeSource = refreshed
                        nextSourceCheck = ProcessInfo.processInfo.systemUptime + 2
                    }
                    let image = try await self.capture.image(from: activeSource)
                    try Task.checkCancellation()
                    // Snapshot live controls once per frame, before any API await.
                    let inset = self.cropInset, retention = self.smoothing
                    let follow = self.followBrightness, level = Int(self.brightness)
                    let sample = try PaletteSampler.sample(image, inset: inset)
                    let smoothed = sample.smoothed(from: self.palette, retention: retention, blackIsImmediate: follow)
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
                        self.achievedHz = Double(self.completedFrames - 1) / max(0.001, completed - firstCompletion)
                    } else {
                        firstCompletion = completed
                    }
                    let remaining = 0.2 - (ProcessInfo.processInfo.systemUptime - frameStart)
                    if remaining > 0 { try await Task.sleep(for: .seconds(remaining)) }
                }
                self.status = "Stopped. Lights keep their last colour and brightness."
            } catch {
                if Task.isCancelled {
                    self.status = "Stopped. Lights keep their last colour and brightness."
                } else {
                    self.status = "Sync stopped after an error. No further updates will be sent."
                    self.errorMessage = error.localizedDescription
                }
            }
        }
    }

    func stop() {
        guard running else { return }
        stopping = true
        status = "Stopping…"
        runTask?.cancel()
    }
}
