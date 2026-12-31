import Foundation

/// Whoever reads while their library is looked at for the first time meets posts that know a part
/// of their day. When the next visit begins the finished feed is arranged once as if nobody had
/// been to them, so each takes in what is left of its day. A post changes only into one that shows
/// all of it, and more.
public struct ToldWhole: Sendable {
    /// Those that were met half told, and what else the feed tells of their days.
    public private(set) var posts: Set<String> = []
    /// Of several about one day all but the largest.
    private(set) var pieces: Set<String> = []

    /// - Parameter away: photographs nobody can read now. A day that has one of them waits.
    /// - Parameter stays: posts that nothing may change: one with a heart, one they are at.
    public init(
        met: Set<String>, in queue: [PostSpec], assets: [String: AssetRecord],
        away: Set<String>, deviceTimeZone: TimeZone, stays: Set<String>
    ) {
        /// From five to five: a night belongs to its evening.
        func days(_ ids: some Sequence<String>) -> Set<Int> {
            Set(ids.compactMap { id in
                guard var evening = assets[id] else { return nil }
                evening.creationDate.addTimeInterval(-Double(OneNight.morning) * 3_600)
                return PlaceIdentity.localDayIndex(for: evening, deviceTimeZone: deviceTimeZone)
            })
        }
        let far = days(away)
        let free = queue.filter { $0.archetype != .thenAndNow && !stays.contains($0.id) }
            .map { (id: $0.id, size: $0.orderedAssetIDs.count, days: days($0.orderedAssetIDs)) }
            .filter { far.isDisjoint(with: $0.days) }
        let told = free.filter { met.contains($0.id) }.reduce(into: Set<Int>()) { $0.formUnion($1.days) }
        var taken: Set<Int> = []
        for post in free.sorted(by: { ($1.size, $0.id) < ($0.size, $1.id) }) where post.days.isSubset(of: told) {
            posts.insert(post.id)
            if !taken.isDisjoint(with: post.days) { pieces.insert(post.id) }
            taken.formUnion(post.days)
        }
    }

    /// The posts of an arrangement that take the place of others, and those others. None shows a
    /// picture that was put away, or a part of a post that stays.
    public func told(
        by result: [PostSpec], in current: [PostSpec], hidden: Set<String>, stays: Set<String>
    ) -> (new: [PostSpec], gone: Set<String>) {
        let shown = current.flatMap { post in post.orderedAssetIDs.map { ($0, post) } }
        let owner = Dictionary(shown, uniquingKeysWith: { one, _ in one })
        let new = result.filter { post in
            let ids = post.orderedAssetIDs, all = Set(ids), theirs = ids.compactMap { owner[$0] }
            return !theirs.isEmpty && hidden.isDisjoint(with: all) && theirs.allSatisfy {
                posts.contains($0.id) && !stays.contains($0.id) && all.isStrictSuperset(of: $0.orderedAssetIDs)
            }
        }
        return (new, Set(new.flatMap(\.orderedAssetIDs).compactMap { owner[$0]?.id }))
    }
}

extension ReplayPipelineInput {
    /// Only for this run: what was read stays read (`FeedState.carryingPipelineResult`).
    public mutating func tellWhole(_ whole: ToldWhole) {
        let theirs = Set(feedState.queue.lazy.filter { whole.posts.contains($0.id) }.flatMap(\.orderedAssetIDs))
        feedState.queue.removeAll { whole.pieces.contains($0.id) }
        feedState.tellingHistory = feedState.tellingHistory.mapValues { records in
            records.filter { theirs.isDisjoint(with: $0.assetIDs) }
        }.filter { !$0.value.isEmpty }
        // What stands may take in pictures the app has known for long, and all were looked at.
        (isStoryByStory, visionScoringComplete) = (true, true)
    }
}
