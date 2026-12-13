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

    /// Scale HSV saturation while preserving the maximum channel (brightness).
    public func saturated(by factor: Double) -> SampleColor {
        let peak = Double(max(r, g, b)), scale = min(3, max(0, factor))
        func channel(_ value: Int) -> Int { Int(max(0, peak - (peak - Double(value)) * scale).rounded()) }
        return SampleColor(channel(r), channel(g), channel(b))
    }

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

    public func saturated(by factor: Double) -> Palette {
        Palette(left: left.saturated(by: factor), right: right.saturated(by: factor))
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

public enum SamplingMode: String, Codable, CaseIterable, Sendable {
    case average, dominant
}

public enum PaletteSampler {
    /// Render into known sRGB RGBA bytes, then average each half of an inset crop.
    /// Black pixels contribute normally; transparent pixels do not contribute.
    public static func sample(_ image: CGImage, inset: Double = 0, mode: SamplingMode = .average) throws -> Palette {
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
            // Twelve hue buckets: area, saturation and intensity determine the
            // dominant coloured region. Neutral/dark frames fall back to average.
            var weights = [Double](repeating: 0, count: 12)
            var reds = weights, greens = weights, blues = weights
            for y in y0..<y1 {
                for x in start..<end {
                    let offset = (y * width + x) * 4
                    let alpha = Int(bytes[offset + 3])
                    guard alpha >= 128 else { continue }
                    let red = min(255, Int(bytes[offset]) * 255 / alpha)
                    let green = min(255, Int(bytes[offset + 1]) * 255 / alpha)
                    let blue = min(255, Int(bytes[offset + 2]) * 255 / alpha)
                    r += red; g += green; b += blue
                    count += 1
                    if mode == .dominant {
                        let high = Double(max(red, green, blue)), low = Double(min(red, green, blue))
                        let delta = high - low
                        if high >= 13, delta / high >= 0.15 {
                            var hue: Double
                            if high == Double(red) { hue = (Double(green) - Double(blue)) / delta }
                            else if high == Double(green) { hue = 2 + (Double(blue) - Double(red)) / delta }
                            else { hue = 4 + (Double(red) - Double(green)) / delta }
                            if hue < 0 { hue += 6 }
                            // Centre red at zero so shades on either side wrap together.
                            let bucket = Int((hue * 2 + 0.5).rounded(.down)) % 12
                            let weight = delta / 255
                            weights[bucket] += weight
                            reds[bucket] += Double(red) * weight
                            greens[bucket] += Double(green) * weight
                            blues[bucket] += Double(blue) * weight
                        }
                    }
                }
            }
            guard count > 0 else { throw SamplingError.noPixels }
            if mode == .dominant, let winner = weights.indices.max(by: { weights[$0] < weights[$1] }), weights[winner] > 0 {
                let weight = weights[winner]
                return SampleColor(Int((reds[winner] / weight).rounded()), Int((greens[winner] / weight).rounded()), Int((blues[winner] / weight).rounded()))
            }
            return SampleColor(r / count, g / count, b / count)
        }
        return try Palette(left: average(x0, middle), right: average(middle, x1))
    }
}
