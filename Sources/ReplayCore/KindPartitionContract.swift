import Foundation

/// THE SHIPPING CONTRACT FOR A PARTITIONED OCCASION.
///
/// Kind-split cuts one occasion into KINDS at generation — the posed group
/// photos as one post, the game clips as another. What it could not do from
/// generation is decide what the FEED ends up holding, and the first cut of
/// the rule tried to: a chapter that partitioned was minted only as its kinds,
/// the parent deleted at birth. A minted kind is not a shipped kind. Kinds die
/// downstream exactly like any other candidate — `duplicate-media-recipe` and
/// `feed-asset-use-limit` against other lenses' tellings of the same event,
/// the wall's folds, the coherence split — and with the parent already gone
/// the occasion then had nothing left to say. Measured on lib300: 32 posts
/// became 31, twenty-eight slots churned, and not one kind post shipped for
/// it. On the owner's roll six of nine kind occasions shipped HALF their
/// partition.
///
/// So generation mints the parent BESIDE its kinds
/// (`PostCandidateGenerator.kindsShipWholeOrNotAtAll`) and the exclusivity
/// lives here, where what actually survived is visible:
///
/// **Per `(cluster, chapter)` partition group the feed ships the COMPLETE
/// partition XOR the parent — never a mix, never a half. Partial survival
/// resolves to the parent.**
///
/// Two of the three directions were already covered by machinery that exists:
/// a parent and its kinds are the same frames, so the ranker's asset-use
/// limits already stop them co-shipping. What this owns is the two the limits
/// cannot see — RESOLVE TO PARENT (a partition that half-died hands its slot
/// back to the whole telling) and NEVER A HALF.
///
/// And one more, which is the same law read at frame scale: kinds are
/// MOVE-ATOMIC with respect to each other. Absorption, the budget wall's fold
/// and the month merge all move frames between posts, and none of them knew a
/// partition boundary existed. The Old Trafford afternoon minted `[9 posed, 5
/// action]` and SHIPPED `[3, 11]` — match action, ceremony handshakes and a
/// restaurant selfie rebuilt into one "kind" — because a foreign lens' telling
/// of the same day folded into the action kind carrying six of the poses' own
/// frames. A trim WITHIN a kind stays legal; a frame may never cross from one
/// kind of a group into another.
///
/// Behind `rank.kindsShipWholeOrNotAtAll`. Disabled, the ledger is empty,
/// every guard below is a no-op and generation mints no parent — tonight's
/// replace-and-hope build, byte for byte.
struct KindPartitionLedger {
    /// Prepared-post indices of every kind of a group, in id order.
    private(set) var kindsByGroup: [String: [Int]] = [:]
    /// The prepared-post index of the group's PARENT telling, when generation
    /// minted one AND this pass still holds it as a candidate. Missing has
    /// three meanings and only one of them is "no parent exists": the switch
    /// was off when the candidates were built, the parent was refused
    /// somewhere between the mint and here, or — the case
    /// `retainedParentGroups` exists to name — the parent is already IN THE
    /// FEED and was therefore subtracted from this pass's candidate list
    /// before ranking ever saw it.
    private(set) var parentByGroup: [String: Int] = [:]
    /// Groups whose PARENT telling is standing in the retained queue.
    ///
    /// THE LEDGER USED TO SEE ONE PASS AND CALL IT THE FEED. `M2Pipeline`
    /// subtracts every retained id from `prepared` before ranking, so a parent
    /// the reader is already holding is invisible here — `parentByGroup` comes
    /// back empty, `resolveKindPartitions` reads that as "generation minted no
    /// parent", stands down, and a lone surviving kind ships BESIDE the whole
    /// telling of its own occasion. Proven on the owner's phone: `#114` was
    /// `story-ch1-kind0` alone, ten slots under `#101`, its own parent. The
    /// contract's law is about the FEED, so its evidence has to be the feed:
    /// this pass's candidates plus the queue the reader already has.
    ///
    /// Keyed by the id GENERATION minted (`RankingPolicy.mintedClusterID`),
    /// because a retained parent that swallowed a foreign frame is renamed
    /// `occasion:<id>:folded` on the way in — the queued Old Trafford parent
    /// carries exactly that suffix, and a raw-id match would miss it and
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

    /// Built once per ranking pass from the CANDIDATE list — not the selection
    /// — because the contract has to know what the partition WAS before
    /// anything downstream re-cut it — and from the RETAINED QUEUE, because
    /// what the reader is already holding is part of the feed the law is about.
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
            // The MINTED members, which is the candidate's own cut. A kind
            // whose candidate was drawn smaller than its partition still owns
            // exactly the frames it was drawn with — those are the ones a
            // sibling may not take.
            for id in item.candidate.orderedAssetIDs {
                kindOfAssetByGroup[group, default: [:]][id] = clusterID
            }
        }
        guard !groupsSeen.isEmpty else { return }
        for post in retained {
            // The id GENERATION minted, off the parsed provenance rather than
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

    /// The group this prepared post belongs to as a KIND, if any.
    func group(ofKindAt index: Int, prepared: [PreparedPost]) -> String? {
        guard !kindsByGroup.isEmpty else { return nil }
        return RankingPolicy.kindPartitionGroup(prepared[index].candidate.clusterID)
    }

    /// Whether this prepared post is one kind of a partitioned occasion.
    /// Always false when the contract is switched off.
    func isKindTelling(at index: Int, prepared: [PreparedPost]) -> Bool {
        group(ofKindAt: index, prepared: prepared) != nil
    }

    /// MOVE-ATOMICITY, asked of one frame and one host.
    ///
    /// True when handing `assetID` to the post prepared at `host` would carry
    /// it across a kind boundary — out of one kind of a partition group and
    /// into another kind of the SAME group. The donor does not matter: the
    /// frame belongs to a kind whatever post is currently holding it, which is
    /// what makes this reach the Old Trafford case, where the donor was a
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
/// The parent of a partition is HELD while any of its kinds can still take a
/// slot, or the parent's depth simply outscores its own kinds and kind-split
/// becomes a no-op. "Can still take a slot" has to mean something a single
/// round can answer, and it does: a kind refused only for where it would sit —
/// beside its own cluster, beside its own lens, inside a cooldown — is refused
/// for THIS position and will be offered the next one. A kind refused because
/// its frames are spent, its recipe already shipped, or its occasion is told
/// out is refused for good, and the parent is then the occasion's last chance
/// to be told at all.
///
/// Erring toward HOLDING is the safe direction: a held parent costs the feed
/// nothing (its kinds are still competing for the same slot), while a released
/// one spends the occasion's frames and ends the partition.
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
