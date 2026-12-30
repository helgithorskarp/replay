import Foundation

/// How a photograph that has its page to itself comes to rest where the page was composed.
public struct StillMotion: Hashable, Sendable {
    /// So many times its own size around its own middle, and that far off its place, as
    /// shares of the whole photograph.
    public struct Stand: Hashable, Sendable {
        public let scale, x, y: Double
        public static let atRest = Stand(scale: 1, x: 0, y: 0)
    }

    /// The first while the page arrives, the last is at rest.
    public let stands: [Stand]
    /// When it is at each of them, from 0 to 1.
    public var times = [0.0, 1]
    public let seconds: Double

    /// More than this is seen as an effect, and less is not worth it.
    static let largest = 1.05, least = 1.02

    /// A little larger at first, around whoever is in it, else around where people look.
    /// What no crop may lose is there from the beginning, with its air. Nil when that leaves
    /// no room, and of a photograph nobody has measured.
    public static func settling(_ frame: TemplateFrame, in shown: NormalizedRect) -> StillMotion? {
        guard !RuleSwitches.isDisabled("page.stillSettles"), !frame.isVideo,
              let framing = frame.framing else { return nil }
        let subject = [
            CropWindow.peopleThatMatter(in: framing.people), CropWindow.facesThatMatter(in: frame),
            framing.animals + CropWindow.animalsInFront(in: framing),
        ].first { !$0.isEmpty } ?? []
        // Letters that can be read; `CropWindow` keeps its edges off the same ones.
        let words = framing.words.filter { $0.height >= 0.025 }

        func along(_ sideways: Bool) -> (place: Double, most: Double) {
            func span(_ box: NormalizedRect) -> ClosedRange<Double> {
                sideways ? box.x...(box.x + max(0, box.width)) : box.y...(box.y + max(0, box.height))
            }
            let shown = span(shown)
            let sought = (subject.isEmpty
                ? strongest(sideways ? framing.attentionColumns : framing.attentionRows)
                : subject.map(span)).filter(shown.overlaps)
            let low = max(shown.lowerBound, sought.map(\.lowerBound).min() ?? 0)
            let high = min(shown.upperBound, sought.map(\.upperBound).max() ?? 1)
            let place = (low + high) / 2
            let held = (held(of: frame, sideways: sideways) + words.map(span)).filter(shown.overlaps)
            // How much larger until one of these leaves what is shown.
            return (place, held.reduce(largest) { most, held in
                let before = place - max(shown.lowerBound, held.lowerBound)
                let after = min(shown.upperBound, held.upperBound) - place
                return min(most, before > 0 ? (place - shown.lowerBound) / before : most,
                           after > 0 ? (shown.upperBound - place) / after : most)
            })
        }
        let (x, y) = (along(true), along(false)), scale = min(x.most, y.most)
        guard scale >= least else { return nil }
        let start = Stand(
            scale: scale, x: (x.place - 0.5) * (1 - scale), y: (y.place - 0.5) * (1 - scale)
        )
        return StillMotion(stands: [start, .atRest], seconds: 7)
    }

    /// A panorama from the end that is farther from where it comes to rest to the other one,
    /// and back to there. The longer it is, the longer it takes.
    public static func gliding(_ picture: PagePicture) -> StillMotion? {
        guard let window = picture.tall?.crop, window.width < 1 else { return nil }
        let end = 1 - window.width, first = window.x > end / 2 ? 0 : end, last = end - first
        func stand(_ x: Double) -> Stand { Stand(scale: 1, x: window.x - x, y: 0) }
        let way = end, back = 1.5 * abs(window.x - last)
        let isBack = back > 0.05 * way
        return StillMotion(
            stands: [stand(first), stand(isBack ? last : window.x)] + (isBack ? [.atRest] : []),
            times: isBack ? [0, way / (way + back), 1] : [0, 1],
            seconds: min(14, max(8, 5 + 2 * (way + back) / window.width))
        )
    }

    /// Where the pull on the eye is at least three fifths of the strongest.
    private static func strongest(_ pull: [UInt8]) -> [ClosedRange<Double>] {
        let least = max(1, 0.6 * Double(pull.max() ?? 0)), step = 1 / Double(max(1, pull.count))
        return pull.indices.filter { Double(pull[$0]) >= least }
            .map { Double($0) * step...Double($0 + 1) * step }
    }

    /// What a crop has to keep along one side: the smallest window `CropWindow` still finds.
    private static func held(of frame: TemplateFrame, sideways: Bool) -> [ClosedRange<Double>] {
        var frame = frame
        frame.framing?.words = []
        func window(_ kept: Double) -> ClosedRange<Double>? {
            CropWindow.solve(
                frame, aspect: sideways ? frame.aspect * kept : frame.aspect / kept, keeping: 0
            ).map { sideways ? $0.rect.x...($0.rect.x + kept) : $0.rect.y...($0.rect.y + kept) }
        }
        // A sliver is given to every crop, whatever it cuts.
        var enough = 1 - CropWindow.sliver - 0.001, little = 0.01
        guard var smallest = window(enough) else { return [0...1] }
        guard window(little) == nil else { return [] }
        while enough - little > 0.001 {
            let kept = (enough + little) / 2
            if let found = window(kept) { (enough, smallest) = (kept, found) } else { little = kept }
        }
        return [smallest]
    }
}
