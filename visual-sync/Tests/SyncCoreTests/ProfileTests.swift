import XCTest
@testable import SyncCore

final class ProfileTests: XCTestCase {
    func testWindowMatchingDoesNotSilentlyChooseAnotherAppOrAmbiguousWindow() throws {
        let saved = SourceReference(kind: "window", identifier: "window:1", title: "Film", application: "player")
        let reopened = SourceReference(kind: "window", identifier: "window:2", title: "Film", application: "player")
        XCTAssertEqual(try saved.resolve(in: [reopened]), "window:2")
        XCTAssertThrowsError(try saved.resolve(in: [reopened, SourceReference(kind: "window", identifier: "window:3", title: "Film", application: "player")]))
        XCTAssertThrowsError(try saved.resolve(in: [SourceReference(kind: "window", identifier: "window:1", title: "Film", application: "other")]))
        XCTAssertEqual(try saved.resolve(in: [saved, reopened]), "window:1")
    }

    func testDisplayMatchingRequiresTheRecordedIdentityAndDescription() throws {
        let source = SourceReference(kind: "display", identifier: "display:1", title: "Display 1 · 1920 × 1080")
        XCTAssertEqual(try source.resolve(in: [source]), source.identifier)
        XCTAssertThrowsError(try source.resolve(in: [SourceReference(kind: "display", identifier: "display:2", title: source.title)]))
    }

    func testProfileWireFormatRoundTripsTargetsAndSettings() throws {
        let profile = SyncProfile(name: "Movies", source: SourceReference(kind: "display", identifier: "display:1", title: "Display"),
            settings: SyncSettings(brightness: 35, followBrightness: true), leftTargets: [.group("bars")], rightTargets: [], sendToLights: true)
        let encoder = JSONEncoder(); encoder.keyEncodingStrategy = .convertToSnakeCase
        let data = try encoder.encode(profile)
        let body = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        XCTAssertNotNil(body["send_to_lights"])
        XCTAssertEqual((body["left_targets"] as? [[String: String]])?.first?["kind"], "group")
        let decoder = JSONDecoder(); decoder.keyDecodingStrategy = .convertFromSnakeCase
        let decoded = try decoder.decode(SyncProfile.self, from: data)
        XCTAssertEqual(decoded.settings.brightness, 35)
        XCTAssertEqual(decoded.leftTargets, [.group("bars")])
    }
}
