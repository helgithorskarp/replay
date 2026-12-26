import Foundation

/// A box on the page, in points from its top left corner.
struct PageBox: Hashable, Sendable {
    var x: Double
    var y: Double
    var width: Double
    var height: Double

    var right: Double { x + width }
    var foot: Double { y + height }
    var middle: Double { y + height / 2 }
    var area: Double { width * height }

    func inset(by dx: Double, _ dy: Double) -> PageBox {
        PageBox(x: x + dx, y: y + dy, width: width - 2 * dx, height: height - 2 * dy)
    }

    /// How much of the page both of them cover.
    func shared(with other: PageBox) -> Double {
        max(0, min(right, other.right) - max(x, other.x))
            * max(0, min(foot, other.foot) - max(y, other.y))
    }

    /// Whether this runs across a good part of another and does not only touch it.
    func crosses(_ other: PageBox) -> Bool {
        min(right, other.right) - max(x, other.x) >= 0.25 * other.width
            && min(foot, other.foot) - max(y, other.y) >= 0.06 * other.height
    }
}

/// The page of one phone, in points.
///
/// The words at the foot are as large on every phone, so what they leave for a
/// picture depends on the real size and not on the proportions alone.
public struct PageSize: Hashable, Sendable {
    public let width: Double
    public let height: Double

    /// The page every tool draws unless it is told another one.
    public static let reference = PageSize(width: 440, height: 956)

    public init(width: Double, height: Double) {
        self.width = max(1, width)
        self.height = max(1, height)
    }

    public var aspect: Double { width / height }

    /// How far from its edge of the glass the top and the foot have their
    /// line. A phone with a home button has nothing there to stand clear of.
    public var isShort: Bool { height < width * 2 }
    public var line: Double { isShort ? 48 : PageMetrics.line }

    /// The wordmark's centre from the top of the glass, and the one of the
    /// caption and the buttons beside it.
    public var wordmarkCentre: Double { line }
    public var footCentre: Double { height - line }
    /// The middle of the page marks under the caption.
    public var marksCentre: Double { height - (isShort ? 16 : PageMetrics.marksLine) }

    /// The top edge of the caption's two lines, and the foot of them.
    public var captionTop: Double { footCentre - PageMetrics.copyLine - PageMetrics.copyGap / 2 }
    public var captionFoot: Double { footCentre + PageMetrics.copyLine + PageMetrics.copyGap / 2 }

    /// The room above the caption, and as much of the page left free above it:
    /// what stands there stands in the middle of the glass.
    public var roomBottom: Double { captionTop - PageMetrics.clearance }
    public var roomTop: Double { height - roomBottom }
    public var roomHeight: Double { max(1, roomBottom - roomTop) }

    /// The strip that may stay free above pictures which all but fill the
    /// glass. Its lower edge lies under the clock and above the wordmark.
    public var strip: Double { isShort ? 22 : 48 }

    /// Where a block of this height starts: in the middle of the glass, or, when
    /// no more than the strip is missing, on its lower edge. One as high as all
    /// the glass above the words, or that without the strip, ends above them.
    public func top(ofBlock block: Double) -> Double {
        for start in [0, strip] where abs(start + block - roomBottom) < 0.01 { return start }
        let free = max(0, height - block)
        return free <= strip + 1e-6 ? free : free / 2
    }

    /// The least height at which a block lies under all of the words. Between
    /// this and the room its edge would run through them.
    var coveringHeight: Double { 2 * marks.foot - height }

    /// Whether a block this high ends clear of the words.
    func isClear(_ block: Double) -> Bool {
        block >= coveringHeight - 1e-6 || top(ofBlock: block) + block <= captionTop
    }

    /// Where words and buttons stand on the page, in points. What stands at
    /// the top leaves when somebody starts to read.
    var wordmark: PageBox {
        PageBox(x: PageMetrics.margin, y: wordmarkCentre - 14, width: 72, height: 28)
    }
    /// The clock and the signs across from it, beside the camera or, on a phone
    /// with a home button, in the one line above the page.
    var status: [PageBox] {
        guard !isShort else { return [PageBox(x: 0, y: 0, width: width, height: 20)] }
        let ear = (width - 126) / 2
        return [ear / 2, width - ear / 2].map { PageBox(x: $0 - 38, y: 14, width: 76, height: 37) }
    }
    /// The speaker and the menu.
    var menu: PageBox {
        PageBox(x: width - PageMetrics.margin - PageMetrics.capsule,
                y: wordmarkCentre - PageMetrics.button / 2,
                width: PageMetrics.capsule, height: PageMetrics.button)
    }
    /// The black piece around the camera, which never leaves. A phone with a
    /// home button has none.
    var island: [PageBox] {
        isShort ? [] : [PageBox(x: width / 2 - 63, y: 0, width: 126, height: 51)]
    }
    var caption: PageBox {
        PageBox(x: PageMetrics.margin, y: captionTop, width: 170, height: captionFoot - captionTop)
    }
    var marks: PageBox {
        PageBox(x: PageMetrics.margin, y: marksCentre - 1.5, width: 44, height: 3)
    }
    var capsule: PageBox {
        PageBox(x: width - PageMetrics.margin - PageMetrics.capsule,
                y: footCentre - PageMetrics.button / 2,
                width: PageMetrics.capsule, height: PageMetrics.button)
    }
}

/// Every number the words, the buttons and the shades are drawn with, in
/// points. Public because the phone, the Mac tools and the tests measure
/// against them.
public enum PageMetrics {
    /// The line the wordmark stands on, from the top of the glass, and the one
    /// the caption and the buttons stand on, from the bottom.
    public static let line: Double = 72
    /// The page marks under the caption, from the bottom.
    public static let marksLine: Double = 40

    /// The caption: the place over the date, both 13 pt.
    public static let copyLine: Double = 16
    public static let copyGap: Double = 4

    /// A button, and two of them on one piece of glass.
    public static let button: Double = 44
    public static let capsule: Double = 92
    /// How far words and buttons keep from the sides of the glass.
    public static let margin: Double = 18

    /// The air between a picture in the room and the words under it.
    public static let clearance: Double = 18

    /// Wider than this and a picture's shape is the picture: it is never cut.
    public static let panorama: Double = 2.30

    /// The ground's luminance in linear light. Much brighter and it reads as a
    /// panel of the interface.
    public static let plateLevel: Double = 0.009

    /// How far the ground's colour is pushed from neutral. A whole photograph
    /// averages close to grey; a stronger pull distorts hues.
    public static let plateChromaPull: Double = 1.0

    /// The most light any one channel of the ground may carry, against a grey
    /// of the same darkness. Beyond that it reads as a colour of its own.
    public static let plateChannelCap: Double = 2

    /// One stop of a shade: a distance from its own edge of the screen, in
    /// points, and how black it is there.
    public struct ScrimStop: Hashable, Sendable {
        public let distance: Double
        public let alpha: Double
    }

    /// The two shades at full strength, and the only copy of their numbers.
    /// The one at the top comes and goes with the words there. It is as black
    /// under the clock and the name as a white sky needs, and runs out softly.
    public static let topScrim: [ScrimStop] = [
        ScrimStop(distance: 0, alpha: 0.46),
        ScrimStop(distance: 72, alpha: 0.42),
        ScrimStop(distance: 94, alpha: 0.34),
        ScrimStop(distance: 120, alpha: 0.18),
        ScrimStop(distance: 150, alpha: 0.05),
        ScrimStop(distance: 170, alpha: 0),
    ]

    /// What is left of it under the clock of a phone with a home button, where
    /// the clock stays.
    public static let clockScrim: [ScrimStop] = [
        ScrimStop(distance: 0, alpha: 0.52),
        ScrimStop(distance: 20, alpha: 0.42),
        ScrimStop(distance: 40, alpha: 0),
    ]

    /// How far above the words the lower shade ends. A picture that is bright
    /// there shows so short a rise as a dark band, so from `longFrom` on it rises
    /// further and more slowly, up to `farReach` at full strength.
    public static let nearReach: Double = 60
    public static let farReach: Double = 150
    static let longFrom = 0.7

    static func reach(at strength: Double) -> Double {
        let part = min(1, max(0, (strength - longFrom) / (1 - longFrom)))
        return nearReach + part * (farReach - nearReach)
    }

    /// The rise above the words: how far, and how black, at the near reach and at
    /// the far one. Round at both ends: a straight ramp shows its corners on a
    /// wall.
    private static let rise: [(near: (Double, Double), far: (Double, Double))] = [
        ((8, 0.48), (20, 0.50)), ((16, 0.38), (40, 0.42)), ((26, 0.25), (65, 0.30)),
        ((36, 0.14), (90, 0.18)), ((48, 0.05), (120, 0.07)), ((60, 0), (150, 0)),
    ]

    /// 54% black from the top of the caption down is what white type needs to
    /// read at 4.5 to 1 over a white photograph.
    ///
    /// `line` is how far from the bottom the caption stands, `captionGrowth`
    /// how much taller than two 13 pt lines the reader's text size has made it.
    public static func bottomScrim(
        line: Double, captionGrowth: Double = 0, reach: Double = farReach
    ) -> [ScrimStop] {
        let words = line + copyLine + copyGap / 2 + max(0, captionGrowth)
        let part = (reach - nearReach) / (farReach - nearReach)
        return [
            ScrimStop(distance: 0, alpha: 0.54), ScrimStop(distance: words, alpha: 0.54),
        ] + rise.map { near, far in
            ScrimStop(
                distance: words + near.0 + part * (far.0 - near.0),
                alpha: near.1 + part * (far.1 - near.1)
            )
        }
    }

    /// How black the shades are at one point down a page that asks for this
    /// much of them.
    public static func scrimAlpha(
        at y: Double, on page: PageSize, captionGrowth: Double = 0,
        shade: PageShade = .full
    ) -> Double {
        let top = shade.top * interpolate(y, topScrim)
        let bottom = shade.bottom * interpolate(
            page.height - y,
            bottomScrim(line: page.line, captionGrowth: captionGrowth, reach: shade.reach)
        )
        return 1 - (1 - top) * (1 - bottom)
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
}
