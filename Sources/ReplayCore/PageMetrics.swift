import Foundation

/// A box on the page, in points from its top left corner.
struct PageBox: Hashable, Sendable {
    var x: Double
    var y: Double
    var width: Double
    var height: Double

    var right: Double { x + width }
    var foot: Double { y + height }
    var area: Double { width * height }

    func inset(by dx: Double, _ dy: Double) -> PageBox {
        PageBox(x: x + dx, y: y + dy, width: width - 2 * dx, height: height - 2 * dy)
    }

    /// How much of the page both of them cover.
    func shared(with other: PageBox) -> Double {
        max(0, min(right, other.right) - max(x, other.x))
            * max(0, min(foot, other.foot) - max(y, other.y))
    }
}

/// The page of one phone, in points.
///
/// The header and the caption are as large on every phone, so what they leave
/// for a picture depends on the real size and not on the proportions alone.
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

    /// The wordmark's centre from the top of the glass. A phone with a home
    /// button has nothing up there to stand clear of.
    public var wordmarkCentre: Double {
        height < width * 2 ? 48 : PageMetrics.wordmarkCentre
    }

    /// The lowest ink of the header, the foot of the position bar.
    public var headerFoot: Double {
        wordmarkCentre + PageMetrics.button / 2
            + PageMetrics.positionBarGap + PageMetrics.positionBarHeight
    }

    /// The top edge of the caption's two lines, and the foot of them.
    public var captionTop: Double {
        captionFoot - 2 * PageMetrics.copyLine - PageMetrics.copyGap
    }
    public var captionFoot: Double {
        height - PageMetrics.captionFloor + PageMetrics.copyDescent
    }

    /// The room between header and caption, clear of both.
    public var roomTop: Double { headerFoot + PageMetrics.clearance }
    public var roomBottom: Double { captionTop - PageMetrics.clearance }
    public var roomHeight: Double { max(1, roomBottom - roomTop) }

    /// Where a block of this height starts: its middle is the middle of the
    /// room. One too tall for the room grows past it equally at both ends,
    /// under the header and the caption, and never past the glass.
    public func top(ofBlock block: Double) -> Double {
        min(max(0, (roomTop + roomBottom - block) / 2), max(0, height - block))
    }

    /// The least height at which a block lies under all of the words. Between
    /// this and the room its edges would run through them.
    var coveringHeight: Double {
        let middle = (roomTop + roomBottom) / 2
        let top = wordmarkCentre - PageMetrics.button / 2
        return 2 * max(middle - top, captionFoot - middle)
    }

    /// Whether a block this high ends clear of the words.
    func isClear(_ block: Double) -> Bool {
        block >= coveringHeight - 1e-6
            || top(ofBlock: block) >= headerFoot && top(ofBlock: block) + block <= captionTop
    }

    /// Where words and buttons stand on the page, in points.
    var wordmark: PageBox {
        PageBox(x: PageMetrics.margin, y: wordmarkCentre - 14, width: 72, height: 28)
    }
    var caption: PageBox {
        PageBox(x: PageMetrics.margin, y: captionTop, width: 170, height: captionFoot - captionTop)
    }
    var positionBar: PageBox {
        PageBox(x: PageMetrics.margin, y: headerFoot - PageMetrics.positionBarHeight,
                width: width - 2 * PageMetrics.margin, height: PageMetrics.positionBarHeight)
    }
    var buttons: [PageBox] {
        let two = 2 * PageMetrics.button + PageMetrics.buttonGap
        let right = width - PageMetrics.margin
        return [
            PageBox(x: right - two, y: wordmarkCentre - PageMetrics.button / 2,
                    width: two, height: PageMetrics.button),
            PageBox(x: right - PageMetrics.button, y: height - PageMetrics.captionFloor - two,
                    width: PageMetrics.button, height: two),
        ]
    }
}

/// Every number the header, the caption and the shades are drawn with, in
/// points. Public because the phone, the Mac tools and the tests measure
/// against them.
public enum PageMetrics {
    /// The caption: the place over the date, both 13 pt. The date's baseline
    /// stands `captionFloor` over the foot of the glass and never moves.
    public static let captionFloor: Double = 60
    /// What hangs under the baseline of a 13 pt line.
    public static let copyDescent: Double = 3
    public static let copyLine: Double = 16
    public static let copyGap: Double = 4

    /// The wordmark's centre from the top of the glass, and the buttons that
    /// stand beside it.
    public static let wordmarkCentre: Double = 72
    public static let button: Double = 44
    public static let buttonGap: Double = 10
    /// How far words and buttons keep from the sides of the glass.
    public static let margin: Double = 18
    public static let positionBarGap: Double = 8
    public static let positionBarHeight: Double = 3

    /// The air between a picture in the room and the words above and below it.
    public static let clearance: Double = 18

    /// Wider than this and a picture's shape is the picture: it is never cut.
    public static let panorama: Double = 2.30

    /// The ground's luminance in linear light, as seen under the shades. Much
    /// brighter and it reads as a panel of the interface.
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
    public static let topScrim: [ScrimStop] = [
        ScrimStop(distance: 0, alpha: 0.52),
        ScrimStop(distance: 89, alpha: 0.16),
        ScrimStop(distance: 178, alpha: 0),
    ]

    /// 54% black from the top of the caption down is what white type needs to
    /// read at 4.5 to 1 over a white photograph.
    ///
    /// `captionGrowth` is how much taller than two 13 pt lines the reader's
    /// text size has made the caption. The dark part reaches as far as the
    /// words do.
    public static func bottomScrim(captionGrowth: Double = 0) -> [ScrimStop] {
        let growth = max(0, captionGrowth)
        return [
            ScrimStop(distance: 0, alpha: 0.74),
            ScrimStop(distance: 95 + growth, alpha: 0.54),
            ScrimStop(distance: 150 + growth, alpha: 0.20),
            ScrimStop(distance: 250 + growth, alpha: 0),
        ]
    }

    /// How black the shades are at one point down a page that asks for this
    /// much of them.
    public static func scrimAlpha(
        at y: Double, pageHeight: Double, captionGrowth: Double = 0,
        shade: PageShade = .full
    ) -> Double {
        let top = shade.top * interpolate(y, topScrim)
        let bottom = shade.bottom * interpolate(
            pageHeight - y, bottomScrim(captionGrowth: captionGrowth)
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
