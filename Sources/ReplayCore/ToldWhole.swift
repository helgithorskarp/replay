import Foundation

/// Whoever reads while their library is looked at for the first time meets posts that know a part
/// of their day. When the next visit begins the finished feed is arranged once as if nobody had
/// been to them, so each takes in what is left of its day. A post changes only into one that shows
/// all of it, and more, or into the parts of a very full day.
public struct ToldWhole: Sendable {
    /// Those that were met half told, and what else the feed tells of their days.
    public private(set) var posts: Set<String> = []
    /// Of several about one day all but the largest, where one post can show what they all do.
    /// Those of a very full day stand, and it is cut anew with them (`FeedRanker.tellInParts`).
    private(set) var pieces: Set<String> = []
    /// The days these tell, and those that wait.
    private var days: Set<Int> = [], waiting: Set<Int> = []
    private let deviceTimeZone: TimeZone

    /// - Parameter away: photographs nobody can read now, and those of the pages somebody is at.
    ///   A day that has one of them waits.
    /// - Parameter stays: posts that nothing may ever change: one with a heart.
    public init(
        met: Set<String>, in queue: [PostSpec], assets: [String: AssetRecord],
        away: Set<String>, deviceTimeZone: TimeZone, stays: Set<String>
    ) {
        self.deviceTimeZone = deviceTimeZone
        func days(_ ids: some Sequence<String>) -> Set<Int> {
            Self.days(ids, assets: assets, deviceTimeZone: deviceTimeZone)
        }
        // There can be thousands, and only days that the feed tells are asked about.
        func date(_ id: String) -> Int? { assets[id].map { Int($0.creationDate.timeIntervalSince1970 / 86_400) } }
        let near = Set(queue.lazy.flatMap(\.orderedAssetIDs).compactMap(date).flatMap { $0 - 2...$0 + 2 })
        let far = days(away.filter { date($0).map(near.contains) == true })
        waiting = far
        let free = queue.filter { $0.archetype != .thenAndNow && !$0.isGathered && !stays.contains($0.id) }
            .map { (id: $0.id, size: $0.orderedAssetIDs.count, days: days($0.orderedAssetIDs)) }
            .filter { far.isDisjoint(with: $0.days) }
        let told = free.filter { met.contains($0.id) }.reduce(into: Set<Int>()) { $0.formUnion($1.days) }
        let theirs = free.filter { $0.days.isSubset(of: told) }
        var taken: Set<Int> = [], pictures: [Int: Int] = [:]
        for post in theirs { post.days.forEach { pictures[$0, default: 0] += post.size } }
        for post in theirs.sorted(by: { ($1.size, $0.id) < ($0.size, $1.id) }) {
            posts.insert(post.id)
            if !taken.isDisjoint(with: post.days),
               post.days.allSatisfy({ pictures[$0, default: 0] < FeedRanker.tooFull }) { pieces.insert(post.id) }
            taken.formUnion(post.days)
        }
        self.days = taken
    }

    /// From five to five: a night belongs to its evening.
    private static func days(
        _ ids: some Sequence<String>, assets: [String: AssetRecord], deviceTimeZone: TimeZone
    ) -> Set<Int> {
        Set(ids.compactMap { id in
            guard var evening = assets[id] else { return nil }
            evening.creationDate.addTimeInterval(-Double(OneNight.morning) * 3_600)
            return PlaceIdentity.localDayIndex(for: evening, deviceTimeZone: deviceTimeZone)
        })
    }

    /// The posts of an arrangement that take the place of others, or tell more of the same days,
    /// and those others. None shows a picture that was put away, or a part of a post that stays.
    ///
    /// - Parameter now: the same question asked again when the arrangement is ready. Somebody has
    ///   turned pages since, and iCloud has not given out everything.
    /// - Returns: also the posts that would have been told in one that has to wait.
    public func told(
        by result: [PostSpec], in current: [PostSpec], now: ToldWhole, assets: [String: AssetRecord],
        hidden: Set<String>
    ) -> (new: [PostSpec], gone: Set<String>, waits: Set<String>) {
        let shown = current.flatMap { post in post.orderedAssetIDs.map { ($0, post) } }
        let owner = Dictionary(shown, uniquingKeysWith: { one, _ in one })
        let free = posts.intersection(now.posts), ownDays = days.intersection(now.days)
        var waits: Set<String> = [], comes: Set<String> = []
        var parts: [Set<Int>: [(post: PostSpec, theirs: [PostSpec])]] = [:]
        for post in result {
            let ids = post.orderedAssetIDs, all = Set(ids), theirs = ids.compactMap { owner[$0] }
            let its = Self.days(ids, assets: assets, deviceTimeZone: deviceTimeZone)
            guard its.isDisjoint(with: now.waiting) else {
                waits.formUnion(theirs.map(\.id))
                continue
            }
            guard hidden.isDisjoint(with: all), !theirs.isEmpty || its.isSubset(of: ownDays),
                  theirs.allSatisfy({ free.contains($0.id) }) else { continue }
            if theirs.allSatisfy({ all.isStrictSuperset(of: $0.orderedAssetIDs) }) {
                comes.insert(post.id)
            } else if its.count == 1 {
                parts[its, default: []].append((post, theirs))
            }
        }
        // A very full day is told in its parts, and was met cut in others. Together they take the
        // place of all of those, unless a picture of one is missing. One that is as it was stays.
        for day in parts.values {
            let tells = Set(day.flatMap(\.post.orderedAssetIDs))
            guard tells.count >= FeedRanker.tooFull,
                  tells.isSuperset(of: day.flatMap(\.theirs).flatMap(\.orderedAssetIDs)) else { continue }
            comes.formUnion(day.filter { part in
                !part.theirs.contains { Set($0.orderedAssetIDs) == Set(part.post.orderedAssetIDs) }
            }.map(\.post.id))
        }
        let new = result.filter { comes.contains($0.id) }
        return (new, Set(new.flatMap(\.orderedAssetIDs).compactMap { owner[$0]?.id }), waits)
    }

    /// The pictures in `new` that are another take of one in a piece that stays. The arrangement
    /// was made without the pieces (`tellWhole`) and cannot know. What it shows itself is its choice.
    public func repeats(
        in new: [PostSpec], of result: [PostSpec], gone: Set<String>, beside current: [PostSpec],
        assets: [String: AssetRecord], signals: [String: VisionSignals], plates: [String: GreyPlate],
        configuration: TuningConfiguration
    ) -> Set<String> {
        let came = Set(new.flatMap(\.orderedAssetIDs)).subtracting(current.flatMap(\.orderedAssetIDs))
        let stay = Set(current.filter { pieces.contains($0.id) && !gone.contains($0.id) }.flatMap(\.orderedAssetIDs))
            .subtracting(result.flatMap(\.orderedAssetIDs))
        guard !came.isEmpty, !stay.isEmpty else { return [] }
        let shot = SameShot.Context(
            assets: assets, signals: signals, configuration: configuration,
            plates: came.union(stay).reduce(into: [:]) { $0[$1] = plates[$1] }
        )
        return came.filter { id in stay.contains { SameShot.isSame(id, $0, in: shot) } }
    }
}

extension PostSpec {
    /// Lone pictures of several days (`FeedRanker.gather`). It tells none of those days.
    public var isGathered: Bool { provenance.clusterID.hasPrefix(FeedRanker.gathered) }
}

extension ReplayPipelineInput {
    /// Only for this run: what was read stays read (`FeedState.carryingPipelineResult`).
    public mutating func tellWhole(_ whole: ToldWhole) {
        let theirs = Set(feedState.queue.lazy.filter { whole.posts.contains($0.id) }.flatMap(\.orderedAssetIDs))
        feedState.queue.removeAll { whole.pieces.contains($0.id) }
        metInPart = whole.posts
        feedState.tellingHistory = feedState.tellingHistory.mapValues { records in
            records.filter { theirs.isDisjoint(with: $0.assetIDs) }
        }.filter { !$0.value.isEmpty }
        // What stands may take in pictures the app has known for long, and all were looked at.
        (isStoryByStory, visionScoringComplete) = (true, true)
    }
}
