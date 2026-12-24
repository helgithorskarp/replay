import Foundation

/// The reveal gate for streamed feeds: when the feed opens, and which part of
/// it is frozen against later reruns.
///
/// The first design waited for the assembly's prefix to stabilize on its own
/// and was falsified by measurement: the opening is a beam search whose
/// diversity minimums and successor-count tie-break read the ENTIRE candidate
/// pool, so consecutive assemblies disagreed at position 0 on every single
/// rerun of a simulated pass (agreement depth 0 from 5% scored to 100%).
/// A pool-global opening cannot stabilize before the pool is final —
/// waiting means never opening.
///
/// So the feed CHOOSES instead of waits. Once locking is safe — the pinned
/// calibration is complete (no threshold can move anymore), enough of the
/// era-stratified plan is scored that the assembly is a miniature of the
/// roll, and the streak of qualifying assemblies says the pipeline is warm —
/// the feed OPENS.
///
/// The second design then locked a bounded batch per assembly and showed the
/// user only the locked part. Measurement killed that too: on a 4,978-asset
/// roll the feed opened with 10 posts and finished the pass having revealed
/// 83 of an eventual 240 — the reader outran the gate by an order of
/// magnitude, because the lock grew by a fixed batch per Core rerun and the
/// reruns are on a geometric cadence. The runway was never the assembly's
/// depth; it was the gate's bookkeeping.
///
/// The fix is to stop conflating two different things:
///
///   SHOWN  — the whole current assembly. Posts the reader has not reached
///            yet may be rewritten, reordered or dropped freely by later
///            reruns, because rearranging what nobody has looked at is not
///            a reordering, it is just ranking.
///   LOCKED — the prefix the reader has actually reached, plus a lookahead
///            margin so the next few swipes are already frozen before they
///            happen. This is what gets pinned in place and fed back to
///            every later assembly as a retained queue.
///
/// The invariant the user experiences is unchanged and is in fact enforced
/// more tightly: nothing you have seen ever moves. What changes is that the
/// feed now opens with its full depth instead of a ten-post sliver, and it
/// deepens on every rerun. The lock is also far smaller for far longer, so
/// later assemblies rank around much less frozen history — the streamed end
/// state lands closer to the unconditional full pass, not further from it.
///
/// The third design change is WHEN, and it is about time rather than order.
/// The gate waited for a FRACTION of the whole roll to be scored, so the first
/// wait grew with the library — the same phone, the same work, five minutes at
/// five thousand assets and sixteen at fifteen thousand. It now waits for a
/// bounded WINDOW of assets instead (`revealTargetAssets`), which is constant
/// in the roll's size, and caps how much feed a reader may be shown while the
/// index is still thin (`publishedDepth`), which is what keeps the lock from
/// outrunning the index. The two are one change: the window without the cap
/// lets a fast reader freeze a whole feed built off a quarter of their
/// library.
///
/// The fourth is WHAT THE WAIT BOUGHT, and it corrects the third. A bounded
/// window is a promise about time that says nothing about evidence: on a
/// 15,445-asset roll it opens at 1,248 scored, and measured at that point the
/// pass has touched 626 of the plan's moments and finished 24 of them. The
/// reader is handed a feed whose occasions exist as a couple of frames out of
/// six — the fragment feed the owner keeps rejecting — and whatever they read
/// there is frozen. So the gate now also asks what the scoring COMPLETED, not
/// only how much of it has run: `RevealMomentCensus` derives the plan's own
/// moments, and the feed opens once the share of touched moments that are
/// whole clears `streamingRevealCompleteMomentShare`. Every earlier term is
/// unchanged and every escape hatch still holds.
public struct StreamingRevealState: Codable, Hashable, Sendable {
    /// The locked prefix, in feed order: everything the reader has reached
    /// plus the lookahead margin. Assemblies retain these as their queue
    /// prefix and are pinned back if they disagree.
    public var revealedPostIDs: [String]
    /// Consecutive qualifying assemblies while the gate was eligible.
    public var eligibleStreak: Int
    /// Assemblies that failed to keep a locked post at its position. Both
    /// the app and the simulator pin them back through `pinned(...)`, so this
    /// never reaches the reader — but the bar is zero, because an assembly
    /// that needs pinning is an assembly that disagreed about something the
    /// reader has already read.
    public var violationCount: Int
    /// Whether the feed has opened. Distinct from `revealedPostIDs` being
    /// non-empty: the lock can legitimately be pruned back to nothing while
    /// the feed stays open and visible.
    public var isOpen: Bool
    /// How deep into the feed the reader has actually gone, as a count of
    /// posts. This — not a batch counter — is what the lock follows.
    public var seenDepth: Int
    /// Individual locked posts an assembly put somewhere other than their
    /// locked position, summed over the pass. `violationCount` counts the
    /// ASSEMBLIES that misbehaved; one bad assembly can move a hundred and
    /// sixty posts, and a number that says "3" for that is not honest.
    public var movedPostCount: Int
    /// Locked posts an assembly did not carry AT ALL, summed over the pass.
    /// They leave the lock quietly by design — the assembly is entitled to
    /// drop media that was condemned or reclassified — but "quietly" is how
    /// a whole read prefix once evaporated without a trace: a queue retired
    /// under a mistaken epoch bump came back re-minted, every post holding a
    /// new content-derived id, and the prune below read that as condemned
    /// media and said nothing. Bookkeeping only; nothing reads it to decide
    /// anything. It exists so the next evaporation is visible in the state
    /// the pass leaves behind.
    public var prunedPostCount: Int

    public init() {
        revealedPostIDs = []
        eligibleStreak = 0
        violationCount = 0
        isOpen = false
        seenDepth = 0
        movedPostCount = 0
        prunedPostCount = 0
    }

    // Hand-written so a snapshot written by a build from before the feed
    // showed its full depth still decodes: an old state that had locked
    // posts was, by definition, open.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        revealedPostIDs = try container.decodeIfPresent(
            [String].self, forKey: .revealedPostIDs) ?? []
        eligibleStreak = try container.decodeIfPresent(
            Int.self, forKey: .eligibleStreak) ?? 0
        violationCount = try container.decodeIfPresent(
            Int.self, forKey: .violationCount) ?? 0
        isOpen = try container.decodeIfPresent(Bool.self, forKey: .isOpen)
            ?? !revealedPostIDs.isEmpty
        seenDepth = try container.decodeIfPresent(Int.self, forKey: .seenDepth) ?? 0
        movedPostCount = try container.decodeIfPresent(
            Int.self, forKey: .movedPostCount) ?? 0
        prunedPostCount = try container.decodeIfPresent(
            Int.self, forKey: .prunedPostCount) ?? 0
    }
}

/// The moments this pass set out to score, so the reveal can ask what its
/// work BOUGHT rather than only how much of it is done.
///
/// ## Why the asset window is not enough
///
/// The window term asks "have enough assets been scored". On a 15,000-asset
/// roll it says yes at 1,200 — 8.8% — and 8.8% of a roll is not 8.8% of a
/// feed. The scoring plan spreads every prefix over every era and every
/// cluster ON PURPOSE, so at a fixed count of scored assets the index can be
/// holding four hundred finished occasions or twelve hundred started ones,
/// and the same number of assets buys an entirely different feed in the two
/// cases. The second is the fragment feed the owner keeps rejecting: a page
/// per occasion because no occasion has its siblings yet.
///
/// So the gate gets a second question about the same work — of the moments
/// this pass has TOUCHED, what share are WHOLE — and that question is
/// answered here.
///
/// ## The unit is the plan's own moment
///
/// Not a new notion of occasion. `VisionPromisePrioritizer` already breaks a
/// cluster into moments at a gap learned from this roll's own rhythm, and
/// emits them WHOLE precisely so that partial coverage still lands somewhere
/// a story can form. This census re-derives the same partition from the plan
/// it is handed, using the same learned gap (passed in, never re-estimated —
/// the gap is a percentile over the plan's own asset universe and an
/// independently estimated one would be a second definition of "moment"
/// drifting against the first).
///
/// Orphans — the tail block of assets belonging to no cluster — are NOT in
/// the census. The plan emits them sorted by favourite and pixel area, not by
/// moment, so grouping them by time would invent occasions the plan is not
/// trying to complete, and the gate would be measuring the pass against work
/// it never planned.
///
/// ## Cost
///
/// Built once per pass, from the plan the pass already owns: no new scan of
/// the library, no Vision, no clustering. Each rerun then pays one membership
/// test per censused asset. Measured on the owner's 15,445-asset roll (Mac,
/// release): 9.7 ms to build and 1.0 ms to project, both once per pass, and
/// **0.62 ms per rerun** — against reruns that cost seconds each and a pass
/// that costs hours.
public struct RevealMomentCensus: Hashable, Sendable {
    /// Planned moments, as member id groups. Disjoint: clusters overlap on
    /// this roll 2.3 frames to the asset, and `from(...)` resolves that the
    /// way the plan does, by first claim.
    public var moments: [[String]]
    /// The order the pass walks — `VisionPromisePlan.orderedAssetIDs`. Kept
    /// so the completeness curve can be PROJECTED (see
    /// `projectedEligibleScoredCount`) rather than only observed, which is
    /// what lets the loading bar have an honest denominator.
    public var plannedOrder: [String]
    /// What was already scored when the plan was drawn. Those assets are not
    /// in `plannedOrder` — the plan subtracts them — but they are in the
    /// moments, and the gate compares against a `scoredAssetIDs` count that
    /// includes them, so the projection has to know them by name and not only
    /// by number.
    public var alreadyScoredAssetIDs: Set<String>

    public var alreadyScoredCount: Int { alreadyScoredAssetIDs.count }

    public init(
        moments: [[String]],
        plannedOrder: [String],
        alreadyScoredAssetIDs: Set<String>
    ) {
        self.moments = moments
        self.plannedOrder = plannedOrder
        self.alreadyScoredAssetIDs = alreadyScoredAssetIDs
    }

    /// A moment of one frame is complete the instant it is touched, so it can
    /// only ever flatter the score. Excluded — see `from(...)`. Exposed as a
    /// parameter there rather than hard-coded here because the exclusion is a
    /// measured choice and a measured choice has to stay re-measurable.
    public static let defaultMinimumMomentSize = 2

    /// The cluster request the plan uses for assets that belong to no cluster.
    /// Excluded from the census — see the type comment.
    static let orphanRequestID = "vision:orphan-assets"

    /// Derives the census from a promise plan and the clusters it was drawn
    /// over.
    ///
    /// `momentGap` must be the gap the PLAN used
    /// (`VisionPromisePrioritizer.learnedMomentGap` over the plan's own asset
    /// universe); `ReplayPipelineOutput.promiseMomentGap` carries it out of
    /// Core for exactly this reason. `assets` only has to be a superset of the
    /// planned ids — it is used for creation dates, not for the statistic.
    ///
    /// ## Why the CLUSTERS and not just the plan's requests
    ///
    /// A request lists what the plan still has to fetch, which is the cluster
    /// MINUS everything already scored and minus the frontloaded calibration
    /// sample. Building moments from requests alone therefore hides the single
    /// most important thing on the curve: the sample is a thousand assets
    /// stratified across the whole roll, so it TOUCHES about a thousand
    /// different moments and finishes almost none of them. Measured, that
    /// mistake reads 1.000 complete at 1,002 assets scored on the owner's roll
    /// — a gate that would have opened on the exact fragment feed this term
    /// exists to refuse.
    /// The moment is the cluster's occasion, whoever scored its frames.
    ///
    /// ## Which cluster owns a frame
    ///
    /// Clusters overlap; the plan resolves that by first claim as it emits,
    /// and this reconstructs the same resolution — requested clusters in the
    /// plan's own request order first, then the rest — so the census's moments
    /// are disjoint and are the plan's moments, not a second partition of the
    /// same roll.
    ///
    /// ## What is left out, and why
    ///
    /// * Assets in no cluster (the orphan tail). The plan emits them by
    ///   favourite and pixel area, not by moment, so a time grouping of them
    ///   would invent occasions the plan is not trying to finish.
    /// * Members this pass will never attempt — a budget-truncated plan leaves
    ///   some — because a moment that CANNOT complete would drag the share
    ///   down for ever.
    /// * Moments of a single frame, which are complete the instant they are
    ///   touched and so measure nothing. They are 29% of the partition on the
    ///   owner's 15k roll and 33% on his 4,978 one, and keeping them would
    ///   report 0.131 instead of 0.038 at the first roll's opening and 0.250
    ///   instead of 0.083 at the second's — flattering the pass by a tenth to
    ///   a sixth for finishing photographs that were never unfinished.
    public static func from(
        plan: VisionPromisePlan,
        clusters: [ClusterCandidate],
        assets: [AssetRecord],
        momentGap: TimeInterval,
        alreadyScoredAssetIDs: Set<String>,
        minimumMomentSize: Int = RevealMomentCensus.defaultMinimumMomentSize
    ) -> RevealMomentCensus {
        var datesByID: [String: Date] = [:]
        datesByID.reserveCapacity(assets.count)
        for asset in assets { datesByID[asset.stableID] = asset.creationDate }
        // Attemptable this pass: what the plan will walk, plus what earlier
        // passes already did.
        var attemptable = Set(plan.orderedAssetIDs)
        attemptable.formUnion(alreadyScoredAssetIDs)

        let clustersByID = Dictionary(
            clusters.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first }
        )
        var claimOrder: [ClusterCandidate] = []
        var seenClusterIDs: Set<String> = []
        for request in plan.requests where request.clusterID != orphanRequestID {
            guard let cluster = clustersByID[request.clusterID],
                  seenClusterIDs.insert(cluster.id).inserted else { continue }
            claimOrder.append(cluster)
        }
        for cluster in clusters where seenClusterIDs.insert(cluster.id).inserted {
            claimOrder.append(cluster)
        }

        var claimed: Set<String> = []
        var moments: [[String]] = []
        for cluster in claimOrder {
            var members: [String] = []
            for id in cluster.assetIDs
            where attemptable.contains(id) && claimed.insert(id).inserted {
                members.append(id)
            }
            guard !members.isEmpty else { continue }
            // Same order the plan's own `moments(_:)` sees: members sorted by
            // capture time, split wherever the pause exceeds the learned gap.
            var ordered: [(id: String, date: Date)] = []
            ordered.reserveCapacity(members.count)
            for id in members {
                guard let date = datesByID[id] else { continue }
                ordered.append((id: id, date: date))
            }
            ordered.sort { lhs, rhs in
                lhs.date == rhs.date ? lhs.id < rhs.id : lhs.date < rhs.date
            }
            var current: [String] = []
            var previous: Date?
            func closeMoment() {
                if current.count >= max(1, minimumMomentSize) {
                    moments.append(current)
                }
                current = []
            }
            for member in ordered {
                if let previous,
                   member.date.timeIntervalSince(previous) > momentGap {
                    closeMoment()
                }
                current.append(member.id)
                previous = member.date
            }
            closeMoment()
        }
        return RevealMomentCensus(
            moments: moments,
            plannedOrder: plan.orderedAssetIDs,
            alreadyScoredAssetIDs: alreadyScoredAssetIDs
        )
    }

    /// Of the moments scoring has touched, the share that are complete —
    /// `nil` when it has touched none, which is not a failing score, it is no
    /// score at all.
    ///
    /// COMPLETE means every member has been ATTEMPTED, not that every member
    /// produced signals. That is the same set the gate's other terms count
    /// (`scoredAssetIDs` holds attempted assets, including the iCloud-evicted
    /// ones that will never return pixels on this pass), and it is what makes
    /// the term release on its own at the end of a pass instead of pinning a
    /// reader whose originals are in the cloud behind a bar they cannot move.
    public func completeShareOfTouched(scoredAssetIDs: Set<String>) -> Double? {
        var touched = 0
        var complete = 0
        for moment in moments {
            var scored = 0
            for member in moment where scoredAssetIDs.contains(member) {
                scored += 1
            }
            guard scored > 0 else { continue }
            touched += 1
            if scored == moment.count { complete += 1 }
        }
        guard touched > 0 else { return nil }
        return Double(complete) / Double(touched)
    }

    /// The scored-asset count at which the completeness bar is first met,
    /// projected by walking the plan's own order.
    ///
    /// This is a PREDICTION and it is exact for the case it is used in: the
    /// pass scores in plan order and commits in plan order, so the scored set
    /// at any moment is a prefix of `plannedOrder` and the walk below replays
    /// it exactly. It exists because the loading bar's denominator is the
    /// gate's eligibility point, and a gate term whose eligibility point
    /// cannot be named would leave the bar at 100% while the reader waits —
    /// the same dishonesty the bounded window already cost once.
    ///
    /// It is a LOWER bound on the opening, not the opening: the share can dip
    /// below the bar again as a burst of fresh moments is touched, and the
    /// gate is judged at rerun points rather than per asset. The caller's
    /// existing confirmation margin covers that gap.
    ///
    /// `notBefore` is the scored count the gate's OTHER terms already impose.
    /// It is not a tidiness detail: the share opens the pass at 1.0 — the
    /// first moment the plan touches, it also finishes — and dips to a few
    /// percent as the stratified calibration sample fans out across a
    /// thousand different occasions. Measured on the owner's roll, the first
    /// crossing of a 0.30 bar is at FIVE assets scored and the real one is at
    /// 3,451; a projection that reported the transient would put the loading
    /// bar's denominator back where the bounded window already had it wrong.
    ///
    /// Returns the end of the plan when the bar is never met, which is where
    /// `visionPassComplete` opens the feed regardless.
    public func projectedEligibleScoredCount(bar: Double, notBefore: Int = 0) -> Int {
        let end = alreadyScoredCount + plannedOrder.count
        guard bar > 0 else { return alreadyScoredCount }
        var momentIndexByAsset: [String: Int] = [:]
        momentIndexByAsset.reserveCapacity(moments.reduce(0) { $0 + $1.count })
        for (index, moment) in moments.enumerated() {
            for member in moment { momentIndexByAsset[member] = index }
        }
        var remaining = moments.map(\.count)
        var touched = 0
        var complete = 0
        // An earlier pass's work is already on the board before this one takes
        // a step. Without this a resumed pass would re-count its own history
        // as untouched and project an eligibility point in the past.
        func score(_ index: Int) {
            guard remaining[index] > 0 else { return }
            if remaining[index] == moments[index].count { touched += 1 }
            remaining[index] -= 1
            if remaining[index] == 0 { complete += 1 }
        }
        for assetID in alreadyScoredAssetIDs {
            if let index = momentIndexByAsset[assetID] { score(index) }
        }
        if alreadyScoredCount >= notBefore, touched > 0,
           Double(complete) / Double(touched) >= bar {
            return alreadyScoredCount
        }
        for (offset, assetID) in plannedOrder.enumerated() {
            guard let index = momentIndexByAsset[assetID] else { continue }
            score(index)
            let scored = alreadyScoredCount + offset + 1
            guard scored >= notBefore, touched > 0,
                  Double(complete) / Double(touched) >= bar else { continue }
            return scored
        }
        return end
    }
}

public enum StreamingRevealPolicy {
    /// How many assets must be scored before the gate will open.
    ///
    /// The gate used to be measured over the WHOLE roll — 85% of it — which
    /// made the first wait proportional to the library: about five minutes at
    /// five thousand assets and sixteen at fifteen thousand, for the same
    /// phone doing the same work. What that fraction protects is that the
    /// assembly the reader opens is a miniature of their roll and not a
    /// portrait of whichever era the index happened to reach first; and that
    /// property is bought at CONSTANT cost by the era-stratified calibration
    /// sample, which the Vision plan already frontloads.
    ///
    /// So the target is now a bounded window of assets, and the fraction is
    /// kept only as the other end of a `min`: whichever comes first. On a roll
    /// small enough that 85% of it is inside the window, nothing changes at
    /// all; on a large one the wait stops growing.
    public static func revealTargetAssets(
        plannedAssetCount: Int,
        configuration: TuningConfiguration
    ) -> Int {
        let planned = max(0, plannedAssetCount)
        guard planned > 0 else { return 0 }
        let fractionTarget = max(1, Int(
            (Double(planned)
                * max(0, configuration.streamingRevealMinimumScoredFraction))
                .rounded(.up)
        ))
        guard configuration.streamingRevealWindowAssets > 0 else {
            return min(planned, fractionTarget)
        }
        return min(
            planned,
            min(fractionTarget, configuration.streamingRevealWindowAssets)
        )
    }

    /// The scored-asset count at which the reveal gate becomes ELIGIBLE for a
    /// given pass — the window above, floored by the calibration sample the
    /// gate also waits for.
    ///
    /// This exists so the App cannot own a second copy of the arithmetic. It
    /// did: `AppModel` derived its own target from
    /// `passPlannedCount × streamingRevealMinimumScoredFraction`, which under
    /// a bounded window is a number the gate never reaches — so the
    /// confirmation cadence that exists to land the two consecutive
    /// assemblies promptly never fired, and the loading bar counted toward a
    /// denominator eleven times too large. Same class of divergence as the
    /// duplicate ranking pass: a hand-maintained copy of a moving stage with
    /// no mechanism to notice the stage move. Core owns it now; the App reads
    /// it.
    ///
    /// `calibrationPlannedCount` is passed rather than assumed because the
    /// sample size is the App's (`CalibrationSampler`, 1,000 by default) and
    /// the gate's `calibrationComplete` flag is about those exact assets.
    ///
    /// `momentCensus` folds in the completeness term the same way, and it must
    /// be passed wherever the gate is passed one. The number this returns is
    /// the loading bar's denominator; a gate that waits for something the
    /// denominator does not know about is a bar that sits at 100% while the
    /// reader waits, which is the exact defect the bounded window shipped once
    /// already.
    public static func revealEligibilityTarget(
        plannedAssetCount: Int,
        calibrationPlannedCount: Int,
        configuration: TuningConfiguration,
        momentCensus: RevealMomentCensus? = nil
    ) -> Int {
        let base = max(
            max(0, calibrationPlannedCount),
            revealTargetAssets(
                plannedAssetCount: plannedAssetCount,
                configuration: configuration
            )
        )
        let bar = momentQualityBar(configuration: configuration)
        guard let momentCensus, bar > 0 else { return base }
        return max(
            base,
            momentCensus.projectedEligibleScoredCount(bar: bar, notBefore: base)
        )
    }

    /// The share of touched moments that must be whole before the feed opens,
    /// or 0 when the term is switched off.
    public static func momentQualityBar(
        configuration: TuningConfiguration
    ) -> Double {
        guard !RuleSwitches.isDisabled("reveal.momentQuality") else { return 0 }
        return max(0, configuration.streamingRevealCompleteMomentShare)
    }

    /// THE REVEAL LEARNS QUALITY.
    ///
    /// Has this pass finished enough of what it started to be worth showing?
    /// The window term says how many assets are scored; this says what those
    /// assets amount to — of the moments touched, the share that are whole
    /// (see `RevealMomentCensus`). At the window's own opening on the owner's
    /// 15k roll that share is 3.8%, and a feed built there is a page per
    /// half-scored occasion.
    ///
    /// It cannot hold the feed shut for ever, and every escape is deliberate:
    ///
    /// * `visionPassComplete` — the pass has attempted everything, so no more
    ///   evidence is coming and waiting buys nothing. Same hatch, same
    ///   argument as the published-depth cap's.
    /// * no census — a caller that has not built one gets the gate it had
    ///   before this term existed, rather than a gate that silently never
    ///   opens.
    /// * nothing touched yet — a share over an empty denominator is not a
    ///   failing score, it is no score, and the window term is doing the
    ///   waiting at that point anyway.
    /// * `REPLAY_DISABLE=reveal.momentQuality`.
    public static func momentQualityCleared(
        census: RevealMomentCensus?,
        scoredAssetIDs: Set<String>,
        visionPassComplete: Bool,
        configuration: TuningConfiguration
    ) -> Bool {
        let bar = momentQualityBar(configuration: configuration)
        guard bar > 0, !visionPassComplete, let census else { return true }
        guard let share = census.completeShareOfTouched(
            scoredAssetIDs: scoredAssetIDs
        ) else { return true }
        return share >= bar
    }

    /// How many posts of the current assembly may be PUBLISHED — shown to the
    /// reader, and therefore lockable by them — given how much of the library
    /// is scored so far.
    ///
    /// This is the other half of the bounded window and it is not optional.
    /// The lock is a promise: a post the reader has reached can never be
    /// re-ranked afterwards. A reader who swipes to the tail on every rerun
    /// will therefore freeze exactly as much feed as the feed offers them, and
    /// if the feed offers its full depth off a quarter-scored index, that is
    /// what they keep. Measured: 211 posts locked at 26% scored, and `must`
    /// coverage of the feed they end with falls from 338 clusters to 318.
    ///
    /// Capping publication at `k × scored` makes the depth a reader can lock
    /// grow at the speed the index actually learns things; past the point
    /// where the old whole-roll gate would have opened the feed anyway there
    /// is nothing left to compensate for and the cap lifts. Everything it
    /// withholds is still being generated behind the reader — the feed's
    /// footer already tells them more is on the way — so this delays posts, it
    /// never deletes them.
    ///
    /// ## `visionPassComplete` IS NOT OPTIONAL, IT IS THE ESCAPE HATCH
    ///
    /// The fraction release below — "lift once `scoredAssetCount` reaches the
    /// point the whole-roll gate would have opened anyway" — is a release that
    /// can never arrive. `scoredAssetCount` counts assets that were
    /// SUCCESSFULLY scored; an asset whose original lives in iCloud and is
    /// deferred to a Wi-Fi-and-power pass, or one whose bytes are corrupt,
    /// lands in `ioFailureReasons` and never enters that set. A user who is
    /// never on Wi-Fi and power, with more than 15% of their roll in the
    /// cloud, can therefore never satisfy `scored >= 0.85 × planned`, and the
    /// cap would pin them behind a feed of twelve posts for ever — a
    /// permanent, invisible ceiling produced by a mechanism whose entire
    /// justification is that it only ever DELAYS.
    ///
    /// The open decision already has this hatch: it stops waiting when the
    /// pass has ATTEMPTED everything (`visionScoringComplete`), not when
    /// everything succeeded. The cap now has the same one, and it must, because
    /// the two guard the same promise from opposite sides. Passing `true`
    /// returns the assembly whole: there is no more evidence coming, so
    /// withholding depth buys nothing and costs the reader their feed.
    /// `seenDepth` is how far the reader has actually got. It raises the cap
    /// and nothing else — see `streamingRevealReaderMargin` for why that costs
    /// the locked prefix exactly nothing. Defaulted to 0 so every existing
    /// caller, including the harness and the stream simulator, is unchanged
    /// until it passes one.
    public static func publishedDepth(
        assembledCount: Int,
        scoredAssetCount: Int,
        plannedAssetCount: Int,
        visionPassComplete: Bool = false,
        seenDepth: Int = 0,
        configuration: TuningConfiguration
    ) -> Int {
        let perScoredAsset = configuration.streamingPublishedPostsPerScoredAsset
        guard !visionPassComplete,
              perScoredAsset > 0,
              plannedAssetCount > 0
        else {
            return assembledCount
        }
        let fractionTarget = Int(
            (Double(plannedAssetCount)
                * max(0, configuration.streamingRevealMinimumScoredFraction))
                .rounded(.up)
        )
        guard scoredAssetCount < fractionTarget else { return assembledCount }
        let evidenceCap = max(
            configuration.streamingRevealMinimumPosts,
            Int((Double(max(0, scoredAssetCount)) * perScoredAsset)
                .rounded(.down))
        )
        // The reader is the other floor. Whatever the evidence has earned, the
        // feed keeps a margin of finished posts in front of wherever the thumb
        // actually is — otherwise the only reader who ever meets the bottom is
        // the one who is enjoying it.
        //
        // NOTHING IS GRANTED BEFORE THE READER EXISTS. At `seenDepth == 0` the
        // floor is 0, so the first screen is still governed by the evidence
        // term and `streamingRevealMinimumPosts` — otherwise a margin of 24
        // would silently become the real minimum on every small library and
        // publish an assembly the evidence has not earned. On his roll this
        // costs nothing: the evidence cap at the open is `floor(1,248 × 0.02)`
        // = 24, which is the margin anyway.
        let readerFloor = seenDepth > 0
            ? seenDepth + max(0, configuration.streamingRevealReaderMargin)
            : 0
        return min(assembledCount, max(evidenceCap, readerFloor))
    }

    /// Folds one fresh assembly into the reveal state: opens the feed when
    /// the safety gates allow, prunes locked posts the assembly dropped for
    /// cause, counts any locked post that moved, and re-locks through the
    /// reader's current depth against the new assembly.
    ///
    /// `libraryIsComplete` is false while assets are deferred to a later
    /// network pass. It selects the incomplete-library lookahead (0 by
    /// default) so the gate opens the feed without freezing anything the
    /// reader has not reached — see
    /// `TuningConfiguration.streamingRevealIncompleteLibraryLookahead`.
    /// Defaulted to `true` so every caller that genuinely has the whole
    /// library, including the harness and the stream simulator, is unchanged.
    ///
    /// Takes the scored and planned asset COUNTS rather than their ratio,
    /// because both halves of the gate — when it opens, and how deep it
    /// publishes — are now bounded quantities and a ratio has thrown away the
    /// number they are bounded by.
    ///
    /// `scoredAssetIDs` and `momentCensus` are the completeness term. They are
    /// defaulted because the harnesses and the unit tests reason about the
    /// gate without a plan in hand, and a term nobody can supply evidence for
    /// must stand down rather than hold the feed shut — but ANY caller that
    /// drives a real pass has both, and a caller that has them and does not
    /// pass them is measuring a gate the phone does not run.
    public static func advance(
        state: StreamingRevealState,
        assembledQueueIDs: [String],
        calibrationComplete: Bool,
        scoredAssetCount: Int,
        plannedAssetCount: Int,
        visionPassComplete: Bool = false,
        scoredAssetIDs: Set<String> = [],
        momentCensus: RevealMomentCensus? = nil,
        configuration: TuningConfiguration,
        libraryIsComplete: Bool = true
    ) -> StreamingRevealState {
        var next = state

        // A locked post the assembly no longer carries AT ALL was pruned
        // for cause (its media was condemned or reclassified after locking)
        // — the one legitimate way out of the lock: never keep showing
        // condemned media. It leaves the lock quietly.
        let assembledSet = Set(assembledQueueIDs)
        let lockedBeforePrune = next.revealedPostIDs.count
        next.revealedPostIDs.removeAll { !assembledSet.contains($0) }
        next.prunedPostCount += lockedBeforePrune - next.revealedPostIDs.count

        // A locked post still present but MOVED is the failure this design
        // exists to prevent; `pinned(...)` puts it back, this counts it.
        //
        // Counted per POST, not once per assembly. The old form broke out of
        // the loop at the first disagreement, so an assembly that dropped one
        // locked post and shifted the hundred and seventy behind it reported
        // a single violation — and a pass whose lock was misaligned from
        // position five onwards for its whole second half reported "7".
        var movedHere = 0
        for (position, postID) in next.revealedPostIDs.enumerated()
        where position >= assembledQueueIDs.count
            || assembledQueueIDs[position] != postID {
            movedHere += 1
        }
        if movedHere > 0 {
            next.violationCount += 1
            next.movedPostCount += movedHere
        }

        let published = publishedDepth(
            assembledCount: assembledQueueIDs.count,
            scoredAssetCount: scoredAssetCount,
            plannedAssetCount: plannedAssetCount,
            visionPassComplete: visionPassComplete,
            seenDepth: next.seenDepth,
            configuration: configuration
        )

        if !next.isOpen {
            guard calibrationComplete,
                  plannedAssetCount > 0,
                  scoredAssetCount >= revealTargetAssets(
                    plannedAssetCount: plannedAssetCount,
                    configuration: configuration
                  ),
                  momentQualityCleared(
                    census: momentCensus,
                    scoredAssetIDs: scoredAssetIDs,
                    visionPassComplete: visionPassComplete,
                    configuration: configuration
                  )
            else {
                next.eligibleStreak = 0
                return next
            }
            next.eligibleStreak += 1
            guard next.eligibleStreak >= max(1, configuration.streamingRevealStabilityRuns),
                  published >= configuration.streamingRevealMinimumPosts
            else { return next }
            next.isOpen = true
        }

        return lockThroughSeenDepth(
            state: next,
            assembledQueueIDs: assembledQueueIDs,
            publishedDepth: published,
            configuration: configuration,
            libraryIsComplete: libraryIsComplete,
            capActive: publicationCapActive(
                scoredAssetCount: scoredAssetCount,
                plannedAssetCount: plannedAssetCount,
                visionPassComplete: visionPassComplete,
                configuration: configuration
            )
        )
    }

    /// Records that the reader reached `depth` posts into the feed and
    /// freezes everything up to there, plus the lookahead margin.
    ///
    /// Called on every page turn, not only on Core reruns: a reader can
    /// swipe through a dozen posts between two reruns, and a post that was
    /// read but not yet locked is exactly the post a later assembly is free
    /// to move out from under them.
    public static func recordSeen(
        state: StreamingRevealState,
        depth: Int,
        assembledQueueIDs: [String],
        scoredAssetCount: Int,
        plannedAssetCount: Int,
        visionPassComplete: Bool = false,
        configuration: TuningConfiguration,
        libraryIsComplete: Bool = true
    ) -> StreamingRevealState {
        guard state.isOpen else { return state }
        var next = state
        // The reader floor is taken from the depth the reader had BEFORE this
        // page turn, so the runway is granted by where they were, never by
        // where they are going. The margin then re-earns itself on the next
        // turn: that is what makes it a moving window rather than a release.
        let published = publishedDepth(
            assembledCount: assembledQueueIDs.count,
            scoredAssetCount: scoredAssetCount,
            plannedAssetCount: plannedAssetCount,
            visionPassComplete: visionPassComplete,
            seenDepth: next.seenDepth,
            configuration: configuration
        )
        // A reader cannot have reached past what was published to them, and a
        // caller that says otherwise is describing a feed nobody shipped. The
        // clamp is here rather than at the call site because this is the
        // function that turns "reached" into "frozen for ever".
        next.seenDepth = max(next.seenDepth, min(published, max(0, depth)))
        return lockThroughSeenDepth(
            state: next,
            assembledQueueIDs: assembledQueueIDs,
            publishedDepth: published,
            configuration: configuration,
            libraryIsComplete: libraryIsComplete,
            capActive: publicationCapActive(
                scoredAssetCount: scoredAssetCount,
                plannedAssetCount: plannedAssetCount,
                visionPassComplete: visionPassComplete,
                configuration: configuration
            )
        )
    }

    /// Records that the FEED put a post on screen without the reader turning
    /// a page — the automatic activation that happens the instant the pager
    /// appears, and again whenever a rebuilt queue reconciles the visible
    /// post.
    ///
    /// WHY THIS IS NOT `recordSeen`. Opening the app is not reading it. The
    /// pager activates `queue[0]` on `onAppear` before a thumb has moved,
    /// which reached `recordSeen(depth: 1)` — and with the incomplete-library
    /// lookahead at 0 that locks exactly one post: the opener. `seenDepth`
    /// never falls, so that lock is permanent. A local-only first pass whose
    /// opening is a five-to-eleven page run of one subject was therefore
    /// pinned there for good by a user who launched the app once and put the
    /// phone down, and the deferred pass — the entire point of which is to
    /// rewrite an opening assembled without a quarter of the roll — arrived
    /// to find position 0 already promised away.
    ///
    /// So while the library is knowingly incomplete an automatic activation
    /// leaves the lock exactly where it was. The reader's FIRST ACTUAL PAGE
    /// TURN is what starts `seenDepth`, and it locks the post they turned
    /// away from at the same moment, so nothing they have read ever moves.
    ///
    /// Once the library is complete this is `recordSeen` verbatim: with a
    /// real lookahead margin the opener is frozen anyway, and a settled feed
    /// has nothing left to rewrite.
    public static func recordActivated(
        state: StreamingRevealState,
        depth: Int,
        assembledQueueIDs: [String],
        scoredAssetCount: Int,
        plannedAssetCount: Int,
        visionPassComplete: Bool = false,
        configuration: TuningConfiguration,
        libraryIsComplete: Bool = true
    ) -> StreamingRevealState {
        // ONCE A READER EXISTS, THE POST UNDER THEIR EYES NEVER MOVES.
        //
        // The incomplete-library no-op below protects the launch-and-stare
        // case: seenDepth 0 means no thumb has moved, and locking the opener
        // then is the 0808 defect all over again. But a rebuild that
        // reconciles the visible post re-activates it AUTOMATICALLY, and the
        // no-op left that post — the one being read right now — unlocked
        // until the next physical page turn. Two reruns two minutes apart
        // therefore swapped a post while it was being looked at ("i was on
        // one reel and suddenly i got a new one there" — his device, 0809).
        // A reader who has turned even one page is present; the activation
        // locks through the post they are on, clamped to seenDepth + 1 so a
        // reconciliation that lands them deeper can never lock posts nobody
        // has read.
        guard libraryIsComplete || state.seenDepth > 0 else { return state }
        return recordSeen(
            state: state,
            depth: libraryIsComplete ? depth : min(depth, state.seenDepth + 1),
            assembledQueueIDs: assembledQueueIDs,
            scoredAssetCount: scoredAssetCount,
            plannedAssetCount: plannedAssetCount,
            visionPassComplete: visionPassComplete,
            configuration: configuration,
            libraryIsComplete: libraryIsComplete
        )
    }

    /// THE READER'S DEPTH BELONGS TO THE QUEUE THEY READ IT IN.
    ///
    /// An epoch bump retires the whole queue inside `ReplayPipeline.run` — the
    /// posts, their ids, the reader's place in them, gone in one assignment —
    /// and re-mints from scratch. Everything about the old feed goes except
    /// this state, which kept saying the reader was 190 posts deep into a feed
    /// that no longer exists.
    ///
    /// Two mechanisms read that number and both are load-bearing:
    ///
    /// * `publishedDepth`'s reader floor is `seenDepth + margin`, so a fresh
    ///   queue was published 214 posts deep the instant its first post was
    ///   minted — the publication cap that exists to stop a half-built feed
    ///   from being shown was inert on exactly the pass that needed it most.
    /// * `recordActivated` refuses to lock anything on an incomplete library
    ///   until `seenDepth > 0`, precisely so no thumb-free feed gets frozen.
    ///   A carried-over depth walked straight through that door and locked the
    ///   new queue's opening against a reader who had never seen it.
    ///
    /// So the depth resets, the lock empties, and the streak — which counts
    /// consecutive AGREEING assemblies — resets too, because no assembly of
    /// the new queue has ever agreed with anything. `isOpen` deliberately does
    /// NOT: the reader is in a feed and closing it under them to re-run a
    /// reveal they already passed would be the very reorder the lock exists to
    /// prevent. The evaporating locks are counted where evaporating locks have
    /// always been counted, so the next one is visible in the state the pass
    /// leaves behind.
    public static func afterQueueRetirement(
        _ state: StreamingRevealState?
    ) -> StreamingRevealState? {
        guard var next = state else { return nil }
        guard !RuleSwitches.isDisabled("stream.retirementResetsTheReader")
        else { return next }
        next.prunedPostCount += next.revealedPostIDs.count
        next.revealedPostIDs = []
        next.seenDepth = 0
        next.eligibleStreak = 0
        return next
    }

    /// The margin this assembly locks ahead of the reader.
    public static func lookahead(
        configuration: TuningConfiguration,
        libraryIsComplete: Bool
    ) -> Int {
        max(
            0,
            libraryIsComplete
                ? configuration.streamingRevealLookahead
                : configuration.streamingRevealIncompleteLibraryLookahead
        )
    }

    /// Whether the published-depth cap is currently the operative limit — the
    /// same predicate `publishedDepth` applies before its evidence arithmetic.
    ///
    /// While it is, the lock's lookahead is suppressed for EVERY library,
    /// complete or not. This is the regime discovery that un-refused the
    /// reader margin: the committed sweep that measured the margin at −4..−10
    /// must clusters ran with the complete-library lookahead of 12, so
    /// publishing deeper let the lock pre-freeze a dozen unread posts off an
    /// index the cap itself says is thin. His phone runs the incomplete
    /// lookahead of 0 and the same margins measured byte-identical to margin
    /// 0. Pre-freezing unread posts while the cap is active is the entire
    /// measured cost, and this predicate removes it in every configuration —
    /// a reader still freezes what they actually read, which is the promise.
    public static func publicationCapActive(
        scoredAssetCount: Int,
        plannedAssetCount: Int,
        visionPassComplete: Bool,
        configuration: TuningConfiguration
    ) -> Bool {
        guard !visionPassComplete,
              configuration.streamingPublishedPostsPerScoredAsset > 0,
              plannedAssetCount > 0
        else { return false }
        let fractionTarget = Int(
            (Double(plannedAssetCount)
                * max(0, configuration.streamingRevealMinimumScoredFraction))
                .rounded(.up)
        )
        return scoredAssetCount < fractionTarget
    }

    /// Extends the lock to cover the reader's depth plus the lookahead. The
    /// lock only ever grows here; shrinking is the pruning path above.
    ///
    /// The lookahead is bounded by the published depth too: freezing posts
    /// past the end of what the reader can even see would be locking the
    /// index's guesses rather than the reader's history.
    private static func lockThroughSeenDepth(
        state: StreamingRevealState,
        assembledQueueIDs: [String],
        publishedDepth: Int,
        configuration: TuningConfiguration,
        libraryIsComplete: Bool,
        capActive: Bool = false
    ) -> StreamingRevealState {
        var next = state
        // `max(0, …)` and not `max(1, …)`: a zero margin is a legitimate
        // instruction — lock exactly what the reader reached and not one post
        // more — and the old floor of 1 silently turned it into "freeze the
        // opening post before anyone has seen it", which is the whole defect
        // the incomplete-library lookahead exists to avoid.
        let target = min(
            min(assembledQueueIDs.count, publishedDepth),
            next.seenDepth + (capActive ? 0 : lookahead(
                configuration: configuration,
                libraryIsComplete: libraryIsComplete
            ))
        )
        guard target > next.revealedPostIDs.count else { return next }
        // Defensive identity dedup: a post already locked must never be
        // locked twice, whatever an assembly claims.
        //
        // The dedup used to filter the appended slice, which SHORTENS the
        // lock relative to the positions it just consumed — the next call
        // then re-read a position it had already taken, and the lock and the
        // feed drifted apart by one more slot every time. Stop at the
        // duplicate instead: the lock is a prefix or it is nothing.
        var alreadyLocked = Set(next.revealedPostIDs)
        for position in next.revealedPostIDs.count..<target {
            let id = assembledQueueIDs[position]
            guard alreadyLocked.insert(id).inserted else { break }
            next.revealedPostIDs.append(id)
        }
        return next
    }

    /// The published queue, with everything locked pinned to the front in its
    /// locked order.
    ///
    /// One implementation for the app and the simulator. The app had this
    /// inline and the simulator had nothing, so the simulator was measuring a
    /// feed nobody ships and the app was covering for a Core defect it could
    /// not see. `assembled` is the fresh assembly; `fallback` supplies the
    /// spec for a locked id the assembly no longer carries (only reachable
    /// while a caller keeps its own copy — Core's own pipeline never drops a
    /// locked post except with its media).
    ///
    /// Returns `assembled` untouched when the lock is already its prefix,
    /// which after the pipeline's lock guarantees is every time.
    public static func pinned(
        assembled: [PostSpec],
        state: StreamingRevealState,
        fallback: [String: PostSpec] = [:]
    ) -> [PostSpec] {
        guard !state.revealedPostIDs.isEmpty else { return assembled }
        let prefix = assembled.prefix(state.revealedPostIDs.count).map(\.id)
        if prefix == state.revealedPostIDs { return assembled }
        var byID: [String: PostSpec] = [:]
        for post in assembled { byID[post.id] = post }
        var pinned: [PostSpec] = []
        pinned.reserveCapacity(state.revealedPostIDs.count)
        for id in state.revealedPostIDs {
            if let live = byID[id] {
                pinned.append(live)
            } else if let kept = fallback[id] {
                pinned.append(kept)
            }
        }
        let pinnedIDs = Set(pinned.map(\.id))
        return pinned + assembled.filter { !pinnedIDs.contains($0.id) }
    }
}

/// THE HOLD IS DOCTRINE. ITS CONSEQUENCES WERE NEVER AIMED.
///
/// `advanceStreamingReveal` refuses to open the gate mid-scan on a first pass —
/// the owner's ruling, verbatim, three mornings running: *"we can not show a
/// bad initial feed."* That guard is right and it stays. What went wrong is
/// that five other mechanisms kept doing arithmetic for the world it replaced,
/// where the feed opened part-way through the scan, and nothing connected them
/// to the guard that had made that world impossible.
///
/// Two of those five cost the owner an entire evening on 0819 and are answered
/// here, in the one type that owns the question "is the hold on?", so a future
/// change to the hold cannot leave them behind again:
///
/// * **THE BAR'S DENOMINATOR.** The loading bar counted toward
///   `revealEligibilityTarget + 144`, which is the moment the gate *would*
///   have opened. Under the hold that moment buys nothing: the gate opens at
///   COMPLETION. Measured on his 15,451-asset roll, eligibility was 3,221 of a
///   15,4xx-asset plan — so the bar reached 100% roughly a fifth of the way in
///   and then sat there, pinned, for the remaining three quarters of an
///   11.7-minute scan. A bar that lands early and stops is not an optimistic
///   bar, it is a broken one: it tells the reader the wait is over and then
///   asks them to keep waiting, with nothing left to move.
/// * **THE CONFIRMATION CADENCE.** `awaitingFirstReveal` in the scoring loop
///   means "the gate is eligible but has not opened yet, so rerun every 48
///   assets until the two consecutive assemblies it needs land". Under the
///   hold the gate NEVER opens mid-pass, so that condition — once true —
///   stayed true for the entire remainder of the scan, and every 48th asset
///   bought a full-library pipeline rerun and a 34 MB atomic rewrite of the
///   index. Counted in his own trace: **253 `rerun.start` marks in the
///   full-roll session**, stepping by 48 from asset 3,552 to 13,632, against
///   the ~18 the geometric schedule asks for. That is the scan-length
///   regression, and it was bought by a flag that could no longer become
///   false.
///
/// Both are consequences of ONE rule, so both read ONE switch. Ablating
/// `reveal.holdForFinishing` restores the streamed first pass AND, with it,
/// the eligibility-shaped bar and the confirmation cadence that streamed pass
/// needs — they cannot disagree, because there is nothing here for them to
/// disagree with.
public enum FirstPassRevealHold {

    /// Whether the gate is being held shut until the pass completes.
    ///
    /// The single definition. `AppModel.advanceStreamingReveal` asks it to DO
    /// the hold; the bar and the rerun cadence ask it to stop pricing a reveal
    /// that is not coming. Two hand-written copies of this condition is
    /// exactly the drift that produced the 99% bar.
    public static func isActive(firstPassComplete: Bool) -> Bool {
        !firstPassComplete && !RuleSwitches.isDisabled("reveal.holdForFinishing")
    }

    /// What the loading bar is actually counting toward.
    ///
    /// Under the hold, the whole plan: the reader is waiting for the pass to
    /// END, so the pass's own asset count is the honest denominator and the
    /// bar moves for every asset scored right through the tail. An allowance
    /// for work that still stands between the reader and the feed rides on top,
    /// reserved at plan time so the denominator never moves under them. Nothing
    /// asks for one today, and the app passes zero.
    ///
    /// Without the hold, the shipped arithmetic, unchanged: the gate's
    /// eligibility point plus the confirmation assemblies the dense cadence
    /// below spends, capped by the plan so a small roll still reaches 100%,
    /// with the allowance added outside the cap for the same reason.
    ///
    /// - Parameter confirmationAssets: the assets the post-eligibility cadence
    ///   spends landing the gate's two consecutive assemblies. Zero under the
    ///   hold by construction — see `confirmationCadenceApplies`.
    public static func barDenominator(
        plannedAssetCount: Int,
        eligibilityTarget: Int,
        confirmationAssets: Int,
        bloomAllowanceAssets: Int,
        holdIsActive: Bool
    ) -> Int {
        let planned = max(0, plannedAssetCount)
        let allowance = max(0, bloomAllowanceAssets)
        if holdIsActive {
            return max(1, planned + allowance)
        }
        let target = max(0, eligibilityTarget) + max(0, confirmationAssets)
        return max(1, min(planned, target) + allowance)
    }

    /// Whether the 48-asset confirmation cadence can still buy a reveal.
    ///
    /// It cannot under the hold, and that is the whole finding: the cadence is
    /// not wrong, it is aimed at a gate that has been welded shut for the
    /// duration. The geometric schedule takes over — which is what a pass
    /// nobody is waiting to be let out of should have been running all along.
    public static func confirmationCadenceApplies(holdIsActive: Bool) -> Bool {
        !holdIsActive
    }
}

/// WHEN A PASS STOPS TO REBUILD THE WHOLE FEED.
///
/// Every rerun is a full run of every Core stage over the whole library
/// followed by an atomic rewrite of the entire index — 34 MB on the owner's
/// roll — so the shape of this schedule is most of what a scan costs beyond
/// scoring itself. It lived in the App as one four-branch expression, which is
/// where the 0819 regression hid: a flag that could no longer become false
/// turned a bounded confirmation cadence into "every 48 assets, for ever", and
/// nothing on the Mac could count what that did to a 15,000-asset pass.
///
/// Extracted for exactly the reason `revealEligibilityTarget` was: the App is
/// not allowed to own arithmetic this expensive where no test can reach it.
/// The branches are transcribed unchanged; the only thing that moved is who
/// can ask them a question.
public enum PassRerunSchedule {

    /// Everything the decision reads, so a test can state a pass and count.
    public struct Inputs: Equatable, Sendable {
        /// Assets scored by THIS pass.
        public var completed: Int
        /// The geometric schedule's next appointment.
        public var nextRerunAt: Int
        /// A feed already exists and is not being waited for.
        public var hasStableFirstFeed: Bool
        /// The reveal's eligibility point is within one opening cadence.
        public var revealWithinReach: Bool
        /// The reader has outrun the feed since the last rerun.
        public var readerPressure: Bool
        /// The gate is eligible, shut, and CAN still open this pass. False
        /// whenever the first-pass hold is active — see `FirstPassRevealHold`.
        public var awaitingFirstReveal: Bool

        public init(
            completed: Int,
            nextRerunAt: Int,
            hasStableFirstFeed: Bool = false,
            revealWithinReach: Bool = false,
            readerPressure: Bool = false,
            awaitingFirstReveal: Bool = false
        ) {
            self.completed = completed
            self.nextRerunAt = nextRerunAt
            self.hasStableFirstFeed = hasStableFirstFeed
            self.revealWithinReach = revealWithinReach
            self.readerPressure = readerPressure
            self.awaitingFirstReveal = awaitingFirstReveal
        }
    }

    public static func shouldRerun(_ inputs: Inputs) -> Bool {
        let completed = inputs.completed
        if inputs.readerPressure { return true }
        if inputs.hasStableFirstFeed { return completed >= inputs.nextRerunAt }
        if inputs.revealWithinReach {
            return (completed <= 24 && completed.isMultiple(of: 4))
                || (completed > 24 && completed <= 240
                    && completed.isMultiple(of: 24))
                || (completed > 240 && completed >= inputs.nextRerunAt)
                || (inputs.awaitingFirstReveal && completed.isMultiple(of: 48))
        }
        return (completed <= 12 && completed.isMultiple(of: 4))
            || (completed > 12 && completed <= 240
                && completed.isMultiple(of: 96))
            || (completed > 240 && completed >= inputs.nextRerunAt)
            || (inputs.awaitingFirstReveal && completed.isMultiple(of: 48))
    }

    /// The next appointment after a rerun that KEPT one.
    ///
    /// ×1.3, capped: uncapped, the last full-roll gaps were 1,500-2,600 assets
    /// — 11 to 19 minutes of frozen queue at the measured device rate. 400
    /// assets is about three minutes at worst.
    public static func advanced(nextRerunAt: Int, completed: Int) -> Int {
        guard completed >= nextRerunAt else { return nextRerunAt }
        return max(
            completed + 48,
            min(Int(Double(completed) * 1.3), completed + 400)
        )
    }
}
