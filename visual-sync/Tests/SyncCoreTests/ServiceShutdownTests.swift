import XCTest
@testable import SyncCore

@MainActor
final class ServiceShutdownTests: XCTestCase {
    enum ProbeError: Error { case interrupted }

    func testDrainsBeforeLaunchAndRetriesUntilShutdownIsConfirmed() async throws {
        var settled = false, launched = false, probes = 0
        try await ServiceShutdown.stop(settle: {
            await Task.yield()
            settled = true
        }, launch: {
            XCTAssertTrue(settled)
            launched = true
            return true
        }, confirmedStopped: {
            XCTAssertTrue(launched)
            probes += 1
            if probes == 1 { throw ProbeError.interrupted }
            return probes >= 3
        }, wait: {}, clock: { 0 })
        XCTAssertEqual(probes, 3)
    }

    func testFailedLauncherDoesNotClaimShutdownOrProbe() async {
        do {
            try await ServiceShutdown.stop(settle: {}, launch: { false }, confirmedStopped: {
                XCTFail("A failed launch must not report shutdown")
                return true
            })
            XCTFail("Expected launcher failure")
        } catch { XCTAssertTrue(error.localizedDescription.contains("Could not open")) }
    }

    func testRespondingServerDoesNotBecomeFalseSuccessAfterDeadline() async {
        var time = 0.0
        do {
            try await ServiceShutdown.stop(settle: {}, launch: { true }, confirmedStopped: { false },
                wait: { time += 3 }, clock: { time })
            XCTFail("A responding server has not stopped")
        } catch { XCTAssertTrue(error.localizedDescription.contains("Could not confirm")) }
        XCTAssertGreaterThanOrEqual(time, 15)
    }

    func testColdLauncherCanTakeLongerThanFiveSeconds() async throws {
        var time = 0.0
        try await ServiceShutdown.stop(settle: {}, launch: { true }, confirmedStopped: { time >= 8 },
            wait: { time += 1 }, clock: { time })
        XCTAssertEqual(time, 8)
    }
}
