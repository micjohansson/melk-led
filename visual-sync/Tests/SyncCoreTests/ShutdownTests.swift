import XCTest
import Foundation
@testable import SyncCore

private final class HeldResponse: URLProtocol {
    static var started: ((HeldResponse) -> Void)?
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() { Self.started?(self) }
    override func stopLoading() {}
    func finish() {
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(#"{"status":"ok"}"#.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

final class ShutdownTests: XCTestCase {
    @MainActor
    func testCancelledSyncSettlesSubmittedWriteAndDoesNotSendTheNextSide() async throws {
        let started = expectation(description: "First colour request submitted")
        let completed = expectation(description: "Cancelled sync finishes after response")
        let early = expectation(description: "Sync must not finish before its submitted request settles")
        early.isInverted = true
        var responseReleased = false
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [HeldResponse.self]
        let api = LightAPI(session: URLSession(configuration: configuration))
        let mapping = try LightMapping(left: "left", right: "right", devices: ["left":"L", "right":"R"])
        var held: HeldResponse?
        var requests = 0
        HeldResponse.started = { response in
            requests += 1
            held = response
            started.fulfill()
        }
        defer { HeldResponse.started = nil }
        let task = Task {
            defer { if !responseReleased { early.fulfill() }; completed.fulfill() }
            do {
                try await api.send(Palette(left: SampleColor(1,2,3), right: SampleColor(4,5,6)), to: mapping)
                XCTFail("Cancelled sync must not finish normally")
            } catch { XCTAssertTrue(error is CancellationError) }
        }
        await fulfillment(of: [started], timeout: 3)
        task.cancel()
        // Cancellation cannot revoke an accepted BLE write. The transport stays
        // alive so awaiting this run before Off waits for the server response.
        await fulfillment(of: [early], timeout: 0.05)
        responseReleased = true
        try XCTUnwrap(held).finish()
        await fulfillment(of: [completed], timeout: 3)
        await task.value
        XCTAssertEqual(requests, 1)
    }
}
