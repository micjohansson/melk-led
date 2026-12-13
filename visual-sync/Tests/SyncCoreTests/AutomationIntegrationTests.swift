import XCTest
import Foundation
@testable import SyncCore

/// Opt-in cross-process protocol test against a temporary Python API, never the live capture app.
final class AutomationIntegrationTests: XCTestCase {
    func testProfileAndCommandRoundTripAgainstPython() async throws {
        guard let address = ProcessInfo.processInfo.environment["MELK_INTEGRATION_API_URL"], let baseURL = URL(string: address) else {
            throw XCTSkip("Set MELK_INTEGRATION_API_URL to a temporary API for the cross-process test")
        }
        let client = AutomationClient(baseURL: baseURL)
        let draft = SyncProfile(name: "Temporary integration preview", source: SourceReference(kind: "display", identifier: "display:test", title: "Test display"),
            settings: SyncSettings(samplingMode: .dominant, saturation: 1.8), leftTargets: [], rightTargets: [], sendToLights: false)
        let profile = try await client.save(draft, creating: true)
        let token = try await client.register()
        let status = CompanionStatus(running: false, stopping: false, loading: false, profileId: nil, sourceId: nil,
            message: "Test client, no capture", error: nil, sendToLights: false, settings: SyncSettings(), updates: 0, updatesPerSecond: 0)
        _ = try await client.poll(session: token, status: status, sources: [])
        var request = URLRequest(url: baseURL.appendingPathComponent("sync/start"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["profile_id": profile.id])
        let (_, response) = try await URLSession.shared.data(for: request)
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 202)
        let delivered = try await client.poll(session: token, status: status, sources: [])
        XCTAssertEqual(delivered?.profile?.id, profile.id)
        XCTAssertEqual(delivered?.profile?.sendToLights, false)
        XCTAssertEqual(delivered?.profile?.settings.samplingMode, .dominant)
        XCTAssertEqual(delivered?.profile?.settings.saturation, 1.8)
        let command = try XCTUnwrap(delivered)
        try await client.acknowledge(session: token, command: command.id, error: nil)
        let (data, _) = try await URLSession.shared.data(from: baseURL.appendingPathComponent("sync/commands/\(command.id)"))
        XCTAssertEqual((try JSONSerialization.jsonObject(with: data) as? [String:Any])?["state"] as? String, "completed")
        try await client.disconnect(session: token)
        try await client.delete(profile.id)
        let remaining = try await client.profiles()
        XCTAssertTrue(remaining.isEmpty)
    }
}
