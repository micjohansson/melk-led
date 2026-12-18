import Foundation

public struct DeviceConfiguration: Decodable, Sendable {
    public let devices: [String: String]
    public let groups: [String: [String]]
}

public enum SyncError: LocalizedError {
    case message(String)
    public var errorDescription: String? {
        switch self { case .message(let text): return text }
    }
}

public enum LightTarget: Hashable, Sendable {
    case device(String)
    case group(String)
    public var name: String {
        switch self { case .device(let name), .group(let name): return name }
    }
}

public struct LightMapping: Sendable {
    public let left: [String]
    public let right: [String]
    public var all: [String] { left + right }

    public init(left: String, right: String, devices: [String: String]) throws {
        try self.init(left: [.device(left)], right: [.device(right)], devices: devices, groups: [:])
    }

    public init(left: [LightTarget], right: [LightTarget], devices: [String: String], groups: [String: [String]]) throws {
        func expand(_ targets: [LightTarget]) throws -> [(String, String)] {
            var result: [(String, String)] = []
            var seen = Set<String>()
            func device(_ name: String) throws {
                guard let address = devices[name] else {
                    throw SyncError.message("Unknown device \(name). Groups must contain configured device aliases.")
                }
                guard groups[name] == nil else {
                    throw SyncError.message("\(name) names both a device and a group. Rename one in the API configuration.")
                }
                if seen.insert(address.lowercased()).inserted { result.append((name, address.lowercased())) }
            }
            func group(_ name: String, visiting: Set<String>) throws {
                guard !visiting.contains(name) else { throw SyncError.message("Cyclic group: \(name).") }
                guard let members = groups[name], !members.isEmpty else {
                    throw SyncError.message("Group \(name) is missing or empty.")
                }
                for member in members {
                    if groups[member] != nil { try group(member, visiting: visiting.union([name])) }
                    else { try device(member) }
                }
            }
            for target in targets {
                switch target {
                case .device(let name): try device(name)
                case .group(let name): try group(name, visiting: [])
                }
            }
            return result
        }
        let leftDevices = try expand(left), rightDevices = try expand(right)
        guard !leftDevices.isEmpty || !rightDevices.isEmpty else {
            throw SyncError.message("Choose at least one device or group. An unused side can be empty.")
        }
        guard Set(leftDevices.map { $0.1 }).isDisjoint(with: rightDevices.map { $0.1 }) else {
            throw SyncError.message("A controller is assigned to both sides. Remove the overlapping device or group.")
        }
        self.left = leftDevices.map { $0.0 }
        self.right = rightDevices.map { $0.0 }
    }
}

public actor LightAPI {
    public static let baseURL = URL(string: "http://127.0.0.1:8765")!
    private let session: URLSession
    private let baseURL: URL

    public init(baseURL: URL = LightAPI.baseURL, session: URLSession? = nil) {
        self.baseURL = baseURL
        self.session = session ?? URLSession(configuration: .ephemeral)
    }

    private func request(_ path: String, body: [String: Any]? = nil) async throws -> Data {
        try Task.checkCancellation()
        var request = URLRequest(url: baseURL.appendingPathComponent(path))
        request.timeoutInterval = body == nil ? 4 : 70 // Writes include BLE connect/login/retry.
        request.cachePolicy = .reloadIgnoringLocalCacheData
        if let body {
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let data: Data
        let response: URLResponse
        if body != nil {
            // A received BLE request cannot be revoked by cancelling its HTTP
            // client. Settle this one request before Stop completes, so a later
            // power-off is sent after it, not while it is still retrying.
            let transport = Task { try await session.data(for: request) }
            (data, response) = try await transport.value
        } else {
            (data, response) = try await session.data(for: request)
        }
        try Task.checkCancellation()
        guard let http = response as? HTTPURLResponse else {
            throw SyncError.message("The LED API returned an invalid response.")
        }
        guard (200..<300).contains(http.statusCode) else {
            let detail = String(data: data, encoding: .utf8) ?? "No details"
            throw SyncError.message("LED API HTTP \(http.statusCode): \(String(detail.prefix(350)))")
        }
        if body != nil {
            let object = try JSONSerialization.jsonObject(with: data) as? [String: Any]
            guard object?["status"] as? String == "ok" else {
                throw SyncError.message("The LED API did not confirm the command.")
            }
        }
        return data
    }

    public func devices() async throws -> DeviceConfiguration {
        try JSONDecoder().decode(DeviceConfiguration.self, from: await request("devices"))
    }

    public func confirmsStopped() async throws -> Bool {
        try Task.checkCancellation()
        var probe = URLRequest(url: baseURL.appendingPathComponent("devices"))
        probe.timeoutInterval = 1
        probe.cachePolicy = .reloadIgnoringLocalCacheData
        do {
            _ = try await session.data(for: probe)
            try Task.checkCancellation()
            return false // Even an HTTP error is a responding server.
        } catch {
            try Task.checkCancellation()
            if let failure = error as? URLError, failure.code == .cannotConnectToHost { return true }
            throw error
        }
    }

    public func turnOffAll() async throws {
        let configuration = try await devices()
        var seen = Set<String>(), failures: [String] = []
        guard !configuration.devices.isEmpty else { throw SyncError.message("No lights are configured in the LED API.") }
        for alias in configuration.devices.keys.sorted() {
            guard let address = configuration.devices[alias], seen.insert(address.lowercased()).inserted else { continue }
            try Task.checkCancellation()
            // Use the physical address so a group sharing an alias's name
            // cannot redirect this all-device operation.
            do { _ = try await request("lights/off", body: ["target": address]) }
            catch {
                if Task.isCancelled { throw CancellationError() }
                failures.append("\(alias): \(error.localizedDescription)")
            }
        }
        if !failures.isEmpty {
            throw SyncError.message("Some lights could not be turned off. Other configured lights were attempted. " + failures.joined(separator: "; "))
        }
    }

    public func prepare(_ mapping: LightMapping, brightness: Int) async throws {
        for target in mapping.all {
            _ = try await request("lights/on", body: ["target": target])
            _ = try await request("lights/brightness", body: ["target": target, "percent": min(100, max(0, brightness))])
        }
    }

    public func setBrightness(_ percent: Int, for mapping: LightMapping) async throws {
        for target in mapping.all {
            _ = try await request("lights/brightness", body: ["target": target, "percent": min(100, max(0, percent))])
        }
    }

    public func send(_ palette: Palette, to mapping: LightMapping, followingBrightness ceiling: Int? = nil) async throws {
        // One pair at a time: no overlapping frames or catch-up backlog.
        let outputs = mapping.left.map { ($0, palette.left) } + mapping.right.map { ($0, palette.right) }
        for (target, sample) in outputs {
            let color: SampleColor
            if let ceiling {
                let output = LightOutput(sample: sample, ceiling: ceiling)
                // Dim before changing colour; black explicitly requests 0%.
                _ = try await request("lights/brightness", body: ["target": target, "percent": output.brightness])
                color = output.color
            } else {
                color = sample
            }
            _ = try await request("lights/color", body: ["target": target, "r": color.r, "g": color.g, "b": color.b])
        }
    }
}
