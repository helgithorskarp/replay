import Foundation

public struct PreparedPost: Codable, Hashable, Sendable {
    public var candidate: PostCandidate
    public var spec: PostSpec
    public var musicMatch: MusicMatch

    public init(
        candidate: PostCandidate,
        spec: PostSpec,
        musicMatch: MusicMatch
    ) {
        self.candidate = candidate
        self.spec = spec
        self.musicMatch = musicMatch
    }
}

public enum PostMaterializer {
    /// Writes every candidate's copy.
    ///
    /// THE COLLISION MACHINERY IS GONE, and it is gone because there is
    /// nothing left for it to avoid. It existed because the writer drew
    /// sentences from lists — two posts sharing their facts shared their
    /// words, which is how a feed ended up with three "dog, mostly"s — so
    /// this pass carried a running set of everything already said and asked
    /// the writer for its next sentence on a clash.
    ///
    /// A caption is now a place and a date. Two posts that say the same thing
    /// are two posts that WERE at the same place on the same day, and asking
    /// one of them to say something else would be asking it to lie. The
    /// remedy for a feed that repeats itself is a feed that stops telling one
    /// afternoon twice, which is grouping's job and is enforced two stages
    /// upstream.
    public static func prepare(
        candidates: [PostCandidate],
        tracks: [MusicTrack]
    ) throws -> [PreparedPost] {
        _ = try MusicManifest(tracks: tracks)
        return try candidates.map { candidate in
            try prepare(candidate: candidate, tracks: tracks)
        }
    }

    /// THE ONE PLACE A POST'S WORDS ARE DECIDED, and now the only one.
    ///
    /// There used to be a seed offset here so refresh could re-WORD a
    /// re-telling that landed the same headline as the telling before it.
    /// There is nothing left to offset: the caption is a function of the
    /// occasion's facts and of nothing else, so a re-cut of the same
    /// afternoon says the same true thing, and a re-telling that wants to say
    /// something different has to be a different afternoon.
    public static func prepare(
        candidate: PostCandidate,
        tracks: [MusicTrack]
    ) throws -> PreparedPost {
        let caption = TimePlaceCaption.write(inputs: candidate.captionInputs)
        let music = try MusicMatcher.match(
            target: candidate.musicMood,
            tracks: tracks,
            seed: candidate.noveltySeed
        )
        let cropRects = Dictionary(uniqueKeysWithValues: candidate.orderedAssetIDs.map { assetID in
            (
                assetID,
                candidate.cropHints[assetID].map(CropPlanner.resolvedRect(from:)) ?? .full
            )
        })
        let spec = PostSpec(
            id: "post:\(candidate.id)",
            archetype: candidate.archetype,
            orderedAssetIDs: candidate.orderedAssetIDs,
            cropRects: cropRects,
            videoTrims: candidate.videoTrims,
            headline: caption.copy.headline,
            subhead: caption.copy.subhead,
            trackID: music.track.id,
            seed: candidate.noveltySeed,
            provenance: PostProvenance(
                lens: candidate.lens,
                clusterID: candidate.clusterID,
                candidateID: candidate.id,
                eventIDs: candidate.eventIDs
            ),
            cohesionScore: candidate.cohesionScore,
            layout: candidate.layout,
            tileDimensionsAgree: candidate.tileDimensionsAgree,
            captionNamesNothing: caption.namesNothing,
            captionFamily: caption.copy.family,
            // The facts travel WITH the words, so a queue loaded from disk
            // can be re-captioned without a pipeline pass.
            captionInputs: candidate.captionInputs
        )
        return PreparedPost(
            candidate: candidate,
            spec: spec,
            musicMatch: music
        )
    }
}

public struct RankingContext: Sendable {
    public var assets: [AssetRecord]
    public var signals: [String: VisionSignals]
    public var clusters: [ClusterCandidate]
    public var feedState: FeedState
    public var referenceDate: Date
    public var deviceTimeZone: TimeZone
    public var configuration: TuningConfiguration
    public var seed: UInt64
    /// See `ReplayPipelineInput.ownerNames`. Ranking needs it because the
    /// shrink pass re-writes captions over a trimmed frame set, and a claim
    /// about what is printed in this post has to be re-checked against the
    /// frames the post still ships.
    public var ownerNames: [String]
    /// How much of the library's evidence this assembly has seen (1 for a
    /// complete pass). The feed cap scales with it: a feed built from 60%
    /// of the roll may only claim 60% of `maximumFeedPosts`. Measured on a
    /// streamed pass where a fast reader locked every post the moment it
    /// appeared: partial-evidence assemblies filled the whole cap with
    /// retellings the full pass would never pick, and the final pass then
    /// had no capacity left for late-scored must clusters — 24 of them
    /// crowded out of a capped feed. Scaling the cap keeps the worst-case
    /// lock small enough that full evidence always gets its share.
    public var evidenceFraction: Double
    /// The roll's own places, for the same reason `ownerNames` is here: every
    /// pass that re-cuts a post has to be able to RE-DERIVE its facts from the
    /// frames it is left holding, and a fact that can only be derived at one
    /// site is a fact every other site inherits. That is exactly how a
    /// photograph taken 2024-08-19 shipped headlined "the fourth of july,
    /// documented". Empty means ranking may only DROP a place claim, never
    /// re-earn one, which is the safe direction.
    public var placeIdentity: PlaceIdentity
    /// What a post may say about where it was, asked again of every post this
    /// pass re-cuts. The SAME namer generation used, for the same reason as
    /// `placeIdentity`. Nil when the host loaded no gazetteer: a re-cut may
    /// then only drop a name.
    public var placeNamer: PlaceNamer?
    /// The roll's own frame-scale bar for "somebody is in this frame", handed
    /// over from generation for the same reason `placeIdentity` is: the ranker
    /// re-decides which frames of a folded sitting travel, and a bar it
    /// re-derived from a different asset list would answer a different
    /// question. See `PostGenerationContext.discoveredFaceAreaBar`.
    ///
    /// Zero means nobody handed one over — the ranker then falls back to
    /// `CoreDedupePolicy.companyFaceMinimumArea`, which is the ceiling the
    /// discovered bar is capped at, so the fallback is the strictest form of
    /// the same test rather than a different one.
    public var faceAreaBar: Double
    /// THE DEVICE'S OWN PRINTS, and why the resolved signals are not them.
    ///
    /// `resolvedSignals()` substitutes the 768-d sidecar into every signal it
    /// has one for and leaves the 64-d compact fallback in the rest, which is
    /// right for distance math that is dimension-agnostic and wrong for the
    /// packer: "a page never shows one picture twice" is decided at
    /// `sameMomentPageDistance`, a bar fitted in the device's own space, and
    /// reading it off a 64-d print applies a number that means nothing there.
    /// The app hands `PagePacker` the sidecar or nothing; so does this, so the
    /// page the ranker prices is the page the phone draws.
    public var fullEmbeddings: [String: [Float]]
    /// THE PROPORTIONS OF THE PAGE THIS FEED WILL BE DRAWN ON.
    ///
    /// Page shape is an input to packing — which shapes fit, and how much of
    /// the page each covers — so a ranker that assumed one phone was grading a
    /// screen the reader may not have. The reference page unless a device says
    /// otherwise, which is what every harness and test gets.
    public var pageAspect: Double
    /// WHICH CAPTURE EVENT EACH FRAME BELONGS TO — the pipeline's own answer
    /// to "one occasion", handed over rather than guessed at.
    ///
    /// The ranker used to say, in a comment on the fold invariant, that "the
    /// occasion unit is the capture day … `RankingContext` carries no event
    /// map". That admission is what H4 cost. The coherence relation's clock
    /// clauses are both CALENDAR clauses, so inside one local day every pair
    /// of frames attaches by construction and a post made of three unrelated
    /// sittings reads as one thing — an evening out with a quiet afternoon at
    /// home seven hours earlier and thirty-six kilometres away, a raccoon at
    /// midnight with a portrait from six hours before it. The event layer
    /// already knows better: it read the same clock plus the place jump plus
    /// the visual discontinuity. This is that knowledge arriving where the
    /// question is asked.
    ///
    /// Empty is the honest silence: with no map the relation runs exactly the
    /// calendar it always ran, bit for bit.
    public var eventOfAsset: [String: String]
    /// Would somebody stop on this frame — the interest head's answer for every
    /// frame it can score, the SAME answers generation chose frames with. Empty
    /// when no head is loaded, and then nothing is edited on interest at all.
    public var worthByID: [String: Double]

    public init(
        assets: [AssetRecord],
        signals: [String: VisionSignals],
        clusters: [ClusterCandidate],
        feedState: FeedState = FeedState(),
        referenceDate: Date = Date(),
        deviceTimeZone: TimeZone = .current,
        configuration: TuningConfiguration = .default,
        seed: UInt64 = 0,
        ownerNames: [String] = [],
        evidenceFraction: Double = 1,
        placeIdentity: PlaceIdentity = .empty,
        placeNamer: PlaceNamer? = nil,
        faceAreaBar: Double = 0,
        fullEmbeddings: [String: [Float]] = [:],
        pageAspect: Double = PageShape.referencePageAspect,
        eventOfAsset: [String: String] = [:],
        worthByID: [String: Double] = [:]
    ) {
        self.worthByID = worthByID
        self.placeNamer = placeNamer
        self.fullEmbeddings = fullEmbeddings
        self.pageAspect = pageAspect
        self.eventOfAsset = eventOfAsset
        self.faceAreaBar = faceAreaBar > 0
            ? faceAreaBar
            : CoreDedupePolicy.companyFaceMinimumArea
        self.assets = assets
        self.signals = signals
        self.clusters = clusters
        self.feedState = feedState
        self.referenceDate = referenceDate
        self.deviceTimeZone = deviceTimeZone
        self.configuration = configuration
        self.seed = seed
        self.ownerNames = ownerNames
        self.evidenceFraction = evidenceFraction
        self.placeIdentity = placeIdentity
    }
}

/// A first-run feed is provisional until the complete Vision pass finishes.
/// Keeping every four-signal recipe as a frozen prefix permanently rewards
/// whichever assets happened to decode first. Rebuild unliked provisional
/// recipes from the latest candidate pool while preserving explicit likes,
/// exclusions, and telling history. Completed indexes remain completely stable.
public enum StreamingRankingPolicy {
    public static func rankingBase(
        from state: FeedState,
        isProvisionalIndex: Bool
    ) -> FeedState {
        guard isProvisionalIndex else { return state }
        var result = state
        result.queue = state.queue.filter {
            state.likedPostIDs.contains($0.id)
        }
        result.lastShownPositions = [:]
        for (position, post) in result.queue.enumerated() {
            for assetID in post.orderedAssetIDs {
                result.lastShownPositions[assetID] = position
            }
        }
        return result
    }
}

public struct RankingSelection: Codable, Hashable, Sendable {
    public var position: Int
    public var candidateID: String
    public var baseScore: Double
    public var dynamicBonuses: [String: Double]

    public init(
        position: Int,
        candidateID: String,
        baseScore: Double,
        dynamicBonuses: [String: Double]
    ) {
        self.position = position
        self.candidateID = candidateID
        self.baseScore = baseScore
        self.dynamicBonuses = dynamicBonuses
    }
}

public struct RankingResult: Codable, Hashable, Sendable {
    public var posts: [PostSpec]
    public var selectedCandidateIDs: [String]
    public var explanations: [RankingBreakdown]
    public var selectionLog: [RankingSelection]
    public var constraintWarnings: [String]
    /// Candidates this stage MINTED rather than received.
    ///
    /// Ranking has always been a chooser: every post it returns came in as a
    /// candidate, so a caller holding the candidate list could look any post
    /// up by its `provenance.candidateID`. `splitIncoherentPosts` breaks that
    /// — a post cut out of a union of strangers has a candidate id nobody
    /// upstream has ever seen — and a caller that cannot look one up is a
    /// caller that cannot see the split parts at all. It was written for
    /// `FeedCaptionVariety` (retired 0821 with the writer); the pipeline and
    /// the harnesses still read it to reconcile a ranked post with the recipe
    /// it was cut from.
    ///
    /// Optional because it is persisted alongside a result written before the
    /// field existed, and Swift's synthesised `Codable` does not default a
    /// missing key.
    public var mintedCandidates: [PostCandidate]?
    /// How many opening slots the storefront pass placed one by one. Nil or
    /// zero when it did not run, and then `OpenerGuard` still owes the opening
    /// its two repairs; when it did run, both would only undo it.
    public var arrangedOpening: Int?

    public init(
        posts: [PostSpec],
        selectedCandidateIDs: [String],
        explanations: [RankingBreakdown],
        selectionLog: [RankingSelection],
        constraintWarnings: [String] = [],
        mintedCandidates: [PostCandidate]? = nil,
        arrangedOpening: Int? = nil
    ) {
        self.posts = posts
        self.selectedCandidateIDs = selectedCandidateIDs
        self.explanations = explanations
        self.selectionLog = selectionLog
        self.constraintWarnings = constraintWarnings
        self.mintedCandidates = mintedCandidates
        self.arrangedOpening = arrangedOpening
    }

    public func explanation(for candidateID: String) -> RankingBreakdown? {
        explanations.first { $0.candidateID == candidateID }
    }
}

public enum FeedRanker {
    public static func rank(
        _ prepared: [PreparedPost],
        context: RankingContext
    ) -> RankingResult {
        var prepared = prepared
        let assetsByID = Dictionary(uniqueKeysWithValues: context.assets.map { ($0.stableID, $0) })
        // THE ONE PAGE, built once for the whole pass. Every rule below that
        // asks what a post is drawn as asks this and nothing else — see
        // `PageLaw` for the four answers it replaces.
        let pageLaw = RankingPolicy.pageLaw(
            prepared: prepared, assetsByID: assetsByID, context: context
        )
        let clustersByID = Dictionary(uniqueKeysWithValues: context.clusters.map { ($0.id, $0) })
        let likedPosts = context.feedState.queue.filter {
            context.feedState.likedPostIDs.contains($0.id)
        }
        var descriptors = prepared.map {
            storyDescriptor(
                assetIDs: $0.spec.orderedAssetIDs,
                lens: $0.candidate.lens,
                assetsByID: assetsByID,
                signals: context.signals
            )
        }
        // Loop-invariant per-candidate values. Rebuilding the asset set and
        // recipe signature inside every hardConstraintReasons call priced the
        // allocations at ~10% of a full ranking pass; they only change when a
        // shrink rewrites the candidate, which updates them alongside the
        // descriptor.
        var candidateAssetSets = prepared.map { Set($0.spec.orderedAssetIDs) }
        var candidateRecipes = prepared.map { recipeSignature($0.spec.orderedAssetIDs) }
        // The near-duplicate wall's half of the same bargain. Vectors are
        // copy-on-write shares of the signal store's own buffers, so this
        // costs a retain per frame rather than an embedding per frame.
        var candidateFrames = prepared.map {
            nearDuplicateFrames($0.spec, assetsByID: assetsByID, context: context)
        }
        let shownFrameReader: @Sendable (PostSpec) -> [ShownFrames.Entry] = {
            shownFrames($0, assetsByID: assetsByID, context: context)
        }
        let retainedDescriptors = context.feedState.queue.map {
            storyDescriptor(
                assetIDs: $0.orderedAssetIDs,
                lens: $0.provenance.lens,
                assetsByID: assetsByID,
                signals: context.signals
            )
        }
        var retainedTellingCounts = Dictionary(
            grouping: context.feedState.queue,
            by: tellingKey
        ).mapValues(\.count)
        for post in context.feedState.queue {
            retainedTellingCounts[post.provenance.clusterID, default: 0] += 1
        }
        let retainedRecipeSignatures = Set(
            context.feedState.queue.map { recipeSignature($0.orderedAssetIDs) }
        )
        // Recipe signatures alone cannot catch a retelling whose retained
        // copy was TRIMMED after ranking (the shrink pass edits media): the
        // fresh untrimmed candidate carries a different signature under the
        // same identity, ranked again, and a streamed feed locked the same
        // post twice. Identity is the stronger test.
        let retainedPostIDs = Set(context.feedState.queue.map(\.id))
        let occasionBudget = occasionBudgets(
            prepared,
            configuration: context.configuration,
            signals: context.signals
        )
        let assetSubjectKeys = RecurringSubjectBudget.assetSubjectKeys(
            assets: context.assets,
            signals: context.signals
        )
        let subjectStamps = RecurringSubjectBudget.stamps(
            retained: context.feedState.queue,
            prepared: prepared,
            assets: context.assets,
            signals: context.signals,
            subjectKeys: RuleSwitches.isDisabled("rank.budgetByPrint")
                ? [:] : assetSubjectKeys,
            timeZone: context.deviceTimeZone,
            configuration: context.configuration
        )
        var rejectionReasons: [String: Set<String>] = [:]
        // THE PARTITION LEDGER — which candidates are kinds of one occasion,
        // which candidate is their parent fallback, and which frame each kind
        // was minted holding. Built from the CANDIDATES, before anything below
        // re-cuts them, because the shipping contract has to know what the
        // partition WAS. Empty (and every rule it feeds inert) when nothing
        // kind-split, or under `rank.kindsShipWholeOrNotAtAll`.
        //
        // And from the RETAINED QUEUE, which is the other half of the feed
        // this law is about: a parent already standing in the queue was
        // subtracted from `prepared` before ranking, so without this the
        // ledger would swear the group has no parent and let a lone kind ship
        // beside it (see `retainedParentGroups`).
        let partitions = KindPartitionLedger(
            prepared: prepared, retained: context.feedState.queue
        )
        // The ladder depth is scored against, measured ONCE off the candidate
        // pool this pass was handed — the roll's own offer, before anything
        // has been chosen or shrunk. Every later re-score (the shrink pass, a
        // minted part) reads the same ladder on purpose: a post that lost
        // frames has to fall against the roll it is competing in, not against
        // a ladder that moved underneath it.
        let depthScale = DepthScale.measure(
            prepared.map { item in
                depthUnit(
                    assets: item.candidate.orderedAssetIDs.compactMap { assetsByID[$0] },
                    distinctAssetCount: Set(item.candidate.orderedAssetIDs).count,
                    timeZone: context.deviceTimeZone
                )
            }
        )
        var base = prepared.enumerated().map { index, item -> RankedValue in
            let candidateAssets = item.candidate.orderedAssetIDs.compactMap { assetsByID[$0] }
            let components = scoreComponents(
                item: item,
                assets: candidateAssets,
                cluster: clustersByID[item.candidate.clusterID],
                likedPosts: likedPosts,
                depthScale: depthScale,
                context: context
            )
            let total = ReplayMath.stableSum(components)
            if !context.feedState.hiddenAssetIDs.isDisjoint(with: item.spec.orderedAssetIDs) {
                rejectionReasons[item.candidate.id, default: []].insert("hidden-asset")
            }
            if retainedPostIDs.contains(item.spec.id) {
                rejectionReasons[item.candidate.id, default: []]
                    .insert("already-in-queue")
            }
            // THE BELT BESIDE THAT ONE, for the occasion rather than the post.
            //
            // `already-in-queue` bars a post the reader is holding. It says
            // nothing about a KIND whose parent the reader is holding, and
            // that is the same defect one level up: the queued parent already
            // tells this occasion whole, so a kind of it can only arrive as a
            // second telling of frames already on screen — and never as a
            // complete partition, because its siblings are barred by the same
            // frames. Refused at candidacy, which is cheaper and steadier than
            // letting it win a slot and having `resolveKindPartitions` take it
            // back below.
            //
            // The empty-set test first: `kindPartitionGroup` scans a string,
            // this loop runs once per candidate, and almost every pass has no
            // retained parent at all.
            if !partitions.retainedParentGroups.isEmpty,
               let group = RankingPolicy
                .kindPartitionGroup(item.candidate.clusterID),
               partitions.retainedParentGroups.contains(group) {
                rejectionReasons[item.candidate.id, default: []]
                    .insert("parent-telling-already-in-queue")
            }
            if candidateAssets.contains(where: { asset in
                context.feedState.excludedDateRanges.contains { $0.contains(asset.creationDate) }
            }) {
                rejectionReasons[item.candidate.id, default: []].insert("excluded-date-range")
            }
            // Mirrors the live constraint: heroes get up to
            // maximumHeroTellingsPerCluster, and hardConstraintReasons still
            // applies the same-moment test to any second telling. A hardcoded
            // 1 here unconditionally refused, on every re-rank against a
            // retained queue, the second distinct-moment hero the tuned
            // profile pays for.
            let retainedTellingLimit = item.candidate.archetype == .heroShot
                ? max(1, context.configuration.maximumHeroTellingsPerCluster)
                : max(
                    1,
                    context.configuration.maximumClusterArchetypeTellings
                )
            if retainedTellingCounts[
                tellingKey(item.candidate),
                default: 0
            ] >= retainedTellingLimit {
                rejectionReasons[item.candidate.id, default: []]
                    .insert("cluster-archetype-already-told")
            }
            if retainedTellingCounts[
                item.candidate.clusterID,
                default: 0
            ] >= max(1, context.configuration.maximumClusterTellings) {
                rejectionReasons[item.candidate.id, default: []]
                    .insert("cluster-already-told")
            }
            if retainedRecipeSignatures.contains(
                recipeSignature(item.spec.orderedAssetIDs)
            ) {
                rejectionReasons[item.candidate.id, default: []]
                    .insert("duplicate-media-recipe")
            }
            return RankedValue(index: index, total: total, components: components)
        }

        // Generation deliberately emits variants. Keep them available here so
        // the constrained selector can choose non-conflicting tellings, while
        // `ConstraintState` bounds cluster/archetype reuse and admits each exact
        // media recipe only once. Refresh remains the explicit re-telling path.
        let orderedBase = base.sorted(by: rankedOrder(prepared: prepared))
        let allEligible = orderedBase.filter {
            rejectionReasons[prepared[$0.index].candidate.id, default: []].isEmpty
        }
        let candidateLimit = max(0, context.configuration.maximumRankingCandidates)
        var eligible = Array(allEligible.prefix(candidateLimit))
        var includedIndices = Set(eligible.map(\.index))
        var representedMonths: Set<String> = []
        var representedLenses: Set<LensType> = []
        for value in allEligible {
            let candidate = prepared[value.index].candidate
            let month = representativeMonth(
                candidate,
                assetsByID: assetsByID,
                timeZone: context.deviceTimeZone
            )
            if representedMonths.insert(month).inserted
                || representedLenses.insert(candidate.lens).inserted {
                if includedIndices.insert(value.index).inserted {
                    eligible.append(value)
                }
            }
        }
        for value in allEligible where !includedIndices.contains(value.index) {
            rejectionReasons[prepared[value.index].candidate.id, default: []]
                .insert("ranking-candidate-budget")
        }
        // A PARTITION'S PARENT NEVER COSTS ANOTHER CANDIDATE ITS PLACE.
        //
        // `maximumRankingCandidates` caps the pool, and the fallback is an
        // EXTRA offer rather than a competitor for that cap. Letting it sit
        // inside the prefix pushed real candidates out with
        // `ranking-candidate-budget` and cost the owner's roll TEN posts of
        // feed-wide churn for occasions nobody had asked to re-tell. Admitted
        // beside the budget, exactly as the month-and-lens representation loop
        // directly above admits its own picks.
        for parent in partitions.parentIndices.sorted() {
            let id = prepared[parent].candidate.id
            guard (rejectionReasons[id] ?? []) == ["ranking-candidate-budget"]
                    || (rejectionReasons[id] ?? []).isEmpty
            else { continue }
            rejectionReasons[id]?.remove("ranking-candidate-budget")
            if rejectionReasons[id]?.isEmpty == true { rejectionReasons[id] = nil }
            guard includedIndices.insert(parent).inserted else { continue }
            eligible.append(base[parent])
        }
        guard !eligible.isEmpty else {
            return result(
                prepared: prepared,
                selected: [],
                base: base,
                dynamicByIndex: [:],
                rejectionReasons: rejectionReasons,
                warnings: []
            )
        }

        let retainedOpeningCount = min(
            context.feedState.queue.count,
            context.configuration.openingCount
        )
        let openingSlots = max(
            0,
            context.configuration.openingCount - retainedOpeningCount
        )
        // The cap a partial-evidence assembly may fill. A complete pass
        // keeps the full cap — bit-identical to before this field existed.
        // Partial passes earn slots per scored asset (see the policy doc).
        let evidenceCap = RankingPolicy.evidenceCap(
            scoredSignals: context.signals.count,
            evidenceComplete: context.evidenceFraction >= 1,
            configuration: context.configuration
        )
        let selectionCapacity = max(
            0,
            evidenceCap - context.feedState.queue.count
        )
        let openingTarget = min(openingSlots, eligible.count, selectionCapacity)
        let retainedHeroCount = context.feedState.queue.filter {
            $0.archetype == .heroShot
        }.count
        let eligibleNonHeroCount = eligible.filter {
            prepared[$0.index].candidate.archetype != .heroShot
        }.count
        // THE HERO ECONOMY, ONE FORMULA. Two lived here: this one, computed
        // once from PROJECTED capacity with a `ceil`, and a second inside the
        // per-candidate refusal computed from what had actually SHIPPED with a
        // `floor` — and the second silently replaced the first everywhere
        // outside the opening beam, which is most of the feed. So the global
        // number was a cap on the opening wearing the name of a cap on the
        // feed, and moving `maximumHeroFraction` moved two different rules by
        // two different amounts.
        //
        // `RankingPolicy.heroCeiling` is the one answer now, asked of the
        // shipped count at both sites. This variable keeps ONLY the two
        // relaxations, which are not the same question: a library whose every
        // eligible telling is a hero has no ratio to hold, and an opening that
        // arithmetically cannot be filled without heroes gets the heroes it
        // needs.
        var maximumTotalHeroPosts: Int
        if eligibleNonHeroCount == 0 {
            maximumTotalHeroPosts = context.configuration.maximumFeedPosts
        } else {
            let nonHeroCapacity = min(selectionCapacity, eligibleNonHeroCount)
            maximumTotalHeroPosts = max(
                retainedHeroCount,
                RankingPolicy.heroCeiling(
                    nonHeroPosts: nonHeroCapacity,
                    rounding: .up,
                    configuration: context.configuration
                )
            )
        }
        let totalOpeningCount = min(
            context.configuration.openingCount,
            context.feedState.queue.count + openingTarget
        )
        let retainedOpeningHeroCount = context.feedState.queue
            .prefix(context.configuration.openingCount)
            .filter { $0.archetype == .heroShot }
            .count
        let availableOpeningNonHeroes = context.feedState.queue
            .prefix(context.configuration.openingCount)
            .filter { $0.archetype != .heroShot }
            .count + eligibleNonHeroCount
        let minimumRequiredHeroes = max(
            0,
            totalOpeningCount - availableOpeningNonHeroes
        )
        // The fraction cap is a normal-library quality rule, not a reason to
        // publish an incomplete opening when the viable library is dominated by
        // isolated, high-quality memories. Relax it only as far as the opening
        // mathematically requires; the opening-specific cap below remains one
        // hero whenever enough non-hero stories exist.
        maximumTotalHeroPosts = max(
            maximumTotalHeroPosts,
            retainedHeroCount
                + max(0, minimumRequiredHeroes - retainedOpeningHeroCount)
        )
        let openingHeroLimit = max(
            retainedOpeningHeroCount,
            minimumRequiredHeroes,
            max(0, context.configuration.openingMaximumHeroPosts)
        )
        let opening = selectOpening(
            target: openingTarget,
            eligible: eligible,
            prepared: prepared,
            assetsByID: assetsByID,
            descriptors: descriptors,
            retainedDescriptors: retainedDescriptors,
            occasionBudget: occasionBudget,
            maximumTotalHeroPosts: maximumTotalHeroPosts,
            openingHeroLimit: openingHeroLimit,
            subjectStamps: subjectStamps,
            partitions: partitions,
            pageLaw: pageLaw,
            context: context
        )
        var selected = opening.indices
        var warnings: [String] = []
        /// Slots whose winner brought its occasion a shape the reader had
        /// already seen for it. Reported so a run can be asked whether the
        /// redundancy price ever fired before its numbers are believed — a
        /// neutral result with zero opportunities is a wiring bug, not a null
        /// result. `formLayoutRepeats` counts the weaker signal (the bare
        /// layout) separately, because the two are priced apart.
        var formRepeats = 0
        var formLayoutRepeats = 0
        if openingHeroLimit > max(
            retainedOpeningHeroCount,
            max(0, context.configuration.openingMaximumHeroPosts)
        ) {
            warnings.append(
                "Opening hero cap relaxed only because too few non-hero stories were available to complete the opening."
            )
        }
        if openingTarget > 0,
           (!opening.metDiversity || selected.count < openingTarget) {
            // The opening is a preference about the first few positions, not a
            // licence to discard the library. A real, sparse library often
            // cannot satisfy month/lens diversity within the cooldown and
            // adjacency rules, and returning here abandoned the continuation
            // phase entirely — publishing four posts out of a hundred-plus
            // valid candidates. Keep the best safe partial opening, record the
            // warning, and go on to build the rest of the feed under the
            // ongoing constraints, which are enforced independently below.
            warnings.append(
                "Opening diversity is infeasible under cooldown/adjacency constraints; published the best safe partial opening and continued."
            )
        }

        var dynamicByIndex = opening.dynamicByIndex
        let selectedSet = Set(selected)
        var remaining = eligible.filter { !selectedSet.contains($0.index) }
        let monthByIndex = Dictionary(uniqueKeysWithValues: prepared.indices.map { index in
            (
                index,
                representativeMonth(
                    prepared[index].candidate,
                    assetsByID: assetsByID,
                    timeZone: context.deviceTimeZone
                )
            )
        })
        var selectedMonths = Set(
            context.feedState.queue
                .prefix(context.configuration.openingCount)
                .map {
                    representativeMonth(
                        $0,
                        assetsByID: assetsByID,
                        timeZone: context.deviceTimeZone
                    )
                }
        )
        selectedMonths.formUnion(selected.compactMap { monthByIndex[$0] })
        var selectedYears = Set(selectedMonths.map { String($0.prefix(4)) })
        var selectedArchetypes = Set(
            context.feedState.queue
                .prefix(context.configuration.openingCount)
                .map(\.archetype)
        )
        selectedArchetypes.formUnion(selected.map { prepared[$0].candidate.archetype })
        // Two posts wearing the same headline read as the feed repeating
        // itself no matter how different their media is.
        // Captions are date-derived templates, so unrelated stories collide
        // on headlines all the time ("one morning in January" fits two
        // different trips). A collision must never delete a story — a
        // 12-frame Universal Studios day vanished that way — it only keeps
        // identical headlines from sitting near each other.
        var selectedHeadlines: [String: (clusterID: String, position: Int)] = [:]
        for (position, post) in context.feedState.queue.enumerated() {
            selectedHeadlines[post.headline] = (post.provenance.clusterID, position)
        }
        for (order, index) in selected.enumerated() {
            selectedHeadlines[prepared[index].spec.headline] =
                (prepared[index].candidate.clusterID, order)
        }
        /// The drawn page count, for the form ledger. Bound once so the
        /// ledger prices the pages the reader swipes, not the pre-packing
        /// grouping the app stopped drawing.
        let packedPages: @Sendable (PostSpec) -> Int = { pageLaw.pageCount(of: $0) }
        var constraintState = ConstraintState(
            posts: context.feedState.queue,
            subjectStamps: subjectStamps,
            packedPageCount: packedPages,
            shownFrameReader: shownFrameReader
        )
        var exposureLedger: [(
            month: String,
            year: String,
            clusterID: String,
            lens: LensType,
            eventIDs: Set<String>
        )] =
            context.feedState.queue.suffix(12).map { post in
                let month = post.orderedAssetIDs.first
                    .flatMap { assetsByID[$0] }
                    .map { ReplayMath.monthKey(for: $0, fallback: context.deviceTimeZone) }
                    ?? "0000-00"
                return (
                    month,
                    String(month.prefix(4)),
                    post.provenance.clusterID,
                    post.provenance.lens,
                    Set(post.provenance.eventIDs ?? [])
                )
            }
        for index in selected {
            constraintState.add(prepared[index].spec)
        }

        // Embeddings of every shipped frame, bucketed by local day, for the
        // cross-post lookalike check in the shrink pass.
        var dayKeyMemo: [String: String] = [:]
        func shippedDayKey(_ asset: AssetRecord) -> String {
            if let known = dayKeyMemo[asset.stableID] { return known }
            let key = computeShippedDayKey(asset)
            dayKeyMemo[asset.stableID] = key
            return key
        }
        func computeShippedDayKey(_ asset: AssetRecord) -> String {
            let zone = ReplayMath.timeZone(for: asset, fallback: context.deviceTimeZone)
            let parts = ReplayMath.localComponents(
                asset.creationDate, timeZone: zone, components: [.year, .month, .day]
            )
            return String(
                format: "%04d-%02d-%02d",
                parts.year ?? 0, parts.month ?? 0, parts.day ?? 0
            )
        }
        var usedVectorsByDay: [String: [(vector: [Double], time: Date)]] = [:]
        func recordShippedVectors(_ spec: PostSpec) {
            for id in spec.orderedAssetIDs {
                guard let vector = context.signals[id]?.featureVector,
                      vector.count >= 16,
                      let asset = assetsByID[id] else { continue }
                usedVectorsByDay[shippedDayKey(asset), default: []]
                    .append((vector, asset.creationDate))
            }
        }
        for post in context.feedState.queue { recordShippedVectors(post) }
        for index in selected { recordShippedVectors(prepared[index].spec) }

        /// Score one candidate for the slot about to be filled, or nil when a
        /// hard constraint refuses it there. Split out of `chooseWinner` so
        /// the form-substitution pass can price a sibling on exactly the same
        /// terms the winner was priced on — two scoring paths would let a
        /// substitute win a slot it could not have won honestly.
        /// Hard-constraint reasons for one candidate at the position the
        /// selection has reached. Named because the parent hold below has to
        /// ask it of a candidate that is not the one being evaluated.
        func refusals(_ index: Int) -> [String] {
            hardConstraintReasons(
                candidateIndex: index,
                selectedIndices: selected,
                position: selected.count,
                prepared: prepared,
                descriptors: descriptors,
                candidateAssetSets: candidateAssetSets,
                candidateRecipes: candidateRecipes,
                candidateFrames: candidateFrames,
                retainedDescriptors: retainedDescriptors,
                constraintState: constraintState,
                occasionBudget: occasionBudget,
                maximumTotalHeroPosts: maximumTotalHeroPosts,
                openingHeroLimit: nil,
                openingHeroCount: 0,
                assetsByID: assetsByID,
                context: context
            )
        }

        /// THE PARENT HOLD — the selection half of whole-or-parent.
        ///
        /// A partition's parent is the same frames as all its kinds together,
        /// so it outscores every one of them on depth and, offered plainly,
        /// simply wins the slot and ends kind-split wherever it fires. It is
        /// therefore held back while any of its kinds can still be placed, and
        /// released the moment none of them can — which is the whole point of
        /// minting it: an occasion whose partition cannot ship still gets to
        /// be told, ONCE, as itself.
        ///
        /// A released parent then competes for its slot on its own score,
        /// against the whole feed, through every wall — it is not inserted, it
        /// is chosen. That is why the release is priced conservatively: only
        /// refusals that CANNOT clear at a later position count as a kind
        /// being out of the running (`KindParentHold`).
        ///
        /// THE HOLD IS THE WHOLE PARTITION'S, NOT ANY ONE KIND'S — and the
        /// difference is ten posts on the owner's roll. Holding while ANY kind
        /// was still alive kept the parent out while the OTHERS were already
        /// dead, and since the contract will not ship half a partition the
        /// occasion then shipped nothing at all: the concert night went from
        /// four posts to one, Old Trafford from three to one. A partition with
        /// one kind out of the running can never be complete, so from that
        /// moment the parent IS the occasion's telling and belongs in the
        /// running — where, on those two nights, it is exactly the candidate
        /// the feed shipped before kind-split existed.
        func heldBehindItsKinds(_ index: Int) -> Bool {
            guard partitions.parentIndices.contains(index) else { return false }
            let group = prepared[index].candidate.clusterID
            let kinds = partitions.kindsByGroup[group] ?? []
            guard !kinds.isEmpty else { return false }
            return kinds.allSatisfy { kind in
                selected.contains(kind)
                    || KindParentHold.mayStillBePlaced(refusedFor: refusals(kind))
            }
        }

        var dead: Set<Int> = []
        var eventMemo: [Int: Set<String>] = [:]
        let decays = (0..<12).map { pow(0.76, Double($0)) }
        var settled: Set<Int> = []
        let permanent: Set<String> = [
            "occasion-already-told", "cluster-archetype-use-limit",
            "near-duplicate-media", "sitting-already-told",
            "repeated-hero-asset", "repeated-hero-event",
            "feed-asset-use-limit", "cluster-use-limit",
            "duplicate-media-recipe"
        ]
        let useLimitOn = !RuleSwitches.isDisabled("rank.feedAssetUseLimit")
        let clusterLimitOn = !RuleSwitches.isDisabled("rank.clusterUseLimit")
        let usesCeiling = max(1, context.configuration.maximumAssetUsesPerFeed)
        let clusterCeiling = max(1, context.configuration.maximumClusterTellings)
        func permanentlyRefused(_ index: Int) -> Bool {
            if useLimitOn, prepared[index].spec.orderedAssetIDs.contains(where: {
                constraintState.assetUseCounts[$0, default: 0] >= usesCeiling
            }) { return true }
            if clusterLimitOn, constraintState.tellingCounts[
                prepared[index].candidate.clusterID, default: 0
            ] >= clusterCeiling { return true }
            return constraintState.recipeSignatures.contains(candidateRecipes[index])
        }
        // True only while a short feed is asking for the last time: every story
        // is spent and every lone photograph that could stand after one has
        // been placed, so the choice is a third single picture in a row or the
        // end of the feed.
        var loneRunsAllowed = false
        func evaluateCandidate(
            _ value: RankedValue,
            allowingMinimumFeedHeroRelaxation: Bool
        ) -> (bonuses: [String: Double], score: Double)? {
            let position = selected.count
            guard !heldBehindItsKinds(value.index) else { return nil }
            let reasons = hardConstraintReasons(
                    candidateIndex: value.index,
                    selectedIndices: selected,
                    position: position,
                    prepared: prepared,
                    descriptors: descriptors,
                    candidateAssetSets: candidateAssetSets,
                    candidateRecipes: candidateRecipes,
                    candidateFrames: candidateFrames,
                    retainedDescriptors: retainedDescriptors,
                    constraintState: constraintState,
                    occasionBudget: occasionBudget,
                    maximumTotalHeroPosts: maximumTotalHeroPosts,
                    openingHeroLimit: nil,
                    openingHeroCount: 0,
                    assetsByID: assetsByID,
                    context: context,
                    firstOnly: !allowingMinimumFeedHeroRelaxation
                )
                if !allowingMinimumFeedHeroRelaxation, let first = reasons.first,
                   permanent.contains(first) { settled.insert(value.index) }
                if !reasons.isEmpty {
                    // Reaching a viable feed may overrule the hero *fraction*.
                    // Adjacency only yields when the library holds nothing but
                    // heroes — there, two in a row is the only feed possible.
                    // With stories available, back-to-back single frames read
                    // as the feed giving up, and a deep library now mints far
                    // more heroes than it used to.
                    // A library that offers only heroes may place them in a
                    // row — there is no other feed available. Anywhere a story
                    // exists, adjacency stands.
                    var relaxable = Set(["hero-feed-cap"])
                    // Two stories from different days in a row are merely a
                    // repeated lens label, and fine when the alternative is a
                    // one-post feed — which is what a small library collapsed
                    // to while adjacency was absolute for everyone. Two
                    // single-frame heroes in a row is the feed giving up, so
                    // heroes only yield adjacency when nothing else exists.
                    if prepared[value.index].candidate.archetype != .heroShot
                        || eligibleNonHeroCount == 0
                        || loneRunsAllowed {
                        relaxable.insert("adjacent-same-lens")
                    }
                    guard allowingMinimumFeedHeroRelaxation,
                          Set(reasons).isSubset(of: relaxable) else {
                        return nil
                    }
                }
                // The headline-adjacency skip used to live here.
                //
                // It refused any candidate whose RENDERED HEADLINE matched one
                // selected within eight positions. That made the ranker a
                // reader of caption text, with two consequences. It cost
                // coverage — a refused candidate leaves its slot empty, the
                // failure mode every rejected experiment in this pipeline
                // shares — and it coupled the two stages backwards, so
                // widening a caption rule "reshuffled the queue and cost 3
                // must-clusters" and caption work could not be evaluated
                // without moving coverage underneath it.
                //
                // Nothing is lost by removing it. It was first replaced by a
                // post-ranking re-wording pass, and after the 0821 ruling
                // there is no collision to answer at all: two posts that say
                // the same thing were at the same place on the same day.
                // Order stops depending on copy, and copy stops being able to
                // cost a post.
                if EnvironmentFlags.headlineAdjacencySkip,
                   let owner = selectedHeadlines[prepared[value.index].spec.headline],
                   position - owner.position <= 8,
                   !RankingPolicy.areStorySiblings(
                       owner.clusterID, prepared[value.index].candidate.clusterID
                   ) {
                    return nil
                }
                let month = monthByIndex[value.index] ?? "0000-00"
                let year = String(month.prefix(4))
                let archetype = prepared[value.index].candidate.archetype
                let weights = context.configuration.rankingWeights
                // Exposure fatigue: a binary "month already seen" bonus stops
                // discriminating after one occurrence, which is exactly how a
                // dominant summer filled the top of a real feed. Each recent
                // selection leaves a decaying trace keyed by period, cluster,
                // and lens; a candidate pays for how strongly and how recently
                // its story has already been on screen. Old exposures decay,
                // so a period can return later — repetition is priced, not
                // banned.
                let candidateCluster = prepared[value.index].candidate.clusterID
                let candidateLens = prepared[value.index].candidate.lens
                // Exposure is a DELIVERY question: the moments this post's
                // frames were shot at, not the occasion it claims. A footnote
                // bag that claims nothing while shipping an occasion's frames
                // paid no fatigue here and charged none below — bags climbed
                // over fresh stories (the named fix in M2PostGeneration's
                // budget-wall note). The fold graph stays on the claim.
                let candidateEvents = eventMemo[value.index] ?? {
                    let made = Set(prepared[value.index].candidate.deliveredEventIDs)
                    eventMemo[value.index] = made
                    return made
                }()
                let recent = exposureLedger.suffix(12)
                var fatigue = 0.0
                for (offset, trace) in recent.enumerated() {
                    let age = Double(recent.count - 1 - offset)
                    let decay = decays[Int(age)]
                    // A sibling chapter on screen is this story *continuing*,
                    // not repeating: part two must not pay exposure for part
                    // one, or the ranker prefers two shallow chapters over
                    // the deep one plus its sequels. Month still counts, so
                    // one trip cannot monopolize an opening.
                    let siblings = RankingPolicy.areStorySiblings(
                        trace.clusterID, candidateCluster
                    )
                    var overlap = 0.0
                    if trace.month == month { overlap += 0.5 }
                    if trace.year == year { overlap += 0.15 }
                    if trace.clusterID == candidateCluster { overlap += 0.6 }
                    if trace.lens == candidateLens { overlap += 0.12 }
                    // The v4 unit: showing any telling of an event marks the
                    // event exposed. A moment already told through one lens
                    // now pays under every other lens too.
                    if !siblings,
                       !candidateEvents.isEmpty,
                       !trace.eventIDs.isDisjoint(with: candidateEvents) {
                        overlap += 0.55
                    }
                    // A SUBJECT TERM WAS TRIED HERE AND MEASURED DEAD. Do not
                    // re-add it: a1-fatigue, 2026-08-05.
                    //
                    // `overlap += 0.40` when the candidate opens on the same
                    // recurring subject as a recent trace. It is the obvious
                    // repair for the dog — two dog days from different years
                    // share no month, cluster or event, so every term above
                    // scores them as unrelated while the eye reads "the same
                    // white dog on the same tile floor". It spreads them well
                    // (same-subject twelve-cell windows 79 → 17 against the
                    // permutation's 79 → 30) and it costs **two must clusters**
                    // (336 → 334) to buy three posts and one nice. Trading
                    // material he would be mad to lose for tidiness is the
                    // wrong side of his standard, and `spreadRepetition` gets
                    // most of the same spread for provably nothing.
                    fatigue += overlap * decay
                }
                // Depth rhythm. Story depth is rewarded at every position, so
                // the ranker spends its long tellings first and the feed
                // thins as it is read: measured 5.2 frames a post in the
                // opening tenth against 1.7 in the last, single-frame posts
                // doubling. A reader experiences a rhythm, not a ranked list,
                // and a feed that empties out reads as one that has run out
                // of things to say. Reward contrast with what was just shown
                // — depth after a run of single frames, a lone striking frame
                // after a run of long stories. This reorders the feed without
                // changing which posts are in it, so it cannot cost coverage.
                var depthRhythm = 0.0
                if weights.depthRhythm > 0, !selected.isEmpty {
                    let recent = selected.suffix(3).map {
                        Set(prepared[$0].spec.orderedAssetIDs).count
                    }
                    let recentMean = Double(recent.reduce(0, +))
                        / Double(recent.count)
                    let depth = Double(
                        Set(prepared[value.index].spec.orderedAssetIDs).count
                    )
                    let contrast = abs(depth - recentMean) / max(1.0, recentMean)
                    depthRhythm = weights.depthRhythm
                        * ReplayMath.clamp01(contrast)
                }
                // REDUNDANCY, PRICED WHERE THE SLOT IS DECIDED.
                //
                // The selector draws for coverage, diversity and quality and
                // says out loud that redundancy is somebody else's problem;
                // then a post-hoc pass took the slot back off the winner and
                // handed it to a differently-built sibling (`formSubstitute`),
                // and another re-drew an already-shipped post to a layout its
                // occasion had not worn (`shapeEarlierTelling`). Both were
                // repairs to a decision this loop had already made wrong, and
                // both could only fire when a same-occasion sibling happened to
                // be sitting in `remaining` at that instant — measured, 21 of
                // 27 opportunities found no supply.
                //
                // The same fact is an INPUT here: a telling whose drawn form
                // this occasion has already worn is worth less than one that
                // brings a shape the reader has not seen for it, and the greedy
                // loop can act on that at every slot rather than at the few
                // where a swap happened to be available. The price is
                // it is that rule moved rather than a second rule added, and
                // `formSubstitutionMargin` retires with it.
                //
                // The vocabulary is the DRAWN one (`PostSpec.drawnLayout` plus
                // the composed-page band from wave 3a), never the archetype:
                // `montage`, `photoDump` and `tripRecap` can all draw the
                // identical carousel, and whatever the register cannot tell
                // apart, the reader cannot either. A repeated LAYOUT is the
                // weaker signal and costs half.
                var formRepeat = 0.0
                if formPricedInSelection,
                   !candidateEvents.isEmpty,
                   RankingPolicy.formLedgerLenses.contains(candidateLens) {
                    var worn: Set<String> = []
                    var wornLayouts: Set<PostLayout> = []
                    for event in candidateEvents {
                        worn.formUnion(constraintState.usedFormsByEvent[event] ?? [])
                        wornLayouts.formUnion(
                            constraintState.usedLayoutsByEvent[event] ?? []
                        )
                    }
                    if !worn.isEmpty || !wornLayouts.isEmpty {
                        let spec = prepared[value.index].spec
                        let layout = spec.drawnLayout
                        let form = RankingPolicy.formRegister(
                            layout: layout,
                            frameCount: Set(spec.orderedAssetIDs).count,
                            videoCount: spec.orderedAssetIDs
                                .filter { spec.videoTrims[$0] != nil }.count,
                            pageCount: pageLaw.pageCount(of: spec)
                        )
                        // A PREFERENCE, NOT A WEIGHT — and that is the whole
                        // retirement of `formSubstitutionMargin`. Swept on the
                        // 15k roll the price is not a dial with an optimum: at
                        // 1.0 and at 2.0 the feed is BYTE-IDENTICAL, because
                        // above roughly one score-unit the penalty simply
                        // always decides. The knob was choosing between "the
                        // rule is off", "the rule is noise" and "the rule is a
                        // rule", and only the third is a law anyone can state.
                        // So it is stated: a telling whose drawn form its
                        // occasion has already worn yields to one that brings
                        // a shape the reader has not seen for it, and yields to
                        // nothing else. A repeated LAYOUT is the weaker signal
                        // and yields only to a fully-fresh form. `chooseWinner`
                        // reads this field as a rank, not as score.
                        if worn.contains(form) {
                            formRepeat = -1
                        } else if wornLayouts.contains(layout) {
                            formRepeat = -0.5
                        }
                    }
                    // MEASURED DEAD, do not re-buy: a second term pricing the
                    // share of this telling's frames the feed already holds.
                    // It moved nothing on any of the three rolls, and the
                    // reason is upstream — `feed-asset-use-limit` refuses a
                    // candidate built from shipped frames before scoring ever
                    // sees it, so `assetUseCounts` is zero for everything that
                    // reaches this line.
                }
                var bonuses = [
                    "exposureFatigue": -min(
                        0.40,
                        fatigue * weights.monthDiversity
                    ),
                    "depthRhythm": depthRhythm,
                    "archetypeDiversity": selectedArchetypes.contains(archetype)
                        ? 0.0 : weights.archetypeDiversity
                ]
                // A REPEATED SHAPE COSTS WHAT A NEW ONE EARNS. The swap below
                // decides between an occasion's own tellings; this decides
                // whether a repeat should hold a slot at all, and its size is
                // not a new knob — it is `archetypeDiversity`, the weight this
                // ranker already pays for bringing the feed a shape it has not
                // shown. Bounded by construction, so it reorders and never
                // cascades: measured, an unbounded rank cost a 52-post feed two
                // posts for one condemned post's media.
                if formPricedInSelection, formRepeat < 0 {
                    bonuses["formShapeCost"] =
                        formRepeat.magnitude * weights.archetypeDiversity * -1
                }
                let score = value.total + ReplayMath.stableSum(bonuses)
                // `formRepeat` rides in the bonuses so every instrument that
                // reads a slot's reasons can see it, and is deliberately NOT
                // summed into the score: it is a flag `chooseWinner` reads
                // after the score, not a weight competing with one. It is also
                // only inserted when the price is live, because `stableSum`
                // adds in key order and a fourth key — even at zero — moves the
                // floating-point sum enough to reshuffle tie-breaks, which
                // would make the ablation a different feed rather than the
                // control it is for.
                if formPricedInSelection { bonuses["formRepeat"] = formRepeat }
                return (bonuses, score)
        }

        /// RETIRED 0821 — `formSubstitute` and `shapeEarlierTelling`.
        ///
        /// Two post-hoc repairs to a slot this loop had already awarded: one
        /// took the slot back off the winner and handed it to a differently
        /// built sibling of the same occasion, the other re-drew an
        /// already-shipped post into a layout its occasion had not worn. Both
        /// could fire only when a same-occasion alternative happened to be
        /// sitting in `remaining` at that instant — measured, 21 of 27
        /// opportunities found no supply — and both existed because the
        /// selector refused to price repetition. It prices it now, at every
        /// slot, as a rank above score (`formRepeat`), so there is nothing left
        /// to repair afterwards. `rank.formSubstitution` and
        /// `formSubstitutionMargin` retire with them.

        /// REDUNDANCY IS PRICED, NOT REPAIRED. Ablated, the price is simply
        /// off and this loop is the naked selector the audit found.
        let formPricedInSelection =
            !RuleSwitches.isDisabled("rank.formPricedInSelection")

        func chooseWinner(
            allowingMinimumFeedHeroRelaxation: Bool
        ) -> (value: RankedValue, bonuses: [String: Double], score: Double)? {
            var winner: (value: RankedValue, bonuses: [String: Double], score: Double)?
            for value in remaining
            where !dead.contains(value.index) && !settled.contains(value.index) {
                if permanentlyRefused(value.index) { dead.insert(value.index); continue }
                guard let priced = evaluateCandidate(
                    value,
                    allowingMinimumFeedHeroRelaxation: allowingMinimumFeedHeroRelaxation
                ) else { continue }
                if winner == nil
                    || priced.score > winner!.score
                    || (
                        priced.score == winner!.score
                            && prepared[value.index].candidate.id
                                < prepared[winner!.value.index].candidate.id
                    ) {
                    winner = (value, priced.bonuses, priced.score)
                }
            }
            guard formPricedInSelection, let won = winner else { return winner }
            let repeat_ = won.bonuses["formRepeat"] ?? 0
            guard repeat_ < 0 else { return winner }
            if repeat_ < -0.75 { formRepeats += 1 } else { formLayoutRepeats += 1 }
            // THE PRICE IS SCOPED TO THE OCCASION, and that scoping is the
            // whole difference between a rule and a wrecking ball. Ranked
            // GLOBALLY — a repeated form losing to any fresher post anywhere in
            // the library — it reordered the entire feed, and the cost showed
            // up where cascades always show up: condemning one post's media
            // took TWO posts out of a 52-post synthetic instead of the one it
            // genuinely removes (`unavailableMediaIsBarredAndItsSlotBackfilled`).
            // Repetition is a property of an OCCASION, so it decides between
            // that occasion's own tellings and nothing else.
            let events = Set(prepared[won.value.index].candidate.eventIDs ?? [])
            guard !events.isEmpty else { return winner }
            var fresher: (value: RankedValue, bonuses: [String: Double], score: Double)?
            for value in remaining where value.index != won.value.index {
                let other = prepared[value.index].candidate
                guard !Set(other.eventIDs ?? []).isDisjoint(with: events) else {
                    continue
                }
                guard let priced = evaluateCandidate(
                    value,
                    allowingMinimumFeedHeroRelaxation: allowingMinimumFeedHeroRelaxation
                ), (priced.bonuses["formRepeat"] ?? 0) >= 0 else { continue }
                if fresher == nil
                    || priced.score > fresher!.score
                    || (
                        priced.score == fresher!.score
                            && other.id < prepared[fresher!.value.index].candidate.id
                    ) {
                    fresher = (value, priced.bonuses, priced.score)
                }
            }
            return fresher ?? winner
        }


        var lookalikeSpent: Set<String> = []
        var lookalikeIneligible: Set<String> = []
        var lookalikeSeen: [String: Int] = [:]
        while !remaining.isEmpty, selected.count < selectionCapacity {
            // Shrink-on-overlap. The single-use asset rule is the top refusal
            // on a deep library (620 of a full-roll run), and its victims are
            // systematic: a tight burst cluster ships four frames of an
            // occasion first, and every larger telling of that occasion —
            // the fourteen-frame zoo montage behind the four-frame penguin
            // burst — then dies for sharing frames with it. Re-cutting the
            // survivor is strictly better than refusing it: the frames that
            // remain are exactly the moments the feed has not shown. The
            // shrunken-story floor keeps this from minting stubs, and heroes
            // and pairs stay exempt — dropping the frame IS refusing them.
            let maximumUses = max(1, context.configuration.maximumAssetUsesPerFeed)
            // A frame is also spent when its *lookalike* has shipped. The
            // single-use rule tracks identity, but the reader tracks
            // pictures: the same group photo shipped from two files of one
            // pose session read as the feed repeating itself (121 cross-post
            // lookalikes measured on a full-roll run). Same-day only —
            // across days, similar-looking frames are legitimately different
            // moments — and at the same widened radius the in-post collapse
            // uses.
            func spentByLookalike(_ id: String) -> Bool {
                if lookalikeSpent.contains(id) { return true }
                if lookalikeIneligible.contains(id) { return false }
                guard let vector = context.signals[id]?.featureVector,
                      vector.count >= 16,
                      let asset = assetsByID[id] else {
                    lookalikeIneligible.insert(id); return false
                }
                guard let used = usedVectorsByDay[shippedDayKey(asset)] else {
                    return false
                }
                let seen = lookalikeSeen[id, default: 0]
                guard seen < used.count else { return false }
                lookalikeSeen[id] = used.count
                // Same time-aware circle as the in-post collapse: the wide
                // radius only applies to frames shot within the same
                // two-minute moment as something already on screen. A flat
                // wide radius here spent frames of *different* hand-labelled
                // moments (the feed lost 22 covered memories the first time
                // this ran) — two photos of one afternoon can be that
                // similar and still be two things.
                // Window-only: beyond two minutes, even a sub-0.30 match is
                // left alone — the labelled roll showed same-day frames that
                // close in embedding can still be two distinct hand-labelled
                // moments, and spending them cost 4 covered memories per run.
                // 1.0x, not 1.5x: hand labels put six distinct must moments
                // in the 0.30-0.45 band the wider radius spent (embedding-
                // confirmed d=0.306-0.446 within seconds of a shipped frame).
                // Genuinely dupe-close pairs (d<0.30) stay spent. If same-
                // pose repeats return, tighten the WINDOW (120s -> 30s), do
                // not re-widen the distance.
                let bar = context.configuration.dedupeDistance
                let hit = used[seen...].contains { entry in
                    abs(entry.time.timeIntervalSince(asset.creationDate))
                        <= context.configuration.crossPostLookalikeWindow
                        && (ReplayMath.vectorDistance(vector, entry.vector)
                            ?? .infinity) < bar
                }
                if hit { lookalikeSpent.insert(id) }
                return hit
            }
            for value in remaining where !dead.contains(value.index) {
                let index = value.index
                let archetype = prepared[index].candidate.archetype
                guard archetype != .heroShot, archetype != .thenAndNow else {
                    continue
                }
                let ordered = prepared[index].spec.orderedAssetIDs
                let lookalikeSpending = !EnvironmentFlags.noLookalike
                let keep = ordered.filter {
                    constraintState.assetUseCounts[$0, default: 0] < maximumUses
                        && (!lookalikeSpending || !spentByLookalike($0))
                }
                guard keep.count < ordered.count,
                      keep.count >= max(
                          2, context.configuration.minimumShrunkenStoryAssets
                      )
                else { continue }
                settled.remove(index)
                prepared[index].spec.orderedAssetIDs = keep
                candidateAssetSets[index] = Set(keep)
                candidateRecipes[index] = recipeSignature(keep)
                candidateFrames[index] = nearDuplicateFrames(
                    prepared[index].spec, assetsByID: assetsByID, context: context
                )
                descriptors[index] = storyDescriptor(
                    assetIDs: keep,
                    lens: prepared[index].candidate.lens,
                    assetsByID: assetsByID,
                    signals: context.signals
                )
                refreshCaptionAfterTrim(
                    &prepared[index],
                    assetsByID: assetsByID,
                    context: context
                )
                // The trimmed post competes with its surviving frames' score.
                // Scores are computed from the candidate's material, which the
                // shrink does not touch — so a 14-frame montage cut to 3 was
                // still ranked on 14-frame depth/quality/people components,
                // systematically over-ranking exactly the posts that just
                // lost most of their media.
                if let position = remaining.firstIndex(where: { $0.index == index }) {
                    let keptAssets = keep.compactMap { assetsByID[$0] }
                    let components = scoreComponents(
                        item: prepared[index],
                        assets: keptAssets,
                        cluster: clustersByID[prepared[index].candidate.clusterID],
                        likedPosts: likedPosts,
                        depthScale: depthScale,
                        context: context
                    )
                    remaining[position] = RankedValue(
                        index: index,
                        total: ReplayMath.stableSum(components),
                        components: components
                    )
                }
            }
            var winner = chooseWinner(
                allowingMinimumFeedHeroRelaxation: false
            )
            if winner == nil,
               constraintState.postCount
                    < RankingPolicy.shortestFeedWithoutLonePhotographs(context: context) {
                winner = chooseWinner(
                    allowingMinimumFeedHeroRelaxation: true
                )
                if winner == nil, context.evidenceFraction >= 1 {
                    loneRunsAllowed = true
                    winner = chooseWinner(
                        allowingMinimumFeedHeroRelaxation: true
                    )
                    loneRunsAllowed = false
                }
                let warning =
                    "Hero fraction relaxed only because the feed was short; all media reuse and semantic-event constraints remained enforced."
                if winner != nil, !warnings.contains(warning) {
                    warnings.append(warning)
                }
            }
            guard let winner else { break }
            selected.append(winner.value.index)
            constraintState.add(prepared[winner.value.index].spec)
            recordShippedVectors(prepared[winner.value.index].spec)
            dynamicByIndex[winner.value.index] = winner.bonuses
            let month = monthByIndex[winner.value.index] ?? "0000-00"
            selectedMonths.insert(month)
            selectedYears.insert(String(month.prefix(4)))
            selectedArchetypes.insert(prepared[winner.value.index].candidate.archetype)
            selectedHeadlines[prepared[winner.value.index].spec.headline] =
                (prepared[winner.value.index].candidate.clusterID, selected.count - 1)
            exposureLedger.append((
                month,
                String(month.prefix(4)),
                prepared[winner.value.index].candidate.clusterID,
                prepared[winner.value.index].candidate.lens,
                // Delivery, not claim — see the fatigue read above.
                Set(prepared[winner.value.index].candidate.deliveredEventIDs)
            ))
            remaining.removeAll { $0.index == winner.value.index }
        }

        // ONE NUMBER FOR THE WHOLE PASS, READ OFF THIS LIBRARY.
        //
        // Both the month bag's spread cap and the coherence relation ask the
        // same question — "are these two frames alike enough to be evidence of
        // one thing" — so they get the same answer, measured once here from the
        // reader's own cross-day pair distribution. Computed at the top because
        // it is a fact about the library and neither pass may see a different
        // bar than the other. See `PostCoherence.attachDistanceBar`.
        let attachBar = measuredAttachBar(context: context)
        if let attachBar {
            warnings.append(
                "coherence bar: the subject clause fires at "
                    + String(format: "%.4f", attachBar)
                    + ", the distance a random cross-day pair in this library "
                    + "reaches "
                    + String(format: "%.2f%%", context.configuration.coherenceAttachRarity * 100)
                    + " of the time (constant would have been "
                    + String(format: "%.4f", context.configuration.coherenceAttachDistance)
                    + ")."
            )
        }
        let merge = mergeThinMonthTellings(
            selected: &selected,
            prepared: &prepared,
            assetsByID: assetsByID,
            attachBar: attachBar ?? context.configuration.coherenceAttachDistance,
            partitions: partitions,
            pageLaw: pageLaw,
            context: context
        )
        for index in merge.absorbedIndices {
            rejectionReasons[prepared[index].candidate.id, default: []]
                .insert("merged-into-month-telling")
        }
        if merge.merged > 0 {
            warnings.append(
                "month tellings: \(merge.absorbedIndices.count + merge.merged) posts too "
                    + "small to be a page were merged into \(merge.merged) month "
                    + "tellings carrying \(merge.frames) frames; no frame was dropped."
            )
        }

        let absorbed = absorbStrandedFrames(
            selected: selected,
            prepared: &prepared,
            assetsByID: assetsByID,
            clustersByID: clustersByID,
            partitions: partitions,
            context: context
        )
        if absorbed.frames > 0 {
            warnings.append(
                "stranded frames: \(absorbed.frames) vouched frames whose occasion the "
                    + "feed already tells shipped nowhere and joined the \(absorbed.posts) "
                    + "posts that tell it; \(absorbed.refusedDupe) were refused as "
                    + "duplicates of the page, \(absorbed.refusedSameMoment) as the same "
                    + "moment as a frame the page already shows, "
                    + "\(absorbed.refusedLookalike) as lookalikes "
                    + "of a frame shipped beside them, \(absorbed.refusedCeiling) at the "
                    + "archetype's frame ceiling, and \(absorbed.refusedInterleave) "
                    + "because a sibling telling already holds that stretch of the clock."
            )
        }

        // …and the same rescue for the occasions the feed tells NOWHERE, which
        // the pass above cannot see because it works from the host's own
        // cluster and these frames have no host.
        let orphans = absorbAcrossOccasions(
            selected: selected,
            prepared: &prepared,
            assetsByID: assetsByID,
            clustersByID: clustersByID,
            partitions: partitions,
            context: context
        )
        if orphans.frames > 0 {
            warnings.append(
                "orphaned moments: \(orphans.frames) vouched frames whose occasion the "
                    + "feed tells NOWHERE, and which no shipped frame shows, joined the "
                    + "\(orphans.posts) aggregate posts that already carry their capture "
                    + "day; \(orphans.refusedDupe) were refused as duplicates of the page, "
                    + "\(orphans.refusedSameMoment) as the same moment as a frame the page "
                    + "already shows, \(orphans.refusedLookalike) because the feed had "
                    + "meanwhile shown that moment, \(orphans.refusedCeiling) at the "
                    + "archetype's frame ceiling. No post was created and no slot changed "
                    + "hands."
            )
        }

        let wall = budgetWall(
            selected: &selected,
            prepared: &prepared,
            assetsByID: assetsByID,
            subjectStamps: subjectStamps,
            partitions: partitions,
            pageLaw: pageLaw,
            context: context
        )
        for index in wall.droppedIndices {
            rejectionReasons[prepared[index].candidate.id, default: []]
                .insert("folded-into-surviving-telling")
        }
        if !wall.droppedIndices.isEmpty || wall.cancelledForCoverage > 0
            || wall.reopened > 0 {
            warnings.append(
                "budget wall: \(wall.occasionProposed) re-tellings of "
                    + "\(wall.occasionComponents) occasions and "
                    + "\(wall.subjectProposed) over-budget subject opens were "
                    + "proposed for folding; \(wall.droppedIndices.count) posts "
                    + "folded into the telling that beat them, carrying "
                    + "\(wall.foldedFrames) frames of which \(wall.coverageFolds) "
                    + "were the last shipped copy of their moment. "
                    + "\(wall.cancelledForCoverage) folds were CANCELLED because a "
                    + "frame inside them had nowhere to go — those posts stayed. "
                    + "\(wall.cancelledForBurial) more were cancelled because the "
                    + "only target on offer shared neither the occasion nor the "
                    + "subject, which is a burial however well coverage holds. "
                    + "\(wall.aggregatesWithoutClaims) aggregate posts were refused "
                    + "the right to claim an occasion at all. "
                    + "\(wall.reopened) over-budget subject opens were turned "
                    + "around onto a non-subject cover instead, which costs "
                    + "nothing at all."
            )
        }

        // Now that absorption has had its pass, the folded posts admit what
        // they are. See `budgetWall`'s note: doing this any earlier switches
        // absorption off for them.
        for index in wall.renamedIndices {
            prepared[index].spec.provenance.clusterID =
                "occasion:\(prepared[index].spec.provenance.clusterID):folded"
        }

        // Every frame set in the feed is now settled — the merge has built its
        // bags, absorption has rescued what it can and the wall has folded
        // what it will. This is the first and only point at which the question
        // "is this post ONE thing" has a stable answer, so it is asked here.
        let coherence = splitIncoherentPosts(
            selected: &selected,
            prepared: &prepared,
            descriptors: &descriptors,
            base: &base,
            candidateAssetSets: &candidateAssetSets,
            candidateRecipes: &candidateRecipes,
            assetsByID: assetsByID,
            clustersByID: clustersByID,
            likedPosts: likedPosts,
            depthScale: depthScale,
            attachBar: attachBar ?? context.configuration.coherenceAttachDistance,
            assetSubjectKeys: assetSubjectKeys,
            context: context
        )
        if coherence.mixedPages > 0 {
            warnings.append(
                "loose ends: \(coherence.mixedPages) pages of loose ends were about "
                    + "more than one thing. Each kept the strongest; "
                    + "\(coherence.strangersPosted) of the others were good enough "
                    + "for a post of their own and \(coherence.strangersGone) frames "
                    + "were not, and stay in the library."
            )
        }
        if coherence.flagged > 0 {
            warnings.append(
                "coherence: \(coherence.flagged) of \(coherence.examined) posts "
                    + "held frames attached to nothing else in them — a union of "
                    + "strangers rather than one thing. \(coherence.parts) "
                    + "components were lifted out as posts "
                    + "of their own carrying \(coherence.framesMoved) frames, and "
                    + "every anchor re-derived its caption from what it still "
                    + "holds. \(coherence.strandedSingletons) lone frames stayed "
                    + "with their anchor as trailing frames and "
                    + "\(coherence.unsplittable) flagged posts held nothing large "
                    + "enough to lift and were left whole. "
                    + "\(coherence.refusedAtMint) parts the publication verdict "
                    + "would decline were judged at the mint and never lifted — "
                    + "their frames stayed with the anchor"
                    + (coherence.mintArms.isEmpty
                        ? ". "
                        : " (mint arms: \(coherence.mintArms.report)). ")
                    + "Of the lifted parts, \(coherence.rehomable) would still be "
                    + "one component inside a post the feed already holds and "
                    + "\(coherence.rehomableByDay) share a capture day with one — "
                    + "measured, not moved, and the gap between those two numbers "
                    + "is why. No frame was dropped "
                    + "and no frame left the feed: this is a re-shaping, and "
                    + "coverage is conserved by construction."
            )
        }

        let edit = editPosts(
            selected: &selected,
            prepared: &prepared,
            descriptors: &descriptors,
            candidateAssetSets: &candidateAssetSets,
            candidateRecipes: &candidateRecipes,
            assetsByID: assetsByID,
            assetSubjectKeys: assetSubjectKeys,
            looseBar: attachBar,
            context: context
        )
        for index in edit.withdrawn {
            rejectionReasons[prepared[index].candidate.id, default: []]
                .insert("editor-nothing-to-stop-for")
        }
        let ownLife = keepTheirOwnLife(
            selected: &selected,
            prepared: &prepared,
            descriptors: &descriptors,
            candidateAssetSets: &candidateAssetSets,
            candidateRecipes: &candidateRecipes,
            assetsByID: assetsByID,
            context: context
        )
        for index in ownLife.withdrawn {
            rejectionReasons[prepared[index].candidate.id, default: []]
                .insert("not-their-own-life")
        }
        // Posts the exit will refuse step aside while the rest is put in order,
        // and come back below to be refused and counted where they always were.
        let refusedLater = refusedStepAside(
            selected: &selected, prepared: prepared, context: context
        )
        let storefront = arrangeStorefront(
            selected: &selected,
            prepared: prepared,
            assetsByID: assetsByID,
            assetSubjectKeys: assetSubjectKeys,
            pageLaw: pageLaw,
            context: context
        )
        if !context.worthByID.isEmpty {
            warnings.append(edit.report(storefront: storefront))
            warnings.append(ownLife.report)
        }
        // The storefront is a designed opening like the five slots before it,
        // so the two spacing passes hold all of it where it is.
        var arranged = context
        arranged.configuration.openingCount = max(
            context.configuration.openingCount, storefront
        )

        let spread = spreadRepetition(
            selected: &selected,
            prepared: prepared,
            descriptors: descriptors,
            assetSubjectKeys: assetSubjectKeys,
            assetsByID: assetsByID,
            pageLaw: pageLaw,
            context: arranged
        )
        if spread.moved > 0 || spread.unfixable > 0 {
            warnings.append(
                "spread: \(spread.moved) posts were delayed so no screenful "
                    + "holds two tellings of one occasion or two posts opening "
                    + "on one subject; \(spread.unfixable) slots had nothing "
                    + "else left to show and repeated anyway. The feed is a "
                    + "permutation of the one ranking chose — no post was "
                    + "added, dropped or re-cut here."
            )
        }

        // …and then the same posts as a PERMUTATION rather than a queue of
        // delays. Seeded from the delay pass above, so this can only improve
        // on it, and disabled it is byte-identical to it.
        let sequence = globalSequence(
            selected: &selected,
            prepared: prepared,
            descriptors: descriptors,
            assetSubjectKeys: assetSubjectKeys,
            assetsByID: assetsByID,
            pageLaw: pageLaw,
            context: arranged
        )
        if sequence.ran {
            warnings.append(
                "sequence: the feed was re-ordered as a global permutation "
                    + "rather than a queue of delays — \(sequence.moved) of "
                    + "\(selected.count - min(selected.count, max(0, context.configuration.openingCount))) "
                    + "movable posts changed slot, mean drift "
                    + String(format: "%.1f", sequence.meanDrift)
                    + " slots (max \(sequence.maxDrift)); "
                    + "\(sequence.reserved) posts were held back into the "
                    + "closing screenful; visual families were cut at radius "
                    + String(format: "%.3f", sequence.radius)
                    + " read off this roll (\(sequence.families) families); "
                    + "slots breaking a selector invariant "
                    + "\(sequence.seedViolations) -> \(sequence.violations). "
                    + "Energy " + String(format: "%.1f", sequence.energyBefore)
                    + " -> " + String(format: "%.1f", sequence.energyAfter)
                    + " [" + sequence.breakdown + "]. The opening and the "
                    + "locked prefix did not move and no post was added, "
                    + "dropped or re-cut here."
            )
        }

        let covers = repickCovers(
            selected: selected,
            prepared: &prepared,
            assetsByID: assetsByID,
            assetSubjectKeys: assetSubjectKeys,
            pageLaw: pageLaw,
            context: context
        )
        if covers.repicked > 0 || covers.residual > 0
            || covers.refusedSpacing > 0 {
            warnings.append(
                "covers: \(covers.repicked) posts were turned around to open "
                    + "on a different frame because the page they arrived on "
                    + "read as a picture already inside the screenful; "
                    + "\(covers.residual) still collide and had no member to "
                    + "swap to (\(covers.refusedFaces) of those held only "
                    + "frames that may not anchor a page, or would have traded "
                    + "a peopled cover for an empty one). No frame was added, "
                    + "dropped or re-ordered beyond the rotation. "
                    + "\(covers.refusedSpacing) rotations were refused because "
                    + "they would have handed back a subject or shape repeat "
                    + "inside a screenful; on the drawn page plan the spacing "
                    + "residual went \(covers.spacingBefore) -> "
                    + "\(covers.spacingAfter), which this pass may never raise."
            )
        }

        selected.append(contentsOf: refusedLater)

        for value in eligible where !selected.contains(value.index) {
            let id = prepared[value.index].candidate.id
            let finalReasons = hardConstraintReasons(
                candidateIndex: value.index,
                selectedIndices: selected,
                position: selected.count,
                prepared: prepared,
                descriptors: descriptors,
                candidateAssetSets: candidateAssetSets,
                candidateRecipes: candidateRecipes,
                candidateFrames: candidateFrames,
                retainedDescriptors: retainedDescriptors,
                constraintState: constraintState,
                occasionBudget: occasionBudget,
                maximumTotalHeroPosts: maximumTotalHeroPosts,
                openingHeroLimit: nil,
                openingHeroCount: 0,
                assetsByID: assetsByID,
                context: context
            )
            if finalReasons.isEmpty {
                rejectionReasons[id, default: []].insert("lower-score-or-cooldown-blocked")
            } else {
                rejectionReasons[id, default: []].formUnion(finalReasons)
            }
        }
        // A post that may not CLAIM an occasion does not get to call itself
        // one. Same test, same knob, said twice — once to the budget wall and
        // once to `posts.json` — because the two used to disagree and the
        // disagreement is what cost a night of debugging a "broken day lens":
        // a bag spanning 340 days reporting `day`. `mergeInto` fixed exactly
        // one producer of that lie (the month bag); the others are the subject
        // catalogues (`lens: .day` deliberately, so the dump archetype is
        // available to them) and the quarter residue buckets, and neither can
        // be fixed at generation time without changing what they are allowed
        // to be built as.
        //
        // So it is said here, at the end, where nothing reads the lens again
        // except the reader and the instruments: `.season` is the one lens in
        // the vocabulary that means "a stretch of time, not an occasion", and
        // it is already in `formLedgerLenses`, so the ledger, the spread and
        // the cover pass keep the behaviour these posts had while they were
        // mislabelled. No frame moves.
        if !RuleSwitches.isDisabled("rank.aggregateLensHonesty") {
            let claimSpan = Double(context.configuration.occasionClaimSpanDays)
            for index in selected {
                let spec = prepared[index].spec
                guard RankingPolicy.formLedgerLenses.contains(spec.provenance.lens),
                      spec.provenance.lens != .season
                else { continue }
                let dates = spec.orderedAssetIDs
                    .compactMap { assetsByID[$0]?.creationDate }
                guard let first = dates.min(), let last = dates.max(),
                      last.timeIntervalSince(first) / 86_400 > claimSpan
                else { continue }
                prepared[index].spec.provenance.lens = .season
            }
        }
        // THE PUBLICATION VERDICT — the one gate that is handed a FINISHED
        // post. See `PostVerdict` for the post that made the case (post 114 of
        // the feed on his phone: one frame of a bare ceiling, wearing "the
        // start of a long run" because the geography qualified).
        //
        // It runs HERE, at the very end, and the placement is the finding —
        // measured, not reasoned. Run ALSO at the top of this function, where
        // prepared posts enter selection, the same gate declines 9 candidates
        // and trims 4 of 5 frames, and its overlap with the four posts refused
        // down here is EXACTLY ZERO. Not "mostly different": zero. The early
        // gate catches nine posts that were never going to ship and misses
        // every single defect this was built for.
        //
        // The reason is legible in the four ids it misses — every one ends in
        // `#part1`. They are not candidates at all when selection opens; the
        // COHERENCE SPLIT mints them, late, by lifting a stranded component
        // out of a post that no longer coheres, and each arrives as a lone
        // geotagged frame whose caption sheet names nothing. A gate upstream
        // of their creation cannot refuse them however good its checks are.
        //
        // The same is true in the other direction for the media: the shrink
        // re-cuts, the two absorbs and the budget wall's fold GROW posts —
        // which is how a 0.17 aesthetic ends up inside the 16-frame "familiar
        // ground" that was clean when it was ranked — and the month merge
        // repackages. Only here is `prepared[selected]` the thing on the
        // screen.
        //
        // `rank.aggregateLensHonesty` directly above is the same seam for the
        // same reason, and says so: "at the end, where nothing reads the lens
        // again except the reader and the instruments".
        //
        // A decline here shortens the feed by that post rather than freeing
        // its slot — the greedy loop is over. Measured: 129 posts in, 125 out.
        // That is the honest price of judging the finished article, and the
        // warning says so in those words rather than promising a refill it
        // cannot deliver. A post nothing can name is worth less than the space
        // it takes. The refusal is recorded against the candidate so
        // `posts.json` and the rejection histogram both show it.
        let ruling = PostVerdict.rule(
            on: selected.map { prepared[$0] },
            signals: context.signals,
            configuration: context.configuration,
            // The library, not the feed: the solo acquisition arm asks whether
            // a frame's pixel shape is one this roll's own cameras ever wrote,
            // and that vocabulary is a fact about every attested file.
            assets: context.assets,
            faceAreaBar: context.faceAreaBar,
            worthByID: context.worthByID
        )
        if ruling.declined > 0 || ruling.trimmedPosts > 0 {
            // THE EXIT MAY TRIM A FRAME. IT MAY NOT TRIM AN OCCASION.
            //
            // Every other pass that moves media in this file obeys a
            // conservation law — the budget wall FOLDS what it takes, both
            // absorbs re-home what they find, the month merge repackages, and
            // the fold invariant above refuses a move the reader could not
            // explain. The publication verdict was the one exemption: a
            // `.trim` did `removeAll { doomed.contains($0) }` and the frames
            // simply ceased, with no fold, no re-offer, and nothing counting
            // the loss. That is not the same as a decline — a declined post is
            // a judged post — it is media disappearing at the exit.
            //
            // Folding the dropped frames into a neighbour is the wrong repair
            // and was rejected: these frames are condemned ON QUALITY (a twin,
            // a screen photograph, a blur, a frame under the roll's own
            // aesthetic floor), so folding them elsewhere republishes exactly
            // what the gate just refused. What the gate must not do is take
            // the LAST FRAME an occasion has anywhere in the feed — that is a
            // memory deleted, not a frame improved, and it is the one loss no
            // coverage number can see.
            //
            // So the drop is cancelled for those frames and nothing else. The
            // direction is safe: a cancelled drop leaves the post exactly as it
            // was ranked. Priced by `verdict.trimKeepsTheLastTelling`, and
            // counted either way — the warning says how many frames the exit
            // took and how many of those were an occasion's last copy.
            var doomedByPosition: [Int: Set<String>] = [:]
            for (position, verdict) in ruling.verdicts.enumerated() {
                if case .trim(let dropping, _) = verdict {
                    doomedByPosition[position] = Set(dropping)
                }
            }
            var survivingByEvent: [String: Int] = [:]
            var eventsOfFrame: [String: Set<String>] = [:]
            if !doomedByPosition.isEmpty {
                // THE OCCASION UNIT IS THE CAPTURE DAY, which is the same unit
                // the fold invariant above accepts as "the reader can see why
                // these frames are together" when no capture event is on hand.
                // `RankingContext` carries no event map; the day is derivable
                // from the assets themselves and never disagrees with itself.
                for asset in context.assets {
                    let zone = ReplayMath.timeZone(
                        for: asset, fallback: context.deviceTimeZone
                    )
                    let parts = ReplayMath.localComponents(
                        asset.creationDate,
                        timeZone: zone,
                        components: [.year, .month, .day]
                    )
                    eventsOfFrame[asset.stableID] = [
                        String(
                            format: "%04d-%02d-%02d",
                            parts.year ?? 0, parts.month ?? 0, parts.day ?? 0
                        )
                    ]
                }
                for (position, index) in selected.enumerated() {
                    guard case .publish = ruling.verdicts[position] else {
                        if case .decline = ruling.verdicts[position] { continue }
                        let doomed = doomedByPosition[position] ?? []
                        for id in prepared[index].spec.orderedAssetIDs
                        where !doomed.contains(id) {
                            for event in eventsOfFrame[id] ?? [] {
                                survivingByEvent[event, default: 0] += 1
                            }
                        }
                        continue
                    }
                    for id in prepared[index].spec.orderedAssetIDs {
                        for event in eventsOfFrame[id] ?? [] {
                            survivingByEvent[event, default: 0] += 1
                        }
                    }
                }
            }
            let trimKeepsTheLastTelling =
                !RuleSwitches.isDisabled("verdict.trimKeepsTheLastTelling")
            var framesTakenByTheExit = 0
            var lastCopiesSpared = 0
            var kept: [Int] = []
            kept.reserveCapacity(selected.count)
            for (position, index) in selected.enumerated() {
                switch ruling.verdicts[position] {
                case .publish:
                    kept.append(index)
                case .decline(let check):
                    rejectionReasons[prepared[index].candidate.id, default: []]
                        .insert("publication-verdict.\(check)")
                case .trim(let dropping, _):
                    var doomed = Set(dropping)
                    for id in dropping {
                        let events = eventsOfFrame[id] ?? []
                        // A frame belonging to no capture event has no occasion
                        // to orphan; it is judged on its own and goes.
                        guard !events.isEmpty else { continue }
                        guard events.allSatisfy({ (survivingByEvent[$0] ?? 0) == 0 })
                        else { continue }
                        lastCopiesSpared += 1
                        guard trimKeepsTheLastTelling else { continue }
                        doomed.remove(id)
                        for event in events {
                            survivingByEvent[event, default: 0] += 1
                        }
                    }
                    framesTakenByTheExit += doomed.count
                    guard !doomed.isEmpty else {
                        kept.append(index)
                        continue
                    }
                    prepared[index].spec.orderedAssetIDs
                        .removeAll { doomed.contains($0) }
                    // Media truth lives on the spec; the candidate carries the
                    // same list for every instrument that reads it, and the
                    // two disagreeing is how a post gets audited against
                    // frames it does not ship.
                    prepared[index].candidate.orderedAssetIDs =
                        prepared[index].spec.orderedAssetIDs
                    // Copy speaks facts — count, span, people, weekday — and
                    // the trim just changed them.
                    refreshCaptionAfterTrim(
                        &prepared[index], assetsByID: assetsByID, context: context
                    )
                    kept.append(index)
                }
            }
            selected = kept
            if framesTakenByTheExit > 0 || lastCopiesSpared > 0 {
                warnings.append(
                    "publication verdict: the exit took \(framesTakenByTheExit) "
                        + "frames out of finished posts"
                        + (lastCopiesSpared > 0
                            ? "; \(lastCopiesSpared) more were the LAST frame "
                                + "their capture day had anywhere in the feed and "
                                + (trimKeepsTheLastTelling
                                    ? "kept their place — the exit may trim a frame, "
                                        + "not an occasion."
                                    : "went with them (rule ablated).")
                            : "; none of them was an occasion's last copy.")
                )
            }
        }
        // WHOLE OR PARENT, SAID LAST — and it has to be last.
        //
        // Every earlier home for this pass was wrong for the same reason: a
        // kind can lose its slot at any point up to and including here. The
        // wall folds one away, the month merge swallows one, the coherence
        // split re-cuts one — and then the publication verdict, which runs
        // after selection is closed and judges the FINISHED article, declines
        // one outright (`worstFrame` took a Times Square kind on his roll, and
        // its sibling shipped alone). A resolve placed before the verdict
        // simply cannot see that.
        //
        // So the law is applied once, here, over what the feed is actually
        // about to publish. A parent that steps in AFTER the verdict has not
        // been judged by it, so it is judged now, alone: an occasion whose
        // whole telling is itself unpublishable ships nothing, which is the
        // honest end of the ladder rather than a half.
        let partitionContract = resolveKindPartitions(
            partitions: partitions,
            selected: &selected,
            prepared: &prepared,
            assetsByID: assetsByID,
            context: context
        )
        for index in partitionContract.withdrawnIndices {
            rejectionReasons[prepared[index].candidate.id, default: []]
                .insert("resolved-to-whole-telling")
        }
        if !partitionContract.insertedIndices.isEmpty {
            let judged = PostVerdict.rule(
                on: partitionContract.insertedIndices.map { prepared[$0] },
                signals: context.signals,
                configuration: context.configuration,
                assets: context.assets,
                faceAreaBar: context.faceAreaBar,
                worthByID: context.worthByID
            )
            var refused: Set<Int> = []
            for (position, index) in partitionContract.insertedIndices.enumerated() {
                guard position < judged.verdicts.count else { continue }
                if case .decline(let check) = judged.verdicts[position] {
                    refused.insert(index)
                    rejectionReasons[prepared[index].candidate.id, default: []]
                        .insert("publication-verdict.\(check)")
                }
            }
            if !refused.isEmpty {
                selected.removeAll { refused.contains($0) }
            }
        }
        let repeats = takeDownRepeats(
            selected: &selected,
            prepared: &prepared,
            assetsByID: assetsByID,
            context: context
        )
        for index in repeats.withdrawn {
            rejectionReasons[prepared[index].candidate.id, default: []]
                .insert("same-shot-already-shown")
        }
        if repeats.frames + repeats.withdrawn.count + repeats.sources > 0 {
            warnings.append(
                "same shot: the last look took \(repeats.frames) repeated "
                    + "frames out of posts and \(repeats.withdrawn.count) posts "
                    + "that showed nothing else; \(repeats.sources) copies gave "
                    + "their place to the file they were made from."
            )
        }
        if partitionContract.groupsInFeed > 0 {
            warnings.append(
                "kind partitions: \(partitionContract.groupsInFeed) partitioned "
                    + "occasions reached the feed; \(partitionContract.whole) "
                    + "shipped their partition COMPLETE and "
                    + "\(partitionContract.resolvedToParent) had lost part of "
                    + "it downstream and handed the slot back to the whole "
                    + "telling, withdrawing \(partitionContract.kindsWithdrawn) "
                    + "half-partitions in favour of "
                    + "\(partitionContract.parentFrames) parent frames. "
                    + "\(partitionContract.cancelledForCoverage) resolves were "
                    + "CANCELLED because the parent had nothing left to say "
                    + "that the feed does not already show, and those halves "
                    + "stayed. \(partitionContract.parentRetained) resolved to "
                    + "a parent the reader is already holding in the retained "
                    + "queue, so the halves came out and nothing was inserted. "
                    + "\(partitionContract.parentUnminted) groups had no "
                    + "parent anywhere to resolve to. No frame was "
                    + "dropped here: the parent tells the same occasion."
            )
        }
        // First, because the diag prints only the first six warnings and this
        // is the one that says a post was refused.
        if let verdictWarning = ruling.warning {
            warnings.insert(verdictWarning, at: 0)
        }
        if formRepeats + formLayoutRepeats > 0 {
            warnings.append(
                "form: \(formRepeats) tellings brought their occasion a shape "
                    + "it had already worn and \(formLayoutRepeats) more "
                    + "repeated only its bare layout; each yielded its slot to "
                    + "any telling that brought the reader a shape it had not "
                    + "seen for that occasion."
            )
        }
        // Say out loud how many parts this pass cut and then refused to
        // publish. It is the one number that says whether the split is paying
        // for itself: a part the verdict declines is a frame taken out of a
        // post that shipped and put into a post that does not.
        let publishedIndices = Set(selected)
        let refusedMinted = coherence.mintedIndices.filter {
            !publishedIndices.contains($0)
        }.count
        // The same count on stderr, because the diagnostics tool prints only
        // the first six warnings and this one is appended last — a number
        // that only exists behind a truncation is a number nobody checks.
        if ProcessInfo.processInfo.environment["REPLAY_TRACE_MINTED"] != nil {
            FileHandle.standardError.write(Data(
                ("minted: \(coherence.mintedIndices.count) lifted, "
                    + "\(refusedMinted) refused by the verdict, "
                    + "\(coherence.mintedIndices.count - refusedMinted) reported "
                    + "upward\n").utf8
            ))
        }
        if refusedMinted > 0 {
            warnings.append(
                "coherence: \(refusedMinted) of \(coherence.mintedIndices.count) "
                    + "lifted parts were then REFUSED by the publication verdict "
                    + "and ship nowhere — they are not reported as minted "
                    + "candidates, because a post the feed declined to publish "
                    + "is not one of this stage's outputs."
            )
        }
        return result(
            prepared: prepared,
            selected: selected,
            base: base,
            dynamicByIndex: dynamicByIndex,
            rejectionReasons: rejectionReasons,
            warnings: warnings,
            mintedIndices: coherence.mintedIndices,
            arrangedOpening: storefront
        )
    }

    /// HOW DEEP A POST IS: the deepest single DAY it holds, not its frame count.
    ///
    /// A raw frame count cannot tell a fifteen-frame afternoon from a
    /// twelve-frame catalogue of one dog assembled out of twelve different
    /// months, and it scored them the same — which is why the reference feed
    /// opened with twenty-two dog photographs inside its first ten posts.
    /// Those rollups have no occasion at all: their depth is one frame per
    /// day, twelve times over. A day is the unit because it is the unit the
    /// reader experiences as "this happened"; the recurring-subject budget
    /// downstream already keys on the same day index.
    ///
    /// This shipped as `REPLAY_DAY_DEPTH`, a flag nothing set — not the app,
    /// not the harness, not a test — under a comment that described the fix
    /// as live. Turned on and measured against itself on the reference roll,
    /// every rollup falls out of the front of the feed and lands behind the
    /// afternoons: eleven frames spread over six days across two Decembers
    /// goes from slot 13 to slot 129, a five-frame Chinatown gathered over
    /// four days from 23 to 51, and a six-frame dog gathered from 2021
    /// through 2023 from 78 to 108. What takes the vacated slot is the point:
    /// position seven stops being a lone couch photograph and becomes an
    /// eighteen-frame day at Loro Parque.
    ///
    /// IT IS NOT FREE, and the price is in the currency he complains about.
    /// Whole moments are untouched (62 either way) and frames are level (484
    /// against 485), but single-frame posts go UP, 39 to 41, because a rollup
    /// demoted out of the opening is replaced partly by heroes. That is the
    /// trade this makes deliberately: two singles deeper in the feed against
    /// three catalogues out of the storefront every paywall decision is made
    /// in front of. Ablate with `REPLAY_DISABLE=rank.dayScopedDepth` to score
    /// by frame count again.
    static func depthUnit(
        assets: [AssetRecord],
        distinctAssetCount: Int,
        timeZone: TimeZone
    ) -> Int {
        guard !RuleSwitches.isDisabled("rank.dayScopedDepth") else {
            return distinctAssetCount
        }
        var assetsPerDay: [String: Int] = [:]
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        for asset in assets {
            let parts = calendar.dateComponents(
                [.year, .month, .day], from: asset.creationDate
            )
            let key = "\(parts.year ?? 0)-\(parts.month ?? 0)-\(parts.day ?? 0)"
            assetsPerDay[key, default: 0] += 1
        }
        return assetsPerDay.values.max() ?? distinctAssetCount
    }

    /// WHAT A DEPTH OF FOUR IS WORTH, ASKED OF THIS ROLL AND NOT OF PHOTOGRAPHY.
    ///
    /// Depth used to be `clamp01((unit - 1) / 9)`: a fixed ramp saturating at
    /// ten frames in a day. That is a claim about every camera roll there is,
    /// and it is false about most of them. Measured on a roll built by
    /// thinning his own to four frames a day — a phone that photographs a
    /// thing once and moves on — the deepest day any candidate holds is
    /// three, and the fixed ramp pays that deepest occasion 0.22 of the depth
    /// weight against 0.11 for a two-frame afterthought. The component had
    /// stopped separating anything: an eighth of the weight covered the whole
    /// range the roll offers, and the feed shipped 29 single-frame posts.
    /// Scored against the roll's own ceiling the same three-frame day earns
    /// the full weight, the afterthought earns half, and the singles fall to
    /// 27 — his standing complaint, moved by giving the roll's best day its
    /// due. (At the other end a roll of hundred-frame weddings saturates on
    /// its ordinary posts and the fixed ramp stops separating there too.)
    ///
    /// ON HIS ROLL THIS COSTS SOMETHING, and the cost is stated here rather
    /// than buried because it is the whole argument. His ceiling lands at 11
    /// against the hardcoded 10 — the constant was tuned on this library and
    /// is very nearly right on it — so the ladder has almost nothing to fix
    /// and the residue is a loss: 41 single-frame posts against 38, and 62
    /// whole moments against 63, measured against itself on one build. That
    /// is the shape of a threshold discovered from the roll instead of fitted
    /// to one roll. The constant wins where it was fitted and loses
    /// everywhere else, and "everywhere else" is every phone but his. If his
    /// eyes disagree, `REPLAY_DISABLE=rank.depthCeiling` is the whole retreat.
    ///
    /// WHAT CHANGES IS WHERE FULL SITS, NOT THE SHAPE OF THE RAMP. Only the 9
    /// is replaced, by the depth at which THIS roll's stories stop getting
    /// fuller: one frame scores nothing on every roll there is, the roll's own
    /// deepest day scores the whole tuned weight on every roll there is, and
    /// everything between is measured against the range its own library
    /// offers. Scale-free by construction — 300 candidates and 15,000 of the
    /// same shape read the same, which a 9 cannot do.
    ///
    /// A STRAIGHT MIDRANK PERCENTILE WAS BUILT AND MEASURED AGAINST THIS, and
    /// the honest result is that the feed cannot tell them apart. Across four
    /// rolls the two ladders differ by at most one post and one single-frame
    /// post, in both directions: on his roll the percentile was a hair better
    /// (41 -> 40 singles, 62 -> 63 whole moments), on the shallow roll a hair
    /// worse (27 -> 28 singles), on a 300-asset roll it shipped two fewer
    /// posts, and on another it was identical. An earlier note in this file
    /// claimed the percentile cost three to four singles outright; that did
    /// not reproduce when re-run and has been removed rather than repeated.
    ///
    /// SO THE TIEBREAK IS WHAT THE NUMBER MEANS, and there the two are not
    /// close. A percentile reports how RARE a post's size is, not how full
    /// its story is, and those come apart exactly where his roll lives. On
    /// the shallow roll a TWO-frame post is deeper than 78% of everything, so
    /// a percentile hands it 0.78 of the depth weight; this ladder pays it
    /// 0.50, and reserves the full weight for the three-frame day that is
    /// genuinely the fullest thing that roll holds. Worse, the percentile
    /// moves when nothing about the stories does: pour ten thousand
    /// single-frame candidates into a library and every two-frame post's
    /// percentile climbs toward 1.0 without one of them becoming a better
    /// telling. The ceiling does not move at all. Depth is supposed to buy a
    /// fuller story, so it is scored against the range of story sizes the
    /// roll offers, not against the population of its candidates. Ablate this
    /// ladder back to the fixed ramp with `REPLAY_DISABLE=rank.depthCeiling`.
    ///
    /// The ceiling is read off the roll's DISTINCT depths rather than its
    /// candidates, for exactly that bottom-heaviness: a ninetieth percentile
    /// over the candidates is the singles' own depth on his library and would
    /// switch the component off. Over distinct sizes it is the top of the
    /// range of story sizes the roll offers, and dropping the top tenth of
    /// them keeps one freak day from flattening the ramp for everything else.
    struct DepthScale {
        /// The depth this roll calls a full telling. 1 means the roll has no
        /// range at all — every post the same size, or nothing to measure —
        /// and then nobody is deeper than anybody and nobody is paid.
        private let full: Int

        static func measure(_ depths: [Int]) -> DepthScale {
            let distinct = Set(depths).sorted()
            guard !distinct.isEmpty else { return DepthScale(full: 1) }
            let index = min(
                distinct.count - 1,
                max(0, Int(Double(distinct.count) * 0.90))
            )
            let scale = DepthScale(full: distinct[index])
            // The ladder is the whole claim of this component, and it is
            // invisible in the feed: two rolls can ship the same post counts
            // off completely different ceilings. Printing it is how the
            // ceiling gets checked against the roll instead of assumed.
            if ProcessInfo.processInfo.environment["REPLAY_TRACE_DEPTH"] != nil {
                var histogram: [Int: Int] = [:]
                for depth in depths { histogram[depth, default: 0] += 1 }
                FileHandle.standardError.write(Data(
                    ("depth ladder: candidates=\(depths.count) "
                        + "distinct=\(distinct.count) full=\(scale.full) "
                        + "sizes=" + histogram.keys.sorted().map {
                            "\($0)x\(histogram[$0] ?? 0)"
                        }.joined(separator: ",") + "\n").utf8
                ))
            }
            return scale
        }

        func depthValue(_ depth: Int) -> Double {
            guard !RuleSwitches.isDisabled("rank.depthCeiling") else {
                return ReplayMath.clamp01(Double(max(0, depth - 1)) / 9)
            }
            guard full > 1 else { return 0 }
            return ReplayMath.clamp01(
                Double(max(0, depth - 1)) / Double(full - 1)
            )
        }
    }

    private static func scoreComponents(
        item: PreparedPost,
        assets: [AssetRecord],
        cluster: ClusterCandidate?,
        likedPosts: [PostSpec],
        depthScale: DepthScale,
        context: RankingContext
    ) -> [String: Double] {
        let weights = context.configuration.rankingWeights
        let newest = assets.map(\.creationDate).max() ?? context.referenceDate
        let ageYears = max(0, context.referenceDate.timeIntervalSince(newest))
            / (365.25 * 24 * 60 * 60)
        let forgotten: Double
        if ageYears >= context.configuration.forgottenMinimumYears,
           ageYears <= context.configuration.forgottenMaximumYears {
            forgotten = 1
        } else if ageYears < context.configuration.forgottenMinimumYears {
            forgotten = ageYears / max(0.01, context.configuration.forgottenMinimumYears)
        } else {
            forgotten = exp(
                -(ageYears - context.configuration.forgottenMaximumYears) / 4
            )
        }
        let signals = item.candidate.orderedAssetIDs.compactMap { context.signals[$0] }
        let quality = storyQuality(item.candidate.orderedAssetIDs, context: context)
        let people = signals.isEmpty
            ? 0
            : signals.map { min(1, Double($0.faceCount) / 2) }.reduce(0, +)
                / Double(signals.count)
        let likedAffinity: Double
        if likedPosts.contains(where: { $0.provenance.clusterID == item.candidate.clusterID }) {
            likedAffinity = 1
        } else if likedPosts.contains(where: { $0.provenance.lens == item.candidate.lens }) {
            likedAffinity = 0.55
        } else {
            likedAffinity = 0
        }
        let currentPosition = context.feedState.queue.count
        let recentGap = item.candidate.orderedAssetIDs.compactMap {
            context.feedState.lastShownPositions[$0].map { currentPosition - $0 }
        }.min()
        let freshness = recentGap.map {
            min(1, Double(max(0, $0)) / Double(max(1, context.configuration.assetCooldownPositions * 3)))
        } ?? 1
        var jitter = ReplaySeededGenerator(
            seed: context.seed ^ ReplayMath.stableSeed(item.candidate.id)
        )
        // Reward posts that tell a fuller story without turning media count
        // into an unbounded advantage. WHAT counts is `depthUnit`; HOW MUCH a
        // count is worth is `DepthScale` — the roll's own ladder, not a
        // constant. Both are documented where they live.
        let distinctAssetCount = Set(item.candidate.orderedAssetIDs).count
        let unit = depthUnit(
            assets: assets,
            distinctAssetCount: distinctAssetCount,
            timeZone: context.deviceTimeZone
        )
        let storyDepth = depthScale.depthValue(unit)
        // A page whose only words are the calendar. See `weights.mutedHero`:
        // the signal was already computed and already exported and nothing
        // read it, which is how 59 of 70 full-bleed pages came to be captioned
        // "a Thursday in November". Charged only to posts that ARE one page —
        // inside a carousel the caption is the post's title, not the picture's.
        let mutedHero = distinctAssetCount == 1
            && item.spec.captionNamesNothing == true ? 1.0 : 0.0
        // SWIPE AND NOTHING CHANGES, priced at rank time. Seven takes of two
        // students against one beige wall shipped as storefront slot four:
        // membership was right to keep them (the camera never stopped, so
        // the duty-cycle exemption in `isStaticRetakeSeries` is doing its
        // job), and every clip owns its page by the owner's own law — so
        // the only honest lever left is DEPTH. Five clips is the reel side
        // of the roll's own bimodal gap in landscape-clips-per-post (1,1,1,
        // 1,2,2 — hole — 5,6,12; see PagePacking), and the framing-spread
        // floor is the same one the retake rule reads. Embeddings cannot
        // catch this shape — the takes alternate speakers, so the vectors
        // read "unrelated" while the eye reads seven of one thing.
        let clips = assets.filter { $0.mediaType == .video }
        var staticReel = 0.0
        if !RuleSwitches.isDisabled("rank.staticReelSinks"),
           clips.count >= 5,
           let spread = PostCandidateGenerator.framingSpread(
               assets, signals: context.signals
           ),
           spread < context.configuration.retakeFaceRectSpread {
            staticReel = 1.0
        }
        return [
            "staticReel": -weights.staticReel * staticReel,
            "mutedHero": -weights.mutedHero * mutedHero,
            "forgottenAge": weights.forgottenAge * ReplayMath.clamp01(forgotten),
            "quality": weights.quality * ReplayMath.clamp01(quality),
            "cohesion": weights.cohesion * item.candidate.cohesionScore,
            "people": weights.people * ReplayMath.clamp01(people),
            "lensConfidence": weights.lensConfidence * (cluster?.confidence ?? 0.5),
            "likedAffinity": weights.likedAffinity * likedAffinity,
            "storyDepth": weights.storyDepth * storyDepth,
            "surfacingFreshness": weights.surfacingFreshness * freshness,
            "seedJitter": weights.seedJitter * jitter.nextUnit()
        ]
    }

    /// How good a story is: its three best frames by the interest head, or
    /// the mean aesthetic score when no head is loaded. The mean over every
    /// frame punished a long afternoon for its ordinary moments, which the
    /// editor takes out later anyway.
    static func storyQuality(_ ids: [String], context: RankingContext) -> Double {
        if !context.worthByID.isEmpty,
           !RuleSwitches.isDisabled("rank.interestQuality") {
            let best = Set(ids).compactMap { context.worthByID[$0] }
                .sorted(by: >).prefix(3)
            if !best.isEmpty { return best.reduce(0, +) / Double(best.count) }
        }
        let looks = ids.compactMap { context.signals[$0]?.aestheticScore }
        return looks.isEmpty ? 0.5 : looks.reduce(0, +) / Double(looks.count)
    }

    enum FinalistOrder { case before, after, tie }

    /// WHICH FINISHED OPENING THE FEED SHIPS.
    ///
    /// Two things are being asked of the last beam, and they are not the same
    /// size. *Can the feed continue past this opening?* is a yes/no about
    /// feasibility — an opening nothing may follow ends the feed at post five,
    /// so it loses to any opening that can continue, no matter what it scores.
    /// *Is this a good opening?* is the storefront question, and the composite
    /// score — quality, people, era and month diversity, the opener's own
    /// impact bonus — is the only thing in this file that answers it.
    ///
    /// The ordering used to spend itself entirely on the first question:
    /// successor count descending, score as a tiebreak that fired only on an
    /// exact integer tie. So a duller opening won for leaving forty
    /// continuations where a better one left twelve, and twelve is not a
    /// shortage — it is more than the remaining opening ever needs. A
    /// feasibility heuristic was choosing the first ten posts of the feed.
    ///
    /// Now feasibility keeps the one bit it is worth and score leads inside
    /// it, with successor count demoted to the tiebreak it should always have
    /// been. Ablate with `REPLAY_DISABLE=rank.openerQualityFirst`.
    static func compareOpeningFinalists(
        lhsScore: Double, lhsSuccessors: Int,
        rhsScore: Double, rhsSuccessors: Int
    ) -> FinalistOrder {
        if RuleSwitches.isDisabled("rank.openerQualityFirst") {
            if lhsSuccessors != rhsSuccessors {
                return lhsSuccessors > rhsSuccessors ? .before : .after
            }
        } else if (lhsSuccessors > 0) != (rhsSuccessors > 0) {
            return lhsSuccessors > 0 ? .before : .after
        }
        if lhsScore != rhsScore { return lhsScore > rhsScore ? .before : .after }
        if lhsSuccessors != rhsSuccessors {
            return lhsSuccessors > rhsSuccessors ? .before : .after
        }
        return .tie
    }

    private static func selectOpening(
        target: Int,
        eligible: [RankedValue],
        prepared: [PreparedPost],
        assetsByID: [String: AssetRecord],
        descriptors: [StoryDescriptor],
        retainedDescriptors: [StoryDescriptor],
        occasionBudget: [String: Int],
        maximumTotalHeroPosts: Int,
        openingHeroLimit: Int,
        subjectStamps: [String: SubjectStamp],
        partitions: KindPartitionLedger,
        pageLaw: PageLaw,
        context: RankingContext
    ) -> OpeningResult {
        guard target > 0 else {
            return OpeningResult(indices: [], dynamicByIndex: [:], metDiversity: true)
        }
        // The opening runs before any shrink can rewrite a candidate, so a
        // plain map is exact here.
        let candidateAssetSets = prepared.map { Set($0.spec.orderedAssetIDs) }
        let candidateRecipes = prepared.map { recipeSignature($0.spec.orderedAssetIDs) }
        let candidateFrames = prepared.map {
            nearDuplicateFrames($0.spec, assetsByID: assetsByID, context: context)
        }
        let shownFrameReader: @Sendable (PostSpec) -> [ShownFrames.Entry] = {
            shownFrames($0, assetsByID: assetsByID, context: context)
        }
        let retainedOpening = Array(
            context.feedState.queue.prefix(context.configuration.openingCount)
        )
        let totalOpeningCount = retainedOpening.count + target

        // A FALLBACK HAS NO BUSINESS IN THE OPENING. The first five posts are
        // a designed sequence — the beam search reasons about month, lens, era
        // and archetype across them — and a partition's parent is not a
        // telling the feed is trying to place; it is what the feed falls back
        // to when the partition cannot ship. It also cannot be held here the
        // way the greedy loop holds it, because the beam prices whole
        // arrangements rather than one slot at a time. So it is simply not
        // offered, and the storefront is exactly the storefront kind-split
        // never touched.
        let offered = partitions.parentIndices.isEmpty
            ? eligible
            : eligible.filter { !partitions.parentIndices.contains($0.index) }
        var candidateValues = Array(
            offered.prefix(max(1, context.configuration.openingCandidatePoolSize))
        )
        var included = Set(candidateValues.map(\.index))
        var seenMonth: Set<String> = []
        var seenLens: Set<LensType> = []
        for value in offered {
            let month = representativeMonth(
                prepared[value.index].candidate,
                assetsByID: assetsByID,
                timeZone: context.deviceTimeZone
            )
            let lens = prepared[value.index].candidate.lens
            if seenMonth.insert(month).inserted || seenLens.insert(lens).inserted {
                if included.insert(value.index).inserted { candidateValues.append(value) }
            }
        }

        let retainedMonths = Set(retainedOpening.map {
            representativeMonth(
                $0,
                assetsByID: assetsByID,
                timeZone: context.deviceTimeZone
            )
        })
        let retainedLenses = Set(retainedOpening.map(\.provenance.lens))
        let retainedYears = Set(retainedMonths.map { String($0.prefix(4)) })
        let retainedArchetypes = Set(retainedOpening.map(\.archetype))
        let availableMonths = retainedMonths.union(eligible.map {
            representativeMonth(
                prepared[$0.index].candidate,
                assetsByID: assetsByID,
                timeZone: context.deviceTimeZone
            )
        })
        let availableLenses = retainedLenses.union(eligible.map {
            prepared[$0.index].candidate.lens
        })
        let requiredMonths = min(
            max(0, context.configuration.openingMinimumMonths),
            totalOpeningCount,
            availableMonths.count
        )
        let requiredLenses = min(
            max(0, context.configuration.openingMinimumLenses),
            totalOpeningCount,
            availableLenses.count
        )
        // ROUND 17 — THE OPENING SHOWS PEOPLE WHERE THE ROLL HAS PEOPLE.
        //
        // "how the fourth of july went" — twelve frames of a firework sky,
        // nobody in a single one of them and no clip that moves — sat in the
        // first handful of a feed whose whole promise is the people in it,
        // ahead of tellings full of faces. Depth and quality both price it
        // fairly; nothing in the beam knew that a long faceless dump is the
        // one post class a reader opens on and feels nothing.
        //
        // EXPOSURE, NOT EXISTENCE. The post is not refused, demoted or
        // shortened — it simply does not compete for the storefront, and takes
        // whatever place in the feed its material earns. And the rule
        // self-disables on a roll that has no people to prefer: it arms only
        // while the opening could be filled from peopled candidates alone,
        // which is the roll's own answer to "does this library have people in
        // it" rather than a number. A lone striking frame is untouched — a
        // hero is not a dump, and an aurora over the bay is exactly the
        // faceless post that belongs at the top.
        //
        // Behind `rank.openingPrefersPeople`.
        // LIFE IS A PERSON OR SOMETHING THAT MOVES. The experience-moment
        // signal alone was too generous here and let the named case straight
        // through: a still frame of a firework sky reads as an experience by
        // label, so twelve of them read as twelve experiences and the rule
        // stood down on the exact post it was written for. A CLIP that is an
        // experience moment is a story — something happens in it — and a
        // photograph of one is scenery until a person is in it.
        func carriesLife(_ index: Int) -> Bool {
            prepared[index].spec.orderedAssetIDs.contains { id in
                guard let signal = context.signals[id] else { return false }
                if EventWorthiness.countsPeople(signal) { return true }
                return assetsByID[id]?.mediaType == .video
                    && CoreDedupePolicy.isExperienceMoment(signal)
            }
        }
        var sceneryDumps: Set<Int> = []
        if !RuleSwitches.isDisabled("rank.openingPrefersPeople") {
            // THE SUPPLY THAT ARMS THE RULE IS PEOPLED STORIES, NOT PEOPLED
            // ANYTHING. Counting single frames here armed it on a library whose
            // stories were all faceless and whose heroes were not, and the held
            // -out dumps were replaced by a flood of heroes — the exact defect
            // `rankerRejectsDuplicateRecipesAndCapsHeroFlood` guards. A dump
            // yields its storefront slot to a telling of comparable standing or
            // it keeps it.
            var alive = 0
            var dumps: Set<Int> = []
            for value in candidateValues {
                let frames = prepared[value.index].spec.orderedAssetIDs.count
                if carriesLife(value.index) {
                    if frames >= 2 { alive += 1 }
                } else if frames >= 2 {
                    dumps.insert(value.index)
                }
            }
            if alive >= totalOpeningCount { sceneryDumps = dumps }
        }
        var beam = [
            OpeningBeam(
                indices: [],
                score: 0,
                months: retainedMonths,
                lenses: retainedLenses,
                years: retainedYears,
                archetypes: retainedArchetypes,
                constraintState: ConstraintState(
                    posts: context.feedState.queue,
                    subjectStamps: subjectStamps,
                    packedPageCount: { pageLaw.pageCount(of: $0) },
                    shownFrameReader: shownFrameReader
                ),
                openingHeroCount: retainedOpening.filter {
                    $0.archetype == .heroShot
                }.count
            )
        ]
        var previousBeam = beam
        var monthMemo: [Int: String] = [:]
        for position in 0..<target {
            previousBeam = beam
            var next: [OpeningBeam] = []
            for state in beam {
                for value in candidateValues where !state.indices.contains(value.index) {
                    guard !sceneryDumps.contains(value.index) else { continue }
                    guard hardConstraintReasons(
                        candidateIndex: value.index,
                        selectedIndices: state.indices,
                        position: position,
                        prepared: prepared,
                        descriptors: descriptors,
                        candidateAssetSets: candidateAssetSets,
                        candidateRecipes: candidateRecipes,
                        candidateFrames: candidateFrames,
                        retainedDescriptors: retainedDescriptors,
                        constraintState: state.constraintState,
                        occasionBudget: occasionBudget,
                        maximumTotalHeroPosts: maximumTotalHeroPosts,
                        openingHeroLimit: openingHeroLimit,
                        openingHeroCount: state.openingHeroCount,
                        assetsByID: assetsByID,
                        context: context,
                        firstOnly: true
                    ).isEmpty else { continue }
                    let candidate = prepared[value.index].candidate
                    let month = monthMemo[value.index] ?? {
                        let m = representativeMonth(
                            candidate,
                            assetsByID: assetsByID,
                            timeZone: context.deviceTimeZone
                        )
                        monthMemo[value.index] = m
                        return m
                    }()
                    let year = String(month.prefix(4))
                    var months = state.months
                    var lenses = state.lenses
                    var years = state.years
                    var archetypes = state.archetypes
                    let newMonth = months.insert(month).inserted
                    let newLens = lenses.insert(candidate.lens).inserted
                    let newYear = years.insert(year).inserted
                    let newArchetype = archetypes.insert(candidate.archetype).inserted
                    let weights = context.configuration.rankingWeights
                    let firstPostImpact =
                        retainedOpening.isEmpty && position == 0
                        ? openerImpact(
                            candidateIndex: value.index,
                            prepared: prepared,
                            descriptors: descriptors,
                            context: context
                        )
                        : 0
                    let diversityBonus = (newMonth ? weights.monthDiversity : 0)
                        + (newLens ? weights.openingLensDiversity : 0)
                        + (newYear ? weights.eraDiversity : 0)
                        + (newArchetype ? weights.archetypeDiversity : 0)
                        + firstPostImpact
                    next.append(
                        OpeningBeam(
                            indices: state.indices + [value.index],
                            score: state.score + value.total + diversityBonus,
                            months: months,
                            lenses: lenses,
                            years: years,
                            archetypes: archetypes,
                            constraintState: state.constraintState,
                            openingHeroCount: state.openingHeroCount
                                + (candidate.archetype == .heroShot ? 1 : 0)
                        )
                    )
                }
            }
            beam = Array(next.sorted {
                if $0.score != $1.score { return $0.score > $1.score }
                return signature($0.indices, prepared: prepared)
                    < signature($1.indices, prepared: prepared)
            }.prefix(max(1, context.configuration.openingBeamWidth))).map { state in
                var state = state
                if let last = state.indices.last {
                    state.constraintState.add(prepared[last].spec)
                }
                return state
            }
            if beam.isEmpty { break }
        }

        let valid = beam.filter {
            $0.indices.count == target
                && $0.months.count >= requiredMonths
                && $0.lenses.count >= requiredLenses
        }
        let lazySuccessors = !RuleSwitches.isDisabled("rank.openerQualityFirst")
            && ProcessInfo.processInfo.environment["REPLAY_TRACE_OPENING"] == nil
        func successors(_ state: OpeningBeam, atMost: Int) -> Int {
            var count = 0
            for value in eligible {
                if count >= atMost { break }
                guard !state.indices.contains(value.index),
                      hardConstraintReasons(
                          candidateIndex: value.index,
                          selectedIndices: state.indices,
                          position: target,
                          prepared: prepared,
                          descriptors: descriptors,
                          candidateAssetSets: candidateAssetSets,
                          candidateRecipes: candidateRecipes,
                          candidateFrames: candidateFrames,
                          retainedDescriptors: retainedDescriptors,
                          constraintState: state.constraintState,
                          occasionBudget: occasionBudget,
                          maximumTotalHeroPosts: maximumTotalHeroPosts,
                          openingHeroLimit: nil,
                          openingHeroCount: state.openingHeroCount,
                          assetsByID: assetsByID,
                          context: context,
                          firstOnly: true
                      ).isEmpty else {
                    continue
                }
                count += 1
            }
            return count
        }
        var continuationRanked = valid.map { state in
            (state: state,
             successorCount: successors(state, atMost: lazySuccessors ? 1 : .max))
        }
        if lazySuccessors {
            let open = continuationRanked.contains { $0.successorCount > 0 }
            let top = continuationRanked
                .filter { ($0.successorCount > 0) == open }
                .map(\.state.score).max()
            let tied = continuationRanked.indices.filter {
                (continuationRanked[$0].successorCount > 0) == open
                    && continuationRanked[$0].state.score == top
            }
            if tied.count > 1 {
                for index in tied {
                    continuationRanked[index].successorCount = successors(
                        continuationRanked[index].state, atMost: .max
                    )
                }
            }
        }
        // The instrument that settled what successor count is actually worth,
        // and the reason this reordering ships as a correction rather than as
        // a result. On the reference roll every one of the 128 finalists
        // reports the SAME count — 609 — because with hundreds of candidates
        // the pool of legal next posts does not notice which five were spent,
        // so the old key was a constant and score decided anyway. On a
        // 300-asset roll it does split (34 finalists at 135, 94 at 140) and
        // there the best-scoring finalist was already inside the larger
        // group. Both rolls therefore ship the identical opening either way:
        // what is fixed here is a sort that would have handed the storefront
        // to a duller opening the first time a roll disagreed, not a feed.
        // The finalists' scores span 5.3270 to 5.3290 on the 300 roll, which
        // is its own warning — the beam arrives nearly tied, and the tiebreak
        // it falls through to had better be the one that means something.
        if ProcessInfo.processInfo.environment["REPLAY_TRACE_OPENING"] != nil {
            FileHandle.standardError.write(Data(
                ("opening finalists: " + continuationRanked.map {
                    "(s=\(String(format: "%.3f", $0.state.score)) n=\($0.successorCount))"
                }.joined(separator: " ") + "\n").utf8
            ))
        }
        let ordered = continuationRanked.sorted {
            switch compareOpeningFinalists(
                lhsScore: $0.state.score, lhsSuccessors: $0.successorCount,
                rhsScore: $1.state.score, rhsSuccessors: $1.successorCount
            ) {
            case .before: return true
            case .after: return false
            case .tie:
                return signature($0.state.indices, prepared: prepared)
                    < signature($1.state.indices, prepared: prepared)
            }
        }
        guard let winner = ordered.first?.state ?? valid.first else {
            // Only retain a prefix shorter than `target`. Returning a complete
            // but under-diverse beam would make a partial streaming run publish
            // an invalid five-post opening.
            let partial = previousBeam.sorted {
                if $0.indices.count != $1.indices.count {
                    return $0.indices.count > $1.indices.count
                }
                if $0.score != $1.score { return $0.score > $1.score }
                return signature($0.indices, prepared: prepared)
                    < signature($1.indices, prepared: prepared)
            }.first
            return OpeningResult(
                indices: partial?.indices ?? [],
                dynamicByIndex: [:],
                metDiversity: false
            )
        }
        var dynamic: [Int: [String: Double]] = [:]
        var selected: [Int] = []
        for index in winner.indices {
            dynamic[index] = dynamicBonuses(
                candidateIndex: index,
                selectedIndices: selected,
                prepared: prepared,
                assetsByID: assetsByID,
                descriptors: descriptors,
                context: context
            )
            selected.append(index)
        }
        return OpeningResult(
            indices: winner.indices,
            dynamicByIndex: dynamic,
            metDiversity: true
        )
    }

    /// How many posts one occasion may earn, from how much showable material
    /// it actually holds. A dinner is one telling; a concert night that offers
    /// forty distinct frames holds a pregame, a show and an encore, and
    /// telling it once withheld 46 of its 57 frames from the user. Material is
    /// counted as the distinct assets the lenses *offered* for the occasion —
    /// junk and near-dupes are already gone by then, so nothing buys a telling
    /// by being photographed twice.
    static func occasionBudgets(
        _ prepared: [PreparedPost],
        configuration: TuningConfiguration,
        signals: [String: VisionSignals] = [:]
    ) -> [String: Int] {
        var material: [String: Set<String>] = [:]
        for item in prepared {
            guard RankingPolicy.occasionScaleLenses.contains(item.candidate.lens),
                  let events = item.candidate.eventIDs
            else { continue }
            for eventID in events {
                material[eventID, default: []]
                    .formUnion(item.spec.orderedAssetIDs)
            }
        }
        let cap = max(1, configuration.maximumOccasionTellings)
        // BEATS, NOT BUDGETS — the owner's brief verbatim: "if you limit 3
        // concert posts you end up with 3 huge concert posts, but you could
        // generate 12 GOOD POSTS, ALL DIFFERENT." Sameness is the enemy;
        // count is the reward. So the budget counts what the event's own
        // material can DISTINCTLY say: the representative cover of its
        // vectors at the scene radius — the same 0.55 and the same greedy
        // first-fit as `capRapidSequences`' allowance, one vocabulary for
        // "coarsely distinct things". An event with one look budgets two
        // (its telling and its day container, the Lisbon floor); an event
        // with nine real scenes may tell up to the cap, and generation's
        // merge-corroborated chapters decide how many distinct tellings
        // actually get minted — the budget is a ceiling, never a quota.
        // Ablate with `rank.beatBudget` for the frames-per-telling slope.
        if RuleSwitches.isDisabled("rank.beatBudget") || signals.isEmpty {
            let perTelling = max(1, configuration.occasionAssetsPerTelling)
            return material.mapValues {
                min(cap, max(2, 1 + $0.count / perTelling))
            }
        }
        return material.mapValues { ids in
            var representatives: [[Double]] = []
            for id in ids.sorted() {
                guard let vector = signals[id]?.featureVector,
                      vector.count >= 16 else { continue }
                if !representatives.contains(where: {
                    (ReplayMath.vectorDistance(vector, $0) ?? .infinity) <= 0.55
                }) {
                    representatives.append(vector)
                }
            }
            // NO EYES IS NOT ONE LOOK. Compact-vector and mid-pass material
            // (and every synthetic fixture) has nothing the cover can read;
            // the frames slope answers there, exactly as before the beats.
            guard !representatives.isEmpty else {
                let perTelling = max(1, configuration.occasionAssetsPerTelling)
                return min(cap, max(2, 1 + ids.count / perTelling))
            }
            return min(cap, max(2, representatives.count))
        }
    }

    struct SlimCandidate {
        var clusterID: String; var lens: LensType
        var archetype: PostArchetype; var eventIDs: [String]?
    }
    struct SlimSpec { var id: String; var orderedAssetIDs: [String] }
    struct SlimPost { var candidate: SlimCandidate; var spec: SlimSpec }
    struct SlimPrevious { var candidate: SlimCandidate }
    private static func hardConstraintReasons(
        candidateIndex: Int,
        selectedIndices: [Int],
        position: Int,
        prepared: [PreparedPost],
        descriptors: [StoryDescriptor],
        candidateAssetSets: [Set<String>],
        candidateRecipes: [String],
        /// Each candidate's frames as (capture time, embedding), precomputed
        /// for the same reason the asset sets and recipe signatures above are:
        /// the near-duplicate wall runs per candidate per slot, and looking
        /// every frame up in the signal store from inside it would price the
        /// dictionary work at more than the distances.
        candidateFrames: [[CandidateFrame]],
        retainedDescriptors: [StoryDescriptor],
        constraintState: ConstraintState,
        occasionBudget: [String: Int],
        maximumTotalHeroPosts: Int,
        openingHeroLimit: Int?,
        openingHeroCount: Int,
        /// Passed in rather than derived. Building this map inside the
        /// same-moment hero check rebuilt a dictionary of EVERY asset on every
        /// candidate at every position — measured at 16.7s of a 38.7s
        /// four-thousand-asset run, 43% of the whole pipeline.
        assetsByID: [String: AssetRecord],
        context: RankingContext,
        firstOnly: Bool = false
    ) -> [String] {
        if firstOnly {
            let uses = max(1, context.configuration.maximumAssetUsesPerFeed)
            if !RuleSwitches.isDisabled("rank.feedAssetUseLimit"),
               prepared[candidateIndex].spec.orderedAssetIDs.contains(where: {
                   constraintState.assetUseCounts[$0, default: 0] >= uses
               }) { return ["feed-asset-use-limit"] }
            if !RuleSwitches.isDisabled("rank.clusterUseLimit"),
               constraintState.tellingCounts[
                   prepared[candidateIndex].candidate.clusterID, default: 0
               ] >= max(1, context.configuration.maximumClusterTellings) {
                return ["cluster-use-limit"]
            }
            if constraintState.recipeSignatures.contains(candidateRecipes[candidateIndex]) {
                return ["duplicate-media-recipe"]
            }
        }
        let candidate = SlimPost(
            candidate: SlimCandidate(
                clusterID: prepared[candidateIndex].candidate.clusterID,
                lens: prepared[candidateIndex].candidate.lens,
                archetype: prepared[candidateIndex].candidate.archetype,
                eventIDs: prepared[candidateIndex].candidate.eventIDs
            ),
            spec: SlimSpec(
                id: prepared[candidateIndex].spec.id,
                orderedAssetIDs: prepared[candidateIndex].spec.orderedAssetIDs
            )
        )
        let descriptor = descriptors[candidateIndex]
        // Adjacency is absolute. The opening may carry more heroes than the
        // configured share when a library cannot fill it any other way, but it
        // may never place two of them in a row: a deep library now mints many
        // heroes, and back-to-back single frames are exactly how a feed reads
        // when it has given up. A shorter feed is the better failure. The
        // escape hatch that used to soften this is gone with its constant —
        // `let forcedHeroOpening = false` had been the whole of it for long
        // enough that two `!forcedHeroOpening` clauses read as live policy.
        var reasons: [String] = []
        // Feed-level recurring-subject budget: one standalone subject-
        // majority post per subject per calendar month (see
        // RecurringSubjectBudget — occasion-embedded subject posts carry no
        // stamp and are never paced).
        if !RuleSwitches.isDisabled("rank.recurringSubjectBudget"),
           let stamp = constraintState.subjectStamps[candidate.spec.id],
           // A CATALOGUE IS NEVER REFUSED HERE. Pacing collections against
           // each other in this bucket is a wall with no fold: measured, it
           // took the subject's six era catalogues down to one and cost 25
           // labelled clusters, because a catalogue's frames are precisely
           // the ones no story wanted and nothing else ships them. The
           // catalogue budget belongs to `budgetWall`, which drops a
           // catalogue only after moving its irreplaceable frames into the
           // catalogue that survives.
           stamp.month != RecurringSubjectBudget.collectionMonth {
            let spent = constraintState
                .standaloneSubjectMonthCounts[stamp.key]?[stamp.month] ?? 0
            if spent >= context.configuration.recurringSubjectStandalonePerMonth {
                reasons.append("recurring-subject-budget")
            }
        }
        // FEED-POSITION SPACING WAS TRIED HERE AND MEASURED DEAD. Do not
        // re-add it: a1-selection, 2026-08-05.
        //
        // Refusing a candidate whose occasion or whose opening subject shipped
        // within twelve slots works on its own terms — same-event twelve-cell
        // windows 35 → 11, same-subject 83 → 18 — and it is not even a wall,
        // because a refused candidate stays in `remaining` and the selector
        // re-runs the slate with spacing off rather than end the feed. It
        // still cost **7 posts and 3 nice clusters (552 → 549)**, and the
        // mechanism is not spacing at all: `mergeThinMonthTellings` runs after
        // selection and merges RUNS of consecutive thin posts. Deferring a
        // thin post lengthens those runs, so nine more posts were swallowed
        // into three more month bags. The two rules measured *individually*
        // free (occasion-only 553/194, subject-only 553/199) and lost together
        // — a coupling through a downstream pass, not a coverage trade.
        //
        // `spreadRepetition` does the same job after the merge, as a
        // permutation, and gets same-event and same-day windows to ZERO for
        // no cost at all. Spacing belongs downstream of everything that can
        // delete a post.
        if let previousIndex = selectedIndices.last {
            let previous = SlimPrevious(candidate: SlimCandidate(
                clusterID: prepared[previousIndex].candidate.clusterID,
                lens: prepared[previousIndex].candidate.lens,
                archetype: prepared[previousIndex].candidate.archetype,
                eventIDs: nil
            ))
            if previous.candidate.clusterID == candidate.candidate.clusterID {
                reasons.append("adjacent-same-cluster")
            }
            // Story-siblings are exempt from adjacency rules: cohesion split
            // them because one segmented evening held two visually distinct
            // stories — back-to-back they read as "that night, part two",
            // and the time window they share must not read as sameness.
            let siblings = RankingPolicy.areStorySiblings(
                previous.candidate.clusterID,
                candidate.candidate.clusterID
            )
            // A repeated lens *label* is not a repeat — two outings from
            // different months in a row look nothing alike, and treating the
            // label as a wall capped a 400-asset library at eight posts
            // because every candidate it could offer wore the same one.
            // Content repetition is already walled by same-event, same-cluster
            // and the semantic cooldown; what remains genuinely unwatchable is
            // single-frame heroes in an unbroken run. The wall is a RUN of
            // three, not a pair: a pair of strong single frames reads fine
            // (magazines do it deliberately), and the pair rule alone was
            // ending the whole feed — once the stories ran out, every
            // remaining hero blocked every other and dozens of covered
            // memories died mutually blocked at the tail.
            if previous.candidate.lens == candidate.candidate.lens,
               previous.candidate.archetype == .heroShot,
               candidate.candidate.archetype == .heroShot,
               !siblings {
                let previousTwoAreHeroes = selectedIndices.count >= 2
                    && prepared[selectedIndices[selectedIndices.count - 2]]
                        .candidate.archetype == .heroShot
                if previousTwoAreHeroes {
                    reasons.append("adjacent-same-lens")
                }
            }
            if semanticEventRelated(
                descriptor,
                descriptors[previousIndex],
                configuration: context.configuration
            ), !siblings {
                reasons.append("adjacent-same-event")
            }
        } else if let previous = context.feedState.queue.last {
            if previous.provenance.clusterID == candidate.candidate.clusterID {
                reasons.append("adjacent-same-cluster")
            }
            if previous.provenance.lens == candidate.candidate.lens,
               previous.archetype == .heroShot,
               candidate.candidate.archetype == .heroShot {
                reasons.append("adjacent-same-lens")
            }
            if let retained = retainedDescriptors.last,
               semanticEventRelated(
                   descriptor,
                   retained,
                   configuration: context.configuration
               ) {
                reasons.append("adjacent-same-event")
            }
        }

        if firstOnly, !reasons.isEmpty { return reasons }
        let cooldown = max(1, context.configuration.assetCooldownPositions)
        let candidateAssets = candidateAssetSets[candidateIndex]
        // "Within K positions" is inclusive: positions 0 and K still conflict.
        let firstRelevant = max(0, selectedIndices.count - cooldown)
        if firstRelevant < selectedIndices.count {
            for priorPosition in firstRelevant..<selectedIndices.count {
                let priorIndex = selectedIndices[priorPosition]
                if candidateAssets.isDisjoint(with: prepared[priorIndex].spec.orderedAssetIDs) {
                    continue
                }
                reasons.append("asset-cooldown")
                break
            }
        }
        let absolutePosition = context.feedState.queue.count + position
        if candidate.spec.orderedAssetIDs.contains(where: { assetID in
            guard let last = context.feedState.lastShownPositions[assetID] else { return false }
            return absolutePosition >= last && absolutePosition - last <= cooldown
        }) {
            reasons.append("persisted-asset-cooldown")
        }

        if firstOnly, !reasons.isEmpty { return reasons }
        let eventCooldown = max(
            1,
            context.configuration.semanticEventCooldownPositions
        )
        let selectedEventStart = max(0, selectedIndices.count - eventCooldown)
        // Switch test FIRST: when the rule is ablated the expensive
        // relatedness scan used to run anyway and discard its answer, so
        // every ablation sweep paid full price for nothing.
        if !RuleSwitches.isDisabled("rank.semanticEventCooldown"),
           selectedEventStart < selectedIndices.count,
           selectedIndices[selectedEventStart...].contains(where: {
               semanticEventRelated(
                   descriptor,
                   descriptors[$0],
                   configuration: context.configuration
               ) && !RankingPolicy.areStorySiblings(
                   prepared[$0].candidate.clusterID,
                   candidate.candidate.clusterID
               )
           }) {
            reasons.append("semantic-event-cooldown")
        }
        if firstOnly, !reasons.isEmpty { return reasons }
        let retainedEventSlots = max(0, eventCooldown - selectedIndices.count)
        if retainedEventSlots > 0,
           retainedDescriptors.suffix(retainedEventSlots).contains(where: {
               semanticEventRelated(
                   descriptor,
                   $0,
                   configuration: context.configuration
               )
           }) {
            reasons.append("persisted-semantic-event-cooldown")
        }

        // One telling per occasion, archetype-blind at occasion scale. The
        // soft exposure-fatigue penalty decays with distance, so the same
        // concert shipped as two montages ten positions apart and a day
        // re-told as a hero — a hard wall is the only thing users read as
        // "not repeating". Aggregate lenses are a different zoom and pass;
        // candidates without event provenance (legacy refresh posts) pass
        // and rely on the cluster/asset limits below. Cohesion siblings
        // (`…:story-a` vs `…:story-b`) pass each other: one fused evening
        // can genuinely hold a concert and an afterparty.
        if firstOnly, !reasons.isEmpty { return reasons }
        if RankingPolicy.occasionScaleLenses.contains(candidate.candidate.lens),
           let events = candidate.candidate.eventIDs,
           !events.isEmpty,
           events.contains(where: { eventID in
               guard let claims = constraintState.usedEventClaims[eventID]
               else { return false }
               let budget = occasionBudget[eventID] ?? 1
               let spent = claims.reduce(0) { total, claim in
                   guard !RankingPolicy.areStorySiblings(
                       claim.clusterID, candidate.candidate.clusterID
                   ) else { return total }
                   // A one-frame hero is a taster, not a telling: it must
                   // never be the reason an occasion's story goes unshown. A
                   // single Edge-of-NYC portrait shipped while ten more frames
                   // of the same rooftop shoot went unseen, because the hero
                   // claimed the occasion first. Stories still block heroes —
                   // that direction is the repeat users actually notice.
                   if claim.frameCount <= 1 { return total }
                   return total + 1
               }
               return spent >= budget
           }) {
            if !RuleSwitches.isDisabled("rank.occasionAlreadyTold") {
            reasons.append("occasion-already-told")
        }
        }
        if firstOnly, !reasons.isEmpty { return reasons }
        let maximumUses = max(
            1,
            context.configuration.maximumAssetUsesPerFeed
        )
        // A recap is definitionally singular — "the trip, recapped" told
        // twice with disjoint frames still reads as the feed repeating
        // itself (two April tripRecaps shipped on device). Heroes and both
        // recap archetypes cap at one telling per cluster; chapters and
        // dumps keep the configured allowance.
        let singularArchetypes: Set<PostArchetype> = [
            .heroShot, .tripRecap, .seasonRecap, .thenAndNow
        ]
        var tellingLimit = singularArchetypes.contains(candidate.candidate.archetype)
            ? 1
            : max(
                1,
                context.configuration.maximumClusterArchetypeTellings
            )
        // A day cluster holding several distinct lone moments used to ship
        // exactly one of them: heroes cap at one telling per cluster, and
        // its story candidates die to the single-use rule once the day's
        // shared frames have shipped. Measured on the labelled roll, 11 of
        // the 12 told-not-chosen must clusters were exactly this shape. A
        // second hero is admitted only when it fails the same-moment test
        // against every hero this cluster has shipped — the same clock+
        // content test the event-level rule and the lookalike spend use, so
        // the same picture can never ship twice.
        if candidate.candidate.archetype == .heroShot,
           context.configuration.maximumHeroTellingsPerCluster > 1,
           !sharesMoment(
               candidate: prepared[candidateIndex],
               shippedIDs: Set(
                   constraintState.heroFrameIDsByCluster[
                       candidate.candidate.clusterID
                   ] ?? []
               ),
               constraintState: constraintState,
               assetsByID: assetsByID,
               context: context
           ) {
            tellingLimit = max(
                1, context.configuration.maximumHeroTellingsPerCluster
            )
        }
        if constraintState.tellingCounts[
            tellingKey(prepared[candidateIndex].candidate),
            default: 0
        ] >= tellingLimit {
            reasons.append("cluster-archetype-use-limit")
        }
        // Without a total cap one cluster stacks several archetypes: a single
        // summer produced two photo dumps and two season recaps, so half the
        // opening feed was the same three months.
        if constraintState.tellingCounts[
            candidate.candidate.clusterID,
            default: 0
        ] >= max(1, context.configuration.maximumClusterTellings) {
            if !RuleSwitches.isDisabled("rank.clusterUseLimit") {
                reasons.append("cluster-use-limit")
            }
        }
        if constraintState.recipeSignatures.contains(
            candidateRecipes[candidateIndex]
        ) {
            reasons.append("duplicate-media-recipe")
        }
        // …and the same refusal read off the PICTURES rather than the ids.
        // See `refusedAsNearDuplicate`: the recipe signature above is an exact
        // asset-id set, so a duplicate save of one photograph under a second
        // id walks straight through it, and 27 pairs of them shipped.
        if firstOnly, !reasons.isEmpty { return reasons }
        if !RuleSwitches.isDisabled("rank.nearDuplicateMedia"),
           refusedAsNearDuplicate(
               frames: candidateFrames[candidateIndex],
               clusterID: candidate.candidate.clusterID,
               shown: constraintState.shownFrames,
               context: context
           ) {
            reasons.append("near-duplicate-media")
        }
        if !RuleSwitches.isDisabled("rank.sameShotRefused"),
           showsNothingNew(
               candidate.spec.orderedAssetIDs,
               constraintState: constraintState, context: context
           ) {
            reasons.append("same-shot-already-shown")
        }
        if candidate.spec.orderedAssetIDs.contains(where: {
            constraintState.assetUseCounts[$0, default: 0] >= maximumUses
        }) {
            if !RuleSwitches.isDisabled("rank.feedAssetUseLimit") {
                reasons.append("feed-asset-use-limit")
            }
        }
        // A BAG NEVER TAKES A FRAME FROM A SITTING A TELLING ALREADY HOLDS.
        //
        // A bag is for material no telling carries — that is the whole of G8.
        // A frame twenty-six seconds from a frame the feed is already showing
        // is not that, and this is where the second half of his Meta shoot
        // came from: one survivor shipped as a hero at slot 11 and the OTHER
        // came back out of `month:2025-Q3:footnotes` at slot 35, one shoot,
        // two scattered posts. Two more of the same shape sat in his quarter
        // residue, holding a frame from inside a trip day the feed tells.
        //
        // The unit is `sittingChainGap` — one sitting, everywhere in this
        // pipeline — and the wall only ever refuses a BAG. A telling is free
        // to sit beside another telling of the same minute; that question
        // belongs to the occasion claims above and they answer it.
        if firstOnly, !reasons.isEmpty { return reasons }
        if !RuleSwitches.isDisabled("rank.bagsYieldToTellings"),
           RankingPolicy.isAggregateBag(candidate.candidate.clusterID) {
            let sitting = PostCandidateGenerator.sittingChainGap
            let told = candidate.spec.orderedAssetIDs.contains { id in
                guard let asset = assetsByID[id] else { return false }
                return constraintState.shownFrames.forEachInWindow(
                    around: asset.creationDate.timeIntervalSinceReferenceDate,
                    radius: sitting
                ) { entry in
                    !RankingPolicy.isAggregateBag(entry.clusterID)
                }
            }
            if told { reasons.append("sitting-already-told") }
        }
        // Deep libraries mint then-and-nows for every recurring date; 29 of
        // 176 full-roll posts were pairs. A pair is a seasoning archetype —
        // cap its share the way heroes are capped.
        if candidate.candidate.archetype == .thenAndNow,
           constraintState.thenAndNowCount
               >= max(2, constraintState.postCount / 12) {
            if !RuleSwitches.isDisabled("rank.thenAndNowCap") {
            reasons.append("then-and-now-feed-cap")
        }
        }
        if candidate.candidate.archetype == .heroShot {
            if !constraintState.heroAssetIDs.isDisjoint(
                with: candidate.spec.orderedAssetIDs
            ) {
                reasons.append("repeated-hero-asset")
            }
            // Two heroes from one capture event USUALLY are the same moment in
            // different frames (two Dec-28 heroes shipped side by side), but
            // the event is a poor proxy for it: measured on the labelled roll,
            // 110 of 368 events hold two or more distinct hand-labelled
            // moments, and every one of the 28 nice clusters this rule refused
            // sat inside such an event — often a burst under two minutes long
            // that happened to cover the dog, the tree and a friend. So the
            // second hero is refused only when it is the same *picture*, on
            // the same time-and-content test the cross-post lookalike spend
            // already uses: within two minutes AND inside the widened dedupe
            // radius. Beyond that window a shared event is left alone.
            if let events = candidate.candidate.eventIDs,
               !constraintState.heroEventIDs.isDisjoint(with: events),
               EnvironmentFlags.eventHeroStrict
                   || sharesMomentWithShippedHero(
                       candidate: prepared[candidateIndex],
                       events: events,
                       constraintState: constraintState,
                       assetsByID: assetsByID,
                       context: context
                   ) {
                reasons.append("repeated-hero-event")
            }
            // ONE FORMULA, TWO ASKINGS — and only one of those was ever the
            // rot. Two hand-written expressions of `maximumHeroFraction` lived
            // here, and the second silently replaced the first everywhere
            // outside the opening beam, so moving the knob moved two rules by
            // two different amounts and neither doc said so.
            //
            // `RankingPolicy.heroCeiling` is the one expression now. The two
            // ASKINGS are real and stay: inside the beam the limit is the
            // budget reserved up front (which carries the relaxations — a
            // hero-only library, an opening that cannot be filled without
            // heroes, a retained queue already holding some), and outside it
            // the limit is the bill checked against what has actually shipped.
            // What is gone is the second formula.
            let effectiveHeroLimit = openingHeroLimit != nil
                ? maximumTotalHeroPosts
                : RankingPolicy.heroCeiling(
                    nonHeroPosts: constraintState.nonHeroPostCount,
                    rounding: .down,
                    configuration: context.configuration
                )
            if constraintState.heroPostCount >= effectiveHeroLimit {
                reasons.append("hero-feed-cap")
            }
            if let openingHeroLimit,
               openingHeroCount >= openingHeroLimit {
                reasons.append("opening-hero-cap")
            }
        }
        return Array(Set(reasons)).sorted()
    }

    /// Copy speaks facts — count, span, people, weekday — and the shrink pass
    /// just changed them. "six frames from December" shipped over a
    /// four-frame post because the caption was resolved before the
    /// single-use trim; a caption is re-resolved from the surviving frames'
    /// actual facts.
    static func refreshCaptionAfterTrim(
        _ prepared: inout PreparedPost,
        assetsByID: [String: AssetRecord],
        context: RankingContext
    ) {
        let kept = prepared.spec.orderedAssetIDs.compactMap { assetsByID[$0] }
        guard !kept.isEmpty else { return }
        var inputs = prepared.candidate.captionInputs
        let sorted = kept.sorted {
            $0.creationDate == $1.creationDate
                ? $0.stableID < $1.stableID
                : $0.creationDate < $1.creationDate
        }
        guard let earliest = sorted.first, let latest = sorted.last else { return }
        // WHERE THE POST WAS, RE-ASKED OF THE FRAMES IT NOW HOLDS.
        //
        // This function is named for the trim and every caller that GROWS a
        // post calls it too (`absorbStrandedFrames`, `absorbAcrossOccasions`,
        // the budget wall's fold). Both directions invalidate the claim: a
        // trim can drop the only geotagged witnesses and leave the sentence
        // resting on frames the post no longer ships, and a growth can pull in
        // a frame from the next town that was never asked where it was.
        //
        // Re-derived rather than merely dropped, exactly as the weekday below
        // is, because the answer is a pure function of the members and the
        // roll's places — which ranking now carries for this reason. A post
        // that really is still at the one place still gets to say so.
        inputs.apply(
            placeFacts: context.placeIdentity.facts(
                for: kept, deviceTimeZone: context.deviceTimeZone
            )
        )
        inputs.assetCount = kept.count
        inputs.startDate = earliest.creationDate
        inputs.endDate = latest.creationDate
        // Same zone/night resolution as generation, over the SURVIVING
        // members: a trim can drop the only geotagged witness or the only
        // daylight frame, and both change what the caption may claim. When
        // the trimmed endpoints carry no evidence of their own, the zones
        // resolved at generation time stand rather than decaying to the
        // device zone.
        //
        // The generation-time zone is passed back in as the witness of last
        // resort. `PostGenerationContext.nearestCaptionZoneIdentifier` — the
        // resolver that lends a zoneless frame the zone of the nearest real
        // capture — lives on the generation context and is not reachable from
        // here, so without this the recomputed facts fall through to the
        // DEVICE zone. That decay is silent in the fields (they are kept with
        // `??` below) and total in the derived facts: `isAfterDark` and the
        // anchor date are overwritten unconditionally. Measured: with the
        // Mac's zone at UTC-7, two posts whose frames carry no zone of their
        // own re-dated themselves a day backwards ("June 29" over June 30
        // frames) the moment the night branch stopped catching them.
        let resolvedZone = inputs.startTimeZoneIdentifier
            ?? inputs.endTimeZoneIdentifier
        let timeFacts = CaptionTimeResolver.resolve(
            members: kept,
            deviceTimeZone: context.deviceTimeZone,
            neighborZoneIdentifier: { _ in resolvedZone }
        )
        inputs.startTimeZoneIdentifier =
            timeFacts.startZoneIdentifier ?? inputs.startTimeZoneIdentifier
        inputs.endTimeZoneIdentifier =
            timeFacts.endZoneIdentifier ?? inputs.endTimeZoneIdentifier
        inputs.isAfterDark = timeFacts.isAfterDark
        inputs.hasFramePastMidnight = timeFacts.hasFramePastMidnight
        inputs.memberLocalYearMonths = timeFacts.memberLocalYearMonths
        let videos = kept.filter { $0.mediaType == .video }
        inputs.videoCount = videos.count
        inputs.longestVideoSeconds = videos.map(\.duration).max() ?? 0
        // NOT RE-DERIVED HERE, AND IT SHOULD BE — RECORDED, NOT FIXED.
        //
        // `tightestBurstCount` and `playedVideoSeconds` are pure functions of
        // the member list, exactly like `videoCount` on the line above, and
        // they are the only two such facts this function leaves alone. So a
        // nine-frame burst survives a trim down to three, and the writer reads
        // it against `assetCount` ("took a while to get it", "the same shot,
        // over and over") on a post that no longer holds the burst.
        //
        // It is left standing deliberately. MEASURED on the reference feed:
        // recomputing both here rewrites **69 of 175 headlines** — it changes
        // which BRANCH fires, and every branch change cascades through
        // the re-wording pass's avoid sets into posts that were never
        // trimmed (that pass is retired; the branch change is not). Both directions of the correction are real in that diff (a
        // four-frame December post gains the true "four frames inside three
        // minutes"; a four-frame May post loses a burst claim it could not
        // back) and the gate does not move either way — 337/222/559/24 with
        // and without. A caption change that large is his call and not a
        // side effect of a split fix.
        //
        // The LIFT direction is fixed, in `rederiveOccasionFactsForPart`,
        // because there the frame set changes by construction and the blast
        // radius is the thirty parts themselves.
        inputs.peopleCount = kept
            .compactMap { context.signals[$0.stableID]?.faceCount }
            .max() ?? 0
        // The two facts the people claim is now gated on. A trim can drop the
        // frame that held the big face, or promote a frame with nobody in it
        // to the front — and either one makes a group-photo line a claim
        // about a picture the post no longer opens on.
        inputs.largestFaceArea = kept
            .compactMap { context.signals[$0.stableID]?.faceRects }
            .flatMap { $0 }
            .map { $0.width * $0.height }
            .max() ?? 0
        inputs.leadFaceCount = kept.first
            .flatMap { context.signals[$0.stableID]?.faceCount } ?? 0
        inputs.favouriteCount = kept.filter(\.isFavorite).count
        inputs.spanSeconds = latest.creationDate
            .timeIntervalSince(earliest.creationDate)
        let years = Set(sorted.map {
            Calendar(identifier: .gregorian).component(.year, from: $0.creationDate)
        })
        inputs.anniversaryYears = years.count > 1
            ? (years.max() ?? 0) - (years.min() ?? 0)
            : nil
        // ONE OCCASION'S FACTS, ON A POST THAT IS NOW SEVERAL.
        //
        // This function is named for the trim, and every caller that GROWS a
        // post calls it too: the budget wall's fold apply, `absorbStranded-
        // Frames`, `absorbAcrossOccasions`. A weekday, a holiday and a venue
        // used to survive a growth onto a post that had since acquired a
        // second day. That is the caption lie the owner read on his own
        // phone: post #59, subhead "two photos, same year, same place, same
        // day", over a nine-frame, two-day, two-occasion post that had grown
        // after its sentence was written.
        //
        // A one-occasion claim over more than one occasion is a lie however
        // the post got there, so the test is the days the post covers NOW and
        // not how they arrived. A venue can outlive its day, and whether this
        // one does is asked of the frames at the end of this function.
        CaptionOccasionFacts.restate(&inputs)
        // The sign may have been trimmed off the post. Re-read the frames the
        // post ACTUALLY SHIPS: "Super Nintendo World" over a cut that no
        // longer contains the gate is the same class of lie the frame-count
        // re-derivation above exists to prevent, and a louder one.
        if inputs.placeWasRead || inputs.ownerNameInFrame {
            let reading = RecognizedTextGate.read(
                frames: kept.map { asset in
                    RecognizedTextGate.Frame(
                        lines: context.signals[asset.stableID]?
                            .recognizedText ?? [],
                        mayBeSpokenAbout: SavedContentProvenance
                            .mayDescribe(asset)
                    )
                },
                ownerNames: context.ownerNames
            )
            if inputs.placeWasRead {
                inputs.placeName = reading.placeName
                inputs.placeWasRead = reading.placeName != nil
            }
            inputs.ownerNameInFrame = reading.ownerNameInFrame
        }
        // …and so may the stadium. Its name was a claim about the frames that
        // stood in it, so the frames the post ships are asked again.
        context.placeNamer?.rename(&inputs, for: kept)
        restamp(&prepared, from: inputs)
    }

    /// THE WORDS FOLLOW THE FACTS, at every site that moves a frame.
    ///
    /// Three passes re-cut a post after its caption was written — the trim,
    /// the merge, the lifted part — and each used to re-run a whole writer to
    /// get its words back in line. They now all say the same short thing: the
    /// facts changed, so re-derive. Deterministic, free, and impossible to
    /// disagree with itself the way three copies of a resolve call could.
    private static func restamp(
        _ prepared: inout PreparedPost, from inputs: CaptionInputs
    ) {
        let caption = TimePlaceCaption.write(inputs: inputs)
        prepared.candidate.captionInputs = inputs
        prepared.spec.headline = caption.copy.headline
        prepared.spec.subhead = caption.copy.subhead
        prepared.spec.captionNamesNothing = caption.namesNothing
        prepared.spec.captionFamily = caption.copy.family
        // The facts on the spec must be the facts these words came from,
        // or a later re-caption reasons from a sheet nobody wrote against.
        prepared.spec.captionInputs = inputs
    }

    struct MonthMergeOutcome {
        var merged = 0
        var frames = 0
        var absorbedIndices: [Int] = []
    }

    struct StrandedAbsorptionOutcome {
        var frames = 0
        var posts = 0
        var refusedDupe = 0
        var refusedLookalike = 0
        var refusedCeiling = 0
        var refusedSameMoment = 0
        /// Frames refused because the rescue would have carried them across a
        /// kind boundary — see `KindPartitionLedger`.
        var refusedKindBoundary = 0
        /// Frames refused because a SIBLING TELLING of the same occasion is
        /// already showing that stretch of the clock — see the interleave
        /// guard below.
        var refusedInterleave = 0
    }

    /// Frames whose occasion the feed tells, and which ship nowhere.
    ///
    /// The single-use asset rule is the top refusal on a deep library, and its
    /// victims are structural rather than editorial: a tight burst wins the
    /// slot, and every other telling of that occasion then dies for sharing
    /// frames with it. The shrink pass at the top of the greedy loop re-cuts
    /// the survivors that CAN be re-cut, but a candidate that would fall below
    /// the shrunken-story floor is refused whole — and the frames it held that
    /// nothing else spent then ship nowhere at all, while the post that beat
    /// them sits on the page describing that same occasion.
    ///
    /// Measured on the reference roll before this pass existed: 51 vouched,
    /// unshipped frames sat on days the feed tells with `feed-asset-use-limit`
    /// as their ONLY recorded refusal, 37 of them hand-labelled `must`. One of
    /// them was the golden-hour frame of ten people at a picnic table, stranded
    /// out of the post headlined "rare full attendance, june".
    ///
    /// This is the reassignment half of that rule, and it answers the recorded
    /// lesson from every previous attempt here — *"a wall blocks a post and
    /// nothing takes the slot; a planner that REASSIGNS slots is the untested
    /// shape"*. It refuses nothing and mints nothing: no candidate is vetoed,
    /// no post is created, no slot changes hands, no score is recomputed. The
    /// stranded frames simply follow the slot that beat them, onto the page
    /// that already tells their occasion. Because it only ever ADDS to a post
    /// the ranker already admitted, it cannot take a covered moment dark —
    /// which is the property the month merge claimed and could not have on its
    /// own, since a repackaging pass that never grows a post cannot put back
    /// what an earlier stage stranded.
    ///
    /// Four guards, each reusing an instrument the codebase already owns:
    ///
    /// * **the host's own cluster.** A frame joins only the post that tells
    ///   the cluster the frame belongs to, and only if the cluster still
    ///   counts it selectable (`!isDemoted`). That is the same set
    ///   `M2Pipeline` requires of a retained post's media, so an absorbed
    ///   frame cannot make the post it joined get dropped and rebuilt on the
    ///   next incremental pass — the reader would watch it move.
    /// * **not a duplicate of the page it joins** (`greedyDupeDistanceCap`,
    ///   the measured dupe scale). Closer than that and the frame is the same
    ///   photograph the post already shows: padding, not content.
    /// * **not a lookalike of anything the feed shipped near it in time**
    ///   (`dedupeDistance` inside `crossPostLookalikeWindow`). The shrink pass
    ///   spends those deliberately, and absorption must not undo the repair.
    /// * **the archetype's own frame ceiling.** A post may not grow past the
    ///   size generation would have drawn it at.
    ///
    /// `heroShot` is never a host. `PostLayout.single` pages only the first
    /// frame, so a frame added to a hero would count as delivered and never be
    /// drawn — the one outcome worse than leaving it out.
    private static func absorbStrandedFrames(
        selected: [Int],
        prepared: inout [PreparedPost],
        assetsByID: [String: AssetRecord],
        clustersByID: [String: ClusterCandidate],
        partitions: KindPartitionLedger,
        context: RankingContext
    ) -> StrandedAbsorptionOutcome {
        var outcome = StrandedAbsorptionOutcome()
        guard !RuleSwitches.isDisabled("rank.absorbStranded") else { return outcome }

        // The crop and trim some prepared post already resolved for each frame.
        var offeredCrops: [String: NormalizedRect] = [:]
        var offeredTrims: [String: VideoTrim] = [:]
        for item in prepared {
            for id in item.spec.orderedAssetIDs {
                if offeredCrops[id] == nil, let rect = item.spec.cropRects[id] {
                    offeredCrops[id] = rect
                }
                if offeredTrims[id] == nil, let trim = item.spec.videoTrims[id] {
                    offeredTrims[id] = trim
                }
            }
        }
        var shipped: Set<String> = []
        for index in selected { shipped.formUnion(prepared[index].spec.orderedAssetIDs) }
        for post in context.feedState.queue { shipped.formUnion(post.orderedAssetIDs) }

        func dayKey(_ asset: AssetRecord) -> String {
            let zone = ReplayMath.timeZone(for: asset, fallback: context.deviceTimeZone)
            let parts = ReplayMath.localComponents(
                asset.creationDate, timeZone: zone, components: [.year, .month, .day]
            )
            return String(
                format: "%04d-%02d-%02d",
                parts.year ?? 0, parts.month ?? 0, parts.day ?? 0
            )
        }
        var shippedVectorsByDay: [String: [(vector: [Double], time: Date)]] = [:]
        func recordShipped(_ ids: [String]) {
            for id in ids {
                guard let vector = context.signals[id]?.featureVector,
                      vector.count >= 16,
                      let asset = assetsByID[id] else { continue }
                shippedVectorsByDay[dayKey(asset), default: []]
                    .append((vector, asset.creationDate))
            }
        }
        for post in context.feedState.queue { recordShipped(post.orderedAssetIDs) }
        for index in selected { recordShipped(prepared[index].spec.orderedAssetIDs) }
        var up = SameShot.Shown(shipped, in: context.sameShot)

        let dupeBar = max(0, context.configuration.greedyDupeDistanceCap)
        let lookalikeBar = context.configuration.dedupeDistance
        let lookalikeWindow = context.configuration.crossPostLookalikeWindow
        let lookalikeSpending = !EnvironmentFlags.noLookalike
        // THE SPANS OF EVERY OTHER TELLING OF THE SAME OCCASION, keyed by the
        // post they belong to, so the interleave guard below is a lookup and
        // not a search. Built once: the selection is closed by the time this
        // pass runs, so no span here can move under it.
        var siblingSpans: [Int: [ClosedRange<Date>]] = [:]
        if !RuleSwitches.isDisabled("rank.tellingsDoNotInterleave") {
            var spansByFamily: [String: [(index: Int, span: ClosedRange<Date>)]] = [:]
            for index in selected {
                let dates = prepared[index].spec.orderedAssetIDs
                    .compactMap { assetsByID[$0]?.creationDate }
                guard let low = dates.min(), let high = dates.max() else { continue }
                let family = RankingPolicy.occasionHistoryKey(
                    prepared[index].spec.provenance.clusterID
                )
                spansByFamily[family, default: []].append((index, low...high))
            }
            for (_, entries) in spansByFamily where entries.count > 1 {
                for entry in entries {
                    siblingSpans[entry.index] = entries
                        .filter { $0.index != entry.index }
                        .map(\.span)
                }
            }
        }
        // Admission is not "a candidate offered this frame" but "the pipeline
        // has already resolved how to DRAW it". A still needs nothing: crops
        // are carried on the spec and never applied by any display path. A
        // clip needs its trim, and a trim only exists where a candidate drew
        // one — absorbing an untrimmed clip would also make it invisible to
        // `PostLayout.available`'s video count and could tile a moving frame
        // into a mosaic built for stills.

        for index in selected {
            let candidate = prepared[index].candidate
            // A merged month telling is no longer a telling of its base's
            // cluster, and says so in its provenance. Growing it back toward
            // that one cluster would be this pass overruling the merge.
            guard prepared[index].spec.provenance.clusterID == candidate.clusterID,
                  prepared[index].spec.archetype != .heroShot,
                  let cluster = clustersByID[candidate.clusterID]
            else { continue }
            let ceiling = archetypeFrameCeiling(
                prepared[index].spec.archetype,
                configuration: context.configuration
            )
            var members = prepared[index].spec.orderedAssetIDs
            guard members.count < ceiling else { continue }
            let selectable = Set(
                cluster.assetCohesion.filter { !$0.isDemoted }.map(\.assetID)
            )
            // Chronological, so a post that meets its ceiling keeps the front
            // of its occasion rather than an arbitrary slice of stable IDs.
            let strays = cluster.assetIDs
                .filter { !shipped.contains($0) && selectable.contains($0) }
                .compactMap { assetsByID[$0] }
                .filter { $0.mediaType != .video || offeredTrims[$0.stableID] != nil }
                .sorted {
                    $0.creationDate == $1.creationDate
                        ? $0.stableID < $1.stableID
                        : $0.creationDate < $1.creationDate
                }
            // The page as (when, what), not just what. The dupe bar below is a
            // distance and nothing else, which is why this pass could hand a
            // post the very frames generation had just capped off it: five
            // frames of a child with an iPad, shot inside thirteen seconds,
            // sit 0.34-0.47 apart and every one of them clears a 0.30 bar.
            // Measured on the reference feed, absorption was the DOMINANT
            // source of the repeat — that post ships three frames when this
            // pass is switched off and six when it is on.
            var page = members.compactMap { id -> (Date, [Double])? in
                guard let asset = assetsByID[id],
                      let vector = context.signals[id]?.featureVector
                else { return nil }
                return (asset.creationDate, vector)
            }
            var added: [String] = []
            // The video cap holds through absorption too: generation caps a
            // post at `maximumVideosPerPost` and this pass reopened it —
            // the thirteen-page all-video slogs in the measured feed each
            // took their extra clips through this door.
            let videoCap = max(1, context.configuration.maximumVideosPerPost)
            var videosOnPost = members.compactMap { assetsByID[$0] }
                .filter { $0.mediaType == .video }.count
            for asset in strays {
                guard members.count + added.count < ceiling else {
                    outcome.refusedCeiling += 1
                    break
                }
                // KIND SIBLINGS ARE MOVE-ATOMIC. A frame minted into one kind
                // of a partition may not be rescued INTO another kind of the
                // same occasion: that is not a rescue, it is the partition
                // being rebuilt by a pass that cannot see it.
                if partitions.crossesAKindBoundary(
                    assetID: asset.stableID, host: index, prepared: prepared
                ) {
                    outcome.refusedKindBoundary += 1
                    continue
                }
                // AND NEITHER DO CHAPTERS INTERLEAVE (wave G, G5). A chapter
                // is a partition of one occasion by the CLOCK, and the same
                // argument the kind guard makes applies to it: a frame that
                // falls inside a sibling telling's stretch of the evening
                // belongs to that telling's beat, and moving it here rebuilds
                // the cut from a pass that cannot see the seams.
                //
                // Measured on his live queue: the concert's `story-ch1` post
                // opened at 02:36 while `story-ch0` was still running to
                // 02:43, because one frame of a 02:36 triple walked in
                // through this door. Two posts of one night, seven minutes
                // inside each other, is exactly the "nothing interleaves"
                // complaint.
                if (siblingSpans[index] ?? []).contains(where: {
                    $0.contains(asset.creationDate)
                }) {
                    outcome.refusedInterleave += 1
                    continue
                }
                if asset.mediaType == .video, videosOnPost >= videoCap {
                    outcome.refusedCeiling += 1
                    continue
                }
                guard let vector = context.signals[asset.stableID]?.featureVector,
                      vector.count >= 16
                else { continue }
                if page.contains(where: {
                    (ReplayMath.vectorDistance(vector, $0.1) ?? .infinity) < dupeBar
                }) {
                    outcome.refusedDupe += 1
                    continue
                }
                // A frame is not "content the page is missing" when the feed
                // already shows that shot — on this page or on any other. It
                // was asked of this page only, and a retake left out of one
                // post walked into the next.
                if up.shows(asset.stableID) {
                    outcome.refusedSameMoment += 1
                    continue
                }
                // THE SITTING IS FULL. `capRapidSequences` caps a chain at
                // the scene cap during generation, and absorption reopened
                // it: ten trampoline-park frames shot inside twenty-six
                // seconds walked in here because every pair sits past the
                // 0.45 same-moment distance — varied pixels, one beat of the
                // clock. When the page already holds the scene cap's worth
                // of frames from one sitting, a further stray from that
                // sitting adds a swipe, not content.
                if !RuleSwitches.isDisabled("gen.momentSlots"),
                   page.filter({
                       abs($0.0.timeIntervalSince(asset.creationDate)) <= 180
                   }).count >= max(
                       2, context.configuration.maximumFramesPerSceneGroup
                   ) {
                    outcome.refusedSameMoment += 1
                    continue
                }
                if lookalikeSpending,
                   (shippedVectorsByDay[dayKey(asset)] ?? []).contains(where: { entry in
                       abs(entry.time.timeIntervalSince(asset.creationDate)) <= lookalikeWindow
                           && (ReplayMath.vectorDistance(vector, entry.vector) ?? .infinity)
                               < lookalikeBar
                   }) {
                    outcome.refusedLookalike += 1
                    continue
                }
                added.append(asset.stableID)
                up.insert(asset.stableID)
                page.append((asset.creationDate, vector))
                if asset.mediaType == .video { videosOnPost += 1 }
            }
            guard !added.isEmpty else { continue }
            members.append(contentsOf: added)
            let assets = members.compactMap { assetsByID[$0] }
            guard assets.count == members.count else { continue }
            var order = assets.sorted {
                $0.creationDate == $1.creationDate
                    ? $0.stableID < $1.stableID
                    : $0.creationDate < $1.creationDate
            }.map(\.stableID)
            // The photograph the post arrives on is not this pass's decision.
            // Chronology is the right order for the page — the merge sorts the
            // same way — but an absorbed frame that happens to be the earliest
            // would otherwise take the cover, and cover choice is a question
            // that was BUILT AND KILLED tonight ("distinctness is a property
            // of the frame SET, not the frame ORDER"). A repair pass re-opens
            // no settled question: the cover stays the frame the ranker
            // already arrived on, and the rest of the page runs in time.
            if let cover = members.first, let at = order.firstIndex(of: cover) {
                order.remove(at: at)
                order.insert(cover, at: 0)
            }
            prepared[index].spec.orderedAssetIDs = order
            for id in added {
                if let rect = offeredCrops[id] { prepared[index].spec.cropRects[id] = rect }
                if let trim = offeredTrims[id] { prepared[index].spec.videoTrims[id] = trim }
            }
            shipped.formUnion(added)
            recordShipped(added)
            // The same refresh the shrink pass runs, in the other direction: a
            // post that gained a frame is a post whose count, endpoints, clip
            // tally and people count are all stale. It is why the picnic-table
            // frame returning also returns the headline it was named in.
            refreshCaptionAfterTrim(
                &prepared[index],
                assetsByID: assetsByID,
                context: context
            )
            outcome.frames += added.count
            outcome.posts += 1
        }
        return outcome
    }

    struct KindPartitionOutcome {
        /// Partition groups the feed held at least one kind of.
        var groupsInFeed = 0
        /// Groups that shipped their partition COMPLETE — nothing to do.
        var whole = 0
        /// Groups whose survivors were handed back to the parent telling.
        var resolvedToParent = 0
        /// Kind posts the resolve moved out of the feed.
        var kindsWithdrawn = 0
        /// Prepared indices of those posts, for the rejection ledger.
        var withdrawnIndices: [Int] = []
        /// Parent tellings this pass put INTO the feed, so the caller can put
        /// them past the publication verdict they arrived too late for.
        var insertedIndices: [Int] = []
        /// Frames the parent telling carried in their place.
        var parentFrames = 0
        /// Resolves CANCELLED because the parent had nothing left to say once
        /// the frames the feed shows elsewhere were taken out of it. The half
        /// stands: a partial partition is a smaller defect than a memory.
        var cancelledForCoverage = 0
        /// Groups resolved to a parent that is not in this pass at all,
        /// because it is already standing in the RETAINED QUEUE. The halves
        /// are withdrawn and nothing is inserted: the telling the reader
        /// keeps is the one they already have.
        var parentRetained = 0
        /// Groups with no parent anywhere — generation never minted one (the
        /// contract was off when the candidates were built) or it was refused
        /// on the way here — and which are therefore left alone.
        var parentUnminted = 0
    }

    /// WHOLE OR PARENT, ENFORCED WHERE SURVIVAL IS VISIBLE.
    ///
    /// The selection hold (`heldBehindItsKinds`) settles the easy half: a
    /// parent may not take a slot while one of its kinds can still have it, so
    /// an occasion whose partition ships is told by the partition, and an
    /// occasion whose partition cannot ship at all is told by the parent, on
    /// its own score, through every wall. What neither the hold nor the
    /// ranker's asset-use limits can see is the middle: kinds that won slots
    /// and were then dropped, folded or merged away by the repair family
    /// downstream, leaving the reader HALF a partition — six of nine kind
    /// occasions on the owner's roll.
    ///
    /// So this runs after everything that can delete or re-cut a post, and
    /// says the law once: per partition group the feed ships the complete
    /// partition XOR the parent. A group missing any of its kinds hands its
    /// surviving kinds' slot back to the parent — a MOVE, in the wall's own
    /// posture ("a drop here is a MOVE, never a delete"): the parent carries
    /// the same occasion and lands in the earliest survivor's slot.
    ///
    /// The parent is trimmed to the frames the feed does not already show
    /// elsewhere, exactly as the greedy loop's shrink would, because the dead
    /// kinds' frames may since have been absorbed into other posts. If that
    /// trim leaves it unable to stand, the resolve is CANCELLED and the half
    /// stands — the same direction as `cancelledForCoverage` in the fold: a
    /// tidier contract is not worth a memory.
    private static func resolveKindPartitions(
        partitions: KindPartitionLedger,
        selected: inout [Int],
        prepared: inout [PreparedPost],
        assetsByID: [String: AssetRecord],
        context: RankingContext
    ) -> KindPartitionOutcome {
        var outcome = KindPartitionOutcome()
        guard !partitions.isEmpty else { return outcome }
        let floor = max(2, context.configuration.minimumShrunkenStoryAssets)
        var positionOf: [Int: Int] = [:]
        for (position, index) in selected.enumerated() { positionOf[index] = position }

        for group in partitions.kindsByGroup.keys.sorted() {
            let kinds = partitions.kindsByGroup[group] ?? []
            let survivors = kinds.filter { positionOf[$0] != nil }
            guard !survivors.isEmpty else { continue }
            outcome.groupsInFeed += 1
            // A kind holding a sibling's frame is a half too, whatever the
            // count says: the partition the reader meets is not the one the
            // pool discovered. Every mover has a boundary guard now, so this
            // is the invariant restated rather than a live path — and an
            // invariant nobody checks is a comment.
            let scrambled = survivors.contains { index in
                prepared[index].spec.orderedAssetIDs.contains {
                    partitions.crossesAKindBoundary(
                        assetID: $0, host: index, prepared: prepared
                    )
                }
            }
            guard survivors.count < kinds.count || scrambled else {
                outcome.whole += 1
                continue
            }
            // THE PARENT MAY ALREADY BE STANDING WHERE THIS PASS CANNOT INSERT
            // IT. Two shapes, one answer.
            //
            // It occupies a slot in this pass's own selection: the XOR having
            // gone wrong upstream rather than a resolve to make. The asset-use
            // limits make that unreachable in practice — a parent and its
            // kinds are the same frames — which is exactly why it must not be
            // assumed away here, where the cost of assuming would be one post
            // twice.
            //
            // Or it is in the RETAINED QUEUE, and was therefore subtracted
            // from the candidate list before ranking ever saw it, so
            // `parentByGroup` is silent about a parent the reader is already
            // holding (`retainedParentGroups`). That silence used to read as
            // "generation minted no parent" and left the half standing beside
            // the whole telling of its own occasion, ten slots down.
            //
            // Either way the occasion is already told, so the resolve is the
            // withdraw WITHOUT the insert: the halves come out, and nothing
            // moves above the reader.
            let parentInQueue = partitions.retainedParentGroups.contains(group)
            let parentIndex = partitions.parentByGroup[group]
            let parentHoldsASlot = parentIndex.map { positionOf[$0] != nil } ?? false
            if parentInQueue || parentHoldsASlot {
                let withdrawn = Set(survivors)
                selected = selected.filter { !withdrawn.contains($0) }
                positionOf = [:]
                for (position, index) in selected.enumerated() {
                    positionOf[index] = position
                }
                outcome.resolvedToParent += 1
                outcome.kindsWithdrawn += survivors.count
                outcome.withdrawnIndices.append(contentsOf: survivors)
                if parentInQueue { outcome.parentRetained += 1 }
                continue
            }
            guard let parent = parentIndex else {
                outcome.parentUnminted += 1
                continue
            }
            // What the rest of the feed shows, so the parent does not arrive
            // holding a frame another post already carries.
            var shownElsewhere: Set<String> = []
            for post in context.feedState.queue {
                shownElsewhere.formUnion(post.orderedAssetIDs)
            }
            for index in selected where !survivors.contains(index) {
                shownElsewhere.formUnion(prepared[index].spec.orderedAssetIDs)
            }
            let kept = prepared[parent].spec.orderedAssetIDs.filter {
                !shownElsewhere.contains($0)
            }
            guard kept.count >= floor else {
                outcome.cancelledForCoverage += 1
                continue
            }
            let slot = survivors.compactMap { positionOf[$0] }.min() ?? selected.count
            if kept.count != prepared[parent].spec.orderedAssetIDs.count {
                prepared[parent].spec.orderedAssetIDs = kept
                prepared[parent].spec.cropRects = prepared[parent].spec.cropRects
                    .filter { kept.contains($0.key) }
                prepared[parent].spec.videoTrims = prepared[parent].spec.videoTrims
                    .filter { kept.contains($0.key) }
                refreshCaptionAfterTrim(
                    &prepared[parent], assetsByID: assetsByID, context: context
                )
            }
            let withdrawn = Set(survivors)
            selected = selected.filter { !withdrawn.contains($0) }
            selected.insert(parent, at: min(slot, selected.count))
            positionOf = [:]
            for (position, index) in selected.enumerated() { positionOf[index] = position }
            outcome.resolvedToParent += 1
            outcome.kindsWithdrawn += survivors.count
            outcome.withdrawnIndices.append(contentsOf: survivors)
            outcome.insertedIndices.append(parent)
            outcome.parentFrames += kept.count
        }
        return outcome
    }

    /// THE COVERAGE-GUARANTEED VEHICLE, for the class the pass above cannot
    /// reach: **an occasion the feed tells NOWHERE.**
    ///
    /// `absorbStrandedFrames` rescues a frame by giving it to the post that
    /// tells its own cluster. When the wall refused, merged or folded away the
    /// only telling that cluster had, there is no such post — the frame is not
    /// blocked by anything, it simply has no vehicle, and nothing in the
    /// pipeline notices. Measured on the reference roll: 20 must clusters and
    /// 46 nice clusters hold a frame at fate `available`, and the run lost a
    /// must cluster outright that way (`2026-06-26`: one of its two labelled
    /// moments ships inside the June bag and the other ships nowhere).
    ///
    /// THE CLASS, NOT THE INSTANCE. The rule is not about that date. It is:
    /// *an available frame that is not a near-duplicate of any shipped frame,
    /// whose day the feed already carries somewhere, joins what carries it.*
    /// "Not a near-duplicate" is `spentByLookalike` INVERTED — the identical
    /// predicate, window and bar the greedy loop uses to decide a frame is
    /// already on screen, so the two passes cannot drift apart on what "the
    /// same moment" means.
    ///
    /// THE HOST IS ALWAYS AN AGGREGATE, and that is a safety property, not a
    /// preference. `M2Pipeline` drops and rebuilds any retained post holding a
    /// frame outside its own cluster's selectable set (`M2Pipeline.swift:440`)
    /// — on the phone the reader would watch the post move. A month bag or a
    /// quarter residue has no cluster of its own in that table and is already
    /// outside the check, so growing one costs no stability that the bag did
    /// not already lack. Growing a real occasion's post with a foreign frame
    /// would, which is why this pass will not do it and why the third rung of
    /// the ladder — minting a lone post — is left to the generator that can
    /// caption it.
    ///
    /// The frames offered are only those some prepared candidate already built
    /// a page out of: they have passed every wall, they have a resolved crop
    /// or trim, and they anchor a page under generation's own test
    /// (`pageAnchorVerdict`). Every one of the four guards the pass above
    /// carries is carried here unchanged.
    private static func absorbAcrossOccasions(
        selected: [Int],
        prepared: inout [PreparedPost],
        assetsByID: [String: AssetRecord],
        clustersByID: [String: ClusterCandidate],
        partitions: KindPartitionLedger,
        context: RankingContext
    ) -> StrandedAbsorptionOutcome {
        var outcome = StrandedAbsorptionOutcome()
        guard !RuleSwitches.isDisabled("rank.absorbAcrossOccasions") else {
            return outcome
        }

        func dayKey(_ asset: AssetRecord) -> String {
            let zone = ReplayMath.timeZone(for: asset, fallback: context.deviceTimeZone)
            let parts = ReplayMath.localComponents(
                asset.creationDate, timeZone: zone, components: [.year, .month, .day]
            )
            return String(
                format: "%04d-%02d-%02d",
                parts.year ?? 0, parts.month ?? 0, parts.day ?? 0
            )
        }

        var shipped: Set<String> = []
        for index in selected { shipped.formUnion(prepared[index].spec.orderedAssetIDs) }
        for post in context.feedState.queue { shipped.formUnion(post.orderedAssetIDs) }
        var shippedVectorsByDay: [String: [(vector: [Double], time: Date)]] = [:]
        func recordShipped(_ ids: [String]) {
            for id in ids {
                guard let vector = context.signals[id]?.featureVector,
                      vector.count >= 16,
                      let asset = assetsByID[id] else { continue }
                shippedVectorsByDay[dayKey(asset), default: []]
                    .append((vector, asset.creationDate))
            }
        }
        for post in context.feedState.queue { recordShipped(post.orderedAssetIDs) }
        for index in selected { recordShipped(prepared[index].spec.orderedAssetIDs) }
        var up = SameShot.Shown(shipped, in: context.sameShot)

        // Everything some candidate resolved a page for, minus what shipped.
        var offeredCrops: [String: NormalizedRect] = [:]
        var offeredTrims: [String: VideoTrim] = [:]
        var offered: [String] = []
        var seen: Set<String> = []
        for item in prepared {
            for id in item.spec.orderedAssetIDs {
                if let rect = item.spec.cropRects[id], offeredCrops[id] == nil {
                    offeredCrops[id] = rect
                }
                if let trim = item.spec.videoTrims[id], offeredTrims[id] == nil {
                    offeredTrims[id] = trim
                }
                if !shipped.contains(id), seen.insert(id).inserted { offered.append(id) }
            }
        }
        guard !offered.isEmpty else { return outcome }

        let lookalikeBar = context.configuration.dedupeDistance
        let lookalikeWindow = context.configuration.crossPostLookalikeWindow
        let dupeBar = max(0, context.configuration.greedyDupeDistanceCap)

        /// `spentByLookalike`, inverted: does the feed already show this
        /// moment? Same day, same window, same bar — or the same shot.
        func unspent(_ asset: AssetRecord, _ vector: [Double]) -> Bool {
            !up.shows(asset.stableID) && !(shippedVectorsByDay[dayKey(asset)] ?? []).contains { entry in
                abs(entry.time.timeIntervalSince(asset.creationDate)) <= lookalikeWindow
                    && (ReplayMath.vectorDistance(vector, entry.vector) ?? .infinity)
                        < lookalikeBar
            }
        }

        var strays: [AssetRecord] = []
        for id in offered {
            guard let asset = assetsByID[id],
                  let signal = context.signals[id]
            else { continue }
            let vector = signal.featureVector
            guard vector.count >= 16 else { continue }
            guard asset.mediaType != .video || offeredTrims[id] != nil else { continue }
            guard PostCandidateGenerator.pageAnchorVerdict(
                asset: asset, signal: signal, configuration: context.configuration,
                worth: context.worthByID[id]
            ).eligible else { continue }
            guard unspent(asset, vector) else { continue }
            strays.append(asset)
        }
        guard !strays.isEmpty else { return outcome }
        strays.sort {
            $0.creationDate == $1.creationDate
                ? $0.stableID < $1.stableID
                : $0.creationDate < $1.creationDate
        }

        // The aggregate hosts, by the day each of them already carries. Only
        // posts with no cluster of their own — see the stability note above.
        var hostsByDay: [String: [Int]] = [:]
        for position in selected.indices {
            let index = selected[position]
            let spec = prepared[index].spec
            guard spec.archetype != .heroShot,
                  clustersByID[spec.provenance.clusterID] == nil else { continue }
            var days: Set<String> = []
            for id in spec.orderedAssetIDs {
                if let asset = assetsByID[id] { days.insert(dayKey(asset)) }
            }
            for day in days { hostsByDay[day, default: []].append(index) }
        }
        guard !hostsByDay.isEmpty else { return outcome }

        var grew: Set<Int> = []
        for stray in strays {
            guard let vector = context.signals[stray.stableID]?.featureVector,
                  vector.count >= 16 else { continue }
            // Re-checked per frame: an earlier absorption in this same pass may
            // have put this moment on the page already.
            guard unspent(stray, vector) else {
                outcome.refusedLookalike += 1
                continue
            }
            let day = dayKey(stray)
            guard let hosts = hostsByDay[day] else { continue }
            for index in hosts {
                // A KIND IS AN ELIGIBLE HOST HERE — its cluster is synthetic
                // and so absent from `clustersByID`, which is exactly the test
                // that admits aggregates — and it may still not take a frame
                // belonging to its own sibling.
                if partitions.crossesAKindBoundary(
                    assetID: stray.stableID, host: index, prepared: prepared
                ) {
                    outcome.refusedKindBoundary += 1
                    continue
                }
                let ceiling = archetypeFrameCeiling(
                    prepared[index].spec.archetype,
                    configuration: context.configuration
                )
                var members = prepared[index].spec.orderedAssetIDs
                guard members.count < ceiling else {
                    outcome.refusedCeiling += 1
                    continue
                }
                // The video cap holds here too — the orphan door is the
                // same door the strays used.
                if stray.mediaType == .video,
                   members.compactMap({ assetsByID[$0] })
                       .filter({ $0.mediaType == .video }).count
                       >= max(1, context.configuration.maximumVideosPerPost) {
                    outcome.refusedCeiling += 1
                    continue
                }
                let page = members.compactMap { id -> (Date, [Double])? in
                    guard let asset = assetsByID[id],
                          let other = context.signals[id]?.featureVector,
                          !other.isEmpty
                    else { return nil }
                    return (asset.creationDate, other)
                }
                if page.contains(where: {
                    (ReplayMath.vectorDistance(vector, $0.1) ?? .infinity) < dupeBar
                }) {
                    outcome.refusedDupe += 1
                    continue
                }
                // The sitting-is-full guard, exactly as in absorption above.
                if !RuleSwitches.isDisabled("gen.momentSlots"),
                   page.filter({
                       abs($0.0.timeIntervalSince(stray.creationDate)) <= 180
                   }).count >= max(
                       2, context.configuration.maximumFramesPerSceneGroup
                   ) {
                    outcome.refusedSameMoment += 1
                    continue
                }
                members.append(stray.stableID)
                let assets = members.compactMap { assetsByID[$0] }
                guard assets.count == members.count else { continue }
                var order = assets.sorted {
                    $0.creationDate == $1.creationDate
                        ? $0.stableID < $1.stableID
                        : $0.creationDate < $1.creationDate
                }.map(\.stableID)
                // The cover is not this pass's decision, exactly as above.
                if let cover = prepared[index].spec.orderedAssetIDs.first,
                   let at = order.firstIndex(of: cover) {
                    order.remove(at: at)
                    order.insert(cover, at: 0)
                }
                prepared[index].spec.orderedAssetIDs = order
                if let rect = offeredCrops[stray.stableID] {
                    prepared[index].spec.cropRects[stray.stableID] = rect
                }
                if let trim = offeredTrims[stray.stableID] {
                    prepared[index].spec.videoTrims[stray.stableID] = trim
                }
                shipped.insert(stray.stableID)
                up.insert(stray.stableID)
                recordShipped([stray.stableID])
                refreshCaptionAfterTrim(
                    &prepared[index],
                    assetsByID: assetsByID,
                    context: context
                )
                outcome.frames += 1
                grew.insert(index)
                break
            }
        }
        outcome.posts = grew.count
        return outcome
    }

    /// The largest a post of this archetype is ever drawn at generation.
    private static func archetypeFrameCeiling(
        _ archetype: PostArchetype,
        configuration: TuningConfiguration
    ) -> Int {
        switch archetype {
        case .heroShot: return 1
        case .thenAndNow: return 2
        case .tripRecap, .seasonRecap: return 12
        case .montage: return max(4, configuration.montageMaximumFrames)
        case .photoDump: return max(4, configuration.photoDumpMaximumFrames)
        }
    }

    /// Tell a month once and fully instead of four times thinly.
    ///
    /// The feed decays: measured on the reference roll, 6.2 frames a post in
    /// the opening block against 1.5 in the last, and 159 of 254 posts too
    /// small to be a page. Two hand pixel-audits called the back half a
    /// leftovers shelf — the same months re-told under bare-date captions,
    /// served one photograph at a time. The material is NOT filler: the last
    /// fifty posts carry memories nothing else in the feed reaches, so
    /// shortening the tail is wrong. What is wrong is the packaging.
    ///
    /// This is a PLANNER pass, and deliberately not a wall. The recorded
    /// lesson from every previous attempt at this problem — three
    /// partition constraints at −31 to −52 clusters, a windowed re-cut at
    /// −16, a leftover-pool fallback at +32 padding — is that "a wall blocks
    /// a post and nothing takes the slot", and that offering more candidates
    /// without rank-side demand buys retellings rather than coverage. So this
    /// runs AFTER the greedy loop has finished arbitrating, and it neither
    /// refuses a post nor mints one: it takes posts the ranker already
    /// admitted and re-packages them. Every frame that shipped before this
    /// pass still ships after it, which is why the change is coverage-neutral
    /// by construction rather than by measurement.
    ///
    /// The rule is stated in vocabulary the codebase already owns rather than
    /// in numbers fitted to one library. A post whose own page plan never puts
    /// two frames on one page is one the feed cannot draw as a page.
    /// A RUN of those is the feed having run out of things to say — and the
    /// run length is three for exactly the reason the hero-adjacency wall in
    /// `hardConstraintReasons` is a run of three and not a pair: "a pair of
    /// strong single frames reads fine (magazines do it deliberately)", and
    /// only an unbroken run reads as giving up. Isolated single frames in the
    /// opening are therefore left alone; they are punctuation, not leftovers.
    /// Inside such a run, a month holding two or more posts that together
    /// WOULD make a page is told once. That is the "March, loose ends" post
    /// people make by hand, and `fillLeftoverFrames` already builds exactly it
    /// — but only ever from frames no candidate offered, so the ranked singles
    /// that actually populate the tail never reached it. This closes that
    /// asymmetry at the only stage that knows which posts landed there.
    struct BudgetWallOutcome {
        var occasionComponents = 0
        /// Re-tellings the occasion detector proposed to fold away.
        var occasionProposed = 0
        /// Over-budget subject opens the subject detector proposed to fold.
        var subjectProposed = 0
        /// Proposals refused because a memory inside them had nowhere to go.
        var cancelledForCoverage = 0
        var foldedFrames = 0
        var coverageFolds = 0
        var refusedFold = 0
        var droppedIndices: [Int] = []
        /// Surviving posts that swallowed a foreign cluster's frames and must
        /// be renamed — AFTER stranded absorption, never before.
        var renamedIndices: [Int] = []
        /// Over-budget subject opens fixed for free, by turning the post
        /// around onto a frame that is not the subject.
        var reopened = 0
        /// Aggregate posts (subject catalogues, month bags, quarter residue)
        /// refused the right to CLAIM an occasion, because their frames span
        /// more calendar than any one occasion does.
        var aggregatesWithoutClaims = 0
        /// Folds refused because the target shared neither the dropped post's
        /// occasion nor its subject — a burial, whatever the coverage says.
        var cancelledForBurial = 0
        /// Folds refused because a frame inside them would have crossed a kind
        /// boundary — see `KindPartitionLedger`.
        var cancelledForKindBoundary = 0
        /// Folds re-aimed at an honest target instead of the detector's first
        /// pick.
        var retargeted = 0
    }

    /// ONE budget law, TWO detectors: the feed owes a narrative key slots in
    /// proportion to its NOVELTY, not to how much of it was captured.
    ///
    /// Measured on the reference feed before this pass existed: **57 of 200
    /// slots re-told an occasion the feed had already told** (union-find over
    /// shared capture-event IDs — one component told eight times, one seven,
    /// two five), and **46 of 200 opened on the same animal**, at a median gap
    /// of four slots. Those are not two defects. They are one: a key whose
    /// volume bought it slots, with *spacing* asked to hide the surplus, which
    /// is arithmetically impossible — 46 subject openers at a twelve-slot bar
    /// need 552 slots and the feed has 200. The keys differ only in timescale
    /// (hours-to-days vs months-to-years), so they get two detectors and share
    /// everything else.
    ///
    /// **The fold is load-bearing and is not a nicety.** The same budget
    /// without it — drop the overflow tellings, keep the rest — was built and
    /// measured first: **must coverage 92% → 72%, overall 87% → 64%**, because
    /// ~220 frames inside the dropped tellings were the last shipped copy of
    /// something the roll's hand labels call a memory. Any knob-only version
    /// of this idea (`maximumOccasionTellings` → 1, `maximumClusterTellings`
    /// → 2) is that same experiment in disguise and will silently trade the
    /// floors for the scroll. So a drop here is a MOVE, never a delete:
    ///
    /// 1. every frame of a dropped telling that nothing else surviving shows
    ///    is force-folded into the telling that beat it,
    /// 2. then its best distinct frames fill up to the fold ceiling under the
    ///    same clock and dupe rules absorption uses,
    /// 3. and **if a frame that must move cannot be placed anywhere, the drop
    ///    is cancelled** — the post stays. The floors are protected by the
    ///    type of the operation, not by a measurement that happened to hold.
    ///
    /// Fold targets resolve through drop CHAINS: a telling kept by the
    /// occasion pass may be dropped by the subject pass afterwards, and the
    /// first version of this leaked fourteen clusters into posts that were
    /// themselves about to vanish.
    ///
    /// Runs after the month merge (which deletes posts, so a wall in front of
    /// it would be walling a feed the reader never gets) and before stranded
    /// absorption (which then re-fills the survivors from their own clusters).
    private static func budgetWall(
        selected: inout [Int],
        prepared: inout [PreparedPost],
        assetsByID: [String: AssetRecord],
        subjectStamps: [String: SubjectStamp],
        partitions: KindPartitionLedger,
        pageLaw: PageLaw,
        context: RankingContext
    ) -> BudgetWallOutcome {
        var outcome = BudgetWallOutcome()
        guard !RuleSwitches.isDisabled("rank.budgetWall") else { return outcome }
        let wallTrace = ProcessInfo.processInfo.environment["REPLAY_TRACE_WALL"] != nil
        /// Which detector asked for each drop — carried into the trace so a
        /// bad fold can be attributed without re-deriving the whole pass.
        var foldReason: [Int: String] = [:]
        let tellingCap = max(1, context.configuration.occasionDayDisjointTellings)
        let openBudget = max(0, context.configuration.subjectOpenBudget)
        let catalogueBudget = max(0, context.configuration.subjectCatalogueBudget)
        guard selected.count > 2 else { return outcome }

        func dayKey(_ asset: AssetRecord) -> String {
            let zone = ReplayMath.timeZone(for: asset, fallback: context.deviceTimeZone)
            let parts = ReplayMath.localComponents(
                asset.creationDate, timeZone: zone, components: [.year, .month, .day]
            )
            return String(
                format: "%04d-%02d-%02d",
                parts.year ?? 0, parts.month ?? 0, parts.day ?? 0
            )
        }
        func days(_ position: Int) -> Set<String> {
            Set(
                prepared[selected[position]].spec.orderedAssetIDs
                    .compactMap { assetsByID[$0] }
                    .map(dayKey)
            )
        }
        func anchor(_ position: Int) -> Date {
            prepared[selected[position]].spec.orderedAssetIDs
                .compactMap { assetsByID[$0]?.creationDate }
                .min() ?? .distantPast
        }

        /// How much of an occasion a telling actually SHOWS — the tie-break
        /// that decides which telling of a night survives. Distinct minutes
        /// first (a telling that spans the evening beats one that spans a
        /// burst), then label variety and people, minus a penalty for a post
        /// that opens on the recurring subject: given a choice of which
        /// telling of a day to keep, the feed should keep the one that is not
        /// another picture of the dog.
        func richness(_ position: Int) -> Double {
            let spec = prepared[selected[position]].spec
            let assets = spec.orderedAssetIDs.compactMap { assetsByID[$0] }
            var minutes: Set<Int> = []
            for asset in assets {
                minutes.insert(Int(asset.creationDate.timeIntervalSince1970 / 60))
            }
            var labels: Set<String> = []
            var faces = 0
            for id in spec.orderedAssetIDs {
                guard let signal = context.signals[id] else { continue }
                for label in signal.sceneLabels where label.confidence >= 0.3 {
                    labels.insert(label.label.lowercased())
                }
                if !signal.faceRects.isEmpty { faces += 1 }
            }
            let subjectPenalty = subjectStamps[spec.id] == nil ? 0.0 : 2.0
            return Double(minutes.count) + 0.5 * Double(labels.count)
                + 0.3 * Double(faces) - subjectPenalty
        }

        /// A PARTITION IS ONE TELLING TO THIS WALL, and richness is the reason
        /// it has to be.
        ///
        /// The component keeps its richest tellings and folds the rest, and
        /// richness is a size measure — distinct minutes, label variety,
        /// faces. Cutting a chapter into kinds halves each candidate's
        /// richness without changing what the occasion holds, so the occasion
        /// LOSES ITS OWN COMPONENT to whatever foreign lens also tells that
        /// day. Measured on the owner's roll: the concert night's four
        /// chapters folded into a `footnotes` post that had beaten a thin kind
        /// on richness, and the night went from four posts to one. The fold
        /// direction had literally reversed — in the build without kinds the
        /// footnotes post folds INTO the chapter.
        ///
        /// So the kinds of one group are weighed together, exactly as they
        /// move together everywhere else. Their combined richness is what the
        /// occasion actually shows, which is the number the wall meant to read
        /// in the first place.
        var groupOfPosition: [Int: String] = [:]
        var richnessOfGroup: [String: Double] = [:]
        if !partitions.isEmpty {
            for position in selected.indices {
                guard let group = partitions.group(
                    ofKindAt: selected[position], prepared: prepared
                ) else { continue }
                groupOfPosition[position] = group
                richnessOfGroup[group, default: 0] += richness(position)
            }
        }
        func tellingRichness(_ position: Int) -> Double {
            guard let group = groupOfPosition[position],
                  let combined = richnessOfGroup[group] else {
                return richness(position)
            }
            return combined
        }

        // ---- detector 1: occasions, as components of the capture-event graph
        var parent = Array(selected.indices)
        func find(_ value: Int) -> Int {
            var value = value
            while parent[value] != value {
                parent[value] = parent[parent[value]]
                value = parent[value]
            }
            return value
        }

        /// May this post CLAIM the occasions its frames were shot at?
        ///
        /// The lens test above is not enough, because a post's lens is not
        /// always the shape of the thing. A subject catalogue is built with
        /// `lens: .day` on purpose (only montage lenses may dump), a merged
        /// month bag wears `.season` so `posts.json` stops calling five weeks
        /// a day, and a quarter residue bucket wears whatever its residue
        /// wore — and all three then have their `eventIDs` re-derived from
        /// their FRAMES downstream in `M2PostGeneration.generateInternal`,
        /// which quietly hands a year-long catalogue twenty capture events.
        ///
        /// In a union-find that is not a member, it is a HUB: one catalogue
        /// welds twenty unrelated occasions into a single component, the
        /// component then keeps its three richest day-disjoint tellings and
        /// force-folds the rest into whichever survivor scored highest —
        /// cross-occasion by construction. That is the flagship-burial bug:
        /// the Old Trafford afternoon went into the January dog catalogue
        /// because they had been made neighbours by the catalogue itself.
        ///
        /// So the claim is decided by CALENDAR, not by name: a telling of an
        /// occasion covers days you could go to, and anything spanning more
        /// than `occasionClaimSpanDays` is an aggregate whatever it calls
        /// itself. It still competes for slots (the subject detectors and the
        /// selection budgets all still see it) and it can still be folded INTO
        /// — it simply stops joining occasions that never met.
        var aggregates: Set<Int> = []
        func claimsOccasion(_ position: Int) -> Bool {
            let spec = prepared[selected[position]].spec
            guard RankingPolicy.formLedgerLenses.contains(spec.provenance.lens)
            else { return false }
            guard !RuleSwitches.isDisabled("rank.occasionClaimSpan") else { return true }
            let dates = spec.orderedAssetIDs
                .compactMap { assetsByID[$0]?.creationDate }
            guard let first = dates.min(), let last = dates.max() else { return false }
            let span = last.timeIntervalSince(first) / 86_400
            guard span <= Double(context.configuration.occasionClaimSpanDays)
            else {
                aggregates.insert(position)
                return false
            }
            return true
        }

        var byEvent: [String: [Int]] = [:]
        for position in selected.indices {
            // Aggregate lenses (season, place, anniversary) sample many events
            // at a coarser zoom and are a different kind of post; only the
            // lenses that read as "a telling of that day" claim an occasion.
            guard claimsOccasion(position) else { continue }
            let spec = prepared[selected[position]].spec
            for eventID in spec.provenance.eventIDs ?? [] {
                byEvent[eventID, default: []].append(position)
            }
        }
        // …and by capture DAY, for posts that live on ONE day.
        //
        // The event graph splits an afternoon whenever the camera goes quiet
        // for long enough, and two posts on opposite sides of that split are
        // two tellings of one day to everyone except the event graph: the
        // residual clone pairs after the event-only version were both a pair
        // of single-frame heroes from one day carrying different event IDs.
        // Multi-day posts are held out — a compilation must not chain
        // unrelated days into one component, which is the same hold-out
        // `feedscore.py`'s occasion definition uses.
        if context.configuration.occasionUnionByCaptureDay {
            var byDay: [String: [Int]] = [:]
            for position in selected.indices {
                guard claimsOccasion(position) else { continue }
                let own = days(position)
                guard own.count == 1, let day = own.first else { continue }
                byDay[day, default: []].append(position)
            }
            for (_, positions) in byDay.sorted(by: { $0.key < $1.key }) {
                guard let first = positions.first else { continue }
                for other in positions.dropFirst() {
                    let (a, b) = (find(first), find(other))
                    if a != b { parent[a] = b }
                }
            }
        }
        for (_, positions) in byEvent {
            guard let first = positions.first else { continue }
            for other in positions.dropFirst() {
                let (a, b) = (find(first), find(other))
                if a != b { parent[a] = b }
            }
        }
        var components: [Int: [Int]] = [:]
        for position in selected.indices {
            components[find(position), default: []].append(position)
        }
        outcome.aggregatesWithoutClaims = aggregates.count

        // ---- the fold invariant
        //
        // A drop is a MOVE, and coverage cannot tell you where a frame landed
        // — only that it landed. `foldAndApply` guarantees no memory is lost;
        // nothing until now guaranteed the memory arrives somewhere it makes
        // sense. The Old Trafford afternoon folded into a January dog
        // catalogue with `must=8 placed=8` and the coverage number never
        // moved: eight photographs of a football ground, in a grid captioned
        // "a year of dog", with the "WELCOME TO THE THEATRE OF DREAMS" its own
        // OCR read at confidence 1.0 attached to no post at all.
        //
        // So a fold is honest only when the reader can see why the frames are
        // there, and there are exactly two ways to earn that: the posts share
        // a capture DAY or a capture EVENT — they are the same occasion — or
        // the target is the subject's own CATALOGUE and the loser is a
        // majority picture of that subject.
        //
        // The catalogue clause is not "same subject". Two plant-majority
        // outings eleven months apart share a label, not a story, and folding
        // one into the other buries six frames of May 2026 inside a June 2025
        // afternoon — measured, three such folds, all of them the subject
        // budget reaching for `keptRegular` after every catalogue of the key
        // had already been spent. A catalogue is the one post whose JOB is to
        // hold a subject across occasions; it says so in its headline, so
        // frames arriving there arrive somewhere the reader was told about.
        //
        // Anything else cancels the drop. Cancelling is safe in the direction
        // that matters — the post keeps its own frames and simply stays — so
        // this can only ever lengthen the feed, never lose a memory.
        var eventsByPosition: [Int: Set<String>] = [:]
        var daysByPosition: [Int: Set<String>] = [:]
        var subjectByPosition: [Int: String] = [:]
        var catalogues: Set<Int> = []
        for position in selected.indices {
            let spec = prepared[selected[position]].spec
            eventsByPosition[position] = Set(spec.provenance.eventIDs ?? [])
            daysByPosition[position] = days(position)
            if spec.provenance.clusterID.hasPrefix("subject:") {
                catalogues.insert(position)
            }
            if let key = RecurringSubjectBudget.majorityKey(
                clusterID: spec.provenance.clusterID,
                assetIDs: spec.orderedAssetIDs,
                signals: context.signals
            ) {
                subjectByPosition[position] = key
            }
        }
        func foldIsHonest(_ source: Int, _ target: Int) -> Bool {
            // A FOLD MAY MOVE TELLINGS, NEVER KINDS. `gen.mergeKeepsKinds`
            // holds this line at the mint and every absorption mover holds it
            // per frame; the wall held it nowhere, and the one L4 the 0821
            // night shipped walked through here — the retake cut freed room
            // on the concert's ch1, this fold moved kind1's frames into it,
            // and the surviving sibling shipped as HALF a partition. A kind
            // is move-atomic as a POST: it ships whole or the partition
            // resolves through `resolveKindPartitions`; it never dissolves
            // into a neighbour. Refusal keeps the loser standing — a drop is
            // a move, and a loser with nowhere honest to go stays — which is
            // the whole-or-parent contract's answer, not the cap's.
            if !RuleSwitches.isDisabled("rank.foldKeepsKinds"),
               RankingPolicy.isKindTelling(
                   prepared[selected[source]].spec.provenance.clusterID
               ) || RankingPolicy.isKindTelling(
                   prepared[selected[source]].candidate.clusterID
               ) {
                return false
            }
            // A fold's frames must be DRAWN to exist: a heroShot draws
            // exactly one frame and a then-and-now pair is full at two, so
            // a fold into them ships frames onto no page — five frames on
            // the measured feed were members of a post and visible nowhere,
            // counted delivered by every coverage instrument. This is the
            // degenerate half of `rank.foldFindsRoom`: a target with no room
            // by CONSTRUCTION, rather than one that happens to be full today.
            if !RuleSwitches.isDisabled("rank.foldFindsRoom") {
                let targetSpec = prepared[selected[target]].spec
                if targetSpec.archetype == .heroShot { return false }
                if targetSpec.archetype == .thenAndNow,
                   targetSpec.orderedAssetIDs.count >= 2 { return false }
            }
            guard !RuleSwitches.isDisabled("rank.foldHonesty") else { return true }
            let sourceDays = daysByPosition[source] ?? []
            if !sourceDays.isDisjoint(with: daysByPosition[target] ?? []) {
                return true
            }
            let sourceEvents = eventsByPosition[source] ?? []
            if !sourceEvents.isEmpty,
               !sourceEvents.isDisjoint(with: eventsByPosition[target] ?? []) {
                return true
            }
            if let key = subjectByPosition[source], subjectByPosition[target] == key,
               catalogues.contains(target),
               eraMatches(source: source, target: target) {
                return true
            }
            return false
        }
        /// A catalogue's era, read off its own cluster id
        /// ("subject:dog:2023M01" begins 2023-01 and runs twelve months) —
        /// a source folds in honestly only when every one of its capture
        /// days falls inside that window. Without this test the catalogue
        /// clause re-opened the era the merge had already closed: the
        /// shipped "dog, all year" held frames from 2018 through 2021. An
        /// unparseable id keeps the old behaviour.
        func eraMatches(source: Int, target: Int) -> Bool {
            guard !RuleSwitches.isDisabled("rank.foldKeepsTheEra") else { return true }
            let clusterID = prepared[selected[target]].spec.provenance.clusterID
            let tail = clusterID.split(separator: ":").first {
                $0.count == 7 && $0.dropFirst(4).first == "M"
            }
            guard let tail,
                  let year = Int(String(tail.prefix(4))),
                  let month = Int(String(tail.suffix(2)))
            else { return true }
            let eraStart = year * 12 + (month - 1)
            let months = context.configuration.subjectCollectionEraMonths
            return (daysByPosition[source] ?? []).allSatisfy { day in
                guard day.count >= 7,
                      let dayYear = Int(day.prefix(4)),
                      let dayMonth = Int(day.dropFirst(5).prefix(2))
                else { return false }
                let index = dayYear * 12 + (dayMonth - 1)
                return index >= eraStart && index < eraStart + max(1, months)
            }
        }
        /// EVERY honest target for this loser, nearest first: most shared days,
        /// then the richest. Empty when every candidate would be a burial, and
        /// the caller then leaves the post alone.
        ///
        /// A LIST, BECAUSE THE RICHEST TELLING IS THE ONE MOST LIKELY TO BE
        /// FULL. This used to return the single best target and the fold was
        /// one shot: when that target had no room for a frame nothing else
        /// showed, the drop was cancelled and the loser stayed as its own
        /// post. The two are the same event, and it is exactly the shape a
        /// long night takes — the winner of a rich occasion is the telling
        /// that swallowed most of it, so it is at its archetype's frame
        /// ceiling precisely when its own siblings need somewhere to go. On
        /// the owner's window the 2025-07-09 concert night shipped FIVE
        /// tellings for this reason and no other: the wall capped it at three,
        /// proposed folding a burst and a footnote chapter into the 24-frame
        /// chapter that won, and both cancelled at the ceiling while two
        /// four- and five-frame siblings of the same evening stood empty
        /// beside it.
        ///
        /// So the fold walks the honest survivors instead of aiming at one.
        /// The invariant is untouched — a drop is still a MOVE, and a loser
        /// whose frames fit NOWHERE honest still stays — and the ordering is
        /// unchanged, so a fold that had room before goes exactly where it
        /// went before. See `rank.foldFindsRoom`.
        func honestTargets(_ position: Int, among pool: [Int]) -> [Int] {
            let own = daysByPosition[position] ?? []
            // Ties keep `pool`'s own order, which is what `max(by:)` did here
            // before — it replaced its running answer only on a STRICT
            // increase, so the first of equals won. A sort is not stable, so
            // the position in `pool` is carried into the key by hand.
            let honest = pool.filter {
                $0 != position && foldIsHonest(position, $0)
            }
            let ordered = honest.enumerated().sorted { lhs, rhs in
                let lhsDays = (daysByPosition[lhs.element] ?? [])
                    .intersection(own).count
                let rhsDays = (daysByPosition[rhs.element] ?? [])
                    .intersection(own).count
                if lhsDays != rhsDays { return lhsDays > rhsDays }
                let lhsRich = tellingRichness(lhs.element)
                let rhsRich = tellingRichness(rhs.element)
                if lhsRich != rhsRich { return lhsRich > rhsRich }
                return lhs.offset < rhs.offset
            }.map(\.element)
            guard !RuleSwitches.isDisabled("rank.foldFindsRoom") else {
                return Array(ordered.prefix(1))
            }
            return ordered
        }

        var dropped: Set<Int> = []
        var foldTarget: [Int: Int] = [:]
        var foldAlternates: [Int: [Int]] = [:]
        for (_, component) in components.sorted(by: { $0.key < $1.key })
        where component.count > 1 {
            outcome.occasionComponents += 1
            let ranked = component.sorted {
                let (lhs, rhs) = (tellingRichness($0), tellingRichness($1))
                return lhs == rhs ? $0 < $1 : lhs > rhs
            }
            var kept: [Int] = []
            var keptDays: Set<String> = []
            /// A TELLING THE FEED ALREADY SHOWS IS NOT A SECOND TELLING.
            ///
            /// Richness decides which tellings of an over-budget occasion are
            /// KEPT, and nothing decided which are DROPPED — the cap simply
            /// stopped, so the losers were whatever richness ranked last. On a
            /// long night that is exactly backwards. The 2025-07-09 concert
            /// cut into six chapters, two of which are seven-frame washes of
            /// the same stage lighting and one of which is the arrival at the
            /// ground — a different beat, a different picture, and the
            /// smallest post of the three. The cap kept both washes and folded
            /// the arrival, so the feed showed the same lighting twice and the
            /// evening's one change of scene not at all.
            ///
            /// So a candidate that LOOKS like a telling already kept stands
            /// aside on the first pass and is admitted on the second only if
            /// the cap still has room. Nothing is dropped that would not have
            /// been dropped anyway — the count is identical, and only the
            /// choice of which telling goes changes.
            ///
            /// The bar is the mint's own (`chapterMinimumSceneChange`, the
            /// distance under which `mergeSimilarChapters` folds two chapters
            /// into one), because this is the same question asked one layer
            /// later: the merge asks it of neighbours in time, and this asks it
            /// of survivors in a feed. Behind `rank.tellingsAvoidRepeats`.
            var centroids: [Int: [Double]] = [:]
            func centroid(_ position: Int) -> [Double]? {
                if let cached = centroids[position] { return cached }
                let vectors = prepared[selected[position]].spec.orderedAssetIDs
                    .compactMap { context.signals[$0]?.featureVector }
                    .filter { $0.count >= 16 }
                guard let width = vectors.first?.count, vectors.count >= 2,
                      vectors.allSatisfy({ $0.count == width }) else { return nil }
                var mean = [Double](repeating: 0, count: width)
                for vector in vectors {
                    for index in 0..<width { mean[index] += vector[index] }
                }
                for index in 0..<width { mean[index] /= Double(vectors.count) }
                centroids[position] = mean
                return mean
            }
            func looksLikeAKeptTelling(_ position: Int, _ kept: [Int]) -> Bool {
                guard !RuleSwitches.isDisabled("rank.tellingsAvoidRepeats"),
                      let own = centroid(position) else { return false }
                let bar = context.configuration.chapterMinimumSceneChange
                return kept.contains { other in
                    guard let theirs = centroid(other), theirs.count == own.count
                    else { return false }
                    let distance = zip(own, theirs)
                        .reduce(0.0) { $0 + ($1.0 - $1.1) * ($1.0 - $1.1) }
                        .squareRoot()
                    return distance < bar
                }
            }
            var deferred: [Int] = []
            func consider(_ position: Int, mayRepeat: Bool) {
                let own = days(position)
                if kept.isEmpty {
                    kept.append(position)
                    keptDays.formUnion(own)
                    return
                }
                // A multi-day trip may keep chapters — but only chapters that
                // SHOW DIFFERENT DAYS. Eight cuts of one night are one night —
                // UNLESS the cuts are seam chapters of one occasion. A
                // `:story-` sibling earned its same-day separation at cut
                // time: a real pause, a scene change, and no lookalike
                // straddling the seam. Re-unioning those here was silently
                // undoing the splitter — measured on his final device feed,
                // four of the eight 21+-frame monsters were chapter posts
                // that had swallowed their own siblings through this fold.
                let conflictsOnlyWithSiblings = !own.isDisjoint(with: keptDays)
                    && kept.allSatisfy { keptPosition in
                        days(keptPosition).isDisjoint(with: own)
                            || RankingPolicy.areStorySiblings(
                                prepared[selected[position]].spec.provenance.clusterID,
                                prepared[selected[keptPosition]].spec.provenance.clusterID
                            )
                    }
                // A kind whose PARTITION is already kept comes with it, cap
                // or no cap: half a partition is not a telling, and the cap
                // counts tellings.
                let ridesWithItsPartition = groupOfPosition[position].map { group in
                    kept.contains { groupOfPosition[$0] == group }
                } ?? false
                if kept.count < tellingCap || ridesWithItsPartition,
                   own.isDisjoint(with: keptDays) || conflictsOnlyWithSiblings
                       || ridesWithItsPartition {
                    // The stand-aside, and it is only ever a stand-aside: a
                    // deferred telling is re-offered below at the same cap,
                    // so this can reorder the losers and can never make one.
                    if !mayRepeat, !ridesWithItsPartition,
                       looksLikeAKeptTelling(position, kept) {
                        deferred.append(position)
                        return
                    }
                    kept.append(position)
                    keptDays.formUnion(own)
                }
            }
            for position in ranked { consider(position, mayRepeat: false) }
            // The second offer, at the same cap and in the same richness
            // order: a telling that stood aside is admitted only if the
            // occasion still has room for it.
            for position in deferred { consider(position, mayRepeat: true) }
            let keptSet = Set(kept)
            for position in component where !keptSet.contains(position) {
                // Fold into the surviving telling that shares the most days
                // with the loser: that is the post already describing this
                // material, so the frames arrive where the reader expects.
                //
                // A component is transitive, so "same component" is NOT the
                // same claim as "same occasion" — A shares an event with B and
                // B shares a day with C, and A and C have never met. The
                // honest target is picked from the survivors that actually
                // meet the loser; when none does, the post stays.
                let targets = honestTargets(position, among: kept)
                guard let target = targets.first else {
                    outcome.cancelledForBurial += 1
                    if wallTrace {
                        print("WALL keep(no-honest-target) "
                              + "\(prepared[selected[position]].spec.id)")
                    }
                    continue
                }
                dropped.insert(position)
                foldTarget[position] = target
                foldAlternates[position] = targets
                foldReason[position] = "occasion"
                outcome.occasionProposed += 1
            }
        }

        // ---- detector 2a: the subject the READER sees — opener embeddings
        //
        // `RecurringSubjectBudget`'s stamps answer "is this post ABOUT the
        // subject", from labels, and they have to: their answer used to delete
        // a post. But the defect the owner reported is not what a post is
        // about, it is what the SCROLL LOOKS LIKE, and a reader sees one
        // picture per slot. Measured on the reference feed, the label detector
        // finds 15 over-budget subject posts while 54 of 200 slots OPEN on one
        // animal — the label test is answering a different, stricter question
        // than the eye asks.
        //
        // So this detector is the eye's: single-link clusters over opener
        // embeddings (0.65) that span at least five posts and three months
        // seed a centroid, and every post whose opener falls inside 0.87 of
        // one is a subject open. Nothing here is named — this roll's dog and
        // another roll's cat are both discovered, or neither is.
        //
        // Its FIRST remedy costs nothing at all: re-open the post on its most
        // non-subject frame. Same post, same frames, same caption, different
        // cover. A twelve-frame day that happened to be sorted dog-first stops
        // being another dog cell without giving up one photograph.
        var reopened = 0
        /// Hand an over-budget subject open to the catalogue nearest in time.
        /// Nothing is deleted here either — `foldAndApply` moves the frames
        /// and cancels the drop outright if any of them has nowhere to go.
        func proposeSubjectDrop(_ position: Int, kept: [Int], catalogues: [Int]) {
            // OFF BY DEFAULT, AND MEASURED. Folding the over-budget opens that
            // cannot be turned around is the offline prototype's move, and in
            // the pipeline it does not pay: 31 proposals, 27 of them CANCELLED
            // because the frames are irreplaceable and the catalogue is full,
            // and the four that land cost the scroll — `openers.py` SAME-LOOK
            // pairs go 2 -> 9 while the subject's share of slots barely moves
            // (26% -> 25%). The reason is structural and worth writing down:
            // the catalogue pool is built from `soloOnly` frames, so the
            // catalogues and the subject DAY posts hold disjoint material and
            // there is physically nowhere for "nothing but dog, december" to
            // go. The prototype could MINT a catalogue out of the dropped
            // posts' own frames; generation cannot yet, and that — not this
            // budget — is the missing piece.
            guard context.configuration.subjectOpenerFoldOverflow else { return }
            guard !dropped.contains(position) else { return }
            // THE OPENER IS NOT THE POST. This detector reads one frame — the
            // cover — because that is what the reader sees in the scroll, and
            // for the free remedy (turn the post around) reading one frame is
            // exactly right: it changes nothing but the cover. A DROP is a
            // different act, and one frame is not evidence enough for it. A
            // stadium's grass and crowd sit inside a 0.87 radius of a dog
            // centroid; the post behind that cover was an afternoon at Old
            // Trafford, and calling it "another dog open" is how it came to be
            // deleted. So the fold requires the post to BE the subject —
            // majority of frames, the same bar `RecurringSubjectBudget`'s
            // stamps use, because their answer also removes a post.
            guard subjectByPosition[position] != nil else { return }
            let when = anchor(position)
            func nearest(_ pool: [Int]) -> Int? {
                pool.filter {
                    $0 != position && !dropped.contains($0)
                        && foldIsHonest(position, $0)
                }.min {
                    abs(anchor($0).timeIntervalSince(when))
                        < abs(anchor($1).timeIntervalSince(when))
                }
            }
            guard let target = nearest(catalogues) ?? nearest(kept) else { return }
            dropped.insert(position)
            foldTarget[position] = target
            foldReason[position] = "subject-opener"
            outcome.subjectProposed += 1
        }
        if context.configuration.subjectOpenerBudgetEnabled {
            let captureBar = context.configuration.subjectOpenerCaptureDistance
            let escapeBar = context.configuration.subjectOpenerEscapeDistance
            func openerVector(_ position: Int) -> [Double]? {
                guard let id = prepared[selected[position]].spec.orderedAssetIDs.first
                else { return nil }
                let vector = context.signals[id]?.featureVector
                return (vector?.count ?? 0) >= 16 ? vector : nil
            }
            let live = selected.indices.filter { !dropped.contains($0) }
            var openers: [Int: [Double]] = [:]
            for position in live { openers[position] = openerVector(position) }
            var link = Array(selected.indices)
            func linkFind(_ value: Int) -> Int {
                var value = value
                while link[value] != value {
                    link[value] = link[link[value]]
                    value = link[value]
                }
                return value
            }
            let ordered = live.filter { openers[$0] != nil }
            for (offset, lhs) in ordered.enumerated() {
                for rhs in ordered.dropFirst(offset + 1) {
                    guard let a = openers[lhs], let b = openers[rhs],
                          (ReplayMath.vectorDistance(a, b) ?? .infinity)
                              <= context.configuration.subjectOpenerLinkDistance
                    else { continue }
                    let (ra, rb) = (linkFind(lhs), linkFind(rhs))
                    if ra != rb { link[ra] = rb }
                }
            }
            var clusters: [Int: [Int]] = [:]
            for position in ordered { clusters[linkFind(position), default: []].append(position) }
            var centroids: [[Double]] = []
            for (_, members) in clusters.sorted(by: { $0.key < $1.key }) {
                guard members.count >= context.configuration.subjectOpenerMinimumPosts
                else { continue }
                var months: Set<String> = []
                for member in members {
                    guard let earliest = prepared[selected[member]].spec.orderedAssetIDs
                        .compactMap({ assetsByID[$0] })
                        .min(by: { $0.creationDate < $1.creationDate })
                    else { continue }
                    months.insert(String(dayKey(earliest).prefix(7)))
                }
                guard months.count >= context.configuration.subjectOpenerMinimumMonths
                else { continue }
                let vectors = members.compactMap { openers[$0] }
                guard let width = vectors.first?.count, width >= 16 else { continue }
                var centroid = [Double](repeating: 0, count: width)
                for vector in vectors {
                    for index in 0..<width { centroid[index] += vector[index] }
                }
                let norm = centroid.reduce(0) { $0 + $1 * $1 }.squareRoot()
                guard norm > 0 else { continue }
                centroids.append(centroid.map { $0 / norm })
            }
            func subjectOf(_ position: Int) -> Int? {
                guard let vector = openers[position] else { return nil }
                for (index, centroid) in centroids.enumerated()
                where (ReplayMath.vectorDistance(vector, centroid) ?? .infinity)
                    <= captureBar {
                    return index
                }
                return nil
            }
            var byCentroid: [Int: [Int]] = [:]
            for position in live {
                if let subject = subjectOf(position) {
                    byCentroid[subject, default: []].append(position)
                }
            }
            for (subject, positions) in byCentroid.sorted(by: { $0.key < $1.key }) {
                guard positions.count > openBudget else { continue }
                // Keep one per year, best-ranked — the subject through the
                // years rather than three pictures from one good week.
                var kept: [Int] = []
                var yearsTaken: Set<String> = []
                for position in positions.sorted() {
                    guard kept.count < openBudget else { break }
                    guard let earliest = prepared[selected[position]].spec.orderedAssetIDs
                        .compactMap({ assetsByID[$0] })
                        .min(by: { $0.creationDate < $1.creationDate })
                    else { continue }
                    guard yearsTaken.insert(String(dayKey(earliest).prefix(4))).inserted
                    else { continue }
                    kept.append(position)
                }
                for position in positions.sorted() where kept.count < openBudget {
                    if !kept.contains(position) { kept.append(position) }
                }
                let centroid = centroids[subject]
                // Where an over-budget open goes when it cannot be turned
                // around: the subject's own era catalogue nearest in time —
                // a season of the subject shown at a glance is the post those
                // frames belong in — else the kept open nearest in time.
                let catalogues = kept.filter {
                    prepared[selected[$0]].spec.provenance.clusterID
                        .hasPrefix("subject:")
                } + selected.indices.filter {
                    !dropped.contains($0)
                        && prepared[selected[$0]].spec.provenance.clusterID
                            .hasPrefix("subject:")
                }
                for position in positions where !kept.contains(position) {
                    let index = selected[position]
                    let ids = prepared[index].spec.orderedAssetIDs
                    guard ids.count > 1 else {
                        proposeSubjectDrop(
                            position, kept: kept, catalogues: catalogues
                        )
                        continue
                    }
                    // The whole FIRST PAGE has to leave the subject, not just
                    // the cover: a composed page arrives as three or six
                    // photographs at once and the reader who says "that is the
                    // dog again" is reading all of them. The page is the one
                    // the reader swipes (`PageLaw`), never the pre-packing
                    // grouping this wall used to grade — that one says a post
                    // arrives on one frame while the phone arrives on six.
                    let pageSize = max(
                        1, pageLaw.arrivingPage(of: prepared[index].spec).count
                    )
                    guard ids.count > pageSize else {
                        proposeSubjectDrop(
                            position, kept: kept, catalogues: catalogues
                        )
                        continue
                    }
                    func away(_ id: String) -> Double {
                        guard let vector = context.signals[id]?.featureVector,
                              vector.count >= 16,
                              let value = ReplayMath.vectorDistance(vector, centroid)
                        else { return -1 }
                        return value
                    }
                    let ranked = ids.sorted { lhs, rhs in
                        let (a, b) = (away(lhs), away(rhs))
                        return a == b ? lhs < rhs : a > b
                    }
                    let front = Array(ranked.prefix(pageSize))
                    let worst = front.map(away).min() ?? 0
                    guard worst >= escapeBar else {
                        // Nothing in this post is honestly not the subject —
                        // "nothing but dog, december" is exactly what it says.
                        // A cover swap here would be a lie about the post, so
                        // it goes to the catalogue instead.
                        proposeSubjectDrop(
                            position, kept: kept, catalogues: catalogues
                        )
                        continue
                    }
                    let frontSet = Set(front)
                    prepared[index].spec.orderedAssetIDs =
                        front + ids.filter { !frontSet.contains($0) }
                    reopened += 1
                }
            }
        }
        outcome.reopened = reopened

        // ---- detector 2b: recurring subjects, from the live budget stamps
        if openBudget > 0 || catalogueBudget > 0 {
            var byKey: [String: [Int]] = [:]
            for position in selected.indices where !dropped.contains(position) {
                guard let stamp = subjectStamps[prepared[selected[position]].spec.id]
                else { continue }
                byKey[stamp.key, default: []].append(position)
            }
            for (_, positions) in byKey.sorted(by: { $0.key < $1.key }) {
                func isCatalogue(_ position: Int) -> Bool {
                    prepared[selected[position]].spec.provenance.clusterID
                        .hasPrefix("subject:")
                }
                let catalogues = positions.filter(isCatalogue)
                let regular = positions.filter { !isCatalogue($0) }
                // Regular opens: one per year, best-ranked first, so the
                // budget reads as "this subject through the years" rather than
                // three pictures from one good week. `selected` is in rank
                // order, so the earliest position in a year is its best post.
                var keptRegular: [Int] = []
                var yearsTaken: Set<String> = []
                for position in regular.sorted() {
                    guard keptRegular.count < openBudget else { break }
                    guard let earliest = prepared[selected[position]]
                        .spec.orderedAssetIDs
                        .compactMap({ assetsByID[$0] })
                        .min(by: {
                            $0.creationDate == $1.creationDate
                                ? $0.stableID < $1.stableID
                                : $0.creationDate < $1.creationDate
                        })
                    else { continue }
                    let year = String(dayKey(earliest).prefix(4))
                    guard yearsTaken.insert(year).inserted else { continue }
                    keptRegular.append(position)
                }
                for position in regular.sorted() where keptRegular.count < openBudget {
                    if !keptRegular.contains(position) { keptRegular.append(position) }
                }
                // Catalogues: eras, spread across the whole span rather than
                // the first N — a subject whose catalogues all sit in 2022
                // is the metronome again with a wider frame.
                var keptCatalogues: [Int] = []
                let orderedCatalogues = catalogues.sorted { anchor($0) < anchor($1) }
                if orderedCatalogues.count <= catalogueBudget {
                    keptCatalogues = orderedCatalogues
                } else if catalogueBudget > 0 {
                    let step = Double(orderedCatalogues.count) / Double(catalogueBudget)
                    for slot in 0..<catalogueBudget {
                        let index = min(
                            orderedCatalogues.count - 1,
                            Int((Double(slot) + 0.5) * step)
                        )
                        if !keptCatalogues.contains(orderedCatalogues[index]) {
                            keptCatalogues.append(orderedCatalogues[index])
                        }
                    }
                }
                let keptSet = Set(keptRegular).union(keptCatalogues)
                for position in positions where !keptSet.contains(position) {
                    // Overflow folds into the catalogue nearest in time — the
                    // catalogue IS the subject's slot, and a season of the dog
                    // shown at a glance is the post those frames belong in.
                    // Crossing occasions is the POINT here, so the honesty
                    // test passes on the shared subject; it still refuses a
                    // target that is neither the subject nor the occasion,
                    // which is what the `keptRegular` fallback used to reach
                    // for once every catalogue of the key had been dropped.
                    let when = anchor(position)
                    func nearest(_ pool: [Int]) -> Int? {
                        pool.filter { foldIsHonest(position, $0) }.min {
                            abs(anchor($0).timeIntervalSince(when))
                                < abs(anchor($1).timeIntervalSince(when))
                        }
                    }
                    guard let target = nearest(keptCatalogues)
                        ?? nearest(keptRegular)
                    else {
                        outcome.cancelledForBurial += 1
                        if wallTrace {
                            print("WALL keep(no-honest-target) "
                                  + "\(prepared[selected[position]].spec.id)")
                        }
                        continue
                    }
                    dropped.insert(position)
                    foldTarget[position] = target
                    foldReason[position] = "subject-stamp"
                    outcome.subjectProposed += 1
                }
            }
        }

        guard !dropped.isEmpty else { return outcome }
        outcome = foldAndApply(
            dropped: dropped,
            foldTarget: foldTarget,
            foldAlternates: foldAlternates,
            foldReason: foldReason,
            days: daysByPosition,
            events: eventsByPosition,
            subjects: subjectByPosition,
            catalogues: catalogues,
            selected: &selected,
            prepared: &prepared,
            assetsByID: assetsByID,
            dayKey: dayKey,
            partitions: partitions,
            outcome: outcome,
            context: context
        )
        return outcome
    }

    /// The fold. Everything the wall decided to drop hands its frames to the
    /// post that beat it, and any frame that CANNOT be handed over cancels its
    /// own drop.
    private static func foldAndApply(
        dropped: Set<Int>,
        foldTarget: [Int: Int],
        foldAlternates: [Int: [Int]],
        foldReason: [Int: String],
        days: [Int: Set<String>],
        events: [Int: Set<String>],
        subjects: [Int: String],
        catalogues: Set<Int>,
        selected: inout [Int],
        prepared: inout [PreparedPost],
        assetsByID: [String: AssetRecord],
        dayKey: (AssetRecord) -> String,
        partitions: KindPartitionLedger,
        outcome incoming: BudgetWallOutcome,
        context: RankingContext
    ) -> BudgetWallOutcome {
        var outcome = incoming
        var dropped = dropped
        var foldTarget = foldTarget
        let wallTrace = ProcessInfo.processInfo.environment["REPLAY_TRACE_WALL"] != nil
        let dupeBar = max(0, context.configuration.greedyDupeDistanceCap)
        let coverageBar = max(0, context.configuration.foldCoverageDistance)
        let fillCap = max(0, context.configuration.foldMaximumAddedFrames)
        let headroom = max(0, context.configuration.foldForcedHeadroom)

        /// What the feed still shows, as (day → vectors). The coverage test
        /// is deliberately the pipeline's own dupe scale rather than a hand
        /// label the device does not have: measured against the roll's
        /// hand-clustered labels, "same day and closer than 0.30" predicts
        /// "same duplicate cluster" with **97% precision** at 44% recall.
        /// Precision is the side that matters — a false *covered* would skip
        /// a forced fold and lose a memory, a false *uncovered* only folds a
        /// frame that did not strictly need to move.
        var survivingByDay: [String: [[Double]]] = [:]
        func note(_ ids: [String]) {
            for id in ids {
                guard let asset = assetsByID[id],
                      let vector = context.signals[id]?.featureVector,
                      vector.count >= 16 else { continue }
                survivingByDay[dayKey(asset), default: []].append(vector)
            }
        }
        var surviving = SameShot.Shown(in: context.sameShot)
        for post in context.feedState.queue {
            note(post.orderedAssetIDs)
            post.orderedAssetIDs.forEach { surviving.insert($0) }
        }
        for position in selected.indices where !dropped.contains(position) {
            let ids = prepared[selected[position]].spec.orderedAssetIDs
            note(ids)
            ids.forEach { surviving.insert($0) }
        }
        func represented(_ id: String) -> Bool {
            if surviving.shows(id) { return true }
            guard let asset = assetsByID[id],
                  let vector = context.signals[id]?.featureVector,
                  vector.count >= 16 else { return true }
            return (survivingByDay[dayKey(asset)] ?? []).contains {
                (ReplayMath.vectorDistance(vector, $0) ?? .infinity) < coverageBar
            }
        }

        /// A fold target may itself have been dropped — by the subject pass,
        /// after the occasion pass folded into it. Follow the chain.
        func resolve(_ start: Int) -> Int? {
            var current = start
            var guardRail = 0
            while dropped.contains(current), guardRail < 64 {
                guard let next = foldTarget[current] else { return nil }
                current = next
                guardRail += 1
            }
            return dropped.contains(current) ? nil : current
        }

        struct PageState {
            var ids: [String]
            var added: [String] = []
            var page: [(Date, [Double])]
            var ceiling: Int
            /// How many CLIPS this post is holding. `maximumVideosPerPost` is
            /// a property of the post and the fold was walking past it: his
            /// Levi's telling drew ten clips at the mint and shipped FOURTEEN,
            /// because three folded siblings brought theirs along. Fourteen
            /// clips is nineteen pages — a video is its own page — and that is
            /// the "monster" he asked about. Not a new rule; the existing
            /// ceiling, enforced where a post's frames actually change.
            var videos: Int
        }
        var states: [Int: PageState] = [:]
        func state(for position: Int) -> PageState {
            if let existing = states[position] { return existing }
            let spec = prepared[selected[position]].spec
            let page = spec.orderedAssetIDs.compactMap { id -> (Date, [Double])? in
                guard let asset = assetsByID[id],
                      let vector = context.signals[id]?.featureVector
                else { return nil }
                return (asset.creationDate, vector)
            }
            return PageState(
                ids: spec.orderedAssetIDs,
                page: page,
                ceiling: archetypeFrameCeiling(
                    spec.archetype, configuration: context.configuration
                ),
                videos: spec.orderedAssetIDs.filter {
                    assetsByID[$0]?.mediaType == .video
                }.count
            )
        }

        /// One frame into one page. `forced` skips the editorial refusals — a
        /// frame nothing else shows is not padding, whatever it looks like —
        /// but never the hard ceiling, which is what `cancelled` exists for.
        func place(
            _ asset: AssetRecord,
            into current: inout PageState,
            forced: Bool
        ) -> Bool {
            guard let vector = context.signals[asset.stableID]?.featureVector,
                  vector.count >= 16 else { return false }
            let limit = forced
                ? max(current.ceiling, current.ids.count) + headroom
                : min(current.ceiling, current.ids.count + fillCap)
            guard current.ids.count + current.added.count < limit else { return false }
            // THE VIDEO CEILING IS A PROPERTY OF THE POST, and the forced
            // path does not get to break it. `forced` exists for a frame
            // nothing else in the feed shows — a lost memory — and a
            // fourteenth clip of one concert is not that; it is four more
            // pages of the same stage. The number is `maximumVideosPerPost`,
            // the one the draw already obeys.
            if asset.mediaType == .video,
               current.videos >= max(1, context.configuration.maximumVideosPerPost) {
                return false
            }
            if !forced {
                if current.page.contains(where: {
                    (ReplayMath.vectorDistance(vector, $0.1) ?? .infinity) < dupeBar
                }) { return false }
                if (current.ids + current.added).contains(where: {
                    SameShot.isSame(asset.stableID, $0, in: context.sameShot)
                }) { return false }
                // The sitting-is-full guard, as in absorption: varied pixels,
                // one beat of the clock.
                if !RuleSwitches.isDisabled("gen.momentSlots"),
                   current.page.filter({
                       abs($0.0.timeIntervalSince(asset.creationDate)) <= 180
                   }).count >= max(
                       2, context.configuration.maximumFramesPerSceneGroup
                   ) { return false }
            }
            current.added.append(asset.stableID)
            current.page.append((asset.creationDate, vector))
            if asset.mediaType == .video { current.videos += 1 }
            return true
        }

        // Deterministic order, and cancellations only ever ADD to the feed, so
        // a later drop judged against the smaller survivor set can over-fold
        // but never under-fold.
        /// The invariant, re-checked on the RESOLVED target. A drop chain
        /// re-aims a fold at a post the detector never looked at — A folds
        /// into B, B is then dropped by the subject pass and A's frames follow
        /// it into B's target — so the pair that finally has to make sense to
        /// a reader is this one, not the proposed one.
        func honest(_ source: Int, _ target: Int) -> Bool {
            guard !RuleSwitches.isDisabled("rank.foldHonesty") else { return true }
            let sourceDays = days[source] ?? []
            if !sourceDays.isDisjoint(with: days[target] ?? []) { return true }
            let sourceEvents = events[source] ?? []
            if !sourceEvents.isEmpty,
               !sourceEvents.isDisjoint(with: events[target] ?? []) { return true }
            if let key = subjects[source], subjects[target] == key,
               catalogues.contains(target) { return true }
            return false
        }

        for position in dropped.sorted() {
            guard let proposed = resolve(position) else {
                dropped.remove(position)
                outcome.cancelledForCoverage += 1
                continue
            }
            var target = proposed
            // THE HONEST SURVIVORS BEHIND THE ONE THAT WON, in the wall's own
            // order — see `honestTargets`. Only the LAST refusal below reaches
            // for them, and only that one: burial and the kind boundary are
            // verdicts on a PAIR, and the next pair is judged on its own
            // merits when the loop reaches it. Room is different — it is a
            // fact about the target alone, and a full target says nothing at
            // all about the loser.
            let alternates = (foldAlternates[position] ?? [])
                .compactMap { resolve($0) }
                .filter { $0 != proposed }
            guard honest(position, target) else {
                // The chain ended somewhere this post has no business being.
                // Keeping it costs a slot; folding it costs the story.
                if wallTrace {
                    print("WALL keep(chain-burial) "
                          + "\(prepared[selected[position]].spec.id) "
                          + "-> \(prepared[selected[target]].spec.id)")
                }
                dropped.remove(position)
                outcome.cancelledForBurial += 1
                continue
            }
            let spec = prepared[selected[position]].spec
            let assets = spec.orderedAssetIDs.compactMap { assetsByID[$0] }
            let uncovered = assets.filter { !represented($0.stableID) }
            // KIND SIBLINGS ARE MOVE-ATOMIC, and this is the door the Old
            // Trafford afternoon walked through: a foreign lens' telling of
            // the same day was folded into the ACTION kind while carrying six
            // of the POSES kind's own frames, and the post that shipped held
            // match action, ceremony handshakes and a restaurant selfie under
            // one headline. A frame that would cross the boundary cannot move,
            // and a fold whose frames cannot all move does not happen — the
            // same posture as `cancelledForCoverage` directly below, for the
            // same reason: the scroll is not worth the story.
            if uncovered.contains(where: {
                partitions.crossesAKindBoundary(
                    assetID: $0.stableID,
                    host: selected[target],
                    prepared: prepared
                )
            }) {
                if wallTrace {
                    print("WALL keep(kind-boundary) "
                          + "\(prepared[selected[position]].spec.id) "
                          + "-> \(prepared[selected[target]].spec.id)")
                }
                dropped.remove(position)
                outcome.cancelledForKindBoundary += 1
                continue
            }
            /// One attempt at one target: the sitting allowance measured
            /// against THAT target's page, then every frame that still has to
            /// move forced onto it. `nil` when a frame has nowhere to go.
            /// Nothing is committed here — `states` is written by the caller,
            /// and only for the target that took the fold.
            func attempt(
                _ host: Int
            ) -> (state: PageState, moved: [AssetRecord], missing: Int) {
            var mustMove = uncovered
            var candidateState = state(for: host)
            // A SITTING'S MEMORY IS ITS BEST FRAMES, NOT ITS EVERY FRAME. A
            // dropped burst post is uncovered in full — the 0.30 coverage
            // test reads varied poses as distinct — so the forced fold moved
            // whole sittings onto pages that already showed them: the white
            // dog montage held three frames of one sitting and the fold
            // forced in three more of the same 98 seconds. The allowance is
            // the scene cap MINUS what the target's page already holds from
            // that sitting; the frames left behind are the same beat of the
            // clock, which is the coverage the invariant actually owes.
            if !RuleSwitches.isDisabled("gen.momentSlots") {
                let cap = max(2, context.configuration.maximumFramesPerSceneGroup)
                let ordered = mustMove.sorted { $0.creationDate < $1.creationDate }
                var chains: [[AssetRecord]] = []
                for asset in ordered {
                    if let last = chains.last?.last,
                       asset.creationDate.timeIntervalSince(last.creationDate) <= 180 {
                        chains[chains.count - 1].append(asset)
                    } else {
                        chains.append([asset])
                    }
                }
                mustMove = chains.flatMap { chain -> [AssetRecord] in
                    let alreadyShown = candidateState.page.filter { entry in
                        chain.contains {
                            abs(entry.0.timeIntervalSince($0.creationDate)) <= 180
                        }
                    }.count
                    let allowed = max(0, cap - alreadyShown)
                    guard chain.count > allowed else { return chain }
                    // WHICH FRAMES OF THE SITTING TRAVEL — and until now the
                    // answer was the aesthetic score and nothing else. That is
                    // the last seat contest in the pipeline and it was the one
                    // the owner caught.
                    //
                    // At 04:08 on the night at Levi's his 8.8-second clip sits
                    // in a chain with two other recordings of the same crowd:
                    // `372ABCAB` (18.4 s, aesthetic 0.709) and `2018D227`
                    // (9.7 s, 0.351). Sorted by that number his clip is last
                    // at **0.099**, the allowance ran out above it, and the
                    // two that travelled are faceless pans of the stand. His
                    // has two faces in it at the roll's own frame scale — his
                    // friend mid-scream — and his verdict on it was four
                    // words: *look at it bro, it's a clear memory*.
                    //
                    // Aliveness is not another way of being pretty, it is the
                    // thing the aesthetic model cannot see, so it sorts AHEAD
                    // of it rather than beside it: an alive clip travels
                    // before a merely well-exposed frame of the same sitting.
                    // The allowance itself is untouched — the same cap, the
                    // same chains, the same count leaves — so this decides
                    // WHICH memory of the beat survives, never how many.
                    // Behind `rank.aliveClipsWinSeats`.
                    func alive(_ asset: AssetRecord) -> Bool {
                        CoreDedupePolicy.clipIsAlive(
                            asset,
                            signal: context.signals[asset.stableID],
                            faceBar: context.faceAreaBar
                        )
                    }
                    return Array(
                        chain.sorted {
                            let lhsAlive = alive($0), rhsAlive = alive($1)
                            if lhsAlive != rhsAlive { return lhsAlive }
                            return (context.signals[$0.stableID]?.aestheticScore ?? 0)
                                > (context.signals[$1.stableID]?.aestheticScore ?? 0)
                        }
                        .prefix(allowed)
                    ).sorted { $0.creationDate < $1.creationDate }
                }
            }
            var placed = 0
            for asset in mustMove
            where place(asset, into: &candidateState, forced: true) {
                placed += 1
            }
            return (candidateState, mustMove, mustMove.count - placed)
            }
            // The winner first, then every other honest survivor. A drop is a
            // MOVE and it stays one: the loser keeps its post only when NO
            // honest telling of its own occasion has room.
            var taken: (state: PageState, moved: [AssetRecord])?
            var stillHomeless = 0
            for host in [target] + alternates {
                let tried = attempt(host)
                guard tried.missing == 0 else {
                    // The nearest honest target had no room. Remember what it
                    // could not take, in case nothing else can either.
                    if stillHomeless == 0 { stillHomeless = tried.missing }
                    continue
                }
                taken = (tried.state, tried.moved)
                target = host
                foldTarget[position] = host
                break
            }
            guard let taken else {
                // Somewhere in this post is a memory with nowhere to go. The
                // scroll is not worth a memory: keep the post.
                dropped.remove(position)
                outcome.cancelledForCoverage += 1
                outcome.refusedFold += stillHomeless
                continue
            }
            var candidateState = taken.state
            let mustMove = taken.moved
            let placed = mustMove.count
            outcome.coverageFolds += placed
            if wallTrace {
                let seen = Set(mustMove.map(\.stableID))
                let forcedIDs = mustMove.map { String($0.stableID.prefix(8)) }
                let coveredIDs = assets
                    .filter { !seen.contains($0.stableID) }
                    .map { String($0.stableID.prefix(8)) }
                let shared = (days[position] ?? [])
                    .intersection(days[target] ?? []).sorted()
                let sharedEvents = (events[position] ?? [])
                    .intersection(events[target] ?? []).count
                print("WALL drop \(prepared[selected[position]].spec.id) "
                      + "-> \(prepared[selected[target]].spec.id) "
                      + "by=\(foldReason[position] ?? "?") "
                      + "sharedDays=\(shared) sharedEvents=\(sharedEvents) "
                      + "subject=\(subjects[position] ?? "-")"
                      + "/\(subjects[target] ?? "-") "
                      + "must=\(mustMove.count) placed=\(placed) "
                      + "forced=\(forcedIDs) covered=\(coveredIDs)")
            }
            for asset in assets.sorted(by: {
                $0.creationDate == $1.creationDate
                    ? $0.stableID < $1.stableID
                    : $0.creationDate < $1.creationDate
            }) where !candidateState.added.contains(asset.stableID)
                && !candidateState.ids.contains(asset.stableID)
                && !partitions.crossesAKindBoundary(
                    assetID: asset.stableID,
                    host: selected[target],
                    prepared: prepared
                ) {
                _ = place(asset, into: &candidateState, forced: false)
            }
            states[target] = candidateState
            outcome.droppedIndices.append(selected[position])
        }
        outcome.foldedFrames = states.values.reduce(0) { $0 + $1.added.count }

        // ---- apply
        for (position, current) in states.sorted(by: { $0.key < $1.key })
        where !current.added.isEmpty {
            let index = selected[position]
            var ids = current.ids + current.added
            var crops = prepared[index].spec.cropRects
            var trims = prepared[index].spec.videoTrims
            var events = Set(prepared[index].spec.provenance.eventIDs ?? [])
            var foreignCluster = false
            for source in dropped.sorted() where resolve(source) == position {
                let donor = prepared[selected[source]].spec
                crops.merge(donor.cropRects) { current, _ in current }
                trims.merge(donor.videoTrims) { current, _ in current }
                events.formUnion(donor.provenance.eventIDs ?? [])
                if donor.provenance.clusterID
                    != prepared[index].spec.provenance.clusterID {
                    foreignCluster = true
                }
            }
            // A clip with no trim is invisible to `PostLayout.available`'s
            // video count and can be tiled into a mosaic built for stills.
            ids = ids.filter {
                assetsByID[$0]?.mediaType != .video || trims[$0] != nil
            }
            let assets = ids.compactMap { assetsByID[$0] }
            guard assets.count == ids.count else {
                if wallTrace {
                    print("WALL APPLY ABORT \(prepared[index].spec.id) "
                          + "ids=\(ids.count) resolved=\(assets.count)")
                }
                continue
            }
            if wallTrace {
                let lostVideo = current.added.filter { !ids.contains($0) }
                if !lostVideo.isEmpty {
                    print("WALL APPLY DROPPED-FRAMES \(prepared[index].spec.id) "
                          + "\(lostVideo.map { String($0.prefix(8)) })")
                }
            }
            var order = assets.sorted {
                $0.creationDate == $1.creationDate
                    ? $0.stableID < $1.stableID
                    : $0.creationDate < $1.creationDate
            }.map(\.stableID)
            if let cover = current.ids.first, let at = order.firstIndex(of: cover) {
                order.remove(at: at)
                order.insert(cover, at: 0)
            }
            prepared[index].spec.orderedAssetIDs = order
            prepared[index].spec.cropRects = crops.filter { order.contains($0.key) }
            prepared[index].spec.videoTrims = trims.filter { order.contains($0.key) }
            // A dump carries no video by construction and the mosaic tile is
            // built for stills, so a fold that brings a clip in makes the post
            // a carousel rather than quietly breaking that invariant.
            //
            // EXCEPT A MONTH BAG, which is a dump by definition and stays one:
            // the eye's worst page in the reference feed was a bag of
            // twenty-four unrelated leftovers wearing `montage` because one of
            // them moved. The label is not what protects the tile —
            // `PostLayout.available` refuses mosaic for any video count above
            // zero, and the filter directly above guarantees every surviving
            // clip carries a trim and is therefore counted — so calling the
            // bag a story bought nothing and cost the truth about what it is.
            if prepared[index].spec.archetype == .photoDump,
               assets.contains(where: { $0.mediaType == .video }),
               RuleSwitches.isDisabled("rank.monthBagHonesty")
                || !prepared[index].spec.provenance.clusterID.contains(":merged") {
                prepared[index].spec.archetype = .montage
            }
            if foreignCluster {
                // The post is no longer purely a telling of its own cluster,
                // and must eventually SAY so: `M2Pipeline` drops a retained
                // post whose frames are not all selectable in its provenance
                // cluster, so a folded post that kept its cluster ID would be
                // thrown away and rebuilt on every incremental pass and the
                // reader would watch it move — the same reason
                // `mergeThinMonthTellings` renames its base.
                //
                // But NOT YET. `absorbStrandedFrames` runs next and refuses
                // any post whose provenance cluster no longer matches its
                // candidate's, so renaming here silently switched absorption
                // off for exactly the posts that had just swallowed a whole
                // telling — measured, seven vouched frames stayed stranded in
                // one zoo day alone and the pass cost 7 must clusters. The
                // caller renames after absorption has run.
                outcome.renamedIndices.append(index)
                prepared[index].spec.provenance.eventIDs = events.sorted()
            }
            refreshCaptionAfterTrim(
                &prepared[index],
                assetsByID: assetsByID,
                context: context
            )
        }

        guard !dropped.isEmpty else { return outcome }
        selected = selected.enumerated()
            .filter { !dropped.contains($0.offset) }
            .map(\.element)
        return outcome
    }

    /// The subject clause's distance, measured off this library rather than
    /// typed. `nil` when the library cannot say and the constant stands.
    private static func measuredAttachBar(context: RankingContext) -> Double? {
        guard !RuleSwitches.isDisabled("rank.coherenceBarFromRoll") else { return nil }
        let rarity = context.configuration.coherenceAttachRarity
        guard rarity > 0 else { return nil }
        return PostCoherence.attachDistanceBar(
            frames: libraryFrames(context: context, requiringVector: true),
            rarity: rarity,
            replacing: context.configuration.coherenceAttachDistance
        )
    }

    /// Every scored frame in the LIBRARY, as the relation reads them.
    ///
    /// Not the feed: the population the question is about is "two photographs
    /// this reader took", and sampling it from the posts the ranker happens
    /// to be holding would let the feed's own shape set the bars that decide
    /// the feed's shape.
    static func libraryFrames(
        context: RankingContext,
        requiringVector: Bool
    ) -> [PostCoherence.Frame] {
        var frames: [PostCoherence.Frame] = []
        frames.reserveCapacity(context.signals.count)
        for asset in context.assets {
            let vector = context.signals[asset.stableID]?.featureVector ?? []
            if requiringVector, vector.isEmpty { continue }
            let zone = ReplayMath.timeZone(for: asset, fallback: context.deviceTimeZone)
            let parts = ReplayMath.localComponents(
                asset.creationDate, timeZone: zone, components: [.year, .month, .day]
            )
            frames.append(
                PostCoherence.Frame(
                    dayKey: String(
                        format: "%04d-%02d-%02d",
                        parts.year ?? 0, parts.month ?? 0, parts.day ?? 0
                    ),
                    date: asset.creationDate,
                    vector: vector,
                    eventKey: context.eventOfAsset[asset.stableID] ?? ""
                )
            )
        }
        return frames
    }

    private static func mergeThinMonthTellings(
        selected: inout [Int],
        prepared: inout [PreparedPost],
        assetsByID: [String: AssetRecord],
        attachBar: Double,
        partitions: KindPartitionLedger,
        pageLaw: PageLaw,
        context: RankingContext
    ) -> MonthMergeOutcome {
        var outcome = MonthMergeOutcome()
        guard !RuleSwitches.isDisabled("rank.monthMerge") else { return outcome }
        let runLength = context.configuration.leftoverRunLength
        guard runLength > 0 else { return outcome }
        // WHAT THE FEED CAN FILL A PAGE WITH, read off the live page menu
        // rather than off `PostLayout.mosaicMinimumFrames` — a constant from
        // the era when a page was a POST. The number is the same three, and now
        // it is the same three the packer's own split rule uses (`splitCap`'s
        // floor): the smallest tiled page the menu offers.
        let pageFloor = PageShape.tiles.capacity.min() ?? 3
        // A telling may not outgrow the ceiling the dump archetype already
        // lives under, so an unusually thin month becomes several month
        // tellings rather than one unreadable catalogue. Chunking, never
        // truncation — dropping the overflow would be exactly the coverage
        // loss this pass exists to avoid.
        let ceiling = max(pageFloor, context.configuration.photoDumpMaximumFrames)

        // THE OPENING IS NOT LEFTOVERS. `spreadRepetition` says it first and
        // for the same reason: the opening is a designed sequence, chosen by
        // the beam search against month, lens and era diversity, and this pass
        // runs after selection with no view of that design. Merging inside it
        // rewrites five separately-chosen posts into five collections of one
        // shape, and once the merge stopped lying about its lens the
        // consequence became visible — `replay-eval`'s newborn-burst scenario
        // failed opening-five lens diversity with 1 lens where the inherited
        // lenses had been supplying five. The diversity was never real; the
        // assertion was reading the lie. No bag on the reference roll opens
        // near the feed's head, so this costs that feed nothing.
        let opening = RuleSwitches.isDisabled("rank.monthBagHonesty")
            ? 0
            : min(selected.count, max(0, context.configuration.openingCount))
        let tooSmallForAPage = selected.enumerated().map { position, index in
            guard position >= opening else { return false }
            // A KIND IS NEVER BAGGED. A month bag is where frames that
            // attached to NOTHING end up, and a kind is the opposite object:
            // a member of a partition the pool itself discovered. Two thin
            // siblings landing in one bag would rebuild the very cut
            // kind-split made, in a post that claims to be a month; and a
            // thin kind that genuinely cannot stand is rule 1's case, where
            // its occasion resolves back to the whole telling instead of
            // dissolving half a partition into the calendar.
            guard !partitions.isKindTelling(at: index, prepared: prepared)
            else { return false }
            // AND "TOO SMALL FOR A PAGE" IS ASKED OF THE PAGE, not of a frame
            // count alone. The retired constant said three, and a pair of
            // LANDSCAPE frames is a `band` — one page, the shape the packer
            // was written to give them — so the wall was bagging posts the feed
            // draws perfectly well. The live question is whether this post's
            // own plan ever puts two frames on one page; a post that does is a
            // page, whatever its frame count. The count still bounds it, at the
            // roll's own density (`rollFramesPerPage`, two frames to a page),
            // so a long carousel of mixed orientations is not swept in for
            // arriving on held looks.
            //
            // ONE BOUND, NOT TWO. This used to read `frames < pageFloor &&
            // frames <= rollFramesPerPage`, and while the mosaic menu's
            // smallest page was three those said the same thing: one or two
            // frames. The 0822 vocabulary's smallest page is TWO, so the first
            // clause quietly became "one frame only" and the rule stopped
            // bagging anything — a redundant guard turning into the whole
            // guard the moment a number under it moved. The bound the comment
            // above argues for is the roll's own density, and it is the one
            // that stays.
            let frames = Set(prepared[index].spec.orderedAssetIDs).count
            guard frames > 0,
                  frames <= PagePacker.rollFramesPerPage else { return false }
            return pageLaw.pages(of: prepared[index].spec)
                .allSatisfy { $0.assetIDs.count <= 1 }
        }
        var thinByMonth: [String: [Int]] = [:]
        var position = 0
        while position < tooSmallForAPage.count {
            guard tooSmallForAPage[position] else {
                position += 1
                continue
            }
            var end = position
            while end < tooSmallForAPage.count, tooSmallForAPage[end] { end += 1 }
            if end - position >= runLength {
                for inRun in position..<end {
                    thinByMonth[
                        representativeMonth(
                            prepared[selected[inRun]].spec,
                            assetsByID: assetsByID,
                            timeZone: context.deviceTimeZone
                        ),
                        default: []
                    ].append(inRun)
                }
            }
            position = end
        }
        var absorbedPositions: Set<Int> = []
        for (month, monthPositions) in thinByMonth.sorted(by: { $0.key < $1.key }) {
            guard monthPositions.count >= 2 else { continue }
            // A BAG MAY ONLY BIND ON MORE THAN THE CALENDAR.
            //
            // The membership rule used to be the month string and nothing
            // else: no place, no subject, no visual relation, no capture-day
            // proximity. That is where the owner's "June, worth keeping" came
            // from — two home selfies from June 1, a plate of food from June 22
            // and a rock from June 23. Measured on his own frames: the selfies
            // sit in place cell 319/-113 and the other two in 187/-611, a
            // continent apart, and the embedding puts them 1.08-1.21 from each
            // other, at or past the MEDIAN distance of two random frames from
            // his roll. Four strangers wearing a curator's headline, and the
            // only thing they shared was the calendar. Under the ladder below
            // that post is never minted: the selfies are alone in their cell,
            // the plate and the rock share a cell but make two frames against a
            // page floor of three, and nothing binds across.
            //
            // So the month is now the OUTER partition, never the binding: a
            // bag forms on the tightest key its members actually share, and a
            // post that shares nothing with anyone stays the thin post it was.
            // Coverage may drop a little and that is the intended trade — the
            // frames are not deleted, they simply wait for a telling they match
            // instead of being force-mixed into one they do not.
            let bags = monthBagGroups(
                monthPositions,
                selected: selected,
                prepared: prepared,
                assetsByID: assetsByID,
                attachBar: attachBar,
                context: context
            )
            for positions in bags {
            guard positions.count >= 2 else { continue }
            var chunk: [Int] = []
            var chunkFrames = 0
            func flush() {
                defer { chunk = []; chunkFrames = 0 }
                guard chunk.count >= 2, chunkFrames >= pageFloor else { return }
                let base = chunk[0]
                let others = Array(chunk.dropFirst())
                guard mergeInto(
                    basePosition: base,
                    otherPositions: others,
                    month: month,
                    selected: selected,
                    prepared: &prepared,
                    assetsByID: assetsByID,
                    context: context
                ) else { return }
                outcome.merged += 1
                outcome.frames += chunkFrames
                for position in others {
                    absorbedPositions.insert(position)
                    outcome.absorbedIndices.append(selected[position])
                }
            }
            for position in positions {
                let frames = Set(prepared[selected[position]].spec.orderedAssetIDs).count
                if chunkFrames + frames > ceiling { flush() }
                chunk.append(position)
                chunkFrames += frames
            }
            flush()
            }
        }
        guard !absorbedPositions.isEmpty else { return outcome }
        selected = selected.enumerated()
            .filter { !absorbedPositions.contains($0.offset) }
            .map(\.element)
        return outcome
    }

    /// THE BAG'S MEMBERSHIP RULE, TIGHTEST KEY FIRST AND THE MONTH LAST.
    ///
    /// A leftover collector has to bind on SOMETHING, and the month is what it
    /// bound on: a calendar string, which two photographs share by accident of
    /// when they were taken and by nothing else. The rungs below are the keys
    /// the roll itself supplies, asked in order of how much they claim:
    ///
    ///  1. **the same place cell** — a coordinate is a fact, and two frames
    ///     from one place in one month are a place, not a month;
    ///  2. **the same discovered subject** — `RecurringSubjectBudget` already
    ///     computes what a post is majority about, from labels this roll
    ///     produced rather than from a typed taxonomy;
    ///  3. **the same look** — the roll-read attach bar, the identical number
    ///     `PostCoherence` uses, so there is one distance in the system rather
    ///     than two. Posts link when their nearest frames are that alike, and
    ///     the bag is a connected component of that relation.
    ///
    /// A position that binds at a rung leaves with that rung's group; the rest
    /// fall through. Nothing falls through the last rung into a month bag —
    /// that is the whole change. What is left stays the thin post it already
    /// was, which is the outcome the owner asked for: leave the odd frame out
    /// rather than force-mix it, and let it wait for a telling it matches.
    ///
    /// Returned groups are in a deterministic order (rung, then first position)
    /// and each group keeps its members in selection order, because the first
    /// member becomes the bag's base and the feed is compared run to run.
    private static func monthBagGroups(
        _ positions: [Int],
        selected: [Int],
        prepared: [PreparedPost],
        assetsByID: [String: AssetRecord],
        attachBar: Double,
        context: RankingContext
    ) -> [[Int]] {
        guard !RuleSwitches.isDisabled("rank.monthBagBindsBeyondCalendar") else {
            return [positions]
        }
        func assets(_ position: Int) -> [AssetRecord] {
            prepared[selected[position]].spec.orderedAssetIDs.compactMap {
                assetsByID[$0]
            }
        }
        // RUNG 1 — the place cell a post is majority shot in, or nothing.
        //
        // Majority rather than any-frame: one geotagged frame out of four says
        // where that frame was, not where the post was. A post with no readable
        // coordinate simply does not bind here; it is not evidence against it.
        func placeKey(_ position: Int) -> String? {
            var cells: [String: Int] = [:]
            var located = 0
            for asset in assets(position) {
                guard let coordinate = asset.coordinate,
                      ReplayGeography.isValid(coordinate)
                else { continue }
                located += 1
                cells[
                    ReplayMath.placeKey(
                        for: coordinate,
                        gridDegrees: context.configuration.placeGridDegrees
                    ),
                    default: 0
                ] += 1
            }
            guard located > 0,
                  let dominant = cells.max(by: {
                      $0.value == $1.value ? $0.key > $1.key : $0.value < $1.value
                  }),
                  dominant.value * 2 >= located
            else { return nil }
            return dominant.key
        }
        // RUNG 2 — the subject the post is majority about, discovered.
        func subjectKey(_ position: Int) -> String? {
            let post = prepared[selected[position]]
            return RecurringSubjectBudget.majorityKey(
                clusterID: post.spec.provenance.clusterID,
                assetIDs: post.spec.orderedAssetIDs,
                signals: context.signals
            )
        }
        var groups: [[Int]] = []
        var remaining = positions
        for key in [placeKey, subjectKey] {
            var buckets: [String: [Int]] = [:]
            var unbound: [Int] = []
            for position in remaining {
                if let value = key(position) {
                    buckets[value, default: []].append(position)
                } else {
                    unbound.append(position)
                }
            }
            for (_, bucket) in buckets.sorted(by: { $0.key < $1.key }) {
                if bucket.count >= 2 {
                    groups.append(
                        bucket
                    )
                } else {
                    unbound.append(contentsOf: bucket)
                }
            }
            remaining = unbound.sorted()
        }
        // RUNG 3 — the look, at the same bar the coherence relation uses.
        //
        // Two posts link when their CLOSEST frames are that alike. Closest and
        // not average: a post is a handful of frames and averaging them over a
        // 768-d space measures nothing anybody sees.
        if attachBar > 0, remaining.count >= 2 {
            let vectors = remaining.map { position in
                assets(position).compactMap {
                    let vector = context.signals[$0.stableID]?.featureVector ?? []
                    return vector.isEmpty ? nil : vector
                }
            }
            var parent = Array(remaining.indices)
            func find(_ value: Int) -> Int {
                var value = value
                while parent[value] != value {
                    parent[value] = parent[parent[value]]
                    value = parent[value]
                }
                return value
            }
            for a in remaining.indices {
                for b in (a + 1)..<remaining.count where find(a) != find(b) {
                    var linked = false
                    outer: for lhs in vectors[a] {
                        for rhs in vectors[b] {
                            if let distance = ReplayMath.vectorDistance(lhs, rhs),
                               distance <= attachBar {
                                linked = true
                                break outer
                            }
                        }
                    }
                    guard linked else { continue }
                    let (rootA, rootB) = (find(a), find(b))
                    parent[max(rootA, rootB)] = min(rootA, rootB)
                }
            }
            var byRoot: [Int: [Int]] = [:]
            for offset in remaining.indices {
                byRoot[find(offset), default: []].append(remaining[offset])
            }
            for (_, bucket) in byRoot.sorted(by: { $0.key < $1.key })
            where bucket.count >= 2 {
                groups.append(
                    bucket
                )
            }
        }
        return groups
    }

    /// Fold `otherPositions`' media into the post at `basePosition`, and
    /// rewrite the caption so it speaks for what the post now holds.
    ///
    /// The base is the group's best-ranked member, so the merged telling keeps
    /// a real candidate's identity, provenance and slot — the reader sees the
    /// month arrive where its strongest single frame would have arrived, only
    /// carrying the rest of the month with it.
    private static func mergeInto(
        basePosition: Int,
        otherPositions: [Int],
        month: String,
        selected: [Int],
        prepared: inout [PreparedPost],
        assetsByID: [String: AssetRecord],
        context: RankingContext
    ) -> Bool {
        let baseIndex = selected[basePosition]
        let contributorIndices = [baseIndex] + otherPositions.map { selected[$0] }
        var seen: Set<String> = []
        var assetIDs: [String] = []
        for index in contributorIndices {
            for id in prepared[index].spec.orderedAssetIDs where seen.insert(id).inserted {
                assetIDs.append(id)
            }
        }
        let assets = assetIDs.compactMap { assetsByID[$0] }
        guard assets.count == assetIDs.count, assets.count >= 2 else { return false }
        let sortedAssets = assets.sorted {
            $0.creationDate == $1.creationDate
                ? $0.stableID < $1.stableID
                : $0.creationDate < $1.creationDate
        }
        assetIDs = sortedAssets.map(\.stableID)

        // A DUMP, ALWAYS. `photoDump` is the only archetype that reaches
        // `PostLayout.mosaic`, and the tiled page is the whole point: it is
        // what turns a run of held single frames into one page the eye takes
        // in at a glance. Falling back to `montage` the moment one clip
        // joined was belt-and-braces against a tile holding a frozen clip,
        // and `PostLayout.available` now refuses that itself — video excludes
        // mosaic from the menu entirely, as does a frame set that will not
        // tile. What the fallback bought instead was the eye's worst bag:
        // twenty-four unrelated leftovers drawn as twenty-four full pages
        // because one of them moved. A bag that cannot tile is a
        // `photoDump/carousel`; it is never a montage of unrelated things.
        let archetype: PostArchetype = .photoDump

        var cropRects: [String: NormalizedRect] = [:]
        var videoTrims: [String: VideoTrim] = [:]
        var events: Set<String> = []
        var cohesion = Double.infinity
        var contributorInputs: [CaptionInputs] = []
        for index in contributorIndices {
            cropRects.merge(prepared[index].spec.cropRects) { current, _ in current }
            videoTrims.merge(prepared[index].spec.videoTrims) { current, _ in current }
            events.formUnion(prepared[index].spec.provenance.eventIDs ?? [])
            events.formUnion(prepared[index].candidate.eventIDs ?? [])
            cohesion = min(cohesion, prepared[index].spec.cohesionScore)
            contributorInputs.append(prepared[index].candidate.captionInputs)
        }

        // THE MERGE IS REFUSABLE NOW. Both of these were already computed and
        // then compared to nothing, which made this pass unrejectable by
        // construction — and the reference feed shipped the consequence: a
        // bag named after April carrying June, and bags running 4.3% never-
        // frames against the feed's 2.4%. A refused chunk simply stays the
        // thin singles it already was, and the ablation (§1.3 of the
        // architecture report) measured the price of thin singles as shape
        // economy, not coverage — so refusing the WORST bags is cheap.
        if !RuleSwitches.isDisabled("rank.monthBagHonesty") {
            let floor = context.configuration.monthBagMinimumCohesion
            if floor >= 0, cohesion.isFinite, cohesion < floor { return false }
            let maximumSpan = context.configuration.monthBagMaximumSpanDays
            if maximumSpan > 0,
               let earliest = sortedAssets.first?.creationDate,
               let latest = sortedAssets.last?.creationDate,
               latest.timeIntervalSince(earliest)
                > Double(maximumSpan) * 24 * 3600 {
                return false
            }
        }

        prepared[baseIndex].spec.orderedAssetIDs = assetIDs
        prepared[baseIndex].spec.archetype = archetype
        // The merge is the one pass that GROWS a frame set, so the tiling
        // agreement computed at generation no longer describes it — a month
        // bag of unrelated things is exactly where a stray landscape frame
        // arrives. Recomputed from the merged records, which this pass holds.
        prepared[baseIndex].spec.tileDimensionsAgree = PostLayout.framesTile(
            dimensions: assets.map { ($0.pixelWidth, $0.pixelHeight) }
        )
        prepared[baseIndex].spec.cropRects = cropRects.filter { assetIDs.contains($0.key) }
        prepared[baseIndex].spec.videoTrims = videoTrims.filter { assetIDs.contains($0.key) }
        prepared[baseIndex].spec.provenance.eventIDs = events.isEmpty
            ? prepared[baseIndex].spec.provenance.eventIDs
            : events.sorted()
        // The post is no longer a telling OF the base's cluster, and saying it
        // is has a concrete cost: the pipeline drops a retained post whose
        // frames are not all selectable in its provenance cluster
        // (`M2Pipeline`), so a merged telling that kept the base's cluster ID
        // would be thrown away and rebuilt on every incremental pass — the
        // reader would watch it move. A month telling is named after its month,
        // exactly as the generation-side `month:<key>:footnotes` buckets are,
        // and inherits their established behaviour under re-ranking.
        prepared[baseIndex].spec.provenance.clusterID = "month:\(month):merged"
        // AND THE LENS WITH IT. The cluster id and the archetype were rewritten
        // here from the first version; the lens was not, and it is the field
        // every offline instrument reads. So the reference feed shipped a bag
        // spanning 340 days reporting lens `day`, and a whole night went into
        // diagnosing a broken day lens that was never involved. A bag samples
        // a month the way a season telling samples a season — it is the only
        // lens in the vocabulary that means "a stretch of time, not an
        // occasion", and `RankingPolicy.formLedgerLenses` carries it so the
        // bag keeps the ledger and spacing behaviour it had while it was
        // mislabelled.
        if !RuleSwitches.isDisabled("rank.monthBagHonesty") {
            prepared[baseIndex].spec.provenance.lens = .season
        }
        prepared[baseIndex].spec.cohesionScore = cohesion.isFinite ? cohesion : 0
        refreshCaptionAfterMerge(
            &prepared[baseIndex],
            contributors: contributorInputs,
            assetsByID: assetsByID,
            context: context
        )
        return true
    }

    /// Rewrite a merged telling's caption from the frames it now holds.
    ///
    /// `refreshCaptionAfterTrim` is the same idea in the other direction, and
    /// most of its work — endpoints, zones, after-dark, per-member months,
    /// people and clip counts — is derivation from the member list and applies
    /// unchanged. What a merge additionally invalidates is every fact scoped
    /// to ONE occasion, because the post is no longer about one: a weekday, a
    /// holiday and a venue are all claims a month-scale collection cannot
    /// make. They are dropped rather than re-derived; a loose-ends post that
    /// speaks in months is honest, and the calendar copy the resolver falls
    /// back to is exactly the "September, unfiltered" shape the
    /// generation-side month buckets already ship.
    ///
    /// Subject words survive only if they still describe the post. The test is
    /// the 40%-of-frames floor generation uses, applied as a FILTER over the
    /// words the contributors already earned — it can drop a claim, never
    /// invent one, so no merged caption can name a subject that the merge
    /// itself demoted to a minority.
    private static func refreshCaptionAfterMerge(
        _ prepared: inout PreparedPost,
        contributors: [CaptionInputs],
        assetsByID: [String: AssetRecord],
        context: RankingContext
    ) {
        let members = prepared.spec.orderedAssetIDs.compactMap { assetsByID[$0] }
        // CHRONOLOGICAL ENDPOINTS, NOT THE RUNNING ORDER.
        //
        // `orderedAssetIDs` is the order the page DRAWS in — the hero leads —
        // and on the reference feed 59 of 175 posts open on a frame that is
        // not their earliest. Reading `members.first` as "start" therefore
        // dates a post by whichever photograph won the front tile, which is
        // how "May to March" and a negative `spanSeconds` become reachable.
        // `refreshCaptionAfterTrim` and `M2PostGeneration` have always sorted;
        // this path was the odd one out. `leadFaceCount` below deliberately
        // still reads `members.first`, because that one IS about the frame the
        // page opens on.
        let chronological = members.sorted {
            $0.creationDate == $1.creationDate
                ? $0.stableID < $1.stableID
                : $0.creationDate < $1.creationDate
        }
        guard let earliest = chronological.first,
              let latest = chronological.last else { return }
        var inputs = prepared.candidate.captionInputs
        inputs.assetCount = members.count
        inputs.startDate = earliest.creationDate
        inputs.endDate = latest.creationDate

        // Same witness-of-last-resort as `refreshCaptionAfterTrim`: without it
        // a zoneless member's clock decays to the device zone here too.
        let resolvedZone = inputs.startTimeZoneIdentifier
            ?? inputs.endTimeZoneIdentifier
        let timeFacts = CaptionTimeResolver.resolve(
            members: members,
            deviceTimeZone: context.deviceTimeZone,
            neighborZoneIdentifier: { _ in resolvedZone }
        )
        inputs.startTimeZoneIdentifier =
            timeFacts.startZoneIdentifier ?? inputs.startTimeZoneIdentifier
        inputs.endTimeZoneIdentifier =
            timeFacts.endZoneIdentifier ?? inputs.endTimeZoneIdentifier
        inputs.isAfterDark = timeFacts.isAfterDark
        inputs.hasFramePastMidnight = timeFacts.hasFramePastMidnight
        inputs.memberLocalYearMonths = timeFacts.memberLocalYearMonths
        let videos = members.filter { $0.mediaType == .video }
        inputs.videoCount = videos.count
        inputs.longestVideoSeconds = videos.map(\.duration).max() ?? 0
        inputs.peopleCount = members
            .compactMap { context.signals[$0.stableID]?.faceCount }
            .max() ?? 0
        inputs.largestFaceArea = members
            .compactMap { context.signals[$0.stableID]?.faceRects }
            .flatMap { $0 }
            .map { $0.width * $0.height }
            .max() ?? 0
        inputs.leadFaceCount = members.first
            .flatMap { context.signals[$0.stableID]?.faceCount } ?? 0
        inputs.favouriteCount = members.filter(\.isFavorite).count
        inputs.spanSeconds = latest.creationDate
            .timeIntervalSince(earliest.creationDate)
        let years = Set(members.map {
            Calendar(identifier: .gregorian).component(.year, from: $0.creationDate)
        })
        inputs.anniversaryYears = years.count > 1
            ? (years.max() ?? 0) - (years.min() ?? 0)
            : nil

        // One occasion's facts, on a post that may now be several.
        CaptionOccasionFacts.restate(&inputs)
        if TimePlaceCaption.localDays(inputs) > 1 { inputs.venueName = nil }
        // A place survives only if every contributor was already speaking
        // about it. One geotagged member does not put the whole month there.
        let places = Set(contributors.map { $0.placeName ?? "" })
        inputs.placeName = places.count == 1 ? contributors[0].placeName : nil
        inputs.placeWasRead = inputs.placeName != nil
            && contributors.allSatisfy(\.placeWasRead)
        // The name on the certificate belongs to the post that shows the
        // certificate. A merge that pulls in a second occasion is no longer
        // that post, and "my name, in print" over a month of other afternoons
        // is the anchor talking.
        inputs.ownerNameInFrame = !contributors.isEmpty
            && contributors.allSatisfy(\.ownerNameInFrame)
        // WHERE THE MERGED POST WAS, re-asked of every frame it now holds.
        //
        // A bag that pulled in a second occasion is usually no longer at one
        // place, and "we were here once" over a month of afternoons is the
        // anchor talking. `PlaceIdentity.facts` refuses on exactly that —
        // frames that disagree get no claim — so asking it is both the drop
        // and the keep, and a merge that really did assemble one place still
        // gets its claim.
        inputs.apply(
            placeFacts: context.placeIdentity.facts(
                for: members, deviceTimeZone: context.deviceTimeZone
            )
        )

        var frameCounts: [String: Int] = [:]
        for asset in members {
            for entry in context.signals[asset.stableID]?.sceneLabels ?? []
            where entry.confidence >= 0.3 {
                frameCounts[entry.label, default: 0] += 1
            }
        }
        let honestFloor = max(2, Int((Double(members.count) * 0.4).rounded(.up)))
        var kept: [String] = []
        var seenLabel: Set<String> = []
        for label in contributors.flatMap(\.labels)
        where seenLabel.insert(label).inserted
            && frameCounts[label, default: 0] >= honestFloor {
            kept.append(label)
        }
        inputs.labels = Array(kept.prefix(6))
        // The drops above are what a merge may keep on the contributors' word
        // alone. With a gazetteer the merged frames answer for themselves: two
        // afternoons in one city are still in that city, whatever two
        // different stadiums they used to print.
        context.placeNamer?.rename(&inputs, for: members)

        restamp(&prepared, from: inputs)
    }

    /// EVERY OCCASION FACT ON A LIFTED PART, RE-DERIVED FROM THE PART'S OWN
    /// FRAMES.
    ///
    /// A part is a strict subset of a bag that was found not to be one thing,
    /// so a fact the bag holds is a fact about frames the part may not
    /// contain. `refreshCaptionAfterMerge` re-derives the arithmetic — counts,
    /// dates, faces, labels — and the facts of the day. The rest it takes on
    /// its contributors' word, and a part's only contributor is the bag. The
    /// reference feed once shipped a photograph taken **2024-08-19** alone
    /// under the headline *"the fourth of july, documented"*, beside the
    /// July-4th frame it was cut away from, wearing the identical words.
    ///
    /// That is this branch's own bug class in the one place it did not look —
    /// the same failure as the nine-frame, two-day post whose subhead claimed
    /// "same year, same place, same day", and the same remedy: derive from
    /// what the post CURRENTLY holds rather than from how it got there.
    ///
    /// Re-derived, never merely cleared, wherever the fact is a pure function
    /// of the part's own frames — so a part whose frames really are on
    /// Christmas Day still gets to say so.
    ///
    /// THE PLACE IS ONLY DROPPED HERE. A part is by construction the frames
    /// that attached to nothing at that occasion, so the bag's stadium and the
    /// bag's town are precisely the claims it may not inherit. The merge
    /// refresh every caller runs next asks `PlaceNamer` about the part's own
    /// frames, and gives back the name they really carry.
    private static func rederiveOccasionFactsForPart(
        _ inputs: inout CaptionInputs,
        frames: [AssetRecord],
        context: RankingContext
    ) {
        guard !frames.isEmpty else { return }
        // Chronological, not delivered order. The lead frame of a post is the
        // hero and not its earliest — 59 of the reference feed's 175 posts
        // open on a frame that is not their first — so "the part's day" has to
        // be read off the calendar and not off the running order.
        let sorted = frames.sorted {
            $0.creationDate == $1.creationDate
                ? $0.stableID < $1.stableID
                : $0.creationDate < $1.creationDate
        }
        guard let earliest = sorted.first, let latest = sorted.last else { return }
        let anchorZone = ReplayMath.timeZone(
            for: earliest, fallback: context.deviceTimeZone
        )
        // The season the part's own anchor day falls in. Inherited, it is the
        // CLUSTER's season, and a residue bucket spans a quarter.
        inputs.season = ReplayMath.season(
            for: earliest.creationDate,
            timeZone: anchorZone,
            latitude: earliest.coordinate?.latitude
        ).0
        // See the note above.
        inputs.venueName = nil
        // What the part's OWN frames print about themselves. The whole
        // admission argument in `RecognizedTextGate` is a claim about a POST —
        // several independent reads of the same post agreeing — so it has to
        // be re-asked of the frames the part actually ships, exactly as the
        // trim refresh re-asks it. A pin the owner dropped on the cluster is
        // not re-derivable here and is left alone; `placeWasRead` is what
        // separates the two.
        let reading = RecognizedTextGate.read(
            frames: sorted.map { asset in
                RecognizedTextGate.Frame(
                    lines: context.signals[asset.stableID]?.recognizedText ?? [],
                    mayBeSpokenAbout: SavedContentProvenance.mayDescribe(asset)
                )
            },
            ownerNames: context.ownerNames
        )
        if inputs.placeWasRead {
            inputs.placeName = reading.placeName
            inputs.placeWasRead = reading.placeName != nil
        } else {
            // A resolver place is a fact about the BAG's geotagged members,
            // and a part is by construction the frames that attached to
            // nothing there: a stadium's name used to ride onto a photograph
            // of somebody's sofa.
            inputs.placeName = nil
        }
        inputs.ownerNameInFrame = reading.ownerNameInFrame
        // WHERE THE BAG WAS IS NOT WHERE THE PART WAS.
        //
        // A part is by construction the frames that attached to nothing at
        // that occasion, so the bag's relation was resolved from frames the
        // part may not hold — including the geotagged ones, which are the
        // whole evidence for it. The ordinal and the homecoming are worse
        // still: both are facts about the anchor DAY, and a lifted part
        // routinely has a different one.
        //
        // Re-derived from the part's own frames, in the same spirit as the
        // weekday and the season above. `subjectDayCount` below stays nil
        // because `labelDayCounts` genuinely is unreachable from here; the
        // roll's places are not — ranking carries them.
        inputs.apply(
            placeFacts: context.placeIdentity.facts(
                for: sorted, deviceTimeZone: context.deviceTimeZone
            )
        )
        // The shape of the taking, over the part's own instants. Inherited,
        // `tightestBurstCount` is a count of frames the part may not hold, and
        // the writer reads it against `assetCount`: a nine-frame burst
        // inherited by a one-frame part clears both of the burst branch's
        // tests and captions a single photograph "the same shot, over and
        // over".
        var tightestBurstCount = 1
        var windowStart = 0
        let instants = sorted.map(\.creationDate)
        for index in instants.indices {
            while instants[index]
                .timeIntervalSince(instants[windowStart]) > 180 {
                windowStart += 1
            }
            tightestBurstCount = max(tightestBurstCount, index - windowStart + 1)
        }
        inputs.tightestBurstCount = tightestBurstCount
        // Seconds the player will actually run, for the part's own clips.
        inputs.playedVideoSeconds = sorted
            .filter { $0.mediaType == .video }
            .map { min(4, max(0, $0.duration)) }
            .reduce(0, +)
        // The rarity of the subject word is a fact about a LABEL, and the
        // merge refresh below re-filters the label list against the part's own
        // frames — so the word this number was computed for may not survive.
        // `labelDayCounts` lives on the generation context and is not
        // reachable from ranking, so the honest answer is that the part does
        // not know, and "the only castle day in here" is unavailable to it.
        inputs.subjectDayCount = nil
        // Belt and braces: the merge refresh re-derives these from
        // `members.first`/`.last`, which is the DELIVERED order. Setting them
        // here from the chronological endpoints means a part is never handed a
        // span that runs backwards even if that call changes.
        inputs.startDate = earliest.creationDate
        inputs.endDate = latest.creationDate
    }

    struct CoherenceSplitOutcome {
        var examined = 0
        var flagged = 0
        var parts = 0
        var framesMoved = 0
        var strandedSingletons = 0
        var unsplittable = 0
        /// Pages of loose ends that were about more than one thing, and what
        /// became of the frames that did not belong. See `looseEndThings`.
        var mixedPages = 0
        var strangersPosted = 0
        var strangersGone = 0
        /// Posts the proportion test PASSED and the day-disjointness test
        /// convicted — the "Great America" class, one occasion wearing another
        /// occasion's frames at a share too large to trip `dominantShare`.
        var dayDisjointOnly = 0
        /// How many of the minted parts would have been welcome in a post the
        /// feed already holds, by the full ATTACH relation and by its temporal
        /// clause alone. See `honestHomes`.
        var rehomable = 0
        var rehomableByDay = 0
        /// Parts the publication verdict would have declined, judged at the
        /// mint and never lifted — their frames stay in the anchor.
        var refusedAtMint = 0
        /// WHICH ARM DID IT, and how often — including the arms that fired and
        /// were then overruled by a mercy.
        ///
        /// The mint's court used to be a reduced one (see
        /// `PostVerdict.Context`) and nothing recorded what it decided, so the
        /// inverted favourite mercy — a starred frame refused HERE that the
        /// exit would spare — was invisible by construction. The exit ruling
        /// has published its arm tally since it was written; the mint's is the
        /// same instrument at the other end of the same gate, and the two
        /// tallies are how "mint and exit agree" stops being a claim.
        var mintArms = PostVerdict.ArmTally()
        var mintedIndices: [Int] = []
    }

    /// SPLIT THE UNIONS OF STRANGERS. Delete nothing.
    ///
    /// Three stacked defects let a post become a union of unrelated islands
    /// with nothing to stop it, and each was measured:
    ///
    /// 1. `M2PostGeneration`'s `cluster.cohesionScore ?? 1` — a cluster that
    ///    never met the judge defaults to PERFECT and sails through the gate.
    ///    64 of the owner's 135 shipped posts are in that state.
    /// 2. `M2Cohesion`'s score is the mean fit of the SURVIVORS after
    ///    demotion. A bag cannot fail a test whose denominator it shrinks.
    /// 3. `mergeInto` takes a bag's cohesion as `min` over its CONTRIBUTORS
    ///    and never over its own merged frame set. Most contributors are one
    ///    and two-frame posts sitting at 1.0, so `monthBagMinimumCohesion`
    ///    can essentially never fire.
    ///
    /// So this pass does not ask the cohesion score anything. It reads the
    /// post's FINAL frame set — after the month merge, after absorption,
    /// after the budget wall's folds, which is the only point at which that
    /// set is settled — and applies `PostCoherence` to it directly.
    ///
    /// **The re-shaping, and its one hard constraint.** Deleting the residue
    /// is forbidden and was priced: the frames a coherence rule would strip
    /// out of the reference feed carry 17 `must` clusters, and removing them
    /// takes must coverage from 337/360 to 320/360 — four points, straight
    /// through the gate. The bags are coverage-load-bearing. So:
    ///
    /// * the largest component KEEPS the post, its slot and its identity, and
    ///   re-derives its caption from the frames it actually still holds;
    /// * every other component of at least `coherenceMinimumPartFrames`
    ///   becomes its OWN post, `<cluster>:part-<k>`, captioned from its own
    ///   frames and inserted beside the anchor so the sequence pass can space
    ///   the two apart;
    /// * a frame attached to nothing stays with the anchor as a trailing
    ///   frame rather than being dropped.
    ///
    /// Coverage is conserved by construction: the parts are a PARTITION of
    /// the anchor's frames, so the feed holds exactly the frames it held
    /// before and one post per island instead of one post per bag. The prize
    /// is feed length, which the owner asked for by name.
    private static func splitIncoherentPosts(
        selected: inout [Int],
        prepared: inout [PreparedPost],
        descriptors: inout [StoryDescriptor],
        base: inout [RankedValue],
        candidateAssetSets: inout [Set<String>],
        candidateRecipes: inout [String],
        assetsByID: [String: AssetRecord],
        clustersByID: [String: ClusterCandidate],
        likedPosts: [PostSpec],
        depthScale: DepthScale,
        attachBar: Double,
        assetSubjectKeys: [String: String],
        context: RankingContext
    ) -> CoherenceSplitOutcome {
        var outcome = CoherenceSplitOutcome()
        guard !RuleSwitches.isDisabled("rank.coherenceSplit") else { return outcome }
        let dominantShare = context.configuration.coherenceDominantShare
        guard dominantShare > 0 else { return outcome }
        let attachHours = context.configuration.coherenceAttachHours
        let attachDistance = attachBar
        let minimumPart = max(2, context.configuration.coherenceMinimumPartFrames)
        // THE OPENING IS A DESIGNED SEQUENCE, and the same rule the month
        // merge follows applies here: a pass that runs after selection has no
        // view of the beam search's month/lens/era design, so it may add to
        // the feed but never insert inside its head.
        let opening = min(selected.count, max(0, context.configuration.openingCount))
        let trace = ProcessInfo.processInfo.environment["REPLAY_TRACE_COHERENCE"] != nil

        // THE MINT'S JUDGE, BUILT ONCE — see `PostVerdict.Context` for what
        // the reduced court it replaces was getting wrong. Lazily, because a
        // pass in which nothing is lifted must not pay for `CameraShapes`;
        // eagerly inside the loop is exactly the per-part `RollBars.measure`
        // this retires.
        var builtVerdictContext: PostVerdict.Context?
        func mintVerdictContext() -> PostVerdict.Context {
            if let builtVerdictContext { return builtVerdictContext }
            let built = PostVerdict.Context(
                signals: context.signals,
                assets: context.assets,
                faceAreaBar: context.faceAreaBar,
                worthByID: context.worthByID
            )
            builtVerdictContext = built
            return built
        }

        func dayKey(_ asset: AssetRecord) -> String {
            let zone = ReplayMath.timeZone(for: asset, fallback: context.deviceTimeZone)
            let parts = ReplayMath.localComponents(
                asset.creationDate, timeZone: zone, components: [.year, .month, .day]
            )
            return String(
                format: "%04d-%02d-%02d",
                parts.year ?? 0, parts.month ?? 0, parts.day ?? 0
            )
        }

        /// THE OCCASION CLAUSE IS NOT ASKED TWICE (H4).
        ///
        /// A telling the beat machinery already CUT has had this exact
        /// question asked and answered on the same clock: `subSceneChapters`
        /// divided the occasion at its pauses, and the beat budget decided how
        /// many of those beats become tellings. Handing the occasion key to
        /// the coherence relation there is double jeopardy — measured, it
        /// split two chapters of one New York day into `:part-1` siblings and
        /// took that occasion to FIVE tellings against his cap of three.
        ///
        /// So the event key travels for tellings nobody cut into beats — a day
        /// lens, an outing, a bag — which is exactly where his mixed bags
        /// live, and stays silent inside a chapter family, where the calendar
        /// clauses run as they always did. Same shape as the `:merged`
        /// exemption above and the same reason.
        func frame(_ asset: AssetRecord, occasionAware: Bool) -> PostCoherence.Frame {
            PostCoherence.Frame(
                dayKey: dayKey(asset),
                date: asset.creationDate,
                vector: context.signals[asset.stableID]?.featureVector ?? [],
                eventKey: occasionAware
                    ? (context.eventOfAsset[asset.stableID] ?? "")
                    : ""
            )
        }
        func frame(_ asset: AssetRecord) -> PostCoherence.Frame {
            frame(asset, occasionAware: false)
        }

        /// STEP 4 OF THE RULE, ASKED BUT NOT YET ACTED ON.
        ///
        /// A component the rule lifts out of a bag is, by construction, frames
        /// that attached to nothing in the post they were in. That says where
        /// they do NOT belong. It does not say they belong nowhere — the feed
        /// holds a hundred and fifty other posts, and one of them may be the
        /// occasion these frames were actually shot at.
        ///
        /// The test is the rule's own ATTACH, in the other direction: a part
        /// has an honest home in a post when host and part TOGETHER are ONE
        /// connected component. A part can never find its own anchor this way
        /// — if it attached to those frames it would not have been a separate
        /// component in the first place.
        ///
        /// ONE COMPONENT, not `isUnionOfStrangers == false`, and the difference
        /// is the whole measurement. That predicate passes a post whose largest
        /// component holds 70% of its frames and which carries no LONE frame,
        /// so a six-frame Christmas montage plus a two-frame pair from four
        /// years later reads as 75% dominant with no singleton and scores as
        /// one thing. Asked that way, thirteen of thirteen parts had a home and
        /// twelve of them wanted the same 2022 Christmas post. The predicate is
        /// right for the job it was calibrated on — deciding whether a post the
        /// pipeline BUILT is a bag — and wrong for asking whether two frames
        /// belong somewhere, which needs the relation itself.
        ///
        /// Counted, not performed, and counted TWO WAYS because the two answers
        /// disagree completely. See RESULTS.
        ///
        ///  * `attach` — the full relation. Finds a home for every part, and
        ///    the homes are the feed's biggest posts, because a 0.90 link into
        ///    a thirty-two frame collection is nearly certain to exist. The
        ///    relation was calibrated to hold a CLOSED set of ten frames
        ///    together; run in reverse over a hundred and fifty posts it is a
        ///    nearest-neighbour search with the threshold of a sanity check.
        ///  * `day` — the temporal clause alone, which is the clause that is a
        ///    fact rather than a similarity, and the one `budgetWall`'s
        ///    `foldIsHonest` already uses to decide where frames may go.
        func honestHomes(_ partIDs: [String], anchor: Int) -> (attach: Bool, day: Bool) {
            let partAssets = partIDs.compactMap { assetsByID[$0] }
            guard partAssets.count == partIDs.count else { return (false, false) }
            let partFrames = partAssets.map(frame)
            let partDays = Set(partAssets.map(dayKey))
            var attach = false
            var day = false
            for target in selected where target != anchor {
                // A part never re-homes into another part of the same bag —
                // that is the bag, reassembled.
                guard !prepared[target].spec.provenance.clusterID
                    .contains(":part-") else { continue }
                let hostIDs = prepared[target].spec.orderedAssetIDs
                let hostAssets = hostIDs.compactMap { assetsByID[$0] }
                guard hostAssets.count == hostIDs.count, !hostAssets.isEmpty
                else { continue }
                if !day, !Set(hostAssets.map(dayKey)).isDisjoint(with: partDays) {
                    day = true
                    if trace {
                        print(
                            "COHERENCE home(day) \(partIDs.joined(separator: ",")) -> "
                                + "\(prepared[target].spec.id) "
                                + "\"\(prepared[target].spec.headline)\""
                        )
                    }
                }
                if !attach {
                    let merged = PostCoherence.attachComponents(
                        frames: hostAssets.map(frame) + partFrames,
                        attachHours: attachHours,
                        attachDistance: attachDistance
                    )
                    if merged.count == 1 {
                        attach = true
                        if trace {
                            print(
                                "COHERENCE home(attach) \(partIDs.joined(separator: ",")) -> "
                                    + "\(prepared[target].spec.id) "
                                    + "\"\(prepared[target].spec.headline)\""
                            )
                        }
                    }
                }
                if attach && day { break }
            }
            return (attach, day)
        }

        var builtDesk: EditorDesk?
        /// What a page of loose ends that is about several things is split
        /// into: the parts that may stand alone, and the frames that may not.
        /// Nil for a page about one thing and for every post that is not a
        /// page of loose ends; both go on to the relation below.
        func mixedLooseEnds(
            _ index: Int, ids: [String]
        ) -> (parts: [[Int]], gone: Set<Int>)? {
            let cluster = prepared[index].spec.provenance.clusterID
            guard !context.worthByID.isEmpty,
                  !RuleSwitches.isDisabled("rank.looseEndsAreOneThing"),
                  PostCandidateGenerator.isAggregateCluster(cluster),
                  !cluster.hasPrefix("subject:") else { return nil }
            let desk = builtDesk
                ?? EditorDesk(context: context, assetsByID: assetsByID)
            builtDesk = desk
            let things = looseEndThings(
                ids, desk: desk, assetSubjectKeys: assetSubjectKeys,
                lookBar: attachBar
            )
            guard things.count > 1 else { return nil }
            var parts: [[Int]] = []
            var gone: Set<Int> = []
            for thing in things.dropFirst() {
                let best = thing.map { desk.appeal(ids[$0]) }.max() ?? 0
                let loneClip = thing.count == 1 && desk.isClip(ids[thing[0]])
                if best >= loneLeftoverBar, !loneClip {
                    parts.append(thing)
                } else {
                    gone.formUnion(thing)
                }
            }
            return (parts, gone)
        }

        var position = 0
        while position < selected.count {
            let index = selected[position]
            let ids = prepared[index].spec.orderedAssetIDs
            // TWO FRAMES IS A POST THAT CAN BE A UNION, and it was never asked.
            //
            // The floor used to be `minimumPart + 1` — three frames — because
            // nothing smaller could yield a liftable part. That reasoning was
            // about the REMEDY and it silenced the DIAGNOSIS: the owner's worst
            // grouping defect was a two-frame post, one frame from Iceland and
            // one from California, and the pass never looked at it.
            // `isUnionOfStrangers` says so itself ("two is the smallest post
            // that can be a union"), and `coherenceLoneStrangerPolicy` is the
            // remedy that reaches it.
            guard ids.count >= 2 else {
                position += 1
                continue
            }
            // THE TWO ARCHETYPES WHOSE TWO-FRAME FORM IS THE DISTANCE ITSELF.
            //
            // `thenAndNow` is two frames years apart shown side by side, and
            // that IS the post; a two-frame `seasonRecap` is a season's
            // bookends. Both are unions of strangers by every clause of the
            // relation and both are right. They were never a problem while the
            // floor sat at three frames, because a two-frame post was never
            // examined — lowering the floor is what exposes them, so the
            // exemption is scoped to exactly the case the floor opened up.
            // At three frames and above these archetypes are asked the
            // question exactly as they were before.
            // (`PostLayout.available` already gives `thenAndNow` a shape of its
            // own for the same reason: the pairing is the content.)
            if ids.count < minimumPart + 1,
               prepared[index].spec.archetype == .thenAndNow
                || prepared[index].spec.archetype == .seasonRecap {
                position += 1
                continue
            }
            // AND THE MONTH TELLING, FOR THE SAME REASON AT ANY SIZE.
            //
            // A merged month telling is assembled FROM posts too small to be a
            // page: strangers gathered on purpose, which is the one thing this
            // test is built to condemn. So it is condemned every time, and
            // because its frames are strangers to each other, no component
            // reaches `minimumPart` and the lone-stranger arm below shatters
            // the whole telling into one-frame posts.
            //
            // That is where the owner's "August in Keflavík" came from — one
            // frame, headlined as a Monday in August, while eight more frames
            // of that same morning sat unscored. 65 of the 131 one-frame posts
            // in the measured feed were month or season parts like it.
            // Splitting a recap into its members does not produce recaps; it
            // produces the exact card the recap existed to avoid.
            //
            // What a month telling may not do is mix KINDS: a raccoon and a
            // game of pool are not "July". That question is asked first, of it
            // and of every other page of loose ends.
            let mixed = mixedLooseEnds(index, ids: ids)
            if mixed == nil,
               prepared[index].spec.provenance.clusterID.contains(":merged"),
               !RuleSwitches.isDisabled("rank.monthTellingSurvivesCoherence") {
                position += 1
                continue
            }
            let assets = ids.compactMap { assetsByID[$0] }
            guard assets.count == ids.count else {
                position += 1
                continue
            }
            outcome.examined += 1
            var parts: [[Int]]
            var lifted: Set<Int>
            if let mixed {
                outcome.mixedPages += 1
                outcome.strangersGone += mixed.gone.count
                parts = mixed.parts
                lifted = mixed.gone.union(parts.flatMap { $0 })
            } else {
            // A chapter of a telling family was already cut on this clock;
            // see `frame(_:occasionAware:)`.
            let cutIntoBeats = prepared[index].spec.provenance.clusterID
                .contains(":story-")
            let postFrames = assets.map {
                frame($0, occasionAware: !cutIntoBeats)
            }
            let components = PostCoherence.attachComponents(
                frames: postFrames,
                attachHours: attachHours,
                attachDistance: attachDistance
            )
            // A COMPONENT FROM ANOTHER DAY IS ITS OWN TELLING, WHATEVER ITS
            // SHARE. `isUnionOfStrangers` measures proportion, and proportion
            // passed the owner's "California's Great America day" — nine park
            // frames and three frames of a concert five days later score 75%
            // dominant with no lone frame. See `PostCoherence.dayDisjointParts`.
            let dayDisjoint = RuleSwitches.isDisabled("rank.coherenceDayDisjointPart")
                ? []
                : PostCoherence.dayDisjointParts(
                    components: components,
                    frames: postFrames,
                    minimumPart: minimumPart
                )
            let union = PostCoherence.isUnionOfStrangers(
                components: components,
                frameCount: ids.count,
                dominantShare: dominantShare
            )
            guard union || !dayDisjoint.isEmpty else {
                position += 1
                continue
            }
            outcome.flagged += 1
            if !union { outcome.dayDisjointOnly += 1 }
            let strangers = Array(components.dropFirst())
            // The day-disjoint arm never reaches for a lone stranger: it lifts
            // exactly the components it convicted, and a post it convicted on
            // its own has no residue arm to run. When BOTH arms fire the union
            // arm's remedy is a superset, so the two agree by construction.
            parts = union
                ? strangers.filter { $0.count >= minimumPart }
                : dayDisjoint
            // STEP 4: THE STRANGER THAT HAS NOBODY TO LEAVE WITH.
            //
            // See `TuningConfiguration.coherenceLoneStrangerPolicy`. At `1` a
            // lone frame leaves only when the post holds nothing else large
            // enough to lift — the flagged-and-stuck class, which is where the
            // owner's two-frame "a year of baby" lived — and a post that could
            // already be split is split exactly as it was.
            //
            // Scoped to the UNION verdict. A post the union arm passed is one
            // thing with a foreign day in it, not a bag; emptying its lone
            // frames out would be a remedy for a diagnosis nobody made.
            let lonePolicy = context.configuration.coherenceLoneStrangerPolicy
            var loneStrangersLifted = false
            if union, lonePolicy >= 2 || (lonePolicy == 1 && parts.isEmpty) {
                parts = strangers
                loneStrangersLifted = true
            }
            // A LONE STRANGER IS NOT A TELLING, SO IT DOES NOT BECOME A POST
            // (H4). This arm exists to empty a bag that has nothing large
            // enough to lift, and until tonight it emptied it into one-frame
            // posts — which is the scrap G4 spent a whole wave killing. His
            // quiet hour at home, cut out of an evening out, is right to
            // leave it and wrong to become "November 23, 2024".
            //
            // So a lone frame that attached to nothing in the post it was put
            // in leaves the post and stays in the library. That is G0's rule
            // said once more: the cut is the cut. The anchor keeps its
            // telling, the reader never sees the stranger, and the frame is
            // exactly where it was before anything claimed it.
            //
            // AND ONLY WHEN THE TELLING SURVIVES WITHOUT THEM. His "a year of
            // baby" is the other shape entirely — two frames, one from
            // Iceland and one from California, no correlation — where there
            // is no telling to keep and the two strangers ARE the post. That
            // bag must still split into two, and deletion there was priced at
            // four points of coverage. So: a telling with a stranger in it
            // loses the stranger; a bag of strangers is split, as before.
            let dominantSurvives = (components.first?.count ?? 0) >= minimumPart
            let cutRatherThanLift = loneStrangersLifted
                && dominantSurvives
                && !RuleSwitches.isDisabled("gen.scrapsNeverLead")
            if cutRatherThanLift {
                parts = parts.filter { $0.count >= minimumPart }
            }
            if parts.isEmpty, cutRatherThanLift {
                // Every stranger is a lone frame and the arm convicted them
                // all: they come OUT of the anchor rather than back into it.
                let doomed = Set(strangers.flatMap { $0 }.map { ids[$0] })
                let kept = ids.filter { !doomed.contains($0) }
                outcome.unsplittable += 1
                outcome.strandedSingletons += strangers.count
                // …unless the core the cut would leave is itself two frames
                // of one moment. Trimming a bag down to a twin pair is not a
                // repair; the post stays exactly as it arrived and the
                // publication gate keeps its own say over it.
                let coreAssets = kept.compactMap { assetsByID[$0] }
                let coreIsATwin = kept.count == 2
                    && coreAssets.count == 2
                    && !PostCandidateGenerator.isPhotoshoot(
                        coreAssets,
                        signals: context.signals,
                        placeKilometres: context.configuration
                            .occasionMergeMaximumKilometers
                    )
                    && PostCandidateGenerator.isOneSitting(
                        coreAssets,
                        placeKilometres: context.configuration
                            .occasionMergeMaximumKilometers
                    )
                if kept.count >= minimumPart, kept.count < ids.count,
                   !coreIsATwin {
                    prepared[index].spec.orderedAssetIDs = kept
                    prepared[index].candidate.orderedAssetIDs = kept
                    prepared[index].spec.cropRects = prepared[index].spec
                        .cropRects.filter { kept.contains($0.key) }
                    prepared[index].spec.videoTrims = prepared[index].spec
                        .videoTrims.filter { kept.contains($0.key) }
                    prepared[index].candidate.cropHints = prepared[index]
                        .candidate.cropHints.filter { kept.contains($0.key) }
                    prepared[index].candidate.videoTrims = prepared[index]
                        .candidate.videoTrims.filter { kept.contains($0.key) }
                    refreshCaptionAfterTrim(
                        &prepared[index],
                        assetsByID: assetsByID,
                        context: context
                    )
                }
                position += 1
                continue
            }
            guard !parts.isEmpty else {
                // Flagged, and nothing to lift out: every stranger in here is
                // a lone frame. It stays where it is — see the note above on
                // why a frame is never dropped for failing this test.
                outcome.unsplittable += 1
                outcome.strandedSingletons += strangers.count
                position += 1
                continue
            }
            lifted = Set(parts.flatMap { $0 })
            outcome.strandedSingletons += strangers
                .filter { component in !component.allSatisfy(lifted.contains) }
                .reduce(0) { $0 + $1.count }
            }
            let baseCluster = prepared[index].spec.provenance.clusterID
            let baseCandidateID = prepared[index].candidate.id
            // A part id is positional, and on a streamed pass the bag's
            // MEMBERSHIP drifts between reruns — so "#part1" can name two
            // different sets of frames one rerun apart. The retained queue may
            // still hold the first one, and two posts wearing one id is how
            // the feed's diffable snapshot died on the owner's phone (0808
            // 19:31). An offset that would re-mint a retained id is skipped,
            // never reused.
            let retainedIDs = Set(context.feedState.queue.map(\.id))
            var nextPartOffset = 1
            func claimPartID() -> String {
                while retainedIDs.contains("post:\(baseCandidateID)#part\(nextPartOffset)") {
                    nextPartOffset += 1
                }
                defer { nextPartOffset += 1 }
                return "\(baseCandidateID)#part\(nextPartOffset)"
            }

            var inserted: [Int] = []
            for part in parts {
                let partIDs = part.map { ids[$0] }
                let homes = honestHomes(partIDs, anchor: index)
                if homes.attach { outcome.rehomable += 1 }
                if homes.day { outcome.rehomableByDay += 1 }
                var child = prepared[index]
                child.candidate.id = claimPartID()
                child.candidate.orderedAssetIDs = partIDs
                // A deterministic re-seed, so the exposure ledger knows the
                // part as a telling of its own and not as the anchor again.
                let claimedOffset = UInt64(nextPartOffset - 1)
                child.candidate.noveltySeed =
                    prepared[index].candidate.noveltySeed &+ claimedOffset
                child.spec.id = "post:\(child.candidate.id)"
                child.spec.seed = child.candidate.noveltySeed
                child.spec.orderedAssetIDs = partIDs
                child.spec.cropRects = child.spec.cropRects
                    .filter { partIDs.contains($0.key) }
                child.spec.videoTrims = child.spec.videoTrims
                    .filter { partIDs.contains($0.key) }
                child.spec.provenance.clusterID = "\(baseCluster):part-\(claimedOffset)"
                child.spec.provenance.candidateID = child.candidate.id
                let partAssets = partIDs.compactMap { assetsByID[$0] }
                child.spec.tileDimensionsAgree = PostLayout.framesTile(
                    dimensions: partAssets.map { ($0.pixelWidth, $0.pixelHeight) }
                )
                child.candidate.tileDimensionsAgree = child.spec.tileDimensionsAgree
                // The requested shape belonged to the whole bag. Ask for none
                // and let `drawnLayout` resolve the one this frame set can
                // actually wear.
                child.spec.layout = nil
                child.candidate.layout = nil
                child.candidate.cropHints = child.candidate.cropHints
                    .filter { partIDs.contains($0.key) }
                child.candidate.videoTrims = child.candidate.videoTrims
                    .filter { partIDs.contains($0.key) }
                // The part INHERITS the anchor's capture events rather than
                // narrowing them. Deliberate: the exposure ledger keys
                // repetition on those ids, and a part that disowned them
                // would be free to land on the same screenful as the post it
                // was cut out of — which is the one arrangement worse than
                // the bag it replaced.
                //
                // THE PART GETS THE MERGE REFRESH, not the trim one, and the
                // asymmetry is the point. A part is made of exactly the frames
                // that did NOT belong to what the post was about, so every
                // claim it inherits is suspect: the trim refresh leaves labels
                // untouched, and a two-frame part cut out of a zoo day would
                // ship wearing the word "zoo". The merge refresh re-filters
                // them against the part's own frames, and it can only ever
                // DROP a claim, never invent one.
                //
                // The claims it does not reach are re-derived here, from this
                // part's own frames and nothing else. See
                // `rederiveOccasionFactsForPart`.
                rederiveOccasionFactsForPart(
                    &child.candidate.captionInputs,
                    frames: partAssets,
                    context: context
                )
                refreshCaptionAfterMerge(
                    &child,
                    contributors: [child.candidate.captionInputs],
                    assetsByID: assetsByID,
                    context: context
                )
                // JUDGED AT THE MINT, NOT AT THE MORGUE. Nothing between
                // here and the publication verdict changes a part's frame
                // set, so the verdict a lifted part meets at the end is
                // knowable now — and on the measured feed 10 of the 17
                // end-of-line declines were parts minted here and shot
                // there, each one a lost slot and an orphaned frame. A part
                // that would decline is never lifted: its frames stay in
                // the anchor post that ships.
                //
                // BY THE SAME JUDGE THE EXIT USES. This called the bare
                // three-argument gate, which defaults away the library — so
                // the mint ran a reduced court where the favourite mercy was
                // INVERTED (a starred frame was refused here that the exit
                // would spare), three arms were dead, and `RollBars` was
                // re-measured over every signal in the library once per part.
                // `mintVerdictContext()` is built once outside this loop and
                // is the same value the end-of-line ruling builds. See
                // `PostVerdict.Context`.
                if !RuleSwitches.isDisabled("rank.verdictAtTheMint") {
                    let judged = mintVerdictContext()
                    let verdict = PostVerdict.assess(
                        post: child,
                        signals: context.signals,
                        bars: judged.bars,
                        configuration: context.configuration,
                        assetsByID: judged.assetsByID,
                        shapes: judged.shapes,
                        faceAreaBar: judged.faceAreaBar,
                        worthByID: judged.worthByID,
                        tally: &outcome.mintArms
                    )
                    if case .decline = verdict {
                        // A stranger the verdict refuses goes back to the bag
                        // it was lifted from, except where going back would
                        // mix two kinds again. There it leaves.
                        if mixed == nil {
                            lifted.subtract(part)
                        } else {
                            outcome.strangersGone += part.count
                        }
                        outcome.refusedAtMint += 1
                        continue
                    }
                }
                let childIndex = prepared.count
                prepared.append(child)
                descriptors.append(
                    storyDescriptor(
                        assetIDs: partIDs,
                        lens: child.candidate.lens,
                        assetsByID: assetsByID,
                        signals: context.signals
                    )
                )
                candidateAssetSets.append(Set(partIDs))
                candidateRecipes.append(recipeSignature(partIDs))
                // `result` reads a base score for EVERY prepared index, so a
                // post minted here has to carry one or the ranking report
                // cannot be written at all.
                let partScore = scoreComponents(
                    item: child,
                    assets: partAssets,
                    cluster: clustersByID[child.candidate.clusterID],
                    likedPosts: likedPosts,
                    depthScale: depthScale,
                    context: context
                )
                base.append(
                    RankedValue(
                        index: childIndex,
                        total: ReplayMath.stableSum(partScore),
                        components: partScore
                    )
                )
                inserted.append(childIndex)
                outcome.mintedIndices.append(childIndex)
                if mixed != nil { outcome.strangersPosted += 1 }
                outcome.parts += 1
                outcome.framesMoved += partIDs.count
            }

            // The anchor keeps the slot, and re-derives its caption from the
            // frames it still holds — the post grew and shrank underneath a
            // sentence written for a different frame set, which is the whole
            // caption-lie class. Computed here, after the mint loop, because
            // a part refused at the mint hands its frames back.
            let anchorIDs = ids.indices.filter { !lifted.contains($0) }.map { ids[$0] }
            prepared[index].spec.orderedAssetIDs = anchorIDs
            prepared[index].candidate.orderedAssetIDs = anchorIDs
            prepared[index].spec.cropRects = prepared[index].spec.cropRects
                .filter { anchorIDs.contains($0.key) }
            prepared[index].spec.videoTrims = prepared[index].spec.videoTrims
                .filter { anchorIDs.contains($0.key) }
            let anchorAssets = anchorIDs.compactMap { assetsByID[$0] }
            prepared[index].spec.tileDimensionsAgree = PostLayout.framesTile(
                dimensions: anchorAssets.map { ($0.pixelWidth, $0.pixelHeight) }
            )
            prepared[index].candidate.tileDimensionsAgree =
                prepared[index].spec.tileDimensionsAgree
            prepared[index].spec.layout = nil
            // THE ANCHOR IS A TRIM, NOT A MERGE, and the two refreshes are not
            // interchangeable. `refreshCaptionAfterMerge` exists to strip
            // claims a post outgrew — it re-filters every label at a
            // 40%-of-frames floor — because a merge makes a post about MORE
            // things. A split makes it about FEWER, and running the merge
            // refresh here cost the reference feed its best bag headline:
            // "the zoo one, may" became "May, unfiltered" the moment the post
            // shed two stragglers. The trim refresh is the one that matches
            // what happened, and it now clears the one-occasion facts on its
            // own when the post covers more than one day.
            refreshCaptionAfterTrim(
                &prepared[index],
                assetsByID: assetsByID,
                context: context
            )
            descriptors[index] = storyDescriptor(
                assetIDs: anchorIDs,
                lens: prepared[index].candidate.lens,
                assetsByID: assetsByID,
                signals: context.signals
            )
            candidateAssetSets[index] = Set(anchorIDs)
            candidateRecipes[index] = recipeSignature(anchorIDs)

            let at = max(position + 1, opening)
            selected.insert(contentsOf: inserted, at: min(at, selected.count))
            if trace {
                print(
                    "COHERENCE split slot=\(position) opening=\(opening) "
                        + "parts=\(inserted.count) insertedAt=\(min(at, selected.count - inserted.count)) "
                        + prepared[index].spec.id
                )
            }
            // THE CURSOR MOVES BY ONE WHENEVER THE PARTS LANDED SOMEWHERE ELSE.
            //
            // A post inside the opening window cannot have its parts placed
            // next to it — the opening is a designed sequence and this pass may
            // not insert inside its head — so they go to `opening` instead.
            // Jumping the cursor past them then jumped it past every ORIGINAL
            // post between here and there, and those were never asked the
            // question at all. At the shipped five-post opening a split at slot
            // 0 let four posts through the rule in silence.
            //
            // Insertion at `at` shifts nothing below `at`, so `position + 1`
            // still names the same post it named a moment ago and the scan can
            // simply carry on. Re-reaching a minted part later costs nothing:
            // a part is one connected component of ATTACH by construction, a
            // component stays connected when the graph is restricted to its own
            // members, so `isUnionOfStrangers` can never flag it — its dominant
            // share is 1 and it holds no singleton. Walking over it is a
            // guaranteed no-op, which is why the cheap fix is also the safe one.
            if at > position + 1 {
                position += 1
            } else {
                position = at + inserted.count
            }
        }
        return outcome
    }

    /// Is this hero candidate the same *moment* as a hero already shipped from
    /// one of its capture events?
    ///
    /// The test is deliberately the one the cross-post lookalike spend uses:
    /// two minutes on the clock AND inside the widened dedupe radius. Both
    /// halves are load-bearing. Time alone re-bans the burst that covered
    /// three different subjects; distance alone spends frames of genuinely
    /// different moments that merely look alike (measured at 4 covered
    /// memories per run when it ran flat). Missing signals fall back to
    /// refusing, so a frame the pipeline cannot judge keeps the old
    /// conservative behaviour.
    private static func sharesMomentWithShippedHero(
        candidate: PreparedPost,
        events: [String],
        constraintState: ConstraintState,
        assetsByID: [String: AssetRecord],
        context: RankingContext
    ) -> Bool {
        sharesMoment(
            candidate: candidate,
            shippedIDs: Set(events.flatMap {
                constraintState.heroFrameIDsByEvent[$0] ?? []
            }),
            constraintState: constraintState,
            assetsByID: assetsByID,
            context: context
        )
    }

    /// Same clock+content test, against an explicit set of shipped frames.
    /// Empty or unjudgeable input refuses (returns true) — conservatism is
    /// the correct failure mode for every caller.
    private static func sharesMoment(
        candidate: PreparedPost,
        shippedIDs: Set<String>,
        constraintState: ConstraintState,
        assetsByID: [String: AssetRecord],
        context: RankingContext
    ) -> Bool {
        guard !shippedIDs.isEmpty else { return true }
        let bar = context.configuration.dedupeDistance * 1.5
        let shipped: [(vector: [Double], time: Date)] = shippedIDs.compactMap {
            guard let vector = context.signals[$0]?.featureVector,
                  vector.count >= 16,
                  let asset = assetsByID[$0] else { return nil }
            return (vector, asset.creationDate)
        }
        guard !shipped.isEmpty else { return true }
        for id in candidate.spec.orderedAssetIDs {
            guard let vector = context.signals[id]?.featureVector,
                  vector.count >= 16,
                  let asset = assetsByID[id] else { return true }
            let same = shipped.contains { entry in
                abs(entry.time.timeIntervalSince(asset.creationDate)) <= 120
                    && (ReplayMath.vectorDistance(vector, entry.vector)
                        ?? .infinity) < bar
            }
            if same { return true }
        }
        return false
    }

    // MARK: - the near-duplicate wall

    /// THE FRAMES ALREADY IN FRONT OF THE READER — the retained queue plus
    /// everything this pass has picked — kept sorted by capture time so a
    /// candidate frame can binary-search its own clock window instead of
    /// scanning the feed. `rank` prices 2,500 candidates of up to 36 frames at
    /// every slot; an all-pairs sweep is not affordable here and never was.
    struct ShownFrames {
        struct Entry {
            /// Seconds, not `Date`: this is the innermost loop of the wall and
            /// `timeIntervalSince` on the way in is one subtraction cheaper
            /// than one per comparison on the way through.
            var time: Double
            /// Copy-on-write share of the signal's own buffer — storing it
            /// costs a retain, not 768 doubles.
            var vector: [Double]
            /// Who showed it. A retelling of the same cluster, and a chapter
            /// sibling of it, are exempt from the wall.
            var clusterID: String
            var assetID: String
        }

        /// THE RETAINED QUEUE'S FRAMES, SEALED. `ConstraintState` is a value,
        /// and the opening beam FORKS it — beam width 128 × pool 64 × 5
        /// positions is ~41,000 forks per pass, each one an `add`. A single
        /// growing array would copy-on-write the whole index on every one of
        /// them, and on a rerun against his 178-post queue that is ~700
        /// entries copied 41,000 times — a cost no harness run would ever show,
        /// because the harness always starts from an empty queue. This half is
        /// never mutated after the initializer, so forking only retains it.
        private var retained: [Entry] = []
        /// What this branch has chosen: at most a few posts' worth.
        private var picked: [Entry] = []
        private var sealed = false

        var isEmpty: Bool { retained.isEmpty && picked.isEmpty }

        mutating func add(_ new: [Entry]) {
            guard !new.isEmpty else { return }
            if sealed {
                picked.append(contentsOf: new)
                picked.sort { $0.time < $1.time }
            } else {
                retained.append(contentsOf: new)
                retained.sort { $0.time < $1.time }
            }
        }

        /// Called once the retained queue is in: everything after this is a
        /// choice made by one branch of the search and belongs to that branch.
        mutating func seal() { sealed = true }

        /// Every shown frame within `radius` seconds of `time`, inclusive.
        /// Two sorted runs, so two binary searches rather than one.
        func forEachInWindow(
            around time: Double,
            radius: Double,
            _ body: (Entry) -> Bool
        ) -> Bool {
            let low = time - radius
            let high = time + radius
            // Two explicit passes rather than a loop over `[retained, picked]`:
            // that array literal is a heap allocation, and this is called once
            // per candidate frame per slot.
            if scan(retained, low, high, body) { return true }
            return scan(picked, low, high, body)
        }

        private func scan(
            _ entries: [Entry],
            _ low: Double,
            _ high: Double,
            _ body: (Entry) -> Bool
        ) -> Bool {
            var index = Self.firstIndex(atOrAfter: low, in: entries)
            while index < entries.count, entries[index].time <= high {
                if body(entries[index]) { return true }
                index += 1
            }
            return false
        }

        private static func firstIndex(
            atOrAfter time: Double, in entries: [Entry]
        ) -> Int {
            var low = 0
            var high = entries.count
            while low < high {
                let mid = low + (high - low) / 2
                if entries[mid].time < time { low = mid + 1 } else { high = mid }
            }
            return low
        }
    }

    /// One frame a candidate is offering, in the same currency.
    struct CandidateFrame {
        var time: Double
        /// Empty for a frame the vector space cannot judge. Such a frame
        /// carries NO OPINION — it is never called a repeat, the stance
        /// `capVisibleDuplicates` and `isSameMomentOnPage` already take — but
        /// it still counts toward the post's size, so a post the pipeline
        /// mostly cannot see is not condemned by its one legible frame.
        var vector: [Double]
    }

    static func nearDuplicateFrames(
        _ spec: PostSpec,
        assetsByID: [String: AssetRecord],
        context: RankingContext
    ) -> [CandidateFrame] {
        spec.orderedAssetIDs.map { id in
            guard let asset = assetsByID[id] else {
                return CandidateFrame(time: 0, vector: [])
            }
            let vector = context.signals[id]?.featureVector ?? []
            return CandidateFrame(
                time: asset.creationDate.timeIntervalSinceReferenceDate,
                vector: vector.count >= 16 ? vector : []
            )
        }
    }

    static func shownFrames(
        _ spec: PostSpec,
        assetsByID: [String: AssetRecord],
        context: RankingContext
    ) -> [ShownFrames.Entry] {
        let clusterID = spec.provenance.clusterID
        return spec.orderedAssetIDs.compactMap { id in
            guard let asset = assetsByID[id],
                  let vector = context.signals[id]?.featureVector,
                  vector.count >= 16 else { return nil }
            return ShownFrames.Entry(
                time: asset.creationDate.timeIntervalSinceReferenceDate,
                vector: vector,
                clusterID: clusterID,
                assetID: id
            )
        }
    }

    /// WHETHER THIS POST WOULD ONLY SHOW PICTURES THAT ARE UP ALREADY: its
    /// cover is a copy of one, or every frame it has is another take of one.
    ///
    /// The last look would take such a post down anyway. Refusing it here
    /// gives its place to something the reader has not seen.
    private static func showsNothingNew(
        _ frames: [String],
        constraintState: ConstraintState,
        context: RankingContext
    ) -> Bool {
        let shot = context.sameShot
        func hasCopyUp(_ id: String) -> Bool {
            (shot.copies[id] ?? []).contains {
                constraintState.assetUseCounts[$0, default: 0] > 0
            }
        }
        guard let cover = frames.first else { return false }
        if hasCopyUp(cover) { return true }
        return frames.allSatisfy { id in
            if hasCopyUp(id) { return true }
            guard let asset = shot.assets[id] else { return false }
            return constraintState.shownFrames.forEachInWindow(
                around: asset.creationDate.timeIntervalSinceReferenceDate,
                radius: PostCandidateGenerator.sittingChainGap
            ) { $0.assetID != id && SameShot.isSame($0.assetID, id, in: shot) }
        }
    }

    /// Squared-distance test that gives up the moment the pair is out of
    /// range. `ReplayMath.vectorDistance` reduces the whole vector before
    /// anyone can look at the answer; the device carries a 768-dimension
    /// embedding and this runs in the wall's innermost loop, where the first
    /// handful of dimensions settle almost every pair.
    @inline(__always)
    private static func withinLookalikeBar(
        _ lhs: [Double],
        _ rhs: [Double],
        barSquared: Double
    ) -> Bool {
        let count = min(lhs.count, rhs.count)
        guard count >= 16 else { return false }
        var sum = 0.0
        var index = 0
        while index < count {
            let delta = lhs[index] - rhs[index]
            sum += delta * delta
            if sum >= barSquared { return false }
            index += 1
        }
        return true
    }

    /// IS THIS POST RE-SHOWING PICTURES THE FEED HAS ALREADY SHOWN?
    ///
    /// The defect, measured on the 178-post device queue: 27 pairs of frames
    /// in DIFFERENT posts at cosine > 0.92 within 48 h — an identical
    /// photograph (cosine 1.000, a duplicate save with a different asset id)
    /// in two posts, three "baby" posts sharing near-identical frames, a hero
    /// reappearing inside a day dump, three concert posts sharing frames. He
    /// read it off his phone as *"I saw the exact same pictures twice."*
    /// Every existing guard walks past this class: `duplicate-media-recipe`
    /// compares exact asset-id SETS, `feed-asset-use-limit` counts exact ids,
    /// and `semantic-event-cooldown` compares LABELS — it fired eight times on
    /// his whole feed.
    ///
    /// TWO THINGS ABOUT THAT MEASUREMENT ARE WORTH KEEPING, because both were
    /// nearly acted on wrongly.
    ///
    /// 1. IT WAS READ IN THE WRONG SPACE. The 64-d compact print is what the
    ///    index PERSISTS, but `ReplayPipelineInput.resolvedSignals` substitutes
    ///    the 768-d sidecar before any stage runs, so every bar this file reads
    ///    is a bar in the 768-d space. The two do not agree: the ten pairs a
    ///    clean pass leaves that the compact print calls cosine > 0.92 sit
    ///    anywhere from 0.32 to 0.54 apart in the space this rule judges in.
    ///    Tuning against the compact reading tunes against the wrong geometry.
    /// 2. TWENTY-SEVEN IS AN ACCUMULATION, NOT A PASS. Re-ranking his own
    ///    snapshot end to end produces 16 pairs (d < 0.45 within 8 h), not 27.
    ///    The rest arrived because the queue was built across dozens of
    ///    streaming reruns, each appending against a retained queue. That is a
    ///    real defect and it is NOT this one.
    ///
    /// THE REFUSAL IS DELIBERATELY NARROW, because refusing a post is the
    /// expensive direction and the cheap direction has already been measured
    /// and rejected: spending individual lookalike FRAMES cost 22 covered
    /// memories the first time it ran wide, and 4 per run at 1.5×. So a post
    /// dies only when the repeat is what the post IS — its COVER is a picture
    /// already shown, or a DOMINANT SHARE of its frames are.
    ///
    /// EVERY BAR IS ONE THE CONFIGURATION ALREADY CARRIES, AND THE TWO ARMS
    /// READ DIFFERENT ONES BECAUSE THEY CARRY DIFFERENT WEIGHTS OF EVIDENCE.
    /// Measured on the reference roll, against the baseline 337/360 `must`:
    ///
    ///     cover bar   share bar   share   must   cross-post pairs (d<0.45/8h)
    ///     0.45        0.45        0.50    328    6
    ///     0.30        0.45        0.50    333    4
    ///     0.30        0.35        0.50    334    16
    ///     0.35        0.45        0.70    331    10
    ///     0.30        0.45        0.70    337    8      ← shipped
    ///     0.30        0.30        any     337    19  (no effect)
    ///
    /// * THE COVER ARM reads `dedupeDistance` (0.30, P(same picture) 0.97). It
    ///   condemns a whole post on ONE comparison, so it gets the bar the roll
    ///   is certain about. Read at the fitted page bar instead it cost NINE
    ///   `must` clusters, and at 0.35 six — the 0.30–0.45 band is exactly where
    ///   this roll keeps its distinct-but-similar moments (hand labels put six
    ///   distinct `must` moments in it, which is why the frame-level lookalike
    ///   spend was cut from 1.5× to 1.0×).
    /// * THE CORROBORATION ARM reads `sameMomentPageDistance` (0.45) — the bar
    ///   ONE PAGE is judged by, fitted against his own hand clustering over
    ///   8,358 labelled same-day still pairs (P(same picture) 0.87 in the
    ///   0.30–0.45 band, 0.49 above it). A whole post agreeing IS the
    ///   corroboration that lets the weaker bar be trusted, the same shape the
    ///   junk gate uses when a download-session flag vouches for a mid-band
    ///   probe score.
    /// * THE SHARE is `coherenceDominantShare` (0.70) — the codebase's own
    ///   answer to "how much of a post has to agree before the post IS that
    ///   thing". The brief asked for half; half was measured at FOUR `must`
    ///   clusters and is not worth the four extra pairs it buys.
    /// * THE CLOCK is `coherenceAttachHours` (8 h), the grouping rule's own
    ///   "one waking stretch", swept in both the 768-d device space and the
    ///   64-d compact fallback. The distance bars are NEVER consulted without
    ///   it — on its own, 0.45 is the radius that was tried and reverted twice
    ///   (269 → 192 posts). It is the semantic that earns it rather than the
    ///   numbers: measured, 120 s, 6 h, 8 h and 48 h all give the identical
    ///   feed, because a cross-post repeat is a repeat of one MOMENT.
    ///
    /// One shared rider frame in an otherwise different post survives. That is
    /// the whole coverage protection and it is not a compromise: a fifth of a
    /// post being familiar is not the complaint he made.
    private static func refusedAsNearDuplicate(
        frames: [CandidateFrame],
        clusterID: String,
        shown: ShownFrames,
        context: RankingContext
    ) -> Bool {
        guard !frames.isEmpty, !shown.isEmpty else { return false }
        let sharedBar = max(0, context.configuration.sameMomentPageDistance)
        let coverBar = max(0, min(sharedBar, context.configuration.dedupeDistance))
        guard sharedBar > 0 else { return false }
        let sharedBarSquared = sharedBar * sharedBar
        let coverBarSquared = coverBar * coverBar
        let window = max(0, context.configuration.coherenceAttachHours) * 3_600
        // Hoisted: the closure below runs once per shown frame in the window,
        // which is the second-hottest loop in this pass.
        let wideExemption = RuleSwitches.isDisabled("rank.siblingNearDupe")
        // THE RENAME BROKE THE SIBLING TEST, and this is where it cost
        // something. The budget wall renames a post that swallowed a foreign
        // cluster's frames to `occasion:<id>:folded`, and `areStorySiblings`
        // compares the text before `":story-"` — so a folded chapter stopped
        // being recognised as its own siblings' family and the wall judged
        // them like strangers. Measured on his roll: the concert's
        // `story-ch0-kind1` was refused as a near-duplicate of the folded
        // `story-ch1` beside it, its sibling `kind0` shipped, and the group
        // went out as HALF a partition (L4 0 -> 1). `mintedClusterID` undoes
        // the rename; the raw test runs first and short-circuits, so a feed
        // with nothing folded pays nothing for this.
        let mintedSelf = RankingPolicy.mintedClusterID(clusterID)
        func matchesShownFrame(_ frame: CandidateFrame, barSquared: Double) -> Bool {
            shown.forEachInWindow(around: frame.time, radius: window) { entry in
                // THE EXEMPTION, NARROWED (wave G, G3). It used to read
                // "same cluster, or any story sibling", and both halves were
                // too wide.
                //
                // *Same cluster* was justified by "a second telling of the
                // same cluster is already walled by `cluster-use-limit` and
                // the recipe signature" — but a recipe signature is a set of
                // asset ids, and two tellings that draw DIFFERENT frames of
                // one near-identical burst pass it while showing the reader
                // the same photograph twice. That is his cardinal sin with a
                // licence.
                //
                // *Any story sibling* covered three geometries under one
                // name, and only two of them are checked partitions — see
                // `arePartitionSiblings`. The cohesion judge's components are
                // not, so they are judged like strangers now.
                //
                // What survives is the case the exemption was written for:
                // chapter and kind siblings legitimately share visual
                // territory, because the generator cut them out of one
                // evening on purpose and proved the cut was exact.
                if wideExemption {
                    guard entry.clusterID != clusterID,
                          !RankingPolicy.areStorySiblings(entry.clusterID, clusterID)
                    else { return false }
                } else {
                    // MEASURED FREE, 0821: dropping the same-cluster exemption
                    // changed nothing on any of the four rolls — identical post,
                    // asset and day counts — which confirms the old comment's
                    // claim from the other direction. `cluster-use-limit` and
                    // the recipe signature really were already holding that
                    // door. It goes anyway, because an exemption that buys
                    // nothing is a licence nobody should hold.
                    guard !RankingPolicy
                        .arePartitionSiblings(entry.clusterID, clusterID),
                          !RankingPolicy.arePartitionSiblings(
                              RankingPolicy.mintedClusterID(entry.clusterID),
                              mintedSelf
                          )
                    else { return false }
                }
                return withinLookalikeBar(
                    frame.vector, entry.vector, barSquared: barSquared
                )
            }
        }
        var matched = 0
        for (offset, frame) in frames.enumerated() {
            // A frame the vector space cannot judge carries no opinion.
            guard !frame.vector.isEmpty else { continue }
            guard matchesShownFrame(frame, barSquared: sharedBarSquared) else {
                continue
            }
            // The cover decides alone, at the stricter bar. `coverBar` is the
            // tighter of the two, so a hit there implies the hit above.
            if offset == 0,
               matchesShownFrame(frame, barSquared: coverBarSquared) {
                return true
            }
            matched += 1
        }
        // A share of 0 turns the coherence pass off entirely, and it must turn
        // this arm off with it rather than refuse every post that holds one
        // familiar frame.
        //
        // AND THE ARM NEEDS A POST TO CORROBORATE. On one frame, "70% of the
        // post agrees" degenerates to a single comparison at the LOOSE bar —
        // harsher than the cover arm's strict one, backwards by this rule's
        // own design (measured: it dropped three lone memories from a feed
        // that is 35% single-frame posts, on evidence the doc block above
        // rates too weak to kill on). One frame is the cover arm's case.
        guard frames.count >= 2 else { return false }
        let share = min(1, max(0, context.configuration.coherenceDominantShare))
        guard share > 0, matched > 0 else { return false }
        return Double(matched) >= share * Double(frames.count)
    }

    private static func dynamicBonuses(
        candidateIndex: Int,
        selectedIndices: [Int],
        prepared: [PreparedPost],
        assetsByID: [String: AssetRecord],
        descriptors: [StoryDescriptor],
        context: RankingContext
    ) -> [String: Double] {
        var priorMonths = Set(
            context.feedState.queue
                .prefix(context.configuration.openingCount)
                .map {
                    representativeMonth(
                        $0,
                        assetsByID: assetsByID,
                        timeZone: context.deviceTimeZone
                    )
                }
        )
        priorMonths.formUnion(selectedIndices.map {
            representativeMonth(
                prepared[$0].candidate,
                assetsByID: assetsByID,
                timeZone: context.deviceTimeZone
            )
        })
        let month = representativeMonth(
            prepared[candidateIndex].candidate,
            assetsByID: assetsByID,
            timeZone: context.deviceTimeZone
        )
        let priorYears = Set(priorMonths.map { String($0.prefix(4)) })
        var priorArchetypes = Set(
            context.feedState.queue
                .prefix(context.configuration.openingCount)
                .map(\.archetype)
        )
        priorArchetypes.formUnion(
            selectedIndices.map { prepared[$0].candidate.archetype }
        )
        let archetype = prepared[candidateIndex].candidate.archetype
        let weights = context.configuration.rankingWeights
        let isFeedOpener = context.feedState.queue.isEmpty
            && selectedIndices.isEmpty
        // Depth rhythm. Every other term rewards a post on its own merits,
        // and story depth is rewarded at every position, so the ranker spends
        // the deep tellings first and the feed thins as it is read: measured
        // 5.2 frames a post in the opening tenth against 1.7 in the last,
        // with single-frame posts doubling. A reader does not experience a
        // ranked list, they experience a rhythm, and a feed that empties out
        // as you scroll reads as one that has run out of things to say.
        // So a candidate is rewarded for contrasting with what was just
        // shown — depth after a run of single frames, a lone striking frame
        // after a run of long stories. This reorders the feed without
        // changing which posts are in it, so it cannot cost coverage.
        let recentDepths = selectedIndices.suffix(3).map {
            Set(prepared[$0].candidate.orderedAssetIDs).count
        }
        var depthRhythm = 0.0
        if !recentDepths.isEmpty {
            let candidateDepth = Set(
                prepared[candidateIndex].candidate.orderedAssetIDs
            ).count
            let recentMean = Double(recentDepths.reduce(0, +))
                / Double(recentDepths.count)
            let scale = max(1.0, recentMean)
            let contrast = abs(Double(candidateDepth) - recentMean) / scale
            depthRhythm = weights.depthRhythm * ReplayMath.clamp01(contrast)
        }
        return [
            "depthRhythm": depthRhythm,
            "monthDiversity": priorMonths.contains(month) ? 0 : weights.monthDiversity,
            "eraDiversity": priorYears.contains(String(month.prefix(4)))
                ? 0 : weights.eraDiversity,
            "archetypeDiversity": priorArchetypes.contains(archetype)
                ? 0 : weights.archetypeDiversity,
            "firstPostImpact": isFeedOpener
                ? openerImpact(
                    candidateIndex: candidateIndex,
                    prepared: prepared,
                    descriptors: descriptors,
                    context: context
                )
                : 0
        ]
    }

    private static func openerImpact(
        candidateIndex: Int,
        prepared: [PreparedPost],
        descriptors: [StoryDescriptor],
        context: RankingContext
    ) -> Double {
        let candidate = prepared[candidateIndex].candidate
        let quality = storyQuality(candidate.orderedAssetIDs, context: context)
        let storyDepth = ReplayMath.clamp01(
            Double(max(0, Set(candidate.orderedAssetIDs).count - 1)) / 7
        )
        let cohesion = ReplayMath.clamp01(candidate.cohesionScore)
        let semanticBreadth = ReplayMath.clamp01(
            Double(descriptors[candidateIndex].labelWeights.count) / 8
        )
        let impact = 0.46 * quality
            + 0.34 * storyDepth
            + 0.16 * cohesion
            + 0.04 * semanticBreadth
        return context.configuration.rankingWeights.firstPostImpact
            * ReplayMath.clamp01(impact)
    }

    static func storyDescriptor(
        assetIDs: [String],
        lens: LensType,
        assetsByID: [String: AssetRecord],
        signals: [String: VisionSignals]
    ) -> StoryDescriptor {
        let assets = assetIDs.compactMap { assetsByID[$0] }
        var labelWeights: [String: Double] = [:]
        for assetID in assetIDs {
            for label in signals[assetID]?.sceneLabels ?? []
                where label.confidence >= 0.18 {
                let normalized = label.label
                    .lowercased()
                    .replacingOccurrences(of: "_", with: " ")
                    .replacingOccurrences(of: "-", with: " ")
                labelWeights[normalized] = max(
                    labelWeights[normalized, default: 0],
                    label.confidence
                )
            }
        }
        return StoryDescriptor(
            startDate: assets.map(\.creationDate).min(),
            endDate: assets.map(\.creationDate).max(),
            labelWeights: labelWeights,
            lens: lens
        )
    }

    private static func semanticEventRelated(
        _ lhs: StoryDescriptor,
        _ rhs: StoryDescriptor,
        configuration: TuningConfiguration
    ) -> Bool {
        guard let lhsStart = lhs.startDate,
              let lhsEnd = lhs.endDate,
              let rhsStart = rhs.startDate,
              let rhsEnd = rhs.endDate else {
            return false
        }
        let maximumEventSpan = max(
            0,
            configuration.semanticEventMaximumGap
        )
        let lhsSpan = max(0, lhsEnd.timeIntervalSince(lhsStart))
        let rhsSpan = max(0, rhsEnd.timeIntervalSince(rhsStart))
        let gap: TimeInterval
        if lhsEnd < rhsStart {
            gap = rhsStart.timeIntervalSince(lhsEnd)
        } else if rhsEnd < lhsStart {
            gap = lhsStart.timeIntervalSince(rhsEnd)
        } else {
            gap = 0
        }

        // Both `true` arms of the final return require the pair to be close
        // in time (each is gated on `gap` and the spans). On a multi-year
        // roll almost every candidate is months away from the last few
        // selected posts, yet the label-vocabulary similarity below — four
        // Set allocations and two reduces — used to run before any of that
        // gating, ~3 million times per pass, to reach a `false` the dates
        // had already decided. Reject on the date terms first; the label
        // work runs only for genuinely close pairs. The threshold values
        // are computed once, here, and read by the final return — they must
        // never be duplicated back into it.
        let bothEventScale = lhsSpan <= maximumEventSpan
            && rhsSpan <= maximumEventSpan
        let distinctiveMaximumGap = max(
            maximumEventSpan,
            min(
                7 * 24 * 60 * 60,
                Double(max(1, configuration.tripMaximumDays))
                    * 24 * 60 * 60
            )
        )
        let eventArmPossible = bothEventScale && gap <= maximumEventSpan
        let tripArmPossible = lhs.lens == .trip
            && rhs.lens == .trip
            && lhsSpan <= distinctiveMaximumGap
            && rhsSpan <= distinctiveMaximumGap
            && gap <= distinctiveMaximumGap
        guard eventArmPossible || tripArmPossible else { return false }

        let allLabels = Set(lhs.labelWeights.keys).union(rhs.labelWeights.keys)
        guard !allLabels.isEmpty else { return false }
        let intersection = allLabels.reduce(0.0) {
            $0 + min(
                lhs.labelWeights[$1, default: 0],
                rhs.labelWeights[$1, default: 0]
            )
        }
        let union = allLabels.reduce(0.0) {
            $0 + max(
                lhs.labelWeights[$1, default: 0],
                rhs.labelWeights[$1, default: 0]
            )
        }
        guard union > 0 else { return false }
        let similarity = intersection / union
        guard similarity >= ReplayMath.clamp01(
            configuration.semanticEventMinimumLabelSimilarity
        ) else {
            return false
        }

        // Semantic cooldown primarily represents one event-scale moment (for
        // example several aurora frames). A narrow trip-only extension joins
        // daily tellings from one named multi-day trip, but a broad season or
        // recurring home-place recap must not become a universal duplicate.
        let genericLabels: Set<String> = [
            "architecture", "baby", "building", "campus", "child", "city",
            "concert", "document", "family", "festival", "food", "friends",
            "indoor", "music", "night", "outdoor", "people", "person",
            "photo", "portrait", "school", "sky", "street", "student",
            "travel"
        ]
        let sharedLabels = Set(lhs.labelWeights.keys)
            .intersection(rhs.labelWeights.keys)
        let hasDistinctiveSharedLabel = sharedLabels.contains {
            !genericLabels.contains($0)
                && min(
                    lhs.labelWeights[$0, default: 0],
                    rhs.labelWeights[$0, default: 0]
                ) >= 0.35
        }
        return eventArmPossible || (tripArmPossible && hasDistinctiveSharedLabel)
    }

    private static func tellingKey(_ candidate: PostCandidate) -> String {
        "\(candidate.clusterID)\u{1f}\(candidate.archetype.rawValue)"
    }

    private static func tellingKey(_ post: PostSpec) -> String {
        "\(post.provenance.clusterID)\u{1f}\(post.archetype.rawValue)"
    }

    static func recipeSignature(_ assetIDs: [String]) -> String {
        Set(assetIDs).sorted().joined(separator: "\u{1f}")
    }

    private static func representativeMonth(
        _ candidate: PostCandidate,
        assetsByID: [String: AssetRecord],
        timeZone: TimeZone
    ) -> String {
        let asset = candidate.orderedAssetIDs.compactMap { assetsByID[$0] }.min {
            $0.creationDate == $1.creationDate
                ? $0.stableID < $1.stableID
                : $0.creationDate < $1.creationDate
        }
        return asset.map { ReplayMath.monthKey(for: $0, fallback: timeZone) } ?? "0000-00"
    }

    private static func representativeMonth(
        _ post: PostSpec,
        assetsByID: [String: AssetRecord],
        timeZone: TimeZone
    ) -> String {
        let asset = post.orderedAssetIDs.compactMap { assetsByID[$0] }.min {
            $0.creationDate == $1.creationDate
                ? $0.stableID < $1.stableID
                : $0.creationDate < $1.creationDate
        }
        return asset.map { ReplayMath.monthKey(for: $0, fallback: timeZone) } ?? "0000-00"
    }

    /// Spread repetition across the FINISHED feed, by moving posts and by
    /// moving nothing else.
    ///
    /// Selection-time spacing works, but the month merge runs after it and
    /// deletes 60-70 posts from the middle of the feed — two tellings ranked
    /// twelve slots apart come out nine apart, and the rule that bought the
    /// distance never gets to see the feed the reader gets. Worse, spacing at
    /// selection time changes WHICH posts win, and measured on the reference
    /// roll that shifted the merge's thin-run structure enough to cost seven
    /// posts and three nice clusters — a repetition fix that deletes content
    /// is the failure mode every rejected experiment in this pipeline shares.
    ///
    /// So this runs last and is a PERMUTATION. Same posts, same frames, same
    /// cuts, same captions; only the order changes. It cannot cost a cluster,
    /// a frame or a post, and that is not an argument — it is the type of the
    /// operation.
    ///
    /// It only ever DELAYS. Each slot takes the highest-ranked post still
    /// waiting that does not repeat the last screenful; a post that does
    /// repeat is passed over and considered again at the next slot, so it
    /// slips by as little as the feed allows and the ranking survives. The
    /// look-ahead is bounded for the same reason — without it, a post fifty
    /// slots down could be promoted into the opening because it happened to
    /// break a tie, and the feed would stop being ranked at all.
    ///
    /// The opening is left exactly as the beam search built it: it is a
    /// designed sequence, chosen against month/lens/era diversity that this
    /// pass does not model.
    private static func spreadRepetition(
        selected: inout [Int],
        prepared: [PreparedPost],
        descriptors: [StoryDescriptor],
        assetSubjectKeys: [String: String],
        assetsByID: [String: AssetRecord],
        pageLaw: PageLaw,
        context: RankingContext
    ) -> (moved: Int, unfixable: Int) {
        guard !RuleSwitches.isDisabled("rank.spreadRepetition") else {
            return (0, 0)
        }
        let occasionSpacing = max(0, context.configuration.occasionSpacingPositions)
        let subjectSpacing = max(
            0, context.configuration.recurringSubjectSpacingPositions
        )
        let lookahead = max(occasionSpacing, subjectSpacing)
        guard lookahead > 0, selected.count > 2 else { return (0, 0) }

        let held = min(
            selected.count,
            max(0, context.configuration.openingCount)
        )
        var output = Array(selected[..<held])
        var pending = Array(selected[held...])

        // Seeded from the retained queue so a streamed feed's spacing carries
        // across the join, then extended as posts are placed. Positions are
        // absolute, counted from the first retained post.
        var lastEventPosition: [String: Int] = [:]
        var lastSubjectPosition: [String: Int] = [:]
        var lastFormPosition: [String: Int] = [:]
        var placedAssets: [Set<String>] = []
        var placedClusters: [String] = []
        var placedHero: [Bool] = []
        var placedPages: [[[Double]]] = []

        let lookBar = RuleSwitches.isDisabled("rank.openerSpacing")
            ? 0
            : max(0, context.configuration.openerSameLookDistance)
        // The form wall borrows the occasion screenful rather than earning a
        // distance of its own: "inside one screenful" is the same distance for
        // "that afternoon again" and "that shape again", and a second number
        // saying the same thing is a second number to keep in step.
        //
        // It answers to the sequencer's shape weight because the two halves are
        // ONE rule — this pass hands the search a seed and the search spends it
        // — so there is one number that turns the whole thing off and a test
        // can run the same library both ways in one process.
        let formSpacing = RuleSwitches.isDisabled("rank.spreadByForm")
            || context.configuration.sequenceShapeWeight <= 0
            ? 0
            : occasionSpacing

        func subject(_ spec: PostSpec) -> String? {
            RankingPolicy.arrivingSubject(
                spec, keys: assetSubjectKeys, law: pageLaw
            )
        }
        /// THE SHAPE OF THE PAGE HE ARRIVES ON — see `pageShapeKey`, which is
        /// where the reasoning lives. Free when the wall is off, because the
        /// packer runs over every frame of the post and the seed loops below
        /// walk the whole retained queue.
        func form(_ spec: PostSpec) -> String? {
            guard formSpacing > 0 else { return nil }
            return RankingPolicy.pageShapeKey(spec, law: pageLaw)
        }
        func record(
            lens: LensType, eventIDs: [String], subject: String?, form: String?,
            at position: Int
        ) {
            if RankingPolicy.formLedgerLenses.contains(lens) {
                for eventID in eventIDs { lastEventPosition[eventID] = position }
            }
            if let subject { lastSubjectPosition[subject] = position }
            if let form { lastFormPosition[form] = position }
        }
        for post in context.feedState.queue {
            let position = placedAssets.count
            record(
                lens: post.provenance.lens,
                eventIDs: post.provenance.eventIDs ?? [],
                subject: subject(post),
                form: form(post),
                at: position
            )
            placedAssets.append(Set(post.orderedAssetIDs))
            placedClusters.append(post.provenance.clusterID)
            placedHero.append(post.archetype == .heroShot)
            placedPages.append(
                RankingPolicy.arrivingPageVectors(
                    post, signals: context.signals, law: pageLaw
                )
            )
        }
        for index in output {
            let spec = prepared[index].spec
            let position = placedAssets.count
            record(
                lens: spec.provenance.lens,
                eventIDs: spec.provenance.eventIDs ?? [],
                subject: subject(spec),
                form: form(spec),
                at: position
            )
            placedAssets.append(Set(spec.orderedAssetIDs))
            placedClusters.append(spec.provenance.clusterID)
            placedHero.append(spec.archetype == .heroShot)
            placedPages.append(
                RankingPolicy.arrivingPageVectors(
                    spec, signals: context.signals, law: pageLaw
                )
            )
        }

        // WHAT THE SLOT LOOKS LIKE, which no other term in this pass can see.
        //
        // The occasion term spaces by event id and the subject term by a
        // five-word label vocabulary. Both were satisfied, on the reference
        // feed, by a pair of posts opening on frames shot four seconds apart
        // (different tellings, legally twelve slots apart) and by two dog
        // heroes from different months whose openers the vocabulary labelled
        // `material/textile`. The embedding these pages were segmented,
        // deduped and cohered with sees both immediately, and ranking has had
        // it in memory the whole time.
        //
        // Cached per prepared index: `pages()` and the vector lookup are
        // called for every candidate at every slot otherwise.
        var pageVectors: [Int: [[Double]]] = [:]
        if lookBar > 0 {
            for index in selected {
                pageVectors[index] = RankingPolicy.arrivingPageVectors(
                    prepared[index].spec, signals: context.signals, law: pageLaw
                )
            }
        }
        /// Do these two arriving pages hold the same picture?
        ///
        /// Any frame against any frame, because a mosaic arrives as a grid:
        /// the reader who says "that is the dog again" is reading all of its
        /// tiles, not the one that happened to be drawn top-left.
        func looksSame(_ lhs: [[Double]], _ rhs: [[Double]]) -> Bool {
            guard lookBar > 0 else { return false }
            for left in lhs {
                for right in rhs {
                    if let distance = ReplayMath.vectorDistance(left, right),
                       distance < lookBar {
                        return true
                    }
                }
            }
            return false
        }
        // The demand curve for looks, built exactly as `pendingBySubject` is
        // built for labels: leader clustering at the same radius, so `afford`
        // can relax a gap the library cannot pay. Without it this term is a
        // flat wall, and a flat wall on a look the feed is full of bunches its
        // residue at the tail — the failure `afford` was invented for, in the
        // comment below it.
        var lookLeaders: [[Double]] = []
        var lookKeys: [Int: Int] = [:]
        if lookBar > 0 {
            for index in selected {
                guard let seed = pageVectors[index]?.first else { continue }
                var key = lookLeaders.firstIndex {
                    (ReplayMath.vectorDistance(seed, $0) ?? .infinity) < lookBar
                }
                if key == nil {
                    lookLeaders.append(seed)
                    key = lookLeaders.count - 1
                }
                lookKeys[index] = key
            }
        }

        // Cached per prepared index for the reason `pageVectors` is: the packer
        // walks every frame of the post, and `spaced` asks for the key of every
        // candidate at every slot.
        var formKeys: [Int: String] = [:]
        if formSpacing > 0 {
            for index in selected {
                formKeys[index] = RankingPolicy.pageShapeKey(
                    prepared[index].spec, law: pageLaw
                )
            }
        }

        // How many posts still waiting carry each key. A demand curve, and the
        // reason spacing can be a target rather than a wall — see `afford`.
        var pendingBySubject: [String: Int] = [:]
        var pendingByEvent: [String: Int] = [:]
        var pendingByLook: [Int: Int] = [:]
        var pendingByForm: [String: Int] = [:]
        for index in pending {
            let spec = prepared[index].spec
            if let key = subject(spec) {
                pendingBySubject[key, default: 0] += 1
            }
            if let key = formKeys[index] {
                pendingByForm[key, default: 0] += 1
            }
            if let key = lookKeys[index] {
                pendingByLook[key, default: 0] += 1
            }
            if RankingPolicy.formLedgerLenses.contains(spec.provenance.lens) {
                for eventID in spec.provenance.eventIDs ?? [] {
                    pendingByEvent[eventID, default: 0] += 1
                }
            }
        }
        func spend(_ index: Int) {
            let spec = prepared[index].spec
            if let key = subject(spec), let count = pendingBySubject[key] {
                pendingBySubject[key] = count - 1
            }
            if let key = lookKeys[index], let count = pendingByLook[key] {
                pendingByLook[key] = count - 1
            }
            if let key = formKeys[index], let count = pendingByForm[key] {
                pendingByForm[key] = count - 1
            }
            if RankingPolicy.formLedgerLenses.contains(spec.provenance.lens) {
                for eventID in spec.provenance.eventIDs ?? [] {
                    if let count = pendingByEvent[eventID] {
                        pendingByEvent[eventID] = count - 1
                    }
                }
            }
        }

        /// The spacing this key can actually be given, which is not always the
        /// one that was asked for.
        ///
        /// 23 of the reference roll's 193 posts open on the dog. Twelve slots
        /// between each needs 276, so a flat twelve-slot rule is a promise the
        /// library cannot keep: the pass honours it for the first sixteen dogs
        /// and then has nothing left but dogs, and the feed ends with three of
        /// them in one screenful — worse, in the place it is worst, than the
        /// even sprinkle it started from. Measured: 30 twelve-cell windows
        /// repeat a subject either way, but with a flat wall the residue lands
        /// as ADJACENT pairs at the tail.
        ///
        /// So the target is capped by what is left to pay with: the slots
        /// still to fill, divided by the posts still carrying this key. The
        /// dog gets eight and gets it everywhere; a subject with two posts
        /// left over a hundred slots gets the full twelve. Recomputed each
        /// slot, so a key that runs out early relaxes for whatever follows.
        func afford(_ configured: Int, remainingWithKey: Int, slotsLeft: Int) -> Int {
            guard remainingWithKey > 0 else { return configured }
            return min(configured, max(1, slotsLeft / remainingWithKey))
        }

        let assetCooldown = max(1, context.configuration.assetCooldownPositions)
        let eventCooldown = max(
            1, context.configuration.semanticEventCooldownPositions
        )

        /// Everything the SELECTOR already guaranteed about this position.
        /// A permutation is only free if it preserves the invariants the feed
        /// was built under; `replay-eval` asserts the asset and semantic-event
        /// cooldowns by name, and a reordering that quietly broke them would
        /// be trading one repetition for another.
        func placeable(_ index: Int, at position: Int) -> Bool {
            let spec = prepared[index].spec
            let assets = Set(spec.orderedAssetIDs)
            let firstRelevant = max(0, placedAssets.count - assetCooldown)
            for prior in firstRelevant..<placedAssets.count
            where !placedAssets[prior].isDisjoint(with: assets) {
                return false
            }
            if placedClusters.last == spec.provenance.clusterID { return false }
            if spec.archetype == .heroShot, placedHero.count >= 2,
               placedHero[placedHero.count - 1], placedHero[placedHero.count - 2] {
                return false
            }
            let eventStart = max(0, output.count - eventCooldown)
            for prior in eventStart..<output.count {
                let other = output[prior]
                guard semanticEventRelated(
                    descriptors[index],
                    descriptors[other],
                    configuration: context.configuration
                ), !RankingPolicy.areStorySiblings(
                    prepared[other].candidate.clusterID,
                    spec.provenance.clusterID
                ) else { continue }
                return false
            }
            return true
        }

        /// The thing this pass exists for: does this post repeat the last
        /// screenful's occasion, or the last screenful's subject?
        func spaced(_ index: Int, at position: Int, slotsLeft: Int) -> Bool {
            let spec = prepared[index].spec
            if occasionSpacing > 0,
               RankingPolicy.formLedgerLenses.contains(spec.provenance.lens) {
                for eventID in spec.provenance.eventIDs ?? [] {
                    guard let last = lastEventPosition[eventID] else { continue }
                    let want = afford(
                        occasionSpacing,
                        remainingWithKey: pendingByEvent[eventID] ?? 0,
                        slotsLeft: slotsLeft
                    )
                    if position - last < want { return false }
                }
            }
            if subjectSpacing > 0, let key = subject(spec),
               let last = lastSubjectPosition[key] {
                // Hard once the wall has made it affordable. `afford` exists
                // because 23% of slots opening on one animal cannot be given
                // twelve slots each — but that share is the defect the budget
                // wall now removes upstream, and relaxing a gap the feed CAN
                // pay is how the residue re-bunched at the tail.
                let want = context.configuration.recurringSubjectSpacingIsHard
                    ? subjectSpacing
                    : afford(
                        subjectSpacing,
                        remainingWithKey: pendingBySubject[key] ?? 0,
                        slotsLeft: slotsLeft
                    )
                if position - last < want { return false }
            }
            // THE FORM TERM. A screenful may not be built the same way twice —
            // his complaint, and the one thing none of the walls above can see.
            //
            // `afford` is not decoration here, it is the whole rule. 61% of his
            // posts are drawn one frame to a page: 77 of them cannot be given
            // twelve slots each, cannot be given two, and the demand curve says
            // so — `slotsLeft / remaining` is 1 for a form that IS the feed, so
            // the wall stands down for it completely and an all-solo roll ships
            // exactly as it did. What it does bind is the MINORITY forms, which
            // arrive in clumps (three six-cell posts opened his feed, four in
            // one screenful on the generator) and are the only material the
            // pass has for breaking a solo run: a six-cell post pushed out of a
            // clump lands in the middle of one. Spacing the few is how the many
            // stop reading as a run.
            //
            // ROUNDING THE DEMAND CURVE UP WAS TRIED AND IS WORSE, which is the
            // same lesson `afford`'s own note records, arrived at from the
            // other side. Asking a 61% form for the even-sprinkle gap of 2
            // instead of 1 reads like the stronger rule and measures as the
            // weaker one: his longest run of one shape went 5 -> 8 and his
            // all-one-shape screenfuls 1 -> 6, because the greedy spends the
            // multi-frame posts at twice the rate the library holds them and
            // the tail is left with nothing but solos. A wall the roll cannot
            // pay banks its debt at the end.
            if formSpacing > 0, let key = formKeys[index],
               let last = lastFormPosition[key] {
                let want = afford(
                    formSpacing,
                    remainingWithKey: pendingByForm[key] ?? 0,
                    slotsLeft: slotsLeft
                )
                if position - last < want { return false }
            }
            // THE PIXEL TERM. A screenful may not hold two pages that read as
            // the same picture, whatever the labels or the event ids say. The
            // window is the occasion gap, afforded down when the feed is full
            // of this look — the same relaxation the subject term gets, for
            // the same reason.
            return lookSpaced(index, slotsLeft: slotsLeft)
        }

        /// The pixel term on its own, because it is also the second rung of
        /// the fallback ladder below.
        func lookSpaced(_ index: Int, slotsLeft: Int) -> Bool {
            guard lookBar > 0 else { return true }
            // The demand curve applies here for the reason it applies to
            // subjects: a feed whose tail is nothing but one look cannot be
            // given twelve slots between each, and a flat wall it cannot pay
            // lands its residue as ADJACENT pairs at the end — worse, where it
            // is worst. `rank.openerSpacingAfford` makes the gap flat, for
            // re-running that comparison.
            let want = RuleSwitches.isDisabled("rank.openerSpacingAfford")
                ? occasionSpacing
                : afford(
                    occasionSpacing,
                    remainingWithKey: lookKeys[index]
                        .flatMap { pendingByLook[$0] } ?? 0,
                    slotsLeft: slotsLeft
                )
            let page = pageVectors[index] ?? []
            let start = max(0, placedPages.count - want)
            guard start < placedPages.count, !page.isEmpty else { return true }
            for prior in start..<placedPages.count
            where looksSame(page, placedPages[prior]) {
                return false
            }
            return true
        }

        var moved = 0
        var unfixable = 0
        while !pending.isEmpty {
            let position = placedAssets.count
            let slotsLeft = pending.count
            let horizon = min(pending.count, lookahead)
            var pick = pending.indices.prefix(horizon).first {
                spaced(pending[$0], at: position, slotsLeft: slotsLeft)
                    && placeable(pending[$0], at: position)
            }
            if pick == nil {
                // Nothing within reach both keeps its distance and keeps the
                // selector's invariants. Honesty over tidiness: show the
                // repeat rather than delete the memory, and say so.
                //
                // Picking the LEAST repetitive placeable candidate instead of
                // the highest-ranked one was tried and measured worse — the
                // greedy trajectory changed and same-event twelve-cell windows
                // went 1 → 11 for no gain on the subject residue. When the
                // rule cannot be met, deferring to the ranking is the better
                // failure.
                unfixable += 1
                // A LADDER, NOT A NEW OBJECTIVE. The measurement above is
                // about REPLACING rank order with "least repetitive"; this
                // keeps rank order and only drops one rule at a time. The
                // rule dropped first is the one about occasions and subject
                // WORDS, because the rule kept is the one about what the
                // reader can actually see: better to show a second telling of
                // an afternoon than a second copy of a photograph. Measured
                // on the reference feed, the whole residue of same-look pairs
                // lives in the tail slots where this branch fires.
                if lookBar > 0,
                   !RuleSwitches.isDisabled("rank.openerSpacingFallback") {
                    pick = pending.indices.prefix(horizon).first {
                        lookSpaced(pending[$0], slotsLeft: slotsLeft)
                            && placeable(pending[$0], at: position)
                    }
                }
                if pick == nil {
                    pick = pending.indices.prefix(horizon).first {
                        placeable(pending[$0], at: position)
                    }
                }
            }
            let offset = pick ?? 0
            if offset != 0 { moved += 1 }
            let index = pending.remove(at: offset)
            let spec = prepared[index].spec
            spend(index)
            record(
                lens: spec.provenance.lens,
                eventIDs: spec.provenance.eventIDs ?? [],
                subject: subject(spec),
                form: formKeys[index],
                at: position
            )
            placedAssets.append(Set(spec.orderedAssetIDs))
            placedClusters.append(spec.provenance.clusterID)
            placedHero.append(spec.archetype == .heroShot)
            placedPages.append(pageVectors[index] ?? [])
            output.append(index)
        }
        // Belt and braces: the loop removes each element exactly once, but a
        // pass that silently dropped a post would look like a coverage change
        // and be diagnosed as one for hours.
        guard Set(output) == Set(selected), output.count == selected.count else {
            return (0, 0)
        }
        selected = output
        return (moved, unfixable)
    }

    // MARK: - The global sequencer

    struct SequenceOutcome {
        var ran = false
        var moved = 0
        var meanDrift = 0.0
        var maxDrift = 0
        var reserved = 0
        var radius = 0.0
        var families = 0
        var energyBefore = 0.0
        var energyAfter = 0.0
        var look = 0.0
        var family = 0.0
        var bagClass = 0.0
        var occasion = 0.0
        var form = 0.0
        /// The windowed page-shape term, reported apart from `form` because
        /// they are two different readings of one word: `form` is the drawn
        /// register of ADJACENT posts, `shape` is how many frames a screenful's
        /// worth of pages hold.
        var shape = 0.0
        var drift = 0.0
        var accepted = 0
        var refusedInvalid = 0
        /// Slots that break a selector invariant, in the finished order and in
        /// the one the delay pass handed over. The pass may never raise it.
        var violations = 0
        var seedViolations = 0

        var breakdown: String {
            String(
                format:
                    "look %.2f · family %.2f · class %.2f · occasion %.2f · "
                    + "form %.2f · shape %.2f · drift %.2f",
                look, family, bagClass, occasion, form, shape, drift
            )
        }
    }

    /// Sweep seam for the sequencer's weights.
    ///
    /// `replay-diag`'s `REPLAY_CFG_` table is the normal way to move a knob;
    /// these read the same values straight from the environment so a weight
    /// sweep costs a run rather than a rebuild even when that table is another
    /// owner's file. Defaults live in `TuningConfiguration` and nowhere else —
    /// an unset variable changes nothing. Read once per process, exactly like
    /// `EnvironmentFlags`, because ranking asks for them inside its loops.
    enum SequenceOverrides {
        private static let raw = ProcessInfo.processInfo.environment
        static func double(_ name: String, _ fallback: Double) -> Double {
            raw["REPLAY_SEQ_\(name)"].flatMap(Double.init) ?? fallback
        }
        static func int(_ name: String, _ fallback: Int) -> Int {
            raw["REPLAY_SEQ_\(name)"].flatMap(Int.init) ?? fallback
        }
    }

    /// THE FEED AS A PERMUTATION, NOT AS A QUEUE OF DELAYS.
    ///
    /// `spreadRepetition` above resolves a conflict in exactly one direction:
    /// it holds the offending post back and tries the next one. A delay pass
    /// banks its debt at the end — 123 of the reference feed's 148 posts were
    /// delayed, "10 slots had nothing else left to show and repeated anyway",
    /// and the last six slots held five covers of one family. The eye verdict
    /// of 2026-08-05 states the outcome without knowing the mechanism: "the
    /// feed still ends the way the old one ran: on the dog."
    ///
    /// THE CLASS, NOT THE INSTANCE. "The feed ends on the dog" is what one
    /// roll looks like. What is actually happening is that a QUALITY-SORTED
    /// FEED PILES ITS LEFTOVERS AT THE END: posts that may not claim an
    /// occasion — month bags, quarter residue, subject catalogues, footnotes
    /// sweeps — run 3/15 of the first decile and 10/14 of the last. On a roll
    /// with no dog in it the same shape produces a tail of whatever that roll
    /// has too much of, which is why the term that fixes it is a CLASS quota
    /// and not a subject cap.
    ///
    /// So: keep every post the ranker chose, keep the opening it designed, and
    /// search the permutations of what is left for one that no screenful reads
    /// as repetitive — under a drift budget, because the ranking is
    /// information and a permutation that ignores it puts the worst post
    /// first.
    ///
    /// THE HARD INVARIANTS ARE REFUSALS, NEVER PENALTIES. Asset cooldown,
    /// semantic-event cooldown, no run of three heroes, no adjacent identical
    /// cluster: `replay-eval` asserts these by name and a permutation that
    /// merely made them expensive would trade one repetition for another. A
    /// proposal that breaks one is rejected outright. The locked prefix cannot
    /// move because it is not in `selected` at all (retained posts are barred
    /// from candidacy by `retainedPostIDs`), and the opening cannot move
    /// because the first `openingCount` slots are held out of the movable
    /// range — the same hold `spreadRepetition` uses, for the same reason: it
    /// is a designed beam-search sequence over month/lens/era diversity that
    /// this pass does not model.
    ///
    /// SEEDED FROM THE DELAY PASS, so the search starts from today's feed and
    /// a run that finds nothing is today's feed exactly. Seeded from
    /// `context.seed` so two runs of one input are byte-identical.
    static func globalSequence(
        selected: inout [Int],
        prepared: [PreparedPost],
        descriptors: [StoryDescriptor],
        assetSubjectKeys: [String: String],
        assetsByID: [String: AssetRecord],
        pageLaw: PageLaw,
        context: RankingContext
    ) -> SequenceOutcome {
        var outcome = SequenceOutcome()
        guard !RuleSwitches.isDisabled("rank.globalSequence") else { return outcome }
        let window = max(0, context.configuration.occasionSpacingPositions)
        guard window > 0 else { return outcome }

        let held = min(selected.count, max(0, context.configuration.openingCount))
        let movable = Array(selected[held...])
        let count = movable.count
        guard count >= 4 else { return outcome }
        let base = context.feedState.queue.count + held

        // ---- what every term needs to know about a post, computed once

        let assets = movable.map { Set(prepared[$0].spec.orderedAssetIDs) }
        let clusters = movable.map { prepared[$0].spec.provenance.clusterID }
        let heroes = movable.map { prepared[$0].spec.archetype == .heroShot }
        let pages = movable.map {
            RankingPolicy.arrivingPageVectors(
                prepared[$0].spec, signals: context.signals, law: pageLaw
            )
        }
        let forms = movable.map { index -> String in
            let spec = prepared[index].spec
            return RankingPolicy.formRegister(
                layout: spec.drawnLayout,
                frameCount: Set(spec.orderedAssetIDs).count,
                videoCount: spec.orderedAssetIDs
                    .filter { spec.videoTrims[$0] != nil }.count,
                pageCount: pageLaw.pageCount(of: spec)
            )
        }

        /// May this post claim the occasions its frames were shot at?
        ///
        /// `budgetWall.claimsOccasion`'s test, applied here for the second of
        /// its two consequences. The wall already refuses these claims for the
        /// fold graph (22 aggregates refused on the reference feed) because an
        /// aggregate's `eventIDs` are re-derived over its FRAMES downstream in
        /// `M2PostGeneration.generateInternal` — three dog catalogues claim 18,
        /// 18 and 8 capture events they were never built from. Spacing read
        /// those same ids raw, so one catalogue spent eighteen real occasions'
        /// spacing budget. A post that may not claim an occasion may not spend
        /// that occasion's budget either.
        ///
        /// The same predicate names the BAG CLASS, which is the whole point:
        /// the thing the ending is made of is not a subject, it is everything
        /// the pipeline could not attach to an occasion.
        func claims(_ index: Int) -> Bool {
            let spec = prepared[index].spec
            guard RankingPolicy.formLedgerLenses.contains(spec.provenance.lens)
            else { return false }
            guard !RuleSwitches.isDisabled("rank.occasionClaimSpan") else { return true }
            let dates = spec.orderedAssetIDs.compactMap { assetsByID[$0]?.creationDate }
            guard let first = dates.min(), let last = dates.max() else { return false }
            return last.timeIntervalSince(first) / 86_400
                <= Double(context.configuration.occasionClaimSpanDays)
        }
        let claimed = movable.map(claims)
        let events: [Set<String>] = movable.indices.map {
            claimed[$0] ? Set(prepared[movable[$0]].spec.provenance.eventIDs ?? []) : []
        }
        // Cluster-id prefixes the aggregate builders mint, for the posts whose
        // span happens to be short — a one-day month bag is still a bag.
        let bagged = movable.indices.map { local -> Bool in
            let id = clusters[local]
            if id.hasPrefix("month:") || id.hasPrefix("quarter:")
                || id.hasPrefix("subject:") { return true }
            if id.contains(":footnotes") || id.contains(":uncovered") { return true }
            return !claimed[local]
        }

        // ---- the visual families, at a radius READ OFF THE ROLL
        //
        // `families.py` types 0.78, calibrated on his roll — the tuned-constant
        // class NIGHT-ORDERS says to delete. The recipe instead: every cover's
        // distance to its nearest other cover, and the MEDIAN of that
        // distribution. It is the roll saying how far apart its pictures
        // usually are, and two covers closer than that are closer than typical,
        // which is what a family is. On the reference roll it lands on 0.763
        // and reproduces families.py's own reading at 0.78 (48 collisions,
        // largest family 21 of 148). On a foreign roll it lands somewhere else,
        // which is the point.
        let covers: [[Double]] = movable.map { index in
            prepared[index].spec.orderedAssetIDs.first
                .flatMap { context.signals[$0]?.featureVector } ?? []
        }
        var coverNearest: [Double] = []
        for left in covers.indices where !covers[left].isEmpty {
            var best = Double.infinity
            for right in covers.indices
            where right != left && !covers[right].isEmpty {
                let d = ReplayMath.vectorDistance(covers[left], covers[right])
                    ?? .infinity
                if d < best { best = d }
            }
            if best.isFinite { coverNearest.append(best) }
        }
        let radius: Double = {
            guard coverNearest.count >= 3 else { return 0 }
            let sorted = coverNearest.sorted()
            return sorted[sorted.count / 2]
        }()
        outcome.radius = radius

        /// Any frame against any frame — a packed post arrives on six
        /// photographs and the reader who says "that is the dog again" is
        /// reading all of them. `spreadRepetition.looksSame`'s rule.
        func pageDistance(_ left: Int, _ right: Int) -> Double {
            var best = Double.infinity
            for lhs in pages[left] {
                for rhs in pages[right] {
                    if let d = ReplayMath.vectorDistance(lhs, rhs), d < best {
                        best = d
                    }
                }
            }
            return best
        }
        var distance = [[Double]](
            repeating: [Double](repeating: .infinity, count: count), count: count
        )
        for left in 0..<count {
            distance[left][left] = 0
            for right in (left + 1)..<count {
                let d = pageDistance(left, right)
                distance[left][right] = d
                distance[right][left] = d
            }
        }
        // LEADER clustering, densest first — never single linkage, which at
        // this radius chains a stadium to a sofa and blobs 60 of 139 covers
        // into one family (measured, `newloop/magic/families.py`).
        var familyOf = [Int](repeating: -1, count: count)
        if radius > 0 {
            var remaining = Set(0..<count)
            var next = 0
            while !remaining.isEmpty {
                var leader = remaining.min() ?? 0
                var bestCount = -1
                for candidate in remaining.sorted() {
                    let size = remaining.reduce(0) {
                        $0 + (distance[candidate][$1] < radius ? 1 : 0)
                    }
                    if size > bestCount { bestCount = size; leader = candidate }
                }
                let members = remaining.filter { distance[leader][$0] < radius }
                for member in members { familyOf[member] = next }
                remaining.subtract(members)
                next += 1
            }
            outcome.families = next
        }
        var familySize: [Int: Int] = [:]
        for id in familyOf where id >= 0 { familySize[id, default: 0] += 1 }

        // ---- the energy, as ONE precomputed pair matrix
        //
        // Every windowed term uses the same 1/gap kernel, so look, occasion,
        // family and class collapse into a single weight per pair and the
        // annealer's inner loop is 24 array reads. Ported from the prototype
        // (`newloop/magic/reorder.py`), not re-derived: its honest reading was
        // drift 0.30 with family 1.2 giving SAME-LOOK 0, adjacent-same-form 0,
        // collisions 98 -> 46 and worst window 3/12 — the arithmetic floor for
        // a 29-member family in 139 slots — at mean drift 9.6 slots.
        let bar = max(0, context.configuration.openerSameLookDistance)
        let lookWeight = SequenceOverrides.double(
            "LOOK", context.configuration.sequenceLookWeight)
        let familyWeight = SequenceOverrides.double(
            "FAMILY", context.configuration.sequenceFamilyWeight)
        let classWeight = SequenceOverrides.double(
            "CLASS", context.configuration.sequenceClassWeight)
        let occasionWeight = SequenceOverrides.double(
            "OCCASION", context.configuration.sequenceOccasionWeight)
        let formWeight = SequenceOverrides.double(
            "FORM", context.configuration.sequenceFormWeight)
        // THE SHAPE TERM, and it is WINDOWED where the form term above is only
        // adjacent — because it has to be, and because it may be.
        //
        // Has to be: the delay pass hands this search a seed whose shapes are
        // spread, and the search spends that spread on terms it can see. Both
        // were measured on his own library — the delay pass alone moved
        // same-shape-within-five 211 -> 182, and after the annealer ran it was
        // back at 206, his nine-post run of one shape untouched. A rule the
        // pass below cannot see is a rule that does not ship.
        //
        // May be: the class quota above is one-sided and windowed rather than
        // pairwise BECAUSE a leftover is a worse post, so a symmetric term buys
        // a clean ending by dragging month bags into the opening. A shape is
        // not a quality. Nothing is made worse by a six-cell page arriving
        // early, so form is the one thing here that wants the plain symmetric
        // spread, at both ends, and the pair matrix already carries it for
        // free — no per-iteration cost, exact deltas, same 1/gap kernel.
        //
        // Weight defaults to the adjacent term's, which is deliberately the
        // smallest in the table: this must bend an order, never overrule what
        // the feed is ABOUT. `REPLAY_SEQ_SHAPE` sweeps it alone.
        let shapeWeight = RuleSwitches.isDisabled("rank.spreadByForm")
            ? 0
            : SequenceOverrides.double(
                "SHAPE", context.configuration.sequenceShapeWeight
            )
        let shapes = shapeWeight > 0
            ? movable.map {
                RankingPolicy.pageShapeKey(prepared[$0].spec, law: pageLaw)
            }
            : []
        // THE SAME ANIMAL IS ONE FAMILY, HOWEVER IT IS LIT.
        //
        // The visual families are cut at the roll's own radius, and a dog on a
        // sofa at night is further than that from the same dog in the snow. So
        // this search could not see them as one thing, and spent the spacing the
        // delay pass had bought.
        let subjects: [String?] = RuleSwitches.isDisabled("rank.sequenceBySubject")
            ? [String?](repeating: nil, count: count)
            : movable.map {
                RankingPolicy.arrivingSubject(
                    prepared[$0].spec, keys: assetSubjectKeys, law: pageLaw
                ).flatMap(RecurringSubjectBudget.pet)
            }
        let driftWeight = SequenceOverrides.double(
            "DRIFT", context.configuration.sequenceDriftWeight)
        let iterations = max(0, SequenceOverrides.int(
            "ITERS", context.configuration.sequenceIterations))

        var pairWeight = [[Double]](
            repeating: [Double](repeating: 0, count: count), count: count
        )
        var pairLook = pairWeight
        var pairFamily = pairWeight
        var pairOccasion = pairWeight
        var pairShape = pairWeight
        for left in 0..<count {
            for right in (left + 1)..<count {
                var look = 0.0
                if bar > 0 {
                    let d = distance[left][right]
                    if d < bar { look = lookWeight * (bar - d) / bar }
                }
                let sameLook = radius > 0 && familyOf[left] == familyOf[right]
                    && (familySize[familyOf[left]] ?? 0) >= 2
                let sameSubject = subjects[left] != nil
                    && subjects[left] == subjects[right]
                let family = sameLook || sameSubject ? familyWeight : 0
                let occasion = events[left].isDisjoint(with: events[right])
                    ? 0 : occasionWeight
                let shape = shapes.isEmpty || shapes[left] != shapes[right]
                    ? 0 : shapeWeight
                pairLook[left][right] = look
                pairLook[right][left] = look
                pairFamily[left][right] = family
                pairFamily[right][left] = family
                pairOccasion[left][right] = occasion
                pairOccasion[right][left] = occasion
                pairShape[left][right] = shape
                pairShape[right][left] = shape
                let total = look + family + occasion + shape
                pairWeight[left][right] = total
                pairWeight[right][left] = total
            }
        }

        // ---- the hard invariants, as pair matrices
        let assetCooldown = max(1, context.configuration.assetCooldownPositions)
        let eventCooldown = max(
            1, context.configuration.semanticEventCooldownPositions
        )
        var assetConflict = [[Bool]](
            repeating: [Bool](repeating: false, count: count), count: count
        )
        var eventConflict = assetConflict
        var sameCluster = assetConflict
        for left in 0..<count {
            for right in (left + 1)..<count {
                let asset = !assets[left].isDisjoint(with: assets[right])
                assetConflict[left][right] = asset
                assetConflict[right][left] = asset
                let cluster = clusters[left] == clusters[right]
                sameCluster[left][right] = cluster
                sameCluster[right][left] = cluster
                let event = semanticEventRelated(
                    descriptors[movable[left]],
                    descriptors[movable[right]],
                    configuration: context.configuration
                ) && !RankingPolicy.areStorySiblings(
                    prepared[movable[left]].candidate.clusterID,
                    prepared[movable[right]].candidate.clusterID
                )
                eventConflict[left][right] = event
                eventConflict[right][left] = event
            }
        }

        // The frozen prefix — the retained queue and the designed opening —
        // constrains where a movable post may land at all. Resolved once, into
        // the earliest absolute slot each post is allowed to take.
        var frozenAssets: [Set<String>] = context.feedState.queue.map {
            Set($0.orderedAssetIDs)
        }
        var frozenHero: [Bool] = context.feedState.queue.map {
            $0.archetype == .heroShot
        }
        var frozenCluster: [String] = context.feedState.queue.map {
            $0.provenance.clusterID
        }
        var frozenShape: [String] = shapeWeight > 0
            ? context.feedState.queue.map {
                RankingPolicy.pageShapeKey($0, law: pageLaw)
            }
            : []
        var frozenPrepared: [Int?] = context.feedState.queue.map { _ in nil }
        for index in selected[..<held] {
            frozenAssets.append(Set(prepared[index].spec.orderedAssetIDs))
            frozenHero.append(prepared[index].spec.archetype == .heroShot)
            frozenCluster.append(prepared[index].spec.provenance.clusterID)
            if shapeWeight > 0 {
                frozenShape.append(
                    RankingPolicy.pageShapeKey(
                        prepared[index].spec, law: pageLaw
                    )
                )
            }
            frozenPrepared.append(index)
        }
        var earliest = [Int](repeating: base, count: count)
        var forbiddenFirst = [Bool](repeating: false, count: count)
        for local in 0..<count {
            var floorSlot = base
            for slot in frozenAssets.indices
            where !frozenAssets[slot].isDisjoint(with: assets[local]) {
                floorSlot = max(floorSlot, slot + assetCooldown + 1)
            }
            for slot in frozenPrepared.indices {
                guard let other = frozenPrepared[slot],
                      slot >= context.feedState.queue.count else { continue }
                guard semanticEventRelated(
                    descriptors[movable[local]],
                    descriptors[other],
                    configuration: context.configuration
                ), !RankingPolicy.areStorySiblings(
                    prepared[other].candidate.clusterID,
                    clusters[local]
                ) else { continue }
                floorSlot = max(floorSlot, slot + eventCooldown + 1)
            }
            earliest[local] = floorSlot
            if frozenCluster.last == clusters[local] { forbiddenFirst[local] = true }
            if heroes[local], frozenHero.count >= 2,
               frozenHero[frozenHero.count - 1],
               frozenHero[frozenHero.count - 2] {
                forbiddenFirst[local] = true
            }
        }

        var order = Array(0..<count)
        var conflict = [UInt8](repeating: 0, count: count * count)
        for a in 0..<count {
            for b in 0..<count {
                conflict[a * count + b] = (assetConflict[a][b] ? 1 : 0)
                    | (eventConflict[a][b] ? 2 : 0) | (sameCluster[a][b] ? 4 : 0)
            }
        }

        func heroAt(_ position: Int, _ arrangement: [Int]) -> Bool {
            if position >= 0 { return heroes[arrangement[position]] }
            let slot = frozenHero.count + position
            return slot >= 0 ? frozenHero[slot] : false
        }
        /// Everything the SELECTOR guaranteed, re-checked for one slot.
        func valid(_ arrangement: [Int], at position: Int) -> Bool {
            let item = arrangement[position]
            if base + position < earliest[item] { return false }
            if position == 0, forbiddenFirst[item] { return false }
            if position > 0, conflict[arrangement[position - 1] * count + item] & 4 != 0 {
                return false
            }
            if heroes[item], heroAt(position - 1, arrangement),
               heroAt(position - 2, arrangement) { return false }
            var prior = max(0, position - assetCooldown)
            while prior < position {
                if conflict[arrangement[prior] * count + item] & 1 != 0 { return false }
                prior += 1
            }
            prior = max(0, position - eventCooldown)
            while prior < position {
                if conflict[arrangement[prior] * count + item] & 2 != 0 { return false }
                prior += 1
            }
            return true
        }
        // NOT "is this arrangement legal" but "is it any LESS legal than the
        // one the selector handed me".
        //
        // `spreadRepetition`'s fallback ladder ends in `let offset = pick ?? 0`
        // — when nothing within reach is placeable it places the post anyway,
        // on purpose ("show the repeat rather than delete the memory"). So the
        // order this pass is seeded with can already break an invariant, and an
        // earlier draft that demanded a globally valid result SILENTLY DID
        // NOTHING on exactly such a feed: on camroll1 it refused its own output
        // and the foreign roll kept its nine-in-twelve leftover window while
        // his roll was fixed. That is the overfitting law's second clause
        // caught in the act, and it is why the test is now relative.
        //
        // A slot's legality depends on its own occupant and on the `reach`
        // slots BEFORE it, so swapping at `position` can only change the
        // verdict for `position` itself and the slots after it.
        let reach = max(assetCooldown, eventCooldown) + 2
        func violations(_ arrangement: [Int], from position: Int) -> Int {
            let high = min(count - 1, position + reach)
            var total = 0
            for slot in position...high where !valid(arrangement, at: slot) {
                total += 1
            }
            return total
        }
        func totalViolations(_ arrangement: [Int]) -> Int {
            var total = 0
            for slot in 0..<count where !valid(arrangement, at: slot) { total += 1 }
            return total
        }

        // ---- THE CLOSING RESERVE
        //
        // A permutation cannot invent a finale. The prototype's reordered
        // ending was three dogs instead of ten and still closed on a classroom
        // projector and a parked van, because a shuffle can only move what the
        // tail already holds. The reserve is what makes the ending a DECISION:
        // before sequencing, the strongest posts still available are moved into
        // the last screenful and pinned there.
        //
        // The strength proxy is LABEL-BLIND — sole-cluster counts are answer
        // key, not runtime — and it is a lexicographic order rather than a
        // weighted sum so there is no constant to tune: a peopled cover, then
        // a caption that names something, then not being a leftover, then rank.
        //
        // The candidates come from the BACK HALF of the ranking. Taking the
        // feed's best posts out of the head to decorate the tail would trade
        // one problem for another; taking the best of what was already going
        // to be down there costs the head nothing.
        var reserved = Set<Int>()
        let reserveTarget = RuleSwitches.isDisabled("rank.closingReserve")
            ? 0
            : min(window, count / 4)
        if reserveTarget > 0 {
            func peopled(_ local: Int) -> Bool {
                guard let cover = prepared[movable[local]].spec.orderedAssetIDs.first
                else { return false }
                return (context.signals[cover]?.faceCount ?? 0) > 0
            }
            func depth(_ local: Int) -> Int {
                Set(prepared[movable[local]].spec.orderedAssetIDs).count
            }
            // The back half plus, from the second quarter on, anything DEEP.
            // The delivered feed's back half held zero posts over 7 frames —
            // a size-blind reserve drawing on the back half alone can only
            // ever decorate the tail with more of the tail. The head's top
            // quarter stays untouchable; the depth exemption reaches only the
            // stories the greedy spent mid-feed.
            let pool = (0..<count).filter {
                $0 >= count / 2 || ($0 >= count / 4 && depth($0) >= 8)
            }
            let ranked = pool.sorted { left, right in
                let leftKey = (
                    peopled(left) ? 0 : 1,
                    depth(left) >= 8 ? 0 : 1,
                    (prepared[movable[left]].spec.captionNamesNothing ?? true) ? 1 : 0,
                    bagged[left] ? 1 : 0,
                    left
                )
                let rightKey = (
                    peopled(right) ? 0 : 1,
                    depth(right) >= 8 ? 0 : 1,
                    (prepared[movable[right]].spec.captionNamesNothing ?? true) ? 1 : 0,
                    bagged[right] ? 1 : 0,
                    right
                )
                return leftKey < rightKey
            }
            // ONE PER FAMILY, and this is load-bearing rather than tidy. The
            // reserve zone IS one screenful, so two reserved posts of one
            // family are inside each other's window with nowhere to go — the
            // annealer may only swap WITHIN the zone and cannot separate them.
            // Measured: without this clause the closing screenful came back
            // holding two covers of one family and `tailscore.py`'s ENDING
            // line failed on the very slots the reserve exists to fix.
            var reservedFamilies: Set<Int> = []
            var reservedSubjects: Set<String> = []
            let shortlist = ranked.filter { item in
                if let subject = subjects[item],
                   !reservedSubjects.insert(subject).inserted { return false }
                let family = familyOf[item]
                guard family >= 0, (familySize[family] ?? 0) >= 2 else { return true }
                return reservedFamilies.insert(family).inserted
            }
            // Moved by VALID transpositions only, so the arrangement the
            // annealer starts from still satisfies every selector invariant. A
            // post that cannot legally reach the closing screenful is simply
            // not reserved — no invariant is ever traded for a finale.
            for item in shortlist.prefix(reserveTarget) {
                guard let from = order.firstIndex(of: item), from < count - window
                else {
                    reserved.insert(item)
                    continue
                }
                var placed = false
                for to in stride(from: count - 1, through: count - window, by: -1)
                where !reserved.contains(order[to]) {
                    var trial = order
                    trial.swapAt(from, to)
                    let before = violations(order, from: from)
                        + violations(order, from: to)
                    let after = violations(trial, from: from)
                        + violations(trial, from: to)
                    guard after <= before else { continue }
                    order = trial
                    placed = true
                    break
                }
                if placed { reserved.insert(item) }
            }
            outcome.reserved = reserved.count
        }
        let reserveZone = count - window

        // ---- the annealer
        let seeded = order
        var origin = [Int](repeating: 0, count: count)
        for (position, item) in seeded.enumerated() { origin[item] = position }

        func kernel(_ gap: Int) -> Double {
            1.0 - Double(gap - 1) / Double(window)
        }
        /// What one pet pays on top for standing next to itself, or one post
        /// away. The kernel above is nearly flat there, so when a fifth of a
        /// feed is the dog, two dogs side by side cost the search no more than
        /// two dogs three posts apart, and it left them side by side.
        func touching(_ gap: Int) -> Double {
            gap == 1 ? 3 * familyWeight : gap == 2 ? familyWeight : 0
        }
        func petCrowding(_ arrangement: [Int], _ position: Int, ahead: Bool) -> Double {
            guard let pet = subjects[arrangement[position]] else { return 0 }
            var cost = 0.0
            for offset in ahead ? [1, 2] : [-2, -1, 1, 2] {
                let slot = position + offset
                guard slot >= 0, slot < count,
                      subjects[arrangement[slot]] == pet else { continue }
                cost += touching(abs(offset))
            }
            return cost
        }

        // THE SCREENFUL THAT STRADDLES THE OPENING.
        //
        // Every windowed term here is scored over the MOVABLE posts alone, as
        // if the feed began at the first one. It does not: the reader arrives
        // at slot zero having just swiped through a designed opening, and a
        // screenful that spans the join is still a screenful. Measured on the
        // generator, where this shows up as a shape and not as a look: the
        // over-quota windows on all three seeds started at slots 2 to 8 — the
        // join itself, the one stretch nothing was pricing — 4 six-cell posts
        // inside five slots on seed 21, three on 47.
        //
        // Only the shape term is seeded this way, because only the shape term
        // is new. Doing it for look, family and occasion would change three
        // shipped terms in a pass whose weights were measured as a set, and
        // that is a separate piece of work with its own before-and-after.
        //
        // The cost is one array read per slot: for a movable slot inside the
        // first window, what the frozen tail already charges a post of each
        // shape. `nil` for anything further in, which is most of the feed.
        var frozenShapeCost: [String: [Double]] = [:]
        if shapeWeight > 0, window > 0, !frozenShape.isEmpty {
            let empty = [Double](repeating: 0, count: window)
            for position in 0..<window {
                for (back, key) in frozenShape.reversed().enumerated() {
                    let gap = position + 1 + back
                    guard gap <= window else { break }
                    var costs = frozenShapeCost[key] ?? empty
                    costs[position] += kernel(gap) * shapeWeight
                    frozenShapeCost[key] = costs
                }
            }
        }
        // The subject straddles the join the same way, and is charged for it in
        // the same currency: the dog that closed the opening and the dog that
        // follows it are one screenful.
        var frozenSubjectCost: [String: [Double]] = [:]
        if window > 0, subjects.contains(where: { $0 != nil }) {
            let frozenSubjects = (context.feedState.queue
                + selected[..<held].map { prepared[$0].spec }).suffix(window).map {
                RankingPolicy.arrivingSubject($0, keys: assetSubjectKeys, law: pageLaw)
                    .flatMap(RecurringSubjectBudget.pet)
            }
            for position in 0..<window {
                for (back, key) in frozenSubjects.reversed().enumerated() {
                    let gap = position + 1 + back
                    guard gap <= window else { break }
                    guard let key else { continue }
                    frozenSubjectCost[
                        key, default: [Double](repeating: 0, count: window)
                    ][position] += kernel(gap) * familyWeight + touching(gap)
                }
            }
        }
        func frozenPenalty(_ item: Int, at position: Int) -> Double {
            guard position < window else { return 0 }
            var cost = 0.0
            if !shapes.isEmpty, let costs = frozenShapeCost[shapes[item]] {
                cost += costs[position]
            }
            if let subject = subjects[item], let costs = frozenSubjectCost[subject] {
                cost += costs[position]
            }
            return cost
        }

        // ---- THE CLASS QUOTA, and it is ONE-SIDED on purpose.
        //
        // The defect is not that the head is too clean, it is that the tail is
        // nothing but leftovers: BAG-class posts run 3/15 of the first decile
        // and 10/14 of the last. A symmetric term — every pair of leftovers
        // inside a screenful penalised — was built first and MEASURED WORSE
        // for the reader it is for: it flattens the deciles to 4,4,5,5,4,4,5,
        // 4,5,3, which fixes the ending by moving three month bags per decile
        // INTO the good opening, at a mean drift of 19.9 slots. That trade is
        // banked as a negative in `worldA/order/WHAT-LANDED.md`.
        //
        // So the term is a CAP, not a target: a window pays only for the
        // leftovers it holds ABOVE the feed-wide share, with one slot of slack
        // — the same bar `tailscore.py` gates on. A head already under the
        // share is free, the sequencer stops spending drift to make it worse,
        // and the tail still cannot be a shelf.
        let bagCount = bagged.filter { $0 }.count
        let quota = Int(
            (Double(bagCount) * Double(window) / Double(count)).rounded(.up)
        ) + 1
        let windowStarts = max(1, count - window + 1)
        var windowBags = [Int](repeating: 0, count: windowStarts)
        func rebuildWindows(_ arrangement: [Int]) {
            for start in 0..<windowStarts {
                var total = 0
                for slot in start..<min(count, start + window)
                where bagged[arrangement[slot]] { total += 1 }
                windowBags[start] = total
            }
        }
        func windowRange(_ position: Int) -> Range<Int> {
            max(0, position - window + 1)..<min(windowStarts, position + 1)
        }
        /// What the penalty would change by if this slot gained or lost a
        /// leftover — computed against the CURRENT window counts, so the two
        /// halves of a swap must be applied in sequence.
        func classDelta(_ position: Int, _ change: Int) -> Double {
            guard change != 0 else { return 0 }
            var delta = 0.0
            for start in windowRange(position) {
                let before = max(0, windowBags[start] - quota)
                let after = max(0, windowBags[start] + change - quota)
                delta += classWeight * Double(after - before)
            }
            return delta
        }
        // ---- THE SHAPE CAP, the same instrument pointed at the same defect.
        //
        // The pair term above spreads shapes that CAN be spread; it cannot hold
        // a bar, because holding one costs drift and drift is the heaviest
        // weight in the table. Measured on the generator at three seeds: with
        // the pair term alone, six-cell posts still landed 4-in-5 on seeds 21
        // and 33 whatever weight it was given (0.25 through 2.0 all failed, and
        // the higher weights bought it by dragging other terms). A screenful is
        // a COUNT, so the term that holds it has to be one.
        //
        // Read the class quota's note above for why a cap and not a target —
        // every word of it applies here, and the bar is derived the same way:
        // the shape's own share of a screenful, plus one slot of slack. A form
        // that is 61% of his feed is allowed 4 of every 5 slots and pays
        // nothing; four six-cell posts in five slots, when six-cell posts are
        // 18% of the feed, pays for two.
        //
        // THE WINDOW STARTS BEFORE THE FEED DOES. The reader arrives at the
        // first movable slot having just swiped the opening, so the counting
        // runs over the frozen tail as well — those slots cannot move, but
        // their shapes are part of every screenful that straddles the join,
        // which is precisely where the generator's worst windows were.
        let shapeCapWeight = shapeWeight > 0
            ? SequenceOverrides.double(
                "SHAPECAP", context.configuration.sequenceShapeCapWeight
            )
            : 0
        var shapeIDs = [Int](repeating: -1, count: count)
        var shapeQuota: [Int] = []
        var leadShapes: [Int] = []
        if shapeCapWeight > 0, window > 0 {
            var keys: [String: Int] = [:]
            func identify(_ key: String) -> Int {
                if let known = keys[key] { return known }
                let next = keys.count
                keys[key] = next
                return next
            }
            for local in 0..<count { shapeIDs[local] = identify(shapes[local]) }
            leadShapes = frozenShape.suffix(max(0, window - 1)).map(identify)
            var totals = [Int](repeating: 0, count: keys.count)
            for id in shapeIDs where id >= 0 { totals[id] += 1 }
            for id in leadShapes { totals[id] += 1 }
            let feed = count + leadShapes.count
            shapeQuota = totals.map {
                Int((Double($0) * Double(window) / Double(feed)).rounded(.up)) + 1
            }
        }
        // Slot 0 of the counting is the first frozen slot in reach, so a
        // movable position sits `lead` slots along.
        let lead = leadShapes.count
        let shapeStarts = shapeQuota.isEmpty
            ? 0
            : max(1, lead + count - window + 1)
        var windowShapes = [[Int]](
            repeating: [Int](repeating: 0, count: shapeQuota.count),
            count: shapeStarts
        )
        func rebuildShapeWindows(_ arrangement: [Int]) {
            guard shapeStarts > 0 else { return }
            for start in 0..<shapeStarts {
                var counts = [Int](repeating: 0, count: shapeQuota.count)
                for slot in start..<min(lead + count, start + window) {
                    let id = slot < lead
                        ? leadShapes[slot]
                        : shapeIDs[arrangement[slot - lead]]
                    if id >= 0 { counts[id] += 1 }
                }
                windowShapes[start] = counts
            }
        }
        func shapeWindowRange(_ position: Int) -> Range<Int> {
            let slot = position + lead
            return max(0, slot - window + 1)..<min(shapeStarts, slot + 1)
        }
        func shapeDelta(_ position: Int, _ id: Int, _ change: Int) -> Double {
            guard id >= 0, change != 0, shapeStarts > 0 else { return 0 }
            var delta = 0.0
            for start in shapeWindowRange(position) {
                let held = windowShapes[start][id]
                let before = max(0, held - shapeQuota[id])
                let after = max(0, held + change - shapeQuota[id])
                delta += shapeCapWeight * Double(after - before)
            }
            return delta
        }
        func applyShape(_ position: Int, _ id: Int, _ change: Int) {
            guard id >= 0, change != 0, shapeStarts > 0 else { return }
            for start in shapeWindowRange(position) {
                windowShapes[start][id] += change
            }
        }
        /// The whole cap, for `total` — the annealer uses the deltas above.
        func shapePenalty(_ arrangement: [Int]) -> Double {
            guard shapeStarts > 0 else { return 0 }
            var energy = 0.0
            for start in 0..<shapeStarts {
                var counts = [Int](repeating: 0, count: shapeQuota.count)
                for slot in start..<min(lead + count, start + window) {
                    let id = slot < lead
                        ? leadShapes[slot]
                        : shapeIDs[arrangement[slot - lead]]
                    if id >= 0 { counts[id] += 1 }
                }
                for (id, held) in counts.enumerated() {
                    energy += shapeCapWeight * Double(max(0, held - shapeQuota[id]))
                }
            }
            return energy
        }

        func applyClass(_ position: Int, _ change: Int) {
            guard change != 0 else { return }
            for start in windowRange(position) { windowBags[start] += change }
        }
        func classPenalty(_ arrangement: [Int]) -> Double {
            var energy = 0.0
            for start in 0..<windowStarts {
                var total = 0
                for slot in start..<min(count, start + window)
                where bagged[arrangement[slot]] { total += 1 }
                energy += classWeight * Double(max(0, total - quota))
            }
            return energy
        }
        rebuildWindows(order)
        rebuildShapeWindows(order)
        /// Every term that involves this slot. `local(a) + local(b)` before and
        /// after a swap is an exact delta: the pair {a,b} itself keeps its gap
        /// and so contributes the same double-counted amount on both sides.
        func local(_ arrangement: [Int], _ position: Int) -> Double {
            let item = arrangement[position]
            var energy = 0.0
            let low = max(0, position - window)
            let high = min(count - 1, position + window)
            for slot in low...high where slot != position {
                let weight = pairWeight[item][arrangement[slot]]
                if weight != 0 { energy += kernel(abs(slot - position)) * weight }
            }
            if position > 0, forms[arrangement[position - 1]] == forms[item] {
                energy += formWeight
            }
            if position + 1 < count, forms[arrangement[position + 1]] == forms[item] {
                energy += formWeight
            }
            energy += frozenPenalty(item, at: position)
            energy += petCrowding(arrangement, position, ahead: false)
            if !reserved.contains(item) {
                energy += driftWeight
                    * Double(abs(position - origin[item])) / Double(count)
            }
            return energy
        }
        func total(_ arrangement: [Int]) -> Double {
            var energy = 0.0
            for position in 0..<count {
                let item = arrangement[position]
                let high = min(count - 1, position + window)
                if position < high {
                    for slot in (position + 1)...high {
                        let weight = pairWeight[item][arrangement[slot]]
                        if weight != 0 {
                            energy += kernel(slot - position) * weight
                        }
                    }
                }
                if position + 1 < count,
                   forms[arrangement[position + 1]] == forms[item] {
                    energy += formWeight
                }
                energy += frozenPenalty(item, at: position)
                energy += petCrowding(arrangement, position, ahead: true)
                if !reserved.contains(item) {
                    energy += driftWeight
                        * Double(abs(position - origin[item])) / Double(count)
                }
            }
            return energy + classPenalty(arrangement) + shapePenalty(arrangement)
        }

        outcome.energyBefore = total(order)
        var current = outcome.energyBefore
        var best = order
        var bestEnergy = current
        var generator = ReplaySeededGenerator(
            seed: context.seed ^ 0x5EC0_DE05_0805_1234
        )
        let startTemperature = 0.8
        let endTemperature = 0.004
        var iteration = 0
        while iteration < iterations {
            iteration += 1
            let fraction = Double(iteration) / Double(max(1, iterations))
            let temperature = startTemperature
                * pow(endTemperature / startTemperature, fraction)
            let left = generator.index(upperBound: count)
            let right = generator.index(upperBound: count)
            if left == right { continue }
            // ZONES. A reserved post may only move inside the closing
            // screenful and an unreserved one may never enter it, so the
            // finale survives the search that follows it.
            if reserveTarget > 0 {
                let leftReserved = left >= reserveZone
                let rightReserved = right >= reserveZone
                if leftReserved != rightReserved { continue }
            }
            let legalBefore = violations(order, from: left)
                + violations(order, from: right)
            order.swapAt(left, right)
            let legalTrial = violations(order, from: left)
                + violations(order, from: right)
            order.swapAt(left, right)
            guard legalTrial <= legalBefore else {
                outcome.refusedInvalid += 1
                continue
            }
            let before = local(order, left) + local(order, right)
            // The quota is a window term, not a pair term, so its delta is
            // taken here — against the counts as they stand — and applied in
            // sequence, because the two slots' windows overlap when the swap
            // is short.
            let leftChange = (bagged[order[right]] ? 1 : 0)
                - (bagged[order[left]] ? 1 : 0)
            var quotaDelta = classDelta(left, leftChange)
            applyClass(left, leftChange)
            quotaDelta += classDelta(right, -leftChange)
            applyClass(right, -leftChange)
            // The shape cap is two keys rather than a count, so each slot gives
            // up the shape it held and takes the other's. Applied in sequence
            // for the same reason the class quota is: the two slots' windows
            // overlap when the swap is short.
            let leftShape = shapeIDs[order[left]]
            let rightShape = shapeIDs[order[right]]
            /// Every half of the exchange, in the order they must be applied
            /// and — reversed, with the sign flipped — undone.
            let shapeMoves: [(position: Int, id: Int, change: Int)] =
                leftShape == rightShape
                ? []
                : [
                    (left, leftShape, -1), (left, rightShape, 1),
                    (right, rightShape, -1), (right, leftShape, 1)
                ]
            for move in shapeMoves {
                quotaDelta += shapeDelta(move.position, move.id, move.change)
                applyShape(move.position, move.id, move.change)
            }
            func undoShape() {
                for move in shapeMoves.reversed() {
                    applyShape(move.position, move.id, -move.change)
                }
            }
            order.swapAt(left, right)
            let after = local(order, left) + local(order, right)
            let delta = after - before + quotaDelta
            if delta <= 0 || generator.nextUnit() < exp(-delta / max(1e-6, temperature)) {
                current += delta
                outcome.accepted += 1
                if current < bestEnergy - 1e-9 {
                    bestEnergy = current
                    best = order
                }
            } else {
                order.swapAt(left, right)
                applyClass(right, leftChange)
                applyClass(left, -leftChange)
                undoShape()
            }
        }
        order = best
        if ProcessInfo.processInfo.environment["REPLAY_TRACE_SEQUENCE"] != nil {
            for (position, item) in order.enumerated() {
                let close = (max(0, position - 3)..<min(count, position + 4))
                    .filter { $0 != position }
                    .reduce(0) { $0 + pairFamily[item][order[$1]] }
                print(
                    "SEQUENCE \(held + position) from \(held + origin[item]) "
                        + "\(subjects[item] ?? "-") family=\(familyOf[item])"
                        + "x\(familySize[familyOf[item]] ?? 0) near="
                        + String(format: "%.1f", close)
                        + " shape=\(shapes.isEmpty ? "-" : shapes[item])"
                        + (reserved.contains(item) ? " reserved" : "")
                        + " \(clusters[item])"
                )
            }
        }

        // Belt and braces, the same guard the delay pass carries: a pass that
        // silently dropped a post would read as a coverage change and be
        // diagnosed as one for hours.
        guard Set(order) == Set(0..<count) else { return outcome }
        var rebuilt = Array(selected[..<held])
        for item in order { rebuilt.append(movable[item]) }
        guard Set(rebuilt) == Set(selected), rebuilt.count == selected.count else {
            return outcome
        }
        // And the invariants, checked on the finished order rather than
        // trusted: a permutation that quietly cost the feed an invariant would
        // fail `replay-eval` by name. The bar is the arrangement the selector
        // handed over, because that one is not always clean either.
        let seedViolations = totalViolations(seeded)
        let finalViolations = totalViolations(order)
        outcome.violations = finalViolations
        outcome.seedViolations = seedViolations
        guard finalViolations <= seedViolations else { return outcome }

        var drifts = 0
        var driftTotal = 0
        for (position, item) in order.enumerated() {
            let delta = abs(position - origin[item])
            if delta > 0 { drifts += 1 }
            driftTotal += delta
            outcome.maxDrift = max(outcome.maxDrift, delta)
        }
        outcome.moved = drifts
        outcome.meanDrift = Double(driftTotal) / Double(count)
        outcome.energyAfter = total(order)
        outcome.bagClass = classPenalty(order)
        outcome.shape += shapePenalty(order)
        outcome.ran = true
        // The per-term breakdown, so a feed whose order came out of a search
        // can still explain itself in the diagnostics dump.
        for position in 0..<count {
            let item = order[position]
            let high = min(count - 1, position + window)
            if position < high {
                for slot in (position + 1)...high {
                    let other = order[slot]
                    let k = kernel(slot - position)
                    outcome.look += k * pairLook[item][other]
                    outcome.family += k * pairFamily[item][other]
                    outcome.occasion += k * pairOccasion[item][other]
                    outcome.shape += k * pairShape[item][other]
                }
            }
            outcome.shape += frozenPenalty(item, at: position)
            if position + 1 < count, forms[order[position + 1]] == forms[item] {
                outcome.form += formWeight
            }
            if !reserved.contains(item) {
                outcome.drift += driftWeight
                    * Double(abs(position - origin[item])) / Double(count)
            }
        }
        selected = rebuilt
        return outcome
    }

    struct CoverRepickOutcome {
        var repicked = 0
        var residual = 0
        var refusedFaces = 0
        /// Rotations refused because they would have handed back a subject or
        /// shape repeat inside a screenful — the invariants `spreadRepetition`
        /// and `globalSequence` had just paid for.
        var refusedSpacing = 0
        /// Those invariants' residual over the whole feed, counted on the ONE
        /// page plan before this pass ran and again after it. The pass may
        /// never raise it.
        var spacingBefore = 0
        var spacingAfter = 0
    }

    /// The repair pass for the conflicts spacing cannot move.
    ///
    /// `spreadRepetition` delays; it never deletes and it never re-cuts, so
    /// when the last screenful is full of a look and every waiting post opens
    /// on it, the pass runs out of moves and shows the repeat. Measured on the
    /// reference feed, that is 18 pairs of slots inside one screenful that
    /// read as the same picture. Fourteen of them are posts holding OTHER
    /// FRAMES: the conflict is not what the post is about, it is which of its
    /// frames was put at the front, and cover choice is made per-post with no
    /// view of the feed at all.
    ///
    /// So: walk the finished order, and where a page still collides, open the
    /// post on a different member. Four rules, and all four are refusals —
    ///
    /// * ROTATION, NEVER A RE-SORT. The new cover moves to the front and every
    ///   other frame keeps the order its archetype gave it, exactly as
    ///   `openerFirst` does. A dump is chronological and the reader reads it
    ///   that way.
    /// * NEVER AN INELIGIBLE FRAME. `openerFirst` (assembly.interestFloorOpener)
    ///   already rotated a page-anchoring frame to the front and refused the
    ///   UNSURE ones; a re-pick that ignored that would hand the opening slot
    ///   back to exactly the frames provenance doubts. The eligibility test is
    ///   the generation-side one, called through `pageAnchorVerdict` so the two
    ///   cannot drift.
    /// * AESTHETIC FIRST. Among frames that clear the window, the best-looking
    ///   one wins — the feed is trading nothing away here except sameness.
    /// * NEVER A PEOPLED COVER FOR AN EMPTY ONE. A post that opened on someone
    ///   keeps opening on someone; sameness is the smaller sin.
    ///
    /// A single-frame post has nothing to re-pick and is counted as residual:
    /// it needs spacing or folding, which are other passes' jobs. The caption
    /// follows the cover (`refreshCaptionAfterTrim`), because the lead frame's
    /// face count and the read text are claims about the page that arrives.
    private static func repickCovers(
        selected: [Int],
        prepared: inout [PreparedPost],
        assetsByID: [String: AssetRecord],
        assetSubjectKeys: [String: String],
        pageLaw: PageLaw,
        context: RankingContext
    ) -> CoverRepickOutcome {
        var outcome = CoverRepickOutcome()
        guard !RuleSwitches.isDisabled("rank.coverRepick") else { return outcome }
        let bar = max(0, context.configuration.openerSameLookDistance)
        let window = max(0, context.configuration.occasionSpacingPositions)
        guard bar > 0, window > 0 else { return outcome }
        // The editor chose these covers; a repair takes its next choice.
        let desk = context.worthByID.isEmpty
            || RuleSwitches.isDisabled("rank.editorOpener")
            ? nil : EditorDesk(context: context, assetsByID: assetsByID)

        func looksSame(_ lhs: [[Double]], _ rhs: [[Double]]) -> Bool {
            for left in lhs {
                for right in rhs {
                    if let distance = ReplayMath.vectorDistance(left, right),
                       distance < bar {
                        return true
                    }
                }
            }
            return false
        }

        // The retained queue rides in front as fixed pages: it is already on
        // the reader's screen and this pass may not re-cut it.
        let retained = context.feedState.queue.map {
            RankingPolicy.arrivingPageVectors(
                $0, signals: context.signals, law: pageLaw
            )
        }
        var pages = retained + selected.map {
            RankingPolicy.arrivingPageVectors(
                prepared[$0].spec, signals: context.signals, law: pageLaw
            )
        }
        let firstMovable = retained.count

        // THE INVARIANTS THIS PASS RUNS AFTER, AND USED NOT TO RE-ASSERT.
        //
        // `spreadRepetition` and `globalSequence` place posts so that no
        // screenful holds two posts arriving on the same recurring SUBJECT or
        // built in the same SHAPE. Both read the arriving page. This pass then
        // rotates a post's frames, which changes the arriving page — a
        // six-frame grid can become a solo, and a page of the dog can become a
        // page of the room — so a repair priced against the look wall alone
        // could hand back a subject repeat or a shape repeat that the two
        // passes before it had just paid to remove. Nothing measured it,
        // because nothing recomputed the plan afterwards.
        //
        // So the keys ride alongside the vectors, a rotation is only taken when
        // it leaves the neighbourhood no worse on either, and the residual is
        // counted before and after and reported.
        func subjectKey(_ spec: PostSpec) -> String? {
            RankingPolicy.arrivingSubject(
                spec, keys: assetSubjectKeys, law: pageLaw
            )
        }
        var subjects = context.feedState.queue.map(subjectKey)
            + selected.map { subjectKey(prepared[$0].spec) }
        // THE SHAPE HALF IS THE SHAPE RULE'S, and it is off when that rule is
        // off. A guard that survived its own ablation would give the control
        // run protection the experiment is supposed to be measuring — measured:
        // it took the shape-spacing control on one synthetic roll from 67
        // within-five repeats to 59, which is most of what the rule buys, and
        // made the rule look like it bought nothing.
        let formGuard = context.configuration.sequenceShapeWeight > 0
            && !RuleSwitches.isDisabled("rank.spreadByForm")
        var forms: [String?] = formGuard
            ? context.feedState.queue.map {
                RankingPolicy.pageShapeKey($0, law: pageLaw)
            } + selected.map {
                RankingPolicy.pageShapeKey(prepared[$0].spec, law: pageLaw)
            }
            : [String?](repeating: nil, count: context.feedState.queue.count + selected.count)
        /// How many neighbours inside a screenful of `slot` repeat its subject
        /// or its shape, given hypothetical keys for that slot.
        func keyCollisions(
            at slot: Int, subject: String?, form: String?
        ) -> Int {
            let low = max(0, slot - window)
            let high = min(subjects.count - 1, slot + window)
            guard low <= high else { return 0 }
            var total = 0
            for other in low...high where other != slot {
                if let subject, subjects[other] == subject { total += 1 }
                if let form, forms[other] == form { total += 1 }
            }
            return total
        }
        func spacingResidual() -> Int {
            var total = 0
            for slot in subjects.indices {
                total += keyCollisions(
                    at: slot, subject: subjects[slot], form: forms[slot]
                )
            }
            // Each pair is counted from both ends.
            return total / 2
        }
        outcome.spacingBefore = spacingResidual()

        /// Would this page collide with anything inside a screenful of that
        /// slot — behind it OR in front of it? Both directions, because the
        /// pair is what the reader sees and the pair has no direction.
        func clears(_ candidate: [[Double]], at slot: Int) -> Bool {
            guard !candidate.isEmpty else { return true }
            let low = max(0, slot - window)
            let high = min(pages.count - 1, slot + window)
            guard low <= high else { return true }
            for other in low...high where other != slot {
                if looksSame(candidate, pages[other]) { return false }
            }
            return true
        }

        /// Try to open the post at `slot` on a different frame. Returns the
        /// new page when one clears its whole neighbourhood.
        func tryRepick(_ slot: Int) -> [[Double]]? {
            let index = selected[slot - firstMovable]
            let order = prepared[index].spec.orderedAssetIDs
            guard order.count > 1, let coverID = order.first else { return nil }
            let coverHasFaces = (context.signals[coverID]?.faceCount ?? 0) > 0
            let alternatives = order.dropFirst().filter { id -> Bool in
                guard let asset = assetsByID[id],
                      let signal = context.signals[id] else { return false }
                guard PostCandidateGenerator.pageAnchorVerdict(
                    asset: asset,
                    signal: signal,
                    configuration: context.configuration,
                    worth: context.worthByID[id]
                ).eligible else { return false }
                if coverHasFaces, signal.faceCount == 0 { return false }
                // A look repair must not walk the post ONTO writing. The
                // cover rule's own question, asked in its pure form because
                // this pass runs after generation is over — see
                // `coverIsClean`. A post whose every member carries writing
                // simply has no alternatives here, which is the same answer
                // `openerFirst` gives it.
                guard PostCandidateGenerator.coverIsClean(
                    asset, signal: signal, configuration: context.configuration
                ) else { return false }
                return true
            }.sorted {
                let left = desk?.openingValue($0)
                    ?? context.signals[$0]?.aestheticScore ?? 0
                let right = desk?.openingValue($1)
                    ?? context.signals[$1]?.aestheticScore ?? 0
                return left == right ? $0 < $1 : left > right
            }
            if alternatives.isEmpty { outcome.refusedFaces += 1 }
            for candidateID in alternatives {
                var rotated = order
                guard let at = rotated.firstIndex(of: candidateID) else { continue }
                rotated.remove(at: at)
                rotated.insert(candidateID, at: 0)
                let rotatedSpec = withOrder(prepared[index].spec, rotated)
                let candidatePage = RankingPolicy.arrivingPageVectors(
                    rotatedSpec, signals: context.signals, law: pageLaw
                )
                guard clears(candidatePage, at: slot) else { continue }
                // NEVER TRADE A LOOK REPAIR FOR A SHAPE OR SUBJECT REPEAT. The
                // rotated post arrives on a different page, so both keys move
                // with it; a rotation is taken only where the neighbourhood is
                // no worse on either than it already was.
                let rotatedSubject = subjectKey(rotatedSpec)
                let rotatedForm = formGuard
                    ? RankingPolicy.pageShapeKey(rotatedSpec, law: pageLaw)
                    : nil
                guard keyCollisions(
                    at: slot, subject: rotatedSubject, form: rotatedForm
                ) <= keyCollisions(
                    at: slot, subject: subjects[slot], form: forms[slot]
                ) else {
                    outcome.refusedSpacing += 1
                    continue
                }
                subjects[slot] = rotatedSubject
                forms[slot] = rotatedForm
                prepared[index].spec.orderedAssetIDs = rotated
                refreshCaptionAfterTrim(
                    &prepared[index],
                    assetsByID: assetsByID,
                    context: context
                )
                outcome.repicked += 1
                return candidatePage
            }
            return nil
        }

        // Each post may be turned around once, which is what makes this
        // terminate: every round either spends one of those turns or retires
        // one pair as unfixable.
        var spent = Set<Int>()
        var givenUp = Set<Int>()
        var slot = firstMovable
        while slot < pages.count {
            var conflict: Int?
            let low = max(0, slot - window)
            if low < slot {
                for prior in low..<slot where looksSame(pages[slot], pages[prior]) {
                    conflict = prior
                    break
                }
            }
            guard let prior = conflict else {
                slot += 1
                continue
            }
            let pair = prior * pages.count + slot
            if givenUp.contains(pair) {
                slot += 1
                continue
            }
            // The LATER post first — it is the one the reader is about to
            // reach, and turning it around leaves everything already read
            // exactly as it was. Only when it has nothing to turn to does the
            // earlier post get re-picked, and then its own neighbourhood is
            // re-checked in full: a repair that fixes one screenful by
            // breaking the one before it is not a repair.
            if !spent.contains(slot), let page = tryRepick(slot) {
                spent.insert(slot)
                pages[slot] = page
                continue
            }
            if prior >= firstMovable, !spent.contains(prior),
               let page = tryRepick(prior) {
                spent.insert(prior)
                pages[prior] = page
                slot = max(firstMovable, prior - window)
                continue
            }
            givenUp.insert(pair)
            outcome.residual += 1
        }
        outcome.spacingAfter = spacingResidual()
        return outcome
    }

    /// A spec with a hypothetical frame order, so the arriving page of a cover
    /// that has not been committed yet can be read with the same code that
    /// reads a committed one.
    private static func withOrder(_ spec: PostSpec, _ order: [String]) -> PostSpec {
        var copy = spec
        copy.orderedAssetIDs = order
        return copy
    }

    private static func result(
        prepared: [PreparedPost],
        selected: [Int],
        base: [RankedValue],
        dynamicByIndex: [Int: [String: Double]],
        rejectionReasons: [String: Set<String>],
        warnings: [String],
        mintedIndices: [Int] = [],
        arrangedOpening: Int = 0
    ) -> RankingResult {
        let baseByIndex = Dictionary(uniqueKeysWithValues: base.map { ($0.index, $0) })
        let selectedSet = Set(selected)
        let explanations = prepared.indices.map { index -> RankingBreakdown in
            let value = baseByIndex[index]!
            var components = value.components
            for (key, amount) in dynamicByIndex[index] ?? [:] {
                components[key] = amount
            }
            return RankingBreakdown(
                candidateID: prepared[index].candidate.id,
                total: ReplayMath.stableSum(components),
                components: components,
                rejectedReasons: selectedSet.contains(index)
                    ? []
                    : Array(rejectionReasons[prepared[index].candidate.id, default: []]).sorted()
            )
        }.sorted { $0.candidateID < $1.candidateID }
        let selectionLog = selected.enumerated().map { position, index in
            RankingSelection(
                position: position,
                candidateID: prepared[index].candidate.id,
                baseScore: baseByIndex[index]?.total ?? 0,
                dynamicBonuses: dynamicByIndex[index] ?? [:]
            )
        }
        // MINTED IS NOT THE SAME AS SHIPPED.
        //
        // `splitIncoherentPosts` mints a candidate the moment it cuts a part
        // out of a union of strangers — but the publication verdict runs
        // AFTER it and can refuse that part outright, and a refused post is
        // not in `posts` at all. Reporting its candidate upward anyway hands
        // every reader of this list a post the feed declined to publish: the
        // caption-variety pass spends a sentence on it, and anything that
        // banks minted candidates for a later pass banks a post that was
        // already judged unpublishable. `selected` is the truth after the
        // verdict, so the two fields are derived from it together here rather
        // than left to agree by accident.
        //
        // This is not a hypothetical: on the reference roll the coherence
        // pass lifts 6 parts and the verdict then declines 4 of them, so 2
        // are reported upward where 6 used to be. Two thirds of what this
        // list handed its callers were posts the feed had already refused to
        // publish. `REPLAY_TRACE_MINTED=1` prints the three numbers, because
        // the warning that carries them is appended last and the diagnostics
        // tool prints only the first six.
        let published = RuleSwitches.isDisabled("rank.mintedFollowsVerdict")
            ? mintedIndices
            : mintedIndices.filter { selectedSet.contains($0) }
        return RankingResult(
            posts: selected.map { withDistinctFrames(prepared[$0].spec) },
            selectedCandidateIDs: selected.map { prepared[$0].candidate.id },
            explanations: explanations,
            selectionLog: selectionLog,
            constraintWarnings: warnings,
            mintedCandidates: published.isEmpty
                ? nil
                : published.map { prepared[$0].candidate },
            arrangedOpening: arrangedOpening
        )
    }

    /// A POST NEVER SHOWS ONE PHOTOGRAPH TWICE. This is structure, not policy.
    ///
    /// `maximumAssetUsesPerFeed` says how many POSTS a frame may appear in.
    /// It has never said anything about appearing twice in the SAME post, and
    /// at the shipped value of 1 it did not have to: a frame already inside a
    /// post is a frame already spent, so every pass that grows a post — the
    /// two absorb passes, the budget wall's fold, the month merge — filtered
    /// its candidates against "already shipped" and got distinctness for free.
    ///
    /// Lift the cap to 2 and that accident stops holding. Measured on the
    /// owner's roll with `maximumAssetUsesPerFeed = 2`, in the plain BATCH
    /// pass with no streaming involved: **12 of 201 posts carried the same
    /// photograph twice, 35 duplicated frames in all, and 29 of the 35 put
    /// both copies on the SAME PAGE** — two identical tiles side by side in
    /// one grid. Generation never produces it (`finishCandidate` builds its
    /// crop hints with `Dictionary(uniqueKeysWithValues:)`, which would trap);
    /// it is introduced downstream by one of the rewrites that grow a post.
    ///
    /// So the guard belongs here, at the one point every shipped post passes
    /// through, rather than at whichever pass happens to do it today: the next
    /// pass that rewrites a frame list must not be able to reintroduce this.
    /// Order is preserved and the first occurrence wins, so the cover — which
    /// several passes deliberately pin to position 0 — is never disturbed.
    ///
    /// Crops and trims are keyed by asset id and so are already per-frame;
    /// dropping a repeat cannot orphan either.
    static func withDistinctFrames(_ spec: PostSpec) -> PostSpec {
        var seen: Set<String> = []
        let distinct = spec.orderedAssetIDs.filter { seen.insert($0).inserted }
        guard distinct.count != spec.orderedAssetIDs.count else { return spec }
        var copy = spec
        copy.orderedAssetIDs = distinct
        return copy
    }

    private static func rankedOrder(
        prepared: [PreparedPost]
    ) -> (RankedValue, RankedValue) -> Bool {
        { lhs, rhs in
            if lhs.total != rhs.total { return lhs.total > rhs.total }
            return prepared[lhs.index].candidate.id < prepared[rhs.index].candidate.id
        }
    }

    private static func signature(_ indices: [Int], prepared: [PreparedPost]) -> String {
        indices.map { prepared[$0].candidate.id }.joined(separator: "|")
    }
}

private struct RankedValue {
    var index: Int
    var total: Double
    var components: [String: Double]
}

struct StoryDescriptor {
    var startDate: Date?
    var endDate: Date?
    var labelWeights: [String: Double]
    var lens: LensType
}

/// The lenses whose posts tell ONE occasion (a single capture event or a
/// same-day run of them), as opposed to aggregates that sample many events
/// at a coarser zoom (a season, a trip, a place through the years).
enum RankingPolicy {
    /// The cap a partial-evidence assembly may fill. Density, not ratio: the
    /// old form scaled with scored/LIBRARY, so his 13.6k roll earned one post
    /// per ~34 scored assets — queue == cap to the digit at every stop of the
    /// device trace, and he read to the bottom and sat on the spinner — while
    /// the 4.4k roll he liked earned one per ~11. The cap's actual job (a
    /// partial assembly must not fill the whole feed with retellings that
    /// lock before late must clusters arrive) survives at exactly the
    /// measured-good density; the library's size never enters the formula.
    static func evidenceCap(
        scoredSignals: Int,
        evidenceComplete: Bool,
        configuration: TuningConfiguration
    ) -> Int {
        guard !evidenceComplete else { return configuration.maximumFeedPosts }
        let perPost = max(1, configuration.streamingEvidenceAssetsPerPost)
        let earned = Int((Double(scoredSignals) / perPost).rounded(.up))
        return min(
            configuration.maximumFeedPosts,
            max(configuration.streamingRevealMinimumPosts, earned)
        )
    }

    /// `.trip` belongs here for the same reason it belongs in the form ledger:
    /// the audited Universal Studios occasion shipped as `day/photoDump`, then
    /// `trip/montage`, then `trip/montage` again, and the eye counted three
    /// tellings of one afternoon. A trip montage cut from ONE day is, to the
    /// reader, another post about that day, and while `.trip` sat outside this
    /// set it neither claimed its occasion nor respected anyone else's.
    static let occasionScaleLenses: Set<LensType> = {
        let base: Set<LensType> = [.outing, .day, .burstStory, .hero]
        return RuleSwitches.isDisabled("rank.tripIsOccasion")
            ? base
            : base.union([.trip])
    }()

    /// Lenses whose posts read as "a telling of that day". Wider than
    /// `occasionScaleLenses` because a trip montage of one day is, to the
    /// reader, another post about that day — the audited Universal Studios
    /// occasion shipped as `day/photoDump`, then `trip/montage`, then
    /// `trip/montage` again, and the eye counted three.
    /// `.season` is here for the month bag and nothing else. `mergeInto`
    /// re-lenses a merged bag to `.season` so posts.json stops calling a
    /// five-week collection a day, and the bag must keep the ledger and
    /// occasion-spacing behaviour it had while it was mislabelled `.day` —
    /// this set is the whole difference between the two. No generated
    /// `.season` candidate has ever reached a shipped feed on the reference
    /// roll, so nothing else moves.
    static let formLedgerLenses: Set<LensType> = [
        .outing, .day, .burstStory, .hero, .trip, .season
    ]

    /// The frames the reader ARRIVES on, as vectors.
    ///
    /// Not `orderedAssetIDs.first`: a composed page arrives as three or six
    /// photographs at once, and the eye reads all of them. Against the 768-d
    /// sidecar embedding that `resolvedSignals()` has already loaded into every
    /// signal.
    ///
    /// THE PAGE IS `PageLaw`'S AND NOBODY ELSE'S. It used to be one of four
    /// answers depending on which switch the caller reached — see the argument
    /// at `PageLaw` — and the two half-states that arbitrated between them
    /// (`rank.packedArrivingPage`, `REPLAY_SEQ_FORMPAGES`) are retired with the
    /// fracture they described. `law` is `nil` only for a caller that genuinely
    /// has no asset store, and then the pre-packing grouping still answers,
    /// because a caller with no geometry must not silently get a different page.
    static func arrivingPageVectors(
        _ spec: PostSpec,
        signals: [String: VisionSignals],
        law: PageLaw? = nil
    ) -> [[Double]] {
        let page = law?.arrivingPage(of: spec)
            ?? spec.drawnLayout.pages(spec.orderedAssetIDs).first
            ?? Array(spec.orderedAssetIDs.prefix(1))
        return page.compactMap { id -> [Double]? in
            guard let vector = signals[id]?.featureVector, !vector.isEmpty
            else { return nil }
            return vector
        }
    }

    /// The recurring subject of the page a post ARRIVES on.
    ///
    /// Not `orderedAssetIDs.first`. A `single` and a `carousel` do arrive on
    /// one frame, but a `mosaic` arrives on a GRID — two to four photographs
    /// at once — and the reader who says "that is the dog again" is reading
    /// all of them. Judging a mosaic by its top-left tile let a four-tile
    /// sheet of the dog sit directly beside a dog hero, because the tile that
    /// happened to be first was labelled `textile`.
    static func arrivingSubject(
        _ spec: PostSpec, keys: [String: String], law: PageLaw
    ) -> String? {
        // An era catalogue IS the subject, whatever its tiles happen to be
        // labelled: it is a grid of nothing but that subject.
        if spec.provenance.clusterID.hasPrefix("subject:") {
            let body = String(
                spec.provenance.clusterID.dropFirst("subject:".count)
            )
            let trimmed = body.range(of: ":part", options: .backwards)
                .map { String(body[body.startIndex..<$0.lowerBound]) } ?? body
            let key = RecurringSubjectBudget.subjectKey(
                fromCollectionBody: trimmed
            )
            if !key.isEmpty { return key }
        }
        for id in law.arrivingPage(of: spec) {
            if let key = keys[id] { return key }
        }
        return nil
    }

    /// THE SHAPE OF THE PAGE, which is the first thing about a post the reader
    /// takes in and the only thing spacing could not see.
    ///
    /// His verdict names it exactly: "all of them are build up in the exact
    /// same way so the feed would feel repateative". Measured on his own feed,
    /// 61% of the posts are drawn one frame to a page and the longest unbroken
    /// run of them was nine, with ten five-post screenfuls holding nothing but
    /// that one build — while the four-cell and six-cell posts arrived in
    /// clumps of three and four. Every existing wall was satisfied throughout:
    /// occasion spaces by event id, subject by a label vocabulary, look by
    /// pixels, and none of the three can see that two posts are built the same
    /// way out of different material.
    ///
    /// The reading lives on `PageLaw` now, with every other question about what
    /// a post is drawn as.
    static func pageShapeKey(_ spec: PostSpec, law: PageLaw?) -> String {
        law?.shapeKey(of: spec) ?? "solo"
    }

    /// THE ONE PAGE, built for one ranking pass.
    ///
    /// Everything the phone hands `FeedPagePlanner` is handed here too, which is
    /// the whole point: the device's own 768-d prints (never the compact
    /// fallback — see `RankingContext.fullEmbeddings`), the crop hints
    /// generation computed, the mean colour, and the page aspect of the screen
    /// this feed is going to be drawn on.
    ///
    /// THE HINTS COME FROM THE CANDIDATES, which is where the pipeline put them:
    /// `PostSpec` carries only the resolved `cropRects`, and a `TemplateFrame`
    /// built from those would hand the crop solver a rectangle that answers a
    /// different question. A retained post the pass did not re-prepare therefore
    /// composes without hints, exactly as `replay-diag` does — a frame whose
    /// faces are unknown is one the solver may not refuse for, which is the same
    /// answer the app gives for an asset with no persisted hint.
    static func pageLaw(
        prepared: [PreparedPost],
        assetsByID: [String: AssetRecord],
        context: RankingContext
    ) -> PageLaw {
        var hintsByID: [String: CropHint] = [:]
        for post in prepared {
            for (id, hint) in post.candidate.cropHints { hintsByID[id] = hint }
        }
        let signals = context.signals
        let embeddings = context.fullEmbeddings
        return PageLaw(
            assetsByID: assetsByID,
            pageAspect: context.pageAspect,
            vector: { embeddings[$0].map { $0.map(Double.init) } },
            templateFrame: { id in
                guard let record = assetsByID[id] else { return nil }
                return TemplateFrame(
                    aspect: Double(max(1, record.pixelWidth))
                        / Double(max(1, record.pixelHeight)),
                    // The salient boxes live on the SIGNAL, not on the hint —
                    // the hint has only ever carried their centre — so they
                    // are read here and handed across. Empty for any frame
                    // scored before they were persisted, which is the honest
                    // "never asked" and not "no subject".
                    hint: hintsByID[id].map {
                        TemplateCropHint(
                            $0, salientRects: signals[id]?.salientRects ?? []
                        )
                    },
                    meanLinearRGB: signals[id]?.meanLinearRGB
                )
            }
        )
    }

    /// What a post LOOKS like, with which frames are in it thrown away.
    ///
    /// The owner's complaint is not that an occasion gets several posts — he
    /// asked to keep all of them — it is that they were "built in a way that
    /// was the same again". So the unit that must not repeat within an
    /// occasion is the *shape*, and shape means exactly what the feed draws:
    /// `PostLayout`, plus how long the reader swipes for.
    ///
    /// Keying this on `PostLayout` rather than on `archetype` is the whole
    /// point. `montage` and `photoDump` were two names for one carousel until
    /// `PostLayout` existed; a register that told them apart would have let
    /// the substitution pass congratulate itself for varying something the
    /// screen renders identically.
    ///
    /// Page bands, not page counts — the eye reads "one page" against "a few"
    /// against "a long swipe", never five pages against six.
    ///
    /// A carousel that PLAYS is a different form from one that does not.
    /// This axis was implicit while video posts could be re-drawn as mosaics:
    /// the conditional-mosaic rule (video never tiles — a tiled clip is
    /// frozen) removed that shape from every video occasion, and without the
    /// motion axis the register then read a concert's playing walk-through
    /// and its still walk-through as "the same again" and spent score
    /// replacing one — pressure the register itself created by describing two
    /// screens that look nothing alike with one word. The rule stands: the
    /// register may only distinguish what the reader can see, and motion on
    /// the page is exactly that. Singles keep one register — a full-bleed
    /// clip against a full-bleed photo is a real difference too, but heroes
    /// arbitrate under their own walls and widening their vocabulary is a
    /// separate decision.
    ///
    /// THE SECOND PACKING DEBT, PAID, AND THE BANDS RE-READ WITH IT.
    ///
    /// `layout.pages(...)` counted the pages the post would have been drawn as
    /// BEFORE packing — up to seven times the real number (one post went from
    /// 36 pages to 20, another from 27 to 5). Page bands are the whole point of
    /// this register, so a fictional page count means the ledger has been
    /// telling occasions apart by a number the reader never sees.
    ///
    /// AND THE BOUNDARIES MOVED WITH IT. `<=2` and `<=5` were fitted to the
    /// unpacked counts; against the drawn ones they put almost every post in
    /// one band, which is the -6-post debt the previous round measured and
    /// declined to ship. The bands are now read off the page systems' own
    /// numbers rather than written down here: ONE PAGE is a post the reader
    /// takes in without swiping, a RUN is up to `rollPageTail / rollFramesPerPage`
    /// — the roll's own tail divided by its own density, three — and past that
    /// is a LONG swipe. Both numbers are `PagePacker`'s and both were measured
    /// off the ablated control, so a roll that packs differently re-derives its
    /// own bands instead of inheriting this one's.
    ///
    /// `pageCount` is the drawn one where the caller can answer for it — which
    /// is everywhere `PageLaw` reaches; `nil` keeps the pre-packing arithmetic
    /// for a caller with no asset store at all.
    static func formRegister(
        layout: PostLayout,
        frameCount: Int,
        videoCount: Int,
        pageCount: Int? = nil
    ) -> String {
        switch layout {
        case .single:
            return layout.rawValue
        case .mosaic, .carousel:
            let motion = layout == .carousel && videoCount > 0 ? "-motion" : ""
            guard let pages = pageCount else {
                // The caller cannot say what the reader swipes. The old
                // arithmetic, unchanged, so a storeless reading is the one it
                // always was rather than a new answer wearing the same name.
                let unpacked = layout.pages(Array(0..<max(1, frameCount))).count
                if unpacked <= 2 { return "\(layout.rawValue)-short\(motion)" }
                if unpacked <= 5 { return "\(layout.rawValue)-run\(motion)" }
                return "\(layout.rawValue)-long\(motion)"
            }
            if pages <= 1 { return "\(layout.rawValue)-short\(motion)" }
            if pages <= drawnRunBand { return "\(layout.rawValue)-run\(motion)" }
            return "\(layout.rawValue)-long\(motion)"
        }
    }

    /// The top of the middle page band, off the packer's own measurements.
    static var drawnRunBand: Int {
        max(2, PagePacker.rollPageTail / max(1, PagePacker.rollFramesPerPage))
    }


    /// THE ONE PARSER, delegated to. Every question the tree asks about a
    /// cluster id — is this a chapter, whose occasion is it, which partition
    /// group, are these two siblings, what did generation mint it as — is
    /// answered by `CandidateProvenance`, which parses the marks once instead
    /// of five stages taking one string apart five ways. These four names stay
    /// because thirty call sites and their tests speak them; the string
    /// surgery underneath them is gone.
    static func occasionHistoryKey(_ clusterID: String) -> String {
        CandidateProvenance.occasionHistoryKey(clusterID)
    }

    static func areStorySiblings(_ lhs: String, _ rhs: String) -> Bool {
        CandidateProvenance.areStorySiblings(lhs, rhs)
    }

    /// Siblings the partition contract vouches for — see
    /// `CandidateProvenance.arePartitionSiblings`.
    static func arePartitionSiblings(_ lhs: String, _ rhs: String) -> Bool {
        CandidateProvenance.arePartitionSiblings(lhs, rhs)
    }

    static func kindPartitionGroup(_ clusterID: String) -> String? {
        CandidateProvenance.kindPartitionGroup(clusterID)
    }

    /// Whether this id is one KIND of a partitioned occasion.
    static func isKindTelling(_ clusterID: String) -> Bool {
        kindPartitionGroup(clusterID) != nil
    }

    /// IS THIS CLUSTER A BAG? The aggregate builders' own id prefixes, in the
    /// one place, because three passes were reading the same list of strings
    /// off three different copies of it. A one-day month bag is still a bag,
    /// which is why the test is the id and not the span.
    static func isAggregateBag(_ clusterID: String) -> Bool {
        ByteScan.isAggregateBag(clusterID)
    }

    static func mintedClusterID(_ clusterID: String) -> String {
        CandidateProvenance.mintedClusterID(clusterID)
    }

    /// HOW LONG A FEED HAS TO BE BEFORE LONE PHOTOGRAPHS NEED STORIES TO PAY
    /// FOR THEM.
    ///
    /// The hero fraction keeps a feed full of stories from being diluted by
    /// single pictures. In a library that has no stories to dilute it said
    /// something else entirely: somebody who takes one photograph a fortnight,
    /// or who kept seventy favourites and nothing else, was shown eight posts
    /// and told that was their life. 154 of the seventy-favourite library's
    /// refusals named this rule and no other. So a short feed goes on with its
    /// best lone photographs, every other rule still asked of each of them,
    /// until it is a feed. On the five measured rolls, all longer than this or
    /// out of lone candidates, nothing changes.
    ///
    /// Only on full evidence: halfway through a scan a short feed is short
    /// because the stories have not been read yet, and the seats would be gone
    /// when they arrive.
    static func shortestFeedWithoutLonePhotographs(context: RankingContext) -> Int {
        let viable = max(0, context.configuration.minimumFeedPosts)
        return context.evidenceFraction >= 1
            ? max(viable, context.configuration.shortFeedPosts) : viable
    }

    /// HOW MANY HERO POSTS `nonHeroPosts` STORIES PAY FOR — the one hero
    /// formula, in one place, so `maximumHeroFraction` means one thing.
    ///
    /// `rounding` is the only licensed difference between the two askings: the
    /// projected cap rounds UP (it is a budget being reserved, and a library
    /// that will support 1.86 heroes may publish two), the running cap rounds
    /// DOWN (it is a bill being checked, and 1.86 heroes shipped is one hero
    /// too many). A hero-free feed still gets its first hero — a fraction of
    /// nothing is nothing, and a feed that can never open with a photograph is
    /// not what the fraction was written to say.
    static func heroCeiling(
        nonHeroPosts: Int,
        rounding: FloatingPointRoundingRule,
        configuration: TuningConfiguration
    ) -> Int {
        let fraction = min(0.90, max(0, configuration.maximumHeroFraction))
        let ratio = Double(max(0, nonHeroPosts))
            * fraction / max(0.01, 1 - fraction)
        return max(1, Int(ratio.rounded(rounding)))
    }

}

/// A post's claim against the feed-level recurring-subject budget: the
/// normalized subject that dominates its frames, and the calendar month it
/// spends. Only STANDALONE subject posts carry a stamp — a subject moment
/// with occasion evidence (a trip, a holiday, a day rich in other material)
/// belongs to its occasion and is never paced.
struct SubjectStamp: Hashable {
    let key: String
    let month: String
}

/// The feed-level pacing rule for recurring topical subjects.
///
/// Measured on the reference roll: the finished feed was 18.7% one-subject
/// posts (50 of 267 dog-majority) against a 5.4% camera-roll base rate —
/// mostly because topical subjects are never junk, so they inherit every
/// slot the walls free up. All fifty sat within 0.6 km of home; the subject
/// posts a viewer tires of are precisely the standalone at-home ones.
///
/// Nothing here names a subject. The vocabulary is the same thing-subject
/// list the faceless-documentation gate uses (things a camera is pointed AT
/// — pets, food, plants, textiles; deliberately never people, so a baby era
/// can never be paced), and which subject actually recurs is discovered from
/// the library. Thresholds mirror that gate's measured constants.
enum RecurringSubjectBudget {
    /// The synthetic month every subject catalogue is stamped with, so one
    /// subject's catalogues compete with each other rather than with the
    /// calendar (a catalogue spans months, so a calendar bucket never binds).
    static let collectionMonth = "\u{1f}collection"

    /// Label → normalized subject key. Vision alternates between synonyms
    /// frame to frame (canine/dog, tableware/meal); the budget must see one
    /// subject, not four.
    ///
    /// Deliberately NARROWER than the faceless-documentation gate's list:
    /// that gate also carries texture classes (textile, material, bedding,
    /// apparel) because pocket shots wear those labels — but as a pacing
    /// subject they are noise, not a topic. Measured: "housewares"-majority
    /// posts spanned 46 unrelated days of blankets, sofas and tables, and
    /// pacing them cut 17 real posts nobody was tired of. A budget subject
    /// is something a person points the camera at ON PURPOSE, repeatedly.
    static func normalizedKey(_ label: String) -> String? {
        switch label.lowercased() {
        case "food", "tableware", "utensil", "dessert": return "food"
        case "plant", "decorative_plant": return "plant"
        default: return SceneWords.companion(label)
        }
    }

    /// The subjects a reader recognises as the same one again. Greenery behind
    /// two different people is `plant` twice and nobody notices; the same dog
    /// twice is the same dog.
    static func pet(_ key: String) -> String? {
        SceneWords.companions.contains(key) ? key : nil
    }

    /// Asset → the one recurring subject its labels name most confidently, for
    /// every asset in the library. Built once per rank.
    ///
    /// This is the SPACING read, and it is deliberately not the budget's read.
    /// The budget asks "is this post ABOUT the subject" and needs the whole
    /// post, holidays, occasion evidence and a people test to answer it,
    /// because its answer deletes a post. Spacing asks the reader's question —
    /// "does this cell look like the last one" — and a reader sees exactly one
    /// frame per slot: the opener. So the key is per-asset, and the caller
    /// reads it off the frame the post arrives on.
    ///
    /// No discovery gate either. Discovery exists so a budget cannot mistake
    /// somebody's life for a topic, and it is bought with 250 refusals; a
    /// spacing rule only ever moves a post later, so applying it uniformly to
    /// the whole subject vocabulary costs nothing and needs no evidence that
    /// this particular roll's subject is the dog.
    static func assetSubjectKeys(
        assets: [AssetRecord],
        signals: [String: VisionSignals]
    ) -> [String: String] {
        var keys: [String: String] = [:]
        keys.reserveCapacity(assets.count)
        for asset in assets {
            guard let signal = signals[asset.stableID] else { continue }
            var best: (key: String, confidence: Double)?
            for label in signal.sceneLabels where label.confidence >= 0.3 {
                guard let key = normalizedKey(label.label) else { continue }
                if let current = best {
                    // Deterministic on ties: confidence, then key order.
                    guard label.confidence > current.confidence
                        || (label.confidence == current.confidence
                            && key < current.key)
                    else { continue }
                }
                best = (key, label.confidence)
            }
            if let best { keys[asset.stableID] = best.key }
        }
        return completedByPrint(keys, assets: assets, signals: signals)
    }

    /// WHAT THE LABELS MISS, THE PRINTS KNOW.
    ///
    /// Vision names the dog in the frames where the dog is large, sharp and
    /// alone, and says "textile, sofa" about the rest: on one library it named
    /// 212 frames of one dog and missed 167 more, so a rule that spaces the
    /// dog apart saw half of it. But the frames it does name confidently are
    /// examples, and the feature prints around them are not subtle: seen along
    /// the line from "no animal" to "this one", the two groups sit nine
    /// standard deviations apart. Everything past the middle of that gap is
    /// the same subject. Read by eye on three libraries, 186 of the 190 frames
    /// this added were right, and the others were a meerkat and three rabbits.
    ///
    /// It asks the roll for its own examples and stays silent without a dozen
    /// of them, or when the two groups are not plainly apart, which is what
    /// keeps "food" and "plant" as the labels left them.
    ///
    /// TWO PASSES, for the people who photograph their pet the most. The
    /// frames Vision left unnamed are the "nothing here" side of the line, and
    /// in a library that is half cat a good part of them are the cat. Measured
    /// on a library cut down to that, one pass found none of the missing
    /// frames and two passes found all of them. So the first pass sets aside
    /// the unnamed frames that plainly stand with the examples, and the second
    /// draws the line without them. Setting frames aside makes any two groups
    /// look further apart, so a subject that needed it has to clear a higher
    /// bar: "plant" reached 3.9 that way, and its frames were people on a
    /// coast path.
    static func completedByPrint(
        _ keys: [String: String],
        assets: [AssetRecord],
        signals: [String: VisionSignals],
        subject: (String) -> String? = RecurringSubjectBudget.normalizedKey
    ) -> [String: String] {
        guard !RuleSwitches.isDisabled("rank.subjectByPrint") else { return keys }
        var confidence: [String: [String: Double]] = [:]
        var width = 0
        for asset in assets {
            guard let signal = signals[asset.stableID] else { continue }
            width = max(width, signal.featureVector.count)
            for label in signal.sceneLabels where label.confidence >= 0.02 {
                guard let key = subject(label.label) else { continue }
                confidence[key, default: [:]][asset.stableID] = max(
                    label.confidence, confidence[key]?[asset.stableID] ?? 0
                )
            }
        }
        guard width >= 16 else { return keys }
        let printed = assets.compactMap { asset -> SubjectPrint? in
            guard let signal = signals[asset.stableID],
                  signal.featureVector.count == width else { return nil }
            return SubjectPrint(id: asset.stableID, print: signal.featureVector)
        }
        var completed = keys
        for (key, named) in confidence.sorted(by: { $0.key < $1.key }) {
            let examples = printed.filter { (named[$0.id] ?? 0) >= 0.5 }
            let others = printed.filter { named[$0.id] == nil }
            guard examples.count >= 12, others.count >= 12 else { continue }
            let first = SubjectLine(from: others, to: examples, width: width)
            let unnamed = others.map { (row: $0, at: first.along($0.print)) }
            let middle = 0.5 * (
                median(examples.map { first.along($0.print) })
                    + median(unnamed.map(\.at))
            )
            let plain = unnamed.filter { $0.at < middle }.map(\.row)
            guard plain.count >= 12 else { continue }
            let line = SubjectLine(from: plain, to: examples, width: width)
            guard first.apart >= 3.5 || line.apart >= 4.5 else { continue }
            let bar = max((line.near + line.far) / 2, line.far + 4 * line.farSpread)
            for row in printed
            where completed[row.id] == nil && line.along(row.print) >= bar {
                completed[row.id] = key
            }
        }
        return completed
    }

    private struct SubjectPrint {
        let id: String
        let print: [Double]
    }

    private static func median(_ values: [Double]) -> Double {
        let sorted = values.sorted()
        return sorted.isEmpty ? 0 : sorted[sorted.count / 2]
    }

    /// The direction in print space that tells one group of frames from
    /// another, and where each group sits along it.
    private struct SubjectLine {
        private let axis: [Double]
        let near: Double
        let far: Double
        let farSpread: Double
        /// How many standard deviations of the looser group lie between them.
        let apart: Double

        init(from others: [SubjectPrint], to examples: [SubjectPrint], width: Int) {
            // A few thousand frames say what "everything else" looks like as
            // well as fifteen thousand do, and the reader is waiting.
            let others = others.count <= 4_000 ? others : stride(
                from: 0, to: others.count, by: others.count / 4_000 + 1
            ).map { others[$0] }
            let (this, thisSpread) = Self.moments(examples, width: width)
            let (rest, restSpread) = Self.moments(others, width: width)
            var axis = [Double](repeating: 0, count: width)
            for k in 0..<width {
                let shared: Double = 0.5 * (thisSpread[k] + restSpread[k]) + 1e-4
                axis[k] = (this[k] - rest[k]) / shared
            }
            self.axis = axis
            let (near, nearSpread) = Self.summary(examples, axis: axis)
            let (far, farSpread) = Self.summary(others, axis: axis)
            self.near = near
            self.far = far
            self.farSpread = farSpread
            apart = (near - far) / max(nearSpread, farSpread, .leastNormalMagnitude)
        }

        func along(_ print: [Double]) -> Double { Self.dot(axis, print) }

        private static func dot(_ a: [Double], _ b: [Double]) -> Double {
            a.withUnsafeBufferPointer { left in
                b.withUnsafeBufferPointer { right in
                    var sum = 0.0
                    for k in 0..<min(left.count, right.count) { sum += left[k] * right[k] }
                    return sum
                }
            }
        }

        private static func summary(
            _ rows: [SubjectPrint], axis: [Double]
        ) -> (mean: Double, spread: Double) {
            let values = rows.map { dot(axis, $0.print) }
            let mean: Double = values.reduce(0, +) / Double(max(1, values.count))
            var squares = 0.0
            for value in values { squares += (value - mean) * (value - mean) }
            return (mean, (squares / Double(max(1, values.count))).squareRoot())
        }

        private static func moments(
            _ rows: [SubjectPrint], width: Int
        ) -> (mean: [Double], spread: [Double]) {
            var mean = [Double](repeating: 0, count: width)
            var spread = mean
            let count = Double(max(1, rows.count))
            for row in rows { for k in 0..<width { mean[k] += row.print[k] } }
            for k in 0..<width { mean[k] /= count }
            for row in rows {
                for k in 0..<width {
                    let d = row.print[k] - mean[k]
                    spread[k] += d * d
                }
            }
            for k in 0..<width { spread[k] /= count }
            return (mean, spread)
        }
    }

    /// The frames with a baby in them. A baby is somebody, so nothing here
    /// budgets, folds or refuses a post over one, and `normalizedKey` does not
    /// know the word: this is read by the opening alone, which would rather
    /// not start with the same small face six times in a row.
    static func babyFrames(
        assets: [AssetRecord], signals: [String: VisionSignals]
    ) -> Set<String> {
        var named: [String: String] = [:]
        for asset in assets where signals[asset.stableID]?.sceneLabels.contains(where: {
            $0.label == "baby" && $0.confidence >= 0.3
        }) == true { named[asset.stableID] = "baby" }
        return Set(completedByPrint(named, assets: assets, signals: signals) {
            $0 == "baby" ? "baby" : nil
        }.keys)
    }

    /// The recurring subject a post is MAJORITY about, or nil.
    ///
    /// The same question `stamps` asks and deliberately a thinner version of
    /// it: no holiday exemption, no occasion evidence, no people test, because
    /// this answer never removes a post. It answers only "would the reader
    /// call this a picture of the dog", which is what the budget wall's fold
    /// invariant needs to decide whether frames crossing occasions are landing
    /// somewhere that makes sense.
    ///
    /// Frames, not label mass, and every label rather than the leading three —
    /// both for the reasons `stamps` records: Vision buries a couch pet under
    /// furniture labels and ranks the actual subject fourth.
    static func majorityKey(
        clusterID: String,
        assetIDs: [String],
        signals: [String: VisionSignals]
    ) -> String? {
        // A catalogue says what it is in its own ID, and says it about frames
        // whose labels are exactly the ones that built it.
        if clusterID.hasPrefix("subject:") {
            let body = clusterID.dropFirst("subject:".count)
            let trimmed = body.range(of: ":part", options: .backwards)
                .map { String(body[body.startIndex..<$0.lowerBound]) } ?? String(body)
            let key = subjectKey(fromCollectionBody: trimmed)
            return key.isEmpty ? nil : key
        }
        var carriers: [String: Int] = [:]
        var scored = 0
        for assetID in assetIDs {
            guard let signal = signals[assetID] else { continue }
            scored += 1
            var keys: Set<String> = []
            for label in signal.sceneLabels where label.confidence >= 0.3 {
                if let key = normalizedKey(label.label) { keys.insert(key) }
            }
            for key in keys { carriers[key, default: 0] += 1 }
        }
        guard scored > 0,
              let dominant = carriers.max(by: {
                  $0.value == $1.value ? $0.key > $1.key : $0.value < $1.value
              }),
              dominant.value * 2 >= scored
        else { return nil }
        return dominant.key
    }

    /// The subject a collection cluster ID names, with the era stripped.
    ///
    /// `subject:dog:2024H1` → `dog`. The era suffix is whatever the collection
    /// builder appended after the last colon and starts with a digit; a
    /// subject key never does.
    static func subjectKey(fromCollectionBody body: String) -> String {
        guard let colon = body.range(of: ":", options: .backwards) else { return body }
        let tail = body[colon.upperBound...]
        guard let first = tail.first, first.isNumber else { return body }
        return String(body[body.startIndex..<colon.lowerBound])
    }

    /// Dates the caption holiday resolver names; a subject post on one of them
    /// is part of the occasion, not subject spam.
    ///
    /// **24 DECEMBER WAS REMOVED FROM THIS LIST AND PUT BACK — measured.** The
    /// argument for removing it is good: on a northern-European roll Christmas
    /// Eve *is* the celebration, so the dog in a christmas hat is photographed
    /// on 24 December every single year and an unconditional exemption lets
    /// four near-identical posts through. The measurement disagrees. Budgeting
    /// Christmas Eve costs **2 must clusters and 1 overall** on the reference
    /// roll (331/553 against 333/554, everything else held): the budget's
    /// refusal is a SELECTION-time veto with no fold behind it, so what it
    /// removes is not a duplicate post but the last shipped copy of a
    /// Christmas Eve moment. Set `REPLAY_DISABLE=rank.christmasEveExempt` to
    /// re-run the negative.
    private static func isHoliday(month: Int, day: Int) -> Bool {
        if month == 12, day == 24 {
            return !RuleSwitches.isDisabled("rank.christmasEveExempt")
        }
        switch (month, day) {
        case (12, 25), (12, 31), (1, 1), (10, 31), (2, 14), (7, 4):
            return true
        default:
            return false
        }
    }

    /// Stamps for every retained post and prepared candidate, keyed by post
    /// ID. Computed once per rank — the day index and per-asset subject sets
    /// are shared across all posts.
    static func stamps(
        retained: [PostSpec],
        prepared: [PreparedPost],
        assets: [AssetRecord],
        signals: [String: VisionSignals],
        /// What `assetSubjectKeys` found, prints included. The labels alone
        /// name about half the frames of a pet, and a budget that sees half of
        /// them lets the other half through: once a lone photograph could earn
        /// its page on looks, most of those that did were one pet.
        subjectKeys: [String: String] = [:],
        timeZone: TimeZone,
        configuration: TuningConfiguration
    ) -> [String: SubjectStamp] {
        guard configuration.recurringSubjectStandalonePerMonth > 0 else { return [:] }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let assetsByID = Dictionary(
            assets.map { ($0.stableID, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        func dayKey(_ date: Date) -> String {
            let parts = calendar.dateComponents([.year, .month, .day], from: date)
            return "\(parts.year ?? 0)-\(parts.month ?? 0)-\(parts.day ?? 0)"
        }
        // Camera-roll shape per day, and which subjects each frame carries —
        // the occasion-evidence test asks "was this day about more than the
        // subject", so it needs the whole day, not just the post.
        var assetSubjects: [String: Set<String>] = [:]
        var dayAssetIDs: [String: [String]] = [:]
        for asset in assets where !asset.isScreenshot {
            dayAssetIDs[dayKey(asset.creationDate), default: []].append(asset.stableID)
            guard let signal = signals[asset.stableID] else { continue }
            var keys: Set<String> = []
            for label in signal.sceneLabels.prefix(3) {
                if let key = normalizedKey(label.label) { keys.insert(key) }
            }
            if let key = subjectKeys[asset.stableID] { keys.insert(key) }
            if !keys.isEmpty { assetSubjects[asset.stableID] = keys }
        }

        func stamp(
            postID: String,
            assetIDs: [String],
            lens: LensType,
            clusterID: String
        ) -> SubjectStamp? {
            // Trips keep everything that belongs to them.
            guard lens != .trip else { return nil }
            // A subject COLLECTION was exempted here on the reasoning that a
            // collection is the cure for subject spam rather than a case of
            // it. That holds for the FIRST one. Collections chunk, so one
            // subject emits `subject:key:partN` several times, and measured
            // on the reference roll the exemption shipped six cross-day
            // catalogues of one subject — 6% of the feed carrying 0% of the
            // owner's must-mass, three of them inside the first eight posts,
            // two of them under the same headline verbatim. In a feed whose
            // other 216 posts are all single-day, a second cross-day
            // catalogue of the same subject is the same post built the same
            // way. So collections are paced against each other rather than
            // exempted: a synthetic month bucket makes one subject's
            // collections compete for the same per-subject slot the
            // standalone rule already enforces, feed-wide instead of monthly
            // (a catalogue spans months by construction, so a calendar
            // bucket would never bind).
            if clusterID.hasPrefix("subject:") {
                let body = clusterID.dropFirst("subject:".count)
                let trimmed = body.range(of: ":part", options: .backwards)
                    .map { String(body[body.startIndex..<$0.lowerBound]) } ?? String(body)
                // …and the ERA off the front of the tail. Collections are
                // grouped by (subject, era), so the cluster ID reads
                // `subject:dog:2024H1`. Keeping the era in the budget key
                // made every era a DIFFERENT subject: the dog of 2022 and
                // the dog of 2024 never met, each spent its own budget, and
                // the discovery bar below (three distinct months) could never
                // be cleared by a key whose only month is the synthetic
                // collection bucket. That is why the budget was dead — it
                // fired 250 refusals on standalone posts and zero on the
                // catalogues those refusals were supposed to feed.
                let key = subjectKey(fromCollectionBody: trimmed)
                return key.isEmpty ? nil : SubjectStamp(key: key, month: collectionMonth)
            }
            // Majority is counted in FRAMES, not label mass: Vision buries a
            // couch pet under furniture/indoor labels, so mass share let 18
            // of 44 measured subject posts slip the budget. A frame carries
            // the subject when any leading label names it with conviction;
            // the post is subject-majority when half its frames do — the
            // same definition the render-verified feed analysis used.
            var carriersByKey: [String: Int] = [:]
            var scored = 0
            var peopleFrames = 0
            for assetID in assetIDs {
                guard let signal = signals[assetID] else { continue }
                scored += 1
                if signal.faceRects.contains(where: { $0.width * $0.height >= 0.01 }) {
                    peopleFrames += 1
                }
                // ALL labels, not the leading three: Vision routinely ranks
                // the actual subject fourth behind furniture/indoor scenery
                // (21 of 42 measured subject posts escaped a top-3 read).
                var keys: Set<String> = []
                for label in signal.sceneLabels where label.confidence >= 0.3 {
                    if let key = normalizedKey(label.label) { keys.insert(key) }
                }
                if let key = subjectKeys[assetID] { keys.insert(key) }
                for key in keys { carriersByKey[key, default: 0] += 1 }
            }
            guard scored > 0,
                  let dominant = carriersByKey.max(by: {
                      $0.value == $1.value ? $0.key > $1.key : $0.value < $1.value
                  }),
                  dominant.value * 2 >= scored
            else { return nil }
            // A genuinely peopled post is a people memory, never paced —
            // same 1/3-of-frames bar the faceless-documentation gate uses.
            guard peopleFrames * 3 <= scored else { return nil }
            guard let anchorDate = assetIDs
                .compactMap({ assetsByID[$0]?.creationDate }).min()
            else { return nil }
            let parts = calendar.dateComponents(
                [.year, .month, .day], from: anchorDate
            )
            if isHoliday(month: parts.month ?? 0, day: parts.day ?? 0) { return nil }
            // Occasion evidence: the day holds a real amount of non-subject
            // material, so the subject moments ride along with the occasion.
            let sameDay = dayAssetIDs[dayKey(anchorDate)] ?? []
            let nonSubject = sameDay.filter {
                !(assetSubjects[$0]?.contains(dominant.key) ?? false)
            }.count
            if nonSubject >= configuration.occasionEvidenceMinimumDayAssets {
                return nil
            }
            let month = "\(parts.year ?? 0)-\(parts.month ?? 0)"
            return SubjectStamp(key: dominant.key, month: month)
        }

        var stamps: [String: SubjectStamp] = [:]
        var anchorDays: [String: (key: String, day: String)] = [:]
        for post in retained {
            if let value = stamp(
                postID: post.id,
                assetIDs: post.orderedAssetIDs,
                lens: post.provenance.lens,
                clusterID: post.provenance.clusterID
            ) {
                stamps[post.id] = value
                if let date = post.orderedAssetIDs
                    .compactMap({ assetsByID[$0]?.creationDate }).min() {
                    anchorDays[post.id] = (value.key, dayKey(date))
                }
            }
        }
        for item in prepared {
            if let value = stamp(
                postID: item.spec.id,
                assetIDs: item.spec.orderedAssetIDs,
                lens: item.spec.provenance.lens,
                clusterID: item.spec.provenance.clusterID
            ) {
                stamps[item.spec.id] = value
                if let date = item.spec.orderedAssetIDs
                    .compactMap({ assetsByID[$0]?.creationDate }).min() {
                    anchorDays[item.spec.id] = (value.key, dayKey(date))
                }
            }
        }
        // DISCOVERY: a subject is only paced when the library proves it
        // recurs as standalone material — spread across enough distinct days
        // and months to read as spam in a feed. A handful of scattered food
        // or plant posts is someone's life, not a topic; whichever subject
        // does clear the bar (this roll's dog, another roll's cat) is
        // discovered from the data, never named.
        var daysByKey: [String: Set<String>] = [:]
        for (_, entry) in anchorDays {
            daysByKey[entry.key, default: []].insert(entry.day)
        }
        var monthsByKey: [String: Set<String>] = [:]
        for value in stamps.values {
            monthsByKey[value.key, default: []].insert(value.month)
        }
        // A collection's month is the synthetic `\u{1f}collection` bucket, so
        // its cardinality is ONE forever. A subject whose posts are all
        // catalogues therefore could never clear a three-month bar, however
        // many years it spanned — the filter was asking a question the key
        // could not answer. A collection is cross-month BY CONSTRUCTION (the
        // builder refuses any group that does not span three distinct days
        // and now three distinct eras), which is the same evidence the bar
        // was buying, so it counts as satisfying it outright.
        let discovered = Set(daysByKey.filter { key, days in
            guard days.count >= configuration.recurringSubjectDiscoveryMinimumDays
            else { return false }
            let months = monthsByKey[key] ?? []
            return months.count >= 3 || months.contains(collectionMonth)
        }.keys)
        return stamps.filter { discovered.contains($0.value.key) }
    }
}

private struct ConstraintState {
    var assetUseCounts: [String: Int] = [:]
    var heroAssetIDs: Set<String> = []
    var heroEventIDs: Set<String> = []
    /// Feed-level recurring-subject budget: stamps for every post that would
    /// spend it (by post ID), and months already spent per subject.
    var subjectStamps: [String: SubjectStamp] = [:]
    var standaloneSubjectMonthCounts: [String: [String: Int]] = [:]
    /// The frames already shipped as heroes, per capture event. Sharing an
    /// event is not by itself evidence that two heroes are the same moment —
    /// 110 of 368 events on the real roll hold two or more hand-labelled
    /// moments, and a 90-second burst routinely covers several subjects — so
    /// the second hero is judged on content and clock instead.
    var heroFrameIDsByEvent: [String: [String]] = [:]
    /// The frames already shipped as heroes, per pipeline cluster — for the
    /// second-hero admission, which must judge the new frame against every
    /// hero its cluster has shipped regardless of event boundaries.
    var heroFrameIDsByCluster: [String: [String]] = [:]
    /// Capture events accepted *occasion-scale* posts (outing, day, burst,
    /// hero) have drawn from, with the claiming cluster. An occasion is told
    /// once per feed at that zoom level: the same concert re-cut as a second
    /// montage or a hero is the feed repeating itself with different frames.
    /// Aggregate lenses (season, trip, place, anniversary) neither claim nor
    /// respect these — one summer recap must not ban every story of the
    /// summer. Cohesion story-siblings (`…:story-a` / `…:story-b` of one
    /// parent) are exempt from each other: they exist precisely because one
    /// segmented event held two visually distinct stories.
    var usedEventClaims: [String: Set<OccasionClaim>] = [:]
    /// Shapes each capture event has already worn in this feed
    /// (`RankingPolicy.formRegister`). Never a veto — the substitution pass
    /// reads it to offer a differently-built sibling for a slot that is
    /// already won, so an occasion keeps every post it earned.
    var usedFormsByEvent: [String: Set<String>] = [:]
    /// The bare `PostLayout`s each capture event has worn, without the page
    /// band `usedFormsByEvent` adds. Two carousels of two and three frames are
    /// `carousel-short` and `carousel-run` and so are not a repeat by the form
    /// register — but they are the identical build with a different number of
    /// ticks in the segment bar, and length is not an axis the reader reads
    /// (three calibrations of the timeline cutter bought shape by moving
    /// length and all three failed). Kept apart from the form register rather
    /// than replacing it: a re-shape is free and gets the wide trigger, a
    /// substitution costs score and a different set of frames and keeps the
    /// narrow one.
    var usedLayoutsByEvent: [String: Set<PostLayout>] = [:]
    var heroPostCount = 0
    var nonHeroPostCount = 0
    var thenAndNowCount = 0
    var tellingCounts: [String: Int] = [:]
    var recipeSignatures: Set<String> = []
    /// Every frame this feed has already put on screen, for the
    /// `near-duplicate-media` wall. Carried on the state rather than rebuilt,
    /// for the same reason `packedPageCount` is: `add` runs from two
    /// constructors, from the opening beam and from the greedy loop, and the
    /// beam needs each branch to remember exactly the pictures ITS opening
    /// showed.
    var shownFrames = FeedRanker.ShownFrames()
    var shownFrameReader: (@Sendable (PostSpec) -> [FeedRanker.ShownFrames.Entry])?

    var postCount: Int {
        heroPostCount + nonHeroPostCount
    }

    /// How many pages a post is DRAWN as. Carried on the state rather than
    /// looked up per call because `add` runs from two constructors and from
    /// the greedy loop, none of which has an asset store in scope, and the
    /// form ledger it feeds must price the pages the reader swipes rather than
    /// the pre-packing grouping. `nil` reproduces the old arithmetic exactly.
    var packedPageCount: (@Sendable (PostSpec) -> Int)?

    init(
        posts: [PostSpec],
        subjectStamps: [String: SubjectStamp] = [:],
        packedPageCount: (@Sendable (PostSpec) -> Int)? = nil,
        shownFrameReader: (
            @Sendable (PostSpec) -> [FeedRanker.ShownFrames.Entry]
        )? = nil
    ) {
        self.subjectStamps = subjectStamps
        self.packedPageCount = packedPageCount
        self.shownFrameReader = shownFrameReader
        for post in posts {
            add(post)
        }
        shownFrames.seal()
    }

    mutating func add(_ post: PostSpec) {
        if let shownFrameReader {
            shownFrames.add(shownFrameReader(post))
        }
        if let stamp = subjectStamps[post.id] {
            standaloneSubjectMonthCounts[stamp.key, default: [:]][
                stamp.month, default: 0
            ] += 1
        }
        let clusterKey = post.provenance.clusterID
        tellingCounts[clusterKey, default: 0] += 1
        let tellingKey =
            "\(post.provenance.clusterID)\u{1f}\(post.archetype.rawValue)"
        tellingCounts[tellingKey, default: 0] += 1
        recipeSignatures.insert(
            Set(post.orderedAssetIDs).sorted().joined(separator: "\u{1f}")
        )
        for assetID in Set(post.orderedAssetIDs) {
            assetUseCounts[assetID, default: 0] += 1
        }
        if RankingPolicy.occasionScaleLenses.contains(post.provenance.lens) {
            for eventID in post.provenance.eventIDs ?? [] {
                usedEventClaims[eventID, default: []].insert(
                    OccasionClaim(
                        clusterID: post.provenance.clusterID,
                        frameCount: Set(post.orderedAssetIDs).count
                    )
                )
            }
        }
        if RankingPolicy.formLedgerLenses.contains(post.provenance.lens) {
            let layout = post.drawnLayout
            let form = RankingPolicy.formRegister(
                layout: layout,
                frameCount: Set(post.orderedAssetIDs).count,
                videoCount: post.orderedAssetIDs
                    .filter { post.videoTrims[$0] != nil }.count,
                pageCount: packedPageCount.map { $0(post) }
            )
            for eventID in post.provenance.eventIDs ?? [] {
                usedFormsByEvent[eventID, default: []].insert(form)
                usedLayoutsByEvent[eventID, default: []].insert(layout)
            }
        }
        if post.archetype == .heroShot {
            heroPostCount += 1
            heroAssetIDs.formUnion(post.orderedAssetIDs)
            heroEventIDs.formUnion(post.provenance.eventIDs ?? [])
            for eventID in post.provenance.eventIDs ?? [] {
                heroFrameIDsByEvent[eventID, default: []]
                    .append(contentsOf: post.orderedAssetIDs)
            }
            heroFrameIDsByCluster[post.provenance.clusterID, default: []]
                .append(contentsOf: post.orderedAssetIDs)
        } else {
            nonHeroPostCount += 1
        }
        if post.archetype == .thenAndNow {
            thenAndNowCount += 1
        }
    }
}

/// A post that has claimed an occasion, with how much of it the post showed.
/// Frame count matters: a taster and a telling are different acts.
struct OccasionClaim: Hashable {
    let clusterID: String
    let frameCount: Int
}

private struct OpeningBeam {
    var indices: [Int]
    var score: Double
    var months: Set<String>
    var lenses: Set<LensType>
    var years: Set<String>
    var archetypes: Set<PostArchetype>
    var constraintState: ConstraintState
    var openingHeroCount: Int
}

private struct OpeningResult {
    var indices: [Int]
    var dynamicByIndex: [Int: [String: Double]]
    var metDiversity: Bool
}
