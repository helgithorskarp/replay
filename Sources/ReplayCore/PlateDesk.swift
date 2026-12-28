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

    private let lock = NSLock()
    private var answers: [Pair: PlateMatch] = [:]
    /// The plates that were asked about last, opened up.
    private var bench: [UInt64: (ladder: PlateMatcher.Ladder, used: Int)] = [:]
    private var asked = 0
    /// One picture is held against others that look like it, and so are its neighbours a
    /// moment later. An open plate is up to two megabytes, and this runs on a phone.
    private static let places = 32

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
        asked += 1
        let known = bench[plate.key]?.ladder
        if known != nil { bench[plate.key]?.used = asked }
        lock.unlock()
        if let known { return known }
        guard let pixels = plate.pixels() else { return nil }
        let made = PlateMatcher.Ladder(pixels)
        lock.lock()
        if bench.count >= Self.places {
            // The quarter nobody has asked for the longest.
            let old = bench.values.map(\.used).sorted()[Self.places / 4]
            bench = bench.filter { $0.value.used >= old }
        }
        bench[plate.key] = (made, asked)
        lock.unlock()
        return made
    }

    /// A feed is made. Its answers are kept, and the opened plates are not needed for them.
    func clearBench() {
        lock.lock()
        bench.removeAll()
        lock.unlock()
    }
}
