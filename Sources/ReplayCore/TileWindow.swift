import Foundation

/// Which part of a picture a small tile on a wall shows.
///
/// A tile is always filled. `CropWindow` decides wherever it can, so what a
/// page keeps a tile keeps too. When no window can hold everybody, nobody is
/// cut in half: whoever does not fit is left out whole.
public struct TileWindow: Hashable, Sendable {
    /// A fraction of the photograph, origin top-left.
    public let rect: NormalizedRect
    /// Whether every face, person and animal known is whole in it.
    public let keepsEverybody: Bool

    /// The best window of the shape `aspect` in this picture.
    public init(of frame: TemplateFrame, aspect: Double) {
        if let window = CropWindow.solve(frame, aspect: aspect, keeping: 0) {
            rect = window.rect
            keepsEverybody = true
            return
        }
        let sideways = aspect < frame.aspect
        let keep = sideways ? aspect / frame.aspect : frame.aspect / aspect
        let subjects = Self.subjects(of: frame).map { box -> (span: ClosedRange<Double>, area: Double) in
            let start = min(1, max(0, sideways ? box.x : box.y))
            let end = min(1, start + max(0, sideways ? box.width : box.height))
            return (start...max(start, end), box.width * box.height)
        }
        let weight = subjects.reduce(0) { $0 + $1.area }
        let middle = weight > 0
            ? subjects.reduce(0) { $0 + ($1.span.lowerBound + $1.span.upperBound) / 2 * $1.area } / weight
            : Self.restingPoint(of: frame, sideways: sideways)

        var best = (start: (1 - keep) / 2, score: -Double.infinity, cuts: false)
        for step in 0...Self.steps {
            let start = (1 - keep) * Double(step) / Double(Self.steps)
            let end = start + keep
            var score = -0.1 * weight * abs(start + keep / 2 - middle)
            if weight == 0 { score = -abs(start + keep / 2 - middle) }
            var cuts = false
            for (span, area) in subjects {
                if span.lowerBound >= start, span.upperBound <= end {
                    score += area
                } else {
                    cuts = true
                    // Half a face is worse than none.
                    if span.upperBound > start, span.lowerBound < end { score -= area }
                }
            }
            if score > best.score { best = (start, score, cuts) }
        }
        rect = sideways
            ? NormalizedRect(x: best.start, y: 0, width: keep, height: 1)
            : NormalizedRect(x: 0, y: best.start, width: 1, height: keep)
        // What was never measured may hide somebody, but nobody known is lost.
        keepsEverybody = frame.framing == nil && !best.cuts
    }

    private static let steps = 160

    /// The faces, or else the people, or else the animals.
    private static func subjects(of frame: TemplateFrame) -> [NormalizedRect] {
        let faces = (frame.framing?.faces ?? []) + (frame.hint?.faceRects ?? [])
        if !faces.isEmpty { return faces }
        guard let framing = frame.framing else { return [] }
        return framing.people.isEmpty ? framing.animals : framing.people
    }

    /// Where the eye rests in a picture of nobody.
    private static func restingPoint(of frame: TemplateFrame, sideways: Bool) -> Double {
        if let box = frame.salientBounds {
            return sideways ? box.x + box.width / 2 : box.y + box.height / 2
        }
        guard let point = frame.hint?.saliencyPoint else { return 0.5 }
        return sideways ? point.x : point.y
    }
}
