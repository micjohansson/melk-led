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

public struct LightMapping: Sendable {
    public let left: String
    public let right: String

    public init(left: String, right: String, devices: [String: String]) throws {
        guard let leftAddress = devices[left], let rightAddress = devices[right] else {
            throw SyncError.message("Choose a configured device for each side, then reconnect to the API.")
        }
        guard leftAddress.lowercased() != rightAddress.lowercased() else {
            throw SyncError.message("Left and right must be different controllers.")
        }
        self.left = left
        self.right = right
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
        request.timeoutInterval = 70 // Includes the existing BLE connect/login/retry path.
        request.cachePolicy = .reloadIgnoringLocalCacheData
        if let body {
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let (data, response) = try await session.data(for: request)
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

    public func prepare(_ mapping: LightMapping, brightness: Int) async throws {
        for target in [mapping.left, mapping.right] {
            _ = try await request("lights/on", body: ["target": target])
            _ = try await request("lights/brightness", body: ["target": target, "percent": min(100, max(0, brightness))])
        }
    }

    public func send(_ palette: Palette, to mapping: LightMapping, followingBrightness ceiling: Int? = nil) async throws {
        // One pair at a time: no overlapping frames or catch-up backlog.
        for (target, sample) in [(mapping.left, palette.left), (mapping.right, palette.right)] {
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
