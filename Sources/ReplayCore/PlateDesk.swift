import Foundation

/// Every answer the plate matcher has already given in this process.
///
/// The feed is assembled dozens of times while a library is being read, over
/// nearly the same frames, and one comparison costs milliseconds. Answers are
/// filed under the plates' content, so they are true for ever and need no
/// invalidation; the desk only empties itself when it has grown past any
/// library's size.
final class PlateDesk: @unchecked Sendable {
    static let shared = PlateDesk()

    private struct Pair: Hashable {
        let low: UInt64
        let high: UInt64

        init(_ a: UInt64, _ b: UInt64) {
            low = min(a, b)
            high = max(a, b)
        }
    }

    /// Long edge of the thumbnails every plate is compared with every other
    /// on. Squeezed square, so a copy that changed shape still lines up.
    private static let thumbSide = 16
    /// A copy of the same framing never falls below this, and only about one
    /// pair in four hundred of a real roll rises above it.
    private static let thumbBar: Float = 0.75

    private let lock = NSLock()
    private var answers: [Pair: PlateMatch] = [:]
    private var ladders: [UInt64: PlateMatcher.Ladder] = [:]
    private var thumbRow: [UInt64: Int] = [:]
    private var thumbKeys: [UInt64] = []
    private var thumbs: [Float] = []
    private var alike: [UInt64: [(key: UInt64, score: Float)]] = [:]

    func match(_ a: GreyPlate, _ b: GreyPlate) -> PlateMatch {
        if a.key == b.key { return PlateMatch(coarse: 1, fine: 1) }
        let pair = Pair(a.key, b.key)
        lock.lock()
        let known = answers[pair]
        lock.unlock()
        if let known { return known }
        // Same order every time, so an answer never depends on who asked first.
        let (first, second) = a.key == pair.low ? (a, b) : (b, a)
        guard let one = ladder(first), let two = ladder(second) else { return .none }
        let answer = PlateMatcher.match(one, two)
        lock.lock()
        if answers.count > 400_000 { answers.removeAll() }
        answers[pair] = answer
        lock.unlock()
        return answer
    }

    private func ladder(_ plate: GreyPlate) -> PlateMatcher.Ladder? {
        lock.lock()
        let known = ladders[plate.key]
        lock.unlock()
        if let known { return known }
        guard let pixels = plate.pixels() else { return nil }
        let made = PlateMatcher.Ladder(pixels)
        lock.lock()
        // Pairs arrive a sitting at a time, so a small bench is enough. Kept
        // whole these would cost more memory than the prints do.
        if ladders.count >= 64 { ladders.removeAll(keepingCapacity: true) }
        ladders[plate.key] = made
        lock.unlock()
        return made
    }

    /// Plates whose whole picture resembles each of these, with how much.
    ///
    /// Only a plate not seen before is compared, with everything seen so far,
    /// so a feed rebuilt while photos arrive pays for the new ones only.
    func lookalikes(
        of plates: [GreyPlate]
    ) -> [UInt64: [(key: UInt64, score: Float)]] {
        lock.lock()
        let missing = plates.filter { thumbRow[$0.key] == nil }
        lock.unlock()
        let made = missing.compactMap { plate in
            plate.pixels().map { (plate.key, Self.thumb($0)) }
        }
        lock.lock()
        defer { lock.unlock() }
        if thumbKeys.count > 60_000 {
            thumbRow.removeAll()
            thumbKeys.removeAll()
            thumbs.removeAll()
            alike.removeAll()
        }
        let size = Self.thumbSide * Self.thumbSide
        for (key, thumb) in made where thumbRow[key] == nil {
            thumbs.withUnsafeBytes { all in
                thumb.withUnsafeBytes { mine in
                    let stride = MemoryLayout<SIMD8<Float>>.stride
                    for row in thumbKeys.indices {
                        var wide = SIMD8<Float>.zero
                        let start = row * size * MemoryLayout<Float>.stride
                        for step in 0..<(size / 8) {
                            wide.addProduct(
                                all.loadUnaligned(
                                    fromByteOffset: start + step * stride,
                                    as: SIMD8<Float>.self
                                ),
                                mine.loadUnaligned(
                                    fromByteOffset: step * stride, as: SIMD8<Float>.self
                                )
                            )
                        }
                        let score = wide.sum()
                        guard score >= Self.thumbBar else { continue }
                        alike[key, default: []].append((thumbKeys[row], score))
                        alike[thumbKeys[row], default: []].append((key, score))
                    }
                }
            }
            thumbRow[key] = thumbKeys.count
            thumbKeys.append(key)
            thumbs.append(contentsOf: thumb)
        }
        return alike
    }

    /// Zero mean, unit length: a dot product of two of these is a correlation.
    private static func thumb(_ pixels: GreyPixels) -> [Float] {
        let side = thumbSide
        var cells = [Float](repeating: 0, count: side * side)
        var counts = cells
        for y in 0..<pixels.height {
            let row = y * side / pixels.height
            for x in 0..<pixels.width {
                let cell = row * side + x * side / pixels.width
                cells[cell] += pixels.values[y * pixels.width + x]
                counts[cell] += 1
            }
        }
        for i in cells.indices { cells[i] /= max(1, counts[i]) }
        let mean = cells.reduce(0, +) / Float(cells.count)
        for i in cells.indices { cells[i] -= mean }
        let length = cells.reduce(0) { $0 + $1 * $1 }.squareRoot()
        // A flat frame resembles nothing rather than everything.
        guard length > Float(side) * 2 else {
            return [Float](repeating: 0, count: cells.count)
        }
        return cells.map { $0 / length }
    }
}
