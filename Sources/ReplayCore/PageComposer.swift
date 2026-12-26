import Foundation

/// What one page is drawn as: a box for every picture and the part of the
/// picture that is seen in it, in the order of the page's pictures.
public struct PageComposition: Hashable, Sendable {
    /// Which rule made it, for the tools.
    public let name: String
    /// Fractions of the page, origin top-left.
    public let rects: [NormalizedRect]
    /// Fractions of the picture, origin top-left. The picture is drawn at
    /// `rect / crop`, slid so that the crop lies on the box.
    public let crops: [NormalizedRect]

    public init(name: String, rects: [NormalizedRect], crops: [NormalizedRect]) {
        self.name = name
        self.rects = rects
        self.crops = crops
    }

    /// For a picture nobody can measure: the whole of it, wherever it fits.
    static let unknown = PageComposition(name: "unknown", rects: [.full], crops: [.full])

    /// The share of the page its pictures cover.
    public var fill: Double {
        rects.reduce(0) { $0 + $1.width * $1.height }
    }
}

/// Where every picture of a page stands, and which part of it is shown.
///
/// The photograph is the page. A picture alone is drawn as large as its
/// subject allows: it fills the phone, or else the room above the caption, and
/// stands whole when both would lose something that matters.
/// Several run from edge to edge with a hairline between them, and fill the
/// phone when each can give up the same small share.
public enum PageComposer {
    /// The dark line between two pictures, in points.
    public static let hairline = 2.0

    /// The least of the pull a picture keeps. Read off some four hundred
    /// pages: under this, a part of what the picture is of is gone.
    static let keptAlone = 0.85
    static let keptInARow = 0.80
    /// The shapes a picture wider than tall may grow to when even the room is
    /// too narrow for it, the largest first.
    static let grown = [0.75, 0.8, 0.9, 1.0, 1.15]
    /// How much taller than their own height pictures that share a page may be
    /// drawn when they do not reach the edges of the phone or of the room.
    static let taller = [1.3, 1.2, 1.1]
    /// How much of a picture a thin frame of ground is worth: beside one alone,
    /// and above rows that all but fill the phone.
    static let trimAlone = 0.11
    static let trimInARow = 0.08
    /// A crop does not draw a picture with more than this many screen pixels
    /// for one of its own, on a screen of three to the point. One that takes
    /// less than a tenth off the sides enlarges it by no more than that.
    static let enlargement = 3.0
    /// The strongest picture leads. One this much weaker may lead instead when
    /// the page then fills the phone.
    static let nearlyAsStrong = 0.15

    /// The page these pictures make, or nil when they would have to shrink to
    /// share one. `previous` is the page before it in the post.
    public static func compose(
        _ frames: [TemplateFrame], shape: PageShape, on page: PageSize = .reference,
        after previous: PageComposition? = nil
    ) -> PageComposition? {
        switch (shape, frames.count) {
        case (_, 0): return nil
        case (_, 1): return alone(frames[0], on: page)
        case (.lead, 3): return lead(frames, on: page, after: previous)
        default: return rows(frames, on: page)
        }
    }

    // MARK: One picture

    /// Whether a picture that has a page to itself fills the phone. Nil while nobody has
    /// measured what a crop of it may not lose, and nothing that is known speaks against
    /// it: no face the scan found stands in the way, and the file is large enough.
    public static func fillsThePhone(_ frame: TemplateFrame, on page: PageSize) -> Bool? {
        guard frame.framing == nil else { return alone(frame, on: page).rects == [.full] }
        var guess = frame
        guess.framing = PhotoFraming()
        return alone(guess, on: page).rects == [.full] ? nil : false
    }

    /// How high the largest face of a picture stands on a page it has to itself, as a
    /// share of the page. Zero without a face.
    static func largestFace(of frame: TemplateFrame, on page: PageSize) -> Double {
        let drawn = alone(frame, on: page)
        let face = CropWindow.facesThatMatter(in: frame).map(\.height).max() ?? 0
        return face * drawn.rects[0].height / drawn.crops[0].height
    }

    private static func alone(_ frame: TemplateFrame, on page: PageSize) -> PageComposition {
        func fitted(_ name: String, _ shape: Double) -> PageComposition? {
            guard let window = CropWindow.solve(frame, aspect: shape, keeping: keptAlone),
                  isSharp(frame, window.rect, width: page.width) else { return nil }
            return PageComposition(
                name, [centred(aspect: shape, on: page)], [window.rect], on: page
            )
        }
        let filled = fitted("fills", page.aspect)
        if let filled, facesUnderWords(filled, [frame], on: page) == 0,
           faces(under: page.island, atLeast: 0.5, filled, [frame], on: page) == 0 {
            return filled
        }
        if frame.aspect < PageMetrics.panorama {
            let room = page.width / page.roomHeight
            // Where the words would stand on a face, or the camera on one the
            // picture is of, the room keeps them off it.
            if let page = fitted("room", room) ?? filled { return page }
            // Whole it would leave a thin strip of ground at both sides.
            if frame.aspect < room,
               let window = CropWindow.trimmed(frame, aspect: room, by: trimAlone) {
                return PageComposition(
                    "room", [centred(aspect: room, on: page)], [window.rect], on: page
                )
            }
            for shape in grown where shape > room && shape < frame.aspect {
                if let page = fitted("grown", shape) { return page }
            }
            let shape = max(room, grown[0])
            if frame.isVideo, frame.aspect > 1,
               let window = CropWindow.forClip(frame, aspect: shape) {
                return PageComposition(
                    "clip", [centred(aspect: shape, on: page)], [window.rect], on: page
                )
            }
        }
        return PageComposition(
            "whole", [centred(aspect: frame.aspect, on: page)], [.full], on: page
        )
    }

    // MARK: Several

    /// Full-width rows, the pictures in their own order unless another one
    /// keeps the words off a face.
    private static func rows(_ frames: [TemplateFrame], on page: PageSize) -> PageComposition? {
        let heights = frames.map { page.width / $0.aspect }
        return grow(frames, "rows", heights.reduce(0, +), gaps: frames.count - 1, on: page) { factor in
            orders(frames.count).map { order in
                var top = page.top(
                    ofBlock: heights.reduce(0) { $0 + $1 * factor }
                        + hairline * Double(frames.count - 1)
                )
                var boxes = frames.map { _ in PageBox(x: 0, y: 0, width: 0, height: 0) }
                for index in order {
                    let height = heights[index] * factor
                    boxes[index] = PageBox(x: 0, y: top, width: page.width, height: height)
                    top += height + hairline
                }
                return boxes
            }
        }
    }

    /// The strongest picture across the page and the other two side by side
    /// below it, or above it: two such pages in a row are each other's mirror,
    /// and else the words decide, which should not stand on a face.
    private static func lead(
        _ frames: [TemplateFrame], on page: PageSize, after previous: PageComposition?
    ) -> PageComposition? {
        var ways = [false, true]
        if let previous, previous.name.hasPrefix("lead") {
            let large = previous.rects.max { $0.width < $1.width }
            ways = [large?.y == previous.rects.map(\.y).min()]
        }
        let strongest = frames.map(\.leads).max() ?? 0
        let leaders = frames.indices.sorted {
            let one = frames[$0].leads, other = frames[$1].leads
            return one == other ? $0 < $1 : one > other
        }.filter { frames[$0].leads >= strongest - nearlyAsStrong }
        let pages = leaders.compactMap { leader -> PageComposition? in
            let others = frames.indices.filter { $0 != leader }
            let half = page.width - hairline
            let pair = frames[others[0]].aspect + frames[others[1]].aspect
            let first = half * frames[others[0]].aspect / pair
            let large = page.width / frames[leader].aspect, small = half / pair
            return grow(frames, "lead", large + small, gaps: 1, on: page) { factor in
                ways.map { below in
                    let high = large * factor, low = small * factor
                    let top = page.top(ofBlock: high + low + hairline)
                    let y = below ? top : top + high + hairline
                    var boxes = frames.map { _ in PageBox(x: 0, y: 0, width: 0, height: 0) }
                    boxes[leader] = PageBox(
                        x: 0, y: below ? top + low + hairline : top, width: page.width, height: high
                    )
                    boxes[others[0]] = PageBox(x: 0, y: y, width: first, height: low)
                    boxes[others[1]] = PageBox(
                        x: first + hairline, y: y, width: half - first, height: low
                    )
                    return boxes
                }
            }
        }
        return pages.first { $0.name == "lead" } ?? pages.first { $0.name == "lead-nearly" }
            ?? pages.first
    }

    /// The largest page these pictures make together: they fill the phone, or
    /// all of it but a strip under the clock, or reach under all of the words,
    /// or fill the room, or grow as far as they can within it, or stand whole.
    /// Every one gives up the same share, and no edge runs through the words.
    /// Nil when they would have to shrink.
    ///
    /// `boxes` gives the ways to arrange them when each is drawn this many
    /// times its own height; of those the one with the fewest faces under words
    /// is taken, of several the one that keeps them clearest of the camera, which
    /// never leaves, then of what else stands at the top, and else the first.
    private static func grow(
        _ frames: [TemplateFrame], _ name: String, _ natural: Double, gaps: Int,
        on page: PageSize, boxes: (Double) -> [[PageBox]]
    ) -> PageComposition? {
        let between = hairline * Double(gaps)
        let filling = (page.height - between) / natural
        let nearly = (page.height - page.strip - between) / natural
        let edges = [page.coveringHeight, page.roomHeight].map { ($0 - between) / natural }
        let steps = ([nearly] + edges + taller + [1]).sorted(by: >).filter {
            $0 >= 1 && $0 < filling && page.isClear(natural * $0 + between)
        }
        for factor in [filling] + steps where factor < 1.5 {
            let ways = boxes(factor)
            var crops: [NormalizedRect] = []
            for (frame, box) in zip(frames, ways[0]) {
                let shape = box.width / box.height
                guard let window = CropWindow.solve(frame, aspect: shape, keeping: keptInARow)
                    ?? (factor == nearly
                        ? CropWindow.trimmed(frame, aspect: shape, by: trimInARow) : nil),
                    factor != nearly || CropWindow.sparesFaces(of: frame, window.rect),
                    isSharp(frame, window.rect, width: box.width) else { break }
                crops.append(window.rect)
            }
            guard crops.count == frames.count else { continue }
            let suffix = factor == filling ? "" : factor == nearly ? "-nearly"
                : factor > 1 ? "-grown" : "-whole"
            let pages = ways.map { PageComposition(name + suffix, $0, crops, on: page) }
            let hidden = pages.map {
                (facesUnderWords($0, frames, on: page),
                 covered(by: page.island, fromTheEyes: true, $0, frames, on: page)
                     .filter { $0 > 0.05 }.reduce(0, +),
                 faces(under: [page.wordmark, page.menu], $0, frames, on: page))
            }
            return pages[hidden.indices.min { hidden[$0] < hidden[$1] } ?? 0]
        }
        return nil
    }

    /// Every order of so many rows, their own first.
    private static func orders(_ count: Int) -> [[Int]] {
        count == 2 ? [[0, 1], [1, 0]]
            : [[0, 1, 2], [0, 2, 1], [1, 0, 2], [1, 2, 0], [2, 0, 1], [2, 1, 0]]
    }

    // MARK: Boxes

    /// The largest box of this shape the page holds. One whose edges would run
    /// through the words is drawn as high as the room.
    private static func centred(aspect: Double, on page: PageSize) -> PageBox {
        var height = min(page.width / aspect, page.height)
        if !page.isClear(height) { height = page.roomHeight }
        let width = min(page.width, height * aspect)
        return PageBox(
            x: (page.width - width) / 2, y: page.top(ofBlock: height), width: width, height: height
        )
    }

    private static func isSharp(
        _ frame: TemplateFrame, _ window: NormalizedRect, width: Double
    ) -> Bool {
        guard let pixels = frame.pixelWidth, pixels > 0, window.width < 0.9 else { return true }
        return width / window.width * 3 <= enlargement * Double(pixels)
    }

    /// How many faces that matter the words or the buttons at the foot stand on.
    static func facesUnderWords(
        _ composition: PageComposition, _ frames: [TemplateFrame], on page: PageSize
    ) -> Int {
        faces(under: [page.caption, page.marks, page.capsule], composition, frames, on: page)
    }

    /// How many faces that matter have a good part of themselves in these boxes,
    /// or only those at least this large beside the largest.
    static func faces(
        under words: [PageBox], atLeast share: Double = 0,
        _ composition: PageComposition, _ frames: [TemplateFrame], on page: PageSize
    ) -> Int {
        covered(by: words, atLeast: share, composition, frames, on: page)
            .count { $0 > 0.15 }
    }

    /// How much of every face that matters these boxes cover, or only of what
    /// lies from the eyes down: hair and forehead may give way. A face that the
    /// edge of its photograph cuts has nothing left to give.
    private static func covered(
        by words: [PageBox], atLeast share: Double = 0, fromTheEyes: Bool = false,
        _ composition: PageComposition, _ frames: [TemplateFrame], on page: PageSize
    ) -> [Double] {
        frames.indices.flatMap { index in
            let rect = composition.rects[index], crop = composition.crops[index]
            let across = rect.width * page.width / crop.width
            let down = rect.height * page.height / crop.height
            let faces = CropWindow.facesThatMatter(in: frames[index])
            let largest = faces.map { $0.width * $0.height }.max() ?? 0
            return faces.filter { $0.width * $0.height >= share * largest }.map { face in
                let brow = fromTheEyes && face.y > 0.03 ? face.height / 4 : 0
                let box = PageBox(
                    x: rect.x * page.width + (face.x - crop.x) * across,
                    y: rect.y * page.height + (face.y + brow - crop.y) * down,
                    width: face.width * across, height: (face.height - brow) * down
                )
                return words.map(box.shared).reduce(0, +) / box.area
            }
        }
    }
}

private extension PageComposition {
    /// Boxes in points, turned into fractions of the page.
    init(
        _ name: String, _ boxes: [PageBox], _ crops: [NormalizedRect], on page: PageSize
    ) {
        self.init(
            name: name,
            rects: boxes.map {
                NormalizedRect(
                    x: $0.x / page.width, y: $0.y / page.height,
                    width: $0.width / page.width, height: $0.height / page.height
                )
            },
            crops: crops
        )
    }
}
