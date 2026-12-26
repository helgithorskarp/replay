import Foundation

/// How much of the two shades behind the words a page needs: 1 is the shade
/// that makes white type readable over a white photograph, 0 is none.
public struct PageShade: Hashable, Sendable {
    public var top: Double
    public var bottom: Double
    /// How far above the words the lower one ends, in points.
    public var reach: Double

    /// `reach` is what the strength asks for unless something else is said.
    public init(top: Double, bottom: Double, reach: Double? = nil) {
        self.top = top
        self.bottom = bottom
        self.reach = reach ?? PageMetrics.reach(at: bottom)
    }

    public static let full = PageShade(top: 1, bottom: 1)
    public static let none = PageShade(top: 0, bottom: 0)

    /// The least shade under a caption on a picture, and the light up to which
    /// there is none. The light was measured in cells larger than a lamp.
    static let leastUnderWords = 0.55
    static let night = 0.12

    /// Read off the light of the pictures where the words stand. A picture
    /// whose light was never measured is taken for a white one, and so is a
    /// clip, which moves.
    static func needed(
        by composition: PageComposition, frames: [TemplateFrame], on page: PageSize
    ) -> PageShade {
        func light(under box: PageBox) -> Double {
            brightest(in: box.inset(by: -8, -12), composition, frames, page) ?? 0
        }
        // As much as keeps the picture that dark behind the words. The caption
        // needs 4.5 to 1, the wordmark and the clock, which are large type, 3 to 1.
        func strength(_ light: Double, brightest most: Double, at y: Double) -> Double {
            guard light > most else { return 0 }
            // A little darker than has to be: a spot smaller than a letter is
            // brighter than the patch it was measured in.
            return min(1, (1 - 0.95 * most / light) / PageMetrics.scrimAlpha(at: y, on: page))
        }
        let top = ([page.wordmark] + page.status).map {
            strength(light(under: $0), brightest: 0.5, at: $0.middle)
        }
        let caption = light(under: page.caption)
        return PageShade(
            top: top.max() ?? 0,
            bottom: caption < night ? 0
                : max(leastUnderWords, strength(caption, brightest: 0.4, at: page.captionTop)),
            // What moves would show a long rise as a veil.
            reach: frames.contains(where: \.isVideo) ? PageMetrics.nearReach : nil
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
