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
            file.hasNoHeader && shown.contains { isMadeOut(file.asset, of: $0, in: context) }
        }.map(\.asset.stableID))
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
    typealias Place = (score: Float, zoom: Float, x: Int, y: Int)
    typealias Plane = PlateMatcher.Plane
    typealias Numbers = PlateMatcher.Numbers
    private static let lock = NSLock()
    /// A feed is arranged dozens of times over the same pictures.
    nonisolated(unsafe) private static var known: [[UInt64]: Bool] = [:]
    /// Somebody whose friends send pictures has hundreds of them beside their own of one day, and
    /// each is held against each.
    nonisolated(unsafe) private static var bench: [UInt64: Side] = [:]
    /// Whatever was made out of the other lies better on it than this at a third of the size
    /// already, and other pairs hardly ever do.
    private static let hopeless: Float = 0.45

    static func isLeftAlone(_ first: GreyPlate, _ second: GreyPlate) -> Bool {
        // Not whether the two are alike as a whole: one dark band of words is enough that they
        // are not, and the matcher then never looks at the detail.
        let pair = [first, second].sorted { $0.key < $1.key }, key = pair.map(\.key)
        if let answer = lock.withLock({ known[key] }) { return answer }
        guard let one = side(pair[0]), let two = side(pair[1]) else { return false }
        let found = shares(one, two)
        // Between what was made out of a photograph and what only shares its background, like
        // two groups before one sign, or a frame, like two cards.
        let answer = found.alike >= 0.35 && found.same >= 0.20 && found.middle >= 0.35
        lock.withLock {
            if known.count > 100_000 { known.removeAll() }
            known[key] = answer
        }
        return answer
    }

    private static func side(_ plate: GreyPlate) -> Side? {
        if let known = lock.withLock({ bench[plate.key] }) { return known }
        guard let made = plate.pixels().map(Side.init) else { return nil }
        lock.withLock {
            if bench.count >= 64 { bench.removeAll() } // Seven kilobytes a zoom, on a phone.
            bench[plate.key] = made
        }
        return made
    }

    static func clearBench() { lock.withLock { bench.removeAll() } }

    /// One of the two, and its detail at a third of the size at every zoom.
    final class Side: Sendable {
        let source: GreyPixels
        let small: [Small]

        init(_ source: GreyPixels) {
            self.source = source
            small = PlateMatcher.zooms.map { Small(PlateMatcher.detail(source, edge: 24 * $0)) }
        }
    }

    /// Sixteen places beside each other are added up at once, so there is nothing for a good way
    /// before and behind every row.
    struct Small: Sendable {
        static let gap = 48
        let width: Int
        let height: Int
        private let pixels: [Float]
        private let squares: [Float]

        init(_ plane: Plane) {
            (width, height, squares) = (plane.width, plane.height, plane.squares.map { Float($0) })
            var all = [Float](repeating: 0, count: Self.gap + (plane.width + Self.gap) * plane.height)
            for (at, pixel) in plane.pixels.enumerated() {
                all[Self.gap + at + at / plane.width * Self.gap] = pixel
            }
            pixels = all
        }

        /// What is in these columns and rows.
        @inline(__always)
        func energy(_ x0: Int, _ y0: Int, _ x1: Int, _ y1: Int) -> Float {
            let top = y0 * (width + 1), under = y1 * (width + 1)
            return squares[under + x1] - squares[top + x1] - squares[under + x0] + squares[top + x0]
        }

        /// This times `other` moved down by `dy` and to the right by `right`, by one less, and so on.
        func add(_ other: Small, _ rows: Range<Int>, _ dy: Int, from right: Int, _ sums: inout [Float]) {
            typealias Wide = SIMD16<Float>
            let size = MemoryLayout<Float>.stride
            pixels.withUnsafeBufferPointer { mine in other.pixels.withUnsafeBytes { its in
                for at in stride(from: 0, to: sums.count, by: Wide.scalarCount) {
                    var even = Wide.zero, odd = Wide.zero
                    for y in rows {
                        let row = mine.baseAddress! + Self.gap + y * (width + Self.gap)
                        let under = its.baseAddress! + size
                            * (Self.gap + (y - dy) * (other.width + Self.gap) - right + at)
                        for x in stride(from: 0, to: width, by: 2) {
                            let here = under + x * size
                            even.addProduct(Wide(repeating: row[x]), here.loadUnaligned(as: Wide.self))
                            odd.addProduct(
                                Wide(repeating: row[x + 1]), (here + size).loadUnaligned(as: Wide.self)
                            )
                        }
                    }
                    let both = even + odd
                    for lane in both.indices { sums[at + lane] = both[lane] }
                }
            } }
        }
    }

    /// Where the second lies best on the first, asked everywhere at a third of the size.
    static func landing(_ still: Side, _ moved: Side) -> Place {
        let a = still.small[0]
        var best: Place = (0, 1, 0, 0)
        for (zoom, b) in zip(PlateMatcher.zooms, moved.small) {
            for dy in 1 - b.height..<a.height {
                let y0 = max(0, dy), y1 = min(a.height, dy + b.height)
                // Half of the smaller one has to lie on the other: so many columns at least.
                let half = min(a.width * a.height, b.width * b.height), rows = 2 * (y1 - y0)
                let least = (half + rows - 1) / rows
                guard least <= min(a.width, b.width) else { continue }
                let right = a.width - least, places = right + b.width - least + 1
                var sums = [Float](repeating: 0, count: (places + 15) / 16 * 16)
                a.add(b, y0..<y1, dy, from: right, &sums)
                for place in 0..<places where sums[place] > 0 {
                    let dx = right - place, x0 = max(0, dx), x1 = min(a.width, dx + b.width)
                    let both = a.energy(x0, y0, x1, y1) * b.energy(x0 - dx, y0 - dy, x1 - dx, y1 - dy)
                    guard sums[place] * sums[place] > best.score * best.score * both else { continue }
                    best = (sums[place] / max(1e-3, both.squareRoot()), zoom, dx, dy)
                }
            }
        }
        return best
    }

    static func shares(_ one: Side, _ two: Side) -> Shares {
        var found: Shares = (0, 0, 0)
        for (still, moved) in [(one, two), (two, one)] {
            let rough = landing(still, moved)
            guard rough.score >= hopeless else { continue }
            // Then around that place at the full size, with a pixel more or less on the long edge.
            let a = PlateMatcher.detail(still.source, edge: 72), x = rough.x * 3, y = rough.y * 3
            var b = a, best: Place = (0, 1, 0, 0)
            for step in -3...3 {
                let zoom = rough.zoom + Float(step) / 72, before = best.score
                let plane = PlateMatcher.detail(moved.source, edge: 72 * zoom)
                slide(a, plane, zoom, x - 5...x + 5, y - 5...y + 5, &best)
                if best.score > before { b = plane }
            }
            let last = b.pixels.count - 1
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

    /// Moves `b` everywhere in there and takes the place where the detail agrees best.
    private static func slide(
        _ a: Plane, _ b: Plane, _ zoom: Float, _ across: ClosedRange<Int>, _ down: ClosedRange<Int>,
        _ best: inout Place
    ) {
        a.read { a in b.read { b in for dy in down {
            for dx in across {
                let x = max(0, dx)..<max(0, dx, min(a.width, dx + b.width))
                let y = max(0, dy)..<max(0, dy, min(a.height, dy + b.height))
                guard 2 * x.count * y.count >= min(a.pixels.count, b.pixels.count) else { continue }
                let score = agreement(a, b, dx, dy, x, y).value
                if score > best.score { best = (score, zoom, dx, dy) }
            }
        } } }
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
