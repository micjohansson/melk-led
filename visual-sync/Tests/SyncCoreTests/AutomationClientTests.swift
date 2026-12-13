import XCTest
import Foundation
@testable import SyncCore

final class AutomationClientTests: XCTestCase {
    func client() -> AutomationClient {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MockProtocol.self]
        return AutomationClient(session: URLSession(configuration: configuration))
    }
    override func tearDown() { MockProtocol.handler = nil }

    func testSavingProfileExcludesIdAndUsesAPISchema() async throws {
        let profile = SyncProfile(name: "Preview", source: SourceReference(kind: "display", identifier: "display:1", title: "Display"),
            settings: SyncSettings(followBrightness: true), leftTargets: [.group("bars")], rightTargets: [], sendToLights: false)
        let encoder = JSONEncoder(); encoder.keyEncodingStrategy = .convertToSnakeCase
        let response = String(data: try encoder.encode(profile), encoding: .utf8)!
        MockProtocol.handler = { request in
            XCTAssertEqual(request.httpMethod, "POST")
            XCTAssertEqual(request.url?.path, "/sync/profiles")
            let body = try MockProtocol.body(request)
            XCTAssertNil(body["id"])
            XCTAssertEqual(body["send_to_lights"] as? Bool, false)
            XCTAssertEqual((body["settings"] as? [String:Any])?["follow_brightness"] as? Bool, true)
            return (201, response)
        }
        let saved = try await client().save(profile, creating: true)
        XCTAssertEqual(saved.id, profile.id)
        XCTAssertEqual(saved.name, profile.name)
    }

    func testPollingPublishesStatusAndDecodesCommand() async throws {
        MockProtocol.handler = { request in
            let body = try MockProtocol.body(request)
            XCTAssertEqual(body["session"] as? String, "token")
            XCTAssertEqual((body["status"] as? [String:Any])?["phase"] as? String, "idle")
            XCTAssertNotNil((body["status"] as? [String:Any])?["updates_per_second"])
            return (200, "{\"command\":{\"id\":\"cmd\",\"action\":\"settings\",\"settings\":{\"follow_brightness\":true,\"sampling_mode\":\"dominant\",\"saturation\":1.8}}}")
        }
        let status = CompanionStatus(running: false, stopping: false, loading: false, profileId: nil, sourceId: nil,
            message: "idle", error: nil, sendToLights: false, settings: SyncSettings(), updates: 0, updatesPerSecond: 0)
        let command = try await client().poll(session: "token", status: status, sources: [])
        XCTAssertEqual(command?.id, "cmd")
        XCTAssertEqual(command?.settings?.followBrightness, true)
        XCTAssertEqual(command?.settings?.samplingMode, .dominant)
        XCTAssertEqual(command?.settings?.saturation, 1.8)
    }
}
