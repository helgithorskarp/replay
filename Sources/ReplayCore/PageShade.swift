import Foundation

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
    public static let none = PageShade(top: 0, bottom: 0)

    /// The quiet least under words that stand on a picture.
    static let least = 0.35

    /// Read off the light of the pictures where the words stand. A picture
    /// whose light was never measured is taken for a white one, and so is a
    /// clip, which moves.
    static func needed(
        by composition: PageComposition, frames: [TemplateFrame], on page: PageSize
    ) -> PageShade {
        // The wordmark is large type and needs 3 to 1, the caption 4.5 to 1:
        // the brightest grey white type may stand on, as a share of white. Over
        // a white sky all of the shade is not enough for the wordmark, and it
        // reads by the shadow it carries.
        func strength(under words: PageBox, allowed: Double, at y: Double) -> Double {
            let place = words.inset(by: -8, -12)
            guard let light = brightest(in: place, composition, frames, page) else { return 0 }
            guard light > allowed else { return least }
            let shade = PageMetrics.scrimAlpha(at: y, pageHeight: page.height)
            return min(1, max(least, (1 - allowed / light) / shade))
        }
        return PageShade(
            top: strength(under: page.wordmark, allowed: 0.584, at: page.wordmarkCentre),
            bottom: strength(under: page.caption, allowed: 0.466, at: page.captionTop)
        )
    }

    /// The brightest cell of any picture under a box in points, or nil when
    /// the box stands on the bare page.
    private static func brightest(
        in box: PageBox, _ composition: PageComposition,
        _ frames: [TemplateFrame], _ page: PageSize
    ) -> Double? {
        let columns = PhotoFraming.lightColumns, rows = PhotoFraming.lightRows
        var found: Double?
        for (index, frame) in frames.enumerated() {
            let rect = composition.rects[index], crop = composition.crops[index]
            guard let across = cells(
                box.x / page.width, box.width / page.width,
                of: columns, box: (rect.x, rect.width), crop: (crop.x, crop.width)
            ), let down = cells(
                box.y / page.height, box.height / page.height,
                of: rows, box: (rect.y, rect.height), crop: (crop.y, crop.height)
            ) else { continue }
            let light = frame.framing?.light ?? []
            guard !frame.isVideo, light.count == columns * rows else { return 1 }
            for row in down {
                for column in across {
                    found = max(found ?? 0, Double(light[row * columns + column]) / 255)
                }
            }
        }
        return found
    }

    /// The cells of a picture that lie under a span of the page, along one
    /// axis, or nil when it does not reach there.
    private static func cells(
        _ start: Double, _ length: Double, of count: Int,
        box: (start: Double, length: Double), crop: (start: Double, length: Double)
    ) -> ClosedRange<Int>? {
        let from = max(start, box.start), to = min(start + length, box.start + box.length)
        guard to > from, box.length > 0 else { return nil }
        func cell(_ place: Double) -> Int {
            let seen = crop.start + (place - box.start) / box.length * crop.length
            return min(count - 1, max(0, Int(seen * Double(count))))
        }
        return cell(from)...max(cell(from), cell(to - 1e-6))
    }
}
