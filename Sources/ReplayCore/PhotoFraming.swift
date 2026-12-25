import Foundation

/// What a crop of one photograph may not lose, and how bright it is.
///
/// Measured once, when a photograph is about to be shown, so it is `nil` for
/// the rest of the library. A photograph without it is drawn whole.
///
/// Every rectangle is a fraction of the upright picture, origin top-left, y
/// down, unlike `VisionSignals.faceRects`, which keep Vision's own space.
public struct PhotoFraming: Codable, Hashable, Sendable {
    /// Faces, found on a larger copy than the scan looks at.
    public var faces: [NormalizedRect]
    /// Whole people, with or without a face that was found.
    public var people: [NormalizedRect]
    /// Cats, dogs and whatever else Vision names an animal.
    public var animals: [NormalizedRect]
    /// Lines of lettering. One cut through its letters looks like a mistake.
    public var words: [NormalizedRect]
    /// How the pull on the eye is spread from left to right and from top to
    /// bottom, in `bins` equal steps; 255 is the strongest step of its own
    /// profile. Attention is where people look, objects is what stands out.
    public var attentionColumns: [UInt8]
    public var attentionRows: [UInt8]
    public var objectColumns: [UInt8]
    public var objectRows: [UInt8]
    /// How bright the picture is, `lightColumns` by `lightRows` cells, row by
    /// row from the top: the mean luminance of a cell, encoded as sRGB.
    public var light: [UInt8]

    /// The steps of every profile.
    public static let bins = 32
    public static let lightColumns = 8
    public static let lightRows = 16

    public init(
        faces: [NormalizedRect] = [],
        people: [NormalizedRect] = [],
        animals: [NormalizedRect] = [],
        words: [NormalizedRect] = [],
        attentionColumns: [UInt8] = [],
        attentionRows: [UInt8] = [],
        objectColumns: [UInt8] = [],
        objectRows: [UInt8] = [],
        light: [UInt8] = []
    ) {
        self.faces = faces
        self.people = people
        self.animals = animals
        self.words = words
        self.attentionColumns = attentionColumns
        self.attentionRows = attentionRows
        self.objectColumns = objectColumns
        self.objectRows = objectRows
        self.light = light
    }

    /// One profile out of sums of any length, such as the columns of a
    /// saliency map.
    public static func profile(_ sums: [Double]) -> [UInt8] {
        guard !sums.isEmpty else { return [] }
        let steps = (0..<bins).map { bin -> Double in
            let from = Double(bin) * Double(sums.count) / Double(bins)
            let to = Double(bin + 1) * Double(sums.count) / Double(bins)
            var total = 0.0
            for index in Int(from)..<min(sums.count, Int(to.rounded(.up))) {
                let share = min(to, Double(index + 1)) - max(from, Double(index))
                if share > 0, sums[index].isFinite {
                    total += max(0, sums[index]) * share
                }
            }
            return total
        }
        guard let strongest = steps.max(), strongest > 0 else {
            return [UInt8](repeating: 0, count: bins)
        }
        return steps.map { UInt8(($0 / strongest * 255).rounded()) }
    }

    /// The light of a picture out of 8-bit sRGB pixels, four bytes each, red
    /// first. `width` and `height` are whole multiples of the cells.
    public static func light(rgba: [UInt8], width: Int, height: Int) -> [UInt8] {
        let across = width / lightColumns, down = height / lightRows
        guard across > 0, down > 0, rgba.count >= width * height * 4 else { return [] }
        return (0..<(lightRows * lightColumns)).map { cell in
            let left = cell % lightColumns * across
            let top = cell / lightColumns * down
            var total = 0.0
            for y in top..<(top + down) {
                for x in left..<(left + across) {
                    let pixel = (y * width + x) * 4
                    total += 0.2126 * linear[Int(rgba[pixel])]
                        + 0.7152 * linear[Int(rgba[pixel + 1])]
                        + 0.0722 * linear[Int(rgba[pixel + 2])]
                }
            }
            let encoded = PlateColor.linearToSRGB(total / Double(across * down))
            return UInt8((encoded * 255).rounded())
        }
    }

    /// Linear light of every 8-bit sRGB value.
    private static let linear: [Double] = (0...255).map {
        let value = Double($0) / 255
        return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
    }
}
