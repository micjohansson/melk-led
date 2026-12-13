import XCTest
import CoreGraphics
@testable import SyncCore

final class PaletteTests: XCTestCase {
    func testSaturationPreservesPeakBlackAndGreys() {
        XCTAssertEqual(SampleColor(120,90,60).saturated(by: 2), SampleColor(120,60,0))
        XCTAssertEqual(SampleColor(120,90,60).saturated(by: 1), SampleColor(120,90,60))
        XCTAssertEqual(SampleColor(120,90,60).saturated(by: 0), SampleColor(120,120,120))
        XCTAssertEqual(SampleColor(80,80,80).saturated(by: 3), SampleColor(80,80,80))
        let black = SampleColor(0,0,0).saturated(by: 3)
        XCTAssertTrue(black.isBlack)
        XCTAssertEqual(LightOutput(sample: black, ceiling: 100).brightness, 0)
        XCTAssertEqual(LightOutput(sample: SampleColor(120,90,60).saturated(by: 3), ceiling: 70).brightness,
                       LightOutput(sample: SampleColor(120,90,60), ceiling: 70).brightness)
    }

    func testDominantSelectsColourInsteadOfMixingOpposingRegions() throws {
        let frame = try image {
            $0.setFillColor(CGColor(colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!, components: [1,0,0,1])!)
            $0.fill(CGRect(x: 0, y: 0, width: 96, height: 54))
            $0.setFillColor(CGColor(colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!, components: [0,0,1,1])!)
            $0.fill(CGRect(x: 0, y: 0, width: 18, height: 54))
        }
        let average = try PaletteSampler.sample(frame)
        XCTAssertGreaterThan(average.left.b, 0)
        let dominant = try PaletteSampler.sample(frame, mode: .dominant)
        XCTAssertEqual(dominant.left, SampleColor(255,0,0))
        XCTAssertEqual(dominant.right, SampleColor(255,0,0))
    }

    func testDominantNeutralFallbackAndTransparency() throws {
        for level in [0.0, 0.4, 1.0] {
            let frame = try image {
                $0.setFillColor(CGColor(gray: level, alpha: 1))
                $0.fill(CGRect(x: 0, y: 0, width: 96, height: 54))
            }
            XCTAssertEqual(try PaletteSampler.sample(frame, mode: .dominant), try PaletteSampler.sample(frame))
        }
        XCTAssertThrowsError(try PaletteSampler.sample(image { _ in }, mode: .dominant))
    }

    func testDominantKeepsSidesIndependentAndRespectsCrop() throws {
        let frame = try image {
            $0.setFillColor(CGColor(colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!, components: [0,1,0,1])!)
            $0.fill(CGRect(x: 0, y: 0, width: 96, height: 54))
            $0.setFillColor(CGColor(colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!, components: [1,0,0,1])!)
            $0.fill(CGRect(x: 19, y: 10, width: 29, height: 34))
            $0.setFillColor(CGColor(colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!, components: [0,0,1,1])!)
            $0.fill(CGRect(x: 48, y: 10, width: 29, height: 34))
        }
        let cropped = try PaletteSampler.sample(frame, inset: 0.2, mode: .dominant)
        XCTAssertEqual(cropped.left, SampleColor(255,0,0))
        XCTAssertEqual(cropped.right, SampleColor(0,0,255))
    }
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

    func testBrightnessFollowsIntensityWithoutDimmingRGBTwice() {
        XCTAssertEqual(LightOutput(sample: SampleColor(0,0,0), ceiling: 80).brightness, 0)
        XCTAssertEqual(LightOutput(sample: SampleColor(255,255,255), ceiling: 80).brightness, 80)
        let darkRed = LightOutput(sample: SampleColor(128,0,0), ceiling: 80)
        XCTAssertEqual(darkRed.brightness, 40)
        XCTAssertEqual(darkRed.color, SampleColor(255,0,0))
        let tint = LightOutput(sample: SampleColor(64,32,16), ceiling: 100)
        XCTAssertEqual(tint.color, SampleColor(255,128,64))
        XCTAssertEqual(tint.brightness, 25)
        XCTAssertEqual(LightOutput(sample: SampleColor(255,0,0), ceiling: 200).brightness, 100)
    }

    func testBlackBypassesSmoothingOnlyOnTheBlackSideWhenEnabled() {
        let previous = Palette(left: SampleColor(255,255,255), right: SampleColor(0,0,255))
        let next = Palette(left: SampleColor(0,0,0), right: SampleColor(255,0,0))
        let output = next.smoothed(from: previous, retention: 0.8, blackIsImmediate: true)
        XCTAssertEqual(output.left, SampleColor(0,0,0))
        XCTAssertEqual(output.right, SampleColor(51,0,204))
        XCTAssertEqual(next.smoothed(from: previous, retention: 0.8).left, SampleColor(204,204,204))
    }
}
