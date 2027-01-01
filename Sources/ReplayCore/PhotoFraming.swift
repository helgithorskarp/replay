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
    /// Who matters at the other moments of a wide clip, which the still does not show.
    /// `nil` when nobody has looked: a photograph, or a clip measured by its still alone.
    public var peopleInFilm: [NormalizedRect]?
    /// Cats, dogs and whatever else Vision names an animal.
    public var animals: [NormalizedRect]
    /// What stands in front, where that may be a horse or a bird. `nil` when nobody has asked.
    public var inFront: [NormalizedRect]?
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
    /// row from the top: the luminance of the brightest of a cell's sixteen
    /// parts, encoded as sRGB. A part is about a letter large, and a letter is
    /// lost on one bright patch however dark the rest of the cell is. Of a print that was
    /// scanned with its paper, the light of the picture inside.
    public var light: [UInt8]
    /// The picture inside the paper that a scanned print has around it. `nil` where there is
    /// none, and where an earlier version measured and nobody has looked.
    public var inside: Inside?

    public struct Inside: Codable, Hashable, Sendable {
        /// A fraction of the whole, like every other rectangle here.
        public let rect: NormalizedRect
        /// In linear light: the mean of the whole has the paper in it.
        public let meanLinearRGB: [Double]
        public init(rect: NormalizedRect, meanLinearRGB: [Double]) {
            self.rect = rect
            self.meanLinearRGB = meanLinearRGB
        }
    }

    /// The steps of every profile.
    public static let bins = 32
    public static let lightColumns = 8
    public static let lightRows = 16
    /// The parts of all the cells side by side, four each way in a cell.
    public static let lightWidth = lightColumns * 4
    public static let lightHeight = lightRows * 4

    public init(
        faces: [NormalizedRect] = [],
        people: [NormalizedRect] = [],
        peopleInFilm: [NormalizedRect]? = nil,
        animals: [NormalizedRect] = [],
        inFront: [NormalizedRect]? = nil,
        words: [NormalizedRect] = [],
        attentionColumns: [UInt8] = [],
        attentionRows: [UInt8] = [],
        objectColumns: [UInt8] = [],
        objectRows: [UInt8] = [],
        light: [UInt8] = [],
        inside: Inside? = nil
    ) {
        self.faces = faces.filter(\.isFinite)
        self.people = people.filter(\.isFinite)
        self.peopleInFilm = peopleInFilm?.filter(\.isFinite)
        self.animals = animals.filter(\.isFinite)
        self.inFront = inFront?.filter(\.isFinite)
        self.words = words.filter(\.isFinite)
        self.attentionColumns = attentionColumns
        self.attentionRows = attentionRows
        self.objectColumns = objectColumns
        self.objectRows = objectRows
        self.light = light
        self.inside = inside
    }

    /// Whether the scan saw an animal here and nobody has asked where it stands. The finder
    /// of animals knows cats and dogs only, and the scan is hardly sure of one that leaps.
    public func shouldAskWhatIsInFront(_ labels: [SceneLabel]) -> Bool {
        inFront == nil && animals.isEmpty
            && labels.contains { $0.label == "animal" && $0.confidence >= 0.2 }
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
    /// first. `width` and `height` are whole multiples of `lightWidth` and
    /// `lightHeight`.
    public static func light(rgba: [UInt8], width: Int, height: Int) -> [UInt8] {
        let across = width / lightWidth, down = height / lightHeight
        guard across > 0, down > 0, rgba.count >= width * height * 4 else { return [] }
        var brightest = [Double](repeating: 0, count: lightRows * lightColumns)
        for part in 0..<(lightWidth * lightHeight) {
            let column = part % lightWidth, row = part / lightWidth
            var total = 0.0
            for y in (row * down)..<((row + 1) * down) {
                for x in (column * across)..<((column + 1) * across) {
                    let pixel = (y * width + x) * 4
                    total += 0.2126 * linear[Int(rgba[pixel])]
                        + 0.7152 * linear[Int(rgba[pixel + 1])]
                        + 0.0722 * linear[Int(rgba[pixel + 2])]
                }
            }
            let cell = row / 4 * lightColumns + column / 4
            brightest[cell] = max(brightest[cell], total / Double(across * down))
        }
        return brightest.map {
            UInt8((PlateColor.linearToSRGB($0) * 255).rounded())
        }
    }

    /// The mean colour of the same pixels in linear light.
    public static func meanLinearRGB(rgba: [UInt8]) -> [Double] {
        (0..<3).map { channel in
            stride(from: channel, to: rgba.count, by: 4).reduce(0) { $0 + linear[Int(rgba[$1])] }
                / Double(max(1, rgba.count / 4))
        }
    }

    /// Linear light of every 8-bit sRGB value.
    private static let linear: [Double] = (0...255).map {
        let value = Double($0) / 255
        return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
    }
}
