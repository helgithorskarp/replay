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
    private var ladders: [UInt64: PlateMatcher.Ladder] = [:]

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
        // Pairs arrive a sitting at a time, so a small bench is enough. One
        // plate at every zoom is two megabytes, and this runs on a phone.
        if ladders.count >= 16 { ladders.removeAll(keepingCapacity: true) }
        ladders[plate.key] = made
        lock.unlock()
        return made
    }
}
