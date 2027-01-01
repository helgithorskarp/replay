import Foundation

public struct ReplayPipelineInput: Sendable {
    public var assets: [AssetRecord]
    public var signals: [String: VisionSignals]
    /// P5 sidecar vectors: full-fidelity feature prints keyed by assetID.
    /// When present for an asset they replace the compact 64-d
    /// `VisionSignals.featureVector` in every distance computation (cohesion,
    /// dedupe, event discontinuity). Assets without an entry keep the compact
    /// fallback, so partially filled sidecars degrade gracefully.
    public var fullEmbeddings: [String: FeaturePrint]
    /// The frames themselves, small and grey, for `SameShot`. A frame without
    /// one is judged by its clock and its print.
    public var plates: [String: GreyPlate]
    public var referenceDate: Date
    public var deviceTimeZone: TimeZone
    public var namedPlaces: [String: String]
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
    /// True for a first feed, arranged while the library is still being looked at. It
    /// counts as complete, or nothing would be shown, and more is known a minute later.
    public var isFirstChapter: Bool
    /// True for the first feed of a phone that looks slowly (`OpeningDoor.tellsItsDays`): its
    /// posts stay as they were cut until the rest is known.
    public var opensInPieces = false
    /// True while the library behind a reader is looked at story by story (`StoryPlan`). The
    /// signals are those of stories known to their end, which are told as in a finished feed.
    /// What spans months waits until all of it is known.
    public var isStoryByStory = false
    /// Posts of the queue that somebody met half told. This run may change them for the parts
    /// of their day (`ToldWhole`).
    var metInPart: Set<String> = []
    /// Pinned statistical population for every distribution-calibrated
    /// threshold (see `CalibrationPopulation`). nil computes the statistics
    /// from the live inputs — the historical behavior, and the right one
    /// whenever the library is fully scored.
    public var calibration: CalibrationPopulation?
    /// Assets the Vision plan must emit before everything else — the
    /// calibration sample, which has to be scored before any feed can be
    /// revealed. Empty leaves the plan's own order untouched.
    public var calibrationFrontloadAssetIDs: [String]
    /// True when `feedState.queue` is a deliberately locked reveal prefix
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
    /// The page of the screen the reader swipes, which packing depends on. Hosts
    /// that do not say, such as harnesses and tests, get the reference page.
    public var page: PageSize
    /// Pictures that this arrangement of a finished feed is to bring: just taken or given,
    /// or only now out of iCloud.
    public var newAssetIDs: Set<String> = []
    /// The pictures of the posts that are up. Where the queue holds only some of those posts,
    /// the others are told once more, and none of them has to earn its place again.
    public var standingAssetIDs: Set<String> = []
    /// Somebody lets the app see only the pictures they picked for it.
    public var wereChosen = false

    public init(
        assets: [AssetRecord],
        signals: [String: VisionSignals],
        fullEmbeddings: [String: FeaturePrint] = [:],
        plates: [String: GreyPlate] = [:],
        referenceDate: Date = Date(),
        deviceTimeZone: TimeZone = .current,
        namedPlaces: [String: String] = [:],
        musicTracks: [MusicTrack],
        feedState: FeedState = FeedState(),
        configuration: TuningConfiguration = .default,
        seed: UInt64 = 0,
        sessions: [Session]? = nil,
        visionAssetBudget: Int? = nil,
        visionScoringComplete: Bool = false,
        isFirstChapter: Bool = false,
        calibration: CalibrationPopulation? = nil,
        calibrationFrontloadAssetIDs: [String] = [],
        retainedQueueIsLocked: Bool = false,
        retainedQueueIsFinished: Bool = false,
        unavailableAssetIDs: Set<String> = [],
        placeNames: PlaceNameResolver? = nil,
        page: PageSize = .reference
    ) {
        self.page = page
        self.placeNames = placeNames
        self.assets = assets
        self.signals = signals
        self.fullEmbeddings = fullEmbeddings
        self.plates = plates
        // The feed is a function of the day, not of the instant. `referenceDate`
        // drives `forgottenAge` in ranking, and a microsecond-resolution `Date()`
        // let near-tied candidates trade places between launches, which cascades
        // into a visibly different feed. Rounding to the start of the device's day
        // makes two launches on one day give one feed. It is done here, at the
        // pipeline entry, because discovery, cohesion and generation read the date
        // too.
        self.referenceDate = ReplayMath.calendar(timeZone: deviceTimeZone)
            .startOfDay(for: referenceDate)
        self.deviceTimeZone = deviceTimeZone
        self.namedPlaces = namedPlaces
        self.musicTracks = musicTracks
        self.feedState = feedState
        self.configuration = configuration
        self.seed = seed
        self.sessions = sessions
        self.visionAssetBudget = visionAssetBudget
        self.visionScoringComplete = visionScoringComplete
        self.isFirstChapter = isFirstChapter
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
            guard !vector.isEmpty else { continue }
            resolved[assetID]?.look = .whole(vector)
        }
        return resolved
    }

    /// This input with every stage-independent substitution made: the sidecar
    /// embeddings folded into the signals, people counted who show no face
    /// (`FacesThatDoNotShow`), what a chat app wrote forgotten where they gave a heart, the
    /// camera-header gap resolved by `CameraHeaderPrior`, and the missing headers that say
    /// nothing withheld by `LostHeaders`. Every entry point must call this, or one path judges posts by
    /// different rules from another. On a fully attested library this equals
    /// `resolvedSignals()`.
    func normalized() -> ReplayPipelineInput {
        var input = self
        input.signals = resolvedSignals()
        input.assets = HeaderClock.besidePlaces(
            CameraClocks.corrected(input.assets, signals: input.signals)
        )
        (input.assets, input.deviceTimeZone) = HomeClock.told(
            input.assets, phone: deviceTimeZone, today: referenceDate
        )
        if FacesThatDoNotShow.areTheRule(
            in: input.assets, signals: input.signals, configuration: input.configuration
        ) {
            func counted(_ signals: [String: VisionSignals]) -> [String: VisionSignals] {
                signals.mapValues {
                    FacesThatDoNotShow.counted($0, configuration: input.configuration)
                }
            }
            input.signals = counted(input.signals)
            input.calibration = input.calibration.map {
                CalibrationPopulation(assets: $0.assets, signals: counted($0.signals))
            }
        }
        // What they gave a heart here is meant as much as one in Photos
        // (`ProvenanceVerdict.Evidence.putOnTop`).
        let loved = Set(input.feedState.readerChoices.loved.flatMap(\.post.orderedAssetIDs))
        func meant(_ asset: AssetRecord) -> AssetRecord {
            guard asset.wasEditedInAChatApp == true, loved.contains(asset.stableID) else { return asset }
            var asset = asset
            asset.wasEditedInAChatApp = nil
            return asset
        }
        input.assets = input.assets.map(meant)
        input.calibration = input.calibration.map {
            CalibrationPopulation(assets: $0.assets.map(meant), signals: $0.signals)
        }
        // Both read the headers as they are, before either says anything about one.
        let prior = CameraHeaderPrior(
            assets: input.assets, configuration: input.configuration
        )
        let lost = RuleSwitches.isDisabled("provenance.lostHeaders")
            ? nil : LostHeaders(
                assets: input.assets, wereChosen: input.wereChosen,
                vouchedFor: input.feedState.vouchedAssetIDs ?? []
            )
        guard prior != nil || lost != nil else { return input }
        func stamped(_ assets: [AssetRecord]) -> [AssetRecord] {
            let estimated = prior?.applied(to: assets) ?? assets
            return lost?.applied(to: estimated) ?? estimated
        }
        input.assets = stamped(input.assets)
        // The pinned calibration holds the same records; stamp it too, so the
        // percentile population sees the library the pipeline sees.
        input.calibration = input.calibration.map { population in
            CalibrationPopulation(
                assets: stamped(population.assets),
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
    /// The capture events the run segmented.
    public var events: [CaptureEvent] = []
    public var lensClusters: [ClusterCandidate]
    public var cohesiveClusters: [ClusterCandidate]
    public var candidates: [PostCandidate]
    public var decisions: [AssetDecision]
    /// What to look at next. Worked out when somebody asks: nobody does who only wants the feed.
    public var promisePlan: VisionPromisePlan { planned() }
    private let planned: @Sendable () -> VisionPromisePlan
    /// The subset the App still needs to score, in Core-selected order.
    public var pendingVisionAssetIDs: [String] { promisePlan.orderedAssetIDs }
    /// Clusters with enough actual signals to generate at least one candidate.
    public var readyClusterIDs: [String]
    /// Diagnosis only: the cohesive clusters that survived
    /// `prioritizedGenerationClusters` and were handed to generation, in order. A
    /// cluster that falls off the cap there can never produce a candidate.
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
        promisePlan: @escaping @Sendable () -> VisionPromisePlan,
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
        planned = promisePlan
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

/// Which generation of pipeline rules minted a queue. Bumped whenever a change
/// alters which posts exist or which frames they hold (grouping, budgets,
/// caps), never for caption-only or ranking-order changes, which
/// retained posts pick up on their own. A queue from an older epoch is retired
/// whole and re-derived from the signals already on hand: it is re-ranked,
/// not re-scanned.
public enum PipelineRules {
    public static let epoch = 10

    /// Counts what has been learned since about pictures that may not even stay in a
    /// finished feed (`PersonalDocument`, `PageSizes`). It is gone over once for them and
    /// keeps its order: nothing else leaves it.
    public static let walls = 2

    /// Whether this feed state's retained queue is about to be retired whole.
    ///
    /// A function because it is asked from two sides: the pipeline to do the
    /// retirement, and the app a moment earlier to record it (`queue.retired` in
    /// the first-open trace). Two copies of the condition would drift apart.
    public static func retiresQueue(_ feedState: FeedState) -> Bool {
        !RuleSwitches.isDisabled("stream.rulesEpoch")
            && (feedState.rulesEpoch ?? 0) != epoch
    }
}

extension RankingContext {
    /// How many posts this feed may hold. While the library is read it is made anew every few
    /// minutes, and choosing a thousand posts takes twice as long as choosing four hundred.
    /// Those somebody has met do not count, or the rest would be kept from them until the end.
    var mostPosts: Int {
        let isWhole = feedIsFinished || evidenceFraction >= 1 && !isFirstChapter && !isStoryByStory
        let met = feedState.streamingReveal?.seenDepth ?? 0
        return isWhole
            ? configuration.maximumFeedPosts : min(configuration.maximumFeedPosts, 400 + met)
    }

    /// How many posts a full feed takes in at a time, each of them with something
    /// photographed since (`photographedSince`).
    ///
    /// `maximumFeedPosts` is how long a first feed may be, and somebody who has all of
    /// those goes on taking photographs. A tenth of it is what one year of ten has in a
    /// full feed, so whoever comes back after a year finds it told like the others.
    var postsBehindAFullFeed: Int {
        feedIsFinished && evidenceFraction >= 1
            ? max(1, configuration.maximumFeedPosts / 10) : 0
    }

    /// The pictures taken after the newest one a finished feed shows. A date that is
    /// still to come is a wrong clock, and says nothing about either. New ones come in a few
    /// at a time, and the first of them do not make the others old.
    func photographedSince() -> Set<String> {
        let shown = Set(feedState.queue.flatMap(\.orderedAssetIDs)).subtracting(newAssetIDs)
        // The reference is the morning of today, and today is not over.
        let tomorrow = ReplayMath.calendar(timeZone: deviceTimeZone)
            .date(byAdding: .day, value: 1, to: referenceDate) ?? referenceDate
        let taken = assets.filter { $0.creationDate < tomorrow }
        guard let newest = taken.lazy.filter({ shown.contains($0.stableID) })
            .map(\.creationDate).max()
        else { return [] }
        return Set(taken.lazy.filter { $0.creationDate > newest }.map(\.stableID))
    }
}

public enum ReplayPipeline {
    /// Whoever puts a photograph away means the one taken two seconds later as well. What they
    /// never want to see is barred with its other takes, but for those that stand in the feed
    /// they hold, and a hidden story is known by its own. Only for this run: the list of what
    /// was put away is the reader's.
    private static func putAwayOtherTakes(in input: inout ReplayPipelineInput) {
        let state = input.feedState
        let stories = state.readerChoices.hidden.indices.filter {
            state.readerChoices.hidden[$0].isStory
        }
        guard !state.hiddenAssetIDs.isEmpty || !stories.isEmpty,
              !RuleSwitches.isDisabled("shot.hiddenTakes") else { return }
        let others = otherTakes(
            of: [state.hiddenAssetIDs]
                + stories.map { Set(state.readerChoices.hidden[$0].assetIDs) },
            in: input
        )
        let held = PipelineRules.retiresQueue(state) ? [] : state.queue.flatMap(\.orderedAssetIDs)
        input.feedState.hiddenAssetIDs.formUnion(others[0].subtracting(held))
        let here = Set(input.assets.lazy.map(\.stableID))
        for (story, takes) in zip(stories, others.dropFirst()) {
            input.feedState.readerChoices.hidden[story].otherTakes = takes
            // Whoever hides a post of one picture means the picture. Beside others of its day it
            // would be on the screen again.
            let choice = state.readerChoices.hidden[story], own = here.intersection(choice.assetIDs)
            guard own.count == 1 || choice.assetIDs.count == 1,
                  !RuleSwitches.isDisabled("hide.onePicture") else { continue }
            input.feedState.hiddenAssetIDs.formUnion(
                own.union(takes).union(choice.keptOut ?? []).subtracting(held)
            )
        }
    }

    /// What no post shows because of each of these, which were put away, and what stands in no
    /// post now. Somebody who deletes one of them in Photos does not ask for the others.
    public static func keptOut(
        with ids: Set<String>, in input: ReplayPipelineInput
    ) -> [String: [String]] {
        guard !ids.isEmpty, !RuleSwitches.isDisabled("shot.hiddenTakes") else { return [:] }
        let order = ids.sorted()
        let standing = Set(input.feedState.queue.lazy.flatMap(\.orderedAssetIDs))
        return zip(order, otherTakes(of: order.map { [$0] }, in: input)).reduce(into: [:]) {
            let (id, takes) = $1
            $0[id] = takes.subtracting(standing).subtracting(ids).sorted()
        }
    }

    private static func otherTakes(
        of groups: [Set<String>], in input: ReplayPipelineInput
    ) -> [Set<String>] {
        SameShot.others(of: groups, in: SameShot.Context(
            assets: Dictionary(
                input.assets.map { ($0.stableID, $0) }, uniquingKeysWith: { first, _ in first }
            ),
            signals: input.signals, configuration: input.configuration, plates: input.plates
        ))
    }

    /// One shot stands in one post, and what they loved keeps it: its other takes leave the
    /// posts nobody loved, as if they were deleted in Photos. Two takes they loved both stay.
    ///
    /// Two pictures are still a post here. One that would go with something else in it that
    /// has a heart stays as it is.
    static func withoutOtherTakes(
        ofWhatTheyLovedIn posts: [PostSpec], beside held: [PostSpec] = [],
        choices: ReaderChoices, hearts: Set<String> = [], timeZone: TimeZone,
        in shot: SameShot.Context
    ) -> [PostSpec] {
        var shot = shot
        // As in the last pass: films that a friend sent in one second are many films.
        shot.filmsOfOneSecondAreMany = true
        let loved = Set(choices.loved.flatMap(\.post.orderedAssetIDs))
        let standing = (held + posts).flatMap(\.orderedAssetIDs).filter(loved.contains)
            .compactMap { shot.assets[$0] }
        var configuration = shot.configuration
        configuration.minimumShrunkenStoryAssets = 2
        return standing.isEmpty ? posts : posts.compactMap { post in
            let ids = post.orderedAssetIDs
            guard !choices.hasAHeart(post) else { return post }
            let gone = Set(ids.filter { id in
                guard !loved.contains(id), let take = shot.assets[id] else { return false }
                return standing.contains {
                    abs($0.creationDate.timeIntervalSince(take.creationDate)) <= SameShot.stillWindow
                        && !ids.contains($0.stableID) && SameShot.isSame($0, take, in: shot)
                }
            })
            guard !gone.isEmpty else { return post }
            if let left = choices.stillTold(post.removing(
                gone, assets: shot.assets, deviceTimeZone: timeZone, configuration: configuration
            ), of: post) { return left }
            return loved.union(hearts).subtracting(gone).isDisjoint(with: ids) ? nil : post
        }
    }

    /// Executes the pure Core pipeline. Invalid music is reported in
    /// `pipelineErrors` and yields no new posts rather than crashing a streaming
    /// indexing session; the stricter manifest/matcher APIs remain throwing.
    ///
    /// - Parameter onStage: called with each stage's name as that stage
    ///   finishes, on whatever thread the run is on.
    ///
    ///   It is a progress signal: the app's pass keeps a heartbeat that a
    ///   watchdog reads to tell a working run from a hung one, and a rebuild is
    ///   otherwise a single silent synchronous call. It is not a cancellation
    ///   signal; the callback returns nothing.
    public static func run(
        _ rawInput: ReplayPipelineInput,
        onStage: (@Sendable (String) -> Void)? = nil
    ) -> ReplayPipelineOutput {
        defer {
            PlateDesk.shared.clearBench()
            PlateParts.clearBench()
        }
        guard let (own, guests) = Guests.apart(from: rawInput) else {
            return arrange(rawInput, onStage: onStage)
        }
        let output = arrange(own, guests: guests, onStage: onStage)
        // Whoever has nothing else to show has a feed of these.
        return (own.assets.isEmpty || own.visionScoringComplete)
            && output.state.queue.allSatisfy(guests.areAllOf)
            ? arrange(rawInput, onStage: onStage) : output
    }

    /// Whether somebody looked at each of these pictures and gave it to the app. That answers
    /// whether it is good enough and whose it is, and only the walls and a second take speak
    /// against one. A finger that is drawn over whole rows takes those along: they are a fifth
    /// of any forty pictures in a row, and hardly any of what is tapped on.
    private static func werePicked(_ assets: [AssetRecord], _ decisions: [AssetDecision]) -> Bool {
        guard LostHeaders.wereTappedOneByOne(assets),
              !RuleSwitches.isDisabled("full.whatWasPicked") else { return false }
        let refused = Set(decisions.filter {
            switch $0.disposition {
            case .junk, .deduped: true
            default: false
            }
        }.map(\.assetID))
        return refused.count <= max(1, assets.count / 5)
    }

    /// What a nursery, a school or a club sends (`PageSizes.guests`). The feed of the
    /// reader's own pictures is made without knowing of it, so it takes no seat, no opener
    /// and no name from them, and what is usual in a library is read off the others.
    private struct Guests {
        /// The library, with only the assets that `arrange` does not get.
        var input: ReplayPipelineInput
        var ids: Set<String>
        let given: Set<String>
        /// Everything that is given, whoever's it is by now.
        let sent: [AssetRecord]
        /// The rest of the library.
        var own: Set<String> = []

        func areAllOf(_ post: PostSpec) -> Bool { ids.isSuperset(of: post.orderedAssetIDs) }

        static func apart(from raw: ReplayPipelineInput) -> (ReplayPipelineInput, Guests)? {
            // Without the interest head nobody can say which of them are worth telling.
            guard !RuleSwitches.isDisabled("rank.givenAreGuests"),
                  raw.configuration.worthinessProbe != nil else { return nil }
            let given = PageSizes.given(among: raw.assets)
            var guests = Guests(
                input: raw, ids: PageSizes.guests(among: raw.assets),
                given: given, sent: raw.assets.filter { given.contains($0.stableID) }
            )
            // A heart makes nobody's picture the reader's own: it only says which of these
            // they want to see. A post that was made with one of them stays as it is.
            let state = raw.feedState, choices = state.readerChoices
            let queue = PipelineRules.retiresQueue(state) ? [] : state.queue
            var others = state.hiddenAssetIDs
            repeat {
                guests.ids.subtract(others)
                others = Set(queue.filter { !guests.areAllOf($0) }.flatMap(\.orderedAssetIDs))
            } while !others.isDisjoint(with: guests.ids)
            let ids = guests.ids
            guard !ids.isEmpty else { return nil }
            var own = raw
            // Fifty of their own beside the guests are still more than somebody taps on.
            own.wereChosen = raw.wereChosen && LostHeaders.wereTappedOneByOne(raw.assets)
            own.assets.removeAll { ids.contains($0.stableID) }
            guests.own = Set(own.assets.map(\.stableID))
            // What looks like something the reader put away is known by its print.
            let seen = ids.subtracting(choices.hidden.flatMap(\.all))
            own.signals = own.signals.filter { !seen.contains($0.key) }
            own.calibration?.assets.removeAll { ids.contains($0.stableID) }
            own.feedState.queue.removeAll(where: guests.areAllOf)
            guests.input = raw.normalized()
            guests.input.assets.removeAll { !ids.contains($0.stableID) }
            return (own, guests)
        }

        /// The walls, asked of these alone, where nobody misses a camera's name.
        func walls(
            beside state: FeedState, without unavailable: Set<String>, loved: Set<String>
        ) -> (prefilter: MetadataPrefilterResult, pictures: [AssetRecord], dedupe: DedupeResult) {
            let prefilter = MetadataPrefilter.run(
                assets: input.assets, exclusions: MetadataExclusions(feedState: state),
                configuration: input.configuration
            )
            let pictures = prefilter.includedAssets.filter { !unavailable.contains($0.stableID) }
            return (prefilter, pictures, CoreDedupePolicy.run(
                assets: pictures, sessions: SessionClusterer.cluster(pictures),
                signals: input.signals, configuration: input.configuration,
                plates: input.plates, given: given, loved: loved
            ))
        }

        /// The posts of these that stay where they are. A feed made anew has none, and
        /// like any other post one leaves when it was hidden or cannot be loaded.
        var standing: [PostSpec] {
            let state = input.feedState
            guard input.retainedQueueIsLocked, !PipelineRules.retiresQueue(state) else { return [] }
            return state.queue.filter {
                areAllOf($0) && state.hiddenPostIDs?.contains($0.id) != true
                    && input.unavailableAssetIDs.isDisjoint(with: $0.orderedAssetIDs)
            }
        }

        /// What the reader gave a heart, in Photos or here.
        var marked: Set<String> {
            Set(input.feedState.readerChoices.loved.flatMap(\.post.orderedAssetIDs))
                .union(input.assets.lazy.filter(\.isFavorite).map(\.stableID))
        }

        /// What there is to tell. Nothing of a day of which the reader hid something, and in a
        /// finished feed only deliveries that bring something new: the others had their turn
        /// when it was made. What is `marked` always has one. And when that feed has no seat
        /// left, the day from which it takes one more, a week after the youngest it shows.
        func deliveries(
            of arrivals: [AssetRecord], beside own: [PostSpec]
        ) -> (events: [CaptureEvent], nextWeek: Date?) {
            let hidden = Set(input.feedState.readerChoices.hidden.flatMap(\.all))
            let shown = Set((own + standing).flatMap(\.orderedAssetIDs))
            let isFinished = input.retainedQueueIsFinished
                && !PipelineRules.retiresQueue(input.feedState)
            func youngest(_ pictures: [AssetRecord]) -> Date? {
                pictures.lazy.filter { shown.contains($0.stableID) }.map(\.creationDate).max()
            }
            func isNew(_ picture: AssetRecord) -> Bool {
                !isFinished || input.newAssetIDs.contains(picture.stableID)
                    || input.standingAssetIDs.contains(picture.stableID)
            }
            // A nursery that writes at nine and at four sends two deliveries of one day.
            let calendar = ReplayMath.calendar(timeZone: input.deviceTimeZone)
            func day(_ picture: AssetRecord) -> Date { calendar.startOfDay(for: picture.creationDate) }
            let away = Set(sent.lazy.filter { hidden.contains($0.stableID) }.map(day))
            let whole = PageSizes.batches(of: sent, finished: false)
            let open = Set((whole.albums + whole.others).flatMap { batch -> [AssetRecord] in
                guard !batch.contains(where: { away.contains(day($0)) }) else { return [] }
                // The afternoon of a morning that is told already is a delivery of its own.
                guard let told = youngest(batch) else {
                    return batch.contains(where: isNew) ? batch : []
                }
                let from = told + PostCandidateGenerator.sittingChainGap
                return batch.filter { $0.creationDate > from && isNew($0) }
            }.map(\.stableID))
            let late = marked.subtracting(open).subtracting(shown).subtracting(hidden)
            let events = PageSizes.deliveries(of: arrivals.filter { open.contains($0.stableID) })
                + PageSizes.deliveries(of: arrivals.filter { late.contains($0.stableID) })
            return (events, isFinished ? youngest(sent).flatMap {
                calendar.date(byAdding: .day, value: 7, to: calendar.startOfDay(for: $0))
            } : nil)
        }

        /// The posts they love that hold nothing but these.
        var loved: [PostSpec] {
            input.feedState.readerChoices.loved.map(\.post).filter { post in
                !post.orderedAssetIDs.contains(where: own.contains)
            }
        }

        /// The feed that stood there, with those posts where they were.
        func putBack(into own: [PostSpec]) -> [PostSpec] {
            let standing = Set(standing.map(\.id)), left = Set(own.map(\.id))
            var queue = own, place = 0
            for post in input.feedState.queue {
                if standing.contains(post.id) { queue.insert(post, at: place) }
                if standing.contains(post.id) || left.contains(post.id) { place += 1 }
            }
            return queue
        }
    }

    /// What may be told of a library at all.
    private struct Walls {
        let prefilter: MetadataPrefilterResult
        let calibration: CalibrationPopulation?
        let sessions: [Session]
        let dedupe: DedupeResult
        let loved: Set<String>

        /// - Parameter marked: the library with every heart. `input` holds it without those of
        ///   papers.
        init(
            of input: ReplayPipelineInput, asMarked marked: [AssetRecord], isFinished: Bool = false,
            given: Set<String>? = nil, finishStage: (String, TimeInterval) -> Void = { _, _ in }
        ) {
            let prefilterStart = ProcessInfo.processInfo.systemUptime
            // This one still sees every heart. What it keeps out is not even counted, and one
            // picture more or less in the library is another feed. The walls refuse it then.
            var prefilter = MetadataPrefilter.run(
                assets: marked,
                exclusions: MetadataExclusions(feedState: input.feedState),
                configuration: input.configuration,
                shown: isFinished
                    ? Set(input.feedState.queue.flatMap(\.orderedAssetIDs)) : []
            )
            prefilter.includedAssets = PersonalDocument.withoutTheirHearts(
                prefilter.includedAssets, signals: input.signals
            )
            finishStage("metadataPrefilter", prefilterStart)
            // A pinned calibration estimates each stage's statistic, so it must
            // mirror each stage's population: the dedupe floor is computed over
            // prefiltered assets, so the sample is cut to the prefiltered slice
            // here (raw-library samples skew every percentile downward with junk
            // the real populations never contain). The generation/hero slice is
            // cut again after dedupe (`arrange`).
            let included = Set(prefilter.includedAssets.map(\.stableID))
            calibration = input.calibration.map { population in
                CalibrationPopulation(
                    assets: population.assets.filter { included.contains($0.stableID) },
                    signals: population.signals
                )
            }

            let sessionStart = ProcessInfo.processInfo.systemUptime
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
            finishStage("sessionClustering", sessionStart)

            // Dedupe runs before segmentation so events can exclude what the walls
            // rejected, and a junked frame cannot ride into a trip recap. Unscored assets
            // stay in (pendingVision is not a verdict): streaming bootstrap still needs
            // them clustered and planned.
            let dedupeStart = ProcessInfo.processInfo.systemUptime
            // A feed that stands shows what they loved already.
            loved = isFinished ? []
                : Set(input.feedState.readerChoices.loved.flatMap(\.post.orderedAssetIDs))
            dedupe = CoreDedupePolicy.run(
                assets: prefilter.includedAssets.map(\.asFound),
                sessions: sessions,
                signals: input.signals,
                configuration: input.configuration,
                calibration: calibration,
                plates: input.plates, given: given, loved: loved
            )
            self.prefilter = prefilter
            finishStage("dedupe", dedupeStart)
        }
    }

    /// Of the posts of a feed that hold one of these pictures, all that would leave them for
    /// what it is if the feed were made now: what the walls refuse, what a nursery sent beside
    /// pictures of their own, what was made out of another picture that is shown, and what
    /// nobody here took where nothing else speaks for the post. A twin is none of it.
    ///
    /// Asked without making one, of a feed that was arranged before this was known.
    public static func refused(
        in rawInput: ReplayPipelineInput, about asked: Set<String>, of feed: [PostSpec]
    ) -> Set<String> {
        let posts = feed.filter { !asked.isDisjoint(with: $0.orderedAssetIDs) }
        guard !posts.isEmpty else { return [] }
        defer {
            PlateDesk.shared.clearBench()
            PlateParts.clearBench()
        }
        func judged(
            _ rawInput: ReplayPipelineInput, given: Set<String>? = nil
        ) -> (ReplayPipelineInput, Walls) {
            var input = rawInput.normalized()
            let marked = input.assets
            input.assets = PersonalDocument.withoutTheirHearts(
                input.assets, signals: input.signals
            )
            putAwayOtherTakes(in: &input)
            return (input, Walls(of: input, asMarked: marked, given: given))
        }
        // A post made before this was known makes nobody's picture the reader's own.
        var others = rawInput
        others.feedState.queue.removeAll { !asked.isDisjoint(with: $0.orderedAssetIDs) }
        let apart = Guests.apart(from: others)
        var (input, walls) = judged(apart?.0 ?? rawInput, given: apart?.1.given)
        // Whoever has nothing else to show has a feed of these.
        let guests = walls.dedupe.welcome.isEmpty ? nil : apart?.1
        if guests == nil, apart != nil { (input, walls) = judged(rawInput) }
        let own = walls.dedupe.welcome
        let sent = guests?.walls(
            beside: input.feedState, without: [], loved: walls.loved
        ).dedupe.welcome ?? []

        // A delivery is told by itself, and its pictures are no company for the reader's own.
        func isDelivery(_ post: PostSpec) -> Bool {
            guests != nil && post.provenance.clusterID.hasPrefix(PageSizes.delivery)
        }
        func left(of post: PostSpec) -> [String] {
            post.orderedAssetIDs.filter {
                own.contains($0) || isDelivery(post) && sent.contains($0)
            }
        }
        let refused = Set(posts.flatMap(\.orderedAssetIDs)).subtracting(posts.flatMap(left))

        let assets = walls.prefilter.includedAssets, stands = feed.map(left)
        let shown = Set(stands.joined())
        let context = RankingContext(
            assets: assets, signals: input.signals, clusters: [], feedState: input.feedState,
            deviceTimeZone: input.deviceTimeZone, configuration: input.configuration,
            worthByID: PostGenerationContext.worths(
                of: assets, signals: input.signals, configuration: input.configuration
            ).scores,
            sameShot: SameShot.Context(
                assets: Dictionary(
                    assets.map { ($0.stableID, $0) }, uniquingKeysWith: { first, _ in first }
                ),
                signals: input.signals, configuration: input.configuration,
                plates: input.plates.filter { shown.contains($0.key) }
            ),
            prints: []
        )
        return refused.union(FeedRanker.leavingForTheirOrigin(
            posts.filter { !isDelivery($0) }.map(left), of: stands,
            loved: walls.loved.union(walls.dedupe.lovedAssetIDs)
                .union(assets.lazy.filter(\.isFavorite).map(\.stableID)),
            context: context
        ))
    }

    private static func arrange(
        _ rawInput: ReplayPipelineInput, guests: Guests? = nil,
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
        var input = rawInput.normalized()
        let movedClocks = MovedClock.between(rawInput.assets, input.assets)
        let assetsAsMarked = input.assets
        input.assets = PersonalDocument.withoutTheirHearts(
            input.assets, signals: input.signals
        )

        putAwayOtherTakes(in: &input)

        // The rules are part of the post. A retained post's grouping is frozen at
        // mint, so a queue carried across a rule change would show old defects beside
        // new fixes. When the epoch differs the whole queue retires and this run mints
        // it again. This outranks the lock: the lock's promise is within a session,
        // and a bump fires once, after an install has already relaunched the app.
        // History, likes and hides live in their own fields and survive.
        //
        // It retires before anything reads it. What stood in it is as welcome in the
        // new feed as anything else, and the new one is as long and ends as early as a
        // first one.
        var workingFeedState = input.feedState
        let isMadeAnew = PipelineRules.retiresQueue(input.feedState)
        let feedIsFinished = input.retainedQueueIsFinished && !isMadeAnew
        if isMadeAnew {
            workingFeedState.queue = []
            workingFeedState.rulesEpoch = PipelineRules.epoch
        }

        let walls = Walls(
            of: input, asMarked: assetsAsMarked, isFinished: feedIsFinished, given: guests?.given,
            finishStage: finishStage
        )
        var prefilter = walls.prefilter
        let sessions = walls.sessions, dedupe = walls.dedupe
        let includedAssetIDs = Set(prefilter.includedAssets.map(\.stableID))
        let includedAssetsByID = Dictionary(
            uniqueKeysWithValues: prefilter.includedAssets.map { ($0.stableID, $0) }
        )
        // When `retainedQueueIsLocked`, the retained queue is the feed the reader is
        // holding and its head is what they have already looked at. A locked post
        // leaves only when its media is gone (excluded, hidden, condemned by the
        // walls or deduped away); it is never re-ranked, moved, or evicted by a rule
        // about shape. Moving one would misalign every locked position after it,
        // because `StreamingReveal` prunes by set membership.
        let lockIsAPromise = input.retainedQueueIsLocked
            && input.configuration.streamingLockIsAPromise
            && !RuleSwitches.isDisabled("stream.lockIsAPromise")
        let lockedInputIDs: Set<String> = lockIsAPromise
            ? Set(workingFeedState.queue.map(\.id))
            : []
        // The repair waiver covers only what the reader has seen
        // (`rank.lockIsTheSeenPrefix`). `repairRetainedQueue` skips the quality guards
        // (telling limits, recipe dedup, per-asset caps, hero fraction, adjacency,
        // cooldown) for the ids it is handed, which is right for posts already read
        // and wrong for the rest of a long queue.
        //
        // Seen means, in order of preference:
        //   1. `streamingReveal.revealedPostIDs` while a reveal lock exists, the same
        //      set `StreamingRevealPolicy.pinned` puts back in front.
        //   2. Once the reveal is `nil`, the tellings banked as `wasSeen` by
        //      `TellingHistory.markSeen` on a page turn, identified by the (seed,
        //      opening asset) pair.
        // `lastShownPositions` is not evidence of seeing: it records queue positions.
        // With the rule disabled the whole retained queue is waived.
        let repairProtectedIDs = repairProtectedIDs(
            lockedInputIDs: lockedInputIDs,
            feedState: input.feedState,
            scopeToSeen: !RuleSwitches.isDisabled("rank.lockIsTheSeenPrefix")
        )
        // Both exclusions mean the media is gone, so they outrank the lock.
        let hiddenPostIDs = workingFeedState.hiddenPostIDs ?? []
        let unavailableAssetIDs = input.unavailableAssetIDs
        let hiddenStories = RuleSwitches.isDisabled("rank.hiddenStoryBarsSiblings")
            ? ReaderChoices() : workingFeedState.readerChoices
        // Nobody had read the last posts a first feed opened with. A picture of these that
        // turns out to be none for a feed goes, and the others stay together.
        let comingPostIDs = Set(input.feedState.streamingReveal?.comingPostIDs ?? [])
        func left(of post: PostSpec, _ mayStay: (String) -> Bool) -> PostSpec? {
            guard !post.orderedAssetIDs.allSatisfy(mayStay) else { return post }
            return comingPostIDs.contains(post.id) ? post.removing(
                Set(post.orderedAssetIDs.filter { !mayStay($0) }), assets: includedAssetsByID,
                deviceTimeZone: input.deviceTimeZone, configuration: input.configuration
            ) : nil
        }
        workingFeedState.queue = workingFeedState.queue.compactMap { post in
            guard !hiddenPostIDs.contains(post.id) else { return nil }
            return left(of: post) {
                includedAssetIDs.contains($0) && !unavailableAssetIDs.contains($0)
            }
        }
        workingFeedState.queue = repairRetainedQueue(
            workingFeedState.queue,
            configuration: input.configuration,
            protectedIDs: repairProtectedIDs,
            reachedIDs: input.feedState.streamingReveal?.reachedPostIDs ?? [],
            isFinished: input.retainedQueueIsFinished
        )
        workingFeedState.lastShownPositions = [:]
        for (position, post) in workingFeedState.queue.enumerated() {
            for assetID in post.orderedAssetIDs {
                workingFeedState.lastShownPositions[assetID] = position
            }
        }

        let guestsStart = ProcessInfo.processInfo.systemUptime
        let asked = guests?.walls(
            beside: input.feedState, without: unavailableAssetIDs, loved: walls.loved
        )
        let arrived = asked?.prefilter, pictures = asked?.pictures ?? [], sent = asked?.dedupe
        finishStage("guests", since: guestsStart)
        let rejectedAssetIDs = Set(
            dedupe.decisions.compactMap { decision -> String? in
                switch decision.disposition {
                case .junk, .deduped: return decision.assetID
                default: return nil
                }
            }
        )
        // Dedupe keeps one of two near-identical frames, and during a scan the better
        // one can turn up after the other has been shown. The post already shown
        // keeps its photograph; the newcomer stays out of the feed.
        //
        // The walls move too: the bar a picture has to reach is set by the pictures
        // looked at so far. What was good enough to be shown is not taken away because
        // better ones turned up.
        //
        // A finished feed gives nothing back, read or not. The twin of a picture nobody has
        // come to yet would be told a second time.
        let isStanding = feedIsFinished && !RuleSwitches.isDisabled("stream.unreadOutlivesTwin")
        let shownPostIDs = RuleSwitches.isDisabled("stream.shownOutlivesTwin") ? []
            : isStanding ? Set(workingFeedState.queue.map(\.id)) : repairProtectedIDs
        let shownAssetIDs = Set(
            workingFeedState.queue
                .filter { shownPostIDs.contains($0.id) }
                .flatMap(\.orderedAssetIDs)
        )
        let shownOutliveWalls = !RuleSwitches.isDisabled("stream.shownOutlivesWalls")
        let unreadAssetIDs = Set(
            workingFeedState.queue.filter { comingPostIDs.contains($0.id) }.flatMap(\.orderedAssetIDs)
        )
        var heldForShownIDs: Set<String> = []
        var alreadyShownShotIDs: Set<String> = []
        for decision in dedupe.decisions where shownAssetIDs.contains(decision.assetID) {
            switch decision.disposition {
            case .deduped(let keeper):
                heldForShownIDs.insert(decision.assetID)
                if !shownAssetIDs.contains(keeper) { alreadyShownShotIDs.insert(keeper) }
            // Reading one for the first time can say what it is. That is no wall that moved.
            case .junk(let reason) where shownOutliveWalls
                && (reason == .aestheticFloor || !unreadAssetIDs.contains(decision.assetID)):
                heldForShownIDs.insert(decision.assetID)
            default:
                break
            }
        }
        let eventAssets = prefilter.includedAssets.filter {
            !rejectedAssetIDs.contains($0.stableID)
                && !alreadyShownShotIDs.contains($0.stableID)
        }
        // The generation/hero anchors' real population is the dedupe
        // survivors, so the calibration slice follows the same cut. Sample
        // members are scored before the feed opens, so their junk verdicts
        // are final from the first streamed pass — the slice is stable.
        let survivorCalibration = walls.calibration.map { population in
            CalibrationPopulation(
                assets: population.assets.filter {
                    !rejectedAssetIDs.contains($0.stableID)
                },
                signals: population.signals
            )
        }

        // Old prints that were scanned have no day in common with anything.
        let savingSessions = SavingSession.all(in: prefilter.includedAssets)
        let prints = SavingSession.prints(
            of: savingSessions, among: prefilter.includedAssets
        )

        // v4: segment the timeline into capture events before any lens runs.
        let eventStart = ProcessInfo.processInfo.systemUptime
        let events = EventSegmenter.segment(
            assets: eventAssets,
            sessions: sessions,
            signals: input.signals,
            configuration: input.configuration,
            deviceTimeZone: input.deviceTimeZone,
            prints: prints
        )
        finishStage("eventSegmentation", since: eventStart)

        let lensStart = ProcessInfo.processInfo.systemUptime
        // Its tables are gone before the posts are made.
        let lensClusters = LensEngine(lenses: LensEngine.eventLenses).discover(in: LensContext(
            assets: eventAssets,
            sessions: sessions,
            events: events,
            signals: input.signals,
            referenceDate: input.referenceDate,
            deviceTimeZone: input.deviceTimeZone,
            namedPlaces: input.namedPlaces,
            configuration: input.configuration,
            calibration: survivorCalibration
        ))
        finishStage("lensDiscovery", since: lensStart)

        let pendingGuestIDs = (sent?.decisions ?? [])
            .filter { $0.disposition == .pendingVision }.map(\.assetID)
        let visionAvailableIDs = Set(dedupe.availableAssetIDs)
            .subtracting(alreadyShownShotIDs)
        // On an incremental pass, a former recipe may become utility/sub-floor
        // junk or a collapsed sibling once more signals arrive. Conservatively
        // remove that recipe; regeneration can use the keeper without silently
        // rewriting a frozen recipe or creating a new cooldown collision.
        // A finished feed keeps them: a photograph taken today does not take
        // a story away because the two look alike.
        if !input.retainedQueueIsFinished {
            workingFeedState.queue = workingFeedState.queue.compactMap { post in
                left(of: post) {
                    visionAvailableIDs.contains($0)
                        || (shownPostIDs.contains(post.id) && heldForShownIDs.contains($0))
                }
            }
        }
        // Somebody's papers never stay, whatever was promised.
        workingFeedState.queue = PersonalDocument.removed(
            from: workingFeedState.queue, signals: input.signals
        )
        workingFeedState.queue = PageSizes.removed(
            from: workingFeedState.queue, assets: input.assets + (guests?.input.assets ?? []),
            signals: input.signals, choices: workingFeedState.readerChoices,
            deviceTimeZone: input.deviceTimeZone, configuration: input.configuration
        )
        workingFeedState.queue = repairRetainedQueue(
            workingFeedState.queue,
            configuration: input.configuration,
            protectedIDs: repairProtectedIDs,
            reachedIDs: input.feedState.streamingReveal?.reachedPostIDs ?? [],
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
                // The survivors, as generation groups them, so the two stages agree on which
                // moments are finished. A pending frame the walls or dedupe rejected can never
                // join this post, so it is not worth waiting for.
                assets: eventAssets,
                judgedAssetIDs: actuallyScored,
                configuration: input.configuration
            )
        }()
        var heldSingleAssetClusters = 0
        func spansMonths(_ cluster: ClusterCandidate) -> Bool {
            let dates = cluster.assetIDs.compactMap { includedAssetsByID[$0]?.creationDate }
            guard let first = dates.min(), let last = dates.max() else { return false }
            return last.timeIntervalSince(first) > 31 * 86_400
        }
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
            if unscoredCount > 0, input.isStoryByStory, spansMonths(cluster) { return (nil, false) }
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
            // A locked post outlives its cluster's bookkeeping: a cluster may be renamed
            // or absorbed, and a cohesion demotion moves as signals arrive, while the
            // media is still there. Provisional leftovers still die here.
            //
            // This covers the whole queue, unlike the repair waiver above: narrowing it
            // to the seen prefix would delete unread posts outright.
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
            reachedIDs: input.feedState.streamingReveal?.reachedPostIDs ?? [],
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
        // Dedupe survivors only, for the paths that scan the raw pool (day backfill,
        // exceptional-frame heroes): otherwise a frame the walls or the probe called
        // junk could ride into a post. Plates cover survivors only, because two
        // captures of one app's screen look alike as two takes of a sunset do, plus
        // the twins a shown post kept, or the last look cannot see what is already in
        // front of the reader. What only lost to another take is handed over beside them:
        // it may be the original of a copy with a heart, and is asked for nothing else.
        let barred = Set(dedupe.unsureAssetIDs)
            .union(dedupe.downloadSessionAssetIDs)
            .union(unavailableAssetIDs)
            .union(workingFeedState.hiddenAssetIDs)
        let otherTakes = Set(dedupe.siblingsByKeptID.values.joined()).subtracting(barred)
        var sameShot = SameShot.Context(
            assets: includedAssetsByID,
            signals: input.signals,
            configuration: input.configuration,
            plates: input.plates.filter {
                visionAvailableIDs.contains($0.key) || heldForShownIDs.contains($0.key)
            }
        ).admitting(input.plates.filter { otherTakes.contains($0.key) })
        sameShot.lostPlates = input.plates.filter { otherTakes.contains($0.key) }
        // Places are built over the whole eligible library, not over `eventAssets`:
        // "how many days of my life happened here" must count days whose only frames
        // were bursts or screenshots.
        let places = PlaceIdentity.build(
            assets: prefilter.includedAssets,
            deviceTimeZone: input.deviceTimeZone
        )
        let placeNamer = Self.placeNamer(
            for: input, over: prefilter.includedAssets, places: places
        )
        // A repeat of a picture shows what is on it as well as the one that was kept.
        let turnedAway = Set(dedupe.decisions.compactMap { decision -> String? in
            guard case .junk = decision.disposition else { return nil }
            return decision.assetID
        })
        let generationContext = PostGenerationContext(
            assets: eventAssets,
            signals: guests?.input.signals ?? input.signals,
            referenceDate: input.referenceDate,
            deviceTimeZone: input.deviceTimeZone,
            namedPlaces: input.namedPlaces,
            configuration: input.configuration,
            baseSeed: input.seed,
            events: events,
            calibration: survivorCalibration,
            placeIdentity: places,
            withRepeats: prefilter.includedAssets.filter { !turnedAway.contains($0.stableID) },
            savingSessions: savingSessions,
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
        // A feed still being made has told what stands in it, and nothing else. Whatever
        // more was read was read in one that is gone. It stays in the history for the
        // order of a visit, and here it would keep the posts somebody knows out of the
        // new feed of a very large library.
        var told = workingFeedState
        if !feedIsFinished { told.tellingHistory = [:] }
        let generationClusters = prioritizedGenerationClusters(
            cohesiveClusters,
            feedState: told,
            limit: generationClusterLimit(
                cohesiveClusterCount: cohesiveClusters.count,
                configuration: input.configuration
            )
        )
        // Whatever the compute ceiling still holds back is waiting, not
        // missing — see `deferredGenerationAssetIDs`. Handing the set to the
        // fill pass is what stops a deferral from being spent as a lone card.
        let deferredAssetIDs = deferredGenerationAssetIDs(
            cohesive: cohesiveClusters,
            admitted: generationClusters
        )
        // Outermost on purpose: every arm below mints one-frame candidates —
        // generation's hero, the leftover-frame residue, the uncovered-day
        // stand-in, a subject collection that found one frame — and the rule is
        // about the shape that reaches the reader, not about which arm made it.
        let candidates = PostCandidateGenerator.suppressChapterShadows(
            PostCandidateGenerator.holdHeroesAwaitingSiblings(
            PostCandidateGenerator.suppressRedundantHeroes(
            PostCandidateGenerator.collectRecurringSubjects(
            PostCandidateGenerator.fillLeftoverFrames(
            PostCandidateGenerator.collapseScenerydays(
                PostCandidateGenerator.fillUncoveredDays(
                    PostCandidateGenerator.generate(
                        // The day pools its frames before the draw, not after it. `claimedElsewhere`
                        // is every cohesive cluster's membership, so a frame the compute ceiling
                        // deferred is never spent as another post's pool frame.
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
                configuration: input.configuration,
                prints: prints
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
        // A locked post that did lose its media must not come back at a new
        // position under the same id. Barring it here is what makes the
        // reveal policy's set-membership prune correct: an id is either where
        // the lock says it is, or it is not in the feed at all.
        let guestIDs = lockIsAPromise && !isMadeAnew ? guests?.input.feedState.queue.map(\.id) : nil
        let alreadyQueued = Set(workingFeedState.queue.map(\.id))
            .union(lockedInputIDs).union(guestIDs ?? [])
        let prepared: [PreparedPost]
        do {
            prepared = try PostMaterializer.prepare(
                candidates: candidates,
                tracks: input.musicTracks
            ).filter { item in
                guard !alreadyQueued.contains(item.spec.id) else { return false }
                // A post the reader dismissed, and one whose bytes are gone,
                // are barred here, before ranking, precisely so the ranker
                // sees the slot as free and fills it with the next-best
                // candidate. Dropping them after ranking (which is what the
                // App's own second pass would) leaves a shorter feed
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
            }.map { item in
                var item = item
                item.spec = item.spec.named(
                    besides: workingFeedState.readerChoices.loved, in: alreadyQueued
                )
                return item
            }
        } catch {
            prepared = []
            errors.append(String(describing: error))
        }
        finishStage("captionAndMusic", since: materializationStart)

        let rankingStart = ProcessInfo.processInfo.systemUptime
        let werePicked = input.wereChosen && Self.werePicked(
            input.assets + (guests?.input.assets ?? []),
            prefilter.decisions + dedupe.decisions + (arrived?.decisions ?? [])
                + (sent?.decisions ?? [])
        )
        /// What nothing spoke for until somebody picked it.
        let onlyPicked = werePicked
            ? Set(dedupe.unsureAssetIDs + dedupe.downloadSessionAssetIDs)
                .subtracting(unavailableAssetIDs).subtracting(workingFeedState.hiddenAssetIDs)
            : []
        let offered = Set(dedupe.availableAssetIDs).subtracting(barred.subtracting(onlyPicked))
        var eventsByID = Dictionary(
            events.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first }
        )
        let heartsAreNotes = CoreDedupePolicy.heartsAreNotes(assetsAsMarked, signals: input.signals)
        // What was marked since the feed was finished is the take that is kept now, and the
        // feed shows the other. Only the last pass can put it there.
        // A heart given in the app is never on a note.
        func counts(_ id: String) -> Bool { !heartsAreNotes || walls.loved.contains(id) }
        let isLoved = Set((dedupe.lovedAssetIDs + alreadyShownShotIDs.sorted()
            .filter { includedAssetsByID[$0]?.isFavorite == true }).filter(counts))
            .subtracting(unavailableAssetIDs).subtracting(workingFeedState.hiddenAssetIDs)
        let loved = prefilter.includedAssets.filter { isLoved.contains($0.stableID) }
        let welcome = Set(sent?.availableAssetIDs ?? [])
            .union((sent?.lovedAssetIDs ?? []).filter(counts))
        let arrivals = pictures.filter { welcome.contains($0.stableID) }
        let lovedByID = Dictionary(uniqueKeysWithValues: (loved + arrivals).map { ($0.stableID, $0) })
        let (deliveries, nextWeek) = guests?
            .deliveries(of: arrivals, beside: workingFeedState.queue) ?? ([], nil)
        for event in deliveries { eventsByID[event.id] = event }
        let lovedOccasions = occasions(
            of: loved, among: events, deviceTimeZone: input.deviceTimeZone
        )
        for event in lovedOccasions.values where eventsByID[event.id] == nil {
            eventsByID[event.id] = event
        }
        let tracks = input.musicTracks
        func ranked(
            _ posts: [PreparedPost], context: RankingContext
        ) -> (RankingResult, RankingContext) { (FeedRanker.rank(posts, context: context), context) }
        var (rankingResult, rankingContext) = ranked(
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
                evidenceFraction: input.visionScoringComplete
                    ? 1
                    : Double(input.signals.count)
                        / Double(max(1, input.assets.count)),
                isFirstChapter: input.isFirstChapter,
                opensInPieces: input.opensInPieces,
                isStoryByStory: input.isStoryByStory,
                metInPart: input.metInPart,
                feedIsFinished: feedIsFinished,
                newAssetIDs: input.newAssetIDs,
                werePicked: werePicked,
                // The same places generation used, handed over rather than
                // rebuilt: ranking's re-cut passes have to re-derive a place
                // claim from the frames a post is left holding, and a second
                // clustering over a different asset list would answer a
                // different question.
                placeIdentity: places,
                placeNamer: placeNamer,
                // …and the same face bar, for the same reason. See
                // `RankingContext.faceAreaBar`.
                faceAreaBar: PostCandidateGenerator.faceAreaBar(
                    context: generationContext
                ),
                page: input.page,
                // The same occasions the lenses were built on; see
                // `RankingContext.eventOfAsset`. A capture day is not an occasion.
                eventOfAsset: events.reduce(into: [String: String]()) {
                    map, event in
                    for id in event.assetIDs { map[id] = event.id }
                },
                worthByID: generationContext.worthinessByID,
                looks: generationContext.looks,
                sameShot: sameShot,
                prints: prints,
                offered: offered,
                arrived: Set(dedupe.downloadSessionAssetIDs)
                    .intersection(dedupe.availableAssetIDs)
                    .subtracting(dedupe.unsureAssetIDs)
                    .subtracting(unavailableAssetIDs)
                    .subtracting(workingFeedState.hiddenAssetIDs),
                hidden: input.assets.filter {
                    workingFeedState.hiddenAssetIDs.contains($0.stableID)
                },
                takes: offered.union(otherTakes),
                loved: lovedOccasions.mapValues(\.id),
                lovedPlates: input.plates.filter { isLoved.contains($0.key) },
                heartsAreNotes: heartsAreNotes,
                telling: { [eventsByID] event, pictures in
                    guard let event = eventsByID[event],
                          let candidate = PostCandidateGenerator.telling(
                              of: event, with: pictures, context: generationContext,
                              loved: lovedByID
                          ),
                          let post = try? PostMaterializer.prepare(
                              candidate: candidate, tracks: tracks
                          ),
                          !alreadyQueued.contains(post.spec.id),
                          !hiddenPostIDs.contains(post.spec.id),
                          !hiddenStories.mostlyRepeatsAHiddenStory(pictures)
                    else { return nil }
                    return post
                }
            )
        )
        // Asked again of the finished posts: ranking may trim a candidate, and
        // what it trims away can be the part that was new.
        rankingResult.posts.removeAll {
            hiddenStories.mostlyRepeatsAHiddenStory($0.orderedAssetIDs)
        }
        let standingIDs = Set(workingFeedState.queue.map(\.id))
        rankingResult.posts = rankingResult.posts.map {
            $0.named(besides: workingFeedState.readerChoices.loved, in: standingIDs)
        }
        if !feedIsFinished {
            rankingResult.posts = withoutOtherTakes(
                ofWhatTheyLovedIn: rankingResult.posts,
                beside: workingFeedState.queue + (rankingResult.rejoined ?? []),
                choices: workingFeedState.readerChoices, hearts: isLoved,
                timeZone: input.deviceTimeZone, in: sameShot
            )
        }
        // The opening must not be one post. Applied after ranking has chosen and
        // ordered, and before music sequencing, so it sees the order that ships. Only
        // newly ranked posts are touched; the retained queue contributes just its
        // page depth, which says whether the reader is still inside the opening.
        //
        // Neither guard runs over an opening the storefront pass arranged: it already
        // weighs post length and whether a post can name its day, and chose each slot
        // against its neighbours.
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
        // Behind everything, and moving none of it, comes what somebody sends the reader.
        if let guests, input.visionScoringComplete, !input.isFirstChapter {
            rankingContext.assets += arrivals
            rankingContext.signals = guests.input.signals
            rankingContext.sameShot = SameShot.Context(
                assets: sameShot.assets.merging(lovedByID) { own, _ in own },
                signals: guests.input.signals, configuration: input.configuration,
                plates: sameShot.plates.merging(input.plates.filter { welcome.contains($0.key) }) { $1 }
            )
            FeedRanker.tellGuests(
                deliveries, marked: guests.marked, loved: guests.loved, beside: guests.standing,
                up: isMadeAnew ? [] : input.standingAssetIDs, nextWeek: nextWeek, in: &rankingResult,
                context: rankingContext
            )
        }
        // Captions are a place and a date, so there is no rewording pass after
        // ranking. The same afternoon told twice is grouping's problem.
        if !rankingResult.posts.isEmpty {
            do {
                // A post cut from another one was made while they were ranked.
                let candidates = prepared.map(\.candidate)
                    + (rankingResult.mintedCandidates ?? [])
                var moodsByCandidateID = Dictionary(
                    candidates.map { ($0.id, $0.musicMood) },
                    uniquingKeysWith: { first, _ in first }
                )
                // A mood is from before a grave joined the post, and nobody who made it knew
                // of the other takes that were put aside.
                let hardDays = HardDays(assets: includedAssetsByID, signals: input.signals)
                for post in rankingResult.posts where hardDays.isHard(post) {
                    moodsByCandidateID[post.provenance.candidateID]?.energy = 0
                    moodsByCandidateID[post.provenance.candidateID]?.valence = 0
                }
                let hearts = workingFeedState.readerChoices
                let library = hearts.loved.isEmpty ? [] : Set(
                    (rawInput.assets + (guests?.input.assets ?? [])).lazy.map(\.stableID)
                )
                rankingResult.posts = try MusicSequencePlanner.assign(
                    posts: rankingResult.posts,
                    moodsByCandidateID: moodsByCandidateID,
                    tracks: input.musicTracks,
                    priorTrackIDs: workingFeedState.queue.map(\.trackID),
                    keeping: hearts.songs(of: rankingResult.posts) {
                        !library.contains($0) && !hearts.isStillToArrive($0)
                    }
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
        state.hiddenAssetIDs = rawInput.feedState.hiddenAssetIDs
        state.readerChoices = rawInput.feedState.readerChoices
        func knowingItsNight(_ post: PostSpec) -> PostSpec {
            post.knowingItsNight(
                of: post.orderedAssetIDs.compactMap { includedAssetsByID[$0] },
                arrived: rankingContext.arrived, signals: input.signals
            )
        }
        func worded(_ post: PostSpec, moved: Set<String>) -> PostSpec {
            let post = knowingItsNight(post.keeping(movedClocks, of: moved))
            let members = post.orderedAssetIDs.compactMap { includedAssetsByID[$0] }
            guard let namer = rankingContext.placeNamer else { return post }
            return namer.finishing(post, of: members)
        }
        // More of its own minute may join a post that nobody has been to. While the library
        // is read, one that was read stays as it was, for whoever swipes back to it. In a
        // finished feed it joins that one too: no other post will tell it.
        let reached = state.streamingReveal?.reachedPostIDs ?? []
        for post in rankingResult.rejoined ?? [] where !reached.contains(post.id) {
            if let place = state.queue.firstIndex(where: { $0.id == post.id }) {
                let joined = Set(post.orderedAssetIDs)
                    .subtracting(state.queue[place].orderedAssetIDs)
                state.queue[place] = worded(post, moved: joined)
            }
        }
        if let guests { state.queue = guests.putBack(into: state.queue) }
        // A post from before an evening could go on past midnight is asked once.
        for place in state.queue.indices
        where state.queue[place].captionInputs?.dayWitness?.isOneNight == nil {
            state.queue[place] = knowingItsNight(state.queue[place])
        }
        // The queue must never hold two posts with one id: the pager's diffable
        // snapshot traps on a duplicate identifier and crashes the app. Ranking
        // rejects retained ids and the split pass skips retained part offsets; this
        // holds even if a future producer forgets. The retained copy wins, since the
        // reader may have seen it.
        var queueIDs = Set(state.queue.map(\.id))
        rankingResult.posts = rankingResult.posts
            .map { worded($0, moved: Set($0.orderedAssetIDs)) }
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
            state = TellingHistory.record(post, in: state, wasSeen: false)
        }
        state.lastShownPositions = [:]
        for (position, post) in state.queue.enumerated() {
            for assetID in post.orderedAssetIDs {
                state.lastShownPositions[assetID] = position
            }
        }
        if input.wereChosen, LostHeaders.wereTappedOneByOne(input.assets) {
            let told = input.assets.filter {
                $0.isExcusedForItsHeader && state.lastShownPositions[$0.stableID] != nil
            }
            state.vouch(for: told.map(\.stableID))
        }

        prefilter.decisions += arrived?.decisions ?? []
        var decisionsByAsset = Dictionary(
            uniqueKeysWithValues: prefilter.decisions.map { ($0.assetID, $0) }
        )
        for decision in dedupe.decisions + (sent?.decisions ?? []) {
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
        let decisions = (input.assets + (guests?.input.assets ?? []))
            .compactMap { decisionsByAsset[$0.stableID] }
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
            promisePlan: { [
                // Not the whole input: whoever keeps the answer would keep all its prints.
                assets = prefilter.includedAssets, today = input.referenceDate,
                budget = input.visionAssetBudget, configuration = input.configuration,
                first = input.calibrationFrontloadAssetIDs
            ] in
                var plan = VisionPromisePrioritizer.plan(
                    clusters: lensClusters,
                    assets: assets,
                    referenceDate: today,
                    alreadyScoredAssetIDs: actuallyScored,
                    assetBudget: budget,
                    configuration: configuration,
                    frontloadAssetIDs: first
                )
                plan.orderedAssetIDs += pendingGuestIDs
                return plan
            },
            readyClusterIDs: readyClusterIDs,
            generationClusterIDs: generationClusters.map(\.id),
            preparedPosts: prepared,
            rankingResult: rankingResult,
            dedupeResult: dedupe,
            stageTimings: timings,
            pipelineErrors: errors
        )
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

    /// The occasion each of these pictures was taken in, which was made without them: the
    /// one whose pictures lie around it, or end or begin within one sitting of it.
    /// Otherwise its day is one of its own.
    private static func occasions(
        of assets: [AssetRecord], among events: [CaptureEvent], deviceTimeZone: TimeZone
    ) -> [String: CaptureEvent] {
        let gap = PostCandidateGenerator.sittingChainGap
        return assets.reduce(into: [:]) { occasions, asset in
            let date = asset.creationDate
            func away(_ event: CaptureEvent) -> TimeInterval {
                max(0, event.startDate.timeIntervalSince(date),
                    date.timeIntervalSince(event.endDate))
            }
            let day = PlaceIdentity.localDayIndex(for: asset, deviceTimeZone: deviceTimeZone)
            occasions[asset.stableID] = events.filter { away($0) <= gap }
                .min { (away($0), $0.id) < (away($1), $1.id) }
                ?? CaptureEvent(
                    id: "loved-\(day.map(String.init) ?? asset.stableID)", assetIDs: [],
                    startDate: date, endDate: date, localDayKey: ""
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
    /// Relative to the library, because cluster count grows with assets. A fixed
    /// limit cuts the tail of the priority order, which is the already-told
    /// clusters, and `fillUncoveredDays` then re-mints their days as single
    /// frames. `postGenerationMaximumClusters` is only the floor, and
    /// `postGenerationClusterCeiling` a compute guard.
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

    /// The assets of cohesive clusters the cap did not admit.
    ///
    /// Being capped out means deferred, not uncovered. The priority order rotates
    /// between passes, so a held-back occasion is told on a later pass unless
    /// `fillUncoveredDays` spends it first as a single-frame stand-in, which banks
    /// the day in the telling history. So generation is told which days are only
    /// waiting. This needs the scaled limit above: with a tight fixed limit,
    /// withholding the stand-in just deletes the occasion.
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
        ).union(TellingHistory.deliveredHistory(in: feedState).keys)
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
        // What a first feed opened with was arranged as well as what stands before it.
        return lockedInputIDs.intersection(
            seenPostIDs(in: feedState).union(feedState.streamingReveal?.comingPostIDs ?? [])
        )
    }

    /// The retained posts the reader has actually been shown.
    ///
    /// The two sources are the two lives a feed has. While the streaming
    /// reveal is alive it keeps the record itself — `revealedPostIDs` is the
    /// shown prefix plus the lookahead margin, in shown order — and it is
    /// authoritative because it is the same list the app pins the assembly
    /// back to. Once the pass settles the reveal retires to `nil` and the
    /// only durable record of a reader's thumb is the telling history:
    /// `wasSeen` is written by `TellingHistory.markSeen` on a page turn and
    /// never by ranking (see `TellingRecord.wasSeen` for the 117-occasion
    /// incident that put the flag there), so it is the one field that can
    /// tell a post the reader reached from a post that merely sat in a queue.
    ///
    /// A telling's identity is `(seed, openingAssetID)` under its occasion
    /// key — the pair `TellingHistory` has always deduped on. Two retained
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

    /// Whole or parts, inside an existing queue. `retainedParentGroups` stops a
    /// half being ranked beside a parent the reader holds, but cannot undo a
    /// queue that already holds both.
    ///
    /// For each partition group that holds a parent and at least one kind, one
    /// side goes. What the reader has seen wins, so a seen kind beside an unseen
    /// parent removes the parent; a tie goes to the parent, which tells the
    /// occasion whole. After one repair the condition is false, so no post moves on
    /// later runs. Behind `rank.kindsShipWholeOrNotAtAll`.
    ///
    /// While a library is read for the first time a post may be promised long before
    /// anybody comes to it. What somebody has been to (`reachedIDs`) wins over that.
    /// Where it is the whole and a part of it, nothing leaves any more: the pictures of
    /// a post that left behind their back would be told to them again.
    static func kindPartitionRepairs(
        _ queue: [PostSpec],
        protectedIDs: Set<String>,
        reachedIDs: Set<String> = []
    ) -> Set<String> {
        guard !RuleSwitches.isDisabled("rank.kindsShipWholeOrNotAtAll") else {
            return []
        }
        // Read off the id generation minted: a queued post that swallowed a foreign
        // frame wears `occasion:<id>:folded`.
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
            let isReadInPart = kinds.contains(where: reachedIDs.contains)
            let isReadWhole = parents.contains(where: reachedIDs.contains)
            if isReadInPart, isReadWhole { continue }
            let seenKind = kinds.contains { protectedIDs.contains($0) }
            let seenParent = parents.contains { protectedIDs.contains($0) }
            dropped.formUnion(
                isReadInPart || !isReadWhole && seenKind && !seenParent ? parents : kinds
            )
        }
        return dropped
    }

    private static func repairRetainedQueue(
        _ queue: [PostSpec],
        configuration: TuningConfiguration,
        protectedIDs: Set<String> = [],
        reachedIDs: Set<String> = [],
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
            queue, protectedIDs: protectedIDs, reachedIDs: reachedIDs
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
            // Adjacency mirrors the ranker's rules: the same cluster never sits adjacent
            // (story siblings exempt), and a lens repeats only as a run of three
            // single-frame heroes. A blanket same-lens ban would drop legally ranked
            // posts from a retained queue.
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
