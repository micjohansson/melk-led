import XCTest
@testable import SyncCore

final class SettingsAdjustmentTests: XCTestCase {
    func testLostAcknowledgementDoesNotApplyRelativeInputAgain() throws {
        let applied = AppliedControlCommands()
        var settings = SyncSettings(brightness: 20)
        for _ in 0..<3 {
            try applied.apply(id: "same-command-retried") {
                try settings.adjust(field: "brightness", steps: 1)
            }
        }
        XCTAssertEqual(settings.brightness, 25)
        try applied.apply(id: "next-command") { try settings.adjust(field: "brightness", steps: 1) }
        XCTAssertEqual(settings.brightness, 30)
    }

    func testDialStepsAndLimitsPreserveDirectionChanges() throws {
        var value = SyncSettings(brightness: 99, smoothing: 0.94, cropInset: 0.29, saturation: 2.9)
        try value.adjust(field: "brightness", steps: 20)
        try value.adjust(field: "brightness", steps: -1)
        XCTAssertEqual(value.brightness, 95)
        try value.adjust(field: "saturation", steps: 1)
        XCTAssertEqual(value.saturation, 3)
        try value.adjust(field: "smoothing", steps: 1)
        XCTAssertEqual(value.smoothing, 0.95)
        try value.adjust(field: "crop_inset", steps: 1)
        XCTAssertEqual(value.cropInset, 0.3)
        for field in ["brightness", "saturation", "smoothing", "crop_inset"] {
            try value.adjust(field: field, steps: -1000)
        }
        XCTAssertEqual(value.brightness, 0)
        XCTAssertEqual(value.saturation, 0)
        XCTAssertEqual(value.smoothing, 0)
        XCTAssertEqual(value.cropInset, 0)
        XCTAssertThrowsError(try value.adjust(field: "not_supported", steps: 1))
    }
}
