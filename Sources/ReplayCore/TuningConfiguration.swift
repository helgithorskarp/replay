import Foundation

public struct TuningConfiguration: Codable, Hashable, Sendable {
    public struct SelectionWeights: Codable, Hashable, Sendable {
        public var quality: Double
        public var cohesion: Double
        public var coverage: Double
        public var people: Double
        public var diversity: Double
        public var seedJitter: Double
        public var variantLaneDiversity: Double

        public init(
            quality: Double = 0.20,
            cohesion: Double = 0.24,
            coverage: Double = 0.35,
            people: Double = 0.10,
            diversity: Double = 0.30,
            seedJitter: Double = 0.018,
            variantLaneDiversity: Double = 0.085
        ) {
            self.quality = quality
            self.cohesion = cohesion
            self.coverage = coverage
            self.people = people
            self.diversity = diversity
            self.seedJitter = seedJitter
            self.variantLaneDiversity = variantLaneDiversity
        }
    }

    public struct VisionPromiseWeights: Codable, Hashable, Sendable {
        public var size: Double
        public var lensConfidence: Double
        public var temporalSpread: Double
        public var recency: Double
        /// How much finishing a half-scored cluster counts. The readiness gate needs
        /// `ceil(0.8 x eligible)` members scored, and a moment short of that is cut
        /// to a lone hero, so the frames already scored are wasted. Ranked highest of
        /// the five because finishing costs fewer decodes than opening a new moment.
        public var completion: Double

        public init(
            size: Double = 0.35,
            lensConfidence: Double = 0.40,
            temporalSpread: Double = 0.15,
            recency: Double = 0.10,
            completion: Double = 0.50
        ) {
            self.completion = completion
            self.size = size
            self.lensConfidence = lensConfidence
            self.temporalSpread = temporalSpread
            self.recency = recency
        }
    }

    public struct RankingWeights: Codable, Hashable, Sendable {
        public var forgottenAge: Double
        public var quality: Double
        public var cohesion: Double
        public var people: Double
        public var lensConfidence: Double
        public var likedAffinity: Double
        public var storyDepth: Double
        public var surfacingFreshness: Double
        public var monthDiversity: Double
        public var openingLensDiversity: Double
        public var eraDiversity: Double
        public var archetypeDiversity: Double
        /// Rewards a post for contrasting in depth with the last few shown,
        /// so the feed alternates long stories and single frames instead of
        /// spending every deep telling up front and thinning as it is read.
        public var depthRhythm: Double
        public var firstPostImpact: Double
        /// How much a single-frame post loses when the caption engine had nothing to
        /// say about it (`caption.namesNothing`). A penalty and not a veto, because
        /// that is common; it only sorts pages that say something above pages that
        /// only print the date.
        public var mutedHero: Double
        /// How much a post loses for being one framing filmed over and over (a
        /// video-dominated pool, one face per frame, face-rect spread under the
        /// retake floor). `isStaticRetakeSeries` refuses these a grouped telling
        /// unless the camera never stopped; the ones that get through show nothing
        /// new on each swipe. A penalty and not a veto, so the session survives.
        public var staticReel: Double
        public var seedJitter: Double

        public init(
            forgottenAge: Double = 0.24,
            quality: Double = 0.22,
            cohesion: Double = 0.22,
            people: Double = 0.10,
            lensConfidence: Double = 0.18,
            likedAffinity: Double = 0.04,
            storyDepth: Double = 0.16,
            surfacingFreshness: Double = 0.012,
            monthDiversity: Double = 0.16,
            openingLensDiversity: Double = 0.035,
            eraDiversity: Double = 0.05,
            archetypeDiversity: Double = 0.025,
            depthRhythm: Double = 0.25,
            firstPostImpact: Double = 0.20,
            mutedHero: Double = 0.06,
            staticReel: Double = 0.15,
            seedJitter: Double = 0.001
        ) {
            self.forgottenAge = forgottenAge
            self.quality = quality
            self.cohesion = cohesion
            self.people = people
            self.lensConfidence = lensConfidence
            self.likedAffinity = likedAffinity
            self.storyDepth = storyDepth
            self.surfacingFreshness = surfacingFreshness
            self.monthDiversity = monthDiversity
            self.openingLensDiversity = openingLensDiversity
            self.eraDiversity = eraDiversity
            self.archetypeDiversity = archetypeDiversity
            self.depthRhythm = depthRhythm
            self.firstPostImpact = firstPostImpact
            self.mutedHero = mutedHero
            self.staticReel = staticReel
            self.seedJitter = seedJitter
        }
    }

    public var minimumPixelArea: Int
    public var sessionTimeGap: TimeInterval
    public var sessionDistanceGapKilometers: Double
    public var placeGridDegrees: Double
    public var tripMinimumDays: Int
    public var tripDistanceFromHomeKilometers: Double
    public var tripMaximumInterSessionGap: TimeInterval
    public var tripMaximumDays: Int
    public var homeMinimumDistinctDays: Int
    /// Fewest captures an outing may hold. Much of what a person wants back is
    /// only two or three frames, so a high floor loses those occasions.
    /// library from 70 posts at 69% coverage to 91 at 77%.
    public var outingMinimumAssets: Int
    /// Fewest assets a multi-image story may contain. Real sparse libraries
    /// hold many 4-5 capture moments; requiring six turned all of them into
    /// nothing, leaving single-photo hero posts to fill the feed.
    public var minimumStoryAssets: Int
    /// A cluster below this worthiness score generates no multi-photo posts.
    /// Grouping quality and post-worthiness are different questions: four
    /// photos of a heartburn-tablet box group perfectly and still do not
    /// belong in a memories feed.
    public var minimumPostWorthiness: Double
    /// Minimum captures on one local day for `DayLens` to tell it. Four covers
    /// most non-screenshot assets while excluding incidental one-offs.
    public var dayMinimumAssets: Int
    public var placeAffinityMinimumSessions: Int
    public var placeAffinityMinimumMonths: Int
    public var seasonMinimumAssets: Int
    /// Floor for a single-frame hero with no person and no experience context in
    /// it. Junk without a subject tends to score in the low 0.7s, keepers such
    /// as a sky or a landscape above 0.85.
    /// How strongly a clip of a real experience outranks a prettier still.
    /// The knee is the duration at which a clip earns the full bonus.
    public var experienceVideoBonusBase: Double
    public var experienceVideoBonusSpan: Double
    public var experienceVideoDurationKnee: Double
    public var heroSubjectlessMinimumAesthetic: Double
    public var heroAestheticPercentile: Double
    public var heroMinimumLabelConfidence: Double
    public var burstMaximumGap: TimeInterval
    /// A post whose whole span fits inside this is one moment, not a
    /// story, and ships as its single best frame.
    public var oneMomentSpan: TimeInterval
    /// The same-moment test. Two frames are the same moment when they are close
    /// in both embedding distance and capture time; either measure alone
    /// separates them worse.
    /// when they are close in BOTH.
    public var sameMomentDistance: Double
    public var sameMomentWindow: TimeInterval
    /// The same test at the looser bar one page is judged by: "if I swipe, does
    /// the picture change?" Frames of one scene often sit between
    /// `sameMomentDistance` and this value, and would otherwise read as the same
    /// photograph repeated. Above about 0.45 a pair is as likely to differ as
    /// not. Only consulted together with `sameMomentWindow`; on its own the
    /// radius removes too much.
    public var sameMomentPageDistance: Double
    public var dedupeDistance: Double
    public var utilityAestheticPercentileFloor: Double
    /// Learned junk model over the image embedding. Absent means the hand
    /// written walls decide alone, which is the behaviour every earlier
    /// generation had.
    public var junkProbe: JunkProbe?
    /// The frame-worthiness head, trained on the same features as the junk probe.
    /// When present it replaces the aesthetic-driven quality gates (hero
    /// thresholds, quality floor, greedy quality term) rather than feeding them,
    /// because the aesthetic score barely tells memorable frames apart.
    /// (below chance) at ordering must above nice.
    public var worthinessProbe: JunkProbe?
    /// A single frame is hero-worthy when the head puts it here or above.
    public var worthinessHeroThreshold: Double
    /// Pool-qualification floor when the head is present (replaces the
    /// library-wide 12th-percentile aesthetic floor).
    public var worthinessFloorThreshold: Double
    /// At or above this the probe condemns on its own.
    public var junkProbeJunkThreshold: Double
    /// At or below this the probe *rescues*: the semantic walls are skipped.
    /// This direction is the one that matters most — the walls' recall damage
    /// is concentrated in frames they are confident about and wrong about.
    public var junkProbeKeepThreshold: Double
    /// The rescue bar for frames with no face in them, tighter than the general
    /// one: a faceless frame the probe leans toward is as likely to be work
    /// documentation as a memory.
    /// evidence the pipeline has that a frame is about something.
    public var junkProbeFacelessKeepThreshold: Double
    /// The condemn bar for frames whose file header names no camera. Saved
    /// content is overwhelmingly headerless, so the probe needs less conviction
    /// there. Press photography is the hard case: it is professionally shot, so
    /// aesthetic and face signals argue for it.
    /// professionally shot, so aesthetic and face signals all argue for it.
    public var junkProbeNoCameraJunkThreshold: Double
    /// How many assets in this library must already carry a camera-header result
    /// before `CameraHeaderPrior` estimates the missing ones at all. Below it
    /// every unknown reads the old midpoint, as it does for a new user whose
    /// library is still in iCloud.
    public var cameraHeaderPriorMinimumSample: Int
    /// How many attested assets a single provenance cell needs before its own
    /// rate is trusted over the roll's overall rate. Thirty is where a rate
    /// stops being three coin flips; below it the cell falls back rather than
    /// guessing loudly from a handful.
    public var cameraHeaderPriorMinimumCell: Int
    /// How far either side of a frame counts as "the same bout" of shooting, in
    /// seconds. `0` disables the neighbourhood tiebreaker. Ten minutes works
    /// best; by thirty the bout is over and the signal dilutes.
    /// 0.73) because a bout is over by then.
    public var neighbourhoodContextWindow: TimeInterval
    /// How far apart two frames can be and still count as the same picture
    /// for cross-post lookalike spending, in seconds. Window-only by design:
    /// across a longer gap, similar-looking frames are legitimately different
    /// moments, and spending them flat cost four covered memories per run.
    public var crossPostLookalikeWindow: TimeInterval
    /// Inside the probe's gray zone, a frame whose neighbours average at or
    /// above this is taken as junk, and at or below `keep` as a memory.
    /// Defaults are deliberately unreachable (1.1 / -1) so the tiebreaker is
    /// off unless a profile asks for it.
    public var neighbourhoodJunkThreshold: Double
    public var neighbourhoodKeepThreshold: Double
    /// Below this aesthetic score, a Vision `isUtility` flag is taken at face
    /// value. Above it the flag needs other corroboration, because the flag
    /// alone fires on about half of a real camera roll.
    public var utilityVisionAestheticCeiling: Double
    public var semanticUtilityTextRegionCount: Int
    public var semanticUtilityTextCoverage: Double
    /// Text GEOMETRY that corroborates the learned probe's conviction — a
    /// screenshot, a receipt or a meme carries writing the way a photograph
    /// does not. Roughly half the semantic wall's own bar, because here it is
    /// only ever a second opinion on a frame the probe already convicted.
    public var corroborationTextRegionCount: Int
    public var corroborationTextCoverage: Double
    public var cohesionFeatureWeight: Double
    public var cohesionLabelWeight: Double
    public var cohesionDemotionThreshold: Double
    /// Streaming readiness: while a cluster still has unscored members, it may
    /// generate posts only once this fraction of its eligible assets carries
    /// actual Vision signals, so half-scored stories cannot publish incoherent
    /// recipes mid-index.
    public var streamingClusterReadyFraction: Double
    /// Large clusters (long trips, seasons) become eligible after this many
    /// scored assets even below the ready fraction; selection pools are bounded
    /// well under this anyway.
    /// Smallest half a two-story split may leave behind.
    public var splitMinimumGroupSize: Int
    /// Centroid distance two halves must clear to be two stories.
    ///
    /// This arm fires rarely but is not dead: it covers an evening whose two
    /// stories are interleaved in time, so there is no temporal seam, and differ
    /// only in appearance, where `kindPartitions` needs two signals and stands
    /// down (a concert and the afterparty, say).
    public var splitSeparationThreshold: Double
    /// How loose either half may be and still read as one story.
    public var splitTightnessThreshold: Double
    public var streamingClusterReadyMaximumAssets: Int
    public var archetypeMinimumCohesion: [PostArchetype: Double]
    public var variantsPerArchetype: Int
    /// Hero variants rotate through a cluster's quality ranking, so this is how
    /// many distinct frames of a cluster ever get a hero candidate; a moment
    /// beyond that number can never ship as a single. Raising it costs
    /// candidates, not posts; the ranker's caps still decide.
    public var heroVariantsPerCluster: Int
    /// Refuse a montage or photoDump whose mean member junk-probe score is at or
    /// above this. Accidental captures (pocket shots) pass every per-frame wall,
    /// but the probe suspects each of them a little, and the average shows it.
    /// 1 or more disables.
    public var poolJunkProbeVetoThreshold: Double
    /// The condemn bar for a frame about to become a post by itself.
    ///
    /// Refusing a lone card is cheap (the asset stays, and a cluster promotes
    /// another frame), while `junkProbeJunkThreshold` drops an asset for good
    /// and is priced for precision. So this bar is stricter; a lower number
    /// refuses more. A junk frame inside a carousel flickers past, but alone on a
    /// page it is the post.
    ///
    /// 1 or more disables. It is a default here and not a profile knob so that
    /// `replay-eval` and `hybridcheck.sh`, which build from
    /// `TuningConfiguration.default`, exercise it.
    public var lonePostJunkThreshold: Double
    /// The share of the frame a face must cover for a lone frame to have
    /// earned a full-bleed card of its own. `0` disables.
    ///
    /// The face arm admits lone frames that are far more often memorable than
    /// the aesthetic arm beside it does (`heroSubjectlessMinimumAesthetic`),
    /// whose score is close to chance there.
    ///
    /// A frame that fails is not deleted: it mints no `heroShot` candidate, so it
    /// falls through to `fillLeftoverFrames` and ships in a month or quarter grid.
    /// present.
    public var lonePostMinimumFaceArea: Double
    /// Fewest pixels along the long edge for a frame to fill a full-bleed
    /// card on its own. `0` disables.
    ///
    /// A `heroShot` is drawn edge to edge on a screen wider than 1100 pixels, so
    /// a smaller frame cannot fill it. It also works as a provenance test:
    /// pictures saved from the web or forwarded through messengers arrive small.
    /// Nothing here asks what is depicted.
    ///
    /// The bar filters the pool and never condemns: a refused frame ships in a
    /// grid. It does not apply to frames inside multi-frame posts, where a small
    /// frame is only one among many.
    public var lonePostMinimumLongSide: Int
    /// The share of the library's OWN large-picture size (`largeLongSide`, the
    /// 90th percentile of its long edges) that a frame must reach to be
    /// allowed a card. `0` disables the relative arm.
    ///
    /// `lonePostMinimumLongSide` is a fact about a phone screen, but applied alone
    /// it assumes the library was shot on a comparable camera: a library of
    /// small photographs would lose every hero post. This arm judges a frame
    /// against the library's own contents.
    ///
    /// The arms combine as `max(hardMinimumLongSide, min(absolute, fraction ×
    /// largeLongSide))`, so the relative arm only ever relaxes the screen bar,
    /// and the 400-pixel floor stays absolute.
    ///
    /// A high percentile rather than the median, because dedupe collapses bursts
    /// of full-size camera frames and pulls the median of what survives down.
    /// assumed.
    public var lonePostLongSideLibraryFraction: Double
    /// Least share of a full-bleed 9:16 page a frame must cover, once
    /// aspect-fitted, to be allowed that page all to itself. `0` disables.
    ///
    /// The long-side bars ask whether a frame has enough pixels for a card; this
    /// asks whether it is the right shape. Drawn as a `heroShot`, a 16:9 clip
    /// covers about 32% of the page and a panorama far less. One third admits
    /// every shape a camera takes and refuses video and wider.
    ///
    /// Failing this is a demotion, not a deletion: see `isPresentationDemoted`.
    ///
    /// Ships disabled at 0. A grid of one frame is still a full-bleed card
    /// (`PostTemplates` branches on `visibleAssetIDs.count > 1`), and the only
    /// grid archetype, `photoDump`, strips video, so a demoted frame on its own
    /// has nowhere to go and is lost.
    public var lonePostMinimumPageFill: Double
    /// Long-edge pixels below which a file is a thumbnail of a photograph, not a
    /// photograph, whatever any model says about it. `0` disables. Unlike
    /// `minimumPixelArea`, the junk probe cannot rescue a frame below this.
    public var hardMinimumLongSide: Int
    /// A dedupe group is "peopled" — and keeps several frames instead of
    /// collapsing to one — when any face covers this share of a frame (or
    /// when any frame holds two-plus faces of any size).
    public var dedupePeopledMinimumFaceArea: Double
    /// How many hero posts one cluster may ship. A second hero is admitted only
    /// when it fails the same-moment test against every hero the cluster has
    /// shipped, so the same picture is never re-admitted.
    public var maximumHeroTellingsPerCluster: Int
    public var postGenerationMaximumPoolSize: Int
    /// The floor under how many cohesive clusters one pass hands to generation.
    /// A fixed cap deletes content as a library grows, and what it cuts first is
    /// the already-told clusters, which grouped well last pass.
    /// `ReplayPipeline.generationClusterLimit` derives the real limit from the
    /// library's own cluster count and keeps this as the floor.
    public var postGenerationMaximumClusters: Int
    /// The absolute compute guard on generation, and the only reason a cohesive
    /// cluster may still be held back. Generation is linear in admitted clusters,
    /// at about 1 ms or less each, so this bounds the pathological case at a few
    /// seconds; a library needs tens of thousands of assets to reach it.
    public var postGenerationClusterCeiling: Int
    public var minimumFeedPosts: Int
    /// Under this many posts a finished feed goes on with its best lone
    /// photographs instead of ending where its stories do. See
    /// `RankingPolicy.shortestFeedWithoutLonePhotographs`.
    public var shortFeedPosts: Int
    public var maximumRankingCandidates: Int
    public var maximumFeedPosts: Int
    public var maximumAssetUsesPerFeed: Int
    public var maximumClusterArchetypeTellings: Int
    /// Total posts one cluster may contribute across all archetypes. Without
    /// it a single season cluster produced two photo dumps plus two season
    /// recaps, so four of the first eight posts were the same summer.
    public var maximumClusterTellings: Int
    /// Seconds within which posed multi-face frames form one pose session.
    public var poseSessionWindow: TimeInterval
    /// Embedding distance under which posed frames are the same session.
    public var poseSessionDistance: Double
    /// Frames one pose session may put in a single post.
    public var maximumFramesPerPoseSession: Int
    /// Videos one post may carry before extras spill to sibling posts.
    public var maximumVideosPerPost: Int
    /// Near-duplicate survivors kept when people are in frame.
    public var dedupePeopleKeepCount: Int
    /// Occasion size at or below which a two-frame vignette is a full story.
    public var vignetteMaximumAssets: Int
    /// A vignette is one tight moment: its captures must fit in this window.
    public var vignetteMaximumSpan: TimeInterval
    /// Face-rect spread below which a video series is a static re-take reel.
    public var retakeFaceRectSpread: Double
    /// Frame count at which a multi-frame post outranks its occasion's hero.
    public var heroSuppressionStoryFrames: Int
    /// Centroid distance two chapters must differ by to stay separate posts.
    public var chapterMinimumSceneChange: Double
    /// Frames each chapter aims for.
    public var chapterTargetAssets: Int
    /// Frames below which a chapter is not worth cutting out.
    public var minimumChapterAssets: Int
    /// Distinct showable assets an occasion must offer to earn each extra post.
    /// Too low a number turns one concert into many posts of the same thing in
    /// different words. At twenty, 9 frames earn one telling, 21 earn two and 51
    /// earn three. Story siblings (chapters) are not counted against it.
    public var occasionAssetsPerTelling: Int
    /// Ceiling on posts from one occasion, however much material it holds.
    public var maximumOccasionTellings: Int
    public var maximumHeroFraction: Double
    public var assetCooldownPositions: Int
    public var semanticEventCooldownPositions: Int
    public var semanticEventMaximumGap: TimeInterval
    public var semanticEventMinimumLabelSimilarity: Double
    public var openingCount: Int
    public var openingMinimumMonths: Int
    public var openingMinimumLenses: Int
    public var openingMaximumHeroPosts: Int
    public var openingCandidatePoolSize: Int
    public var openingBeamWidth: Int
    public var forgottenMinimumYears: Double
    public var forgottenMaximumYears: Double
    public var visionPromiseWeights: VisionPromiseWeights
    /// Assets emitted per cluster per round of the interleaved scoring plan.
    /// Small enough that a mega-cluster cannot dominate any prefix, large
    /// enough that clusters accumulate usable material quickly.
    public var visionPromiseChunkSize: Int
    /// Recurring-subject budget: standalone subject-majority posts allowed per
    /// subject per calendar month. 0 disables the budget.
    ///
    /// Set to 99, which no month reaches, so it is effectively off while the
    /// ledger stays visible in diagnostics. A flood of one subject is prevented
    /// by `recurringSubjectMinimumFrames`, which collects scattered singles into
    /// one post, and by the adjacency and cooldown repairs, which space what
    /// remains. A low budget costs coverage, more under the bounded reveal
    /// window: posts the reader has locked spend it, and a better telling that
    /// arrives later is refused. The window and this value belong together.
    public var recurringSubjectStandalonePerMonth: Int
    /// A day carrying at least this many non-subject camera assets counts as
    /// occasion evidence: its subject moments belong to the day, not to the
    /// subject, and escape the budget.
    public var occasionEvidenceMinimumDayAssets: Int
    /// A subject is only paced once its standalone posts span at least this
    /// many distinct days (and three months) — the discovery bar that keeps
    /// a life from being mistaken for a topic.
    public var recurringSubjectDiscoveryMinimumDays: Int
    /// Feed slots that must separate two posts telling one capture occasion. Not
    /// a budget: nothing refuses a post over it; `spreadRepetition` only reorders
    /// the finished feed. 0 disables. A screenful is the unit: no two cells of a
    /// twelve-cell window should read as the same afternoon.
    public var occasionSpacingPositions: Int
    /// Feed slots that must separate two posts that open on one recurring
    /// subject. The reader judges a slot by the picture it arrives on, so the
    /// unit is the opener, not the post's majority — two dog days from
    /// different years share no month, cluster or event and every other rule
    /// in ranking scores them as unrelated. 0 disables.
    public var recurringSubjectSpacingPositions: Int
    /// Whether the recurring-subject gap is a hard one.
    ///
    /// `spreadRepetition` normally relaxes a spacing target it cannot afford
    /// (slots left divided by posts still carrying the key), because a feed
    /// where 23% of slots open on one animal cannot honour twelve slots and
    /// ends up bunching the residue at the tail. Once the budget wall has cut
    /// that share to single digits the feed CAN afford the gap, and afford()
    /// then does nothing but re-admit the bunching it was invented to smooth.
    public var recurringSubjectSpacingIsHard: Bool
    /// How close two arriving pages may look before the feed treats them as the
    /// same picture: Euclidean distance in the 768-d sidecar embedding. Event ids
    /// and the label vocabulary cannot see two posts that simply look identical;
    /// the embedding can. 0 disables.
    public var openerSameLookDistance: Double
    // MARK: - The global sequencer
    //
    // `spreadRepetition` spaces by delaying, which piles its debt up at the end
    // of the feed. `globalSequence` instead permutes the same posts under an
    // energy, so a conflict can also be resolved by moving something earlier. The
    // weights are knobs so that the sweep that chose them can be run again.
    /// How much the ranker's quality order is worth against visual variety. Low
    /// values scatter the ranker's best posts down the feed; high values leave
    /// the head as ranked but barely separate look-alike posts. 3.0 is a taste
    /// call between the two: it cuts family collisions by more than a fifth and
    /// keeps the top of the ranking close to the top.
    public var sequenceDriftWeight: Double
    /// Two slots inside one screenful drawn from one visual family: the term
    /// `openerSameLookDistance` cannot express, because two photographs of one
    /// dog sit 0.6-0.9 apart and the bar is 0.55.
    public var sequenceFamilyWeight: Double
    /// Two slots inside one screenful that may not claim an occasion: a month
    /// bag, a quarter residue, a subject catalogue, a footnotes sweep. A
    /// quality-sorted feed piles these leftovers at the end, and this term
    /// spreads them.
    public var sequenceClassWeight: Double
    /// Two slots inside one screenful telling one capture event, counted only
    /// for posts that may claim that event (`claimsOccasion`). An aggregate
    /// whose eventIDs were re-derived over its frames must not spend eighteen
    /// real occasions' spacing budget.
    public var sequenceOccasionWeight: Double
    /// Two adjacent slots the reader swipes through as the same shape.
    public var sequenceFormWeight: Double
    /// The page-shape rule; zero turns it off in the delay pass and the sequencer
    /// alike. It stops a feed of pages all built the same way: the shape is how
    /// many frames the arriving page holds, as the packer reports it. Two slots
    /// inside one screenful with one shape pay, scaled by how close they are.
    public var sequenceShapeWeight: Double
    /// The same rule's cap: what a screenful pays for every slot it holds
    /// above that shape's own share of the feed, plus a slot of slack. The
    /// weighted term above spreads what can be spread; only a count can hold a
    /// bar, which is why the bag class has one too.
    public var sequenceShapeCapWeight: Double
    /// Two slots inside one screenful that read as the same picture, scaled by
    /// how much closer than `openerSameLookDistance` they are.
    public var sequenceLookWeight: Double
    /// Annealing proposals. Seeded from `RankingContext.seed`; two runs of one
    /// input produce byte-identical output or the control discipline dies.
    public var sequenceIterations: Int
    /// Tellings one occasion may keep after the budget wall, and they must
    /// have pairwise DISJOINT capture-day sets. Eight cuts of one night
    /// collapse to one; a four-day trip may keep chapters that show different
    /// days. 0 disables the occasion half of the wall.
    public var occasionDayDisjointTellings: Int
    /// Non-catalogue posts one recurring subject may OPEN, feed-wide, spread
    /// one per year. 0 disables the subject half of the wall.
    public var subjectOpenBudget: Int
    /// Era catalogues one recurring subject may ship, feed-wide. A catalogue
    /// is a season of the subject shown at a glance; several of them are the
    /// metronome again with a wider frame.
    public var subjectCatalogueBudget: Int
    /// The distance at which the fold considers a frame ALREADY SHOWN by a
    /// surviving post on the same day, and so not coverage-critical.
    ///
    /// Measured against hand-clustered duplicates: same day and closer than 0.30
    /// is almost always the same duplicate cluster. Precision matters here: a
    /// false "covered" skips a forced fold and loses a memory, while a false
    /// "uncovered" only folds a frame that did not strictly need to move.
    /// folds a frame that did not strictly need to move.
    public var foldCoverageDistance: Double
    /// Frames the fold may add to one surviving post for aesthetic reasons,
    /// on top of whatever it was forced to carry.
    public var foldMaximumAddedFrames: Int
    /// How far past its archetype's ceiling a post may be pushed by forced folds
    /// alone. A drop whose frames will not fit is cancelled and keeps its post,
    /// so this trades a slightly longer feed for no carousel of dozens of frames.
    /// A memory is never lost either way.
    public var foldForcedHeadroom: Int
    /// Months in one subject-catalogue era. Shorter eras strand frames, because a
    /// catalogue must still span three distinct days to exist. The number of
    /// catalogues is governed by `subjectCatalogueBudget` instead, which drops
    /// with a fold and so cannot cost a memory.
    public var subjectCollectionEraMonths: Int
    /// Whether the wall runs the opener-embedding subject detector, the
    /// reader's read of "that is the same picture again", as opposed to the
    /// label-based `RecurringSubjectBudget`'s "this post is ABOUT the dog".
    public var subjectOpenerBudgetEnabled: Bool
    /// Whether an over-budget subject open that cannot be turned around is
    /// folded into the subject's catalogue. Off: measured a net loss (see the
    /// note at `proposeSubjectDrop`).
    public var subjectOpenerFoldOverflow: Bool
    /// Single-link radius that grows an opener cluster.
    public var subjectOpenerLinkDistance: Double
    /// A post whose opener is within this of a subject centroid opens on that
    /// subject. 0.87 is the by-eye cutoff from the ranked contact sheet.
    public var subjectOpenerCaptureDistance: Double
    /// How far from the centroid a frame must be to serve as an escape cover
    /// for an over-budget post. Above this it is honestly not that subject.
    public var subjectOpenerEscapeDistance: Double
    /// Posts an opener cluster must span before it is a recurring subject.
    public var subjectOpenerMinimumPosts: Int
    /// Months an opener cluster must span before it is a recurring subject.
    public var subjectOpenerMinimumMonths: Int
    /// Whether the occasion detector also unions posts that live on ONE
    /// capture day. The event graph splits an afternoon at every quiet
    /// stretch, and two posts on opposite sides of that split are two
    /// tellings of one day to every reader.
    public var occasionUnionByCaptureDay: Bool
    /// The widest calendar span a post may cover and still claim the capture
    /// occasions its frames were shot at. The occasion detector is a union-find
    /// over shipped posts, where an aggregate post (subject catalogue, merged
    /// month bag, quarter residue) carries events from unrelated days and would
    /// weld them into one occasion, folding real posts into each other. Eight
    /// days leaves room for a trip. `REPLAY_DISABLE=rank.occasionClaimSpan`
    /// turns it off.
    public var occasionClaimSpanDays: Int
    /// Whether a locked (already-read) retained queue is exempt from the
    /// discretionary repairs (adjacency, cooldown, hero share, telling limits)
    /// that keep an unread queue well shaped. On by default, so the locked prefix
    /// holds; off is for ablation only.
    /// the shipped behaviour, for ablation only.
    public var streamingLockIsAPromise: Bool
    /// How many posts a rebuild should be able to offer while the scan is still
    /// running. Under it, single pictures held back for the rest of their day
    /// are let go.
    public var streamingRevealMinimumPosts: Int
    /// How many scored assets one feed slot costs while evidence is partial. The
    /// cap grows with the work done and library size never enters it, so a large
    /// library does not stall the reader at the bottom of a short feed.
    public var streamingEvidenceAssetsPerPost: Double
    /// How many posts are read for paperwork, and so can be reached, ahead of
    /// where the reader actually is. This is what keeps somebody who swipes
    /// quickly from arriving at the end of a feed that is still being made.
    /// It costs the feed nothing: only what they reach is locked, so posts
    /// further on can still be replaced by better ones.
    public var streamingRevealReaderMargin: Int
    /// How far ahead of the reader the lock runs. The feed shows its whole
    /// depth; this margin is what gets frozen, so the next several swipes
    /// are already settled before they happen and everything beyond stays
    /// free for later assemblies to rank.
    public var streamingRevealLookahead: Int
    /// The same margin for a feed built from a library the app knows is
    /// incomplete, because pixels still in iCloud are deferred to a Wi-Fi and
    /// charger pass. Zero: freezing unreached posts built from part of the
    /// evidence would keep their defects for good (a specific event loses its post
    /// when its frames are missing, and the most photographed subject fills the
    /// opening). What the reader has reached still never moves; see
    /// `StreamingReveal`.
    public var streamingRevealIncompleteLibraryLookahead: Int
    /// How long a feed may stay a draft waiting for its deferred assets
    /// before it is simply the feed.
    ///
    /// The deferred queue is released only by a pass the `DeferredFetchGate`
    /// has cleared: an unmetered network AND external power. Most phones meet
    /// that nightly. A phone on a metered plan that is never plugged in on
    /// Wi-Fi never meets it at all — and nothing else clears the queue, so
    /// `deferredAssetCount` stays positive forever, and with it every
    /// behaviour keyed on "the feed is provisional": the lookahead pinned at
    /// zero with no settled margin ahead of the thumb, and a wholesale
    /// rebuild of everything past the reader's lock on every single index
    /// pass. That user would open the app to a different feed every launch,
    /// for the life of the install, with no way out that does not involve
    /// buying different infrastructure.
    ///
    /// So the draft expires. After this long with no progress on the deferred
    /// queue the feed finalizes and behaves exactly as a complete library's
    /// feed does; if those assets ever do arrive they join the way any newly
    /// taken photograph joins, by appending. The clock restarts whenever the
    /// deferred count actually falls, so a heal that is under way is never
    /// cut off half done — only a heal that is not happening times out.
    public var deferredDraftLifetime: TimeInterval
    /// How long "the app was just open" lasts, used by `FeedOpenPolicy`. Inside
    /// this window a launch returns the reader to where they were; outside it the
    /// feed opens at the top. Six hours is a taste call: it covers putting the
    /// phone down and picking it up again, not coming back the next day.
    public var feedResumeWindow: TimeInterval
    /// The opener guard; see `OpenerGuard`. How many of the reader's first swipes
    /// the rule covers, how many of them one post may take, and how far down the
    /// ranked list it may look for posts to fill the window with. Zero pages or
    /// zero scanned posts turns the rule off.
    public var openerGuardPages: Int
    public var openerGuardMaximumPagesPerPost: Int
    public var openerGuardMaximumPostsScanned: Int
    public var selectionWeights: SelectionWeights
    public var rankingWeights: RankingWeights
    /// v4: lenses aggregate whole capture events instead of scanning raw
    /// sessions/calendar buckets. The bucket path remains behind this flag
    /// until event parity is proven on device snapshots, then dies.
    public var useEventLenses: Bool
    /// Adaptive within-session split: percentile of the library's own
    /// within-session inter-shot gaps that seeds the event gap threshold.
    public var eventGapPercentile: Double
    /// Multiplier applied to that percentile gap: a pause must clearly exceed
    /// the user's normal shooting rhythm before it ends an event.
    public var eventGapMultiplier: Double
    /// Floor/ceiling for the adaptive event gap, in seconds. The ceiling is
    /// implicitly `sessionTimeGap` (a session boundary always ends an event).
    public var eventMinimumGap: TimeInterval
    /// Feature-space distance from the event's rolling centroid beyond which
    /// a scored asset starts a new event (given `eventEmbeddingMinimumGap`).
    public var eventEmbeddingSplitDistance: Double
    /// Visual discontinuity may only split when at least this much time also
    /// passed, so pans, bursts, and scene-to-scene shots stay together.
    public var eventEmbeddingMinimumGap: TimeInterval
    /// Occasion repair: consecutive same-local-day events merge again when the
    /// pause between them is at most this and place agrees (or is unknown on
    /// either side), so one evening is not split into disconnected posts. Zero
    /// disables coalescing.
    public var occasionMergeMaximumGap: TimeInterval
    /// Two events whose representative coordinates sit further apart than
    /// this never coalesce — a drive across town is a genuine occasion break.
    public var occasionMergeMaximumKilometers: Double
    /// Coalescing requires positive visual evidence: both events must carry
    /// feature vectors and their centroids must sit within this distance.
    /// Same-occasion fragments measure ≤ 0.8 on the unit-vector scale while
    /// two genuine stories in one evening (a concert, then an afterparty)
    /// measure about 1.1. Content is the only signal that separates them when
    /// time and place agree.
    public var occasionMergeMaximumCentroidDistance: Double
    /// Season recaps select at most this many whole events (best worthiness),
    /// one coherent moment each, instead of pooling a season's raw assets.
    public var seasonMaximumEvents: Int
    /// A then-and-now pair whose known feature distance exceeds this is not
    /// the same subject years apart; it is two unrelated photos in a diptych.
    /// Pairs without vectors on both sides are allowed but rank behind
    /// visually confirmed ones.
    public var thenAndNowMaximumPairDistance: Double
    /// A montage/dump pool whose median pairwise distance sits below this is
    /// one scene photographed repeatedly, not a story — it declines the
    /// multi-frame archetype and tells a hero instead. Unit-vector Euclidean:
    /// dupes < 0.4.
    /// Floor for a story whose caps shrank it below its drawn target. Lower
    /// than `minimumStoryAssets`: three frames is a real carousel, and losing
    /// the occasion entirely is the worse outcome.
    public var minimumShrunkenStoryAssets: Int
    /// How many posts too small to be a page must sit in a row before the feed
    /// calls that stretch leftovers and tells their months once instead.
    ///
    /// Three, for the reason the hero-adjacency wall is a run of three and not
    /// a pair (`hardConstraintReasons`): a pair of held single frames reads as
    /// deliberate punctuation — magazines do it — and only an unbroken run
    /// reads as the feed having run out of things to say. At a pair the merge
    /// would eat that punctuation and fold far more of the feed. Zero disables
    /// the pass.
    public var leftoverRunLength: Int
    /// The widest a month bag may be, in days, before the merge that would build
    /// it is refused. A bag is named after a month and read that way, but a
    /// contributor that itself straddles months can stretch it far beyond one.
    /// The slack over 31 days is for frames that spill over a month's edge. 0
    /// disables the span half of the refusal.
    public var monthBagMaximumSpanDays: Int
    /// The cohesion a merged bag must still have to be worth a page. A bag is a
    /// dump, so it is priced at the dump archetype's floor; refusing only leaves
    /// the contributors as the thin singles they already were. Negative disables
    /// the cohesion half of the refusal.
    public var monthBagMinimumCohesion: Double
    /// The grouping rule; see `PostCoherence`. Two frames are attached when they
    /// share a local capture day, sit within `coherenceAttachHours` of each
    /// other, or sit within `coherenceAttachDistance` in embedding space. A post
    /// whose largest connected component holds less than `coherenceDominantShare`
    /// of its frames is a union of strangers, and so is one carrying a frame
    /// attached to nothing else in it. Eight hours joins an evening that runs past
    /// midnight without joining two consecutive afternoons.
    public var coherenceAttachHours: Double
    /// Embedding distance within which two frames are the same subject. 0
    /// disables the subject clause, which leaves the rule purely temporal and
    /// splits recurring-subject collections apart. This is a fallback:
    /// `coherenceAttachRarity` measures the bar off the library on every run, and
    /// this value is used when the library is too thin to say; see
    /// `PostCoherence.attachDistanceBar`.
    public var coherenceAttachDistance: Double
    /// How surprising a visual link must be before it counts as evidence: the
    /// fraction of random cross-day pairs from the reader's library that may
    /// satisfy the subject clause. `PostCoherence.attachDistanceBar` turns it into
    /// the distance with exactly that rarity, which the relation then uses. A
    /// fixed distance means something different on every camera and decade; a
    /// rarity does not. 0 disables the measurement and keeps
    /// `coherenceAttachDistance`.
    public var coherenceAttachRarity: Double
    /// The share of a post's frames its largest component must hold. 0
    /// disables the whole pass; 1 would flag every post with two components.
    public var coherenceDominantShare: Double
    /// The fewest frames a component must hold to leave as its own post. A lone
    /// frame otherwise stays with the anchor as a trailing frame and is never
    /// dropped: this pass reshapes posts and removes no frame from the feed.
    public var coherenceMinimumPartFrames: Int
    /// What happens to a stranger that has nobody to leave with. A flagged post
    /// whose components are all single frames has nothing large enough to lift,
    /// so it would ship whole under a headline true of none of them.
    ///
    ///   * `0`: the stranger stays with the anchor as a trailing frame.
    ///   * `1`: a stranger leaves as its own post only when the post holds nothing
    ///     else large enough to lift.
    ///   * `2`: every stranger leaves, in every flagged post.
    ///
    /// Nothing is deleted at any setting: the parts stay a partition of the
    /// anchor's frames.
    public var coherenceLoneStrangerPolicy: Int
    /// The widest a single frame may be — long side over short side — and
    /// still be the WHOLE page as a solo `heroShot`.
    ///
    /// A hero is drawn full bleed at 9:16. A 16:9 clip or a 3.59:1 panorama
    /// drawn there is a sliver over a blurred plate of itself, filling a
    /// fifth of the screen. This refuses the solo card only: the frame still
    /// ships, in a grid or a carousel where its crop is honest. 0 disables.
    public var heroMaximumAspect: Double
    /// Frame ceilings for the two story archetypes: where a carousel stops
    /// being scrollable. They are knobs because the densest days are where
    /// coverage is won or lost.
    public var montageMaximumFrames: Int
    public var photoDumpMaximumFrames: Int
    /// How many scattered single frames of ONE recurring subject (the dog, the
    /// same dessert) it takes before the feed offers them as a collection
    /// instead of that many separate one-frame posts. `Int.max` disables the
    /// pass. Low values are safe: the collection is only ever an extra
    /// candidate, and it draws exclusively from frames no story wanted.
    public var recurringSubjectMinimumFrames: Int
    /// How many frames one distinct scene may carry. Scene variety justifies
    /// a post's LENGTH rather than proving the post is real: a five-frame
    /// portrait session passes on two scenes, a twelve-frame post does not.
    public var sceneGroupFramesEach: Int
    public var storyMinimumPoolSpread: Double
    /// Recap archetypes decline when their *selected* frames measure beyond
    /// this median pairwise distance — mutually unrelated content wearing a
    /// season/trip label (unrelated ≈ 1.1).
    public var recapMaximumSpread: Double
    /// Two frames within this distance belong to the same *scene*: re-takes of
    /// one pose or subject sit close, different moments of one occasion sit
    /// beyond it.
    public var sceneGroupDistance: Double
    /// Ceiling on greedySelect's in-post duplicate sweep. Its threshold is
    /// relative (`median * 0.5`, floored at 0.30), which on a broad day pool can
    /// pass 0.5 and delete distinct moments as duplicates. Re-take fatigue is
    /// handled by the scene caps after selection.
    public var greedyDupeDistanceCap: Double
    /// A montage or dump must contain at least this many distinct scenes. Fewer
    /// is re-takes of one pose, which is a hero and not a story.
    public var minimumSceneGroups: Int
    /// No scene contributes more than this many frames to one post — the
    /// third near-identical posing shot never adds anything but fatigue.
    public var maximumFramesPerSceneGroup: Int

    public init(
        minimumPixelArea: Int = 480_000,
        sessionTimeGap: TimeInterval = 3 * 60 * 60,
        sessionDistanceGapKilometers: Double = 40,
        placeGridDegrees: Double = 0.2,
        tripMinimumDays: Int = 2,
        tripDistanceFromHomeKilometers: Double = 40,
        tripMaximumInterSessionGap: TimeInterval = 48 * 60 * 60,
        tripMaximumDays: Int = 30,
        homeMinimumDistinctDays: Int = 21,
        outingMinimumAssets: Int = 2,
        minimumStoryAssets: Int = 2,
        minimumPostWorthiness: Double = 0.30,
        dayMinimumAssets: Int = 4,
        placeAffinityMinimumSessions: Int = 3,
        placeAffinityMinimumMonths: Int = 2,
        seasonMinimumAssets: Int = 3,
        experienceVideoBonusBase: Double = 0.06,
        experienceVideoBonusSpan: Double = 0.18,
        experienceVideoDurationKnee: Double = 20,
        heroSubjectlessMinimumAesthetic: Double = 0.80,
        heroAestheticPercentile: Double = 0.90,
        heroMinimumLabelConfidence: Double = 0.45,
        burstMaximumGap: TimeInterval = 12,
        oneMomentSpan: TimeInterval = 4,
        sameMomentDistance: Double = 0.35,
        sameMomentWindow: TimeInterval = 15,
        sameMomentPageDistance: Double = 0.45,
        dedupeDistance: Double = 0.30,
        utilityAestheticPercentileFloor: Double = 0.08,
        junkProbe: JunkProbe? = nil,
        worthinessProbe: JunkProbe? = nil,
        worthinessHeroThreshold: Double = 0.55,
        worthinessFloorThreshold: Double = 0.15,
        junkProbeJunkThreshold: Double = 0.93,
        junkProbeKeepThreshold: Double = 0.30,
        junkProbeFacelessKeepThreshold: Double = 0.10,
        junkProbeNoCameraJunkThreshold: Double = 0.75,
        cameraHeaderPriorMinimumSample: Int = 50,
        cameraHeaderPriorMinimumCell: Int = 30,
        neighbourhoodContextWindow: TimeInterval = 600,
        crossPostLookalikeWindow: TimeInterval = 120,
        neighbourhoodJunkThreshold: Double = 1.1,
        neighbourhoodKeepThreshold: Double = 0.30,
        utilityVisionAestheticCeiling: Double = 0.42,
        semanticUtilityTextRegionCount: Int = 10,
        semanticUtilityTextCoverage: Double = 0.22,
        corroborationTextRegionCount: Int = 4,
        corroborationTextCoverage: Double = 0.15,
        cohesionFeatureWeight: Double = 0.62,
        cohesionLabelWeight: Double = 0.38,
        cohesionDemotionThreshold: Double = 0.22,
        streamingClusterReadyFraction: Double = 0.8,
        splitMinimumGroupSize: Int = 3,
        splitSeparationThreshold: Double = 0.42,
        splitTightnessThreshold: Double = 0.27,
        streamingClusterReadyMaximumAssets: Int = 48,
        archetypeMinimumCohesion: [PostArchetype: Double] = [
            .tripRecap: 0.54,
            .montage: 0.58,
            .photoDump: 0.20,
            .heroShot: 0,
            .thenAndNow: 0.38,
            .seasonRecap: 0.42
        ],
        variantsPerArchetype: Int = 3,
        heroVariantsPerCluster: Int = 3,
        maximumHeroTellingsPerCluster: Int = 2,
        poolJunkProbeVetoThreshold: Double = 0.55,
        lonePostJunkThreshold: Double = 0.30,
        lonePostMinimumFaceArea: Double = 0,
        lonePostMinimumLongSide: Int = 1_100,
        lonePostLongSideLibraryFraction: Double = 0.5,
        lonePostMinimumPageFill: Double = 0,
        hardMinimumLongSide: Int = 400,
        dedupePeopledMinimumFaceArea: Double = 0.01,
        postGenerationMaximumPoolSize: Int = 128,
        postGenerationMaximumClusters: Int = 480,
        postGenerationClusterCeiling: Int = 4_000,
        minimumFeedPosts: Int = 8,
        shortFeedPosts: Int = 40,
        maximumRankingCandidates: Int = 2_500,
        maximumFeedPosts: Int = 400,
        // Seeing the same photo twice reads as a bug, not a callback, so one
        // appearance per feed.
        maximumAssetUsesPerFeed: Int = 1,
        maximumClusterArchetypeTellings: Int = 6,
        maximumClusterTellings: Int = 6,
        poseSessionWindow: TimeInterval = 15 * 60,
        poseSessionDistance: Double = 0.6,
        maximumFramesPerPoseSession: Int = 3,
        maximumVideosPerPost: Int = 10,
        dedupePeopleKeepCount: Int = 3,
        vignetteMaximumAssets: Int = 3,
        vignetteMaximumSpan: TimeInterval = 6 * 60 * 60,
        retakeFaceRectSpread: Double = 0.15,
        heroSuppressionStoryFrames: Int = 2,
        chapterMinimumSceneChange: Double = 0.55,
        chapterTargetAssets: Int = 12,
        minimumChapterAssets: Int = 6,
        occasionAssetsPerTelling: Int = 20,
        maximumOccasionTellings: Int = 10,
        // Great single frames and clips are the most reliably good posts a feed
        // has, so the hero share is generous.
        maximumHeroFraction: Double = 0.65,
        assetCooldownPositions: Int = 10,
        semanticEventCooldownPositions: Int = 6,
        semanticEventMaximumGap: TimeInterval = 6 * 60 * 60,
        semanticEventMinimumLabelSimilarity: Double = 0.42,
        openingCount: Int = 5,
        openingMinimumMonths: Int = 3,
        openingMinimumLenses: Int = 2,
        openingMaximumHeroPosts: Int = 1,
        openingCandidatePoolSize: Int = 64,
        openingBeamWidth: Int = 128,
        forgottenMinimumYears: Double = 1,
        forgottenMaximumYears: Double = 5,
        visionPromiseWeights: VisionPromiseWeights = .init(),
        visionPromiseChunkSize: Int = 8,
        // 99 = the budget is off. See the declaration above for why the rule
        // it enforced turned out not to be the rule that prevents a flood.
        recurringSubjectStandalonePerMonth: Int = 99,
        occasionEvidenceMinimumDayAssets: Int = 10,
        recurringSubjectDiscoveryMinimumDays: Int = 6,
        occasionSpacingPositions: Int = 12,
        recurringSubjectSpacingPositions: Int = 12,
        recurringSubjectSpacingIsHard: Bool = true,
        openerSameLookDistance: Double = 0.55,
        sequenceDriftWeight: Double = 3.0,
        sequenceFamilyWeight: Double = 1.2,
        sequenceClassWeight: Double = 1.2,
        sequenceOccasionWeight: Double = 0.8,
        sequenceFormWeight: Double = 0.25,
        sequenceShapeWeight: Double = 0.25,
        sequenceShapeCapWeight: Double = 1.2,
        sequenceLookWeight: Double = 1.0,
        sequenceIterations: Int = 300_000,
        occasionDayDisjointTellings: Int = 3,
        subjectOpenBudget: Int = 3,
        subjectCatalogueBudget: Int = 4,
        foldCoverageDistance: Double = 0.30,
        foldMaximumAddedFrames: Int = 8,
        foldForcedHeadroom: Int = 4,
        subjectCollectionEraMonths: Int = 12,
        subjectOpenerBudgetEnabled: Bool = true,
        subjectOpenerFoldOverflow: Bool = false,
        subjectOpenerLinkDistance: Double = 0.65,
        subjectOpenerCaptureDistance: Double = 0.87,
        subjectOpenerEscapeDistance: Double = 0.95,
        subjectOpenerMinimumPosts: Int = 5,
        subjectOpenerMinimumMonths: Int = 3,
        occasionUnionByCaptureDay: Bool = true,
        occasionClaimSpanDays: Int = 8,
        streamingLockIsAPromise: Bool = true,
        streamingRevealMinimumPosts: Int = 12,
        streamingEvidenceAssetsPerPost: Double = 11,
        streamingRevealReaderMargin: Int = 24,
        streamingRevealLookahead: Int = 12,
        streamingRevealIncompleteLibraryLookahead: Int = 0,
        deferredDraftLifetime: TimeInterval = 7 * 24 * 60 * 60,
        feedResumeWindow: TimeInterval = 6 * 60 * 60,
        openerGuardPages: Int = 10,
        openerGuardMaximumPagesPerPost: Int = 4,
        openerGuardMaximumPostsScanned: Int = 12,
        selectionWeights: SelectionWeights = .init(),
        rankingWeights: RankingWeights = .init(),
        useEventLenses: Bool = true,
        eventGapPercentile: Double = 0.90,
        eventGapMultiplier: Double = 3.0,
        eventMinimumGap: TimeInterval = 15 * 60,
        eventEmbeddingSplitDistance: Double = 0.90,
        eventEmbeddingMinimumGap: TimeInterval = 10 * 60,
        occasionMergeMaximumGap: TimeInterval = 2 * 60 * 60,
        occasionMergeMaximumKilometers: Double = 3,
        occasionMergeMaximumCentroidDistance: Double = 0.95,
        seasonMaximumEvents: Int = 6,
        // The widest embedding distance between the two frames of a then-and-now pair.
        thenAndNowMaximumPairDistance: Double = 0.60,
        minimumShrunkenStoryAssets: Int = 3,
        leftoverRunLength: Int = 3,
        monthBagMaximumSpanDays: Int = 45,
        monthBagMinimumCohesion: Double = 0.20,
        coherenceAttachHours: Double = 8,
        coherenceAttachDistance: Double = 0.90,
        coherenceAttachRarity: Double = 0.01,
        coherenceDominantShare: Double = 0.70,
        coherenceMinimumPartFrames: Int = 2,
        coherenceLoneStrangerPolicy: Int = 1,
        heroMaximumAspect: Double = 1.7,
        montageMaximumFrames: Int = 24,
        photoDumpMaximumFrames: Int = 20,
        recurringSubjectMinimumFrames: Int = 5,
        sceneGroupFramesEach: Int = 4,
        storyMinimumPoolSpread: Double = 0.34,
        recapMaximumSpread: Double = 0.95,
        sceneGroupDistance: Double = 0.48,
        greedyDupeDistanceCap: Double = 0.30,
        minimumSceneGroups: Int = 4,
        maximumFramesPerSceneGroup: Int = 3
    ) {
        self.minimumPixelArea = minimumPixelArea
        self.sessionTimeGap = sessionTimeGap
        self.sessionDistanceGapKilometers = sessionDistanceGapKilometers
        self.placeGridDegrees = placeGridDegrees
        self.tripMinimumDays = tripMinimumDays
        self.tripDistanceFromHomeKilometers = tripDistanceFromHomeKilometers
        self.tripMaximumInterSessionGap = tripMaximumInterSessionGap
        self.tripMaximumDays = tripMaximumDays
        self.homeMinimumDistinctDays = homeMinimumDistinctDays
        self.outingMinimumAssets = outingMinimumAssets
        self.minimumStoryAssets = minimumStoryAssets
        self.minimumPostWorthiness = minimumPostWorthiness
        self.dayMinimumAssets = dayMinimumAssets
        self.placeAffinityMinimumSessions = placeAffinityMinimumSessions
        self.placeAffinityMinimumMonths = placeAffinityMinimumMonths
        self.seasonMinimumAssets = seasonMinimumAssets
        self.experienceVideoBonusBase = experienceVideoBonusBase
        self.experienceVideoBonusSpan = experienceVideoBonusSpan
        self.experienceVideoDurationKnee = experienceVideoDurationKnee
        self.heroSubjectlessMinimumAesthetic = heroSubjectlessMinimumAesthetic
        self.heroAestheticPercentile = heroAestheticPercentile
        self.heroMinimumLabelConfidence = heroMinimumLabelConfidence
        self.burstMaximumGap = burstMaximumGap
        self.oneMomentSpan = oneMomentSpan
        self.sameMomentDistance = sameMomentDistance
        self.sameMomentWindow = sameMomentWindow
        self.sameMomentPageDistance = sameMomentPageDistance
        self.dedupeDistance = dedupeDistance
        self.utilityAestheticPercentileFloor = utilityAestheticPercentileFloor
        self.junkProbe = junkProbe
        self.worthinessProbe = worthinessProbe
        self.worthinessHeroThreshold = worthinessHeroThreshold
        self.worthinessFloorThreshold = worthinessFloorThreshold
        self.junkProbeJunkThreshold = junkProbeJunkThreshold
        self.junkProbeKeepThreshold = junkProbeKeepThreshold
        self.junkProbeFacelessKeepThreshold = junkProbeFacelessKeepThreshold
        self.junkProbeNoCameraJunkThreshold = junkProbeNoCameraJunkThreshold
        self.cameraHeaderPriorMinimumSample = cameraHeaderPriorMinimumSample
        self.cameraHeaderPriorMinimumCell = cameraHeaderPriorMinimumCell
        self.neighbourhoodContextWindow = neighbourhoodContextWindow
        self.crossPostLookalikeWindow = crossPostLookalikeWindow
        self.neighbourhoodJunkThreshold = neighbourhoodJunkThreshold
        self.neighbourhoodKeepThreshold = neighbourhoodKeepThreshold
        self.utilityVisionAestheticCeiling = utilityVisionAestheticCeiling
        self.semanticUtilityTextRegionCount = semanticUtilityTextRegionCount
        self.semanticUtilityTextCoverage = semanticUtilityTextCoverage
        self.corroborationTextRegionCount = corroborationTextRegionCount
        self.corroborationTextCoverage = corroborationTextCoverage
        self.cohesionFeatureWeight = cohesionFeatureWeight
        self.cohesionLabelWeight = cohesionLabelWeight
        self.cohesionDemotionThreshold = cohesionDemotionThreshold
        self.streamingClusterReadyFraction = streamingClusterReadyFraction
        self.splitMinimumGroupSize = splitMinimumGroupSize
        self.splitSeparationThreshold = splitSeparationThreshold
        self.splitTightnessThreshold = splitTightnessThreshold
        self.streamingClusterReadyMaximumAssets = streamingClusterReadyMaximumAssets
        self.archetypeMinimumCohesion = archetypeMinimumCohesion
        self.variantsPerArchetype = variantsPerArchetype
        self.heroVariantsPerCluster = heroVariantsPerCluster
        self.maximumHeroTellingsPerCluster = maximumHeroTellingsPerCluster
        self.poolJunkProbeVetoThreshold = poolJunkProbeVetoThreshold
        self.lonePostJunkThreshold = lonePostJunkThreshold
        self.lonePostMinimumFaceArea = lonePostMinimumFaceArea
        self.lonePostMinimumLongSide = lonePostMinimumLongSide
        self.lonePostLongSideLibraryFraction = lonePostLongSideLibraryFraction
        self.lonePostMinimumPageFill = lonePostMinimumPageFill
        self.hardMinimumLongSide = hardMinimumLongSide
        self.dedupePeopledMinimumFaceArea = dedupePeopledMinimumFaceArea
        self.postGenerationMaximumPoolSize = postGenerationMaximumPoolSize
        self.postGenerationMaximumClusters = postGenerationMaximumClusters
        self.postGenerationClusterCeiling = postGenerationClusterCeiling
        self.minimumFeedPosts = minimumFeedPosts
        self.shortFeedPosts = shortFeedPosts
        self.maximumRankingCandidates = maximumRankingCandidates
        self.maximumFeedPosts = maximumFeedPosts
        self.maximumAssetUsesPerFeed = maximumAssetUsesPerFeed
        self.maximumClusterArchetypeTellings = maximumClusterArchetypeTellings
        self.maximumClusterTellings = maximumClusterTellings
        self.poseSessionWindow = poseSessionWindow
        self.poseSessionDistance = poseSessionDistance
        self.maximumFramesPerPoseSession = maximumFramesPerPoseSession
        self.maximumVideosPerPost = maximumVideosPerPost
        self.dedupePeopleKeepCount = dedupePeopleKeepCount
        self.vignetteMaximumAssets = vignetteMaximumAssets
        self.vignetteMaximumSpan = vignetteMaximumSpan
        self.retakeFaceRectSpread = retakeFaceRectSpread
        self.heroSuppressionStoryFrames = heroSuppressionStoryFrames
        self.chapterMinimumSceneChange = chapterMinimumSceneChange
        self.chapterTargetAssets = chapterTargetAssets
        self.minimumChapterAssets = minimumChapterAssets
        self.occasionAssetsPerTelling = occasionAssetsPerTelling
        self.maximumOccasionTellings = maximumOccasionTellings
        self.maximumHeroFraction = maximumHeroFraction
        self.assetCooldownPositions = assetCooldownPositions
        self.semanticEventCooldownPositions = semanticEventCooldownPositions
        self.semanticEventMaximumGap = semanticEventMaximumGap
        self.semanticEventMinimumLabelSimilarity = semanticEventMinimumLabelSimilarity
        self.openingCount = openingCount
        self.openingMinimumMonths = openingMinimumMonths
        self.openingMinimumLenses = openingMinimumLenses
        self.openingMaximumHeroPosts = openingMaximumHeroPosts
        self.openingCandidatePoolSize = openingCandidatePoolSize
        self.openingBeamWidth = openingBeamWidth
        self.forgottenMinimumYears = forgottenMinimumYears
        self.forgottenMaximumYears = forgottenMaximumYears
        self.visionPromiseWeights = visionPromiseWeights
        self.visionPromiseChunkSize = visionPromiseChunkSize
        self.recurringSubjectStandalonePerMonth = recurringSubjectStandalonePerMonth
        self.occasionEvidenceMinimumDayAssets = occasionEvidenceMinimumDayAssets
        self.recurringSubjectDiscoveryMinimumDays = recurringSubjectDiscoveryMinimumDays
        self.occasionSpacingPositions = occasionSpacingPositions
        self.recurringSubjectSpacingPositions = recurringSubjectSpacingPositions
        self.recurringSubjectSpacingIsHard = recurringSubjectSpacingIsHard
        self.openerSameLookDistance = openerSameLookDistance
        self.sequenceDriftWeight = sequenceDriftWeight
        self.sequenceFamilyWeight = sequenceFamilyWeight
        self.sequenceClassWeight = sequenceClassWeight
        self.sequenceOccasionWeight = sequenceOccasionWeight
        self.sequenceFormWeight = sequenceFormWeight
        self.sequenceShapeWeight = sequenceShapeWeight
        self.sequenceShapeCapWeight = sequenceShapeCapWeight
        self.sequenceLookWeight = sequenceLookWeight
        self.sequenceIterations = sequenceIterations
        self.occasionDayDisjointTellings = occasionDayDisjointTellings
        self.subjectOpenBudget = subjectOpenBudget
        self.subjectCatalogueBudget = subjectCatalogueBudget
        self.foldCoverageDistance = foldCoverageDistance
        self.foldMaximumAddedFrames = foldMaximumAddedFrames
        self.foldForcedHeadroom = foldForcedHeadroom
        self.subjectCollectionEraMonths = subjectCollectionEraMonths
        self.subjectOpenerBudgetEnabled = subjectOpenerBudgetEnabled
        self.subjectOpenerFoldOverflow = subjectOpenerFoldOverflow
        self.subjectOpenerLinkDistance = subjectOpenerLinkDistance
        self.subjectOpenerCaptureDistance = subjectOpenerCaptureDistance
        self.subjectOpenerEscapeDistance = subjectOpenerEscapeDistance
        self.subjectOpenerMinimumPosts = subjectOpenerMinimumPosts
        self.subjectOpenerMinimumMonths = subjectOpenerMinimumMonths
        self.occasionUnionByCaptureDay = occasionUnionByCaptureDay
        self.occasionClaimSpanDays = occasionClaimSpanDays
        self.streamingLockIsAPromise = streamingLockIsAPromise
        self.streamingRevealMinimumPosts = streamingRevealMinimumPosts
        self.streamingEvidenceAssetsPerPost = streamingEvidenceAssetsPerPost
        self.streamingRevealReaderMargin = streamingRevealReaderMargin
        self.streamingRevealLookahead = streamingRevealLookahead
        self.streamingRevealIncompleteLibraryLookahead =
            streamingRevealIncompleteLibraryLookahead
        self.deferredDraftLifetime = deferredDraftLifetime
        self.feedResumeWindow = feedResumeWindow
        self.openerGuardPages = openerGuardPages
        self.openerGuardMaximumPagesPerPost = openerGuardMaximumPagesPerPost
        self.openerGuardMaximumPostsScanned = openerGuardMaximumPostsScanned
        self.selectionWeights = selectionWeights
        self.rankingWeights = rankingWeights
        self.useEventLenses = useEventLenses
        self.eventGapPercentile = eventGapPercentile
        self.eventGapMultiplier = eventGapMultiplier
        self.eventMinimumGap = eventMinimumGap
        self.eventEmbeddingSplitDistance = eventEmbeddingSplitDistance
        self.eventEmbeddingMinimumGap = eventEmbeddingMinimumGap
        self.occasionMergeMaximumGap = occasionMergeMaximumGap
        self.occasionMergeMaximumKilometers = occasionMergeMaximumKilometers
        self.occasionMergeMaximumCentroidDistance = occasionMergeMaximumCentroidDistance
        self.seasonMaximumEvents = seasonMaximumEvents
        self.thenAndNowMaximumPairDistance = thenAndNowMaximumPairDistance
        self.minimumShrunkenStoryAssets = minimumShrunkenStoryAssets
        self.leftoverRunLength = leftoverRunLength
        self.monthBagMaximumSpanDays = monthBagMaximumSpanDays
        self.monthBagMinimumCohesion = monthBagMinimumCohesion
        self.coherenceAttachHours = coherenceAttachHours
        self.coherenceAttachDistance = coherenceAttachDistance
        self.coherenceAttachRarity = coherenceAttachRarity
        self.coherenceDominantShare = coherenceDominantShare
        self.coherenceMinimumPartFrames = coherenceMinimumPartFrames
        self.coherenceLoneStrangerPolicy = coherenceLoneStrangerPolicy
        self.heroMaximumAspect = heroMaximumAspect
        self.montageMaximumFrames = montageMaximumFrames
        self.photoDumpMaximumFrames = photoDumpMaximumFrames
        self.recurringSubjectMinimumFrames = recurringSubjectMinimumFrames
        self.sceneGroupFramesEach = sceneGroupFramesEach
        self.storyMinimumPoolSpread = storyMinimumPoolSpread
        self.recapMaximumSpread = recapMaximumSpread
        self.sceneGroupDistance = sceneGroupDistance
        self.greedyDupeDistanceCap = greedyDupeDistanceCap
        self.minimumSceneGroups = minimumSceneGroups
        self.maximumFramesPerSceneGroup = maximumFramesPerSceneGroup
    }

    public static let `default` = TuningConfiguration()
}
