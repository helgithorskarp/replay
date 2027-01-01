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
    public internal(set) var crops: [NormalizedRect]
    /// Of a panorama that stands high and glides, how it is shown where nothing moves: as
    /// the thin strip it is.
    public struct Strip: Hashable, Sendable { public let rect, crop: NormalizedRect }
    public var strip: Strip?

    public init(name: String, rects: [NormalizedRect], crops: [NormalizedRect]) {
        self.name = name
        self.rects = rects
        self.crops = crops
    }

    /// The same page with its windows as parts of the whole photographs, paper and all. A
    /// panorama in its paper does not glide: both its ends are paper.
    func onPaper(of whole: [TemplateFrame]) -> PageComposition {
        guard whole.contains(where: { $0.inside != nil }) else { return self }
        return PageComposition(
            name: name, rects: strip.map { [$0.rect] } ?? rects,
            crops: zip(strip.map { [$0.crop] } ?? crops, whole).map { $0.within($1.inside) }
        )
    }

    /// For a picture nobody can measure: the whole of it, wherever it fits.
    static let unknown = PageComposition(name: "unknown", rects: [.full], crops: [.full])

    /// The share of the page its pictures cover. A strip that stands high has as much ground
    /// around it as before for whoever puts pages together.
    public var fill: Double {
        (strip.map { [$0.rect] } ?? rects).reduce(0) { $0 + $1.width * $1.height }
    }
}

/// Where every picture of a page stands, and which part of it is shown.
///
/// The photograph is the page. A picture alone is drawn as large as its
/// subject allows: it fills the phone, or all of it above the words, from its
/// upper edge or from under the clock, or the room between the words and as much
/// ground at the top, and stands whole when all of these would lose something
/// that matters. A panorama is cut to a quarter of the page and no further.
/// Several run from edge to edge with a hairline between them, and fill the
/// phone when each can give up the same small share.
public enum PageComposer {
    /// The dark line between two pictures, in points.
    public static let hairline = 2.0

    /// The least of the pull a picture keeps. Read off some four hundred
    /// pages: under this, a part of what the picture is of is gone. A little
    /// less will do where it takes away the empty band above the picture.
    static let keptAlone = 0.85
    static let keptAboveTheWords = 0.82
    static let keptInARow = 0.80
    /// The shapes a picture wider than tall may grow to when even the room is
    /// too narrow for it, the largest first.
    static let grown = [0.75, 0.8, 0.9, 1.0, 1.15]
    /// How much taller than their own height pictures that share a page may be
    /// drawn when they do not reach the edges of the phone or of the room.
    static let taller = [1.3, 1.2, 1.1]
    /// How much of a picture a thin frame of ground is worth: above or beside one
    /// alone, and above rows that all but fill the phone.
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
        guard var composition = settled(frames, shape, on: page, after: previous) else { return nil }
        func hidden(_ composition: PageComposition) -> [Double] {
            covered(by: page.island + [page.wordmark, page.menu], composition, frames, on: page)
                + [Double(facesUnderWords(composition, frames, on: page))]
        }
        // Every picture is slid under its box to where it plainly loses less of an arm, a
        // friend or an ear. The page is never another one for this, and no more of anybody
        // comes under the words or the camera.
        for (index, frame) in frames.enumerated() {
            let before = composition
            for window in CropWindow.gentler(frame, than: before.crops[index]) {
                composition.crops[index] = window
                if zip(hidden(composition), hidden(before)).allSatisfy({ $0 <= $1 + 1e-9 }) { break }
                composition = before
            }
        }
        return composition
    }

    static func settled(
        _ frames: [TemplateFrame], _ shape: PageShape, on page: PageSize, after previous: PageComposition?
    ) -> PageComposition? {
        switch (shape, frames.count) {
        case (_, 0): return nil
        case (_, 1): return gliding(frames[0], on: page) ?? alone(frames[0], on: page)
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
        func drawn(
            _ name: String, _ shape: Double, _ window: CropWindow.Solved?
        ) -> PageComposition? {
            guard let window, isSharp(frame, window.rect, width: page.width) else { return nil }
            return PageComposition(
                name, [centred(aspect: shape, on: page)], [window.rect], on: page
            )
        }
        func fitted(_ name: String, _ shape: Double) -> PageComposition? {
            drawn(name, shape, CropWindow.solve(
                frame, aspect: shape, keeping: keptAlone, isPlayed: true, betweenBands: true
            ))
        }
        func isClearOfTheCamera(_ composition: PageComposition) -> Bool {
            faces(under: page.island, atLeast: 0.5, composition, [frame], on: page) == 0
        }
        let filled = fitted("fills", page.aspect)
        if let filled, facesUnderWords(filled, [frame], on: page) == 0,
           isClearOfTheCamera(filled) {
            return filled
        }
        // All of the glass above the words, which then have their own ground, or
        // that but for the strip under the clock.
        for (name, height) in [
            ("top", page.roomBottom), ("top-nearly", page.roomBottom - page.strip),
        ] {
            let shape = page.width / height
            let window = CropWindow.solve(
                frame, aspect: shape, keeping: keptAboveTheWords, isPlayed: true,
                betweenBands: true
            )
                ?? trimmed(frame, aspect: shape, by: trimAlone)
            if let page = drawn(name, shape, window), isClearOfTheCamera(page) { return page }
        }
        if frame.aspect < PageMetrics.panorama {
            let room = page.width / page.roomHeight
            // Where the words would stand on a face, or the camera on one the
            // picture is of, the room keeps them off it.
            if let page = fitted("room", room) ?? filled { return page }
            for shape in grown where shape > room && shape < frame.aspect {
                if let page = fitted("grown", shape) { return page }
            }
            let shape = max(room, grown[0])
            if frame.isVideo, frame.aspect > 1,
               let window = CropWindow.forClip(frame, aspect: shape) {
                let seen = window.rect.width * frame.aspect
                let clip = PageComposition(
                    "clip", [centred(aspect: seen, on: page)], [window.rect], on: page
                )
                // An animal too far from somebody for one page: no less of it is seen than
                // where nobody knew that it was there.
                guard let shown = CropWindow.animalsShown(of: frame, in: window.rect)
                else { return clip }
                var unaware = frame
                unaware.framing?.animals = []
                unaware.framing?.inFront = nil
                let other = alone(unaware, on: page)
                let more = CropWindow.animalsShown(of: frame, in: other.crops[0]) ?? 0
                return more > shown + 0.05 ? other : clip
            }
        } else if let page = fitted("grown", 4 * page.aspect) {
            // A panorama is no thinner than a quarter of the page.
            return page
        }
        return PageComposition(
            "whole", [centred(aspect: frame.aspect, on: page)], [.full], on: page
        )
    }

    /// From this shape on a photograph alone may stand high and glide, so high at best, as a
    /// share of the page, and with at least so many pixels to the point.
    static let glides = 2.2
    static let glideHeights = [0.55, 0.5, 0.45]
    static let glideSharpness = 2.0

    /// A panorama as high as a tall picture, in the window it comes to rest in. Nil where a
    /// window that high would cut somebody, or be soft, and where it fills the page anyway.
    private static func gliding(_ frame: TemplateFrame, on page: PageSize) -> PageComposition? {
        guard frame.aspect >= glides, !frame.isVideo, let pixels = frame.pixelWidth,
              !RuleSwitches.isDisabled("page.panoramaGlides") else { return nil }
        let still = alone(frame, on: page)
        for share in glideHeights where still.rects[0].height < 0.8 * share {
            let shape = page.width / (share * page.height)
            guard Double(pixels) / frame.aspect >= glideSharpness * share * page.height,
                  let window = CropWindow.solve(frame, aspect: shape, keeping: 0)
            else { continue }
            var composition = PageComposition(
                "panorama", [centred(aspect: shape, on: page)], [window.rect], on: page
            )
            composition.strip = .init(rect: still.rects[0], crop: still.crops[0])
            return composition
        }
        return nil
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
    /// and else the words decide, which may not stand on a face.
    private static func lead(
        _ frames: [TemplateFrame], on page: PageSize, after previous: PageComposition?
    ) -> PageComposition? {
        guard let previous, previous.name.hasPrefix("lead") else {
            return lead(frames, below: [false, true], on: page)
        }
        let large = previous.rects.max { $0.width < $1.width }
        let wasOnTop = large?.y == previous.rects.map(\.y).min()
        // Twice the same page is better than words across a smile.
        return lead(frames, below: [wasOnTop], on: page)
            ?? lead(frames, below: [!wasOnTop], on: page)
    }

    private static func lead(
        _ frames: [TemplateFrame], below ways: [Bool], on page: PageSize
    ) -> PageComposition? {
        let strongest = frames.map(\.leads).max() ?? 0
        let leaders = frames.indices.sorted {
            let one = frames[$0].leads, other = frames[$1].leads
            return one == other ? $0 < $1 : one > other
        }.filter { frames[$0].leads >= strongest - nearlyAsStrong }
        // No page at all when the words would stand on a face in every one.
        let pages = leaders.compactMap { leader -> PageComposition? in
            let others = frames.indices.filter { $0 != leader }
            let half = page.width - hairline
            let pair = frames[others[0]].aspect + frames[others[1]].aspect
            let first = half * frames[others[0]].aspect / pair, second = half - first
            let large = page.width / frames[leader].aspect, small = half / pair
            return grow(frames, "lead", large + small, gaps: 1, on: page) { factor in
                func boxes(below: Bool, turned: Bool) -> [PageBox] {
                    let high = large * factor, low = small * factor
                    let top = page.top(ofBlock: high + low + hairline)
                    let y = below ? top : top + high + hairline
                    var boxes = frames.map { _ in PageBox(x: 0, y: 0, width: 0, height: 0) }
                    boxes[leader] = PageBox(
                        x: 0, y: below ? top + low + hairline : top, width: page.width, height: high
                    )
                    boxes[others[0]] = PageBox(
                        x: turned ? second + hairline : 0, y: y, width: first, height: low
                    )
                    boxes[others[1]] = PageBox(
                        x: turned ? 0 : first + hairline, y: y, width: second, height: low
                    )
                    return boxes
                }
                // The two change sides only where that keeps something off a face.
                return ways.map { boxes(below: $0, turned: false) }
                    + ways.map { boxes(below: $0, turned: true) }
            }
        }.filter { facesUnderWords($0, frames, on: page) == 0 }
        return pages.first { $0.name == "lead" } ?? pages.first { $0.name == "lead-nearly" }
            ?? pages.first
    }

    /// The largest page these pictures make together: they fill the phone, or
    /// all of it but a strip under the clock, or reach under all of the words,
    /// or down to them, or fill the room, or grow as far as they can within it,
    /// or stand whole.
    /// Every one gives up the same share, and no edge runs through the words.
    /// Where these would stand on a face a smaller page is taken that keeps them
    /// off it, if there is one. Nil when the pictures would have to shrink.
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
        let edges = [
            page.coveringHeight, page.roomBottom, page.roomBottom - page.strip, page.roomHeight,
        ].map { ($0 - between) / natural }
        let steps = ([nearly] + edges + taller + [1]).sorted(by: >).filter {
            $0 >= 1 && $0 < filling && page.isClear(natural * $0 + between)
        }
        var best: (written: Int, page: PageComposition)?
        for factor in [filling] + steps where factor < 1.5 {
            // Words that stood on a face at a larger size need ground of their own.
            if best != nil, natural * factor + between > page.roomBottom + 0.01 { continue }
            let ways = boxes(factor)
            var crops: [NormalizedRect] = []
            for (frame, box) in zip(frames, ways[0]) {
                let shape = box.width / box.height
                guard let window = CropWindow.solve(
                    frame, aspect: shape, keeping: keptInARow, isPlayed: true,
                    betweenBands: factor != filling
                )
                    ?? (factor == nearly
                        ? trimmed(frame, aspect: shape, by: trimInARow) : nil),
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
            let clearest = hidden.indices.min { hidden[$0] < hidden[$1] } ?? 0
            if hidden[clearest].0 < best?.written ?? .max {
                best = (hidden[clearest].0, pages[clearest])
            }
            if best?.written == 0 { break }
        }
        return best?.page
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

    /// The window that takes a thin frame of ground away, unless it takes most of
    /// somebody with it: on a small phone a tenth of a picture can be all there is of a
    /// person at its edge.
    private static func trimmed(
        _ frame: TemplateFrame, aspect: Double, by most: Double
    ) -> CropWindow.Solved? {
        guard let window = CropWindow.trimmed(frame, aspect: aspect, by: most) else { return nil }
        let people = frame.isVideo ? [] : frame.framing?.people ?? []
        let tallest = people.map(\.height).max() ?? 0
        let crop = window.rect
        /// How much of a length inside the picture lies outside the window.
        func lost(_ start: Double, _ length: Double, _ from: Double, _ kept: Double) -> Double {
            let low = max(0, start), high = min(1, start + length)
            guard high > low else { return 0 }
            return 1 - max(0, min(high, from + kept) - max(low, from)) / (high - low)
        }
        // Those `CropWindow` looks after in every other crop.
        let isCut = people.contains {
            $0.height >= 0.45 * tallest && $0.width * $0.height > 0.015
                && max(lost($0.x, $0.width, crop.x, crop.width),
                       lost($0.y, $0.height, crop.y, crop.height)) > 2.0 / 3
        }
        return isCut ? nil : window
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

    /// How many faces that matter these boxes stand on, or only those at least
    /// this large beside the largest: a good part of the face lies in them, or
    /// they run across its eyes, its nose or its mouth. Of a face as wide as
    /// half the page the caption covers a tenth, and that can be the smile.
    static func faces(
        under words: [PageBox], atLeast share: Double = 0,
        _ composition: PageComposition, _ frames: [TemplateFrame], on page: PageSize
    ) -> Int {
        drawnFaces(composition, frames, atLeast: share, on: page).count { face in
            let features = PageBox(
                x: face.x + 0.15 * face.width, y: face.y + 0.2 * face.height,
                width: 0.7 * face.width, height: 0.7 * face.height
            )
            return words.map(face.shared).reduce(0, +) > 0.15 * face.area
                || words.contains { $0.crosses(features) }
        }
    }

    /// How much of every face that matters these boxes cover, or only of what
    /// lies from the eyes down: hair and forehead may give way. A face that the
    /// edge of its photograph cuts has nothing left to give.
    private static func covered(
        by words: [PageBox], fromTheEyes: Bool = false,
        _ composition: PageComposition, _ frames: [TemplateFrame], on page: PageSize
    ) -> [Double] {
        drawnFaces(composition, frames, fromTheEyes: fromTheEyes, on: page).map { face in
            words.map(face.shared).reduce(0, +) / face.area
        }
    }

    /// Where the faces that matter lie on the page, in points.
    private static func drawnFaces(
        _ composition: PageComposition, _ frames: [TemplateFrame],
        atLeast share: Double = 0, fromTheEyes: Bool = false, on page: PageSize
    ) -> [PageBox] {
        frames.indices.flatMap { index in
            let rect = composition.rects[index], crop = composition.crops[index]
            let across = rect.width * page.width / crop.width
            let down = rect.height * page.height / crop.height
            let faces = CropWindow.facesThatMatter(in: frames[index])
            let largest = faces.map { $0.width * $0.height }.max() ?? 0
            return faces.filter { $0.width * $0.height >= share * largest }.map { face in
                let brow = fromTheEyes && face.y > 0.03 ? face.height / 4 : 0
                return PageBox(
                    x: rect.x * page.width + (face.x - crop.x) * across,
                    y: rect.y * page.height + (face.y + brow - crop.y) * down,
                    width: face.width * across, height: (face.height - brow) * down
                )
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
