import Foundation
import CoreGraphics

public struct SampleColor: Equatable, Codable, Sendable {
    public let r: Int
    public let g: Int
    public let b: Int

    public init(_ r: Int, _ g: Int, _ b: Int) {
        self.r = min(255, max(0, r))
        self.g = min(255, max(0, g))
        self.b = min(255, max(0, b))
    }

    public var hex: String { String(format: "#%02X%02X%02X", r, g, b) }
    public var isBlack: Bool { r == 0 && g == 0 && b == 0 }

    public func smoothed(from previous: SampleColor, retention: Double) -> SampleColor {
        let keep = min(0.95, max(0, retention))
        func mix(_ old: Int, _ new: Int) -> Int {
            Int((Double(old) * keep + Double(new) * (1 - keep)).rounded())
        }
        return SampleColor(mix(previous.r, r), mix(previous.g, g), mix(previous.b, b))
    }
}

public struct LightOutput: Equatable, Sendable {
    public let color: SampleColor
    public let brightness: Int

    /// Separate HSV-style intensity from hue so brightness isn't attenuated twice.
    public init(sample: SampleColor, ceiling: Int) {
        let peak = max(sample.r, sample.g, sample.b)
        let cap = min(100, max(0, ceiling))
        brightness = Int((Double(cap) * Double(peak) / 255).rounded())
        guard peak > 0 else { color = SampleColor(0,0,0); return }
        func normalise(_ channel: Int) -> Int {
            Int((Double(channel) * 255 / Double(peak)).rounded())
        }
        color = SampleColor(normalise(sample.r), normalise(sample.g), normalise(sample.b))
    }
}

public struct Palette: Equatable, Sendable {
    public var left: SampleColor
    public var right: SampleColor

    public init(left: SampleColor, right: SampleColor) {
        self.left = left
        self.right = right
    }

    public func smoothed(from previous: Palette?, retention: Double, blackIsImmediate: Bool = false) -> Palette {
        guard let previous else { return self }
        return Palette(left: blackIsImmediate && left.isBlack ? left : left.smoothed(from: previous.left, retention: retention),
                       right: blackIsImmediate && right.isBlack ? right : right.smoothed(from: previous.right, retention: retention))
    }
}

public enum SamplingError: LocalizedError {
    case noPixels
    public var errorDescription: String? { "No usable pixels were returned for this source." }
}

public enum PaletteSampler {
    /// Render into known sRGB RGBA bytes, then average each half of an inset crop.
    /// Black pixels contribute normally; transparent pixels do not contribute.
    public static func sample(_ image: CGImage, inset: Double = 0) throws -> Palette {
        let width = 96, height = 54
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height,
                    bitsPerComponent: 8, bytesPerRow: width * 4, space: space,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue),
              let data = context.data else { throw SamplingError.noPixels }
        context.interpolationQuality = .medium
        context.clear(CGRect(x: 0, y: 0, width: width, height: height))
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        let bytes = data.assumingMemoryBound(to: UInt8.self)
        let margin = min(0.3, max(0, inset))
        let x0 = Int(Double(width) * margin), x1 = width - x0
        let y0 = Int(Double(height) * margin), y1 = height - y0
        let middle = width / 2
        func average(_ start: Int, _ end: Int) throws -> SampleColor {
            var r = 0, g = 0, b = 0, count = 0
            for y in y0..<y1 {
                for x in start..<end {
                    let offset = (y * width + x) * 4
                    let alpha = Int(bytes[offset + 3])
                    guard alpha >= 128 else { continue }
                    r += min(255, Int(bytes[offset]) * 255 / alpha)
                    g += min(255, Int(bytes[offset + 1]) * 255 / alpha)
                    b += min(255, Int(bytes[offset + 2]) * 255 / alpha)
                    count += 1
                }
            }
            guard count > 0 else { throw SamplingError.noPixels }
            return SampleColor(r / count, g / count, b / count)
        }
        return try Palette(left: average(x0, middle), right: average(middle, x1))
    }
}
