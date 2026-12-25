import Foundation

/// Which lists hold any of these assets, without walking the lists.
///
/// Every candidate post asks which capture events it draws from, and every
/// cluster which sessions. Answered by going through all of them each time,
/// that was two thirds of the work of building a feed, and it grew with the
/// square of the library: over a minute at sixty thousand photographs.
struct MembershipIndex: Sendable {
    private var holders: [String: [Int]] = [:]

    init(_ lists: some Sequence<[String]>) {
        for (position, ids) in lists.enumerated() {
            for id in ids where holders[id]?.last != position {
                holders[id, default: []].append(position)
            }
        }
    }

    /// The positions of those lists, in their own order.
    func positions(holding ids: some Sequence<String>) -> [Int] {
        var found: Set<Int> = []
        for id in ids {
            for position in holders[id] ?? [] { found.insert(position) }
        }
        return found.sorted()
    }
}

/// What every candidate asks about the library's capture events, answered once.
struct EventIndex: Sendable {
    let holders: MembershipIndex
    /// The size of an occasion on this roll, over the events big enough to be
    /// told at all (three frames).
    let tellable: Int
    let lowerQuartile: Double
    let median: Double
    let upperQuartile: Double

    init(_ events: [CaptureEvent]) {
        holders = MembershipIndex(events.lazy.map(\.assetIDs))
        let sizes = events.lazy.map(\.assetIDs.count).filter { $0 >= 3 }.map(Double.init)
        tellable = sizes.count
        lowerQuartile = ReplayMath.percentile(Array(sizes), 0.25)
        median = ReplayMath.percentile(Array(sizes), 0.5)
        upperQuartile = ReplayMath.percentile(Array(sizes), 0.75)
    }
}
