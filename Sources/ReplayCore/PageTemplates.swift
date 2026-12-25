import Foundation

// The template library: named collage compositions, the arithmetic that solves
// them for a set of photographs, and the page metrics they live under.
//
// Scope: this file decides where photographs go and what sits behind and
// between them. It does not move or restyle the chrome. The scrims are read as
// a constraint: a composition that parks a photograph under the heaviest part
// of the top scrim is refused or scored down.
//
// The grammar:
//   Block       the rectangle the photographs live in, centred on the stage
//               (the free region between the position bar and the caption).
//   Equal keep  every slot's aspect is `s * a_j` for one page-wide scalar `s`,
//               so each photograph loses the same fraction to its crop, and a
//               landscape beside a portrait gets a wider slot.
//   Rail        a row may be narrower than the block, with plate beside it.
//   Fill        a slot is filled by its crop, never letterboxed.
//   Seam        one gap everywhere on a page, never at a page edge.
//   Corner      rounded by the seam, except at the page's own corners.
//   Plate       one flat, very dark colour drawn from the photographs.
//
// No tilt, overlap, shadow or dimming: hierarchy is size and position.

// MARK: - The page, and the chrome it has to live under

/// Every number the composition arithmetic depends on, in points on the
/// reference page. Public because the renderer and the tests measure against
/// them and a second copy of any of these is a second answer.
public enum PageMetrics {
    /// The reference page: 440x956 points, the iPhone 16 Pro Max this feed was
    /// pulled from. Compositions are solved here and reported normalised, so a
    /// smaller phone draws the same page scaled rather than a different one.
    public static let width: Double = 440
    public static let height: Double = 956

    /// The gap between photographs on a page, never at a page edge, and also
    /// the corner radius. It is wide enough to read as a composition and not
    /// as two prints butted together; on a measured feed, 12 to 18 points
    /// chose the same templates and 20 did not. `template.breathingSeam`
    /// restores the hairline.
    public static var seam: Double {
        RuleSwitches.isDisabled("template.breathingSeam") ? hairlineSeam : 18
    }

    /// The hairline gap drawn when `template.breathingSeam` is disabled.
    public static let hairlineSeam: Double = 7

    /// The corner radius is the seam, so one value sets both. The cap on it is
    /// a guard: a radius over half a slot's short side would make a lozenge,
    /// which no legal slot is small enough to reach.
    public static func cornerRadius(shortSide: Double) -> Double {
        min(seam, max(0, shortSide) / 2)
    }

    /// The least a photograph keeps of either axis. A 3:4 frame cropped to 86%
    /// of its width is 0.645, still wider than 9:16, so a crop never leaves a
    /// shape narrower than a phone camera takes.
    public static let cropCap: Double = 0.86

    /// Wider than this and a frame is measured on area alone: a 5.25:1 frame
    /// drawn 440pt wide is 84pt tall and that is its shape, not a squashed
    /// picture.
    public static let panorama: Double = 2.30

    /// Small enough cells read as thumbnails, so there is a floor.
    public static let minimumCellWidth: Double = 126
    public static let minimumCellHeight: Double = 140
    public static let minimumCellArea: Double = 21_000

    /// The most mean black the top scrim may lay over a frame. It admits a pair
    /// or a grid row at the top of a bleeding page and refuses a row of three
    /// portraits there, which reads as dimmed. Only the top scrim counts: the
    /// bottom one is the caption's ground, on every page, and reads as a
    /// vignette.
    public static let shadeCeiling: Double = 0.185

    /// The same ceiling asked over a subject's own band, on whichever scrim
    /// reaches it, so that a face is not buried in a dark slot.
    ///
    /// It constrains which frame goes in which slot, never which template:
    /// refusing a composition would cost a swipe. When no assignment can meet
    /// it, it becomes a preference and the least buried arrangement wins.
    public static var subjectShadeCeiling: Double { shadeCeiling }

    // MARK: The chrome the page has to live between

    /// The caption, in reference points: the place over the date, both 13pt,
    /// four apart. The date is always the last line and its baseline never
    /// moves. The guards below are offsets from the two-line block.
    public static let copyBaseline: Double = 896
    /// What hangs under the baseline of a 13pt line.
    public static let copyDescent: Double = 3
    public static let placeLine: Double = 16
    public static let copyGap: Double = 4
    public static let dateLine: Double = 16

    public static var copyBottom: Double { copyBaseline + copyDescent }

    /// The top edge of the caption: 863.
    public static var captionTop: Double {
        copyBottom - dateLine - copyGap - placeLine
    }

    /// The wordmark's centre from the top of the glass, and the buttons that
    /// stand beside it.
    public static let wordmarkCentre: Double = 72
    public static let button: Double = 44
    public static let positionBarGap: Double = 8
    public static let positionBarHeight: Double = 3

    /// The lowest ink of the header, the foot of the position bar: 105.
    public static var chromeInk: Double {
        wordmarkCentre + button / 2 + positionBarGap + positionBarHeight
    }

    /// No horizontal seam below this line. The bottom scrim is heaviest under
    /// the caption, so a seam there would dim the photograph below it visibly
    /// more than the one above. An offset from `captionTop`, so that a change
    /// of caption moves it.
    public static var noHorizontalSeamBelow: Double { captionTop - 66.3 }

    /// No vertical seam left of this x under the caption: a bottom row of three
    /// would cut through the text, while a row of two cuts clear of it.
    public static let captionGuardX: Double = 150
    public static var captionGuardY: Double { captionTop - 6 }

    /// A rail narrower than this reads as a misalignment rather than a margin.
    public static let minimumRail: Double = 44

    // MARK: The stage, and the one position law

    /// The stage is the free region between the chrome's two bands of ink, a
    /// seam clear of each. A photograph block's centre is the stage's centre,
    /// for every page and shape. A block too tall for the stage grows past it
    /// equally at both ends, with the chrome floating over the picture.
    ///
    /// Centring, not a fixed top edge: a fixed edge puts all the slack of a
    /// short block below it and clamps a tall one to the foot of the page.
    public static var stageTop: Double { chromeInk + seam }
    public static var stageBottom: Double { captionTop - seam }
    public static var stageHeight: Double { stageBottom - stageTop }
    public static var stageCentre: Double { (stageTop + stageBottom) / 2 }

    /// Where a block of `blockHeight` points starts on a page of `pageHeight`
    /// points. Written once so that every kind of page agrees. The stage is
    /// defined on the reference page and scaled to this one.
    public static func blockTop(
        blockHeight: Double, pageHeight: Double
    ) -> Double {
        let scale = pageHeight / height
        let centre = stageCentre * scale
        return min(
            max(0, centre - blockHeight / 2),
            max(0, pageHeight - blockHeight)
        )
    }

    /// The plate's luminance in linear light, as seen after the scrim. Much
    /// brighter and a plate reads as a panel of the interface.
    public static let plateLevel: Double = 0.026

    /// How far the chromaticity is pushed from neutral. A whole photograph
    /// averages close to grey; a stronger pull distorts hues.
    public static let plateChromaPull: Double = 1.25

    /// The most light any one channel of a mount may carry, against a grey
    /// mount of the same darkness. Beyond that it reads as a colour of its own.
    public static let plateChannelCap: Double = 2

    /// Mean chromaticity distance below which a set of photographs is a
    /// typology: alike enough that equality is the composition.
    public static let typologyThreshold: Double = 0.045

    /// How much of a face's own height is kept around it when a crop is
    /// centred on faces.
    public static let facePadding: Double = 0.045

    /// One stop of a scrim: a distance from its own edge of the screen, in
    /// points, and how black it is there.
    public struct ScrimStop: Hashable, Sendable {
        public let distance: Double
        public let alpha: Double
    }

    /// The scrims every page draws, and the only copy of their numbers: the
    /// phone builds its gradients from these.
    public static let topScrim: [ScrimStop] = [
        ScrimStop(distance: 0, alpha: 0.52),
        ScrimStop(distance: 89, alpha: 0.16),
        ScrimStop(distance: 178, alpha: 0),
    ]

    /// 54% black from the top of the caption down is what white type needs to
    /// read at 4.5 to 1 over a white photograph, and the reason this scrim is
    /// as dark as it is.
    ///
    /// `captionGrowth` is how much taller than two 13pt lines the reader's text
    /// size has made the caption. The dark part reaches as far as the words do.
    public static func bottomScrim(captionGrowth: Double = 0) -> [ScrimStop] {
        let growth = max(0, captionGrowth)
        return [
            ScrimStop(distance: 0, alpha: 0.74),
            ScrimStop(distance: 95 + growth, alpha: 0.54),
            ScrimStop(distance: 150 + growth, alpha: 0.20),
            ScrimStop(distance: 250 + growth, alpha: 0),
        ]
    }

    /// How black the scrims are at one point down a page. They are drawn in
    /// points from the page's own edges, whatever its height.
    public static func scrimAlpha(
        at y: Double, pageHeight: Double = height, captionGrowth: Double = 0
    ) -> Double {
        let top = interpolate(y, topScrim)
        let bottom = interpolate(
            pageHeight - y, bottomScrim(captionGrowth: captionGrowth)
        )
        return 1 - (1 - top) * (1 - bottom)
    }

    /// The alpha of the top scrim alone, which is the one a short frame at the
    /// top of a page is disproportionately inside.
    public static func topScrimAlpha(at y: Double) -> Double {
        interpolate(y, topScrim)
    }

    private static func interpolate(
        _ distance: Double, _ stops: [ScrimStop]
    ) -> Double {
        guard distance > stops[0].distance else { return stops[0].alpha }
        for (near, far) in zip(stops, stops.dropFirst())
        where distance <= far.distance {
            let t = (distance - near.distance) / (far.distance - near.distance)
            return near.alpha + t * (far.alpha - near.alpha)
        }
        return stops[stops.count - 1].alpha
    }

    /// Samples used to average a scrim over a frame.
    static let scrimSamples = 33

    /// Mean alpha of both scrims over one frame.
    static func frameShade(y: Double, height: Double) -> Double {
        sampleMean(y: y, height: height) { scrimAlpha(at: $0) }
    }

    /// Mean alpha of the top scrim alone over one frame.
    static func topShade(y: Double, height: Double) -> Double {
        guard y < 178 else { return 0 }
        return sampleMean(y: y, height: height) { topScrimAlpha(at: $0) }
    }

    private static func sampleMean(
        y: Double, height: Double, _ alpha: (Double) -> Double
    ) -> Double {
        let steps = scrimSamples - 1
        var total = 0.0
        for index in 0...steps {
            total += alpha(y + height * Double(index) / Double(steps))
        }
        return total / Double(scrimSamples)
    }
}

// MARK: - The plate

/// The colour of a page's mount, sRGB 0...1, as seen after the scrim and not as
/// painted.
///
/// The plate lies where the scrims are heaviest, so painting a derived colour
/// there would give near-black with a gradient. The renderer paints
/// `value / (1 - alpha(y))`, which composites to this colour, flat.
public struct PlateColor: Codable, Hashable, Sendable {
    public var red: Double
    public var green: Double
    public var blue: Double

    public init(red: Double, green: Double, blue: Double) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    /// The plate when nothing is known about the pixels: a neutral at the same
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

    /// What has to be painted at `y` so that, under the scrims, the eye sees
    /// this colour. The divisor is clamped so nothing blows out where the scrim
    /// is heaviest.
    ///
    /// `scrimStrength` is how much of the scrims is drawn: 1 as the page stands,
    /// 0 while the reader holds it to see only the photograph, and everything
    /// between while they fade.
    public func painted(
        at y: Double, pageHeight: Double = PageMetrics.height,
        captionGrowth: Double = 0, scrimStrength: Double = 1
    ) -> PlateColor {
        let alpha = scrimStrength * PageMetrics.scrimAlpha(
            at: y, pageHeight: pageHeight, captionGrowth: captionGrowth
        )
        let gain = 1.0 / min(1.0, max(0.22, 1.0 - alpha))
        return PlateColor(
            red: min(1, red * gain),
            green: min(1, green * gain),
            blue: min(1, blue * gain)
        )
    }
}

// MARK: - What one photograph brings to the arithmetic

/// A photograph as the template solver sees it: its shape, where its crop is
/// allowed to sit, and the colour it averages to.
public struct TemplateFrame: Hashable, Sendable {
    /// width / height of the file.
    public var aspect: Double
    /// The device's crop hints, in a top-left, y-down space. `nil` means the
    /// frame was never analysed, which is normal; the crop then centres.
    public var hint: TemplateCropHint?
    /// Mean colour in linear light, three channels. `nil` for a frame indexed
    /// before the field existed; the page's plate then falls back to neutral.
    public var meanLinearRGB: [Double]?

    public init(
        aspect: Double,
        hint: TemplateCropHint? = nil,
        meanLinearRGB: [Double]? = nil
    ) {
        self.aspect = max(.leastNonzeroMagnitude, aspect)
        self.hint = hint
        self.meanLinearRGB = meanLinearRGB
    }

    /// The union of Vision's salient-object boxes, or `nil` when the frame has
    /// none, which is a frame indexed before the boxes were persisted, not a
    /// frame with no subject.
    public var salientBounds: NormalizedRect? {
        TemplateFrame.union(hint?.salientRects ?? [])
    }

    /// The boxes this frame offers as a subject: its faces, else its salient
    /// objects. Faces replace rather than join them, because a salient box
    /// beside a face is usually that person's body and drags the crop off the
    /// head.
    public var subjectRects: [NormalizedRect] {
        let faces = hint?.faceRects ?? []
        return faces.isEmpty ? (hint?.salientRects ?? []) : faces
    }

    /// How much subject this photograph brings to a slot. Only the order is
    /// used:
    ///
    ///   3 + area          a face; bigger is more (the union's area, so one
    ///                     subject detected twice counts once)
    ///   1 + (1 - area)    a salient box, the tighter the more
    ///   0.5               a saliency point only
    ///   0                 nothing measured
    ///
    /// The classes do not overlap, so any face outranks any box. A tighter box
    /// ranks higher because Vision's attention saliency returns a box for
    /// every photograph: a small one is a thing, a wide one is scenery.
    public var subjectValue: Double {
        let faces = hint?.faceRects ?? []
        if let bounds = TemplateFrame.union(faces) {
            return 3 + min(1, bounds.width * bounds.height)
        }
        if let bounds = salientBounds {
            return 1 + (1 - min(1, bounds.width * bounds.height))
        }
        return hint?.saliencyPoint == nil ? 0 : 0.5
    }

    /// Whether this photograph has a subject that the scrim ceiling guards:
    /// a face only. Nearly every frame has an attention box, so keying the
    /// ceiling to boxes would refuse every dark slot and decide nothing.
    public var bearsSubject: Bool { !(hint?.faceRects.isEmpty ?? true) }

    static func union(_ rects: [NormalizedRect]) -> NormalizedRect? {
        guard let first = rects.first else { return nil }
        var minX = first.x, minY = first.y
        var maxX = first.x + first.width, maxY = first.y + first.height
        for rect in rects.dropFirst() {
            minX = min(minX, rect.x)
            minY = min(minY, rect.y)
            maxX = max(maxX, rect.x + rect.width)
            maxY = max(maxY, rect.y + rect.height)
        }
        return NormalizedRect(
            x: minX, y: minY, width: maxX - minX, height: maxY - minY
        )
    }

    /// The colour a photograph averages to with brightness divided out, by the
    /// channel sum, so that all frames lie on one simplex for measuring
    /// distance.
    var chromaticity: [Double]? {
        guard let mean = meanLinearRGB, mean.count == 3,
              mean.allSatisfy({ $0.isFinite }) else { return nil }
        let total = mean.reduce(0, +)
        guard total > 1e-6 else { return nil }
        return mean.map { $0 / total }
    }
}

/// A device crop hint in the space the renderer draws in: origin top-left, y
/// down. Vision reports bottom-left, so `init(_:)` flips it here, once.
public struct TemplateCropHint: Hashable, Sendable {
    public var faceRects: [NormalizedRect]
    /// Vision's salient-object boxes in this space. Empty for a frame indexed
    /// before they were stored; the saliency point still stands for it.
    public var salientRects: [NormalizedRect]
    public var saliencyPoint: (x: Double, y: Double)?

    public init(
        faceRects: [NormalizedRect] = [],
        salientRects: [NormalizedRect] = [],
        saliencyPoint: (x: Double, y: Double)? = nil
    ) {
        self.faceRects = faceRects
        self.salientRects = salientRects
        self.saliencyPoint = saliencyPoint
    }

    /// From a persisted `CropHint`, whose rectangles are Vision's: normalised,
    /// origin bottom-left.
    ///
    /// A face rectangle is taken as recorded, even if it reaches past the
    /// frame. Such a rectangle is a bad measurement, and clamping it would
    /// invent a box the crop may cut through; unclamped, the crop is refused
    /// and the photograph is shown whole. Only non-finite rectangles are
    /// dropped.
    ///
    /// The hint alone, for a caller without signals. A separate entry point
    /// and not a defaulted argument, so that `TemplateCropHint.init` still
    /// works as an unapplied function reference.
    public init(_ hint: CropHint) {
        self.init(hint, salientRects: [])
    }

    /// `salientRects` come off `VisionSignals`, not off the persisted
    /// `CropHint` (the hint has only ever carried their centre), so they are a
    /// second argument rather than a field of the first.
    public init(_ hint: CropHint, salientRects: [NormalizedRect]) {
        self.faceRects = hint.faceRects
            .filter {
                $0.x.isFinite && $0.y.isFinite
                    && $0.width.isFinite && $0.height.isFinite
            }
            .map(TemplateCropHint.flip)
        self.salientRects = salientRects
            .filter {
                $0.x.isFinite && $0.y.isFinite
                    && $0.width.isFinite && $0.height.isFinite
                    && $0.width > 0 && $0.height > 0
            }
            .map(TemplateCropHint.flip)
        if let x = hint.saliencyPointX, let y = hint.saliencyPointY {
            self.saliencyPoint = (x: x, y: 1 - y)
        } else {
            self.saliencyPoint = nil
        }
    }

    static func flip(_ rect: NormalizedRect) -> NormalizedRect {
        NormalizedRect(
            x: rect.x, y: 1 - (rect.y + rect.height),
            width: rect.width, height: rect.height
        )
    }

    public static func == (a: TemplateCropHint, b: TemplateCropHint) -> Bool {
        a.faceRects == b.faceRects && a.salientRects == b.salientRects
            && a.saliencyPoint?.x == b.saliencyPoint?.x
            && a.saliencyPoint?.y == b.saliencyPoint?.y
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(faceRects)
        hasher.combine(salientRects)
        hasher.combine(saliencyPoint?.x)
        hasher.combine(saliencyPoint?.y)
    }
}

// MARK: - The crop contract

/// Where inside a photograph the slot's window sits.
///
/// Every slot on a page is `s * a_j`, so every photograph loses the same
/// fraction and this decides only where the kept rectangle is, from the
/// saliency, subject and face boxes, never cutting a face. If that cannot be
/// done the answer is `nil` and the composition is refused.
public enum TemplateCropSolver {

    /// The window, the share of the photograph it keeps, and `faceMargin`: the
    /// smallest distance from any face to any edge of the window, in window
    /// units, so that slot assignment can prefer comfortable framing to a face
    /// at the cut. It is `1` without faces.
    public struct Window: Hashable, Sendable {
        public let rect: NormalizedRect
        public let keep: Double
        public let faceMargin: Double

        public init(rect: NormalizedRect, keep: Double, faceMargin: Double) {
            self.rect = rect
            self.keep = keep
            self.faceMargin = faceMargin
        }
    }

    /// Whether the subject band is everything the frame offers as a subject, or
    /// the faces alone. A parameter because `RuleSwitches` is parsed once per
    /// process and a test cannot re-parse it.
    public static var subjectBandIsLive: Bool {
        !RuleSwitches.isDisabled("template.subjectsFitTheSlot")
    }

    /// `minimumKeep` is the crop cap. Composed pages use the default. Only
    /// `SoloClipPage` lowers it: a lone wide clip is cropped toward the
    /// commonest camera shape, and what must not be cut there is a face,
    /// which this function still guarantees.
    public static func window(
        frame: TemplateFrame, slotAspect target: Double,
        minimumKeep: Double = PageMetrics.cropCap,
        subjectBand: Bool = TemplateCropSolver.subjectBandIsLive
    ) -> Window? {
        let aspect = frame.aspect
        let keepWidth: Double
        let keepHeight: Double
        if aspect > target {
            keepWidth = target / aspect
            keepHeight = 1
        } else {
            keepWidth = 1
            keepHeight = aspect / target
        }
        let keep = min(keepWidth, keepHeight)
        guard keep >= minimumKeep - 1e-9 else { return nil }

        var centerX = 0.5
        var centerY = 0.5
        // Weakest evidence first, so that the strongest one present decides
        // the centre.
        if let point = frame.hint?.saliencyPoint {
            centerX = point.x
            centerY = point.y
        }
        if let bounds = frame.salientBounds {
            centerX = bounds.x + bounds.width / 2
            centerY = bounds.y + bounds.height / 2
        }
        // The subject band: the faces, or else the salient boxes
        // (`subjectRects`), padded and kept whole inside the window; a window
        // that cannot hold it refuses the slot. Salient boxes matter for
        // people too small for face detection. With nothing measured the band
        // is the frame and only the crop cap applies.
        let faces = frame.hint?.faceRects ?? []
        var band = subjectBand ? frame.subjectRects : faces
        var subjectBounds: NormalizedRect?
        // Attention boxes over scenery span nearly the whole frame and no
        // window could hold them, so here they only say where to centre; only
        // a face may refuse. The lone clip's window is much narrower than the
        // cap, so there the boxes keep their veto.
        if faces.isEmpty, keep >= PageMetrics.cropCap - 1e-9,
           !RuleSwitches.isDisabled("template.sceneryMaySpanTheSlot"),
           let bounds = TemplateFrame.union(band) {
            let pad = PageMetrics.facePadding
            let width = min(1, bounds.x + bounds.width + pad) - max(0, bounds.x - pad)
            let height = min(1, bounds.y + bounds.height + pad) - max(0, bounds.y - pad)
            if width > keepWidth + 1e-6 || height > keepHeight + 1e-6 { band = [] }
        }
        if !band.isEmpty {
            let pad = PageMetrics.facePadding
            let x0 = max(0, (band.map(\.x).min() ?? 0) - pad)
            let y0 = max(0, (band.map(\.y).min() ?? 0) - pad)
            let x1 = min(1, (band.map { $0.x + $0.width }.max() ?? 1) + pad)
            let y1 = min(1, (band.map { $0.y + $0.height }.max() ?? 1) + pad)
            let bounds = NormalizedRect(
                x: x0, y: y0, width: x1 - x0, height: y1 - y0
            )
            subjectBounds = bounds
            centerX = bounds.x + bounds.width / 2
            centerY = bounds.y + bounds.height / 2
        }

        var x = min(max(0, centerX - keepWidth / 2), 1 - keepWidth)
        var y = min(max(0, centerY - keepHeight / 2), 1 - keepHeight)
        if let bounds = subjectBounds {
            // A band wider or taller than the window cannot be kept whole.
            guard bounds.width <= keepWidth + 1e-6,
                  bounds.height <= keepHeight + 1e-6 else { return nil }
            x = min(max(min(x, bounds.x), bounds.x + bounds.width - keepWidth),
                    1 - keepWidth)
            y = min(max(min(y, bounds.y), bounds.y + bounds.height - keepHeight),
                    1 - keepHeight)
            x = max(0, x)
            y = max(0, y)
            for box in band {
                if box.x < x - 1e-6 || box.y < y - 1e-6
                    || box.x + box.width > x + keepWidth + 1e-6
                    || box.y + box.height > y + keepHeight + 1e-6 {
                    return nil
                }
            }
        }
        // Measured in window units, the fraction of the drawn picture between a
        // face and the nearest cut, so that it compares across shapes.
        var faceMargin = 1.0
        for face in faces {
            faceMargin = min(
                faceMargin,
                (face.x - x) / max(1e-9, keepWidth),
                (y + keepHeight - face.y - face.height) / max(1e-9, keepHeight),
                (face.y - y) / max(1e-9, keepHeight),
                (x + keepWidth - face.x - face.width) / max(1e-9, keepWidth)
            )
        }
        return Window(
            rect: NormalizedRect(
                x: x, y: y, width: keepWidth, height: keepHeight
            ),
            keep: keep,
            faceMargin: max(0, faceMargin)
        )
    }
}

// MARK: - The grammar

/// Which silhouette a solved page came out as. A report of where the block
/// landed, never a choice. A collage is capped at the stage's height, so it
/// comes out as `card`; the other values remain reachable arithmetic and are
/// what a persisted index may decode into.
public enum PlateStyle: String, Codable, Hashable, Sendable, CaseIterable {
    /// Photographs touch all four page edges.
    case bleed
    /// Plate above; the header sits on flat colour.
    case head
    /// Plate below; the caption sits on flat colour.
    case foot
    /// Plate above and below: two prints on a mount.
    case card

}

public enum RowAlignment: String, Codable, Hashable, Sendable {
    case leading, trailing, center
}

/// One row of a template: its columns (each a stack of 1..k frame indices), how
/// wide it runs, and which way it is pushed when it is narrower than the block.
public struct TemplateRow: Hashable, Sendable {
    public let columns: [[Int]]
    public let widthFraction: Double
    public let alignment: RowAlignment
}

/// A named composition: its rows. A template describes a shape, and the page
/// decides where it sits.
public struct PageTemplate: Hashable, Sendable {
    public let name: String
    public let spec: String
    public let rows: [TemplateRow]
    public let frameCount: Int
    public let hasRail: Bool

    /// `"1|2 / 1"` → rows. `r78L` on a row makes it 78% of the block width,
    /// left-aligned, so the plate runs beside it as a rail.
    ///
    ///     1 / 1|1        a full-width lead, then two side by side
    ///     1|2 / 2|1      big + two stacked, then two stacked + big
    ///     1 / 1r78R      full width, then a 78%-wide row pushed right
    public init(_ name: String, _ spec: String) {
        self.name = name
        self.spec = spec
        var rows: [TemplateRow] = []
        var next = 0
        for rawRow in spec.split(separator: "/") {
            var body = rawRow.trimmingCharacters(in: .whitespaces)
            var widthFraction = 1.0
            var alignment = RowAlignment.leading
            if let marker = body.firstIndex(of: "r") {
                let tag = String(body[body.index(after: marker)...])
                body = String(body[body.startIndex..<marker])
                let percent = Double(tag.dropLast()) ?? 100
                widthFraction = percent / 100
                switch tag.last {
                case "R": alignment = .trailing
                case "C": alignment = .center
                default: alignment = .leading
                }
            }
            var columns: [[Int]] = []
            for rawColumn in body.trimmingCharacters(in: .whitespaces).split(separator: "|") {
                let depth = Int(rawColumn.trimmingCharacters(in: .whitespaces)) ?? 1
                columns.append(Array(next..<(next + depth)))
                next += depth
            }
            rows.append(TemplateRow(
                columns: columns,
                widthFraction: widthFraction,
                alignment: alignment
            ))
        }
        self.rows = rows
        self.frameCount = next
        self.hasRail = rows.contains { $0.widthFraction < 0.999 }
    }

    /// The plate left and right of the block. Cards side by side stand inside
    /// the margin the text and buttons keep, as far from the glass as from each
    /// other: a round corner touching the glass looks like a mistake.
    public var margin: Double {
        guard rows.contains(where: { $0.columns.count > 1 }),
              !RuleSwitches.isDisabled("template.cardsKeepTheMargin")
        else { return 0 }
        return PageMetrics.seam
    }
}

// MARK: - What a solved page is

/// One template, solved for one set of photographs, in page points.
public struct TemplateEvaluation: Hashable, Sendable {
    public let template: PageTemplate
    public let plate: PlateStyle
    /// Where each photograph is drawn, page coordinates, origin top-left.
    public let rects: [PageRect]
    /// The source window each photograph is drawn through.
    public let crops: [NormalizedRect]
    public let keep: Double
    public let head: Double
    public let foot: Double
    /// Share of the page that is photograph.
    public let fill: Double
    /// Area-weighted mean alpha of both shipping scrims over the photographs.
    public let shade: Double

    /// What the page looks like from a distance, not what it is called: where
    /// the biggest photograph sits, whether it spans the page, and the plate's
    /// silhouette. Mirror images share one.
    public var silhouette: String {
        var biggest = 0
        for index in rects.indices
        where rects[index].area > rects[biggest].area { biggest = index }
        let rect = rects[biggest]
        let center = (rect.y + rect.height / 2) / PageMetrics.height
        let third = center < 0.38 ? "top" : (center > 0.62 ? "foot" : "mid")
        let span = rect.width > PageMetrics.width * 0.72 ? "wide" : "part"
        return "\(third)-\(span)-\(plate.rawValue)"
    }
}

/// How round each of a slot's four corners is, as a fraction of the page's
/// width, so the phone and the off-device renderer agree at any size.
///
/// A page corner is always square: a radius there would notch the corner and
/// show plate through it. Hence four values and not one.
public struct SlotCorners: Codable, Hashable, Sendable {
    public var topLeading: Double
    public var topTrailing: Double
    public var bottomLeading: Double
    public var bottomTrailing: Double

    public init(
        topLeading: Double,
        topTrailing: Double,
        bottomLeading: Double,
        bottomTrailing: Double
    ) {
        self.topLeading = topLeading
        self.topTrailing = topTrailing
        self.bottomLeading = bottomLeading
        self.bottomTrailing = bottomTrailing
    }

    public static let square = SlotCorners(
        topLeading: 0, topTrailing: 0, bottomLeading: 0, bottomTrailing: 0
    )

    /// The corners one slot wears on a page of `width` x `height` points: a
    /// corner is rounded unless both edges meeting there are the page's own.
    public static func of(
        _ rect: PageRect,
        pageWidth: Double = PageMetrics.width,
        pageHeight: Double = PageMetrics.height
    ) -> SlotCorners {
        guard !RuleSwitches.isDisabled("template.roundedSlots") else {
            return .square
        }
        let radius = PageMetrics.cornerRadius(
            shortSide: min(rect.width, rect.height)
        ) / max(.leastNonzeroMagnitude, pageWidth)
        let tolerance = 0.5
        let onLeft = rect.x <= tolerance
        let onRight = rect.x + rect.width >= pageWidth - tolerance
        let onTop = rect.y <= tolerance
        let onBottom = rect.y + rect.height >= pageHeight - tolerance
        return SlotCorners(
            topLeading: onTop && onLeft ? 0 : radius,
            topTrailing: onTop && onRight ? 0 : radius,
            bottomLeading: onBottom && onLeft ? 0 : radius,
            bottomTrailing: onBottom && onRight ? 0 : radius
        )
    }
}

public struct PageRect: Hashable, Sendable {
    public let x: Double
    public let y: Double
    public let width: Double
    public let height: Double
    public var area: Double { width * height }

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    /// The same rectangle as a fraction of the page, which is what a view that
    /// does no geometry needs.
    public var normalized: NormalizedRect {
        NormalizedRect(
            x: x / PageMetrics.width, y: y / PageMetrics.height,
            width: width / PageMetrics.width, height: height / PageMetrics.height
        )
    }
}

// MARK: - The solver

public enum TemplateSolver {

    /// Lay `rows` into a `blockWidth` x `blockHeight` block at equal keep.
    ///
    /// For a row of available width `Wr`, a column stacking `k` frames whose
    /// reciprocal-aspect sum is `K`:
    ///     w = (Hr − (k − 1)g) · s / K
    ///     Σ w + (C − 1)g = Wr    →    Hr(s)
    /// Total height is monotone decreasing in `s`, so one bisection finds the
    /// `s` that makes the block exactly as tall as it must be.
    static func solve(
        rows: [TemplateRow],
        aspects: [Double],
        blockWidth: Double,
        blockHeight: Double,
        seam: Double = PageMetrics.seam
    ) -> (rects: [PageRect], scale: Double)? {
        func columnK(_ column: [Int]) -> Double {
            column.reduce(0) { $0 + 1 / aspects[$1] }
        }
        func rowHeight(_ row: TemplateRow, _ s: Double) -> Double {
            let available = row.widthFraction * blockWidth
            let count = Double(row.columns.count)
            let stackSlack = row.columns.reduce(0) {
                $0 + Double($1.count - 1) * seam / columnK($1)
            }
            let numerator = available - (count - 1) * seam + s * stackSlack
            let denominator = s * row.columns.reduce(0) { $0 + 1 / columnK($1) }
            return numerator / denominator
        }
        func total(_ s: Double) -> Double {
            rows.reduce(0) { $0 + rowHeight($1, s) }
                + Double(rows.count - 1) * seam
        }

        var low = 1e-4
        var high = 60.0
        guard total(high) <= blockHeight, total(low) >= blockHeight else {
            return nil
        }
        for _ in 0..<96 {
            let mid = (low + high) / 2
            if total(mid) > blockHeight { low = mid } else { high = mid }
        }
        let scale = (low + high) / 2

        var rects = [PageRect](
            repeating: PageRect(x: 0, y: 0, width: 0, height: 0),
            count: aspects.count
        )
        var y = 0.0
        for row in rows {
            let height = rowHeight(row, scale)
            let available = row.widthFraction * blockWidth
            var x: Double
            switch row.alignment {
            case .leading: x = 0
            case .trailing: x = blockWidth - available
            case .center: x = (blockWidth - available) / 2
            }
            for column in row.columns {
                let width = (height - Double(column.count - 1) * seam)
                    * scale / columnK(column)
                var cellY = y
                for index in column {
                    let cellHeight = width / (scale * aspects[index])
                    rects[index] = PageRect(
                        x: x, y: cellY, width: width, height: cellHeight
                    )
                    cellY += cellHeight + seam
                }
                x += width + seam
            }
            y += height + seam
        }
        return (rects, scale)
    }

    /// The block height this structure needs at scale `s`, on a block of this
    /// width. `nil` when the structure cannot be built at that scale at all.
    static func blockHeight(
        rows: [TemplateRow], aspects: [Double], scale: Double,
        blockWidth: Double = PageMetrics.width,
        seam: Double = PageMetrics.seam
    ) -> Double? {
        func columnK(_ column: [Int]) -> Double {
            column.reduce(0) { $0 + 1 / aspects[$1] }
        }
        var total = 0.0
        for row in rows {
            let available = row.widthFraction * blockWidth
            let count = Double(row.columns.count)
            let denominator = scale * row.columns.reduce(0) { $0 + 1 / columnK($1) }
            guard denominator > 0 else { return nil }
            let numerator = available - (count - 1) * seam
                + scale * row.columns.reduce(0) {
                    $0 + Double($1.count - 1) * seam / columnK($1)
                }
            guard numerator > 0 else { return nil }
            total += numerator / denominator
        }
        return total + Double(rows.count - 1) * seam
    }

    /// Everything that makes a composition drawable, in one place. Rectangles
    /// arrive in block coordinates and are shifted onto the page here, because
    /// every remaining test (the scrims, the seams) is about where a
    /// photograph sits on the page.
    static func legal(
        rects: [PageRect], scale: Double, frames: [TemplateFrame],
        head: Double, foot: Double, margin: Double = 0
    ) -> (rects: [PageRect], crops: [NormalizedRect], keep: Double)? {
        let keep = min(scale, 1 / scale)
        guard keep >= PageMetrics.cropCap - 1e-9 else { return nil }
        let placed = rects.map {
            PageRect(
                x: $0.x + margin, y: $0.y + head,
                width: $0.width, height: $0.height
            )
        }
        var crops: [NormalizedRect] = []
        crops.reserveCapacity(placed.count)
        for (index, rect) in placed.enumerated() {
            guard rect.width >= PageMetrics.minimumCellWidth - 1e-6 else { return nil }
            // Panoramas are exempt from the height floor: a very wide frame is
            // short because that is its shape.
            if frames[index].aspect < PageMetrics.panorama,
               rect.height < PageMetrics.minimumCellHeight - 1e-6 { return nil }
            guard rect.area >= PageMetrics.minimumCellArea - 1e-6 else { return nil }
            guard PageMetrics.topShade(y: rect.y, height: rect.height)
                <= PageMetrics.shadeCeiling + 1e-9 else { return nil }
            guard let window = TemplateCropSolver.window(
                frame: frames[index], slotAspect: rect.width / rect.height
            ) else { return nil }
            crops.append(window.rect)
        }
        guard !crossesBannedSeam(
            placed, blockBottom: PageMetrics.height - foot
        ) else { return nil }
        return (placed, crops, keep)
    }

    /// The two seam exclusions, which keep seams out from under the caption.
    private static func crossesBannedSeam(
        _ rects: [PageRect], blockBottom: Double
    ) -> Bool {
        if blockBottom > PageMetrics.noHorizontalSeamBelow + 1e-6 {
            // A horizontal seam is some frame's bottom edge that is not the
            // bottom of the block.
            for rect in rects {
                let bottom = rect.y + rect.height
                if bottom > PageMetrics.noHorizontalSeamBelow,
                   bottom < blockBottom - 1e-6 { return true }
            }
        }
        if blockBottom > PageMetrics.captionGuardY + 1e-6 {
            for rect in rects {
                let right = rect.x + rect.width
                if rect.y < blockBottom - 1e-6,
                   rect.y + rect.height > PageMetrics.captionGuardY + 1e-6,
                   right > 1e-6, right < PageMetrics.captionGuardX - 1e-6 {
                    return true
                }
            }
        }
        return false
    }

    /// Solves the template at the least crop that still covers enough of the
    /// page, and centres it. `nil` when these photographs cannot wear it.
    ///
    /// The one free number is the block's height. A collage's cells have a
    /// fixed width, so a taller block means narrower windows and a deeper
    /// crop, and the crop solver then refuses frames with a face near an edge.
    /// So the block is the shortest that reaches `SoloClipPage.fillFloor()`,
    /// found by bisection, or the tallest allowed when none does.
    public static func evaluate(
        _ template: PageTemplate, frames: [TemplateFrame]
    ) -> TemplateEvaluation? {
        guard frames.count == template.frameCount, !frames.isEmpty else { return nil }
        let aspects = frames.map(\.aspect)
        let margin = template.margin
        let width = PageMetrics.width - 2 * margin
        guard let shortest = blockHeight(
                rows: template.rows, aspects: aspects,
                scale: 1 / PageMetrics.cropCap, blockWidth: width
              ),
              let tallest = blockHeight(
                rows: template.rows, aspects: aspects,
                scale: PageMetrics.cropCap, blockWidth: width
              ) else { return nil }
        let stage = PageMetrics.stageHeight
        guard shortest <= stage + 1e-6 else { return nil }
        let ceiling = min(tallest, max(stage, shortest))
        // The page a block of this width is measured against: the same page,
        // smaller. The margin is not the photographs' to cover, and counted
        // against them it would be paid for in height, which is a deeper crop.
        let page = PageMetrics.width * PageMetrics.height
            * (width / PageMetrics.width) * (width / PageMetrics.width)
        /// How much of the page the photographs cover at this block height.
        func coverage(_ height: Double) -> Double {
            guard let solved = solve(
                rows: template.rows, aspects: aspects,
                blockWidth: width, blockHeight: height
            ) else { return 0 }
            return solved.rects.reduce(0) { $0 + $1.area } / page
        }
        let floor = SoloClipPage.fillFloor()
        var block = ceiling
        if coverage(ceiling) >= floor - 1e-9, shortest < ceiling {
            var low = shortest
            var high = ceiling
            for _ in 0..<32 {
                let mid = (low + high) / 2
                if coverage(mid) >= floor - 1e-9 { high = mid } else { low = mid }
            }
            block = high
        }
        let head = PageMetrics.blockTop(
            blockHeight: block, pageHeight: PageMetrics.height
        )
        let foot = PageMetrics.height - head - block
        guard let solved = solve(
            rows: template.rows, aspects: aspects,
            blockWidth: width,
            blockHeight: block
        ) else { return nil }
        guard let checked = legal(
            rects: solved.rects, scale: solved.scale, frames: frames,
            head: head, foot: foot, margin: margin
        ) else { return nil }
        if template.hasRail {
            // A rail is the plate beside a narrow row, measured on that row.
            let narrowest = template.rows
                .filter { $0.widthFraction < 0.999 }
                .map { (1 - $0.widthFraction) * PageMetrics.width }
                .min() ?? .infinity
            if narrowest < PageMetrics.minimumRail - 1e-6 { return nil }
        }
        let area = checked.rects.reduce(0) { $0 + $1.area }
        var shadeTotal = 0.0
        var shadeWeight = 0.0
        for rect in checked.rects {
            shadeTotal += PageMetrics.frameShade(y: rect.y, height: rect.height)
                * rect.area
            shadeWeight += rect.area
        }
        return TemplateEvaluation(
            template: template,
            plate: head <= 1e-6
                ? (foot <= 1e-6 ? .bleed : .head)
                : (foot <= 1e-6 ? .foot : .card),
            rects: checked.rects,
            crops: checked.crops,
            keep: checked.keep,
            head: head,
            foot: foot,
            fill: area / page,
            shade: shadeTotal / max(1e-6, shadeWeight)
        )
    }
}

// MARK: - Which photograph gets which slot

/// Which photograph gets which slot. Frames arrive in capture order, which
/// says nothing about which deserves the biggest, brightest slot, so the
/// assignment is chosen to maximise
///
///     sum over slots of (1 + subjectValue) · area · (1 − shade)
///
/// where `shade` is the scrim over the subject's band, or over the whole slot
/// when there is no subject. The `1 +` makes every photograph count, so
/// shrinking the page to give a subject a better slot cannot win.
///
/// Frames sharing a `momentKey` keep their relative order, because they tell
/// one story; the rest are free.
public enum SlotAssignment {

    /// The weight of face margin in the objective: small enough that it only
    /// orders ties, far below the smallest step a subject decision can make.
    static let faceFitTiebreak: Double = 0.02

    /// The heaviest mean scrim over any of the frame's subject boxes, carried
    /// through the crop window into the slot, or over the whole slot when the
    /// frame has none. A box the crop cut away does not count.
    static func subjectShade(
        frame: TemplateFrame, slot: PageRect, crop: NormalizedRect
    ) -> Double {
        let boxes = frame.subjectRects
        guard !boxes.isEmpty else {
            return PageMetrics.frameShade(y: slot.y, height: slot.height)
        }
        var worst: Double?
        for box in boxes {
            let top = (box.y - crop.y) / max(1e-9, crop.height)
            let bottom = (box.y + box.height - crop.y) / max(1e-9, crop.height)
            let visibleTop = min(1, max(0, top))
            let visibleBottom = min(1, max(0, bottom))
            guard visibleBottom > visibleTop else { continue }
            let y = slot.y + visibleTop * slot.height
            let height = (visibleBottom - visibleTop) * slot.height
            let shade = PageMetrics.frameShade(y: y, height: max(1e-6, height))
            worst = max(worst ?? 0, shade)
        }
        return worst
            ?? PageMetrics.frameShade(y: slot.y, height: slot.height)
    }

    /// One (slot, frame) pairing priced. `nil` when the crop solver refuses the
    /// frame in that slot at all, which is the same refusal `legal` makes and
    /// is what keeps a permutation from proposing a page that cannot be drawn.
    static func pairing(
        frame: TemplateFrame, slot: PageRect
    ) -> (value: Double, shade: Double, faceMargin: Double)? {
        guard let window = TemplateCropSolver.window(
            frame: frame, slotAspect: slot.width / max(1e-9, slot.height)
        ) else { return nil }
        let shade = subjectShade(frame: frame, slot: slot, crop: window.rect)
        return (
            value: (1 + frame.subjectValue) * slot.area * (1 - shade),
            shade: shade,
            faceMargin: window.faceMargin
        )
    }

    /// The value of a whole assignment on one solved page. `order[s]` is the
    /// index of the frame drawn in slot `s`.
    static func value(
        rects: [PageRect], frames: [TemplateFrame], order: [Int]
    ) -> Double? {
        var total = 0.0
        for slot in rects.indices {
            guard order.indices.contains(slot),
                  frames.indices.contains(order[slot]),
                  let priced = pairing(
                    frame: frames[order[slot]], slot: rects[slot]
                  ) else { return nil }
            total += priced.value
            total += faceFitTiebreak * priced.faceMargin * rects[slot].area
        }
        return total
    }

    /// The assignment: `order[s]` is the frame drawn in slot `s`; `nil` when
    /// capture order is already best. Exact, by dynamic programming over the
    /// set of frames placed, because a greedy sort cannot honour moment order
    /// or a crop refusal.
    static func order(
        rects: [PageRect],
        frames: [TemplateFrame],
        groups: [String?],
        enforceCeiling: Bool
    ) -> [Int]? {
        let n = frames.count
        guard n > 1, rects.count == n, n <= 12 else { return nil }
        // Priced once: the DP asks for each pair at most once per state.
        var pairValue = [Double](repeating: 0, count: n * n)
        var allowed = [Bool](repeating: false, count: n * n)
        for slot in 0..<n {
            for frame in 0..<n {
                guard let priced = pairing(
                    frame: frames[frame], slot: rects[slot]
                ) else { continue }
                if enforceCeiling, frames[frame].bearsSubject,
                   priced.shade > PageMetrics.subjectShadeCeiling + 1e-9 {
                    continue
                }
                allowed[slot * n + frame] = true
                pairValue[slot * n + frame] = priced.value
                    + faceFitTiebreak * priced.faceMargin * rects[slot].area
            }
        }
        // A frame may be placed only after every earlier frame of its moment.
        // A `nil` key ties nothing together.
        var predecessor = [Int](repeating: 0, count: n)
        for frame in 0..<n {
            guard let key = groups.indices.contains(frame) ? groups[frame] : nil
            else { continue }
            var mask = 0
            for earlier in 0..<frame where groups[earlier] == key {
                mask |= 1 << earlier
            }
            predecessor[frame] = mask
        }
        let full = (1 << n) - 1
        var best = [Double](repeating: -.infinity, count: full + 1)
        var choice = [Int](repeating: -1, count: full + 1)
        best[0] = 0
        for mask in 0...full where best[mask] > -.infinity {
            let slot = mask.nonzeroBitCount
            guard slot < n else { continue }
            for frame in 0..<n where mask & (1 << frame) == 0 {
                guard allowed[slot * n + frame],
                      predecessor[frame] & ~mask == 0 else { continue }
                let next = mask | (1 << frame)
                let value = best[mask] + pairValue[slot * n + frame]
                // Ties go to capture order, so the feed does not churn.
                if value > best[next] + 1e-12
                    || (value > best[next] - 1e-12 && choice[next] > frame) {
                    best[next] = value
                    choice[next] = frame
                }
            }
        }
        guard best[full] > -.infinity else { return nil }
        var order = [Int](repeating: 0, count: n)
        var mask = full
        while mask != 0 {
            let frame = choice[mask]
            guard frame >= 0 else { return nil }
            order[mask.nonzeroBitCount - 1] = frame
            mask &= ~(1 << frame)
        }
        return order
    }

    /// The page re-slotted, with the frame in each slot, or `nil` when capture
    /// order wins. The template is solved again with the frames in their new
    /// slots, since a slot's size depends on its frame's aspect, and the new
    /// page must score higher on its own geometry.
    public static func place(
        _ evaluation: TemplateEvaluation,
        frames: [TemplateFrame],
        groups: [String?]
    ) -> (evaluation: TemplateEvaluation, order: [Int])? {
        let n = frames.count
        guard n > 1, evaluation.rects.count == n else { return nil }
        // Nothing to decide when every photograph brings the same subject.
        let values = frames.map(\.subjectValue)
        guard let low = values.min(), let high = values.max(),
              high - low > 1e-9 else { return nil }
        guard let identity = value(
            rects: evaluation.rects, frames: frames,
            order: Array(0..<n)
        ) else { return nil }
        // The ceiling first, as a constraint; then, only if no arrangement can
        // satisfy it, as the preference the objective already contains.
        let proposal = order(
            rects: evaluation.rects, frames: frames,
            groups: groups, enforceCeiling: true
        ) ?? order(
            rects: evaluation.rects, frames: frames,
            groups: groups, enforceCeiling: false
        )
        guard let proposal, proposal != Array(0..<n) else { return nil }
        let permuted = proposal.map { frames[$0] }
        guard let resolved = TemplateSolver.evaluate(
            evaluation.template, frames: permuted
        ), let gained = value(
            rects: resolved.rects, frames: permuted,
            order: Array(0..<n)
        ) else { return nil }
        // The gain must exceed the margin tiebreak's own scale over the page's
        // ink; smaller differences are noise, and swapping on them churns the
        // feed.
        let ink = evaluation.rects.reduce(0) { $0 + $1.area }
        guard gained > identity + faceFitTiebreak * ink else { return nil }
        return (resolved, proposal)
    }
}

// MARK: - The library

public enum PageTemplateLibrary {

    /// The shipped vocabulary: two collages. The default presentation of a
    /// multi-frame page is the packer's full-width stack (`PageShape.band` and
    /// `.stack`), and a collage has to earn its page.
    ///
    ///   PAIR-2   two portraits side by side, the only way two of them share a
    ///            page, since stacked at full width they do not fit
    ///   QUAD-4   four portraits, 2x2
    ///
    /// Every cell is the same size by construction, and `candidates` refuses
    /// the page when the real photographs pull them apart. More than four
    /// photographs on a phone screen is a contact sheet, a narrow row is dead
    /// space, and unequal tiles do not read as a composition.
    public static let all: [PageTemplate] = [
        PageTemplate("PAIR-2", "1|1"),
        PageTemplate("QUAD-4", "1|1 / 1|1"),
    ]

    /// Proposed shapes, not shipped: the pipeline does not read this array.
    /// `replay-pagelab --proposals` draws them on real frames. A change to
    /// `all` changes how the feed looks, so judge the renders first.
    ///
    /// PLINTH-1 is a single photograph on a mount, a middle shape between a
    /// full page and no post; the frame keeps its full width and aspect, so a
    /// clip in it could still play. LEDGE-2 and PLINTH-2 are two-frame shapes
    /// with a rail.
    public static let proposals: [PageTemplate] = [
        PageTemplate("PLINTH-1", "1"),
        PageTemplate("LEDGE-2", "1r78R / 1"),
        PageTemplate("PLINTH-2", "1 / 1r70C"),
    ]

    static let byFrameCount: [Int: [PageTemplate]] = {
        var out: [Int: [PageTemplate]] = [:]
        for template in all { out[template.frameCount, default: []].append(template) }
        return out
    }()

    /// Whether a collage of these aspects composes: cells that match and a page
    /// that is not short of picture. Pure, so the packer can ask before it
    /// plans a collage page.
    public static func collageComposes(aspects: [Double]) -> Bool {
        guard let template = byFrameCount[aspects.count]?.first else { return false }
        guard let solved = TemplateSolver.evaluate(
            template, frames: aspects.map { TemplateFrame(aspect: $0) }
        ) else { return false }
        return balanced(solved)
    }

    /// The two tests of a solved collage. Equal cells: equal keep gives each
    /// slot the aspect `s · a_j`, so frames of different shapes get different
    /// widths. Enough picture: a column draws a photograph at half width, so
    /// the page must cover at least `SoloClipPage.fillFloor()`. A refused set
    /// falls back to full-width pages.
    static func balanced(_ evaluation: TemplateEvaluation) -> Bool {
        let areas = evaluation.rects.map(\.area)
        guard let widest = areas.max(), let narrowest = areas.min(),
              narrowest > 0, widest / narrowest < cellBalance else { return false }
        return evaluation.fill >= SoloClipPage.fillFloor() - 1e-9
    }

    /// The largest cell's area over the smallest must stay under this.
    static let cellBalance: Double = 1.10

    /// Every template of the right arity that these photographs can fill and
    /// that passes `balanced`, de-duplicated by geometry. A set that does not
    /// compose is not a candidate at all, so the page splits.
    public static func candidates(_ frames: [TemplateFrame]) -> [TemplateEvaluation] {
        var out: [TemplateEvaluation] = []
        var seen: Set<String> = []
        for template in byFrameCount[frames.count] ?? [] {
            guard let evaluation = TemplateSolver.evaluate(template, frames: frames)
            else { continue }
            guard balanced(evaluation) else { continue }
            let key = evaluation.rects.map {
                "\($0.x.rounded(.toNearestOrEven)),\($0.y.rounded(.toNearestOrEven)),"
                    + "\($0.width.rounded(.toNearestOrEven)),"
                    + "\($0.height.rounded(.toNearestOrEven))"
            }.joined(separator: ";")
            if seen.insert(key).inserted { out.append(evaluation) }
        }
        return out
    }

    /// Whether these photographs are alike enough that equality is the
    /// composition, by mean pairwise chromaticity distance. A structural
    /// luminance measure did not separate alike sets from unlike ones. Unknown
    /// colour is not a typology.
    public static func isTypology(_ frames: [TemplateFrame]) -> Bool {
        let values = frames.compactMap(\.chromaticity)
        guard values.count == frames.count, values.count > 1 else { return false }
        var total = 0.0
        var pairs = 0.0
        for i in 0..<values.count {
            for j in (i + 1)..<values.count {
                var sum = 0.0
                for channel in 0..<3 {
                    let delta = values[i][channel] - values[j][channel]
                    sum += delta * delta
                }
                total += sum.squareRoot()
                pairs += 1
            }
        }
        return total / max(1, pairs) < PageMetrics.typologyThreshold
    }

    /// How good a page is, before anti-repetition: the share covered (`fill`),
    /// a bonus for cropping less (`keep`), a penalty for photograph under the
    /// scrims (`shade`), and a small typology bonus.
    ///
    /// With one template per arity there is never more than one candidate to
    /// order; the score matters once a second exists.
    public static func score(
        _ evaluation: TemplateEvaluation, typology: Bool
    ) -> Double {
        evaluation.fill
            + 0.35 * (evaluation.keep - PageMetrics.cropCap)
            - 1.10 * evaluation.shade
            + (typology ? 0.06 : 0)
    }

    /// Picks a template from the frames' aspects, crop hints and colour and the
    /// template before. Nothing is sampled, so a post always looks the same.
    ///
    /// The only anti-repetition is a small penalty for the template that drew
    /// the page just before, enough to order a near tie. Consistent layouts
    /// are wanted; the variety comes from the photographs.
    public static func choose(
        frames: [TemplateFrame],
        previousTemplate: String?
    ) -> TemplateEvaluation? {
        let candidates = candidates(frames)
        guard !candidates.isEmpty else { return nil }
        let typology = isTypology(frames)
        var scored: [(score: Double, name: String, evaluation: TemplateEvaluation)] = []
        for evaluation in candidates {
            var value = score(evaluation, typology: typology)
            if previousTemplate == evaluation.template.name { value -= 0.05 }
            scored.append((value, evaluation.template.name, evaluation))
        }
        // argmax, ties broken by template name, so a post always looks the same.
        scored.sort {
            $0.score != $1.score ? $0.score > $1.score : $0.name < $1.name
        }
        return scored[0].evaluation
    }

    /// The page sizes to cut into when nothing composes: two or three parts,
    /// each a single photograph or a composable set, fewest parts first, then
    /// the largest smallest part, order preserved. One per page when even that
    /// fails.
    public static func split(_ frames: [TemplateFrame]) -> [Int] {
        let count = frames.count
        guard count > 1 else { return [count] }

        func composable(_ range: Range<Int>) -> Bool {
            range.count == 1 || !candidates(Array(frames[range])).isEmpty
        }
        var best: (parts: Int, smallest: Int, sizes: [Int])?
        for parts in 2...3 {
            var partitions: [[Int]] = []
            func walk(_ start: Int, _ taken: [Int]) {
                if taken.count == parts - 1 {
                    if count - start >= 1 { partitions.append(taken + [count - start]) }
                    return
                }
                let remaining = parts - taken.count - 1
                guard count - start - remaining >= 1 else { return }
                for size in 1...(count - start - remaining) {
                    walk(start + size, taken + [size])
                }
            }
            walk(0, [])
            for sizes in partitions {
                var start = 0
                var allComposable = true
                for size in sizes {
                    if !composable(start..<(start + size)) {
                        allComposable = false
                        break
                    }
                    start += size
                }
                guard allComposable else { continue }
                let candidate = (parts, -(sizes.min() ?? 0), sizes)
                if best == nil || isBetterSplit(candidate, than: best!) {
                    best = candidate
                }
            }
            if best != nil { break }
        }
        return best?.sizes ?? Array(repeating: 1, count: count)
    }

    private static func isBetterSplit(
        _ a: (parts: Int, smallest: Int, sizes: [Int]),
        than b: (parts: Int, smallest: Int, sizes: [Int])
    ) -> Bool {
        if a.parts != b.parts { return a.parts < b.parts }
        if a.smallest != b.smallest { return a.smallest < b.smallest }
        for (left, right) in zip(a.sizes, b.sizes) where left != right {
            return left < right
        }
        return a.sizes.count < b.sizes.count
    }
}

// MARK: - The feed's ledger

/// What one page ends up being drawn as. Attached to `PlannedPage` by the feed
/// composer; `nil` there means "draw this page the way the app drew it before",
/// which is what a page no template can hold falls back to.
public struct PageComposition: Hashable, Sendable {
    public let templateName: String
    public let plateStyle: PlateStyle
    public let plateColor: PlateColor
    /// Where each photograph goes, as a fraction of the page, origin top-left.
    public let rects: [NormalizedRect]
    /// The source window each photograph is drawn through, origin top-left.
    public let crops: [NormalizedRect]
    /// How round each slot's corners are, as a fraction of the page's width;
    /// empty on an old persisted composition, which draws square.
    public let corners: [SlotCorners]
    public let fill: Double
    public let keep: Double
    public let silhouette: String

    public init(
        templateName: String,
        plateStyle: PlateStyle,
        plateColor: PlateColor,
        rects: [NormalizedRect],
        crops: [NormalizedRect],
        corners: [SlotCorners] = [],
        fill: Double,
        keep: Double,
        silhouette: String
    ) {
        self.templateName = templateName
        self.plateStyle = plateStyle
        self.plateColor = plateColor
        self.rects = rects
        self.crops = crops
        self.corners = corners
        self.fill = fill
        self.keep = keep
        self.silhouette = silhouette
    }

    /// The corners of one slot, or square when not recorded. Do not re-derive
    /// them from the rectangle.
    public func corners(at index: Int) -> SlotCorners {
        corners.indices.contains(index) ? corners[index] : .square
    }

    /// The drawn size of one photograph in points on a page of this size. A
    /// slot is filled by drawing the whole photograph at `slot / crop`, which
    /// stretches it if the page's proportions differ from the solved ones, so
    /// compositions are re-fitted first (`fitted(toPageAspect:frames:)`).
    /// `anisotropy` asserts the result.
    public func drawnSize(
        at index: Int, pageWidth: Double, pageHeight: Double
    ) -> (width: Double, height: Double)? {
        guard rects.indices.contains(index) else { return nil }
        let rect = rects[index]
        let crop = crops.indices.contains(index) ? crops[index] : .full
        return (
            rect.width * pageWidth / max(1e-9, crop.width),
            rect.height * pageHeight / max(1e-9, crop.height)
        )
    }

    /// How far the two axis scales differ, as the excess over 1: 0 is honest.
    public func anisotropy(
        at index: Int, frameAspect: Double,
        pageWidth: Double, pageHeight: Double
    ) -> Double? {
        guard let drawn = drawnSize(
            at: index, pageWidth: pageWidth, pageHeight: pageHeight
        ) else { return nil }
        let drawnAspect = drawn.width / max(1e-9, drawn.height)
        let ratio = drawnAspect / max(1e-9, frameAspect)
        return max(ratio, 1 / max(1e-9, ratio)) - 1
    }

    /// This composition on a page of another shape, without stretching.
    /// Scaling a page to other proportions would squash every slot. In order:
    ///
    ///  * re-crop: the slot keeps its rectangle and the window is solved again
    ///    for its aspect on this page, keeping faces whole and the crop cap;
    ///  * otherwise the same window is drawn aspect-fit inside the slot and the
    ///    plate takes the slack.
    ///
    /// Within `PageShape.pageAspectEpsilon` of the reference this is `self`.
    public func fitted(
        toPageAspect pageAspect: Double, frames: [TemplateFrame]
    ) -> PageComposition {
        let ratio = pageAspect / max(1e-9, PageShape.referencePageAspect)
        guard abs(ratio - 1) > PageShape.pageAspectEpsilon,
              frames.count == rects.count else { return self }
        // Only proportions matter, so the reference width is kept and the
        // height moves.
        let pageWidth = PageMetrics.width
        let pageHeight = PageMetrics.width / max(1e-9, pageAspect)
        var newRects = rects
        var newCrops = crops
        while newCrops.count < newRects.count { newCrops.append(.full) }
        for index in rects.indices {
            let rect = rects[index]
            let slotAspect = (rect.width * pageWidth)
                / max(1e-9, rect.height * pageHeight)
            if let window = TemplateCropSolver.window(
                frame: frames[index], slotAspect: slotAspect
            ) {
                newCrops[index] = window.rect
                continue
            }
            // Shrink the slot to the window's shape, centred on both axes like
            // every block, so the photograph is drawn at one scale.
            let crop = crops.indices.contains(index) ? crops[index] : .full
            let windowAspect = frames[index].aspect
                * crop.width / max(1e-9, crop.height)
            var fitted = rect
            if slotAspect > windowAspect {
                fitted.width = rect.height * pageHeight * windowAspect / pageWidth
                fitted.x = rect.x + (rect.width - fitted.width) / 2
            } else {
                fitted.height = rect.width * pageWidth
                    / max(1e-9, windowAspect) / pageHeight
                fitted.y = rect.y + (rect.height - fitted.height) / 2
            }
            newRects[index] = fitted
        }
        // A shrunken slot may have left the page's edge, so ask again which of
        // its corners are page corners.
        let newCorners = newRects.map { rect in
            SlotCorners.of(
                PageRect(
                    x: rect.x * pageWidth, y: rect.y * pageHeight,
                    width: rect.width * pageWidth,
                    height: rect.height * pageHeight
                ),
                pageWidth: pageWidth, pageHeight: pageHeight
            )
        }
        return PageComposition(
            templateName: templateName,
            plateStyle: plateStyle,
            plateColor: plateColor,
            rects: newRects,
            crops: newCrops,
            corners: newCorners,
            // Coverage on this page: a fitted slot gave some area back.
            fill: newRects.reduce(0) { $0 + $1.width * $1.height },
            keep: keep,
            silhouette: silhouette
        )
    }
}

/// Walks a feed's pages in order and gives each one a template.
///
/// The ledger crosses post boundaries. It is a value type with explicit state,
/// so the same posts in the same order always give the same feed on the phone,
/// in diagnostics and in the off-device renderer.
public struct FeedPageComposer {
    /// The whole ledger: the template that drew the last page.
    private var previousTemplate: String?

    public init() {}

    /// Call at the start of every post. Nothing resets, because the reader has
    /// just seen the previous page whichever post it was in.
    public mutating func beginPost() {}

    /// One part of a page that had to be cut, or the whole page when it did
    /// not.
    public struct ComposedPart: Hashable, Sendable {
        /// How many of the page's photographs this part holds, in order.
        public let count: Int
        /// `nil` for a single photograph, which draws exactly as a solo page
        /// always has, and for a part no template can hold.
        public let composition: PageComposition?
    }

    /// What one of the packer's pages becomes: itself, or two or three pages it
    /// splits into. A split costs a swipe, so it is the last resort.
    ///
    /// `groups` is one moment key per frame, in order, and only the slot
    /// chooser uses it: frames of one moment keep their order. Empty or short
    /// means unknown, which ties nothing together.
    public mutating func plan(
        _ frames: [TemplateFrame], groups: [String?] = []
    ) -> [ComposedPart] {
        guard frames.count > 1 else {
            return [ComposedPart(count: frames.count, composition: nil)]
        }
        if let composition = compose(frames, groups: groups) {
            return [ComposedPart(count: frames.count, composition: composition)]
        }
        var out: [ComposedPart] = []
        var start = 0
        for size in PageTemplateLibrary.split(frames) {
            let upper = min(frames.count, start + size)
            let part = Array(frames[start..<upper])
            let partGroups = start < groups.count
                ? Array(groups[start..<min(groups.count, upper)]) : []
            start += size
            out.append(ComposedPart(
                count: part.count,
                composition: part.count > 1
                    ? compose(part, groups: partGroups) : nil
            ))
        }
        return out
    }

    /// The composition for one page, or `nil` when no template can hold these
    /// photographs and the page keeps the geometry it had.
    ///
    /// Single-photograph pages are never composed: all of them render exactly
    /// Single-photograph pages are never composed.
    public mutating func compose(
        _ frames: [TemplateFrame], groups: [String?] = []
    ) -> PageComposition? {
        guard frames.count > 1 else { return nil }
        guard let chosen = PageTemplateLibrary.choose(
            frames: frames, previousTemplate: previousTemplate
        ) else { return nil }
        // The template is chosen from the frames' shapes and the ledger; which
        // frame gets which slot is a separate question, answered by `place`,
        // which keeps the template and so leaves membership and ledger alone.
        var evaluation = chosen
        var rects = chosen.rects
        var crops = chosen.crops
        if let placed = SlotAssignment.place(
            chosen, frames: frames, groups: groups
        ), placed.evaluation.rects.count == frames.count {
            evaluation = placed.evaluation
            // Back into frame order: everything downstream reads `rects[i]` as
            // where `frames[i]` goes.
            for slot in placed.order.indices {
                rects[placed.order[slot]] = placed.evaluation.rects[slot]
                crops[placed.order[slot]] = placed.evaluation.crops[slot]
            }
        }
        previousTemplate = evaluation.template.name
        return PageComposition(
            templateName: evaluation.template.name,
            plateStyle: evaluation.plate,
            plateColor: PlateColor.derived(
                from: frames.compactMap(\.meanLinearRGB)
            ),
            rects: rects.map(\.normalized),
            crops: crops,
            corners: rects.map { SlotCorners.of($0) },
            fill: evaluation.fill,
            keep: evaluation.keep,
            silhouette: evaluation.silhouette
        )
    }
}
