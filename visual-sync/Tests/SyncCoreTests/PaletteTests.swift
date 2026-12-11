import XCTest
import CoreGraphics
@testable import SyncCore

final class PaletteTests: XCTestCase {
    func image(draw: (CGContext) -> Void) throws -> CGImage {
        let context = try XCTUnwrap(CGContext(data: nil, width: 96, height: 54,
            bitsPerComponent: 8, bytesPerRow: 384, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue))
        context.clear(CGRect(x: 0, y: 0, width: 96, height: 54))
        draw(context)
        return try XCTUnwrap(context.makeImage())
    }

    func testLeftAndRightDoNotSwap() throws {
        let image = try image {
            $0.setFillColor(CGColor(colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!, components: [1,0,0,1])!)
            $0.fill(CGRect(x: 0, y: 0, width: 48, height: 54))
            $0.setFillColor(CGColor(colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!, components: [0,0,1,1])!)
            $0.fill(CGRect(x: 48, y: 0, width: 48, height: 54))
        }
        XCTAssertEqual(try PaletteSampler.sample(image), Palette(left: SampleColor(255,0,0), right: SampleColor(0,0,255)))
    }

    func testCropRemovesBlackBorder() throws {
        let image = try image {
            $0.setFillColor(CGColor(gray: 0, alpha: 1))
            $0.fill(CGRect(x: 0, y: 0, width: 96, height: 54))
            $0.setFillColor(CGColor(colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!, components: [1,0,0,1])!)
            $0.fill(CGRect(x: 10, y: 10, width: 38, height: 34))
            $0.setFillColor(CGColor(colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!, components: [0,0,1,1])!)
            $0.fill(CGRect(x: 48, y: 10, width: 38, height: 34))
        }
        XCTAssertLessThan(try PaletteSampler.sample(image).left.r, 255)
        XCTAssertEqual(try PaletteSampler.sample(image, inset: 0.2).left, SampleColor(255,0,0))
        XCTAssertEqual(try PaletteSampler.sample(image, inset: 0.2).right, SampleColor(0,0,255))
    }

    func testBlackIsARealColourAndTransparencyIsNot() throws {
        let black = try image {
            $0.setFillColor(CGColor(gray: 0, alpha: 1))
            $0.fill(CGRect(x: 0, y: 0, width: 96, height: 54))
        }
        XCTAssertEqual(try PaletteSampler.sample(black).left, SampleColor(0,0,0))
        XCTAssertThrowsError(try PaletteSampler.sample(image { _ in }))
    }

    func testSmoothingAndFirstFrame() {
        let palette = Palette(left: SampleColor(200,100,0), right: SampleColor(0,100,200))
        XCTAssertEqual(palette.smoothed(from: nil, retention: 0.8), palette)
        let previous = Palette(left: SampleColor(0,0,0), right: SampleColor(0,0,0))
        XCTAssertEqual(palette.smoothed(from: previous, retention: 0.5).left, SampleColor(100,50,0))
        XCTAssertEqual(palette.smoothed(from: previous, retention: 0), palette)
    }

    func testRejectAliasesForSamePhysicalController() {
        XCTAssertThrowsError(try LightMapping(left: "left", right: "right", devices: ["left":"UUID", "right":"uuid"]))
        XCTAssertThrowsError(try LightMapping(left: "missing", right: "right", devices: ["right":"UUID"]))
    }
}
