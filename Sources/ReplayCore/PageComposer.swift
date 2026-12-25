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
/// subject allows: it fills the phone, or else the room between the header and
/// the caption, and stands whole when both would lose something that matters.
/// Several run from edge to edge with a hairline between them, and fill the
/// phone when each can give up the same small share.
public enum PageComposer {
    /// The dark line between two pictures, in points.
    public static let hairline = 2.0

    /// The least of the pull a picture keeps. Read off some two hundred pages:
    /// under this, a part of what the picture is of is gone.
    static let keptAlone = 0.82
    static let keptGrown = 0.85
    static let keptInARow = 0.80
    /// The shapes a picture wider than tall may grow to when even the room is
    /// too narrow for it, the largest first.
    static let grown = [0.75, 0.8, 0.9, 1.0, 1.15]
    /// How much taller than their own height rows may be drawn, when they
    /// cannot fill the phone.
    static let taller = [1.3, 1.2, 1.1]
    /// A picture is not enlarged past this many screen pixels for one of its
    /// own, on a screen of three to the point.
    static let enlargement = 2.25

    /// The page these pictures make, or nil when they would have to shrink to
    /// share one. `mirrored` puts the leading picture below the other two.
    public static func compose(
        _ frames: [TemplateFrame], shape: PageShape, on page: PageSize = .reference,
        mirrored: Bool = false
    ) -> PageComposition? {
        switch (shape, frames.count) {
        case (_, 0): return nil
        case (_, 1): return alone(frames[0], on: page)
        case (.lead, 3): return lead(frames, on: page, mirrored: mirrored)
        default: return rows(frames, on: page)
        }
    }

    // MARK: One picture

    static func alone(_ frame: TemplateFrame, on page: PageSize) -> PageComposition {
        if let window = CropWindow.solve(frame, aspect: page.aspect, keeping: keptAlone),
           isSharp(frame, window.rect, width: page.width) {
            return PageComposition("fills", [Box(0, 0, page.width, page.height)],
                                   [window.rect], on: page)
        }
        if frame.aspect < PageMetrics.panorama {
            let room = page.width / page.roomHeight
            for shape in [room] + grown.filter({ $0 > room && $0 < frame.aspect }) {
                guard let window = CropWindow.solve(frame, aspect: shape, keeping: keptGrown),
                      isSharp(frame, window.rect, width: page.width) else { continue }
                return PageComposition(
                    shape == room ? "room" : "grown", [centred(aspect: shape, on: page)],
                    [window.rect], on: page
                )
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

    // MARK: Full-width rows

    private static func rows(_ frames: [TemplateFrame], on page: PageSize) -> PageComposition? {
        let gaps = hairline * Double(frames.count - 1)
        let heights = frames.map { page.width / $0.aspect }
        let natural = heights.reduce(0, +)
        let filling = (page.height - gaps) / natural
        let less = (taller + [(page.roomHeight - gaps) / natural])
            .filter { $0 > 1 && $0 < filling }
        for factor in [filling] + less.sorted(by: >) where factor < 1.5 {
            var crops: [NormalizedRect] = []
            for (frame, height) in zip(frames, heights) {
                guard let window = CropWindow.solve(
                    frame, aspect: page.width / (height * factor), keeping: keptInARow
                ) else { break }
                crops.append(window.rect)
            }
            guard crops.count == frames.count else { continue }
            return PageComposition(
                factor == filling ? "rows" : "rows-grown",
                stacked(heights.map { $0 * factor }, on: page), crops, on: page
            )
        }
        guard filling >= 1 else { return nil }
        return PageComposition(
            "rows-whole", stacked(heights, on: page), frames.map { _ in .full }, on: page
        )
    }

    // MARK: One leads, two follow

    /// The strongest picture across the page, the other two side by side below
    /// it, or above it when the page is mirrored.
    private static func lead(
        _ frames: [TemplateFrame], on page: PageSize, mirrored: Bool
    ) -> PageComposition? {
        let ranked = frames.indices.sorted {
            let one = frames[$0].leads, other = frames[$1].leads
            return one == other ? $0 < $1 : one > other
        }
        let pages = ranked.map { leader in
            lead(frames, leader: leader, on: page, mirrored: mirrored)
        }
        return pages.first { ($0?.fill ?? 0) > 0.99 } ?? pages[0]
    }

    private static func lead(
        _ frames: [TemplateFrame], leader: Int, on page: PageSize, mirrored: Bool
    ) -> PageComposition? {
        let others = frames.indices.filter { $0 != leader }
        let half = page.width - hairline
        let pair = frames[others[0]].aspect + frames[others[1]].aspect
        let first = half * frames[others[0]].aspect / pair
        let large = page.width / frames[leader].aspect, small = half / pair
        let filling = (page.height - hairline) / (large + small)
        func boxes(_ factor: Double) -> [Box] {
            let heights = mirrored ? [small, large] : [large, small]
            let rows = stacked(heights.map { $0 * factor }, on: page)
            let big = rows[mirrored ? 1 : 0], low = rows[mirrored ? 0 : 1]
            var placed = [Box](repeating: big, count: 3)
            placed[others[0]] = Box(0, low.y, first, low.height)
            placed[others[1]] = Box(first + hairline, low.y, half - first, low.height)
            return placed
        }
        let placed = boxes(filling)
        let crops = zip(frames, placed).compactMap { frame, box in
            CropWindow.solve(frame, aspect: box.width / box.height, keeping: keptInARow)?.rect
        }
        if crops.count == frames.count {
            return PageComposition("lead", placed, crops, on: page)
        }
        guard filling >= 1 else { return nil }
        return PageComposition(
            "lead-whole", boxes(1), frames.map { _ in .full }, on: page
        )
    }

    // MARK: Boxes

    /// A box in points on the page, origin top-left.
    fileprivate struct Box {
        let x: Double, y: Double, width: Double, height: Double
        init(_ x: Double, _ y: Double, _ width: Double, _ height: Double) {
            self.x = x
            self.y = y
            self.width = width
            self.height = height
        }
    }

    /// The largest box of this shape the page holds.
    private static func centred(aspect: Double, on page: PageSize) -> Box {
        let height = min(page.width / aspect, page.height)
        let width = min(page.width, height * aspect)
        return Box((page.width - width) / 2, page.top(ofBlock: height), width, height)
    }

    private static func stacked(_ heights: [Double], on page: PageSize) -> [Box] {
        var top = page.top(
            ofBlock: heights.reduce(0, +) + hairline * Double(heights.count - 1)
        )
        return heights.map { height in
            defer { top += height + hairline }
            return Box(0, top, page.width, height)
        }
    }

    private static func isSharp(
        _ frame: TemplateFrame, _ window: NormalizedRect, width: Double
    ) -> Bool {
        guard let pixels = frame.pixelWidth, pixels > 0 else { return true }
        return width / window.width * 3 <= enlargement * Double(pixels)
    }
}

private extension PageComposition {
    /// Boxes in points, turned into fractions of the page.
    init(
        _ name: String, _ boxes: [PageComposer.Box], _ crops: [NormalizedRect],
        on page: PageSize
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
