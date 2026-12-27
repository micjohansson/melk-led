import XCTest
@testable import SyncCore

final class ControlConsentTests: XCTestCase {
    func testSetupCannotGrantApprovalAndRevocationPersists() {
        let name = "MelkConsentTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let consent = ControlConsent(defaults: defaults)
        let setup = URL(string: "melkvisualsync://setup")!
        XCTAssertFalse(consent.remembered)
        XCTAssertFalse(consent.permitsSetup(setup))
        XCTAssertTrue(ControlConsent.isStopAPI(URL(string: "melkvisualsync://stop-api")!))
        XCTAssertFalse(ControlConsent.isStopAPI(URL(string: "melkvisualsync://stop-api?start=yes")!))
        consent.remembered = true
        XCTAssertTrue(ControlConsent(defaults: defaults).permitsSetup(setup))
        for text in ["melkvisualsync://start", "https://setup", "melkvisualsync://setup/start",
                     "melkvisualsync://setup?profile=anything", "melkvisualsync://user@setup", "melkvisualsync://setup:123"] {
            XCTAssertFalse(consent.permitsSetup(URL(string: text)!))
        }
        consent.remembered = false
        XCTAssertFalse(ControlConsent(defaults: defaults).permitsSetup(setup))
    }
}
