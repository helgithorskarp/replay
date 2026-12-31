import Foundation

/// A picture that somebody made out of a photograph: they wrote on it in another app or pasted a
/// friend into it. It lies in the library minutes later without a camera's name, too far in look
/// for a copy, and the moment would be told once as it was and once as it was made.
extension SameShot {
    /// Making one takes from a minute to a few hours. Within half a minute nobody makes
    /// anything: two such pictures are two presses.
    static let makingTakes: ClosedRange<TimeInterval> = sceneWindow...6 * 3_600

    /// Everything in the library that was made out of one of these photographs.
    static func madeOut(of photographs: Set<String>, in context: Context) -> Set<String> {
        guard !RuleSwitches.isDisabled("shot.madeOutOf") else { return [] }
        let shown = photographs.sorted().compactMap { context.assets[$0] }
        return Set(context.files.filter { file in
            file.provenance.headerProvenAbsent && shown.contains { isMadeOut(file, of: $0, in: context) }
        }.map(\.stableID))
    }

    /// Never of one that a camera signed or that somebody marked.
    static func isMadeOut(_ made: AssetRecord, of photograph: AssetRecord, in context: Context) -> Bool {
        guard makingTakes.contains(abs(made.creationDate.timeIntervalSince(photograph.creationDate))),
              made.provenance.headerProvenAbsent, !context.isLoved(made.stableID),
              made.mediaType != .video, photograph.mediaType != .video,
              !(made.isScreenshot && photograph.isScreenshot),
              let one = context.signals[made.stableID], let two = context.signals[photograph.stableID],
              // Where no camera signed either, the older without the drawn words was first.
              photograph.provenance.attestsCapture || photograph.creationDate < made.creationDate
                && (two.textRegionCount ?? 0) <= (one.textRegionCount ?? 0),
              one.look.isWithin(0.95 * 0.95, of: two.look), // What was made still looks this near.
              let first = context.plates[made.stableID], let second = context.plates[photograph.stableID]
        else { return false }
        return PlateParts.isLeftAlone(first, second)
    }
}

/// What somebody left alone of a picture still lies in the other one pixel by pixel. Two takes
/// are alike everywhere and nowhere the same. So it is asked in tiles of eight pixels.
enum PlateParts {
    /// Of the tiles with something in them. Cards of one maker share the frame, and no middle.
    typealias Shares = (alike: Float, same: Float, middle: Float)
    typealias Plane = PlateMatcher.Plane
    typealias Numbers = PlateMatcher.Numbers
    private static let lock = NSLock()
    /// A feed is arranged dozens of times over the same pictures.
    nonisolated(unsafe) private static var known: [[UInt64]: Bool] = [:]

    static func isLeftAlone(_ first: GreyPlate, _ second: GreyPlate) -> Bool {
        // Not whether the two are alike as a whole: one dark band of words is enough that they
        // are not, and the matcher then never looks at the detail.
        let pair = [first, second].sorted { $0.key < $1.key }, key = pair.map(\.key)
        if let answer = lock.withLock({ known[key] }) { return answer }
        let ladders = pair.compactMap { $0.pixels() }.map(PlateMatcher.Ladder.init)
        guard ladders.count == 2 else { return false }
        let found = shares(ladders[0], ladders[1])
        // Between what was made out of a photograph and what only shares its background, like
        // two groups before one sign, or a frame, like two cards.
        let answer = found.alike >= 0.35 && found.same >= 0.20 && found.middle >= 0.35
        lock.withLock { known[key] = answer }
        return answer
    }

    static func shares(_ one: PlateMatcher.Ladder, _ two: PlateMatcher.Ladder) -> Shares {
        var found: Shares = (0, 0, 0)
        for (still, moved) in [(one, two), (two, one)] {
            var best: (score: Float, zoom: Float, x: Int, y: Int) = (0, 1, 0, 0)
            func slide(_ size: Float, _ zoom: Float, _ across: ClosedRange<Int>, _ down: ClosedRange<Int>) {
                still.detail(zoom: size).read { a in moved.detail(zoom: zoom * size).read { b in for dy in down {
                    for dx in across {
                        let x = max(0, dx)..<max(0, dx, min(a.width, dx + b.width))
                        let y = max(0, dy)..<max(0, dy, min(a.height, dy + b.height))
                        guard 2 * x.count * y.count >= min(a.pixels.count, b.pixels.count) else { continue }
                        let score = agreement(a, b, dx, dy, x, y).value
                        if score > best.score { best = (score, zoom, dx, dy) }
                    }
                } } }
            }
            // Everywhere at a third of the size, then around that place at the full one, with a
            // pixel more or less on the long edge.
            for zoom in PlateMatcher.zooms { slide(1 / 3, zoom, -48...24, -48...24) }
            let zoom = best.zoom, x = best.x * 3, y = best.y * 3
            best.score = 0
            for step in -3...3 { slide(1, zoom + Float(step) / 72, x - 5...x + 5, y - 5...y + 5) }
            let a = still.detail(zoom: 1), b = moved.detail(zoom: best.zoom), last = b.pixels.count - 1
            // A picture that was cut by a hair lies between the pixels, so by halves too.
            for (right, below) in [(0, 0), (1, 0), (0, b.width), (1, b.width)] {
                let half = Plane(width: b.width, height: b.height, pixels: (0...last).map { at in
                    [0, right, below, right + below].reduce(0) { $0 + b.pixels[min(at + $1, last)] / 4 }
                }, hasSums: false)
                for at in 0..<9 {
                    let here = a.read { a in half.read { tiles(a, $0, best.x + at % 3 - 1, best.y + at / 3 - 1) } }
                    if here.alike + here.same > found.alike + found.same { found = here }
                }
            }
        }
        return found
    }

    private static func tiles(_ a: Numbers, _ b: Numbers, _ dx: Int, _ dy: Int) -> Shares {
        let left = max(0, dx), top = max(0, dy)
        let across = max(0, min(a.width, dx + b.width) - left) / 8
        let down = max(0, min(a.height, dy + b.height) - top) / 8
        var found: Shares = (0, 0, 0), all: Float = 0, inside: Float = 0
        for at in 0..<across * down {
            let column = at % across, row = at / across, x = left + column * 8, y = top + row * 8
            let its = agreement(a, b, dx, dy, x..<x + 8, y..<y + 8)
            guard its.most >= 22 else { continue }
            let isInside: Float = (across / 4..<across - across / 4).contains(column)
                && (down / 4..<down - down / 4).contains(row) ? 1 : 0
            (all, inside) = (all + 1, inside + isInside)
            if its.value >= 0.90 { (found.alike, found.middle) = (found.alike + 1, found.middle + isInside) }
            if its.value >= 0.95 { found.same += 1 }
        }
        guard all >= 12, inside > 0 else { return (0, 0, 0) } // Too little to say anything by.
        return (found.alike / all, found.same / all, found.middle / inside)
    }

    /// How well one part of the detail agrees, and how much there is in the fuller of the two.
    private static func agreement(
        _ a: Numbers, _ b: Numbers, _ dx: Int, _ dy: Int, _ columns: Range<Int>, _ rows: Range<Int>
    ) -> (value: Float, most: Float) {
        let x0 = columns.lowerBound, x1 = columns.upperBound, y0 = rows.lowerBound, y1 = rows.upperBound
        let mine = PlateMatcher.window(a.squares, a.width, x0, y0, x1, y1)
        let its = PlateMatcher.window(b.squares, b.width, x0 - dx, y0 - dy, x1 - dx, y1 - dy)
        let shared = PlateMatcher.product(a, b, dx, dy, x0, y0, x1, y1)
        return (Float(shared / max(1e-3, (mine * its).squareRoot())), Float(max(mine, its)))
    }
}
