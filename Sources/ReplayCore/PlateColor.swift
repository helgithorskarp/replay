import Foundation

/// The colour behind a page's pictures, sRGB 0...1, as the eye sees it under
/// the shades and not as painted.
///
/// It lies where the shades are heaviest, so painting the colour itself there
/// would give a gradient. The renderer paints `value / (1 - alpha(y))`, which
/// composites to this colour, flat.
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

    /// What has to be painted at `y` so that the eye sees this colour under as
    /// much of the shades as is drawn: the page's own, none while the reader
    /// holds it to see only the photograph, and everything between while they
    /// fade. The divisor is clamped so that nothing blows out where the shade
    /// is heaviest.
    public func painted(
        at y: Double, pageHeight: Double, captionGrowth: Double = 0,
        shade: PageShade = .full
    ) -> PlateColor {
        let alpha = PageMetrics.scrimAlpha(
            at: y, pageHeight: pageHeight, captionGrowth: captionGrowth, shade: shade
        )
        let gain = 1.0 / min(1.0, max(0.22, 1.0 - alpha))
        return PlateColor(
            red: min(1, red * gain),
            green: min(1, green * gain),
            blue: min(1, blue * gain)
        )
    }
}
