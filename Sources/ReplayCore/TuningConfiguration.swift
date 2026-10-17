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
        /// FINISH WHAT YOU STARTED. A cluster with some members scored and
        /// some not is worth more than a cluster with none, because it is the
        /// only kind that can turn into a POST for the frames already paid
        /// for. Everything downstream is all-or-nothing about this: the
        /// readiness gate needs `ceil(0.8 x eligible)` members scored, which
        /// for any moment of four frames or fewer means ALL of them, and a
        /// moment that misses the bar is cut down to a lone hero
        /// (M2Pipeline.swift:514). So a half-scored moment is not half a post
        /// — it is no post, and the frames already scored are wasted.
        ///
        /// Ranked highest of the five on purpose: an unfinished moment is a
        /// debt, and paying it costs fewer decodes than opening a new one.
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
        /// How much a full-bleed page LOSES when the caption engine had
        /// nothing to say about it.
        ///
        /// `caption.namesNothing` is the writer's own refusal signal — the
        /// ladder fell all the way through and printed the calendar — and
        /// until now it was computed, stamped on every spec, exported to the
        /// diag, and read by nobody. It covers 113 of the reference feed's
        /// 200 posts and **59 of its 70 heroes**, which is exactly why it is
        /// a PENALTY and not a veto: at that rate a veto would delete the
        /// feed. Applied only where the caption is the whole page's only
        /// words — a single-frame post — a small negative is enough to sort
        /// the pages that say something above the pages that say "a Thursday
        /// in November".
        public var mutedHero: Double
        /// How much a post LOSES for being one framing filmed over and over —
        /// a video-dominated pool, one face per frame, face-rect spread under
        /// the retake floor. The membership rule (`isStaticRetakeSeries`)
        /// refuses these a grouped telling unless the camera never stopped;
        /// the ones that ship through that exemption are seven takes of one
        /// rehearsal wall, and every page past the first is "swipe and
        /// nothing changes". A penalty and not a veto: the session is still
        /// somebody's afternoon, it just does not belong in the storefront.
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
    /// Fewest captures an outing may hold. Six was the single largest cause of
    /// missed occasions on a real roll: most of what a person actually wants
    /// back — an aurora over the bay, two figures on the moss, a rooftop
    /// panorama, a restaurant table — is two or three frames, and none of it
    /// could form a cluster at all. Lowering this to two took the ground-truth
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
    /// Minimum captures on one local day for `DayLens` to tell it. Measured
    /// against a real sparse library, 4 covers roughly three quarters of
    /// non-screenshot assets while still excluding incidental one-offs.
    public var dayMinimumAssets: Int
    public var placeAffinityMinimumSessions: Int
    public var placeAffinityMinimumMonths: Int
    public var seasonMinimumAssets: Int
    /// Floor for a single-frame hero with no person and no experience context
    /// in it. Measured on the feed actually running on the device: subject-less
    /// junk heroes (a car park, a truck through a car window, a Fortnite
    /// capture Vision read as grassland) sat at 0.72-0.77, while the keepers —
    /// an aurora over the bay, a summer sky — were 0.85 and 0.92.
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
    /// The same-moment test, fitted rather than asserted. Distance alone at
    /// the 0.30 dupe radius recalls 43.6% of hand-labelled same-moment pairs
    /// (F1 0.62, held-out 0.47); the clock alone beats it (AUC 0.958 against
    /// 0.946), and the pair together reaches F1 0.87, held-out 0.78, measured
    /// over 13,260 labelled same-day pairs. Two frames are the same moment
    /// when they are close in BOTH.
    public var sameMomentDistance: Double
    public var sameMomentWindow: TimeInterval
    /// The same test again, at the bar ONE PAGE is judged by.
    ///
    /// `sameMomentDistance` answers "are these two frames the same instant",
    /// and 0.35 is where that question is best answered. The page asks a
    /// weaker question — *"if I swipe, does the picture change?"* — and it is
    /// answered wrong at 0.35: the five frames of a child with an iPad that
    /// open one shipped post sit 0.341–0.471 apart, so the fitted instant bar
    /// calls four of the five pairs different and the reader sees the same
    /// photograph five times.
    ///
    /// Fitted against his own hand clustering, over every labelled same-day
    /// still pair (n = 8,358). Given the two frames are within
    /// `sameMomentWindow` of each other, P(he grouped them as one picture):
    ///
    ///     distance   0–0.30   0.30–0.45   0.45–0.55   0.55–0.70   0.70+
    ///     P(same)      0.97       0.87        0.49        0.31      0.13
    ///
    /// 0.45 is the cliff: the band below it is 87% his own duplicates, the
    /// band above it is a coin toss. Widening to 0.55 buys 30 more frames
    /// removed and costs five `must` clusters — it is the wrong side.
    ///
    /// This bar is only ever consulted TOGETHER with the clock. On its own it
    /// is the radius that was tried and reverted twice (269 → 192 posts).
    public var sameMomentPageDistance: Double
    public var dedupeDistance: Double
    public var utilityAestheticPercentileFloor: Double
    /// Learned junk model over the image embedding. Absent means the hand
    /// written walls decide alone, which is the behaviour every earlier
    /// generation had.
    public var junkProbe: JunkProbe?
    /// The frame-worthiness head: must-vs-nice on the same features as the
    /// junk probe. When present it REPLACES the aesthetic-driven quality
    /// gates (hero thresholds, quality floor, greedy quality term) — never
    /// feeds them, which the E1 oracle measured as strictly worse. Measured
    /// held-out 2023: worthiness AUC 0.954 vs the aesthetic score's 0.444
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
    /// The rescue bar for frames with no face in them, which is tighter than
    /// the general one: a faceless frame the probe merely leans toward is as
    /// likely to be jobsite documentation as a memory, and rescuing those at
    /// the flat bar re-shipped fourteen of them. Faces are the cheapest
    /// evidence the pipeline has that a frame is about something.
    public var junkProbeFacelessKeepThreshold: Double
    /// The condemn bar for frames whose file header names no camera. Saved
    /// content is overwhelmingly headerless (96% of headerless photos and 91%
    /// of headerless videos on the labelled roll are junk), so the probe needs
    /// less conviction there. Press photography is the hard case: it is
    /// professionally shot, so aesthetic and face signals all argue for it.
    public var junkProbeNoCameraJunkThreshold: Double
    /// How many assets in this roll must already carry a camera-header verdict
    /// before `CameraHeaderPrior` will estimate the missing ones at all. Below
    /// it there is no evidence and every unknown reads the old midpoint. A new
    /// user whose whole library is still in iCloud sits here on purpose.
    public var cameraHeaderPriorMinimumSample: Int
    /// How many attested assets a single provenance cell needs before its own
    /// rate is trusted over the roll's overall rate. Thirty is where a rate
    /// stops being three coin flips; below it the cell falls back rather than
    /// guessing loudly from a handful.
    public var cameraHeaderPriorMinimumCell: Int
    /// How far either side of a frame counts as "the same bout" of shooting,
    /// in seconds. `0` disables the neighbourhood tiebreaker entirely. Ten
    /// minutes measured best on the real roll; thirty dilutes it (AUC 0.79 to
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
    /// MEASURED 0821, do not delete on the count alone: this arm fires THREE
    /// times on the 15,446-asset roll and ONCE on his 2,614-asset window
    /// (`REPLAY_SWEEP_COHESIONSPLIT=1`), which reads as dead until you ask what
    /// it catches. It owns the one class the two discovered splitters refuse BY
    /// DESIGN — an evening whose two stories are interleaved in time (so there
    /// is no temporal seam to find) and differ on APPEARANCE ALONE (so
    /// `kindPartitions`' two-vote law, which exists to stop stage lights
    /// cutting a concert into five, sees one channel and stands down). The
    /// fused-evening scenario is that case, and without this arm it ships as
    /// one 22-frame post mixing the concert with the afterparty.
    public var splitSeparationThreshold: Double
    /// How loose either half may be and still read as one story.
    public var splitTightnessThreshold: Double
    public var streamingClusterReadyMaximumAssets: Int
    public var archetypeMinimumCohesion: [PostArchetype: Double]
    public var variantsPerArchetype: Int
    /// Hero variants rotate through a cluster's quality ranking, so this is
    /// how many DISTINCT frames of a cluster ever get a hero candidate.
    /// At 3, a day holding four separate labelled moments as singles can
    /// never ship the fourth — it has no candidate to lose. Raising this
    /// costs candidates, not posts; the ranker's caps still decide.
    public var heroVariantsPerCluster: Int
    /// Refuse a montage/photoDump whose MEAN member junk-probe score is at
    /// or above this. Accidental-capture series (pocket shots) pass every
    /// per-frame wall on real photographic quality, but the probe suspects
    /// every frame a little — the pool average is the honest verdict on the
    /// set. ≥1 disables. Measured on the device feed's frames and
    /// reconstructed pools: 0.55 kills exactly the "textures" post.
    public var poolJunkProbeVetoThreshold: Double
    /// The condemn bar for a frame about to become a post ALL BY ITSELF.
    ///
    /// Every other junk bar in this file is one number read by every stage,
    /// and that is wrong because the stages do not have the same cost of
    /// being wrong. `junkProbeJunkThreshold` (0.93) drops the asset from the
    /// library's usable set: a false positive there is irreversible, so it is
    /// priced for precision. Promotion to a lone full-bleed card is a
    /// different trade entirely — refusing it costs one card, and a cluster
    /// with other frames simply promotes a different one. Recall is cheap
    /// here in a way it never is at the source.
    ///
    /// It is also where the damage is. Measured on the feed the owner
    /// actually scrolled, and reproduced on the loop's reference generation:
    /// junk frames sit at 4% either way, but the `never` rate inside
    /// single-frame posts is 13.3% against 2.5% inside multi-frame posts.
    /// A junk frame at position four of an eleven-frame carousel flickers
    /// past; the same frame alone under a caption calling it a memory IS the
    /// post, and 15 of the reference feed's 17 all-junk posts are exactly
    /// that.
    ///
    /// Swept after the fact, and 0.50 was not the knee: **0.30 dominates it**
    /// on every axis at identical coverage (539/632, must 324, nice 215) —
    /// junk 23 vs 24, quality 89% vs 88%, pure-junk posts 2.6% vs 3.2%, and
    /// distinct tellings 31.9% vs 24.2%. That last one matters most: 0.50
    /// removed enough lone hero cards to take the *differently-shaped*
    /// telling of an occasion with them, so the survivors read more alike,
    /// and `feedscore` prints its win-condition line for 0.30 while 0.50
    /// fails it. Note the direction is counter-intuitive — a LOWER number is
    /// a STRICTER bar — and it does not rescue the frames 0.50 lost; those
    /// are gone at either setting.
    ///
    /// ≥1 disables. Ships as a default at 0.30 rather than as a profile knob,
    /// like `poolJunkProbeVetoThreshold` before it, because `replay-eval` and
    /// `hybridcheck.sh` both build from `TuningConfiguration.default` — a junk
    /// gate that lives only in `TunedProfile` is a gate neither guard ever
    /// exercises.
    public var lonePostJunkThreshold: Double
    /// The share of the frame a face must cover for a lone frame to have
    /// EARNED a full-bleed card of its own. `0` disables.
    ///
    /// Measured over the 123 one-frame occasions of the device feed: the face
    /// arm admits 32 of them at **72% `must`**, while the aesthetic arm that
    /// currently sits beside it (`heroSubjectlessMinimumAesthetic`) admits 24
    /// more at **8% `must`** — and `aestheticScore`'s AUC for must-vs-rest on
    /// that population is **0.518, which is chance**. A face at frame scale is
    /// the only cheap signal that a lone frame is about something.
    ///
    /// A frame that fails this is NOT deleted and does not lose its place in
    /// the feed. It simply mints no `heroShot` candidate, so it falls through
    /// to `fillLeftoverFrames` and ships inside a month or quarter grid with
    /// its neighbours — which is the whole point: the failure the owner
    /// described is a junk frame presented AS a memory, not a junk frame
    /// present.
    public var lonePostMinimumFaceArea: Double
    /// Fewest pixels along the long edge for a frame to fill a full-bleed
    /// card on its own. `0` disables.
    ///
    /// A rendering fact before it is a taste judgement: a `heroShot` is drawn
    /// edge to edge on a phone whose short side is already 1179–1320 points of
    /// backing pixels, and a 1024-pixel frame cannot do that whatever it
    /// depicts. It happens to be a provenance test as well, which is why it
    /// earns its place here — pictures the owner ACQUIRED (a press photo saved
    /// off the web, a short-form video, a picture forwarded twice through a
    /// messenger) arrive small, while pictures his own camera took arrive at
    /// 3024×4032. Nothing in this rule asks what is depicted, which is the
    /// point: measured against SigLIP2 zero-shot gating and saliency
    /// statistics, every attempt to gate on MEANING has cost more memories
    /// than it caught clutter.
    ///
    /// Measured over the 64 one-frame posts of the reference feed, a bar of
    /// 1100 refuses four: a 163×122 thumbnail of an annotated group photo, a
    /// 1024×576 TikTok, a 1024×768 saved England U20 press photo — three of
    /// the feed's five 100%-junk posts — and one 720×540 photograph of his
    /// kids, which does not die: with no `heroShot` candidate it falls
    /// through to `fillLeftoverFrames` and ships in a grid. Refusing a card
    /// is reversible; dropping an asset is not, so this bar filters the POOL
    /// like the two beside it and never condemns.
    ///
    /// Deliberately NOT applied to passengers. Nine `must` and six `nice`
    /// frames under 1024 ride inside multi-frame posts of the same feed, and
    /// they are fine there — a small frame among twelve is a small frame; a
    /// small frame alone is the whole screen.
    public var lonePostMinimumLongSide: Int
    /// The share of the library's OWN large-picture size (`largeLongSide`, the
    /// 90th percentile of its long edges) that a frame must reach to be
    /// allowed a card. `0` disables the relative arm.
    ///
    /// `lonePostMinimumLongSide` above is a fact about a phone screen, and a
    /// phone screen is the same everywhere — but applying it alone silently
    /// assumes the library was shot on a comparable camera. Run against a
    /// second test library whose stills are all 500 pixels on the long edge,
    /// the absolute bar removed **every hero post in the feed** (60 hero posts
    /// of 121 became 0 of 154). That library has no thumbnails in it; it has
    /// small photographs, and the question the rule is really asking — *is
    /// this a thumbnail OF a photograph rather than a photograph* — can only
    /// be answered against the library's own contents.
    ///
    /// The arms combine as `max(hardMinimumLongSide, min(absolute, fraction ×
    /// largeLongSide))`. The relative arm may only ever RELAX the screen bar,
    /// never tighten it, and the terminal 400-pixel floor stays absolute
    /// underneath both because below 400 a file is a thumbnail in any library
    /// whatsoever.
    ///
    /// A high percentile rather than the median, and that choice was measured
    /// rather than assumed: dedupe collapses bursts, and on this roll the
    /// bursts are the full-size camera frames, so the median of the surviving
    /// pool sits far below what the camera actually produces. The top decile
    /// is not thinned that way. On the owner's roll `largeLongSide` is 5712,
    /// the relative arm computes 2856, the `min` picks the absolute 1100, and
    /// the feed is byte-identical — verified against a rebuilt baseline, not
    /// assumed.
    public var lonePostLongSideLibraryFraction: Double
    /// Least share of a full-bleed 9:16 page a frame must cover, once
    /// aspect-fitted, to be allowed that page all to itself. `0` disables.
    ///
    /// The long-side bars above ask whether a frame has enough pixels to fill
    /// a card. This asks whether it is the right SHAPE to fill one, which no
    /// stage in the pipeline read before: a 16:9 clip drawn as a `heroShot`
    /// covers 32% of the page and the other 68% is a blurred plate of its own
    /// edges, and a 2.7:1 panorama covers 16%. Neither is a picture the reader
    /// is being shown; it is a picture the reader is being shown a stripe of.
    ///
    /// Set at one third, which is not a number off this roll — it is the gap
    /// between the aspects a SCREEN produces and the aspects a CAMERA
    /// produces. 16:9 fills 0.316 and anything wider fills less; 3:2 fills
    /// 0.375 and 4:3 fills 0.422. So the bar admits every shape his camera
    /// takes, in either orientation, and refuses video-and-wider drawn as a
    /// whole page. Nothing here asks what is depicted.
    ///
    /// Failing this is a demotion, not a deletion: see `isPresentationDemoted`.
    ///
    /// **Ships DISABLED at 0, because the demotion cannot land.** Measured at
    /// one third against a 193-post baseline: must 336 → 332, nice 218 → 217,
    /// overall 554 → 549, junk 19 → 20. It refuses exactly the four frames it
    /// should — three 16:9 clips of a person against a blank wall, and a
    /// 13600×3788 panorama drawn at 16% of a page — and loses all four, plus
    /// six more to churn.
    ///
    /// The mechanism is worth more than the arm. A demotion is only lossless
    /// when the frame has COMPANY, because `PostTemplates` branches the whole
    /// feed on `visibleAssetIDs.count > 1`: a "grid" of one frame IS a
    /// full-bleed card, so there is no shape between a page and nothing. The
    /// panorama was alone in its month and had nowhere to go. The three clips
    /// were together on one day and still had nowhere to go, because the only
    /// grid archetype is `photoDump` and `photoDump` strips video from its
    /// pool — a day of demoted clips has no available shape at all. Raising
    /// this bar needs the grid to accept a lone frame or to accept clips
    /// first; until then it trades memories for presentation.
    public var lonePostMinimumPageFill: Double
    /// Long-edge pixels below which no picture is a picture, whatever any
    /// model says about it. `0` disables.
    ///
    /// `minimumPixelArea` is a probe-RESCUABLE suspect class, and rightly so:
    /// the probe's whole job is to tell a screenshot of a real photograph from
    /// a screenshot of a spreadsheet. But there is a size below which the file
    /// is not a photograph at all, it is a THUMBNAIL of one, and no pixel
    /// model should get a vote — a 163×122 JPEG shipped as a full-bleed hero
    /// card of the reference feed on a probe score of 0.244.
    ///
    /// Set below every real memory on the labelled roll: at 400 the whole
    /// four-year corpus holds 57 hand-`never` frames and exactly one `nice`
    /// (169 pixels long, which no feed has ever shipped).
    public var hardMinimumLongSide: Int
    /// A dedupe group is "peopled" — and keeps several frames instead of
    /// collapsing to one — when any face covers this share of a frame (or
    /// when any frame holds two-plus faces of any size).
    public var dedupePeopledMinimumFaceArea: Double
    /// How many hero tellings one cluster may ship. At 1, a day cluster
    /// whose story candidates all died to the single-use rule ships exactly
    /// one of its distinct lone moments and drops the rest. A second hero is
    /// only ever admitted when it fails the same-moment test against every
    /// hero the cluster has shipped (the cross-post lookalike clock+content
    /// test), so this never re-admits the same picture twice.
    public var maximumHeroTellingsPerCluster: Int
    public var postGenerationMaximumPoolSize: Int
    /// The FLOOR under how many cohesive clusters one pass hands to
    /// generation — not the cap it used to be.
    ///
    /// As an absolute cap this was already deleting content. Measured against
    /// a limit of 480 cohesive clusters:
    ///
    ///     library                 clusters   cut by 480
    ///     harness (4,828 assets)       538           58
    ///     device snapshot, 64-d        606          126
    ///     device snapshot, 768-d       529           49
    ///
    /// The loss grows with the roll while the number does not, and the sort
    /// that decides who falls off puts already-told clusters last — so what
    /// gets cut is what grouped well last pass.
    /// `ReplayPipeline.generationClusterLimit` derives the real limit from
    /// the library's own cluster count and keeps this as the floor, so a
    /// small roll behaves exactly as it did.
    public var postGenerationMaximumClusters: Int
    /// The absolute compute guard on generation, and the only reason a
    /// cohesive cluster may still be held back.
    ///
    /// Generation is linear in admitted clusters, so this is a wall-clock
    /// bound expressed in clusters. Measured by admitting every cohesive
    /// cluster instead of 480, the `postGeneration` stage moved
    /// 0.603 → 0.650 s (+58 clusters), 0.618 → 0.757 s (+126) and
    /// 0.552 → 0.567 s (+49) on the three libraries above — 0.3 to 1.1 ms
    /// per admitted cluster, so 4,000 clusters is a bound of roughly 1–5 s
    /// of generation. At this roll's measured rate (0.11–0.14 clusters per
    /// asset) a library would need ~29,000–36,000 assets to reach it. It is
    /// a bound on the pathological case, not a budget any real roll spends:
    /// end to end the change cost +4.8% and +3.4% wall clock.
    public var postGenerationClusterCeiling: Int
    public var minimumFeedPosts: Int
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
    ///
    /// CALIBRATED TO THE OWNER'S OWN VERDICTS, not chosen. At the original 3,
    /// a 51-frame concert earned min(cap, 1 + 51/3) = ten tellings and
    /// shipped SEVEN — "Levi's Stadium, july", "the stadium seats, pepsi",
    /// "Levi's Stadium day", "Levi's Stadium one, july", "July at Levi's
    /// Stadium", "concert, mostly", and a hero — which is his universal-trip
    /// complaint verbatim: the same occasion in different clothes. His two
    /// recorded verdicts anchor the slope: the 21-frame Old Trafford day at
    /// TWO tellings was "incredible", and Loro Parque's three were chapters
    /// (story siblings pass this wall untouched, so chapter splitting is not
    /// taxed). Twenty per extra telling lands exactly there: 21 frames -> 2,
    /// 51 -> 3, 9 -> 1, and a 300-asset roll's occasions all land on 1-2.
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
    /// Feed-level recurring-subject budget: standalone subject-majority posts
    /// allowed per subject per calendar month (0 disables the budget).
    ///
    /// **Effectively OFF at 99, and that is deliberate — 2026-08-06.**
    ///
    /// This budget was built against the dog flood: forty-two separate
    /// one-frame photographs of the same animal strung through the feed. It is
    /// not what fixed that, and it is not what prevents it now. Two other
    /// objects do: `recurringSubjectMinimumFrames = 5`, which COLLECTS a
    /// recurring subject's scattered singles into one post instead of refusing
    /// them one at a time, and the adjacency/cooldown repairs, which decide how
    /// far apart what survives may land. This knob only ever capped the COUNT,
    /// and a count was never the defect — the defect was the DISTANCE.
    ///
    /// Leaving it at 1 costs real coverage, and under a bounded reveal window
    /// it costs it twice over: the budget is spent by whatever the reader
    /// LOCKED early, so a better telling arriving later is refused by a quota
    /// a frozen post already took. Measured on the owner's roll:
    ///
    ///   BATCH (the labelled-window gate, `arch-0805/run.sh`)
    ///     1  → must 337 · nice 224 · overall 561 · junk 23 · 177 posts
    ///     99 → must 337 · nice 238 · overall 575 · junk 23 · 181 posts
    ///
    ///   STREAMED (reader = 6, bounded window, `replay-stream-sim`, 4,978)
    ///     1  → must 332 · nice 214 · overall 546 · junk 23
    ///     99 → must 333 · nice 235 · overall 568 · junk 22
    ///
    /// The streamed pair is why this is not optional. The whole-roll gate that
    /// ships today scores 334/225/559 there; the bounded window ALONE gives up
    /// 13 overall to reach it in a third of the time, and this knob pays that
    /// back and 9 more. Window and budget ship together or neither ships.
    ///
    /// `must` and junk do not move in either place; `nice` and overall only go
    /// up. And the flood meter — which walks the opening one PAGE at a time and
    /// asks how long the reader goes without the subject changing, grouping by
    /// the pipeline's own embeddings rather than by anyone's opinion — is
    /// BETTER with the budget off, because the collection rule is doing the
    /// work: longest single-subject run in the opening 4 pages against 8, zero
    /// runs of five-plus against one.
    ///
    /// 99 rather than 0 because 0 means "disabled" to the code path below and
    /// 99 means "a number no month reaches", which keeps the ledger itself
    /// alive and inspectable in the diagnostics. If a flood is ever observed
    /// again, this is a knee to find, not a switch to flip back: the honest
    /// value is somewhere above 1, and nobody has measured where.
    public var recurringSubjectStandalonePerMonth: Int
    /// A day carrying at least this many non-subject camera assets counts as
    /// occasion evidence: its subject moments belong to the day, not to the
    /// subject, and escape the budget.
    public var occasionEvidenceMinimumDayAssets: Int
    /// A subject is only paced once its standalone posts span at least this
    /// many distinct days (and three months) — the discovery bar that keeps
    /// a life from being mistaken for a topic.
    public var recurringSubjectDiscoveryMinimumDays: Int
    /// Feed slots that must separate two posts telling one capture occasion.
    ///
    /// NOT a budget, and read by nothing that can refuse a post. The owner
    /// asked for several posts per big occasion and asked that they not
    /// arrive looking like the same post twice, so the defect is the DISTANCE
    /// between two tellings, never their number. `spreadRepetition` spends
    /// this by reordering the finished feed. 0 disables.
    ///
    /// A screenful is the unit: the by-eye test is whether two cells of any
    /// twelve-cell window read as the same afternoon.
    public var occasionSpacingPositions: Int
    /// Feed slots that must separate two posts that OPEN on one recurring
    /// subject. The reader judges a slot by the picture it arrives on, so the
    /// unit is the opener, not the post's majority — two dog days from
    /// different years share no month, cluster or event and every other rule
    /// in ranking scores them as unrelated. 0 disables.
    public var recurringSubjectSpacingPositions: Int
    /// Whether the recurring-subject gap is a HARD one.
    ///
    /// `spreadRepetition` normally relaxes a spacing target it cannot afford
    /// (slots left divided by posts still carrying the key), because a feed
    /// where 23% of slots open on one animal cannot honour twelve slots and
    /// ends up bunching the residue at the tail. Once the budget wall has cut
    /// that share to single digits the feed CAN afford the gap, and afford()
    /// then does nothing but re-admit the bunching it was invented to smooth.
    public var recurringSubjectSpacingIsHard: Bool
    /// How close two ARRIVING PAGES may look before the feed treats them as
    /// the same picture. Euclidean distance in the 768-d sidecar embedding —
    /// the same radius `capRapidSequences` already calls "one photograph".
    ///
    /// The occasion rule spaces by event id and the subject rule by a five
    /// word label vocabulary, and both are blind to the defect the reader
    /// actually reports: two slots inside one screenful that LOOK identical.
    /// Measured on the reference feed, two tellings legally twelve slots
    /// apart opened on frames shot four seconds apart, and two dog heroes
    /// from different months opened on the same dog on the same sofa with
    /// neither sharing a cluster, an event, or a label the vocabulary maps.
    /// The embedding sees both trivially. 0 disables.
    public var openerSameLookDistance: Double
    // MARK: - The global sequencer
    //
    // `spreadRepetition` spaces by DELAYING, and a delay pass banks its debt
    // at the end: 123 of the reference feed's 148 posts were delayed and the
    // last six slots held five covers of one family. `globalSequence` replaces
    // the delay with a permutation of the same posts under an energy, so a
    // conflict is resolved by moving something EARLIER as readily as later.
    //
    // Every weight below is the prototype's (`newloop/magic/reorder.py`),
    // whose honest reading was: drift 0.30 with family 1.2 gives SAME-LOOK 0,
    // adjacent-same-form 0, family collisions 98 -> 46 and worst window 3/12
    // (the arithmetic floor) at mean drift 9.6 slots; at drift 0.12 the head
    // scrambles. They are exposed as knobs so the sweep that chose them can
    // be re-run rather than believed.
    /// How much the ranker's quality order is worth against visual variety.
    /// The whole feed is a ranking; a permutation that ignores it puts the
    /// worst post first.
    ///
    /// SWEPT, on the reference roll, at 0.3 / 0.7 / 1.4 / 3.0 / 8.0. The
    /// ending is fixed at every one of them — the largest visual family goes
    /// from five of the last six slots to one, and the class quota is fully
    /// satisfied — so the choice is entirely about how much of the RANKING
    /// survives. 0.3 (the prototype's value) scatters the ranker's top thirty
    /// across the first sixty slots and pulls a quarter-residue bag to slot 7;
    /// 8.0 leaves the head byte-identical and buys only 6% off the family
    /// collisions. 3.0 is the largest budget that still cuts family collisions
    /// by more than a fifth (80 -> 62), and it keeps the ranker's top thirty
    /// inside the first forty-one slots with the first fourteen essentially as
    /// ranked. The criterion is stated because it is a taste call priced by a
    /// number, not a number that fell out of an optimiser.
    public var sequenceDriftWeight: Double
    /// Two slots inside one screenful drawn from one VISUAL FAMILY — the term
    /// `openerSameLookDistance` cannot express, because two photographs of one
    /// dog sit 0.6-0.9 apart and the bar is 0.55.
    public var sequenceFamilyWeight: Double
    /// Two slots inside one screenful that may not claim an occasion: a month
    /// bag, a quarter residue, a subject catalogue, a footnotes sweep. THE
    /// TERM THAT FIXES THE ENDING. A quality-sorted feed piles its leftovers
    /// at the end — measured 3/15 of the first decile against 10/14 of the
    /// last — and no existing rule spaces a post by the fact that it is one.
    public var sequenceClassWeight: Double
    /// Two slots inside one screenful telling one capture event, counted only
    /// for posts that may CLAIM that event (`claimsOccasion`). An aggregate
    /// whose eventIDs were re-derived over its frames must not spend eighteen
    /// real occasions' spacing budget.
    public var sequenceOccasionWeight: Double
    /// Two ADJACENT slots the reader swipes through as the same shape.
    public var sequenceFormWeight: Double
    /// THE PAGE-SHAPE RULE, both halves, in one number: zero turns it off in
    /// the delay pass and the sequencer alike.
    ///
    /// His verdict is what it answers — "all of them are build up in the exact
    /// same way so the feed would feel repateative" — and the thing being
    /// spaced is how many frames the page he lands on holds, read from the
    /// packer. Two slots inside one screenful built the same way, scaled by
    /// how close they are.
    public var sequenceShapeWeight: Double
    /// The same rule's CAP: what a screenful pays for every slot it holds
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
    /// Measured against the roll's hand-clustered labels: same day and closer
    /// than 0.30 predicts "same duplicate cluster" at 97% precision / 44%
    /// recall over 13,260 pairs. Precision is the side that matters — a false
    /// *covered* skips a forced fold and loses a memory; a false *uncovered*
    /// folds a frame that did not strictly need to move.
    public var foldCoverageDistance: Double
    /// Frames the fold may add to one surviving post for aesthetic reasons,
    /// on top of whatever it was forced to carry.
    public var foldMaximumAddedFrames: Int
    /// How far past its archetype's ceiling a post may be pushed by FORCED
    /// folds alone. A memory with nowhere to go cancels its own drop, so this
    /// is the difference between a slightly long page and a lost frame.
    ///
    /// TWELVE WAS THE SOUP MACHINE. Twelve of the nineteen 10+-frame posts
    /// on his device feed were grown here, after ranking — up to 36 frames
    /// in one carousel. At 4 the cancellation guard does the work instead:
    /// a drop whose frames will not fit keeps its post, so the feed gets
    /// LONGER (179 -> 192 posts, measured) while the 28+-frame monsters go
    /// 5 -> 1, at byte-identical coverage and junk. The scroll was never
    /// worth a memory; it turns out the soup was never worth a scroll.
    public var foldForcedHeadroom: Int
    /// Months in one subject-catalogue ERA.
    ///
    /// Twelve, and that is a MEASURED retreat from six. Half-year eras are the
    /// nicer idea — a catalogue per season of the subject — and they cost
    /// **3 must clusters** on the reference roll (330 against 333): chunking
    /// finer strands frames that no other post wants, because a catalogue must
    /// still span three distinct days to exist at all. The catalogue COUNT is
    /// governed by `subjectCatalogueBudget` in the wall instead, which drops
    /// with a fold and therefore cannot cost a memory.
    public var subjectCollectionEraMonths: Int
    /// Whether the wall runs the OPENER-EMBEDDING subject detector — the
    /// reader's read of "that is the same picture again", as opposed to the
    /// label-based `RecurringSubjectBudget`'s "this post is ABOUT the dog".
    public var subjectOpenerBudgetEnabled: Bool
    /// Whether an over-budget subject open that cannot be turned around is
    /// FOLDED into the subject's catalogue. Off: measured a net loss (see the
    /// note at `proposeSubjectDrop`).
    public var subjectOpenerFoldOverflow: Bool
    /// Single-link radius that grows an opener cluster.
    public var subjectOpenerLinkDistance: Double
    /// A post whose opener is within this of a subject centroid OPENS on that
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
    /// The widest calendar span a post may cover and still CLAIM the capture
    /// occasions its frames were shot at.
    ///
    /// The occasion detector is a union-find over shipped posts, and in a
    /// union-find an aggregate post is not a member but a HUB: a subject
    /// catalogue (built with `lens: .day` on purpose) has its `eventIDs`
    /// re-derived from its frames and so arrives carrying twenty capture
    /// events from twenty unrelated days, welding them all into one component.
    /// The component then keeps its three richest day-disjoint tellings and
    /// force-folds the rest into whichever survivor ranked highest — which is
    /// how eight frames of a football ground came to be buried in a grid
    /// captioned "a year of dog" with the coverage number never moving.
    ///
    /// 8 days: the longest genuine trip on the reference roll is four, this
    /// leaves a fortnight's holiday room, and every post it excludes is an
    /// aggregate by name as well as by span (catalogues, merged month bags,
    /// quarter residue). `REPLAY_DISABLE=rank.occasionClaimSpan` restores the
    /// old behaviour.
    public var occasionClaimSpanDays: Int
    /// Consecutive qualifying assemblies before the first lock lands (see
    /// StreamingRevealPolicy) — the pipeline must be warm, not lucky.
    public var streamingRevealStabilityRuns: Int
    /// No lock before this fraction of the plan is scored — a prefix locked
    /// from a sliver of the library is a bet, not a miniature.
    ///
    /// The old 0.25 opened the feed on a quarter of the roll and then froze
    /// whatever it had built there. Measured on the owner's library with a
    /// reader who scrolls straight to the end: 0.25 gives must 86%, mean 3.50
    /// frames a page and 39% single-photo pages; 0.85 gives must 93%, mean
    /// 5.22 and 28%, against a complete pass's 91% / 5.61 / 25%. The trade is
    /// entirely the wait — the loading bar tracks THIS fraction, so it is a
    /// longer bar, not a stalled one — and the direction is his: match the
    /// Mac feed rather than open sooner.
    public var streamingRevealMinimumScoredFraction: Double
    /// The bounded reveal window, in ASSETS: the feed opens once this many
    /// assets are scored, whatever the roll's size. 0 disables the window and
    /// restores the whole-roll fraction above as the only gate.
    ///
    /// The fraction is a proxy. What it actually protects is that the assembly
    /// the reader opens is a MINIATURE of their roll rather than a portrait of
    /// whichever era the index happened to reach — the failure that killed the
    /// old "open at ~20 posts" experiment, where the index walked the roll
    /// chronologically and one dense year owned the openers. That property is
    /// now bought by a different object at CONSTANT cost: `CalibrationSampler`
    /// draws a 1,000-asset sample stratified by year-quarter with
    /// largest-remainder proportional allocation, and the Vision plan
    /// frontloads it, so the first ~1,000 assets scored on ANY roll are already
    /// era-spread by construction. Waiting for 85% of the whole roll on top of
    /// that buys nothing but time, and the time is proportional to the roll:
    /// measured, ~5 min at 5,000 assets and ~16 min at 15,000.
    ///
    /// 1,200 is the sample plus a margin: the sample itself is 1,000, some of
    /// its members are unscorable (offline originals), and the calibration must
    /// be COMPLETE before the gate even looks at this number.
    ///
    /// The gate takes whichever of the two targets comes first, so a roll small
    /// enough that 85% of it is under the window is completely unaffected —
    /// this only ever opens the feed sooner, never later.
    public var streamingRevealWindowAssets: Int
    /// THE REVEAL'S QUALITY TERM. Of the moments this pass has TOUCHED, the
    /// share that must be COMPLETE before the feed may open. 0 disables it.
    ///
    /// The window above is a claim about WORK DONE; this is the claim about
    /// what the work bought, and the two are not the same claim. Measured on
    /// the owner's 15,445-asset roll, at the window's own opening — 1,248
    /// assets scored — the pass had touched 626 moments and finished 24 of
    /// them: **3.8%**. That is the fragment feed in one number. Every occasion
    /// in the opening exists in the index as a couple of frames out of six,
    /// and the posts written from them are what the lock freezes.
    ///
    /// **0.35 is the measured knee, and it was picked on the reader's
    /// quantity rather than on this one.** Swept on the fully-scored 4,978
    /// roll, opening the feed at each bar and asking what share of each
    /// PUBLISHED post's own occasion actually existed when it was written
    /// ("occasion-frames-present"), against the wait at 0.5 s/asset:
    ///
    ///     bar    off   0.15  0.25  0.35  0.40  0.50  0.60  0.80
    ///     frames .614  .669  .806  .886  .868  .894  .929  .955
    ///     minutes 10.4 13.2  16.4  19.2  20.4  22.8  25.4  31.2
    ///     half-told 68%  67%   59%   44%   46%   40%   31%   25%
    ///
    /// The return collapses after 0.35: ~0.03 of occasion-frames per minute
    /// waited up to it, ~0.01 after. The input curve agrees — on the 15k roll
    /// the completeness share climbs fastest between 2,400 and 3,600 assets
    /// scored and decelerates monotonically from there.
    ///
    /// The 15k roll shows the same feed on the other side of the bar, in the
    /// terms he actually complains in — though its export carries signals for
    /// only 2,771 of its assets, so these are floors and not his phone's
    /// numbers:
    ///
    ///     opening at 1,248: 24 posts, 2.75 frames/page, 33% single-frame,
    ///                       86% of them on a half-told occasion
    ///     opening at 3,696: 73 posts, 3.90 frames/page, 21% single-frame,
    ///                       49% of them on a half-told occasion
    ///
    /// The wait it buys, on his own two rolls:
    ///
    ///     15,445 assets: 1,248 -> 3,696 scored (10.4 -> 30.8 min, 2.96x)
    ///      4,978 assets: 1,248 -> 2,304 scored (10.4 -> 19.2 min, 1.85x)
    ///        300 assets: 300   -> 300   scored (unchanged, 1.00x)
    ///
    /// A small roll is untouched because the 85% fraction and the calibration
    /// sample already rule there — at 300 assets the sample IS the roll, so
    /// the gate waits for all of it either way and the share reads 1.000 when
    /// it arrives. This term can only ever bind on a library big enough for
    /// the bounded window to be the thing that opened the feed early.
    ///
    /// Ablate with `REPLAY_DISABLE=reveal.momentQuality`.
    public var streamingRevealCompleteMomentShare: Double
    /// The published-depth cap, in posts per SCORED asset. 0 disables it.
    ///
    /// This is what makes the bounded window above safe, and it must ship with
    /// it. A reader who swipes to the tail of the feed on every rerun locks
    /// everything they touch, and the lock is a promise — those posts can never
    /// be re-ranked afterwards. Opening at a bounded window without this cap
    /// lets such a reader freeze a whole feed built off a fraction of their
    /// library: measured on the owner's roll, 211 posts locked off a 26%-scored
    /// index, and `must` coverage of what they end up with falls from 338 to
    /// 318 clusters.
    ///
    /// So the feed publishes at most `k × scored` posts until the point where
    /// the old whole-roll gate would have opened it anyway. A reader who
    /// outruns the index reaches a tail that is still gathering (the feed
    /// footer already says so) instead of locking in a thin feed, and the lock
    /// grows at the speed the index actually learns things.
    ///
    /// The cap is deliberately expressed against SCORED assets, not against the
    /// assembly's own length: the assembly's length is itself inflated by the
    /// locked posts a greedy reader has already frozen, so capping against it
    /// would be capping against the symptom.
    ///
    /// 0.02 is the measured knee, not a taste. Swept in `replay-stream-sim`
    /// against the pathological reader (swipes to the tail on every rerun) on
    /// the 4,978-asset roll, opening at the 1,200-asset window each time —
    /// `must` clusters in the feed they end up holding:
    ///
    ///     k = 0.08 → 318   k = 0.05 → 321   k = 0.03 → 327
    ///     k = 0.02 → 334   k = 0.01 → 334   (whole-roll gate: 338)
    ///
    /// It stops paying below 0.02 and it publishes 25 posts at the open, so
    /// this is the smallest cap that still opens on a feed rather than on a
    /// sliver. Widening the reveal window instead does NOT buy the same thing:
    /// at a 2,400-asset window the same reader scores 333 at k = 0.02 and 320
    /// at k = 0.05 — the cap is the lever, the window is not.
    public var streamingPublishedPostsPerScoredAsset: Double
    /// Whether a locked (already-read) retained queue is exempt from the
    /// discretionary repairs — adjacency, cooldown, hero share, telling
    /// limits — that exist to keep an unread queue well-shaped.
    ///
    /// On by default and the reason the locked prefix now holds. Off restores
    /// the shipped behaviour, for ablation only.
    public var streamingLockIsAPromise: Bool
    /// The feed does not open at all until the assembly offers this many
    /// posts — a two-post feed is a worse first impression than a spinner.
    ///
    /// Doubles as the storefront's own unit: the describe queue writes one to
    /// two of these, because "the smallest feed worth opening for" and "the
    /// part of the feed that has to read written on day one" are the same
    /// posts.
    public var streamingRevealMinimumPosts: Int
    /// How many opening posts the first-pass FINISHING stage covers
    /// member-deep before the feed is allowed to show. The owner's doctrine,
    /// verbatim: "I just want on my phone where I can just generate a feed
    /// and boom, it's what the users actually get" — a bounded stretch of
    /// extra loading (where the paywall will sit) in exchange for an opening
    /// the editor and walls have actually judged. Ablate with
    /// REPLAY_DISABLE=reveal.holdForFinishing.
    public var revealFinishingDepthPosts: Int
    /// The finishing stage's whole budget, in LOOKS — one look is one model
    /// evaluation, the unit the work actually comes in.
    ///
    /// It replaced two wall-clock knobs (420 s of member walk + 240 s of
    /// opening writes) that were measured on one phone on one night: a faster
    /// phone overspent them and a hot one bought nothing with them, because
    /// seconds price the phone, not the work. 96 looks is the same intent —
    /// ~24 posts of member evidence, plus what the twelve opening word
    /// targets used to cost before the words died — at the measured ~6.5 s a
    /// look, and the queue's cooling
    /// (which IS wall-clock, because heat is) is bounded separately by
    /// `finishingCoolCeilingSeconds`. With the scan front-loading the bank,
    /// most of this budget is unspent by the time the finishing stage runs.
    public var revealFinishingLookBudget: Int
    /// COOL, THEN WRITE. How long the finishing stage waits before re-asking
    /// a refusing phone, and the most it may EVER wait across all its phases
    /// together.
    ///
    /// Measured on 2026-08-16: the stage began at thermal `serious`
    /// immediately behind a 35-minute scan, every describe was refused before
    /// it reached the model, and the phone reached `nominal` about twelve
    /// minutes after the app had already opened on template words. Two
    /// minutes is the `readerAheadThermalRearm` interval, for the same
    /// reason; fifteen minutes is the ceiling that covers that measured cool
    /// with margin, and it is the term the worst-case first-open figure is
    /// quoted from.
    ///
    /// Ablate the waiting with
    /// `REPLAY_DISABLE=reveal.finishingCoolThenWrite`.
    public var finishingCoolRearmSeconds: Double
    public var finishingCoolCeilingSeconds: Double
    /// How many scored assets one feed slot costs while evidence is partial.
    /// The cap used to scale with scored/LIBRARY, which throttled a 13.6k
    /// roll to one post per ~34 scored assets — he reached the feed's bottom
    /// and sat on the spinner — while the 4.4k roll he liked grew one per
    /// ~11. This knob IS that measured-good density: the cap grows with work
    /// done, and roll size never enters the formula.
    public var streamingEvidenceAssetsPerPost: Double
    /// How much finished feed must always sit ahead of where the reader
    /// actually is. **This is the floor that stops a reader outrunning the
    /// feed**, and it is the answer to the defect he reported on 2026-08-07:
    /// scrolling slowly, he reached the bottom at about 38 posts.
    ///
    /// He was right and the number was exact. The device index pulled off his
    /// phone the next night held 83 assembled posts and had revealed 34, with
    /// 1,768 assets scored — and `floor(1,768 × 0.02)` is 35. The evidence cap
    /// above is a function of scored assets and NOTHING ELSE; it never looks at
    /// the reader, so a thumb moving faster than a Vision pass meets a wall
    /// with 48 finished posts sitting behind it.
    ///
    /// ## WHY THIS DOES NOT SPEND WHAT THE EVIDENCE CAP PROTECTS
    ///
    /// The cap exists so that a reader cannot freeze a deep feed built off a
    /// thin index. But freezing is not publication's job — the LOCK has its own
    /// governor, `min(assembled, published, seenDepth + lookahead)`, and on a
    /// knowingly-incomplete library `streamingRevealIncompleteLibraryLookahead`
    /// is 0. So publishing `seenDepth + margin` adds EXACTLY ZERO to the locked
    /// prefix: the reader still freezes only what they have actually read,
    /// which is what the promise says. What changes is that there is always
    /// something in front of them to read.
    ///
    /// The honest cost: a reader who keeps swiping converts margin into reading,
    /// and reading is what locks. That is strictly better than raising
    /// `streamingPublishedPostsPerScoredAsset`, which was measured to cost
    /// coverage (0.02 → 334 must, 0.05 → 321) and charges every user for it
    /// including the one who reads three posts and closes the app. This charges
    /// only the reader who actually got there.
    ///
    /// ## IT WAS ZERO FOR A NIGHT, AND THE REFUSAL WAS A MEASUREMENT ARTIFACT
    ///
    /// The knob shipped defaulted OFF on the strength of the sweep below —
    /// and the sweep was honest, reproducible, and run in the wrong regime.
    /// Every row was measured with the COMPLETE-library lookahead of 12, so
    /// raising publication let the lock pre-freeze a dozen unread posts off a
    /// thin index; that pre-freeze was the entire cost. A first pass on a real
    /// phone runs the incomplete-library lookahead of 0, and re-measured there
    /// the same margins are BYTE-IDENTICAL to margin 0 at his reading rate
    /// (deepfix R4, runs in `Tools/loop/work/run-0808/deepfix/`). The owner
    /// spent 24.6 of his 35.6-minute first session pinned at the bottom by a
    /// knob that was free to turn.
    ///
    /// `publicationCapActive` (StreamingReveal.swift) now suppresses the
    /// lookahead in EVERY regime while the cap binds, which removes the
    /// mechanism the sweep measured rather than arguing with its numbers. The
    /// residue is honest and bounded: a sustained 2x-speed reader pays −4..−7
    /// must (they read deeper into a thin index and what they read is
    /// promised), and the pathological consume-everything reader measures 326
    /// against 323 in the old refused configuration — the worst case improved.
    ///
    /// The table below stands as measured, labelled with its regime
    /// (lookahead 12), so the refusal is not re-bought:
    ///
    /// | reader | margin | locked depth | must | overall |
    /// |---|---|---|---|---|
    /// | 0.02 posts/scored | 0 | 111 | **337** | 573 |
    /// | 0.02 | 12 | 111 | 332 | 567 |
    /// | 0.02 | 24 | 111 | 333 | 566 |
    /// | 0.04 | 0 | 116 | **337** | 573 |
    /// | 0.04 | 12 | 171 | 327 | 557 |
    /// | fast | 24 | 231 | 323 | 551 |
    ///
    /// `must ≥ 337` is a hard gate floor and every positive margin breaches it.
    /// The cause is not publication itself — it is that the lock is
    /// `min(assembled, published, seenDepth + lookahead)`, so raising
    /// publication stops `published` being the binding term and lets the
    /// lookahead finally reach its full 12. Deeper reading freezes deeper, off
    /// a thinner index. The promise and the runway are in genuine tension and
    /// the price is real.
    ///
    /// ## WHY THE FEED STILL STOPS ENDING TOO EARLY WITHOUT IT
    ///
    /// The wall is a FIRST-PASS phenomenon. `publishedDepth` returns the whole
    /// assembly the moment `visionPassComplete` is true, so a roll that is
    /// actually finished has no cap at all. What kept his phone permanently in
    /// the first pass was that scoring only advanced while he watched, and the
    /// background pass was told to wait a day — both fixed in this run, along
    /// with opening the feed from disk instead of re-earning it every launch.
    /// A completed pass publishes all ~181 posts, which is a bigger answer to
    /// "it ends too easily" than 24 posts of runway, and it costs no coverage.
    ///
    /// 24 because the evidence cap at the open is 24-25 anyway, so this is
    /// two-to-three flicks of real runway without doubling the fast reader's
    /// depth into a thin index; 12 measured identical at 1x, 48 buys nothing
    /// further at 1x and widens the burst exposure. Below about 10 the wall
    /// is back within one flick, so the honest choices remain 0 or >=12.
    public var streamingRevealReaderMargin: Int
    /// How far ahead of the reader the lock runs. The feed shows its whole
    /// depth; this margin is what gets frozen, so the next several swipes
    /// are already settled before they happen and everything beyond stays
    /// free for later assemblies to rank.
    public var streamingRevealLookahead: Int
    /// The same margin, but for a feed assembled from a library the app
    /// KNOWS is incomplete — assets whose pixels are in iCloud and have been
    /// deferred to a Wi-Fi + charger pass.
    ///
    /// Zero, and that is the whole point. The lookahead exists so the next
    /// few swipes are settled before the thumb reaches them; it costs
    /// nothing when the assembly is final. When a quarter of the roll has
    /// not been looked at yet, the same margin freezes 12 posts — 32 to 82
    /// swipes — the instant the feed opens, before the reader has done
    /// anything at all, and the deferred pass can never rewrite them.
    ///
    /// Measured (`Tools/loop/work/run-0806/recon/local-first-price.md` §3):
    /// at the eviction rate observed on the owner's phone the feed opens
    /// with five to eleven consecutive pages of the same recurring subject,
    /// because a specific event loses its post when a quarter of its frames
    /// are missing and the most-photographed subject does not. Freezing that
    /// opening makes a one-session defect permanent.
    ///
    /// This does not weaken the invariant in `StreamingReveal`; it applies
    /// it literally. Nothing the reader has REACHED ever moves — but a post
    /// nobody has looked at, built from three quarters of the evidence, is a
    /// placeholder, and keeping a placeholder is not preserving history.
    public var streamingRevealIncompleteLibraryLookahead: Int
    /// How long a feed may stay a DRAFT waiting for its deferred assets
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
    /// How long "the app was just open" lasts — the whole of `FeedOpenPolicy`.
    ///
    /// Inside this window a launch is the SAME SESSION by feel and the feed is
    /// placed back where the reader left it; outside it the feed opens at the
    /// top, which is his own report of the defect: *"i had to scroll fucking up
    /// to go to the top"*. Six hours rather than a number off any measurement,
    /// and stated as a taste call: it covers a morning's worth of putting the
    /// phone down and picking it up again, and it does not cover coming back
    /// after work or the next day, which is when a memories feed should be
    /// showing its best page rather than the middle of yesterday's scroll.
    ///
    /// It sits beside the reveal knobs because it is the same kind of promise
    /// they make — the reveal lock says nothing moves under the reader WITHIN
    /// a session, and this is the definition of "within a session" that the
    /// launch path needs and the lock never had to name.
    public var feedResumeWindow: TimeInterval
    /// THE OPENER GUARD — see `OpenerGuard`. How many of the reader's first
    /// swipes the rule covers, how many of them one post may take, and how
    /// far down the ranked list it may look for posts to fill the window
    /// with. Zero pages or zero scanned posts turns the rule off.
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
    /// Occasion repair: consecutive same-local-day events re-merge when the
    /// pause between them is at most this and place agrees (or is unknown on
    /// either side). Over-splitting one evening shipped a concert as four
    /// disconnected posts. Zero disables coalescing.
    public var occasionMergeMaximumGap: TimeInterval
    /// Two events whose representative coordinates sit further apart than
    /// this never coalesce — a drive across town is a genuine occasion break.
    public var occasionMergeMaximumKilometers: Double
    /// Coalescing requires positive visual evidence: both events must carry
    /// feature vectors and their centroids must sit within this distance.
    /// Same-occasion fragments measure ≤ 0.8 on the unit-vector scale while
    /// two genuine stories in one evening (a concert, then a warehouse
    /// afterparty at the same pier) measure ≈ 1.1 — content is the only
    /// signal that separates them when time and place agree.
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
    /// eats the opening's punctuation and takes the reference feed from 254
    /// posts to 157; at a run of three it takes it to 203 and removes every
    /// starved run. Zero disables the pass.
    public var leftoverRunLength: Int
    /// The widest a month bag may actually be, in days, before the merge that
    /// would build it is refused.
    ///
    /// A bag is NAMED after a month and packaged as one, and the reader reads
    /// the packaging. The bag is keyed on each thin contributor's FIRST
    /// frame, so a contributor that itself straddles months drags the bag
    /// with it — the reference feed shipped a `day`-lens bag spanning 340
    /// days under month copy. A month is at most 31 days; the slack above
    /// that is for a contributor whose own frames spill over its edge. 0
    /// disables the span half of the refusal.
    public var monthBagMaximumSpanDays: Int
    /// The cohesion a merged bag must still have to be worth a page.
    ///
    /// `mergeInto` already computes it — `min` over the contributors — and
    /// then stored it without ever comparing it to anything, which made the
    /// merge unrejectable by construction. Priced at the dump archetype's own
    /// floor by default, because a bag IS a dump: refusing simply leaves the
    /// contributors as the thin singles they already were, and the measured
    /// cost of thin singles is shape economy, not coverage. Negative
    /// disables the cohesion half of the refusal.
    public var monthBagMinimumCohesion: Double
    /// THE GROUPING RULE — see `PostCoherence`. Two frames are ATTACHED when
    /// they share a local capture day, sit within `coherenceAttachHours` of
    /// each other, or sit within `coherenceAttachDistance` in embedding space.
    /// A post whose largest connected component of that relation holds less
    /// than `coherenceDominantShare` of its frames is a union of strangers,
    /// and so is one carrying a frame attached to nothing else in it.
    ///
    /// Eight hours is a waking stretch: it joins an evening that runs past
    /// midnight to the day it belongs to without joining two consecutive
    /// afternoons. Calibrated by sweep in BOTH the 768-d device embedding
    /// space and the 64-d compact fallback, and 0.90 is the optimum in each —
    /// the rule is not a knife edge either, 113 of the 114 coherent posts on
    /// the owner's phone feed score exactly 1.00.
    public var coherenceAttachHours: Double
    /// Embedding distance within which two frames are the same SUBJECT.
    /// 0 disables the subject clause, which leaves the rule purely temporal
    /// and re-splits every recurring-subject collection — measured, and the
    /// reason the clause exists.
    ///
    /// THIS IS NOW A FALLBACK, not the bar. `coherenceAttachRarity` measures
    /// the bar off the reader's own library every run and this constant is
    /// what the relation uses when the library is too thin to say — see
    /// `PostCoherence.attachDistanceBar`.
    public var coherenceAttachDistance: Double
    /// HOW SURPRISING A VISUAL LINK MUST BE BEFORE IT COUNTS AS EVIDENCE.
    ///
    /// The fraction of random CROSS-DAY pairs from the reader's own library
    /// that may satisfy the subject clause. `PostCoherence.attachDistanceBar`
    /// turns it into the distance that achieves exactly that rarity on this
    /// library, and that distance is what the relation uses.
    ///
    /// Stating a rarity rather than a distance is the whole point: 0.90 was
    /// fitted on one roll and means 1.81% there — one unrelated pair in
    /// fifty-five links by chance, so a twelve-frame two-occasion post was
    /// welded together roughly two times in five. On a roll from a different
    /// camera and decade the same 0.90 means something else entirely, while a
    /// rarity means the same thing everywhere.
    ///
    /// 0 disables the measurement and keeps `coherenceAttachDistance`.
    public var coherenceAttachRarity: Double
    /// The share of a post's frames its largest component must hold. 0
    /// disables the whole pass; 1 would flag every post with two components.
    public var coherenceDominantShare: Double
    /// The fewest frames a component must hold to leave as its own post.
    ///
    /// A single frame that attaches to nothing is not evidence enough for a
    /// post of its own — it stays with the anchor as a trailing frame rather
    /// than being dropped, because DELETION IS FORBIDDEN here: taking the
    /// residue frames out of the reference feed costs 17 must clusters and
    /// four points of coverage. This is a re-shaping, not a filter, and no
    /// frame leaves the feed at any step.
    public var coherenceMinimumPartFrames: Int
    /// WHAT HAPPENS TO A STRANGER THAT HAS NOBODY TO LEAVE WITH.
    ///
    /// The rule above flags a post and then cannot always act on it. The
    /// owner's own feed carried the worst case: a two-frame residue bucket
    /// headlined *"a year of baby / 2025, two frames"* holding one frame shot
    /// in Iceland and one in California. Two frames in two components makes
    /// the largest component 50%, so `isUnionOfStrangers` fires — and both
    /// components are singletons, so nothing meets `coherenceMinimumPartFrames`
    /// and the bag ships whole with a headline that is true of neither frame.
    /// Seven posts on the reference feed were flagged and left in exactly that
    /// state.
    ///
    ///   * `0` — the stranger stays with the anchor as a trailing frame. What
    ///     shipped before this knob existed.
    ///   * `1` — a stranger leaves as its own post ONLY when the post holds
    ///     nothing else large enough to lift. This is the flagged-and-stuck
    ///     class and nothing else: a post that could already be split is split
    ///     exactly as it was, and its lone frames still travel with the anchor.
    ///   * `2` — every stranger leaves, in every flagged post.
    ///
    /// DELETION IS STILL FORBIDDEN at every setting. A lifted singleton is a
    /// one-frame post, not a discarded frame: the parts remain a partition of
    /// the anchor's frames and the feed holds exactly what it held before.
    public var coherenceLoneStrangerPolicy: Int
    /// The widest a single frame may be — long side over short side — and
    /// still be the WHOLE page as a solo `heroShot`.
    ///
    /// A hero is drawn full bleed at 9:16. A 16:9 clip or a 3.59:1 panorama
    /// drawn there is a sliver over a blurred plate of itself, filling a
    /// fifth of the screen; nine of the reference feed's heroes are exactly
    /// that. Nothing anywhere read `pixelWidth`/`pixelHeight` when choosing an
    /// archetype, though every `AssetRecord` has carried them from the start.
    /// This refuses the SOLO CARD only — the frame still ships, in a grid or
    /// a carousel where its crop is honest. 0 disables.
    public var heroMaximumAspect: Double
    /// Frame ceilings for the two story archetypes — where a carousel stops
    /// being scrollable. They exist as knobs because the densest days are
    /// where coverage is won or lost: a 49-frame concert night distilled to
    /// fourteen frames withholds two thirds of its distinct moments no matter
    /// how well the fourteen are chosen.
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
    /// Two frames within this distance belong to the same *scene*. Measured on
    /// the judged device feed: re-takes of one pose/subject sit ≤ 0.55 apart,
    /// genuinely different moments of one occasion sit beyond it.
    public var sceneGroupDistance: Double
    /// Ceiling on greedySelect's in-post duplicate sweep. The sweep's
    /// threshold is relative (`median * 0.5`, floored at 0.30), which on a
    /// broad day pool inflates past 0.5 and deletes distinct moments from
    /// the pool as "dupes" — measured on a labelled day, 8 of 9 never-picked
    /// frames were distinct clusters sitting 0.41–0.48 from a pick. Same-
    /// picture collapse lives near 0.30; re-take fatigue is handled by the
    /// scene caps after selection.
    public var greedyDupeDistanceCap: Double
    /// A montage or dump must contain at least this many distinct scenes.
    /// Every visually-verified good story measured ≥ 4; every "six re-takes
    /// of one pose" fake measured ≤ 2. Such a moment is a hero, not a story.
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
        maximumRankingCandidates: Int = 2_500,
        maximumFeedPosts: Int = 400,
        // Seeing the same photo twice reads as a bug, not a callback
        // (device feedback). One appearance per feed, ever.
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
        // Measured on the reference roll: 0.15, 0.50 and 2.00 all fire the
        // same substitutions (6 of 27 opportunities, mean score given up
        // 0.099), so the margin is not what limits the pass — the candidate
        // set is. 0.50 keeps a real guard against trading the feed's best post
        // for its most novel one without pretending to be a tuned constant.
        // Great single frames and clips are the most reliably good posts a
        // feed has; device review asked for more of them surfaced.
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
        streamingRevealStabilityRuns: Int = 2,
        streamingRevealMinimumScoredFraction: Double = 0.85,
        streamingRevealWindowAssets: Int = 1_200,
        streamingRevealCompleteMomentShare: Double = 0.35,
        streamingPublishedPostsPerScoredAsset: Double = 0.02,
        streamingLockIsAPromise: Bool = true,
        streamingRevealMinimumPosts: Int = 12,
        revealFinishingDepthPosts: Int = 24,
        revealFinishingLookBudget: Int = 96,
        finishingCoolRearmSeconds: Double = 120,
        finishingCoolCeilingSeconds: Double = 900,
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
        // Tightened 0.52 → 0.45 after full-roll audits still passed weak
        // sky-to-outdoor pairs.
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
        self.streamingRevealStabilityRuns = streamingRevealStabilityRuns
        self.streamingRevealMinimumScoredFraction = streamingRevealMinimumScoredFraction
        self.streamingRevealWindowAssets = streamingRevealWindowAssets
        self.streamingRevealCompleteMomentShare =
            streamingRevealCompleteMomentShare
        self.streamingPublishedPostsPerScoredAsset = streamingPublishedPostsPerScoredAsset
        self.streamingLockIsAPromise = streamingLockIsAPromise
        self.streamingRevealMinimumPosts = streamingRevealMinimumPosts
        self.revealFinishingDepthPosts = revealFinishingDepthPosts
        self.revealFinishingLookBudget = revealFinishingLookBudget
        self.finishingCoolRearmSeconds = finishingCoolRearmSeconds
        self.finishingCoolCeilingSeconds = finishingCoolCeilingSeconds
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
