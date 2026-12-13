import XCTest
@testable import SyncCore

@MainActor
final class CaptureRetryTests: XCTestCase {
    enum Failure: Error { case temporary, permanent }

    func testTemporaryFailuresWaitSequentiallyThenReturnOneRecoveredFrame() async throws {
        var attempts = 0, pauses = 0, waits = 0
        let result = try await CaptureRetry.frame(capture: {
            attempts += 1
            if attempts < 3 { throw Failure.temporary }
            return SampleColor(10,20,30)
        }, isRetryable: { _ in true }, paused: { _ in pauses += 1 }, wait: { waits += 1 })
        XCTAssertEqual(result.value, SampleColor(10,20,30))
        XCTAssertTrue(result.recovered)
        XCTAssertEqual(attempts, 3)
        XCTAssertEqual(pauses, 2)
        XCTAssertEqual(waits, 2)
    }

    func testPermanentFailureStopsWithoutWaitingOrReportingPause() async {
        var pauses = 0, waits = 0
        do {
            let _: (value: Int, recovered: Bool) = try await CaptureRetry.frame(capture: {
                throw Failure.permanent
            }, isRetryable: { _ in false }, paused: { _ in pauses += 1 }, wait: { waits += 1 })
            XCTFail("Permanent capture errors must propagate")
        } catch { XCTAssertTrue(error is Failure) }
        XCTAssertEqual(pauses, 0)
        XCTAssertEqual(waits, 0)
    }

    func testStopDuringRetryWaitPreventsAnotherCapture() async {
        var attempts = 0
        var task: Task<(value: Int, recovered: Bool), Error>!
        task = Task {
            try await CaptureRetry.frame(capture: {
                attempts += 1
                throw Failure.temporary
            }, isRetryable: { _ in true }, paused: { _ in }, wait: {
                task.cancel()
                try await Task.sleep(for: .seconds(60)) // Already cancelled: returns immediately.
            })
        }
        do { _ = try await task.value; XCTFail("Stop must cancel the retry") }
        catch { XCTAssertTrue(error is CancellationError) }
        XCTAssertEqual(attempts, 1)
    }

    func testStopDuringCaptureDiscardsItsLateFrame() async {
        var task: Task<(value: Int, recovered: Bool), Error>!
        task = Task {
            try await CaptureRetry.frame(capture: {
                task.cancel()
                return 123
            }, isRetryable: { _ in true }, paused: { _ in XCTFail("Cancellation is not a retry") })
        }
        do { _ = try await task.value; XCTFail("A late frame after Stop must be discarded") }
        catch { XCTAssertTrue(error is CancellationError) }
    }

    func testBlackFrameIsValidAndNeverTreatedAsCaptureLoss() async throws {
        let result = try await CaptureRetry.frame(capture: { SampleColor(0,0,0) },
            isRetryable: { _ in XCTFail("A black frame is successful capture"); return false },
            paused: { _ in XCTFail("Black must not pause capture") })
        XCTAssertFalse(result.recovered)
        XCTAssertTrue(result.value.isBlack)
    }
}
