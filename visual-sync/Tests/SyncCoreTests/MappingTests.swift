import XCTest
@testable import SyncCore

final class MappingTests: XCTestCase {
    let devices = ["a":"A", "duplicateA":"a", "b":"B", "c":"C"]

    func testGroupsAndIndividualChoicesDeduplicateByPhysicalAddress() throws {
        let mapping = try LightMapping(left: [.group("nested"), .device("duplicateA")], right: [.device("c")],
            devices: devices, groups: ["pair":["a","b"], "nested":["pair","a"]])
        XCTAssertEqual(mapping.left, ["a","b"])
        XCTAssertEqual(mapping.right, ["c"])
        XCTAssertEqual(mapping.all.count, 3)
    }

    func testOverlapAcrossGroupsAndDifferentAliasesIsRejected() {
        XCTAssertThrowsError(try LightMapping(left: [.group("pair")], right: [.device("duplicateA")],
            devices: devices, groups: ["pair":["a","b"]]))
    }

    func testEmptyUnknownAndCyclicSelectionsAreRejected() {
        XCTAssertThrowsError(try LightMapping(left: [], right: [], devices: devices, groups: [:]))
        XCTAssertThrowsError(try LightMapping(left: [.group("missing")], right: [], devices: devices, groups: [:]))
        XCTAssertThrowsError(try LightMapping(left: [.group("empty")], right: [], devices: devices, groups: ["empty":[]]))
        XCTAssertThrowsError(try LightMapping(left: [.group("first")], right: [], devices: devices, groups: ["first":["second"], "second":["first"]]))
        XCTAssertThrowsError(try LightMapping(left: [.group("bad")], right: [], devices: devices, groups: ["bad":["unknown"]]))
    }

    func testOnlyOneSideMayBeUsed() throws {
        let mapping = try LightMapping(left: [.group("pair")], right: [], devices: devices, groups: ["pair":["a","b"]])
        XCTAssertEqual(mapping.left, ["a","b"])
        XCTAssertEqual(mapping.right, [])
    }
}
