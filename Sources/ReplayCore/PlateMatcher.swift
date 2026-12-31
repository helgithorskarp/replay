import Foundation

/// How alike two plates are once one has been slid and zoomed onto the other.
struct PlateMatch: Sendable, Equatable {
    /// Correlation of the small grey images at the best placement. Cheap, and
    /// enough to say "no": it cannot say "yes", because two unrelated pictures
    /// with a bright sky line up to .85.
    var coarse: Float
    /// Correlation of the local detail around the same placement. This is the
    /// one that separates a retake from a lookalike.
    var fine: Float

    static let none = PlateMatch(coarse: -1, fine: 0)
}

/// Slides one plate over another at eleven zoom steps each way, then checks
/// the detail around the few best places it landed.
///
/// Written with plain loops over eight floats at a time and no frameworks: a
/// Fourier transform is slower than the direct sum at these sizes. A feed asks for
/// thousands of comparisons while somebody waits, so the loops run over plain memory. In
/// what order they add up is part of the answer.
enum PlateMatcher {
    /// Long edge of the image that is slid everywhere, at every zoom.
    static let roughEdge: Float = 12
    /// Long edge of the image that is slid around where the rough one landed.
    static let coarseEdge: Float = 24
    /// Long edge of the image whose detail is checked.
    static let fineEdge: Float = 72
    /// Below this the coarse pass already knows the pictures differ.
    static let coarseGate: Float = 0.70
    /// Detail this far below any verdict is not refined further.
    static let hopeless: Float = 0.15
    /// The overlap has to cover this much of the smaller picture...
    static let minimumOverlap: Float = 0.5
    /// ...and this much of a whole plate, or a panorama's thin strip matches
    /// anything with a horizon.
    static let minimumArea: Float = 0.375
    static let zooms: [Float] = [
        1, 1.06, 1.13, 1.2, 1.28, 1.36, 1.45, 1.55, 1.66, 1.8, 2
    ]

    /// One picture at one size, with the running sums that make a window's
    /// mean and spread a constant-time question.
    struct Plane {
        let width: Int
        let height: Int
        let pixels: [Float]
        /// Empty where only the spread is asked for: the detail has no light left in it.
        let sums: [Double]
        let squares: [Double]

        init(width: Int, height: Int, pixels: [Float], hasSums: Bool = true) {
            self.width = width
            self.height = height
            self.pixels = pixels
            let stride = width + 1, count = stride * (height + 1)
            func added(_ number: (Double) -> Double) -> [Double] {
                [Double](unsafeUninitializedCapacity: count) { all, written in
                    all.initialize(repeating: 0)
                    written = count
                    pixels.withUnsafeBufferPointer { pixels in
                        for y in 0..<height {
                            var row = 0.0
                            for x in 0..<width {
                                row += number(Double(pixels[y * width + x]))
                                let at = (y + 1) * stride + x + 1
                                all[at] = all[at - stride] + row
                            }
                        }
                    }
                }
            }
            sums = hasSums ? added { $0 } : []
            squares = added { $0 * $0 }
        }

        /// Its numbers for as long as `body` runs.
        func read<T>(_ body: (Numbers) -> T) -> T {
            pixels.withUnsafeBufferPointer { pixels in
                sums.withUnsafeBufferPointer { sums in
                    squares.withUnsafeBufferPointer { squares in
                        body(Numbers(
                            width: width, height: height, pixels: pixels, sums: sums,
                            squares: squares
                        ))
                    }
                }
            }
        }
    }

    struct Numbers {
        let width: Int
        let height: Int
        let pixels: UnsafeBufferPointer<Float>
        let sums: UnsafeBufferPointer<Double>
        let squares: UnsafeBufferPointer<Double>
    }

    /// A plate at every zoom, made once and used for every pair it is in.
    final class Ladder: @unchecked Sendable {
        /// `rough[k]` is the picture at `zooms[k]`.
        let rough: [Plane]
        private let source: GreyPixels
        private let lock = NSLock()
        private var coarses: [Int: Plane] = [:]
        private var details: [Float: Plane] = [:]

        init(_ source: GreyPixels) {
            self.source = source
            rough = zooms.map { plain(source, edge: roughEdge * $0) }
        }

        /// Both are made when a pair asks. Neighbours in one sitting line up at the same
        /// few zooms, and most plates are never asked at all.
        func coarse(_ step: Int) -> Plane {
            lock.lock()
            let known = coarses[step]
            lock.unlock()
            if let known { return known }
            let made = plain(source, edge: coarseEdge * zooms[step])
            lock.lock()
            coarses[step] = made
            lock.unlock()
            return made
        }

        func detail(zoom: Float) -> Plane {
            lock.lock()
            let known = details[zoom]
            lock.unlock()
            if let known { return known }
            let made = PlateMatcher.detail(source, edge: fineEdge * zoom)
            lock.lock()
            details[zoom] = made
            lock.unlock()
            return made
        }
    }

    private struct Placement: Equatable {
        var score: Float
        var zoom: Float
        /// The second picture is the one that was enlarged.
        var enlargesSecond: Bool
        var dx: Int
        var dy: Int

        func isSamePlace(as other: Placement) -> Bool {
            zoom == other.zoom && enlargesSecond == other.enlargesSecond
                && dx == other.dx && dy == other.dy
        }
    }

    static func match(_ first: Ladder, _ second: Ladder) -> PlateMatch {
        var best: [Placement] = []
        var unzoomed: Placement?
        for (step, zoom) in zooms.enumerated() {
            for enlargesSecond in step == 0 ? [true] : [true, false] {
                let one = enlargesSecond ? 0 : step, two = enlargesSecond ? step : 0
                // Everywhere at half the size, then around the landing place
                // at the full one: the same answer for a tenth of the sums.
                guard let landing = slide(
                    first.rough[one], second.rough[two], edge: roughEdge
                ), landing.score >= coarseGate - 0.2,
                var found = slide(
                    first.coarse(one), second.coarse(two), edge: coarseEdge,
                    around: (landing.dx * 2, landing.dy * 2)
                ) else { continue }
                found.zoom = zoom
                found.enlargesSecond = enlargesSecond
                if step == 0 { unzoomed = found }
                best.append(found)
            }
        }
        best.sort { $0.score > $1.score }
        guard let coarse = best.first?.score else { return .none }
        guard coarse >= coarseGate else { return PlateMatch(coarse: coarse, fine: 0) }

        var places = Array(best.prefix(4).filter { $0.score >= coarse - 0.12 })
        if let unzoomed, unzoomed.score > 0,
           !places.contains(where: { $0.isSamePlace(as: unzoomed) }) {
            places.append(unzoomed)
        }
        var fine: Float = 0
        for place in places {
            fine = max(fine, inspect(first, second, around: place))
        }
        return PlateMatch(coarse: coarse, fine: fine)
    }

    // MARK: Coarse

    private static func slide(
        _ a: Plane, _ b: Plane, edge: Float, around place: (x: Int, y: Int)? = nil
    ) -> Placement? {
        a.read { a in b.read { b in slide(a, b, edge: edge, around: place) } }
    }

    private static func slide(
        _ a: Numbers, _ b: Numbers, edge: Float, around place: (x: Int, y: Int)?
    ) -> Placement? {
        let need = max(
            minimumOverlap * Float(min(a.width * a.height, b.width * b.height)),
            minimumArea * edge * edge
        )
        var across = (1 - b.width)...(a.width - 1)
        var down = (1 - b.height)...(a.height - 1)
        if let place {
            across = across.clamped(to: (place.x - 2)...(place.x + 2))
            down = down.clamped(to: (place.y - 2)...(place.y + 2))
        }
        var best = Placement(score: -1, zoom: 1, enlargesSecond: true, dx: 0, dy: 0)
        for dy in down {
            let y0 = max(0, dy), y1 = min(a.height, dy + b.height)
            guard Float((y1 - y0) * min(a.width, b.width)) >= need else { continue }
            for dx in across {
                let x0 = max(0, dx), x1 = min(a.width, dx + b.width)
                let count = Double((x1 - x0) * (y1 - y0))
                guard Float(count) >= need else { continue }
                let sumA = window(a.sums, a.width, x0, y0, x1, y1)
                let sumB = window(b.sums, b.width, x0 - dx, y0 - dy, x1 - dx, y1 - dy)
                let spreadA = window(a.squares, a.width, x0, y0, x1, y1)
                    - sumA * sumA / count
                let spreadB = window(
                    b.squares, b.width, x0 - dx, y0 - dy, x1 - dx, y1 - dy
                ) - sumB * sumB / count
                // A window with nothing in it correlates with everything.
                guard spreadA >= 4 * count, spreadB >= 4 * count else { continue }
                let shared = product(a, b, dx, dy, x0, y0, x1, y1)
                    - sumA * sumB / count
                let score = Float(shared / (spreadA * spreadB).squareRoot())
                if score > best.score {
                    best.score = score
                    best.dx = dx
                    best.dy = dy
                }
            }
        }
        return best.score > -1 ? best : nil
    }

    // MARK: Fine

    private static func inspect(
        _ first: Ladder, _ second: Ladder, around place: Placement
    ) -> Float {
        let ratio = fineEdge / coarseEdge
        let area = coarseEdge * coarseEdge * minimumArea * ratio * ratio
        let base = first.coarse(0)
        // The middle of the first picture stays put while the zoom is nudged.
        let middleX = Float(base.width) / 2, middleY = Float(base.height) / 2
        let reach = 4
        var best: Float = 0
        for nudge in [Float(1), 0.95, 1.05] {
            // A twentieth of zoom sharpens a match. It never makes one.
            if nudge != 1, best < hopeless { break }
            let zoom = place.zoom * nudge
            let a = first.detail(zoom: place.enlargesSecond ? 1 : zoom)
            let b = second.detail(zoom: place.enlargesSecond ? zoom : 1)
            let x: Float, y: Float
            if place.enlargesSecond {
                x = middleX - (middleX - Float(place.dx)) * nudge
                y = middleY - (middleY - Float(place.dy)) * nudge
            } else {
                x = (middleX + Float(place.dx)) * nudge - middleX
                y = (middleY + Float(place.dy)) * nudge - middleY
            }
            let startX = Int((x * ratio).rounded()), startY = Int((y * ratio).rounded())
            let need = max(
                minimumOverlap * Float(min(a.width * a.height, b.width * b.height)),
                area
            )
            best = max(best, a.read { a in b.read { b in
                likeness(
                    a, b, across: (startX - reach)...(startX + reach),
                    down: (startY - reach)...(startY + reach), need: need
                )
            } })
        }
        return best
    }

    /// The best the detail of the two agrees when `b` is moved this far. Zero is none.
    private static func likeness(
        _ a: Numbers, _ b: Numbers, across: ClosedRange<Int>, down: ClosedRange<Int>,
        need: Float
    ) -> Float {
        var best: Float = 0
        for dy in down {
            let y0 = max(0, dy), y1 = min(a.height, dy + b.height)
            guard y1 > y0 else { continue }
            for dx in across {
                let x0 = max(0, dx), x1 = min(a.width, dx + b.width)
                guard x1 > x0, Float((x1 - x0) * (y1 - y0)) >= need else { continue }
                let energyA = window(a.squares, a.width, x0, y0, x1, y1)
                let energyB = window(
                    b.squares, b.width, x0 - dx, y0 - dy, x1 - dx, y1 - dy
                )
                let shared = product(a, b, dx, dy, x0, y0, x1, y1)
                best = max(best, Float(
                    shared / (max(energyA, 1e-3) * max(energyB, 1e-3)).squareRoot()
                ))
            }
        }
        return best
    }

    // MARK: Sums

    @inline(__always)
    private static func window(
        _ sums: UnsafeBufferPointer<Double>, _ width: Int,
        _ x0: Int, _ y0: Int, _ x1: Int, _ y1: Int
    ) -> Double {
        let stride = width + 1
        return sums[y1 * stride + x1] - sums[y0 * stride + x1]
            - sums[y1 * stride + x0] + sums[y0 * stride + x0]
    }

    /// Sum of a times b over the part of `a` that `b`, moved by (dx, dy), covers.
    @inline(__always)
    private static func product(
        _ a: Numbers, _ b: Numbers, _ dx: Int, _ dy: Int,
        _ x0: Int, _ y0: Int, _ x1: Int, _ y1: Int
    ) -> Double {
        let left = UnsafeRawPointer(a.pixels.baseAddress!)
        let right = UnsafeRawPointer(b.pixels.baseAddress!)
        let size = MemoryLayout<Float>.stride
        let count = x1 - x0
        var total = 0.0
        for y in y0..<y1 {
            var p = left + (y * a.width + x0) * size
            var q = right + ((y - dy) * b.width + x0 - dx) * size
            var wide = SIMD8<Float>.zero
            var done = 0
            while done + 8 <= count {
                wide.addProduct(
                    p.loadUnaligned(as: SIMD8<Float>.self),
                    q.loadUnaligned(as: SIMD8<Float>.self)
                )
                p += 8 * size
                q += 8 * size
                done += 8
            }
            var row = wide.sum()
            while done < count {
                row += p.load(as: Float.self) * q.load(as: Float.self)
                p += size
                q += size
                done += 1
            }
            total += Double(row)
        }
        return total
    }

    // MARK: Pictures

    private static func plain(_ source: GreyPixels, edge: Float) -> Plane {
        let (width, height, pixels) = resized(source, edge: edge)
        return Plane(width: width, height: height, pixels: pixels)
    }

    /// The picture with its light taken out: what is left is where things are,
    /// so the same view an exposure apart still matches itself.
    private static func detail(_ source: GreyPixels, edge: Float) -> Plane {
        var (width, height, pixels) = resized(source, edge: edge)
        let light = blurred(pixels, width, height, sigma: 1.6)
        for i in pixels.indices { pixels[i] -= light[i] }
        let energy = blurred(pixels.map { $0 * $0 }, width, height, sigma: 3.2)
        for i in pixels.indices { pixels[i] /= (energy[i] + 16).squareRoot() }
        return Plane(width: width, height: height, pixels: pixels, hasSums: false)
    }

    private static func resized(
        _ source: GreyPixels, edge: Float
    ) -> (Int, Int, [Float]) {
        let longest = Float(max(source.width, source.height))
        let width = max(6, Int((Float(source.width) * edge / longest).rounded()))
        let height = max(6, Int((Float(source.height) * edge / longest).rounded()))
        let across = Taps.of(from: source.width, to: width)
        let down = Taps.of(from: source.height, to: height)
        let narrow = [Float](unsafeUninitializedCapacity: width * source.height) { all, written in
            source.values.withUnsafeBufferPointer { values in
                across.weights.withUnsafeBufferPointer { weights in
                    for y in 0..<source.height {
                        for x in 0..<width {
                            let from = y * source.width + across.starts[x]
                            var value: Float = 0
                            for at in 0..<across.counts[x] {
                                value += weights[x * across.most + at] * values[from + at]
                            }
                            all.initializeElement(at: y * width + x, to: value)
                        }
                    }
                }
            }
            written = width * source.height
        }
        var result = [Float](repeating: 0, count: width * height)
        result.withUnsafeMutableBufferPointer { result in
            narrow.withUnsafeBufferPointer { narrow in
                for y in 0..<height {
                    for at in 0..<down.counts[y] {
                        add(
                            narrow.baseAddress! + (down.starts[y] + at) * width,
                            down.weights[y * down.most + at],
                            to: result.baseAddress! + y * width, count: width
                        )
                    }
                }
            }
        }
        return (width, height, result)
    }

    /// target += weight * source, for one row.
    @inline(__always)
    private static func add(
        _ source: UnsafePointer<Float>, _ weight: Float,
        to target: UnsafeMutablePointer<Float>, count: Int
    ) {
        for x in 0..<count { target[x] += weight * source[x] }
    }

    /// Which old pixels a new one is made of, and how much of each. The same few sizes are
    /// asked for all the time.
    private final class Taps: Sendable {
        let starts: [Int]
        let counts: [Int]
        /// `most` for every new pixel, though the ones at an edge may have fewer.
        let weights: [Float]
        let most: Int

        private init(_ taps: [(start: Int, weights: [Float])]) {
            starts = taps.map(\.start)
            counts = taps.map(\.weights.count)
            let most = counts.max() ?? 0
            self.most = most
            weights = taps.flatMap {
                $0.weights + [Float](repeating: 0, count: most - $0.weights.count)
            }
        }

        private struct Sizes: Hashable {
            let old: Int
            let new: Int
        }
        private static let lock = NSLock()
        nonisolated(unsafe) private static var known: [Sizes: Taps] = [:]

        static func of(from old: Int, to new: Int) -> Taps {
            lock.lock()
            defer { lock.unlock() }
            let sizes = Sizes(old: old, new: new)
            if let taps = known[sizes] { return taps }
            let taps = Taps(PlateMatcher.taps(from: old, to: new))
            if known.count > 4_000 { known.removeAll() }
            known[sizes] = taps
            return taps
        }
    }

    /// Area average going down, linear going up.
    private static func taps(
        from old: Int, to new: Int
    ) -> [(start: Int, weights: [Float])] {
        let ratio = Float(old) / Float(new)
        let support = ratio >= 1 ? ratio / 2 : 1
        return (0..<new).map { index in
            let center = (Float(index) + 0.5) * ratio
            let start = max(0, Int((center - support).rounded(.down)))
            let end = min(old - 1, Int((center + support).rounded(.up)))
            var weights = (start...max(start, end)).map { at -> Float in
                ratio >= 1
                    ? max(0, min(center + ratio / 2, Float(at) + 1)
                        - max(center - ratio / 2, Float(at)))
                    : max(0, 1 - abs(Float(at) + 0.5 - center))
            }
            let total = weights.reduce(0, +)
            if total > 0 { for i in weights.indices { weights[i] /= total } }
            return (start, weights)
        }
    }

    /// How far each blur reaches, and with which weights.
    private static let kernels: [Float: [Float]] = Dictionary(
        uniqueKeysWithValues: [Float(1.6), 3.2].map { ($0, kernel(sigma: $0)) }
    )

    private static func kernel(sigma: Float) -> [Float] {
        let reach = Int((3 * sigma).rounded(.up))
        var kernel = (-reach...reach).map { exp(-Float($0 * $0) / (2 * sigma * sigma)) }
        let total = kernel.reduce(0, +)
        for i in kernel.indices { kernel[i] /= total }
        return kernel
    }

    private static func blurred(
        _ pixels: [Float], _ width: Int, _ height: Int, sigma: Float
    ) -> [Float] {
        let kernel = kernels[sigma] ?? kernel(sigma: sigma)
        let reach = kernel.count / 2
        func mirrored(_ at: Int, _ count: Int) -> Int {
            let folded = at < 0 ? -at - 1 : at >= count ? 2 * count - 1 - at : at
            return min(count - 1, max(0, folded))
        }
        let from = (0..<width + 2 * reach).map { mirrored($0 - reach, width) }
        var padded = [Float](repeating: 0, count: from.count)
        var across = [Float](repeating: 0, count: pixels.count)
        var result = across
        across.withUnsafeMutableBufferPointer { across in
            pixels.withUnsafeBufferPointer { pixels in
                padded.withUnsafeMutableBufferPointer { padded in
                    for y in 0..<height {
                        for x in 0..<from.count { padded[x] = pixels[y * width + from[x]] }
                        for (tap, weight) in kernel.enumerated() {
                            add(
                                UnsafePointer(padded.baseAddress!) + tap, weight,
                                to: across.baseAddress! + y * width, count: width
                            )
                        }
                    }
                }
            }
        }
        across.withUnsafeBufferPointer { across in
            result.withUnsafeMutableBufferPointer { result in
                for y in 0..<height {
                    for (tap, weight) in kernel.enumerated() {
                        add(
                            across.baseAddress! + mirrored(y + tap - reach, height) * width,
                            weight, to: result.baseAddress! + y * width, count: width
                        )
                    }
                }
            }
        }
        return result
    }
}
