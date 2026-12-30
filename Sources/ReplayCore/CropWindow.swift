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
    ///
    /// - Parameter isPlayed: a page plays a clip, so whoever is in it at another moment
    ///   counts as well. Everywhere else its still stands for it.
    /// - Parameter betweenBands: the page leaves ground above or below what it shows. One
    ///   that is filled, and a small tile, do not.
    public static func solve(
        _ frame: TemplateFrame, aspect: Double, keeping least: Double, isPlayed: Bool = false,
        betweenBands: Bool = false
    ) -> Solved? {
        var framing = frame.framing
        if !isPlayed { framing?.peopleInFilm = nil }
        return solve(frame, framing, aspect: aspect, keeping: least, betweenBands: betweenBands)
    }

    /// The window a wide clip is seen through when nothing else fits. Nobody
    /// framed a clip the way one frames a photograph, so only a face or somebody,
    /// at any moment that was looked at, may refuse it. Then it is as wide as all
    /// of them need, with the dog beside them and no line of letters cut through. There
    /// is none when that is the whole clip, or when nobody has looked through it: then
    /// only a face counts.
    public static func forClip(_ frame: TemplateFrame, aspect: Double) -> Solved? {
        let still = frame.framing ?? PhotoFraming()
        var framing = still
        framing.animals = []
        framing.inFront = nil
        framing.words = []
        if framing.peopleInFilm == nil { framing.people = [] }
        if let window = solve(frame, framing, aspect: aspect, keeping: 0) { return window }
        guard let people = everybody(in: framing) else { return nil }
        // Then they need all of themselves. Of somebody known by the face alone that is
        // the hair and the shoulders beside it.
        let held = people.map { span($0, sideways: true, before: 0, after: 0) }
            + facesThatMatter(framing.faces + frame.faces).map {
                span($0, sideways: true, before: 1, after: 1)
            }
            + animals(in: frame).map { span($0, sideways: true, before: 0.05, after: 0.05) }
        guard var first = held.map(\.lowerBound).min(), var last = held.map(\.upperBound).max()
        else { return nil }
        let lines = still.words.filter { $0.height >= readable }
        func isCut(_ line: NormalizedRect, at edge: Double) -> Bool {
            line.x < edge - 1e-9 && edge + 1e-9 < line.x + line.width
        }
        while let line = lines.first(where: { isCut($0, at: first) }) { first = line.x }
        while let line = lines.first(where: { isCut($0, at: last) }) { last = line.x + line.width }
        (first, last) = (max(0, first), min(1, last))
        guard last - first < 1 - 1e-6 else { return nil }
        return Solved(
            rect: NormalizedRect(x: first, y: 0, width: last - first, height: 1),
            pull: Profile(framing.attentionColumns).share(from: first, to: last)
        )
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
        isTrim: Bool = false, betweenBands: Bool = false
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

        var best: Place?, gentlest: Place?
        for place in places(
            for: keep, of: frame, framing, sideways: sideways, isTrim: isTrim, isSliver: isSliver,
            betweenBands: betweenBands
        ) {
            if place.score > best?.score ?? -.infinity { best = place }
            if place.pull >= least,
               gentlest.map({ (place.cut, -place.score) < ($0.cut, -$0.score) }) ?? true {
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

    private typealias Place = (start: Double, score: Double, pull: Double, cut: Int)

    /// Where a window of the share `keep` may start.
    private static func places(
        for keep: Double, of frame: TemplateFrame, _ framing: PhotoFraming,
        sideways: Bool, isTrim: Bool, isSliver: Bool, betweenBands: Bool = false,
        holding more: [ClosedRange<Double>] = []
    ) -> [Place] {
        let held = musts(of: frame, framing, sideways: sideways, isTrim: isTrim) + more
        let first = held.map(\.lowerBound).min() ?? 1
        let last = held.map(\.upperBound).max() ?? 0
        var low = max(0, last - keep), high = min(1 - keep, first)
        if low > high {
            guard isSliver else { return [] }
            low = min(max(0, (low + high) / 2), 1 - keep)
            high = low
        }

        let attention = Profile(sideways ? framing.attentionColumns : framing.attentionRows)
        let objects = Profile(sideways ? framing.objectColumns : framing.objectRows)
        let letters = lines(of: framing, sideways: sideways)
        // Between bands, and wider than the glass of any iPhone, a picture wins nothing by
        // an edge through what people look at, with a part of that outside.
        let isStrict = betweenBands && sideways && !frame.isVideo && frame.aspect * keep > 0.57
        // Beside a face that looks away there is more head than its box says.
        let heads = !sideways ? [] : facesThatMatter(framing.faces + frame.faces).map {
            span($0, sideways: true, before: 0.35, after: 0.35)
        }
        return (0...steps).compactMap { step in
            let start = low + (high - low) * Double(step) / Double(steps)
            let end = start + keep
            if !isSliver, letters.contains(where: { line in
                line.contains(start) && start > 0.002 || line.contains(end) && end < 0.998
            }) { return nil }
            if isStrict,
               attention.height(at: start) >= lookedAt && attention.share(from: 0, to: start) > 0.05
                || attention.height(at: end - 1e-9) >= lookedAt
                && attention.share(from: end, to: 1) > 0.05 { return nil }
            let looked = attention.share(from: start, to: end)
            let stood = objects.share(from: start, to: end)
            // Of two windows that show as much, the one whose edges pass beside
            // things and not through them, and the one nearer the middle: the
            // person who took the picture put it there.
            let cut = (start > 0.01 ? objects.height(at: start) : 0)
                + (end < 0.99 ? objects.height(at: end) : 0)
            let score = (looked + stood) / 2 - 0.1 * cut - 0.15 * abs(start + keep / 2 - 0.5)
            return (start, score, min(looked, stood), heads.count {
                $0.lowerBound < start - 1e-9 || $0.upperBound > end + 1e-9
            })
        }
    }

    /// The windows as large as this one that lose less of something people look at, and of
    /// nothing that is known in the photograph more. The one that loses least comes first,
    /// among equals the nearest. Empty where it is best as it is, and of a clip, which moves.
    static func gentler(_ frame: TemplateFrame, than window: NormalizedRect) -> [NormalizedRect] {
        guard let framing = frame.framing, !frame.isVideo, window.width < 1 - 1e-6 else { return [] }
        let keep = window.width, things = known(in: frame, framing)
        let gaze = Profile(framing.attentionColumns)
        let first = window.x, seen = gaze.share(from: first, to: first + keep)
        let before = things.map { $0.lost(from: first, keep) }
        guard zip(things, before).contains(where: { $0.isLookedAt && $1 > leastWon }) else { return [] }
        let grid = (0...steps).map { Double($0) / Double(steps) * (1 - keep) }
        let ends = things.flatMap { [$0.span.lowerBound, $0.span.upperBound - keep] }
        var found: [(lost: Double, away: Double, start: Double)] = []
        for start in grid + ends where start >= 0 && start <= 1 - keep {
            // Nor less of what people look at and nobody has a name for.
            guard gaze.share(from: start, to: start + keep) >= seen - hair else { continue }
            let after = things.map { $0.lost(from: start, keep) }
            // Whoever is not on the page does not come in by half.
            guard zip(things, zip(before, after)).allSatisfy({ thing, lost in
                lost.1 <= lost.0 + hair
                    && (lost.0 < thing.length - 1e-9 || lost.1 > lost.0 - hair || lost.1 < 1e-9)
            }) else { continue }
            let looked = things.indices.filter { things[$0].isLookedAt }
            guard looked.contains(where: { before[$0] - after[$0] > leastWon }) else { continue }
            let left = looked.reduce(0) { $0 + after[$1] }
            found.append(((left * 1_000).rounded(), abs(start - first), start))
        }
        return found.sorted(by: <).map {
            NormalizedRect(x: $0.start, y: window.y, width: keep, height: window.height)
        }
    }

    /// Shares of a photograph's width: what nobody sees go, and the least worth moving for.
    private static let hair = 0.005, leastWon = 0.01

    /// Something of a photograph from left to right.
    private struct Known {
        let span: ClosedRange<Double>, isLookedAt: Bool
        var length: Double { span.upperBound - span.lowerBound }
        /// How much of it is outside a window that starts here.
        func lost(from start: Double, _ keep: Double) -> Double {
            length - max(0, min(span.upperBound, start + keep) - max(span.lowerBound, start))
        }
    }

    /// Everything that is known in a photograph.
    private static func known(in frame: TemplateFrame, _ framing: PhotoFraming) -> [Known] {
        let gaze = Profile(framing.attentionColumns)
        func all(_ box: NormalizedRect, _ air: Double = 0, isLookedAt: Bool = false) -> Known {
            Known(span: span(box, sideways: true, before: air, after: air), isLookedAt: isLookedAt)
        }
        /// Either side by itself, where one is not to pay for the other.
        func sides(_ box: NormalizedRect, _ air: Double = 0, isLookedAt: Bool = false) -> [Known] {
            let span = all(box, air).span, middle = (span.lowerBound + span.upperBound) / 2
            return [span.lowerBound...middle, middle...span.upperBound]
                .map { Known(span: $0, isLookedAt: isLookedAt) }
        }
        func isLookedAt(_ box: NormalizedRect) -> Bool {
            stride(from: max(0, box.x), through: min(1, box.x + box.width), by: 0.01)
                .contains { gaze.height(at: $0) >= lookedAt }
        }
        let faces = framing.faces + frame.faces, near = facesThatMatter(faces)
        let people = peopleThatMatter(in: framing.people).filter { area($0) > 0.015 }
        let hands = hands(of: people, near, framing)
        var things = (faces + framing.people + framing.words).map { all($0) }
        things += (hands ?? []).map { Known(span: $0, isLookedAt: true) }
        // Of somebody alone a shoulder may go for a hand.
        things += people.flatMap {
            hands == nil ? sides($0, isLookedAt: isLookedAt($0)) : [all($0, isLookedAt: isLookedAt($0))]
        }
        // Behind a face that looks away is more of the head, and long hair beside any. How
        // far those reach who are known by the face alone nobody knows, but beside others
        // seen from head to foot a small face has a body too, with arms.
        let tallest = people.map(\.height).max() ?? 0
        things += near.flatMap { face -> [Known] in
            if framing.people.contains(where: { $0.contains(centreOf: face) }) { return sides(face, 0.8) }
            return sides(face, 1.5)
                + (face.height < 0.2 * tallest ? [all(face, 3, isLookedAt: true)] : [])
        }
        // An ear can stand far out of the box of an animal, at either end of it.
        return things + (framing.animals + (framing.inFront ?? [])).flatMap {
            sides($0, 0.05, isLookedAt: isLookedAt($0)) + sides($0, 0.15)
        }
    }

    /// What somebody alone whose face is seen holds or points at: people look there too,
    /// beside the face. A rise of the pull to two fifths of the strongest, down to a
    /// quarter of its own height. Nil of anybody else.
    private static func hands(
        of people: [NormalizedRect], _ faces: [NormalizedRect], _ framing: PhotoFraming
    ) -> [ClosedRange<Double>]? {
        // Beside one of several it can as well be what lies behind them, and one box can be
        // round two. One face can have been found twice.
        guard people.count == 1, let face = faces.max(by: { area($0) < area($1) }),
              people[0].contains(centreOf: face), faces.allSatisfy(face.contains(centreOf:))
        else { return nil }
        let bins = framing.attentionColumns, most = Double(bins.max() ?? 0)
        func isIn(_ box: NormalizedRect, with air: Double, _ index: Int) -> Bool {
            let place = (Double(index) + 0.5) / Double(bins.count)
            return abs(place - box.x - box.width / 2) <= (0.5 + air) * box.width
        }
        return bins.indices.compactMap { index in
            let own = bins[index]
            guard own > 0, Double(own) >= 0.4 * most, isIn(people[0], with: 0, index),
                  !isIn(face, with: 0.3, index), bins[max(0, index - 1)] <= own,
                  bins[min(bins.count - 1, index + 1)] <= own else { return nil }
            func foot(_ step: Int) -> Int {
                var end = index
                while bins.indices.contains(end + step), bins[end + step] <= bins[end],
                      Double(bins[end + step]) > 0.25 * Double(own) { end += step }
                return end
            }
            return Double(foot(-1)) / Double(bins.count)...Double(foot(1) + 1) / Double(bins.count)
        }
    }

    /// The windows with the share `keep` of the height of what a page shows of a
    /// photograph, the best first. None cuts what `solve` would not cut, and there is
    /// none of a photograph that nobody measured.
    public static func lower(
        _ frame: TemplateFrame, in shown: NormalizedRect, to keep: Double
    ) -> [Solved] {
        guard keep < 1 - 1e-6 else { return [Solved(rect: shown, pull: 1)] }
        let part = frame.part(shown)
        guard let framing = part.framing else { return [] }
        // A small face may be a newborn's, not one in the crowd.
        let faces = (framing.faces + part.faces).map { span($0, sideways: false, before: 0.35, after: 0.15) }
        return places(
            for: keep, of: part, framing, sideways: false, isTrim: false, isSliver: false,
            holding: subjects(in: framing.attentionRows) + faces
        ).sorted { $0.score > $1.score }.map {
            Solved(rect: NormalizedRect(
                x: shown.x, y: shown.y + $0.start * shown.height,
                width: shown.width, height: keep * shown.height
            ), pull: $0.pull)
        }
    }

    /// What people look at: every rise of the pull to two fifths of the strongest, down
    /// to half of its own height. What somebody holds is often one under the face.
    private static func subjects(in bins: [UInt8]) -> [ClosedRange<Double>] {
        let most = Double(bins.max() ?? 0)
        return bins.indices.compactMap { index in
            let own = Double(bins[index])
            guard own > 0, own >= 0.4 * most else { return nil }
            var low = index, high = index
            while low > 0, Double(bins[low - 1]) > own / 2 { low -= 1 }
            while high < bins.count - 1, Double(bins[high + 1]) > own / 2 { high += 1 }
            guard bins[low...high].max() == bins[index] else { return nil }
            return Double(low) / Double(bins.count)...Double(high + 1) / Double(bins.count)
        }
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

    /// The share of the strongest pull from which people look at a place.
    private static let lookedAt = 0.6

    /// The faces of a picture without those in the crowd behind.
    static func facesThatMatter(in frame: TemplateFrame) -> [NormalizedRect] {
        facesThatMatter(frame.framing.map(\.faces) ?? frame.faces)
    }

    private static func facesThatMatter(_ faces: [NormalizedRect]) -> [NormalizedRect] {
        let biggest = faces.map(area).max() ?? 0
        return faces.filter { area($0) >= 0.12 * biggest }
    }

    /// The people of a photograph, or of one moment of a clip, without those far behind:
    /// much smaller than the nearest, or a sixth as high as the picture where the nearest
    /// were not found. How near somebody stood at another moment says nothing about it.
    public static func peopleThatMatter(in moment: [NormalizedRect]) -> [NormalizedRect] {
        let tallest = moment.map(\.height).max() ?? 0
        return moment.filter { $0.height >= 0.45 * tallest && area($0) > 0.005 }
    }

    /// Those of a clip that was looked through, on its still and later. Who matters is
    /// asked in each moment.
    private static func everybody(in framing: PhotoFraming) -> [NormalizedRect]? {
        framing.peopleInFilm.map { peopleThatMatter(in: framing.people) + $0 }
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
        // Somebody as high in a panorama as in any other picture is a small part of it.
        let share = frame.aspect >= PageMetrics.panorama ? frame.aspect * 3 / 4 : 1
        let animals = framing.animals.filter { area($0) * share > 0.01 }
        held += animalsInFront(in: framing).filter {
            area($0) * share > 0.01 && !isRow($0, in: frame)
        }.map { spared($0, framing, sideways: sideways) }
        if isTrim {
            // One that lies along the edge would lose more of itself than its paws.
            held += animals.map { span($0, before: sideways ? -0.13 : 0, after: -0.13) }
            return sideways ? held : held
                + (everybody(in: framing) ?? framing.people).map { span($0, before: 0, after: -1) }
        }
        let people = everybody(in: framing)
            ?? peopleThatMatter(in: framing.people).filter { area($0) * share > 0.015 }
        held += people.map { person in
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

    /// Everybody with four legs or wings who can be seen well. A row of them is a view.
    private static func animals(in frame: TemplateFrame) -> [NormalizedRect] {
        guard let framing = frame.framing else { return [] }
        return (framing.animals + animalsInFront(in: framing).filter { !isRow($0, in: frame) })
            .filter { area($0) > 0.01 }
    }

    /// How much of the animals a window as high as the picture shows. Nil where there is none.
    static func animalsShown(of frame: TemplateFrame, in window: NormalizedRect) -> Double? {
        let animals = animals(in: frame), all = animals.map(\.width).reduce(0, +)
        guard all > 0 else { return nil }
        return animals.map {
            max(0, min($0.x + $0.width, window.x + window.width) - max($0.x, window.x))
        }.reduce(0, +) / all
    }

    /// The animals among what stands in front, where no cat or dog was found: whatever has
    /// nobody in it. Of a flock only the near ones count.
    static func animalsInFront(in framing: PhotoFraming) -> [NormalizedRect] {
        guard framing.animals.isEmpty, let inFront = framing.inFront else { return [] }
        let animals = peopleThatMatter(in: inFront).filter { animal in
            !(framing.faces + framing.people).contains(where: animal.contains(centreOf:))
        }
        let largest = animals.map(area).max() ?? 0
        return animals.count > 3 ? animals.filter { area($0) >= largest / 2 } : animals
    }

    /// Whatever is longer than any animal and wider than half the picture is a row of them.
    private static func isRow(_ animal: NormalizedRect, in frame: TemplateFrame) -> Bool {
        animal.width >= 0.5 && animal.width * frame.aspect >= 2.5 * animal.height
    }

    /// What has to stay of an animal of which nobody knows where its head is. Where people
    /// look nothing goes, and elsewhere an eighth: that is a tail or a back. One from edge
    /// to edge the camera has cut already, or it is a portrait, and a quarter may go.
    private static func spared(
        _ animal: NormalizedRect, _ framing: PhotoFraming, sideways: Bool
    ) -> ClosedRange<Double> {
        let gaze = Profile(sideways ? framing.attentionColumns : framing.attentionRows)
        let whole = span(animal, sideways: sideways, before: 0, after: 0)
        let length = whole.upperBound - whole.lowerBound
        let most = length < 0.85 ? 0.13 : 0.25
        /// Inwards from one end, a hundredth of its length at a time.
        func kept(from end: Double, _ inwards: Double) -> Double {
            let steps = stride(from: 0, through: most, by: 0.01).map { end + inwards * $0 * length }
            return steps.prefix { gaze.height(at: $0) < 0.15 }.last ?? end
        }
        return kept(from: whole.lowerBound, 1)...kept(from: whole.upperBound, -1)
    }

    /// The height of letters that can be read on the page.
    private static let readable = 0.025

    /// Letters big enough to read on the page. An edge may pass beside a line,
    /// never through it.
    private static func lines(
        of framing: PhotoFraming, sideways: Bool
    ) -> [ClosedRange<Double>] {
        framing.words.filter { $0.height >= readable }.map {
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

private extension TemplateFrame {
    /// What a page shows of it, as a photograph of its own.
    func part(_ shown: NormalizedRect) -> TemplateFrame {
        func seen(_ boxes: [NormalizedRect]) -> [NormalizedRect] {
            boxes.map {
                NormalizedRect(
                    x: ($0.x - shown.x) / shown.width, y: ($0.y - shown.y) / shown.height,
                    width: $0.width / shown.width, height: $0.height / shown.height
                )
            }.filter { $0.x < 1 && $0.x + $0.width > 0 && $0.y < 1 && $0.y + $0.height > 0 }
        }
        func rows(_ bins: [UInt8]) -> [UInt8] {
            bins.indices.map { index in
                let row = shown.y + (Double(index) + 0.5) / Double(bins.count) * shown.height
                return bins[min(bins.count - 1, Int(row * Double(bins.count)))]
            }
        }
        // Of a clip nobody looked at, the faces the scan found are known.
        let known = framing ?? (isVideo ? PhotoFraming() : nil)
        return TemplateFrame(
            aspect: aspect * shown.width / shown.height, faces: seen(faces),
            framing: known.map {
                PhotoFraming(
                    faces: seen($0.faces), people: seen($0.people), animals: seen($0.animals),
                    inFront: $0.inFront.map(seen), words: seen($0.words),
                    attentionRows: rows($0.attentionRows), objectRows: rows($0.objectRows)
                )
            }
        )
    }
}

private extension NormalizedRect {
    func contains(centreOf other: NormalizedRect) -> Bool {
        let x = other.x + other.width / 2, y = other.y + other.height / 2
        return x >= self.x && x <= self.x + width && y >= self.y && y <= self.y + height
    }
}
