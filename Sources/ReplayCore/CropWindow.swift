import Foundation

/// Which part of a photograph a box on the page shows.
///
/// A crop takes from two sides only, left and right or top and bottom. It may
/// not touch a face, a person or an animal, nor run through a line of letters,
/// and it has to keep nearly all of what pulls the eye. When no window of the
/// wanted shape can do that there is none, and the photograph is drawn whole.
public enum CropWindow {
    public struct Solved: Hashable, Sendable {
        /// A fraction of the photograph, origin top-left.
        public let rect: NormalizedRect
        /// The share of what pulls the eye that is still in it.
        public let pull: Double
    }

    /// A crop this small needs nobody's leave: what it could cut, the edge of
    /// the picture has cut already.
    public static let sliver = 0.04

    /// The best window of the shape `aspect`, or nil when a window of that
    /// shape loses something that matters or less than `least` of the pull
    /// stays in it.
    public static func solve(
        _ frame: TemplateFrame, aspect: Double, keeping least: Double
    ) -> Solved? {
        solve(frame, frame.framing, aspect: aspect, keeping: least)
    }

    /// The window a wide clip is seen through when nothing else fits. Nobody
    /// framed a clip the way one frames a photograph, so only a face, at any
    /// moment the scan looked at, may refuse it.
    public static func forClip(_ frame: TemplateFrame, aspect: Double) -> Solved? {
        var framing = frame.framing ?? PhotoFraming()
        framing.people = []
        framing.animals = []
        framing.words = []
        return solve(frame, framing, aspect: aspect, keeping: 0)
    }

    /// The window that takes a few per cent off so that no thin frame of ground
    /// stays around a page. A hand, a foot or a paw at the edge may give way to that.
    /// A face, the top of a head and a line of letters may not. Of a clip nobody
    /// looked at, the faces the scan found are known.
    public static func trimmed(
        _ frame: TemplateFrame, aspect: Double, by most: Double
    ) -> Solved? {
        let kept = min(aspect / frame.aspect, frame.aspect / aspect)
        guard kept >= 1 - most,
              let framing = frame.framing ?? (frame.isVideo ? PhotoFraming() : nil)
        else { return nil }
        return solve(frame, framing, aspect: aspect, keeping: 0, isTrim: true)
    }

    private static func solve(
        _ frame: TemplateFrame, _ framing: PhotoFraming?, aspect: Double, keeping least: Double,
        isTrim: Bool = false
    ) -> Solved? {
        let sideways = aspect < frame.aspect
        let keep = sideways ? aspect / frame.aspect : frame.aspect / aspect
        func window(at start: Double) -> NormalizedRect {
            sideways
                ? NormalizedRect(x: start, y: 0, width: keep, height: 1)
                : NormalizedRect(x: 0, y: start, width: 1, height: keep)
        }
        guard keep < 1 - 1e-6 else { return Solved(rect: .full, pull: 1) }
        let isSliver = keep >= 1 - sliver
        guard let framing else {
            return isSliver ? Solved(rect: window(at: (1 - keep) / 2), pull: 1) : nil
        }

        let held = musts(of: frame, framing, sideways: sideways, isTrim: isTrim)
        let first = held.map(\.lowerBound).min() ?? 1
        let last = held.map(\.upperBound).max() ?? 0
        var low = max(0, last - keep), high = min(1 - keep, first)
        if low > high {
            guard isSliver else { return nil }
            low = min(max(0, (low + high) / 2), 1 - keep)
            high = low
        }

        let attention = Profile(sideways ? framing.attentionColumns : framing.attentionRows)
        let objects = Profile(sideways ? framing.objectColumns : framing.objectRows)
        let letters = lines(of: framing, sideways: sideways)
        // Beside a face that looks away there is more head than its box says.
        let heads = !sideways ? [] : facesThatMatter(framing.faces + frame.faces).map {
            span($0, sideways: true, before: 0.35, after: 0.35)
        }
        typealias Place = (start: Double, score: Double, pull: Double, cut: Int)
        var best: Place?, gentlest: Place?
        for step in 0...steps {
            let start = low + (high - low) * Double(step) / Double(steps)
            let end = start + keep
            if !isSliver, letters.contains(where: { line in
                line.contains(start) && start > 0.002 || line.contains(end) && end < 0.998
            }) { continue }
            let looked = attention.share(from: start, to: end)
            let stood = objects.share(from: start, to: end)
            // Of two windows that show as much, the one whose edges pass beside
            // things and not through them, and the one nearer the middle: the
            // person who took the picture put it there.
            let cut = (start > 0.01 ? objects.height(at: start) : 0)
                + (end < 0.99 ? objects.height(at: end) : 0)
            let score = (looked + stood) / 2 - 0.1 * cut - 0.15 * abs(start + keep / 2 - 0.5)
            let place: Place = (start, score, min(looked, stood), heads.count {
                $0.lowerBound < start - 1e-9 || $0.upperBound > end + 1e-9
            })
            if score > best?.score ?? -.infinity { best = place }
            if place.pull >= least,
               gentlest.map({ (place.cut, -score) < ($0.cut, -$0.score) }) ?? true {
                gentlest = place
            }
        }
        // The best place decides: a worse one with more pull in it would be a
        // way round the refusal.
        guard let best, best.pull >= least || isSliver else { return nil }
        // Where there is one, of those that keep enough the one that cuts no head.
        let place = gentlest ?? best
        return Solved(rect: window(at: place.start), pull: place.pull)
    }

    /// Whether this window leaves every face all but a tenth of what the
    /// photograph shows of it. A sliver of a picture can be a good part of a
    /// small face at its edge.
    static func sparesFaces(of frame: TemplateFrame, _ window: NormalizedRect) -> Bool {
        func shown(_ face: NormalizedRect, in part: NormalizedRect) -> Double {
            max(0, min(face.x + face.width, part.x + part.width) - max(face.x, part.x))
                * max(0, min(face.y + face.height, part.y + part.height) - max(face.y, part.y))
        }
        return facesThatMatter(in: frame).allSatisfy {
            shown($0, in: .full) - shown($0, in: window) <= 0.1 * area($0)
        }
    }

    private static let steps = 160

    /// The faces of a picture without those in the crowd behind.
    static func facesThatMatter(in frame: TemplateFrame) -> [NormalizedRect] {
        facesThatMatter(frame.framing.map(\.faces) ?? frame.faces)
    }

    private static func facesThatMatter(_ faces: [NormalizedRect]) -> [NormalizedRect] {
        let biggest = faces.map(area).max() ?? 0
        return faces.filter { area($0) >= 0.12 * biggest }
    }

    private static func area(_ box: NormalizedRect) -> Double { box.width * box.height }

    /// What a box takes of one axis with so much of its own length before and
    /// after it. Inside the picture, wherever the box says it is.
    private static func span(
        _ box: NormalizedRect, sideways: Bool, before: Double, after: Double
    ) -> ClosedRange<Double> {
        let start = sideways ? box.x : box.y
        let length = max(0, sideways ? box.width : box.height)
        let low = min(1, max(0, start - before * length))
        return low...max(low, min(1, start + (1 + after) * length))
    }

    /// What has to stay in, along the axis that is cropped, with the room it
    /// needs to look comfortable there.
    private static func musts(
        of frame: TemplateFrame, _ framing: PhotoFraming, sideways: Bool, isTrim: Bool
    ) -> [ClosedRange<Double>] {
        func span(
            _ box: NormalizedRect, before: Double, after: Double
        ) -> ClosedRange<Double> {
            Self.span(box, sideways: sideways, before: before, after: after)
        }
        let faces = framing.faces + frame.faces
        // Hair and chin belong to a face.
        var held = facesThatMatter(faces).map {
            sideways ? span($0, before: 0.2, after: 0.2) : span($0, before: 0.35, after: 0.15)
        }
        let animals = framing.animals.filter { area($0) > 0.01 }
        if isTrim {
            // One that lies along the edge would lose more of itself than its paws.
            held += animals.map { span($0, before: sideways ? -0.13 : 0, after: -0.13) }
            return sideways ? held : held + framing.people.map { span($0, before: 0, after: -1) }
        }
        let tallest = framing.people.map(\.height).max() ?? 0
        held += framing.people.filter {
            $0.height >= 0.45 * tallest && area($0) > 0.015
        }.map { person in
            let face = faces.filter(person.contains(centreOf:)).map(\.height).max()
            // How much of a person may go on either side. A shoulder may, of
            // somebody near; of a whole figure that is a hand. Where no face
            // was found nobody knows which end of the box the person is.
            let loss = face.map { $0 < 0.13 * person.height ? 0.06 : 0.33 } ?? 0.16
            let foot = face == nil || loss < 0.1 ? 0.1 : 0.5
            return sideways
                ? span(person, before: -loss, after: -loss) : span(person, before: 0, after: -foot)
        }
        held += animals.map { span($0, before: -0.05, after: -0.05) }
        return held
    }

    /// Letters big enough to read on the page. An edge may pass beside a line,
    /// never through it.
    private static func lines(
        of framing: PhotoFraming, sideways: Bool
    ) -> [ClosedRange<Double>] {
        framing.words.filter { $0.height >= 0.025 }.map {
            let start = sideways ? $0.x : $0.y
            let length = sideways ? $0.width : $0.height
            return (start + 0.06 * length)...(start + 0.94 * length)
        }
    }

    /// How the pull is spread along one side of a photograph.
    private struct Profile {
        private let sums: [Double]
        private let bins: [UInt8]

        init(_ bins: [UInt8]) {
            self.bins = bins
            // A little pull lies everywhere; it says nothing.
            let floor = 0.08 * Double(bins.max() ?? 0)
            var total = 0.0
            sums = [0] + bins.map {
                total += max(0, Double($0) - floor)
                return total
            }
        }

        /// All of it when there is nothing to lose.
        func share(from: Double, to: Double) -> Double {
            guard let total = sums.last, total > 0 else { return 1 }
            return (upTo(to) - upTo(from)) / total
        }

        /// How much of it lies at this place, the strongest being 1.
        func height(at position: Double) -> Double {
            guard let most = bins.max(), most > 0 else { return 0 }
            return Double(bins[min(bins.count - 1, max(0, Int(position * Double(bins.count))))])
                / Double(most)
        }

        private func upTo(_ position: Double) -> Double {
            let place = min(1, max(0, position)) * Double(sums.count - 1)
            let bin = min(Int(place), sums.count - 2)
            return sums[bin] + (place - Double(bin)) * (sums[bin + 1] - sums[bin])
        }
    }
}

private extension NormalizedRect {
    func contains(centreOf other: NormalizedRect) -> Bool {
        let x = other.x + other.width / 2, y = other.y + other.height / 2
        return x >= self.x && x <= self.x + width && y >= self.y && y <= self.y + height
    }
}
