import Foundation

// THE TEMPLATE LIBRARY — 41 named compositions over 2..12 photographs.
//
// This file is a port of the design that was drawn, rendered and judged in
// `Tools/loop/work/run-0806/recon/TEMPLATE-LIBRARY.md`; its reference
// implementation (`recon/templates/FINAL/finlib.py` and `library.py`) is the
// spec, and the numbers in the doc were measured off it. Where this file and
// that one disagree, one of them is wrong.
//
// THE ONE IDEA THAT MAKES IT WORK. Six 3:4 portraits on a page band have
// exactly ONE legal equal-slot arrangement, which is why every previous round
// found six-ups plain. The way out is to let a COLUMN hold two photographs
// where its neighbour holds one (`1|2` rather than `1|1`): a column of two is
// roughly half as wide as its single neighbour at the same row height, and that
// is legal inside the crop cap. Four of the six-frame templates are impossible
// without it, and 18 of the owner's 39 multi-photograph pages are six-ups.
//
// SCOPE. This file decides where PHOTOGRAPHS go and what sits behind and
// between them. It does not move, restyle, hide, recolour or resize one pixel
// of chrome. The scrims are stated here and drawn by `FeedScrims` in
// `ReplayApp/UI/FeedView.swift`, and this file reads them as a CONSTRAINT: a
// composition that parks a photograph under the heaviest part of the top scrim
// is refused or scored down, which moves photographs, never scrims.
//
// THE GRAMMAR, one sentence each.
//   BLOCK   the rectangle the photographs live in. Since 0822 there is one
//           rule for where it sits and no second state: its CENTRE is the
//           stage's centre — the free region between the position bar and the
//           copy block — on every page, at every arity, in every build. A
//           block too tall for the stage grows past it equally at both ends,
//           which is the bleed the app already draws with its chrome floating
//           over the picture. The four-rung plate ladder (0820) made the same
//           photographs land at y=0 in one build and y=172 in the next; the
//           single top ANCHOR that replaced it (0821) threw every page's slack
//           to one end and the owner met it as "stuck at the top with a void
//           below" and "pulled down with a void above". `PlateStyle` survives
//           only as the NAME of the silhouette that came out.
//   EQUAL KEEP  every slot's aspect is `s * a_j` for ONE page-wide scalar `s`,
//           so `keep = min(s, 1/s)` is identical for every photograph on the
//           page. The crop contract is satisfied by construction rather than by
//           a check, and a landscape beside a portrait automatically gets a
//           wider slot with no detector and no special case.
//   RAIL    a row may be narrower than the block, so the plate runs beside it.
//           It appears in exactly one template, STEP-2, because that is the one
//           count where nothing else composes at all.
//   FILL    a slot is filled by its crop, never letterboxed. That is what kills
//           the dead band: there is no slack left to accumulate.
//   SEAM    one value everywhere on a page, never at a page edge.
//   CORNER  rounded by the SEAM, on every corner that is not a page corner.
//           The old rule here was "square, always", and its argument survives
//           inside the new one rather than being overturned: a radius on a
//           BLEEDING edge cuts a notch out of the page corner and reads as a
//           rendering bug every time — so a corner whose two edges are the
//           page's own edges stays square, and every other corner rounds.
//   PLATE   ONE flat colour: the chromaticity of the photographs at a fixed
//           very dark luminance. Never a blur.
//
// No tilt, no overlap, no shadow, and no photograph is dimmed by a single point
// of opacity. Hierarchy is size and position.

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

    /// ONE VALUE EVERYWHERE ON A PAGE, never at a page edge — and since 0814
    /// it is also the corner radius, so a page carries a single number for how
    /// far apart its photographs sit and how hard their corners are.
    ///
    /// 7pt was transcribed from the reference implementation and it is a
    /// hairline: at 440pt wide it is 1.6% of the page, which reads as two
    /// prints butted together rather than as a composition. He asked for
    /// "modern, fucking nice, not traditional sharp square boxes", and a gutter
    /// you cannot see is most of what makes a grid look like a table.
    ///
    /// THE NEW VALUE IS THE TOP OF A MEASURED PLATEAU, not a taste call. Swept
    /// over his evening feed's 447 pages, counting how many pages change which
    /// TEMPLATE or PLATE they wear against the 7pt plan:
    ///
    ///     seam   7   10   12   14   16   18   20   24   28
    ///     moved  0   11   24   24   24   24   57   56   58
    ///
    /// 12 through 18 are one flat range — the same 24 pages, the same
    /// compositions, no template lost anywhere in the feed (117 composed pages
    /// throughout) — and 20 breaks it. Inside the plateau the only thing that
    /// moves is air: mean ink over the multi-photograph pages falls 0.870 →
    /// 0.849 from 7 to 18, and 0.835 at 20 where the geometry starts paying for
    /// it. 18 is the largest gutter this roll's compositions do not notice.
    ///
    /// `template.breathingSeam` puts the hairline back.
    public static var seam: Double {
        RuleSwitches.isDisabled("template.breathingSeam") ? hairlineSeam : 18
    }

    /// The pre-0814 seam, kept so the ablation is the old page exactly.
    public static let hairlineSeam: Double = 7

    /// HOW ROUND A CORNER IS: the seam, and deliberately not a second number.
    ///
    /// One value sets both, so the void between four adjacent slots is a circle
    /// of diameter `2 * seam` rather than a cross of two different widths, and
    /// there is no second knob for a later round to re-tune in isolation.
    ///
    /// The cap is a guard rather than a knob: a radius over half a slot's short
    /// side turns the slot into a lozenge. The smallest slot the library can
    /// legally produce is `minimumCellWidth` (126pt), so at any seam this file
    /// can wear the cap does not bind — it exists for the day one of the two
    /// numbers moves without the other being re-read.
    public static func cornerRadius(shortSide: Double) -> Double {
        min(seam, max(0, shortSide) / 2)
    }

    /// A photograph keeps at least this much of either axis. Geometric, not
    /// taste: a 3:4 frame cropped to 86% of its width becomes 0.645 and 9:16 is
    /// 0.5625, so a crop can never turn a photograph into a shape his camera
    /// cannot produce. The round that kept 0.66 turned 3:4 into 0.495 —
    /// narrower than any frame the phone can take, which is why it read as
    /// butchery.
    public static let cropCap: Double = 0.86

    /// Wider than this and a frame is measured on AREA alone: a 5.25:1 frame
    /// drawn 440pt wide is 84pt tall and that is its shape, not a squashed
    /// picture.
    public static let panorama: Double = 2.30

    /// A photograph, not a thumbnail. The previous round's 106x153 cells were
    /// called "illegible mush" by its own judge, so the floor moved up.
    public static let minimumCellWidth: Double = 126
    public static let minimumCellHeight: Double = 140
    public static let minimumCellArea: Double = 21_000

    /// THE SHADE CEILING, on the TOP scrim alone.
    ///
    /// Measured mean black over a frame at the top of a bleeding page:
    /// 170pt 0.220 · 189pt 0.198 · 205pt 0.182 · 240pt 0.156 · 275pt 0.136 ·
    /// a whole solo page 0.114. 0.185 refuses a row of three portraits at the
    /// top of a BLEED page — which is exactly the page three rounds of judges
    /// called dimmed — and admits a pair (288pt, 0.130) and a 2x3 grid row
    /// (275pt, 0.136). A template refused here is not deleted: it moves down
    /// its silhouette ladder to HEAD, where its top row starts at y=132, below
    /// the scrim, and is dimmed 0.8%.
    ///
    /// The ceiling is on the TOP scrim and not on the total, and the difference
    /// matters. The bottom scrim is the caption's ground: it is on every page
    /// the app draws, including all the single-photograph ones, and it darkens
    /// continuously down the page, which reads as a vignette rather than as
    /// hierarchy-by-dimming.
    public static let shadeCeiling: Double = 0.185

    /// THE SHADE CEILING FOR A SUBJECT, on WHICHEVER scrim reaches it — and it
    /// is deliberately the same number as `shadeCeiling` above rather than a
    /// second one.
    ///
    /// `shadeCeiling` guards the TOP scrim over a whole FRAME, and its own
    /// comment says why it stops there: the bottom scrim is on every page the
    /// app draws, it darkens continuously, and a ceiling on the total would
    /// refuse most of the library. Both halves of that are true and neither of
    /// them says anything about a FACE. Measured on his live feed, the bottom
    /// slots run to a 0.377 mean — PIER-4's fourth slot, which is three of his
    /// six worst pages — and the frames buried there are the ones with people
    /// in them, because nothing ever asked.
    ///
    /// So the question is asked once more, at the only scale it can be answered
    /// at: over the SUBJECT'S OWN BAND, after the crop, on the page. 0.185 is
    /// "a photograph reads as dimmed" and a face is a photograph's most
    /// dimmable part, so the fitted number transfers rather than a new one
    /// being invented — one bar, and no second knob for a later round to tune
    /// in isolation.
    ///
    /// IT IS A CONSTRAINT ON PLACEMENT, NEVER ON THE TEMPLATE. Refusing a
    /// composition here would cost a swipe and change which frames share a
    /// page; refusing an ASSIGNMENT only moves a photograph into another slot
    /// of the page it was already on. When no assignment can satisfy it — a
    /// page whose frames all bear subjects and whose slots are all dark — the
    /// bar becomes a preference and the least-buried arrangement wins.
    public static var subjectShadeCeiling: Double { shadeCeiling }

    // MARK: The chrome the page has to live between

    /// THE CAPTION, in reference points: the place over the date, both 13pt SF,
    /// four apart. The date is always the last line and its baseline never
    /// moves, so a post without a place looks the same from the floor up.
    ///
    /// Every guard below is an offset from this block and is solved for the
    /// two-line caption, so a page never composes against a shorter one than it
    /// may draw.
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

    /// NO HORIZONTAL SEAM below here. The bottom scrim is heaviest under the
    /// caption, so a seam across the page down there asks it to dim the
    /// photograph below half again as hard as the one above — a visible step
    /// right under the copy.
    ///
    /// AN OFFSET FROM `captionTop`, NEVER A NUMBER OF ITS OWN, so a lockup
    /// change moves it without anybody remembering to. It keeps the 66.3pt
    /// clearance it was measured with.
    public static var noHorizontalSeamBelow: Double { captionTop - 66.3 }

    /// NO VERTICAL SEAM left of x=150 under the caption. A bottom row of THREE
    /// puts one at x=142, inside every headline he has. A bottom row of TWO
    /// puts one at x=216 and that crossing is invisible under the shipping
    /// scrim and the two text shadows — measured on the page where it matters
    /// most, whose 247pt dateline is the widest line his posts contain.
    ///
    /// X DOES NOT MOVE WITH THE LOCKUP and the reason is that the line it was
    /// measured against, a 247pt dateline, is wider than anything the caption
    /// prints today. Y moves because Y is the block's own top edge.
    public static let captionGuardX: Double = 150
    public static var captionGuardY: Double { captionTop - 6 }

    /// A rail narrower than this reads as a misalignment rather than a margin.
    public static let minimumRail: Double = 44

    // MARK: THE STAGE, and the one position law

    /// THE FREE REGION between the chrome's two bands of ink, and the ONE
    /// thing that decides where a photograph block sits.
    ///
    /// WHAT THIS RETIRES, and it lasted one night. On 0821 the law was an
    /// ANCHOR: every staged block started at y=160, on every page, at every
    /// arity. Its own gate was green — block-top variance 0.000000 over 447
    /// pages — and the owner opened the feed and wrote that vertical placement
    /// was broken in BOTH directions: a lone portrait "stuck at the top with a
    /// void below", a stack of full-width frames "pulled down with a void
    /// above". Both were the anchor doing exactly what it said: a fixed TOP
    /// edge throws all of a page's slack to the bottom for a short block, and
    /// a block too tall to start there was clamped flush to the page's foot,
    /// which throws all of it to the top. Consistency of the top edge is not
    /// consistency of the PAGE.
    ///
    /// So the law is centring, and it is honest centring: the block's centre
    /// is the stage's centre, on every page and every shape, and a block that
    /// does not fit the stage grows past it EQUALLY at both ends — which is the
    /// bleed the app has always drawn, with the chrome floating over the
    /// picture as it already does. Nothing is bottom-flush and nothing is
    /// top-stuck; the only clamp left is the page's own edge, where a block as
    /// tall as the page has nowhere to be but on it.
    ///
    /// THE MARGIN IS THE SEAM, and deliberately not a fourth number. A page
    /// already carries exactly one value for how far apart things sit —
    /// `seam` — and the gap between the chrome's ink and the photographs is
    /// the same kind of gap. So the stage runs from the position bar's bottom
    /// edge plus a seam to the caption's top edge minus a seam: 123 to 845 on
    /// the reference page, centred at 484, a little below the page's own centre
    /// because the caption weighs more than the header.
    public static var stageTop: Double { chromeInk + seam }
    public static var stageBottom: Double { captionTop - seam }
    public static var stageHeight: Double { stageBottom - stageTop }
    public static var stageCentre: Double { (stageTop + stageBottom) / 2 }

    /// WHERE A BLOCK OF `blockHeight` POINTS STARTS, on a page `pageHeight`
    /// points tall. The whole position law, written once so that the composed
    /// page, the packed page, the lone clip and the re-fit cannot each answer
    /// it their own way — which is what the five independent answers of 0820
    /// were, and what the single anchor of 0821 replaced with one wrong one.
    ///
    /// The stage is defined in REFERENCE points and the page may be any shape,
    /// so it is scaled to this page before it is used: the scrims and the
    /// chrome are drawn in points on every phone, but the page they are drawn
    /// on is taller or shorter, and a stage that did not scale would sit in a
    /// different place on an SE.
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

    /// The plate's luminance, in LINEAR light, as the colour the eye SEES after
    /// the scrim. `R2-PLATE-DETAIL.jpg` shows 0.020 / 0.030 / 0.042 at 1:1;
    /// 0.026 ships, because at 0.042 a foot reads as a UI panel.
    public static let plateLevel: Double = 0.026

    /// How far the chromaticity is pushed from neutral. A whole photograph
    /// averages close to grey, so without a pull the mount is a warm or cool
    /// grey and nothing more. 1.55 was too much — on the arena post it drove
    /// the blue channel to 0, which is not "more saturated", it is a distorted
    /// hue. 1.25 keeps every channel in gamut and still gives a pitch
    /// rgb(36,49,13) against a floodlit violet rgb(44,44,56).
    public static let plateChromaPull: Double = 1.25

    /// The most light any one channel of a mount may carry, against a grey mount
    /// of the same darkness. Two is where a colour stops reading as "dark, and
    /// a little red" and starts reading as red; about one page in twenty asks
    /// for more, every one of them a stage or a neon sign.
    public static let plateChannelCap: Double = 2

    /// Mean pairwise chromaticity distance below which a set of photographs is
    /// a TYPOLOGY — alike enough that equality IS the composition and a
    /// manufactured hero would be a lie. Measured: dog 0.033, theatre 0.017
    /// against zoo 0.076, ocean 0.110.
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

    /// The alpha of the TOP scrim alone, which is the one a short frame at the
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

    /// Samples used to average a scrim over a frame. 33 is the reference
    /// implementation's number and the means are quoted to three places, so it
    /// is part of the spec rather than a resolution choice.
    static let scrimSamples = 33

    /// Mean alpha of BOTH scrims over one frame.
    static func frameShade(y: Double, height: Double) -> Double {
        sampleMean(y: y, height: height) { scrimAlpha(at: $0) }
    }

    /// Mean alpha of the TOP scrim alone over one frame.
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

/// The colour a page's mount is, in sRGB 0...1 — and it is the colour the eye
/// SEES, after the scrim, not the colour that is painted.
///
/// That distinction is the whole fix. The plate lives exactly where the scrims
/// are heaviest — a foot at y=840..956 sits under 34..72% black, a head at
/// y=0..132 under 52..3% — so painting a derived colour there and letting the
/// shipping scrim fall on it produces near-black with a gradient in it, which is
/// why two previous rounds' derived light "did not exist". The renderer paints
/// `value / (1 - alpha(y))`, which composites to exactly this colour, dead flat
/// across the whole band.
public struct PlateColor: Codable, Hashable, Sendable {
    public var red: Double
    public var green: Double
    public var blue: Double

    public init(red: Double, green: Double, blue: Double) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    /// The plate when nothing is known about the pixels — a neutral at the same
    /// luminance. It is the honest answer for a frame indexed before mean
    /// colour was recorded, and it is a mount rather than a grey slab because
    /// the compensation is what makes it flat, not the chroma.
    public static let neutral = PlateColor.derived(from: [])

    /// DERIVED LIGHT: what is left of a photograph when you take the photograph
    /// out of it. Chromaticity in LINEAR light, luminance thrown away and
    /// replaced by one fixed very dark value. Working in linear light rather
    /// than HSV is the whole difference between rgb(16,15,13), which is black,
    /// and rgb(19,35,0), which is a football pitch.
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
        // One hue at one darkness, as strong as the pull allows and never so
        // strong that a channel leaves the gamut or stands out as a colour of
        // its own: a stage lit red gave a mount brighter than the photograph.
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
    /// The device's own crop hints, already converted to a TOP-LEFT, y-down
    /// space. `nil` means the frame was never analysed, which is a normal state
    /// and never an error: the crop then centres.
    public var hint: TemplateCropHint?
    /// Mean colour in LINEAR light, three channels. `nil` for a frame indexed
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
    /// none — which is a frame indexed before the boxes were persisted, not a
    /// frame with no subject.
    public var salientBounds: NormalizedRect? {
        TemplateFrame.union(hint?.salientRects ?? [])
    }

    /// EVERY BOX THIS FRAME OFFERS AS A SUBJECT: the faces if it has any, and
    /// otherwise the salient objects. Faces WIN rather than joining, because a
    /// salient box on a frame with a face is usually the same person's body and
    /// unioning them drags the crop centre off the head.
    public var subjectRects: [NormalizedRect] {
        let faces = hint?.faceRects ?? []
        return faces.isEmpty ? (hint?.salientRects ?? []) : faces
    }

    /// HOW MUCH SUBJECT THIS PHOTOGRAPH BRINGS TO A SLOT — the whole of the
    /// content side of slot assignment, and deliberately three facts and no
    /// vocabulary.
    ///
    /// The slot chooser only ever COMPARES these, so what matters is the order,
    /// not the units. The classes are stated doctrine and the number inside a
    /// class is measured area, so there is no fitted constant in here:
    ///
    ///   3 + area          A FACE. The strongest subject a photograph can have,
    ///                     and the one the owner's law is written about. Bigger
    ///                     faces are more of a subject, so the union's area
    ///                     orders within the class — the union's and not the
    ///                     sum's, because two faces of one couple are one
    ///                     subject and a frame does not earn the page by having
    ///                     it detected twice.
    ///
    ///   1 + (1 − area)    A SALIENT BOX, ordered by CONCENTRATION and not by
    ///                     size — which is the opposite of the obvious reading
    ///                     and is what the measurement says. The classes do not
    ///                     overlap: the smallest face on the roll outranks the
    ///                     tightest attention box, because "the strongest
    ///                     subject" has to mean something in the arithmetic and
    ///                     not just in the comment. Measured: with the classes
    ///                     adjacent instead of separated, a tight box on a
    ///                     landscape took the hero off a small group shot on
    ///                     his own feed.
    ///
    ///     0.5             A SALIENCY POINT AND NOTHING ELSE. An older index
    ///                     knows where attention fell and not how wide it
    ///                     spread. Worth more than nothing, never worth a hero.
    ///
    ///       0             Nothing was ever measured.
    ///
    /// WHY CONCENTRATION. Vision's attention saliency is not a subject
    /// detector. Measured over 788 of his own frames re-scored with the
    /// identical request the device runs: EVERY ONE returns exactly one salient
    /// object, and its area runs 0.15 to 0.95 with a median of 0.37 and no gap
    /// anywhere in the distribution. So a box is not evidence that there IS a
    /// subject — it is a statement about WHERE attention fell and how far it
    /// spread. A box over a fifth of the frame is a thing; a box over two
    /// thirds of it is a landscape with nothing in particular in it, and giving
    /// that the hero is the defect this whole pass exists to remove.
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

    /// Whether this photograph has a subject the SCRIM CEILING is written
    /// about — and the answer is a face, only a face, for the reason above: on
    /// this roll every frame carries an attention box, so a ceiling keyed to
    /// "has a box" would refuse every dark slot on every page and then fall
    /// through to the preference on all of them, which is a rule that fires
    /// everywhere and therefore decides nothing.
    ///
    /// The ceiling is the hard half of the law and it guards the thing the law
    /// is about. Everything else is priced by `subjectValue` in the objective,
    /// where a buried attention region already costs what it is worth.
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

    /// The colour a photograph averages to once brightness is divided out.
    /// Normalised by the channel SUM rather than by luminance, because this
    /// quantity is only ever used as a DISTANCE between two frames and the sum
    /// puts every frame on one simplex.
    var chromaticity: [Double]? {
        guard let mean = meanLinearRGB, mean.count == 3,
              mean.allSatisfy({ $0.isFinite }) else { return nil }
        let total = mean.reduce(0, +)
        guard total > 1e-6 else { return nil }
        return mean.map { $0 / total }
    }
}

/// A device crop hint in the space the renderer draws in: origin TOP-LEFT, y
/// down. Vision reports bottom-left, so `init(_:)` flips it exactly once, here,
/// rather than in each of the four callers.
///
/// `preferredRect` IS GONE, and it was a no-op rather than a loss. It arrived
/// here from `CropHint`, set `centerX`/`centerY` in the crop solver — and then
/// the saliency point overwrote both whenever the device had recorded one, and
/// the face bounds overwrote them again whenever there was a face. Trace the
/// remaining branch: with no salient objects and no faces, the producer
/// (`CropPlanner.preferredRect`, both copies) centres its rectangle on the
/// union of faces and salient rects, which is empty, so the centre is 0.5, 0.5
/// — the value the solver starts at. There is no input on which the field
/// changed one pixel of one page. What replaces it is below, and it is the
/// thing the point was a lossy summary of.
public struct TemplateCropHint: Hashable, Sendable {
    public var faceRects: [NormalizedRect]
    /// WHAT VISION SAID THE SUBJECT IS, as rectangles rather than as a point.
    ///
    /// `VisionSignals.salientRects`, flipped into this space. Empty is the
    /// honest answer for a frame indexed before the field existed, and the
    /// saliency point below still carries that frame's one summary number.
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

    /// From a persisted `CropHint`, whose rectangles are Vision's — normalised,
    /// origin BOTTOM-LEFT.
    ///
    /// A face rectangle is taken EXACTLY as the device recorded it, and that is
    /// a deliberate decision rather than an omission. One hint on the owner's
    /// own roll is 1.161 wide starting at x = −0.131, which is wider than the
    /// photograph it is in. The design document says such a rectangle is
    /// clamped to the frame; its reference implementation does not clamp, and
    /// every sheet the library was approved on was rendered by the reference.
    /// The two answers are visibly different — clamped, that frame composes
    /// into a five-up; unclamped, its page splits and the frame gets one of its
    /// own — so this follows the code that was judged.
    ///
    /// It is also the safer of the two. The rectangle is not a face that
    /// happens to extend past the edge; it is a bad measurement, and clamping
    /// it invents a face bounding box that the crop is then allowed to cut
    /// through. Refusing is the conservative answer: the photograph gets a page
    /// where nothing is cut at all. Only non-finite rectangles are dropped.
    /// The hint alone, for a caller with no signals in hand — which is exactly
    /// the hint this type has always been. It is a separate entry point rather
    /// than a defaulted argument so that `TemplateCropHint.init` keeps working
    /// as an unapplied function reference, which is how four call sites read.
    public init(_ hint: CropHint) {
        self.init(hint, salientRects: [])
    }

    /// `salientRects` come off `VisionSignals`, not off the persisted
    /// `CropHint` — the hint has only ever carried their centre — so they are a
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
/// The cap is satisfied by CONSTRUCTION — every slot on a page is `s * a_j` for
/// one page-wide `s`, so every photograph loses the same fraction — and this
/// only decides WHERE the kept rectangle is: centred on the preferredRect, then
/// the saliency point, then the faces' bounding box, and nudged so no faceRect
/// is ever intersected. When it cannot be, the composition is REFUSED rather
/// than drawn through somebody's head, and `nil` is that routing signal.
public enum TemplateCropSolver {

    /// WHAT THE SOLVER ANSWERS: the window, how much of the photograph it
    /// keeps, and — new — HOW COMFORTABLY the faces sit inside it.
    ///
    /// A struct rather than the tuple it replaces because of the third number.
    /// Faces were REFUSAL-ONLY here: a window either kept every face whole or
    /// the composition was thrown away, so a face one pixel inside the edge and
    /// a face in the middle of the frame were the same answer. That is the
    /// whole of "subjects always nicely in frame" reduced to a boolean, and it
    /// is why a page could pass every check and still print somebody at the
    /// cut. `faceMargin` is the smallest distance from any face to any edge of
    /// the window, in window units, so it is a FIT TERM the slot chooser can
    /// price rather than a gate that only ever says no.
    ///
    /// `1` when the frame has no faces — nothing is near an edge, because
    /// nothing is there — which keeps a faceless frame from beating a
    /// well-framed face on this term.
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

    /// WHETHER THE BAND IS THE WHOLE OF WHAT THE FRAME OFFERS AS A SUBJECT, or
    /// the faces alone. Defaults read the ablation harness; the parameter
    /// exists because `RuleSwitches` is parsed once per process and a test
    /// cannot re-parse it.
    public static var subjectBandIsLive: Bool {
        !RuleSwitches.isDisabled("template.subjectsFitTheSlot")
    }

    /// `minimumKeep` is the CAP, handed in rather than read, and it defaults to
    /// the one this solver was written for.
    ///
    /// Every composed page passes nothing and gets `PageMetrics.cropCap`
    /// unchanged: on a template the cap is satisfied by construction anyway —
    /// one page-wide scalar, so every photograph loses the same fraction — and
    /// this guard is the assertion of it.
    ///
    /// The one caller that lowers it is `SoloClipPage`, and the reason is that
    /// the cap's own argument does not reach that page. "A crop can never turn
    /// a photograph into a shape his camera cannot produce" is an argument
    /// about the SHAPE the crop leaves behind, and it is made against a
    /// photograph sharing a page with others at equal keep. A lone wide clip is
    /// being cropped INTO his commonest shape, not out of one, and the thing
    /// that must not be cut there is a face — which is this function's other
    /// half and is not weakened by a point.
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
        // THE SUBJECT LADDER, weakest first, so the strongest evidence in hand
        // is the one that decides. The saliency POINT is the union centre of
        // the boxes below it and the only summary a frame indexed before the
        // boxes existed carries, so the boxes overwrite it where they exist.
        if let point = frame.hint?.saliencyPoint {
            centerX = point.x
            centerY = point.y
        }
        if let bounds = frame.salientBounds {
            centerX = bounds.x + bounds.width / 2
            centerY = bounds.y + bounds.height / 2
        }
        // THE SUBJECT BAND — the faces where the frame has any, and otherwise
        // the salient boxes, which is `TemplateFrame.subjectRects` exactly.
        //
        // The band is padded and kept WHOLE inside the window, and a window
        // that cannot hold it refuses the slot. That sentence is not new: it is
        // what the face branch below has always done, said about the whole of
        // what a frame offers as a subject rather than about faces alone. The
        // reason to widen it is the blind-people class — a row of people at the
        // back of a stadium is under Vision's face floor, and until the
        // progressive rescore persists `salientRects` for the whole roll there
        // is no other evidence that they are there at all.
        //
        // WHERE NOTHING WAS EVER MEASURED THE BAND IS THE FRAME, and the law
        // degenerates into the crop cap: `keep >= cropCap` above is already the
        // statement that the frame's own shape fits the slot. So a frame with
        // no faces and no salient boxes is composed exactly as it was.
        let faces = frame.hint?.faceRects ?? []
        var band = subjectBand ? frame.subjectRects : faces
        var subjectBounds: NormalizedRect?
        // SCENERY THAT FILLS THE FRAME IS NOT SOMETHING THE CROP CAP CAN MISS.
        // Attention boxes over a landscape span nearly all of it, so no window
        // could ever hold them and the page was cut into four swipes instead.
        // Such a box still says where to centre; only a face may refuse. The
        // lone clip's window is much narrower than the cap, a real subject can
        // fall outside it, and there the boxes keep their veto.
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
        // The fit term. Measured in WINDOW units — the fraction of the drawn
        // picture between a face and the nearest cut — because that is what the
        // reader sees, and a frame's own coordinates would call the same gap
        // wide on a panorama and narrow on a portrait.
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

/// WHAT A SOLVED PAGE TURNED OUT TO BE — a report, never a choice.
///
/// Until 0821 this was the ladder a template walked, and walking it is what
/// moved the block: a page's top edge was 0, 132 or 172 depending on which rung
/// happened to be legal for that template on that build. Since 0822 the block
/// is centred on the stage and the silhouette is whatever falls out of that —
/// which for every collage in the shipped vocabulary is `card`, because a
/// collage is capped at the stage's height and the stage is 702pt of a 956pt
/// page. `bleed`, `head` and `foot` remain reachable arithmetic and are what a
/// persisted index decodes into.
public enum PlateStyle: String, Codable, Hashable, Sendable, CaseIterable {
    /// Photographs touch all four page edges.
    case bleed
    /// Plate above; the wordmark and the position bar sit on flat colour.
    case head
    /// Plate below; the caption sits on flat colour. RETIRED 0821 — decoded,
    /// never produced.
    case foot
    /// Plate above and below: two prints on a mount.
    case card

    var hasHead: Bool { self == .head || self == .card }
    var hasFoot: Bool { self == .foot || self == .card }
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

/// A named composition: its rows, and nothing at all about where on the page it
/// sits.
///
/// The silhouette ladder used to live here — a per-template list of plate
/// styles, tried in order — and it was the mechanism that moved the block. It
/// is gone: every template is solved full bleed first and staged at the one
/// anchor otherwise, so a template describes a SHAPE and the page describes a
/// POSITION, and the two can no longer argue.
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

    /// The plate left and right of the block. Photographs side by side are
    /// cards, and a card stands inside the margin that the words and the
    /// buttons keep; a photograph the whole width of the page runs off the
    /// glass. A round corner that touches the glass is neither, and looks like
    /// a mistake. It is the seam, so there is as much around a card as between
    /// two of them.
    public var margin: Double {
        guard rows.contains(where: { $0.columns.count > 1 }),
              !RuleSwitches.isDisabled("template.cardsKeepTheMargin")
        else { return 0 }
        return PageMetrics.seam
    }
}

// MARK: - What a solved page is

/// One template, solved for one set of photographs, in PAGE points.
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
    /// Area-weighted mean alpha of BOTH shipping scrims over the photographs.
    public let shade: Double

    /// What the page looks like from ARM'S LENGTH, and deliberately not what it
    /// is called: which third of the page the biggest photograph sits in,
    /// whether it spans the page, and which silhouette the plate makes.
    ///
    /// Two mirror images share one, and so did the previous round's CRESCENDO-6
    /// and TERRACE-6 — which is exactly why a name-keyed anti-repetition rule
    /// just handed the page to the twin. The ROW COUNT is not in here: a
    /// four-up with a big lead and a six-up with a big lead are the same page
    /// from across the room, and the feed-level rule has to see that.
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

/// HOW ROUND EACH OF A SLOT'S FOUR CORNERS IS, as a fraction of the PAGE'S
/// WIDTH.
///
/// A fraction of the page's width, and not points, for the same reason the
/// rectangles are fractions: the phone lays the page out at whatever size the
/// display gives it and the off-device renderer draws it at whatever size a
/// sheet wants, and a radius in points would be a different shape in each. One
/// multiplication by the drawn page's width, in both drawing paths, off one
/// number solved here.
///
/// Zero is square, and a page corner is always zero: a radius on a bleeding
/// edge cuts a notch out of the page corner and shows the plate through it,
/// which three rounds of judges called a rendering bug. That is why this is
/// four values rather than one — a full-bleed grid rounds every seam it has
/// and keeps its four page corners hard, and the two facts have to be able to
/// disagree inside one slot.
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

    public var isSquare: Bool { self == .square }

    /// The corners one slot wears on a page of `width` x `height` points.
    ///
    /// A corner is rounded unless it is a PAGE corner — that is, unless both of
    /// the edges that meet there are the page's own edges. A slot in the middle
    /// of a bleeding grid rounds all four; the top-left slot of a bleeding grid
    /// rounds three and leaves the one in the page's corner square; a slot on a
    /// plate rounds everything that does not sit on the page's left or right
    /// edge.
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

    /// Lay `rows` into a `blockWidth` x `blockHeight` block at EQUAL KEEP.
    ///
    /// For a row of available width `Wr`, a column stacking `k` frames whose
    /// reciprocal-aspect sum is `K`:
    ///     w = (Hr − (k − 1)g) · s / K
    ///     Σ w + (C − 1)g = Wr    →    Hr(s)
    /// Total height is monotone DECREASING in `s`, so one bisection finds the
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
    /// arrive in BLOCK coordinates and are shifted onto the page here, because
    /// every remaining test — the scrims, the seams — is about where a
    /// photograph sits on the PAGE.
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
            // Height is exempt above 2.30:1 — a 5.25:1 frame drawn 440pt wide
            // is 84pt tall and that is its shape, not a squashed picture.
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

    /// The two seam exclusions, both measured rather than chosen.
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

    /// THE PAGE, SOLVED AT THE LEAST CROP THAT STILL COVERS THE ROLL'S OWN
    /// PAGE, and centred. `nil` when these photographs cannot wear this
    /// template at all.
    ///
    /// The ladder is gone and so is the anchor that replaced it. What is left
    /// is one number to choose — how tall the block is — and it is chosen for
    /// the PHOTOGRAPHS rather than for the page.
    ///
    /// A TALLER BLOCK IS A DEEPER CROP, which is the fact this arithmetic
    /// turns on and the reason the first version of it was wrong. A collage's
    /// cells are a fixed width (the page, split by columns), so making the
    /// block taller makes each cell taller, and a taller cell of a fixed width
    /// is a NARROWER window onto a portrait: at the stage's full height four
    /// 3:4 frames are cropped to 86% of their width, which is the cap, and the
    /// crop solver then refuses any of them with a face near an edge. Measured
    /// on his 0821 window: the packer proposed 23 quad pages and only 6
    /// survived — the other 68 photographs became 68 held looks, not because
    /// the page was wrong but because it had been solved for maximum ink.
    ///
    /// So the block is the SMALLEST one that still covers the roll's own page
    /// (`SoloClipPage.fillFloor()`, the same bar `balanced` applies). Least
    /// crop, honest ink, and no taste in it: fill is monotone in the block's
    /// height, so the height is found by bisection between the shortest and
    /// tallest the crop cap allows. Four 3:4 portraits land at 630pt and a 92%
    /// keep where they used to land at 672 and 86%.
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
            // The rail is the plate BESIDE a narrow row, measured on that row
            // and not on the page. No template in the shipped vocabulary has
            // one since 0822 — dead side-space is the defect STEP-2 was named
            // for — and the arithmetic survives for a proposal that wants one.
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

/// WHICH PHOTOGRAPH GETS THE HERO — and until now the answer was the clock.
///
/// `TemplateSolver` writes `rects[i]` for `frames[i]`, and the frames arrive in
/// capture order, so the biggest, brightest slot on every composed page went to
/// whichever photograph was taken first. Nothing anywhere read a face, a
/// saliency box or a scrim before deciding. Measured on his live feed: on 26.7%
/// of composed pages a SUBJECTLESS frame holds a slot more than 15% better than
/// any subject frame got — median 4.4x, worst 15.8x. That is the Sausalito
/// page: a flag full-height at the top, two near-identical car interiors in the
/// middle, and the smiling baby in the smallest slot on the page, under 0.377 of
/// scrim.
///
/// The crop solver was never the problem — the median composed frame discards
/// 7.5% of itself and it refuses rather than cutting a face. The problem is one
/// permutation away, and it needs no new pixels and no new inference.
///
/// THE OBJECTIVE, in one line and with no fitted constant in it:
///
///     value = Σ over slots of  (1 + subjectValue) · area · (1 − shadeOnWhatMatters)
///
/// Every term is already the codebase's own. `area · (1 − shade)` is what the
/// template scorer means by a good slot. `subjectValue` is `TemplateFrame`'s
/// three-class ladder — a face, a salient object, a bare point — measured in
/// union area, so the ORDER is doctrine and the number inside a class is
/// measurement. The `1 +` is the sentence "every photograph is worth showing,
/// and one with a subject is worth more": it prices the page's total ink at
/// exactly one subjectless frame's worth, which is why a permutation that
/// gains a subject a better slot by shrinking the page cannot win. And
/// `shadeOnWhatMatters` is the scrim over the SUBJECT'S own band where the
/// frame has one, and over the whole frame where it does not — the same
/// question `frameShade` already asks, asked at the scale the reader answers it.
///
/// CHRONOLOGY IS THE TIEBREAK, NOT THE LAW — but a NARRATIVE is not shuffled.
/// Frames sharing a `momentKey` are one continuous stretch of one afternoon and
/// their relative order is kept; frames of different moments, or of no known
/// moment, are free. A page of four separate moments is a page, not a story,
/// and its slots are the composition's to give.
public enum SlotAssignment {

    /// FACES AS A FIT TERM, priced so it can only ever order a tie.
    ///
    /// Two arrangements that put the same subjects in the same slots are still
    /// separated by how much air the crop leaves around the faces — the
    /// difference between "in frame" and "just barely in frame", which is what
    /// `TemplateCropSolver` could not say while faces were refusal-only.
    ///
    /// It is a tiebreak by ARITHMETIC and not by intention: a slot's main term
    /// is at least `1 · area · (1 − 0.72)` — one subjectless photograph in the
    /// darkest place the shipping scrims reach — so the smallest step the
    /// objective can take is 0.28 · area, and this term is bounded by
    /// 0.02 · area. It cannot outvote a subject decision at any page size, and
    /// it does not have to be re-fitted when one moves.
    static let faceFitTiebreak: Double = 0.02

    /// THE SCRIM OVER WHAT THE READER IS LOOKING AT.
    ///
    /// A frame's subject boxes, carried through the crop window into the slot
    /// and onto the page, and the heaviest mean scrim over any of them. Where
    /// the frame has no subject box the question collapses to the one the
    /// composer already asks: the mean scrim over the whole slot.
    ///
    /// A box the crop cut away contributes nothing — it is not on the page.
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

    /// THE ASSIGNMENT. `order[s]` is the frame drawn in slot `s`; `nil` when
    /// capture order is already the answer, which is the common case and is
    /// byte-identical to the page that shipped.
    ///
    /// Exact rather than greedy: a subset DP over which frames are already
    /// placed, filling slots in reading order, so it is O(2^n · n) with n at
    /// most 12 — 49,000 transitions on the library's largest page, once.
    /// A greedy sort cannot honour the moment runs and cannot honour a crop
    /// refusal, and both of those are the difference between a rule and a bug.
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
        // A frame may be placed only once every EARLIER frame of its own moment
        // already is. `nil` is its own moment: an unknown key is not a claim
        // that two photographs belong together.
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
                // Ties go to the smaller frame index, which is capture order —
                // so a page the objective is indifferent about is the page that
                // shipped, and the feed does not churn for nothing.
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

    /// THE PAGE, RE-SLOTTED. Returns the evaluation to draw and which frame
    /// stands in each slot, or `nil` when capture order already wins.
    ///
    /// The permutation is not trusted on paper: the template is SOLVED AGAIN
    /// with the frames in their proposed slots — because a slot's size depends
    /// on the aspect of what is in it — and the new page has to beat the old
    /// one on the objective measured on its own geometry. So a rearrangement
    /// that would have looked better and does not is refused, and the page the
    /// reader gets is never worse than the page the clock chose.
    public static func place(
        _ evaluation: TemplateEvaluation,
        frames: [TemplateFrame],
        groups: [String?]
    ) -> (evaluation: TemplateEvaluation, order: [Int])? {
        let n = frames.count
        guard n > 1, evaluation.rects.count == n else { return nil }
        // Nothing to decide when every photograph brings the same subject —
        // six portraits of one face, or six frames nothing was ever measured
        // on. The page that shipped is the page that ships.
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
        // AND THE GAIN HAS TO BE WORTH THE MOVE. A rearrangement smaller than
        // the fit tiebreak is inside the objective's own noise: two frames
        // whose attention boxes differ in the second decimal are not two
        // different claims about what a photograph is of, and swapping them
        // churns the feed for a difference nobody can see. Measured on his own
        // roll — a STEP-2 page whose two frames scored 2.40 and 2.42 swapped,
        // and the one the classifier called people went to the smaller slot.
        //
        // The bar is the tiebreak's own scale over the page's own ink, so it
        // carries no second constant and moves with the page instead of being
        // fitted to one.
        let ink = evaluation.rects.reduce(0) { $0 + $1.area }
        guard gained > identity + faceFitTiebreak * ink else { return nil }
        return (resolved, proposal)
    }
}

// MARK: - The library

public enum PageTemplateLibrary {

    /// TWO COLLAGES. That is the whole shipped vocabulary, and it is a
    /// seventh of the fifteen it replaces and a twentieth of the forty-one
    /// before those.
    ///
    /// THE STANDARD IS NOT IN HERE, and that is the change. The owner judged
    /// the 0821 feed and named one page he liked out of all of it — "the
    /// Stanford post: full-width images stacked" — and the rest: "templates
    /// overused and just dont look good most of the time", offset rows with
    /// dead space beside them, cramped 2x3 grids, a towers quad. So the
    /// DEFAULT presentation of a multi-frame page is now the packer's own
    /// full-width stack (`PageShape.band`/`.stack`, each photograph the page's
    /// whole width at its own aspect, uniform seams, the block centred on the
    /// stage) and a COLLAGE has to earn the page it takes.
    ///
    /// TWO EARN IT, and only under a balance test:
    ///
    ///   PAIR-2   two portrait frames side by side. The one arrangement where
    ///            two portraits can share a page at all — stacked full width
    ///            they need 1,174pt of a 956pt page — and the pair reads as a
    ///            diptych rather than as a page that ran out of room.
    ///   QUAD-4   four portrait frames, 2x2. It fills 672pt of the stage's
    ///            702, which is the only collage in any of the three
    ///            vocabularies that fills the page it is given.
    ///
    /// Both are portrait-only and both are `1|1` rows, so every cell on the
    /// page is the same size by construction and no page can carry two column
    /// widths, let alone three. `candidates` then measures the cells on the
    /// REAL photographs and refuses the page outright when equal keep has
    /// pulled them apart — a collage that does not compose becomes stacked
    /// pages rather than an unbalanced collage.
    ///
    /// RETIRED 0822, all of them, and each for the same reason said once: a
    /// page of more than four photographs on a phone is a contact sheet, a row
    /// narrower than the page is dead side-space, and a hero among unequals is
    /// two tile widths pretending to be a composition.
    ///
    ///   the rail            STEP-2 — the one deliberate rail in the library,
    ///                       and the shape he named: "offset rows with dead
    ///                       side-space".
    ///   heroes              HERO-ROW-3, HERO-TRIO-4, HERO-QUAD-5,
    ///                       HERO-FIVE-6, HERO-FIELD-7
    ///   stacked bands       STACK-2, COLUMN-3, BANDS-4 — not retired so much
    ///                       as PROMOTED: full-width rows are the standard
    ///                       now, drawn by the packer at each photograph's own
    ///                       aspect instead of cropped to equal keep.
    ///   contact sheets      ROWS-5, FIELD-6, FIELD-8, FIELD-9, TYPOLOGY-12
    ///
    /// Everything the 0821 retirement ledger listed stays retired; this one is
    /// written on top of it, not instead of it.
    public static let all: [PageTemplate] = [
        PageTemplate("PAIR-2", "1|1"),
        PageTemplate("QUAD-4", "1|1 / 1|1"),
    ]

    /// PROPOSED, NOT SHIPPED — the two gaps the census found in the library,
    /// drawn but not reachable. Nothing in the pipeline reads this array; it
    /// exists so `replay-pagelab --proposals` can solve them over real frames
    /// and the mockups in the morning packet are the geometry that would ship,
    /// not a drawing of it. THE LOOK NEEDS HIS APPROVAL: moving one of these
    /// into `all` above is the whole change, and it is his to make.
    ///
    /// THE MIDDLE SHAPE (arity 1). Today a page holding one photograph has
    /// exactly one look — the whole page — so `lonePostMinimumPageFill` and
    /// `lonePostMinimumFaceArea` are both pinned at 0 and can never arm: there
    /// is nothing between "full bleed" and "not a post", and a rule whose only
    /// remedy is deletion is not a rule anybody can turn on. A print on a
    /// mount is the missing rung, and it is video-legal in a way a composed
    /// multi-frame page is not: the frame keeps the whole page's width and its
    /// own aspect, so a clip in it can still PLAY rather than being frozen
    /// into a slot.
    ///
    /// THE SECOND TWO-FRAME GEOMETRY (arity 2). Of the four two-frame
    /// templates, three share one spec — `1 / 1`, a vertical stack — and
    /// differ only in where the plate goes, and the fourth (STEP-2) never won
    /// a page on his phone feed. The diagnosis is not an unfair chooser: every
    /// two-frame page in that feed is a LANDSCAPE pair, and STEP-2's narrow
    /// second row only reaches the crop cap for portraits. So the gap is real
    /// and it is a missing SHAPE, not a missing tiebreak. These two put the
    /// rail at the top and centre it, which are different pages from across
    /// the room rather than different plates on one.
    ///
    /// THE PLATE LADDER IS GONE FROM THESE TOO (0821): FOOT-1 and PLINTH-1
    /// were one spec under two plates, which is now one page — the anchor
    /// decides where it sits and the crop cap decides how deep the plinth is.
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

    /// DOES THIS COLLAGE GENUINELY COMPOSE — cells that match, and a page that
    /// is not short of picture?
    ///
    /// Pure arithmetic on the frames' shapes, so the PACKER can ask it before
    /// it plans a collage page at all and the library can ask it again before
    /// it draws one. Two callers, one answer.
    public static func collageComposes(aspects: [Double]) -> Bool {
        guard let template = byFrameCount[aspects.count]?.first else { return false }
        guard let solved = TemplateSolver.evaluate(
            template, frames: aspects.map { TemplateFrame(aspect: $0) }
        ) else { return false }
        return balanced(solved)
    }

    /// The two clauses, applied to a solved page.
    ///
    /// EQUAL CELLS. Equal keep gives every slot the aspect `s · a_j`, so two
    /// portraits of the same shape come out identical and two of different
    /// shapes do not: at 3:4 against 9:16 the wider frame takes 57% of the row.
    /// That is a page with two tile widths on it, which is the thing the whole
    /// vocabulary was rebuilt to make unspellable.
    ///
    /// AND THE PAGE IS NOT SHORT OF PICTURE. A collage divides the page into
    /// COLUMNS, so a photograph in one is drawn at half the width it would
    /// have alone — the picture getting smaller to buy a swipe, which this file
    /// and `PagePacking` both refuse everywhere else. The bar is not a new
    /// number: it is `SoloClipPage.fillFloor()`, the roll's own page, already
    /// measured and already documented as "below this a page is short of
    /// picture" — 0.614 on the reference page, which is what one of the
    /// commonest frames on his roll covers alone.
    ///
    /// MEASURED, on his 0821 window: a QUAD of four 3:4 portraits covers 0.656
    /// and passes. A PAIR of two covers 0.328 — barely half the roll's own page
    /// — and is refused, so the two photographs get a page each and are drawn
    /// twice the size. A QUAD of four 4:3 landscapes covers 0.369 and is
    /// refused too, and those four become two full-width stacks at 0.93. In
    /// every case the refusal hands the frames to the STANDARD, which is the
    /// scroll-first law arriving as arithmetic rather than as a deletion: a
    /// collage that would genuinely fill its page is still reachable, and on
    /// his roll's shapes there is exactly one.
    static func balanced(_ evaluation: TemplateEvaluation) -> Bool {
        let areas = evaluation.rects.map(\.area)
        guard let widest = areas.max(), let narrowest = areas.min(),
              narrowest > 0, widest / narrowest < cellBalance else { return false }
        return evaluation.fill >= SoloClipPage.fillFloor() - 1e-9
    }

    /// HOW EQUAL A COLLAGE'S CELLS HAVE TO BE. Equal keep gives every slot the
    /// aspect `s · a_j`, so two portraits of the same shape come out identical
    /// and two of different shapes do not: at 3:4 against 9:16 the wider frame
    /// takes 57% of the row. That is a page with two tile widths on it, which
    /// is the thing the whole vocabulary was rebuilt to make unspellable.
    ///
    /// The bar is the one `score` already used to recognise a grid — largest
    /// cell over smallest, under 1.10 — so the balance test and the old
    /// equality bonus are one number rather than two.
    static let cellBalance: Double = 1.10

    /// Every template of the right arity these photographs can legally fill,
    /// de-duplicated by GEOMETRY: several specs describe one set of rectangles,
    /// and a page is a page, not a name.
    ///
    /// AND THE BALANCE TEST LIVES HERE, so it cannot be scored around. A
    /// collage that does not compose on THESE photographs is not a worse
    /// candidate, it is not a candidate: `FeedPageComposer` gets no
    /// composition, the page splits into pages the library can hold, and the
    /// post falls back to the standard exactly as the design says it should.
    /// `PageShape.admits` asks the same question one step earlier, so the
    /// packer does not plan a collage page the library will refuse.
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

    /// Are these photographs a TYPOLOGY — alike enough that equality IS the
    /// composition? One signal, and only one: mean pairwise distance between
    /// the frames' chromaticities. A structural measure (contrast-normalised
    /// luminance) was tried first and does not separate his material at all —
    /// six near-identical dog portraits score 1.36 and six unrelated zoo
    /// animals 1.43. Chromaticity separates cleanly.
    ///
    /// Unknown colour is NOT a typology: it is unknown, and the default a
    /// caller falls back to is the grid the app already has.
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

    /// How good a page is, before any anti-repetition.
    ///
    ///   fill      how much of the page is photograph
    ///   keep      a small bonus for cropping less
    ///   shade     MINUS how much photograph the page parks under the SHIPPING
    ///             scrims. This is the only place in the system that treats
    ///             "never dim a photograph" as a measurable property of the
    ///             page rather than a rule about `.opacity()`, and it prices
    ///             composition against the chrome instead of asking the chrome
    ///             to move.
    ///   typology  a small bonus for a set of photographs alike enough that
    ///             equality IS the composition. It is all that is left of the
    ///             equality term: every page the library can now draw has
    ///             equal cells or is refused, so a bonus for equality would be
    ///             a constant added to every candidate.
    ///
    /// WITH TWO TEMPLATES OF DIFFERENT ARITIES this function orders nothing —
    /// at most one candidate exists for any set of frames. It survives because
    /// the instruments read it and because a third collage would need it, and
    /// it is deliberately still the same shape it was.
    public static func score(
        _ evaluation: TemplateEvaluation, typology: Bool
    ) -> Double {
        evaluation.fill
            + 0.35 * (evaluation.keep - PageMetrics.cropCap)
            - 1.10 * evaluation.shade
            + (typology ? 0.06 : 0)
    }

    /// THE SELECTION RULE. A pure function of the frames' aspect ratios, their
    /// persisted cropHints, their mean colour, and the ONE page that came
    /// before. Nothing is sampled at render time, so the same post always looks
    /// the same.
    ///
    /// ANTI-REPETITION IS ALMOST ENTIRELY GONE, and its going is the design.
    /// The old regime — −0.55 for repeating a silhouette, −0.30 for repeating
    /// one within three pages, −0.18 for putting the big picture in the same
    /// third, −0.16 for a template already spent in this post, −0.045 per prior
    /// use across the feed — added up to a machine for pushing every page away
    /// from the page before it, which is precisely how a feed acquires five
    /// different tile grammars in six swipes. Consistency IS the look he asked
    /// for; the variety in a feed of memories comes from the photographs.
    ///
    /// What survives is one nudge: −0.05 when this template drew the page
    /// immediately before. It exists so a post of three six-ups is not the
    /// identical rectangle three times, and it is deliberately small enough
    /// that it only ever orders a near-tie — 0.05 against a fill term that
    /// separates real candidates by 0.1 and more.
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

    /// WHEN NOTHING COMPOSES, the photographs become two or three pages.
    ///
    /// The cut is TESTED rather than guessed: a partition only counts if every
    /// part is either a single photograph or a set the library can actually
    /// compose. Fewest parts first, then the biggest smallest part. Order is
    /// preserved, because the order is the order they were taken in.
    ///
    /// Returns the sizes of the parts, in order. `[1, 1, ...]` when even that
    /// fails, which is one photograph per page — the shape the app has always
    /// fallen back to.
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
    /// How round each slot's four corners are, as a fraction of the page's
    /// WIDTH. Solved here so the phone and the off-device renderer round the
    /// same corners by the same amount; empty on a composition decoded from
    /// before the field existed, which draws square exactly as it did.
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

    /// The corners of one slot, or square when this composition predates the
    /// field. A caller must never re-derive them from the rectangle: the page
    /// edge test is the whole rule and two copies of it is two answers.
    public func corners(at index: Int) -> SlotCorners {
        corners.indices.contains(index) ? corners[index] : .square
    }

    /// HOW WIDE AND HOW TALL ONE PHOTOGRAPH IS DRAWN, in points, on a page of
    /// this size — the arithmetic every draw path performs, written once.
    ///
    /// A slot is FILLED by its crop: the whole photograph is drawn at
    /// `slot / crop` and only the window is seen. That is two divisions, one
    /// per axis, and it is exactly where the stretch lived — the library solves
    /// at 440x956 and the app drew `rect * proxy.size`, so on a phone of other
    /// proportions the slot's own aspect moved, the crop's did not, and every
    /// composed page was scaled by a different factor across than down. On an
    /// SE that is 22%.
    ///
    /// The fix is upstream, in `fitted(toPageAspect:frames:)`: a composition is
    /// re-fitted to the page it will be drawn on, so `slot / crop` is uniform by
    /// construction. This is how anybody — the phone, the renderer, a test —
    /// reads that answer without writing the division a second time, and
    /// `anisotropy` is how the invariant is asserted.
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

    /// HOW FAR FROM ITS OWN SHAPE this photograph is drawn: 0 is honest, 0.22
    /// is the SE. The ratio of the two axis scales, always reported as the
    /// excess over 1, so a test reads one number whichever way it stretches.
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

    /// THIS COMPOSITION ON A PAGE OF ANOTHER SHAPE, without stretching anything.
    ///
    /// The library solves on the reference page and reports fractions, and the
    /// sentence that justified it — "a smaller phone draws the same page scaled
    /// rather than a different one" — is true of a PAGE and false of a SLOT:
    /// scaling a 440x956 page to 375x667 scales x and y by different factors, so
    /// a slot that was 3:4 becomes 11:12 and the photograph filling it is
    /// squashed to match. Nothing in the pipeline computed that, which is why it
    /// shipped, and it is a generality bug rather than a taste one — his phone
    /// is the reference and everybody else's is not.
    ///
    /// Two answers, in order, and both of them uniform:
    ///
    ///  * RE-CROP. The slot keeps its rectangle and the window moves: the same
    ///    solver every composed slot already uses, asked for the slot's aspect
    ///    on THIS page. It keeps faces whole and refuses past the crop cap,
    ///    exactly as it does at the reference — so a page that cannot be
    ///    honestly re-cropped is not re-cropped.
    ///  * THE ASPECT-FIT FLOOR. When the re-crop refuses, the photograph the
    ///    composer chose is drawn aspect-fit inside its own slot — the same
    ///    pixels, the same window, at the largest uniform scale that fits — and
    ///    the slack shows the page's own plate. That is the operation every
    ///    other drawing path in this project performs on a photograph, and it is
    ///    the floor rather than the preference because it costs ink.
    ///
    /// Within `PageShape.pageAspectEpsilon` of the reference this returns `self`
    /// unchanged, so the phone the library was measured on draws exactly what it
    /// drew.
    public func fitted(
        toPageAspect pageAspect: Double, frames: [TemplateFrame]
    ) -> PageComposition {
        let ratio = pageAspect / max(1e-9, PageShape.referencePageAspect)
        guard abs(ratio - 1) > PageShape.pageAspectEpsilon,
              frames.count == rects.count else { return self }
        // Points on the page being drawn. Only the PROPORTIONS matter — every
        // number here is a fraction of one of them — so the reference width is
        // kept and only the height moves, which is what makes this a pure
        // function of the aspect.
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
            // The floor: shrink the slot to the shape the composed window
            // already has, so the photograph is drawn at one scale and the
            // page's plate takes the difference.
            //
            // IT CENTRES ON BOTH AXES, and the asymmetry it replaces was the
            // anchor law reaching this path: a slot that shrank vertically
            // kept its row's TOP line and gave all its slack to the bottom,
            // because under a top anchor that was the consistent thing to do.
            // Under centring the consistent thing is to centre — the slack is
            // split, the row's photographs stay on one middle line, and a page
            // re-fitted to another phone's proportions is the reference page's
            // own composition rather than a version of it hung from a line
            // nothing else uses any more.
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
        // A shrunken slot has left the page's edge, so its corners are no longer
        // the page's corners. Asked of the same function the composer asks, on
        // this page's own points.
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
            // The share of the page the photographs cover, on THIS page. A
            // re-cropped slot keeps its rectangle and a fitted one gave some
            // back, so this is the only honest number for the instrument that
            // reads it.
            fill: newRects.reduce(0) { $0 + $1.width * $1.height },
            keep: keep,
            silhouette: silhouette
        )
    }
}

/// Walks a whole feed's pages in order and gives each one a template.
///
/// The ledger CROSSES POST BOUNDARIES, and that is the point. Both previous
/// rounds scoped anti-repetition to a single post, so every post opened its
/// multi-frame run with the same template and scrolling the feed you met the
/// same figure over and over. This is a value type with explicit state rather
/// than a free function precisely so the state is visible: the same posts in
/// the same order always produce the same feed, and the phone, the diagnostics
/// dump and the off-device renderer run this one implementation.
public struct FeedPageComposer {
    /// THE WHOLE LEDGER, since 0821: the name of the template that drew the
    /// last page. The old one carried three lists — spent in this post, used in
    /// the feed, silhouettes in the feed — because the old doctrine was that a
    /// page must differ from every page near it. Tonight's doctrine is the
    /// opposite and the state shrank with it.
    private var previousTemplate: String?

    public init() {}

    /// Call at the start of every post. Nothing resets: the one page the
    /// chooser looks back at is the one the reader saw last, and a post
    /// boundary does not make the reader forget it.
    public mutating func beginPost() {}

    /// One part of a page that had to be cut, or the whole page when it did
    /// not.
    public struct ComposedPart: Hashable, Sendable {
        /// How many of the page's photographs this part holds, in order.
        public let count: Int
        /// `nil` for a single photograph — which draws exactly as a solo page
        /// always has — and for a part no template can hold.
        public let composition: PageComposition?
    }

    /// What one page of the packer's becomes: normally itself, and otherwise
    /// the two or three pages it splits into.
    ///
    /// A SPLIT COSTS A SWIPE, and that is why it is the last resort rather than
    /// a routine outcome. On the owner's roll it happens once in 39 pages: six
    /// portraits whose faces refuse every six-up become one, four, one.
    /// `groups` is one moment key per frame, in the same order — the only
    /// thing the slot chooser is not allowed to shuffle. Empty, or shorter than
    /// the frames, means the caller cannot say, and an unknown key is never a
    /// claim that two photographs belong together.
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
    /// as they do today.
    public mutating func compose(
        _ frames: [TemplateFrame], groups: [String?] = []
    ) -> PageComposition? {
        guard frames.count > 1 else { return nil }
        guard let chosen = PageTemplateLibrary.choose(
            frames: frames, previousTemplate: previousTemplate
        ) else { return nil }
        // WHICH TEMPLATE is decided by the frames' shapes and the feed's
        // ledger; WHICH FRAME GETS WHICH SLOT is decided here, and the two are
        // separate questions on purpose. `place` re-solves the SAME template
        // with the frames standing in their proposed slots and refuses any
        // arrangement that does not beat capture order on its own geometry, so
        // page membership, template choice and the ledger are all untouched.
        var evaluation = chosen
        var rects = chosen.rects
        var crops = chosen.crops
        if let placed = SlotAssignment.place(
            chosen, frames: frames, groups: groups
        ), placed.evaluation.rects.count == frames.count {
            evaluation = placed.evaluation
            // BACK INTO FRAME ORDER. Everything downstream — the draw path, the
            // re-fit to the device's page, the export — reads `rects[i]` as
            // "where frames[i] goes", so the permutation is undone here and
            // never leaves this function.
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
