import Foundation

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
        _ frames: [TemplateFrame], shape: PageShape, pageAspect: Double, mirrored: Bool = false
    ) -> PageComposition? {
        let page = Page(height: PageMetrics.width / max(1e-9, pageAspect))
        switch (shape, frames.count) {
        case (_, 0): return nil
        case (_, 1): return alone(frames[0], on: page)
        case (.lead, 3): return lead(frames, on: page, mirrored: mirrored)
        default: return rows(frames, on: page)
        }
    }

    struct Page {
        let width = PageMetrics.width
        let height: Double
        var aspect: Double { width / height }
        /// The room between the header and the caption.
        var room: Double { PageMetrics.stageHeight * height / PageMetrics.height }
    }

    // MARK: One picture

    private static func alone(_ frame: TemplateFrame, on page: Page) -> PageComposition {
        if let window = CropWindow.solve(frame, aspect: page.aspect, keeping: keptAlone),
           isSharp(frame, window.rect, width: page.width) {
            return PageComposition("fills", boxes: [Box(0, 0, page.width, page.height)],
                                   crops: [window.rect], on: page)
        }
        if frame.aspect < PageMetrics.panorama {
            let room = page.width / page.room
            for shape in [room] + grown where shape < frame.aspect || shape == room {
                guard let window = CropWindow.solve(frame, aspect: shape, keeping: keptGrown),
                      isSharp(frame, window.rect, width: page.width) else { continue }
                return PageComposition(
                    shape == room ? "room" : "grown",
                    boxes: [centred(height: page.width / shape, on: page)],
                    crops: [window.rect], on: page
                )
            }
            // Nobody framed a clip the way one frames a photograph.
            if frame.isVideo, frame.aspect > 1, let window = TemplateCropSolver.window(
                frame: frame, slotAspect: grown[0], minimumKeep: 0
            ) {
                return PageComposition(
                    "grown", boxes: [centred(height: page.width / grown[0], on: page)],
                    crops: [window.rect], on: page
                )
            }
        }
        return PageComposition(
            "whole", boxes: [centred(aspect: frame.aspect, on: page)], crops: [.full], on: page
        )
    }

    // MARK: Full-width rows

    private static func rows(_ frames: [TemplateFrame], on page: Page) -> PageComposition? {
        let gaps = hairline * Double(frames.count - 1)
        let heights = frames.map { page.width / $0.aspect }
        let natural = heights.reduce(0, +)
        let filling = (page.height - gaps) / natural
        let less = (taller + [(page.room - gaps) / natural]).filter { $0 > 1 && $0 < filling }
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
                boxes: stacked(heights.map { $0 * factor }, width: page.width, on: page),
                crops: crops, on: page
            )
        }
        guard filling >= 1 else { return nil }
        return PageComposition(
            "rows-whole", boxes: stacked(heights, width: page.width, on: page),
            crops: frames.map { _ in .full }, on: page
        )
    }

    // MARK: One leads, two follow

    /// The strongest picture across the page, the other two side by side below
    /// it, or above it when the page is mirrored.
    private static func lead(
        _ frames: [TemplateFrame], on page: Page, mirrored: Bool
    ) -> PageComposition? {
        let ranked = frames.indices.sorted {
            let one = frames[$0].leads, other = frames[$1].leads
            return one == other ? $0 < $1 : one > other
        }
        let pages = ranked.map { leader in
            lead(frames, leader: leader, on: page, mirrored: mirrored)
        }
        return pages.first { ($0?.fill ?? 0) > 0.999 } ?? pages[0]
    }

    private static func lead(
        _ frames: [TemplateFrame], leader: Int, on page: Page, mirrored: Bool
    ) -> PageComposition? {
        let others = frames.indices.filter { $0 != leader }
        let half = page.width - hairline
        let pair = frames[others[0]].aspect + frames[others[1]].aspect
        let first = half * frames[others[0]].aspect / pair
        let large = page.width / frames[leader].aspect, small = half / pair
        let filling = (page.height - hairline) / (large + small)
        func boxes(_ factor: Double) -> [Box] {
            let heights = mirrored ? [small, large] : [large, small]
            let rows = stacked(heights.map { $0 * factor }, width: page.width, on: page)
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
            return PageComposition("lead", boxes: placed, crops: crops, on: page)
        }
        guard filling >= 1 else { return nil }
        return PageComposition(
            "lead-whole", boxes: boxes(1), crops: frames.map { _ in .full }, on: page
        )
    }

    // MARK: Boxes

    /// A box in points on the page, origin top-left.
    struct Box {
        let x: Double, y: Double, width: Double, height: Double
        init(_ x: Double, _ y: Double, _ width: Double, _ height: Double) {
            self.x = x
            self.y = y
            self.width = width
            self.height = height
        }
    }

    private static func centred(height: Double, on page: Page) -> Box {
        let height = min(height, page.height)
        return Box(
            0, PageMetrics.blockTop(blockHeight: height, pageHeight: page.height),
            page.width, height
        )
    }

    private static func centred(aspect: Double, on page: Page) -> Box {
        let drawn = PageShape.fitted(aspect, page.width, page.height)
        return Box(
            (page.width - drawn.width) / 2,
            PageMetrics.blockTop(blockHeight: drawn.height, pageHeight: page.height),
            drawn.width, drawn.height
        )
    }

    private static func stacked(_ heights: [Double], width: Double, on page: Page) -> [Box] {
        let block = heights.reduce(0, +) + hairline * Double(heights.count - 1)
        var top = PageMetrics.blockTop(blockHeight: block, pageHeight: page.height)
        return heights.map { height in
            defer { top += height + hairline }
            return Box((page.width - width) / 2, top, width, height)
        }
    }

    private static func isSharp(
        _ frame: TemplateFrame, _ window: NormalizedRect, width: Double
    ) -> Bool {
        guard let pixels = frame.pixelWidth, pixels > 0 else { return true }
        return width / window.width * 3 <= enlargement * Double(pixels)
    }
}

extension PageComposition {
    /// Boxes in points, turned into fractions of the page.
    fileprivate init(
        _ name: String, boxes: [PageComposer.Box], crops: [NormalizedRect], on page: PageComposer.Page
    ) {
        let rects = boxes.map {
            NormalizedRect(
                x: $0.x / page.width, y: $0.y / page.height,
                width: $0.width / page.width, height: $0.height / page.height
            )
        }
        self.init(
            templateName: name, plateStyle: .card, plateColor: .neutral,
            rects: rects, crops: crops,
            fill: rects.reduce(0) { $0 + $1.width * $1.height },
            keep: crops.map { $0.width * $0.height }.min() ?? 1, silhouette: name
        )
    }
}

/// How much of the two shades behind the words a page needs: 1 is the shade
/// that makes white type readable over a white photograph, 0 is none.
public struct PageShade: Codable, Hashable, Sendable {
    public var top: Double
    public var bottom: Double

    public init(top: Double, bottom: Double) {
        self.top = top
        self.bottom = bottom
    }

    public static let full = PageShade(top: 1, bottom: 1)

    /// The quiet least under words that stand on a picture.
    static let least = 0.35

    /// Read off the light of the pictures where the words stand. A picture
    /// whose light was never measured is taken for a white one, and so is a
    /// clip, which moves.
    static func needed(by composition: PageComposition, frames: [TemplateFrame], pageAspect: Double) -> PageShade {
        let height = PageMetrics.width / max(1e-9, pageAspect)
        let foot = PageMetrics.height - PageMetrics.captionTop
        // The wordmark is large type and needs 3 to 1, the caption 4.5 to 1:
        // the brightest grey white type may stand on, as a share of white.
        let top = strength(
            brightest(in: NormalizedRect(x: 18, y: 50, width: 90, height: 60), composition, frames, height),
            allowed: 0.584, shade: 0.24
        )
        let bottom = strength(
            brightest(in: NormalizedRect(x: 18, y: height - foot - 24, width: 170, height: foot - 32), composition, frames, height),
            allowed: 0.466, shade: 0.54
        )
        return PageShade(top: top, bottom: bottom)
    }

    private static func strength(_ light: Double?, allowed: Double, shade: Double) -> Double {
        guard let light else { return 0 }
        guard light > allowed else { return least }
        return min(1, max(least, (1 - allowed / light) / shade))
    }

    /// The brightest cell of any picture under a box in points, or nil when
    /// the box stands on the bare page.
    private static func brightest(
        in box: NormalizedRect, _ composition: PageComposition, _ frames: [TemplateFrame], _ pageHeight: Double
    ) -> Double? {
        var found: Double?
        for index in composition.rects.indices where frames.indices.contains(index) {
            let rect = composition.rects[index], crop = composition.crops[index]
            let x0 = max(box.x / PageMetrics.width, rect.x), x1 = min((box.x + box.width) / PageMetrics.width, rect.x + rect.width)
            let y0 = max(box.y / pageHeight, rect.y), y1 = min((box.y + box.height) / pageHeight, rect.y + rect.height)
            guard x1 > x0, y1 > y0 else { continue }
            let light = frames[index].framing?.light ?? []
            guard !frames[index].isVideo, light.count == PhotoFraming.lightColumns * PhotoFraming.lightRows
            else { return 1 }
            func cell(_ value: Double, _ start: Double, _ size: Double, _ from: Double, _ part: Double, _ count: Int) -> Int {
                min(count - 1, max(0, Int((from + (value - start) / size * part) * Double(count))))
            }
            let columns = cell(x0, rect.x, rect.width, crop.x, crop.width, PhotoFraming.lightColumns)
                ... cell(x1 - 1e-6, rect.x, rect.width, crop.x, crop.width, PhotoFraming.lightColumns)
            let rows = cell(y0, rect.y, rect.height, crop.y, crop.height, PhotoFraming.lightRows)
                ... cell(y1 - 1e-6, rect.y, rect.height, crop.y, crop.height, PhotoFraming.lightRows)
            for row in rows { for column in columns {
                found = max(found ?? 0, Double(light[row * PhotoFraming.lightColumns + column]) / 255)
            } }
        }
        return found
    }
}
