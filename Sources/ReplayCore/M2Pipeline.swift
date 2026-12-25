import Foundation

public struct ReplayPipelineInput: Sendable {
    public var assets: [AssetRecord]
    public var signals: [String: VisionSignals]
    /// P5 sidecar vectors: full-fidelity feature prints keyed by assetID.
    /// When present for an asset they replace the compact 64-d
    /// `VisionSignals.featureVector` in every distance computation (cohesion,
    /// dedupe, event discontinuity). Assets without an entry keep the compact
    /// fallback, so partially filled sidecars degrade gracefully.
    public var fullEmbeddings: [String: [Float]]
    /// The frames themselves, small and grey, for `SameShot`. A frame without
    /// one is judged by its clock and its print.
    public var plates: [String: GreyPlate]
    public var referenceDate: Date
    public var deviceTimeZone: TimeZone
    public var namedPlaces: [String: String]
    /// The owner's own name(s), for the one caption register that needs to
    /// recognise it: a certificate, a programme, a bib. See
    /// `RecognizedTextGate.ownerName`. Empty disables that register.
    public var ownerNames: [String]
    public var musicTracks: [MusicTrack]
    public var feedState: FeedState
    public var configuration: TuningConfiguration
    public var seed: UInt64
    public var sessions: [Session]?
    public var visionAssetBudget: Int?
    /// True once the App has *attempted* Vision on every plannable asset.
    /// Some assets never score (undownloadable or corrupt media); while this
    /// is false they count as pending and hold their clusters back, and once
    /// it is true the streaming-readiness gate stands down so a permanently
    /// unscorable member can no longer hold a real trip hostage forever.
    public var visionScoringComplete: Bool
    /// Pinned statistical population for every distribution-calibrated
    /// threshold (see `CalibrationPopulation`). nil computes the statistics
    /// from the live inputs — the historical behavior, and the right one
    /// whenever the library is fully scored.
    public var calibration: CalibrationPopulation?
    /// Assets the Vision plan must emit before everything else — the
    /// calibration sample, which has to be scored before any feed can be
    /// revealed. Empty leaves the plan's own order untouched.
    public var calibrationFrontloadAssetIDs: [String]
    /// True when `feedState.queue` is a deliberately LOCKED reveal prefix
    /// (see StreamingRevealPolicy) rather than a provisional leftover.
    /// Locked posts survive cluster-bookkeeping churn: only condemned media
    /// removes them, and the opening-diversity repair — built to prune the
    /// old provisional early-open — stands down.
    public var retainedQueueIsLocked: Bool
    /// True when the retained queue is a feed that was finished and is in
    /// somebody's hands, in the order their visit gave it. Its posts leave
    /// only when their media does: the rules about neighbours were settled
    /// when it was ranked, and asking them again of a different order would
    /// throw posts away for standing where the visit put them.
    public var retainedQueueIsFinished: Bool
    /// Assets whose bytes went away after they were scored — an original that
    /// left the device, a fetch that will not complete. Not user intent and
    /// therefore not persisted state: it is transient, host-supplied, and
    /// recomputed every launch, which is why it lives here and not on
    /// `FeedState` beside `hiddenAssetIDs`.
    ///
    /// Enforced in the same two places as `hiddenAssetIDs` so an unshowable
    /// post is *replaced* rather than left as a hole in the feed.
    public var unavailableAssetIDs: Set<String>
    /// The offline gazetteer, loaded once by the host (bundle on the phone,
    /// `ReplayApp/Resources/ReplayGazetteer.bin` on the harness) and lent to
    /// generation. Nil disables place naming and nothing else.
    public var placeNames: PlaceNameResolver?
    /// THE PROPORTIONS OF THE PAGE THIS FEED WILL BE DRAWN ON — width over
    /// height, in points, of the screen the reader swipes.
    ///
    /// Page shape is an input to packing and to composition, so a pipeline that
    /// assumed one phone was planning a feed for a screen that may not exist.
    /// The reference page (the 16 Pro Max this feed was measured on) unless the
    /// host says otherwise, which is what every harness and test gets.
    public var pageAspect: Double

    public init(
        assets: [AssetRecord],
        signals: [String: VisionSignals],
        fullEmbeddings: [String: [Float]] = [:],
        plates: [String: GreyPlate] = [:],
        referenceDate: Date = Date(),
        deviceTimeZone: TimeZone = .current,
        namedPlaces: [String: String] = [:],
        ownerNames: [String] = [],
        musicTracks: [MusicTrack],
        feedState: FeedState = FeedState(),
        configuration: TuningConfiguration = .default,
        seed: UInt64 = 0,
        sessions: [Session]? = nil,
        visionAssetBudget: Int? = nil,
        visionScoringComplete: Bool = false,
        calibration: CalibrationPopulation? = nil,
        calibrationFrontloadAssetIDs: [String] = [],
        retainedQueueIsLocked: Bool = false,
        retainedQueueIsFinished: Bool = false,
        unavailableAssetIDs: Set<String> = [],
        placeNames: PlaceNameResolver? = nil,
        pageAspect: Double = PageShape.referencePageAspect
    ) {
        self.pageAspect = pageAspect
        self.placeNames = placeNames
        self.assets = assets
        self.signals = signals
        self.fullEmbeddings = fullEmbeddings
        self.plates = plates
        // THE FEED IS A FUNCTION OF THE DAY, NOT OF THE INSTANT.
        //
        // This one line is the whole determinism fix, and it is the most
        // important line in this commit. The same binary on the same library
        // produced two different feeds — 174 posts or 181, 22 posts apart —
        // seven times out of eleven and four out of eleven, and the cause was
        // here: `referenceDate` defaulted to `Date()`, resolved to the
        // microsecond, and it is the ONLY continuously-varying input to the
        // whole pipeline. `scoreComponents` turns it into `forgottenAge`
        // (M2Ranking:1414, `ageYears = referenceDate - newest`), a Double that
        // therefore differs in its last digits on every launch. Ranking
        // compares totals with `>`, so any two candidates whose scores sit
        // within that drift trade places at random, and one swap at the
        // selection frontier cascades through packing into a visibly
        // different feed. `rankedOrder` already breaks EXACT ties on
        // candidate id; near-ties had nothing.
        //
        // It is not the hash seed. `SWIFT_DETERMINISTIC_HASHING=1` pins the
        // Dictionary iteration order — verified: the sidecar sample print at
        // the top of `diag.txt` and the junk-attribution line both go stable
        // under it — and the feed still flipped 5/1. Pinning the reference
        // date instead gives 6/6 identical, with and without that flag.
        //
        // Rounding DOWN to the start of the device's day is the honest
        // resolution, not a trick to hide the sensitivity: every consumer of
        // this date asks a question measured in days or years — how forgotten
        // is this, how old is this, how long since we showed it — and
        // answering to the microsecond is false precision that buys nothing
        // and costs reproducibility. The feed still moves on: tomorrow's
        // launch gets tomorrow's date. Two launches on one afternoon get one
        // feed, which is what a reader expects and what every A/B this
        // project runs has silently assumed since the beginning.
        //
        // This is deliberately at the PIPELINE ENTRY rather than at the
        // ranking site. Lens discovery, promise prioritisation, cohesion and
        // generation all read `input.referenceDate` too; quantising one
        // consumer would leave the others free to drift.
        self.referenceDate = ReplayMath.calendar(timeZone: deviceTimeZone)
            .startOfDay(for: referenceDate)
        self.deviceTimeZone = deviceTimeZone
        self.namedPlaces = namedPlaces
        self.ownerNames = ownerNames
        self.musicTracks = musicTracks
        self.feedState = feedState
        self.configuration = configuration
        self.seed = seed
        self.sessions = sessions
        self.visionAssetBudget = visionAssetBudget
        self.visionScoringComplete = visionScoringComplete
        self.calibration = calibration
        self.calibrationFrontloadAssetIDs = calibrationFrontloadAssetIDs
        self.retainedQueueIsLocked = retainedQueueIsLocked
        self.retainedQueueIsFinished = retainedQueueIsFinished
        self.unavailableAssetIDs = unavailableAssetIDs
    }

    /// Signals with sidecar vectors substituted in. All downstream distance
    /// math is dimension-agnostic, so full vectors flow through cohesion,
    /// dedupe, and segmentation without any call-site changes.
    func resolvedSignals() -> [String: VisionSignals] {
        guard !fullEmbeddings.isEmpty else { return signals }
        var resolved = signals
        for (assetID, vector) in fullEmbeddings {
            guard var signal = resolved[assetID], !vector.isEmpty else { continue }
            signal.featureVector = vector.map(Double.init)
            resolved[assetID] = signal
        }
        return resolved
    }

    /// This input with every stage-independent substitution already made: the
    /// sidecar embeddings folded into the signals, and the camera-header gap
    /// resolved by `CameraHeaderPrior`.
    ///
    /// IT IS ONE FUNCTION BECAUSE THERE IS MORE THAN ONE DOOR. The prior was
    /// originally fitted inside `run` alone, so `refresh` — which regenerates a
    /// single post from the same library — faced a DIFFERENT wall than the pass
    /// that built the feed: the lenient `condemnBar` and the 0.5 midpoint came
    /// back for one post only, and a shuffled post could be judged by rules its
    /// neighbours were never judged by. `EvaluationHarness` had the same hole.
    /// Normalisation that any entry point can forget is normalisation that will
    /// be forgotten, so both doors now call this and nothing else.
    ///
    /// On a fully-attested library — every loop library, and the reference
    /// generation — the prior returns `nil` and this is exactly
    /// `resolvedSignals()`, which is why the feed does not move.
    func normalized() -> ReplayPipelineInput {
        var input = self
        input.signals = resolvedSignals()
        input.assets = CameraClocks.corrected(input.assets, signals: input.signals)
        guard let prior = CameraHeaderPrior(
            assets: input.assets, configuration: input.configuration
        ) else { return input }
        input.assets = prior.applied(to: input.assets)
        // The pinned calibration is a second array holding the same records;
        // leaving it unstamped would give the percentile population a
        // different view of the roll than the pipeline has.
        input.calibration = input.calibration.map { population in
            CalibrationPopulation(
                assets: prior.applied(to: population.assets),
                signals: population.signals
            )
        }
        return input
    }

    /// Label compatibility for App clients that naturally call these `tracks`
    /// and `state`.
    public init(
        assets: [AssetRecord],
        sessions: [Session]? = nil,
        signals: [String: VisionSignals],
        tracks: [MusicTrack],
        state: FeedState = FeedState(),
        namedPlaces: [String: String] = [:],
        referenceDate: Date = Date(),
        deviceTimeZone: TimeZone = .current,
        configuration: TuningConfiguration = .default,
        seed: UInt64 = 0,
        visionAssetBudget: Int? = nil
    ) {
        self.init(
            assets: assets,
            signals: signals,
            referenceDate: referenceDate,
            deviceTimeZone: deviceTimeZone,
            namedPlaces: namedPlaces,
            musicTracks: tracks,
            feedState: state,
            configuration: configuration,
            seed: seed,
            sessions: sessions,
            visionAssetBudget: visionAssetBudget
        )
    }
}

public struct ReplayPipelineOutput: Sendable {
    public var state: FeedState
    public var sessions: [Session]
    /// v4 atoms the run segmented (empty on the legacy path).
    public var events: [CaptureEvent] = []
    public var lensClusters: [ClusterCandidate]
    public var cohesiveClusters: [ClusterCandidate]
    public var candidates: [PostCandidate]
    public var decisions: [AssetDecision]
    public var promisePlan: VisionPromisePlan
    /// The subset the App still needs to score, in Core-selected order.
    public var pendingVisionAssetIDs: [String]
    /// Clusters with enough actual signals to generate at least one candidate.
    public var readyClusterIDs: [String]
    /// DIAGNOSIS ONLY (ct2): the cohesive clusters that actually survived
    /// `prioritizedGenerationClusters` and were handed to generation, in the
    /// order they were handed over. The told/untold sort plus the
    /// `postGenerationMaximumClusters` cap live there, and a cluster that
    /// falls off that cap can never produce a candidate however complete the
    /// index has become — which is one of the five candidate mechanisms this
    /// worktree exists to price.
    public var generationClusterIDs: [String] = []
    public var preparedPosts: [PreparedPost]
    /// Flat compatibility surface consumed by the evaluator and inspector.
    public var ranking: [RankingBreakdown]
    public var rankingResult: RankingResult
    public var dedupeResult: DedupeResult
    public var stageTimings: [String: TimeInterval]
    public var pipelineErrors: [String]

    public init(
        state: FeedState,
        sessions: [Session],
        events: [CaptureEvent] = [],
        lensClusters: [ClusterCandidate],
        cohesiveClusters: [ClusterCandidate],
        candidates: [PostCandidate],
        decisions: [AssetDecision],
        promisePlan: VisionPromisePlan,
        pendingVisionAssetIDs: [String],
        readyClusterIDs: [String],
        generationClusterIDs: [String] = [],
        preparedPosts: [PreparedPost],
        rankingResult: RankingResult,
        dedupeResult: DedupeResult,
        stageTimings: [String: TimeInterval],
        pipelineErrors: [String] = []
    ) {
        self.state = state
        self.sessions = sessions
        self.events = events
        self.lensClusters = lensClusters
        self.cohesiveClusters = cohesiveClusters
        self.candidates = candidates
        self.decisions = decisions
        self.promisePlan = promisePlan
        self.pendingVisionAssetIDs = pendingVisionAssetIDs
        self.readyClusterIDs = readyClusterIDs
        self.generationClusterIDs = generationClusterIDs
        self.preparedPosts = preparedPosts
        self.ranking = rankingResult.explanations
        self.rankingResult = rankingResult
        self.dedupeResult = dedupeResult
        self.stageTimings = stageTimings
        self.pipelineErrors = pipelineErrors
    }
}

/// Which generation of pipeline RULES minted a queue. Bumped whenever a
/// change alters what posts EXIST or which frames they hold — grouping,
/// walls, budgets, caps — never for caption-only or ranking-order changes,
/// which retained posts pick up on their own. Epoch 2 is the 2026-08-15
/// convergence: the occasion telling budget, chapters-own-their-cluster,
/// the sitting law at every door, and the probed-foreign wall. Epoch 3 is
/// the witness night: the ForeignWitness doctrine (probe-rescue qualifier
/// + the acquired-set lane), the blur arm, editor trims at full member
/// coverage, verdict-at-the-mint, fold-needs-room, the era-bound catalogue
/// fold, and the video cap holding at every absorption door. Epoch 4 is
/// the mid-pass reckoning: a queue minted while the walls were blind
/// (unprobed headers, evidence-based arming absent, the rescue door open
/// to nil) is frozen at its worst moment — published posts are pinned and
/// nothing re-judges them — so the fixed rules must retire it whole and
/// re-derive from the now-complete evidence. Epoch 5 is the audit night
/// (2026-08-21): whole partitions survive the mint (the pacing cut moved
/// to a group boundary, the kind draw floor), clips are convicted only on
/// positive evidence (the 10cc law) and experience-moments win their
/// seats, the form register reads the drawn page, and the mint judges by
/// the same court as the exit — a queue minted before any of that holds
/// posts those rules would not mint, so it retires whole. Epoch 6 is the
/// night the caption became a time and a place (2026-08-21): the ruling
/// itself is caption-only and would retire nothing, but
/// `captionNamesNothing` is redefined from a vocabulary test over a
/// sentence to a fact — does this post print a place — and that flag is
/// read by `mutedHero` and by all four arms of `OpenerGuard`, so a queue
/// minted under the old definition holds posts and an opening order
/// tonight's ranking would not choose. It retires whole; the frames are
/// re-ranked, not re-scanned. Epoch 7 is the photoshoot-and-scroll night
/// (2026-08-22): a shoot's distinct shots ship together where the old
/// queue holds them scattered as solo heroes, the coherence clock stopped
/// being a calendar, bags stopped taking frames from told sittings, and a
/// queue minted under the old laws holds exactly the posts the owner
/// convicted from his chair. It retires whole; re-rank, never re-scan.
/// Epoch 8 is the finishing run (2026-12-24): photographs of papers and cards
/// are refused before anything can vouch for them, and a queue minted earlier
/// may be holding one. Places are named by the new ladder too (`PlaceNamer`),
/// and a retained post would go on printing the district it was given. No shot
/// is up twice either, and an older queue was never asked.
public enum PipelineRules {
    public static let epoch = 8

    /// Whether this feed state's retained queue is about to be retired whole.
    ///
    /// Asked twice, from two sides, which is why it is a function: the pipeline
    /// asks it to DO the retirement, and the App asks it a moment earlier to
    /// record that one is coming (`queue.retired` in the first-open trace) —
    /// the reader's position, the posts they had read and the feed they closed
    /// the app on all disappearing in one assignment, which until now happened
    /// without a word anywhere. Two hand-written copies of the condition would
    /// be a trace that lies the first time the rule moves.
    public static func retiresQueue(_ feedState: FeedState) -> Bool {
        !RuleSwitches.isDisabled("stream.rulesEpoch")
            && (feedState.rulesEpoch ?? 0) != epoch
    }
}

public enum ReplayPipeline {
    /// Executes the pure Core pipeline. Invalid music is reported in
    /// `pipelineErrors` and yields no new posts rather than crashing a streaming
    /// indexing session; the stricter manifest/matcher APIs remain throwing.
    ///
    /// - Parameter onStage: called with each stage's name as that stage
    ///   finishes, on whatever thread the run is on.
    ///
    ///   THE ONLY THING THIS RUN SAYS WHILE IT IS RUNNING, and it exists
    ///   because of what the silence cost. The App's pass carries a heartbeat
    ///   that its watchdog reads to tell a working pass from a hung one, and a
    ///   rebuild is a single synchronous call on a detached task: from the
    ///   heartbeat's point of view the whole pipeline is one held breath. On
    ///   2026-08-19 a pass tail with no beats in it was declared a hang and
    ///   cancelled seven seconds from completion. `timings` already answers
    ///   "how long did each stage take" — after the fact, which is the wrong
    ///   tense for a liveness question, so the same ten boundaries are
    ///   announced as they pass.
    ///
    ///   This is deliberately a progress signal and not a cancellation one:
    ///   Core stays pure, the callback returns nothing, and a run that ignores
    ///   it (every harness, every test, every simulator) behaves exactly as it
    ///   always has.
    public static func run(
        _ rawInput: ReplayPipelineInput,
        onStage: (@Sendable (String) -> Void)? = nil
    ) -> ReplayPipelineOutput {
        var timings: [String: TimeInterval] = [:]
        var errors: [String] = []
        // One helper so a stage can never be timed without also being
        // announced — the pair that drifted apart is the pair that lied.
        func finishStage(_ name: String, since start: TimeInterval) {
            timings[name] = ProcessInfo.processInfo.systemUptime - start
            onStage?(name)
        }

        // Sidecar embeddings substituted once, and the camera-header gap
        // resolved once, before any stage reads either. See `normalized()` for
        // why this is a shared function rather than two lines here.
        let input = rawInput.normalized()

        let prefilterStart = ProcessInfo.processInfo.systemUptime
        let prefilter = MetadataPrefilter.run(
            assets: input.assets,
            exclusions: MetadataExclusions(feedState: input.feedState),
            configuration: input.configuration
        )
        finishStage("metadataPrefilter", since: prefilterStart)
        let includedAssetIDs = Set(prefilter.includedAssets.map(\.stableID))
        // A pinned calibration estimates each stage's statistic, so it must
        // mirror each stage's population: the dedupe floor is computed over
        // prefiltered assets, so the sample is cut to the prefiltered slice
        // here (raw-library samples skew every percentile downward with junk
        // the real populations never contain). The generation/hero slice is
        // cut again after dedupe below.
        let prefilterCalibration = input.calibration.map { population in
            CalibrationPopulation(
                assets: population.assets.filter {
                    includedAssetIDs.contains($0.stableID)
                },
                signals: population.signals
            )
        }
        let includedAssetsByID = Dictionary(
            uniqueKeysWithValues: prefilter.includedAssets.map { ($0.stableID, $0) }
        )
        var workingFeedState = input.feedState
        // THE LOCK IS A PROMISE, NOT A PROPOSAL.
        //
        // When `retainedQueueIsLocked` the retained queue is not a hint about
        // last time's ranking — it is the feed the reader is holding, and its
        // head is the part they have already looked at (StreamingReveal's
        // `revealedPostIDs`, in their shown order). The simulator's retained
        // array IS that prefix; the app's is the whole persisted queue with
        // the read prefix at the front, which is why `seenPostIDs` below
        // decides who the promise is actually made to.
        // Measured on the owner's roll with a scrolling reader, the discretionary
        // repairs below evicted 2-5 of those per rerun for adjacency, cooldown
        // and hero-share reasons that had nothing to do with the media still
        // being there; the candidate generator then rebuilt the very same post
        // id and ranking dropped it 60-160 positions further down. The reveal
        // policy prunes by SET membership, so it kept the post at its old index
        // while the feed carried it somewhere else, and every locked position
        // after that one was misaligned for the rest of the pass. That is why
        // "locked prefix intact at end" was false in every configuration.
        //
        // So a locked post now leaves for one reason only: its media is gone
        // (excluded, hidden, condemned by the walls or deduped away). It is
        // never re-ranked, never re-admitted at a new position, and never
        // evicted by a rule about shape.
        // THE RULES ARE PART OF THE POST. A retained queue accumulates posts
        // exactly as older builds minted them: reruns re-filter members and
        // captions are re-stamped in place, but a post's GROUPING is
        // frozen at mint — so a queue carried across rule changes shows
        // yesterday's defects beside today's fixes (the audited device queue
        // held five tellings of one concert, a ten-frame dog burst and a
        // seven-take carousel, every one already impossible to re-mint).
        // When the epoch differs the WHOLE retained queue retires and this
        // very run re-mints it under the rules that now hold. Two narrower
        // keys were tried first and both were wrong on the measured device
        // state: `revealedPostIDs` covers the queue long before anyone
        // scrolls (would retire nothing), and `seenDepth` was 190 of 243 —
        // keeping the reader's whole scroll history preserves exactly the
        // defective posts an epoch bump exists to replace. The stability
        // the reveal PROMISES is in-session — nothing moves under the
        // reader's thumb, which the lock still guarantees — not day-to-day
        // museum sameness: refresh novelty is a feature this product tests
        // for. `tellingHistory`, likes and hides all survive on their own
        // fields, so the re-minted feed still knows what has been told.
        // THE EPOCH OUTRANKS THE LOCK — the owner's own verdict, verbatim:
        // "who cares about a feed built on the wrong things". The lock's
        // promise is that a feed never moves under the reader mid-session,
        // and an epoch bump is not that: it fires exactly once per rules
        // generation, at the first rerun after an install that already
        // relaunched the app. Waiting for the pass to complete was tried
        // first and protects precisely the posts the bump exists to
        // replace, for hours, on the argument that a museum of wrong
        // groupings deserves stability. It does not. Scoring is untouched —
        // signals are evidence, not rules — so the re-mint uses every frame
        // scored so far and keeps improving as the pass grinds on.
        if PipelineRules.retiresQueue(workingFeedState) {
            workingFeedState.queue = []
            workingFeedState.rulesEpoch = PipelineRules.epoch
        }
        let lockIsAPromise = input.retainedQueueIsLocked
            && input.configuration.streamingLockIsAPromise
            && !RuleSwitches.isDisabled("stream.lockIsAPromise")
        let lockedInputIDs: Set<String> = lockIsAPromise
            ? Set(input.feedState.queue.map(\.id))
            : []
        // THE WAIVER BELONGS TO WHAT THE READER HAS SEEN (rank.lockIsTheSeenPrefix).
        //
        // `repairRetainedQueue` waives the quality guards — telling limits,
        // recipe dedup, per-asset caps, the hero fraction, adjacency and
        // cooldown — for every id it is handed. That waiver is bought by one
        // argument and one only: it is not a repair when the reader has
        // already read it. The argument covers the read prefix. It does not
        // cover the six hundredth post of a settled queue nobody has ever
        // scrolled to, and handing the whole queue over was waiving the
        // guards across hundreds of posts on the strength of an argument
        // about a handful.
        //
        // Nothing here noticed for as long as the lock was dead. The app
        // locks on every settled pass (`!feedIsProvisional`), so the waiver
        // has always been whole-queue on paper — but the retained queue was
        // being retired on every single run by an epoch stamp that never
        // reached disk, so `protectedIDs` was held against an empty array.
        // Carrying the epoch (`FeedState.carryingPipelineResult`) made the
        // queue survive, and the waiver went live at full width the same
        // day. This is that width corrected, not a new policy.
        //
        // WHO COUNTS AS SEEN, in preference order:
        //   1. `streamingReveal.revealedPostIDs` while a reveal lock exists.
        //      It is the reveal's own record of what has been shown — the
        //      reader's depth plus the lookahead margin — and it is exactly
        //      the set `StreamingRevealPolicy.pinned` puts back in front,
        //      so the posts the app pins are the posts the repair spares.
        //   2. Once the reveal has retired (`nil`, i.e. the settled feed the
        //      app locks by `!feedIsProvisional`), the tellings banked as
        //      `wasSeen`. That flag is written in one place — the reader's
        //      page turn, through `RefreshEngine.markSeen` — it is sticky,
        //      and it survives the reveal it was recorded under. Its
        //      identity is the telling's identity, the (seed, opening asset)
        //      pair the history has always deduped on.
        // `lastShownPositions` was the other candidate and it is NOT
        // seen-evidence: this very function rewrites the whole map from
        // queue POSITIONS three times a run (below, and after each later
        // repair), so it says where the pipeline put an asset, not where a
        // reader reached it. Every asset in a 600-post queue has an entry
        // before anyone opens the app.
        //
        // Disabled, the waiver goes back to the entire retained queue,
        // exactly as it behaved before this line existed.
        let repairProtectedIDs = repairProtectedIDs(
            lockedInputIDs: lockedInputIDs,
            feedState: input.feedState,
            scopeToSeen: !RuleSwitches.isDisabled("rank.lockIsTheSeenPrefix")
        )
        // The two exclusions the App used to apply by itself, now applied by
        // whoever builds the queue. Both are "the media is gone" in the sense
        // the lock comment above means it, so both outrank the lock.
        let hiddenPostIDs = workingFeedState.hiddenPostIDs ?? []
        let unavailableAssetIDs = input.unavailableAssetIDs
        let hiddenStories = RuleSwitches.isDisabled("rank.hiddenStoryBarsSiblings")
            ? ReaderChoices() : workingFeedState.readerChoices
        workingFeedState.queue = workingFeedState.queue.filter { post in
            guard !hiddenPostIDs.contains(post.id) else { return false }
            return post.orderedAssetIDs.allSatisfy {
                includedAssetIDs.contains($0) && !unavailableAssetIDs.contains($0)
            }
        }
        workingFeedState.queue = repairRetainedQueue(
            workingFeedState.queue,
            configuration: input.configuration,
            protectedIDs: repairProtectedIDs,
            isFinished: input.retainedQueueIsFinished
        )
        workingFeedState.lastShownPositions = [:]
        for (position, post) in workingFeedState.queue.enumerated() {
            for assetID in post.orderedAssetIDs {
                workingFeedState.lastShownPositions[assetID] = position
            }
        }

        let sessionStart = ProcessInfo.processInfo.systemUptime
        let sessions: [Session]
        if let supplied = input.sessions {
            sessions = filteredSessions(
                supplied,
                includedAssets: prefilter.includedAssets,
                configuration: input.configuration,
                deviceTimeZone: input.deviceTimeZone
            )
        } else {
            sessions = SessionClusterer.cluster(
                prefilter.includedAssets,
                configuration: input.configuration,
                deviceTimeZone: input.deviceTimeZone
            )
        }
        finishStage("sessionClustering", since: sessionStart)

        // Dedupe runs before segmentation so events can exclude what the
        // walls rejected: a junked passport shot used to stay inside its trip
        // event and ride into the recap even though its own disposition said
        // junk. Unscored assets stay in (pendingVision is not a verdict) —
        // streaming bootstrap still needs them clustered and planned.
        let dedupeStart = ProcessInfo.processInfo.systemUptime
        let dedupe = CoreDedupePolicy.run(
            assets: prefilter.includedAssets,
            sessions: sessions,
            signals: input.signals,
            configuration: input.configuration,
            calibration: prefilterCalibration,
            plates: input.plates
        )
        finishStage("dedupe", since: dedupeStart)
        let rejectedAssetIDs = Set(
            dedupe.decisions.compactMap { decision -> String? in
                switch decision.disposition {
                case .junk, .deduped: return decision.assetID
                default: return nil
                }
            }
        )
        // A TWIN THAT ARRIVES LATE DOES NOT TAKE A POST AWAY.
        //
        // Dedupe keeps one of two near-identical frames, and on a scan that is
        // still running the better one can turn up after the other has been
        // shown. The post that was shown keeps its photograph. The newcomer is
        // the same shot, so it is the one that stays out of the feed.
        let shownPostIDs = RuleSwitches.isDisabled("stream.shownOutlivesTwin")
            ? [] : repairProtectedIDs
        let shownAssetIDs = Set(
            workingFeedState.queue
                .filter { shownPostIDs.contains($0.id) }
                .flatMap(\.orderedAssetIDs)
        )
        var shownTwinIDs: Set<String> = []
        var alreadyShownShotIDs: Set<String> = []
        for decision in dedupe.decisions where shownAssetIDs.contains(decision.assetID) {
            guard case .deduped(let keeper) = decision.disposition else { continue }
            shownTwinIDs.insert(decision.assetID)
            if !shownAssetIDs.contains(keeper) { alreadyShownShotIDs.insert(keeper) }
        }
        let eventAssets = prefilter.includedAssets.filter {
            !rejectedAssetIDs.contains($0.stableID)
                && !alreadyShownShotIDs.contains($0.stableID)
        }
        // The generation/hero anchors' real population is the dedupe
        // survivors, so the calibration slice follows the same cut. Sample
        // members are scored before the feed opens, so their junk verdicts
        // are final from the first streamed pass — the slice is stable.
        let survivorCalibration = prefilterCalibration.map { population in
            CalibrationPopulation(
                assets: population.assets.filter {
                    !rejectedAssetIDs.contains($0.stableID)
                },
                signals: population.signals
            )
        }

        // v4: segment the timeline into capture events before any lens runs.
        let eventStart = ProcessInfo.processInfo.systemUptime
        let events: [CaptureEvent]
        if input.configuration.useEventLenses {
            events = EventSegmenter.segment(
                assets: eventAssets,
                sessions: sessions,
                signals: input.signals,
                configuration: input.configuration,
                deviceTimeZone: input.deviceTimeZone
            )
        } else {
            events = []
        }
        finishStage("eventSegmentation", since: eventStart)

        let lensStart = ProcessInfo.processInfo.systemUptime
        let lensContext = LensContext(
            assets: eventAssets,
            sessions: sessions,
            events: events,
            signals: input.signals,
            referenceDate: input.referenceDate,
            deviceTimeZone: input.deviceTimeZone,
            namedPlaces: input.namedPlaces,
            configuration: input.configuration,
            calibration: survivorCalibration
        )
        let engine = input.configuration.useEventLenses
            ? LensEngine(lenses: LensEngine.eventLenses)
            : LensEngine()
        let lensClusters = engine.discover(in: lensContext)
        finishStage("lensDiscovery", since: lensStart)

        let promiseStart = ProcessInfo.processInfo.systemUptime
        // Always retain the complete policy order for replays/checkpoints. The
        // pending view below subtracts already-scored signals for the App.
        let promisePlan = VisionPromisePrioritizer.plan(
            clusters: lensClusters,
            assets: prefilter.includedAssets,
            referenceDate: input.referenceDate,
            alreadyScoredAssetIDs: Set(input.signals.keys),
            assetBudget: input.visionAssetBudget,
            configuration: input.configuration,
            frontloadAssetIDs: input.calibrationFrontloadAssetIDs
        )
        let pendingVisionAssetIDs = promisePlan.orderedAssetIDs
        finishStage("promisePrioritization", since: promiseStart)

        let visionAvailableIDs = Set(dedupe.availableAssetIDs)
            .subtracting(alreadyShownShotIDs)
        // On an incremental pass, a former recipe may become utility/sub-floor
        // junk or a collapsed sibling once more signals arrive. Conservatively
        // remove that recipe; regeneration can use the keeper without silently
        // rewriting a frozen recipe or creating a new cooldown collision.
        // A finished feed keeps them: a photograph taken today does not take
        // a story away because the two look alike.
        if input.retainedQueueIsFinished {
            workingFeedState.queue = PersonalDocument.removed(
                from: workingFeedState.queue, signals: input.signals
            )
        } else {
            workingFeedState.queue = workingFeedState.queue.filter { post in
                post.orderedAssetIDs.allSatisfy {
                    visionAvailableIDs.contains($0)
                        || (shownPostIDs.contains(post.id) && shownTwinIDs.contains($0))
                }
            }
        }
        workingFeedState.queue = repairRetainedQueue(
            workingFeedState.queue,
            configuration: input.configuration,
            protectedIDs: repairProtectedIDs,
            isFinished: input.retainedQueueIsFinished
        )
        workingFeedState.lastShownPositions = [:]
        for (position, post) in workingFeedState.queue.enumerated() {
            for assetID in post.orderedAssetIDs {
                workingFeedState.lastShownPositions[assetID] = position
            }
        }

        let cohesionStart = ProcessInfo.processInfo.systemUptime
        let available = visionAvailableIDs
        let actuallyScored = Set(input.signals.keys)
        let scoredAvailable = available.intersection(actuallyScored)
        // A one-asset cluster clears the readiness wall below trivially: it has
        // no unscored members, so it is short of nothing. But "this cluster is
        // complete" is not "this moment is complete" — the frame's siblings sit
        // in other clusters, or in no cluster at all, still unjudged. That gap
        // is how a Keflavik morning with one frame scored and eight pending
        // published as a single card mid-pass. See
        // `PostCandidateGenerator.holdHeroesAwaitingSiblings`, which is the
        // same rule applied to the candidates; this one keeps the material out
        // of cohesion and generation as well, so a moment that is going to be
        // told properly in ten minutes does not spend generation budget being
        // told wrongly now.
        let momentJudgement: PostCandidateGenerator.MomentJudgement? = {
            guard !input.visionScoringComplete,
                  !RuleSwitches.isDisabled("gen.heroAwaitsSiblings")
            else { return nil }
            return PostCandidateGenerator.momentsAwaitingJudgement(
                // THE SURVIVORS, which is what generation groups too — the two
                // stages must not disagree about which moments are finished.
                // A pending frame the walls or the dedupe already rejected is
                // not a sibling that can ever join this post, so a moment whose
                // only unjudged frames are condemned ones is finished, and
                // waiting for it would be waiting for nothing.
                assets: eventAssets,
                judgedAssetIDs: actuallyScored,
                configuration: input.configuration
            )
        }()
        var heldSingleAssetClusters = 0
        let readinessJudged = lensClusters.map { cluster -> (cluster: ClusterCandidate?, held: Bool) in
            var cluster = cluster
            // This is the streaming boundary: missing signals remain in the
            // promise plan, but cannot leak into published posts.
            let scoredMembers = cluster.assetIDs.filter { scoredAvailable.contains($0) }
            guard !scoredMembers.isEmpty else { return (nil, false) }
            // A cluster with a partially scored membership may only publish once
            // enough of its eligible assets carry real signals. Judging a long
            // trip on its first handful of decoded thumbnails produces the
            // incoherent early groupings this fraction exists to prevent.
            let unscoredCount = cluster.assetIDs.reduce(into: 0) {
                if !actuallyScored.contains($1) { $0 += 1 }
            }
            if unscoredCount > 0, !input.visionScoringComplete {
                let eligibleCount = scoredMembers.count + unscoredCount
                let required = min(
                    Int(
                        (ReplayMath.clamp01(
                            input.configuration.streamingClusterReadyFraction
                        ) * Double(eligibleCount)).rounded(.up)
                    ),
                    max(1, input.configuration.streamingClusterReadyMaximumAssets)
                )
                guard scoredMembers.count >= required else { return (nil, false) }
            }
            cluster.assetIDs = scoredMembers
            // The trivial pass: everything this cluster can publish is one
            // frame, and that frame's moment is still being looked at.
            if let momentJudgement, scoredMembers.count == 1, unscoredCount == 0,
               momentJudgement.isAwaiting(scoredMembers[0]) {
                heldSingleAssetClusters += 1
                return (cluster, true)
            }
            return (cluster, false)
        }
        // Feed-empty protection, the coarse half. Releasing here is what gives
        // generation something to release FROM — the fine-grained decision, in
        // candidates rather than clusters, is
        // `holdHeroesAwaitingSiblings`. Oldest moment first, so the release is
        // deterministic and spends the least recent material first.
        var releasedClusterIDs: Set<String> = []
        let readyCount = readinessJudged.filter { $0.cluster != nil && !$0.held }.count
        if heldSingleAssetClusters > 0,
           readyCount < input.configuration.streamingRevealMinimumPosts,
           let momentJudgement {
            let shortfall = input.configuration.streamingRevealMinimumPosts - readyCount
            let heldClusters = readinessJudged.compactMap { entry -> ClusterCandidate? in
                entry.held ? entry.cluster : nil
            }
            releasedClusterIDs = Set(
                heldClusters.sorted { left, right in
                    let leftMoment = left.assetIDs.first
                        .flatMap { momentJudgement.momentIndexByAssetID[$0] } ?? Int.max
                    let rightMoment = right.assetIDs.first
                        .flatMap { momentJudgement.momentIndexByAssetID[$0] } ?? Int.max
                    if leftMoment != rightMoment { return leftMoment < rightMoment }
                    if left.confidence != right.confidence {
                        return left.confidence > right.confidence
                    }
                    return left.id < right.id
                }
                .prefix(shortfall)
                .map(\.id)
            )
        }
        // Rebuilt in the original cluster order: everything downstream that
        // tie-breaks reads this sequence, so a held-then-released cluster goes
        // back where it was.
        let signalReadyClusters = readinessJudged.compactMap { entry -> ClusterCandidate? in
            guard let cluster = entry.cluster else { return nil }
            if entry.held, !releasedClusterIDs.contains(cluster.id) { return nil }
            return cluster
        }
        let judgements = CohesionJudge.judge(
            clusters: signalReadyClusters,
            signals: input.signals,
            configuration: input.configuration
        )
        let cohesiveClusters = judgements.flatMap(\.clusters)
        let selectableByCluster = Dictionary(
            uniqueKeysWithValues: cohesiveClusters.map { cluster in
                (
                    cluster.id,
                    Set(cluster.assetCohesion.filter { !$0.isDemoted }.map(\.assetID))
                )
            }
        )
        workingFeedState.queue = workingFeedState.queue.filter { post in
            // A locked post outlives its cluster's bookkeeping: the cluster
            // may have been absorbed or renamed, and a cohesion demotion is a
            // judgement that moves as signals arrive — neither is the media
            // going away, which was already enforced above. Provisional
            // leftovers still die here.
            //
            // WHOLE-QUEUE ON PURPOSE, unlike the repair waiver above. This
            // clause is not a quality guard being waived — it is the answer
            // to "is the media still there", and the honest answer for an
            // unread retained post is the same as for a read one: yes, the
            // cluster was merely renamed or a member demoted. Narrowing it
            // to the seen prefix would DELETE unread posts outright rather
            // than subject them to the shape rules, which is a different and
            // much harsher change than the one this scoping makes.
            if lockIsAPromise, lockedInputIDs.contains(post.id) { return true }
            guard let selectable = selectableByCluster[post.provenance.clusterID] else {
                return input.retainedQueueIsLocked
            }
            return post.orderedAssetIDs.allSatisfy { selectable.contains($0) }
        }
        workingFeedState.queue = repairRetainedQueue(
            workingFeedState.queue,
            configuration: input.configuration,
            protectedIDs: repairProtectedIDs,
            isFinished: input.retainedQueueIsFinished
        )
        if !input.retainedQueueIsLocked {
            workingFeedState.queue = repairOpeningPrefix(
                workingFeedState.queue,
                assetsByID: includedAssetsByID,
                availableLenses: Set(cohesiveClusters.map(\.lens)),
                timeZone: input.deviceTimeZone,
                configuration: input.configuration
            )
        }
        workingFeedState.lastShownPositions = [:]
        for (position, post) in workingFeedState.queue.enumerated() {
            for assetID in post.orderedAssetIDs {
                workingFeedState.lastShownPositions[assetID] = position
            }
        }
        finishStage("cohesion", since: cohesionStart)

        let generationStart = ProcessInfo.processInfo.systemUptime
        // Dedupe survivors only. Generation paths that scan the raw pool
        // directly — day backfill, exceptional-frame heroes — were the leak
        // by which condemned frames still shipped: a frame the walls or the
        // probe had already called junk could ride into a post whose cluster
        // never contained it. With the prefilter passing metadata suspects
        // through for pixel judgement, that leak widened from an oddity into
        // 35 shipped screenshots, so the pool is now filtered where every
        // stage downstream can inherit the guarantee.
        // Plates of survivors only: two captures of one app's screen line up
        // as well as two takes of a sunset. And of the twins a shown post
        // kept, or the last look could not see what is already in front of
        // the reader.
        let sameShot = SameShot.Context(
            assets: includedAssetsByID,
            signals: input.signals,
            configuration: input.configuration,
            plates: input.plates.filter {
                visionAvailableIDs.contains($0.key) || shownTwinIDs.contains($0.key)
            }
        )
        // THE PLACES, over the whole eligible library and not over
        // `eventAssets`.
        //
        // "How many days of my life happened here" is a question about a
        // life, and `eventAssets` is the dedupe-and-junk survivor pool: a day
        // whose only frames were bursts or screenshots leaves it entirely.
        // Counting places over the survivors answers "how many days of my
        // FEED happened here", and measured, that lost more than half the
        // days at home and pushed a regular place out of the regular band.
        let places = PlaceIdentity.build(
            assets: prefilter.includedAssets,
            deviceTimeZone: input.deviceTimeZone
        )
        let placeNamer = Self.placeNamer(
            for: input, over: prefilter.includedAssets, places: places
        )
        let generationContext = PostGenerationContext(
            assets: eventAssets,
            signals: input.signals,
            referenceDate: input.referenceDate,
            deviceTimeZone: input.deviceTimeZone,
            namedPlaces: input.namedPlaces,
            ownerNames: input.ownerNames,
            configuration: input.configuration,
            baseSeed: input.seed,
            events: events,
            calibration: survivorCalibration,
            placeIdentity: places,
            downloadSessionAssetIDs: Set(dedupe.downloadSessionAssetIDs),
            placeNamer: placeNamer,
            sameShot: sameShot
        )
        // The lone-card pixel bar is derived from the library rather than
        // configured, so it has to be readable after the fact — a bar nobody
        // can see is a bar nobody can reproduce.
        print("lone-card long-side bar: \(generationContext.lonePostLongSideBar)"
              + " (library large long side \(generationContext.largeLongSide),"
              + " absolute \(input.configuration.lonePostMinimumLongSide))")
        let generationClusters = prioritizedGenerationClusters(
            cohesiveClusters,
            feedState: workingFeedState,
            limit: generationClusterLimit(
                cohesiveClusterCount: cohesiveClusters.count,
                configuration: input.configuration
            )
        )
        // Whatever the compute ceiling still holds back is WAITING, not
        // missing — see `deferredGenerationAssetIDs`. Handing the set to the
        // fill pass is what stops a deferral from being spent as a lone card.
        let deferredAssetIDs = deferredGenerationAssetIDs(
            cohesive: cohesiveClusters,
            admitted: generationClusters
        )
        // OUTERMOST on purpose: every arm below mints one-frame candidates —
        // generation's hero, the leftover-frame residue, the uncovered-day
        // stand-in, a subject collection that found one frame — and the rule is
        // about the SHAPE that reaches the reader, not about which arm made it.
        let candidates = PostCandidateGenerator.suppressChapterShadows(
            PostCandidateGenerator.holdHeroesAwaitingSiblings(
            PostCandidateGenerator.suppressRedundantHeroes(
            PostCandidateGenerator.collectRecurringSubjects(
            PostCandidateGenerator.fillLeftoverFrames(
            PostCandidateGenerator.collapseScenerydays(
                PostCandidateGenerator.fillUncoveredDays(
                    PostCandidateGenerator.generate(
                        // G0 — THE DAY POOLS ITS FRAMES, before the draw and
                        // not after it. `claimedElsewhere` is every cohesive
                        // cluster's membership, so a frame the compute ceiling
                        // DEFERRED is never spent as somebody else's pool
                        // frame: a deferral is waiting, not loose.
                        clusters: PostCandidateGenerator.poolLooseDayFrames(
                            generationClusters,
                            claimedElsewhere: Set(
                                cohesiveClusters.flatMap(\.assetIDs)
                            ),
                            context: generationContext
                        ),
                        context: generationContext
                    ),
                    context: generationContext,
                    deferredAssetIDs: deferredAssetIDs,
                    visionScoringComplete: input.visionScoringComplete
                ),
                assets: generationContext.assets,
                signals: input.signals,
                timeZone: input.deviceTimeZone,
                configuration: input.configuration
            ),
            context: generationContext
            ),
            context: generationContext
            ),
            configuration: input.configuration
            ),
            context: generationContext,
            visionScoringComplete: input.visionScoringComplete
            ),
            configuration: input.configuration
        )
        finishStage("postGeneration", since: generationStart)

        let materializationStart = ProcessInfo.processInfo.systemUptime
        // A locked post that DID lose its media must not come back at a new
        // position under the same id. Barring it here is what makes the
        // reveal policy's set-membership prune correct: an id is either where
        // the lock says it is, or it is not in the feed at all.
        let alreadyQueued = Set(workingFeedState.queue.map(\.id))
            .union(lockedInputIDs)
        let prepared: [PreparedPost]
        do {
            prepared = try PostMaterializer.prepare(
                candidates: candidates,
                tracks: input.musicTracks
            ).filter { item in
                guard !alreadyQueued.contains(item.spec.id) else { return false }
                // A post the reader dismissed, and one whose bytes are gone,
                // are barred HERE — before ranking — precisely so the ranker
                // sees the slot as free and fills it with the next-best
                // candidate. Dropping them after ranking (which is what the
                // App's own second pass ultimately did) leaves a shorter feed
                // instead of a repaired one.
                guard !hiddenPostIDs.contains(item.spec.id) else { return false }
                // Nor may another telling of the same photographs take the slot
                // the reader just emptied.
                guard !hiddenStories.mostlyRepeatsAHiddenStory(
                    item.spec.orderedAssetIDs
                ) else { return false }
                // Recheck hard exclusions at assembly, independently of Stage A.
                return item.spec.orderedAssetIDs.allSatisfy { assetID in
                    guard !unavailableAssetIDs.contains(assetID),
                          !workingFeedState.hiddenAssetIDs.contains(assetID),
                          let asset = includedAssetsByID[assetID] else { return false }
                    return !workingFeedState.excludedDateRanges.contains {
                        $0.contains(asset.creationDate)
                    }
                }
            }
        } catch {
            prepared = []
            errors.append(String(describing: error))
        }
        finishStage("captionAndMusic", since: materializationStart)

        let rankingStart = ProcessInfo.processInfo.systemUptime
        var rankingResult = FeedRanker.rank(
            prepared,
            context: RankingContext(
                assets: prefilter.includedAssets,
                signals: input.signals,
                clusters: cohesiveClusters,
                feedState: workingFeedState,
                referenceDate: input.referenceDate,
                deviceTimeZone: input.deviceTimeZone,
                configuration: input.configuration,
                seed: input.seed,
                ownerNames: input.ownerNames,
                evidenceFraction: input.visionScoringComplete
                    ? 1
                    : Double(input.signals.count)
                        / Double(max(1, input.assets.count)),
                // The SAME places generation used, handed over rather than
                // rebuilt: ranking's re-cut passes have to re-derive a place
                // claim from the frames a post is left holding, and a second
                // clustering over a different asset list would answer a
                // different question.
                placeIdentity: places,
                placeNamer: placeNamer,
                // …and the SAME face bar, for the same reason. See
                // `RankingContext.faceAreaBar`.
                faceAreaBar: PostCandidateGenerator.faceAreaBar(
                    context: generationContext
                ),
                // THE PAGE THE READER WILL SWIPE. Both of these are what the
                // app hands `FeedPagePlanner`; handing ranking anything else is
                // how the ranker came to price a page the phone does not draw.
                fullEmbeddings: input.fullEmbeddings,
                pageAspect: input.pageAspect,
                // …and the SAME occasions the lenses were built on. See
                // `RankingContext.eventOfAsset`: the ranker used to say in a
                // comment that it had no event map and used the capture day
                // instead, and a day is not an occasion.
                eventOfAsset: events.reduce(into: [String: String]()) {
                    map, event in
                    for id in event.assetIDs { map[id] = event.id }
                },
                worthByID: generationContext.worthinessByID,
                sameShot: sameShot
            )
        )
        // Asked again of the finished posts: ranking may trim a candidate, and
        // what it trims away can be the part that was new.
        rankingResult.posts.removeAll {
            hiddenStories.mostlyRepeatsAHiddenStory($0.orderedAssetIDs)
        }
        // THE OPENING MUST NOT BE ONE POST. Applied here — after ranking has
        // chosen and ordered, before caption variety and music sequencing see
        // the order — so those two run on the sequence that actually ships.
        // Only the newly ranked posts are touched; the retained queue is the
        // reader's lock and contributes nothing but its page depth, which is
        // what says whether they are still inside the opening at all.
        //
        // Neither guard runs over an opening the storefront pass arranged. It
        // already weighs how long a post is and whether it can name its day,
        // and it chose each slot against the ones around it. Measured on four
        // libraries, the two of them threw 2 to 4 of its dozen back past the
        // opening and put duller posts in their seats.
        let openingIsArranged = (rankingResult.arrangedOpening ?? 0) > 0
        if !openingIsArranged {
            rankingResult.posts = OpenerGuard.apply(
                rankingResult.posts,
                pagesAlreadyShown: workingFeedState.queue.reduce(0) {
                    $0 + OpenerGuard.pageDepth($1)
                },
                assetsByID: includedAssetsByID,
                timeZone: input.deviceTimeZone,
                configuration: input.configuration
            )
        }
        // The storefront pass rides the same placement moment: a
        // calendar-fallback headline yields its seat in the first dozen
        // to a later post that names its day. Runs only on a fresh
        // opening — a retained queue is the reader's lock.
        if workingFeedState.queue.isEmpty, !openingIsArranged {
            rankingResult.posts = OpenerGuard.promoteNamers(
                rankingResult.posts,
                assetsByID: includedAssetsByID,
                timeZone: input.deviceTimeZone,
                configuration: input.configuration
            )
        }
        // THE RE-WORDING PASS THAT USED TO RUN HERE IS GONE (0821).
        //
        // `FeedCaptionVariety` existed because copy was written per-CANDIDATE
        // — 1,337 of them on a real roll, of which ~250 ship — so the
        // sentence budget was spent on posts nobody would see and the feed
        // still landed 48 verbatim repeats. It rewrote a fifth of the feed's
        // headlines after ranking, which meant ranking priced sentences the
        // same run replaced.
        //
        // A caption is now a place and a date, so there is no budget to
        // exhaust and no variety to manufacture. What is left of the defect
        // it was chasing — the same afternoon told twice — belongs to
        // grouping, where the telling law already answers it.
        if !rankingResult.posts.isEmpty {
            do {
                let moodsByCandidateID = Dictionary(
                    uniqueKeysWithValues: prepared.map {
                        ($0.candidate.id, $0.candidate.musicMood)
                    }
                )
                rankingResult.posts = try MusicSequencePlanner.assign(
                    posts: rankingResult.posts,
                    moodsByCandidateID: moodsByCandidateID,
                    tracks: input.musicTracks,
                    priorTrackIDs: workingFeedState.queue.map(\.trackID)
                )
            } catch {
                // Materialization already validated the same manifest. Keep
                // the individually matched tracks if sequencing ever fails so
                // a recoverable music issue cannot empty an otherwise good feed.
                errors.append("Music sequencing: \(error)")
            }
        }
        finishStage("ranking", since: rankingStart)

        var state = workingFeedState
        // THE QUEUE IS THE FEED'S IDENTITY SPACE, and it must never hold two
        // posts wearing one id: the pager's diffable snapshot traps on a
        // duplicate identifier and takes the whole app down (his phone, 0808
        // 19:31). Ranking already rejects retained ids, and the split pass
        // skips retained part offsets — this is the invariant that holds even
        // when a future producer forgets. The retained copy wins: it is the
        // one a reader may have already seen.
        var queueIDs = Set(state.queue.map(\.id))
        let novelPosts = rankingResult.posts.filter { queueIDs.insert($0.id).inserted }
        if novelPosts.count != rankingResult.posts.count {
            errors.append(
                "queue-append dropped \(rankingResult.posts.count - novelPosts.count) duplicate post id(s)"
            )
        }
        state.queue.append(contentsOf: novelPosts)
        for post in novelPosts {
            // Ranked, not read. On a streamed pass this assembly is rebuilt
            // from scratch every rerun and most of these posts will not
            // survive the next one; treating them as told is what spent 117
            // occasions that never reached anybody.
            state = RefreshEngine.record(post, in: state, wasSeen: false)
        }
        state.lastShownPositions = [:]
        for (position, post) in state.queue.enumerated() {
            for assetID in post.orderedAssetIDs {
                state.lastShownPositions[assetID] = position
            }
        }

        var decisionsByAsset = Dictionary(
            uniqueKeysWithValues: prefilter.decisions.map { ($0.assetID, $0) }
        )
        for decision in dedupe.decisions {
            decisionsByAsset[decision.assetID] = decision
        }
        // AssetDecision is the canonical final disposition surface: exactly one
        // record per input asset. Cohesion remains cluster-scoped, so when an
        // otherwise available asset is demoted by multiple lenses, retain the
        // lexicographically first scoped reason here and keep every detail on
        // ClusterCandidate.assetCohesion for the inspector.
        let cohesionDecisions = judgements.flatMap(\.decisions).sorted {
            if $0.assetID != $1.assetID { return $0.assetID < $1.assetID }
            return cohesionDecisionKey($0) < cohesionDecisionKey($1)
        }
        for decision in cohesionDecisions {
            guard let current = decisionsByAsset[decision.assetID],
                  case .available = current.disposition else {
                continue
            }
            decisionsByAsset[decision.assetID] = decision
        }
        let decisions = input.assets.compactMap { decisionsByAsset[$0.stableID] }
        let readyClusterIDs = Array(
            Set(candidates.map(\.clusterID))
        ).sorted()

        return ReplayPipelineOutput(
            state: state,
            sessions: sessions,
            events: events,
            lensClusters: lensClusters,
            cohesiveClusters: cohesiveClusters,
            candidates: candidates,
            decisions: decisions,
            promisePlan: promisePlan,
            pendingVisionAssetIDs: pendingVisionAssetIDs,
            readyClusterIDs: readyClusterIDs,
            generationClusterIDs: generationClusters.map(\.id),
            preparedPosts: prepared,
            rankingResult: rankingResult,
            dedupeResult: dedupe,
            stageTimings: timings,
            pipelineErrors: errors
        )
    }

    public static func refresh(
        postID: String,
        output: ReplayPipelineOutput,
        input rawInput: ReplayPipelineInput,
        seed: UInt64
    ) throws -> RefreshResult? {
        // THE SAME NORMALISATION `run` GETS, and it used to be only half of it:
        // the signals were resolved here but the camera-header prior was not,
        // so a shuffled post was judged by a wall its neighbours never faced.
        let input = rawInput.normalized()
        var currentState = output.state
        if input.feedState.queue.contains(where: { $0.id == postID }) {
            currentState = input.feedState
        } else {
            currentState.hiddenAssetIDs.formUnion(input.feedState.hiddenAssetIDs)
            currentState.excludedDateRanges = Array(
                Set(currentState.excludedDateRanges + input.feedState.excludedDateRanges)
            )
        }

        // Refresh receives a prior pipeline snapshot, but its input may carry a
        // newer exclusion set or newer Vision signals. Re-run the hard current
        // eligibility boundary before letting the old cluster regenerate.
        let prefilter = MetadataPrefilter.run(
            assets: input.assets,
            exclusions: MetadataExclusions(feedState: currentState),
            configuration: input.configuration
        )
        let metadataAssetIDs = Set(prefilter.includedAssets.map(\.stableID))
        currentState.queue = currentState.queue.filter {
            $0.orderedAssetIDs.allSatisfy { metadataAssetIDs.contains($0) }
        }
        let sessions: [Session]
        if let supplied = input.sessions {
            sessions = filteredSessions(
                supplied,
                includedAssets: prefilter.includedAssets,
                configuration: input.configuration,
                deviceTimeZone: input.deviceTimeZone
            )
        } else {
            sessions = SessionClusterer.cluster(
                prefilter.includedAssets,
                configuration: input.configuration,
                deviceTimeZone: input.deviceTimeZone
            )
        }
        // Same population rule as run(): the floor's calibration slice is
        // cut to this refresh's prefiltered assets.
        let refreshIncludedIDs = Set(prefilter.includedAssets.map(\.stableID))
        let dedupe = CoreDedupePolicy.run(
            assets: prefilter.includedAssets,
            sessions: sessions,
            signals: input.signals,
            configuration: input.configuration,
            calibration: input.calibration.map { population in
                CalibrationPopulation(
                    assets: population.assets.filter {
                        refreshIncludedIDs.contains($0.stableID)
                    },
                    signals: population.signals
                )
            },
            plates: input.plates
        )
        let scoredIDs = Set(input.signals.keys)
        let availableIDs = Set(dedupe.availableAssetIDs).intersection(scoredIDs)
        currentState.queue = currentState.queue.filter {
            $0.orderedAssetIDs.allSatisfy { availableIDs.contains($0) }
        }
        currentState.queue = repairRetainedQueue(
            currentState.queue,
            configuration: input.configuration
        )
        currentState.lastShownPositions = [:]
        for (position, post) in currentState.queue.enumerated() {
            for assetID in post.orderedAssetIDs {
                currentState.lastShownPositions[assetID] = position
            }
        }

        guard let previous = currentState.queue.first(where: { $0.id == postID })
        else { return nil }
        // Chapter posts carry a synthetic ":story-chN" cluster ID minted at
        // generation; the underlying cohesive cluster is the parent occasion,
        // and a refresh legitimately re-cuts from the whole of it.
        let parentClusterID = previous.provenance.parts.occasionKey
        guard var cluster = output.cohesiveClusters.first(where: {
            $0.id == previous.provenance.clusterID || $0.id == parentClusterID
        }) else { return nil }

        let baseAssetIDs = cluster.assetIDs.filter { availableIDs.contains($0) }
        let siblingIDs = Set(baseAssetIDs.flatMap {
            dedupe.siblingsByKeptID[$0] ?? []
        }).intersection(scoredIDs)
        var cohesionInputIDs = baseAssetIDs
        cohesionInputIDs.append(
            contentsOf: siblingIDs
                .subtracting(cohesionInputIDs)
                .sorted()
        )
        guard !cohesionInputIDs.isEmpty else { return nil }
        cluster.assetIDs = cohesionInputIDs
        let currentJudgement = CohesionJudge.judge(
            cluster: cluster,
            signals: input.signals,
            configuration: input.configuration
        )
        let previousAssetIDs = Set(previous.orderedAssetIDs)
        // The story that carries the previous telling: cohesion re-judgement
        // may demote a frame or two the last refresh selected, so exact
        // subset matching is brittle — majority overlap identifies the same
        // story without letting refresh wander into a different one.
        var bestStory: ClusterCandidate?
        var bestOverlap = 0
        for story in currentJudgement.clusters {
            var selectable: Set<String> = []
            for value in story.assetCohesion where !value.isDemoted {
                selectable.insert(value.assetID)
            }
            let overlap = previousAssetIDs.intersection(selectable).count
            if overlap > bestOverlap
                || (overlap == bestOverlap && overlap > 0
                    && story.id < (bestStory?.id ?? "")) {
                bestOverlap = overlap
                bestStory = story
            }
        }
        guard var refreshedStory = bestStory,
              bestOverlap * 2 >= previousAssetIDs.count
        else { return nil }
        let selectableIDs = Set(
            refreshedStory.assetCohesion
                .filter { !$0.isDemoted }
                .map(\.assetID)
        )
        let siblingsByKeptID = dedupe.siblingsByKeptID.reduce(
            into: [String: [String]]()
        ) { result, entry in
            guard baseAssetIDs.contains(entry.key) else { return }
            let siblings = entry.value.filter {
                siblingIDs.contains($0)
                    && selectableIDs.contains($0)
                    && input.signals[$0]?.isUtility == false
            }
            if !siblings.isEmpty {
                result[entry.key] = siblings
            }
        }
        refreshedStory.id = previous.provenance.clusterID
        refreshedStory.assetIDs = refreshedStory.assetIDs.filter {
            availableIDs.contains($0) && selectableIDs.contains($0)
        }
        refreshedStory.assetCohesion = refreshedStory.assetCohesion.filter {
            refreshedStory.assetIDs.contains($0.assetID)
        }
        cluster = refreshedStory

        if let position = currentState.queue.firstIndex(where: { $0.id == previous.id }) {
            let cooldown = max(1, input.configuration.assetCooldownPositions)
            let lower = max(0, position - cooldown)
            let upper = min(currentState.queue.count - 1, position + cooldown)
            var neighboringAssets: Set<String> = []
            for neighbor in lower...upper where neighbor != position {
                neighboringAssets.formUnion(currentState.queue[neighbor].orderedAssetIDs)
            }
            cluster.assetIDs.removeAll { neighboringAssets.contains($0) }
        }
        // What the rest of the feed shows is not available to a new telling,
        // in any of its takes.
        let sameShot = SameShot.Context(
            assets: Dictionary(
                uniqueKeysWithValues: prefilter.includedAssets.map { ($0.stableID, $0) }
            ),
            signals: input.signals,
            configuration: input.configuration,
            plates: input.plates.filter { availableIDs.contains($0.key) }
        )
        let elsewhere = SameShot.Shown(
            currentState.queue.filter { $0.id != previous.id }
                .flatMap(\.orderedAssetIDs),
            in: sameShot
        )
        cluster.assetIDs.removeAll { elsewhere.shows($0) }
        guard !cluster.assetIDs.isEmpty else { return nil }

        let refreshAssetIDs = Set(cluster.assetIDs).union(
            siblingsByKeptID.values.flatMap { $0 }
        )
        let allowedAssets = prefilter.includedAssets.filter {
            refreshAssetIDs.contains($0.stableID)
        }
        // Over the WHOLE eligible library, not over `allowedAssets`. The
        // refresh context is one cluster plus its siblings; home elected
        // from that is whatever this post is about.
        let places = PlaceIdentity.build(
            assets: prefilter.includedAssets,
            deviceTimeZone: input.deviceTimeZone
        )
        let context = RefreshContext(
            assets: allowedAssets,
            signals: input.signals,
            musicTracks: input.musicTracks,
            state: currentState,
            siblingsByKeptID: siblingsByKeptID,
            namedPlaces: input.namedPlaces,
            ownerNames: input.ownerNames,
            referenceDate: input.referenceDate,
            deviceTimeZone: input.deviceTimeZone,
            configuration: input.configuration,
            seed: seed,
            placeIdentity: places,
            downloadSessionAssetIDs: Set(dedupe.downloadSessionAssetIDs),
            placeNamer: placeNamer(
                for: input, over: prefilter.includedAssets, places: places
            ),
            sameShot: sameShot
        )
        guard let result = try RefreshEngine.refresh(
            previous: previous,
            cluster: cluster,
            context: context
        ) else { return nil }
        if refreshRespectsCooldown(
            result.post,
            replacing: previous,
            in: currentState.queue,
            cooldown: input.configuration.assetCooldownPositions
        ) {
            return result
        }
        return nil
    }

    /// The roll's namer, when the host loaded a gazetteer. One per run, lent
    /// to every stage, so a post re-cut in ranking is asked exactly what it
    /// was asked when it was made.
    private static func placeNamer(
        for input: ReplayPipelineInput,
        over assets: [AssetRecord],
        places: PlaceIdentity
    ) -> PlaceNamer? {
        input.placeNames.map {
            PlaceNamer(
                resolver: $0,
                assets: assets,
                signals: input.signals,
                placeIdentity: places,
                pinnedNames: Set(input.namedPlaces.values),
                deviceTimeZone: input.deviceTimeZone
            )
        }
    }

    private static func filteredSessions(
        _ sessions: [Session],
        includedAssets: [AssetRecord],
        configuration: TuningConfiguration,
        deviceTimeZone: TimeZone
    ) -> [Session] {
        let assetsByID = Dictionary(uniqueKeysWithValues: includedAssets.map { ($0.stableID, $0) })
        let includedAssetIDs = Set(assetsByID.keys)
        let canonical = SessionClusterer.cluster(
            includedAssets,
            configuration: configuration,
            deviceTimeZone: deviceTimeZone
        )
        guard !includedAssetIDs.isEmpty else { return [] }

        func membershipSignature(_ assetIDs: [String]) -> String {
            assetIDs.sorted().joined(separator: "\u{1f}")
        }

        var claimedAssetIDs: Set<String> = []
        var rebuiltBySignature: [String: Session] = [:]
        var hasInvalidMembership = false

        for session in sessions.sorted(by: {
            $0.startDate == $1.startDate ? $0.id < $1.id : $0.startDate < $1.startDate
        }) {
            var memberAssetIDs: Set<String> = []
            var memberAssets: [AssetRecord] = []
            for assetID in session.assetIDs where includedAssetIDs.contains(assetID) {
                guard memberAssetIDs.insert(assetID).inserted,
                      claimedAssetIDs.insert(assetID).inserted else {
                    hasInvalidMembership = true
                    continue
                }
                if let asset = assetsByID[assetID] {
                    memberAssets.append(asset)
                }
            }
            guard !memberAssets.isEmpty else { continue }

            // Recompute every derived field from the surviving assets. Infinite
            // gaps retain this supplied membership as one session while reusing
            // Stage B's ordering, centroid, timezone mode, and stable ID logic.
            guard let rebuilt = SessionClusterer.cluster(
                memberAssets,
                timeGap: .infinity,
                distanceGapKilometers: .infinity,
                deviceTimeZone: deviceTimeZone
            ).first else {
                hasInvalidMembership = true
                continue
            }
            let signature = membershipSignature(rebuilt.assetIDs)
            if rebuiltBySignature.updateValue(rebuilt, forKey: signature) != nil {
                hasInvalidMembership = true
            }
        }

        guard !hasInvalidMembership,
              claimedAssetIDs == includedAssetIDs else {
            return canonical
        }

        let canonicalSignatures = canonical.map {
            membershipSignature($0.assetIDs)
        }
        guard canonicalSignatures.count == rebuiltBySignature.count,
              Set(canonicalSignatures) == Set(rebuiltBySignature.keys) else {
            // Supplied checkpoints that merge or split current Stage-B groups
            // are stale. Deterministically recluster so no asset is omitted.
            return canonical
        }
        return canonicalSignatures.compactMap { rebuiltBySignature[$0] }
    }

    /// How many cohesive clusters this pass may hand to generation.
    ///
    /// RELATIVE to the library, not an absolute count. This was a flat 480
    /// and his roll already exceeded it: the harness library builds 538
    /// cohesive clusters and the device snapshot 606, so 58 and 126 real
    /// occasions were deleted before generation could see them (measured;
    /// the table is on `postGenerationMaximumClusters`) — and the deletion
    /// grows with roll size, because cluster count scales with assets at a
    /// measured 0.11–0.14 clusters per asset and 480 does not scale at all.
    /// Worse, the priority sort below puts
    /// already-told clusters last, so the tail that falls off is precisely
    /// the set that grouped well on the previous pass, and a cut cluster
    /// does not fail quietly: `fillUncoveredDays` re-mints its day as a
    /// single-frame post. That is the owner's reported symptom exactly —
    /// "pictures that were grouped became standalone posts".
    ///
    /// So the library sets the limit now and the old constant survives only
    /// as a FLOOR, which keeps small rolls byte-identical to what they were.
    /// `postGenerationClusterCeiling` is what remains, and it is a compute
    /// guard rather than an editorial one: generation is linear in admitted
    /// clusters (each cluster's pool is itself capped at
    /// `postGenerationMaximumPoolSize`).
    static func generationClusterLimit(
        cohesiveClusterCount: Int,
        configuration: TuningConfiguration
    ) -> Int {
        let floor = max(0, configuration.postGenerationMaximumClusters)
        // A ceiling below the floor would re-introduce the truncation this
        // exists to remove, so the floor wins any misconfiguration.
        let ceiling = max(floor, configuration.postGenerationClusterCeiling)
        return min(ceiling, max(floor, cohesiveClusterCount))
    }

    /// The assets of cohesive clusters the cap did NOT admit.
    ///
    /// Being capped out is DEFERRED, not uncovered. The priority order
    /// rotates between passes (untold sorts first), so an occasion held back
    /// by the compute ceiling is told properly on a later pass — but only if
    /// nothing spends it in the meantime. `fillUncoveredDays` would: it sees
    /// a day with no occasion-scale candidate, calls it uncovered, and mints
    /// a single-frame `uncovered-lone` stand-in that banks the day in the
    /// telling history. The deferral becomes permanent, and it becomes the
    /// standalone post the owner reported. So generation is told which days
    /// are merely waiting.
    ///
    /// THIS RULE ONLY EARNS ITS KEEP BESIDE THE SCALED LIMIT, and that is a
    /// measured claim, not a hunch. Held at the old 480 with this guard
    /// switched on, the harness library loses a must-cluster and four
    /// overall (337→336, 577→573): withholding the stand-in is a straight
    /// deletion when the cluster it was standing in for is never going to be
    /// generated. With the limit scaled so nothing is cut, the same guard
    /// costs nothing (must holds at 337) because there is nothing to defer.
    /// Ship them together or not at all.
    static func deferredGenerationAssetIDs(
        cohesive: [ClusterCandidate],
        admitted: [ClusterCandidate]
    ) -> Set<String> {
        // The common case after the scaling fix: everything cohesive was
        // admitted, so there is nothing to defer and nothing to allocate.
        guard admitted.count < cohesive.count else { return [] }
        let admittedIDs = Set(admitted.map(\.id))
        var deferred: Set<String> = []
        for cluster in cohesive where !admittedIDs.contains(cluster.id) {
            deferred.formUnion(cluster.assetIDs)
        }
        return deferred
    }

    static func prioritizedGenerationClusters(
        _ clusters: [ClusterCandidate],
        feedState: FeedState,
        limit: Int
    ) -> [ClusterCandidate] {
        // Told means the feed actually spent this occasion: it holds a post
        // now, or the reader reached one of its tellings. A cut that was
        // ranked and dropped before anyone could scroll to it told nobody
        // anything, and must not cost the occasion its place — untold
        // clusters sort first here and the tail of this list falls off the
        // generation cap, so a wrongly-banked occasion is content deleted.
        //
        // The queue side is normalised the same way the history keys are
        // (RankingPolicy.occasionHistoryKey): a ":story-chN" chapter post is
        // a generation-time artifact, and it does deliver its parent.
        let toldClusterIDs = Set(
            feedState.queue.map {
                RankingPolicy.occasionHistoryKey($0.provenance.clusterID)
            }
        ).union(RefreshEngine.deliveredHistory(in: feedState).keys)
        let ordered = clusters.sorted { lhs, rhs in
            let lhsUntold = !toldClusterIDs.contains(lhs.id)
            let rhsUntold = !toldClusterIDs.contains(rhs.id)
            if lhsUntold != rhsUntold { return lhsUntold && !rhsUntold }
            if lhs.confidence != rhs.confidence {
                return lhs.confidence > rhs.confidence
            }
            if lhs.cohesionScore != rhs.cohesionScore {
                return (lhs.cohesionScore ?? 1) > (rhs.cohesionScore ?? 1)
            }
            if lhs.assetIDs.count != rhs.assetIDs.count {
                return lhs.assetIDs.count > rhs.assetIDs.count
            }
            return lhs.id < rhs.id
        }
        let maximum = max(0, limit)
        var selected = Array(ordered.prefix(maximum))
        var selectedIDs = Set(selected.map(\.id))
        var representedLenses: Set<LensType> = []
        for cluster in ordered where representedLenses.insert(cluster.lens).inserted {
            if selectedIDs.insert(cluster.id).inserted {
                selected.append(cluster)
            }
        }
        return selected
    }

    private static func cohesionDecisionKey(_ decision: AssetDecision) -> String {
        guard case let .cohesionDemoted(clusterID, featureDistance, labelOverlap)
            = decision.disposition else {
            return ""
        }
        return "\(clusterID):\(featureDistance):\(labelOverlap)"
    }

    private static func refreshRespectsCooldown(
        _ replacement: PostSpec,
        replacing previous: PostSpec,
        in queue: [PostSpec],
        cooldown: Int
    ) -> Bool {
        guard cooldown > 0,
              let position = queue.firstIndex(where: { $0.id == previous.id }) else {
            return true
        }
        let replacementAssets = Set(replacement.orderedAssetIDs)
        let lower = max(0, position - cooldown)
        let upper = min(queue.count - 1, position + cooldown)
        for neighbor in lower...upper where neighbor != position {
            if !replacementAssets.isDisjoint(with: queue[neighbor].orderedAssetIDs) {
                return false
            }
        }
        return true
    }

    /// If exclusions compress a previously valid opening, retain the longest
    /// prefix that still leaves enough empty slots to restore both diversity
    /// requirements. Tail recipes cannot be shifted ahead of that repair
    /// without silently changing their frozen order.
    private static func repairOpeningPrefix(
        _ queue: [PostSpec],
        assetsByID: [String: AssetRecord],
        availableLenses: Set<LensType>,
        timeZone: TimeZone,
        configuration: TuningConfiguration
    ) -> [PostSpec] {
        let openingCount = max(0, configuration.openingCount)
        guard openingCount > 0, !queue.isEmpty else { return queue }
        let libraryMonths = Set(assetsByID.values.map {
            ReplayMath.monthKey(for: $0, fallback: timeZone)
        })
        let requiredMonths = min(
            openingCount,
            max(0, configuration.openingMinimumMonths),
            libraryMonths.count
        )
        let requiredLenses = min(
            openingCount,
            max(0, configuration.openingMinimumLenses),
            availableLenses.union(queue.map(\.provenance.lens)).count
        )

        func diversity(prefixCount: Int) -> (months: Int, lenses: Int) {
            let posts = queue.prefix(prefixCount)
            let months = Set(posts.compactMap { post -> String? in
                let asset = post.orderedAssetIDs.compactMap {
                    assetsByID[$0]
                }.min {
                    $0.creationDate == $1.creationDate
                        ? $0.stableID < $1.stableID
                        : $0.creationDate < $1.creationDate
                }
                return asset.map {
                    ReplayMath.monthKey(for: $0, fallback: timeZone)
                }
            })
            return (months.count, Set(posts.map(\.provenance.lens)).count)
        }

        func canComplete(prefixCount: Int) -> Bool {
            let counts = diversity(prefixCount: prefixCount)
            let slots = openingCount - prefixCount
            return requiredMonths - counts.months <= slots
                && requiredLenses - counts.lenses <= slots
        }

        let retainedCount = min(queue.count, openingCount)
        let retainedDiversity = diversity(prefixCount: retainedCount)
        if retainedCount == openingCount,
           retainedDiversity.months >= requiredMonths,
           retainedDiversity.lenses >= requiredLenses {
            return queue
        }
        if retainedCount < openingCount, canComplete(prefixCount: retainedCount) {
            return queue
        }

        let maximumPrefix = min(retainedCount, openingCount - 1)
        for prefixCount in stride(from: maximumPrefix, through: 0, by: -1) {
            if canComplete(prefixCount: prefixCount) {
                return Array(queue.prefix(prefixCount))
            }
        }
        return []
    }

    /// Removing a hidden/junk separator compresses positions. Retain recipes in
    /// their prior order only while the rebuilt sequence still satisfies both
    /// adjacency rules and the asset cooldown; skipped recipes can regenerate.
    ///
    /// `protectedIDs` are posts the reader has already been shown. They are
    /// kept unconditionally — their bookkeeping still registers, so the posts
    /// around them are judged against them, but no rule about shape may evict
    /// one. Removing a post somebody has looked at is not a repair.
    /// Which retained ids the repair may waive its quality guards for.
    ///
    /// Split out from the run so the disabled branch is reachable without an
    /// environment: `RuleSwitches` parses `REPLAY_DISABLE` once per process,
    /// so a test that only ever calls `run` can prove one side of an ablation
    /// and take the other on faith. See the caller for the doctrine.
    static func repairProtectedIDs(
        lockedInputIDs: Set<String>,
        feedState: FeedState,
        scopeToSeen: Bool
    ) -> Set<String> {
        guard !lockedInputIDs.isEmpty else { return [] }
        guard scopeToSeen else { return lockedInputIDs }
        return lockedInputIDs.intersection(seenPostIDs(in: feedState))
    }

    /// The retained posts the reader has actually been shown.
    ///
    /// The two sources are the two lives a feed has. While the streaming
    /// reveal is alive it keeps the record itself — `revealedPostIDs` is the
    /// shown prefix plus the lookahead margin, in shown order — and it is
    /// authoritative because it is the same list the app pins the assembly
    /// back to. Once the pass settles the reveal retires to `nil` and the
    /// only durable record of a reader's thumb is the telling history:
    /// `wasSeen` is written by `RefreshEngine.markSeen` on a page turn and
    /// never by ranking (see `TellingRecord.wasSeen` for the 117-occasion
    /// incident that put the flag there), so it is the one field that can
    /// tell a post the reader reached from a post that merely sat in a queue.
    ///
    /// A telling's identity is `(seed, openingAssetID)` under its occasion
    /// key — the pair `RefreshEngine` has always deduped on. Two retained
    /// posts sharing that pair are the same telling and stand or fall
    /// together, which is the same reading `deliveredHistory` takes.
    static func seenPostIDs(in state: FeedState) -> Set<String> {
        if let reveal = state.streamingReveal {
            return Set(reveal.revealedPostIDs)
        }
        var seen: Set<String> = []
        for post in state.queue {
            guard let opening = post.orderedAssetIDs.first else { continue }
            let key = RankingPolicy.occasionHistoryKey(post.provenance.clusterID)
            guard let records = state.tellingHistory[key] else { continue }
            if records.contains(where: {
                $0.wasSeen && $0.seed == post.seed && $0.openingAssetID == opening
            }) {
                seen.insert(post.id)
            }
        }
        return seen
    }

    /// WHOLE OR PARENT, INSIDE A QUEUE THAT WAS BUILT BEFORE THE LAW.
    ///
    /// `KindPartitionLedger.retainedParentGroups` stops a half being ranked
    /// beside a parent the reader is already holding, from this pass forward.
    /// It cannot undo a queue that already holds BOTH, and a settled queue is
    /// re-shown, not rebuilt: the owner's phone carried `#101` — the whole
    /// telling of a trip day — and `#114`, a lone `kind0` of that same day,
    /// ten slots apart, through every rerun of the session. The queue repair
    /// is the one pass that exists to make a retained queue legal again, so it
    /// learns the one law it did not know.
    ///
    /// Per partition group the queue holds a parent AND at least one kind, one
    /// side goes. WHAT THE READER HAS SEEN WINS, which is the era and not the
    /// shape — removing a post somebody has looked at is not a repair — so a
    /// seen kind beside an unseen parent takes the PARENT out instead. A tie
    /// (both seen, or neither) goes to the parent: it tells the same occasion
    /// whole, and what stands beside it is by definition a half.
    ///
    /// SELF-EXTINGUISHING BY CONSTRUCTION. After one repair the group holds
    /// one side only, the condition is false, and every later run is a no-op —
    /// which is the property that matters most here. A repair that fires every
    /// run is a post moving under the reader's thumb every run, and this pass
    /// runs three times per assembly.
    ///
    /// Behind `rank.kindsShipWholeOrNotAtAll` with the rest of the contract.
    static func kindPartitionRepairs(
        _ queue: [PostSpec],
        protectedIDs: Set<String>
    ) -> Set<String> {
        guard !RuleSwitches.isDisabled("rank.kindsShipWholeOrNotAtAll") else {
            return []
        }
        // Read off the id GENERATION minted: a queued post that swallowed a
        // foreign frame wears `occasion:<id>:folded`, and the folded posts are
        // exactly the ones this defect was measured on.
        var parentsByGroup: [String: [String]] = [:]
        var kindsByGroup: [String: [String]] = [:]
        for post in queue {
            let minted = RankingPolicy.mintedClusterID(post.provenance.clusterID)
            if let group = RankingPolicy.kindPartitionGroup(minted) {
                kindsByGroup[group, default: []].append(post.id)
            } else {
                parentsByGroup[minted, default: []].append(post.id)
            }
        }
        guard !kindsByGroup.isEmpty else { return [] }
        var dropped: Set<String> = []
        for (group, kinds) in kindsByGroup {
            guard let parents = parentsByGroup[group] else { continue }
            let seenKind = kinds.contains { protectedIDs.contains($0) }
            let seenParent = parents.contains { protectedIDs.contains($0) }
            dropped.formUnion(seenKind && !seenParent ? parents : kinds)
        }
        return dropped
    }

    private static func repairRetainedQueue(
        _ queue: [PostSpec],
        configuration: TuningConfiguration,
        protectedIDs: Set<String> = [],
        isFinished: Bool = false
    ) -> [PostSpec] {
        guard !isFinished else { return queue }
        let cooldown = max(1, configuration.assetCooldownPositions)
        let maximumUses = max(1, configuration.maximumAssetUsesPerFeed)
        let nonHeroCount = queue.filter { $0.archetype != .heroShot }.count
        let heroLimit: Int
        if nonHeroCount == 0 {
            heroLimit = queue.count
        } else {
            let fraction = min(0.90, max(0, configuration.maximumHeroFraction))
            heroLimit = max(
                1,
                Int(ceil(Double(nonHeroCount) * fraction / max(0.01, 1 - fraction)))
            )
        }
        var result: [PostSpec] = []
        var tellingCounts: [String: Int] = [:]
        var recipeSignatures: Set<String> = []
        var assetUseCounts: [String: Int] = [:]
        var heroAssetIDs: Set<String> = []
        var heroCount = 0
        // The one drop that outranks the protection: a half standing beside
        // its own parent is not a post the reader may keep, whichever of the
        // two they have already seen. See `kindPartitionRepairs`.
        let halvesBesideTheirParent = kindPartitionRepairs(
            queue, protectedIDs: protectedIDs
        )
        for post in queue {
            guard !halvesBesideTheirParent.contains(post.id) else { continue }
            let isProtected = protectedIDs.contains(post.id)
            let tellingKey = "\(post.provenance.clusterID)\u{1f}\(post.archetype.rawValue)"
            let recipe = Set(post.orderedAssetIDs).sorted().joined(separator: "\u{1f}")
            // Mirrors the ranker: singular archetypes tell once per cluster.
            let singularArchetypes: Set<PostArchetype> = [
                .heroShot, .tripRecap, .seasonRecap, .thenAndNow
            ]
            let tellingLimit = singularArchetypes.contains(post.archetype)
                ? 1
                : max(1, configuration.maximumClusterArchetypeTellings)
            let postAssets = Set(post.orderedAssetIDs)
            guard isProtected
                || (tellingCounts[tellingKey, default: 0] < tellingLimit
                    && !recipeSignatures.contains(recipe)) else {
                continue
            }
            guard isProtected || postAssets.allSatisfy({
                assetUseCounts[$0, default: 0] < maximumUses
            }) else {
                continue
            }
            if post.archetype == .heroShot, !isProtected {
                guard heroCount < heroLimit,
                      heroAssetIDs.isDisjoint(with: postAssets) else {
                    continue
                }
                let openingHeroCount = result
                    .prefix(configuration.openingCount)
                    .filter { $0.archetype == .heroShot }
                    .count
                if result.count < configuration.openingCount,
                   openingHeroCount
                    >= max(0, configuration.openingMaximumHeroPosts) {
                    continue
                }
            }
            // Adjacency mirrors the ranker's ACTUAL rules, not the stricter
            // ancestors: same cluster never sits adjacent (story-siblings
            // exempt), and a repeated lens is only a repeat as an unbroken
            // run of three single-frame heroes. The old blanket same-lens
            // ban here chewed one legally-ranked post out of a retained
            // queue on every incremental pass — measured as a locked post
            // "moving" on eight consecutive streamed assemblies.
            if let previous = result.last, !isProtected {
                if previous.provenance.clusterID == post.provenance.clusterID,
                   !RankingPolicy.areStorySiblings(
                       previous.provenance.clusterID,
                       post.provenance.clusterID
                   ) {
                    continue
                }
                if previous.provenance.lens == post.provenance.lens,
                   previous.archetype == .heroShot,
                   post.archetype == .heroShot,
                   result.count >= 2,
                   result[result.count - 2].archetype == .heroShot {
                    continue
                }
            }
            let firstRelevant = max(0, result.count - cooldown)
            let conflicts = result.isEmpty
                ? false
                : result[firstRelevant...].contains {
                    !postAssets.isDisjoint(with: $0.orderedAssetIDs)
                }
            if conflicts, !isProtected { continue }
            result.append(post)
            tellingCounts[tellingKey, default: 0] += 1
            recipeSignatures.insert(recipe)
            for assetID in postAssets {
                assetUseCounts[assetID, default: 0] += 1
            }
            if post.archetype == .heroShot {
                heroCount += 1
                heroAssetIDs.formUnion(postAssets)
            }
        }
        return result
    }
}
