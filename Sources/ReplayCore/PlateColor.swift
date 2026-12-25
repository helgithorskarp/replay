import Foundation

/// The colour behind a page's pictures, sRGB 0...1. It is dark enough for white
/// words by itself: the shades lie on the pictures only, and it stays flat.
public struct PlateColor: Codable, Hashable, Sendable {
    public var red: Double
    public var green: Double
    public var blue: Double

    public init(red: Double, green: Double, blue: Double) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    /// The ground when nothing is known about the pixels: a neutral at the same
    /// luminance.
    public static let neutral = PlateColor.derived(from: [])

    /// The photographs' chromaticity, taken in linear light, at one fixed very
    /// dark luminance. Linear light keeps the hue that HSV would lose.
    public static func derived(from meanLinearRGB: [[Double]]) -> PlateColor {
        var sum = [0.0, 0.0, 0.0]
        var count = 0.0
        for mean in meanLinearRGB where mean.count == 3 {
            let luminance = 0.2126 * mean[0] + 0.7152 * mean[1] + 0.0722 * mean[2]
            guard luminance > 1e-6, mean.allSatisfy({ $0.isFinite }) else { continue }
            for channel in 0..<3 { sum[channel] += mean[channel] / luminance }
            count += 1
        }
        var value = count > 0 ? sum.map { $0 / count } : [1.0, 1.0, 1.0]
        // As strong as the pull allows, without a channel leaving the gamut or
        // outshining the photograph.
        let strongest = (value.max() ?? 1) - 1, weakest = 1 - (value.min() ?? 1)
        var pull = PageMetrics.plateChromaPull
        if strongest > 0 { pull = min(pull, (PageMetrics.plateChannelCap - 1) / strongest) }
        if weakest > 0 { pull = min(pull, 1 / weakest) }
        value = value.map { 1.0 + ($0 - 1.0) * pull }
        let linear = value.map { max(0, $0) * PageMetrics.plateLevel }
        let srgb = linear.map(PlateColor.linearToSRGB)
        return PlateColor(red: srgb[0], green: srgb[1], blue: srgb[2])
    }

    static func linearToSRGB(_ value: Double) -> Double {
        let v = min(1, max(0, value))
        return v <= 0.0031308 ? v * 12.92 : 1.055 * pow(v, 1 / 2.4) - 0.055
    }
}
