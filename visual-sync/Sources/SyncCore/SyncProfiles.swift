import Foundation

extension LightTarget: Codable {
    private enum Keys: String, CodingKey { case kind, name }
    public init(from decoder: Decoder) throws {
        let body = try decoder.container(keyedBy: Keys.self)
        let name = try body.decode(String.self, forKey: .name)
        switch try body.decode(String.self, forKey: .kind) {
        case "device": self = .device(name)
        case "group": self = .group(name)
        default: throw DecodingError.dataCorruptedError(forKey: .kind, in: body, debugDescription: "Unknown target kind")
        }
    }
    public func encode(to encoder: Encoder) throws {
        var body = encoder.container(keyedBy: Keys.self)
        try body.encode(name, forKey: .name)
        switch self {
        case .device: try body.encode("device", forKey: .kind)
        case .group: try body.encode("group", forKey: .kind)
        }
    }
}

public struct SourceReference: Codable, Equatable, Sendable {
    public var kind: String
    public var identifier: String
    public var title: String
    public var application: String?

    public init(kind: String, identifier: String, title: String, application: String? = nil) {
        self.kind = kind; self.identifier = identifier; self.title = title; self.application = application
    }

    /// Exact window owner/title required. Prefer original ID; only fall back to a unique match.
    public func resolve(in sources: [SourceReference]) throws -> String {
        if kind == "display" {
            guard sources.contains(where: { $0.kind == kind && $0.identifier == identifier && $0.title == title }) else {
                throw SyncError.message("Saved display is unavailable or changed. Select it again and update the profile.")
            }
            return identifier
        }
        guard kind == "window", let application, !application.isEmpty else {
            throw SyncError.message("Saved source is invalid.")
        }
        let matches = sources.filter { $0.kind == kind && $0.application == application && $0.title == title }
        if let exact = matches.first(where: { $0.identifier == identifier }) { return exact.identifier }
        guard matches.count == 1 else {
            throw SyncError.message(matches.isEmpty ? "Saved window is missing. Open it or rebind the profile." : "More than one window matches. Select the intended window and update the profile.")
        }
        return matches[0].identifier
    }
}

public struct SyncSettings: Codable, Equatable, Sendable {
    public var brightness: Double = 20
    public var followBrightness: Bool = false
    public var smoothing: Double = 0.65
    public var cropInset: Double = 0
    public var samplingMode: SamplingMode = .average
    public var saturation: Double = 1
    private enum CodingKeys: String, CodingKey { case brightness, followBrightness, smoothing, cropInset, samplingMode, saturation }
    public init(from decoder: Decoder) throws {
        let body = try decoder.container(keyedBy: CodingKeys.self)
        brightness = try body.decode(Double.self, forKey: .brightness)
        followBrightness = try body.decode(Bool.self, forKey: .followBrightness)
        smoothing = try body.decode(Double.self, forKey: .smoothing)
        cropInset = try body.decode(Double.self, forKey: .cropInset)
        samplingMode = try body.decodeIfPresent(SamplingMode.self, forKey: .samplingMode) ?? .average
        saturation = try body.decodeIfPresent(Double.self, forKey: .saturation) ?? 1
    }
    public init(brightness: Double = 20, followBrightness: Bool = false, smoothing: Double = 0.65, cropInset: Double = 0, samplingMode: SamplingMode = .average, saturation: Double = 1) {
        self.brightness = brightness; self.followBrightness = followBrightness
        self.smoothing = smoothing; self.cropInset = cropInset
        self.samplingMode = samplingMode; self.saturation = saturation
    }
}

public struct SettingsPatch: Codable, Sendable {
    public var samplingMode: SamplingMode?
    public var saturation: Double?
    public var brightness: Double?
    public var followBrightness: Bool?
    public var smoothing: Double?
    public var cropInset: Double?
}

public struct SyncProfile: Codable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var source: SourceReference
    public var settings: SyncSettings
    public var leftTargets: [LightTarget]
    public var rightTargets: [LightTarget]
    public var sendToLights: Bool
    public init(id: String = UUID().uuidString.lowercased(), name: String, source: SourceReference,
                settings: SyncSettings, leftTargets: [LightTarget], rightTargets: [LightTarget], sendToLights: Bool) {
        self.id = id; self.name = name; self.source = source; self.settings = settings
        self.leftTargets = leftTargets; self.rightTargets = rightTargets; self.sendToLights = sendToLights
    }
}

public struct SourceSummary: Codable, Sendable {
    public let id: String
    public let label: String
    public let reference: SourceReference
    public init(id: String, label: String, reference: SourceReference) {
        self.id = id; self.label = label; self.reference = reference
    }
}

public struct CompanionStatus: Codable, Sendable {
    public var running: Bool
    public var stopping: Bool
    public var loading: Bool
    public var profileId: String?
    public var sourceId: String?
    public var message: String
    public var error: String?
    public var sendToLights: Bool
    public var settings: SyncSettings
    public var phase: String
    public var updates: Int
    public var updatesPerSecond: Double
    public init(running: Bool, stopping: Bool, loading: Bool, profileId: String?, sourceId: String?, message: String,
                error: String?, sendToLights: Bool, phase: String = "idle", settings: SyncSettings, updates: Int, updatesPerSecond: Double) {
        self.running = running; self.stopping = stopping; self.loading = loading; self.profileId = profileId
        self.sourceId = sourceId; self.message = message; self.error = error; self.sendToLights = sendToLights
        self.settings = settings; self.updates = updates; self.updatesPerSecond = updatesPerSecond
        self.phase = phase
    }
}

public struct BridgeCommand: Decodable, Sendable {
    public let id: String
    public let action: String
    public let profile: SyncProfile?
    public let settings: SettingsPatch?
    public let adjustments: [SettingsAdjustment]?
}

public actor AutomationClient {
    private let session: URLSession
    private let baseURL: URL
    public init(baseURL: URL = LightAPI.baseURL, session: URLSession? = nil) {
        self.baseURL = baseURL; self.session = session ?? URLSession(configuration: .ephemeral)
    }
    private func encode<T: Encodable>(_ value: T) throws -> Data {
        let encoder = JSONEncoder(); encoder.keyEncodingStrategy = .convertToSnakeCase
        return try encoder.encode(value)
    }
    private func request<T: Decodable>(_ path: String, method: String = "GET", data: Data? = nil) async throws -> T {
        try Task.checkCancellation()
        var request = URLRequest(url: baseURL.appendingPathComponent(path))
        request.httpMethod = method; request.httpBody = data; request.timeoutInterval = 5
        request.cachePolicy = .reloadIgnoringLocalCacheData
        if data != nil { request.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        let (body, response) = try await session.data(for: request)
        try Task.checkCancellation()
        guard let response = response as? HTTPURLResponse, (200..<300).contains(response.statusCode) else {
            throw SyncError.message("Sync API: \(String((String(data: body, encoding: .utf8) ?? "Invalid response").prefix(500)))")
        }
        let decoder = JSONDecoder(); decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try decoder.decode(T.self, from: body)
    }
    public func profiles() async throws -> [SyncProfile] { try await request("sync/profiles") }
    public func save(_ profile: SyncProfile, creating: Bool) async throws -> SyncProfile {
        var object = try JSONSerialization.jsonObject(with: encode(profile)) as! [String: Any]
        object.removeValue(forKey: "id")
        return try await request(creating ? "sync/profiles" : "sync/profiles/\(profile.id)",
            method: creating ? "POST" : "PUT", data: JSONSerialization.data(withJSONObject: object))
    }
    public func delete(_ id: String) async throws {
        let _: [String: String] = try await request("sync/profiles/\(id)", method: "DELETE")
    }
    public func register() async throws -> String {
        let response: [String: String] = try await request("sync/bridge/register", method: "POST")
        guard let token = response["session"] else { throw SyncError.message("Invalid bridge registration") }
        return token
    }
    public func poll(session token: String, status: CompanionStatus, sources: [SourceSummary]) async throws -> BridgeCommand? {
        struct Body: Encodable { let session: String; let status: CompanionStatus; let sources: [SourceSummary] }
        struct Response: Decodable { let command: BridgeCommand? }
        let response: Response = try await request("sync/bridge/poll", method: "POST", data: encode(Body(session: token, status: status, sources: sources)))
        return response.command
    }
    public func acknowledge(session token: String, command: String, error: String?) async throws {
        var body = ["session": token, "state": error == nil ? "completed" : "failed"]
        if let error { body["error"] = String(error.prefix(2000)) }
        let _: [String: String] = try await request("sync/bridge/ack/\(command)", method: "POST", data: encode(body))
    }
    public func disconnect(session token: String) async throws {
        let _: [String: String] = try await request("sync/bridge/disconnect", method: "POST", data: encode(["session": token]))
    }
}
