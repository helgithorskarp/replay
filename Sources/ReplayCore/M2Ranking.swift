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
    /// Nothing here avoids repeated wording: a caption is a place and a date, so two
    /// posts that read alike were at the same place on the same day. Not telling one
    /// afternoon twice is grouping's job.
    public static func prepare(
        candidates: [PostCandidate],
        tracks: [MusicTrack]
    ) throws -> [PreparedPost] {
        _ = try MusicManifest(tracks: tracks)
        return try candidates.map { candidate in
            try prepare(candidate: candidate, tracks: tracks)
        }
    }

    /// The one place a post's words are decided. The caption is a function of the
    /// occasion's facts alone, so a re-cut of the same afternoon says the same
    /// thing.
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
            // The facts travel with the words, so a queue loaded from disk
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
    /// Without those of what is never to be shown: that is known by its looks, and no bar of
    /// the library is read off it.
    var measured: [String: VisionSignals] {
        let hidden = feedState.hiddenAssetIDs
        return hidden.isEmpty ? signals : signals.filter { !hidden.contains($0.key) }
    }
    public var clusters: [ClusterCandidate]
    public var feedState: FeedState
    public var referenceDate: Date
    public var deviceTimeZone: TimeZone
    public var configuration: TuningConfiguration
    public var seed: UInt64
    /// How much of the library's evidence this assembly has seen (1 for a complete
    /// pass). The feed cap scales with it, because a reader can lock posts from a
    /// partial pass, and a full cap of early retellings would leave no room for what
    /// is scored later.
    public var evidenceFraction: Double
    /// This is a first feed, and most of the library has not been looked at yet. See
    /// `ReplayPipelineInput.isFirstChapter`.
    public var isFirstChapter: Bool
    /// `ReplayPipelineInput.isStoryByStory`.
    public var isStoryByStory: Bool
    /// The queue in `feedState` is a finished feed, and what is ranked here may only
    /// join it.
    public var feedIsFinished: Bool
    /// What this arrangement of a finished feed is to bring
    /// (`ReplayPipelineInput.newAssetIDs`).
    var newAssetIDs: Set<String>
    /// Each of these pictures was picked for the app by hand (`ReplayPipeline.werePicked`).
    var werePicked: Bool
    /// The library's places, so that every pass that re-cuts a post can derive its
    /// place facts again from the frames left in it. Empty means ranking may only
    /// drop a place claim, never re-earn one.
    public var placeIdentity: PlaceIdentity
    /// What a post may say about where it was, asked again of every re-cut post.
    /// The same namer generation used. Nil when the host loaded no gazetteer: a
    /// re-cut may then only drop a name.
    public var placeNamer: PlaceNamer?
    /// The library's frame-scale bar for "somebody is in this frame", handed over
    /// from generation so that the ranker asks the same question about which frames
    /// of a folded sitting travel (see
    /// `PostGenerationContext.discoveredFaceAreaBar`). Zero means none was given,
    /// and the ranker falls back to `CoreDedupePolicy.companyFaceMinimumArea`, the
    /// strictest form of the same test.
    public var faceAreaBar: Double
    /// The page this feed will be drawn on, which packing depends on.
    public var page: PageSize
    /// Which capture event each frame belongs to. The coherence relation's clock
    /// clauses are calendar clauses, so without this any two frames of one local day
    /// attach, even from unrelated sittings. The event layer also reads place jumps
    /// and visual breaks. Empty means the relation runs on the calendar alone.
    public var eventOfAsset: [String: String]
    /// The interest head's score for every frame it can score, the same scores
    /// generation chose frames with. Empty without a head, and then nothing is
    /// edited on interest.
    public var worthByID: [String: Double]
    /// How good the pictures of the library look, sorted (`worth(of:)`).
    public var looks: [Double]
    /// "Is this the same shot", asked wherever a frame can enter a post and once
    /// more over the finished feed.
    public var sameShot: SameShot.Context
    /// The frames a post may still take: they passed every wall and nobody doubts
    /// where they came from. Empty when the caller offers none, and then a post only
    /// ever shows what it was drawn with.
    public var offered: Set<String>
    /// Pictures that passed the walls and were all saved in one go, with no camera of
    /// this library among them: what a friend sent, or what somebody collected. Their
    /// clock says when they were saved.
    public var arrived: Set<String>
    /// What the reader never wants to see again. It is in no other list here, and what
    /// looks like it is known by it.
    public var hidden: [AssetRecord]
    /// Old prints that were scanned. The clock says when that was, so they share no post
    /// with what a camera took that day. See `SavingSession`.
    var prints: Set<String>
    /// Every picture that passed the walls, with the ones that only lost to
    /// another take of the same shot. A finished post may change to one of
    /// these and never gains one.
    public var takes: Set<String>
    /// Pictures with a heart from Photos that a wall refused or another take beat
    /// (`DedupeResult.lovedAssetIDs`), each with the occasion it was taken in, and their
    /// plates. Nothing but the end of the last pass knows of them (`FeedRanker.tellMore`).
    public var loved: [String: String]
    var lovedPlates: [String: GreyPlate]
    /// The hearts mark what somebody wants to find again (`CoreDedupePolicy.heartsAreNotes`).
    var heartsAreNotes: Bool
    /// Makes the post that tells one capture event with these pictures, words and music
    /// included. Generation answers it, because it holds the places and the zones. Nil
    /// when the caller offers none, and then an occasion no candidate told stays untold.
    public var telling: (@Sendable (_ event: String, _ pictures: [String]) -> PreparedPost?)?

    public init(
        assets: [AssetRecord],
        signals: [String: VisionSignals],
        clusters: [ClusterCandidate],
        feedState: FeedState = FeedState(),
        referenceDate: Date = Date(),
        deviceTimeZone: TimeZone = .current,
        configuration: TuningConfiguration = .default,
        seed: UInt64 = 0,
        evidenceFraction: Double = 1,
        isFirstChapter: Bool = false,
        isStoryByStory: Bool = false,
        feedIsFinished: Bool = false,
        newAssetIDs: Set<String> = [],
        werePicked: Bool = false,
        placeIdentity: PlaceIdentity = .empty,
        placeNamer: PlaceNamer? = nil,
        faceAreaBar: Double = 0,
        page: PageSize = .reference,
        eventOfAsset: [String: String] = [:],
        worthByID: [String: Double] = [:],
        looks: [Double] = [],
        sameShot: SameShot.Context? = nil,
        prints: Set<String>? = nil,
        offered: Set<String> = [],
        arrived: Set<String> = [],
        hidden: [AssetRecord] = [],
        takes: Set<String> = [],
        loved: [String: String] = [:],
        lovedPlates: [String: GreyPlate] = [:],
        heartsAreNotes: Bool = false,
        telling: (@Sendable (_ event: String, _ pictures: [String]) -> PreparedPost?)? = nil
    ) {
        self.prints = prints
            ?? SavingSession.prints(of: SavingSession.all(in: assets), among: assets)
        self.offered = offered
        self.arrived = arrived
        self.hidden = hidden
        self.takes = takes
        self.loved = loved
        self.lovedPlates = lovedPlates
        self.heartsAreNotes = heartsAreNotes
        self.telling = telling
        self.sameShot = sameShot ?? SameShot.Context(
            assets: Dictionary(
                assets.map { ($0.stableID, $0) }, uniquingKeysWith: { first, _ in first }
            ),
            signals: signals,
            configuration: configuration
        )
        self.worthByID = worthByID
        self.looks = looks
        self.placeNamer = placeNamer
        self.page = page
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
        self.evidenceFraction = evidenceFraction
        self.isFirstChapter = isFirstChapter
        self.isStoryByStory = isStoryByStory
        self.feedIsFinished = feedIsFinished
        self.newAssetIDs = newAssetIDs
        self.werePicked = werePicked
        self.placeIdentity = placeIdentity
    }

    /// The score of any picture, also of one that lost to another take of its shot at the
    /// duplicate wall. Generation never scored that one.
    func worth(of id: String) -> Double? {
        if let known = worthByID[id] { return known }
        guard !worthByID.isEmpty, let head = configuration.worthinessProbe,
              let asset = sameShot.assets[id], let signal = signals[id] else { return nil }
        return PostGenerationContext.worth(
            of: asset, signal: signal, head: head, looks: looks
        )
    }

    /// Which of two phones in two towns took it: the mark of its sittings.
    func phone(of post: PostSpec) -> String {
        let phones = Set((post.provenance.eventIDs ?? []).map(SessionClusterer.mark))
        return phones.count == 1 ? phones.first ?? "" : ""
    }

    func isOfPrints(_ post: PostSpec) -> Bool {
        post.orderedAssetIDs.first.map(prints.contains) ?? false
    }

    func worths(of ids: [String]) -> [String: Double] {
        ids.reduce(into: [:]) { $0[$1] = worth(of: $1) }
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
    /// Candidates this stage minted rather than received. `splitIncoherentPosts`
    /// cuts new posts whose candidate id no caller has seen, so callers need these
    /// to look up a ranked post's recipe.
    ///
    /// Optional because it is persisted, and synthesised `Codable` does not default
    /// a missing key.
    public var mintedCandidates: [PostCandidate]?
    /// How many opening slots the storefront pass placed one by one. Nil or
    /// zero when it did not run, and then `OpenerGuard` still owes the opening
    /// its two repairs; when it did run, both would only undo it.
    public var arrangedOpening: Int?
    /// By a picture shown: it and its other takes, while nobody has looked who smiles
    /// in one of them (`VisionSignals.expression`). Known, the next arrangement shows
    /// the happiest.
    public var unaskedTakes: [String: [String]]?
    /// By a picture shown that has a page to itself and does not fill the phone, or of
    /// which nobody knows it: other takes of the shot that are as good and may fill it.
    /// Once what a crop may not lose is measured (`VisionSignals.framing`), the next
    /// arrangement shows one that does.
    public var fullerTakes: [String: [String]]?
    /// What the head thinks of every photograph shown, and below everything for one of
    /// a hard day (`HardDays`). Nil without either.
    public var worth: [String: Double]?
    /// Posts that were in the feed already and have more of their own minute now.
    public var rejoined: [PostSpec]?

    public init(
        posts: [PostSpec],
        selectedCandidateIDs: [String],
        explanations: [RankingBreakdown],
        selectionLog: [RankingSelection],
        constraintWarnings: [String] = [],
        mintedCandidates: [PostCandidate]? = nil,
        arrangedOpening: Int? = nil,
        unaskedTakes: [String: [String]]? = nil,
        fullerTakes: [String: [String]]? = nil,
        worth: [String: Double]? = nil,
        rejoined: [PostSpec]? = nil
    ) {
        self.posts = posts
        self.selectedCandidateIDs = selectedCandidateIDs
        self.explanations = explanations
        self.selectionLog = selectionLog
        self.constraintWarnings = constraintWarnings
        self.mintedCandidates = mintedCandidates
        self.arrangedOpening = arrangedOpening
        self.unaskedTakes = unaskedTakes
        self.worth = worth
        self.fullerTakes = fullerTakes
        self.rejoined = rejoined
    }

    public func explanation(for candidateID: String) -> RankingBreakdown? {
        explanations.first { $0.candidateID == candidateID }
    }
}

public enum FeedRanker {
    /// What the last pass told did not compete for a place, so there is no score to report.
    /// Nor did a post that was made there and found the feed full.
    static func withScores(_ base: [RankedValue], for posts: Range<Int>) -> [RankedValue] {
        let scored = Set(base.map(\.index))
        return base + posts.filter { !scored.contains($0) }
            .map { RankedValue(index: $0, total: 0, components: [:]) }
    }

    public static func rank(
        _ prepared: [PreparedPost],
        context: RankingContext
    ) -> RankingResult {
        var prepared = prepared
        // Usually the very table that knows the same shots. A second one of a very large library
        // is twenty megabytes, at the moment when the arranging holds the most.
        let known = context.sameShot.assets
        let isWhole = known.count == context.assets.count
            && context.assets.allSatisfy { known[$0.stableID] == $0 }
        let assetsByID = isWhole
            ? known : Dictionary(uniqueKeysWithValues: context.assets.map { ($0.stableID, $0) })
        // The page law, built once for the pass. Every rule that asks how a post is
        // drawn asks this (see `PageLaw`).
        let pageLaw = RankingPolicy.pageLaw(
            assetsByID: assetsByID, context: context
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
        // Per-candidate values that do not change inside the loop. A shrink updates
        // them together with the descriptor.
        var candidateAssetSets = prepared.map { Set($0.spec.orderedAssetIDs) }
        var candidateRecipes = prepared.map { recipeSignature($0.spec.orderedAssetIDs) }
        // The same for the near-duplicate wall. The vectors share the signal store's
        // buffers, so this costs little.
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
        // Identity as well as recipe signature: a retained copy may have been trimmed
        // after ranking, so the fresh candidate has a new signature under the same
        // identity and would be locked twice.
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
        // Which candidates are kinds of one occasion, which is their parent fallback,
        // and which frames each kind was minted with. Built from the candidates before
        // anything re-cuts them. Empty, with its rules inert, when nothing was split by
        // kind or under `rank.kindsShipWholeOrNotAtAll`. The retained queue is read
        // too: a parent already queued is not in `prepared` (see
        // `retainedParentGroups`).
        let partitions = KindPartitionLedger(
            prepared: prepared, retained: context.feedState.queue
        )
        // The depth ramp, measured once from the candidate pool before anything is
        // chosen or shrunk. Later re-scores use the same ramp, so a post that lost
        // frames falls against it.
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
            // The same for the occasion: if the reader already holds the parent telling, a
            // kind of it could only repeat frames on screen and never form a complete
            // partition. The empty-set test comes first because `kindPartitionGroup` scans
            // a string for every candidate.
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
            // As in the live constraint: heroes get up to
            // `maximumHeroTellingsPerCluster`, and `hardConstraintReasons` still applies
            // the same-moment test to a second one.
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

        // Generation emits variants on purpose. Keep them so that the constrained
        // selector can choose non-conflicting tellings; `ConstraintState` bounds reuse
        // and admits each media recipe once.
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
        // A partition's parent is an extra offer, admitted beside
        // `maximumRankingCandidates` rather than inside it, so it never costs another
        // candidate its place.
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
        // Where nobody made a post of anything, the last pass still may (`tellMore`).
        guard !eligible.isEmpty
                || context.telling != nil && !RuleSwitches.isDisabled("last.neverNothing")
        else {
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
        // The cap a partial-evidence assembly may fill; a complete pass keeps the full
        // cap. See the policy's `evidenceCap`.
        let evidenceCap = RankingPolicy.evidenceCap(
            scoredSignals: context.signals.count,
            evidenceComplete: context.evidenceFraction >= 1,
            configuration: context.configuration
        )
        let postsCounted = context.postsCounted
        let room = max(0, evidenceCap - postsCounted.count)
        // The last of these are only for what was photographed since.
        let selectionCapacity = max(room, context.postsBehindAFullFeed)
        let since = selectionCapacity > room ? context.photographedSince() : []
        let openingTarget = min(openingSlots, eligible.count, selectionCapacity)
        let retainedHeroCount = postsCounted.filter {
            $0.archetype == .heroShot
        }.count
        let eligibleNonHeroCount = eligible.filter {
            prepared[$0.index].candidate.archetype != .heroShot
        }.count
        // `RankingPolicy.heroCeiling` is the one hero formula, asked of the shipped
        // count. This variable holds only the two relaxations: a library whose every
        // eligible telling is a hero has no ratio to hold, and an opening that cannot
        // be filled without heroes gets what it needs.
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
        // The fraction cap is a quality rule, not a reason to publish an incomplete
        // opening when the library is mostly isolated memories. Relax it only as far as
        // the opening requires.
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
        /// Slots whose winner brought its occasion a shape already seen for it,
        /// reported so a run can show whether the redundancy price ever fired.
        /// `formLayoutRepeats` counts the weaker signal, a repeated bare layout.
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
            // A sparse library often cannot meet month and lens diversity within the
            // cooldown and adjacency rules. Keep the best safe partial opening, warn, and
            // build the rest of the feed, whose constraints are enforced below.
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
        /// The drawn page count for the form ledger, so it prices the pages the reader
        /// swipes.
        let packedPages: @Sendable (PostSpec) -> Int = { pageLaw.pageCount(of: $0) }
        var constraintState = ConstraintState(
            posts: postsCounted,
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

        // Embeddings of shipped frames by local day, for the cross-post lookalike check
        // in the shrink pass.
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

        /// The hard-constraint reasons against a candidate at the position selection has
        /// reached. A function because the parent hold below asks it of other
        /// candidates too.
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

        /// The selection half of whole-or-parent. A partition's parent holds the frames
        /// of all its kinds, so offered freely it would outscore each of them. It is
        /// held back while its whole partition can still ship, and released as soon as
        /// any kind is out of the running: half a partition never ships, so the parent
        /// is then the occasion's telling. A released parent competes on its own score
        /// through every wall. Only refusals that cannot clear at a later position count
        /// a kind as out (`KindParentHold`).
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
        // True only while a short feed makes its last request: every story is spent and
        // the choice is a third single picture in a row or the end of the feed.
        var loneRunsAllowed = false
        // Pictures that only the cap on lone pictures kept out; see `seatTheNext`. One
        // refused for its neighbour still waits when the feed is full, so the cap kept
        // it out as well.
        var turnedAway: Set<Int> = []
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
                if let first = reasons.first,
                   ["hero-feed-cap", "adjacent-same-lens"].contains(first) {
                    turnedAway.insert(value.index)
                }
                if !reasons.isEmpty {
                    // Reaching a viable feed may overrule the hero fraction. Adjacency yields only
                    // when the library offers nothing but heroes; wherever a story exists it
                    // stands.
                    var relaxable = Set(["hero-feed-cap"])
                    // A repeated lens between stories is acceptable when the alternative is a very
                    // short feed. Two single-frame heroes in a row is not, so heroes yield
                    // adjacency only when nothing else exists.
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
                // Ranking does not read caption text to order posts: a refused candidate leaves
                // its slot empty, and order should not depend on copy.
                let month = monthByIndex[value.index] ?? "0000-00"
                let year = String(month.prefix(4))
                let archetype = prepared[value.index].candidate.archetype
                let weights = context.configuration.rankingWeights
                // Exposure fatigue: each recent selection leaves a decaying trace keyed by
                // period, cluster and lens, and a candidate pays for how strongly and how
                // recently its story has been on screen. Repetition is priced, not banned.
                let candidateCluster = prepared[value.index].candidate.clusterID
                let candidateLens = prepared[value.index].candidate.lens
                // Fatigue is about delivery: the moments this post's frames were shot at, not
                // the occasion it claims. A bag that claims nothing still shows those moments.
                // The fold graph stays on the claim.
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
                    // A sibling chapter on screen is this story continuing, so it pays no
                    // exposure for it. Month still counts, so one trip cannot take over an
                    // opening.
                    let siblings = RankingPolicy.areStorySiblings(
                        trace.clusterID, candidateCluster
                    )
                    var overlap = 0.0
                    if trace.month == month { overlap += 0.5 }
                    if trace.year == year { overlap += 0.15 }
                    if trace.clusterID == candidateCluster { overlap += 0.6 }
                    if trace.lens == candidateLens { overlap += 0.12 }
                    // Showing any telling of an event marks it exposed under every lens.
                    if !siblings,
                       !candidateEvents.isEmpty,
                       !trace.eventIDs.isDisjoint(with: candidateEvents) {
                        overlap += 0.55
                    }
                    // There is deliberately no term for a recurring subject here: it costs
                    // coverage, and `spreadRepetition` gets most of the same spread by reordering.
                    fatigue += overlap * decay
                }
                // Depth rhythm: depth is rewarded at every position, so the long tellings are
                // spent first and the feed thins. Reward contrast with what was just shown.
                // This reorders without changing which posts are in the feed.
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
                // Redundancy is priced where the slot is decided: a telling whose drawn form
                // this occasion has already worn is worth less than one bringing a new shape.
                //
                // The vocabulary is the drawn one (`PostSpec.drawnLayout` plus the packed page
                // band), never the archetype, since different archetypes can draw the same
                // carousel. A repeated layout alone is the weaker signal.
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
                        // A preference rather than a weight: a telling whose drawn form its occasion
                        // has already worn yields to one that brings a new shape, and to nothing
                        // else. A repeated layout yields only to a fully new form. `chooseWinner`
                        // reads this field as a rank, not as score.
                        if worn.contains(form) {
                            formRepeat = -1
                        } else if wornLayouts.contains(layout) {
                            formRepeat = -0.5
                        }
                    }
                    // There is no term for the share of frames the feed already holds:
                    // `feed-asset-use-limit` refuses such a candidate before scoring.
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
                // Whether a repeated shape should hold a slot at all. Its size is
                // `archetypeDiversity`, what this ranker pays for a shape not yet shown, so it
                // reorders without cascading.
                if formPricedInSelection, formRepeat < 0 {
                    bonuses["formShapeCost"] =
                        formRepeat.magnitude * weights.archetypeDiversity * -1
                }
                let score = value.total + ReplayMath.stableSum(bonuses)
                // `formRepeat` rides in the bonuses so that instruments can see it, but is not
                // summed into the score: `chooseWinner` reads it as a flag. It is inserted
                // only when the rule is on, because `stableSum` adds in key order and an extra
                // key, even at zero, can shift tie-breaks and spoil the ablated control.
                if formPricedInSelection { bonuses["formRepeat"] = formRepeat }
                return (bonuses, score)
        }

        // Redundancy is priced at every slot (`formRepeat`, a rank above score), not
        // repaired afterwards.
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
            // The price is scoped to the occasion: it decides only between tellings of one
            // occasion. Ranked globally, a repeated form would lose to any fresher post in
            // the library and reorder the whole feed.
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
        // A post takes pictures from another only by showing them, or by showing one like
        // them from the same day. So after each choice only the candidates that hold
        // something of its days are looked at again.
        var candidatesByDay: [String: Set<Int>] = [:]
        for value in remaining {
            for id in prepared[value.index].spec.orderedAssetIDs {
                guard let asset = assetsByID[id] else { continue }
                candidatesByDay[shippedDayKey(asset), default: []].insert(value.index)
            }
        }
        var mayHaveLost: Set<Int>?
        while selected.count < selectionCapacity {
            if selected.count >= room {
                remaining.removeAll {
                    since.isDisjoint(with: prepared[$0.index].spec.orderedAssetIDs)
                }
            }
            guard !remaining.isEmpty else { break }
            // Shrink on overlap. The single-use rule would refuse a large telling because
            // a small burst shipped a few of its frames first; re-cutting it to the unshown
            // frames is better. The shrunken-story floor prevents stubs, and heroes and
            // pairs are exempt, since dropping the frame is refusing them.
            let maximumUses = max(1, context.configuration.maximumAssetUsesPerFeed)
            // A frame is also spent when its lookalike has shipped: readers track
            // pictures, not ids. Same day only, since similar frames on different days are
            // different moments.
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
                // As in the in-post collapse, the radius applies only within two minutes of a
                // frame already shown: further apart, two similar frames can be two distinct
                // moments. The radius is `dedupeDistance`, not a wider multiple, which would
                // spend distinct moments. If same-pose repeats appear, tighten the window
                // rather than widen the distance.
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
            for value in remaining where !dead.contains(value.index)
                && mayHaveLost?.contains(value.index) != false {
                let index = value.index
                let archetype = prepared[index].candidate.archetype
                guard archetype != .heroShot, archetype != .thenAndNow else {
                    continue
                }
                let ordered = prepared[index].spec.orderedAssetIDs
                let keep = ordered.filter {
                    constraintState.assetUseCounts[$0, default: 0] < maximumUses
                        && !spentByLookalike($0)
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
                // Re-score the trimmed post on its surviving frames, or it would still be
                // ranked on the depth, quality and people of the media it lost.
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
            mayHaveLost = prepared[winner.value.index].spec.orderedAssetIDs.reduce(into: []) {
                guard let asset = assetsByID[$1] else { return }
                $0.formUnion(candidatesByDay[shippedDayKey(asset)] ?? [])
            }
            dynamicByIndex[winner.value.index] = winner.bonuses
            let month = monthByIndex[winner.value.index] ?? "0000-00"
            selectedMonths.insert(month)
            selectedYears.insert(String(month.prefix(4)))
            selectedArchetypes.insert(prepared[winner.value.index].candidate.archetype)
            exposureLedger.append((
                month,
                String(month.prefix(4)),
                prepared[winner.value.index].candidate.clusterID,
                prepared[winner.value.index].candidate.lens,
                // Delivery, not claim, as in the fatigue read above.
                Set(prepared[winner.value.index].candidate.deliveredEventIDs)
            ))
            remaining.removeAll { $0.index == winner.value.index }
        }

        // What each post was chosen for, before anything behind this takes pictures out
        // of it; see `seatTheNext`.
        let chosen = Dictionary(uniqueKeysWithValues: selected.map {
            ($0, prepared[$0].spec.orderedAssetIDs)
        })

        // The month bag and the coherence relation both ask whether two frames are
        // alike enough to be evidence of one thing, so the bar is measured once from
        // this library and shared. See `PostCoherence.attachDistanceBar`.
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

        // The same rescue for occasions the feed tells nowhere, whose frames have no
        // host.
        let orphans = absorbAcrossOccasions(
            selected: selected,
            prepared: &prepared,
            assetsByID: assetsByID,
            clustersByID: clustersByID,
            partitions: partitions,
            assetSubjectKeys: assetSubjectKeys,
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
            assetSubjectKeys: assetSubjectKeys,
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

        // Rename folded posts only now: an earlier rename would exclude them from
        // absorption (see `budgetWall`).
        for index in wall.renamedIndices {
            prepared[index].spec.provenance.clusterID =
                "occasion:\(prepared[index].spec.provenance.clusterID):folded"
        }

        // Every frame set is now settled (merge, absorption and folds are done), so
        // this is where to ask whether each post is one thing.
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
                    + "No frame was dropped "
                    + "and no frame left the feed: this is a re-shaping, and "
                    + "coverage is conserved by construction."
            )
        }

        let unedited = selected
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
        let seated = seatTheNext(
            selected: &selected, unedited: unedited, edit: edit,
            turnedAway: turnedAway, chosen: chosen,
            tellings: eligible.map(\.index).filter {
                !partitions.parentIndices.contains($0)
                    && !partitions.isKindTelling(at: $0, prepared: prepared)
            },
            prepared: &prepared, descriptors: &descriptors,
            candidateAssetSets: &candidateAssetSets, candidateRecipes: &candidateRecipes,
            assetsByID: assetsByID, assetSubjectKeys: assetSubjectKeys, context: context
        )
        for index in seated {
            rejectionReasons[prepared[index].candidate.id] = nil
        }
        let approved = Dictionary(uniqueKeysWithValues: selected.map {
            ($0, prepared[$0].spec.orderedAssetIDs)
        })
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
        // Posts the publication verdict will refuse step aside while the rest is
        // ordered, and come back below to be refused and counted.
        let refusedLater = refusedStepAside(
            selected: &selected, prepared: prepared, context: context
        )
        let joined = joinLoneMoments(
            selected: &selected,
            prepared: &prepared,
            descriptors: &descriptors,
            candidateAssetSets: &candidateAssetSets,
            candidateRecipes: &candidateRecipes,
            assetsByID: assetsByID,
            looseBar: attachBar,
            context: context
        )
        for index in joined.gone {
            rejectionReasons[prepared[index].candidate.id, default: []]
                .insert("already-in-another-post")
        }
        for index in withdrawPets(
            selected: &selected, prepared: prepared, assetsByID: assetsByID,
            assetSubjectKeys: assetSubjectKeys, looseBar: attachBar,
            strictBar: edit.strictBar, context: context
        ) {
            rejectionReasons[prepared[index].candidate.id, default: []]
                .insert("editor-nothing-to-stop-for")
        }
        // Where a kind of a split occasion is missing, the whole telling comes back
        // for the rest of them (`resolveKindPartitions`) and needs its pictures.
        let standing = Set(selected).union(refusedLater)
        let returning = partitions.kindsByGroup.compactMap { group, kinds in
            kinds.contains(where: standing.contains) && !kinds.allSatisfy(standing.contains)
                ? partitions.parentByGroup[group] : nil
        }
        let best = seatTheBest(
            selected: selected,
            aside: refusedLater + returning,
            prepared: &prepared,
            descriptors: &descriptors,
            candidateAssetSets: &candidateAssetSets,
            candidateRecipes: &candidateRecipes,
            assetsByID: assetsByID,
            looseBar: attachBar,
            postBar: edit.postBar,
            pageLaw: pageLaw,
            context: context
        )
        if best.covers + best.seats + best.pages + best.pairs.count > 0 {
            warnings.append(
                "seats: \(best.covers) posts open on a better take, "
                    + "\(best.seats) weaker pictures gave their place to better "
                    + "ones of the same occasion that no post showed, "
                    + "\(best.pairs.count) lone pictures got the others who were there, "
                    + "and \(best.pages) pages held one plain picture and went."
            )
        }
        let (storefront, ending) = arrangeStorefront(
            selected: &selected,
            prepared: prepared,
            assetsByID: assetsByID,
            assetSubjectKeys: assetSubjectKeys,
            pageLaw: pageLaw,
            context: context
        )
        for index in ending {
            rejectionReasons[prepared[index].candidate.id, default: []]
                .insert("feed-ended-before-it")
        }
        if !ending.isEmpty {
            warnings.append(
                "ending: \(ending.count) posts fell clearly behind the rest with nobody "
                    + "near in them, and the feed ends before them."
            )
        }
        if !context.worthByID.isEmpty {
            warnings.append(edit.report(storefront: storefront))
            warnings.append(ownLife.report)
        }
        // What was arranged is a designed order like the opening slots, so both
        // spacing passes hold it in place and only order what it left.
        var arranged = context
        arranged.configuration.openingCount = max(
            context.configuration.openingCount, storefront
        )

        let spread = spreadRepetition(
            selected: &selected,
            prepared: prepared,
            descriptors: descriptors,
            assetSubjectKeys: assetSubjectKeys,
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

        // Then the same posts as a permutation search, seeded from the delay pass, so
        // it can only improve on it. Disabled, the order is unchanged.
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
        // A post that may not claim an occasion is not labelled as one: the test that
        // the budget wall uses also sets the lens in `posts.json`. Subject catalogues
        // and quarter residue carry `lens: .day` so that they can be built as dumps,
        // so it is corrected here, after nothing else reads it. `.season` means a
        // stretch of time, and `formLedgerLenses` includes it. No frame moves.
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
        // The publication verdict, the one gate that judges finished posts. It runs at
        // the end because posts are created and changed after selection: the coherence
        // split mints parts, and the shrink, absorption and fold passes add or remove
        // frames. A gate on candidates cannot see any of that.
        //
        // A decline shortens the feed, since the greedy loop is over. The refusal is
        // recorded against the candidate, so `posts.json` and the rejection histogram
        // show it.
        let ruling = PostVerdict.rule(
            on: selected.map { prepared[$0] },
            signals: context.measured,
            configuration: context.configuration,
            // The whole library, not the feed: the acquisition arm asks whether any of the
            // reader's own cameras ever wrote a frame's pixel shape.
            assets: context.assets,
            faceAreaBar: context.faceAreaBar,
            worthByID: context.worthByID
        )
        if ruling.declined > 0 || ruling.trimmedPosts > 0 {
            // A trim may remove frames but not an occasion's last frame in the feed.
            // Frames are condemned on quality, so folding them into a neighbour would
            // republish what the gate refused; but taking the only trace of an occasion
            // deletes a memory, so that drop alone is cancelled
            // (`verdict.trimKeepsTheLastTelling`). The warning counts both.
            var doomedByPosition: [Int: Set<String>] = [:]
            for (position, verdict) in ruling.verdicts.enumerated() {
                if case .trim(let dropping, _) = verdict {
                    doomedByPosition[position] = Set(dropping)
                }
            }
            var survivingByEvent: [String: Int] = [:]
            var eventsOfFrame: [String: Set<String>] = [:]
            if !doomedByPosition.isEmpty {
                // With no event map on `RankingContext`, the occasion unit is the capture day,
                // as the fold invariant also accepts.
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
                case .decline(check: "singleMomentPost")
                    where joined.pairs.contains(index) || best.pairs.contains(index):
                    kept.append(index)
                case .decline(let check):
                    rejectionReasons[prepared[index].candidate.id, default: []]
                        .insert("publication-verdict.\(check)")
                case .trim(let dropping, _):
                    var doomed = Set(dropping)
                    for id in dropping {
                        let events = eventsOfFrame[id] ?? []
                        // A frame in no capture event has no occasion to orphan.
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
                    // The candidate carries the same frame list as the spec for the instruments
                    // that read it.
                    prepared[index].candidate.orderedAssetIDs =
                        prepared[index].spec.orderedAssetIDs
                    // The trim changed the facts the caption states.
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
        // Whole or parent, applied last: a kind can lose its slot at any point up to
        // and including the publication verdict. A parent inserted now has not been
        // judged, so it is judged alone; if the whole telling is unpublishable, the
        // occasion ships nothing.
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
                signals: context.measured,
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
        // A brighter take that had lost before is known by its pixels from here on, so that
        // nobody below brings the same view in again.
        var context = context
        context.sameShot.learn(repeats.plates)
        let withHearts = repeats.handingOnHearts(to: assetsByID)
        for index in withdrawLeftAlone(
            selected: &selected, approved: approved, takes: repeats.betterTakes,
            postBar: edit.postBar, prepared: prepared, assetsByID: withHearts, context: context
        ) {
            rejectionReasons[prepared[index].candidate.id, default: []]
                .insert("editor-nothing-left-to-stop-for")
        }
        var fuller = tellMore(
            selected: &selected, prepared: &prepared, descriptors: &descriptors,
            candidateAssetSets: &candidateAssetSets, candidateRecipes: &candidateRecipes,
            assetsByID: withHearts, assetSubjectKeys: assetSubjectKeys,
            looseBar: attachBar, gone: best.gone, repeats: repeats.taken, pageLaw: pageLaw,
            context: context
        )
        // Before days are joined: it goes back to the post it was cut from.
        let returned = giveBack(
            coherence.taken, to: selected, gone: best.gone.union(repeats.taken), fuller: fuller,
            prepared: &prepared, descriptors: &descriptors,
            candidateAssetSets: &candidateAssetSets, candidateRecipes: &candidateRecipes,
            attachBar: attachBar ?? context.configuration.coherenceAttachDistance,
            pageLaw: pageLaw, assetsByID: withHearts, context: context
        )
        if returned > 0 {
            warnings.append("split: \(returned) pictures went back to the post of their day.")
        }
        let together = tellTogether(
            selected: &selected, prepared: &prepared, descriptors: &descriptors,
            candidateAssetSets: &candidateAssetSets, candidateRecipes: &candidateRecipes,
            assetsByID: withHearts, pageLaw: pageLaw, context: context
        )
        together.forEach {
            rejectionReasons[prepared[$0].candidate.id, default: []].insert("told-with-its-day")
        }
        if fuller.grown + fuller.told.count + fuller.rejoined.count > 0 {
            warnings.append(
                "fuller: \(fuller.grown) posts took in \(fuller.stills) more pictures and "
                    + "\(fuller.clips) more clips of their own occasions, and "
                    + "\(fuller.told.count) occasions nobody told have a post. "
                    + "\(fuller.joined) that were nearly alone got company, "
                    + "\(fuller.rejoined.count) of them in the feed already."
            )
        }
        let outings = tellTheOuting(
            selected: &selected, prepared: &prepared, descriptors: &descriptors,
            candidateAssetSets: &candidateAssetSets, candidateRecipes: &candidateRecipes,
            fuller: &fuller, assetsByID: withHearts, pageLaw: pageLaw, context: context
        )
        outings.forEach {
            rejectionReasons[prepared[$0].candidate.id, default: []].insert("told-with-its-outing")
        }
        base = withScores(base, for: prepared.indices)
        let gathered = gather(
            selected: &selected, prepared: &prepared, assetsByID: assetsByID, context: context
        )
        gathered.grown.forEach { fuller.rejoin($0) }
        gathered.gone.forEach {
            rejectionReasons[prepared[$0].candidate.id, default: []].insert("gathered-with-its-kind")
        }
        // Three pictures that a journey left over are a post of their own. Who is still alone
        // after that goes to the day beside it.
        let reached = tellTheOuting(
            selected: &selected, prepared: &prepared, descriptors: &descriptors,
            candidateAssetSets: &candidateAssetSets, candidateRecipes: &candidateRecipes,
            fuller: &fuller, beyondTheDay: true,
            assetsByID: withHearts, pageLaw: pageLaw, context: context
        )
        reached.forEach {
            rejectionReasons[prepared[$0].candidate.id, default: []].insert("told-with-its-outing")
        }
        let completed = completeTheDays(
            selected: selected, prepared: &prepared, descriptors: &descriptors,
            candidateAssetSets: &candidateAssetSets, candidateRecipes: &candidateRecipes,
            gone: best.gone.union(repeats.taken), fuller: &fuller,
            assetsByID: withHearts, pageLaw: pageLaw, context: context
        )
        // What a journey left over can be of a day that has a post of its own. The two are one,
        // once nothing more comes to that day.
        let dayless = tellTheOuting(
            selected: &selected, prepared: &prepared, descriptors: &descriptors,
            candidateAssetSets: &candidateAssetSets, candidateRecipes: &candidateRecipes,
            fuller: &fuller, inItsJourney: true,
            assetsByID: withHearts, pageLaw: pageLaw, context: context
        )
        dayless.forEach {
            rejectionReasons[prepared[$0].candidate.id, default: []].insert("told-with-its-journey")
        }
        let waiting = holdBackWhatWasTold(
            selected: &selected, prepared: prepared, fuller: &fuller,
            assetsByID: withHearts, context: context
        )
        waiting.forEach {
            rejectionReasons[prepared[$0].candidate.id, default: []].insert("waits-for-the-next-visit")
        }
        if !waiting.isEmpty {
            warnings.append(
                "told days: \(waiting.count) posts wait for the next visit, because the reader has "
                    + "another post of their day."
            )
        }
        if outings.count + reached.count + dayless.count + completed.pictures > 0 {
            warnings.append(
                "whole days: \(outings.count + reached.count + dayless.count) posts went into the post of their outing, and "
                    + "\(completed.posts) took in \(completed.pictures) pictures of their day."
            )
        }
        claimWhatIsShown(selected: selected, prepared: &prepared, context: context)
        letFillerWait(
            in: &selected, prepared: prepared, assetsByID: withHearts, context: context
        )
        if repeats.frames + repeats.withdrawn.count + repeats.sources
            + repeats.betterTakes.count > 0 {
            warnings.append(
                "same shot: the last look took \(repeats.frames) repeated "
                    + "frames out of posts and \(repeats.withdrawn.count) posts "
                    + "that showed nothing else; \(repeats.sources) copies gave "
                    + "their place to the file they were made from and "
                    + "\(repeats.betterTakes.count) pictures to a take in which the "
                    + "people came out better, or as well and on a full page."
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
        // First, because the diagnostics tool prints only the first six warnings and
        // this one says a post was refused.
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
        // Report how many parts were cut and then refused: a declined part is a frame
        // moved out of a post that ships into one that does not.
        let publishedIndices = Set(selected)
        let refusedMinted = coherence.mintedIndices.filter {
            !publishedIndices.contains($0)
        }.count
        // Also on stderr, since this warning is appended last and may be cut off.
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
        let hardDays = HardDays(assets: assetsByID, signals: context.signals)
        let gentle = context.feedIsFinished ? selected : HardDays.later(
            selected, behind: context.feedState.queue.count
        ) { hardDays.isHard(prepared[$0].spec) }
        return result(
            prepared: prepared,
            selected: gentle,
            base: base,
            dynamicByIndex: dynamicByIndex,
            rejectionReasons: rejectionReasons,
            warnings: warnings,
            mintedIndices: coherence.mintedIndices + fuller.told,
            // One or two posts have no storefront, and what puts short posts first there
            // must not turn them round because one has grown.
            arrangedOpening: max(storefront, fuller.arranged, gentle == selected ? 0 : 1),
            unaskedTakes: repeats.unasked,
            fullerTakes: repeats.fuller,
            worth: hardDays.worth(
                context.worths(of: selected.flatMap { prepared[$0].spec.orderedAssetIDs }),
                in: selected.map { prepared[$0].spec }
            ),
            rejoined: fuller.rejoined
        )
    }

    /// How deep a post is: the most frames it holds from any single day, not its
    /// frame count. A day is what the reader experiences as one happening; a
    /// catalogue gathered one frame at a time over many months has no occasion and
    /// should not score like a full afternoon. This favours full days over such
    /// rollups at the cost of a few more heroes deeper in the feed. Ablate with
    /// `REPLAY_DISABLE=rank.dayScopedDepth`.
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

    /// The depth ramp, measured on this library rather than fixed.
    ///
    /// A fixed ramp saturating at ten frames stops separating posts in a library
    /// that takes a few frames a day (or one that takes hundreds). So one frame
    /// scores nothing, the library's deepest story scores full weight, and the rest
    /// falls between. It is scale-free: the number of candidates does not move it.
    ///
    /// A midrank percentile is not used because it reports how rare a size is, not
    /// how full the story is, and moves when single frames are added to the
    /// library. The ceiling is read off the distinct depths, since a percentile over
    /// candidates would be the singles' own depth in a bottom-heavy library; the
    /// top tenth is dropped so one unusual day does not flatten the ramp. On a
    /// library that the fixed ramp suits, this can cost a few whole moments.
    /// `REPLAY_DISABLE=rank.depthCeiling` restores the fixed ramp.
    struct DepthScale {
        /// The depth this library calls a full telling. 1 means there is no range, so
        /// nobody is paid for depth.
        private let full: Int

        static func measure(_ depths: [Int]) -> DepthScale {
            let distinct = Set(depths).sorted()
            guard !distinct.isEmpty else { return DepthScale(full: 1) }
            let index = min(
                distinct.count - 1,
                max(0, Int(Double(distinct.count) * 0.90))
            )
            let scale = DepthScale(full: distinct[index])
            // The ceiling cannot be seen in the feed, so it can be traced.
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
        // Reward fuller stories without making media count an unbounded advantage.
        // `depthUnit` says what counts and `DepthScale` how much.
        let distinctAssetCount = Set(item.candidate.orderedAssetIDs).count
        let unit = depthUnit(
            assets: assets,
            distinctAssetCount: distinctAssetCount,
            timeZone: context.deviceTimeZone
        )
        let storyDepth = depthScale.depthValue(unit)
        // A single page whose only words are the calendar (see `weights.mutedHero`).
        // Charged only to one-page posts: in a carousel the caption titles the post,
        // not the picture.
        let mutedHero = distinctAssetCount == 1
            && item.spec.captionNamesNothing == true ? 1.0 : 0.0
        // Several takes of one framing are swiped without anything changing. The
        // retake rule keeps them when the camera never stopped, and each clip takes a
        // page, so the cost is priced here, from five clips up, with the retake rule's
        // framing spread. Embeddings miss the shape, since alternating speakers read as
        // unrelated.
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

    /// How good a story is: its three best frames by the interest head, or the mean
    /// aesthetic score without a head. A mean over every frame would punish a long
    /// afternoon for ordinary moments the editor removes later.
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

    /// Which finished opening the feed ships. Whether the feed can continue past an
    /// opening is a yes or no, so it leads; among openings that can, the composite
    /// score decides, and the successor count only breaks ties. Ablate with
    /// `REPLAY_DISABLE=rank.openerQualityFirst`.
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
        // The opening runs before any shrink can rewrite a candidate, so a plain map
        // is exact here.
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

        // A partition's parent is not offered to the opening. It is what the feed
        // falls back to when a partition cannot ship, and the beam prices whole
        // arrangements, so it cannot be held back one slot at a time.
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
        // The opening shows people where the library has people. A long dump with
        // nobody in it is priced fairly by depth and quality but is a poor first
        // impression, so it does not compete for the opening; it is not demoted
        // anywhere else. A hero is not a dump and is unaffected. The rule arms only
        // while the opening could be filled from peopled candidates alone. Behind
        // `rank.openingPrefersPeople`.
        // Life is a person or a moving experience moment. A still of scenery can read
        // as an experience by its labels, so a photograph counts only with a person
        // in it.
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
            // The supply that arms the rule is peopled stories, not peopled single
            // frames: otherwise a library of faceless stories and peopled heroes would
            // swap its dumps for a flood of heroes. A dump yields its place only to a
            // telling of comparable standing.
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
                    posts: context.postsCounted,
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
        // Traces the successor counts of the finalists. On a large pool they are all
        // equal and score decides; on a small one they can split, and then this key
        // matters. The finalists' scores tend to be nearly tied.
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
            // Only retain a prefix shorter than `target`: a complete but under-diverse
            // beam would let a partial streaming run publish an invalid opening.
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

    /// How many posts one occasion may earn, from how much distinct showable
    /// material it holds. Material is counted as the distinct assets the lenses
    /// offered for the occasion, after junk and near-duplicates are gone, so
    /// nothing earns a telling by being photographed twice.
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
        // The budget counts what the event can distinctly say: a greedy first-fit
        // cover of its vectors at the scene radius, as in `capRapidSequences`. An
        // event with one look gets two tellings (its own and its day container); one
        // with many scenes may tell up to the cap. It is a ceiling, not a quota.
        // Ablate with `rank.beatBudget`.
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
            // Without readable vectors (compact or mid-pass material, synthetic
            // fixtures) the frames-per-telling slope answers instead.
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
        /// Each candidate's frames as (capture time, embedding), precomputed because
        /// the near-duplicate wall runs per candidate per slot.
        candidateFrames: [[CandidateFrame]],
        retainedDescriptors: [StoryDescriptor],
        constraintState: ConstraintState,
        occasionBudget: [String: Int],
        maximumTotalHeroPosts: Int,
        openingHeroLimit: Int?,
        openingHeroCount: Int,
        /// Passed in rather than derived: building this map of every asset per
        /// candidate per position dominated the pipeline's run time.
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
        // Adjacency is absolute. The opening may carry more heroes than the share
        // when it cannot be filled otherwise, but never two in a row: back-to-back
        // single frames read as a feed that has given up, and a shorter feed is the
        // better failure.
        var reasons: [String] = []
        // The recurring-subject budget: one standalone subject-majority post per
        // subject per calendar month (see `RecurringSubjectBudget`; occasion-embedded
        // posts carry no stamp).
        if !RuleSwitches.isDisabled("rank.recurringSubjectBudget"),
           let stamp = constraintState.subjectStamps[candidate.spec.id],
           // A catalogue is never refused here: its frames are the ones no story wanted,
           // and this wall has no fold. Its budget belongs to `budgetWall`, which drops
           // a catalogue only after moving its irreplaceable frames.
           stamp.month != RecurringSubjectBudget.collectionMonth {
            let spent = constraintState
                .standaloneSubjectMonthCounts[stamp.key]?[stamp.month] ?? 0
            if spent >= context.configuration.recurringSubjectStandalonePerMonth {
                reasons.append("recurring-subject-budget")
            }
        }
        // There is deliberately no feed-position spacing here. Deferring a thin post
        // lengthens the runs `mergeThinMonthTellings` merges, which costs posts.
        // Spacing belongs after everything that can delete a post, in
        // `spreadRepetition`.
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
            // Story siblings are exempt from adjacency rules: cohesion split them because
            // one evening held two distinct stories, and back to back they read as its
            // two parts.
            let siblings = RankingPolicy.areStorySiblings(
                previous.candidate.clusterID,
                candidate.candidate.clusterID
            )
            // A repeated lens label is not a repeat, and treating it as a wall can end a
            // small library's feed early. Content repetition is walled by the event,
            // cluster and semantic rules. What remains is an unbroken run of single-frame
            // heroes, and the wall is a run of three: a pair reads fine, and refusing
            // pairs would leave the remaining heroes blocking each other at the tail.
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
        // What no post has shown yet, none of the last few has.
        if firstRelevant < selectedIndices.count,
           candidate.spec.orderedAssetIDs.contains(where: {
               constraintState.assetUseCounts[$0] != nil
           }) {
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
        // The switch is tested first so that an ablation does not pay for the scan.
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

        // One telling per occasion at occasion scale, whatever the archetype: a soft
        // fatigue penalty decays with distance and lets the same day return. Aggregate
        // lenses are a different zoom, candidates without event provenance pass, and
        // cohesion siblings (`…:story-a` / `…:story-b`) pass each other.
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
                   // A one-frame hero is a taster, not a telling, so it must not stop an
                   // occasion's story from being shown. Stories still block heroes.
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
        // A recap is singular by definition, so heroes and the recap archetypes cap
        // at one telling per cluster; chapters and dumps keep the configured
        // allowance.
        let singularArchetypes: Set<PostArchetype> = [
            .heroShot, .tripRecap, .seasonRecap, .thenAndNow
        ]
        var tellingLimit = singularArchetypes.contains(candidate.candidate.archetype)
            ? 1
            : max(
                1,
                context.configuration.maximumClusterArchetypeTellings
            )
        // Heroes cap at one telling per cluster, so a day holding several distinct
        // lone moments would ship only one. A second hero is admitted only if it
        // fails the same-moment test against every hero this cluster has shipped.
        if candidate.candidate.archetype == .heroShot,
           context.configuration.maximumHeroTellingsPerCluster > 1,
           !sharesMoment(
               candidate: prepared[candidateIndex],
               shippedIDs: Set(
                   constraintState.heroFrameIDsByCluster[
                       candidate.candidate.clusterID
                   ] ?? []
               ),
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
        // Without a total cap one cluster stacks several archetypes over the same
        // months.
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
        // The same refusal read off the pictures: the recipe signature is a set of
        // asset ids, so a duplicate save under a second id passes it. See
        // `refusedAsNearDuplicate`.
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
        if candidate.spec.orderedAssetIDs.contains(where: {
            constraintState.assetUseCounts[$0, default: 0] >= maximumUses
        }) {
            if !RuleSwitches.isDisabled("rank.feedAssetUseLimit") {
                reasons.append("feed-asset-use-limit")
            }
        }
        // A bag is for material no telling carries, so it may not take a frame from a
        // sitting (`sittingChainGap`) that a telling already holds. Only bags are
        // refused here; whether two tellings may sit side by side is the occasion
        // claims' question.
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
        // A deep library can mint a then-and-now for every recurring date, so cap
        // their share as heroes are capped.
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
            // Two heroes from one event are often the same moment, but an event can hold
            // several distinct ones. So the second is refused only when it is the same
            // picture: close on the clock and inside the widened dedupe radius.
            if let events = candidate.candidate.eventIDs,
               !constraintState.heroEventIDs.isDisjoint(with: events),
               sharesMomentWithShippedHero(
                   candidate: prepared[candidateIndex],
                   events: events,
                   constraintState: constraintState,
                   assetsByID: assetsByID,
                   context: context
               ) {
                reasons.append("repeated-hero-event")
            }
            // `RankingPolicy.heroCeiling` is the one formula. The two callers differ:
            // inside the opening beam the limit is the budget reserved up front, with its
            // relaxations; outside it the limit is checked against what has shipped.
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

    /// Captions state facts (count, span, people, weekday), and the shrink pass
    /// changes them, so the caption is re-resolved from the surviving frames.
    static func refreshCaptionAfterTrim(
        _ prepared: inout PreparedPost,
        assetsByID: [String: AssetRecord],
        context: RankingContext,
        founders: [String] = []
    ) {
        var inputs = prepared.candidate.captionInputs
        refresh(
            &inputs, of: prepared.spec, assetsByID: assetsByID, context: context, founders: founders
        )
        restamp(&prepared, from: inputs)
    }

    /// The same for a post that stands in the feed and knows its facts itself.
    static func refreshCaptionAfterTrim(
        _ spec: inout PostSpec,
        assetsByID: [String: AssetRecord],
        context: RankingContext,
        founders: [String] = []
    ) {
        guard var inputs = spec.captionInputs else { return }
        refresh(&inputs, of: spec, assetsByID: assetsByID, context: context, founders: founders)
        restamp(&spec, from: inputs)
    }

    /// The facts of the pictures this post shows now.
    private static func refresh(
        _ inputs: inout CaptionInputs, of spec: PostSpec,
        assetsByID: [String: AssetRecord], context: RankingContext, founders: [String]
    ) {
        let kept = spec.orderedAssetIDs.compactMap { assetsByID[$0] }
        guard !kept.isEmpty else { return }
        let sorted = kept.sorted {
            $0.creationDate == $1.creationDate
                ? $0.stableID < $1.stableID
                : $0.creationDate < $1.creationDate
        }
        guard let earliest = sorted.first, let latest = sorted.last else { return }
        // The place is derived again from the frames the post now holds. Callers both
        // shrink and grow posts: a trim can drop the only geotagged witnesses, and a
        // growth can add a frame from another town.
        inputs.apply(
            placeFacts: context.placeIdentity.facts(
                for: kept, deviceTimeZone: context.deviceTimeZone
            )
        )
        inputs.route = nil
        inputs.assetCount = kept.count
        inputs.startDate = earliest.creationDate
        inputs.endDate = latest.creationDate
        // Zone and night are resolved as in generation, over the surviving members.
        // When the trimmed endpoints carry no evidence, the zones resolved at
        // generation stand. They are passed back in because
        // `nearestCaptionZoneIdentifier` lives on the generation context; without
        // them the facts fall to the device zone, which can re-date a post by a day.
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
        // `tightestBurstCount` and `playedVideoSeconds` are not re-derived here,
        // although they depend on the member list: recomputing them changes which
        // caption branch fires on many posts. `rederiveOccasionFactsForPart` does
        // derive them, since a part's frame set always changes.
        inputs.peopleCount = kept
            .compactMap { context.signals[$0.stableID]?.faceCount }
            .max() ?? 0
        // A trim can drop the frame with the large face or bring an empty one to the
        // front, so re-derive both facts the people claim depends on.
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
        // A weekday, holiday or venue is one occasion's fact, and a grown post may
        // cover several days, so the test is the days the post covers now. Whether a
        // venue survives is asked of the frames at the end of this function.
        CaptionOccasionFacts.renewWitness(&inputs, from: kept, signals: context.signals)
        CaptionOccasionFacts.restate(&inputs)
        // The sign may have been trimmed off, so read the place again from the frames
        // the post ships.
        if inputs.placeWasRead {
            let reading = RecognizedTextGate.read(
                frames: kept.map { asset in
                    RecognizedTextGate.Frame(
                        lines: context.signals[asset.stableID]?
                            .recognizedText ?? [],
                        mayBeSpokenAbout: SavedContentProvenance
                            .mayDescribe(asset)
                    )
                }
            )
            inputs.placeName = reading.placeName
            inputs.placeWasRead = reading.placeName != nil
        }
        // The venue name is also a claim about the frames, so ask them again.
        context.placeNamer?.rename(
            &inputs, for: kept, founders: founders.compactMap { assetsByID[$0] }
        )
    }

    /// Re-derives a post's words from its changed facts. One function for every
    /// pass that re-cuts a post (trim, merge, lifted part), so they cannot
    /// disagree.
    static func restamp(
        _ prepared: inout PreparedPost, from inputs: CaptionInputs
    ) {
        prepared.candidate.captionInputs = inputs
        restamp(&prepared.spec, from: inputs)
    }

    private static func restamp(_ spec: inout PostSpec, from inputs: CaptionInputs) {
        let caption = TimePlaceCaption.write(inputs: inputs)
        spec.headline = caption.copy.headline
        spec.subhead = caption.copy.subhead
        spec.captionNamesNothing = caption.namesNothing
        spec.captionFamily = caption.copy.family
        // Keep the facts on the spec that these words came from, for any later
        // re-caption.
        spec.captionInputs = inputs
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
        /// Frames refused because a sibling telling of the same occasion already shows
        /// that stretch of time; see the interleave guard below.
        var refusedInterleave = 0
    }

    /// Gives frames whose occasion the feed tells, but which ship nowhere, to the
    /// post that tells it.
    ///
    /// The single-use rule refuses whole tellings whose frames a burst already
    /// took, leaving their other frames unshipped. This adds them to the winner. It
    /// vetoes and mints nothing and no slot changes hands.
    ///
    /// Guards:
    ///
    /// * the host's own cluster: a frame joins only the post telling its cluster,
    ///   and only if still selectable (`!isDemoted`), which is what `M2Pipeline`
    ///   requires of a retained post's media;
    /// * not a duplicate of the page it joins (`greedyDupeDistanceCap`);
    /// * not a lookalike of anything shipped near it in time (`dedupeDistance`
    ///   inside `crossPostLookalikeWindow`);
    /// * the archetype's frame ceiling.
    ///
    /// `heroShot` is never a host: `PostLayout.single` pages only the first frame,
    /// so an added frame would count as delivered and never be drawn.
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
        // The time spans of the other tellings of the same occasion, per post, for the
        // interleave guard. Built once: the selection is closed by now.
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
        // A frame is admitted only if the pipeline has resolved how to draw it. A
        // still needs nothing; a clip needs its trim, or `PostLayout.available` would
        // not count it as video and could tile it into a mosaic.

        for index in selected {
            let candidate = prepared[index].candidate
            // A merged month telling is no longer its base cluster's telling, so it is not
            // grown back toward that cluster.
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
            // Chronological, so a post that reaches its ceiling keeps the front of its
            // occasion.
            let strays = cluster.assetIDs
                .filter { !shipped.contains($0) && selectable.contains($0) }
                .compactMap { assetsByID[$0] }
                .filter { $0.mediaType != .video || offeredTrims[$0.stableID] != nil }
                .sorted {
                    $0.creationDate == $1.creationDate
                        ? $0.stableID < $1.stableID
                        : $0.creationDate < $1.creationDate
                }
            // The page as (when, what). The dupe bar below is a distance alone, so without
            // the time it would hand a post the very burst frames generation had capped
            // off it: frames seconds apart can each clear it.
            var page = members.compactMap { id -> (Date, [Double])? in
                guard let asset = assetsByID[id],
                      let vector = context.signals[id]?.featureVector
                else { return nil }
                return (asset.creationDate, vector)
            }
            var added: [String] = []
            // The video cap holds through absorption too.
            let videoCap = max(1, context.configuration.maximumVideosPerPost)
            var videosOnPost = members.compactMap { assetsByID[$0] }
                .filter { $0.mediaType == .video }.count
            for asset in strays {
                guard members.count + added.count < ceiling else {
                    outcome.refusedCeiling += 1
                    break
                }
                // Kind siblings are move-atomic: a frame minted into one kind may not be
                // rescued into another kind of the same occasion.
                if partitions.crossesAKindBoundary(
                    assetID: asset.stableID, host: index, prepared: prepared
                ) {
                    continue
                }
                // Chapters do not interleave either. A chapter is a partition of one occasion
                // by the clock, so a frame inside a sibling's stretch of time belongs to that
                // sibling.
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
                // The sitting is full. Frames of one sitting can all sit past the same-moment
                // distance, so once the page holds the scene cap from a sitting, another
                // stray from it adds a swipe, not content.
                if !RuleSwitches.isDisabled("gen.momentSlots"),
                   page.filter({
                       abs($0.0.timeIntervalSince(asset.creationDate)) <= 180
                   }).count >= max(
                       2, context.configuration.maximumFramesPerSceneGroup
                   ) {
                    outcome.refusedSameMoment += 1
                    continue
                }
                if (shippedVectorsByDay[dayKey(asset)] ?? []).contains(where: { entry in
                       abs(entry.time.timeIntervalSince(asset.creationDate)) <= lookalikeWindow
                           && (ReplayMath.vectorDistance(vector, entry.vector) ?? .infinity)
                               < lookalikeBar
                   }) {
                    outcome.refusedLookalike += 1
                    continue
                }
                // A frame is not missing content when the feed already shows that shot, on
                // this page or any other. No other question costs as much, so it is last.
                if up.shows(asset.stableID) {
                    outcome.refusedSameMoment += 1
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
            // Chronology orders the page, but the cover is not this pass's decision: an
            // absorbed frame that happens to be earliest must not take it.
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
            // A post that gained a frame has a stale count, endpoints, clip tally and
            // people count.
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
        /// Groups that shipped their complete partition; nothing to do.
        var whole = 0
        /// Groups whose survivors were handed back to the parent telling.
        var resolvedToParent = 0
        /// Kind posts the resolve moved out of the feed.
        var kindsWithdrawn = 0
        /// Prepared indices of those posts, for the rejection ledger.
        var withdrawnIndices: [Int] = []
        /// Parent tellings this pass put into the feed, so the caller can put
        /// them past the publication verdict they arrived too late for.
        var insertedIndices: [Int] = []
        /// Frames the parent telling carried in their place.
        var parentFrames = 0
        /// Resolves cancelled because the parent had nothing left to say once
        /// the frames the feed shows elsewhere were taken out of it. The half
        /// stands: a partial partition is a smaller defect than a memory.
        var cancelledForCoverage = 0
        /// Groups resolved to a parent that is not in this pass at all,
        /// because it is already standing in the retained queue. The halves
        /// are withdrawn and nothing is inserted: the telling the reader
        /// keeps is the one they already have.
        var parentRetained = 0
        /// Groups with no parent anywhere — generation never minted one (the
        /// contract was off when the candidates were built) or it was refused
        /// on the way here — and which are therefore left alone.
        var parentUnminted = 0
    }

    /// Whole or parent: per partition group the feed ships either the complete
    /// partition or the parent telling.
    ///
    /// The selection hold (`heldBehindItsKinds`) stops a parent taking a slot while
    /// a kind still can. It cannot see kinds that won slots and were later
    /// dropped, folded or merged away, which would leave half a partition. So this
    /// runs after everything that can delete or re-cut a post. A group missing a
    /// kind gives the earliest survivor's slot to its parent: a move, not a delete.
    ///
    /// The parent is trimmed to frames the feed does not show elsewhere. If it
    /// cannot stand after that, the resolve is cancelled and the half stays.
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
            // A kind holding a sibling's frame is a half too, whatever the count says.
            // The movers all guard the boundary; this checks the invariant.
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
            // The parent may already be in the feed where this pass cannot insert it: in
            // this selection, or in the retained queue, whose posts were taken out of the
            // candidates (`retainedParentGroups`). Either way the occasion is told, so
            // the halves are withdrawn and nothing is inserted.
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
            // What the rest of the feed shows, so the parent carries no frame another
            // post has.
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

    /// The posts that may take in a frame of their day. A collection says what it is
    /// about, so it takes only pictures of that. An occasion told in chapters was
    /// divided by the clock, so a frame joins the chapter it was taken closest to or
    /// none: otherwise one sitting stands in two posts.
    static func tellings(
        _ hosts: [Int],
        open stray: AssetRecord,
        prepared: [PreparedPost],
        assetsByID: [String: AssetRecord],
        assetSubjectKeys: [String: String],
        signals: [String: VisionSignals]
    ) -> [Int] {
        let about = hosts.filter {
            RecurringSubjectBudget.mayJoin(
                stray.stableID,
                clusterID: prepared[$0].spec.provenance.clusterID,
                assetSubjectKeys: assetSubjectKeys,
                signals: signals
            )
        }
        guard about.count > 1 else { return about }
        var nearest: [String: TimeInterval] = [:]
        let told = about.map { index -> (occasion: String, away: TimeInterval) in
            let spec = prepared[index].spec
            let away = spec.orderedAssetIDs.compactMap { assetsByID[$0] }
                .map { abs($0.creationDate.timeIntervalSince(stray.creationDate)) }
                .min() ?? .infinity
            let occasion = RankingPolicy.occasionHistoryKey(spec.provenance.clusterID)
            nearest[occasion] = min(away, nearest[occasion] ?? .infinity)
            return (occasion, away)
        }
        return zip(about, told).filter { $1.away <= nearest[$1.occasion] ?? .infinity }
            .map(\.0)
    }

    /// Rescues frames of an occasion the feed tells nowhere.
    ///
    /// `absorbStrandedFrames` gives a frame to the post that tells its cluster.
    /// If the only telling was refused, merged or folded away, the frame has no
    /// vehicle. So an available frame that is not a near-duplicate of a shipped one
    /// (the `spentByLookalike` predicate, window and bar) joins a post the feed
    /// already carries for its day.
    ///
    /// The host is always an aggregate. `M2Pipeline` rebuilds a retained post that
    /// holds a frame outside its cluster's selectable set, and a month bag or
    /// quarter residue is already outside that check, so growing one costs no
    /// stability.
    ///
    /// Only frames some prepared candidate built a page from are offered, and the
    /// guards of the pass above all apply.
    private static func absorbAcrossOccasions(
        selected: [Int],
        prepared: inout [PreparedPost],
        assetsByID: [String: AssetRecord],
        clustersByID: [String: ClusterCandidate],
        partitions: KindPartitionLedger,
        assetSubjectKeys: [String: String],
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
            ) + (context.prints.contains(asset.stableID) ? SavingSession.mark : "")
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

        /// `spentByLookalike`, inverted: whether the feed does not yet show this
        /// moment or this shot.
        func unspent(_ asset: AssetRecord, _ vector: [Double]) -> Bool {
            !(shippedVectorsByDay[dayKey(asset)] ?? []).contains { entry in
                abs(entry.time.timeIntervalSince(asset.creationDate)) <= lookalikeWindow
                    && (ReplayMath.vectorDistance(vector, entry.vector) ?? .infinity)
                        < lookalikeBar
            } && !up.shows(asset.stableID)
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

        // The aggregate hosts, by the days each already carries (see the stability
        // note above).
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
            // Checked per frame: an earlier absorption may have put this moment up.
            guard unspent(stray, vector) else {
                outcome.refusedLookalike += 1
                continue
            }
            let day = dayKey(stray)
            // A kind is an eligible host, since its synthetic cluster is absent from
            // `clustersByID` like an aggregate's, but it may not take a sibling's frame.
            let hosts = tellings(
                (hostsByDay[day] ?? []).filter {
                    !partitions.crossesAKindBoundary(
                        assetID: stray.stableID, host: $0, prepared: prepared
                    )
                },
                open: stray, prepared: prepared, assetsByID: assetsByID,
                assetSubjectKeys: assetSubjectKeys, signals: context.signals
            )
            for index in hosts {
                let ceiling = archetypeFrameCeiling(
                    prepared[index].spec.archetype,
                    configuration: context.configuration
                )
                var members = prepared[index].spec.orderedAssetIDs
                guard members.count < ceiling else {
                    outcome.refusedCeiling += 1
                    continue
                }
                // The video cap holds here too.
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
                // The sitting-is-full guard, as in absorption above.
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
                // The cover is not this pass's decision, as above.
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

    /// Tells a month once and fully instead of several times thinly.
    ///
    /// The back of a feed tends to fill with small posts that cannot make a page.
    /// Their frames are memories nothing else shows, so the tail is not cut, only
    /// repackaged. It runs after the greedy loop and neither refuses a post nor
    /// mints one: every frame that shipped still ships.
    ///
    /// A post that never puts two frames on one page cannot be drawn as a page.
    /// Within a run of three or more of those (the same length as the
    /// hero-adjacency wall; isolated singles are punctuation), a month holding two
    /// or more that together make a page is told once.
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
        var droppedIndices: [Int] = []
        /// Surviving posts that swallowed a foreign cluster's frames and must
        /// be renamed, after stranded absorption and never before.
        var renamedIndices: [Int] = []
        /// Over-budget subject opens fixed for free, by turning the post
        /// around onto a frame that is not the subject.
        var reopened = 0
        /// Aggregate posts (subject catalogues, month bags, quarter residue)
        /// refused the right to claim an occasion, because their frames span
        /// more calendar than any one occasion does.
        var aggregatesWithoutClaims = 0
        /// Folds refused because the target shared neither the dropped post's
        /// occasion nor its subject — a burial, whatever the coverage says.
        var cancelledForBurial = 0
    }

    /// The budget wall: the feed owes a narrative key slots in proportion to its
    /// novelty, not to how much of it was captured. Spacing cannot hide a surplus
    /// that needs more slots than the feed has. The keys differ only in timescale
    /// (occasions, recurring subjects), so there are two detectors and one fold.
    ///
    /// A drop is a move, never a delete, because dropped tellings often hold the
    /// last shipped copy of a memory:
    ///
    /// 1. every frame of a dropped telling that nothing surviving shows is
    ///    force-folded into the telling that beat it;
    /// 2. then its best distinct frames fill up to the fold ceiling, under the
    ///    absorption clock and dupe rules;
    /// 3. if a frame that must move cannot be placed, the drop is cancelled.
    ///
    /// Fold targets resolve through drop chains, since a telling kept by one
    /// detector may be dropped by the other. Runs after the month merge, which
    /// deletes posts, and before stranded absorption, which re-fills survivors.
    private static func budgetWall(
        selected: inout [Int],
        prepared: inout [PreparedPost],
        assetsByID: [String: AssetRecord],
        subjectStamps: [String: SubjectStamp],
        assetSubjectKeys: [String: String],
        partitions: KindPartitionLedger,
        pageLaw: PageLaw,
        context: RankingContext
    ) -> BudgetWallOutcome {
        var outcome = BudgetWallOutcome()
        guard !RuleSwitches.isDisabled("rank.budgetWall") else { return outcome }
        let wallTrace = ProcessInfo.processInfo.environment["REPLAY_TRACE_WALL"] != nil
        /// Which detector asked for each drop, for the trace.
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
            ) + (context.prints.contains(asset.stableID) ? SavingSession.mark : "")
        }
        /// Two phones in two towns have a day each.
        func days(_ position: Int) -> Set<String> {
            let spec = prepared[selected[position]].spec
            return Set(spec.orderedAssetIDs.compactMap { assetsByID[$0] }.map {
                dayKey($0) + context.phone(of: spec)
            })
        }
        func anchor(_ position: Int) -> Date {
            prepared[selected[position]].spec.orderedAssetIDs
                .compactMap { assetsByID[$0]?.creationDate }
                .min() ?? .distantPast
        }

        /// How much of an occasion a telling shows, the tie-break for which telling
        /// survives: distinct minutes first, then label variety and people, less a
        /// penalty for opening on the recurring subject.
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

        /// A partition counts as one telling here. Cutting a chapter into kinds lowers
        /// each candidate's richness without changing what the occasion holds, so
        /// without this the kinds lose their own occasion to some other lens's post of
        /// that day. Their combined richness is what is weighed.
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

        /// Whether this post may claim the occasions its frames were shot at.
        ///
        /// The lens is not enough: a subject catalogue, a merged month bag and a
        /// quarter residue bucket have `eventIDs` re-derived from their frames at
        /// generation, which can give one catalogue many occasions. In the union-find
        /// that welds unrelated occasions into one component and folds across them. So
        /// anything spanning more than `occasionClaimSpanDays` is an aggregate: it
        /// still competes for slots and can be folded into, but joins nothing.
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
            // Only lenses that read as a telling of a day claim an occasion.
            guard claimsOccasion(position) else { continue }
            let spec = prepared[selected[position]].spec
            for eventID in spec.provenance.eventIDs ?? [] {
                byEvent[eventID, default: []].append(position)
            }
        }
        // And by capture day, for posts that live on one day: the event graph splits
        // an afternoon when the camera goes quiet. Multi-day posts are held out so a
        // compilation does not chain unrelated days.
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
        // Coverage says a frame landed, not that it landed somewhere sensible. A fold
        // is honest only if the posts share a capture day or event, or the target is
        // the subject's own catalogue and the loser is a majority picture of that
        // subject. A shared label alone is not enough; only a catalogue says in its
        // headline that it holds a subject across occasions. Anything else cancels
        // the drop, which only lengthens the feed.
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
        /// An afternoon of scanning is no day.
        func isOfPrints(_ position: Int) -> Bool {
            context.isOfPrints(prepared[selected[position]].spec)
        }
        func foldIsHonest(_ source: Int, _ target: Int) -> Bool {
            guard isOfPrints(source) == isOfPrints(target) else { return false }
            // A fold may move tellings, never kinds: moving one kind's frames into a
            // neighbour leaves its sibling as half a partition. A kind ships whole or the
            // group resolves through `resolveKindPartitions`.
            if !RuleSwitches.isDisabled("rank.foldKeepsKinds"),
               RankingPolicy.isKindTelling(
                   prepared[selected[source]].spec.provenance.clusterID
               ) || RankingPolicy.isKindTelling(
                   prepared[selected[source]].candidate.clusterID
               ) {
                return false
            }
            // A fold's frames must be drawn to exist. A hero draws one frame and a
            // then-and-now pair is full at two, so folding into them puts frames on no
            // page (`rank.foldFindsRoom`).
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
        /// A catalogue's era, read off its cluster id (`subject:dog:2023M01` begins
        /// 2023-01 and runs twelve months). A source folds in only when all its capture
        /// days fall inside it. An unparseable id is not restricted.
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
        /// Every honest target for this loser, nearest first: most shared days, then
        /// richest. Empty when every candidate would be a burial.
        ///
        /// A list because the richest telling of an occasion tends to be at its
        /// archetype's frame ceiling while smaller siblings have room, so the fold
        /// tries each in turn (`rank.foldFindsRoom`). A loser whose frames fit nowhere
        /// honest still stays.
        func honestTargets(_ position: Int, among pool: [Int]) -> [Int] {
            let own = daysByPosition[position] ?? []
            // A sort is not stable, so the position in `pool` is part of the key: the
            // first of equals wins.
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
            func consider(_ position: Int) {
                let own = days(position)
                if kept.isEmpty {
                    kept.append(position)
                    keptDays.formUnion(own)
                    return
                }
                // A multi-day trip may keep chapters only if they show different days.
                // Except seam chapters of one occasion (`:story-` siblings), which earned
                // their same-day separation when they were cut: a real pause, a scene change,
                // no lookalike across the seam. Folding them together would undo the split.
                let conflictsOnlyWithSiblings = !own.isDisjoint(with: keptDays)
                    && kept.allSatisfy { keptPosition in
                        days(keptPosition).isDisjoint(with: own)
                            || RankingPolicy.areStorySiblings(
                                prepared[selected[position]].spec.provenance.clusterID,
                                prepared[selected[keptPosition]].spec.provenance.clusterID
                            )
                    }
                // A kind whose partition is already kept comes with it: half a partition is
                // not a telling, and the cap counts tellings.
                let ridesWithItsPartition = groupOfPosition[position].map { group in
                    kept.contains { groupOfPosition[$0] == group }
                } ?? false
                if kept.count < (isOfPrints(position) ? max(tellingCap, 8) : tellingCap)
                    || ridesWithItsPartition,
                   own.isDisjoint(with: keptDays) || conflictsOnlyWithSiblings
                       || ridesWithItsPartition {
                    kept.append(position)
                    keptDays.formUnion(own)
                }
            }
            for position in ranked { consider(position) }
            let keptSet = Set(kept)
            for position in component where !keptSet.contains(position) {
                // Fold into the survivor that shares the most days with the loser, which
                // already describes this material. Being in one connected component is not
                // being one occasion (A shares an event with B, B a day with C), so the
                // target must be a survivor that meets the loser; if none does, the post
                // stays.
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

        // ---- detector 2a: the subject the reader sees, by opener embeddings
        //
        // The budget stamps ask whether a post is about the subject, from labels,
        // because their answer removes a post. The scroll shows one picture per slot,
        // and far more slots can open on one subject than the labels report.
        //
        // So openers are clustered by embedding (single link at 0.65); a cluster of at
        // least five posts over three months seeds a centroid, and an opener within
        // 0.87 of it is a subject open. No subject is named. The first remedy costs
        // nothing: re-open the post on its most different frame.
        var reopened = 0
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
            // A picture whose long print is not on disk has its short one.
            guard let width = vectors.map(\.count).min(), width >= 16 else { continue }
            var centroid = [Double](repeating: 0, count: width)
            for vector in vectors {
                let vector = FeaturePrint.fitted(vector, to: width)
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
            // Keep one per year, best-ranked: the subject through the years.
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
            for position in positions where !kept.contains(position) {
                let index = selected[position]
                let ids = prepared[index].spec.orderedAssetIDs
                guard ids.count > 1 else {
                    continue
                }
                // The whole first page has to leave the subject, not just the cover. The page
                // is the one the reader swipes (`PageLaw`).
                let pageSize = max(
                    1, pageLaw.arrivingPage(of: prepared[index].spec).count
                )
                guard ids.count > pageSize else {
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
                    // Every frame is the subject, so another cover would misrepresent the post.
                    continue
                }
                let frontSet = Set(front)
                prepared[index].spec.orderedAssetIDs =
                    front + ids.filter { !frontSet.contains($0) }
                reopened += 1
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
                // Regular opens: one per year, best-ranked first. `selected` is in rank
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
                // Catalogues: eras, spread across the whole span rather than the first N.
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
                    // Overflow folds into the catalogue nearest in time. Crossing occasions is
                    // intended here, so the honesty test passes on the shared subject; it still
                    // refuses a target that is neither the subject nor the occasion.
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
            assetSubjectKeys: assetSubjectKeys,
            dayKey: dayKey,
            partitions: partitions,
            outcome: outcome,
            context: context
        )
        return outcome
    }

    /// The fold. Every post the wall drops hands its frames to the post that beat
    /// it, and a frame that cannot be handed over cancels its drop.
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
        assetSubjectKeys: [String: String],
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

        /// What the feed still shows, as day to vectors. "Same day and closer than
        /// 0.30" is the dedupe scale and is high in precision, which is the side that
        /// matters: a false "covered" loses a memory, a false "uncovered" only folds a
        /// frame that did not need to move.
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
            guard let asset = assetsByID[id],
                  let vector = context.signals[id]?.featureVector,
                  vector.count >= 16 else { return true }
            // Whether the shot itself is up costs more, so it is asked last.
            return (survivingByDay[dayKey(asset)] ?? []).contains {
                (ReplayMath.vectorDistance(vector, $0) ?? .infinity) < coverageBar
            } || surviving.shows(id)
        }

        /// A fold target may itself have been dropped by the subject pass, so follow
        /// the chain.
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
            /// Clips this post holds. `maximumVideosPerPost` applies to the post, so a
            /// fold has to respect it too; each video is its own page.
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
            // `forced` exists for a frame nothing else in the feed shows, but it does not
            // lift `maximumVideosPerPost`: one more clip of the same scene is not a lost
            // memory.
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
                // The sitting-is-full guard, as in absorption: varied pixels, one beat of the
                // clock.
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

        // Deterministic order. Cancellations only ever add to the feed, so a later
        // drop judged against the smaller survivor set can over-fold but never
        // under-fold.
        /// The invariant again, on the resolved target: a drop chain can re-aim a fold
        /// at a post the detector never looked at.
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
            // The other honest survivors, in the wall's order (see `honestTargets`). Only
            // a lack of room sends a fold on to them; burial and the kind boundary are
            // verdicts on a pair, and room is a fact about the target alone.
            let alternates = (foldAlternates[position] ?? [])
                .compactMap { resolve($0) }
                .filter { $0 != proposed }
            guard honest(position, target) else {
                // The chain ended somewhere this post does not belong. Keeping it costs a
                // slot; folding it costs the story.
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
            // Kind siblings are move-atomic: a frame that would cross a kind boundary
            // cannot move, and a fold whose frames cannot all move does not happen.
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
                continue
            }
            /// One attempt at one target: the sitting allowance measured against its page,
            /// then every remaining frame forced onto it. Nil when a frame has nowhere to
            /// go. Nothing is committed here.
            func attempt(
                _ host: Int
            ) -> (state: PageState, moved: [AssetRecord], placedAll: Bool) {
            var mustMove = uncovered
            var candidateState = state(for: host)
            // A dropped burst post is uncovered in full, since the 0.30 test reads varied
            // poses as distinct, so a forced fold could move a whole sitting onto a page
            // that already shows it. The allowance is the scene cap minus what the page
            // holds of that sitting; the rest are the same beat of the clock.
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
                    // Which frames of the sitting travel. Aliveness sorts ahead of the aesthetic
                    // score, which cannot see it: a clip with faces and sound travels before a
                    // merely well-exposed frame. The allowance is unchanged, so this decides
                    // which frames survive, not how many. Behind `rank.aliveClipsWinSeats`.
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
            return (candidateState, mustMove, placed == mustMove.count)
            }
            // The winner first, then every other honest survivor. The loser keeps its
            // post only when no honest telling of its occasion has room.
            var taken: (state: PageState, moved: [AssetRecord])?
            for host in [target] + alternates {
                let tried = attempt(host)
                guard tried.placedAll else { continue }
                taken = (tried.state, tried.moved)
                target = host
                foldTarget[position] = host
                break
            }
            guard let taken else {
                // A frame in this post has nowhere to go, so keep the post.
                dropped.remove(position)
                outcome.cancelledForCoverage += 1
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
                && RecurringSubjectBudget.mayJoin(
                    asset.stableID,
                    clusterID: prepared[selected[target]].spec.provenance.clusterID,
                    assetSubjectKeys: assetSubjectKeys,
                    signals: context.signals
                )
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
            // A clip with no trim is not counted as video by `PostLayout.available` and
            // could be tiled into a mosaic built for stills.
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
            // A dump carries no video, so a fold that brings a clip in makes the post a
            // carousel. A month bag is the exception: it is a dump by definition and
            // stays one. `PostLayout.available` already refuses a mosaic for any video,
            // and the filter above ensures every clip has a trim and is counted.
            if prepared[index].spec.archetype == .photoDump,
               assets.contains(where: { $0.mediaType == .video }),
               RuleSwitches.isDisabled("rank.monthBagHonesty")
                || !prepared[index].spec.provenance.clusterID.contains(":merged") {
                prepared[index].spec.archetype = .montage
            }
            if foreignCluster {
                // The post is no longer purely a telling of its own cluster and must get a new
                // cluster id, or `M2Pipeline` drops the retained post on the next incremental
                // pass. But not yet: `absorbStrandedFrames` runs next and refuses a post whose
                // provenance cluster differs from its candidate's. The caller renames after
                // absorption.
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

    /// The subject clause's distance, measured off this library. Nil when the
    /// library cannot say, and the constant stands.
    static func measuredAttachBar(context: RankingContext) -> Double? {
        guard !RuleSwitches.isDisabled("rank.coherenceBarFromRoll") else { return nil }
        let rarity = context.configuration.coherenceAttachRarity
        guard rarity > 0 else { return nil }
        let frames = libraryFrames(context: context)
        // Two screens of one app are nearly one picture. In a library full of them one
        // pair in a hundred is two of those, and measured off them no two photographs
        // are alike any more. So the photographs are asked by themselves as well.
        return [frames.all, frames.photographs].compactMap {
            PostCoherence.attachDistanceBar(
                frames: $0, rarity: rarity,
                replacing: context.configuration.coherenceAttachDistance
            )
        }.max()
    }

    /// Every scored frame in the library, as the relation reads them. Not just the
    /// feed's: sampling from the ranker's posts would let the feed's shape set the
    /// bars that decide the feed's shape. And those of them that are no screenshots.
    static func libraryFrames(
        context: RankingContext
    ) -> (all: [PostCoherence.Frame], photographs: [PostCoherence.Frame]) {
        var frames: [PostCoherence.Frame] = []
        frames.reserveCapacity(context.signals.count)
        var photographs: [PostCoherence.Frame] = []
        for asset in context.assets {
            // Not opened up: a few of them are compared, and all of them at once would
            // be half a gigabyte in a library of a hundred thousand.
            guard let look = context.signals[asset.stableID]?.look, !look.isEmpty
            else { continue }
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
                    look: look,
                    eventKey: context.eventOfAsset[asset.stableID] ?? ""
                )
            )
            if !asset.isScreenshot { photographs.append(frames[frames.count - 1]) }
        }
        return (frames, photographs)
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
        // The most pictures a page holds.
        let pageFloor = PageShape.lead.count
        // A telling may not outgrow the dump ceiling, so a large month is chunked into
        // several tellings. Never truncated: that would lose frames.
        let ceiling = max(pageFloor, context.configuration.photoDumpMaximumFrames)

        // The opening is a designed sequence, and this pass runs after selection with
        // no view of that design, so it does not merge inside it.
        let opening = RuleSwitches.isDisabled("rank.monthBagHonesty")
            ? 0
            : min(selected.count, max(0, context.configuration.openingCount))
        let tooSmallForAPage = selected.enumerated().map { position, index in
            guard position >= opening else { return false }
            // A kind is never bagged: a bag is for frames attached to nothing, and a kind
            // is a member of a partition. A thin kind that cannot stand makes its
            // occasion resolve back to the whole telling.
            guard !partitions.isKindTelling(at: index, prepared: prepared)
            else { return false }
            // "Too small for a page" is asked of the page plan: a post that ever puts two
            // frames on one page is a page, whatever its count. The count still bounds it
            // at the library's own density (`rollFramesPerPage`), so a long carousel of
            // mixed orientations is not swept in.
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
                        ) + (context.isOfPrints(prepared[selected[inRun]].spec)
                            ? SavingSession.mark : ""),
                        default: []
                    ].append(inRun)
                }
            }
            position = end
        }
        var absorbedPositions: Set<Int> = []
        for (month, monthPositions) in thinByMonth.sorted(by: { $0.key < $1.key }) {
            guard monthPositions.count >= 2 else { continue }
            // A bag may only bind on more than the calendar. Posts that share a month and
            // nothing else (no place, subject or look) would be a curator's headline over
            // unrelated frames. So the month is only the outer partition: a bag forms on
            // the tightest key its members share, and a post that shares nothing stays
            // the thin post it was.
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

    /// The bag's membership rule, tightest key first. Within a month, the keys are
    /// asked in order of how much they claim:
    ///
    ///  1. the same place cell;
    ///  2. the same discovered subject (`RecurringSubjectBudget`);
    ///  3. the same look, at the attach bar `PostCoherence` uses, as connected
    ///     components.
    ///
    /// A position that binds at one rung leaves with that group; the rest fall
    /// through. What matches nothing stays the thin post it was.
    ///
    /// Groups come back in a deterministic order (rung, then first position) with
    /// members in selection order, because the first becomes the bag's base.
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
        // Rung 1: the place cell most of a post was shot in. A post with no readable
        // coordinate does not bind here.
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
        // Rung 2: the subject most of the post shows.
        func subjectKey(_ position: Int) -> String? {
            let post = prepared[selected[position]]
            let subject = RecurringSubjectBudget.majorityKey(
                clusterID: post.spec.provenance.clusterID,
                assetIDs: post.spec.orderedAssetIDs,
                signals: context.signals
            )
            return isLooseEnd(position, about: subject) ? subject : nil
        }
        func isLooseEnd(_ position: Int, about subject: String? = nil) -> Bool {
            isBaggedBySight(
                pictures: Set(prepared[selected[position]].spec.orderedAssetIDs).count,
                subject: subject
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
        // Rung 3: the look. Two posts link when their closest frames are that alike;
        // an average over a post's frames would measure nothing anybody sees.
        remaining.removeAll { !isLooseEnd($0) }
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

    /// Whether what a post shows may bind it to another day, when no place does.
    ///
    /// One picture is a loose end. Two already tell a day, and two days are two things,
    /// however alike the light and the table in them. Only a pet is the same one
    /// everywhere.
    static func isBaggedBySight(pictures: Int, subject: String?) -> Bool {
        pictures < 2 || subject.flatMap(RecurringSubjectBudget.pet) != nil
    }

    /// Fold `otherPositions`' media into the post at `basePosition` and rewrite
    /// the caption for what it now holds. The base is the group's best-ranked
    /// member, so the merged telling keeps a real candidate's identity, provenance
    /// and slot.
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

        // Always a dump: `photoDump` is the only archetype that reaches
        // `PostLayout.mosaic`, and `PostLayout.available` itself refuses a mosaic for
        // video or for a frame set that will not tile. A bag that cannot tile is a
        // `photoDump` carousel, never a montage.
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

        // The merge can be refused. A refused chunk stays the thin singles it was,
        // which costs shape economy rather than coverage.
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
        // The merge grows the frame set, so tiling agreement computed at generation no
        // longer describes it.
        prepared[baseIndex].spec.tileDimensionsAgree = PostLayout.framesTile(
            dimensions: assets.map { ($0.pixelWidth, $0.pixelHeight) }
        )
        prepared[baseIndex].spec.cropRects = cropRects.filter { assetIDs.contains($0.key) }
        prepared[baseIndex].spec.videoTrims = videoTrims.filter { assetIDs.contains($0.key) }
        prepared[baseIndex].spec.provenance.eventIDs = events.isEmpty
            ? prepared[baseIndex].spec.provenance.eventIDs
            : events.sorted()
        // The post is no longer a telling of the base's cluster: `M2Pipeline` drops a
        // retained post whose frames are not all in its provenance cluster, so keeping
        // the id would rebuild it on every incremental pass. A month telling is named
        // after its month, like the `month:<key>:footnotes` buckets.
        prepared[baseIndex].spec.provenance.clusterID = "month:\(month):merged"
        // The lens changes too: instruments read it. `.season` is the lens that means
        // a stretch of time rather than an occasion, and
        // `RankingPolicy.formLedgerLenses` includes it.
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
    /// Like `refreshCaptionAfterTrim`, most of it is derived from the member list.
    /// A merge also invalidates the facts that belong to one occasion (weekday,
    /// holiday, venue), so they are dropped. Subject words survive only if they
    /// still cover generation's 40% of frames; this can drop a claim, never add
    /// one.
    private static func refreshCaptionAfterMerge(
        _ prepared: inout PreparedPost,
        contributors: [CaptionInputs],
        assetsByID: [String: AssetRecord],
        context: RankingContext
    ) {
        let members = prepared.spec.orderedAssetIDs.compactMap { assetsByID[$0] }
        // Sorted by date, not the running order: `orderedAssetIDs` is the order the
        // page draws in and the hero leads, so reading `members.first` as the start
        // can give a backwards span. `leadFaceCount` below does read `members.first`,
        // because it is about the frame the page opens on.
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

        // The same last-resort time zone as `refreshCaptionAfterTrim`, so that a
        // zoneless member's clock does not fall to the device zone.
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
        CaptionOccasionFacts.renewWitness(&inputs, from: members, signals: context.signals)
        CaptionOccasionFacts.restate(&inputs)
        if TimePlaceCaption.localDays(inputs) > 1 { inputs.venueName = nil }
        // A place survives only if every contributor already claimed it: one
        // geotagged member does not put the whole month there.
        let places = Set(contributors.map { $0.placeName ?? "" })
        inputs.placeName = places.count == 1 ? contributors[0].placeName : nil
        inputs.placeWasRead = inputs.placeName != nil
            && contributors.allSatisfy(\.placeWasRead)
        // Ask `PlaceIdentity` again about every frame the post now holds. It makes no
        // claim when the frames disagree, so this both drops a stale place and keeps
        // a real one.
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
        // With a gazetteer the merged frames name their own place: two afternoons in
        // one city are still in that city, whatever venues they printed before.
        context.placeNamer?.rename(&inputs, for: members)

        restamp(&prepared, from: inputs)
    }

    /// Derives every occasion fact on a lifted part from the part's own frames.
    ///
    /// A part is a strict subset of a bag that was not one thing, so the bag's
    /// facts may describe frames the part does not hold; inherited, a photograph
    /// could be headlined with a holiday it was not taken on.
    /// `refreshCaptionAfterMerge` redoes the arithmetic and labels but takes the
    /// rest from its contributors, and a part's only contributor is the bag.
    ///
    /// Facts that are a function of the frames are derived again, not just
    /// cleared. The place name is only dropped here: the merge refresh that every
    /// caller runs next asks `PlaceNamer` about the part's own frames.
    private static func rederiveOccasionFactsForPart(
        _ inputs: inout CaptionInputs,
        frames: [AssetRecord],
        context: RankingContext
    ) {
        guard !frames.isEmpty else { return }
        // By date, not delivered order: the lead frame is the hero, not necessarily
        // the earliest, and the part's day is read off the calendar.
        let sorted = frames.sorted {
            $0.creationDate == $1.creationDate
                ? $0.stableID < $1.stableID
                : $0.creationDate < $1.creationDate
        }
        guard let earliest = sorted.first, let latest = sorted.last else { return }
        let anchorZone = ReplayMath.timeZone(
            for: earliest, fallback: context.deviceTimeZone
        )
        // The season of the part's own anchor day; the cluster's may span a quarter.
        inputs.season = ReplayMath.season(
            for: earliest.creationDate,
            timeZone: anchorZone,
            latitude: earliest.coordinate?.latitude
        ).0
        // A venue is a claim the part cannot inherit.
        inputs.venueName = nil
        // What the part's own frames print. `RecognizedTextGate` is a claim about a
        // post (several independent reads agreeing), so it is asked again of the
        // frames the part ships. A pin set on the cluster cannot be derived again and
        // is left alone; `placeWasRead` tells the two apart.
        let reading = RecognizedTextGate.read(
            frames: sorted.map { asset in
                RecognizedTextGate.Frame(
                    lines: context.signals[asset.stableID]?.recognizedText ?? [],
                    mayBeSpokenAbout: SavedContentProvenance.mayDescribe(asset)
                )
            }
        )
        if inputs.placeWasRead {
            inputs.placeName = reading.placeName
            inputs.placeWasRead = reading.placeName != nil
        } else {
            // A resolver place is a fact about the bag's geotagged members, and the
            // part's frames are the ones that attached to nothing there.
            inputs.placeName = nil
        }
        // The place relation, ordinal and homecoming were resolved from the bag's
        // frames and anchor day, which the part may not share, so resolve them again.
        // `subjectDayCount` below stays nil because `labelDayCounts` is not reachable
        // from here; the library's places are.
        inputs.apply(
            placeFacts: context.placeIdentity.facts(
                for: sorted, deviceTimeZone: context.deviceTimeZone
            )
        )
        // The burst shape over the part's own instants. An inherited
        // `tightestBurstCount` can exceed the part's frame count and caption a single
        // photograph as a burst.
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
        // The subject word's rarity is a fact about a label that the merge refresh
        // may filter out, and `labelDayCounts` lives on the generation context, so
        // the part does not claim it.
        inputs.subjectDayCount = nil
        // The merge refresh re-derives these from the delivered order, so also set
        // them from the chronological endpoints: a span must never run backwards.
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
        /// Pages of loose ends that were about more than one thing, and the frames that
        /// did not belong. See `looseEndThings`.
        var mixedPages = 0
        var strangersPosted = 0
        var strangersGone = 0
        /// Parts the publication verdict would have declined, judged at the mint and
        /// not lifted.
        var refusedAtMint = 0
        /// Which arm of the verdict decided, and how often. The exit publishes the
        /// same tally, so the two show whether mint and exit agree.
        var mintArms = PostVerdict.ArmTally()
        var mintedIndices: [Int] = []
        /// What was taken out of a post of one thing, and which. See `giveBack`.
        var taken: [(ids: [String], from: Int)] = []
    }

    /// Splits posts that are unions of unrelated frames.
    ///
    /// A post's cohesion score cannot be trusted for this: an unjudged cluster
    /// defaults to perfect, the score is a mean over survivors, and a merged bag
    /// takes the minimum over its contributors, never over its own frames. So this
    /// applies `PostCoherence` to each post's final frame set, after the merge,
    /// absorption and folds.
    ///
    /// Stripping the residue would lose coverage, so:
    ///
    /// * the largest component keeps the post, its slot and its identity;
    /// * every other component of at least `coherenceMinimumPartFrames` becomes
    ///   its own post, `<cluster>:part-<k>`, placed beside the anchor;
    /// * a frame attached to nothing generally stays with the anchor. The
    ///   lone-stranger and loose-ends arms below are the exceptions.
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
        // The opening is a designed sequence: a pass that runs after selection may add
        // to the feed but not insert inside its head.
        let opening = min(selected.count, max(0, context.configuration.openingCount))
        let trace = ProcessInfo.processInfo.environment["REPLAY_TRACE_COHERENCE"] != nil

        // The mint's judge, built once and only if a part is lifted. See
        // `PostVerdict.Context`.
        var builtVerdictContext: PostVerdict.Context?
        func mintVerdictContext() -> PostVerdict.Context {
            if let builtVerdictContext { return builtVerdictContext }
            let built = PostVerdict.Context(
                signals: context.measured,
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

        /// A telling the beat machinery already cut (`subSceneChapters` and the beat
        /// budget) has had the occasion question answered on the same clock. Handing
        /// the occasion key to the coherence relation as well would split one day's
        /// chapters into further tellings. So the key travels only for posts that
        /// were not cut into beats.
        func frame(_ asset: AssetRecord, occasionAware: Bool) -> PostCoherence.Frame {
            PostCoherence.Frame(
                dayKey: dayKey(asset),
                date: asset.creationDate,
                vector: context.signals[asset.stableID]?.featureVector ?? [],
                eventKey: occasionAware
                    ? (context.eventOfAsset[asset.stableID] ?? "")
                    : "",
                place: asset.coordinate
            )
        }
        func frame(_ asset: AssetRecord) -> PostCoherence.Frame {
            frame(asset, occasionAware: false)
        }

        /// Somebody holding the pet up to the camera looks like none of the evenings on
        /// the sofa. In the pet's own collection that is no reason to go, and it may be
        /// the best picture there is of the two.
        func isGoodOfThePet(_ id: String, in index: Int) -> Bool {
            guard (context.worthByID[id] ?? 0) >= loneLeftoverBar,
                  let pet = assetSubjectKeys[id].flatMap(RecurringSubjectBudget.pet)
            else { return false }
            return prepared[index].spec.provenance.clusterID.contains("subject:\(pet)")
        }

        /// The photographs of every post somebody hid or loved, by the id they know it under.
        let choices = context.feedState.readerChoices
        let chosen = Dictionary(
            (choices.loved.map(\.post) + choices.hidden.map(\.post))
                .map { ($0.id, Set($0.orderedAssetIDs)) },
            uniquingKeysWith: { $0.union($1) }
        )
        var builtDesk: EditorDesk?
        /// What a page of loose ends about several things is split into: the parts that
        /// may stand alone and the frames that may not. What a month merge gathered had
        /// posts of its own before, and has them again. Nil for any other post, which
        /// goes on to the relation below.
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
                if !loneClip, best >= loneLeftoverBar || cluster.contains(":merged") {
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
            // Two frames can already be a union of strangers (one from each of two
            // countries), so the floor is two, although nothing that small yields a part
            // of its own; the lone-stranger arm below is the remedy for it.
            guard ids.count >= 2 else {
                position += 1
                continue
            }
            // For `thenAndNow` and a two-frame `seasonRecap` the distance between the
            // frames is the post, so the relation is right about them and must not be
            // applied. From three frames on they are examined like any other.
            if ids.count < minimumPart + 1,
               prepared[index].spec.archetype == .thenAndNow
                || prepared[index].spec.archetype == .seasonRecap {
                position += 1
                continue
            }
            // A merged month telling is gathered on purpose from posts too small to be a
            // page, so this test would always condemn it and shatter it into one-frame
            // posts. What it may not do is mix kinds of thing, and that is asked first,
            // of it and of every other page of loose ends.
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
            // A chapter of a telling family was already cut on this clock; see
            // `frame(_:occasionAware:)`.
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
            // A component from another day is its own telling whatever its share.
            // `isUnionOfStrangers` measures proportion, which passes a day with a few
            // frames of a later one. See `PostCoherence.dayDisjointParts`.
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
            let strangers = Array(components.dropFirst())
            // The day-disjoint arm lifts only the components it convicted. When both arms
            // fire, the union arm's remedy is a superset.
            parts = union
                ? strangers.filter { $0.count >= minimumPart }
                : dayDisjoint
            // A lone frame leaves only when the post holds nothing else large enough to
            // lift. This is scoped to the union verdict: a post that passed it is one
            // thing with a foreign day in it, not a bag.
            var loneStrangersLifted = false
            if union, parts.isEmpty {
                parts = strangers
                loneStrangersLifted = true
            }
            // A lone stranger does not become a post of its own. Where the telling
            // survives without it, it leaves the post and stays in the library. Where the
            // strangers are the whole post (two unrelated frames), there is no telling to
            // keep and the bag is split.
            let dominantSurvives = (components.first?.count ?? 0) >= minimumPart
            let cutRatherThanLift = loneStrangersLifted
                && dominantSurvives
                && !RuleSwitches.isDisabled("gen.scrapsNeverLead")
            if cutRatherThanLift {
                parts = parts.filter { $0.count >= minimumPart }
            }
            if parts.isEmpty, cutRatherThanLift {
                // Every stranger is a lone frame and all were convicted: they come out of the
                // anchor.
                let doomed = Set(strangers.flatMap { $0 }.map { ids[$0] })
                    .filter { !isGoodOfThePet($0, in: index) }
                let kept = ids.filter { !doomed.contains($0) }
                outcome.unsplittable += 1
                outcome.strandedSingletons += strangers.count
                // Unless what is left would be two frames of one moment: trimming a bag to a
                // twin pair is no repair, so the post stays as it was.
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
                    outcome.taken.append((ids.filter(doomed.contains), index))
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
                // Flagged, with only lone frames and nothing to lift out: the post stays.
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
            // A part id is positional and a bag's membership can drift between streamed
            // reruns, while the retained queue may still hold the earlier part. Two posts
            // with one id crash the feed's diffable snapshot, so a retained id is skipped.
            // So is the id of a part somebody hid or loved, unless this is that part again:
            // other photographs would be hidden with it, or wear its heart.
            let retainedIDs = Set(context.feedState.queue.map(\.id))
            var nextPartOffset = 1
            func claimPartID(for part: [String]) -> String {
                func isTaken(_ id: String) -> Bool {
                    if retainedIDs.contains(id) { return true }
                    guard let theirs = chosen[id] else { return false }
                    return part.count(where: theirs.contains) * 2 < part.count
                }
                while isTaken("post:\(baseCandidateID)#part\(nextPartOffset)") {
                    nextPartOffset += 1
                }
                defer { nextPartOffset += 1 }
                return "\(baseCandidateID)#part\(nextPartOffset)"
            }

            // A bag cut back to the post it was built on is that post again. The merge
            // only changed the spec, so the candidate still says what it was; judged as
            // a page of leftovers, a picture an event had chosen would have to be better
            // than it was to stay. What the merge brought in goes with the parts.
            let builtOn = prepared[index].candidate
            let isItselfAgain = mixed != nil && baseCluster.hasSuffix(":merged")
                && ids.indices.allSatisfy {
                    lifted.contains($0) || builtOn.orderedAssetIDs.contains(ids[$0])
                }
            let broughtIn = (prepared[index].spec.provenance.eventIDs ?? [])
                .filter { builtOn.eventIDs?.contains($0) != true }

            var inserted: [Int] = []
            for part in parts {
                let partIDs = part.map { ids[$0] }
                var child = prepared[index]
                if isItselfAgain, !broughtIn.isEmpty {
                    child.candidate.eventIDs = broughtIn
                    child.spec.provenance.eventIDs = broughtIn
                }
                child.candidate.id = claimPartID(for: partIDs)
                child.candidate.orderedAssetIDs = partIDs
                // A deterministic re-seed, so the exposure ledger counts the part as a
                // telling of its own.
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
                // The requested shape belonged to the whole bag. Ask for none and let
                // `drawnLayout` choose for this frame set.
                child.spec.layout = nil
                child.candidate.layout = nil
                child.candidate.cropHints = child.candidate.cropHints
                    .filter { partIDs.contains($0.key) }
                child.candidate.videoTrims = child.candidate.videoTrims
                    .filter { partIDs.contains($0.key) }
                // Any other part inherits the anchor's capture events: the exposure ledger keys
                // repetition on them, and without them the part could land on the same
                // screenful as the post it was cut from.
                //
                // It gets the merge refresh, not the trim one, because its frames are the
                // ones that did not belong to what the bag was about, so every inherited
                // claim is suspect. Claims that refresh does not reach are derived again by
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
                // Judged now with the verdict the exit uses, since nothing in between changes
                // a part's frames. A part that would be declined is not lifted, and its
                // frames stay in the anchor. `mintVerdictContext()` supplies the same context
                // as the exit (see `PostVerdict.Context`); without it the verdict runs blind
                // to the library.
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
                        // A refused stranger goes back to its bag, except where that would mix two
                        // kinds again.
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
                // The ranking report reads a base score for every prepared index, so a new
                // post needs one.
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
                else { outcome.taken.append((partIDs, index)) }
                outcome.parts += 1
                outcome.framesMoved += partIDs.count
            }

            // The anchor keeps the slot and its caption is derived again from the frames
            // it still holds. Done after the mint loop, because a refused part hands its
            // frames back.
            let anchorIDs = ids.indices.filter { !lifted.contains($0) }.map { ids[$0] }
            if isItselfAgain {
                prepared[index].spec.provenance.clusterID = builtOn.clusterID
                prepared[index].spec.provenance.lens = builtOn.lens
                prepared[index].spec.provenance.eventIDs = builtOn.eventIDs
                prepared[index].spec.archetype = builtOn.archetype
            }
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
            // The anchor gets the trim refresh. The merge refresh strips labels a post
            // has outgrown, which is right when it becomes about more things, not fewer.
            // The trim refresh also clears one-occasion facts if the post spans days.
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
            // When the parts went somewhere else (to `opening`, because the pass may not
            // insert inside the opening), advance by one so that no original post is
            // skipped. Meeting a minted part again later is harmless: one connected
            // component is never flagged.
            if at > position + 1 {
                position += 1
            } else {
                position = at + inserted.count
            }
        }
        return outcome
    }

    /// What the split took out of a post of a day, and no post shows in the end, goes back
    /// to that day's post. To run alone a picture has to be as good as a whole post, and
    /// one more of a day only as good as a stranger there has to be (`plainStrangers`).
    /// Asked last, so that whatever may be a post of its own is one by then, and whatever
    /// another post took in stays there. The post keeps its place, its opener, every
    /// picture and the name of where it was. It takes the best first, no more than
    /// `fullPost`, and only what has room on its pages. One with a heart stays as it was,
    /// and nothing goes to another day or a page of loose ends. What the feed shows already
    /// does not come in again, nor what the reader put away. A camera or a place vouches
    /// for what goes back, because what was sent that day may be about anything. Returns
    /// how many went back.
    private static func giveBack(
        _ taken: [(ids: [String], from: Int)], to selected: [Int], gone: Set<String>,
        fuller: FullerFeed,
        prepared: inout [PreparedPost], descriptors: inout [StoryDescriptor],
        candidateAssetSets: inout [Set<String>], candidateRecipes: inout [String],
        attachBar: Double, pageLaw: PageLaw,
        assetsByID: [String: AssetRecord], context: RankingContext
    ) -> Int {
        guard !RuleSwitches.isDisabled("rank.splitComesBack"), let left = fuller.left
        else { return 0 }
        let choices = context.feedState.readerChoices
        let hidden = choices.hidden.flatMap(\.assetIDs)
        var shown = Set(selected.flatMap { prepared[$0].spec.orderedAssetIDs })
            .union((context.feedState.queue + fuller.rejoined).flatMap(\.orderedAssetIDs)).union(hidden)
        let open = taken.filter { part in
            let spec = prepared[part.from].spec
            return selected.contains(part.from) && spec.archetype != .thenAndNow
                && RankingPolicy.occasionScaleLenses.contains(spec.provenance.lens)
                && !PostCandidateGenerator.isAggregateCluster(spec.provenance.clusterID)
                && !["subject:", "-kind"].contains(where: spec.provenance.clusterID.contains)
                && !part.ids.allSatisfy(shown.contains)
                && !choices.loved.contains { $0.post.tellsTheSameStory(as: spec) }
                && !choices.mostlyRepeatsAHiddenStory(spec.orderedAssetIDs)
        }
        guard !open.isEmpty else { return 0 }
        let desk = left.desk
        let shapes = CaptureShapes(assets: context.assets)
        let judge = PostVerdict.Context(
            signals: context.measured, assets: context.assets,
            faceAreaBar: context.faceAreaBar, worthByID: context.worthByID
        )
        let bar = EditorOverrides.double("STRANGER", 0.52)
        func date(_ id: String) -> Date { assetsByID[id]?.creationDate ?? .distantPast }
        func day(_ id: String) -> Int? {
            assetsByID[id].flatMap {
                PlaceIdentity.localDayIndex(for: $0, deviceTimeZone: context.deviceTimeZone)
            }
        }
        func looksLike(_ id: String, _ other: String) -> Bool {
            ReplayMath.vectorDistance(
                context.signals[id]?.featureVector ?? [],
                context.signals[other]?.featureVector ?? []
            ).map { $0 <= attachBar } ?? false
        }
        /// What was hidden, and what the feed shows of the occasion or the day of this one.
        func near(_ id: String) -> Set<String> {
            let event = context.eventOfAsset[id]
            return shown.filter {
                day($0) == day(id) || event != nil && context.eventOfAsset[$0] == event
            }.union(hidden)
        }
        func room(_ spec: PostSpec) -> Double {
            pageLaw.pages(of: spec).reduce(0) { $0 + $1.composition.fill }
        }
        var returned = 0
        for index in selected {
            let waiting = open.flatMap { $0.from == index ? $0.ids : [] }
                .sorted { (-desk.appeal($0), $0) < (-desk.appeal($1), $1) }
            /// The post as it is, and with one more of these each time.
            var steps = [prepared[index]]
            var back: [String] = []
            for id in waiting
            where !shown.contains(id) && !gone.contains(id) && context.offered.contains(id)
                && desk.appeal(id) >= bar && !desk.isDoubted(id)
                && !isMadeOnAScreen(id, shapes: shapes, desk: desk)
                && !shown.contains(where: { SameShot.isSame(id, $0, in: context.sameShot) }) {
                var post = steps[back.count]
                let own = post.spec.orderedAssetIDs
                guard own.count < fullPost,
                      let asset = assetsByID[id], asset.provenance.isWitnessed,
                      let signal = context.signals[id], PostCandidateGenerator
                          .coverIsClean(asset, signal: signal, configuration: context.configuration),
                      own.contains(where: { day($0) == day(id) }),
                      !(own + hidden).contains(where: { looksLike(id, $0) }),
                      !(context.eventOfAsset[id].map(fuller.closed.contains) ?? false),
                      !left.isKnown(id, among: near(id)) else { continue }
                let at = own.indices.dropFirst().first { date(own[$0]) > date(id) }
                post.spec.orderedAssetIDs.insert(id, at: at ?? own.endIndex)
                if post.spec.archetype == .heroShot { post.spec.archetype = .montage }
                post.candidate.archetype = post.spec.archetype
                if desk.isClip(id) {
                    post.spec.videoTrims[id] = PostCandidateGenerator
                        .bestVideoTrim(for: asset, signal: signal)
                }
                guard case .publish = PostVerdict.assess(
                    post: post, signals: context.signals, context: judge,
                    configuration: context.configuration
                ) else { continue }
                var named = post
                refreshCaptionAfterTrim(
                    &named, assetsByID: assetsByID, context: context,
                    founders: steps[0].spec.orderedAssetIDs
                )
                let name = post.spec.captionInputs.flatMap { $0.venueName ?? $0.placeName }
                let its = named.spec.captionInputs
                guard [nil, its?.venueName, its?.placeName].contains(name) else { continue }
                steps.append(post)
                back.append(id)
                shown.insert(id)
            }
            while !back.isEmpty, room(steps[back.count].spec) - room(steps[0].spec)
                < roomOfItsOwn * Double(back.count) { shown.remove(back.removeLast()) }
            guard !back.isEmpty else { continue }
            prepared[index] = steps[back.count]
            // Fewer are too few for a post that loses one (`PostSpec.removing`). When what
            // came back is deleted, this is the post it was before.
            if steps[0].spec.orderedAssetIDs.count
                < context.configuration.minimumShrunkenStoryAssets {
                prepared[index].spec.madeOf = [steps[0].spec]
            }
            reseat(
                prepared[index].spec.orderedAssetIDs, at: index, prepared: &prepared,
                descriptors: &descriptors, candidateAssetSets: &candidateAssetSets,
                candidateRecipes: &candidateRecipes, assetsByID: assetsByID,
                context: context, founders: steps[0].spec.orderedAssetIDs
            )
            returned += back.count
        }
        return returned
    }

    /// Whether this hero candidate is the same moment as a hero already shipped
    /// from one of its capture events: close on the clock and inside the widened
    /// dedupe radius. Time alone would refuse a burst that covered different
    /// subjects, and distance alone would refuse different moments that look
    /// alike. Missing signals refuse.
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
            assetsByID: assetsByID,
            context: context
        )
    }

    /// The same clock and content test against a set of shipped frames. Empty or
    /// unjudgeable input returns true, which refuses.
    private static func sharesMoment(
        candidate: PreparedPost,
        shippedIDs: Set<String>,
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

    /// The frames already in front of the reader (the retained queue plus this
    /// pass's picks), sorted by capture time so that a candidate frame searches
    /// only its own time window. An all-pairs sweep at every slot is too slow.
    struct ShownFrames {
        struct Entry {
            /// Seconds, not `Date`: this is the innermost loop of the wall and
            /// `timeIntervalSince` on the way in is one subtraction cheaper
            /// than one per comparison on the way through.
            var time: Double
            /// The signal's own, not opened up: storing it costs a retain, not
            /// 768 doubles.
            var vector: Look
            /// Who showed it. A retelling of the same cluster, and a chapter
            /// sibling of it, are exempt from the wall.
            var clusterID: String
        }

        /// The retained queue's frames, sealed. `ConstraintState` is a value and the
        /// opening beam forks it many thousands of times, so one growing array would be
        /// copied on every `add`. This half is never written after `seal()`, so a fork
        /// only retains it.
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
            // Two calls rather than a loop over `[retained, picked]`, which would
            // allocate an array in an inner loop.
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
        /// carries no opinion: it is never called a repeat, the stance
        /// `capVisibleDuplicates` and `isSameMomentOnPage` already take — but
        /// it still counts toward the post's size, so a post the pipeline
        /// mostly cannot see is not condemned by its one legible frame.
        var vector: Look
    }

    static func nearDuplicateFrames(
        _ spec: PostSpec,
        assetsByID: [String: AssetRecord],
        context: RankingContext
    ) -> [CandidateFrame] {
        spec.orderedAssetIDs.map { id in
            guard let asset = assetsByID[id] else {
                return CandidateFrame(time: 0, vector: .short([]))
            }
            let vector = context.signals[id]?.look ?? .short([])
            return CandidateFrame(
                time: asset.creationDate.timeIntervalSinceReferenceDate,
                vector: vector.count >= 16 ? vector : .short([])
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
                  let vector = context.signals[id]?.look,
                  vector.count >= 16 else { return nil }
            return ShownFrames.Entry(
                time: asset.creationDate.timeIntervalSinceReferenceDate,
                vector: vector,
                clusterID: clusterID
            )
        }
    }

    /// Whether this post re-shows pictures the feed has already shown: a duplicate
    /// save under another asset id, or a near-identical frame in a second post.
    /// The other guards compare asset ids, id sets or labels and cannot see it.
    /// Distances are in the space of `resolvedSignals` (the 768-d sidecar), not the
    /// compact print the index persists.
    ///
    /// Refusing a post is the expensive direction, so a post is refused only when
    /// the repeat is what it is:
    ///
    /// * The cover arm condemns a post on one comparison, so it uses the strict
    ///   `dedupeDistance`.
    /// * The share arm uses the looser `sameMomentPageDistance`, trusted because
    ///   `coherenceDominantShare` of the whole post has to agree.
    /// * Both apply only within `coherenceAttachHours`; on distance alone the
    ///   looser bar would refuse distinct moments.
    ///
    /// One shared frame in an otherwise different post survives.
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
        // The budget wall renames a post that swallowed a foreign cluster's frames
        // (`occasion:<id>:folded`), which would hide it from its story siblings and
        // let the wall refuse half of a partition. `mintedClusterID` undoes the
        // rename for the sibling test.
        let mintedSelf = RankingPolicy.mintedClusterID(clusterID)
        func matchesShownFrame(_ frame: CandidateFrame, barSquared: Double) -> Bool {
            shown.forEachInWindow(around: frame.time, radius: window) { entry in
                // Only checked partitions are exempt: chapter and kind siblings share visual
                // territory because the generator cut them from one evening and proved the
                // cut exact. The same cluster is not exempt, since two tellings can draw
                // different frames of one near-identical burst, and neither are unchecked
                // story siblings (see `arePartitionSiblings`).
                guard !RankingPolicy.arePartitionSiblings(entry.clusterID, clusterID),
                      !RankingPolicy.arePartitionSiblings(
                          RankingPolicy.mintedClusterID(entry.clusterID), mintedSelf
                      )
                else { return false }
                return frame.vector.isWithin(barSquared, of: entry.vector)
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
        // A share of 0 turns the coherence pass off, and this arm with it. A single
        // frame has nothing to corroborate, so it is left to the cover arm.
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
        // Depth rhythm. The other terms reward a post on its own merits, so the deep
        // tellings are spent first and the feed thins as it is read. A candidate is
        // rewarded for contrasting with what was just shown: depth after a run of
        // single frames, a lone frame after long stories. This changes the order, not
        // which posts are in the feed.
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

    static func semanticEventRelated(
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

        // Both `true` returns below require the pair to be close in time, so reject on
        // dates first and do the costly label work only for close pairs. The
        // thresholds are computed once here and read by the final return.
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

        // In one order: a set has another one in every run, and with it the last digit
        // of both sums, which can lie on either side of the bar.
        let allLabels = Set(lhs.labelWeights.keys).union(rhs.labelWeights.keys).sorted()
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

    /// Spread repetition across the finished feed by reordering only: same posts,
    /// frames, cuts and captions, so it cannot cost coverage.
    ///
    /// It runs last because the month merge removes posts from the middle of the
    /// feed and undoes any distance bought at selection time, and because spacing at
    /// selection time changes which posts win.
    ///
    /// It only delays. Each slot takes the highest-ranked waiting post that does
    /// not repeat the last screenful, with a bounded look-ahead so that a post far
    /// down cannot be promoted over the ranking. The opening is left as the beam
    /// search designed it.
    private static func spreadRepetition(
        selected: inout [Int],
        prepared: [PreparedPost],
        descriptors: [StoryDescriptor],
        assetSubjectKeys: [String: String],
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

        // Seeded from the retained queue so that spacing carries across the join in a
        // streamed feed. Positions count from the first retained post.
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
        // The form wall uses the occasion screenful as its distance. It answers to the
        // sequencer's shape weight because the two passes are one rule (this one seeds
        // the search), so one number turns both off.
        let formSpacing = RuleSwitches.isDisabled("rank.spreadByForm")
            || context.configuration.sequenceShapeWeight <= 0
            ? 0
            : occasionSpacing

        func subject(_ spec: PostSpec) -> String? {
            RankingPolicy.arrivingSubject(
                spec, keys: assetSubjectKeys, law: pageLaw
            )
        }
        /// The shape of the page the reader arrives on (see `pageShapeKey`). Skipped
        /// when the wall is off, because it runs the packer over every frame.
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

        // What the slot looks like. The occasion and subject terms go by event id and
        // labels, so two posts can open on nearly the same picture and satisfy both.
        // The embedding sees it. Cached per prepared index, since every candidate is
        // asked at every slot.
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
        // The demand curve for looks: leader clustering at the same radius, so
        // `afford` can relax a gap the library cannot pay.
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

        // Cached per prepared index, like `pageVectors`.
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
        var pendingByEvent: [String: Int] = [:]
        var pendingByLook: [Int: Int] = [:]
        var pendingByForm: [String: Int] = [:]
        for index in pending {
            let spec = prepared[index].spec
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

        /// The spacing this key can be given, which may be less than asked for.
        ///
        /// When a large share of the waiting posts carry one key, a full-width gap
        /// cannot be paid: the wall is honoured early and the remainder lands as
        /// adjacent repeats at the tail. So the target is capped by the slots left over
        /// the posts still carrying the key, recomputed at each slot.
        func afford(_ configured: Int, remainingWithKey: Int, slotsLeft: Int) -> Int {
            guard remainingWithKey > 0 else { return configured }
            return min(configured, max(1, slotsLeft / remainingWithKey))
        }

        let assetCooldown = max(1, context.configuration.assetCooldownPositions)
        let eventCooldown = max(
            1, context.configuration.semanticEventCooldownPositions
        )

        /// Everything the selector guaranteed about this position. A reordering has to
        /// preserve the cooldowns that `replay-eval` asserts.
        func placeable(_ index: Int) -> Bool {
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

        /// Whether the post keeps clear of the last screenful's occasions.
        func occasionSpaced(_ index: Int, at position: Int, slotsLeft: Int) -> Bool {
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
            return true
        }

        /// The same for its subject, the shape of its page and its look.
        func spaced(
            _ index: Int, at position: Int, slotsLeft: Int, byShape: Bool = true
        ) -> Bool {
            guard occasionSpaced(index, at: position, slotsLeft: slotsLeft)
            else { return false }
            if subjectSpacing > 0, let key = subject(prepared[index].spec),
               let last = lastSubjectPosition[key] {
                // A hard gap: relaxing it bunches the repeats at the tail.
                if position - last < subjectSpacing { return false }
            }
            // The form term: a screenful should not be built the same way twice.
            // `afford` stands down for a form that makes up most of the feed, so a
            // library of single frames is left as it is. What binds is the minority
            // forms, which arrive in clumps and are the only material for breaking a run.
            // The gap is not rounded up: that spends the multi-frame posts too fast and
            // leaves the tail with only single frames.
            if byShape, formSpacing > 0, let key = formKeys[index],
               let last = lastFormPosition[key] {
                let want = afford(
                    formSpacing,
                    remainingWithKey: pendingByForm[key] ?? 0,
                    slotsLeft: slotsLeft
                )
                if position - last < want { return false }
            }
            // The pixel term: no two pages in a screenful that read as the same picture,
            // with the gap afforded down when the feed is full of that look.
            return lookSpaced(index, slotsLeft: slotsLeft)
        }

        /// The pixel term on its own, because it is also the second rung of
        /// the fallback ladder below.
        func lookSpaced(_ index: Int, slotsLeft: Int) -> Bool {
            guard lookBar > 0 else { return true }
            // `afford` applies as it does to subjects: a gap the library cannot pay lands
            // its residue as adjacent pairs at the end. `rank.openerSpacingAfford` makes
            // the gap flat, for comparison.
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
                    && placeable(pending[$0])
            }
            if pick == nil {
                // Nothing within reach both keeps its distance and keeps the selector's
                // invariants. Show the repeat rather than delete the post, and count it.
                // Deferring to rank order here does better than picking the least repetitive
                // candidate.
                unfixable += 1
                // The first in rank order that looks unlike the posts around it.
                let apart = pending.indices.prefix(horizon).first {
                    (lookBar <= 0 || lookSpaced(pending[$0], slotsLeft: slotsLeft))
                        && placeable(pending[$0])
                }
                // Only where that one would tell the occasion of the very post before it once
                // more does another rule give way first: the shape of the page, because two
                // pages built alike are no repetition, and then the subject. Everywhere else
                // the order stays as it was.
                let repeatsThePostBefore = apart.map { place in
                    (prepared[pending[place]].spec.provenance.eventIDs ?? []).contains {
                        lastEventPosition[$0] == position - 1
                    }
                } ?? true
                if repeatsThePostBefore, !RuleSwitches.isDisabled("rank.occasionBeforeShape") {
                    let rungs: [(Int) -> Bool] = [
                        { spaced($0, at: position, slotsLeft: slotsLeft, byShape: false) },
                        {
                            occasionSpaced($0, at: position, slotsLeft: slotsLeft)
                                && lookSpaced($0, slotsLeft: slotsLeft)
                        },
                    ]
                    for holds in rungs where pick == nil {
                        pick = pending.indices.prefix(horizon).first {
                            holds(pending[$0]) && placeable(pending[$0])
                        }
                    }
                }
                // Where only the occasion told before is left, a second telling of an
                // afternoon is better than a second copy of a photograph.
                pick = pick ?? apart
                if pick == nil {
                    pick = pending.indices.prefix(horizon).first {
                        placeable(pending[$0])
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
        // A pass that silently dropped a post would look like lost coverage, so check
        // that the output is a permutation.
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
        /// The windowed page-shape term. `form` is the drawn register of adjacent
        /// posts; `shape` is how many frames a screenful's pages hold.
        var shape = 0.0
        var drift = 0.0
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

    /// Sweep seam for the sequencer's weights: read straight from the environment
    /// so that a sweep costs a run rather than a rebuild. Defaults live in
    /// `TuningConfiguration`, and an unset variable changes nothing. Read once per
    /// process, because ranking asks inside its loops.
    enum SequenceOverrides {
        private static let raw = ProcessInfo.processInfo.environment
        static func double(_ name: String, _ fallback: Double) -> Double {
            raw["REPLAY_SEQ_\(name)"].flatMap(Double.init) ?? fallback
        }
        static func int(_ name: String, _ fallback: Int) -> Int {
            raw["REPLAY_SEQ_\(name)"].flatMap(Int.init) ?? fallback
        }
    }

    /// A feed longer than this is not read to its end in one sitting, and has no
    /// ending to keep a strong post for.
    static let longestFeedWithAnEnding = 40

    /// The second ordering pass: a search over permutations of the movable posts.
    ///
    /// `spreadRepetition` can only delay a post, so what it cannot place piles up
    /// at the end. A quality-sorted feed also leaves its leftovers there (month
    /// bags, quarter residue, subject catalogues), which is why the fix is a quota
    /// on that class rather than a cap on any subject. This pass keeps every post
    /// and the designed opening and looks for an order with no repetitive
    /// screenful, under a drift budget because the ranking is information.
    ///
    /// The hard invariants are refusals, never penalties: asset cooldown,
    /// semantic-event cooldown, no run of three heroes, no adjacent identical
    /// cluster. The retained queue is not in `selected`, and the first
    /// `openingCount` slots are held out of the movable range.
    ///
    /// Seeded from the delay pass, so a search that finds nothing changes nothing,
    /// and from `context.seed`, so two runs of one input are identical.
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

        /// Whether this post may claim the occasions its frames were shot at.
        ///
        /// An aggregate's `eventIDs` are re-derived over its frames at generation, so
        /// a catalogue names events it was never built from. A post that may not claim
        /// an occasion may not spend that occasion's spacing budget either. The same
        /// predicate names the bag class: everything the pipeline could not attach to
        /// an occasion.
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
        // Cluster-id prefixes of the aggregate builders: a one-day month bag has a
        // short span and is still a bag.
        let bagged = movable.indices.map { local -> Bool in
            let id = clusters[local]
            if id.hasPrefix("month:") || id.hasPrefix("quarter:")
                || id.hasPrefix("subject:") { return true }
            if id.contains(":footnotes") || id.contains(":uncovered") { return true }
            return !claimed[local]
        }

        // ---- the visual families, at a radius read off the library
        //
        // The radius is the median, over all covers, of the distance to the nearest
        // other cover. Two covers closer than that are closer than is typical for
        // this library, which is what makes them a family.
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

        /// Closest frame against frame: the reader sees every photograph on a post's
        /// first page (`spreadRepetition.looksSame`'s rule).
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
        // Leader clustering, densest first. Single linkage would chain unlike
        // pictures into one large family at this radius.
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

        // ---- the energy, as one precomputed pair matrix
        //
        // Every windowed term uses the same 1/gap kernel, so look, occasion, family
        // and class collapse into one weight per pair, and the annealer's inner loop
        // only reads arrays.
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
        // The shape term, windowed where the form term above is only adjacent. The
        // delay pass hands this search a seed with spread-out shapes, and the search
        // undoes that spread unless it can see it.
        //
        // It is symmetric, unlike the class quota: a shape is not a quality, so
        // nothing is worse for arriving early. The default weight is the adjacent
        // term's, the smallest in the table, so that it bends an order without
        // overruling what the feed is about. `REPLAY_SEQ_SHAPE` sets it alone.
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
        // The same pet is one family however it is lit. The visual families cannot
        // see that a dog indoors at night and a dog in snow are one subject.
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

        // The frozen prefix (the retained queue and the designed opening) limits
        // where a movable post may land. Resolved once, into the earliest absolute
        // slot each post may take.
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
        /// Everything the selector guaranteed, re-checked for one slot.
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
        // The test is relative: is this arrangement any less legal than the one the
        // selector handed over. `spreadRepetition` places a post even when nothing
        // within reach is placeable, so the seed can already break an invariant, and
        // demanding a globally valid result would make this pass do nothing there.
        //
        // A slot's legality depends on its own occupant and the `reach` slots before
        // it, so a swap at `position` can only change the result there and after.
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

        // ---- the closing reserve
        //
        // A shuffle can only move what the tail already holds. So before sequencing,
        // the strongest posts still available are moved into the last screenful and
        // pinned there.
        //
        // Strength is a lexicographic order with no constant to tune: a peopled
        // cover, then a caption that names something, then not a leftover, then rank.
        // Labels of an evaluation set are not used.
        //
        // Candidates come from the back half of the ranking, so the head gives up
        // nothing to decorate the tail.
        //
        // Only a feed somebody can finish has an ending. In a longer one the last
        // screenful is where a strong post goes unseen, so nothing is held back.
        var reserved = Set<Int>()
        let reserveTarget =
            context.feedState.queue.count + base + count > longestFeedWithAnEnding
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
            // The back half plus, from the second quarter on, any post of eight frames
            // or more; otherwise a tail of small posts can only be decorated with more of
            // the same. The top quarter is untouched.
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
            // One per family. The reserve zone is one screenful and the annealer swaps
            // only within it, so two reserved posts of a family could never be separated.
            var reservedFamilies: Set<Int> = []
            var reservedSubjects: Set<String> = []
            let shortlist = ranked.filter { item in
                if let subject = subjects[item],
                   !reservedSubjects.insert(subject).inserted { return false }
                let family = familyOf[item]
                guard family >= 0, (familySize[family] ?? 0) >= 2 else { return true }
                return reservedFamilies.insert(family).inserted
            }
            // Moved by valid transpositions only. A post that cannot legally reach the
            // closing screenful is not reserved: no invariant is traded for the finale.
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
        /// Extra cost for one pet next to itself or one post away. The kernel
        /// above is nearly flat there, so when much of a feed is one pet it
        /// barely separates adjacent posts from ones a few apart.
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

        // The screenful that straddles the opening. The windowed terms are scored over
        // movable posts, but the reader arrives at the first of them having just
        // swiped the opening, and a screenful spanning the join is still a screenful.
        //
        // Only the shape term is seeded this way; the look, family and occasion
        // weights were set without it. For a movable slot inside the first window
        // this is what the frozen tail already charges a post of each shape.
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
        // The subject straddles the join the same way and is charged the same way.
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

        // ---- the class quota, one-sided on purpose
        //
        // The defect is a tail made of nothing but leftovers (bag-class posts). A
        // symmetric penalty on every pair of leftovers would fix that by moving them
        // into the opening. So this is a cap, not a target: a window pays only for
        // the leftovers it holds above the feed-wide share, with one slot of slack.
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
        /// leftover — computed against the current window counts, so the two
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
        // ---- the shape cap
        //
        // The pair term above spreads shapes but cannot hold a limit per screenful,
        // which is a count. Built like the class quota: a cap at the shape's own
        // share of a screenful plus one slot of slack. The counting starts in the
        // frozen tail, because those shapes are part of every screenful that
        // straddles the join.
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
        /// Every term that involves this slot. `local(a) + local(b)` before and after
        /// a swap is an exact delta: the pair {a,b} keeps its gap and so contributes
        /// the same double-counted amount on both sides.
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
            // Zones: a reserved post may only move inside the closing screenful and no
            // other post may enter it.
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
                continue
            }
            let before = local(order, left) + local(order, right)
            // The quota is a window term, so its delta is taken against the current
            // counts and applied in sequence: the two slots' windows can overlap.
            let leftChange = (bagged[order[right]] ? 1 : 0)
                - (bagged[order[left]] ? 1 : 0)
            var quotaDelta = classDelta(left, leftChange)
            applyClass(left, leftChange)
            quotaDelta += classDelta(right, -leftChange)
            applyClass(right, -leftChange)
            // Each slot gives up its shape and takes the other's, applied in sequence
            // for the same reason as the class quota.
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

        // A pass that silently dropped a post would look like lost coverage, so
        // check that the result is a permutation.
        guard Set(order) == Set(0..<count) else { return outcome }
        var rebuilt = Array(selected[..<held])
        for item in order { rebuilt.append(movable[item]) }
        guard Set(rebuilt) == Set(selected), rebuilt.count == selected.count else {
            return outcome
        }
        // Check the invariants on the finished order. The bar is the arrangement the
        // selector handed over, which is not always clean either.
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
        // The per-term breakdown, for the diagnostics dump.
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
        /// Those invariants' residual over the whole feed, counted on the one
        /// page plan before this pass ran and again after it. The pass may
        /// never raise it.
        var spacingBefore = 0
        var spacingAfter = 0
    }

    /// How much of its `openingValue` an opener may lose to look unlike its neighbours. In
    /// 18 libraries the three that lost up to .6 are as good a beginning, and the two that
    /// lose 1.4 and more are not: a post no longer begins with what it is about.
    private static let openerMayLose = 1.0

    /// The repair pass for the conflicts spacing cannot move.
    ///
    /// `spreadRepetition` only delays. When every waiting post opens on the same
    /// look it runs out of moves, though the conflict is often just which frame
    /// each post put at the front. So walk the finished order and, where a page
    /// still collides, open the post on a different member:
    ///
    /// * Rotation, not a re-sort: the new cover moves to the front and the other
    ///   frames keep their order.
    /// * Never an ineligible frame: eligibility is generation's `pageAnchorVerdict`,
    ///   so this cannot disagree with `openerFirst`.
    /// * Among frames that clear the window, the best-looking one wins.
    /// * A post that opened on a person keeps opening on a person.
    /// * Where the editor chose the opener, it gives way to one nearly as good
    ///   (`openerMayLose`). Is there none, two posts may open alike.
    ///
    /// A single-frame post has nothing to re-pick and is counted as residual. The
    /// caption follows the cover (`refreshCaptionAfterTrim`), because it makes
    /// claims about the lead frame.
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

        // `spreadRepetition` and `globalSequence` keep two posts of one subject or
        // one shape out of a screenful, and both read the arriving page. A rotation
        // changes that page, so the keys ride alongside the vectors: a rotation is
        // taken only when the neighbourhood gets no worse on either, and the residual
        // is counted before and after.
        func subjectKey(_ spec: PostSpec) -> String? {
            RankingPolicy.arrivingSubject(
                spec, keys: assetSubjectKeys, law: pageLaw
            )
        }
        var subjects = context.feedState.queue.map(subjectKey)
            + selected.map { subjectKey(prepared[$0].spec) }
        // The shape half is off whenever the shape rule is off, so that an ablation
        // run does not keep its protection.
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
        /// slot — behind it or in front of it? Both directions, because the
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
            let least = RuleSwitches.isDisabled("rank.openerKeepsItsWorth")
                ? nil : desk.map { $0.openingValue(coverID) - openerMayLose }
            let alternatives = order.dropFirst().filter { id -> Bool in
                if let least, let desk, desk.openingValue(id) < least { return false }
                guard let asset = assetsByID[id],
                      let signal = context.signals[id] else { return false }
                guard PostCandidateGenerator.pageAnchorVerdict(
                    asset: asset,
                    signal: signal,
                    configuration: context.configuration,
                    worth: context.worthByID[id]
                ).eligible else { return false }
                if coverHasFaces, signal.faceCount == 0 { return false }
                // A look repair must not rotate the post onto a frame full of writing. This
                // is the cover rule's own test, `coverIsClean`.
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
                // The rotated post arrives on a different page, so both keys move with it;
                // take it only where neither gets worse.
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

        // Each post may be turned once, which makes this terminate: every round
        // spends a turn or gives up on a pair.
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
            // The later post first: turning it leaves what was already read unchanged.
            // Only if it has no alternative is the earlier one re-picked, and then its
            // whole neighbourhood is checked again.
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
        arrangedOpening: Int = 0, unaskedTakes: [String: [String]] = [:],
        fullerTakes: [String: [String]] = [:], worth: [String: Double] = [:],
        rejoined: [PostSpec] = []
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
        // `splitIncoherentPosts` mints a candidate for each part it cuts, but the
        // publication verdict runs later and can refuse the part. What is reported
        // upward as minted is therefore filtered to what `selected` holds, so no
        // caller treats a refused post as published. `REPLAY_TRACE_MINTED=1` prints
        // the counts.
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
            arrangedOpening: arrangedOpening,
            unaskedTakes: unaskedTakes.isEmpty ? nil : unaskedTakes,
            fullerTakes: fullerTakes.isEmpty ? nil : fullerTakes,
            worth: worth.isEmpty ? nil : worth,
            rejoined: rejoined.isEmpty ? nil : rejoined
        )
    }

    /// A post never shows one photograph twice.
    ///
    /// `maximumAssetUsesPerFeed` limits how many posts a frame appears in, not how
    /// often it appears within one. At a cap of 1 the passes that grow a post get
    /// distinctness for free; above 1 they can put both copies on one page. So the
    /// guard sits here, where every shipped post passes. Order is preserved and
    /// the first occurrence wins, so a pinned cover is not moved.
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

struct RankedValue {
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

/// The lenses whose posts tell one occasion (a single capture event or a
/// same-day run of them), as opposed to aggregates that sample many events
/// at a coarser zoom (a season, a trip, a place through the years).
enum RankingPolicy {
    /// The cap a partial-evidence assembly may fill, so that it does not fill the
    /// whole feed with retellings before later clusters arrive. It is a function
    /// of how many assets are scored, not of the library's size: scaling with
    /// scored/library would give a large library far fewer posts per scored asset.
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

    /// `.trip` belongs here, as in the form ledger: a trip montage cut from one
    /// day reads as another post about that day.
    static let occasionScaleLenses: Set<LensType> = {
        let base: Set<LensType> = [.outing, .day, .burstStory, .hero]
        return RuleSwitches.isDisabled("rank.tripIsOccasion")
            ? base
            : base.union([.trip])
    }()

    /// Lenses whose posts read as a telling of a day. Wider than
    /// `occasionScaleLenses` by `.trip` and `.season`: `mergeInto` re-lenses a
    /// merged month bag to `.season`, and the bag keeps the ledger and spacing
    /// behaviour of a day post.
    static let formLedgerLenses: Set<LensType> = [
        .outing, .day, .burstStory, .hero, .trip, .season
    ]

    /// The frames the reader arrives on, as 768-d prints.
    ///
    /// That is the whole first page, not `orderedAssetIDs.first`: a composed page
    /// shows several photographs at once. `PageLaw` decides what the page is; `law`
    /// is nil only for a caller with no asset store, and then the unpacked
    /// grouping answers.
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

    /// The recurring subject of the page a post arrives on. A mosaic arrives on a
    /// grid of two to four photographs, so judging it by its first tile alone
    /// could put a mosaic of a dog directly beside a dog hero.
    static func arrivingSubject(
        _ spec: PostSpec, keys: [String: String], law: PageLaw
    ) -> String? {
        // An era catalogue is the subject, whatever its tiles happen to be labelled.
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

    /// The shape of the page, the first thing about a post the reader takes in.
    ///
    /// Occasion, subject and look spacing cannot see that two posts are built the
    /// same way out of different material, so a long run of one shape satisfies
    /// all three. The reading lives on `PageLaw`.
    static func pageShapeKey(_ spec: PostSpec, law: PageLaw?) -> String {
        law?.shapeKey(of: spec) ?? "solo"
    }

    /// The page law for one ranking pass.
    static func pageLaw(
        assetsByID: [String: AssetRecord], context: RankingContext
    ) -> PageLaw {
        PageLaw(assetsByID: assetsByID, signals: context.signals, page: context.page)
    }

    /// What a post looks like, regardless of which frames are in it: the
    /// `PostLayout`, plus how long the reader swipes. Posts of one occasion should
    /// not repeat a shape.
    ///
    /// The key is the layout, not the archetype, because two archetypes can be
    /// drawn identically. It distinguishes only what the reader can see, so a
    /// carousel that plays is a different form from a still one. Singles share one
    /// register.
    ///
    /// The page bands are one page, a run of up to
    /// `rollPageTail / rollFramesPerPage` pages, and a long swipe. `pageCount` is
    /// the packed count wherever `PageLaw` can give it; nil, for a caller with no
    /// asset store, falls back to the unpacked arithmetic.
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
                // Without a packed page count, estimate from the unpacked layout.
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

    /// The top of the middle page band, from the packer's constants.
    static var drawnRunBand: Int {
        max(2, PagePacker.rollPageTail / max(1, PagePacker.rollFramesPerPage))
    }

    /// `CandidateProvenance` parses the marks in a cluster id (chapter, occasion,
    /// partition group, siblings, mint). These forwarders keep the names that
    /// callers and tests use.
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

    /// Whether this id is one kind of a partitioned occasion.
    static func isKindTelling(_ clusterID: String) -> Bool {
        kindPartitionGroup(clusterID) != nil
    }

    /// Whether the cluster is a bag from one of the aggregate builders. The test
    /// is the id prefix, not the span: a one-day month bag is still a bag.
    static func isAggregateBag(_ clusterID: String) -> Bool {
        ByteScan.isAggregateBag(clusterID)
    }

    static func mintedClusterID(_ clusterID: String) -> String {
        CandidateProvenance.mintedClusterID(clusterID)
    }

    /// How long a feed has to be before lone photographs need stories to pay
    /// for them.
    ///
    /// The hero fraction keeps single pictures from diluting a feed of stories. A
    /// library with few stories would be cut to a handful of posts, so a short
    /// feed goes on with its best lone photographs, each still subject to every
    /// other rule.
    ///
    /// Only on full evidence: halfway through a scan the feed is short because the
    /// stories have not been read yet.
    static func shortestFeedWithoutLonePhotographs(context: RankingContext) -> Int {
        let viable = max(0, context.configuration.minimumFeedPosts)
        return context.evidenceFraction >= 1
            ? max(viable, context.configuration.shortFeedPosts) : viable
    }

    /// How many hero posts `nonHeroPosts` stories pay for; the one hero formula,
    /// so that `maximumHeroFraction` means one thing.
    ///
    /// `rounding` differs between the two callers: the projected cap rounds up (a
    /// budget being reserved) and the running cap rounds down (a bill being
    /// checked). A feed with no stories still gets its first hero.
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
/// spends. Only standalone subject posts carry a stamp — a subject moment
/// with occasion evidence (a trip, a holiday, a day rich in other material)
/// belongs to its occasion and is never paced.
struct SubjectStamp: Hashable {
    let key: String
    let month: String
}

/// The feed-level pacing rule for recurring topical subjects.
///
/// Subjects are never junk, so without pacing they take every slot the other
/// rules free up; the ones a reader tires of are standalone at-home posts.
///
/// No subject is named here. The vocabulary is things a camera is pointed at
/// (never people, so a baby era cannot be paced), and which one recurs is
/// discovered from the library.
enum RecurringSubjectBudget {
    /// The synthetic month every subject catalogue is stamped with, so one
    /// subject's catalogues compete with each other rather than with the
    /// calendar (a catalogue spans months, so a calendar bucket never binds).
    static let collectionMonth = "\u{1f}collection"

    /// Label to normalized subject key, so that synonyms (canine/dog,
    /// tableware/meal) count as one subject.
    ///
    /// Deliberately narrower than the faceless-documentation gate's list: texture
    /// classes (textile, material, bedding, apparel) are noise as a subject, and
    /// pacing them would drop posts nobody is tired of.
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

    /// Asset to the one recurring subject its labels name most confidently. Built
    /// once per rank.
    ///
    /// This is for spacing, not the budget. The budget deletes posts, so it asks
    /// about the whole post and tests occasion evidence and people; spacing only
    /// moves a post later and asks what the arriving frame looks like. It
    /// therefore needs no discovery gate.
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

    /// Adds the frames Vision left unnamed, using the frames it did name as
    /// examples of the subject in print space. Labels miss a subject when it is
    /// small, blurred or one thing among others; without this a spacing rule sees
    /// only part of it.
    ///
    /// It needs a dozen examples from this library and two plainly separate
    /// groups, otherwise it changes nothing.
    ///
    /// Two passes, because in a library that is largely one pet the unnamed frames
    /// are partly that pet. The first sets aside unnamed frames that stand with
    /// the examples and the second draws the line without them. Setting frames
    /// aside makes any two groups look further apart, so a subject that needed it
    /// has to clear a higher bar.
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
            width = max(width, signal.look.count)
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
                  signal.look.count == width else { return nil }
            return SubjectPrint(id: asset.stableID, look: signal.look)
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
        let look: Look
        var print: [Double] { look.values }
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
            // A sample of the other frames is enough, and the reader is waiting.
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
            for row in rows {
                let print = row.print
                for k in 0..<width { mean[k] += print[k] }
            }
            for k in 0..<width { mean[k] /= count }
            for row in rows {
                let print = row.print
                for k in 0..<width {
                    let d = print[k] - mean[k]
                    spread[k] += d * d
                }
            }
            for k in 0..<width { spread[k] /= count }
            return (mean, spread)
        }
    }

    /// The frames with a baby in them. A baby is somebody, so `normalizedKey`
    /// does not know the word and no post is refused over one; only the opening
    /// reads this, so as not to start on the same face many times in a row.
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

    /// The recurring subject most of a post's frames show, or nil.
    ///
    /// A thinner version of what `stamps` asks, with no holiday, occasion or people
    /// test, because this answer never removes a post. The budget wall's fold
    /// invariant uses it to decide whether frames crossing occasions land somewhere
    /// that makes sense. It counts frames, over every label.
    static func majorityKey(
        clusterID: String,
        assetIDs: [String],
        signals: [String: VisionSignals]
    ) -> String? {
        // A catalogue names its subject in its own id.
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

    /// Whether a picture may join a post that is there already. A collection says
    /// what it is about, so it takes only pictures of that, by the same word at the
    /// same confidence it was gathered with; any other post is about its occasion.
    static func mayJoin(
        _ assetID: String,
        clusterID: String,
        assetSubjectKeys: [String: String],
        signals: [String: VisionSignals]
    ) -> Bool {
        guard clusterID.hasPrefix("subject:"),
              let subject = majorityKey(
                  clusterID: clusterID, assetIDs: [], signals: signals
              )
        else { return true }
        return assetSubjectKeys[assetID] == subject
            || signals[assetID]?.sceneLabels.contains {
                $0.confidence > 0.15
                    && ($0.label == subject || normalizedKey($0.label) == subject)
            } == true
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

    /// Dates the caption holiday resolver names; a subject post on one of them is
    /// part of the occasion.
    ///
    /// 24 December is exempt although a pet may be photographed on it every year:
    /// the budget's refusal is a selection-time veto with no fold behind it, so it
    /// would remove the last shipped copy of a Christmas Eve moment. Set
    /// `REPLAY_DISABLE=rank.christmasEveExempt` to drop the exemption.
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
        /// What `assetSubjectKeys` found, prints included. Labels alone miss many
        /// frames of a pet, and a budget that sees only some lets the rest through.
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
            assetIDs: [String],
            lens: LensType,
            clusterID: String
        ) -> SubjectStamp? {
            // Trips keep everything that belongs to them.
            guard lens != .trip else { return nil }
            // Subject collections are paced against each other rather than exempted.
            // One subject can emit several (`subject:key:partN`), which are the same
            // post built the same way, so they share a synthetic month bucket. A
            // calendar month would never bind, since a catalogue spans months.
            if clusterID.hasPrefix("subject:") {
                let body = clusterID.dropFirst("subject:".count)
                let trimmed = body.range(of: ":part", options: .backwards)
                    .map { String(body[body.startIndex..<$0.lowerBound]) } ?? String(body)
                // Collections are grouped by (subject, era), so the id reads
                // `subject:dog:2024H1`. The era comes off the key, or every era would be a
                // different subject with its own budget and none could be discovered.
                let key = subjectKey(fromCollectionBody: trimmed)
                return key.isEmpty ? nil : SubjectStamp(key: key, month: collectionMonth)
            }
            // Counted in frames, not label mass: Vision often ranks a pet under
            // furniture or indoor labels. The post is subject-majority when half
            // its frames carry the subject.
            var carriersByKey: [String: Int] = [:]
            var scored = 0
            var peopleFrames = 0
            for assetID in assetIDs {
                guard let signal = signals[assetID] else { continue }
                scored += 1
                if signal.hasSomebody(filling: 0.01) {
                    peopleFrames += 1
                }
                // All labels, not the leading three: Vision can rank the actual
                // subject fourth, behind scenery.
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
        // Discovery: a subject is paced only when this library shows it
        // recurring as standalone material across enough distinct days and
        // months. A handful of food or plant posts is a life, not a topic.
        var daysByKey: [String: Set<String>] = [:]
        for (_, entry) in anchorDays {
            daysByKey[entry.key, default: []].insert(entry.day)
        }
        var monthsByKey: [String: Set<String>] = [:]
        for value in stamps.values {
            monthsByKey[value.key, default: []].insert(value.month)
        }
        // A collection's month is the synthetic `\u{1f}collection` bucket, so it
        // could never clear a month count. The collection builder already requires
        // material spread over distinct days and eras, so a collection satisfies
        // it outright.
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
    /// The frames already shipped as heroes, per capture event. Sharing an event
    /// does not make two heroes the same moment (one event can hold several), so
    /// a second hero is judged on content and clock.
    var heroFrameIDsByEvent: [String: [String]] = [:]
    /// The frames already shipped as heroes, per pipeline cluster — for the
    /// second-hero admission, which must judge the new frame against every
    /// hero its cluster has shipped regardless of event boundaries.
    var heroFrameIDsByCluster: [String: [String]] = [:]
    /// Capture events that accepted occasion-scale posts (outing, day, burst,
    /// hero) have drawn from, with the claiming cluster, so that one occasion is
    /// told once at that scale. Aggregate lenses (season, trip, place,
    /// anniversary) neither claim nor respect these. Cohesion story siblings
    /// (`…:story-a` / `…:story-b`) are exempt from each other.
    var usedEventClaims: [String: Set<OccasionClaim>] = [:]
    /// Shapes each capture event has worn in this feed
    /// (`RankingPolicy.formRegister`). Never a veto: the substitution pass reads
    /// it to offer a differently built sibling for a slot already won.
    var usedFormsByEvent: [String: Set<String>] = [:]
    /// The bare `PostLayout`s each capture event has worn, without the page band.
    /// Two carousels of two and three frames differ by the form register but look
    /// the same to a reader. Kept separate because a re-shape is free and gets the
    /// wide trigger, while a substitution costs score and keeps the narrow one.
    var usedLayoutsByEvent: [String: Set<PostLayout>] = [:]
    var heroPostCount = 0
    var nonHeroPostCount = 0
    var thenAndNowCount = 0
    var tellingCounts: [String: Int] = [:]
    var recipeSignatures: Set<String> = []
    /// Every frame this feed has put on screen, for the `near-duplicate-media`
    /// wall. It lives on the state so that each branch of the opening beam
    /// remembers the pictures its own opening showed.
    var shownFrames = FeedRanker.ShownFrames()
    var shownFrameReader: (@Sendable (PostSpec) -> [FeedRanker.ShownFrames.Entry])?

    var postCount: Int {
        heroPostCount + nonHeroPostCount
    }

    /// How many pages a post is drawn as. `add` has no asset store in scope, so
    /// the form ledger gets the count through this closure; nil falls back to the
    /// unpacked arithmetic.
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
