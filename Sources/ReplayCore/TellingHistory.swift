import Foundation

/// Which occasions the feed has told, and which of those tellings somebody
/// has read.
public enum TellingHistory {
    /// A telling's identity: the pair the history has always deduped on.
    private struct TellingKey: Hashable {
        var seed: UInt64
        var openingAssetID: String
    }

    /// Banks `post` as a telling of its occasion.
    ///
    /// `wasSeen` is the caller's answer to one question: has the reader
    /// actually reached this post? Ranking says no — a streamed pass ranks
    /// and discards most of what it builds. A page turn says yes.
    public static func record(
        _ post: PostSpec,
        in state: FeedState,
        wasSeen: Bool,
        seenAt: Date? = nil
    ) -> FeedState {
        var state = state
        guard let opening = post.orderedAssetIDs.first else { return state }
        let key = RankingPolicy.occasionHistoryKey(post.provenance.clusterID)
        var records = state.tellingHistory[key, default: []]
        if let index = records.firstIndex(where: {
            $0.seed == post.seed && $0.openingAssetID == opening
        }) {
            // Re-recording a telling already banked can only add information:
            // the reader reaching a post that ranking banked earlier is
            // precisely the upgrade the flag exists to carry.
            if wasSeen {
                var before = records[index]
                let now = Set(post.orderedAssetIDs)
                // What was on screen, which may be more than the post was made with.
                records[index].assetIDs = now.union(before.wasSeen ? before.assetIDs : [])
                records[index].wasSeen = true
                records[index].seenAt = seenAt ?? before.seenAt
                // They read it in the feed before this one, and with other photographs. Those
                // were not on the screen now, so they keep a telling and a date of their own.
                before.assetIDs.subtract(now)
                if before.wasSeen, let anew = state.readThroughAt,
                   (before.seenAt ?? .distantPast) < anew,
                   let first = before.assetIDs.sorted().first(where: { id in
                       !records.contains { $0.seed == post.seed && $0.openingAssetID == id }
                   }) {
                    before.openingAssetID = first
                    records[index].assetIDs = now
                    records.insert(before, at: index)
                }
            }
        } else {
            records.append(TellingRecord(
                seed: post.seed,
                openingAssetID: opening,
                headline: post.headline,
                assetIDs: Set(post.orderedAssetIDs),
                wasSeen: wasSeen,
                seenAt: seenAt
            ))
        }
        state.tellingHistory[key] = records
        return state
    }

    /// The banked tellings that actually count as told: one whose post the
    /// queue still carries, or one the reader reached.
    ///
    /// This is the whole content-loss fix in one predicate. The raw history
    /// is append-only and never forgets, so a post that was ranked into an
    /// early assembly and dropped by the next one left its occasion looking
    /// permanently spent — sorted last by `prioritizedGenerationClusters`,
    /// past the generation cap, and never rebuildable. Nothing was told. The
    /// frames just stopped being reachable.
    ///
    /// Generation asks it, for the occasions the feed has actually spent.
    public static func deliveredHistory(
        in state: FeedState
    ) -> [String: [TellingRecord]] {
        var queued: Set<TellingKey> = []
        queued.reserveCapacity(state.queue.count)
        for post in state.queue {
            guard let opening = post.orderedAssetIDs.first else { continue }
            queued.insert(TellingKey(seed: post.seed, openingAssetID: opening))
        }
        var result: [String: [TellingRecord]] = [:]
        result.reserveCapacity(state.tellingHistory.count)
        for (key, records) in state.tellingHistory {
            let delivered = records.filter {
                $0.wasSeen || queued.contains(
                    TellingKey(seed: $0.seed, openingAssetID: $0.openingAssetID)
                )
            }
            if !delivered.isEmpty { result[key] = delivered }
        }
        return result
    }

    /// Marks the tellings of the first `depth` posts as reached.
    ///
    /// Sticky by design: once the reader has seen a telling it stays told
    /// even after its post leaves the queue, because that is the one case
    /// where re-telling the occasion really would be a repeat.
    public static func markSeen(throughDepth depth: Int, in state: FeedState) -> FeedState {
        guard depth > 0 else { return state }
        var state = state
        for post in state.queue.prefix(depth) {
            state = record(post, in: state, wasSeen: true)
        }
        return state
    }

    /// Marks exactly these posts as read, at this moment.
    ///
    /// Not the prefix above them. The feed is arranged again on every visit,
    /// and a page somebody jumped past is a page they have not read.
    public static func markSeen(
        postIDs: Set<String>, at date: Date, in state: FeedState
    ) -> FeedState {
        state.queue.filter { postIDs.contains($0.id) }.reduce(state) {
            record($1, in: $0, wasSeen: true, seenAt: date)
        }
    }
}
