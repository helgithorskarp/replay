import Foundation

/// The shipping contract for a partitioned occasion.
///
/// Kind-split cuts an occasion into kinds at generation (posed group photos as
/// one post, clips as another), but generation cannot decide what the feed
/// ends up holding: kinds die downstream like any candidate (recipe and
/// asset-use limits, folds, the coherence split). So generation mints the
/// parent beside its kinds (`PostCandidateGenerator.kindsShipWholeOrNotAtAll`)
/// and the exclusivity lives here, where what survived is visible:
///
/// **Per `(cluster, chapter)` partition group the feed ships the complete
/// partition or the parent, never a mix and never a half. Partial survival
/// resolves to the parent.**
///
/// A parent and its kinds share frames, so the asset-use limits already stop
/// them shipping together. This owns the two cases those cannot see: a
/// partition that half died hands its slot back to the parent, and no half
/// ships.
///
/// Kinds are also move-atomic. Absorption, the budget wall's fold and the month
/// merge move frames between posts, and a frame may never cross from one kind
/// of a group into another. A trim within a kind is fine.
///
/// Behind `rank.kindsShipWholeOrNotAtAll`. Disabled, the ledger is empty, every
/// guard below is a no-op and generation mints no parent.
struct KindPartitionLedger {
    /// Prepared-post indices of every kind of a group, in id order.
    private(set) var kindsByGroup: [String: [Int]] = [:]
    /// The prepared-post index of the group's parent telling, when generation
    /// minted one and this pass still holds it. Missing can also mean the switch
    /// was off, the parent was refused on the way, or it is already in the feed
    /// (`retainedParentGroups`) and was subtracted before ranking.
    private(set) var parentByGroup: [String: Int] = [:]
    /// Groups whose parent telling is standing in the retained queue.
    ///
    /// The pipeline subtracts retained ids from `prepared` before ranking, so a
    /// parent the reader already holds is invisible to this pass, and a lone
    /// surviving kind would ship beside it. The law is about the feed, so the
    /// evidence is this pass's candidates plus the retained queue.
    ///
    /// Keyed by the id generation minted (`RankingPolicy.mintedClusterID`), since
    /// a retained parent that swallowed a foreign frame is renamed
    /// `occasion:<id>:folded`.
    /// re-open the hole for the very posts that fold.
    private(set) var retainedParentGroups: Set<String> = []
    /// `group -> assetID -> the kind cluster id that minted it`. Kinds of one
    /// group are disjoint by construction (kind-split returns an exact
    /// partition), so this is well defined; an asset can appear under several
    /// GROUPS, because several lenses tell the same day.
    private(set) var kindOfAssetByGroup: [String: [String: String]] = [:]
    /// Every prepared index that is a parent fallback, for the selection hold.
    private(set) var parentIndices: Set<Int> = []

    var isEmpty: Bool { kindsByGroup.isEmpty }

    /// Built once per ranking pass from the candidate list, not the selection,
    /// because the contract has to know what the partition was before anything
    /// re-cut it, and from the retained queue,
    /// because what the reader already holds is part of the feed.
    init(prepared: [PreparedPost], retained: [PostSpec] = []) {
        guard !RuleSwitches.isDisabled("rank.kindsShipWholeOrNotAtAll") else { return }
        var groupsSeen: Set<String> = []
        for (index, item) in prepared.enumerated() {
            let clusterID = item.candidate.clusterID
            guard let group = RankingPolicy.kindPartitionGroup(clusterID) else {
                continue
            }
            groupsSeen.insert(group)
            kindsByGroup[group, default: []].append(index)
            // The minted members, which is the candidate's own cut. A kind
            // whose candidate was drawn smaller than its partition still owns
            // exactly the frames it was drawn with — those are the ones a
            // sibling may not take.
            for id in item.candidate.orderedAssetIDs {
                kindOfAssetByGroup[group, default: [:]][id] = clusterID
            }
        }
        guard !groupsSeen.isEmpty else { return }
        for post in retained {
            // The id generation minted, off the parsed provenance rather than
            // a remembered un-rename: a queued parent the wall renamed
            // `occasion:<id>:folded` is the same parent, and reading the raw
            // id here is exactly how a retained parent went invisible once.
            let minted = post.provenance.parts.mintedID
            guard groupsSeen.contains(minted) else { continue }
            retainedParentGroups.insert(minted)
        }
        for (index, item) in prepared.enumerated() {
            let clusterID = item.candidate.clusterID
            guard groupsSeen.contains(clusterID) else { continue }
            // Several candidates can wear one parent id (variants). The
            // earliest is the one the fallback resolves to, deterministically.
            if parentByGroup[clusterID] == nil { parentByGroup[clusterID] = index }
            parentIndices.insert(index)
        }
        for group in kindsByGroup.keys {
            kindsByGroup[group] = (kindsByGroup[group] ?? []).sorted {
                prepared[$0].candidate.clusterID < prepared[$1].candidate.clusterID
            }
        }
    }

    /// The group this prepared post belongs to as a kind, if any.
    func group(ofKindAt index: Int, prepared: [PreparedPost]) -> String? {
        guard !kindsByGroup.isEmpty else { return nil }
        return RankingPolicy.kindPartitionGroup(prepared[index].candidate.clusterID)
    }

    /// Whether this prepared post is one kind of a partitioned occasion.
    /// Always false when the contract is switched off.
    func isKindTelling(at index: Int, prepared: [PreparedPost]) -> Bool {
        group(ofKindAt: index, prepared: prepared) != nil
    }

    /// Move-atomicity, asked of one frame and one host.
    ///
    /// True when handing `assetID` to the post prepared at `host` would carry it
    /// out of one kind of a partition group into another kind of the same group.
    /// The donor does not matter: the frame belongs to a kind whatever post holds
    /// it.
    /// foreign lens' telling of the same afternoon.
    func crossesAKindBoundary(
        assetID: String,
        host: Int,
        prepared: [PreparedPost]
    ) -> Bool {
        guard !kindsByGroup.isEmpty else { return false }
        let hostCluster = prepared[host].candidate.clusterID
        guard let group = RankingPolicy.kindPartitionGroup(hostCluster),
              let owner = kindOfAssetByGroup[group]?[assetID]
        else { return false }
        return owner != hostCluster
    }
}

/// Hard-constraint reasons that clear as the feed grows.
///
/// The parent of a partition is held while any of its kinds can still take a
/// slot, or its depth would simply outscore them. A kind refused for where it
/// would sit (beside its own cluster or lens, inside a cooldown) will be
/// offered the next position; one whose frames are spent, recipe shipped or
/// occasion told out is refused for good, and the parent is then the last
/// chance to tell the occasion. Erring toward holding is safe: a held parent
/// costs nothing, a released one spends the frames and ends the partition.
enum KindParentHold {
    static let positionalRefusals: Set<String> = [
        "adjacent-same-cluster",
        "adjacent-same-lens",
        "adjacent-same-event",
        "asset-cooldown",
        "semantic-event-cooldown",
        "opening-hero-cap",
        "recurring-subject-budget",
    ]

    /// Whether a kind refused for exactly these reasons could still be placed
    /// at a later position.
    static func mayStillBePlaced(refusedFor reasons: [String]) -> Bool {
        reasons.isEmpty || reasons.allSatisfy { positionalRefusals.contains($0) }
    }
}
