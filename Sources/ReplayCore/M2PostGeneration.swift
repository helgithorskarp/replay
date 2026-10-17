import Foundation

/// Why a cluster did not tell the story its size suggests it could.
///
/// Generation refuses candidates in a dozen places — quality floors, pool
/// spread, retake detection, target sizing — and from outside all of them look
/// identical: a rich day that ships one frame. This makes the refusal say its
/// own name. Off unless a tool sets `clusterID`.
public enum PostGenerationTrace {
    nonisolated(unsafe) public static var clusterID: String?

    static func log(_ cluster: String, _ message: @autoclosure () -> String) {
        guard let filter = clusterID, cluster.contains(filter) else { return }
        print("GTRACE \(cluster) — \(message())")
    }
}

public struct PostGenerationContext: Sendable {
    public var assets: [AssetRecord]
    public var signals: [String: VisionSignals]
    public var referenceDate: Date
    public var deviceTimeZone: TimeZone
    public var namedPlaces: [String: String]
    /// The owner's own name, as the app knows it — the Photos "Me" person, or
    /// the device contact card. Empty is the normal state and disables the
    /// milestone register entirely.
    ///
    /// It is here rather than derived because a name is not something a
    /// pipeline may guess. `RecognizedTextGate` uses it as a question and
    /// never as an answer: it asks whether a frame's printed text agrees with
    /// a name already known, and throws the matched characters away.
    public var ownerNames: [String]
    public var configuration: TuningConfiguration
    public var baseSeed: UInt64
    public var heroAestheticThreshold: Double
    public var libraryQualityFloor: Double
    /// v4: the capture events the library segments into. Empty on the legacy
    /// bucket path; candidates then carry no event provenance.
    public var events: [CaptureEvent]
    /// How many assets across the whole library carry each scene label
    /// (confidence ≥ 0.3). Computed once here so caption-label selection can
    /// rank by DISTINCTIVENESS — "people/adult" tops every gathering on the
    /// roll and says nothing, while the label worth speaking is the one this
    /// post is unusually full of. Per-candidate recomputation would be the
    /// O(n²) trap again.
    public var labelDocumentCounts: [String: Int]
    /// The denominator that keeps label rarity on one scale: the size of the
    /// population `labelDocumentCounts` was counted over (the calibration
    /// sample when one is pinned, the whole asset list otherwise).
    public var labelPopulationTotal: Int
    /// The same counts in DAYS rather than assets, with the roll's own day
    /// total beside them.
    ///
    /// Asset counts answer "how much of the roll is this", which is the right
    /// question for picking a distinctive word. They are the wrong question
    /// for a caption: forty frames of one aurora make `aurora` look ordinary
    /// by frame share while the thing itself happened once. A caption that
    /// wants to say "this happened once" has to count occasions.
    public var labelDayCounts: [String: Int]
    public var libraryDayCount: Int
    /// The 90th percentile of the library's long edges — how big the BIGGEST
    /// pictures in this library are. Read only by `lonePostLongSideBar`, and
    /// anchored on the pinned calibration like every other library-wide
    /// percentile here, so a streamed pass does not move the bar mid-index.
    ///
    /// A high percentile and not the median on purpose. The question is
    /// whether this library contains full-size photographs at all, and the
    /// median cannot answer it here: dedupe collapses bursts, and his bursts
    /// are his full-size camera frames, so the surviving median is dragged
    /// well below what his camera actually produces. The top decile is not
    /// thinned that way.
    public var largeLongSide: Int
    /// Per-asset scores from the worthiness head (empty when no head is
    /// configured). Read through `frameWorth(_:)`.
    public var worthinessByID: [String: Double]
    /// Zone-bearing capture instants (GPS-derived first, recorded identifier
    /// otherwise), sorted by time. Captions borrow the nearest witness for
    /// frames that carry no zone evidence of their own: a no-GPS studio
    /// portrait shot the same afternoon as a geotagged trip frame is in the
    /// trip's timezone, and printing its date in the device zone is how
    /// "that friday / July 18" shipped over a locally-Thursday photo.
    /// Caption-only — clustering and day bucketing never read this.
    public var captionZoneTimeline: [(date: Date, identifier: String)]
    /// Median long side of this library's own photographs, by the same
    /// definition `isSavedMediaWithoutContext` already uses (non-screenshot
    /// stills, whatever their header says). `0` means unknown.
    ///
    /// Deliberately NOT "frames whose EXIF names a camera". Container type and
    /// make-presence are near-perfectly correlated on real rolls for mechanical
    /// reasons — AVFoundation cannot write metadata into an `.mp4` at all, so
    /// all 150 `.mp4` clips of this owner's library are headerless and every
    /// HEIC and RAW carries a make. Anchoring a size bar on make-presence would
    /// be anchoring it on file extension while looking like provenance.
    /// Pixel counts are not confounded that way.
    public var typicalCameraLongSide: Int
    /// THE INTEREST FLOOR, computed once per context: the frames allowed to be
    /// the whole page.
    ///
    /// A full-bleed card is not a place a picture sits, it is a claim that this
    /// picture is worth the whole screen — and 4 of the reference feed's 200
    /// posts are pages of nothing but a showroom sofa, an unmade bed, a
    /// schnitzel over the sink and a summer-house building site. Every one of
    /// those frames is HIS OWN CAMERA, so the junk wall must not eat them by
    /// semantics (that is the doctrine, and the measured cost of breaking it is
    /// newborn portraits); what fails is page-ANCHORING. So the bar lives here,
    /// where refusing costs a demotion instead of a deletion.
    ///
    /// Three arms, all cheap and all about the anchor:
    /// * not UNSURE — the probe convicted it and provenance agreed enough to
    ///   doubt it, even if not enough to condemn it;
    /// * a face, of any size — somebody is in the picture;
    /// * or scene-worthiness: it names something to look at rather than an
    ///   object on a surface. See `namesSomethingToLookAt`.
    public var pageAnchorEligible: Set<String>
    /// The third way, recomputed here from the same pure function the junk
    /// wall used: frames the learned probe convicted with no provenance
    /// evidence behind it. They are eligible for every post — that is the
    /// point of not condemning them — but they are the LAST frames a post
    /// takes, and they never open one.
    public var unsureAssetIDs: Set<String>
    /// Survivors of a download-shaped session — see
    /// `DedupeResult.downloadSessionAssetIDs`. The probe vouched their
    /// pixels; the session still says the files ARRIVED rather than were
    /// taken. ONE structural rule here: never a lone card. (A shared-batch
    /// floor also lived here and was removed — measured at 3 must clusters
    /// for zero junk; the removal note sits in `finishCandidate`.)
    public var downloadSessionAssetIDs: Set<String>
    /// The copy relation's two bars, MEASURED on this roll rather than typed
    /// in: how long this photographer stays on one picture, and how far apart
    /// two frames of one scene sit in this roll's embedding space. See
    /// `AssetCopies.Bars`. Computed once here for the same reason worthiness
    /// and the interest floor are — the question is asked inside per-variant
    /// selection loops.
    public var copyBars: AssetCopies.Bars
    /// THE ROLL'S OWN PLACES, clustered once. See `PlaceIdentity`: this is
    /// what lets a caption say where a post happened without a gazetteer, a
    /// geocoder or a name.
    ///
    /// It is a parameter and not merely a derivation because `M2Refresh`
    /// builds a generation context over ONE CLUSTER's assets. Rebuilt there it
    /// would elect a trip as home and caption the trip "the usual spot", so
    /// the roll-wide answer is passed in.
    public var placeIdentity: PlaceIdentity
    /// The offline gazetteer, when the host loaded one. Nil is fully
    /// functional (no names, exactly the old behaviour) — the resolver is a
    /// 12 MB mmap the caller owns, lent to generation the same way
    /// `placeIdentity` is.
    public var placeNames: PlaceNameResolver?
    /// THE FACE BAR, computed once here for the same reason worthiness and the
    /// interest floor are: `isLiveFrame` reads it once per asset, inside
    /// per-variant loops, and the bar is a percentile over every detected face
    /// in the library. Read through `faceAreaBar(context:)`, never directly —
    /// that accessor is what honours `gen.subSceneGates`.
    ///
    /// Anchored on the pinned calibration like every other library-wide
    /// percentile in this initialiser. A bar that drifted as indexing
    /// progressed would give one occasion different verdicts between streamed
    /// passes, which is the whole reason `CalibrationPopulation` exists.
    public var discoveredFaceAreaBar: Double
    /// HOW LONG A CLIP IS ON THIS ROLL — the median length of the anchor
    /// population's videos, or nil when the roll holds too few clips to have
    /// an opinion. The only distribution in this initialiser that is drawn
    /// over ONE MEDIUM, and it has to be: a still has no duration at all, and
    /// a clip's length is the one thing about it that says "a moment" rather
    /// than "a fragment" without asking the aesthetics model, which scores a
    /// clip on a single sampled frame.
    ///
    /// Read by `clipStandsAlone`. Nil means the arm is silent, which is the
    /// same posture every other discovered bar here takes below its sample
    /// floor: silence is today's behaviour, never a constant.
    public var clipMomentBar: Double?

    public init(
        assets: [AssetRecord],
        signals: [String: VisionSignals],
        referenceDate: Date = Date(),
        deviceTimeZone: TimeZone = .current,
        namedPlaces: [String: String] = [:],
        ownerNames: [String] = [],
        configuration: TuningConfiguration = .default,
        baseSeed: UInt64 = 0,
        events: [CaptureEvent] = [],
        calibration: CalibrationPopulation? = nil,
        placeIdentity: PlaceIdentity? = nil,
        downloadSessionAssetIDs: Set<String> = [],
        placeNames: PlaceNameResolver? = nil
    ) {
        self.placeNames = placeNames
        self.downloadSessionAssetIDs = downloadSessionAssetIDs
        self.assets = assets
        self.signals = signals
        self.referenceDate = referenceDate
        self.deviceTimeZone = deviceTimeZone
        self.namedPlaces = namedPlaces
        self.ownerNames = ownerNames
        self.configuration = configuration
        self.baseSeed = baseSeed
        self.events = events
        // The library-wide anchors read the pinned calibration when one is
        // set: percentiles and label rarity over the currently-scored subset
        // drift as indexing progresses, and drifting anchors give the same
        // cluster different verdicts between streamed passes (see
        // CalibrationPopulation).
        let anchorAssets = calibration?.assets ?? assets
        let anchorSignals = calibration?.signals ?? signals
        let qualityScores = anchorAssets.compactMap {
            anchorSignals[$0.stableID]?.aestheticScore
        }
        self.heroAestheticThreshold = ReplayMath.percentile(qualityScores, 0.90)
        self.libraryQualityFloor = ReplayMath.percentile(qualityScores, 0.12)
        self.largeLongSide = Int(
            ReplayMath.percentile(
                anchorAssets.map { Double(max($0.pixelWidth, $0.pixelHeight)) },
                0.90
            )
        )
        var labelCounts: [String: Int] = [:]
        for asset in anchorAssets {
            guard let signal = anchorSignals[asset.stableID] else { continue }
            for entry in signal.sceneLabels where entry.confidence >= 0.3 {
                labelCounts[entry.label, default: 0] += 1
            }
        }
        self.labelDocumentCounts = labelCounts
        self.labelPopulationTotal = anchorAssets.count
        // THE FACE BAR, at the roll's own scale — see `faceAreaBar(context:)`
        // for why a typed 1% of frame area was the wrong number and what it
        // cost. One pass over the anchor signals; twenty faces is the smallest
        // sample allowed an opinion, and below it the typed bar stands.
        var faceAreas: [Double] = []
        for asset in anchorAssets {
            guard let signal = anchorSignals[asset.stableID] else { continue }
            for rect in signal.faceRects {
                faceAreas.append(Double(rect.width) * Double(rect.height))
            }
        }
        self.discoveredFaceAreaBar = faceAreas.count >= 20
            ? min(0.01, ReplayMath.percentile(faceAreas, 0.1))
            : 0.01
        // THE ROLL'S OWN CLIP LENGTH. Twenty clips is the smallest sample
        // allowed an opinion, borrowed from the face bar directly above
        // rather than invented: below it the arm that reads this bar simply
        // does not run.
        let clipDurations = anchorAssets
            .filter { $0.mediaType == .video }
            .map(\.duration)
        self.clipMomentBar = clipDurations.count >= 20
            ? ReplayMath.percentile(clipDurations, 0.5)
            : nil
        let cameraLongSides = anchorAssets
            .filter { $0.mediaType == .photo && !$0.isScreenshot }
            .map { max($0.pixelWidth, $0.pixelHeight) }
            .sorted()
        self.typicalCameraLongSide = cameraLongSides.isEmpty
            ? 0
            : cameraLongSides[cameraLongSides.count / 2]
        // One pass for the day view. Bucketed in the asset's own zone with the
        // device as fallback — the same convention day clustering uses, so a
        // caption counting days counts the days the feed itself groups by.
        var dayCalendar = Calendar(identifier: .gregorian)
        var labelDays: [String: Set<Int>] = [:]
        var allDays: Set<Int> = []
        for asset in anchorAssets {
            dayCalendar.timeZone = ReplayMath.timeZone(
                for: asset,
                fallback: deviceTimeZone
            )
            let parts = dayCalendar.dateComponents(
                [.year, .month, .day],
                from: asset.creationDate
            )
            let day = (parts.year ?? 0) * 10_000
                + (parts.month ?? 0) * 100 + (parts.day ?? 0)
            allDays.insert(day)
            guard let signal = anchorSignals[asset.stableID] else { continue }
            for entry in signal.sceneLabels where entry.confidence >= 0.6 {
                labelDays[entry.label, default: []].insert(day)
            }
        }
        self.labelDayCounts = labelDays.mapValues(\.count)
        self.libraryDayCount = allDays.count
        // The roll's places, over the WHOLE asset list rather than the
        // calibration slice: which place is home is a question about his life
        // and not about whichever subset happens to be scored yet.
        self.placeIdentity = placeIdentity ?? PlaceIdentity.build(
            assets: assets, deviceTimeZone: deviceTimeZone
        )
        // Worthiness once per context, never per candidate — the head is a
        // 779-d logistic and the quality sites are called inside per-variant
        // loops.
        self.captionZoneTimeline = assets
            .compactMap { asset in
                ReplayMath.captionTimeZoneIdentifier(for: asset)
                    .map { (date: asset.creationDate, identifier: $0) }
            }
            .sorted { $0.date < $1.date }
        if let head = configuration.worthinessProbe {
            var scores: [String: Double] = [:]
            scores.reserveCapacity(assets.count)
            for asset in assets {
                guard let signal = signals[asset.stableID],
                      let p = head.probability(
                          embedding: signal.featureVector,
                          scalars: JunkProbe.assetScalars(asset: asset, signal: signal)
                      ) else { continue }
                scores[asset.stableID] = p
            }
            self.worthinessByID = scores
        } else {
            self.worthinessByID = [:]
        }
        // One pass, at context build, for the same reason worthiness gets one:
        // the interest floor is asked inside per-variant generation loops and
        // its junk arm is a 779-d dot product.
        var eligible: Set<String> = []
        var unsure: Set<String> = []
        let floorOff = RuleSwitches.isDisabled("assembly.interestFloor")
        eligible.reserveCapacity(assets.count)
        for asset in assets {
            guard let signal = signals[asset.stableID] else {
                if floorOff { eligible.insert(asset.stableID) }
                continue
            }
            let verdict = PostCandidateGenerator.pageAnchorVerdict(
                asset: asset, signal: signal, configuration: configuration
            )
            if verdict.unsure { unsure.insert(asset.stableID) }
            if floorOff || verdict.eligible { eligible.insert(asset.stableID) }
        }
        self.pageAnchorEligible = eligible
        self.unsureAssetIDs = RuleSwitches.isDisabled("assembly.unsureLastResort")
            ? []
            : unsure
        // Measured over the ANCHOR population for the same reason every other
        // library-wide bar is: a streamed pass must not move the bar under
        // the reader mid-index.
        self.copyBars = RuleSwitches.isDisabled("dedupe.fileCopies")
            ? AssetCopies.Bars(window: 0, look: 0)
            : AssetCopies.measure(assets: anchorAssets, signals: anchorSignals)
    }

    /// The nearest zone witness in capture time, or nil when none sits
    /// within the window. A day: the closest witness always wins, so a home
    /// frame with geotagged home frames nearby never borrows a trip's zone,
    /// and the measured failure this exists for (a no-GPS studio portrait
    /// whose nearest witness was 17.6 h away in the trip's zone, printed a
    /// UTC "friday July 18" over a locally-Thursday photo) sits inside it.
    func nearestCaptionZoneIdentifier(
        to date: Date,
        within window: TimeInterval = 24 * 3600
    ) -> String? {
        guard !captionZoneTimeline.isEmpty else { return nil }
        var low = 0
        var high = captionZoneTimeline.count
        while low < high {
            let mid = (low + high) / 2
            if captionZoneTimeline[mid].date < date { low = mid + 1 } else { high = mid }
        }
        var best: (gap: TimeInterval, identifier: String)?
        for index in [low - 1, low] where captionZoneTimeline.indices.contains(index) {
            let entry = captionZoneTimeline[index]
            let gap = abs(entry.date.timeIntervalSince(date))
            if gap <= window, gap < (best?.gap ?? .infinity) {
                best = (gap, entry.identifier)
            }
        }
        return best?.identifier
    }

    /// The frame's post-worthiness under the learned head, falling back to
    /// the aesthetic score when the head is absent or cannot score the
    /// frame. Callers treat this as THE quality signal; which model answers
    /// is this one place's concern.
    public func frameWorth(_ assetID: String) -> Double {
        if let score = worthinessByID[assetID] { return score }
        return signals[assetID]?.aestheticScore ?? 0.5
    }

    public var hasWorthinessHead: Bool { !worthinessByID.isEmpty }

    /// What `PostAnchor` needs to know about this roll: how many days it
    /// covers, how many of them each scene label appears on, and where this
    /// roll's own top aesthetic quantile sits. Every one of those is already
    /// measured here for other reasons, which is the point — the anchor bar is
    /// derived from the roll, never typed in.
    public var anchorRollContext: PostAnchor.RollContext {
        PostAnchor.RollContext(
            libraryDayCount: libraryDayCount,
            labelDayCounts: labelDayCounts,
            // The hero bar, reused deliberately: "beautiful enough to be the
            // whole page in THIS library" is the same question, and a second
            // percentile would be a second answer to it.
            aestheticTopQuantile: heroAestheticThreshold
        )
    }

    /// Fewest long-edge pixels a frame needs to be allowed a full-bleed card
    /// of its own, in THIS library. `0` when the rule is disabled.
    ///
    /// Two facts, and they are facts about different things. A phone screen
    /// wants `lonePostMinimumLongSide` and wants the same number in every
    /// library there is. Whether this library CONTAINS pictures that big is
    /// `lonePostLongSideLibraryFraction × largeLongSide`, and the answer is
    /// different for a 2013 roll, a scanned family album, and a corpus of
    /// 500-pixel stills. Taking the SMALLER lets the second fact relax the
    /// first and never tighten it, so a library of small photographs keeps
    /// its hero posts while a library that does hold full-size photographs
    /// still refuses the thumbnails sitting among them. The terminal floor is
    /// absolute under both: below `hardMinimumLongSide` a file is a thumbnail
    /// no matter what its neighbours look like.
    public var lonePostLongSideBar: Int {
        let absolute = configuration.lonePostMinimumLongSide
        guard absolute > 0 else { return 0 }
        let fraction = configuration.lonePostLongSideLibraryFraction
        guard fraction > 0, largeLongSide > 0 else { return absolute }
        let relative = Int((Double(largeLongSide) * fraction).rounded())
        return max(configuration.hardMinimumLongSide, min(absolute, relative))
    }
}

public enum PostCandidateGenerator {

    /// A BAG MUST HOLD ONE THING YOU COULD NAME ALOUD, or it does not ship.
    ///
    /// OFF BY DEFAULT, deliberately, and this is the whole reason: refusing a
    /// bag frees its frames but does not place them, and until the
    /// coverage-guaranteed vehicle for refused-aggregate members exists the
    /// refusal is a coverage loss wearing a taste argument. Turn it on with
    /// `REPLAY_BAG_ANCHOR=1`; `REPLAY_DISABLE=generation.bagAnchor` wins over
    /// that, so a sweep can hold it off without unsetting anything.
    ///
    /// Read once: this is asked inside the per-day and per-month builder
    /// loops, and `ProcessInfo.environment` bridges the whole environ block
    /// on every access.
    nonisolated(unsafe) static let bagAnchorEnabled =
        ProcessInfo.processInfo.environment["REPLAY_BAG_ANCHOR"] != nil
            && !RuleSwitches.isDisabled("generation.bagAnchor")

    /// Would this bag ship with nothing in it a person could name?
    ///
    /// Measured on the reference feed: BAG-class posts are 3 of the first 14
    /// slots and 9 of the last 15 — the tail of the feed IS bags — and they
    /// are what carries the residual junk the eye keeps finding (a
    /// car-dealership lot, a van and a pot noodle, "june, loosely"). The bag
    /// SHAPE is not the defect; a bag with nothing in it is.
    static func bagWithoutAnchor(
        _ assets: [AssetRecord],
        context: PostGenerationContext
    ) -> Bool {
        guard bagAnchorEnabled else { return false }
        return !PostAnchor.hasNameableAnchor(
            assets: assets,
            signals: context.signals,
            pageAnchorEligible: context.pageAnchorEligible,
            context: context.anchorRollContext,
            ownerNames: context.ownerNames
        )
    }

    /// THE SCHNITZEL CLASS (wave G, G9) — utility junk, DISCOVERED, with no
    /// brand list and no new vocabulary.
    ///
    /// The case: `A209ACF8…` — a plate of schnitzel, zero faces, aesthetic
    /// **0.696**, Vision's own `isUtility` flag **FALSE** — shipped inside
    /// "Reykjavík, briefly". Aesthetics cannot see junk (held-out AUC 0.444,
    /// below chance) and `isUtility` is a document detector wearing a general
    /// name, so neither of them was ever going to catch it.
    ///
    /// What is true of it structurally is that NOBODY IS IN IT and the
    /// vocabulary Vision reached for is the one already curated as
    /// utility/domestic documentation — `tableware`, `food`. So:
    ///
    /// 1. **Life spares.** One face at the roll's own discovered face bar and
    ///    the frame is a memory, whatever is on the table. A restaurant
    ///    dinner WITH PEOPLE ships.
    /// 2. **Mercy stands.** A favourite is the owner speaking, and he outranks
    ///    every detector in this file.
    /// 3. **The frame's OWN top labels decide, not its first one.** Vision
    ///    emits the schnitzel as three labels tied at 0.273 — `utensil`,
    ///    `tableware`, `plate` — and reading only `sceneLabels.first` makes
    ///    the verdict depend on which of three equal numbers sorted first.
    ///    The top set is therefore the frames's own MAJORITY OF LABEL MASS:
    ///    take labels in descending confidence until half the frame's total
    ///    confidence is covered. That is a median construction over the
    ///    frame's own distribution — no threshold, no tuning room.
    /// 4. **The curated classes convict**, unchanged and unextended:
    ///    `EventWorthiness.utilitySubjects`, `.domesticSubjects`, and
    ///    `isDocumentationScene(strict:)`.
    ///
    /// THE BLAST RADIUS IS DELIBERATELY SMALL. This is NOT a junk wall: it
    /// runs at three sites only — bag admission (G8), the scrap rescue (G4)
    /// and the day-pool join (G0) — the three places where a frame gets into
    /// the feed because nothing else claimed it. A frame that a real cluster
    /// tells is judged by the wall and the probe as before. `domesticSubjects`
    /// keeps its own warning ("never used for asset-level discards") exactly
    /// because of that line: a plate inside a dinner party is texture and
    /// still ships; a plate that IS the post does not.
    ///
    /// THE PROBE IS STILL PRIMARY. `JunkProbe` (held-out AUC 0.954) runs ahead
    /// of every one of these sites already — the leftover sweep admits only
    /// `p < 0.5`, the pool veto reads the pool mean — and it declined to
    /// convict this frame. This arm is the corroborating second one, for the
    /// class the probe's features cannot see. Ablate with
    /// `wall.utilityJunkClass`.
    static func isUtilityJunk(
        _ asset: AssetRecord,
        context: PostGenerationContext
    ) -> Bool {
        guard !RuleSwitches.isDisabled("wall.utilityJunkClass") else { return false }
        guard !asset.isFavorite else { return false }
        guard let signal = context.signals[asset.stableID] else { return false }
        let bar = faceAreaBar(context: context)
        guard !signal.faceRects.contains(where: { $0.width * $0.height >= bar })
        else { return false }
        if EventWorthiness.isDocumentationScene(signal, strict: true) { return true }
        return EventWorthiness.topLabelMassIsUtility(signal)
    }

    /// DOES A GROUP CARRY LIFE — anyone at all, at the roll's own face scale?
    ///
    /// The bar is `faceAreaBar`, the same discovered tenth percentile every
    /// other cast question in this file uses, so a roll shot at distance and a
    /// roll shot in close-up answer with the same code.
    static func carriesLife(
        _ assets: [AssetRecord],
        context: PostGenerationContext
    ) -> Bool {
        let bar = faceAreaBar(context: context)
        return assets.contains { asset in
            guard let signal = context.signals[asset.stableID] else { return false }
            return signal.faceRects.contains { $0.width * $0.height >= bar }
        }
    }

    /// THE STRAY-HERO BAR (wave G, G4).
    ///
    /// "The story gates refuse, mint a hero anyway" was the rescue that kept a
    /// day's one unrelated moment from being deleted, and it is right to
    /// exist. But it had no bar of its own: whatever the day's leftovers held,
    /// the best of them became a post. On his live queue that is where a
    /// quarter of the residue singles came from.
    ///
    /// So the rescue now costs something. A rescued hero must carry LIFE
    /// (someone is in it) or be NAMEABLE (the anchor test the bags already
    /// use), and it must clear the junk verdict. A frame that is nobody,
    /// nowhere and utility is not a memory the feed owes anyone. Ablate with
    /// `gen.scrapsNeverLead`.
    static func strayHeroEarnsIt(
        _ assets: [AssetRecord],
        context: PostGenerationContext
    ) -> Bool {
        guard !RuleSwitches.isDisabled("gen.scrapsNeverLead") else { return true }
        guard carriesLife(assets, context: context)
                || !bagWithoutAnchor(assets, context: context)
        else { return false }
        return assets.contains { !isUtilityJunk($0, context: context) }
    }

    /// The local calendar day a frame belongs to, in the roll's own zones.
    /// Four copies of this sentence lived in this file; the pool law needs a
    /// fifth, so it gets the one.
    static func localDayKey(
        _ asset: AssetRecord,
        context: PostGenerationContext
    ) -> String {
        let zone = ReplayMath.timeZone(for: asset, fallback: context.deviceTimeZone)
        let parts = ReplayMath.localComponents(
            asset.creationDate, timeZone: zone, components: [.year, .month, .day]
        )
        return String(
            format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0
        )
    }

    /// WOULD THIS FRAME BE ADMITTED TO A STORY? The pool law's admission, and
    /// deliberately the SAME one the leftover sweep already applies, so a
    /// frame cannot enter a telling through the pool that the sweep would have
    /// refused a bag.
    ///
    /// Signal-less fails CLOSED (the `fillLeftoverFrames` leak shipped because
    /// one path failed open); a missing PROBE fails open, which is the
    /// deliberate no-probe degradation path; and the utility class refuses
    /// outright — "a utility frame never rides a story either" (G9).
    static func poolAdmits(
        _ asset: AssetRecord,
        context: PostGenerationContext
    ) -> Bool {
        guard let signal = context.signals[asset.stableID] else { return false }
        guard !isUtilityJunk(asset, context: context) else { return false }
        guard let probe = context.configuration.junkProbe,
              let p = probe.probability(
                  embedding: signal.featureVector,
                  scalars: JunkProbe.assetScalars(asset: asset, signal: signal)
              )
        else { return true }
        return p < 0.5
    }

    /// G0 — THE DAY POOLS ITS FRAMES. The leftover law, and the single biggest
    /// thing wrong with the feed he scrolled on 0821.
    ///
    /// THE DEFECT, measured on his live queue. The concert of 2025-07-09 was
    /// ONE night of 33 shipped frames and it shipped TWICE: post 91, "somebody
    /// counted to three" (n=14), was the outing's own telling, and post 11,
    /// "Levi's Stadium day" (n=19, eleven of them clips), was the DAY-FOOTNOTES
    /// BAG wearing the night's leftovers. The two interleave in time. Thirteen
    /// of 103 posts were bags like it, including three of the four largest.
    /// The mechanism is not subtle: whatever the lenses did not claim became a
    /// second post about the same day, so the richer the night, the more of it
    /// was told twice.
    ///
    /// THE LAW. A day's loose frames — the ones no cluster claimed at all —
    /// join the DRAW POOL of the telling that day already has, before the draw
    /// happens. The telling then takes the best of the whole day, the cut is
    /// the cut, and what the cut leaves behind stays in the library instead of
    /// becoming a sibling post. Nothing good is wasted, because the good
    /// leftovers now compete in the real draw rather than in a bag nobody
    /// would have made by hand.
    ///
    /// WHICH TELLING TAKES THEM: the nearest one on the clock. A day with two
    /// outings has two hosts, and a frame belongs to whichever the shutter puts
    /// it next to — no place lookup, no semantics, and deterministic. Ties go
    /// to the earlier cluster id.
    ///
    /// WHAT IT WILL NOT TOUCH. A frame claimed by any cohesive cluster
    /// anywhere, told or waiting, is not loose: `claimedElsewhere` carries the
    /// clusters the compute ceiling deferred, so a deferral is never spent as
    /// somebody else's pool frame. And admission is the sweep's own
    /// (`poolAdmits`), so this widens what a telling may DRAW and never what
    /// the walls allow.
    ///
    /// Ablate with `gen.dayPoolsItsFrames`.
    static func poolLooseDayFrames(
        _ clusters: [ClusterCandidate],
        claimedElsewhere: Set<String>,
        context: PostGenerationContext
    ) -> [ClusterCandidate] {
        guard !RuleSwitches.isDisabled("gen.dayPoolsItsFrames") else { return clusters }
        var claimed = claimedElsewhere
        for cluster in clusters { claimed.formUnion(cluster.assetIDs) }
        let assetsByID = Dictionary(
            context.assets.map { ($0.stableID, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        // The hosts, by day: every cluster that already holds a frame of that
        // day, with the times it holds so the nearest-host question is one
        // pass over sorted numbers rather than a search.
        var hostsByDay: [String: [(index: Int, times: [TimeInterval])]] = [:]
        for (index, cluster) in clusters.enumerated() {
            var timesByDay: [String: [TimeInterval]] = [:]
            for id in cluster.assetIDs {
                guard let asset = assetsByID[id] else { continue }
                timesByDay[localDayKey(asset, context: context), default: []]
                    .append(asset.creationDate.timeIntervalSince1970)
            }
            for (day, times) in timesByDay {
                hostsByDay[day, default: []].append((index, times.sorted()))
            }
        }
        var joined: [Int: [String]] = [:]
        var pooled = 0
        for asset in context.assets.sorted(by: {
            $0.creationDate == $1.creationDate
                ? $0.stableID < $1.stableID
                : $0.creationDate < $1.creationDate
        }) {
            guard !claimed.contains(asset.stableID) else { continue }
            let day = localDayKey(asset, context: context)
            guard let hosts = hostsByDay[day], !hosts.isEmpty else { continue }
            guard poolAdmits(asset, context: context) else { continue }
            let when = asset.creationDate.timeIntervalSince1970
            var best: (index: Int, distance: TimeInterval)?
            for host in hosts {
                let nearest = host.times
                    .map { abs($0 - when) }
                    .min() ?? .infinity
                if best == nil || nearest < best!.distance
                    || (nearest == best!.distance
                        && clusters[host.index].id < clusters[best!.index].id) {
                    best = (host.index, nearest)
                }
            }
            guard let target = best?.index else { continue }
            joined[target, default: []].append(asset.stableID)
            pooled += 1
        }
        guard pooled > 0 else { return clusters }
        var out = clusters
        for (index, ids) in joined {
            let already = Set(out[index].assetIDs)
            out[index].assetIDs = (
                out[index].assetIDs + ids.filter { !already.contains($0) }
            ).sorted {
                let left = assetsByID[$0]?.creationDate ?? .distantPast
                let right = assetsByID[$1]?.creationDate ?? .distantPast
                return left == right ? $0 < $1 : left < right
            }
        }
        PostGenerationTrace.log(
            "pool", "dayPool: \(pooled) loose frames joined "
                + "\(joined.count) tellings"
        )
        return out
    }

    /// Which days already have a STORY TELLING among the candidates minted so
    /// far — the question G0's bag ban and G8's bar both turn on.
    ///
    /// A telling is a story SHAPE (never a lone hero, which is the thing a bag
    /// is supposed to rescue) drawn from a cluster that is not itself an
    /// aggregate. A bag counting another bag as a telling would let the first
    /// bag of a day silence the second and call that a law.
    static func daysAlreadyTold(
        _ candidates: [PostCandidate],
        context: PostGenerationContext
    ) -> Set<String> {
        let assetsByID = Dictionary(
            context.assets.map { ($0.stableID, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        var told: Set<String> = []
        for candidate in candidates {
            guard candidate.archetype != .heroShot,
                  candidate.orderedAssetIDs.count >= smallestStory,
                  !isAggregateCluster(candidate.clusterID) else { continue }
            for id in candidate.orderedAssetIDs {
                guard let asset = assetsByID[id] else { continue }
                told.insert(localDayKey(asset, context: context))
            }
        }
        return told
    }

    /// G8 — THE FOOTNOTES BAR, WAY UP.
    ///
    /// Thirteen of the 103 posts on his live queue were footnote or residue
    /// bags — three of the four largest posts in the feed among them — and the
    /// schnitzel shipped inside one. A bag is the shape with the weakest claim
    /// in the whole pipeline: nobody grouped it, no lens found it, it is the
    /// remainder after everything that could be told was told. So it now pays
    /// for its slot.
    ///
    /// Returns the frames a bag may be built from, or EMPTY when the bag may
    /// not ship at all:
    ///
    /// * every frame clears the utility class (G9) — a bag is exactly where a
    ///   plate of schnitzel gets in, and there is nothing else in the post to
    ///   make it texture;
    /// * at least one frame carries LIFE, because a bag of nobody-anywhere is
    ///   a contact sheet;
    /// * three frames survive, the same floor every story shape now keeps;
    /// * and the draw is modest — no bag is one of the biggest posts in the
    ///   feed. `bagDrawCeiling` is the reader's side of it.
    ///
    /// The day-has-no-telling condition is G0's and is checked by the caller,
    /// because it is a fact about the FEED rather than about these frames.
    /// Ablate with `gen.dayPoolsItsFrames`.
    /// Which bag is being judged. A DAY's footnotes are a post about a day the
    /// feed is otherwise silent about, and they get the full bar. A ROLLUP —
    /// the month of strays, the quarter of residue — is a different promise:
    /// it is the "March, loose ends" grid people make by hand, and its whole
    /// reason for existing is that eleven months on the real roll held exactly
    /// ONE stray and threw it away. Holding a rollup to the day bar deletes
    /// days: measured on `library-bloom`, the floor arm alone refused
    /// seventy-four bags and cost 46 days of coverage, against 11 for the life
    /// arm. So a rollup keeps its own floors and pays the junk bar only —
    /// which is the arm that was actually letting the schnitzel in.
    enum BagSite { case day, rollup }

    static func bagAdmits(
        _ ordered: [AssetRecord],
        site: BagSite = .day,
        context: PostGenerationContext
    ) -> [AssetRecord] {
        guard !RuleSwitches.isDisabled("gen.dayPoolsItsFrames") else { return ordered }
        // A BAG IS THE LOOSE ENDS OF YOUR OWN LIFE (H6).
        //
        // His "August to September 2025" residue holds two frames: a photo of
        // his own shoes, and a 1818x1228 group picture with ten faces in it
        // that HIS CAMERA NEVER TOOK — a reader opened that file, looked for a
        // lens header and found none. It is somebody else's photograph, and it
        // was carrying the bag: it is the frame with the people in it, so it
        // is the frame any life clause would have been satisfied by.
        //
        // A picture he was sent is not a loose end of his August. It is not
        // condemned here — it keeps every other road into the feed, where the
        // acquisition arms can judge it on its own — it just stops being what
        // a bag is made of. `headerProvenAbsent` is an ANSWER and not a guess
        // (a header nobody has read says nothing, and this project has paid
        // for confusing the two), a Live Photo or a camera header rebuts it
        // outright, and a favourite is the owner overruling the whole
        // question. Ablate with `gen.bagsAreYourOwnFilm`.
        let ordered = RuleSwitches.isDisabled("gen.bagsAreYourOwnFilm")
            ? ordered
            : ordered.filter { asset in
                asset.isFavorite
                    || asset.provenance.attestsCapture
                    || !asset.provenance.headerProvenAbsent
            }
        let kept = ordered.filter { !isUtilityJunk($0, context: context) }
        guard !kept.isEmpty else {
            bagBarTrace("utility", ordered.count, kept.count)
            return []
        }
        if site == .day {
            guard kept.count >= smallestStory else {
                bagBarTrace("floor", ordered.count, kept.count)
                return []
            }
            guard carriesLife(kept, context: context) else {
                bagBarTrace("life", ordered.count, kept.count)
                return []
            }
        }
        // The draw ceiling is the DAY bag's. The rollups — "March, loose ends"
        // and the quarter of residue — are grids of strays by construction and
        // the defect G8 names is not there: the nineteen-frame monster that
        // opened his July was `day:2025-07-09:footnotes`. Capping a rollup as
        // well was measured on the commuter-year corpus, where a year of
        // single-frame days has nowhere else to live: it took the feed from
        // 49 posts to 30.
        guard site == .day, kept.count > bagDrawCeiling else { return kept }
        let best = Set(
            kept.sorted(by: qualityOrder(context: context))
                .prefix(bagDrawCeiling)
                .map(\.stableID)
        )
        return kept.filter { best.contains($0.stableID) }
    }

    /// Which arm of the G8 bar refused, under `REPLAY_TRACE_FOOTNOTES`. A bar
    /// that refuses without saying which clause did it is a bar nobody can
    /// re-price, and this one refuses a lot.
    private static func bagBarTrace(_ arm: String, _ before: Int, _ after: Int) {
        guard ProcessInfo.processInfo.environment["REPLAY_TRACE_FOOTNOTES"] != nil
        else { return }
        print("FOOTNOTE bagBar: REFUSED-\(arm) frames=\(before) afterUtility=\(after)")
    }

    /// A BAG IS NEVER ONE OF THE BIGGEST POSTS IN THE FEED. Twice the story
    /// floor: enough to be a page with something to scroll, far short of the
    /// nineteen-frame residue bag that opened his July.
    static var bagDrawCeiling: Int { 2 * storyPairFloor }

    /// Is this cluster id one of the six aggregate builders' — a bag of
    /// unrelated moments rather than the telling of an occasion?
    static func isAggregateCluster(_ id: String) -> Bool {
        id.hasPrefix("month:") || id.hasPrefix("quarter:")
            || id.hasPrefix("subject:") || id.contains(":footnotes")
            || id.contains(":residue") || id.contains(":uncovered")
            || id.contains(":merged")
    }

    public static func generate(
        clusters: [ClusterCandidate],
        context: PostGenerationContext
    ) -> [PostCandidate] {
        // A day inside a trip is the trip's day. Day and outing clusters
        // whose material a trip already carries would only re-tell the same
        // frames under a second name — the ranker then arbitrates by score,
        // the day's tighter confidence wins, and the trip storyline dies
        // holding nothing (a real Lisbon trip shipped zero trip posts while
        // its best day shipped as an anonymous "one Sunday in March"). The
        // trip tells those days as sibling chapters instead.
        // …but only the days the trip can actually tell. Trip chapters draw
        // from worthy events; a theme-park day whose events score low on
        // worthiness would be absorbed and then never re-told — the material
        // reached zero candidates. Absorption therefore requires the trip's
        // worthy-event assets to cover the day, not merely its span.
        let worthyEventAssets = Set(
            context.events
                .filter {
                    $0.worthiness >= context.configuration.minimumPostWorthiness
                }
                .flatMap(\.assetIDs)
        )
        let tripAssetSets = clusters
            .filter { $0.lens == .trip }
            .map { Set($0.assetIDs).intersection(worthyEventAssets) }
        let filtered = clusters.filter { cluster in
            guard cluster.lens == .day || cluster.lens == .outing
                    || cluster.lens == .burstStory,
                  !cluster.assetIDs.isEmpty else { return true }
            let assets = Set(cluster.assetIDs)
            return !tripAssetSets.contains { trip in
                assets.intersection(trip).count * 10 >= assets.count * 7
            }
        }
        return filtered
            .flatMap { generate(cluster: $0, context: context) }
            .sorted { $0.id < $1.id }
    }

    /// Overgenerates every eligible archetype with two or three seeded variants.
    /// Archetype-specific cohesion gates stay separate: dumps remain loose while
    /// montages and trip recaps reject noisy pools.
    public static func generate(
        cluster: ClusterCandidate,
        context: PostGenerationContext
    ) -> [PostCandidate] {
        generateInternal(
            cluster: cluster,
            requestedArchetype: nil,
            context: context
        )
    }

    /// Refresh can request only the currently rendered archetype, avoiding all
    /// unrelated selection work on a large cluster.
    public static func generate(
        cluster: ClusterCandidate,
        archetype: PostArchetype,
        context: PostGenerationContext
    ) -> [PostCandidate] {
        generateInternal(
            cluster: cluster,
            requestedArchetype: archetype,
            context: context
        )
    }

    /// Drops single-frame heroes whose occasion already has a real story to
    /// tell. Only one post may use an asset, and heroes are the best frame of
    /// the day by construction — so a hero that ships first takes the exact
    /// frame every montage of that occasion was built around, and the story
    /// dies with it. Measured on the real roll: a ten-frame rooftop shoot and
    /// a stadium afternoon each delivered one frame for that reason. An
    /// occasion with no multi-frame candidate keeps its hero.
    public static func suppressRedundantHeroes(
        _ candidates: [PostCandidate],
        configuration: TuningConfiguration
    ) -> [PostCandidate] {
        // DELIVERY, not claim. A leftover frame's hero is redundant when the
        // moment it was SHOT AT already has a story — whether or not the bag
        // that carries it claims to be about that moment. Reading the claim
        // here (which is `nil` for every bag) stopped suppressing bag heroes
        // and put 248 extra single-frame candidates into the ranked pool;
        // measured, it cost three must clusters. See `deliveredEventIDs`.
        let storyFloor = max(2, configuration.heroSuppressionStoryFrames)
        var storyEvents: Set<String> = []
        for candidate in candidates
        where candidate.archetype != .heroShot
            && candidate.orderedAssetIDs.count >= storyFloor {
            storyEvents.formUnion(candidate.deliveredEventIDs)
        }
        guard !storyEvents.isEmpty else { return candidates }
        return candidates.filter { candidate in
            guard candidate.archetype == .heroShot else { return true }
            let events = candidate.deliveredEventIDs
            guard !events.isEmpty else { return true }
            return !events.allSatisfy { storyEvents.contains($0) }
        }
    }

    /// A CLUSTER TELLS AS CHAPTERS OR AS A WHOLE, NEVER BOTH. The chapter
    /// branch already refuses the ride-along whole-cluster cut unless a
    /// chapter overflows a page's worth — but re-request paths (a shrunken
    /// story asking for a specific archetype, refresh variants) mint plain
    /// same-cluster tellings that bypass that refusal, and the occasion
    /// wall's sibling lane then cannot arbitrate: the Levi's Stadium event
    /// shipped its whole-cluster montage AND five chapters. The suppression
    /// runs where `suppressRedundantHeroes` runs, over the full candidate
    /// set, so no minting path escapes it. Heroes keep their taster lane.
    public static func suppressChapterShadows(
        _ candidates: [PostCandidate],
        configuration: TuningConfiguration
    ) -> [PostCandidate] {
        guard !RuleSwitches.isDisabled("gen.chaptersOwnTheirCluster")
        else { return candidates }
        var chapteredParents: Set<String> = []
        var overflowedParents: Set<String> = []
        for candidate in candidates {
            // The parsed id, not a fourth hand-rolled split on the marker —
            // see `CandidateProvenance`. A candidate with no chapter mark has
            // no parent to shadow.
            let parts = candidate.provenanceParts
            guard parts.isChapterTelling else { continue }
            let parent = parts.occasionKey
            chapteredParents.insert(parent)
            if candidate.orderedAssetIDs.count > configuration.montageMaximumFrames {
                overflowedParents.insert(parent)
            }
        }
        let shadowed = chapteredParents.subtracting(overflowedParents)
        guard !shadowed.isEmpty else { return candidates }
        return candidates.filter { candidate in
            guard candidate.archetype != .heroShot else { return true }
            return !shadowed.contains(candidate.clusterID)
        }
    }

    /// Which of a library's learned moments still hold a frame nobody has
    /// looked at.
    ///
    /// The moment is the same unit the scoring plan spends its budget in —
    /// `VisionPromisePrioritizer.learnedMomentGap`, the roll's own rhythm — so
    /// "this moment is not finished yet" means the same thing to the stage that
    /// decides what to score next and to the stages that decide what may be
    /// published. Two definitions of a moment would drift, and the drift would
    /// be invisible: a post would be held against a boundary the plan does not
    /// believe in, or shipped past one it does.
    ///
    /// The population is the caller's, and both callers hand it the dedupe
    /// survivors: the question is "is a frame that could still join this post
    /// unjudged", and a frame the walls already condemned can join nothing.
    /// The gap statistic is learned over that same population, so the two
    /// callers cut moments in identical places.
    ///
    /// Indices run oldest-first, which is the release order the callers use.
    public struct MomentJudgement: Sendable {
        /// Moment each asset belongs to, 0 being the oldest.
        public var momentIndexByAssetID: [String: Int]
        /// Moments carrying at least one frame with no signal yet.
        public var awaitingIndices: Set<Int>

        public init(
            momentIndexByAssetID: [String: Int] = [:],
            awaitingIndices: Set<Int> = []
        ) {
            self.momentIndexByAssetID = momentIndexByAssetID
            self.awaitingIndices = awaitingIndices
        }

        /// True when this asset's moment still has an unjudged frame in it. An
        /// asset the judgement never saw is not awaiting anything — it is not
        /// part of the library this was built over.
        public func isAwaiting(_ assetID: String) -> Bool {
            guard let index = momentIndexByAssetID[assetID] else { return false }
            return awaitingIndices.contains(index)
        }

        public var isEmpty: Bool { awaitingIndices.isEmpty }
    }

    /// Groups a library into learned moments and names the unfinished ones.
    ///
    /// On a settled library `judgedAssetIDs` covers everything, `awaitingIndices`
    /// is empty, and every caller short-circuits — the set being empty is what
    /// makes this rule cost nothing once the roll is known.
    public static func momentsAwaitingJudgement(
        assets: [AssetRecord],
        judgedAssetIDs: Set<String>,
        configuration: TuningConfiguration
    ) -> MomentJudgement {
        let gap = VisionPromisePrioritizer.learnedMomentGap(
            assets: assets, configuration: configuration
        )
        let ordered = assets.sorted {
            if $0.creationDate != $1.creationDate {
                return $0.creationDate < $1.creationDate
            }
            return $0.stableID < $1.stableID
        }
        var indexByID: [String: Int] = [:]
        indexByID.reserveCapacity(ordered.count)
        var awaiting: Set<Int> = []
        var moment = 0
        var previous: Date?
        for asset in ordered {
            if let previous,
               asset.creationDate.timeIntervalSince(previous) > gap {
                moment += 1
            }
            indexByID[asset.stableID] = moment
            if !judgedAssetIDs.contains(asset.stableID) { awaiting.insert(moment) }
            previous = asset.creationDate
        }
        return MomentJudgement(
            momentIndexByAssetID: indexByID, awaitingIndices: awaiting
        )
    }

    /// A single frame out of a moment whose siblings are merely unscored is not
    /// a post, it is a post's first frame arriving early. It waits.
    ///
    /// The lone-card arm already waits (`gen.loneCardAwaitsVision`), but the
    /// hero and leftover arms mint one-frame candidates from a POOL rather than
    /// from an uncovered day, so they never met that rule — and the readiness
    /// wall lets a one-asset cluster through trivially, because a cluster with
    /// no unscored members is short of nothing. Measured on the owner's roll,
    /// mid-pass: a Keflavik morning with one frame scored and eight pending
    /// shipped as a single card, and so did Meta and Stanford.
    ///
    /// What makes it permanent rather than a cosmetic wobble is the lock. Once
    /// a single is revealed and READ it may not move, and the grouped telling
    /// that arrives twenty minutes later is refused as already-told — the heal
    /// can never reach a read post. So the single must not ship in the first
    /// place; there is no later correction available.
    ///
    /// Held, not deleted: on the next pass the siblings carry signals, the
    /// moment is finished, and the same material is offered as the story it is.
    /// Measured by ablation on his 15,445-asset snapshot at three coverage cuts
    /// of the scoring plan — 10%, 30%, 60% — and on the snapshot as pulled
    /// (18%): singles fall 15.5%→10.5%, 27.0%→11.5%, 28.2%→13.9% and
    /// 31.3%→15.4% of the feed, while the FRAMES shipped barely move (484→482
    /// on the pulled snapshot). The material is not lost, it is re-spent on
    /// tellings that hold more than one photograph.
    ///
    /// FEED-EMPTY PROTECTION. Holding everything would be its own defect, so if
    /// the assembly falls under `streamingRevealMinimumPosts` worth of
    /// candidates the strongest held candidates are released, oldest moment
    /// first and one per moment before any moment gets a second — releasing two
    /// singles out of one unfinished morning is the exact outcome this rule
    /// exists to prevent. The count is candidates, not posts, which is a
    /// NECESSARY condition for a reveal and not a sufficient one: the ranker
    /// may still assemble fewer than the reveal needs and the feed then waits
    /// longer. That is the intended bias — a premature single is worse than a
    /// shorter feed.
    public static func holdHeroesAwaitingSiblings(
        _ candidates: [PostCandidate],
        context: PostGenerationContext,
        visionScoringComplete: Bool
    ) -> [PostCandidate] {
        guard !visionScoringComplete,
              !RuleSwitches.isDisabled("gen.heroAwaitsSiblings"),
              !candidates.isEmpty
        else { return candidates }
        let judgement = momentsAwaitingJudgement(
            assets: context.assets,
            judgedAssetIDs: Set(context.signals.keys),
            configuration: context.configuration
        )
        guard !judgement.isEmpty else { return candidates }
        var kept: [PostCandidate] = []
        var held: [PostCandidate] = []
        for candidate in candidates {
            // The single-frame paths only. A multi-frame candidate is already
            // governed by the streaming readiness fraction, which asks the
            // same question of a cluster's own membership; asking it again
            // here of the moment would hold most of a mid-pass feed for one
            // unscored frame at the edge of an afternoon.
            let single = candidate.orderedAssetIDs.count == 1
                || candidate.archetype == .heroShot
            if single, !candidate.orderedAssetIDs.isEmpty,
               candidate.orderedAssetIDs.allSatisfy({ judgement.isAwaiting($0) }) {
                held.append(candidate)
            } else {
                kept.append(candidate)
            }
        }
        guard !held.isEmpty else { return candidates }
        let floor = max(0, context.configuration.streamingRevealMinimumPosts)
        guard kept.count < floor else { return kept }
        // Oldest moment first, strongest within a moment, one per moment per
        // round. Deterministic to the last tie-break: two runs of one library
        // must release the same cards.
        func momentIndex(_ candidate: PostCandidate) -> Int {
            candidate.orderedAssetIDs
                .compactMap { judgement.momentIndexByAssetID[$0] }
                .min() ?? Int.max
        }
        var byMoment: [Int: [PostCandidate]] = [:]
        for candidate in held { byMoment[momentIndex(candidate), default: []].append(candidate) }
        for (index, group) in byMoment {
            byMoment[index] = group.sorted {
                if $0.cohesionScore != $1.cohesionScore {
                    return $0.cohesionScore > $1.cohesionScore
                }
                if $0.orderedAssetIDs.count != $1.orderedAssetIDs.count {
                    return $0.orderedAssetIDs.count > $1.orderedAssetIDs.count
                }
                return $0.id < $1.id
            }
        }
        let moments = byMoment.keys.sorted()
        var round = 0
        var released: [PostCandidate] = []
        while kept.count + released.count < floor {
            var addedThisRound = false
            for index in moments where round < (byMoment[index]?.count ?? 0) {
                released.append(byMoment[index]![round])
                addedThisRound = true
                if kept.count + released.count >= floor { break }
            }
            if !addedThisRound { break }
            round += 1
        }
        // The generation order is an input to everything downstream that
        // tie-breaks; a released candidate goes back where it was, not on the
        // end.
        let releasedIDs = Set(released.map(\.id))
        let keptIDs = Set(kept.map(\.id))
        return candidates.filter { releasedIDs.contains($0.id) || keptIDs.contains($0.id) }
    }

    /// Days that produced material but no candidate get one built for them.
    /// Lenses are shape-seekers — an outing needs six frames, a day needs
    /// four, a burst needs a burst — and a real afternoon that left three
    /// photographs matches none of those shapes, so it vanished. Measured on
    /// a real roll: a darts night, a golf range, friends on a bench, a
    /// raccoon up a tree, all with nothing in the feed. This is the floor
    /// under recall: if the day held something worth seeing, something is
    /// offered, and the ranker decides whether it earns a slot.
    ///
    /// `deferredAssetIDs` are the frames of cohesive clusters that the
    /// generation compute ceiling held back this pass
    /// (`ReplayPipeline.deferredGenerationAssetIDs`). Their days are NOT
    /// uncovered — they are waiting, and the priority order rotates so they
    /// are told properly on a later pass. Minting a lone stand-in for them is
    /// how a grouped afternoon became a standalone post on the owner's roll:
    /// the lone card banks the day in the telling history, and the real
    /// cluster then sorts told-last forever after.
    /// `visionScoringComplete` is false while a pass is still scoring. A day
    /// that still has unjudged frames is in exactly the position
    /// `deferredAssetIDs` describes — waiting, not uncovered — and the lone
    /// arm must leave it alone for the same reason: the stand-in banks the day
    /// in the telling history, and the grouped afternoon that arrives twenty
    /// minutes later sorts told-last behind it. On his roll this fired on
    /// almost every day in the feed, because 70% of the library had not been
    /// looked at yet. When the pass finishes, every frame is judged, this set
    /// is empty, and the behaviour is exactly what it always was.
    public static func fillUncoveredDays(
        _ candidates: [PostCandidate],
        context: PostGenerationContext,
        deferredAssetIDs: Set<String> = [],
        visionScoringComplete: Bool = true
    ) -> [PostCandidate] {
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
        let assetsByID = Dictionary(
            uniqueKeysWithValues: context.assets.map { ($0.stableID, $0) }
        )
        // A day represented only by a single frame is not covered — that is
        // precisely the day that shipped one portrait while nine more frames
        // of the same afternoon sat unused. Coverage means a story exists.
        // Only occasion-scale candidates cover a day. A season recap that
        // borrows one frame from a quiet afternoon does not tell that
        // afternoon — counting it did, which is how days with no candidate
        // of their own were skipped by the very pass that exists to catch
        // them.
        let occasionLenses: Set<LensType> = [.day, .outing, .burstStory, .trip]
        var coveredDays: Set<String> = []
        for candidate in candidates
        where candidate.orderedAssetIDs.count >= 2
            && occasionLenses.contains(candidate.lens) {
            for id in candidate.orderedAssetIDs {
                if let asset = assetsByID[id] { coveredDays.insert(dayKey(asset)) }
            }
        }
        // The days a held-back cluster is standing in the queue for. Derived
        // here rather than at the call site on purpose: `dayKey` is the only
        // definition of a day this pass recognises (per-asset capture zone,
        // not the device zone), and two copies of it would drift.
        var deferredDays: Set<String> = []
        for id in deferredAssetIDs {
            if let asset = assetsByID[id] { deferredDays.insert(dayKey(asset)) }
        }
        // A day the pass has not finished looking at is waiting, not quiet.
        // Held to the same rule as a compute-deferred day, and by the same
        // argument — see this function's note. Cheap to build and empty on a
        // settled library, so it costs nothing once the roll is known.
        if !visionScoringComplete,
           !RuleSwitches.isDisabled("gen.loneCardAwaitsVision") {
            for asset in context.assets
            where context.signals[asset.stableID] == nil {
                deferredDays.insert(dayKey(asset))
            }
        }
        let byDay = Dictionary(grouping: context.assets, by: dayKey)
        var extra: [PostCandidate] = []
        for (key, dayAssets) in byDay.sorted(by: { $0.key < $1.key })
        where !coveredDays.contains(key) {
            // Something has to have been happening, and it has to have been
            // most of what the day was: one face in the corner of an evening
            // of worksheets is not an occasion. Two live frames, a clean
            // majority, and no utility-heavy day gets in this way.
            var alive = 0
            var utility = 0
            var quality: [Double] = []
            for asset in dayAssets {
                let signal = context.signals[asset.stableID]
                if let signal { quality.append(signal.aestheticScore) }
                if signal?.isUtility == true { utility += 1 }
                if isLiveFrame(asset, context: context) { alive += 1 }
            }
            let meanQuality = quality.isEmpty
                ? 0
                : quality.reduce(0, +) / Double(quality.count)
            // THE SHARE IS OF WHAT WAS LOOKED AT, NOT OF WHAT EXISTS. `alive`
            // and `utility` can only ever count frames that carry a signal,
            // so measuring them against every frame of the day silently
            // rescales both by that day's coverage: a nine-frame afternoon
            // with one frame scored reads as 1-of-9 rather than 1-of-1 and
            // fails a majority it was never given the chance to win. Mid-pass
            // that is every busy day in the roll, and the arm below then
            // tells each of them as a single card. Judged frames are the only
            // honest denominator while a pass is still running; on a finished
            // library the two are identical.
            let judgedCount = RuleSwitches.isDisabled("gen.peopledDayJudgedShare")
                ? dayAssets.count
                : dayAssets.reduce(into: 0) {
                    if context.signals[$1.stableID] != nil { $0 += 1 }
                }
            let peopledDay = alive >= 2
                && alive * 2 >= judgedCount
                && utility * 4 <= judgedCount
                && meanQuality >= context.libraryQualityFloor
                && !isSingleSubjectFacelessPool(dayAssets, context: context)
            // A faceless day was tried here too — "small, deliberate, high
            // quality" — and it let four junk days in for every real scenic
            // one, because a lone well-exposed photo of a wall scores exactly
            // like a lone well-exposed photo of a fjord. Scenic moments come
            // back through the hero lens instead, where the event's own
            // worthiness is the evidence rather than the frame's exposure.
            // The fill path builds its own cluster, so it must apply the same
            // taste the lenses would have: a QR-code delivery notice
            // photographed off a phone and a match filmed off a television
            // both rode into real afternoons this way.
            let presentable = dayAssets.filter { asset in
                guard let signal = context.signals[asset.stableID] else { return false }
                if signal.isUtility { return false }
                if CoreDedupePolicy.isPhotographedScreen(signal) { return false }
                if (signal.textRegionCoverage ?? 0) >= 0.12 { return false }
                return isLiveFrame(asset, context: context)
                    || signal.aestheticScore >= context.libraryQualityFloor
            }
            // A quiet day with one kept frame. Without the probe this path
            // had to guess taste from exposure statistics, and a lone
            // well-lit photo of a wall passes every statistic — so lone
            // frames were simply banned, and the one video from an otherwise
            // empty week had no route to the feed at all. With the probe in
            // the walls, everything reaching here has been vouched for on
            // its pixels, and an empty day's single surviving memory is
            // exactly what a feed of one's life should not lose.
            // A deferred day is deliberately left alone here. The multi-frame
            // arm below is a grouped post either way, so it stays available;
            // the lone arm is the one that turns a waiting occasion into the
            // standalone card, and it is the one that is skipped.
            if !peopledDay, !deferredDays.contains(key),
               let probe = context.configuration.junkProbe,
               let lone = presentable
                   .filter({ asset in
                       // Same strong-vouch bar as footnote singles: a lone
                       // hero from a quiet day must be a frame the probe is
                       // nearly certain about, or one-frame posts of
                       // borderline material crowd real stories out of the
                       // ranked feed.
                       guard let signal = context.signals[asset.stableID],
                             let p = probe.probability(
                                 embedding: signal.featureVector,
                                 scalars: JunkProbe.assetScalars(
                                     asset: asset, signal: signal
                                 )
                             ) else { return false }
                       return p < 0.2
                   })
                   .max(by: {
                       (context.signals[$0.stableID]?.aestheticScore ?? 0)
                           < (context.signals[$1.stableID]?.aestheticScore ?? 0)
                   }) {
                guard !bagWithoutAnchor([lone], context: context) else { continue }
                var cluster = ClusterCandidate(
                    id: "day:\(key):uncovered-lone",
                    assetIDs: [lone.stableID],
                    lens: .day,
                    confidence: 0.4,
                    features: ClusterFeatures(),
                    sourceSessionIDs: []
                )
                cluster.eventIDs = nil
                cluster.claimsOccasion = false
                extra.append(contentsOf: generateInternal(
                    cluster: cluster,
                    requestedArchetype: .heroShot,
                    context: context,
                    skipWorthiness: true
                ))
                continue
            }
            guard peopledDay else { continue }
            guard presentable.count >= 2 else { continue }
            let ordered = presentable.sorted {
                $0.creationDate == $1.creationDate
                    ? $0.stableID < $1.stableID
                    : $0.creationDate < $1.creationDate
            }
            guard !bagWithoutAnchor(ordered, context: context) else { continue }
            var cluster = ClusterCandidate(
                id: "day:\(key):uncovered",
                assetIDs: ordered.map(\.stableID),
                lens: .day,
                confidence: 0.5,
                features: ClusterFeatures(),
                sourceSessionIDs: []
            )
            cluster.eventIDs = nil
            cluster.claimsOccasion = false
            extra.append(
                contentsOf: generateInternal(
                    cluster: cluster,
                    requestedArchetype: nil,
                    context: context,
                    skipWorthiness: true
                )
            )
        }
        return candidates + extra
    }

    /// Things a person photographs again and again, most specific first: a
    /// dog frame answers "dog", never "animal". Deliberately a short
    /// allowlist rather than "any repeated label" — the frequent labels on a
    /// real roll are surfaces (`material`, `textile`, `structure`), which name
    /// what fills the frame, not what the photograph is of.
    private static let recurringSubjectLabels = [
        "dog", "cat", "bird", "horse", "canine", "feline",
        "dessert", "food", "beverage", "flower",
    ]

    /// Collect a recurring subject's scattered single frames into one post.
    ///
    /// Measured on the real roll: **58 of 303 feed posts were single frames of
    /// the same dog** — every one a distinct, correctly-labelled memory on a
    /// different day, and together a feed that reads "Dog in November / Dog in
    /// January / April: Dog". Coverage and feed quality genuinely disagree
    /// here, and shipping them individually resolves it the wrong way.
    ///
    /// The embedding cannot find these: pairwise distance between those dog
    /// frames runs a median 0.98, because the Vision print describes a
    /// picture, not a subject. The scene labels can, so they are the signal.
    ///
    /// Grouped by subject AND year, so the post spans a year rather than four,
    /// and the frames stay a set someone might actually caption together. The
    /// singles are left on the ballot: if the collection wins, the per-feed
    /// asset limit spends them; if it loses, nothing is lost.
    public static func collectRecurringSubjects(
        _ candidates: [PostCandidate],
        context: PostGenerationContext
    ) -> [PostCandidate] {
        let minimumFrames = max(2, context.configuration.recurringSubjectMinimumFrames)
        guard minimumFrames < Int.max else { return candidates }
        let assetsByID = Dictionary(
            context.assets.map { ($0.stableID, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        // Only frames the feed has nothing better to do with. An asset that
        // also appears in a story belongs to that story; pulling it into a
        // subject collection would cannibalise a real post to build a themed
        // one.
        var soloOnly: Set<String> = []
        var appearsInStory: Set<String> = []
        for candidate in candidates {
            let ids = candidate.orderedAssetIDs
            if ids.count == 1, let id = ids.first {
                soloOnly.insert(id)
            } else {
                appearsInStory.formUnion(ids)
            }
        }
        soloOnly.subtract(appearsInStory)
        guard !soloOnly.isEmpty else { return candidates }

        func subject(_ id: String) -> String? {
            guard let signal = context.signals[id] else { return nil }
            let present = Set(
                signal.sceneLabels.filter { $0.confidence > 0.15 }.map(\.label)
            )
            return recurringSubjectLabels.first { present.contains($0) }
        }
        /// The ERA a frame belongs to. A year at the shipped setting, and a
        /// parameter rather than a hard-coded calendar year so the question
        /// "how long is a season of this subject" can be measured.
        ///
        /// It was measured. Half-year eras are the nicer idea — one catalogue
        /// per season, which is what a catalogue is FOR — and they cost **3
        /// must clusters** on the reference roll, because a catalogue must
        /// still span three distinct days to exist at all and finer chunking
        /// strands the frames of the eras that then cannot. The catalogue
        /// COUNT is governed by the ranking-side `subjectCatalogueBudget`
        /// instead, which drops with a fold and so cannot cost a memory.
        func eraIndex(_ asset: AssetRecord) -> Int {
            let zone = ReplayMath.timeZone(for: asset, fallback: context.deviceTimeZone)
            let parts = ReplayMath.localComponents(
                asset.creationDate, timeZone: zone, components: [.year, .month]
            )
            let months = max(1, context.configuration.subjectCollectionEraMonths)
            let absolute = (parts.year ?? 0) * 12 + ((parts.month ?? 1) - 1)
            return absolute / months
        }
        func eraName(_ index: Int) -> String {
            let months = max(1, context.configuration.subjectCollectionEraMonths)
            let absolute = index * months
            let year = absolute / 12
            let month = absolute % 12 + 1
            return String(format: "%04dM%02d", year, month)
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

        // A CATALOGUE IS A PET'S SHAPE, NOT A PERSON'S. Rendering the measured
        // prototype's catalogues and looking at them, every faceless one read
        // as a real season of one subject — christmas hat, groomed, scruffy,
        // in a blanket, walking — and the one built around a face mixed two
        // different people under a single headline. A grid asserts "these are
        // all the same thing", which a label can support about a dog and
        // cannot support about a person. So a subject whose frames are
        // predominantly PEOPLED never gets a catalogue: its overflow re-opens
        // or falls to the occasion mechanism instead.
        var byEra: [String: [Int: [AssetRecord]]] = [:]
        var peopledFrames: [String: Int] = [:]
        var subjectFrames: [String: Int] = [:]
        for id in soloOnly {
            guard let asset = assetsByID[id], let subject = subject(id) else { continue }
            // A tile shows a clip's poster and does not play it, so a clip in
            // a grid is a clip the feed never plays. Catalogues are stills.
            guard asset.mediaType != .video else { continue }
            subjectFrames[subject, default: 0] += 1
            if let signal = context.signals[id],
               signal.faceRects.contains(where: { $0.width * $0.height >= 0.01 }) {
                peopledFrames[subject, default: 0] += 1
            }
            byEra[subject, default: [:]][eraIndex(asset), default: []].append(asset)
        }
        let mergeFloor = max(2, minimumFrames + 1)
        var groups: [String: [AssetRecord]] = [:]
        for (subject, eras) in byEra {
            // Same one-third bar the faceless-documentation gate and the
            // recurring-subject budget already use.
            if (peopledFrames[subject] ?? 0) * 3 > (subjectFrames[subject] ?? 0) {
                continue
            }
            var merged = eras
            // An era too thin to be a page joins its nearest neighbour rather
            // than shipping as a stub — naive per-year grouping produced a
            // 42-frame catalogue and a 1-frame catalogue out of one subject.
            for index in merged.keys.sorted() {
                guard let members = merged[index], members.count < mergeFloor else {
                    continue
                }
                let neighbour = merged.keys
                    .filter { $0 != index && (merged[$0]?.count ?? 0) > 0 }
                    .min {
                        abs($0 - index) == abs($1 - index)
                            ? $0 < $1
                            : abs($0 - index) < abs($1 - index)
                    }
                guard let neighbour else { continue }
                merged[neighbour, default: []].append(contentsOf: members)
                merged[index] = []
            }
            for (index, members) in merged where !members.isEmpty {
                groups["\(subject)\u{1f}\(eraName(index))"] = members
            }
        }

        let subjectTrace = ProcessInfo.processInfo.environment["REPLAY_TRACE_SUBJECTS"] != nil
        if subjectTrace {
            print("SUBJECT solo=\(soloOnly.count) inStory=\(appearsInStory.count) "
                  + "groups=\(groups.count)")
            for (key, members) in groups.sorted(by: { $0.key < $1.key }) {
                let days = Set(members.map(dayKey)).count
                print("SUBJECT   \(key.replacingOccurrences(of: "\u{1f}", with: ":")) "
                      + "frames=\(members.count) days=\(days)")
            }
        }
        var extra: [PostCandidate] = []
        for (key, members) in groups.sorted(by: { $0.key < $1.key }) {
            guard members.count >= minimumFrames else { continue }
            // A subject photographed repeatedly on ONE day is a burst, and
            // the burst rules already own it. A collection has to span days.
            guard Set(members.map(dayKey)).count >= 3 else { continue }
            let ordered = members.sorted {
                $0.creationDate == $1.creationDate
                    ? $0.stableID < $1.stableID
                    : $0.creationDate < $1.creationDate
            }
            // A year can hold far more of one subject than a carousel should
            // ever show (56 dog frames against a 20-frame dump ceiling). Cut
            // it into consecutive chronological chunks rather than letting the
            // archetype's variants each draw an overlapping sample of the
            // same year: the chunks are non-overlapping, so they cover three
            // times as many distinct moments, and each one's date range is
            // true. A short tail is absorbed by the chunk before it instead of
            // shipping as a stub.
            let ceiling = max(2, context.configuration.photoDumpMaximumFrames)
            var chunks: [[AssetRecord]] = stride(from: 0, to: ordered.count, by: ceiling)
                .map { Array(ordered[$0..<min($0 + ceiling, ordered.count)]) }
            if chunks.count >= 2, let tail = chunks.last, tail.count < minimumFrames {
                chunks.removeLast()
                chunks[chunks.count - 1].append(contentsOf: tail)
            }
            for (chunkIndex, chunk) in chunks.enumerated() {
                emitCollection(
                    key: key,
                    chunkIndex: chunkIndex,
                    chunkCount: chunks.count,
                    members: chunk,
                    context: context,
                    trace: subjectTrace,
                    into: &extra
                )
            }
        }
        return candidates + extra
    }

    private static func emitCollection(
        key: String,
        chunkIndex: Int,
        chunkCount: Int,
        members ordered: [AssetRecord],
        context: PostGenerationContext,
        trace subjectTrace: Bool,
        into extra: inout [PostCandidate]
    ) {
            let base = "subject:\(key.replacingOccurrences(of: "\u{1f}", with: ":"))"
            var cluster = ClusterCandidate(
                id: chunkCount > 1 ? "\(base):part\(chunkIndex)" : base,
                assetIDs: ordered.map(\.stableID),
                // `.day` because only the montage lenses may dump, and the
                // exclusion exists to stop CALENDAR buckets (anniversary,
                // season) mixing unrelated content into one post — the
                // failure it names is a saved football image landing in a
                // family trip. A subject collection is content-coherent by
                // construction, which is the opposite case. The span is
                // handled in copy, not by pretending this is one day.
                lens: .day,
                confidence: 0.5,
                features: ClusterFeatures(),
                sourceSessionIDs: []
            )
            cluster.eventIDs = nil
            cluster.claimsOccasion = false
            let generated = generateInternal(
                cluster: cluster,
                requestedArchetype: .photoDump,
                context: context,
                skipWorthiness: true,
                chaptersDisabled: true
            )
            if subjectTrace {
                print("SUBJECT   -> \(cluster.id) frames=\(ordered.count) "
                      + "generated=\(generated.count)")
            }
            // One telling only. The variants exist so a refresh has a second
            // cut to draw, but shipping two of them side by side is the exact
            // repetition this pass was built to remove — 2022 shipped both
            // "dog took over september" (15 frames) and "dog szn" (5) from
            // one group. The longest cut wins: a collection's whole point is
            // to be the comprehensive one.
            if let best = generated.max(by: {
                $0.orderedAssetIDs.count < $1.orderedAssetIDs.count
            }) {
                extra.append(best)
            }
    }

    /// One telling per day for days with nobody in them. Scenery days split
    /// across two capture events (a bay in the morning, the same bay after
    /// lunch) claimed a post each and shipped nine frames of one jet-ski
    /// crossing one bay. A day with people in it keeps its chapters.
    /// Every surviving frame gets at least one candidate. The lenses cut for
    /// story quality, and on a dense day their cuts systematically orbit the
    /// same strong frames — measured on the fully-labelled roll, 41 of the 49
    /// missing memories were frames that appeared in NO candidate of any
    /// kind: not refused by ranking, never offered to it. This pass sweeps
    /// each day's unoffered survivors into one extra story per day. Ranking
    /// still arbitrates; most of these lose, and should — but losing a vote
    /// is a different fate from never being on the ballot.
    public static func fillLeftoverFrames(
        _ candidates: [PostCandidate],
        context: PostGenerationContext
    ) -> [PostCandidate] {
        var offered: Set<String> = []
        for candidate in candidates {
            offered.formUnion(candidate.orderedAssetIDs)
        }
        // Only frames the probe leans toward keeping. The lenses declined
        // these once already, so the bar to overrule them is the probe
        // leaning *memory* — not merely failing to condemn. Without this the
        // sweep collected exactly the gray-zone clutter every earlier stage
        // had declined to ship (junk in the feed more than doubled when this
        // pass first ran unfiltered).
        let leftovers = context.assets.filter { asset in
            guard !offered.contains(asset.stableID) else { return false }
            // An asset with NO signal has met no wall, no probe and no
            // dedupe — it must never sweep. The old guard failed OPEN here,
            // which was invisible on the fully-scored loop library but on a
            // device mid-index swept ~1,900 unscored frames into loose-end
            // and residue dumps: 377 of 400 queue posts carried unwalled
            // junk at 7% scored. Missing PROBE (signal present) still fails
            // open — that is the deliberate no-probe degradation path.
            guard let signal = context.signals[asset.stableID] else { return false }
            guard let probe = context.configuration.junkProbe,
                  let p = probe.probability(
                      embedding: signal.featureVector,
                      scalars: JunkProbe.assetScalars(asset: asset, signal: signal)
                  )
            else { return true }
            return p < 0.5
        }
        // REPLAY_TRACE_FOOTNOTES=<asset-id-prefix|day|"*"> narrates this pass.
        // The sweep's gates are sequential and silent, so a frame that reaches
        // no post is indistinguishable from one the sweep never saw.
        let footnoteTrace = ProcessInfo.processInfo.environment["REPLAY_TRACE_FOOTNOTES"]
        func trace(_ key: String, _ message: @autoclosure () -> String) {
            guard let footnoteTrace,
                  footnoteTrace == "*" || key.hasPrefix(footnoteTrace)
                      || key.contains(footnoteTrace) else { return }
            print("FOOTNOTE \(key): \(message())")
        }
        if footnoteTrace != nil {
            print("FOOTNOTE pool=\(context.assets.count) offered=\(offered.count) "
                  + "leftovers=\(leftovers.count)")
        }
        guard !leftovers.isEmpty else { return candidates }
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
        // Offered frames by day, for the dupe check below. Near-duplicates
        // are a same-day phenomenon, so the comparison stays local and cheap.
        let assetsByID = Dictionary(
            uniqueKeysWithValues: context.assets.map { ($0.stableID, $0) }
        )
        var offeredVectorsByDay: [String: [[Double]]] = [:]
        for candidate in candidates {
            for id in candidate.orderedAssetIDs {
                guard let asset = assetsByID[id],
                      let vector = context.signals[id]?.featureVector,
                      vector.count >= 16 else { continue }
                offeredVectorsByDay[dayKey(asset), default: []].append(vector)
            }
        }
        var extra: [PostCandidate] = []
        var looseEndsByMonth: [String: [AssetRecord]] = [:]
        var sameDayDupeDropped: Set<String> = []
        // G0 — A TOLD DAY MINTS NO SIBLING BAG. Its loose frames were offered
        // to the day's own telling before the draw (`poolLooseDayFrames`), and
        // the cut is the cut: what the telling left behind stays in the
        // library rather than coming back as a second post about the same day.
        // This is the line that kills the Levi's Stadium double — nineteen of
        // that night's frames shipped as "Levi's Stadium day" beside the
        // outing's own fourteen, interleaved in time — and the Universal
        // residue with it.
        let alreadyTold = RuleSwitches.isDisabled("gen.dayPoolsItsFrames")
            ? []
            : daysAlreadyTold(candidates, context: context)
        for (key, dayAssets) in Dictionary(grouping: leftovers, by: dayKey)
            .sorted(by: { $0.key < $1.key }) {
            guard !alreadyTold.contains(key) else {
                trace(key, "bag REFUSED: the day is already told (G0)")
                continue
            }
            // A leftover in dupe range of an already-offered frame from the
            // same day is the same photograph in a different file; sweeping
            // it in manufactures second-still padding (+66 on the first
            // filtered run of this pass).
            let offeredVectors = offeredVectorsByDay[key] ?? []
            let beforeDupe = dayAssets.count
            let dayAssets = dayAssets.filter { asset in
                guard let vector = context.signals[asset.stableID]?.featureVector,
                      vector.count >= 16 else { return true }
                let isDupe = offeredVectors.contains {
                    (ReplayMath.vectorDistance(vector, $0) ?? .infinity) < 0.30
                }
                if isDupe { sameDayDupeDropped.insert(asset.stableID) }
                return !isDupe
            }
            trace(key, "leftovers=\(beforeDupe) afterSameDayDupe=\(dayAssets.count)")
            guard !dayAssets.isEmpty else { continue }
            // A lone frame only earns a hero on the probe's strong word.
            // Merely leaning-memory (<0.5) is enough to join a story, but a
            // flood of borderline one-frame posts displaced eighteen real
            // stories from the ranked feed when singles ran at the story
            // bar. 0.2 is the region where the probe is rarely wrong in
            // either direction on the labelled roll.
            if dayAssets.count == 1, let asset = dayAssets.first {
                let vouched = context.configuration.junkProbe.flatMap {
                    probe -> Bool? in
                    guard let signal = context.signals[asset.stableID] else {
                        return nil
                    }
                    return probe.probability(
                        embedding: signal.featureVector,
                        scalars: JunkProbe.assetScalars(asset: asset, signal: signal)
                    ).map { $0 < 0.2 }
                } ?? false
                // A frame the lone-post filter demoted on presentation grounds
                // is not a frame anyone doubted, and the 0.2 bar was never
                // written about it — it was written to stop a flood of
                // BORDERLINE one-frame rescues displacing real stories. A
                // demoted frame is the opposite case: it is here precisely
                // because it may not have a card, and a month grid is the
                // place it was promised. Without this the demotion is a
                // deletion, which is how every earlier attempt at a stricter
                // lone-card bar cost nine memories per junk frame.
                let demoted = isPresentationDemoted(asset, context: context)
                trace(key, "lone \(asset.stableID.prefix(8)) vouched=\(vouched) "
                           + "demoted=\(demoted)")
                guard vouched || demoted else { continue }
                // A lone vouched frame joins its month's loose ends rather
                // than fighting for a hero slot. Hero-hero adjacency is
                // absolute, so once the feed's stories run out, single-frame
                // rescues simply cannot be placed — the ranked loop ends with
                // them all mutually blocked. A monthly dump of the stray
                // moments is placeable, and honest: it is exactly the "March,
                // loose ends" post people make by hand.
                looseEndsByMonth[String(key.prefix(7)), default: []].append(asset)
                continue
            }
            let ordered = bagAdmits(
                dayAssets.sorted {
                    $0.creationDate == $1.creationDate
                        ? $0.stableID < $1.stableID
                        : $0.creationDate < $1.creationDate
                },
                context: context
            )
            guard !ordered.isEmpty else {
                trace(key, "footnotes REFUSED at the G8 bar")
                continue
            }
            guard !bagWithoutAnchor(ordered, context: context) else {
                trace(key, "footnotes REFUSED: nothing nameable")
                continue
            }
            var cluster = ClusterCandidate(
                id: "day:\(key):footnotes",
                assetIDs: ordered.map(\.stableID),
                lens: .day,
                confidence: 0.4,
                features: ClusterFeatures(),
                sourceSessionIDs: []
            )
            cluster.eventIDs = nil
            // A FOOTNOTE BAG KEEPS ITS CLAIM, and the line is not arbitrary.
            // The other four aggregate builders exist because NO occasion was
            // found (`uncovered`), or because the post is a telling of a
            // SUBJECT rather than of an occasion (`subject:`), or because it
            // is a quarter's remainder (`residue`) — for those, claiming the
            // occasions their frames were shot at is a straight contradiction.
            // A day's footnotes are the opposite case: each stray IS a moment
            // (the dog in the snow while everything else was the party), and
            // the feed needs those moments counted as told.
            //
            // MEASURED, do not re-buy: withdrawing the claim here costs one
            // must cluster on the reference roll (333 -> 332), two padding
            // frames, and five gold assets out of the first forty in
            // `EvaluationTests.LisbonGoldenScenarioMeetsFeedTargets` (38/59 ->
            // 33/59, a hard test failure). The mechanism is that a post
            // claiming no occasion pays no exposure fatigue, so the bags climb
            // into the opening — `M2Ranking` reads `provenance.eventIDs` for
            // BOTH the fold graph (a claim question) and exposure fatigue (a
            // delivery question), and until it reads `deliveredEventIDs` for
            // the second, withdrawing a claim buys freshness the post has not
            // earned. Withdrawing it from `month:*:footnotes` costs the same
            // must cluster and two more padding frames.
            // A lone leftover is a hero, not a story. Twenty of the
            // twenty-five memories this pass was still missing were single
            // frames on otherwise-covered days — the day's story shipped,
            // and its one unrelated moment (the dog in the snow while
            // everything else was the party) had no post shape to ride.
            // A big footnote bag is not a leftover, it is an untold day —
            // his thirty-frame castle shipped as one 9.5-hour carousel from
            // exactly here. At chapterable size the bag may split at its own
            // seams; below it, footnotes stay footnotes.
            let bagMayChapter = mayBeAskedForParts(
                ordered.count, site: .footnoteBag, context: context
            )
            let generated = generateInternal(
                cluster: cluster,
                requestedArchetype: ordered.count == 1 ? .heroShot : nil,
                context: context,
                skipWorthiness: true,
                chaptersDisabled: !bagMayChapter
            )
            trace(key, "dayStory pool=\(ordered.count) generated=\(generated.count)")
            extra.append(contentsOf: generated)
            // The story gates (pool spread, single-subject-faceless, static
            // retake) are right to refuse a leftover group its own carousel —
            // the zoo's remaining animals are not "a story". But refusing the
            // carousel must not erase the moment: one hero of the group's
            // best frame is the honest size.
            // …but the rescue is not free any more. See `strayHeroEarnsIt`
            // (G4): a rescued hero must carry life or be nameable, and must
            // clear the utility-junk class. Otherwise the refusal stands.
            if generated.isEmpty, ordered.count >= 2 {
                guard strayHeroEarnsIt(ordered, context: context) else {
                    trace(key, "strayHero REFUSED: no life, no name, or utility")
                    continue
                }
                extra.append(contentsOf: generateInternal(
                    cluster: cluster,
                    requestedArchetype: .heroShot,
                    context: context,
                    skipWorthiness: true,
                    chaptersDisabled: true
                ))
            }
        }
        // A stray's month is an arbitrary cut. Requiring two strays inside one
        // calendar month made a vouched memory's fate depend on whether an
        // unrelated frame happened to land in the same four weeks — measured
        // on the real roll, eleven months held exactly one stray and threw it
        // away. Months that cannot fill a post roll up into their quarter,
        // and a quarter that still cannot fill one ships its strays as heroes
        // rather than dropping them. (The original comment here justified the
        // floor with hero-hero adjacency being absolute; that rule became
        // run-of-three, so pairs of single-frame posts now place fine.)
        func quarterKey(_ month: String) -> String {
            let parts = month.split(separator: "-")
            guard parts.count == 2, let m = Int(parts[1]) else { return month }
            return "\(parts[0])-Q\((m - 1) / 3 + 1)"
        }
        let looseEndsStrict =
            ProcessInfo.processInfo.environment["REPLAY_LOOSE_ENDS_STRICT"] != nil
        var buckets: [(key: String, strays: [AssetRecord])] = []
        var rolledUp: [String: [AssetRecord]] = [:]
        for (month, strays) in looseEndsByMonth.sorted(by: { $0.key < $1.key }) {
            if strays.count >= 2 {
                buckets.append((month, strays))
            } else if !looseEndsStrict {
                rolledUp[quarterKey(month), default: []].append(contentsOf: strays)
            }
        }
        for (quarter, strays) in rolledUp.sorted(by: { $0.key < $1.key }) {
            buckets.append((quarter, strays))
        }
        for (key, strays) in buckets {
            let ordered = bagAdmits(
                strays.sorted {
                    $0.creationDate == $1.creationDate
                        ? $0.stableID < $1.stableID
                        : $0.creationDate < $1.creationDate
                },
                site: .rollup,
                context: context
            )
            guard !ordered.isEmpty else {
                trace(key, "looseEnds REFUSED at the G8 bar")
                continue
            }
            guard !bagWithoutAnchor(ordered, context: context) else {
                trace(key, "looseEnds REFUSED: nothing nameable")
                continue
            }
            var cluster = ClusterCandidate(
                id: "month:\(key):footnotes",
                assetIDs: ordered.map(\.stableID),
                lens: .day,
                confidence: 0.4,
                features: ClusterFeatures(),
                sourceSessionIDs: []
            )
            cluster.eventIDs = nil
            // Same measured line as `day:*:footnotes` above: a month of strays
            // is a roll-up of exactly those moments, and withdrawing its claim
            // costs a must cluster and two padding frames for nothing.
            var dumped: [PostCandidate] = []
            if ordered.count >= 2 {
                dumped = generateInternal(
                    cluster: cluster,
                    requestedArchetype: .photoDump,
                    context: context,
                    skipWorthiness: true,
                    chaptersDisabled: true
                )
                extra.append(contentsOf: dumped)
            }
            // The dump refusing is not a verdict on the strays — it is the
            // dump's floors and spread gates, which a bag of unrelated
            // moments will often fail. A month of four vouched memories
            // shipped nothing at all before this fallback existed.
            //
            // A pair also keeps its heroes even when the dump succeeded: two
            // strays are below the dump's comfortable floor, and dropping the
            // hero pair here cost the refresh path the alternative cut it
            // needs to stay novel (the golden scenario's three refreshes went
            // to one).
            if dumped.isEmpty || ordered.count == 2 {
                // Deliberately ONE hero for the whole bucket, even though
                // `heroShot` picks a single asset and so leaves the bucket's
                // other strays with no candidate. Giving each stray its own
                // hero was measured and is worse: nice coverage fell 208 to
                // 200, because the extra single-frame candidates crowd better
                // posts out of the ranked feed. The frames are cheap to offer
                // and expensive to place.
                let heroes = generateInternal(
                    cluster: cluster,
                    requestedArchetype: .heroShot,
                    context: context,
                    skipWorthiness: true,
                    chaptersDisabled: true
                )
                extra.append(contentsOf: heroes)
                trace(key, "looseEnds strays=\(ordered.count) dump=0 heroes=\(heroes.count)")
            } else {
                trace(key, "looseEnds strays=\(ordered.count) dump=\(dumped.count)")
            }
        }
        // RESIDUE: everything this pass still failed to offer. Every frame
        // here already leans memory (the probe sweep above), yet dies to a
        // structural accident — it lost its bucket's single hero slot, its
        // day's variants never drew it, or it sat in the vouch gray zone with
        // no hero path at all. Measured on the labelled roll these accidents
        // were the single biggest coverage loss left (45 lone frames, 11 of
        // them must). One quarterly dump of the stray remainder is the
        // bounded, honest shape: at most one candidate per quarter, ranking
        // still decides, and a frame the ranker declines has at least been
        // OFFERED — the difference between "lost to a gate nobody chose" and
        // "judged and declined".
        if !EnvironmentFlags.noResidue {
            var offeredNow = offered
            for candidate in extra {
                offeredNow.formUnion(candidate.orderedAssetIDs)
            }
            let residue = leftovers.filter {
                !offeredNow.contains($0.stableID)
                    && !sameDayDupeDropped.contains($0.stableID)
                    // G0 again, at the last door. A told day's leftovers were
                    // offered to that day's own telling before the draw and
                    // lost; letting them back in here as a quarter of residue
                    // is the sibling bag under a longer calendar.
                    && !alreadyTold.contains(dayKey($0))
            }
            // MEASURED DEAD, do not re-buy: cutting the quarter into grids of
            // six (`residueChunkSize`, 2026-08-05) so that regrouping capacity
            // scales with demand. Run against the face-gated demotion it moved
            // the feed 214 → 216 posts and coverage 516 → 514 clusters — noise.
            // The mechanism is that a demoted lone frame is absorbed by the
            // month-footnotes path above long before residue sees it, so the
            // quarterly cap was never the binding constraint. What binds is
            // ranking: the demoted frames ARE offered and lose.
            for (key, group) in Dictionary(
                grouping: residue,
                by: { quarterKey(String(dayKey($0).prefix(7))) }
            ).sorted(by: { $0.key < $1.key }) {
                let ordered = bagAdmits(
                    group.sorted {
                        $0.creationDate == $1.creationDate
                            ? $0.stableID < $1.stableID
                            : $0.creationDate < $1.creationDate
                    },
                    site: .rollup,
                    context: context
                )
                guard !ordered.isEmpty else {
                    trace(key, "residue REFUSED at the G8 bar")
                    continue
                }
                guard !bagWithoutAnchor(ordered, context: context) else {
                    trace(key, "residue REFUSED: nothing nameable")
                    continue
                }
                var cluster = ClusterCandidate(
                    id: "quarter:\(key):residue",
                    assetIDs: ordered.map(\.stableID),
                    lens: .day,
                    confidence: 0.35,
                    features: ClusterFeatures(),
                    sourceSessionIDs: []
                )
                cluster.eventIDs = nil
                cluster.claimsOccasion = false
                let generated = generateInternal(
                    cluster: cluster,
                    requestedArchetype: ordered.count == 1 ? .heroShot : .photoDump,
                    context: context,
                    skipWorthiness: true,
                    chaptersDisabled: true
                )
                trace(key, "residue strays=\(ordered.count) generated=\(generated.count)")
                extra.append(contentsOf: generated)
            }
        }
        return candidates + extra
    }

    public static func collapseScenerydays(
        _ candidates: [PostCandidate],
        assets: [AssetRecord],
        signals: [String: VisionSignals],
        timeZone: TimeZone,
        configuration: TuningConfiguration = .default
    ) -> [PostCandidate] {
        let assetsByID = Dictionary(uniqueKeysWithValues: assets.map { ($0.stableID, $0) })
        func dayKey(_ candidate: PostCandidate) -> String? {
            guard let first = candidate.orderedAssetIDs.compactMap({ assetsByID[$0] })
                .min(by: { $0.creationDate < $1.creationDate }) else { return nil }
            let zone = ReplayMath.timeZone(for: first, fallback: timeZone)
            let parts = ReplayMath.localComponents(
                first.creationDate, timeZone: zone, components: [.year, .month, .day]
            )
            return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
        }
        var frames: [String: (alive: Int, total: Int)] = [:]
        for candidate in candidates where candidate.archetype != .heroShot {
            guard let key = dayKey(candidate) else { continue }
            var entry = frames[key] ?? (0, 0)
            for id in candidate.orderedAssetIDs {
                entry.total += 1
                let isVideo = assetsByID[id]?.mediaType == .video
                let hasFace = signals[id]?.faceRects.contains {
                    $0.width * $0.height >= 0.01
                } ?? false
                if isVideo || hasFace { entry.alive += 1 }
            }
            frames[key] = entry
        }
        // Facelessness alone must not condemn a day. It was the sole test
        // here, and it read a zoo day — twenty-nine frames of penguins,
        // flamingos, tigers and meerkats, sixteen distinct moments by hand
        // count — as identical to forty frames of one jet-ski crossing one
        // bay, and collapsed both to a single burst. What actually separates
        // them is variety: the boring day is one scene photographed all
        // afternoon, so it sits in dupe territory on the embedding scale. A
        // faceless day with real scene travel is an outing, and keeps its
        // stories.
        var dayVectors: [String: [[Double]]] = [:]
        for candidate in candidates where candidate.archetype != .heroShot {
            guard let key = dayKey(candidate) else { continue }
            for id in candidate.orderedAssetIDs
            where (dayVectors[key]?.count ?? 0) < 30 {
                if let vector = signals[id]?.featureVector, vector.count >= 16 {
                    dayVectors[key, default: []].append(vector)
                }
            }
        }
        func isLowVariety(_ key: String) -> Bool {
            guard let vectors = dayVectors[key], vectors.count >= 4 else {
                // Too few vectors to judge variety — keep the old behaviour
                // for these, which only ever fires on 4+ frame days anyway.
                return true
            }
            var distances: [Double] = []
            for lhs in 0..<(vectors.count - 1) {
                for rhs in (lhs + 1)..<vectors.count {
                    if let d = ReplayMath.vectorDistance(vectors[lhs], vectors[rhs]) {
                        distances.append(d)
                    }
                }
            }
            guard !distances.isEmpty else { return true }
            return ReplayMath.percentile(distances, 0.5)
                < max(0.2, configuration.storyMinimumPoolSpread)
        }
        let sceneryDays = Set(
            frames.filter {
                $0.value.total >= 4
                    && $0.value.alive * 8 < $0.value.total
                    && isLowVariety($0.key)
            }.keys
        )
        guard !sceneryDays.isEmpty else { return candidates }
        var keptByDay: [String: String] = [:]
        return candidates.filter { candidate in
            guard candidate.archetype != .heroShot,
                  let key = dayKey(candidate), sceneryDays.contains(key)
            else { return true }
            if let kept = keptByDay[key] { return kept == candidate.clusterID }
            keptByDay[key] = candidate.clusterID
            return true
        }
    }

    private static func generateInternal(
        cluster: ClusterCandidate,
        requestedArchetype: PostArchetype?,
        context: PostGenerationContext,
        skipWorthiness: Bool = false,
        chaptersDisabled: Bool = false
    ) -> [PostCandidate] {
        let assetsByID = Dictionary(uniqueKeysWithValues: context.assets.map { ($0.stableID, $0) })
        let demoted = Set(cluster.assetCohesion.filter(\.isDemoted).map(\.assetID))
        let assets = cluster.assetIDs
            .filter { !demoted.contains($0) }
            .compactMap { assetsByID[$0] }
            .sorted {
                $0.creationDate == $1.creationDate
                    ? $0.stableID < $1.stableID
                    : $0.creationDate < $1.creationDate
            }
        guard !assets.isEmpty else { return [] }

        // Post-worthiness: "these belong together" is not "these deserve a
        // post". Utility subjects (product boxes, documents, appliances) can
        // form perfectly coherent clusters; a feed of memories still skips
        // them. Heroes keep their own exceptional-asset gate.
        let worthiness = clusterWorthiness(assets, context: context)
        // A single-frame hero cluster IS the lens's verdict — it nominated
        // exactly one frame for exactly one moment. Re-testing it here against
        // a top-decile aesthetic bar silently deleted whole occasions that
        // owned no other telling (a family with a certificate, a newborn held
        // to the camera). Multi-asset clusters keep the full gate.
        // The rescue passes (uncovered-lone, footnotes) nominate single
        // frames under the day lens; their nomination is as deliberate as
        // the hero lens's, and without recognising it here the whole rescue
        // generated nothing — heroShot never entered the archetype list for
        // a one-frame day cluster.
        let lensNominatedMoment = (assets.count == 1 && cluster.lens == .hero)
            || cluster.id.hasSuffix(":footnotes")
            || cluster.id.hasSuffix(":uncovered-lone")
        if !skipWorthiness, !lensNominatedMoment,
           worthiness < context.configuration.minimumPostWorthiness {
            let exceptional = exceptionalAssets(assets, context: context)
            guard !exceptional.isEmpty,
                  requestedArchetype == nil || requestedArchetype == .heroShot
            else { return [] }
            return generateHeroOnly(
                cluster: cluster,
                assets: assets,
                context: context
            )
        }

        let cohesionScore = cluster.cohesionScore ?? 1
        let exceptional = exceptionalAssets(assets, context: context)
        // Multi-event clusters tell their stories from *worthy* events only.
        // A six-day away stretch legitimately contains a laundry event and a
        // concert event; the trip is real, but its dump must not mix chores
        // into the show. Heroes keep the full pool — one exceptional frame
        // can come from anywhere.
        let clusterEventIDs = Set(cluster.eventIDs ?? [])
        let storySelectable: [AssetRecord]
        if cluster.lens == .trip {
            // A trip keeps everything its walls kept. Event worthiness is a
            // model of an ordinary week — video-only evenings score 0.1 —
            // and on a trip that model withheld two thirds of a day's wanted
            // frames (four bowling-alley clips, the baby laughing into the
            // camera) from every chapter. Away from home, the mundane IS the
            // story; clutter was already removed by the junk stage, which
            // judges pixels rather than event shapes.
            storySelectable = assets
        } else if clusterEventIDs.count > 1, !context.events.isEmpty {
            // Half the post bar, not the full one. Worthiness decides whether
            // an event deserves its own post; here it only decides whether an
            // event's frames may appear in a story that already earned its
            // place. Holding both to the same bar starved the story exactly
            // where it hurts: a trip's small evening events — four bowling
            // clips, the baby laughing into the camera — sat under the post
            // bar, so the trip's day chapters were built from 2 of the day's
            // 6 wanted frames. Clutter is the walls' job, and by this point
            // it is already gone.
            let inclusionBar = context.configuration.minimumPostWorthiness * 0.5
            let worthyAssetIDs = Set(
                context.events
                    .filter {
                        clusterEventIDs.contains($0.id)
                            && $0.worthiness >= inclusionBar
                    }
                    .flatMap(\.assetIDs)
            )
            let filtered = assets.filter { worthyAssetIDs.contains($0.stableID) }
            storySelectable = filtered.isEmpty ? assets : filtered
        } else {
            storySelectable = assets
        }
        let storyAssets = boundedStoryPool(
            storySelectable,
            maximumCount: max(14, context.configuration.postGenerationMaximumPoolSize),
            context: context
        )
        // A montage claims "these moments belong together". Calendar-bucket
        // lenses (season, anniversary) span unrelated events, and selecting for
        // coverage and diversity inside such a bucket manufactures exactly the
        // random-feeling reel users report. Place affinity is out too: its
        // multi-year "2023–2025 at this place" reels were consistently the
        // least magical posts in device review — the lens keeps heroes only.
        let montageLenses: Set<LensType> = [
            .trip, .outing, .day, .burstStory, .peopleV2
        ]
        // THE ONE MINTING LAW — one loop, two sources of chapters.
        //
        // Two field-for-field copies of this loop stood here, and the copy had
        // gone stale in exactly the way copies do. The OCCASION path learned
        // the Levi's-Stadium lesson — a 45-frame evening cut into FIVE
        // near-identical chapters because stage lights fire the look channel
        // between every other clip, which is the owner's universal-trip
        // complaint rebuilt out of siblings — and grew `mergeSimilarChapters`
        // as the corroboration that folds them back. The TRIP path cuts a rich
        // trip day at its own pauses in precisely the same way and kept the
        // RETRACTED theory: it merged only when the seam cutter was ABLATED,
        // which on every real run means never. The fix never reached the shape
        // that needs it most — a stadium evening is far likelier to sit inside
        // a trip than inside a lone outing.
        //
        // They had drifted on three more questions, all of them the same
        // question asked twice: the entry floor (a typed twelve against the
        // roll's own `chapterEntryFloor`), whether a pool the cutter could not
        // cut may still be asked the KIND question (the football brief's own
        // case — one two-hour block, poses among clips), and when a partition
        // is allowed to be a single telling.
        //
        // So one function mints, and `ChapterSource` carries the only thing the
        // two ever legitimately disagreed about: where the chapters came from,
        // which seed domain their ids are drawn in, and how many tellings the
        // source may pace out. `REPLAY_DISABLE=gen.oneMintingLaw` restores the
        // fork's BEHAVIOUR — never its second copy — so the convergence can be
        // priced.
        //
        // Chapters serve first-generation only (`requestedArchetype == nil`).
        // Refresh regenerates one telling by archetype and needs freely re-cut
        // variants of the whole pool; deterministic time-cut chapters can never
        // clear its novelty bar against the original telling.
        var chapterSource: ChapterSource?
        if !chaptersDisabled,
           requestedArchetype == nil,
           !cluster.id.contains(":story-"),
           montageLenses.contains(cluster.lens) {
            if cluster.lens == .trip {
                // First generation only: refresh re-cuts one telling and needs
                // the whole pool to draw a novel variant from. Deterministic
                // chapters hand it the same frames every time (a trip montage
                // refreshed once, then returned nothing).
                if !skipWorthiness {
                    chapterSource = tripDayChapters(
                        assets: assets,
                        storySelectable: storySelectable,
                        clusterEventIDs: clusterEventIDs,
                        clusterID: cluster.id,
                        context: context
                    )
                }
            } else if mayBeAskedForParts(
                storyAssets.count, site: .occasion, context: context
            ) {
                // Rich single occasions are chapters too. A 57-frame concert
                // night is an arrival, a show and an encore; telling it as one
                // 11-frame montage withheld 46 frames the user actually wanted
                // (measured on the real roll). Chapters are cut at the night's
                // own longest pauses, so each one stays a contiguous stretch of
                // the same thing — this adds posts without shortening the story
                // that earned its length: the occasion ends up showing *more*
                // frames, not the same frames sliced thinner.
                //
                // Scenery never chapters: an afternoon of empty fairground
                // rides or forty frames of one jet-ski crossing one bay is a
                // single short post, and cutting it in two doubled exactly the
                // material that deserved less of the feed. That is the SEAM
                // TEST's job, not a proxy's — the aliveness bar that used to
                // stand in this condition (`chaptersAliveEnough`) read his zoo
                // day, 8% of whose frames hold a detectable face, as "a day
                // without faces cannot have had beats" and shipped 24 frames
                // spanning 09:47 to 19:11 as ONE carousel. A pool with nothing
                // to cut on produces no cuts, whoever is in it, so the wrapper
                // is gone and the cutter answers.
                //
                // `!skipWorthiness` sat here too and was removed (2026-08-08):
                // the rescue paths that skip worthiness either request an
                // archetype (blocked above) or pass `chaptersDisabled` — except
                // the uncovered-day and day-footnote bags, which are exactly
                // the thirty-frame castle days that most needed to become their
                // beats.
                chapterSource = occasionChapters(
                    storyAssets, cluster: cluster, context: context
                )
            }
        }
        if let chapterSource {
            let minted = mintPartitionedTellings(
                cluster: cluster,
                source: chapterSource,
                exceptional: exceptional,
                skipWorthiness: skipWorthiness,
                context: context
            )
            if !minted.isEmpty { return minted }
        }

        var archetypes: [PostArchetype] = []
        // The entry counts were the same absolute eight and ten the frame
        // ranges carried, so a trip with nine qualified frames was refused
        // twice over. They ride the recap floor now — one number, discovered
        // once, applied at both ends.
        let recapEntry = RuleSwitches.isDisabled("gen.recapProportional")
            ? 8
            : recapFrameRange(
                archetype: .tripRecap, available: assets.count, storyFloor: 2
            ).lowerBound
        if cluster.lens == .trip, assets.count >= recapEntry {
            archetypes.append(.tripRecap)
        }
        // A vignette is one small moment: two selfies a month apart are not
        // a story, however few of them there are. And a vignette of ONE moment
        // is not a story either — see `drawFloor` (G4): the small answer is
        // three frames now, so a two-frame pool is never offered a montage or
        // a dump at all and stops paying for the variants it always lost.
        let clusterSpan = (assets.last?.creationDate.timeIntervalSince(
            assets.first?.creationDate ?? Date()
        )) ?? 0
        // A SHOOT IS A STORY AT TWO FRAMES (H1). The small-story floor of
        // three is right about pairs in general and wrong about this one
        // shape: a sitting whose survivors are DIFFERENT SHOTS is not a pair
        // of scraps, it is a photoshoot with two set-ups, and the floor was
        // refusing his Meta sign and his family at the door — every candidate
        // either event ever produced was a one-frame hero, because no story
        // archetype was offered at all.
        let poolIsShoot = isPhotoshoot(assets, context: context)
        let storyFloor = poolIsShoot
            ? 2
            : max(
                smallestStory,
                assets.count <= max(2, context.configuration.vignetteMaximumAssets)
                    && clusterSpan <= context.configuration.vignetteMaximumSpan
                    ? 2
                    : max(2, context.configuration.minimumStoryAssets)
            )
        PostGenerationTrace.log(
            cluster.id,
            "archetypes: assets=\(assets.count) story=\(storyAssets.count)"
                + " storyFloor=\(storyFloor) cohesion="
                + String(format: "%.2f", cohesionScore)
                + " worthiness=" + String(format: "%.2f", worthiness)
                + " lens=\(cluster.lens) exceptional=\(exceptional.count)"
                + (poolIsShoot ? " SHOOT shots=\(shootShots(assets, context: context).count)" : "")
        )
        if montageLenses.contains(cluster.lens), assets.count >= storyFloor {
            archetypes.append(.montage)
        }
        // A dump still asserts "one loose story". Calendar-bucket lenses must
        // not tell it: the anniversary lens groups by month+day across YEARS
        // by design (for then-and-now), and a cross-year cluster dumped a
        // saved 2024 football image into a 2025 family-trip post on a real
        // device. Season buckets similarly dumped renovation wiring next to
        // jet-ski photos from a different month.
        if montageLenses.contains(cluster.lens),
           assets.filter({ $0.mediaType != .video }).count >= storyFloor {
            archetypes.append(.photoDump)
        }
        // A burst may collapse to one keeper during dedupe, but that does not
        // make the keeper exceptional. Requiring the same quality/face/scene
        // bar as every other hero prevents ordinary or utility-like burst
        // frames from flooding the feed as single-image posts.
        // A lens-nominated single frame skips the exceptional-asset gate, which
        // is right for a family with a certificate and wrong for a parking lot.
        // Audited against the feed actually running on the device, the junk was
        // almost entirely here: a truck shot through a car window, an empty car
        // park under grey sky, a Fortnite screen Vision read as real grassland
        // (outdoor:0.77), a dark photo of a projected lecture slide. All rode
        // in as one-frame posts. So a hero must clear a bar, and a hero with
        // nobody in it must clear a much higher one — the difference between
        // an aurora over the bay (0.85) and a car park (0.75) is exactly this.
        // A bar for heroes that DO have a subject was measured too and dropped:
        // it cost six posts to remove two junk frames, because a person in the
        // frame is the lens's evidence and exposure adds nothing to it.
        let heroClearsBar: Bool
        if assets.count == 1, let signal = context.signals[assets[0].stableID],
           !EventWorthiness.countsPeople(signal),
           !CoreDedupePolicy.isExperienceMoment(signal) {
            // The probe's vouch is an alternative to the exposure bar, not a
            // replacement: the bar's original victims (a truck through a car
            // window, a Fortnite screen read as grassland) score high junk
            // probabilities and stay out, while the one kept frame of a quiet
            // week — too dark, nobody in it, unmistakably a memory — gets in
            // on the probe's word where its exposure number never could.
            let probeVouches = context.configuration.junkProbe.flatMap {
                probe -> Bool? in
                probe.probability(
                    embedding: signal.featureVector,
                    scalars: JunkProbe.assetScalars(asset: assets[0], signal: signal)
                ).map { $0 <= context.configuration.junkProbeKeepThreshold }
            } ?? false
            heroClearsBar = probeVouches
                || signal.aestheticScore
                >= context.configuration.heroSubjectlessMinimumAesthetic
        } else {
            heroClearsBar = true
        }
        if (!exceptional.isEmpty || lensNominatedMoment), heroClearsBar {
            archetypes.append(.heroShot)
        }
        if cluster.lens == .anniversary, distinctYears(assets, context: context) >= 2 {
            archetypes.append(.thenAndNow)
        }
        // seasonRecap KEEPS ITS ABSOLUTE TEN, alone among the recaps, and the
        // reason is not that ten is a good number — it is what a season recap
        // costs when it ships. Measured on his roll, lowering this floor lets
        // exactly ONE season recap through (an eleven-frame "2022 to 2023")
        // and the feed pays NINE POSTS for it: 134 -> 125, two of them
        // sub-scene chapters, and a dozen small day and outing tellings
        // swallowed into eleven- and fourteen-frame month aggregates.
        //
        // That is not a ranking accident, it is what the archetype IS. A trip
        // recap summarises ONE occasion and claims one occasion. A season is
        // not an occasion at all — it is a bucket of unrelated ones — so a
        // season recap claims a quarter of the year's tellings to print one
        // frame from each, and the occasions it claims are the posts. The
        // frame floor was never protecting the archetype from being small; it
        // was protecting the feed from the archetype, by accident.
        //
        // So the proportional arm goes to the recaps that summarise a single
        // occasion (`tripRecap`, `thenAndNow`) and not to this one. See
        // `recapFrameRange`. Behind `gen.recapProportional` like the rest.
        if cluster.lens == .season, assets.count >= 10 {
            archetypes.append(.seasonRecap)
        }

        let variantCount = min(3, max(2, context.configuration.variantsPerArchetype))
        var results: [PostCandidate] = []
        var usedAssetIDs: Set<String> = []
        for archetype in archetypes where requestedArchetype == nil
            || requestedArchetype == archetype {
            let minimumCohesion = context.configuration.archetypeMinimumCohesion[archetype] ?? 0
            guard cohesionScore >= minimumCohesion || archetype == .heroShot else { continue }
            let candidateAssets = archetype == .heroShot ? assets : storyAssets
            // Heroes rotate `ranked[variant % count]`, so variant count IS
            // the number of distinct frames that ever get a hero candidate.
            let archetypeVariantCount = archetype == .heroShot
                ? min(
                    6,
                    max(variantCount, context.configuration.heroVariantsPerCluster)
                )
                : variantCount
            for variant in 0..<archetypeVariantCount {
                let derivedSeed = context.baseSeed ^ ReplayMath.stableSeed(
                    cluster.id,
                    archetype.rawValue,
                    String(variant)
                )
                if let candidate = makeCandidate(
                    cluster: cluster,
                    archetype: archetype,
                    variant: variant,
                    seed: derivedSeed,
                    assets: candidateAssets,
                    avoiding: usedAssetIDs,
                    lengthRatio: requestedArchetype == nil ? 1.0 : 0.7,
                    context: context
                ) {
                    results.append(candidate)
                    usedAssetIDs.formUnion(candidate.orderedAssetIDs)
                    if Set(candidateAssets.map(\.stableID)).isSubset(of: usedAssetIDs) {
                        usedAssetIDs.removeAll(keepingCapacity: true)
                    }
                }
            }
        }
        return results
    }

    /// Deterministic 0...1 score of whether a cluster's subject matter belongs
    /// in a memories feed: people, experience-shaped scenes, quality mass, and
    /// user signals raise it; a membership dominated by utility subjects
    /// without people collapses it.
    static func clusterWorthiness(
        _ assets: [AssetRecord],
        context: PostGenerationContext
    ) -> Double {
        // One formula for events and clusters; EventWorthiness owns it.
        EventWorthiness.score(assets, signals: context.signals)
    }

    private static func generateHeroOnly(
        cluster: ClusterCandidate,
        assets: [AssetRecord],
        context: PostGenerationContext
    ) -> [PostCandidate] {
        generateInternal(
            cluster: cluster,
            requestedArchetype: .heroShot,
            context: context,
            skipWorthiness: true
        )
    }

    /// Frames still allowed to become a post all by themselves.
    ///
    /// Two independent tests, both keyed on the SHAPE the frame is about to
    /// take rather than on the frame's fate in the library:
    ///
    /// * `lonePostMinimumFaceArea` — has this frame earned a card? Measured
    ///   over the 123 one-frame occasions of the shipped feed, a face at
    ///   frame scale admits 32 at 72% `must`; the aesthetic arm beside it
    ///   admits 24 more at 8% `must` and scores AUC 0.518, chance. Failing
    ///   this does not delete the frame — with no `heroShot` candidate it
    ///   falls through to `fillLeftoverFrames` and ships in a grid.
    /// * `lonePostJunkThreshold` — a probe bar far below the library-wide
    ///   condemn bar, because refusing a card is reversible where dropping
    ///   an asset is not.
    /// * `lonePostLongSideBar` — can this frame FILL a card? A full-bleed
    ///   hero is drawn edge to edge, and a 1024-pixel picture cannot cover a
    ///   phone screen whatever it depicts. This asks nothing about meaning,
    ///   which is why it survives where semantic gating has not: it reads the
    ///   file's shape, and the pictures that arrive small are the ones the
    ///   owner ACQUIRED rather than took. The bar is relative to what a large
    ///   picture in THIS library looks like, so a library of uniformly small
    ///   photographs is not read as a library of thumbnails — see
    ///   `PostGenerationContext.lonePostLongSideBar`.
    /// * `lonePostMinimumPageFill` — the same question as the one above, asked
    ///   about SHAPE instead of about pixel count. See `pageFill(of:)`.
    ///
    /// All four return the input unchanged when disabled, and none condemns a
    /// frame the probe cannot score. A frame with no signals at all IS
    /// dropped, matching every other generation-side filter: unscored means
    /// unwalled, not innocent.
    ///
    /// The two geometric arms are DEMOTIONS and the pipeline now honours that
    /// literally — see `isPresentationDemoted`, which carries the frames they
    /// refuse into `fillLeftoverFrames`' grids. The probe arm is not a
    /// demotion and must not be treated as one: it is the only arm here that
    /// says anything is wrong with the picture.
    static func filteredForLonePost(
        _ assets: [AssetRecord],
        context: PostGenerationContext
    ) -> [AssetRecord] {
        // A download-session survivor never stands alone. Its pixels were
        // vouched, but a full-bleed lone card is the strongest claim the
        // feed makes about a frame — "this is a memory of yours" — and a
        // frame whose whole session says the file ARRIVED does not get to
        // make it. Riding beside real captures stays allowed; leading never.
        //
        // And a MICRO-CLIP never stands alone either: a video shorter than
        // `oneMomentSpan` — the same four seconds at which a whole post
        // collapses to one frame — is a shutter accident, and "august 9,
        // 2025" over 1.2 seconds of nothing was his exact exhibit. It may
        // still ride inside a multi-frame post, where stills carry the page.
        let assets = assets.filter { asset in
            if context.downloadSessionAssetIDs.contains(asset.stableID) {
                return false
            }
            if asset.mediaType == .video,
               asset.duration > 0,
               asset.duration < context.configuration.oneMomentSpan {
                return false
            }
            return true
        }
        let bar = context.configuration.lonePostJunkThreshold
        let faceArea = context.configuration.lonePostMinimumFaceArea
        // The absolute bar is a CEILING on a library-relative one, never a
        // floor. 1100 is a small fraction of this owner's own long side, so
        // the two agree here and refuse the identical lone cards. They stop
        // agreeing on a library whose camera is small, and there the absolute
        // form is a disaster: a 2009 roll shot at 640x480 has every frame
        // under 1100 and no lone card could ever be minted again — measured,
        // on the second test library, as 60 hero posts going to zero. The
        // same trap ate an earlier absolute size rule ("a real photo is about
        // four thousand pixels wide" condemned 39% of a 2007-2012
        // collection), which is why `isSavedMediaWithoutContext` carries
        // `typicalLongSide`; this reuses that lesson rather than relearning
        // it. The bar itself is computed in the context off the p90 of the
        // library's own long edges, NOT the median: dedupe collapses bursts,
        // and this owner's bursts are his full-size camera frames, so the
        // surviving median sits far below what the camera actually produces.
        let longSide = context.lonePostLongSideBar
        let fill = context.configuration.lonePostMinimumPageFill
        guard bar < 1 || faceArea > 0 || longSide > 0 || fill > 0 else {
            return assets
        }
        func admitted(aspectArm: Bool) -> [AssetRecord] {
        return assets.filter { asset in
            // The geometry tests run before the signal lookup on purpose: they
            // are facts about the file, available with no Vision pass at all,
            // and they must hold on a device mid-index exactly as they hold
            // here.
            if failsLonePostGeometry(
                asset, context: context, aspectArm: aspectArm
            ) { return false }
            // THE INTEREST FLOOR. A lone card is the strongest claim the feed
            // can make about a photograph, and this is the only arm here that
            // asks whether the picture has a subject at all — the geometric
            // arms ask whether it can fill a page and the probe arm asks
            // whether it is clutter. See `PostGenerationContext.pageAnchorEligible`.
            if !RuleSwitches.isDisabled("assembly.interestFloorLone"),
               !context.pageAnchorEligible.contains(asset.stableID) {
                return false
            }
            guard let signal = context.signals[asset.stableID] else { return false }
            if faceArea > 0,
               !signal.faceRects.contains(where: { $0.width * $0.height >= faceArea }) {
                return false
            }
            guard bar < 1, let probe = context.configuration.junkProbe else {
                return true
            }
            let scalars = JunkProbe.assetScalars(asset: asset, signal: signal)
            guard let score = probe.probability(
                embedding: signal.featureVector, scalars: scalars
            ) else { return true }
            guard score >= bar else { return true }
            // …AND A CONVICTION A MISSING HEADER BOUGHT IS NOT A CONVICTION.
            //
            // The wall three hundred lines up was re-founded so that a clip
            // is condemned only by what SPEAKS. This bar was the same
            // conviction arriving one stage later wearing a probability: the
            // probe's last scalar IS the camera header, and the owner's 78
            // seconds of a 10cc concert scores **0.323** against this 0.30
            // bar almost entirely because that scalar reads 0.0. Refusing it
            // a page is not the reversible demotion this filter is priced
            // for, either — it was the only thing he filmed that night, so
            // the page is the whole memory.
            //
            // So the model is asked the same question with the absence taken
            // out of the evidence (`probabilityWithoutTheHeader`), and the
            // frame keeps its card only when the conviction evaporates. What
            // survives is the pixels convicting, which is a witness.
            //
            // MEASURED, on the 214 clips that reach this filter: 92 are
            // convicted here and 9 stop being convicted with the header
            // question withdrawn. The concert goes 0.323 -> 0.093. The
            // television broadcast two lines below it in the same admitted
            // set does NOT (0.692 -> 0.455), the streamer split-screen does
            // not (0.739 -> 0.513), and neither saved TikTok comes close
            // (0.96 -> 0.90). All four were rendered and looked at.
            //
            // Both halves have to hold: nothing may ACCUSE the clip either —
            // a screen recording, a stated save, chrome on the frame — so a
            // witness the wall already owns still meets this bar exactly as
            // before. Everything else here stands untouched: the geometric
            // arms, the interest floor, the micro-clip floor, and the
            // publication verdict that judges the post this becomes.
            if asset.mediaType == .video,
               !RuleSwitches.isDisabled("wall.clipJunkNeedsEvidence"),
               !CoreDedupePolicy.clipStatesAcquisition(
                   asset,
                   signal: signal,
                   configuration: context.configuration,
                   // The roll's attested-name index lives at the vision wall,
                   // which already ran the witness against this clip. Absent
                   // here it withholds one of the three witnesses rather than
                   // inventing an answer — the same default the wall's own
                   // parameter carries.
                   speaksOnlyUnattestedNames: false
               ),
               let withheld = probe.probabilityWithoutTheHeader(
                   embedding: signal.featureVector, scalars: scalars
               ),
               withheld < bar {
                return true
            }
            return false
        }
        }
        let strict = admitted(aspectArm: true)
        // THE SHAPE ARM NEVER EMPTIES THE POOL. It says "not THIS frame as the
        // whole page", which is only true when the cluster holds another
        // frame to promote — the same principle the junk arm already runs on
        // ("it filters the POOL rather than vetoing the candidate"). Applied
        // absolutely it stops being a demotion and becomes a deletion:
        // measured on the reference roll, one must cluster and two covered
        // clusters whose every hero-eligible frame is wide shipped nothing at
        // all. A letterboxed hero is worse than a normal page and better than
        // no page.
        if !strict.isEmpty { return strict }
        // Narrowing the readmission to one-frame pools ("a cluster of three
        // 16:9 clips is a carousel, not a letterboxed hero") was tried and
        // costs exactly what the absolute rule costs — 333 must to 332, 549
        // to 547, candidates 1227 to 1209. Every all-wide pool on this roll
        // holds more than one frame and still has no other telling that wins.
        // Re-run it before re-buying the idea.
        return admitted(aspectArm: false)
    }

    /// Does this frame name something to LOOK at?
    ///
    /// The scene-worthiness arm of the interest floor, and deliberately the
    /// smallest vocabulary that does the job: people, an animal, an occasion,
    /// or a place. Not a junk test — a frame that fails this is not clutter,
    /// it is simply not a whole page, and it still ships inside grids and
    /// carousels. That distinction is why this may read labels at all: the
    /// doctrine forbids CONDEMNING by semantics, and this condemns nothing.
    ///
    /// The four all-junk pages of the reference feed fail every arm — a
    /// showroom sofa (`structure/furniture/sofa`, people 0.49), an unmade bed
    /// (`bedding/housewares/pillow`), a sink and a plate (`utensil/tableware`),
    /// and three build-site frames whose sky is real but whose subject is a
    /// doorway (`conveyance/portal`, `structure/wood_processed`). The last of
    /// those is why the place arm is void inside a documentation scene: a
    /// building site photographed under an open sky is still a building site,
    /// and `outdoor:0.78` is not what the picture is about.
    ///
    /// COST, measured on the reference feed's 70 single-frame posts: it
    /// refuses both hand-labelled `never` heroes and five `nice` ones — a
    /// blanket, a cushion, a painting on a living-room wall, a pool through a
    /// window and a porthole. All five are demotions: they lose the page, not
    /// the feed.
    static func namesSomethingToLookAt(_ signal: VisionSignals) -> Bool {
        func confidence(_ names: Set<String>) -> Double {
            signal.sceneLabels.reduce(0) { best, entry in
                names.contains(CoreDedupePolicy.normalizedLabel(entry.label))
                    ? max(best, entry.confidence)
                    : best
            }
        }
        // Somebody in the frame, even when no face is detected: backs turned,
        // too far away, or moving. Six of the reference feed's faceless heroes
        // are people-led and four of those are hand-labelled `must`.
        if confidence(["people", "adult", "child", "teen", "baby", "crowd"])
            >= 0.55 {
            return true
        }
        // An animal, at a low bar on purpose. A white dog lost in a white
        // blanket comes back `animal:0.33`, and it is still a photograph of
        // the dog.
        if confidence([
            "animal", "canine", "dog", "cat", "mammal", "pet", "bird",
            "rabbit", "rodent", "horse", "fish", "reptile"
        ]) >= 0.30 {
            return true
        }
        // An occasion. The same vocabulary the aesthetic floor already trusts
        // to keep dark concert frames.
        if CoreDedupePolicy.isExperienceMoment(signal) { return true }
        // A place. An unmistakable one settles it: a view through a window is
        // still a view, and refusing `outdoor:0.93` a page cost a porthole
        // over open water and a pool at dusk, both hand-labelled `nice`.
        // Below that, documentation wins the tie — a building site
        // photographed under an open sky is still a building site, and
        // `outdoor:0.66` behind a doorway is not what the picture is about.
        let place = confidence(CoreDedupePolicy.naturalSceneLabels)
        if place >= 0.70 { return true }
        if place >= 0.50 {
            return !EventWorthiness.isDocumentationScene(signal, strict: false)
        }
        return false
    }

    /// The share of a full-bleed page a frame covers once it is aspect-fitted
    /// into it, drawn against the 9:16 the feed actually uses. `1` means the
    /// picture covers the screen; `0.32` means two thirds of the page is the
    /// blurred backplate and only a third of it is the photograph.
    ///
    /// A fact about the file, like the long-side test beside it, and the same
    /// question asked about shape rather than about pixel count: CAN this
    /// frame be the whole page. It happens to be a provenance test too, and
    /// for a sharper reason than the pixel one — **16:9 is a screen's aspect,
    /// not a camera's.** His stills are 4:3 and 3:2; what arrives at 16:9 and
    /// wider is video, screen capture, and stitched panorama.
    static func pageFill(of asset: AssetRecord) -> Double? {
        let width = Double(asset.pixelWidth), height = Double(asset.pixelHeight)
        guard width > 0, height > 0 else { return nil }
        let page = 9.0 / 16.0
        let aspect = width / height
        return aspect > page ? page / aspect : aspect / page
    }

    /// Whether a frame fails one of the two GEOMETRIC arms of the lone-post
    /// filter — too few pixels to cover a page, or the wrong shape to cover
    /// one. Split out from `filteredForLonePost` because these two arms, and
    /// only these two, are demotions that `fillLeftoverFrames` must honour.
    static func failsLonePostGeometry(
        _ asset: AssetRecord,
        context: PostGenerationContext,
        aspectArm: Bool = true
    ) -> Bool {
        let longSide = context.lonePostLongSideBar
        if longSide > 0, max(asset.pixelWidth, asset.pixelHeight) > 0,
           max(asset.pixelWidth, asset.pixelHeight) < longSide {
            return true
        }
        let minimumFill = context.configuration.lonePostMinimumPageFill
        if minimumFill > 0, let fill = pageFill(of: asset), fill < minimumFill {
            return true
        }
        // THE SHAPE OF THE FILE, WHICH NO STAGE HAS EVER READ.
        //
        // `pixelWidth`/`pixelHeight` have been on every `AssetRecord` since
        // the beginning and not one archetype decision anywhere consulted
        // them. The reference feed shipped nine full-bleed heroes that are
        // 16:9 clips and panoramas up to 3.59:1 — drawn edge to edge on a
        // 9:16 page, a 3.59:1 photograph covers a fifth of the screen and the
        // rest is a blurred plate of itself. The eye's verdict on the audited
        // sheet was "grey mush".
        //
        // A DEMOTION, like the two arms above and for the same reason: the
        // frame is not in doubt, only the claim that it is a whole page.
        // `isPresentationDemoted` carries it into `fillLeftoverFrames`, where
        // it lands in a grid or a carousel and its crop is honest. Wide
        // frames tell well beside other frames; they just cannot be the page.
        //
        // WIDTH OVER HEIGHT, not the long side over the short one. The page is
        // portrait, so a TALL frame fills it and is merely cropped; only a
        // wide one leaves the page empty. Reading the long side would demote
        // every 9:19.5 phone frame in the roll for a defect it does not have.
        let maximumAspect = context.configuration.heroMaximumAspect
        if aspectArm, maximumAspect > 0,
           !RuleSwitches.isDisabled("assembly.heroAspect"),
           asset.pixelWidth > 0, asset.pixelHeight > 0,
           Double(asset.pixelWidth) / Double(asset.pixelHeight) > maximumAspect {
            return true
        }
        return false
    }

    /// A frame the lone-post filter refused on PRESENTATION grounds alone: it
    /// cannot be the whole page, and nothing about it is otherwise in doubt.
    ///
    /// This is what makes the geometric bars affordable. `filteredForLonePost`
    /// has always documented its refusals as demotions — "does not delete the
    /// frame … falls through to `fillLeftoverFrames` and ships in a grid" —
    /// and that claim was false: the sweep admits only `p < 0.5`, and a frame
    /// alone on its day needs `p < 0.2`, so a demoted frame between those
    /// bars landed nowhere at all. A demotion that lands nowhere is a
    /// deletion, and it is the reason every previous attempt to raise this
    /// bar traded memories for junk at nine to one.
    ///
    /// The probe arm is deliberately excluded. A frame the probe put above
    /// `lonePostJunkThreshold` was not demoted, it was doubted, and rescuing
    /// it here would undo the one arm that is actually about the picture.
    /// Since that bar sits at 0.30 and the sweep's own filter at 0.50, every
    /// frame this admits is one the probe already leans `memory` about.
    static func isPresentationDemoted(
        _ asset: AssetRecord,
        context: PostGenerationContext
    ) -> Bool {
        guard failsLonePostGeometry(asset, context: context)
                || !context.pageAnchorEligible.contains(asset.stableID)
        else { return false }
        let bar = context.configuration.lonePostJunkThreshold
        guard bar < 1, let probe = context.configuration.junkProbe,
              let signal = context.signals[asset.stableID] else { return true }
        guard let score = probe.probability(
            embedding: signal.featureVector,
            scalars: JunkProbe.assetScalars(asset: asset, signal: signal)
        ) else { return true }
        return score < bar
    }

    private static func makeCandidate(
        cluster: ClusterCandidate,
        archetype: PostArchetype,
        variant: Int,
        seed: UInt64,
        assets: [AssetRecord],
        avoiding usedAssetIDs: Set<String>,
        // Refresh re-cuts one telling and must clear a 40% media-novelty bar
        // against what shipped: a post that already holds three quarters of
        // its pool leaves no distinct second cut, so re-tellings draw shorter.
        lengthRatio: Double = 0.75,
        context: PostGenerationContext
    ) -> PostCandidate? {
        var generator = ReplaySeededGenerator(seed: seed)
        let fullPool: [AssetRecord]
        if archetype == .photoDump {
            // A video-heavy occasion is told with its motion: shipping the
            // concert as a stills-only dump while 27 crowd videos sit in the
            // pool is the feed hiding the night's best material. The montage
            // variant carries the videos and should win uncontested.
            let videos = assets.filter { $0.mediaType == .video }
            if videos.count >= 6,
               videos.count * 10 >= assets.count * 4 {
                return nil
            }
            fullPool = assets.filter { $0.mediaType != .video }
        } else if archetype == .heroShot {
            let exceptional = exceptionalAssets(assets, context: context)
            let candidates = exceptional.isEmpty ? assets : exceptional
            // THE BAR MOVES WITH THE SHAPE. `heroShot` is the one archetype
            // that renders as a single full-bleed card, so this frame is not
            // *in* the post, it *is* the post — and the junk rate here is
            // 13.3% against 2.5% inside multi-frame posts on the reference
            // feed. The library-wide condemn bar cannot be lowered to reach
            // that: dropping an asset at the source is irreversible and
            // costs it every post it might have joined. Refusing it a lone
            // card is not, so this bar is priced for recall instead, and it
            // filters the POOL rather than vetoing the candidate — a cluster
            // holding a cleaner frame promotes that one and keeps its post.
            //
            // Applied whoever is in the frame. The existing `heroClearsBar`
            // test above consults the probe only for lone frames with no
            // person and no experience label; 11 of the reference feed's 15
            // junk lone frames have faces (a press photo of a match, a
            // lecturer at a podium, a snapshot of a screen with someone
            // beside it) and so were never asked about at all.
            fullPool = filteredForLonePost(candidates, context: context)
            if fullPool.isEmpty {
                PostGenerationTrace.log(
                    cluster.id, "heroShot v\(variant): NIL lonePostJunkBar"
                )
                return nil
            }
        } else {
            fullPool = assets
        }
        // Size the post by how many assets actually clear the quality floor.
        // Selection used to abandon the floor whenever the pool was short,
        // which padded thin clusters with the library's weakest frames; now a
        // cluster that cannot fill an archetype honestly does not tell it.
        // Experience moments (dark concert crowds, fireworks) pass on context:
        // the same frames the aesthetic model grades as failed landscapes are
        // the ones that make the night's story worth telling.
        // TRIED AND REVERTED (measure before re-buying): waiving the quality
        // floor for `:residue` clusters — they are the probe-vouched
        // below-median remainder by construction, and the floor zeroed a
        // quarter of eight vouched strays (nine labelled musts died
        // unoffered). But the waiver bought only +1 cluster on the real roll
        // (+1 junk), and on sparse synthetic rolls the freed day-lens dumps
        // flooded the opening five and FAILED replay-eval's lens-diversity
        // gate in two scenarios. If those strays are worth saving, the fix
        // is an opening-aware rank demotion for residue posts, not a floor
        // waiver.
        let probeQualifiedPool = archetype == .heroShot
            ? fullPool
            : fullPool.filter {
                // Signal-less assets fail CLOSED, like every generation-side
                // filter (the fillLeftoverFrames leak shipped because one
                // path failed open). An unscored frame cannot be probed,
                // quality-checked, or dupe-swept, so it has no business in a
                // story pool — and its presence silently disabled the
                // pool-probe veto, which requires a score for every member.
                guard let signal = context.signals[$0.stableID] else {
                    return false
                }
                // E8 NOTE: a worthiness-based floor here was measured and
                // REVERTED — the head scores must-ness, and flooring pools
                // on must-ness deletes nice content by construction (nice
                // collapsed 81%→48%). Floors belong to junk-ness; ordering
                // belongs to the head.
                return signal.aestheticScore >= context.libraryQualityFloor
                    || CoreDedupePolicy.isExperienceMoment(signal)
                    // People together outrank exposure here for the same
                    // reason they do at the junk wall: surviving the wall is
                    // pointless if the quality floor then makes the frame
                    // unselectable, which is what kept a night concert clip of
                    // three friends (aesthetic 0.10) out of every pool.
                    || signal.faceCount >= 2
            }
        // A two-frame evening is a vignette, and vignettes are real posts —
        // the Meta-HQ visit and a bowling night produced nothing for months
        // because eligibility demanded four frames. But ONLY genuinely small
        // occasions may tell small: for a rich pool the full floor stands, so
        // a leftover variant of a 50-frame concert cannot finish as a
        // two-frame scrap.
        let occasionSpan = (assets.last?.creationDate.timeIntervalSince(
            assets.first?.creationDate ?? Date()
        )) ?? 0
        let occasionIsSmall = assets.count
            <= max(2, context.configuration.vignetteMaximumAssets)
            && occasionSpan <= context.configuration.vignetteMaximumSpan
        // ONE FLOOR, ASKED ONCE. The draw floor and the pool floor used to be
        // two numbers that disagreed by construction (2 here, `drawFloor`
        // there), and a 2-frame pool therefore drew a target of 2 and shipped
        // WITHOUT the draw floor ever being consulted — the branch that reads
        // it only runs when the caps hand back FEWER frames than the target.
        // That is how ~50 of his 103 posts came to be `n <= 2`. See G4.
        // A SHOOT DRAWS ITS SHOTS (H1). The floor above is the answer to "how
        // small may a story be", and three is right for a pair of scraps and
        // wrong for a sitting whose two frames are two SET-UPS. The floor and
        // the draw are one number by design, so the shoot has to be said in
        // both places or the archetype is offered and then starved.
        let effectiveStoryFloor = isPhotoshoot(assets, context: context)
            ? 2
            : max(
                drawFloor(
                    archetype: archetype,
                    occasionIsSmall: occasionIsSmall,
                    clusterID: cluster.id,
                    configuration: context.configuration
                ),
                occasionIsSmall
                    ? 2
                    : max(2, context.configuration.minimumStoryAssets)
            )
        // THE UNSURE CAP. A frame the probe convicted with nothing to
        // corroborate it keeps every post it might have joined — that is the
        // whole reason it was not condemned — but it joins LAST. A story that
        // can be told without it is told without it; only a pool that would
        // fall below its own floor reaches for one. Measured on the reference
        // roll this is what the doctrine's rescue costs and recovers: 308
        // frames become UNSURE, and without this cap six of them (a doorway
        // and five shots of shoes, all his own camera, all hand-labelled
        // `never`) ride into stories they were not needed for.
        let qualifiedPool: [AssetRecord]
        if context.unsureAssetIDs.isEmpty {
            qualifiedPool = probeQualifiedPool
        } else {
            let confident = probeQualifiedPool.filter {
                !context.unsureAssetIDs.contains($0.stableID)
            }
            qualifiedPool = confident.count >= effectiveStoryFloor
                    || RuleSwitches.isDisabled("assembly.unsureFloorRelief")
                ? confident
                : probeQualifiedPool
        }
        let target = targetCount(
            for: archetype,
            available: qualifiedPool.count,
            storyFloor: effectiveStoryFloor,
            lengthRatio: lengthRatio
                * lengthAliveness(qualifiedPool, context: context),
            configuration: context.configuration,
            generator: &generator
        )
        let unusedPool = qualifiedPool.filter { !usedAssetIDs.contains($0.stableID) }
        let pool = unusedPool.count >= target ? unusedPool : qualifiedPool
        PostGenerationTrace.log(
            cluster.id,
            "\(archetype) v\(variant): full=\(fullPool.count)"
                + " qualified=\(qualifiedPool.count) pool=\(pool.count)"
                + " target=\(target) floor=\(effectiveStoryFloor)"
                + " qualityFloor=\(String(format: "%.2f", context.libraryQualityFloor))"
        )
        guard target > 0, pool.count >= target else {
            PostGenerationTrace.log(cluster.id, "\(archetype) v\(variant): NIL pool<target")
            return nil
        }
        // TWO GATES STOOD TRIAL HERE AND WERE EXECUTED (2026-08-03 rules-on-
        // trial ablation — measure before re-adding either):
        //
        // 1. The pool-spread gate ("every member is the same scene → hero,
        //    not story"). Deleting it: +1 cluster, junk unchanged. Its job is
        //    done better by the greedy dupe sweep, the scene caps and the
        //    pool probe veto.
        // 2. The single-subject-faceless gate ("five couch closeups of the
        //    dog / five buffet trays are documentation"). Deleting it:
        //    +12 clusters at ZERO junk cost — it was refusing a whole zoo
        //    day (penguin, meerkat, white tiger) and honest year-of-the-dog
        //    collections, while the junk it once stopped is now caught by
        //    the pool probe veto and the recurring-subject collection. The
        //    same test still guards the loose-ends fill path, where it keeps
        //    earning its place.
        // Held-out 2023 moved with the tuned window (81→84% overall) and the
        // hybrid roll stayed at zero junk leakage.
        if archetype == .montage || archetype == .photoDump,
           !RuleSwitches.isDisabled("gen.staticRetake"),
           isStaticRetakeSeries(pool, context: context) {
            PostGenerationTrace.log(
                cluster.id, "\(archetype) v\(variant): NIL staticRetakeSeries"
            )
            return nil
        }
        // Accidental-capture series are invisible to every per-frame wall —
        // the pocket shots scored 0.708 aesthetic and shipped as a real post
        // captioned "textures" — but the probe half-suspects every frame,
        // and a POOL whose mean probe leans junk is not a story. Measured on
        // frames and reconstructed pools of the real device feed: mean ≥0.55
        // kills exactly that post, nothing else. Threshold ≥1 disables.
        if archetype == .montage || archetype == .photoDump,
           !RuleSwitches.isDisabled("gen.poolProbeVeto"),
           let probe = context.configuration.junkProbe,
           context.configuration.poolJunkProbeVetoThreshold < 1 {
            var scores: [Double] = []
            for asset in pool {
                guard let signal = context.signals[asset.stableID],
                      let score = probe.probability(
                          embedding: signal.featureVector,
                          scalars: JunkProbe.assetScalars(asset: asset, signal: signal)
                      ) else { continue }
                scores.append(score)
            }
            if scores.count == pool.count, !scores.isEmpty,
               scores.reduce(0, +) / Double(scores.count)
                   >= context.configuration.poolJunkProbeVetoThreshold {
                PostGenerationTrace.log(
                    cluster.id, "\(archetype) v\(variant): NIL poolProbeVeto"
                )
                return nil
            }
        }
        var selected: [AssetRecord]
        if archetype == .thenAndNow {
            selected = selectThenAndNow(pool, variant: variant, context: context)
            if selected.count != target {
                selected = selectThenAndNow(qualifiedPool, variant: variant, context: context)
            }
        } else if archetype == .heroShot {
            let ranked = pool.sorted(by: qualityOrder(context: context))
            selected = ranked.isEmpty ? [] : [ranked[variant % ranked.count]]
        } else {
            // The occasion's longest deliberate experience recording is the
            // anchor of its montage, not a candidate: an 80-second concert
            // crowd video is the single most rewatchable artifact of the
            // night, and every aesthetic-driven path (greedy quality terms,
            // variant scoring, scene caps) systematically trades it for a
            // prettier 3-second clip of the same moment. The anchor comes
            // from the FULL qualified pool, ignoring variant avoidance —
            // every variant carries it, so the ranker cannot select its way
            // back to an anchor-free cut.
            var pinned: [AssetRecord] = []
            if archetype == .montage,
               let anchor = qualifiedPool
                   .filter({ asset in
                       guard asset.mediaType == .video,
                             asset.duration >= 30,
                             let signal = context.signals[asset.stableID]
                       else { return false }
                       return CoreDedupePolicy.isExperienceMoment(signal)
                   })
                   .max(by: { $0.duration < $1.duration }) {
                pinned = [anchor]
            }
            selected = greedySelect(
                count: target,
                from: pool,
                cluster: cluster,
                archetype: archetype,
                variant: variant,
                seed: seed,
                pinned: pinned,
                context: context
            )
            // THE REDUNDANCY LEDGER — what the post-hoc caps actually delete.
            //
            // The selector draws for coverage, diversity and quality and
            // explicitly defers redundancy ("the caps below handle it"), then
            // SEVEN sequential passes delete from its answer. Nothing counted
            // the bill until this line: `REPLAY_SWEEP_CAPS=1` prints one row per
            // drawn post so the median frames a cap deletes can be read off a
            // real roll rather than argued about. It is an instrument, not a
            // rule — zero cost when the variable is unset.
            let capsLedger = ProcessInfo.processInfo
                .environment["REPLAY_SWEEP_CAPS"] != nil
            let drawn = selected.count
            var capBill: [String] = []
            func priced(
                _ name: String,
                _ apply: ([AssetRecord]) -> [AssetRecord]
            ) {
                let before = selected.count
                selected = apply(selected)
                if capsLedger { capBill.append("\(name)=\(before - selected.count)") }
            }
            let keep = Set(pinned.map(\.stableID))
            // The third near-identical posing shot never adds anything but
            // fatigue: six same-pose Rockefeller frames shipped as one
            // "montage". Each scene keeps its best few frames only.
            priced("scene") {
                capFramesPerScene($0, alwaysKeep: keep, context: context)
            }
            priced("pose") {
                capPoseSessions($0, alwaysKeep: keep, context: context)
            }
            priced("visibleDupe") {
                capVisibleDuplicates($0, alwaysKeep: keep, context: context)
            }
            // ONE MOMENT, SEVERAL FILES — see `AssetCopies`. This runs after
            // the embedding-based collapses precisely because it is the class
            // they cannot see: a resize moves a SigLIP vector further than a
            // person moves between two shutter presses, so a 2x derivative
            // shipped beside its original on the same tiled page.
            priced("fileCopy") {
                collapseFileCopies($0, alwaysKeep: keep, context: context)
            }
            priced("rapid") {
                capRapidSequences($0, alwaysKeep: keep, context: context)
            }
            priced("oneMoment") {
                capSingleMomentPosts($0, alwaysKeep: keep, context: context)
            }
            priced("video") {
                capVideosPerPost(
                    $0, alwaysKeep: keep, clusterID: cluster.id, context: context
                )
            }
            if capsLedger {
                print(
                    "CAPS \(cluster.id) \(archetype) v\(variant)"
                        + " target=\(target) drawn=\(drawn)"
                        + " " + capBill.joined(separator: " ")
                        + " kept=\(selected.count)"
                )
            }
            // A post whose whole span is one rapid sequence is not a story,
            // it is one moment — and shipping it as several frames advertises
            // a story and delivers a duplicate. "Two frames from one
            // Saturday" was one kiss photographed twice, two seconds apart;
            // "Kids, all of it" was one picture shown twice. The embedding
            // calls these frames different, because a kiss landing and a kiss
            // landed genuinely are different pixels — but no reader
            // experiences them as two moments. Time settles what the
            // embedding cannot, so this test deliberately uses no distance at
            // all: one beat of the clock, one frame. The single best frame
            // stands alone, which is a stronger post than its own echo.
            if selected.count > 1, archetype != .thenAndNow,
               let first = selected.map(\.creationDate).min(),
               let last = selected.map(\.creationDate).max(),
               last.timeIntervalSince(first)
                   <= context.configuration.oneMomentSpan {
                let keeper = selected.max {
                    context.frameWorth($0.stableID) < context.frameWorth($1.stableID)
                }
                if let keeper { selected = [keeper] }
            }
            // A recap is one frame per occasion, across many occasions.
            // Embedding distance cannot see that four couch closeups of the
            // dog are one evening (fur fills the frame differently every
            // time), but the event map can: sample each event's best frame,
            // and a season with fewer than eight worthy moments has no recap
            // to tell — its events are told as stories and heroes instead.
            if archetype == .seasonRecap || archetype == .tripRecap,
               !context.events.isEmpty {
                var eventByAssetID: [String: String] = [:]
                for event in context.events {
                    for assetID in event.assetIDs {
                        eventByAssetID[assetID] = event.id
                    }
                }
                var bestPerEvent: [String: AssetRecord] = [:]
                for asset in selected {
                    let key = eventByAssetID[asset.stableID] ?? asset.stableID
                    let incumbent = bestPerEvent[key]
                    let lhs = context.signals[asset.stableID]?.aestheticScore ?? 0
                    let rhs = incumbent.flatMap {
                        context.signals[$0.stableID]?.aestheticScore
                    } ?? -1
                    if incumbent == nil || lhs > rhs {
                        bestPerEvent[key] = asset
                    }
                }
                selected = selected.filter { asset in
                    bestPerEvent[
                        eventByAssetID[asset.stableID] ?? asset.stableID
                    ]?.stableID == asset.stableID
                }
                // THE THIRD FLOOR, and the one that actually did the killing.
                // Two absolute eights were found and lifted above — the
                // archetype entry count and the frame range — and `tripRecap`
                // STILL minted no candidate, because this line asks for eight
                // AFTER the collapse to one frame per event. That is not a
                // frame count at all, it is a demand for eight capture events,
                // and his trips do not have eight: measured on his roll,
                // 2023-12-26 spans 7 events, 2023-05-25 spans 4. Every trip he
                // has ever taken died on the same line, which is why the
                // archetype reads as dead code rather than as a bad post.
                //
                // A trip with five occasions in it has a five-occasion recap;
                // that is the whole trip told, not a truncated version of a
                // bigger one. The floor that belongs here is the same one the
                // frame range uses — where a recap stops being a recap — so
                // there is one number, discovered once, applied at all three
                // ends. Behind `gen.recapProportional`.
                //
                // `seasonRecap` is not admitted to the change — see the
                // season entry gate and `recapFrameRange` for the nine posts
                // that cost.
                let momentFloor = RuleSwitches.isDisabled("gen.recapProportional")
                    || archetype == .seasonRecap
                    ? 8
                    : recapMomentFloor(storyFloor: effectiveStoryFloor)
                if selected.count < momentFloor {
                    PostGenerationTrace.log(
                        cluster.id,
                        "\(archetype) v\(variant): NIL recapMoments"
                            + " \(selected.count)<\(momentFloor)"
                    )
                    return nil
                }
            }
            // A recap spans events by design, but "spans" must not mean
            // "unrelated": a shipped autumn recap was three home evenings
            // plus sleeping-dog closeups, a winter one mixed a newborn with
            // fighter jets — its own subhead read "seven frames of canine,
            // material, and textile". When the chosen frames measure as
            // mutually unrelated, there is no season story to tell. This
            // runs before ANY return path — the collapse-shrunken early
            // return below once bypassed it and shipped exactly that soup.
            if archetype == .seasonRecap || archetype == .tripRecap,
               let spread = medianPairwiseDistance(selected, context: context),
               spread > context.configuration.recapMaximumSpread {
                return nil
            }
            // A story is several distinct moments. Every visually-verified
            // good story measured >= 4 distinct scenes; every "re-takes of
            // one pose" fake measured <= 2. Skipped when vectors cannot
            // support the judgment (sceneGroups returns nil).
            // Roughly half the frames must be distinct scenes, capped at the
            // configured minimum. A portrait session — five frames of the same
            // two people in the same doorway, different expressions — is a
            // real story that the flat "four distinct scenes" bar deleted,
            // sending the day out as two lone heroes instead. Re-take fakes
            // are caught by the static-camera rule above, which is a much
            // sharper instrument than counting scenes.
            // "Distinct moments" cannot mean "different places". A portrait
            // session is five frames of the same two people in one doorway
            // with different expressions — on a social feed that is an
            // ordinary carousel, and demanding that half the frames be
            // separate scenes deleted it: a ten-frame family portrait session
            // shipped as a single hero, and a twelve-frame afternoon as three
            // unrelated one-frame posts. True near-duplicates are already gone
            // by this point (dedupe) and re-take fakes are caught by the
            // static-camera rule, so scene variety is not asked to prove a
            // post is real. It is asked only to justify LENGTH: a long post
            // must show something new every few frames, a short one need not.
            if archetype == .montage || archetype == .photoDump,
               !RuleSwitches.isDisabled("gen.sceneLengthJustification"),
               let groups = sceneGroups(selected, context: context),
               groups.count * context.configuration.sceneGroupFramesEach
                   < selected.count {
                return nil
            }
            // Near-dupe collapse may leave fewer distinct frames than the
            // drawn target. A shrunken-but-floored story beats padding with
            // lookalikes and beats vanishing (four distinct dog frames are a
            // post; seven near-identical ones were the bug).
            // The caps above (per-scene, per-pose-session, per-video) routinely
            // hand back fewer frames than the target drew, and the floor then
            // decided whether that was a story or nothing at all. Held at the
            // full story minimum it chose nothing far too often: a five-frame
            // portrait session capped to three was refused outright and the
            // day went out as one lone hero. Three frames is a carousel, and
            // a shrunken-but-honest post beats a vanished occasion — the floor
            // that matters is the one that stops a rich pool finishing as a
            // scrap, and `target` already carries that.
            // A kind of a partition tells small for the same reason a vignette
            // does, and for one more the vignette does not have — see
            // `drawFloor`.
            let floor = drawFloor(
                archetype: archetype,
                occasionIsSmall: occasionIsSmall,
                clusterID: cluster.id,
                configuration: context.configuration
            )
            PostGenerationTrace.log(
                cluster.id,
                "\(archetype) v\(variant): after caps selected=\(selected.count)"
                    + " target=\(target) floor=\(floor)"
            )
            // NOTE (measured, do not re-buy): a "twin pair" refusal was tried
            // here — refuse 2-frame posts whose frames sit within the dupe
            // scale (<0.30). It fired ZERO times: the greedy sweep already
            // collapses sub-0.30 pairs to a below-floor single, and every
            // visually twin-looking pair in the rendered feed measured ABOVE
            // 0.6 — past genuinely-different pairs like walk+swim at 0.53.
            // The Vision print cannot rank same-moment-ness at pair scale,
            // so no distance threshold separates the padding pair from the
            // real one. If pair fatigue needs solving it needs a pixel-level
            // signal, not this embedding.
            if selected.count < target, selected.count >= floor {
                return finishCandidate(
                    selected, cluster: cluster, archetype: archetype,
                    variant: variant, seed: seed, context: context
                )
            }
        }
        guard selected.count == target else {
            // Degrading a below-floor story to a hero was tried here and
            // reverted: every collapsed variant minted another hero, the
            // hero-fraction cap then blocked 800+ candidates, and the feed
            // LOST fifty posts. A vanished variant is cheaper than a flood.
            PostGenerationTrace.log(
                cluster.id,
                "\(archetype) v\(variant): NIL belowFloor selected=\(selected.count)"
                    + " target=\(target)"
            )
            return nil
        }
        return finishCandidate(
            selected, cluster: cluster, archetype: archetype,
            variant: variant, seed: seed, context: context
        )
    }

    /// Greedy scene grouping: frames within `sceneGroupDistance` of a group's
    /// first member share that scene. Returns nil when vectors cannot support
    /// the judgment (fewer than 3 real vectors) — callers fail open.
    private static func sceneGroups(
        _ assets: [AssetRecord],
        context: PostGenerationContext
    ) -> [[AssetRecord]]? {
        let vectored: [(AssetRecord, [Double])] = assets.compactMap { asset in
            guard let vector = context.signals[asset.stableID]?.featureVector,
                  vector.count >= 16 else { return nil }
            return (asset, vector)
        }
        guard vectored.count >= 3 else { return nil }
        var groups: [(representative: [Double], members: [AssetRecord])] = []
        for (asset, vector) in vectored {
            if let index = groups.firstIndex(where: {
                (ReplayMath.vectorDistance(vector, $0.representative) ?? .infinity)
                    <= context.configuration.sceneGroupDistance
            }) {
                groups[index].members.append(asset)
            } else {
                groups.append((vector, [asset]))
            }
        }
        return groups.map(\.members)
    }

    /// Keeps each scene's best frames only (by aesthetic), preserving frames
    /// the vector space cannot judge. Output order is arbitrary; callers
    /// re-order for presentation.
    /// Collapses runs of posed photos. People arranging themselves for the
    /// camera produce frames that scene grouping treats as distinct — every
    /// re-arrangement moves the embedding more than 0.40 — but a reader sees
    /// one thing: "the group photo". Five red-seat arrangements opened a real
    /// concert post; five bridge-selfie variations filled a family walk. A
    /// pose session is: close in time, multiple faces in both frames, and
    /// moderately close embeddings. The best two survive — the full group and
    /// one candid — and the rest go back to the pool for sibling posts.
    static func capPoseSessions(
        _ selected: [AssetRecord],
        alwaysKeep: Set<String> = [],
        context: PostGenerationContext
    ) -> [AssetRecord] {
        let window = context.configuration.poseSessionWindow
        let distance = context.configuration.poseSessionDistance
        let cap = max(1, context.configuration.maximumFramesPerPoseSession)
        func faceCount(_ asset: AssetRecord) -> Int {
            context.signals[asset.stableID]?.faceRects.count ?? 0
        }
        func vector(_ asset: AssetRecord) -> [Double]? {
            guard let vector = context.signals[asset.stableID]?.featureVector,
                  vector.count >= 16 else { return nil }
            return vector
        }
        let chronological = selected.sorted {
            $0.creationDate == $1.creationDate
                ? $0.stableID < $1.stableID
                : $0.creationDate < $1.creationDate
        }
        func gap(_ lhs: AssetRecord, _ rhs: AssetRecord) -> Double? {
            guard let a = vector(lhs), let b = vector(rhs) else { return nil }
            return zip(a, b).reduce(0.0) { $0 + ($1.0 - $1.1) * ($1.0 - $1.1) }
                .squareRoot()
        }
        var sessions: [[AssetRecord]] = []
        for asset in chronological {
            let posed = faceCount(asset) >= 2 && asset.mediaType != .video
            // Membership is judged against the session HEAD, not the previous
            // frame: chaining frame-to-frame let an hour of different people
            // holding the baby merge into one "session" and collapsed the
            // best post in the feed to two frames. A session is one lineup —
            // same place, same arrangement, same crowd size.
            if posed,
               var last = sessions.last,
               let head = last.first,
               faceCount(head) >= 2,
               abs(faceCount(head) - faceCount(asset)) <= 1,
               asset.creationDate.timeIntervalSince(head.creationDate) <= window,
               let headGap = gap(head, asset),
               headGap <= distance {
                last.append(asset)
                sessions[sessions.count - 1] = last
            } else {
                sessions.append([asset])
            }
        }
        // A larger allowance for a session that IS the whole post was tried
        // here (a family portrait afternoon has nothing else to show) and
        // measured worse: the extra posed frames displaced better ones
        // elsewhere in the feed and coverage fell. One lineup keeps two.
        var kept: [AssetRecord] = []
        for session in sessions {
            if session.count <= cap {
                kept.append(contentsOf: session)
                continue
            }
            // Keep the frame with the most faces (the whole group made it in)
            // and the best-looking remainder; anchors always survive.
            let ranked = session.sorted { lhs, rhs in
                let lhsKeep = alwaysKeep.contains(lhs.stableID) ? 1 : 0
                let rhsKeep = alwaysKeep.contains(rhs.stableID) ? 1 : 0
                if lhsKeep != rhsKeep { return lhsKeep > rhsKeep }
                let lhsFaces = faceCount(lhs)
                let rhsFaces = faceCount(rhs)
                if lhsFaces != rhsFaces { return lhsFaces > rhsFaces }
                let lhsScore = context.signals[lhs.stableID]?.aestheticScore ?? 0
                let rhsScore = context.signals[rhs.stableID]?.aestheticScore ?? 0
                return lhsScore == rhsScore
                    ? lhs.stableID < rhs.stableID
                    : lhsScore > rhsScore
            }
            kept.append(contentsOf: ranked.prefix(cap))
        }
        let keptIDs = Set(kept.map(\.stableID))
        return selected.filter { keptIDs.contains($0.stableID) }
    }

    /// No post shows the same photograph twice.
    ///
    /// Dedupe deliberately keeps several survivors of a near-identical group so
    /// that different posts can draw different frames from one moment — but
    /// that licence must not be spent inside a single post. A visual audit
    /// found 11 of 50 multi-frame posts carrying a near-duplicate pair,
    /// including a two-frame post that was the same group photo twice at
    /// feature distance 0.000 and a dog post with two identical closeups.
    /// Scene capping does not catch these: a scene group is a place, and the
    /// same place legitimately holds several different moments.
    /// Frames shot seconds apart are one moment, whatever the pixels measure.
    /// The definitive case, measured on the roll: eight jet-ski frames inside
    /// 73 seconds whose *consecutive* embedding distances run 0.35–0.76 —
    /// water and spray drag the vector further between two shutter presses
    /// than a whole scene change moves it elsewhere — and five sparkler
    /// frames in twenty seconds at 0.42–0.54. Every pairwise-radius collapse
    /// tried against these either missed them or dismantled real stories
    /// (269 → 192 posts). Clock time is the only honest signal: stills are
    /// chained while the gap to the previous still is short, and each chain
    /// keeps its best frame plus the one farthest from it. Videos are exempt
    /// — two clips seconds apart hold different footage by definition, and
    /// `capVideosPerPost` already bounds them.
    static func capRapidSequences(
        _ selected: [AssetRecord],
        alwaysKeep: Set<String> = [],
        context: PostGenerationContext
    ) -> [AssetRecord] {
        if EnvironmentFlags.noMomentCap {
            return selected
        }
        let stills = selected
            .filter { $0.mediaType != .video }
            .sorted {
                $0.creationDate == $1.creationDate
                    ? $0.stableID < $1.stableID
                    : $0.creationDate < $1.creationDate
            }
        guard stills.count > 2 else { return selected }
        // TRIED AND REVERTED, 2026-08-05, both halves of this chain rule,
        // measured one at a time against `capSingleMomentPosts` already in
        // place. Widening the gap to 90 s: overall 553 → 548, must 333 → 328.
        // Dropping the allowance floor to 1 when the chain is one
        // representative: overall 553 → 538, must 333 → 324, junk 19 → 21.
        // Both together: 540.
        //
        // One cause for both. The allowance below is a greedy cover at radius
        // 0.55, and 0.55 is a COIN FLIP for "is this the same picture" — fitted
        // against the owner's own duplicate grouping over every labelled
        // same-day still pair, P(he grouped them) is 0.87 below 0.45 and 0.49
        // in the 0.45–0.55 band. So any change that makes this cap bite harder
        // is cutting frames at a bar that does not mean what the cut needs it
        // to mean, and it cuts real memories at roughly the rate it cuts
        // repeats. The chain is honest about WHERE to look; the allowance is
        // not honest about WHAT IS THERE.
        //
        // The case that motivated the floor — a two-frame chain that is one
        // photograph twice, which a floor of 2 can never collapse — is real
        // and is now handled by `capSingleMomentPosts`, which judges at 0.45
        // WITH the clock and reaches two-frame posts that this cap's
        // `stills.count > 2` guard never sees.
        // A PAUSE UNDER THREE MINUTES IS THE SAME SITTING. The chain gap was
        // sixty seconds, and the audit's worst flood walked through it: nine
        // frames of one dog in one bed across 4.3 minutes, whose 80- and
        // 87-second pauses broke the sitting into three chains — each with
        // its own floor-of-two allowance, so the caps together kept nine.
        // The reader sees one moment; the chain should too. Ablate the
        // widened gap (and the allowance ceiling below) with
        // `gen.momentSlots` to price this against the old shape.
        let chainGap: TimeInterval =
            RuleSwitches.isDisabled("gen.momentSlots") ? 60 : sittingChainGap
        var chains: [[AssetRecord]] = []
        for asset in stills {
            if let last = chains.last?.last,
               asset.creationDate.timeIntervalSince(last.creationDate) <= chainGap {
                chains[chains.count - 1].append(asset)
            } else {
                chains.append([asset])
            }
        }
        var keptIDs = Set(selected.filter { $0.mediaType == .video }.map(\.stableID))
        for chain in chains {
            // The chain's budget is how many COARSELY distinct things it
            // holds. Time defines the chain; a wide-radius group count sets
            // its allowance — at 0.55 the seventeen jet-ski frames are one
            // group (budget two) while a fast sweep through a New-Year's
            // party — twelve frames, eight hand-labelled moments — counts
            // nine (measured). A flat budget lost a dozen covered memories
            // to exactly those sweeps.
            var representatives: [[Double]] = []
            for asset in chain {
                guard let vector = context.signals[asset.stableID]?.featureVector,
                      vector.count >= 16 else { continue }
                if !representatives.contains(where: {
                    (ReplayMath.vectorDistance(vector, $0) ?? .infinity) <= 0.55
                }) {
                    representatives.append(vector)
                }
            }
            // A floor of two meant a chain that holds ONE thing could never
            // collapse below two frames, so "the same picture, twice" was
            // unreachable by construction — the single commonest shape of the
            // defect. When the chain's frames all fall inside one
            // representative there is one thing in it, and one thing is one
            // page. The floor stays at two only when the vector space could
            // not judge the chain at all, which is not the same as judging it
            // to hold one thing.
            // AND THE ALLOWANCE MEETS THE SCENE CAP. The representative count
            // deliberately lets a visually varied chain keep more — and the
            // dog session defeated it from the other side: nine poses of one
            // dog spread past the 0.55 radius, so the "coarsely distinct
            // things" count granted the whole burst. However varied the
            // poses, a person picks two or three from a sitting; three is
            // `maximumFramesPerSceneGroup`'s own default, so one MOMENT can
            // never outrank one SCENE.
            let ceiling = RuleSwitches.isDisabled("gen.momentSlots")
                ? Int.max
                : max(2, context.configuration.maximumFramesPerSceneGroup)
            let allowance = min(ceiling, max(2, representatives.count))
            if chain.count <= allowance {
                keptIDs.formUnion(chain.map(\.stableID))
                continue
            }
            let pinned = chain.filter { alwaysKeep.contains($0.stableID) }
            let best = chain.max {
                (context.signals[$0.stableID]?.aestheticScore ?? 0)
                    < (context.signals[$1.stableID]?.aestheticScore ?? 0)
            }
            var kept = pinned
            if let best, !kept.contains(where: { $0.stableID == best.stableID }) {
                kept.append(best)
            }
            while kept.count < allowance {
                // Each extra frame is the one farthest from everything kept —
                // the chain's own variety, if it has any, lives at its edges.
                let partner = chain
                    .filter { asset in !kept.contains { $0.stableID == asset.stableID } }
                    .max { lhs, rhs in
                        func distanceToKept(_ asset: AssetRecord) -> Double {
                            kept.compactMap { other in
                                guard let lv = context.signals[asset.stableID]?
                                        .featureVector,
                                      let rv = context.signals[other.stableID]?
                                        .featureVector,
                                      lv.count >= 16, rv.count >= 16
                                else { return nil }
                                return ReplayMath.vectorDistance(lv, rv)
                            }.min() ?? 0
                        }
                        return distanceToKept(lhs) < distanceToKept(rhs)
                    }
                guard let partner else { break }
                kept.append(partner)
            }
            keptIDs.formUnion(kept.map(\.stableID))
        }
        return selected.filter { keptIDs.contains($0.stableID) }
    }

    /// Two FILES of one picture never both ride in one post.
    ///
    /// The whole mechanism lives in `AssetCopies`; this is the seam. A copy
    /// is refused a place beside its original, and — unlike a wall — it stays
    /// in the pool, free to carry its moment into some other post. That
    /// containment is deliberate and measured: a global sweep of the same
    /// relation removes eight frames roll-wide and empties one `must` cluster
    /// whose only frame is sitting at fate `available`.
    ///
    /// A pinned frame is never the one dropped: pinning is a decision an
    /// earlier stage already made about what this post is for.
    static func collapseFileCopies(
        _ selected: [AssetRecord],
        alwaysKeep: Set<String> = [],
        context: PostGenerationContext
    ) -> [AssetRecord] {
        guard !RuleSwitches.isDisabled("dedupe.fileCopies"),
              selected.count > 1 else { return selected }
        let copies = AssetCopies.dispositions(
            among: selected,
            signals: context.signals,
            bars: context.copyBars
        )
        guard !copies.isEmpty else { return selected }
        let dropped = Set(copies.keys).subtracting(alwaysKeep)
        guard !dropped.isEmpty else { return selected }
        // NAMED, NOT MERELY COUNTED. `screenCopy` undoes the screenshot face
        // guard's exemption and `scaledDerivative` does not; a trace that
        // cannot tell them apart makes the one class worth watching
        // invisible. See `AssetCopies.dispositions`.
        PostGenerationTrace.log(
            "copies",
            "collapseFileCopies dropped "
                + dropped.sorted().map {
                    "\($0)[\(copies[$0]?.relation.rawValue ?? "?")]"
                }.joined(separator: ",")
        )
        return selected.filter { !dropped.contains($0.stableID) }
    }

    /// One moment, one page — judged over the WHOLE post instead of pair by
    /// pair. This is the wall `capVisibleDuplicates` says owns this problem;
    /// it did not exist, and the comment naming it has been pointing at
    /// nothing.
    ///
    /// Why it cannot be another radius is recorded above: pairwise widening
    /// was tried twice and both variants dismantled the feed (269 → 192
    /// posts), because "near a kept frame" catches too much of any dense real
    /// sequence. And why it cannot be the clock alone is the other half —
    /// eight frames of one concert inside eighteen seconds are eight
    /// different photographs, and nine frames of a buffet line in 46 seconds
    /// are nine different dishes. So the post is partitioned into moments by
    /// the test that reads both, and each moment gets one page.
    ///
    /// The partition is COMPLETE linkage, deliberately: a frame joins a moment
    /// only when it is the same moment as EVERY frame already in it. Single
    /// linkage chains A to C through B when A and C are nothing alike, which
    /// is how an over-eager spread gate ate a zoo day here once before — under
    /// complete linkage that day's five frames stay five, because the pair 28
    /// seconds apart is outside the window and the rest are minutes apart.
    ///
    /// The frame each moment keeps is its worthiest, not its earliest: the
    /// retake usually IS the keeper — that is why it was taken.
    static func capSingleMomentPosts(
        _ selected: [AssetRecord],
        alwaysKeep: Set<String> = [],
        context: PostGenerationContext
    ) -> [AssetRecord] {
        if EnvironmentFlags.noMomentCap {
            return selected
        }
        // Videos are exempt for the reason `capRapidSequences` gives: two
        // clips seconds apart hold different footage by definition.
        let stills = selected
            .filter { $0.mediaType != .video }
            .sorted {
                $0.creationDate == $1.creationDate
                    ? $0.stableID < $1.stableID
                    : $0.creationDate < $1.creationDate
            }
        guard stills.count > 1 else { return selected }
        func vector(_ asset: AssetRecord) -> [Double]? {
            context.signals[asset.stableID]?.featureVector
        }
        var moments: [[AssetRecord]] = []
        for asset in stills {
            let candidate = vector(asset)
            let home = moments.firstIndex { moment in
                moment.allSatisfy { other in
                    CoreDedupePolicy.isSameMomentOnPage(
                        lhsDate: asset.creationDate,
                        lhsVector: candidate,
                        rhsDate: other.creationDate,
                        rhsVector: vector(other),
                        configuration: context.configuration
                    )
                }
            }
            if let home {
                moments[home].append(asset)
            } else {
                moments.append([asset])
            }
        }
        guard moments.count < stills.count else { return selected }
        var keptIDs = Set(selected.filter { $0.mediaType == .video }.map(\.stableID))
        for moment in moments {
            let pinned = moment.filter { alwaysKeep.contains($0.stableID) }
            if !pinned.isEmpty {
                keptIDs.formUnion(pinned.map(\.stableID))
                continue
            }
            if let best = moment.max(by: {
                context.frameWorth($0.stableID) < context.frameWorth($1.stableID)
            }) {
                keptIDs.insert(best.stableID)
            }
        }
        return selected.filter { keptIDs.contains($0.stableID) }
    }

    static func capVisibleDuplicates(
        _ selected: [AssetRecord],
        alwaysKeep: Set<String> = [],
        context: PostGenerationContext
    ) -> [AssetRecord] {
        func vector(_ asset: AssetRecord) -> [Double]? {
            guard let vector = context.signals[asset.stableID]?.featureVector,
                  vector.count >= 16 else { return nil }
            return vector
        }
        // Pairwise widening was tried here twice — flat, then time-gated —
        // and both variants dismantled the feed (269 → 192 posts): frame-by-
        // frame, "near a kept frame" catches too much of any dense real
        // sequence, and the shrunken stories then starved ranking of
        // everything but heroes. The padding the eye actually flags is a
        // property of the WHOLE post (one moment wearing ten frames), so it
        // is handled by `capSingleMomentPosts` below, and this collapse
        // keeps the library-wide bar.
        func threshold(_ lhs: AssetRecord, _ rhs: AssetRecord) -> Double {
            context.configuration.dedupeDistance
        }
        // Best-first, so each duplicate group is represented by its best frame.
        let ranked = selected.sorted { lhs, rhs in
            let lhsKeep = alwaysKeep.contains(lhs.stableID) ? 1 : 0
            let rhsKeep = alwaysKeep.contains(rhs.stableID) ? 1 : 0
            if lhsKeep != rhsKeep { return lhsKeep > rhsKeep }
            let lhsScore = context.signals[lhs.stableID]?.aestheticScore ?? 0
            let rhsScore = context.signals[rhs.stableID]?.aestheticScore ?? 0
            return lhsScore == rhsScore
                ? lhs.stableID < rhs.stableID
                : lhsScore > rhsScore
        }
        var kept: [AssetRecord] = []
        for asset in ranked {
            guard let candidate = vector(asset) else {
                // A frame the vector space cannot judge is never dropped as a
                // duplicate of something it cannot be compared to.
                kept.append(asset)
                continue
            }
            let duplicate = kept.contains { other in
                guard let existing = vector(other) else { return false }
                return (ReplayMath.vectorDistance(candidate, existing)
                    ?? .infinity) < threshold(asset, other)
            }
            if !duplicate { kept.append(asset) }
        }
        let keptIDs = Set(kept.map(\.stableID))
        return selected.filter { keptIDs.contains($0.stableID) }
    }

    /// THE RE-TAKE OF ONE SONG IS ONE CLIP (wave G, G5).
    ///
    /// His concert night shipped eleven clips in one post, and the reason is
    /// that a night at a show is filmed the way a night at a show is filmed:
    /// you lift the phone, record nine seconds, put it down, lift it again
    /// thirty seconds later for the same chorus from the same seat. Every one
    /// of those is an alive clip of an experience, so every ladder in this
    /// file seats all of them, and the reader gets the same song five times.
    ///
    /// A sitting is the unit — the codebase's own `sittingChainGap`, chained
    /// exactly as the kind guard chains it — and inside one sitting a post
    /// keeps ONE clip: the best seat, then the longest, which is the ladder
    /// `capVideosPerPost` already ranks by. The rest go back to the pool for a
    /// sibling telling to carry. Stills are not touched: a photograph beside a
    /// clip is a different picture, and this rule is about re-recording, not
    /// about mixing.
    ///
    /// The anchor survives (`alwaysKeep`), because the occasion's longest
    /// deliberate recording is pinned before any cap runs. Ablate with
    /// `gen.clipRetakeCut`.
    static func cutClipRetakes(
        _ selected: [AssetRecord],
        alwaysKeep: Set<String>,
        clusterID: String = "",
        context: PostGenerationContext
    ) -> [AssetRecord] {
        guard !RuleSwitches.isDisabled("gen.clipRetakeCut") else { return selected }
        let clips = selected
            .filter { $0.mediaType == .video }
            .sorted { $0.creationDate < $1.creationDate }
        guard clips.count >= 2 else { return selected }
        // GREEDY AROUND THE BEST, never a chain. Chaining collapses a night
        // filmed continuously into ONE clip — every lift of the phone is
        // within three minutes of the last, so the whole show becomes one
        // sitting and the reader gets a single nine-second fragment of it.
        // The question is not "which sitting is this in", it is "is this a
        // second go at the clip I am already showing": so the best clip takes
        // its seat, everything within a sitting gap OF IT is the re-take, and
        // the next survivor becomes the next seat.
        let ranked = clips.sorted { lhs, rhs in
            let lhsKeep = alwaysKeep.contains(lhs.stableID) ? 1 : 0
            let rhsKeep = alwaysKeep.contains(rhs.stableID) ? 1 : 0
            if lhsKeep != rhsKeep { return lhsKeep > rhsKeep }
            let lhsSeat = experienceSeatTier(lhs, context: context)
            let rhsSeat = experienceSeatTier(rhs, context: context)
            if lhsSeat != rhsSeat { return lhsSeat > rhsSeat }
            if lhs.duration != rhs.duration { return lhs.duration > rhs.duration }
            return lhs.stableID < rhs.stableID
        }
        var kept: [Date] = []
        var dropped: Set<String> = []
        for clip in ranked {
            let isRetake = kept.contains {
                abs(clip.creationDate.timeIntervalSince($0)) <= sittingChainGap
            }
            if isRetake, !alwaysKeep.contains(clip.stableID) {
                dropped.insert(clip.stableID)
            } else {
                kept.append(clip.creationDate)
            }
        }
        guard !dropped.isEmpty else { return selected }
        return selected.filter { !dropped.contains($0.stableID) }
    }

    /// A post is not a video bucket: past the cap, extra clips go back to the
    /// pool so sibling posts carry them. The anchor and the most experiential
    /// clips stay — motion is the memory — but thirty crowd videos in one
    /// carousel is a wall, not a story.
    static func capVideosPerPost(
        _ selected: [AssetRecord],
        alwaysKeep: Set<String> = [],
        clusterID: String = "",
        context: PostGenerationContext
    ) -> [AssetRecord] {
        let cap = max(1, context.configuration.maximumVideosPerPost)
        let selected = cutClipRetakes(
            selected, alwaysKeep: alwaysKeep, clusterID: clusterID,
            context: context
        )
        let videos = selected.filter { $0.mediaType == .video }
        // No all-video escape hatch: `capRapidSequences` exempts clips on
        // the promise that THIS cap bounds them, and the still-required
        // clause broke that promise — an all-video sitting shipped fourteen
        // solo-clip pages into the storefront. The cap keeps the best `cap`
        // clips, so it can never empty the post it bounds.
        guard videos.count > cap else { return selected }
        let ranked = videos.sorted { lhs, rhs in
            let lhsKeep = alwaysKeep.contains(lhs.stableID) ? 1 : 0
            let rhsKeep = alwaysKeep.contains(rhs.stableID) ? 1 : 0
            if lhsKeep != rhsKeep { return lhsKeep > rhsKeep }
            let lhsExperience = experienceSeatTier(lhs, context: context)
            let rhsExperience = experienceSeatTier(rhs, context: context)
            if lhsExperience != rhsExperience { return lhsExperience > rhsExperience }
            if lhs.duration != rhs.duration { return lhs.duration > rhs.duration }
            return lhs.stableID < rhs.stableID
        }
        let keptVideos = Set(ranked.prefix(cap).map(\.stableID))
        return selected.filter {
            $0.mediaType != .video || keptVideos.contains($0.stableID)
        }
    }

    private static func capFramesPerScene(
        _ selected: [AssetRecord],
        alwaysKeep: Set<String> = [],
        context: PostGenerationContext
    ) -> [AssetRecord] {
        let cap = max(1, context.configuration.maximumFramesPerSceneGroup)
        guard let groups = sceneGroups(selected, context: context) else {
            return selected
        }
        let grouped = Set(groups.flatMap { $0 }.map(\.stableID))
        var kept = selected.filter { !grouped.contains($0.stableID) }
        for group in groups {
            // Within one scene, the video of the moment beats the photo of
            // the moment when the scene is an experience (concert, party) —
            // motion is the memory there. Pinned anchors always survive.
            func rank(_ asset: AssetRecord) -> (Int, Int, Double) {
                let signal = context.signals[asset.stableID]
                return (
                    alwaysKeep.contains(asset.stableID) ? 1 : 0,
                    experienceSeatTier(asset, context: context),
                    signal?.aestheticScore ?? 0
                )
            }
            kept.append(contentsOf: group
                .sorted {
                    let lhs = rank($0)
                    let rhs = rank($1)
                    if lhs.0 != rhs.0 { return lhs.0 > rhs.0 }
                    if lhs.1 != rhs.1 { return lhs.1 > rhs.1 }
                    return lhs.2 == rhs.2
                        ? $0.stableID < $1.stableID
                        : lhs.2 > rhs.2
                }
                .prefix(cap)
            )
        }
        return kept
    }

    /// Five couch closeups of the dog, five buffet trays: a faceless pool
    /// whose every frame leads with the same animal/domestic subject is
    /// documentation of a subject, not a story.
    private static func isSingleSubjectFacelessPool(
        _ pool: [AssetRecord],
        context: PostGenerationContext
    ) -> Bool {
        // "Five couch closeups of the dog" is a SITTING — the frames are one
        // afternoon and the reader learns nothing from the fourth. The same
        // dog across sixteen separate days of a year is the opposite: it is
        // the collection someone would actually assemble by hand, and telling
        // it as one post is what stops the feed shipping sixteen near-
        // identical one-frame posts instead. Every existing caller of this
        // gate is a same-day lens (day, outing, burst), so this exempts only
        // pools that are genuinely spread across the calendar.
        let days = Set(pool.map { asset -> String in
            let zone = ReplayMath.timeZone(for: asset, fallback: context.deviceTimeZone)
            let parts = ReplayMath.localComponents(
                asset.creationDate, timeZone: zone, components: [.year, .month, .day]
            )
            return String(
                format: "%04d-%02d-%02d",
                parts.year ?? 0, parts.month ?? 0, parts.day ?? 0
            )
        })
        if days.count >= 3, context.configuration.recurringSubjectMinimumFrames < Int.max {
            return false
        }
        // Domestic subjects only. A raccoon up a tree, a horse on the road,
        // a whale — wildlife you stop and photograph is an event; the dog on
        // the sofa is furniture with a heartbeat. Dropping "animal"/"mammal"
        // from this set is what lets an encounter through while the pet
        // close-up pile stays out.
        // clothing/jeans/apparel joined after the "textures" post: two
        // accidental pocket shots of denim and a mesh chair measured subject
        // share 0.441 against the 0.45 bar — missing by 0.009 because
        // Vision's leading labels were apparel words this set did not carry.
        let subjectLabels: Set<String> = [
            "canine", "dog", "cat", "pet",
            "food", "tableware", "utensil", "cutlery", "dish", "meal",
            "dessert", "housewares", "bedding", "material",
            "textile", "plant", "decorative_plant",
            "clothing", "jeans", "apparel"
        ]
        var subjectMass = 0.0
        var totalMass = 0.0
        var scored = 0
        var peopleFrames = 0
        for asset in pool {
            guard let signal = context.signals[asset.stableID] else { continue }
            scored += 1
            // A frame counts as being about people only when a face is
            // present at human scale: a "people:0.67" label over a buffet
            // counter is someone's elbow in the background.
            if signal.faceRects.contains(where: { $0.width * $0.height >= 0.01 }) {
                peopleFrames += 1
            }
            // Label *mass* across the leading labels, not just the top one:
            // buffet trays alternate between utensil, tableware, container
            // and bowl, so no single label ever leads often enough.
            for label in signal.sceneLabels.prefix(3) {
                totalMass += label.confidence
                if subjectLabels.contains(label.label.lowercased()) {
                    subjectMass += label.confidence
                }
            }
        }
        guard scored >= 3, totalMass > 0 else { return false }
        let share = subjectMass / totalMass
        // Nobody in frame and the subject is a thing: documentation.
        if peopleFrames == 0 { return share >= 0.45 }
        // Someone present but only incidentally, and the subject still
        // dominates: an evening of dog close-ups with a person on the sofa.
        return peopleFrames * 3 <= scored && share >= 0.6
    }

    /// A static camera pointed at one person, recorded again and again, is
    /// someone taking takes — not a memory. Measured on the real roll: five
    /// clips of the same person against the same wall, one face each, the face
    /// landing within a tenth of the frame of where it landed last time
    /// (rect spread 0.09); a genuine morning with a toddler on video scored
    /// four times that. Video-only, single-face, and frame-stable together are
    /// what make it a re-take series; any one of them alone is ordinary.
    /// How much of a pool is *alive* — people at frame scale, or motion.
    /// Length follows life: ten frames of an empty fairground and ten frames
    /// of a jet-ski crossing the same bay were both shipped at full length
    /// while the day they belonged to deserved four. Scenery earns half the
    /// frames a peopled scene does; a face or a clip anywhere in the pool
    /// restores it.
    /// A frame with life in it: a person at frame scale, or a recording
    /// someone stayed with. Not every clip counts — four-second pans of an
    /// empty room being renovated are the most common video in a camera roll,
    /// and counting them as life shipped a bathroom as a Sunday memory.
    static func isLiveFrame(
        _ asset: AssetRecord,
        context: PostGenerationContext
    ) -> Bool {
        let signal = context.signals[asset.stableID]
        // The bar is the roll's own — see `faceAreaBar`. A typed 1% of frame
        // area called every distant person "not a person", which is most of
        // what a stadium, a zoo or a stage looks like.
        let faceBar = faceAreaBar(context: context)
        if let signal,
           signal.faceRects.contains(where: { $0.width * $0.height >= faceBar }) {
            return true
        }
        guard asset.mediaType == .video else { return false }
        if let signal, CoreDedupePolicy.isExperienceMoment(signal) { return true }
        return asset.duration >= 8
    }

    /// A CLIP THAT IS ALIVE, WHATEVER THE EXPOSURE METER THINKS.
    ///
    /// `isExperienceMoment` opens `guard signal.aestheticScore >= 0.15`, and
    /// that guard is doing a job it names badly. Its comment says what it is
    /// for — *"a tiny absolute bar still drops pocket videos and pure-black
    /// frames"* — and both of those are claims about whether anything is IN
    /// the frame, not about whether the frame is pretty. A pocket video has
    /// nobody in it; a black frame has nothing in it at all.
    ///
    /// So when the pixels themselves show COMPANY, the guard has already been
    /// answered by something stronger than an exposure score, and holding the
    /// clip to it as well is asking the same question twice and taking the
    /// worse answer. The owner's verdict on the clip that this cost him —
    /// 8.8 seconds, 04:08 at Levi's Stadium, two faces, a hand across the
    /// lens, his friend mid-scream, aesthetic **0.099** — was four words:
    /// *look at it bro, it's a clear memory*. It survived every junk wall,
    /// clustered, and then lost every seat in its own occasion to prettier,
    /// flatter frames of the same night, because the experience bonus that
    /// exists to stop exactly that is fenced behind the aesthetic guard.
    ///
    /// Three conditions, and no number that is not already in the codebase:
    ///
    ///  * it is a CLIP — motion is the half of the memory a still cannot hold;
    ///  * someone is in it at the roll's own frame-scale face bar
    ///    (`faceAreaBar`, discovered per library — a typed 1% called every
    ///    distant person "not a person", which is most of what a stadium
    ///    looks like);
    ///  * and it is in an experience — `hasExperienceContext`, the same label
    ///    vocabulary at the same 0.30 confidence `isExperienceMoment` reads
    ///    (this clip: `crowd 0.45`).
    ///
    /// A dark clip of nobody is still not alive; a dark clip of your friends
    /// is the photo. Behind `rank.aliveClipsWinSeats`.
    static func isAliveClip(
        _ asset: AssetRecord,
        context: PostGenerationContext
    ) -> Bool {
        CoreDedupePolicy.clipIsAlive(
            asset,
            signal: context.signals[asset.stableID],
            faceBar: faceAreaBar(context: context)
        )
    }

    /// DOES THIS CLIP DESERVE TO STAND ALONE?
    ///
    /// The hero doctrine is that an exceptional single thing earns a post of
    /// its own, and until tonight it crossed media only by a fudge:
    /// `exceptionalAssets` held a clip to `heroAestheticThreshold * 0.86`,
    /// where the 0.86 is a hand-typed apology for the fact that the
    /// aesthetics model scores clips below stills. That apology cannot admit
    /// the class the owner actually asked about. His verdict on an 8.8-second
    /// crowd clip at Levi's — two faces, a hand across the lens, his friend
    /// mid-scream, aesthetic **0.099** — was *look at it bro, it's a clear
    /// memory*, and no discount on a beauty bar reaches 0.099.
    ///
    /// So the clip's own claim is not beauty, it is COMPANY, and it is the
    /// claim `isAliveClip` already makes: a clip, inside an experience, with
    /// somebody in it at the roll's own frame-scale face bar. That is 18 of
    /// the 15k roll's 1,041 clips — 1.7% — which is what elite means when the
    /// roll rather than a constant is asked.
    ///
    /// The second half is the half that keeps a fragment out. Aliveness says
    /// somebody is there; it does not say anything happened. A clip is a
    /// MOMENT when it runs at or past the roll's own median clip length
    /// (`clipMomentBar`) — the only discovered bar in this file drawn over one
    /// medium, because a still has no duration to compare against and an
    /// eight-second glance at a crowd is not a telling. On the 15k roll that
    /// is 15.2 s and takes the class from 18 to 13; on the owner's window it
    /// is 13.7 s and leaves two.
    ///
    /// Everything else `exceptionalAssets` refuses still refuses: a utility
    /// subject, a photographed screen, writing over the frame, a faceless
    /// match clip, and every lone-card wall after it. This arm buys a clip
    /// past ONE guard — the beauty bar — and buys it nothing else. Behind
    /// `gen.eliteClipStandsAlone`.
    static func clipStandsAlone(
        _ asset: AssetRecord,
        context: PostGenerationContext
    ) -> Bool {
        guard !RuleSwitches.isDisabled("gen.eliteClipStandsAlone"),
              asset.mediaType == .video,
              let bar = context.clipMomentBar,
              asset.duration >= bar
        else { return false }
        return isAliveClip(asset, context: context)
    }

    /// THE SEAT A CLIP EARNS, IN TIERS — and the tier is the whole fix.
    ///
    /// Making `isAliveClip` merely JOIN `isExperienceMoment` in a boolean was
    /// not enough, and the roll says why in one row. At 04:08 on the night at
    /// Levi's the owner's 8.8-second clip sits in a scene group with two
    /// other clips of the same crowd — `2018D227` (9.7 s, aesthetic 0.351)
    /// and `372ABCAB` (18.4 s, aesthetic 0.709). All three read `crowd` well
    /// over the label bar, so all three are experience moments and the
    /// boolean ties them; the tie then falls through to aesthetic score, and
    /// **0.099 loses to everything**. The clip the owner asked for was
    /// beaten by the same number the bonus exists to overrule.
    ///
    /// What separates them is not exposure. It is that the other two are
    /// crowd PANS — zero faces between them — and this one has his friends in
    /// it, two faces at the roll's own frame scale, one of them mid-scream.
    /// Company is precisely what the aesthetic model cannot see and precisely
    /// what the owner's verdict was about: *look at it bro, it's a clear
    /// memory*. So aliveness is not a second way of qualifying for the same
    /// seat, it is a STRONGER claim on it, and it ranks above.
    ///
    ///  * **2 — alive.** A clip, inside an experience, with somebody in it at
    ///    `faceAreaBar` (see `isAliveClip`).
    ///  * **1 — an experience moment**, by `isExperienceMoment`'s own
    ///    existing definition, aesthetic guard and all.
    ///  * **0 — everything else**, including every photograph: a still is
    ///    never in this contest, which is what makes the clip beat the photo
    ///    of the same scene.
    ///
    /// No number that was not already in the codebase: tier 2 is
    /// `hasExperienceContext` + the discovered face bar, tier 1 is
    /// `isExperienceMoment` unchanged. One ladder, three seat contests
    /// (`greedySelect`'s bonus, `capFramesPerScene`, `capVideosPerPost`), so
    /// a clip cannot win one and lose the next.
    static func experienceSeatTier(
        _ asset: AssetRecord,
        context: PostGenerationContext
    ) -> Int {
        guard asset.mediaType == .video,
              let signal = context.signals[asset.stableID] else { return 0 }
        if isAliveClip(asset, context: context) { return 2 }
        return CoreDedupePolicy.isExperienceMoment(signal) ? 1 : 0
    }

    /// Does this clip get the experience seat at all — because the aesthetic
    /// model graded it kindly, or because it is visibly alive? The gate on
    /// `greedySelect`'s duration bonus, which is a single term and has no
    /// tiers to give.
    static func winsExperienceSeat(
        _ asset: AssetRecord,
        context: PostGenerationContext
    ) -> Bool {
        experienceSeatTier(asset, context: context) > 0
    }

    static func aliveness(
        _ pool: [AssetRecord],
        context: PostGenerationContext
    ) -> Double {
        guard !pool.isEmpty else { return 1 }
        var alive = 0
        for asset in pool where isLiveFrame(asset, context: context) {
            alive += 1
        }
        let share = Double(alive) / Double(pool.count)
        // Only a pool that is *entirely* scenery pays: a single person or clip
        // in the set means the day had something happening in it, and
        // shortening those was a straight loss of real frames.
        return share < 0.12 ? 0.45 : 1
    }

    private static func isStaticRetakeSeries(
        _ pool: [AssetRecord],
        context: PostGenerationContext
    ) -> Bool {
        isStaticRetakeSeries(
            pool,
            signals: context.signals,
            spreadFloor: context.configuration.retakeFaceRectSpread
        )
    }

    // MARK: - The photoshoot law (H1)

    /// ONE SITTING, BY THE CLOCK AND THE MAP.
    ///
    /// The chain is `sittingChainGap` — the codebase's own already-fitted
    /// answer to "still the same beat" — measured from the END of a frame so
    /// a clip's own running time never counts as a pause. The place clause
    /// uses `occasionMergeMaximumKilometers`, the segmenter's own bar for
    /// "the camera did not travel"; a missing coordinate never breaks a
    /// chain, because an indoor frame carrying no GPS is the normal case and
    /// exiling it is the failure this project has already paid for twice.
    static func isOneSitting(
        _ pool: [AssetRecord],
        context: PostGenerationContext
    ) -> Bool {
        isOneSitting(
            pool,
            placeKilometres: context.configuration
                .occasionMergeMaximumKilometers
        )
    }

    static func isOneSitting(
        _ pool: [AssetRecord],
        placeKilometres: Double
    ) -> Bool {
        guard pool.count >= 2 else { return false }
        let ordered = pool.sorted { $0.creationDate < $1.creationDate }
        for (earlier, later) in zip(ordered, ordered.dropFirst()) {
            let pause = later.creationDate.timeIntervalSince(earlier.creationDate)
                - earlier.duration
            if pause > sittingChainGap { return false }
            if let lhs = earlier.coordinate, let rhs = later.coordinate,
               ReplayMath.haversineKilometers(lhs, rhs) > placeKilometres {
                return false
            }
        }
        return true
    }

    /// DID THE CAST CHANGE, OR DID THE CAMERA JUST FIRE AGAIN?
    ///
    /// Inside one sitting this is the whole question. Two frames of the same
    /// shot are a re-take and collapse; two frames where the PEOPLE changed —
    /// somebody stepped in, the group re-formed, the pair became a five —
    /// are two shots of one shoot and belong in one post.
    ///
    /// THE TEST IS THE COUNT, and it is the count ALONE. Five faces then two
    /// faces is not the same picture taken twice; three then four is his
    /// brother's family re-forming between two shots. An ARRANGEMENT arm was
    /// built beside it — the same number of people standing somewhere else,
    /// judged against `retakeFaceRectSpread` — and it was REMOVED after
    /// measuring: it had no case on his roll that the count arm did not
    /// already carry, and it produced a false one, two frames of a room five
    /// seconds apart where one person had shifted. A rule with no evidence for
    /// it and evidence against it is speculation, and this project's own
    /// generality law says discovered structure, never a guess.
    ///
    /// EVERY DETECTED FACE COUNTS, and not the roll's life bar. The life bar
    /// answers a different question — "is anybody in this frame ENOUGH to
    /// open a post" — and asking it here made the Meta shoot invisible for
    /// exactly the reason the shoot is good: it is a wide shot, and five
    /// people at 0.13% of the frame each are five people. A face the detector
    /// found is evidence about the cast whatever its size.
    ///
    /// THE JITTER OBJECTION, ANSWERED BY THE PIPELINE'S OWN ORDER. A detector
    /// that finds three faces and then four in one unchanged picture would
    /// read as a cast change here. It cannot arrive: this runs on DEDUPE
    /// SURVIVORS, and two frames of one unchanged picture are collapsed by
    /// the near-dupe wall long before any of this. Thirty-one of the Meta
    /// shoot's thirty-three frames died exactly there. What survives a
    /// near-dupe wall inside one sitting has already been judged to look
    /// different; the cast test only asks whether the DIFFERENCE is people.
    ///
    /// A pair with nobody in either frame is never a cast change — a
    /// landscape photographed twice is a re-take, and claiming otherwise
    /// would turn every pair of scenery frames into a "shoot".
    static func castChanged(
        _ lhs: AssetRecord,
        _ rhs: AssetRecord,
        context: PostGenerationContext
    ) -> Bool {
        castChanged(lhs, rhs, signals: context.signals)
    }

    /// The context-free half, so the publication gate — which never holds a
    /// generation context — asks the identical question the mint asked.
    static func castChanged(
        _ lhs: AssetRecord,
        _ rhs: AssetRecord,
        signals: [String: VisionSignals]
    ) -> Bool {
        guard let left = signals[lhs.stableID],
              let right = signals[rhs.stableID] else { return false }
        let leftFaces = left.faceRects
        let rightFaces = right.faceRects
        guard !leftFaces.isEmpty || !rightFaces.isEmpty else { return false }
        return leftFaces.count != rightFaces.count
    }

    /// The sitting's frames split into SHOTS, chronologically: a frame joins
    /// the shot in progress while the cast has not changed since that shot
    /// opened, and opens a new shot when it has. Deliberately not a clustering
    /// — a shoot is a sequence of set-ups and the reader reads it in order.
    static func shootShots(
        _ pool: [AssetRecord],
        context: PostGenerationContext
    ) -> [[AssetRecord]] {
        shootShots(pool, signals: context.signals)
    }

    static func shootShots(
        _ pool: [AssetRecord],
        signals: [String: VisionSignals]
    ) -> [[AssetRecord]] {
        let ordered = pool.sorted { $0.creationDate < $1.creationDate }
        var shots: [[AssetRecord]] = []
        for asset in ordered {
            if let head = shots.last?.first,
               !castChanged(head, asset, signals: signals) {
                shots[shots.count - 1].append(asset)
            } else {
                shots.append([asset])
            }
        }
        return shots
    }

    /// **A PHOTOSHOOT IS ONE POST.**
    ///
    /// His Meta-sign shoot is thirty-three frames in thirty-five seconds. The
    /// dedupe wall did its job and collapsed thirty-one of them; the two that
    /// survived are the two SHOTS — five people, then two — and the feed
    /// shipped them as separate one-frame heroes twenty-four slots apart. His
    /// January family shoot is the same shape: two survivors fifty-seven
    /// seconds apart, three faces then four, one shipped alone and the other
    /// refused as a duplicate.
    ///
    /// So the survivors of one sitting are not competitors, they are the
    /// shoot. A pool is a shoot when it never leaves one sitting and holds at
    /// least two distinct shots, and everywhere a rule was about to break a
    /// pair up "because a pair is not a story" this asks first whether the
    /// pair is a shoot. Retakes still collapse — inside a shot nothing
    /// changed, and every existing moment rule still runs.
    ///
    /// It is deliberately narrow: one sitting, cast evidence, no word lists,
    /// no absolute counts. Ablate with `gen.photoshootLaw`.
    static func isPhotoshoot(
        _ pool: [AssetRecord],
        context: PostGenerationContext
    ) -> Bool {
        isPhotoshoot(
            pool,
            signals: context.signals,
            placeKilometres: context.configuration.occasionMergeMaximumKilometers
        )
    }

    /// The context-free half. One law, two callers, no chance of the mint and
    /// the gate disagreeing about what a shoot is.
    static func isPhotoshoot(
        _ pool: [AssetRecord],
        signals: [String: VisionSignals],
        placeKilometres: Double
    ) -> Bool {
        guard !RuleSwitches.isDisabled("gen.photoshootLaw"),
              pool.count >= 2,
              isOneSitting(pool, placeKilometres: placeKilometres)
        else { return false }
        return shootShots(pool, signals: signals).count >= 2
    }

    /// The combined face-rect spread of a video-dominated pool where every
    /// frame holds exactly one face — the signature of one framing filmed
    /// over and over — or nil when the pool is not that shape. One
    /// definition, two consumers: `isStaticRetakeSeries` refuses such pools
    /// a grouped telling (unless the camera never stopped), and ranking
    /// sinks the ones that ship anyway, because seven takes of one framing
    /// is "swipe and nothing changes" wherever it lands in the feed.
    public static func framingSpread(
        _ pool: [AssetRecord],
        signals: [String: VisionSignals]
    ) -> Double? {
        guard pool.count >= 2 else { return nil }
        let videos = pool.filter { $0.mediaType == .video }.count
        guard videos * 10 >= pool.count * 8 else { return nil }
        var centersX: [Double] = []
        var centersY: [Double] = []
        var widths: [Double] = []
        for asset in pool {
            guard let signal = signals[asset.stableID],
                  signal.faceRects.count == 1,
                  let rect = signal.faceRects.first
            else { return nil }
            centersX.append(Double(rect.x + rect.width / 2))
            centersY.append(Double(rect.y + rect.height / 2))
            widths.append(Double(rect.width))
        }
        func deviation(_ values: [Double]) -> Double {
            guard values.count > 1 else { return 0 }
            let mean = values.reduce(0, +) / Double(values.count)
            let variance = values.reduce(0) { $0 + ($1 - mean) * ($1 - mean) }
                / Double(values.count)
            return variance.squareRoot()
        }
        return deviation(centersX) + deviation(centersY) + deviation(widths)
    }

    static func isStaticRetakeSeries(
        _ pool: [AssetRecord],
        signals: [String: VisionSignals],
        spreadFloor: Double
    ) -> Bool {
        // Two takes are already a re-take series when both are video of one
        // motionless face — a pair of them shipped as "two frames from one
        // Sunday", which is the same non-event as five of them.
        guard let spread = framingSpread(pool, signals: signals)
        else { return false }
        // WAS THE CAMERA STOPPED BETWEEN THESE, OR NEVER STOPPED AT ALL?
        //
        // The face-rect signature this rule reads cannot tell a static camera
        // from a TRACKED one: filming a person while walking through a place
        // holds the face in the same part of the frame just as steadily as
        // twelve arm's-length retakes do. Both produce a low spread, and until
        // now both were refused every grouped telling, leaving only a
        // one-frame hero — which is what happened to nine clips of his brother
        // outside Meta's Hacker Way sign.
        //
        // Duty cycle separates them without looking at a single pixel, from
        // metadata the pool already carries. A retake series is SEPARATED by
        // construction — shoot, stop, reposition, shoot — so recording covers
        // a small share of its own span. A continuous experience is not: the
        // clip ends and the next begins seconds later.
        //
        // Measured over the 681 all-video runs in the owner's roll: median
        // 0.159, p75 0.356, p90 0.827. The Meta run is 0.739 — 130 seconds of
        // footage inside a 176-second span. The half-way mark is the rule's
        // own definition rather than a tuned number: above it the camera was
        // running for more of the elapsed time than it was stopped, which is
        // the opposite of a retake, and it is scale-free so a roll of 300
        // assets and a roll of 15,000 are judged the same way.
        // Measured on the pool's longest CONTIGUOUS run, not on its outer
        // span. A day-scale pool reaches this rule holding two clips from the
        // morning and nine from the afternoon; across that whole span the
        // camera is idle 98% of the time no matter how continuously the
        // afternoon was filmed, so an outer-span duty cycle answers a question
        // nobody asked. The run is what the reader would call one take.
        let ordered = pool.sorted { $0.creationDate < $1.creationDate }
        var runs: [[AssetRecord]] = []
        var current: [AssetRecord] = []
        for asset in ordered {
            if let last = current.last,
               asset.creationDate.timeIntervalSince(last.creationDate) - last.duration > 300 {
                runs.append(current)
                current = []
            }
            current.append(asset)
        }
        if !current.isEmpty { runs.append(current) }
        let longest = runs.max { $0.count < $1.count } ?? ordered
        if longest.count >= 2, !RuleSwitches.isDisabled("gen.retakeNeedsDeadTime") {
            let first = longest.first!.creationDate.timeIntervalSince1970
            let last = longest.map { $0.creationDate.timeIntervalSince1970 + $0.duration }.max() ?? first
            let span = last - first
            let rolling = longest.reduce(0) { $0 + $1.duration }
            if span > 0, rolling / span > 0.5 { return false }
        }
        // Exempting pools whose scenes genuinely differ was tried here, on the
        // theory that face geometry cannot tell a re-take from a habit. It
        // measured worse: the day it was built for — twelve arm's-length clips
        // of one person, median feature distance 0.72 — is exactly the junk
        // this rule exists to catch, and the exemption leaked nine frames of
        // it into the feed for no coverage gain. A video-dominated run of one
        // motionless face is not a post however much the background changes.
        return spread < spreadFloor
    }

    /// Median pairwise feature distance of a set, or nil when the space
    /// cannot support the judgment (too few vectors, compact dimensions).
    /// Unit-vector Euclidean scale: dupes < 0.4, one occasion 0.4–0.8,
    /// unrelated ≈ 1.1.
    /// Aliveness shortens posts made of frames with nobody in them, because a
    /// faceless pool is usually one subject shot over and over — forty frames
    /// of a jet-ski crossing one bay. But six different London landmarks are
    /// not that, and the flat penalty shipped four of them and withheld the
    /// Wembley arch. When nearly every frame is its own scene, the pool has
    /// earned its length whether or not anyone is standing in it.
    private static func lengthAliveness(
        _ pool: [AssetRecord],
        context: PostGenerationContext
    ) -> Double {
        let base = aliveness(pool, context: context)
        guard base < 1,
              let groups = sceneGroups(pool, context: context),
              groups.count * 2 >= pool.count
        else { return base }
        return 1
    }

    private static func medianPairwiseDistance(
        _ assets: [AssetRecord],
        context: PostGenerationContext
    ) -> Double? {
        medianPairwiseDistance(assets, signals: context.signals)
    }

    static func medianPairwiseDistance(
        _ assets: [AssetRecord],
        signals: [String: VisionSignals]
    ) -> Double? {
        let vectors = assets.prefix(24).compactMap {
            signals[$0.stableID]?.featureVector
        }.filter { !$0.isEmpty }
        guard vectors.count >= 3, (vectors.first?.count ?? 0) >= 16 else {
            return nil
        }
        var distances: [Double] = []
        for lhs in 0..<(vectors.count - 1) {
            for rhs in (lhs + 1)..<vectors.count {
                if let distance = ReplayMath.vectorDistance(
                    vectors[lhs], vectors[rhs]
                ) {
                    distances.append(distance)
                }
            }
        }
        guard !distances.isEmpty else { return nil }
        return ReplayMath.percentile(distances, 0.5)
    }

    /// May this frame be the page a post ARRIVES on, and did the probe doubt
    /// it? The pure form of `PostGenerationContext`'s interest floor, split
    /// out because ranking re-picks covers after generation is over and must
    /// ask the identical question — a re-pick that rotated an UNSURE frame to
    /// the front would quietly undo `openerFirst`, which is the one thing it
    /// is not allowed to do.
    static func pageAnchorVerdict(
        asset: AssetRecord,
        signal: VisionSignals,
        configuration: TuningConfiguration
    ) -> (eligible: Bool, unsure: Bool) {
        let unsure = CoreDedupePolicy.acquisitionVerdict(
            for: asset,
            signal: signal,
            configuration: configuration
        ) == .unsure
        let eligible = !unsure
            && (signal.faceCount >= 1 || namesSomethingToLookAt(signal))
        return (eligible, unsure)
    }

    /// NOTHING WITH WRITING ON IT COVERS A POST WHILE A CLEAN SIBLING EXISTS.
    ///
    /// The cover is the one frame the reader does not choose to look at — it
    /// arrives. A newly-admitted clip of the owner's friends heroed on the
    /// sampled frame that happens to carry `Eyzi be like` burned across it,
    /// and the post reads as a forward rather than as an afternoon, while
    /// three siblings of the same minute carry no writing at all.
    ///
    /// A PREFERENCE, NOT A WALL, and the distinction is the whole rule.
    /// Writing does not make a frame junk — the junk walls already own that
    /// question, at their own bars, and this one convicts nothing. It only
    /// says the frame goes SECOND when the post has something else to open
    /// on. When it does not — every member carries writing, which is what a
    /// day at a museum of signage looks like — the post keeps its cover, and
    /// the alternative (refusing the post) would trade a memory for a
    /// preference.
    ///
    /// The bar is the acquisition wall's own corroboration geometry
    /// (`CoreDedupePolicy.carriesWritingGeometry`), not a second spelling of
    /// it, and a clip is polled across its sampled frames because a clip's
    /// top-level geometry is its prettiest frame's — the exact frame an
    /// overlay is least likely to sit on. Behind
    /// `rank.coversPreferCleanFrames`.
    static func coverIsClean(
        _ asset: AssetRecord,
        context: PostGenerationContext
    ) -> Bool {
        guard !RuleSwitches.isDisabled("rank.coversPreferCleanFrames"),
              let signal = context.signals[asset.stableID]
        else { return true }
        return coverIsClean(
            asset, signal: signal, configuration: context.configuration
        )
    }

    /// The pure form, for ranking's re-pick — which asks the identical
    /// question after generation is over and must not answer it differently.
    static func coverIsClean(
        _ asset: AssetRecord,
        signal: VisionSignals,
        configuration: TuningConfiguration
    ) -> Bool {
        guard !RuleSwitches.isDisabled("rank.coversPreferCleanFrames") else {
            return true
        }
        if CoreDedupePolicy.carriesWritingGeometry(
            signal, configuration: configuration
        ) { return false }
        guard asset.mediaType == .video else { return true }
        return !signal.videoFrames.contains {
            CoreDedupePolicy.carriesWritingGeometry(
                regions: $0.textRegionCount,
                coverage: $0.textRegionCoverage,
                configuration: configuration
            )
        }
    }

    /// HOW MUCH LIFE A FRAME OPENS WITH — face count times total face area, at
    /// the roll's own discovered face bar. Zero when nobody is in it.
    ///
    /// Count AND area, because neither alone is the thing: one enormous face
    /// is a portrait and six specks are a stadium, and what opens a post is
    /// the frame where the most people are most present.
    static func openerLife(
        _ asset: AssetRecord,
        context: PostGenerationContext
    ) -> Double {
        guard let signal = context.signals[asset.stableID] else { return 0 }
        let bar = faceAreaBar(context: context)
        let faces = signal.faceRects.filter { $0.width * $0.height >= bar }
        guard !faces.isEmpty else { return 0 }
        let area = faces.reduce(0.0) { $0 + $1.width * $1.height }
        return Double(faces.count) * area
    }

    /// THE OPENER IS CHOSEN, NOT INHERITED (wave G, G6).
    ///
    /// This used to take the FIRST member that cleared the interest floor,
    /// chronologically — so whatever the day happened to start with opened the
    /// post. On his roll that is how a car park, a ticket and a sign came to
    /// be the first thing the reader lands on, with the photograph of his
    /// friends three swipes in. The frame the scroller sees is the whole post
    /// to anybody who does not swipe, and it was being decided by the shutter.
    ///
    /// Two rules, in order:
    ///
    /// 1. **A PEOPLED FRAME ALWAYS OPENS while one is eligible.** Hard, not a
    ///    preference: no card, no sign, no plate and no landscape opens a post
    ///    that has a person in it. This extends `coverIsClean`, which already
    ///    refuses a frame carrying writing — the same idea, one rung up.
    /// 2. **Inside that field, the most valuable frame opens**: life (faces
    ///    counted and measured) weighted by how well the frame is made. When
    ///    nothing is peopled the aesthetic decides alone, which is the only
    ///    honest answer for a day of scenery.
    ///
    /// ROTATION ONLY, unchanged: the opener moves to the front and every other
    /// member stays exactly where the archetype put it, so narrative order
    /// survives behind the opener. `nil` when no member clears the interest
    /// floor — the post has no page to open on and is not built.
    ///
    /// Ablate with `gen.openerIsChosen`, where the answer is the first
    /// eligible clean frame character for character.
    static func openerFirst(
        _ ordered: [AssetRecord],
        context: PostGenerationContext
    ) -> [AssetRecord]? {
        guard !ordered.isEmpty else { return nil }
        func eligible(_ asset: AssetRecord) -> Bool {
            context.pageAnchorEligible.contains(asset.stableID)
        }
        // The clean field first; the interest floor's own answer when the post
        // has no clean member to offer.
        var field = ordered.filter {
            eligible($0) && coverIsClean($0, context: context)
        }
        if field.isEmpty { field = ordered.filter(eligible) }
        guard let first = field.first else { return nil }
        var chosen = first
        if !RuleSwitches.isDisabled("gen.openerIsChosen") {
            let peopled = field.filter { openerLife($0, context: context) > 0 }
            let contenders = peopled.isEmpty ? field : peopled
            // LIFE FIRST, THEN THE FRAME'S MAKING — as a pair rather than a
            // product, because a product needs a floor to stop a
            // zero-aesthetic frame collapsing to zero life, and that floor
            // would be a typed number doing real work. A pair needs nothing:
            // the frame with more people more present wins, and the aesthetic
            // breaks ties between frames the cast cannot separate. In the
            // peopled field every contender has life > 0; in the field with
            // none, every life is 0 and the aesthetic decides alone.
            func value(_ asset: AssetRecord) -> (life: Double, quality: Double) {
                (
                    openerLife(asset, context: context),
                    context.signals[asset.stableID]?.aestheticScore ?? 0
                )
            }
            chosen = contenders.dropFirst().reduce(contenders[0]) { best, next in
                let (b, n) = (value(best), value(next))
                if b.life != n.life { return n.life > b.life ? next : best }
                if b.quality != n.quality {
                    return n.quality > b.quality ? next : best
                }
                // Deterministic to the byte: the earlier frame keeps the seat.
                return next.creationDate == best.creationDate
                    ? (next.stableID < best.stableID ? next : best)
                    : (next.creationDate < best.creationDate ? next : best)
            }
        }
        guard let index = ordered.firstIndex(where: {
            $0.stableID == chosen.stableID
        }), index > 0 else { return ordered }
        var rotated = ordered
        let opener = rotated.remove(at: index)
        rotated.insert(opener, at: 0)
        return rotated
    }

    private static func finishCandidate(
        _ chosen: [AssetRecord],
        cluster: ClusterCandidate,
        archetype: PostArchetype,
        variant: Int,
        seed: UInt64,
        context: PostGenerationContext
    ) -> PostCandidate? {
        // ONE MOMENT IS NOT A STORY — the twin-pair collapse (wave G, G2), at
        // the mint where it costs nothing.
        //
        // The five posts that confessed the sin in their own headlines ("one
        // moment, two frames", "twice, for safety", "the second one is barely
        // different") are all bursts of two spanning 24–57 seconds. The
        // pixel-side arms cannot reach them: measured, those five pairs sit
        // 0.54–0.90 apart in the 768-d space against a same-day baseline
        // median of 0.805, so no distance separates the padding pair from the
        // real one. The RECORDED zero-fire of the old twin-pair refusal in
        // this very file says the same thing.
        //
        // The clock can. A PAIR that never leaves one sitting is not a story,
        // it is one instant photographed twice — and the bar is
        // `sittingChainGap`, the codebase's own already-fitted answer to
        // "still the same beat". A pair and not three: L1 licenses a sitting
        // to give a post up to three frames, and a rule here that convicted
        // three would legislate against a law the feed is scored on. The
        // three-frame blob has its own arm at the publication gate, where the
        // embedding gets a vote.
        //
        // Refusing here is the cheap place to do it: the same cluster's hero
        // lane is still offered, draws by `qualityOrder`, and ships the better
        // frame. The survivor competes as a normal frame. Refusing at the
        // publication gate instead would delete the moment, because that gate
        // runs after selection is closed and nothing replaces a decline.
        //
        // A hero is one frame and never reaches this; `thenAndNow` IS one
        // thing seen twice and keeps its shape. Ablate with
        // `gen.scrapsNeverLead`.
        //
        // H1 CARVES OUT THE SHOOT. A pair inside one sitting whose CAST
        // changed between the two frames is not one instant photographed
        // twice — it is two set-ups of one photoshoot, and this rule was the
        // door his Meta sign and his January family were refused at. The
        // clock still convicts everything it convicted before; it just stops
        // convicting on the clock ALONE.
        if !RuleSwitches.isDisabled("gen.scrapsNeverLead"),
           chosen.count == 2,
           archetype != .thenAndNow,
           !chosen.contains(where: \.isFavorite),
           !isPhotoshoot(chosen, context: context) {
            let span = abs(
                chosen[0].creationDate.timeIntervalSince(chosen[1].creationDate)
            )
            if span <= sittingChainGap {
                PostGenerationTrace.log(
                    cluster.id,
                    "\(archetype) v\(variant): NIL twinPair span="
                        + String(format: "%.0fs", span)
                )
                return nil
            }
        }
        // NOTE, measured 2026-08-08: an "all-download post must be >= 3
        // frames" batch floor sat here and was REMOVED. On the harness roll
        // it cost 3 must-clusters (real two-frame friend-share moments the
        // probe had already vouched) and removed zero junk — the leaked
        // 2-frame binge post dies without it, because the probe condemns its
        // unvouchable member at dedupe and the lone-card bar refuses the
        // survivor a page of its own. Frame truth is the probe's job; the
        // session flag's structural work is the lone-card bar, not a count.
        let ordered = order(
            chosen,
            archetype: archetype,
            variant: variant,
            seed: seed,
            context: context
        )
        // NOTHING OPENS A POST THAT CANNOT BE A PAGE. Whatever shape a post
        // takes, its first frame is the one the scroller lands on — full bleed
        // for a hero and a carousel, the largest tile of a mosaic. So the
        // interest floor is enforced on the OPENER, not on the membership: a
        // frame that cannot anchor still rides inside the post, it just stops
        // being the thing the reader is shown first.
        //
        // Rotation, not truncation, and never a re-sort: the earliest member
        // that clears the floor moves to the front and everything else keeps
        // the order the archetype gave it.
        //
        // A post where NO member clears the floor is refused ONLY when the
        // whole post is one page. Refusing the multi-frame shapes as well was
        // measured twice and it costs eight to twelve nice clusters for no
        // extra junk: a mosaic is a contact sheet where no tile is the page,
        // a carousel's caption belongs to the post rather than to the frame,
        // and the tiled month grid is exactly where the demoted frames were
        // promised they would land — refusing the grid turns the demotion
        // back into the deletion this whole mechanism exists to avoid. The
        // one-frame case is already refused upstream by `filteredForLonePost`
        // and repeated here because a hero is not the only way a post reaches
        // one frame.
        //
        // MEASURED, do not re-buy without measuring again. Refusing the
        // carousel too (`assembly.carouselExemption`) costs five nice clusters
        // — 552 to 547 — and removes not one junk frame; refusing every shape
        // (`assembly.multiFrameExemption`) costs fifteen and also removes
        // none. Both switches are here so the next person can re-run the
        // comparison rather than re-argue it. The price of the exemption is
        // real and visible: a three-frame montage whose every member fails the
        // floor keeps its order, so the schnitzel-over-the-sink page is still
        // page one of that post. It is no longer a post of nothing else.
        let selected: [AssetRecord]
        let anchored = RuleSwitches.isDisabled("assembly.interestFloorOpener")
            ? ordered
            : openerFirst(ordered, context: context)
        let layout = PostLayout.of(archetype: archetype, frameCount: ordered.count)
        if let anchored {
            selected = anchored
        } else if RuleSwitches.isDisabled("assembly.multiFrameExemption")
            || layout == .single
            || (layout == .carousel
                && RuleSwitches.isDisabled("assembly.carouselExemption")) {
            PostGenerationTrace.log(
                cluster.id,
                "\(archetype) v\(variant): NIL no member clears the interest floor"
            )
            return nil
        } else {
            selected = ordered
        }

        let frame = frameKind(for: archetype)
        let cropHints = Dictionary(uniqueKeysWithValues: selected.map { asset in
            (
                asset.stableID,
                CropPlanner.hint(
                    for: asset,
                    signal: context.signals[asset.stableID],
                    frame: frame
                )
            )
        })
        let trims = Dictionary(uniqueKeysWithValues: selected.compactMap { asset -> (String, VideoTrim)? in
            guard asset.mediaType == .video else { return nil }
            return (
                asset.stableID,
                bestVideoTrim(for: asset, signal: context.signals[asset.stableID])
            )
        })
        let caption = captionInputs(
            selected,
            cluster: cluster,
            context: context
        )
        let selectedIDs = Set(selected.map(\.stableID))
        // EVENT PROVENANCE IS A CLAIM, AND SOME CLUSTERS DECLINE TO MAKE IT.
        //
        // Six builders above (`day:*:uncovered-lone`, `day:*:uncovered`,
        // `subject:*`, `day:*:footnotes`, `month:*:footnotes`,
        // `quarter:*:residue`) assemble a BAG: frames that share a calendar
        // bucket and nothing else. They set `eventIDs = nil` to say so, and
        // this line used to re-derive the list from the frames anyway,
        // overruling them.
        //
        // What that cost, measured on the reference roll: in `budgetWall`'s
        // union-find an aggregate stops being a member and becomes a HUB —
        // one dog catalogue claiming eighteen capture events welds eighteen
        // unrelated occasions into a single component, which is the mechanism
        // wave 3 had to defend against with a span test. And in
        // `spreadRepetition` a catalogue wearing a lens the form ledger reads
        // spends eighteen real occasions' worth of spacing budget, delaying
        // posts that share nothing with it and banking the debt at the tail.
        //
        // `claimsOccasion == nil` still means "unknown, derive it", which is
        // what every lens cluster means, so the legitimate case is untouched.
        // `REPLAY_DISABLE=generation.eventClaimHonesty` restores the old
        // behaviour exactly.
        //
        // FOUR of the six builders withdraw the claim, not six. The two
        // footnote bags keep theirs, and the measurement that decided it is
        // recorded at their sites. The short version: `provenance.eventIDs` is
        // read downstream for two different questions — the fold graph and
        // occasion spacing (a CLAIM question) and exposure fatigue (a DELIVERY
        // question) — so a post that withdraws its claim also stops paying
        // fatigue, and a bag that pays no fatigue climbs into the opening.
        let claimsOccasion = cluster.claimsOccasion ?? true
        let derived = context.events.isEmpty ? nil : context.events
            .filter { !selectedIDs.isDisjoint(with: $0.assetIDs) }
            .map(\.id)
        let honest = !RuleSwitches.isDisabled("generation.eventClaimHonesty")
        let eventIDs: [String]? = (honest && !claimsOccasion) ? nil : derived
        return PostCandidate(
            id: "\(cluster.id):\(archetype.rawValue):v\(variant):\(seed)",
            clusterID: cluster.id,
            lens: cluster.lens,
            archetype: archetype,
            orderedAssetIDs: selected.map(\.stableID),
            cropHints: cropHints,
            videoTrims: trims,
            captionInputs: caption,
            musicMood: mood(for: cluster, selected: selected, context: context),
            cohesionScore: cluster.cohesionScore ?? 1,
            noveltySeed: seed,
            eventIDs: eventIDs,
            // Computed here because this is the last stage that holds the
            // `AssetRecord`s; `drawnLayout` resolves on the spec alone.
            tileDimensionsAgree: PostLayout.framesTile(
                dimensions: selected.map { ($0.pixelWidth, $0.pixelHeight) }
            ),
            frameEventIDs: honest ? derived : nil
        )
    }

    private static func targetCount(
        for archetype: PostArchetype,
        available: Int,
        storyFloor: Int,
        lengthRatio: Double,
        configuration: TuningConfiguration = .default,
        generator: inout ReplaySeededGenerator
    ) -> Int {
        let range: ClosedRange<Int>
        // Short posts win for ordinary moments: two spaced four-frame stories
        // beat one nine-frame dump (device feedback). But length must follow
        // depth — a 56-asset concert night told in six frames reads as the
        // feed not caring. Deep qualified pools raise BOTH bounds; the spread
        // gate has already vetoed pools that are one scene re-shot.
        // Length follows depth continuously rather than in two steps: a
        // thirteen-frame chapter shipping five frames withheld more than it
        // showed. Roughly three fifths of what qualified, floored at the story
        // minimum and capped where a carousel stops being scrollable.
        // Length follows depth, but stays a RANGE: a fixed target makes every
        // re-telling of a cluster draw the same frames, and refresh then has
        // no novel cut to offer (a trip montage refreshed once, then returned
        // nothing). Low end is half the qualified pool, high end four fifths,
        // capped where a carousel stops being scrollable.
        func proportional(_ ceiling: Int) -> ClosedRange<Int> {
            let floor = max(2, min(storyFloor, 6))
            // Both bounds respect the ceiling. The low bound once didn't, so a
            // 36-frame pool asked for AT LEAST 25 — the cap existed only when
            // pools were small enough not to need it, and 25-frame montages
            // shipped ("January 4, all of it").
            let low = min(
                ceiling,
                max(floor, Int((Double(available) * lengthRatio * 0.7).rounded()))
            )
            let high = max(low, min(ceiling, Int((Double(available) * lengthRatio).rounded())))
            return low...high
        }
        switch archetype {
        case .tripRecap, .seasonRecap, .thenAndNow:
            range = recapFrameRange(
                archetype: archetype, available: available, storyFloor: storyFloor
            )
        case .montage:
            range = proportional(max(4, configuration.montageMaximumFrames))
        case .photoDump:
            range = proportional(max(4, configuration.photoDumpMaximumFrames))
        case .heroShot: range = 1...1
        }
        guard available >= range.lowerBound else { return 0 }
        let ceiling = min(available, range.upperBound)
        return range.lowerBound + generator.index(upperBound: ceiling - range.lowerBound + 1)
    }

    private static func greedySelect(
        count: Int,
        from allAssets: [AssetRecord],
        cluster: ClusterCandidate,
        archetype: PostArchetype,
        variant: Int,
        seed: UInt64,
        pinned: [AssetRecord] = [],
        context: PostGenerationContext
    ) -> [AssetRecord] {
        // The caller has already restricted this pool to assets above the
        // quality floor and sized `count` against it, so no starvation
        // relaxation is needed or wanted here. Pinned anchors enter as
        // already-selected: coverage and diversity then naturally repel
        // lookalikes of the anchor instead of re-selecting them.
        let pinnedIDs = Set(pinned.map(\.stableID))
        var pool = allAssets.filter { !pinnedIDs.contains($0.stableID) }

        // Near-duplicate collapse *within a post*: seven frames of the same
        // sleeping dog shipped in one recap because dedupe only collapses
        // rapid captures, and a nap gets photographed all afternoon. The
        // threshold is relative to the pool's own pairwise scale, so it holds
        // in both the compact and full embedding spaces.
        let dupeThreshold: Double? = {
            let vectors = pool.prefix(40).compactMap {
                context.signals[$0.stableID]?.featureVector
            }.filter { !$0.isEmpty }
            guard vectors.count >= 4 else { return nil }
            // Distances only mean "same picture" in a space wide enough to
            // discriminate; low-dimensional vectors (synthetic fixtures,
            // degraded adapters) place distinct shots of one occasion nearly
            // on top of each other and must not trigger collapse.
            guard (vectors.first?.count ?? 0) >= 16 else { return nil }
            var distances: [Double] = []
            for lhs in 0..<(vectors.count - 1) {
                for rhs in (lhs + 1)..<vectors.count {
                    if let distance = ReplayMath.vectorDistance(
                        vectors[lhs], vectors[rhs]
                    ) {
                        distances.append(distance)
                    }
                }
            }
            guard !distances.isEmpty else { return nil }
            let median = ReplayMath.percentile(distances, 0.5)
            // 0.30 is dupe territory in Euclidean unit-vector space no
            // matter the pool: seven near-identical takes of one video scene
            // once escaped a purely relative threshold because their whole
            // pool median was tiny.
            //
            // The relative term needs a ceiling as much as a floor. On a
            // broad day pool (median pairwise ≈ 1.0) `median * 0.5` swells
            // past 0.5 and this sweep stops removing duplicates and starts
            // removing *moments*: on one fully-labelled day, eight distinct
            // hand-labelled clusters sat 0.41–0.48 from a picked frame and
            // were deleted from the pool as "dupes" — in every variant,
            // because the removal is variant-independent. Scene-level
            // redundancy is capFramesPerScene's job after selection; this
            // sweep is only for same-picture collapse, so it stays near the
            // dupe scale.
            let cap = context.configuration.greedyDupeDistanceCap
            return median > 0 ? min(cap, max(0.30, median * 0.5)) : nil
        }()

        let start = pool.map(\.creationDate).min() ?? context.referenceDate
        let end = pool.map(\.creationDate).max() ?? start
        let span = max(1, end.timeIntervalSince(start))
        let cohesionByID = Dictionary(
            uniqueKeysWithValues: cluster.assetCohesion.map { ($0.assetID, $0.fit) }
        )
        let weights = context.configuration.selectionWeights
        // Which distinct scene each frame belongs to. The additive diversity
        // term rewards being far from the average of what's chosen, which
        // stops discriminating once a post holds several scenes — frame nine
        // of a concert scores the same whether it shows a ninth moment or a
        // better-lit third take of the first. Coverage is won by *moments*:
        // on the fully-labelled roll, the largest miss bucket (49 deserving
        // moments) was occasions that shipped a post built from re-takes of
        // the moments already in it. An unrepresented scene gets a flat bonus
        // large enough to beat any quality gap; after every scene is in, the
        // usual scoring resumes.
        var sceneByAssetID: [String: Int] = [:]
        if let groups = sceneGroups(pool, context: context) {
            for (index, members) in groups.enumerated() {
                for asset in members {
                    sceneByAssetID[asset.stableID] = index
                }
            }
        }
        var representedScenes = Set<Int>()
        var selected: [AssetRecord] = pinned
        for anchor in pinned {
            if let scene = sceneByAssetID[anchor.stableID] {
                representedScenes.insert(scene)
            }
        }
        // Two frames taken seconds apart need far less visual distance to be
        // the same picture than two taken an hour apart: a burst retake and
        // its twin are one moment however the embedding scores them. Inside
        // the codebase's own rapid-sequence window the bar widens to the
        // lookalike radius it already uses for "the same moment"; beyond it
        // only the dupe scale removes, so distinct moments minutes apart
        // survive. No new constants.
        func sweepBar(_ threshold: Double, _ lhs: AssetRecord, _ rhs: AssetRecord) -> Double {
            let gap = abs(lhs.creationDate.timeIntervalSince(rhs.creationDate))
            guard gap <= context.configuration.burstMaximumGap else { return threshold }
            return max(threshold, context.configuration.dedupeDistance * 1.5)
        }
        if let dupeThreshold {
            for anchor in pinned {
                guard let anchorVector = context.signals[anchor.stableID]?
                    .featureVector, !anchorVector.isEmpty else { continue }
                pool.removeAll { candidate in
                    guard let vector = context.signals[candidate.stableID]?
                        .featureVector, !vector.isEmpty else { return false }
                    let distance = ReplayMath.vectorDistance(vector, anchorVector)
                    let bar = sweepBar(dupeThreshold, candidate, anchor)
                    return distance.map { $0 < bar } ?? false
                }
            }
        }
        while selected.count < count, !pool.isEmpty {
            let scored = pool.map { asset -> (AssetRecord, Double) in
                let signal = context.signals[asset.stableID]
                let cropability = CropPlanner.cropability(
                    asset: asset,
                    signal: signal,
                    frame: frameKind(for: archetype)
                )
                let quality = context.frameWorth(asset.stableID)
                    * (0.85 + 0.15 * cropability)
                let cohesion = cohesionByID[asset.stableID] ?? 1
                let coverage: Double
                if selected.isEmpty {
                    let position = asset.creationDate.timeIntervalSince(start) / span
                    coverage = 0.55 + 0.45 * abs(position - 0.5) * 2
                } else {
                    let nearest = selected.map {
                        abs($0.creationDate.timeIntervalSince(asset.creationDate)) / span
                    }.min() ?? 0
                    coverage = min(1, nearest * Double(count))
                }
                let people = min(1, Double(signal?.faceCount ?? 0) / 3)
                let diversity: Double
                if selected.isEmpty {
                    diversity = 0.5
                } else {
                    let distances = selected.compactMap {
                        ReplayMath.vectorDistance(
                            signal?.featureVector ?? [],
                            context.signals[$0.stableID]?.featureVector ?? []
                        )
                    }
                    diversity = distances.isEmpty
                        ? 0.5
                        : min(1, distances.reduce(0, +) / Double(distances.count) * 2)
                }
                let jitterSeed = ReplayMath.stableSeed(String(seed), asset.stableID)
                var jitterGenerator = ReplaySeededGenerator(seed: jitterSeed)
                let jitter = jitterGenerator.nextUnit() * weights.seedJitter
                let variantLane = Int(ReplayMath.stableSeed(asset.stableID) % 3)
                let variantDiversity = variantLane == variant % 3
                    ? weights.variantLaneDiversity : 0
                // A long crowd/performance video is the most rewatchable
                // artifact of a night out, and exactly what the aesthetic
                // model under-grades (dark, blurred, loud). Duration carries
                // the intent: an 80-second deliberately-held recording IS the
                // memory, while a 3-second pocket clip is not — and without
                // the steep duration term the beloved 80s crowd video lost
                // its scene slot to a prettier 3-second clip (ae 0.77 vs
                // 0.38; the aesthetic deficit needs ~0.14 to overcome).
                // …but the knee must not be set where only a held recording
                // counts. Measured on a real concert night: of thirty clips,
                // the eight that shipped averaged 53s and the twenty-two left
                // behind averaged 11s — every single one between 3 and 18
                // seconds. Nobody films forty-five seconds every time, and a
                // fifteen-second clip of the crowd is no less the memory. The
                // longest held recording is separately pinned as the post's
                // anchor, so it does not need the curve to protect it too.
                // …and the clip that is alive rather than pretty gets the same
                // bonus, for the same reason: see `isAliveClip`. The whole
                // point of this term is that the aesthetic model under-grades
                // a night out, so gating it on that model's own score was the
                // hole in it.
                let experienceVideo: Double
                if winsExperienceSeat(asset, context: context) {
                    let knee = max(1, context.configuration.experienceVideoDurationKnee)
                    experienceVideo = context.configuration.experienceVideoBonusBase
                        + context.configuration.experienceVideoBonusSpan
                        * min(1, asset.duration / knee)
                } else {
                    experienceVideo = 0
                }
                let sceneNovelty: Double
                if let scene = sceneByAssetID[asset.stableID],
                   !representedScenes.contains(scene) {
                    sceneNovelty = 0.5
                } else {
                    sceneNovelty = 0
                }
                let score = quality * weights.quality
                    + cohesion * weights.cohesion
                    + coverage * weights.coverage
                    + people * weights.people
                    + diversity * weights.diversity
                    + sceneNovelty
                    + jitter
                    + variantDiversity
                    + experienceVideo
                return (asset, score)
            }
            let best = scored.sorted {
                $0.1 == $1.1 ? $0.0.stableID < $1.0.stableID : $0.1 > $1.1
            }.first!
            selected.append(best.0)
            if let scene = sceneByAssetID[best.0.stableID] {
                representedScenes.insert(scene)
            }
            pool.removeAll { $0.stableID == best.0.stableID }
            if let dupeThreshold,
               let bestVector = context.signals[best.0.stableID]?.featureVector,
               !bestVector.isEmpty {
                let dupes = pool.filter { candidate in
                    guard let vector = context.signals[candidate.stableID]?
                        .featureVector, !vector.isEmpty else { return false }
                    let distance = ReplayMath.vectorDistance(vector, bestVector)
                    let bar = sweepBar(dupeThreshold, candidate, best.0)
                    return distance.map { $0 < bar } ?? false
                }
                if !dupes.isEmpty {
                    let dupeIDs = Set(dupes.map(\.stableID))
                    pool.removeAll { dupeIDs.contains($0.stableID) }
                }
            }
        }
        // Collapsing dupes may return fewer than asked; the caller shrinks
        // the post rather than padding it back with lookalikes.
        return selected
    }

    /// Very large season/place/trip pools are reduced once, before emitting
    /// variants. Half the budget is stratified over time and half preserves
    /// the strongest aesthetic/people frames. This bounds Stage E work while
    /// retaining both chronological coverage and quality extrema.
    /// Cuts a long occasion into contiguous chapters at its own longest
    /// pauses. Photographing stops while something else happens — walking to
    /// the venue, sitting down to eat — so the biggest gaps are where the
    /// night actually changed chapter. Falls back to nothing (one post) unless
    /// every chapter clears the minimum, so a rich stretch is never traded for
    /// a set of stubs.
    /// Mean feature vector of a set, when the space can support the judgment.
    static func centroid(
        _ assets: [AssetRecord],
        context: PostGenerationContext
    ) -> [Double]? {
        let vectors = assets.compactMap { asset -> [Double]? in
            guard let vector = context.signals[asset.stableID]?.featureVector,
                  vector.count >= 16 else { return nil }
            return vector
        }
        guard let width = vectors.first?.count, vectors.count >= 2,
              vectors.allSatisfy({ $0.count == width }) else { return nil }
        var mean = [Double](repeating: 0, count: width)
        for vector in vectors {
            for index in 0..<width { mean[index] += vector[index] }
        }
        let count = Double(vectors.count)
        for index in 0..<width { mean[index] /= count }
        return mean
    }

    /// Merges neighbouring chapters that look like the same thing. A night
    /// that changed rooms is several posts; a night that just kept going is
    /// one, however many frames it left — the guard that keeps chaptering
    /// from shredding a story that earned its length.
    static func mergeSimilarChapters(
        _ chapters: [[AssetRecord]],
        context: PostGenerationContext
    ) -> [[AssetRecord]] {
        guard chapters.count >= 2 else { return chapters }
        // A pause the occasion itself calls long is a chapter boundary no
        // matter what the frames look like. Appearance alone is the wrong
        // test for a continuous event: a concert, a match, a wedding
        // reception look the same from first frame to last, so a visual
        // merge folds the whole night back into one post — the arrival, the
        // set and the encore all read as "the same scene". The bar is drawn
        // from this occasion's own spacing rather than a fixed number of
        // minutes, so it means the same thing for a four-hour concert and a
        // twenty-minute walk.
        let flattened: [AssetRecord] = chapters.flatMap { $0 }
        let chronological: [AssetRecord] = flattened.sorted {
            (lhs: AssetRecord, rhs: AssetRecord) -> Bool in
            if lhs.creationDate == rhs.creationDate {
                return lhs.stableID < rhs.stableID
            }
            return lhs.creationDate < rhs.creationDate
        }
        var gaps: [Double] = []
        for index in 1..<max(1, chronological.count) {
            let earlier: Date = chronological[index - 1].creationDate
            let later: Date = chronological[index].creationDate
            gaps.append(later.timeIntervalSince(earlier))
        }
        let pauseBar: Double = gaps.isEmpty
            ? Double.infinity
            : ReplayMath.percentile(gaps, 0.9)
        var result: [[AssetRecord]] = [chapters[0]]
        for chapter in chapters.dropFirst() {
            var boundaryGap: Double = 0
            if let start: Date = chapter.first?.creationDate,
               let end: Date = result[result.count - 1].last?.creationDate {
                boundaryGap = start.timeIntervalSince(end)
            }
            guard boundaryGap < pauseBar else {
                result.append(chapter)
                continue
            }
            guard let previous = centroid(result[result.count - 1], context: context),
                  let current = centroid(chapter, context: context) else {
                result.append(chapter)
                continue
            }
            let distance = zip(previous, current)
                .reduce(0.0) { $0 + ($1.0 - $1.1) * ($1.0 - $1.1) }
                .squareRoot()
            if distance < context.configuration.chapterMinimumSceneChange {
                // A MERGE MAY FOLD TELLINGS. IT MAY NOT FOLD KINDS.
                //
                // Corroboration and kind-split are the same law read on two
                // axes, and until they were run in the same room the first
                // could silently delete the second's answer. His Old Trafford
                // afternoon is the case: cut into four chapters, the third of
                // which read as TWO KINDS (nine frames of the match, five of
                // the posed group) and shipped as the brief's own example. Fold
                // it into its neighbour — every frame of it looks like the same
                // stadium, so the centroid test says yes — and the 23-frame
                // union no longer partitions at all: the cast vote that
                // separated poses from match now falls inside one sitting and
                // the guard folds it. The day went from four tellings to two,
                // and the split the brief was written for disappeared into a
                // merge that was doing its job.
                //
                // So: if the union reads as ONE kind while a side read as
                // several, the boundary the merge is about to erase is a KIND
                // boundary, and the merge stands down. When the union still
                // partitions the merge is free — the partition simply re-cuts
                // it — which is why only the losing case is refused.
                //
                // Priced by `gen.mergeKeepsKinds` (under `gen.oneMintingLaw`).
                if mergeKeepsKindsIsLive,
                   foldWouldEraseAKind(
                       result[result.count - 1], chapter, context: context
                   ) {
                    result.append(chapter)
                    continue
                }
                result[result.count - 1].append(contentsOf: chapter)
            } else {
                result.append(chapter)
            }
        }
        return result
    }

    static var mergeKeepsKindsIsLive: Bool {
        !RuleSwitches.isDisabled("gen.oneMintingLaw")
            && !RuleSwitches.isDisabled("gen.mergeKeepsKinds")
    }

    /// Does folding `right` into `left` destroy a partition one of them had?
    /// The union is asked first because it is the cheap disqualifier: a union
    /// that still reads as several kinds cannot have erased one.
    private static func foldWouldEraseAKind(
        _ left: [AssetRecord],
        _ right: [AssetRecord],
        context: PostGenerationContext
    ) -> Bool {
        let floor = kindFloor(context: context)
        func partitions(_ pool: [AssetRecord]) -> Bool {
            kindPartitions(pool, minimum: floor, context: context).count >= 2
        }
        guard !partitions(left + right) else { return false }
        return partitions(right) || partitions(left)
    }

    // MARK: - Sub-scene chapters

    /// The four things that change when a day moves on, measured between two
    /// frames that follow each other. A shutter pause was the only one the
    /// pipeline ever read, and on his roll that answered almost nothing:
    /// nine clusters in the entire library reached the chapter branch and
    /// eight of the nine found no cut, so a 09:47-to-19:11 zoo day shipped as
    /// one 25-frame carousel.
    ///
    /// `nil` means "this channel cannot speak about this pair" — no GPS on
    /// one side, no embedding, no signal at all. A silent channel never votes
    /// and never blocks; it is not evidence of sameness.
    struct SubSceneChannels {
        var pause: [Double] = []
        var move: [Double?] = []
        var look: [Double?] = []
        var cast: [Double?] = []

        var names: [String] { ["pause", "move", "look", "cast"] }

        func values(_ name: String) -> [Double?] {
            switch name {
            case "pause": return pause.map { Optional($0) }
            case "move": return move
            case "look": return look
            default: return cast
            }
        }
    }

    /// THE POOL'S OWN BAR for one channel, and the single subtlest decision in
    /// this file.
    ///
    /// Tukey's fence (Q3 + 1.5·IQR) is the right instrument for a channel with
    /// a tail — `pause` and `move` are exactly that, spanning one second to
    /// four hours inside a single day, and an outlier there is unmistakable.
    /// It is the WRONG instrument for a bounded channel. Measured on his roll
    /// in the 768-d space the device runs in, the `look` distance between two
    /// frames that follow each other inside one day runs 0.44 to 1.06 with a
    /// quartile spread of 0.29 — so Tukey's fence lands at 1.34, ABOVE the
    /// largest distance the channel can produce. A fence above the maximum is
    /// not a strict bar, it is a disconnected wire: `look` could never fire,
    /// and a rule needing two channels could then never fire either. That is
    /// not a tuning miss, it is distance concentration in high dimensions, and
    /// it would have made the whole idea measure as "no effect".
    ///
    /// So: an outlier fence where the channel has a tail to be an outlier in,
    /// and the pool's own top quartile where it does not. Both are read off
    /// this pool's own distribution — nothing here is a typed number.
    /// A channel whose values are all identical has said nothing and never
    /// fires, which is what keeps a uniform pool whole.
    static func poolFence(_ values: [Double?]) -> Double? {
        let present = values.compactMap { $0 }.sorted()
        guard present.count >= 4, let low = present.first,
              let high = present.last, high > low else { return nil }
        let quartileOne = ReplayMath.percentile(present, 0.25)
        let quartileThree = ReplayMath.percentile(present, 0.75)
        let outlierFence = quartileThree + 1.5 * (quartileThree - quartileOne)
        return outlierFence <= high ? outlierFence : quartileThree
    }

    /// The LIBRARY's own idea of a real break, so a pool can never invent one
    /// out of its own noise. Within-event spacing is what "still the same
    /// beat" looks like for THIS owner — a fast shooter and a deliberate one
    /// get different numbers from the same code. Events come from the
    /// pipeline's own segmenter; when there are none to read (a bare context,
    /// a tiny library) the library's whole adjacent-gap distribution answers
    /// the same question with more noise and no typed fallback.
    static func libraryBreakBars(
        context: PostGenerationContext
    ) -> (pause: Double, move: Double) {
        var gaps: [Double] = []
        var moves: [Double] = []
        let byID = Dictionary(
            context.assets.map { ($0.stableID, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        func accumulate(_ run: [AssetRecord]) {
            guard run.count >= 2 else { return }
            let ordered = run.sorted { $0.creationDate < $1.creationDate }
            for index in 1..<ordered.count {
                gaps.append(
                    ordered[index].creationDate
                        .timeIntervalSince(ordered[index - 1].creationDate)
                )
                if let move = metresBetween(ordered[index - 1], ordered[index]) {
                    moves.append(move)
                }
            }
        }
        let events = context.events.filter { $0.assetIDs.count >= 2 }
        if events.isEmpty {
            accumulate(context.assets)
        } else {
            for event in events {
                accumulate(event.assetIDs.compactMap { byID[$0] })
            }
        }
        // No spacing to read at all: no bar, so condition (a) can never pass
        // and nothing splits. Silence is not permission.
        let pause = gaps.isEmpty
            ? Double.infinity
            : ReplayMath.percentile(gaps, 0.5)
        let move = moves.isEmpty
            ? Double.infinity
            : ReplayMath.percentile(moves, 0.9)
        return (pause, move)
    }

    /// Great-circle metres. `nil` when either frame has no fix — most of a
    /// camera roll on most days, and the reason `move` is a channel that may
    /// stay silent rather than one that reads zero.
    static func metresBetween(_ lhs: AssetRecord, _ rhs: AssetRecord) -> Double? {
        guard let a = lhs.coordinate, let b = rhs.coordinate else { return nil }
        let earthRadius = 6_371_000.0
        let toRadians = Double.pi / 180
        let lat1 = a.latitude * toRadians
        let lat2 = b.latitude * toRadians
        let deltaLat = (b.latitude - a.latitude) * toRadians
        let deltaLon = (b.longitude - a.longitude) * toRadians
        let h = sin(deltaLat / 2) * sin(deltaLat / 2)
            + cos(lat1) * cos(lat2) * sin(deltaLon / 2) * sin(deltaLon / 2)
        return 2 * earthRadius * atan2(h.squareRoot(), (1 - h).squareRoot())
    }

    /// How many people are in the frame, in the only resolution that survives
    /// a face detector: nobody, a couple, a crowd. The exact count wobbles
    /// frame to frame on the same two people; the band does not.
    static func peopleBand(
        _ asset: AssetRecord,
        bar: Double,
        context: PostGenerationContext
    ) -> Double? {
        guard let signal = context.signals[asset.stableID] else { return nil }
        let faces = signal.faceRects.filter { $0.width * $0.height >= bar }.count
        return faces == 0 ? 0 : (faces <= 2 ? 1 : 2)
    }

    /// SUB-SCENE CHAPTERS. His ask, in his words: "you see all the stuff i
    /// took in an old trafford trip, can i break this down to get as many
    /// posts as possible making them as good as possible… has to generalize
    /// to all camerarolls".
    ///
    /// A seam is where the occasion actually changed, and it is admitted two
    /// ways:
    ///
    ///   • ONE channel at an undeniable bar. A pause so long it is a break by
    ///     any standard needs no corroboration — this is the concert law the
    ///     shutter-pause rule already carried, kept whole, because arrival,
    ///     set and encore look identical from first frame to last and a rule
    ///     that demanded a scene change folded whole nights into one post
    ///     (measured then: concert clips 17 -> 3).
    ///
    ///   • TWO channels at the pool's own bar, on a pair that is already a
    ///     real break on the LIBRARY's scale. This is the new half, and it is
    ///     what finds the seams a clock alone cannot see: the walk from the
    ///     concourse to the seats, the move from the aquarium to the parrots.
    ///
    /// Both halves are read off distributions, never typed, so a uniform pool
    /// has no bars to clear and stays one post however long it ran, and a
    /// varied pool splits exactly where it varied. `REPLAY_DISABLE=
    /// gen.subSceneChapters` returns the call site to the shutter-pause rule.
    static func subSceneChapters(
        _ assets: [AssetRecord],
        target: Int,
        minimum: Int,
        context: PostGenerationContext
    ) -> [[AssetRecord]] {
        guard !RuleSwitches.isDisabled("gen.subSceneChapters") else {
            return timeGapChapters(
                assets, target: target, minimum: minimum, context: context
            )
        }
        let chronological = assets.sorted {
            $0.creationDate == $1.creationDate
                ? $0.stableID < $1.stableID
                : $0.creationDate < $1.creationDate
        }
        guard chronological.count >= minimum * 2 else { return [] }

        let faceBar = faceAreaBar(context: context)
        var channels = SubSceneChannels()
        for index in 1..<chronological.count {
            let earlier = chronological[index - 1]
            let later = chronological[index]
            channels.pause.append(
                later.creationDate.timeIntervalSince(earlier.creationDate)
            )
            channels.move.append(metresBetween(earlier, later))
            channels.look.append(lookDistance(earlier, later, context: context))
            if let before = peopleBand(earlier, bar: faceBar, context: context),
               let after = peopleBand(later, bar: faceBar, context: context) {
                channels.cast.append(abs(before - after))
            } else {
                channels.cast.append(nil)
            }
        }

        let fences: [String: Double] = channels.names.reduce(into: [:]) {
            if let fence = poolFence(channels.values($1)) { $0[$1] = fence }
        }
        let libraryBars = libraryBreakBars(context: context)
        // The undeniable-pause arm, unchanged from the rule this replaces: a
        // real pause in absolute terms AND an outlier against this occasion's
        // own median spacing, so a slow deliberate shooter's normal pace never
        // reads as a seam.
        let poolMedianGap = ReplayMath.percentile(channels.pause, 0.5)
        let soloPauseBar = max(15 * 60, poolMedianGap * 8)

        // THE UNDENIABLE BAR (wave G, G7). Scale-free, and it decides only
        // PRECEDENCE — it invents no seam the two arms above did not already
        // find.
        //
        // The Universal failure, measured on his live queue: a fourteen-frame
        // chapter spanning 8.6 hours with intra-day gaps of 42, 133, 120 and
        // 205 MINUTES shipped as one post. Every one of those gaps was found
        // as a seam. All four were then thrown away downstream — by the
        // `ceiling`, which lets a pool hold about one chapter per pacing
        // target, and by the size floor, which is the CHAPTER floor and
        // refuses to leave a beat of three or four frames beside a big one.
        // The day's own evidence lost to the day's own arithmetic.
        //
        // A gap that clears both the pool's own outlier fence AND
        // `pauseUndeniableFactor` times the pool's own median spacing is not a
        // statistic, it is the day stopping. Two relative bars, read off this
        // pool; no absolute anywhere. Such a seam is taken FIRST, is exempt
        // from the ceiling, and answers to the STORY floor rather than the
        // chapter floor — a beat that is genuinely a separate sitting is a
        // telling at three frames, which is the floor every story shape keeps
        // now. His mountain rule still vetoes it: near-duplicates never
        // straddle a seam, however long the pause.
        //
        // Ablate with `gen.pauseUndeniable`, where an undeniable seam is an
        // ordinary one and the old ordering is restored character for
        // character.
        let undeniableLive = !RuleSwitches.isDisabled("gen.pauseUndeniable")
        let undeniableBar = max(
            fences["pause"] ?? .infinity,
            poolMedianGap * pauseUndeniableFactor
        )
        var seams: [
            (index: Int, votes: Int, solo: Bool, undeniable: Bool, pause: Double)
        ] = []
        for offset in 0..<(chronological.count - 1) {
            let pause = channels.pause[offset]
            let move = channels.move[offset]
            // (a) a real break on the LIBRARY's own scale.
            let realBreak = pause >= libraryBars.pause
                || (move.map { $0 >= libraryBars.move } ?? false)
            // (b) two channels calling it unusual for THIS pool.
            var votes = 0
            for name in channels.names {
                guard let fence = fences[name],
                      let value = channels.values(name)[offset],
                      value > fence else { continue }
                votes += 1
            }
            let undeniable = undeniableLive && pause >= undeniableBar
            // The evidence is weighed BEFORE the clock gets to speak alone.
            // Testing the long-pause arm first labelled every strong seam
            // "solo" whenever it also happened to be a long wait — which is
            // most of them, since days that change tend to pause while they do
            // it — and the pacing cap then held a three-beat day to two posts.
            if realBreak, votes >= 2 {
                seams.append((offset + 1, votes, false, undeniable, pause))
            } else if pause >= soloPauseBar {
                seams.append((offset + 1, 1, true, undeniable, pause))
            }
        }
        guard !seams.isEmpty else { return [] }

        // HOW MANY CHAPTERS THE MATERIAL CAN CARRY: never more than the frames
        // can fill at the floor, never more than the pacing target wants —
        // about one chapter per `target` frames — and never fewer than two
        // when a seam was found at all. That last clause is what lets a
        // ten-frame afternoon become its two halves; `count / target` is zero
        // below the target and would otherwise forbid the exact case this
        // rule was written for.
        //
        // Letting strong multi-channel seams run past the pacing target to
        // the material floor was tried and MEASURED WORSE on his roll, which
        // is why it is not here. It changed two pools — a 20-frame outing
        // [8,12] -> [8,8,4] and a 23-frame day [10,13] -> [10,4,9] — and the
        // feed paid for those two extra posts with its median size (3 -> 2),
        // three more single-card posts (42 -> 45) and a whole moment told
        // (63 -> 62). A third chapter that strands four frames does not make
        // another story; it shakes frames loose that then ship alone, which
        // is the complaint the whole run exists to answer.
        let ceiling = max(
            2,
            min(
                chronological.count / max(1, minimum),
                chronological.count / max(1, target) + 1
            )
        )
        guard chronological.count / max(1, minimum) >= 2 else { return [] }
        // Strongest evidence first, so when the material can only hold a few
        // cuts the ones it keeps are the ones the day argued hardest for: a
        // seam that paused AND moved AND changed what is in frame outranks one
        // that only waited a long time.
        var accepted: [Int] = []
        // THE TELLING BUDGET IS THE ONE CAP NOBODY IS EXEMPT FROM (wave G,
        // G5/G7). A day may be told one to three times, and BEATS ARE THE
        // UNIT THOSE TELLINGS ARE CUT FROM: when the day divides into more
        // beats than it may tell, the weakest seams are dropped, which MERGES
        // ADJACENT beats and never welds a morning to an evening. That is what
        // makes "nothing interleaves" true by construction rather than by
        // luck — the alternative, letting the cutter run and having the budget
        // wall fold whatever overflowed into whatever survived, is exactly how
        // his Levi's Stadium night came back as one post spanning the whole
        // evening with another post's material inside it.
        let hardCap = max(2, context.configuration.occasionDayDisjointTellings)
        let softCap = min(hardCap, max(2, ceiling))
        // UNDENIABLE FIRST, longest pause first among them. Everything after
        // is the rule exactly as it was: strongest evidence first, inside the
        // pacing ceiling, at the chapter floor.
        for seam in seams.sorted(by: {
            if $0.undeniable != $1.undeniable { return $0.undeniable }
            if $0.undeniable, $0.pause != $1.pause { return $0.pause > $1.pause }
            if $0.solo != $1.solo { return !$0.solo }
            return $0.votes == $1.votes ? $0.index < $1.index : $0.votes > $1.votes
        }) {
            let floorHere = seam.undeniable ? min(minimum, smallestStory) : minimum
            guard accepted.count < (seam.undeniable ? hardCap : softCap) - 1
            else { continue }
            // NEAR-DUPLICATES NEVER STRADDLE A SEAM — his mountain rule, kept
            // exactly: ten near-identical shots must never become two
            // identical-feeling posts, however long the pause between them.
            if straddlesLookalikes(chronological, at: seam.index, context: context) {
                continue
            }
            var trial = (accepted + [seam.index]).sorted()
            trial.insert(0, at: 0)
            trial.append(chronological.count)
            let sizes = zip(trial, trial.dropFirst()).map { $1 - $0 }
            if sizes.allSatisfy({ $0 >= floorHere }) { accepted.append(seam.index) }
        }
        guard !accepted.isEmpty else { return [] }
        PostGenerationTrace.log(
            PostGenerationTrace.clusterID ?? "",
            "sub-scene: pool=\(chronological.count)"
                + " seams=\(seams.count)"
                + " undeniable=\(seams.filter(\.undeniable).count)"
                + " bar=\(Int(undeniableBar))s median=\(Int(poolMedianGap))s"
                + " ceiling=\(ceiling) floor=\(minimum)"
                + " accepted=\(accepted.sorted())"
        )
        var bounds = accepted.sorted()
        bounds.insert(0, at: 0)
        bounds.append(chronological.count)
        return zip(bounds, bounds.dropFirst()).map {
            Array(chronological[$0..<$1])
        }
    }

    /// Unit-vector distance between two frames' embeddings, `nil` when either
    /// side has nothing to compare — a mid-pass roll is mostly that.
    static func lookDistance(
        _ lhs: AssetRecord,
        _ rhs: AssetRecord,
        context: PostGenerationContext
    ) -> Double? {
        let left = context.signals[lhs.stableID]?.featureVector ?? []
        let right = context.signals[rhs.stableID]?.featureVector ?? []
        guard left.count >= 16, left.count == right.count else { return nil }
        return zip(left, right)
            .reduce(0.0) { $0 + ($1.0 - $1.1) * ($1.0 - $1.1) }
            .squareRoot()
    }

    /// THE FACE BAR, at the roll's own scale. It was a typed 1% of frame area,
    /// and that number decides whether a frame counts as having a person in
    /// it. A stadium, a zoo, a stage, a beach — the whole class of day where
    /// people are simply far away — scored zero live frames and read as
    /// scenery. Measured on his roll: 1,514 detected faces, of which the 1%
    /// bar admits barely half, and on his Old Trafford afternoon it admitted
    /// NONE of ten frames.
    ///
    /// The bar is the roll's own tenth percentile of detected face area, and
    /// it may only ever RELAX: a roll shot entirely in close-up must not be
    /// allowed to raise the bar and start calling ordinary photographs
    /// lifeless. An empty distribution changes nothing, because a roll with no
    /// detected faces has no opinion to offer. Behind `gen.subSceneGates`.
    ///
    /// The bar itself is computed once at context build (see
    /// `discoveredFaceAreaBar`). Recomputed here it was a percentile over
    /// every face in the library, read once per asset from inside per-variant
    /// loops: measured on his roll that alone cost 3.5 s of a 14.4 s pass —
    /// a quarter of generation, spent re-sorting the same 1,383 numbers.
    static func faceAreaBar(context: PostGenerationContext) -> Double {
        RuleSwitches.isDisabled("gen.subSceneGates")
            ? 0.01
            : context.discoveredFaceAreaBar
    }

    /// THE CHAPTER ENTRY FLOOR, discovered. It was `max(2 * 6, 8)` — twelve
    /// scored frames before an occasion could even be ASKED whether it had
    /// beats in it, and mid-pass on his roll only thirty clusters in the whole
    /// library ever cleared it. A ten-frame afternoon that visibly walks from
    /// the pub to the ground is two posts and could never become them.
    ///
    /// The floor comes from how big this roll's own TELLINGS actually are —
    /// the MEDIAN of them — and is held between four and the old typed six. A
    /// roll of long shoots gets a higher floor than a roll of quick snatches,
    /// from the same code. Behind `gen.subSceneGates`.
    ///
    /// Two decisions here, both measured on his roll (1,379 tellable events,
    /// p25 3, p50 5, p75 7):
    ///
    /// "Telling" has to mean something, and `>= 2` was not it. Two thirds of
    /// his events are one or two frames — the shot of a parking bay, the
    /// receipt, the one photo of a coffee — and feeding those in drags every
    /// percentile to 2, where `max(4, …)` does all the work and nothing is
    /// discovered at all.
    ///
    /// And the median, not the quartile: a chapter smaller than a typical
    /// capture event on this roll is not a beat, it is the tail of one. The
    /// quartile answers 3 here (so 4 after the floor) and the difference is
    /// not cosmetic — at 4 his Loro Parque day cuts into [6, 4, 15], and the
    /// four-frame middle qualifies three frames, ships two and dies below the
    /// page floor, its frames swept into a month telling; his 2025-11-22 cuts
    /// [5, 4] and ships the 4 as a 2-frame post. Measured across the whole
    /// feed, 4 -> 5 costs no posts and no whole moments and buys back two
    /// single-frame posts.
    ///
    /// `REPLAY_SWEEP_CHFLOOR=<n>` forces the floor and prints the
    /// distribution: an instrument for re-pricing this on another roll, and
    /// the reason the numbers above are quotable.
    static func chapterFloor(context: PostGenerationContext) -> Int {
        let typed = 6
        guard !RuleSwitches.isDisabled("gen.subSceneGates") else { return typed }
        var sizes: [Double] = []
        for event in context.events where event.assetIDs.count >= 3 {
            sizes.append(Double(event.assetIDs.count))
        }
        // Too few tellings to have an opinion: the hard minimum stands. A
        // library this small is all short events by definition.
        guard sizes.count >= 8 else { return 4 }
        let median = Int(ReplayMath.percentile(sizes, 0.5).rounded())
        let discovered = min(max(4, median), typed)
        if let sweep = ProcessInfo.processInfo
            .environment["REPLAY_SWEEP_CHFLOOR"] {
            print(
                "CHFLOOR tellable=\(sizes.count)"
                    + " p25=\(ReplayMath.percentile(sizes, 0.25))"
                    + " p50=\(ReplayMath.percentile(sizes, 0.5))"
                    + " p75=\(ReplayMath.percentile(sizes, 0.75))"
                    + " -> \(discovered)"
                    + (Int(sweep).map { " FORCED \($0)" } ?? "")
            )
            if let forced = Int(sweep) { return forced }
        }
        return discovered
    }

    /// THE ONE ENTRY FLOOR — "is this pool bigger than the tellings this roll
    /// actually makes?"
    ///
    /// It used to be `2 * chapterFloor`, and that reads like the same law said
    /// twice. It is not. `chapterFloor` is a MINIMUM and takes the MEDIAN, for
    /// its own good reason: a chapter smaller than a typical capture event is
    /// the tail of one. Entry asks the opposite question — is this set BIG —
    /// and a minimum doubled is not an answer to it. On his roll the median
    /// telling is four frames, so entry stood at eight: an eight-frame trip
    /// afternoon was cut into two four-frame chapters, and MEASURED across the
    /// whole feed those extra cuts arrive as near-identical siblings of one
    /// occasion (retold pairs 51 -> 63, distinct tellings 47.1% -> 43.2%).
    /// The cut is real; the material for two posts is not there.
    ///
    /// So entry takes the roll's UPPER QUARTILE and doubles it: a pool holding
    /// two of the LARGEST QUARTER of this roll's tellings is very probably more
    /// than one telling. Same population as `chapterFloor` (events with >= 3
    /// assets), never below the chapter floor itself, and discovered rather
    /// than typed — on his roll that lands at 12, which is exactly where the
    /// typed constant stood, and that agreement is the evidence FOR the
    /// constant on his roll and against it on anyone else's: the 300-asset
    /// library's own quartile answers 18, and lib2's answers 9.
    ///
    /// `REPLAY_SWEEP_CHENTRY=<n>` forces it and prints the distribution.
    static func chapterEntryFloor(context: PostGenerationContext) -> Int {
        let floor = chapterFloor(context: context)
        guard oneEntryFloorIsLive else { return 2 * floor }
        var sizes: [Double] = []
        for event in context.events where event.assetIDs.count >= 3 {
            sizes.append(Double(event.assetIDs.count))
        }
        // Too few tellings to have an opinion: the minimum doubled stands, the
        // same silence `chapterFloor` keeps for a library this small.
        guard sizes.count >= 8 else { return 2 * floor }
        let upper = Int(ReplayMath.percentile(sizes, 0.75).rounded())
        let discovered = 2 * max(floor, upper)
        if let sweep = ProcessInfo.processInfo
            .environment["REPLAY_SWEEP_CHENTRY"] {
            print(
                "CHENTRY tellable=\(sizes.count)"
                    + " p50=\(ReplayMath.percentile(sizes, 0.5))"
                    + " p75=\(ReplayMath.percentile(sizes, 0.75))"
                    + " chapterFloor=\(floor) -> \(discovered)"
                    + (Int(sweep).map { " FORCED \($0)" } ?? "")
            )
            if let forced = Int(sweep) { return forced }
        }
        return discovered
    }

    // MARK: - The one minting law

    /// The three places that used to ask "is this set big enough to be asked
    /// whether it is SEVERAL posts?" — named so the retirement is legible.
    enum PartEntrySite {
        /// A day's footnote bag: the strays a covered day left behind, which at
        /// chapterable size is an untold day (his thirty-frame castle).
        case footnoteBag
        /// One day of a trip, deciding whether to cut again at its own pauses.
        case tripDay
        /// A single rich occasion deciding whether it had beats in it.
        case occasion
    }

    /// THE ONE ENTRY QUESTION, with the three answers it used to get.
    ///
    /// Three sites asked the same thing and answered differently. A footnote
    /// bag needed `max(2 * minimumChapterAssets, occasionChapterMinimumAssets)`;
    /// a trip day needed `2 * minimumChapterAssets` — the same twelve, spelled
    /// apart, so the two would drift the moment either knob moved, and the
    /// second knob had no other reader at all. Only the occasion asked
    /// `chapterEntryFloor`, which is the one answer read off the roll's own
    /// telling sizes rather than typed in 2026. On his roll that gap is 10
    /// against 12: a ten-frame bag and a ten-frame trip day were refused their
    /// beats by a number nobody had re-measured since it was typed.
    ///
    /// One answer now. `REPLAY_DISABLE=gen.oneMintingLaw` restores the two
    /// legacy numbers — this function is the last place they exist, and they
    /// die with the switch.
    static func mayBeAskedForParts(
        _ count: Int,
        site: PartEntrySite,
        context: PostGenerationContext
    ) -> Bool {
        guard !oneEntryFloorIsLive else {
            return count >= chapterEntryFloor(context: context)
        }
        switch site {
        case .footnoteBag:
            return count >= max(2 * context.configuration.minimumChapterAssets, 8)
        case .tripDay:
            return count >= 2 * max(2, context.configuration.minimumChapterAssets)
        case .occasion:
            return count >= chapterEntryFloor(context: context)
        }
    }

    /// THE ONE TELLING LAW'S THREE ARMS. Two switches guard each: the master
    /// `gen.oneMintingLaw` restores the fork's whole behaviour in one ablation,
    /// and each arm carries its own name so a run can price it alone. Written
    /// as literal `isDisabled` calls because the registry test reads the tree
    /// for them. All four retire with the fork they price.
    static var oneEntryFloorIsLive: Bool {
        !RuleSwitches.isDisabled("gen.oneMintingLaw")
    }

    static var tripsCorroborateIsLive: Bool {
        !RuleSwitches.isDisabled("gen.oneMintingLaw")
            && !RuleSwitches.isDisabled("gen.tripsCorroborate")
    }

    static var oneTellingExitIsLive: Bool {
        !RuleSwitches.isDisabled("gen.oneMintingLaw")
    }

    /// SEAMS PROPOSE, THE MERGE CORROBORATES — one expression, both sources.
    ///
    /// MERGE RUNS AFTER THE SEAMS, ALWAYS. The theory that appearance inside
    /// the seam vote made a second appearance test "counting it twice" shipped
    /// its own counter-example: a concert's stage lights fire the look channel
    /// between every other clip, and one 45-frame evening at Levi's Stadium cut
    /// into FIVE chapters of four to eight frames — five near-identical posts
    /// scattered through the feed, which is the owner's universal-trip
    /// complaint rebuilt out of siblings (chapters pass every occasion wall by
    /// design, so the cutter IS the telling budget). The merge is the
    /// corrective built for exactly this: a pause the occasion itself calls
    /// long keeps its boundary whatever the frames look like, so Loro Parque's
    /// three walked-between exhibits survive — and stage-light chapters with no
    /// pause and one centroid fold back together.
    ///
    /// Ablate the corroboration alone with `gen.chapterMergeCorroborates`.
    /// `legacyWithheld` is the TRIP PATH'S RETRACTED THEORY, kept for one wave
    /// as the control that prices its retraction: until tonight the trip path
    /// merged only when the seam cutter itself was ablated.
    static func corroboratedChapters(
        _ raw: [[AssetRecord]],
        context: PostGenerationContext,
        legacyWithheld: Bool = false
    ) -> [[AssetRecord]] {
        if !legacyWithheld,
           !RuleSwitches.isDisabled("gen.chapterMergeCorroborates") {
            return mergeSimilarChapters(raw, context: context)
        }
        return RuleSwitches.isDisabled("gen.subSceneChapters")
            ? mergeSimilarChapters(raw, context: context)
            : raw
    }

    /// WHERE A PARTITIONED TELLING'S CHAPTERS CAME FROM — the only thing the
    /// trip path and the occasion path ever legitimately disagreed about.
    struct ChapterSource {
        /// The chapters in feed order, each already chronological.
        var chapters: [(key: String, value: [AssetRecord])]
        /// The pool the kind question is asked of when the cutter found no
        /// seam — the football brief's own case, one two-hour block.
        var wholePool: [AssetRecord]
        /// Which seed domain a WHOLE-chapter unit draws its stable seed in.
        var seedDomain: String
        /// The seed key of the chapter at `index`.
        var seedKey: (Int, String) -> String
        /// How many tellings this source may pace out; `nil` is unpaced.
        var pacingCap: Int?
        /// Fork-compatibility, set only under `REPLAY_DISABLE=gen.oneMintingLaw`
        /// and only by the trip source: the trip loop shipped on ONE surviving
        /// telling, never asked an uncut pool for kinds, and offered no
        /// ride-along when a chapter overflowed. One flag, and it dies with the
        /// switch.
        var legacyForkBehaviour: Bool = false
    }

    /// SOURCE ONE — A TRIP'S DAYS, each cut again at its own pauses when it is
    /// big enough to carry several full chapters.
    ///
    /// One chapter per DAY of worthy material, not per event: a dense first day
    /// holds six capture events on its own, and per-event chapters spent every
    /// chapter slot before the trip reached day two — the rest of a five-day
    /// trip vanished when the trip absorbed its day clusters.
    ///
    /// And a trip day is not automatically one post. The richest day of a trip
    /// held twenty worthy frames and shipped five, because the day was the
    /// smallest unit a chapter could be — the morning market, the afternoon
    /// climb and the evening meal all competed for one slot. Days with enough
    /// material to carry several full chapters are cut again at their own
    /// longest pauses, which is where the day's beats already are.
    private static func tripDayChapters(
        assets: [AssetRecord],
        storySelectable: [AssetRecord],
        clusterEventIDs: Set<String>,
        clusterID: String,
        context: PostGenerationContext
    ) -> ChapterSource? {
        let floor = max(2, context.configuration.minimumStoryAssets)
        func dayKey(_ asset: AssetRecord) -> String {
            let zone = ReplayMath.timeZone(
                for: asset, fallback: context.deviceTimeZone
            )
            let parts = ReplayMath.localComponents(
                asset.creationDate,
                timeZone: zone,
                components: [.year, .month, .day]
            )
            return String(
                format: "%04d-%02d-%02d",
                parts.year ?? 0, parts.month ?? 0, parts.day ?? 0
            )
        }
        let pool: [AssetRecord]
        if clusterEventIDs.count > 1, !context.events.isEmpty {
            let worthyIDs = Set(
                context.events
                    .filter { clusterEventIDs.contains($0.id) }
                    .flatMap(\.assetIDs)
            )
            pool = storySelectable.filter { worthyIDs.contains($0.stableID) }
        } else {
            pool = assets
        }
        let chapters = Dictionary(grouping: pool, by: dayKey)
            .filter { $0.value.count >= floor }
            .sorted { $0.key < $1.key }
            .map { (key: $0.key, value: $0.value) }
        let corroborates = tripsCorroborateIsLive
        let dayChapters: [(key: String, value: [AssetRecord])] = chapters
            .flatMap { day -> [(key: String, value: [AssetRecord])] in
                guard mayBeAskedForParts(
                    day.value.count, site: .tripDay, context: context
                ) else { return [day] }
                let raw = subSceneChapters(
                    day.value,
                    target: max(2, context.configuration.chapterTargetAssets),
                    minimum: max(2, chapterFloor(context: context)),
                    context: context
                )
                let cuts = corroboratedChapters(
                    raw, context: context, legacyWithheld: !corroborates
                )
                PostGenerationTrace.log(
                    clusterID,
                    "trip-day \(day.key): pool=\(day.value.count)"
                        + " cut=\(raw.map(\.count)) merged=\(cuts.map(\.count))"
                        + " floor=\(max(2, chapterFloor(context: context)))"
                )
                guard cuts.count >= 2 else { return [day] }
                return cuts.enumerated().map {
                    (key: "\(day.key)#\($0.offset)", value: $0.element)
                }
            }
        guard !dayChapters.isEmpty else { return nil }
        return ChapterSource(
            chapters: dayChapters,
            wholePool: dayChapters.flatMap(\.value),
            seedDomain: "chapter",
            seedKey: { _, key in key },
            pacingCap: 8,
            legacyForkBehaviour: !oneTellingExitIsLive
        )
    }

    /// SOURCE TWO — ONE RICH OCCASION'S OWN BEATS, cut at its longest pauses.
    private static func occasionChapters(
        _ storyAssets: [AssetRecord],
        cluster: ClusterCandidate,
        context: PostGenerationContext
    ) -> ChapterSource {
        let chapterMinimum = chapterFloor(context: context)
        let rawChapters = subSceneChapters(
            storyAssets,
            target: max(2, context.configuration.chapterTargetAssets),
            minimum: max(2, chapterMinimum),
            context: context
        )
        let chapters = corroboratedChapters(rawChapters, context: context)
        PostGenerationTrace.log(
            cluster.id,
            "occasion-chapter: pool=\(storyAssets.count) cut=\(rawChapters.count)"
                + " merged=\(chapters.count) floor=\(chapterMinimum)"
                + " sizes=\(chapters.map(\.count))"
                + " look=\(context.copyBars.look)"
        )
        return ChapterSource(
            chapters: chapters.enumerated().map {
                (key: String($0.offset), value: $0.element)
            },
            wholePool: storyAssets,
            seedDomain: "occasion-chapter",
            seedKey: { index, _ in String(index) },
            pacingCap: nil
        )
    }

    /// THE ONE MINTING LOOP. Both sources travel this path, field for field.
    ///
    /// KIND-SPLIT, CHAPTERS FIRST AND KINDS WITHIN. A temporal seam is the
    /// stronger prior — a pause the library itself calls a break means the
    /// occasion actually changed — and kinds discovered ACROSS seams would weld
    /// the morning's group shots to the evening's into "here is every posed
    /// photo of the trip", which is both a worse post and a caption-honesty bug
    /// (venue, weekday and holiday are one-beat facts; see
    /// `rederiveOccasionFactsForPart`). Inside one chapter those facts hold for
    /// every kind for free.
    ///
    /// THE NO-CUT CASE IS ONE CHAPTER, and that path is where the brief lives:
    /// the canonical football game has no seams at all — one two-hour block,
    /// four posed group photos interleaved among eight game clips — so when the
    /// cutter found nothing, the WHOLE pool is asked the kind question and its
    /// kinds mint under `ch0`. Until tonight only the occasion source could do
    /// that; a one-day trip could not, for no reason anyone ever wrote down.
    ///
    /// A chapter that partitions mints its kinds BESIDE ITSELF, and the
    /// exclusivity is enforced downstream where what actually SHIPPED is
    /// visible — the complete partition XOR the parent, never a mix, never a
    /// half. Minting the kinds INSTEAD was the first cut and it deleted
    /// occasions: a minted kind is not a shipped kind, and with the parent
    /// already gone a partition that died downstream took its occasion's whole
    /// telling with it. See `kindsShipWholeOrNotAtAll` for the measurement.
    ///
    /// MEASURED AND REJECTED, twice, do not re-buy: offering `tripRecap` here,
    /// for a trip that chapters. The reasoning is seductive — the archetype
    /// exists for exactly this cluster, and a multi-day trip is precisely what
    /// cuts into day-chapters, so this branch returns them and never reaches
    /// the archetype list at all. Both ways of offering it cost the feed its
    /// opening, measured on the commuter-year fixture (first-40 gold coverage,
    /// 63% before): wearing a `:story-recap` id it rides ALONGSIDE its chapters
    /// and takes a top-five slot, pushing chapters carrying eight gold frames
    /// past position forty (58%); wearing the cluster's own id it COMPETES with
    /// them, beats two outright, and their frames go with them (42%). A recap
    /// is one frame per moment; a chapter is a moment told. The recap's proper
    /// place is the trip that did NOT chapter — the archetype list below.
    private static func mintPartitionedTellings(
        cluster: ClusterCandidate,
        source: ChapterSource,
        exceptional: [AssetRecord],
        skipWorthiness: Bool,
        context: PostGenerationContext
    ) -> [PostCandidate] {
        let kindMinimum = kindFloor(context: context)
        var units: [KindMintUnit] = []
        /// THE PARENT OF EVERY PARTITIONED UNIT, kept beside its kinds as the
        /// fallback the shipping contract resolves to, minted after the units
        /// so it never displaces one, and marked by carrying no `-kind` in its
        /// suffix — which is exactly how the ranker recognises it. Held in its
        /// own list so it costs the source none of its pacing: a fallback is
        /// not a telling the feed is trying to place.
        var fallbacks: [KindMintUnit] = []
        func addUnits(_ pool: [AssetRecord], index: Int, key: String) {
            let whole = KindMintUnit(
                suffix: "ch\(index)",
                seedDomain: source.seedDomain,
                seedKey: source.seedKey(index, key),
                assets: pool
            )
            let kinds = kindPartitions(
                pool,
                minimum: kindMinimum,
                context: context,
                cluster: cluster.id
            )
            guard kinds.count >= 2 else {
                units.append(whole)
                return
            }
            for (kindIndex, kind) in kinds.enumerated() {
                units.append(
                    KindMintUnit(
                        suffix: "ch\(index)-kind\(kindIndex)",
                        seedDomain: "occasion-kind",
                        seedKey: "ch\(index)-kind\(kindIndex)",
                        assets: kind
                    )
                )
            }
            if kindsShipWholeOrNotAtAll() { fallbacks.append(whole) }
        }
        if source.chapters.count >= 2 {
            for (index, chapter) in source.chapters.enumerated() {
                addUnits(chapter.value, index: index, key: chapter.key)
            }
        } else if !source.legacyForkBehaviour, !source.wholePool.isEmpty {
            addUnits(
                source.wholePool,
                index: 0,
                key: source.chapters.first?.key ?? "0"
            )
        }
        guard units.count >= 2 else { return [] }
        var results: [PostCandidate] = []
        let paced = source.pacingCap.map {
            pacedUnits(units, cap: $0, cluster: cluster.id)
        } ?? units
        for (variant, unit) in (paced + fallbacks).enumerated() {
            var chapterCluster = cluster
            // Chapters are story-siblings: one occasion told in parts. The
            // sibling ID convention unlocks the ranker's existing exemption
            // lane — sibling posts pass each other through occasion
            // exclusivity, adjacency, and the semantic cooldown — so a rich
            // night ships as several connected posts instead of one member of
            // the set strangling the rest. Kinds wear
            // `:story-ch<k>-kind<j>`, which is the SAME shape to every
            // consumer (see `CandidateProvenance`).
            chapterCluster.id = "\(cluster.id):story-\(unit.suffix)"
            chapterCluster.assetIDs = unit.assets
                .sorted {
                    $0.creationDate == $1.creationDate
                        ? $0.stableID < $1.stableID
                        : $0.creationDate < $1.creationDate
                }
                .map(\.stableID)
            chapterCluster.assetCohesion = cluster.assetCohesion.filter {
                chapterCluster.assetIDs.contains($0.assetID)
            }
            // A chapter exposes only its own events. Inheriting the whole
            // occasion's list meant the first chapter to ship marked every
            // sibling's material as already-seen, and the richest chapter of a
            // five-day trip lost to its two smallest on exposure fatigue.
            let chapterAssetIDs = Set(chapterCluster.assetIDs)
            chapterCluster.eventIDs = context.events
                .filter { !chapterAssetIDs.isDisjoint(with: Set($0.assetIDs)) }
                .map(\.id)
            // A chapter of a trip IS the telling of an occasion, and it has
            // just named which. Said out loud so the claim never rides in on a
            // parent's silence.
            chapterCluster.claimsOccasion = true
            if let candidate = makeCandidate(
                cluster: chapterCluster,
                archetype: .montage,
                variant: variant,
                seed: context.baseSeed ^ ReplayMath.stableSeed(
                    cluster.id, unit.seedDomain, unit.seedKey
                ),
                assets: unit.assets,
                avoiding: [],
                context: context
            ) {
                results.append(candidate)
            }
        }
        results = withdrawHalfPartitions(
            results, expecting: partitionSizes(units, cluster: cluster.id)
        )
        if !exceptional.isEmpty {
            results.append(contentsOf: generateInternal(
                cluster: cluster,
                requestedArchetype: .heroShot,
                context: context,
                skipWorthiness: true
            ))
        }
        // ONE EXIT RULE: a partition that produced a single telling is not a
        // partition, and the occasion is better served by its ordinary
        // archetypes. The trip loop used to ship on one, which is how a trip
        // whose chapters all but one died skipped `tripRecap` and `montage`
        // entirely and shipped the survivor alone.
        let several = results.count >= 2
            || (source.legacyForkBehaviour && !results.isEmpty)
        guard several else { return [] }
        // Chapters used to be the occasion's ONLY candidates, and time-cut
        // chapters are deterministic: the frames outside them could never ship
        // through any candidate at all. On the fully-labelled roll that
        // stranded a third of a 49-frame concert night — 18 hand-labelled
        // moments with no path to the feed. The ordinary variant cuts ride
        // along as alternatives; the ranker's asset-use and occasion budgets
        // already arbitrate between them.
        //
        // But a whole-occasion cut outscores every chapter on depth, so when
        // the chapters CAN carry the occasion the ride-along simply wins and
        // the night ships as several full-length shuffles of itself. Let them
        // ride only when a chapter is too big to tell itself in one post.
        let chapterOverflows = units.contains {
            $0.assets.count > context.configuration.montageMaximumFrames
        }
        if chapterOverflows, !source.legacyForkBehaviour {
            results.append(contentsOf: generateInternal(
                cluster: cluster,
                requestedArchetype: nil,
                context: context,
                skipWorthiness: skipWorthiness,
                chaptersDisabled: true
            ))
        }
        return results
    }

    // MARK: - Kind-split

    /// THE SITTING LAW'S OWN CHAIN GAP — a pause under three minutes is the
    /// same sitting.
    ///
    /// Named here because four rules now measure the same thing with it and a
    /// fifth was about to type it again: `capRapidSequences`' chain (its own
    /// note explains why sixty seconds was too short — nine frames of one dog
    /// in one bed across 4.3 minutes broke into three chains and each kept
    /// two), the sitting-is-full guards in absorption and in the wall's fold,
    /// the describer's SITTING-TWIN tier (`DescriptionEditor`, where two
    /// frames seconds apart whose sentences agree on half their content words
    /// are one beat photographed twice), and `verdict.sittingTwinPosts`. It is
    /// not a knob: it is what one sitting means everywhere in the pipeline,
    /// and a second number would drift from this one invisibly.
    static let sittingChainGap: TimeInterval = 180

    /// One thing about to be minted as a `:story-` sibling: a temporal
    /// chapter, or one KIND of one chapter. Both minting loops build this list
    /// first and then mint from it, so a chapter and a kind travel the exact
    /// same path and the `gen.kindSplit`-off list is the chapter list itself,
    /// field for field.
    struct KindMintUnit {
        /// The id suffix after `":story-"` — `ch2` or `ch2-kind1`.
        var suffix: String
        /// Which seed domain this unit's `stableSeed` is drawn in.
        var seedDomain: String
        var seedKey: String
        var assets: [AssetRecord]
    }

    /// WHOLE OR PARENT — the shipping contract kind-split was missing.
    ///
    /// Kinds used to REPLACE their unit at generation: a chapter that
    /// partitioned was never minted, and the parent cluster's whole-pool
    /// tellings were shadow-suppressed on top of that. It reads like the
    /// cleanest possible statement of "parent XOR kinds" and it is a trapdoor,
    /// because a minted kind is not a shipped kind. Kinds die downstream like
    /// any other candidate — `duplicate-media-recipe` and
    /// `feed-asset-use-limit` against OTHER LENSES' tellings of the same event
    /// — and with the parent already deleted the occasion then has nothing
    /// left to say at all. Measured on lib300: 32 posts became 31, twenty-eight
    /// slots churned, and ZERO kind posts shipped for it. On the owner's own
    /// roll six of nine kind occasions shipped HALF their partition, the other
    /// half dead and the parent long gone.
    ///
    /// So the parent is minted BESIDE its kinds and the exclusivity moves to
    /// where it can see what actually survives (`RankingPolicy` +
    /// `resolveKindPartitions`): per `(cluster, chapter)` partition group the
    /// feed ships the COMPLETE partition XOR the parent — never a mix, never a
    /// half — and partial survival resolves BACK to the parent. Note what this
    /// is not: the ranker's asset-use limits already stop a parent and its
    /// kinds co-shipping, because they are the same frames. The new rule owns
    /// the two directions those limits cannot see — resolve-to-parent, and
    /// never-a-half.
    ///
    /// Behind `rank.kindsShipWholeOrNotAtAll`; disabled, the parent is not
    /// minted and the pipeline is tonight's replace-and-hope build exactly.
    static func kindsShipWholeOrNotAtAll() -> Bool {
        !RuleSwitches.isDisabled("rank.kindsShipWholeOrNotAtAll")
    }

    /// NEVER A HALF, AT THE MINT — the half the ranker cannot see.
    ///
    /// A partition is discovered over FRAMES and minted as candidates, and
    /// `makeCandidate` may refuse one: a kind can fall below the story floor,
    /// lose its frames to `capPoseSessions` ("one lineup keeps two"), or fail
    /// the page floor once it is drawn. When it does, the OTHER kinds mint
    /// anyway and the candidate list carries what looks like a complete
    /// one-kind partition. Downstream nothing can tell that apart from a
    /// partition that was always one kind, so the feed ships half an occasion
    /// and calls it whole — measured on his roll, two occasions shipped a
    /// lone `kind0` with no sibling anywhere.
    ///
    /// So the partition is minted WHOLE or not at all: a group that could not
    /// draw every one of its kinds withdraws them all and leaves the parent —
    /// which is already standing beside them — to tell the occasion. The
    /// parent is never withdrawn here; it is not part of any partition.
    /// How many kinds each partition group was ASKED to mint, keyed by the id
    /// its candidates will wear — the input `withdrawHalfPartitions` compares
    /// against what `makeCandidate` actually drew.
    static func partitionSizes(
        _ units: [KindMintUnit],
        cluster: String
    ) -> [String: Int] {
        var sizes: [String: Int] = [:]
        for unit in units {
            let id = "\(cluster):story-\(unit.suffix)"
            guard let group = RankingPolicy.kindPartitionGroup(id) else { continue }
            sizes[group, default: 0] += 1
        }
        return sizes
    }

    /// THE FLOOR A DRAWN POST MUST CLEAR ONCE THE CAPS HAVE TAKEN THEIR CUT —
    /// and the one class that was being punished for being bigger.
    ///
    /// A KIND IS A SMALL UNIT BY CONSTRUCTION, AND IT IS NEVER ALONE. The
    /// shrunken floor exists to stop a RICH pool finishing as a scrap ("a
    /// leftover variant of a 50-frame concert cannot finish as a two-frame
    /// scrap"), and the vignette arm already says genuinely small occasions may
    /// tell small. A kind of a partition is the second case wearing the first
    /// case's numbers: a six-frame kind draws target 4, the pose and scene caps
    /// hand back 2, and 2 < 3 deletes it — while the identical two frames ship
    /// happily as a chapter whose pool happened to be three, because then
    /// `target` was 2 as well. The bigger kind dies of its own size.
    ///
    /// What makes the relief safe is not a number, it is the shipping
    /// contract: a kind cannot leave its occasion half-told
    /// (`kindsShipWholeOrNotAtAll` — the complete partition XOR the parent), so
    /// the worst case of a thin kind is that the partition resolves back to the
    /// parent telling, which is exactly today's feed. Measured on his live
    /// window this is the difference between `trip:2024-01-03…:story-ch0`'s two
    /// kinds standing and the whole partition being withdrawn.
    ///
    /// Ablate with `gen.kindPartitionDrawFloor`, where a kind reads the
    /// ordinary floor character for character. A seam on the kind-split
    /// redesign (TUNING.md, "The rule budget"), retired with it. Split out from
    /// the draw so both arms of that ablation are assertable — a branch only
    /// an environment variable can reach is a branch no test ever reads.
    /// SCRAPS NEVER LEAD (wave G, G4). The small answer is no longer 2.
    ///
    /// Two frames is a PAIR, and his ratified law calls a pair the cardinal
    /// sin: five posts on his live queue confessed it in their own headlines
    /// ("one moment, two frames", "twice, for safety", "the second one is
    /// barely different") and shipped anyway, and half of the 103 posts he
    /// scrolled were `n <= 2`. A pair cannot be a story because there is no
    /// third thing in it — the smallest count that is a sequence rather than a
    /// comparison is three, and that is arithmetic, not a tuned number. Where
    /// a genuine pair of DISTINCT moments deserves the feed it already has a
    /// shape: `thenAndNow`, which is the comparison archetype and keeps 2.
    ///
    /// So the floor answers by ARCHETYPE, which is what it was always really
    /// doing implicitly:
    ///
    /// * `heroShot` — 1. One frame is the whole point.
    /// * `thenAndNow` — 2. The comparison IS the pair.
    /// * every story archetype — `storyPairFloor` (3) at minimum, and the
    ///   ordinary shrunken floor when the pool is neither small nor a kind.
    ///
    /// Ablate the whole G4 cluster with `gen.scrapsNeverLead`, where the small
    /// answer reads 2 again exactly as it did before this wave.
    ///
    /// A KIND IS A SMALL UNIT BY CONSTRUCTION, AND IT IS NEVER ALONE. The
    /// shrunken floor exists to stop a RICH pool finishing as a scrap ("a
    /// leftover variant of a 50-frame concert cannot finish as a two-frame
    /// scrap"), and the vignette arm already says genuinely small occasions may
    /// tell small. A kind of a partition is the second case wearing the first
    /// case's numbers. What makes that relief safe is not a number, it is the
    /// shipping contract: a kind cannot leave its occasion half-told
    /// (`kindsShipWholeOrNotAtAll`), so the worst case of a thin kind is that
    /// the partition resolves back to the parent telling.
    ///
    /// Ablate the kind arm alone with `gen.kindPartitionDrawFloor`, where a
    /// kind reads the ordinary floor character for character. A seam on the
    /// kind-split redesign (TUNING.md, "The rule budget"), retired with it.
    static func drawFloor(
        archetype: PostArchetype,
        occasionIsSmall: Bool,
        clusterID: String,
        configuration: TuningConfiguration
    ) -> Int {
        switch archetype {
        case .heroShot: return 1
        case .thenAndNow: return 2
        case .montage, .photoDump, .tripRecap, .seasonRecap: break
        }
        let small = smallestStory
        let isKindOfPartition = !RuleSwitches
            .isDisabled("gen.kindPartitionDrawFloor")
            && RankingPolicy.isKindTelling(clusterID)
        if occasionIsSmall || isKindOfPartition { return small }
        return max(small, min(configuration.minimumShrunkenStoryAssets, 6))
    }

    /// HOW MANY TIMES THIS POOL'S OWN MEDIAN SPACING A GAP MUST BE BEFORE THE
    /// DAY IS UNDENIABLY OVER. Ten, and it is a design constant rather than a
    /// tuned one: an order of magnitude is the smallest multiplier nobody
    /// argues about, and the spec's own range was eight to twelve. Because it
    /// multiplies the POOL's median it means the same thing on a fast shooter
    /// and a deliberate one. Ablate the whole arm with `gen.pauseUndeniable`.
    static let pauseUndeniableFactor = 10.0

    /// THREE, and it is a design constant rather than a tuned one: the
    /// smallest number of frames that reads as a sequence instead of a
    /// comparison. Named once so every floor in this file says the same word.
    static let storyPairFloor = 3

    /// The smallest a STORY may be anywhere in this file, ablation included.
    static var smallestStory: Int {
        RuleSwitches.isDisabled("gen.scrapsNeverLead") ? 2 : storyPairFloor
    }

    /// THE PACING CAP MUST NOT CUT A PARTITION IN HALF.
    ///
    /// The trip path paces a day's tellings at `prefix(8)`, and that cap was
    /// written when a unit was always a whole chapter. Kinds spend the same
    /// budget two-for-one, so on a trip with several partitioned day-chapters
    /// the cut now lands INSIDE a group: the owner's 2024-01-03 Los Angeles
    /// trip built nine units — `ch0-kind0, ch0-kind1, ch1, ch2, ch3,
    /// ch4-kind0, ch4-kind1, ch5-kind0, ch5-kind1` — and `prefix(8)` deleted
    /// `ch5-kind1` before it was ever drawn. `withdrawHalfPartitions` then did
    /// exactly what it is for and withdrew `ch5-kind0` as well, so a cap meant
    /// to save ONE slot cost the trip TWO and handed the occasion back to its
    /// parent. Measured on both the full roll and his live 2,614-frame window,
    /// identically.
    ///
    /// The repair keeps the promise the cap actually makes — a trip day owes
    /// the reader no unbounded number of slots — and moves the cut to the only
    /// place it can honestly fall: a GROUP boundary. Units are taken in order
    /// to the cap, and when the cap lands mid-group the rest of that group
    /// comes with it. The overflow is bounded by one group's kind count and
    /// happens at most once per trip, and it is the direction his ruling names
    /// — as many good posts as the material honestly supports.
    ///
    /// Ablate with `gen.kindWholePartitionPacing`, where this is `prefix(cap)`
    /// character for character. Registered as a seam on the kind-split
    /// redesign (TUNING.md, "The rule budget"): it exists to measure the
    /// repaired mint against the mint it replaced, and retires with it.
    static func pacedUnits(
        _ units: [KindMintUnit],
        cap: Int,
        cluster: String
    ) -> [KindMintUnit] {
        guard !RuleSwitches.isDisabled("gen.kindWholePartitionPacing") else {
            return Array(units.prefix(cap))
        }
        guard cap > 0 else { return [] }
        guard units.count > cap else { return units }
        /// The partition group of a unit, read off the suffix the same way the
        /// ranker reads it off a cluster id — so a unit and the candidate it
        /// becomes always answer this question the same way.
        func group(_ unit: KindMintUnit) -> String? {
            RankingPolicy.kindPartitionGroup("\(cluster):story-\(unit.suffix)")
        }
        var taken = Array(units.prefix(cap))
        guard let boundary = group(units[cap - 1]) else { return taken }
        // Kinds of one chapter are minted consecutively, so the rest of a cut
        // group is the run that immediately follows — stop at the first unit
        // that belongs elsewhere rather than scanning on.
        taken.append(
            contentsOf: units.dropFirst(cap).prefix { group($0) == boundary }
        )
        return taken
    }

    static func withdrawHalfPartitions(
        _ results: [PostCandidate],
        expecting: [String: Int]
    ) -> [PostCandidate] {
        guard kindsShipWholeOrNotAtAll(), !expecting.isEmpty else { return results }
        var minted: [String: Int] = [:]
        for candidate in results {
            guard let group = RankingPolicy
                .kindPartitionGroup(candidate.clusterID) else { continue }
            minted[group, default: 0] += 1
        }
        let broken = Set(expecting.keys.filter { minted[$0] ?? 0 != expecting[$0] })
        guard !broken.isEmpty else { return results }
        return results.filter { candidate in
            guard let group = RankingPolicy
                .kindPartitionGroup(candidate.clusterID) else { return true }
            return !broken.contains(group)
        }
    }

    /// THE SMALLEST SET THAT READS AS ITS OWN POST — the roll's own QUICK
    /// SNATCH size, not its typical telling.
    ///
    /// `chapterFloor` takes the MEDIAN of tellable-event sizes because a
    /// chapter smaller than a typical capture event is the tail of one (its
    /// own doc). A kind inverts that argument: a kind IS often exactly one
    /// capture event's worth — the pose session before the game is a complete
    /// thing at four frames, and "the group shots" is a finished post at sizes
    /// "the story so far" never could be. So the QUARTILE, clamped to
    /// `[2, chapterFloor]`.
    ///
    /// Same population as `chapterFloor`: events with >= 3 assets. Fewer than
    /// eight tellable events and the high floor stands — a library too small
    /// to have an opinion gets the chapter floor, and the chapter floor is
    /// silence. On his roll (p25 = 3, p50 = 5) that is kindFloor 3 against
    /// chapterFloor 5, and the football case needs exactly that gap: four
    /// posed photos clear 3 and would not clear 5.
    ///
    /// `REPLAY_SWEEP_KINDFLOOR=<n>` forces the floor and prints the
    /// distribution, the same instrument as `REPLAY_SWEEP_CHFLOOR`, so this is
    /// re-priceable on any roll.
    static func kindFloor(context: PostGenerationContext) -> Int {
        let ceiling = chapterFloor(context: context)
        var sizes: [Double] = []
        for event in context.events where event.assetIDs.count >= 3 {
            sizes.append(Double(event.assetIDs.count))
        }
        guard sizes.count >= 8 else { return ceiling }
        let quartile = Int(ReplayMath.percentile(sizes, 0.25).rounded())
        let discovered = min(max(2, quartile), max(2, ceiling))
        if let sweep = ProcessInfo.processInfo
            .environment["REPLAY_SWEEP_KINDFLOOR"] {
            print(
                "KINDFLOOR tellable=\(sizes.count)"
                    + " p25=\(ReplayMath.percentile(sizes, 0.25))"
                    + " p50=\(ReplayMath.percentile(sizes, 0.5))"
                    + " p75=\(ReplayMath.percentile(sizes, 0.75))"
                    + " ceiling=\(ceiling) -> \(discovered)"
                    + (Int(sweep).map { " FORCED \($0)" } ?? "")
            )
            if let forced = Int(sweep) { return forced }
        }
        return discovered
    }

    /// One cell of the kind space: the ONE categorical channel that survives.
    /// A cell is pure in it by construction, which is what lets the vote below
    /// compare two cells with an exact test and no bar at all. At most three
    /// exist — the three cast bands.
    ///
    /// **FORM LEFT MEMBERSHIP (0821, wave G).** The cell used to be
    /// `(isVideo, band)` — two forms times three cast bands — and the form
    /// channel then voted on every pair it separated. Measured on his live
    /// queue that produced the scrap epidemic the owner named: a four-frame
    /// chapter cut 2+2 and a five-frame chapter cut 2+3 purely because some of
    /// their frames were clips (`trip:2024-01-03…:story-ch0-kind0/kind1`,
    /// `…ch5-kind0/kind1`, four posts of two and three frames apiece). Nothing
    /// about those days changed at the seam except the file type.
    ///
    /// His law is that a post is one coherent kind of THING FROM AN
    /// EXPERIENCE, and a clip of the ride and a photograph of the ride are the
    /// same thing from the same experience. Form decides how a post PLAYS
    /// (`PagePacking`, the reel lock, `rank.spreadByForm` ordering) and never
    /// who is in it.
    struct KindCell: Hashable, Comparable {
        /// `peopleBand`: 0 nobody, 1 one-or-two, 2 crowd.
        var band: Int

        var label: String { "(\(band))" }

        static func < (lhs: KindCell, rhs: KindCell) -> Bool {
            lhs.band < rhs.band
        }
    }

    /// KIND-SPLIT. His brief, generalized: within one occasion, a post is ONE
    /// COHERENT KIND of thing — a football game with four posed group photos
    /// and eight game clips is TWO posts, the poses as one and the clips as
    /// another.
    ///
    /// This is the sub-scene seam law transposed from TIME to COMPOSITION.
    /// `subSceneChapters` asks "where did the day change?" between ADJACENT
    /// frames; this asks "how many different things was the day made of?"
    /// across ALL frames, with time deleted from the question entirely — the
    /// four poses scattered among eight clips are one kind, and the fixture
    /// that shuffles them proves the rule never reads the clock. Seams propose
    /// and the merge corroborates there; CELLS PROPOSE AND THE VOTE
    /// CORROBORATES here.
    ///
    /// THE ONE LAW: a kind is a cluster of the unit's frames that the pool
    /// itself can tell apart from the rest on AT LEAST TWO independent
    /// channels, each at a bar read from the pool's or the roll's own
    /// distribution. One channel alone never splits — a concert whose stage
    /// lights fire the look channel between every other clip passes only one,
    /// which is the Levi's-Stadium lesson (five near-identical chapters, his
    /// universal-trip complaint rebuilt out of siblings) arriving before the
    /// bug instead of after it. A channel that cannot speak never votes and
    /// never blocks. Fewer than two surviving kinds is silence, and silence is
    /// byte-identical to today.
    ///
    /// The three channels are never concatenated, never weighted, never folded
    /// into one metric: in the 768-d space the device runs in, distance
    /// concentration makes any mixed metric a disconnected wire (see
    /// `poolFence`) and any weight on it a typed number. Channels vote; votes
    /// are counted.
    ///
    /// Returns `[]` meaning "one kind of thing — leave it whole", which every
    /// call site treats as today's behaviour exactly. Behind
    /// `REPLAY_DISABLE=gen.kindSplit`, where it returns `[]` before touching
    /// anything.
    ///
    /// Every step is deterministic: the input is sorted `(creationDate,
    /// stableID)` first, every dictionary is read through sorted keys, and
    /// there is no RNG anywhere — so the result is seed-independent and
    /// shuffle-stable.
    static func kindPartitions(
        _ assets: [AssetRecord],
        minimum: Int,
        context: PostGenerationContext,
        cluster: String = ""
    ) -> [[AssetRecord]] {
        guard !RuleSwitches.isDisabled("gen.kindSplit") else { return [] }
        let floor = max(2, minimum)
        let chronological = assets.sorted(by: kindOrder)
        // ENTRY IS ARITHMETIC, NOT A NEW BAR: two kinds must both be able to
        // clear the floor, or there is nothing here to discover.
        guard chronological.count >= 2 * floor else { return [] }

        // MARK: Step 1 — cells propose
        let faceBar = faceAreaBar(context: context)
        var cellMembers: [KindCell: [AssetRecord]] = [:]
        // A missing channel is not evidence of difference (`SubSceneChannels`
        // doctrine): a frame whose cast has not been looked at yet founds
        // nothing and waits for step 5.
        var reserve: [AssetRecord] = []
        for asset in chronological {
            guard let band = peopleBand(asset, bar: faceBar, context: context)
            else {
                reserve.append(asset)
                continue
            }
            let cell = KindCell(band: Int(band))
            cellMembers[cell, default: []].append(asset)
        }
        let spoken = chronological.count - reserve.count
        let cells: [(cell: KindCell, members: [AssetRecord])] = cellMembers.keys
            .sorted()
            .map { (cell: $0, members: cellMembers[$0] ?? []) }

        var voteNotes: [String] = []
        func trace(_ tail: String) {
            PostGenerationTrace.log(
                cluster,
                "occasion-kind: pool=\(chronological.count) spoken=\(spoken)"
                    + " cells=["
                    + cells.map { "\($0.cell.label):\($0.members.count)" }
                        .joined(separator: ",")
                    + "] votes=["
                    + voteNotes.joined(separator: ",")
                    + "] floor=\(floor) " + tail
            )
        }

        // REFUSAL R1 — THIN EVIDENCE. Mid-pass most of a pool may be unscored,
        // and a partition drawn over the scored minority is a claim about
        // frames nobody has looked at. The rule says nothing until it can see.
        guard 2 * spoken >= chronological.count else {
            trace("refused=R1")
            return []
        }
        // REFUSAL R2 — NOTHING TO TELL APART. This line alone keeps every
        // uniform pool whole: an all-photo, same-band dump occupies exactly
        // one cell and never gets past here, whatever the look channel might
        // have said.
        guard cells.count >= 2 else {
            trace("refused=R2")
            return []
        }

        // MARK: Step 2 — the vote corroborates
        func vector(_ asset: AssetRecord) -> [Double]? {
            let stored = context.signals[asset.stableID]?.featureVector ?? []
            return stored.count >= 16 ? stored : nil
        }
        func gap(_ lhs: [Double], _ rhs: [Double]) -> Double? {
            guard lhs.count == rhs.count else { return nil }
            return zip(lhs, rhs)
                .reduce(0.0) { $0 + ($1.0 - $1.1) * ($1.0 - $1.1) }
                .squareRoot()
        }
        let cellVectors: [[[Double]]] = cells.map { $0.members.compactMap(vector) }
        let withinDistances: [[Double]] = cellVectors.map { vectors in
            guard vectors.count >= 2 else { return [] }
            var out: [Double] = []
            for left in 0..<(vectors.count - 1) {
                for right in (left + 1)..<vectors.count {
                    if let value = gap(vectors[left], vectors[right]) {
                        out.append(value)
                    }
                }
            }
            return out
        }

        // THE SITTINGS OF THIS UNIT, chained at the sitting law's own gap.
        // Used only by the guard below, and built once because every pair
        // asks the same question of the same clock.
        var sittingOfAsset: [String: Int] = [:]
        var sittingCount = 0
        var previous: Date?
        for asset in chronological {
            if let last = previous,
               asset.creationDate.timeIntervalSince(last) > sittingChainGap {
                sittingCount += 1
            }
            sittingOfAsset[asset.stableID] = sittingCount
            previous = asset.creationDate
        }

        /// SITTING SEPARATION — the guard on a split with no FORM difference.
        ///
        /// A pair of cells that differ only in cast band and look is the one
        /// shape this rule gets wrong, because both of its votes can be
        /// artifacts of the same thing. The cast band WOBBLES: a friend walks
        /// into frame and back out and band 0 flips to 1 and back across one
        /// continuous session. And the look fence COLLAPSES: within-cell
        /// near-duplicates make the Tukey spread tiny, so a typical cross-cell
        /// pair reads as an outlier against almost nothing. Both fired on
        /// 2020-05-18 — twenty-three clips of ONE school goofing session,
        /// twelve in one cell and eleven in the other, split into two posts
        /// captioned "ten clips" and "five clips" forty-one slots apart.
        ///
        /// The clock is the witness neither channel can be. Chain the unit
        /// into sittings at the sitting law's own gap and ask whether these
        /// two cells are actually SEPARATE THINGS or one thing seen twice: two
        /// cells that each put more than one frame into a single sitting are
        /// inside that sitting TOGETHER, and inside one sitting a band flap is
        /// the detector wobbling, not the day changing — the REGROUP MERCY
        /// lesson, measured elsewhere and true here.
        ///
        /// The bar is one frame, from either side, and it is the smallest
        /// thing the unit can say rather than a number read off the roll:
        /// ONE frame of A inside a sitting of B is the hand-off — the friend
        /// stepping into the last shot of the pose session — and the band
        /// flips on it honestly. Two or more from BOTH sides is a shared
        /// session. There is no tuning room in the middle, which is why this
        /// is a count and not a distance.
        ///
        /// Old Trafford is the case this must not touch, and does not: its
        /// cells are sitting-DISJOINT (the band-0 photographs occupy sittings
        /// 1, 3 and 5, the band-2 poses sitting 2, the clip sitting 4), and
        /// its poses-versus-action split is carried by form votes the guard
        /// never looks at. Ablate with `gen.kindSittingGuard`.
        func coOccupyASitting(_ left: Int, _ right: Int) -> Bool {
            var mine: [Int: Int] = [:]
            var theirs: [Int: Int] = [:]
            for asset in cells[left].members {
                guard let sitting = sittingOfAsset[asset.stableID] else { continue }
                mine[sitting, default: 0] += 1
            }
            for asset in cells[right].members {
                guard let sitting = sittingOfAsset[asset.stableID] else { continue }
                theirs[sitting, default: 0] += 1
            }
            for (sitting, count) in mine where count > 1 {
                if (theirs[sitting] ?? 0) > 1 { return true }
            }
            return false
        }

        // A pair with fewer than two votes FOLDS — union-find, the
        // fold-not-delete posture of `budgetWall` ("a drop here is a MOVE,
        // never a delete"). Union-find is not vote-transitive and that is the
        // intended direction: folds propagate, and over-folding produces
        // SILENCE rather than shreds.
        var parent = Array(cells.indices)
        func find(_ index: Int) -> Int {
            var root = index
            while parent[root] != root { root = parent[root] }
            var walk = index
            while parent[walk] != walk {
                let next = parent[walk]
                parent[walk] = root
                walk = next
            }
            return root
        }
        func fold(_ lhs: Int, _ rhs: Int) {
            let left = find(lhs)
            let right = find(rhs)
            guard left != right else { return }
            parent[max(left, right)] = min(left, right)
        }

        for left in 0..<(cells.count - 1) {
            for right in (left + 1)..<cells.count {
                var votes = 0
                var reasons: [String] = []
                // THE FORM VOTE IS GONE (wave G, G1). Photographs and clips
                // mix freely inside one telling; see `KindCell`.
                if cells[left].cell.band != cells[right].cell.band {
                    votes += 1
                    reasons.append("cast")
                }
                // THE LOOK VOTE speaks only when both cells hold enough
                // vectors for a centroid to mean anything, and then only at
                // the pool's OWN fence over WITHIN-cell pairs: a typical
                // A-to-B pair must read as an outlier by the standard of the
                // pairs inside each kind. Distances compared to distances of
                // the same space — no typed radius, immune to concentration,
                // and a silent channel simply does not vote.
                if cellVectors[left].count >= 2, cellVectors[right].count >= 2,
                   let fence = poolFence(
                       (withinDistances[left] + withinDistances[right])
                           .map { Optional($0) }
                   ) {
                    var cross: [Double] = []
                    for near in cellVectors[left] {
                        for far in cellVectors[right] {
                            if let value = gap(near, far) { cross.append(value) }
                        }
                    }
                    if !cross.isEmpty,
                       ReplayMath.percentile(cross, 0.5) > fence {
                        votes += 1
                        reasons.append("look")
                    }
                }
                // THE SITTING GUARD, and FORM NO LONGER BUYS AN EXEMPTION
                // FROM IT (wave G, G1). The old precondition was
                // `cells[left].isVideo == cells[right].isVideo` — a pair the
                // form channel had separated never had to face the clock at
                // all, which is form deciding membership one last time on the
                // way out.
                //
                // What replaces it is the guard's OWN doctrine, read
                // carefully. The failure it exists for is a BAND FLAP: "a
                // friend walks into frame and back out and band 0 flips to 1
                // and back across one continuous session" — twenty-three clips
                // of one school goofing session split twelve/eleven. A flap is
                // by construction a move between ADJACENT rungs of the cast
                // ladder (nobody↔a couple, a couple↔a crowd). Nobody-versus-a-
                // CROWD is two rungs, and a crowd does not wander in and out
                // of frame by accident: the team lining up for the photograph
                // is the day changing, which is the canonical football case
                // and the one his point 16 names.
                //
                // So the guard asks the clock about every ADJACENT-band pair,
                // and stands down for a pair the cast ladder separates by more
                // than one rung. No form anywhere in it, and no new number:
                // the rungs are `peopleBand`'s own.
                //
                // REFUSAL, recorded: the spec said the precondition is removed
                // outright. Taken literally that deletes the football case —
                // four posed group photographs interleaved among eight clips
                // of the empty pitch inside one continuous sitting is exactly
                // the geometry the guard convicts, and it survived until
                // tonight only because form exempted it. Removing the
                // exemption without replacing its evidence would have traded
                // one of his named posts for the other. See
                // `coOccupyASitting`.
                let rungs = abs(cells[left].cell.band - cells[right].cell.band)
                if votes >= 2, rungs <= 1,
                   !RuleSwitches.isDisabled("gen.kindSittingGuard"),
                   coOccupyASitting(left, right) {
                    votes = 0
                    reasons.append("one-sitting")
                }
                if votes < 2 {
                    fold(left, right)
                    reasons.append("FOLD")
                }
                voteNotes.append(
                    "\(cells[left].cell.label)|\(cells[right].cell.label):"
                        + (reasons.isEmpty ? "-" : reasons.joined(separator: "+"))
                )
            }
        }

        // MARK: Step 3 — the mountain rule, kind edition
        // Near-identical frames may never land in two posts: ten
        // near-identical shots must never become two identical-feeling posts,
        // whatever their bands say. Same radius as `straddlesLookalikes` —
        // the codebase's calibrated same-picture distance.
        var mountainFolds = 0
        let copyRadius = min(
            context.configuration.dedupeDistance,
            context.copyBars.look.isFinite && context.copyBars.look > 0
                ? context.copyBars.look
                : .infinity
        )
        if copyRadius > 0, copyRadius.isFinite {
            for left in 0..<(cells.count - 1) {
                for right in (left + 1)..<cells.count {
                    guard find(left) != find(right) else { continue }
                    var straddles = false
                    search: for near in cellVectors[left] {
                        for far in cellVectors[right] {
                            if let value = gap(near, far), value <= copyRadius {
                                straddles = true
                                break search
                            }
                        }
                    }
                    if straddles {
                        fold(left, right)
                        mountainFolds += 1
                    }
                }
            }
        }

        var groups: [Int: [Int]] = [:]
        for index in cells.indices { groups[find(index), default: []].append(index) }
        var kinds: [[AssetRecord]] = groups.keys.sorted()
            .map { root in
                (groups[root] ?? []).sorted()
                    .flatMap { cells[$0].members }
                    .sorted(by: kindOrder)
            }
            .sorted(by: kindEarliestFirst)

        // MARK: Step 4 — the floor folds, never aborts
        // A below-floor kind is texture, not a kind, and its frames MOVE to
        // the nearest kind — never dropped (the partition invariant), never
        // left to abort the whole split. Two poses in a twenty-clip day fold
        // back and the day ships as today, byte-identical.
        //
        // WHERE THE FORM FALLBACK USED TO BE (wave G, G1): when no centroid
        // could be computed, the host used to be chosen among kinds of the
        // SAME FORM as the victim, which is form deciding membership through
        // the back door. The fallback is now the largest kind, earliest first
        // — a pure tie-break with no channel in it, reached only when the
        // embedding space is silent for the victim.
        var floorFolds = 0
        while kinds.count >= 2 {
            var victim: Int?
            for index in kinds.indices where kinds[index].count < floor {
                guard let current = victim else {
                    victim = index
                    continue
                }
                if kinds[index].count < kinds[current].count
                    || (kinds[index].count == kinds[current].count
                        && kindEarliestFirst(kinds[index], kinds[current])) {
                    victim = index
                }
            }
            guard let smallest = victim else { break }
            let others = kinds.indices.filter { $0 != smallest }
            var host: Int?
            if let mine = centroid(kinds[smallest], context: context) {
                var best: (index: Int, distance: Double)?
                for other in others {
                    guard let theirs = centroid(kinds[other], context: context),
                          let value = gap(mine, theirs) else { continue }
                    if best == nil || value < best!.distance {
                        best = (other, value)
                    }
                }
                host = best?.index
            }
            if host == nil {
                for candidate in others {
                    guard let current = host else {
                        host = candidate
                        continue
                    }
                    if kinds[candidate].count > kinds[current].count
                        || (kinds[candidate].count == kinds[current].count
                            && kindEarliestFirst(kinds[candidate], kinds[current])) {
                        host = candidate
                    }
                }
            }
            guard let target = host else { break }
            kinds[target] = (kinds[target] + kinds[smallest]).sorted(by: kindOrder)
            kinds.remove(at: smallest)
            kinds.sort(by: kindEarliestFirst)
            floorFolds += 1
        }

        // MARK: Step 5 — the reserve joins
        // Silence founds nothing: a cast-silent frame attaches to the kind it
        // looks most like, or failing that to the largest kind. It never
        // founds a kind of its own. (The "largest kind OF ITS OWN FORM"
        // fallback retired with the form channel — wave G, G1.)
        if !reserve.isEmpty, kinds.count >= 2 {
            let centroids = kinds.map { centroid($0, context: context) }
            var additions: [Int: [AssetRecord]] = [:]
            for asset in reserve {
                var host: Int?
                if let mine = vector(asset) {
                    var best: (index: Int, distance: Double)?
                    for index in kinds.indices {
                        guard let theirs = centroids[index],
                              let value = gap(mine, theirs) else { continue }
                        if best == nil || value < best!.distance {
                            best = (index, value)
                        }
                    }
                    host = best?.index
                }
                if host == nil {
                    for candidate in kinds.indices {
                        guard let current = host else {
                            host = candidate
                            continue
                        }
                        if kinds[candidate].count > kinds[current].count
                            || (kinds[candidate].count == kinds[current].count
                                && kindEarliestFirst(
                                    kinds[candidate], kinds[current]
                                )) {
                            host = candidate
                        }
                    }
                }
                if let target = host { additions[target, default: []].append(asset) }
            }
            for index in additions.keys.sorted() {
                kinds[index] = (kinds[index] + (additions[index] ?? []))
                    .sorted(by: kindOrder)
            }
            kinds.sort(by: kindEarliestFirst)
        }

        // REFUSAL R3 — one kind left is not a partition, it is the pool.
        guard kinds.count >= 2 else {
            trace("refused=R3 folds=mountain:\(mountainFolds),floor:\(floorFolds)")
            return []
        }
        // THE EXACT-PARTITION INVARIANT, checked rather than assumed. Both
        // existing splitters are exact partitions and this is the third; a
        // splitter that dropped or duplicated a frame would quietly cost
        // coverage, and the harness's must-cluster gate is a coverage gate.
        let flattened = kinds.flatMap { $0 }
        guard flattened.count == chronological.count,
              Set(flattened.map(\.stableID)).count == chronological.count else {
            trace("refused=partition")
            return []
        }
        trace(
            "kinds=\(kinds.map(\.count))"
                + " folds=mountain:\(mountainFolds),floor:\(floorFolds)"
        )
        return kinds
    }

    /// The codebase's canonical frame order, named once so every step of
    /// kind-split sorts the same way.
    private static func kindOrder(_ lhs: AssetRecord, _ rhs: AssetRecord) -> Bool {
        lhs.creationDate == rhs.creationDate
            ? lhs.stableID < rhs.stableID
            : lhs.creationDate < rhs.creationDate
    }

    /// Kinds are emitted — and tie-broken — by earliest member.
    private static func kindEarliestFirst(
        _ lhs: [AssetRecord],
        _ rhs: [AssetRecord]
    ) -> Bool {
        guard let left = lhs.first else { return false }
        guard let right = rhs.first else { return true }
        return kindOrder(left, right)
    }

    /// RECAP VARIETY, and what it turned out to be worth.
    ///
    /// `tripRecap`, `seasonRecap` and `thenAndNow` carried absolute 8-to-12
    /// frame floors with no proportional arm, and on his roll they produced
    /// exactly ZERO posts. Three separate absolute floors did the killing and
    /// all three are lifted here: the archetype entry count, the frame range,
    /// and a third one hiding in the recap collapse that asked for eight
    /// distinct capture EVENTS after one-frame-per-event (his longest trips
    /// have four and seven). Montage has grown with its material for months;
    /// the recaps never got the same arm.
    ///
    /// What the arm buys, measured rather than assumed: on his roll, nothing
    /// yet. Every trip cluster he owns chapters instead — and offering
    /// `tripRecap` there anyway was tried twice and measured worse both ways
    /// (see the note in the chapter branch) — so no trip and no anniversary
    /// mints a recap candidate at all, and the one archetype that does fire,
    /// `seasonRecap`, is deliberately excluded because it costs nine posts to
    /// ship one. The floors were still wrong and are still worth fixing: they
    /// are what a trip whose pool is nine frames, or an anniversary whose
    /// closest pair sits at 0.68, runs into on any roll. This is a repair with
    /// its price honestly at zero, not a win.
    /// Behind `gen.recapProportional`.
    ///
    /// (The range is `recapFrameRange`, below; `recapMomentFloor` is the floor
    /// its old absolute numbers collapse into.)

    /// THE THEN-AND-NOW PAIR BAR, at the anniversary's own scale — the same
    /// fault as the look fence, found in a second place while chasing why no
    /// recap archetype has ever shipped.
    ///
    /// `thenAndNowMaximumPairDistance` is a typed 0.60, and it is a veto: no
    /// cross-year pair further apart than that may be a diptych. Measured on
    /// his roll in the 768-d space the device actually runs in, across both
    /// anniversary clusters — 695 candidate pairs — the closest pair in the
    /// entire library is 0.681 and the median is 1.12. Not one pair could ever
    /// clear it. The number is not wrong so much as it is in the wrong units:
    /// 0.60 is near-duplicate territory next to a `dedupeDistance` of 0.30,
    /// and two photographs taken a year apart are never near-duplicates.
    ///
    /// So the bar becomes "the closest this anniversary has to offer" — the
    /// lowest decile of its own candidate pairs — and it may only ever RELAX.
    /// A cluster whose frames really are near-identical keeps the configured
    /// radius and goes on refusing what it always refused. The semantic gates
    /// below (a recurring subject: people both sides, or agreeing scene
    /// vocabulary) are what decide whether the closest pair is a real pair;
    /// this only stops the geometry from vetoing all of them unseen.
    static func thenAndNowPairBar(
        distances: [Double],
        configured: Double
    ) -> Double {
        guard distances.count >= 4 else { return configured }
        return max(configured, ReplayMath.percentile(distances, 0.1))
    }

    /// WHERE A RECAP STOPS BEING A RECAP — the one number the three old
    /// absolute floors are all replaced by. Four distinct moments is the
    /// smallest thing that still reads as "the whole trip, one frame each";
    /// below that it is a montage wearing a recap's name. It never rises past
    /// five, because a roll of long shoots must not be allowed to argue that
    /// its trips need eight beats before they may be summarised — that is the
    /// argument the typed eight made, and it killed every trip he has.
    static func recapMomentFloor(storyFloor: Int) -> Int {
        max(4, min(storyFloor, 5))
    }

    /// A recap asks for a SHARE of what qualified, the way montage has for
    /// months, rather than a fixed eight-to-twelve.
    ///
    /// `seasonRecap` is excluded and keeps the absolute range, alone among the
    /// three. The reason is measured and it is at the season-entry gate above:
    /// a season is not an occasion but a bucket of them, so a season recap
    /// claims a quarter of the year's tellings to print one frame from each,
    /// and on his roll letting one through cost the feed nine posts. A trip
    /// recap claims the trip it summarises and nothing else.
    static func recapFrameRange(
        archetype: PostArchetype,
        available: Int,
        storyFloor: Int
    ) -> ClosedRange<Int> {
        let ceiling = 12
        guard !RuleSwitches.isDisabled("gen.recapProportional"),
              archetype != .seasonRecap else {
            return archetype == .thenAndNow ? 2...2 : 8...ceiling
        }
        guard archetype != .thenAndNow else { return 2...2 }
        let floor = recapMomentFloor(storyFloor: storyFloor)
        let low = min(ceiling, max(floor, Int((Double(available) * 0.5).rounded())))
        let high = max(low, min(ceiling, Int((Double(available) * 0.8).rounded())))
        return low...high
    }

    // Cutting an over-large chapter again on running order was tried here —
    // a three-hour concert has no pauses, so one chapter held forty-five of
    // its fifty-nine assets and a montage tops out at fourteen. Splitting it
    // measured WORSE for exactly the material it was meant to rescue: the
    // extra chapters collide with the night's burst posts on the
    // one-use-per-asset rule, and concert clips in the feed fell from 17 to 3.
    // The real blocker is that burst clusters claim an occasion's assets
    // before the occasion can tell it; fix that first.

    static func timeGapChapters(
        _ assets: [AssetRecord],
        target: Int,
        minimum: Int,
        context: PostGenerationContext? = nil
    ) -> [[AssetRecord]] {
        let chronological = assets.sorted {
            $0.creationDate == $1.creationDate
                ? $0.stableID < $1.stableID
                : $0.creationDate < $1.creationDate
        }
        guard chronological.count >= minimum * 2 else { return [] }
        let gaps = (1..<chronological.count)
            .map { index -> (index: Int, gap: TimeInterval) in
                (
                    index,
                    chronological[index].creationDate
                        .timeIntervalSince(chronological[index - 1].creationDate)
                )
            }
            .sorted { $0.gap > $1.gap }
        // A SEAM IS WHERE THE OCCASION'S OWN RHYTHM BROKE, not a quota. The
        // old arithmetic (`count / target >= 2`) demanded twenty-four frames
        // before it would even look: a nineteen-frame day with a
        // hundred-minute pause in it — his arena afternoon, measured on his
        // own feed — could never become its two beats. A cut is offered only
        // at a gap that is both a real pause in absolute terms (fifteen
        // minutes — below that people are still in one beat, fetching
        // drinks) and an outlier against this occasion's own median gap, so
        // a slow deliberate shooter's normal pace never reads as a seam.
        // `mergeSimilarChapters` remains the second half of the contract:
        // any cut whose two sides still look alike is re-joined there.
        let sortedGapValues = gaps.map(\.gap).sorted()
        let medianGap = sortedGapValues[sortedGapValues.count / 2]
        let seamBar = max(15 * 60, medianGap * 8)
        // How many chapters the material can hold: never more than the
        // frames can fill at the floor, never more than the pacing target
        // plus one — the +1 is what lets nineteen frames become two.
        let desired = min(
            chronological.count / max(1, minimum),
            chronological.count / max(1, target) + 1
        )
        guard desired >= 2 else { return [] }
        var cuts: [Int] = []
        for candidate in gaps where cuts.count < desired - 1 {
            // Gaps arrive largest-first; below the seam bar nothing further
            // qualifies.
            guard candidate.gap >= seamBar else { break }
            // NEAR-DUPLICATES NEVER STRADDLE A SEAM. Five mountain shots on
            // each side of a pause read as the same post twice — the exact
            // feeling the owner named. If any frame just before the cut is a
            // lookalike of any frame just after it, the pause is a pause
            // WITHIN one beat, and the cut is refused.
            if let context,
               straddlesLookalikes(chronological, at: candidate.index, context: context) {
                continue
            }
            var trial = (cuts + [candidate.index]).sorted()
            trial.insert(0, at: 0)
            trial.append(chronological.count)
            let sizes = zip(trial, trial.dropFirst()).map { $1 - $0 }
            if sizes.allSatisfy({ $0 >= minimum }) {
                cuts.append(candidate.index)
            }
        }
        guard !cuts.isEmpty else { return [] }
        var bounds = cuts.sorted()
        bounds.insert(0, at: 0)
        bounds.append(chronological.count)
        return zip(bounds, bounds.dropFirst()).map {
            Array(chronological[$0..<$1])
        }
    }

    /// True when the frames flanking a proposed cut contain a lookalike pair
    /// across it, at the library's own copy radius (`copyBars.look` — zero
    /// disables, exactly as it does for the copy collapse). Three frames each
    /// side: a straddling burst is adjacent to the cut by construction.
    private static func straddlesLookalikes(
        _ chronological: [AssetRecord],
        at cut: Int,
        context: PostGenerationContext
    ) -> Bool {
        // THE RADIUS IS "SAME PICTURE", NOT "SAME SHUTTER WINDOW".
        // `copyBars.look` sat here first and it is the wrong bar by its own
        // definition — the p75 of distances between stills ~2.6s apart, a
        // VETO bar for the file-copy relation, measured at 0.778 on his roll
        // in the 768-d space this judges in. At that radius any two frames
        // of one venue "straddle" and the veto killed the split on 13 seams
        // across 9 of his 13 biggest posts — including the arena afternoon
        // the seam arithmetic was written for. `dedupeDistance` is the
        // codebase's calibrated same-picture radius (P(same) = 0.97), which
        // is exactly what the mountain rule means: near-IDENTICAL frames may
        // not straddle, different photographs of one place may.
        let look = min(
            context.configuration.dedupeDistance,
            context.copyBars.look.isFinite && context.copyBars.look > 0
                ? context.copyBars.look
                : .infinity
        )
        guard look > 0, look.isFinite else { return false }
        let before = chronological[max(0, cut - 3)..<cut]
        let after = chronological[cut..<min(chronological.count, cut + 3)]
        func vector(_ asset: AssetRecord) -> [Double]? {
            let vector = context.signals[asset.stableID]?.featureVector ?? []
            return vector.count >= 16 ? vector : nil
        }
        for lhs in before {
            guard let lhsVector = vector(lhs) else { continue }
            for rhs in after {
                guard let rhsVector = vector(rhs),
                      lhsVector.count == rhsVector.count else { continue }
                let distance = zip(lhsVector, rhsVector)
                    .reduce(0.0) { $0 + ($1.0 - $1.1) * ($1.0 - $1.1) }
                    .squareRoot()
                if distance <= look { return true }
            }
        }
        return false
    }

    private static func boundedStoryPool(
        _ assets: [AssetRecord],
        maximumCount: Int,
        context: PostGenerationContext
    ) -> [AssetRecord] {
        guard maximumCount > 0, assets.count > maximumCount else { return assets }
        let chronological = assets.sorted {
            $0.creationDate == $1.creationDate
                ? $0.stableID < $1.stableID
                : $0.creationDate < $1.creationDate
        }
        let timelineCount = max(1, maximumCount / 2)
        var selectedIDs: Set<String> = []
        selectedIDs.reserveCapacity(maximumCount)
        if timelineCount == 1 {
            selectedIDs.insert(chronological[chronological.count / 2].stableID)
        } else {
            for slot in 0..<timelineCount {
                let index = slot * (chronological.count - 1) / (timelineCount - 1)
                selectedIDs.insert(chronological[index].stableID)
            }
        }

        let qualityOrdered = chronological.sorted { lhs, rhs in
            let lhsSignal = context.signals[lhs.stableID]
            let rhsSignal = context.signals[rhs.stableID]
            let lhsQuality = lhsSignal?.aestheticScore ?? 0.5
            let rhsQuality = rhsSignal?.aestheticScore ?? 0.5
            if lhsQuality != rhsQuality { return lhsQuality > rhsQuality }
            let lhsFaces = lhsSignal?.faceCount ?? 0
            let rhsFaces = rhsSignal?.faceCount ?? 0
            if lhsFaces != rhsFaces { return lhsFaces > rhsFaces }
            return lhs.stableID < rhs.stableID
        }
        for asset in qualityOrdered where selectedIDs.count < maximumCount {
            selectedIDs.insert(asset.stableID)
        }
        return chronological.filter { selectedIDs.contains($0.stableID) }
    }

    private static func order(
        _ assets: [AssetRecord],
        archetype: PostArchetype,
        variant: Int,
        seed: UInt64,
        context: PostGenerationContext
    ) -> [AssetRecord] {
        var chronological = assets.sorted {
            $0.creationDate == $1.creationDate
                ? $0.stableID < $1.stableID
                : $0.creationDate < $1.creationDate
        }
        switch archetype {
        case .tripRecap, .seasonRecap:
            let openingPoolCount = min(3, chronological.count)
            let openingIndex = variant % openingPoolCount
            let opening = chronological.remove(at: openingIndex)
            chronological.insert(opening, at: 0)
            return chronological
        case .montage:
            // Lead with the most striking frame, then keep capture order. A
            // fully energy-sorted reel scrambles the narrative and reads as
            // random even when membership is correct.
            let opener = chronological.max { lhs, rhs in
                let lhsEnergy = montageEnergy(lhs, seed: seed, context: context)
                let rhsEnergy = montageEnergy(rhs, seed: seed, context: context)
                return lhsEnergy == rhsEnergy
                    ? lhs.stableID > rhs.stableID
                    : lhsEnergy < rhsEnergy
            }
            guard let opener else { return chronological }
            chronological.removeAll { $0.stableID == opener.stableID }
            chronological.insert(opener, at: 0)
            return chronological
        case .photoDump:
            // Capture order, not a seeded shuffle: a casual dump can be loose
            // in membership while still reading as one afternoon, not noise.
            return chronological
        case .thenAndNow:
            if variant % 2 == 1 { chronological.reverse() }
            return chronological
        case .heroShot:
            return chronological
        }
    }

    private static func montageEnergy(
        _ asset: AssetRecord,
        seed: UInt64,
        context: PostGenerationContext
    ) -> Double {
        let signal = context.signals[asset.stableID]
        return (signal?.aestheticScore ?? 0.5)
            + min(0.15, Double(signal?.faceCount ?? 0) * 0.04)
            + (asset.mediaType == .video ? 0.08 : 0)
            + deterministicJitter(seed: seed, id: asset.stableID)
    }

    private static func deterministicJitter(seed: UInt64, id: String) -> Double {
        var generator = ReplaySeededGenerator(
            seed: seed ^ ReplayMath.stableSeed(id)
        )
        return generator.nextUnit() * 0.025
    }

    private static func selectThenAndNow(
        _ assets: [AssetRecord],
        variant: Int,
        context: PostGenerationContext
    ) -> [AssetRecord] {
        let eligiblePlaceGroups = Dictionary(
            grouping: assets.compactMap { asset -> (String, AssetRecord)? in
                guard let coordinate = asset.coordinate else { return nil }
                return (
                    ReplayMath.placeKey(
                        for: coordinate,
                        gridDegrees: context.configuration.placeGridDegrees
                    ),
                    asset
                )
            },
            by: \.0
        ).values.map { $0.map(\.1) }.filter {
            distinctYears($0, context: context) >= 2
        }
        let eligibleDayGroups = Dictionary(grouping: assets) { asset -> String in
            let components = ReplayMath.localComponents(
                asset.creationDate,
                timeZone: ReplayMath.timeZone(
                    for: asset,
                    fallback: context.deviceTimeZone
                ),
                components: [.month, .day]
            )
            return "\(components.month ?? 0)-\(components.day ?? 0)"
        }.values.filter {
            distinctYears(Array($0), context: context) >= 2
        }.map(Array.init)
        let eligibleGroups = (eligiblePlaceGroups + eligibleDayGroups).sorted {
            if $0.count != $1.count { return $0.count > $1.count }
            return ($0.map(\.stableID).min() ?? "") < ($1.map(\.stableID).min() ?? "")
        }
        guard !eligibleGroups.isEmpty else { return [] }
        let pairPool = eligibleGroups[variant % eligibleGroups.count]
        let grouped = Dictionary(grouping: pairPool) { asset in
            ReplayMath.localComponents(
                asset.creationDate,
                timeZone: ReplayMath.timeZone(for: asset, fallback: context.deviceTimeZone),
                components: [.year]
            ).year ?? 0
        }
        let years = grouped.keys.sorted()
        guard years.count >= 2 else { return [] }
        let oldYear = years[variant % max(1, years.count - 1)]
        let newYear = years.last!
        guard oldYear != newYear else { return [] }
        // "The same subject years apart" is a claim about the *pair*, not
        // about each frame's quality. Two unrelated best-of-year frames read
        // as a random diptych — the recurring device complaint. Choose the
        // cross-year pair that actually looks like the same subject, and
        // when no pair does, tell no then-and-now at all.
        // A then/now frame must have a *subject*: no utility-top frames (a
        // machine:0.95 shot shipped inside a pair on device data).
        func eligible(_ year: Int) -> [AssetRecord] {
            (grouped[year] ?? [])
                .filter { asset in
                    guard let top = context.signals[asset.stableID]?
                        .sceneLabels.first else { return true }
                    return !(top.confidence >= 0.4
                        && EventWorthiness.utilitySubjects.contains(top.label))
                }
                .sorted(by: qualityOrder(context: context))
        }
        let oldCandidates = eligible(oldYear).prefix(6)
        let newCandidates = eligible(newYear).prefix(6)
        func pairDistance(_ old: AssetRecord, _ new: AssetRecord) -> Double? {
            guard let lhs = context.signals[old.stableID]?.featureVector,
                  let rhs = context.signals[new.stableID]?.featureVector,
                  !lhs.isEmpty, !rhs.isEmpty else { return nil }
            return ReplayMath.vectorDistance(lhs, rhs)
        }
        // What this anniversary can actually offer, measured before anything
        // is judged against it — see `thenAndNowPairBar`.
        let pairBar = RuleSwitches.isDisabled("gen.recapProportional")
            ? context.configuration.thenAndNowMaximumPairDistance
            : thenAndNowPairBar(
                distances: oldCandidates.flatMap { old in
                    newCandidates.compactMap { pairDistance(old, $0) }
                },
                configured: context.configuration.thenAndNowMaximumPairDistance
            )
        var best: (pair: [AssetRecord], score: Double)?
        for old in oldCandidates {
            for new in newCandidates {
                let oldSignal = context.signals[old.stableID]
                let newSignal = context.signals[new.stableID]
                let distance: Double? = pairDistance(old, new)
                // Unverifiable pairs are not allowed the benefit of the
                // doubt: a state-machine sketch next to a laughing toddler
                // shipped on a real device through exactly this gap. No
                // vectors, no diptych.
                guard let distance, distance <= pairBar else { continue }
                let oldLabels = Set(
                    (oldSignal?.sceneLabels.prefix(4)).map { $0.map(\.label) } ?? []
                )
                let newLabels = Set(
                    (newSignal?.sceneLabels.prefix(4)).map { $0.map(\.label) } ?? []
                )
                let labelAffinity = oldLabels.isEmpty || newLabels.isEmpty
                    ? 0
                    : Double(oldLabels.intersection(newLabels).count)
                        / Double(min(oldLabels.count, newLabels.count))
                // The subject must recur: both frames show people, or the
                // scene vocabulary strongly agrees (the dog pair). A sky next
                // to a garden two years later is not a then-and-now.
                let bothHavePeople = (oldSignal?.faceCount ?? 0) > 0
                    && (newSignal?.faceCount ?? 0) > 0
                guard bothHavePeople || labelAffinity >= 0.5 else { continue }
                // …and "people both sides" alone still pairs a party with a
                // cockpit (every audited then-and-now failed this way). The
                // frames must share at least one label that names a *subject*,
                // not just the human condition.
                let genericLabels: Set<String> = [
                    "people", "adult", "child", "teen", "baby", "clothing",
                    "outdoor", "indoor", "land", "sky", "blue_sky", "cloudy",
                    "structure", "material", "textile", "plant",
                    "interior_room", "recreation", "light",
                    // Worn accessories are the human condition too — a pair
                    // of glasses shipped an unrelated diptych as "the same
                    // subject".
                    "eyeglasses", "optical_equipment", "hat", "headgear",
                    "baseball_hat", "jacket", "suit", "jeans", "footwear",
                    "shoes", "sneaker", "necktie", "wood_processed",
                    "conveyance", "furniture"
                ]
                let specificShared = oldLabels.intersection(newLabels)
                    .subtracting(genericLabels)
                guard !specificShared.isEmpty else { continue }
                let quality = (oldSignal?.aestheticScore ?? 0.5)
                    + (newSignal?.aestheticScore ?? 0.5)
                let similarity = 1 - min(1, distance)
                let score = quality + 1.1 * similarity + 0.4 * labelAffinity
                if best == nil || score > best!.score {
                    best = ([old, new], score)
                }
            }
        }
        return best?.pair ?? []
    }

    private static func qualityOrder(
        context: PostGenerationContext
    ) -> (AssetRecord, AssetRecord) -> Bool {
        { lhs, rhs in
            let lhsScore = context.frameWorth(lhs.stableID)
            let rhsScore = context.frameWorth(rhs.stableID)
            return lhsScore == rhsScore ? lhs.stableID < rhs.stableID : lhsScore > rhsScore
        }
    }

    private static func distinctYears(
        _ assets: [AssetRecord],
        context: PostGenerationContext
    ) -> Int {
        Set(assets.map {
            ReplayMath.localComponents(
                $0.creationDate,
                timeZone: ReplayMath.timeZone(for: $0, fallback: context.deviceTimeZone),
                components: [.year]
            ).year ?? 0
        }).count
    }

    private static func exceptionalAssets(
        _ assets: [AssetRecord],
        context: PostGenerationContext
    ) -> [AssetRecord] {
        let striking: Set<String> = [
            "aurora", "beach", "concert", "fireworks", "mountain", "ocean",
            "portrait", "snow", "sunrise", "sunset", "waterfall", "wedding",
            "crowd", "stage", "night_sky"
        ]
        // Objects the aesthetics model adores: fur, fabric, food, plants,
        // eyewear. A single frame led by one of these, with nobody in it at
        // frame scale, is the camera naming what it recognised — a whisk, a
        // pot plant, the dog on the sofa — not a moment. Stories may still
        // contain them; a post that is nothing else may not.
        let subjectOnly: Set<String> = [
            "animal", "mammal", "canine", "dog", "cat", "pet",
            "material", "textile", "bedding", "food", "tableware", "utensil",
            "cutlery", "dish", "meal", "dessert", "cord", "container",
            "footwear", "shoes",
            "plant", "decorative_plant", "furniture", "housewares",
            "eyeglasses", "optical_equipment"
        ]
        return assets.filter { asset in
            guard let signal = context.signals[asset.stableID],
                  !signal.isUtility,
                  EventWorthiness.utilitySubjects.isDisjoint(
                    with: signal.sceneLabels.prefix(1).map(\.label)
                  ) else { return false }
            if let top = signal.sceneLabels.first,
               subjectOnly.contains(top.label.lowercased()),
               !signal.faceRects.contains(where: { $0.width * $0.height >= 0.02 }) {
                return false
            }
            // A single frame is the whole post, so it carries the strictest
            // reading of the screen and caption walls: a match filmed off a
            // television and a delivery notice shot off a phone both shipped
            // as heroes while surviving the library-wide junk pass.
            if CoreDedupePolicy.isPhotographedScreen(signal) { return false }
            if (signal.textRegionCoverage ?? 0) >= 0.12 { return false }
            // Requiring a *striking* label of every faceless hero was tried
            // here and cost more than it saved: the label vocabulary has no
            // word for "the moss field at dusk" or "the bay from the road",
            // so two junk hillsides left and four real scenic moments went
            // with them. Scenic heroes are governed by their event's
            // worthiness instead.
            // Video frames score systematically below stills on the
            // aesthetics model; a clip a person chose to record is often the
            // best single post a moment has ("great standalone video").
            // E8 NOTE: replacing this bar with the worthiness head was
            // measured coverage-neutral, so the roll-independent hand bar
            // stays — the head's job is ORDERING (qualityOrder, greedy
            // quality), where it beats the aesthetic score 0.954 to 0.444
            // held-out.
            //
            // …and the clip whose claim is COMPANY rather than exposure walks
            // past the beauty bar entirely — see `clipStandsAlone`, which is
            // the roll's own 1.7% and is measured, not discounted.
            let standsAlone = clipStandsAlone(asset, context: context)
            let threshold = asset.mediaType == .video && asset.duration >= 3
                ? context.heroAestheticThreshold * 0.86
                : context.heroAestheticThreshold
            if !standsAlone, signal.aestheticScore < threshold { return false }
            // A faceless match clip — filmed off a TV or across a pitch — is
            // never the single frame that carries a memory (two shipped as
            // heroes on a real roll).
            if asset.mediaType == .video,
               signal.sceneLabels.contains(where: {
                   ($0.label == "soccer" || $0.label == "ballgames")
                       && $0.confidence >= 0.6
               }),
               !signal.faceRects.contains(where: { $0.width * $0.height >= 0.018 }) {
                return false
            }
            let labels = Set(signal.sceneLabels.map(\.label))
            let hasRealFace = EventWorthiness.countsPeople(signal)
            return hasRealFace || standsAlone
                || !labels.isDisjoint(with: striking)
        }
    }

    private static func frameKind(for archetype: PostArchetype) -> FrameKind {
        switch archetype {
        case .photoDump: return .gridCell
        case .seasonRecap: return .card4x5
        default: return .fullBleed9x16
        }
    }

    private static func bestVideoTrim(
        for asset: AssetRecord,
        signal: VisionSignals?
    ) -> VideoTrim {
        let cap = min(4, max(0, asset.duration))
        let bestFrame = signal?.videoFrames
            .filter { !$0.isUtility }
            .sorted {
                $0.aestheticScore == $1.aestheticScore
                    ? $0.time < $1.time
                    : $0.aestheticScore > $1.aestheticScore
            }
            .first
        let desiredStart = max(0, (bestFrame?.time ?? cap / 2) - cap / 2)
        let start = min(desiredStart, max(0, asset.duration - cap))
        return VideoTrim(assetID: asset.stableID, start: start, duration: cap)
    }

    private static func captionInputs(
        _ assets: [AssetRecord],
        cluster: ClusterCandidate,
        context: PostGenerationContext
    ) -> CaptionInputs {
        let timeFacts = CaptionTimeResolver.resolve(
            members: assets,
            deviceTimeZone: context.deviceTimeZone,
            neighborZoneIdentifier: { context.nearestCaptionZoneIdentifier(to: $0) }
        )
        let labels: [String]
        var venueName: String?
        // Hoisted out of the multi-asset branch, where it existed only long
        // enough to gate the venue name. It is a fact about the post and the
        // writer needs it on every path.
        let spanSeconds = (assets.map(\.creationDate).max()?
            .timeIntervalSince(assets.map(\.creationDate).min() ?? .distantPast)) ?? 0
        if assets.count == 1 {
            // A single-image post narrates the image it shows. Cluster themes
            // describe the whole day and produced captions about subjects that
            // are not in the frame ("a raccoon on a wooden fence" over a kid
            // playing pool — the raccoon lived elsewhere in the day cluster).
            // Top-ranked OR confidently-seen. Rank alone loses the scenery
            // and subject words Vision files under generic parents (ocean at
            // rank 4 beneath outdoor/sky/water, child beneath people/adult);
            // confidence alone loses the couch-dog whose canine never beats
            // 0.47. The union keeps both, and the speakable allowlist has
            // already shed the background-object words (art, books) that
            // made either cut dangerous.
            labels = assets.flatMap { asset -> [String] in
                let entries = (context.signals[asset.stableID]?.sceneLabels ?? [])
                    .filter { $0.confidence >= 0.3 }
                var seen: Set<String> = []
                var picked: [String] = []
                for entry in entries.prefix(3) where seen.insert(entry.label).inserted {
                    picked.append(entry.label)
                }
                for entry in entries where entry.confidence >= 0.6
                    && seen.insert(entry.label).inserted {
                    picked.append(entry.label)
                }
                return picked
            }
        } else {
            // Most-DISTINCTIVE labels, not most-frequent. Frequency sorting
            // put "people/adult/outdoor" first on every gathering — words a
            // caption can never speak — so the subject branch fired on 1 of
            // 91 real device posts and everything else fell through to a
            // date. A label earns its slot by being in at least half the
            // post's frames (the post is genuinely OF it) and is ranked by
            // how rare it is across the whole roll: "dog" on a dog post
            // outranks "people" even though people appears more often.
            var termCounts: [String: Int] = [:]
            var termConfidence: [String: Double] = [:]
            var termMaxConfidence: [String: Double] = [:]
            for asset in assets {
                guard let signal = context.signals[asset.stableID] else { continue }
                // ALL confident labels, not the top slice — Vision ranks
                // "material/textile/couch" above the dog on every blanket
                // shot, so a top-6 cut silently dropped the subject from
                // frames that plainly contain it. The floor, rarity and
                // confidence terms below are what filter backgrounds; the
                // slice was doing it by accident.
                for entry in signal.sceneLabels
                where entry.confidence >= 0.3 {
                    termCounts[entry.label, default: 0] += 1
                    termConfidence[entry.label, default: 0] += entry.confidence
                    termMaxConfidence[entry.label] = max(
                        termMaxConfidence[entry.label] ?? 0, entry.confidence
                    )
                }
            }
            let libraryTotal = Double(max(1, context.labelPopulationTotal))
            // Present in a clear plurality of frames — but not a strict half:
            // Vision misses the subject on some frames of even a
            // single-subject post (the dog under the blanket), and a strict
            // floor cost real dog dumps their dog caption.
            let honestFloor = max(2, Int((Double(assets.count) * 0.4).rounded(.up)))
            var scored: [(String, Double)] = []
            for (label, count) in termCounts where count >= honestFloor {
                let rawDocuments: Int = context.labelDocumentCounts[label] ?? 1
                let documentCount = Double(max(1, rawDocuments))
                let share = Double(count) / Double(assets.count)
                let rarity = -Foundation.log(documentCount / libraryTotal)
                // Mean confidence keeps rarity honest. Pure tf-idf crowned
                // "art" over "dog" on a twelve-frame dog post — art was rare
                // across the roll and technically present (paintings behind
                // the couch) but weak in every frame. The subject a person
                // sees is the one Vision is CONFIDENT about, frame after
                // frame.
                let meanConfidence = termConfidence[label, default: 0]
                    / Double(max(1, count))
                // Spoken labels need conviction, not just rarity. "art szn"
                // shipped over curtain-and-kid frames because art squeaked
                // past the floor at ~0.35 confidence on a post with no
                // strong subject — rare-but-faint is exactly the class that
                // headlines a lie. The test is MAX confidence, not mean: a
                // dog collection runs 0.3–0.47 on every blanket shot but
                // 0.9+ on the clear ones, while a phantom label never has a
                // frame Vision was actually sure about.
                guard termMaxConfidence[label, default: 0] >= 0.6 else { continue }
                scored.append((label, share * rarity * meanConfidence))
            }
            scored.sort { $0.1 == $1.1 ? $0.0 < $1.0 : $0.1 > $1.1 }
            var distinctive = Array(scored.prefix(6).map(\.0))
            // The cut must not squeeze out the only label a caption may
            // actually SPEAK. Rarity ranks machine words (structure,
            // material, recreation) above a frequent subject, so a dog dump
            // whose "canine" ranked seventh shipped a weekday headline while
            // six unspeakable words rode in the caption inputs. If any
            // speakable label qualified, the best-scoring one leads.
            func speakable(_ label: String) -> Bool {
                SpeakableLabels.spoken[SpeakableLabels.readable(label)] != nil
            }
            if !distinctive.contains(where: speakable),
               let bestSpeakable = scored.first(where: { speakable($0.0) })?.0 {
                distinctive = [bestSpeakable] + distinctive.prefix(5)
            }
            // A venue is a fact about the OCCASION, so it does not have to
            // win a share of the frames the way a subject does. `scored`
            // above has already been cut at the 40% count floor, and that
            // floor is what silences a day out: the zoo day carries `zoo` on
            // two of fifteen frames because the other thirteen show animals,
            // and a stadium day carries `arena` on four of fourteen because
            // the rest are the pitch. Both then shipped under a weekday.
            // The conviction bar (0.6 max confidence) is unchanged — it is
            // what keeps a phantom label out — and the venue must be inside
            // one occasion, since "we were at the zoo" is a claim about a day
            // and not about a collection spanning a season.
            //
            // It is carried BESIDE the labels rather than pushed into them so
            // that it cannot displace a subject that did earn its share: an
            // April five-frame post whose `soccer` cleared the floor read
            // "arena, documented" the moment the venue led, which is a worse
            // caption than the one it replaced. The caption engine decides,
            // and it decides in favour of the subject.
            if spanSeconds <= 36 * 3600 {
                venueName = termCounts.keys
                    .filter {
                        SpeakableLabels.namesAVenue($0)
                            && termMaxConfidence[$0, default: 0] >= 0.6
                    }
                    .sorted {
                        let lhs = termMaxConfidence[$0, default: 0]
                        let rhs = termMaxConfidence[$1, default: 0]
                        return lhs == rhs ? $0 < $1 : lhs > rhs
                    }
                    .first
                    .flatMap { SpeakableLabels.forms(of: [$0]).first }
            }
            if !distinctive.isEmpty {
                labels = Array(distinctive)
            } else if let theme = cluster.theme {
                // The theme describes the CLUSTER; the caption speaks for the
                // post. A theme label with no frame this post is actually
                // confident about resurrects the lie the distinctive path
                // just refused ("art szn" over curtain-and-kid frames rode
                // in through here).
                labels = theme.labelWeights.sorted {
                    $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value
                }.map(\.key).filter {
                    termMaxConfidence[$0, default: 0] >= 0.6
                }.prefix(6).map { $0 }
            } else {
                labels = Array(
                    Set(assets.flatMap { asset in
                        (context.signals[asset.stableID]?.sceneLabels ?? [])
                            .filter { $0.confidence >= 0.6 }
                            .prefix(3)
                            .map(\.label)
                    })
                ).sorted()
            }
        }
        let years = assets.map {
            ReplayMath.localComponents(
                $0.creationDate,
                timeZone: ReplayMath.timeZone(for: $0, fallback: context.deviceTimeZone),
                components: [.year]
            ).year ?? 0
        }
        let anniversaryYears: Int?
        if let minimum = years.min(), let maximum = years.max(), maximum > minimum {
            anniversaryYears = maximum - minimum
        } else {
            anniversaryYears = nil
        }
        let earliestAsset = assets.min {
            $0.creationDate == $1.creationDate
                ? $0.stableID < $1.stableID
                : $0.creationDate < $1.creationDate
        }
        let latestAsset = assets.max {
            $0.creationDate == $1.creationDate
                ? $0.stableID < $1.stableID
                : $0.creationDate < $1.creationDate
        }
        // What the post is actually OF, so copy can be about the occasion
        // instead of the calendar. The most faces in any single frame is the
        // size of the gathering; a lone long clip is a different post from
        // twelve stills; after dark reads differently from an afternoon.
        let peopleCount = assets
            .compactMap { context.signals[$0.stableID]?.faceCount }
            .max() ?? 0
        let videos = assets.filter { $0.mediaType == .video }
        // How big the biggest face gets. `peopleCount` says two faces are
        // present; it cannot say whether they fill the frame or are two
        // strangers at the far end of a square.
        let largestFaceArea = assets
            .compactMap { context.signals[$0.stableID]?.faceRects }
            .flatMap { $0 }
            .map { $0.width * $0.height }
            .max() ?? 0
        // Faces in the frame the post OPENS on, which is the photograph the
        // people claim is drawn over. `assets` is already in the delivered
        // order at this point.
        let leadFaceCount = assets.first
            .flatMap { context.signals[$0.stableID]?.faceCount } ?? 0
        let favouriteCount = assets.filter(\.isFavorite).count
        // The most frames inside any three-minute window: the shape of
        // someone taking the picture again because the last one was wrong.
        let sortedInstants = assets.map(\.creationDate).sorted()
        var tightestBurstCount = sortedInstants.isEmpty ? 0 : 1
        var windowStart = 0
        for index in sortedInstants.indices {
            while sortedInstants[index]
                .timeIntervalSince(sortedInstants[windowStart]) > 180 {
                windowStart += 1
            }
            tightestBurstCount = max(tightestBurstCount, index - windowStart + 1)
        }
        // What the player will actually run. Every clip is trimmed to four
        // seconds by `bestVideoTrim`, so the source length is a promise the
        // feed does not keep.
        let playedVideoSeconds = videos
            .map { min(4, max(0, $0.duration)) }
            .reduce(0, +)
        // How seldom the roll has a day like this one. The label the caption
        // would actually speak is the one whose rarity matters — a post full
        // of `structure` is not rare because "structure" is meaningless.
        let subjectDayCount = labels
            .first(where: {
                SpeakableLabels.spoken[SpeakableLabels.readable($0)] != nil
            })
            .flatMap { context.labelDayCounts[$0] }
        // What the vision model wrote about the frame the post OPENS on, if
        // anything. The lead frame and not the best-scoring one: the caption
        // is read over the picture the page shows, and the pilot's own worst
        // case was a zoo post whose describer output came from a frame of a
        // man on a sidewalk further down the mosaic.
        let leadDescription = assets.first
            .flatMap { context.signals[$0.stableID]?.sceneDescription }
        // What this occasion prints about itself. Every frame, not just the
        // lead: the whole admission argument in `RecognizedTextGate` is that a
        // sign photographed twice comes back the same and a misread does not,
        // which is a claim about the POST and unanswerable from one frame.
        let reading = RecognizedTextGate.read(
            frames: assets.map { asset in
                RecognizedTextGate.Frame(
                    lines: context.signals[asset.stableID]?.recognizedText ?? [],
                    sceneDescription: context.signals[asset.stableID]?
                        .sceneDescription,
                    // The same gate the describer stands behind. Text on a
                    // screen is somebody else's text: the measured cases are a
                    // Word document's title bar, a lecture slide, a Telemundo
                    // promo and a FIFA press photograph.
                    mayBeSpokenAbout: SavedContentProvenance.mayDescribe(asset)
                )
            },
            ownerNames: context.ownerNames
        )
        let namedPlace = cluster.features.placeKey
            .flatMap { context.namedPlaces[$0] }
        // WHERE THIS HAPPENED, RELATIVE TO EVERYWHERE ELSE HE GOES.
        //
        // The line above is where the coordinate has always died: a grid-cell
        // string used as a key into a dictionary that is `[:]` on every real
        // device. `namedPlaces` stays exactly as it is — a pin the owner drops
        // is still the best word available — and this asks the OTHER question,
        // the one his own roll can answer without a name. See `PlaceIdentity`.
        let placeFacts = context.placeIdentity.facts(
            for: assets, deviceTimeZone: context.deviceTimeZone
        )
        let anchorDate = earliestAsset?.creationDate ?? context.referenceDate
        let zone = timeFacts.anchorZone
        let parts = ReplayMath.localComponents(
            anchorDate,
            timeZone: zone,
            components: [.month, .day]
        )
        // NAME THE PLACE. The bundled gazetteer answers with the name a
        // person would say — "Wembley Stadium", "Loro Parque" — instead of a
        // label kind or a kilometre count. Up to five evenly-sampled member
        // coordinates vote, so one frame from the drive home cannot rename
        // the day; a venue needs a strict majority of the resolved votes,
        // the locality takes a plurality.
        var resolvedVenue: String?
        var resolvedLocality: String?
        if let resolver = context.placeNames {
            let located = assets.compactMap(\.coordinate)
            if !located.isEmpty {
                let step = max(1, located.count / 5)
                var venueVotes: [String: Int] = [:]
                var venueKinds: [String: PlaceNameResolver.VenueKind] = [:]
                var localityVotes: [String: Int] = [:]
                var votes = 0
                for index in stride(from: 0, to: located.count, by: step) {
                    let place = resolver.resolve(
                        latitude: located[index].latitude,
                        longitude: located[index].longitude
                    )
                    votes += 1
                    if let venue = place?.venueName {
                        venueVotes[venue, default: 0] += 1
                        venueKinds[venue] = place?.venueKind
                    }
                    if let locality = place?.locality {
                        localityVotes[locality, default: 0] += 1
                    }
                }
                func spoken(_ tally: [String: Int], needsMajority: Bool) -> String? {
                    let best = tally.sorted {
                        $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value
                    }.first
                    guard let best else { return nil }
                    if needsMajority, best.value * 2 <= votes { return nil }
                    return best.key
                }
                // A venue is CORROBORATED OR SILENT: being near a stadium
                // while photographing dinner names nothing. The kind's label
                // signature must appear in some frame's own scene labels;
                // kinds with no reliable signature ride on their tight
                // radius alone.
                resolvedVenue = spoken(venueVotes, needsMajority: true)
                if let venue = resolvedVenue,
                   let evidence = venueKinds[venue]?.evidenceLabels {
                    let seen = Set(assets.flatMap { asset in
                        (context.signals[asset.stableID]?.sceneLabels ?? [])
                            .filter { $0.confidence >= 0.3 }
                            .map { $0.label.lowercased() }
                    })
                    let corroborated = seen.contains { label in
                        evidence.contains { term in
                            label == term || label.contains(term)
                                || term.contains(label)
                        }
                    }
                    if !corroborated { resolvedVenue = nil }
                }
                // AND A LANDMARK MUST BE SEEN, NOT MERELY APPROACHED.
                //
                // The clause above asks the classifier, and it can only ask
                // where the kind has a label signature. The kinds that have
                // none — monument, lighthouse, square, viewpoint, castle,
                // pier — were trusted on their radius alone, and a radius is
                // a coincidence with a small number on it. See
                // `VenueKind.isLandmarkClass` for the two lines that bill.
                //
                // Pixel or description evidence, and nothing else will do: a
                // frame whose sentence speaks the name, or whose printed text
                // reads it back.
                //
                // AND SILENCE STANDS THE RULE DOWN, the way it does for every
                // other roll-read wall in the pipeline. A post whose frames
                // have said nothing at all — the first hours of any scan, and
                // the whole of a synthetic roll — is not a post that failed to
                // name its landmark; it is a post nobody has looked at yet,
                // and refusing there would take the name off the OPENING feed
                // and hand it back an hour later. Measured: with this clause
                // the two reference rolls that carry no sentences come out
                // parse-identical, and the defects on the roll that DOES talk
                // still die, because their frames spoke and spoke about
                // something else.
                /// A NAME THAT ENDS IN THE VENUE VOCABULARY IS A LANDMARK'S
                /// NAME, whichever gazetteer layer produced it. The LAST word
                /// and only the last word, so a district, a borough and a
                /// town are untouched.
                func isLandmarkShaped(_ name: String) -> Bool {
                    guard let last = name.lowercased()
                        .components(separatedBy: CharacterSet.alphanumerics.inverted)
                        .last(where: { !$0.isEmpty })
                    else { return false }
                    return RecognizedTextGate.venueWords.contains(last)
                }
                func landmarkIsSeen(_ name: String) -> Bool {
                    let needle = name.lowercased()
                    // Half a name is enough to be seen: "Titanic Memorial
                    // Lighthouse" is spoken by a sentence that says
                    // "the lighthouse" only if the sentence says it, and by
                    // one that says "Titanic Memorial" too. Words of three
                    // letters or more, so "of" and "de" vouch for nothing.
                    let words = needle
                        .components(separatedBy: CharacterSet.alphanumerics.inverted)
                        .filter { $0.count >= 3 }
                    var testimony = 0
                    var seen = false
                    for asset in assets {
                        guard let signal = context.signals[asset.stableID]
                        else { continue }
                        var spoken = signal.sceneDescription?.lowercased() ?? ""
                        for line in signal.recognizedText ?? []
                        where line.confidence >= 0.5 {
                            spoken += " " + line.text.lowercased()
                        }
                        guard !spoken.isEmpty else { continue }
                        testimony += 1
                        if spoken.contains(needle)
                            || (!words.isEmpty && words.allSatisfy(spoken.contains)) {
                            seen = true
                        }
                    }
                    return testimony == 0 || seen
                }
                if let venue = resolvedVenue,
                   !RuleSwitches.isDisabled("gen.landmarkNeedsEvidence"),
                   venueKinds[venue]?.isLandmarkClass == true,
                   !landmarkIsSeen(venue) {
                    resolvedVenue = nil
                }
                // THE SHIRT IS NOT THE SHOP. A brand-named POI near a
                // school day let "Nike — 2020" ship as the venue, and its
                // "corroboration" was the swoosh on the boys' own hoodies
                // (clothing labels vouch a clothing store). The describer
                // settles it: when every member sentence that speaks the
                // venue's name speaks it as garment branding, the name is
                // worn, not visited.
                if let venue = resolvedVenue,
                   !RuleSwitches.isDisabled("gen.venueIsNotTheShirt") {
                    var sentences = assets.compactMap {
                        context.signals[$0.stableID]?.sceneDescription
                    }.filter { $0.lowercased().contains(venue.lowercased()) }
                    // The members may be SILENT — mid-pass, or the swoosh
                    // simply cropped out of the frames the model saw — and a
                    // guard that reads nothing refuses nothing: "Nike —
                    // 2020" shipped over the school outing a second time
                    // through exactly this gap. So when the post's own
                    // frames have no testimony, the whole roll testifies:
                    // a name this owner's sentences speak ONLY as garment
                    // branding is a brand in his life, not a place in it,
                    // whatever POI wears the name nearby. Roll-derived, no
                    // brand list — an owner who genuinely visits the
                    // flagship store has a sentence that says so, and the
                    // name survives.
                    if sentences.isEmpty {
                        let needle = venue.lowercased()
                        sentences = context.signals.values
                            .compactMap(\.sceneDescription)
                            .filter { $0.lowercased().contains(needle) }
                    }
                    if !sentences.isEmpty,
                       sentences.allSatisfy({
                           ForeignWitness.isBranding(venue, in: $0)
                       }) {
                        resolvedVenue = nil
                    }
                }
                // THE NAME MUST BE TRUE OF THE POST, NOT OF ITS GEOTAGS.
                //
                // His 0814 verdict, point 13: *"'September was for Reykjavik'
                // over him holding schnitzel — month/place claims must match
                // member majority."*
                //
                // The sampled vote above has two wrong denominators for the
                // sentence being written. It counts only LOCATED members, and
                // the locality then wins on a plurality of those. A post of
                // ten frames with one geotag was named by that one frame:
                // measured on his evening feed, "went to Tahoma" stood over
                // ten members of which exactly one carried a coordinate, and
                // "mostly Keflavík" over four members with one. Eleven of the
                // seventy-one place headlines in that feed were backed by
                // fewer than half their own members; four by none at all.
                //
                // So the locality is tallied again here over EVERY located
                // member, and the denominator is the post's whole membership:
                // the name ships only when most of the post was actually
                // there. Nothing here is a tuned number — it is the claim's
                // own words asked of the frames underneath it, so it means the
                // same thing on a four-frame afternoon and a 300-frame trip.
                //
                // WHY A SECOND TALLY RATHER THAN A TEST ON THE FIRST. The
                // sampled vote draws five frames to stand for all of them,
                // which is fine for choosing a name and far too noisy to carry
                // a majority: "Sausalito delivered" was true of 4 of its 10
                // members and passed a sample-scaled test 3-of-5, because the
                // stride happened to land on the Sausalito half. An exact
                // tally costs one binary search per located frame — nothing
                // beside the Vision work already done on the same frames — and
                // removes the estimator instead of tuning it. The VENUE keeps
                // the sampled path untouched: it already answers to a strict
                // majority of its votes AND label corroboration, and a named
                // ground is content wherever it stands, while a locality is a
                // claim about where the day WAS.
                //
                // What this does NOT do is require the frames to agree with
                // `PlaceIdentity` — that was tried and measured first, and it
                // silenced twenty of the seventy-one, including "this is what
                // London got" over seven frames all genuinely in London. A
                // city is wider than a place cluster's radius; being one tight
                // place is a different question from being true.
                //
                // The switch restores the OLD SENTENCE, not merely the old
                // verdict: ablated, the locality is chosen from the sampled
                // tally exactly as it was, because the exact tally can pick a
                // different winner from the sample even when nothing is
                // refused. An ablation that leaves a changed name behind is
                // not measuring this rule.
                if RuleSwitches.isDisabled("caption.placeNameNeedsMemberMajority") {
                    resolvedLocality = spoken(localityVotes, needsMajority: false)
                } else {
                    var everyLocalityVote: [String: Int] = [:]
                    for coordinate in located {
                        guard let locality = resolver.resolve(
                            latitude: coordinate.latitude,
                            longitude: coordinate.longitude
                        )?.locality else { continue }
                        everyLocalityVote[locality, default: 0] += 1
                    }
                    resolvedLocality = spoken(
                        everyLocalityVote, needsMajority: false
                    ).flatMap { name -> String? in
                        (everyLocalityVote[name] ?? 0) * 2 >= assets.count
                            ? name
                            : nil
                    }
                }
                // HOME IS NOT A CAPTION. The gazetteer landed and a fifth of
                // his feed became the name of his own town — "went to
                // Reykjanesbær", from a man who lives there. The locality is
                // suppressed when it is the name of the roll's home place
                // (by NAME, not by placeFacts, so a half-home post cannot
                // sneak it back in through the plurality vote). Venues stay:
                // a named stadium is content wherever it stands, and away
                // localities are exactly the "when it matters" the rule
                // wants.
                if let locality = resolvedLocality,
                   let homeIndex = context.placeIdentity.homeIndex,
                   context.placeIdentity.places.indices.contains(homeIndex) {
                    let homePlace = context.placeIdentity.places[homeIndex]
                    let locatedDays = context.placeIdentity.places
                        .reduce(0) { $0 + $1.dayCount }
                    // Home-like, not merely most-visited: `homeIndex` is
                    // most-days-wins, so a six-frame fixture or a
                    // three-week trip crowns a "home" too — and stripping
                    // THAT name would silence localities on exactly the
                    // rolls where they matter most. A month of distinct
                    // days and a quarter of everywhere the roll goes is a
                    // place someone lives.
                    if homePlace.dayCount >= 30,
                       homePlace.dayCount * 4 >= locatedDays,
                       resolver.resolve(
                           latitude: homePlace.centre.latitude,
                           longitude: homePlace.centre.longitude
                       )?.locality == locality {
                        resolvedLocality = nil
                    }
                }
                // …AND ONE POST NAMES ONE LANDMARK.
                //
                // Localities stay as they are — "Reykjavík", "Stanford",
                // "Financial District" are where the day happened, not a
                // claim about what is in the picture, and the measurement
                // that says so is above. But the gazetteer's populated-place
                // layer also carries entries like **Times Square**, and a
                // name whose own last word is the venue vocabulary asserts a
                // landmark whatever layer it came out of. Round 14 shipped
                // the proof: headline "new year's eve in Times Square" over
                // the subhead "Rockefeller Center — December 2018", off a
                // frame whose sentence says *"in front of the Rockefeller
                // Center Christmas tree"*. One post, two landmarks, and the
                // one the reader actually reads is the one nobody witnessed
                // — the frame sits 0.36 km from Rockefeller Center and
                // 0.75 km from Times Square.
                //
                // A CONTRADICTION AND NOT AN ABSENCE, and the difference was
                // measured. Silencing every landmark-shaped locality the
                // frames merely fail to mention moved 80 captions and five
                // posts on `library-bloom` — `placeName` is a ranking input
                // (`captionNamesNothing` → `mutedHero`), so a locality rule
                // is never free. Requiring a witness that names a DIFFERENT
                // landmark keeps the rule to the case it was built from: the
                // frames speak, they speak a landmark, and it is not this
                // one. The witness settles it, exactly as it settles a venue
                // in `gen.venueIsNotTheShirt`.
                if let locality = resolvedLocality,
                   !RuleSwitches.isDisabled("gen.oneLandmarkPerPost"),
                   isLandmarkShaped(locality) {
                    let mine = locality.lowercased()
                    let contradicted = assets.contains { asset in
                        guard let sentence =
                                context.signals[asset.stableID]?.sceneDescription
                        else { return false }
                        return SceneDescriptionReader.properNouns(in: sentence)
                            .contains { name in
                                let other = name.lowercased()
                                return isLandmarkShaped(name)
                                    && !other.contains(mine)
                                    && !mine.contains(other)
                            }
                    }
                    if contradicted { resolvedLocality = nil }
                }
            }
        }
        // THE CLAIM MUST BE TRUE AT THE SCALE OF THE NAME IT SHIPS UNDER.
        // Visit facts are counted per 1.5 km cluster; the subhead prints a
        // locality. When the printed name is the gazetteer's, the counts are
        // re-derived over every cluster wearing that name, so "the only
        // visit, ever" can never ship beside a town the feed visits three
        // times. Pins and OCR-read names keep cluster scale: they are the
        // owner's or the frame's own word for THAT spot.
        var claimFacts = placeFacts
        if let facts = placeFacts,
           namedPlace == nil, reading.placeName == nil,
           let name = resolvedLocality,
           let resolver = context.placeNames,
           !RuleSwitches.isDisabled("caption.claimAtTheNamesScale") {
            claimFacts = context.placeIdentity.nameScaleFacts(
                replacing: facts,
                for: assets,
                named: name,
                localityOf: {
                    resolver.resolve(
                        latitude: $0.latitude, longitude: $0.longitude
                    )?.locality
                },
                deviceTimeZone: context.deviceTimeZone
            )
        }
        return CaptionInputs(
            startDate: anchorDate,
            endDate: latestAsset?.creationDate ?? context.referenceDate,
            // Only the season and trip lenses ever filled `features.season`;
            // every other cluster carried the `.winter` placeholder, and the
            // calendar guard treated it as truth — a wrong "winter" passed in
            // May while the correct season word would have been rejected. The
            // season is a fact about the frames the post ships, so it is
            // derived here, from the same anchor the date facts use.
            season: ReplayMath.season(
                for: anchorDate,
                timeZone: zone,
                latitude: earliestAsset?.coordinate?.latitude
            ).0,
            startTimeZoneIdentifier: timeFacts.startZoneIdentifier,
            endTimeZoneIdentifier: timeFacts.endZoneIdentifier,
            deviceTimeZoneIdentifier: context.deviceTimeZone.identifier,
            // The owner's own pin wins when he set one; otherwise the sign in
            // the picture. `namedPlaces` is `{}` on the measured device, so
            // until now this was `nil` on all 4,978 frames and ten written
            // place templates had never once fired.
            // Owner's pin, then a name read off a frame, then the gazetteer's
            // locality. `placeWasRead` stays an OCR fact — a gazetteer name
            // was not read from the picture and may not claim it was.
            placeName: namedPlace ?? reading.placeName ?? resolvedLocality,
            placeWasRead: namedPlace == nil && reading.placeName != nil,
            ownerNameInFrame: reading.ownerNameInFrame,
            // The real venue name outranks the label kind ("Loro Parque"
            // beats "zoo"); the kind remains the no-gazetteer fallback.
            venueName: resolvedVenue ?? venueName,
            labels: labels,
            assetCount: assets.count,
            anniversaryYears: anniversaryYears,
            peopleCount: peopleCount,
            videoCount: videos.count,
            longestVideoSeconds: videos.map(\.duration).max() ?? 0,
            isAfterDark: timeFacts.isAfterDark,
            weekday: CaptionOccasionFacts.weekday(anchorDate, timeZone: zone),
            holiday: CaptionOccasionFacts.holiday(
                month: parts.month ?? 0, day: parts.day ?? 0
            ),
            sceneDescription: leadDescription,
            // The rest of the post's descriptions, as corroboration for the
            // lead's nouns — see `CaptionInputs.memberDescriptions`.
            memberDescriptions: assets.dropFirst().compactMap {
                context.signals[$0.stableID]?.sceneDescription
            },
            hasFramePastMidnight: timeFacts.hasFramePastMidnight,
            memberLocalYearMonths: timeFacts.memberLocalYearMonths,
            spanSeconds: spanSeconds,
            subjectDayCount: subjectDayCount,
            libraryDayCount: context.libraryDayCount,
            favouriteCount: favouriteCount,
            largestFaceArea: largestFaceArea,
            leadFaceCount: leadFaceCount,
            tightestBurstCount: tightestBurstCount,
            playedVideoSeconds: playedVideoSeconds,
            placeVisitDays: claimFacts?.visitDays,
            placeVisitCount: claimFacts?.visitCount,
            placeVisitOrdinal: claimFacts?.visitOrdinal,
            // Geometry stays cluster-scale: home, distance and far are facts
            // about coordinates, not about the printed word.
            placeIsHome: placeFacts?.isHome ?? false,
            kilometresFromHome: placeFacts?.kilometresFromHome,
            placeIsFar: placeFacts?.isFar ?? false,
            placeFirstVisit: claimFacts?.firstVisit ?? false,
            placeEverReturned: claimFacts?.everReturned ?? false,
            placeHomecomingAfterDays: placeFacts?.homecomingAfterDays
        )
    }

    // `weekdayName` and `holidayName` used to live here as private copies of
    // two tables that also existed in `FeedRanker`. They are now
    // `CaptionOccasionFacts`, in one place, because every pass that re-cuts a
    // post has to re-derive them from the frames it is left holding — see the
    // note on that type.

    private static func mood(
        for cluster: ClusterCandidate,
        selected: [AssetRecord],
        context: PostGenerationContext
    ) -> MusicMoodVector {
        let histogram = cluster.features.localHourHistogram
        let totalHours = max(1, histogram.reduce(0, +))
        let nightCount = [0, 1, 2, 3, 22, 23].reduce(0) {
            $0 + (histogram.indices.contains($1) ? histogram[$1] : 0)
        }
        let night = Double(nightCount) / Double(totalHours)
        let labelSet = Set(
            selected.flatMap {
                context.signals[$0.stableID]?.sceneLabels.prefix(4).map(\.label) ?? []
            }
        )
        let outdoors: Set<String> = [
            "beach", "forest", "garden", "mountain", "nature", "ocean",
            "outdoor", "park", "sky", "snow", "street"
        ]
        let outdoorShare = labelSet.isDisjoint(with: outdoors) ? 0.15 : 1.0
        let energy = ReplayMath.clamp01(
            0.28
                + 0.26 * min(1, cluster.features.pace / 8)
                + 0.20 * cluster.features.videoShare
                + 0.26 * night
        )
        let valence = ReplayMath.clamp01(
            0.42 + 0.24 * cluster.features.peopleDensity + 0.18 * outdoorShare
        )
        // `features.season` is a placeholder on every lens but season and
        // trip; the season is derived from the frames this post ships.
        let anchor = selected.min {
            $0.creationDate == $1.creationDate
                ? $0.stableID < $1.stableID
                : $0.creationDate < $1.creationDate
        }
        let season = anchor.map {
            ReplayMath.season(
                for: $0.creationDate,
                timeZone: ReplayMath.timeZone(
                    for: $0, fallback: context.deviceTimeZone
                ),
                latitude: $0.coordinate?.latitude
            ).0
        } ?? cluster.features.season
        let warmthBase: Double = season == .winter ? 0.32 : 0.62
        return MusicMoodVector(
            energy: energy,
            valence: valence,
            warmth: ReplayMath.clamp01(warmthBase + outdoorShare * 0.18),
            night: ReplayMath.clamp01(night)
        )
    }
}

public enum CropPlanner {
    public static func hint(
        for asset: AssetRecord,
        signal: VisionSignals?,
        frame: FrameKind
    ) -> CropHint {
        CropHint(
            frame: frame,
            preferredRect: preferredRect(
                for: asset,
                faces: signal?.faceRects ?? [],
                frame: frame
            ),
            faceRects: signal?.faceRects ?? []
        )
    }

    public static func resolvedRect(from hint: CropHint) -> NormalizedRect {
        hint.preferredRect ?? .full
    }

    static func cropability(
        asset: AssetRecord,
        signal: VisionSignals?,
        frame: FrameKind
    ) -> Double {
        let sourceAspect = Double(max(1, asset.pixelWidth)) / Double(max(1, asset.pixelHeight))
        let target = targetAspect(frame)
        let ratio = min(sourceAspect, target) / max(sourceAspect, target)
        let canContainFaces = preferredRect(
            for: asset,
            faces: signal?.faceRects ?? [],
            frame: frame
        ) != nil
        return ReplayMath.clamp01(ratio * (canContainFaces ? 1 : 0.72))
    }

    private static func preferredRect(
        for asset: AssetRecord,
        faces: [NormalizedRect],
        frame: FrameKind
    ) -> NormalizedRect? {
        let sourceAspect = Double(max(1, asset.pixelWidth)) / Double(max(1, asset.pixelHeight))
        let target = targetAspect(frame)
        let width: Double
        let height: Double
        if sourceAspect > target {
            width = target / sourceAspect
            height = 1
        } else {
            width = 1
            height = sourceAspect / target
        }
        // Extreme media should be letterboxed by the renderer, represented by
        // `nil`, rather than receiving a destructive crop.
        guard min(width, height) >= 0.34 else { return nil }

        let faceBounds = bounds(of: faces)
        let centerX = faceBounds.map { $0.x + $0.width / 2 } ?? 0.5
        let centerY = faceBounds.map { $0.y + $0.height / 2 } ?? 0.5
        let x = min(1 - width, max(0, centerX - width / 2))
        let y = min(1 - height, max(0, centerY - height / 2))
        let rect = NormalizedRect(x: x, y: y, width: width, height: height)
        guard faces.allSatisfy({ contains(rect, $0, margin: 0.015) }) else {
            return nil
        }
        return rect
    }

    private static func targetAspect(_ frame: FrameKind) -> Double {
        switch frame {
        case .fullBleed9x16: return 9 / 16
        case .card4x5: return 4 / 5
        case .gridCell: return 1
        }
    }

    private static func bounds(of rects: [NormalizedRect]) -> NormalizedRect? {
        guard !rects.isEmpty else { return nil }
        let minimumX = rects.map(\.x).min() ?? 0
        let minimumY = rects.map(\.y).min() ?? 0
        let maximumX = rects.map { $0.x + $0.width }.max() ?? 1
        let maximumY = rects.map { $0.y + $0.height }.max() ?? 1
        return NormalizedRect(
            x: minimumX,
            y: minimumY,
            width: maximumX - minimumX,
            height: maximumY - minimumY
        )
    }

    private static func contains(
        _ outer: NormalizedRect,
        _ inner: NormalizedRect,
        margin: Double
    ) -> Bool {
        inner.x >= outer.x + margin
            && inner.y >= outer.y + margin
            && inner.x + inner.width <= outer.x + outer.width - margin
            && inner.y + inner.height <= outer.y + outer.height - margin
    }
}

/// Resolves the timezone and time-of-day FACTS a post's caption may claim.
///
/// Captions print dates, weekdays and dayparts — every one of them a claim,
/// and every one resolved through a timezone. Offline libraries make that
/// hard in two specific ways this resolver answers:
///
///  * a geotagged frame's recorded identifier can be the ingesting machine's
///    zone, so its own GPS outranks it (`ReplayMath.captionTimeZoneIdentifier`);
///  * most trip frames carry NO zone evidence at all, while a frame minutes
///    away in the same post (or the same afternoon of the library) does. A
///    caption that ignores the witness prints "July 18" over a photo its
///    owner took on Thursday the 17th.
///
/// Night vocabulary gets the same treatment at post level: "after dark" is
/// claimed only when EVERY member's local hour is in the pipeline's own night
/// window (21:00-04:59) and no geotagged member was shot with the sun above
/// the horizon — a montage holding one noon frame is not a night post, and at
/// 64°N in June the clock says 23:00 while the sky says day.
enum CaptionTimeResolver {
    struct Facts {
        var startZoneIdentifier: String?
        var endZoneIdentifier: String?
        var anchorZone: TimeZone
        var isAfterDark: Bool
        var hasFramePastMidnight: Bool
        /// `year * 100 + month` per member, chronological, in each member's
        /// resolved local zone — what lets a caption's month claim be
        /// validated against every member instead of the anchor.
        var memberLocalYearMonths: [Int]
    }

    static func resolve(
        members: [AssetRecord],
        deviceTimeZone: TimeZone,
        neighborZoneIdentifier: (Date) -> String? = { _ in nil }
    ) -> Facts {
        let sorted = members.sorted {
            $0.creationDate == $1.creationDate
                ? $0.stableID < $1.stableID
                : $0.creationDate < $1.creationDate
        }

        func zoneIdentifier(for asset: AssetRecord) -> String? {
            if let own = ReplayMath.captionTimeZoneIdentifier(for: asset) {
                return own
            }
            let witness = members
                .compactMap { other -> (gap: TimeInterval, identifier: String)? in
                    guard other.stableID != asset.stableID,
                          let identifier = ReplayMath.captionTimeZoneIdentifier(for: other)
                    else { return nil }
                    return (
                        abs(other.creationDate.timeIntervalSince(asset.creationDate)),
                        identifier
                    )
                }
                .min { $0.gap == $1.gap ? $0.identifier < $1.identifier : $0.gap < $1.gap }?
                .identifier
            return witness ?? neighborZoneIdentifier(asset.creationDate)
        }

        func zone(for asset: AssetRecord) -> TimeZone {
            zoneIdentifier(for: asset).flatMap(TimeZone.init(identifier:))
                ?? deviceTimeZone
        }

        var everyMemberAfterDark = !members.isEmpty
        var pastMidnight = false
        var sunUp = false
        // Whether the local clock is KNOWN for every member, or guessed.
        //
        // A darkness claim is the one caption fact that is purely a function
        // of the local hour, and the local hour of an asset with no zone of
        // its own, no witness inside the post and no capture nearby is not a
        // fact — it is `deviceTimeZone`, which on the offline harness is UTC
        // and on the phone is wherever the reader is sitting today. Measured
        // on SHIP2: seven posts make a darkness claim, six of them hold at
        // least one zoneless frame, and three are visibly daylight
        // photographs — "after dark, june" over a sunny street in short
        // sleeves, "well past midnight energy" over three people under a tree
        // in afternoon light, "nobody went home early, november" over an
        // overcast hillside with kids on bikes. quality.py scores all three
        // as true because it has no clock of its own to check against.
        //
        // The solar-altitude test below already refuses the claim when the
        // sun is provably up; it needs a coordinate, and these frames have
        // none. Absent evidence in EITHER direction the honest answer is not
        // "night" — it is silence, and something else in the ladder speaks.
        var everyMemberHasZone = !members.isEmpty
        var memberYearMonths: [Int] = []
        memberYearMonths.reserveCapacity(members.count)
        for asset in sorted {
            if zoneIdentifier(for: asset) == nil { everyMemberHasZone = false }
            // A BORROWED ZONE MAY DATE A FRAME, NEVER DARKEN IT. The witness
            // and neighbor fallbacks above exist so a date claim survives a
            // zoneless frame; a darkness claim asks more — that the frame's
            // creationDate is a CAPTURE instant. A received photo's is not:
            // it says when the file arrived. "after dark, june" shipped over
            // a sunlit street because a 1290x1720 WhatsApp photo, stamped
            // 23:02 UTC on arrival, borrowed the trip's Atlantic/Canary zone
            // from the owner's own captures and became "00:02, night". The
            // clock is its own when the frame carries a zone, when the
            // metadata probe confirmed a camera, or when nothing was probed
            // and the frame is capture-sized — messenger transcodes top out
            // well under real captures, and a video keeps its clock either
            // way.
            let clockProvenance = asset.provenance
            let ownClock = ReplayMath.captionTimeZoneIdentifier(for: asset) != nil
                || clockProvenance.headerAttested
                || (!clockProvenance.headerWasRead
                    && (asset.mediaType == .video
                        || max(asset.pixelWidth, asset.pixelHeight) >= 2400))
            if !ownClock { everyMemberHasZone = false }
            let parts = ReplayMath.localComponents(
                asset.creationDate,
                timeZone: zone(for: asset),
                components: [.hour, .year, .month]
            )
            let hour = parts.hour ?? 12
            memberYearMonths.append((parts.year ?? 0) * 100 + (parts.month ?? 0))
            if !(hour >= 21 || hour < 5) { everyMemberAfterDark = false }
            if hour < 5 { pastMidnight = true }
            if let coordinate = asset.coordinate,
               ReplayGeography.isValid(coordinate),
               ReplayMath.solarAltitudeDegrees(
                   latitude: coordinate.latitude,
                   longitude: coordinate.longitude,
                   utc: asset.creationDate
               ) > 0 {
                sunUp = true
            }
        }
        let isAfterDark = everyMemberAfterDark && !sunUp && everyMemberHasZone

        return Facts(
            startZoneIdentifier: sorted.first.flatMap(zoneIdentifier(for:)),
            endZoneIdentifier: sorted.last.flatMap(zoneIdentifier(for:)),
            anchorZone: sorted.first.map(zone(for:)) ?? deviceTimeZone,
            isAfterDark: isAfterDark,
            hasFramePastMidnight: isAfterDark && pastMidnight,
            memberLocalYearMonths: memberYearMonths
        )
    }
}
