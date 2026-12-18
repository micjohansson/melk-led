import XCTest
import Foundation
@testable import SyncCore

final class MockProtocol: URLProtocol {
    static var handler: ((URLRequest) throws -> (Int, String))?
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        do {
            let (code, body) = try Self.handler!(request)
            let response = HTTPURLResponse(url: request.url!, statusCode: code, httpVersion: nil, headerFields: ["Content-Type":"application/json"])!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(body.utf8))
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }
    override func stopLoading() {}

    static func body(_ request: URLRequest) throws -> [String: Any] {
        var data = request.httpBody ?? Data()
        if data.isEmpty, let stream = request.httpBodyStream {
            stream.open()
            defer { stream.close() }
            var buffer = [UInt8](repeating: 0, count: 4096)
            while true {
                let count = stream.read(&buffer, maxLength: 4096)
                if count < 0 { throw stream.streamError ?? SyncError.message("Cannot read request body") }
                if count == 0 { break }
                data.append(contentsOf: buffer.prefix(count))
            }
        }
        return try JSONSerialization.jsonObject(with: data) as! [String: Any]
    }
}

final class LightAPITests: XCTestCase {
    func testShutdownProbeRequiresConnectionRefusal() async throws {
        MockProtocol.handler = { _ in throw URLError(.cannotConnectToHost) }
        let stopped = try await makeAPI().confirmsStopped()
        XCTAssertTrue(stopped)
    }

    func testHTTPErrorIsStillARespondingServer() async throws {
        MockProtocol.handler = { _ in (503, "shutting down") }
        let stopped = try await makeAPI().confirmsStopped()
        XCTAssertFalse(stopped)
    }

    func testTimeoutDoesNotConfirmShutdown() async {
        MockProtocol.handler = { _ in throw URLError(.timedOut) }
        do { _ = try await makeAPI().confirmsStopped(); XCTFail("Timeout is not proof of shutdown") }
        catch { XCTAssertEqual((error as? URLError)?.code, .timedOut) }
    }
    func testOffDeduplicatesPhysicalControllersAndAttemptsAllAfterFailure() async {
        var targets: [String] = []
        MockProtocol.handler = { request in
            if request.url?.path == "/devices" {
                return (200, #"{"devices":{"a":"SAME","alias":"same","b":"OTHER"},"groups":{"a":["b"]}}"#)
            }
            XCTAssertEqual(request.url?.path, "/lights/off")
            let target = try MockProtocol.body(request)["target"] as! String
            targets.append(target)
            return target == "SAME" ? (502, #"{"detail":"unavailable"}"#) : (200, #"{"status":"ok"}"#)
        }
        do { try await makeAPI().turnOffAll(); XCTFail("Partial failure must be reported") }
        catch { XCTAssertTrue(error.localizedDescription.contains("a:")) }
        XCTAssertEqual(targets, ["SAME", "OTHER"])
    }

    func testOffNeverTreatsAnEmptyConfigurationAsSuccess() async {
        MockProtocol.handler = { request in
            XCTAssertEqual(request.url?.path, "/devices")
            return (200, #"{"devices":{},"groups":{}}"#)
        }
        do { try await makeAPI().turnOffAll(); XCTFail("No lights is not a successful power-off") }
        catch { XCTAssertTrue(error.localizedDescription.contains("No lights")) }
    }
    func makeAPI() -> LightAPI {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MockProtocol.self]
        return LightAPI(session: URLSession(configuration: configuration))
    }

    override func tearDown() { MockProtocol.handler = nil }

    func testConfigurationDecoding() async throws {
        MockProtocol.handler = { request in
            XCTAssertEqual(request.httpMethod, "GET")
            XCTAssertEqual(request.url?.path, "/devices")
            return (200, "{\"devices\":{\"left\":\"L\",\"right\":\"R\"},\"groups\":{},\"white_modes\":{}}")
        }
        let configuration = try await makeAPI().devices()
        XCTAssertEqual(configuration.devices["left"], "L")
    }

    func testDifferentColoursReachCorrectAliases() async throws {
        var bodies: [[String: Any]] = []
        MockProtocol.handler = { request in
            XCTAssertEqual(request.url?.path, "/lights/color")
            bodies.append(try MockProtocol.body(request))
            return (200, "{\"status\":\"ok\"}")
        }
        let mapping = try LightMapping(left: "left", right: "right", devices: ["left":"L", "right":"R"])
        try await makeAPI().send(Palette(left: SampleColor(255,0,0), right: SampleColor(0,0,255)), to: mapping)
        XCTAssertEqual(bodies.count, 2)
        XCTAssertEqual(bodies[0]["target"] as? String, "left")
        XCTAssertEqual(bodies[0]["r"] as? Int, 255)
        XCTAssertEqual(bodies[1]["target"] as? String, "right")
        XCTAssertEqual(bodies[1]["b"] as? Int, 255)
    }

    func testErrorStopsRemainingWrites() async throws {
        var count = 0
        MockProtocol.handler = { _ in count += 1; return (502, "{\"detail\":\"left unavailable\"}") }
        let mapping = try LightMapping(left: "left", right: "right", devices: ["left":"L", "right":"R"])
        do {
            try await makeAPI().send(Palette(left: SampleColor(1,2,3), right: SampleColor(4,5,6)), to: mapping)
            XCTFail("Expected API failure")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("502"))
        }
        XCTAssertEqual(count, 1)
    }

    func testPrepareSetsPowerAndBrightnessForBothTargets() async throws {
        var commands: [(String, [String: Any])] = []
        MockProtocol.handler = { request in
            commands.append((request.url!.path, try MockProtocol.body(request)))
            return (200, "{\"status\":\"ok\"}")
        }
        let mapping = try LightMapping(left: "left", right: "right", devices: ["left":"L", "right":"R"])
        try await makeAPI().prepare(mapping, brightness: 20)
        XCTAssertEqual(commands.map { $0.0 }, ["/lights/on", "/lights/brightness", "/lights/on", "/lights/brightness"])
        XCTAssertEqual(commands.map { $0.1["target"] as? String }, ["left", "left", "right", "right"])
        XCTAssertEqual(commands[1].1["percent"] as? Int, 20)
        XCTAssertEqual(commands[3].1["percent"] as? Int, 20)
    }

    func testSuccessHTTPWithFailureBodyIsRejected() async throws {
        MockProtocol.handler = { _ in (200, "{\"status\":\"error\"}") }
        let mapping = try LightMapping(left: "left", right: "right", devices: ["left":"L", "right":"R"])
        do {
            try await makeAPI().send(Palette(left: SampleColor(1,2,3), right: SampleColor(4,5,6)), to: mapping)
            XCTFail("Expected rejection")
        } catch { XCTAssertTrue(error.localizedDescription.contains("confirm")) }
    }

    func testFollowingBrightnessDimsEachSideAndExplicitlyZerosBlack() async throws {
        var commands: [(String, [String: Any])] = []
        MockProtocol.handler = { request in
            commands.append((request.url!.path, try MockProtocol.body(request)))
            return (200, "{\"status\":\"ok\"}")
        }
        let mapping = try LightMapping(left: "left", right: "right", devices: ["left":"L", "right":"R"])
        try await makeAPI().send(Palette(left: SampleColor(128,0,0), right: SampleColor(0,0,0)),
                                 to: mapping, followingBrightness: 80)
        XCTAssertEqual(commands.map { $0.0 }, ["/lights/brightness", "/lights/color", "/lights/brightness", "/lights/color"])
        XCTAssertEqual(commands[0].1["target"] as? String, "left")
        XCTAssertEqual(commands[0].1["percent"] as? Int, 40)
        XCTAssertEqual(commands[1].1["r"] as? Int, 255)
        XCTAssertEqual(commands[2].1["target"] as? String, "right")
        XCTAssertEqual(commands[2].1["percent"] as? Int, 0)
        XCTAssertEqual(commands[3].1["r"] as? Int, 0)
        XCTAssertEqual(commands[3].1["g"] as? Int, 0)
        XCTAssertEqual(commands[3].1["b"] as? Int, 0)
    }

    func testMultiDeviceSidesReceiveTheirOwnColourAndBrightness() async throws {
        var commands: [(String, [String: Any])] = []
        MockProtocol.handler = { request in
            commands.append((request.url!.path, try MockProtocol.body(request)))
            return (200, "{\"status\":\"ok\"}")
        }
        let mapping = try LightMapping(left: [.group("pair"), .device("a")], right: [.device("c")],
            devices: ["a":"A","b":"B","c":"C"], groups: ["pair":["a","b"]])
        let api = makeAPI()
        try await api.send(Palette(left: SampleColor(128,0,0), right: SampleColor(0,0,0)), to: mapping, followingBrightness: 80)
        XCTAssertEqual(commands.count, 6)
        XCTAssertEqual(commands.filter { $0.0 == "/lights/brightness" }.map { $0.1["percent"] as? Int }, [40,40,0])
        XCTAssertEqual(commands.filter { $0.0 == "/lights/color" }.map { $0.1["target"] as? String }, ["a","b","c"])
        // A live switch back to fixed mode must restore one level on every light.
        commands.removeAll()
        try await api.setBrightness(35, for: mapping)
        XCTAssertEqual(commands.count, 3)
        XCTAssertEqual(commands.map { $0.1["percent"] as? Int }, [35,35,35])
    }
}
