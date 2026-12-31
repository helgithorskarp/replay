import Foundation

/// Why a cluster did not tell the story its size suggests it could. Generation
/// refuses candidates in many places (quality floors, pool spread, retake
/// detection, target sizing), and from outside they all look like a rich day that
/// ships one frame; this makes the refusal say its name. Off unless a tool sets
/// `clusterID`.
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
    public var configuration: TuningConfiguration
    public var baseSeed: UInt64
    public var heroAestheticThreshold: Double
    public var libraryQualityFloor: Double
    /// The capture events the library segments into.
    public var events: [CaptureEvent] {
        didSet {
            eventIndex = EventIndex(events)
            breakBars = PostCandidateGenerator.libraryBreakBars(
                events: events, assets: assets, assetsByID: assetsByID
            )
        }
    }
    private(set) var eventIndex: EventIndex
    /// This library's own idea of a real break, read once, since every pool that
    /// might be cut into chapters asks for it.
    private(set) var breakBars: (pause: Double, move: Double)
    /// How many assets across the library carry each scene label (confidence at least
    /// 0.3). Caption-label selection ranks by distinctiveness: a label on every
    /// gathering says nothing. Computed once, since per candidate it would be
    /// quadratic.
    public var labelDocumentCounts: [String: Int]
    /// The size of the population `labelDocumentCounts` was counted over (the
    /// calibration sample when one is pinned, otherwise the whole asset list), so
    /// label rarity stays on one scale.
    public var labelPopulationTotal: Int
    /// The same counts in days rather than assets, with the library's total number of
    /// days. Asset counts suit picking a distinctive word, but a caption that says
    /// something happened once has to count occasions: forty frames of one aurora
    /// make it look ordinary by frame share.
    public var labelDayCounts: [String: Int]
    public var libraryDayCount: Int
    /// The 90th percentile of the library's long edges, read only by
    /// `lonePostLongSideBar` and anchored on the pinned calibration so that a
    /// streamed pass does not move it. A high percentile rather than the median,
    /// because dedupe collapses bursts, often the camera's full-size frames, and
    /// drags the surviving median down.
    public var largeLongSide: Int
    /// Per-asset scores from the worthiness head (empty when no head is
    /// configured). Read through `frameWorth(_:)`.
    public var worthinessByID: [String: Double]
    /// How good the pictures of this library look, sorted: what a view is held against
    /// (`worth(of:signal:head:looks:)`).
    let looks: [Double]
    /// Capture instants that carry a zone (from GPS first, else the recorded
    /// identifier), sorted by time. A caption borrows the nearest witness for a frame
    /// with no zone evidence of its own, so that a frame without GPS taken during a
    /// trip is not dated in the device's zone. Captions only; clustering and day
    /// bucketing never read this.
    public var captionZoneTimeline: [(date: Date, identifier: String)]
    /// Every zone of that timeline once, and whether the library's owner keeps Christmas.
    /// Read once, for the captions of all posts.
    let knownZones: [TimeZone]
    let keepsChristmas: Bool
    /// The afternoons on which old prints were scanned.
    let savingSessions: [SavingSession]
    /// The pictures that came in them.
    let prints: Set<String>
    /// The interest floor, computed once per context: the frames allowed to be the
    /// whole page. A full-bleed card claims the picture is worth the whole screen.
    /// Dull frames from the user's own camera must not be judged junk by what they
    /// show, so the bar is on anchoring a page, where refusing costs a demotion
    /// rather than a deletion. A frame qualifies if it is
    ///
    ///  * not unsure (convicted by the probe with provenance agreeing enough to
    ///    doubt it), and
    ///  * has a face of any size, or names something to look at rather than an object
    ///    on a surface (see `namesSomethingToLookAt`).
    ///
    /// The interest head answers when it is sure of the picture; see
    /// `FeedRanker.standsAlone`.
    public var pageAnchorEligible: Set<String>
    /// Frames the learned probe convicted with no provenance evidence behind it,
    /// recomputed with the same pure function the junk wall used. They are eligible
    /// for every post, but are the last a post takes and never open one.
    public var unsureAssetIDs: Set<String>
    /// Survivors of a download-shaped session; see
    /// `DedupeResult.downloadSessionAssetIDs`. The probe vouched their pixels, but
    /// the session says the files arrived rather than were taken. One rule here: they
    /// are never a lone card (see `finishCandidate`).
    public var downloadSessionAssetIDs: Set<String>
    /// The copy relation's two bars, measured on this library: how long this
    /// photographer stays on one picture, and how far apart two frames of one scene
    /// sit in embedding space. See `AssetCopies.Bars`. Computed once, because
    /// selection asks inside per-variant loops.
    public var copyBars: AssetCopies.Bars
    /// The library's places, clustered once; see `PlaceIdentity`. It lets a caption
    /// say where a post happened without a geocoder or a name. It is a parameter
    /// because `M2Refresh` builds a context over one cluster's assets, which on its
    /// own would elect a trip as home.
    public var placeIdentity: PlaceIdentity
    /// Names for places, when the host loaded a gazetteer; `nil` is fully functional
    /// and the caption is the date. Passed in for the same reason as `placeIdentity`.
    public var placeNamer: PlaceNamer?
    let assetsByID: [String: AssetRecord]
    /// Which posts are about a hard day, for their song.
    let hardDays: HardDays
    /// The face bar, computed once because `isLiveFrame` reads it per asset inside
    /// per-variant loops and it is a percentile over every face in the library. Read
    /// it through `faceAreaBar(context:)`, which honours `gen.subSceneGates`.
    /// Anchored on the pinned calibration, so it does not drift as indexing
    /// progresses.
    public var discoveredFaceAreaBar: Double
    /// The median length of the videos in the anchor population, or `nil` when there
    /// are too few. A still has no duration, and a clip's length is what tells a
    /// moment from a fragment without asking the aesthetics model, which scores one
    /// sampled frame. Read by `clipStandsAlone`; `nil` keeps that arm silent.
    public var clipMomentBar: Double?
    /// "Is this the same shot", asked by the draw and by every page cap.
    public var sameShot: SameShot.Context

    public init(
        assets: [AssetRecord],
        signals: [String: VisionSignals],
        referenceDate: Date = Date(),
        deviceTimeZone: TimeZone = .current,
        namedPlaces: [String: String] = [:],
        configuration: TuningConfiguration = .default,
        baseSeed: UInt64 = 0,
        events: [CaptureEvent] = [],
        calibration: CalibrationPopulation? = nil,
        placeIdentity: PlaceIdentity? = nil,
        withRepeats: [AssetRecord]? = nil,
        savingSessions: [SavingSession]? = nil,
        downloadSessionAssetIDs: Set<String> = [],
        placeNamer: PlaceNamer? = nil,
        sameShot: SameShot.Context? = nil
    ) {
        self.sameShot = sameShot ?? SameShot.Context(
            assets: Dictionary(
                assets.map { ($0.stableID, $0) }, uniquingKeysWith: { first, _ in first }
            ),
            signals: signals,
            configuration: configuration
        )
        self.placeNamer = placeNamer
        self.downloadSessionAssetIDs = downloadSessionAssetIDs
        self.assets = assets
        self.assetsByID = Dictionary(uniqueKeysWithValues: assets.map { ($0.stableID, $0) })
        self.signals = signals
        hardDays = HardDays(assets: assetsByID, signals: signals)
        self.referenceDate = referenceDate
        self.deviceTimeZone = deviceTimeZone
        self.namedPlaces = namedPlaces
        self.configuration = configuration
        self.baseSeed = baseSeed
        self.events = events
        eventIndex = EventIndex(events)
        breakBars = PostCandidateGenerator.libraryBreakBars(
            events: events, assets: assets, assetsByID: assetsByID
        )
        // Library-wide percentiles and label rarity read the pinned calibration when one
        // is set. Over the currently scored subset they would drift as indexing
        // progresses and judge one cluster differently between streamed passes (see
        // `CalibrationPopulation`).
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
        // The face bar at the library's own scale (see `faceAreaBar(context:)`). Below
        // twenty faces the fixed bar stands.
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
        // The library's typical clip length. Below twenty clips, as for the face bar,
        // the arm that reads it does not run.
        let clipDurations = anchorAssets
            .filter { $0.mediaType == .video }
            .map(\.duration)
        self.clipMomentBar = clipDurations.count >= 20
            ? ReplayMath.percentile(clipDurations, 0.5)
            : nil
        // One pass for the day view, bucketed in the asset's own zone with the device's
        // as fallback, as day clustering does, so captions count the days the feed
        // groups by.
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
        // Places are built over the whole asset list, not the calibration slice: which
        // place is home must not depend on the subset scored so far.
        let roll = placeIdentity ?? PlaceIdentity.build(
            assets: assets, deviceTimeZone: deviceTimeZone
        )
        self.placeIdentity = roll
        // Worthiness once per context, never per candidate: the head is a 779-d logistic
        // and the quality sites are called inside per-variant loops.
        self.captionZoneTimeline = assets
            .compactMap { asset in
                ReplayMath.captionTimeZoneIdentifier(for: asset)
                    .map { (date: asset.creationDate, identifier: $0) }
            }
            .sorted { $0.date < $1.date }
        knownZones = Set(captionZoneTimeline.map(\.identifier)).sorted()
            .compactMap(TimeZone.init(identifier:))
        keepsChristmas = CaptionOccasionFacts.keepsChristmas(
            withRepeats ?? assets, signals: signals, deviceTimeZone: deviceTimeZone
        )
        self.savingSessions = savingSessions ?? SavingSession.all(in: withRepeats ?? assets)
        prints = SavingSession.prints(of: self.savingSessions, among: assets)
        if let head = configuration.worthinessProbe {
            let looks = RuleSwitches.isDisabled("interest.scenery")
                ? [] : assets.compactMap { signals[$0.stableID]?.aestheticScore }.sorted()
            var scores: [String: Double] = [:]
            scores.reserveCapacity(assets.count)
            for asset in assets {
                scores[asset.stableID] = signals[asset.stableID].flatMap {
                    Self.worth(of: asset, signal: $0, head: head, looks: looks)
                }
            }
            self.worthinessByID = scores
            self.looks = looks
        } else {
            self.worthinessByID = [:]
            self.looks = []
        }
        // One pass at context build: the interest floor is asked inside per-variant
        // loops and its junk arm is a 779-d dot product.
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
                asset: asset, signal: signal, configuration: configuration,
                worth: worthinessByID[asset.stableID]
            )
            if verdict.unsure { unsure.insert(asset.stableID) }
            if floorOff || verdict.eligible { eligible.insert(asset.stableID) }
        }
        self.pageAnchorEligible = eligible
        self.unsureAssetIDs = RuleSwitches.isDisabled("assembly.unsureLastResort")
            ? []
            : unsure
        // Measured over the anchor population, so a streamed pass does not move the bar.
        self.copyBars = RuleSwitches.isDisabled("dedupe.fileCopies")
            ? AssetCopies.Bars(window: 0, look: 0)
            : AssetCopies.measure(assets: anchorAssets, signals: anchorSignals)
    }

    /// What the head thinks of one picture, nil when it cannot say.
    ///
    /// It undersells one kind: nobody in it and among the best looking in the library,
    /// such as a mountain lake, because it learns to want people. Behind
    /// `interest.scenery`, without which `looks` is empty.
    static func worth(
        of asset: AssetRecord, signal: VisionSignals, head: JunkProbe, looks: [Double]
    ) -> Double? {
        guard let p = head.probability(
            embedding: signal.featureVector,
            scalars: JunkProbe.assetScalars(asset: asset, signal: signal)
        ) else { return nil }
        guard asset.mediaType != .video, signal.faceRects.isEmpty, !looks.isEmpty
        else { return p }
        let rank = ReplayMath.shareBelow(signal.aestheticScore, in: looks)
        guard rank > 0.85 else { return p }
        let sure = min(max(p, 1e-6), 1 - 1e-6)
        let raised = log(sure / (1 - sure)) + 0.75 * (rank - 0.85) / 0.15
        return 1 / (1 + exp(-raised))
    }

    /// The nearest zone witness in capture time, or `nil` when none is within the
    /// window of a day. The closest witness always wins, so a home frame with
    /// geotagged home frames nearby never borrows a trip's zone.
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

    /// The frame's post worthiness under the learned head, falling back to the
    /// aesthetic score when the head is absent or cannot score it. Callers treat this
    /// as the quality signal.
    public func frameWorth(_ assetID: String) -> Double {
        if let score = worthinessByID[assetID] { return score }
        return signals[assetID]?.aestheticScore ?? 0.5
    }

    /// Fewest long-edge pixels a frame needs for a full-bleed card of its own; `0`
    /// when the rule is disabled.
    ///
    /// A phone screen wants `lonePostMinimumLongSide`; whether the library holds
    /// pictures that big is `lonePostLongSideLibraryFraction * largeLongSide`. Taking
    /// the smaller lets the library relax the screen's bar and never tighten it, so a
    /// library of small photographs keeps its hero posts while one with full-size
    /// photographs still refuses the thumbnails among them. What is smaller than
    /// `hardMinimumLongSide` and got this far is as large as the pictures of its time
    /// (`MetadataPrefilter.run`), so only `narrowestPage` stands under the relative arm.
    public var lonePostLongSideBar: Int {
        let absolute = configuration.lonePostMinimumLongSide
        guard absolute > 0 else { return 0 }
        let fraction = configuration.lonePostLongSideLibraryFraction
        guard fraction > 0, largeLongSide > 0 else { return absolute }
        let relative = Int((Double(largeLongSide) * fraction).rounded())
        let least = RuleSwitches.isDisabled("wall.sizeIsOfItsTime")
            ? configuration.hardMinimumLongSide
            : min(configuration.hardMinimumLongSide, MetadataPrefilter.narrowestPage)
        return max(least, min(absolute, relative))
    }
}

public enum PostCandidateGenerator {

    /// Utility junk: a plate of food with nobody near it can score high on aesthetics
    /// without being flagged as utility. It is found from what the frame is, with no
    /// new vocabulary:
    ///
    /// 1. Life spares it. One face at the library's face bar makes it a memory.
    /// 2. A favourite is spared; the user's mark outranks every detector.
    /// 3. The frame's top labels decide, not only the first, since several can tie:
    ///    labels in descending confidence until half the total confidence is covered.
    /// 4. The curated classes convict: `EventWorthiness.utilitySubjects`,
    ///    `.domesticSubjects` and `isDocumentationScene(strict:)`.
    ///
    /// This is not a junk wall. It runs only where a frame gets into the feed because
    /// nothing else claimed it: bag admission, the stray-hero rescue and the day-pool
    /// join. A plate inside a dinner party still ships; a plate that is the whole
    /// post does not. `JunkProbe` runs ahead of these sites and stays primary; this
    /// covers the class its features cannot see. Ablate with `wall.utilityJunkClass`.
    static func isUtilityJunk(
        _ asset: AssetRecord,
        context: PostGenerationContext
    ) -> Bool {
        guard !RuleSwitches.isDisabled("wall.utilityJunkClass") else { return false }
        guard !asset.isFavorite else { return false }
        guard let signal = context.signals[asset.stableID] else { return false }
        let bar = faceAreaBar(context: context)
        guard !signal.hasSomebody(filling: bar)
        else { return false }
        if EventWorthiness.isDocumentationScene(signal, strict: true) { return true }
        return EventWorthiness.topLabelMassIsUtility(signal)
    }

    /// Does a group have anyone in it, at the library's own face bar
    /// (`faceAreaBar`)?
    static func carriesLife(
        _ assets: [AssetRecord],
        context: PostGenerationContext
    ) -> Bool {
        let bar = faceAreaBar(context: context)
        return assets.contains { asset in
            guard let signal = context.signals[asset.stableID] else { return false }
            return signal.hasSomebody(filling: bar)
        }
    }

    /// The stray-hero bar. A hero minted because the story gates refused the leftover
    /// group must not be utility junk. Ablate with `gen.scrapsNeverLead`.
    static func strayHeroEarnsIt(
        _ assets: [AssetRecord],
        context: PostGenerationContext
    ) -> Bool {
        guard !RuleSwitches.isDisabled("gen.scrapsNeverLead") else { return true }
        return assets.contains { !isUtilityJunk($0, context: context) }
    }

    /// The local calendar day a frame belongs to, in the library's own zones. Old prints
    /// have one apart from what else the day of their scanning holds.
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
        ) + (context.prints.contains(asset.stableID) ? SavingSession.mark : "")
    }

    /// Would this frame be admitted to a story? The pool's admission is the same as
    /// the leftover sweep's, so a frame cannot enter a telling through the pool that
    /// the sweep would refuse a bag. A missing signal fails closed, a missing probe
    /// fails open (the no-probe degradation), and utility junk never rides a story.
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

    /// The day pools its frames.
    ///
    /// A day's loose frames, claimed by no cluster, join the draw pool of the telling
    /// that day already has, before the draw. The telling takes the best of the whole
    /// day, and what it leaves stays in the library rather than coming back as a
    /// second post about the same day.
    ///
    /// The host is the telling nearest on the clock, ties going to the earlier
    /// cluster id. A frame claimed by any cohesive cluster, told or deferred
    /// (`claimedElsewhere`), is not loose. Admission is `poolAdmits`, so this widens
    /// what a telling may draw and never what the walls allow. Ablate with
    /// `gen.dayPoolsItsFrames`.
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
        // The hosts by day: each cluster holding a frame of that day, with the times it
        // holds, so finding the nearest host is one pass over sorted numbers.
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

    /// Which days already have a story telling among the candidates so far; the bag
    /// ban and the bag bar both turn on it. A telling is a story shape, never a lone
    /// hero, from a cluster that is not itself an aggregate, or one bag of a day
    /// could silence another.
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

    /// The footnotes bar. A bag has the weakest claim in the pipeline: nobody grouped
    /// it and no lens found it. Returns the frames a bag may be built from, or none
    /// when it may not ship:
    ///
    ///  * no frame is utility junk, since nothing else in a bag makes it texture;
    ///  * at least one frame carries life;
    ///  * three frames survive, the floor of every story shape;
    ///  * no bag is one of the biggest posts in the feed (`bagDrawCeiling`).
    ///
    /// Whether the day already has a telling is checked by the caller, being a fact
    /// about the feed. Ablate with `gen.dayPoolsItsFrames`.
    ///
    /// A day's footnotes are a post about a day the feed is otherwise silent on and
    /// get the full bar. A rollup (a month of strays, a quarter of residue) keeps its
    /// own floors and pays only the junk bar: holding it to the day bar loses whole
    /// days of single strays.
    enum BagSite { case day, rollup }

    static func bagAdmits(
        _ ordered: [AssetRecord],
        site: BagSite = .day,
        context: PostGenerationContext
    ) -> [AssetRecord] {
        guard !RuleSwitches.isDisabled("gen.dayPoolsItsFrames") else { return ordered }
        // A bag is made of the loose ends of the user's own life. A picture someone else
        // took and sent is not one, and with faces in it would satisfy any life clause.
        // It keeps every other road into the feed; it only stops being bag material.
        // `headerProvenAbsent` is an answer rather than a guess, a Live Photo or a
        // camera header rebuts it, and a favourite overrules the question. Ablate with
        // `gen.bagsAreYourOwnFilm`.
        let ordered = RuleSwitches.isDisabled("gen.bagsAreYourOwnFilm")
            ? ordered
            : ordered.filter { asset in
                asset.isFavorite
                    || asset.provenance.attestsCapture
                    || !asset.asFound.provenance.headerProvenAbsent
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
        // The draw ceiling applies to the day bag only. Rollups are grids of strays by
        // construction, and capping them would cost a sparse library many posts.
        guard site == .day, kept.count > bagDrawCeiling else { return kept }
        let best = Set(
            kept.sorted(by: qualityOrder(context: context))
                .prefix(bagDrawCeiling)
                .map(\.stableID)
        )
        return kept.filter { best.contains($0.stableID) }
    }

    /// May this photograph, which no story claims, have a post of its own? The bar is
    /// the interest head's, a little above what a whole post must clear
    /// (`FeedRanker.editPosts`), because a one-picture card has nothing else to
    /// offer. A clip does not qualify: it has to hold the reader by itself.
    static func strayIsAPost(
        _ asset: AssetRecord, context: PostGenerationContext
    ) -> Bool {
        guard !RuleSwitches.isDisabled("gen.strayPosts"),
              asset.mediaType != .video,
              let worth = context.worthinessByID[asset.stableID]
        else { return false }
        return worth >= FeedRanker.loneLeftoverBar
    }

    /// Under `REPLAY_TRACE_FOOTNOTES`, names which clause of the bag bar refused.
    private static func bagBarTrace(_ arm: String, _ before: Int, _ after: Int) {
        guard ProcessInfo.processInfo.environment["REPLAY_TRACE_FOOTNOTES"] != nil
        else { return }
        print("FOOTNOTE bagBar: REFUSED-\(arm) frames=\(before) afterUtility=\(after)")
    }

    /// No bag is one of the biggest posts in the feed: twice the story floor is
    /// enough to scroll and far short of a large story.
    static var bagDrawCeiling: Int { 2 * storyPairFloor }

    /// Is this cluster id one of the aggregate builders', a bag of unrelated moments
    /// rather than the telling of an occasion?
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
        // A day inside a trip is the trip's day. Day and outing clusters whose material
        // a trip carries would only retell the same frames under a second name, and the
        // trip tells those days as sibling chapters. Only days the trip can tell are
        // absorbed: chapters draw from worthy events, so absorption requires the trip's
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
    /// Cohesion gates differ by archetype: dumps stay loose while montages and trip
    /// recaps reject noisy pools.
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

    /// Refresh can request only the rendered archetype, which avoids unrelated
    /// selection work on a large cluster.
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

    /// Drops single-frame heroes whose occasion already has a real story. Only one
    /// post may use an asset, and a hero is the day's best frame by construction, so
    /// it would take the frame the story was built around. An occasion with no
    /// multi-frame candidate keeps its hero.
    public static func suppressRedundantHeroes(
        _ candidates: [PostCandidate],
        configuration: TuningConfiguration
    ) -> [PostCandidate] {
        // Delivery, not claim: a leftover's hero is redundant when the moment it was
        // shot at already has a story, whether or not the bag carrying it claims that
        // moment (every bag claims `nil`). See `deliveredEventIDs`.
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
            // A chapter that came down to one picture is the telling of its stretch; the
            // story of the next stretch does not hold it.
            if candidate.provenanceParts.isChapterTelling { return true }
            let events = candidate.deliveredEventIDs
            guard !events.isEmpty else { return true }
            return !events.allSatisfy { storyEvents.contains($0) }
        }
    }

    /// A cluster tells as chapters or as a whole, never both. Re-request paths (a
    /// shrunken story asking for an archetype, refresh variants) mint plain tellings
    /// of the same cluster past the chapter branch's refusal, so this runs over the
    /// whole candidate set. Heroes keep their taster lane.
    public static func suppressChapterShadows(
        _ candidates: [PostCandidate],
        configuration: TuningConfiguration
    ) -> [PostCandidate] {
        guard !RuleSwitches.isDisabled("gen.chaptersOwnTheirCluster")
        else { return candidates }
        var chapteredParents: Set<String> = []
        var overflowedParents: Set<String> = []
        for candidate in candidates {
            // The parsed id (see `CandidateProvenance`): a candidate with no chapter mark
            // has no parent to shadow.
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

    /// Which of a library's learned moments still hold a frame nobody has looked at.
    ///
    /// The moment is the unit the scoring plan spends its budget in
    /// (`VisionPromisePrioritizer.learnedMomentGap`), so "this moment is not
    /// finished" means the same to what is scored next and to what may be published.
    /// Both callers pass the dedupe survivors, since a frame the walls condemned can
    /// join nothing, and the gap is learned over that population. Indices run oldest
    /// first, the release order.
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

        /// True when this asset's moment still has an unjudged frame. An asset the
        /// judgement never saw is not awaiting anything.
        public func isAwaiting(_ assetID: String) -> Bool {
            guard let index = momentIndexByAssetID[assetID] else { return false }
            return awaitingIndices.contains(index)
        }

        public var isEmpty: Bool { awaitingIndices.isEmpty }
    }

    /// Groups a library into learned moments and names the unfinished ones. On a
    /// settled library `awaitingIndices` is empty and every caller short-circuits.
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

    /// A single frame out of a moment whose siblings are merely unscored is not a
    /// post yet, so it waits.
    ///
    /// The lone-card arm already waits (`gen.loneCardAwaitsVision`), but the hero and
    /// leftover arms mint one-frame candidates from a pool, and a one-asset cluster
    /// passes the readiness wall trivially. Once a single has been read it may not
    /// move, and the grouped telling that arrives later would be refused as already
    /// told, so the single must not ship in the first place.
    ///
    /// Held, not deleted: on a later pass the siblings carry signals and the material
    /// is offered as the story it is.
    ///
    /// So that the feed is not left empty, if the assembly would fall under
    /// `streamingRevealMinimumPosts` candidates, the strongest held candidates are
    /// released, oldest moment first and one per moment before any moment gets a
    /// second. Candidates are not posts, so the feed may still wait longer; a
    /// premature single is worse than a shorter feed.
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
            // Single-frame paths only. A multi-frame candidate is already governed by the
            // streaming readiness fraction over its cluster; asking again over the moment
            // would hold most of a mid-pass feed for one unscored frame.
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
        // Oldest moment first, strongest within a moment, one per moment per round.
        // Deterministic to the last tie-break, so two runs release the same cards.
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
        // Generation order affects later tie-breaks, so a released candidate goes back
        // to its place, not to the end.
        let releasedIDs = Set(released.map(\.id))
        let keptIDs = Set(kept.map(\.id))
        return candidates.filter { releasedIDs.contains($0.id) || keptIDs.contains($0.id) }
    }

    /// Days that produced material but no candidate get one built for them. Lenses
    /// look for shapes (an outing needs six frames, a day four), and a real afternoon
    /// with three photographs matches none of them. If the day held something worth
    /// seeing, something is offered and the ranker decides.
    ///
    /// `deferredAssetIDs` are the frames of cohesive clusters that the generation
    /// compute ceiling held back this pass
    /// (`ReplayPipeline.deferredGenerationAssetIDs`). Their days are waiting, not
    /// uncovered: a lone stand-in would be recorded in the telling history, and the
    /// real cluster would then sort told-last. While `visionScoringComplete` is
    /// false, a day with unjudged frames is waiting for the same reason.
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
            ) + (context.prints.contains(asset.stableID) ? SavingSession.mark : "")
        }
        let assetsByID = Dictionary(
            uniqueKeysWithValues: context.assets.map { ($0.stableID, $0) }
        )
        // A day represented only by a single frame is not covered: coverage means a
        // story exists. Only occasion-scale candidates cover a day, so a season recap
        // borrowing one frame from a quiet afternoon does not count.
        let occasionLenses: Set<LensType> = [.day, .outing, .burstStory, .trip]
        var coveredDays: Set<String> = []
        for candidate in candidates
        where candidate.orderedAssetIDs.count >= 2
            && occasionLenses.contains(candidate.lens) {
            for id in candidate.orderedAssetIDs {
                if let asset = assetsByID[id] { coveredDays.insert(dayKey(asset)) }
            }
        }
        // The days a held-back cluster is waiting for. Derived here because `dayKey`
        // (per-asset capture zone, not the device zone) is this pass's only definition
        // of a day.
        var deferredDays: Set<String> = []
        for id in deferredAssetIDs {
            if let asset = assetsByID[id] { deferredDays.insert(dayKey(asset)) }
        }
        // A day the pass has not finished looking at is waiting, not quiet, like a
        // compute-deferred day. Empty on a settled library.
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
            // Something has to have been happening through most of the day: at least two
            // live frames, a clear majority, and no utility-heavy day.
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
            // The share is of judged frames, not of all frames. Only frames with a signal
            // can count as alive or utility, so mid-pass the whole day as denominator would
            // fail busy days. On a finished library the two are the same.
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
            // A faceless day gets no fill here: a lone well-exposed wall scores like a lone
            // well-exposed fjord. Scenic moments come back through the hero lens, where the
            // event's worthiness is the evidence. The fill path builds its own cluster, so
            // it applies the same screen and notice filters the lenses would.
            let presentable = dayAssets.filter { asset in
                guard let signal = context.signals[asset.stableID] else { return false }
                if signal.isUtility { return false }
                if CoreDedupePolicy.isPhotographedScreen(signal) { return false }
                if (signal.textRegionCoverage ?? 0) >= 0.12 { return false }
                return isLiveFrame(asset, context: context)
                    || signal.aestheticScore >= context.libraryQualityFloor
            }
            // A quiet day with one kept frame. Exposure statistics cannot judge taste, but
            // with the probe in the walls the frame has been vouched for on its pixels. A
            // deferred day is skipped here: the multi-frame arm below is a grouped post
            // either way, while this arm would turn a waiting occasion into a standalone
            // card.
            if !peopledDay, !deferredDays.contains(key),
               !isOneThingTakenAgain(dayAssets, context: context),
               let probe = context.configuration.junkProbe,
               let lone = presentable
                   .filter({ asset in
                       // The same strong vouch as for footnote singles: a lone hero from a quiet day
                       // must be a frame the probe is nearly certain about.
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

    /// Things a person photographs again and again, most specific first. A short
    /// allowlist on purpose: the frequent labels of a library are surfaces
    /// (`material`, `textile`, `structure`), which name what fills the frame rather
    /// than what the photograph is of.
    private static let recurringSubjectLabels = ["dessert", "food", "flower"]

    /// Collect a recurring subject's scattered single frames into one post. Each may
    /// be a distinct memory, but dozens of one-frame posts of one pet make a
    /// repetitive feed. The embedding cannot find them, since it describes a picture
    /// rather than a subject, so the scene labels are the signal.
    ///
    /// Grouped by subject and year. The singles stay on the ballot: if the collection
    /// wins, the per-feed asset limit spends them; if it loses, nothing is lost.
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
        // Only frames the feed has nothing better to do with: an asset that also appears
        // in a story belongs to that story.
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
            let present = signal.sceneLabels
                .filter { $0.confidence > 0.15 }
                .sorted { $0.confidence > $1.confidence }
                .map(\.label)
            return present.lazy.compactMap(SceneWords.companion).first
                ?? recurringSubjectLabels.first(where: present.contains)
        }
        /// The era a frame belongs to: a year at the default setting, a parameter so that
        /// the length can be measured. Shorter eras strand frames, since a catalogue
        /// needs three distinct days. The number of catalogues is governed by
        /// `subjectCatalogueBudget` in ranking, which folds rather than drops.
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

        // A catalogue suits a pet, not a person. A grid asserts "these are all the same
        // thing", which a label can support about a dog but not about a person, so a
        // subject whose frames are largely peopled gets no catalogue.
        var byEra: [String: [Int: [AssetRecord]]] = [:]
        var peopledFrames: [String: Int] = [:]
        var subjectFrames: [String: Int] = [:]
        for id in soloOnly {
            guard let asset = assetsByID[id], let subject = subject(id) else { continue }
            // A grid tile shows a clip's poster and does not play it, so catalogues are
            // stills only.
            // A picture let off its missing header stands by itself or in its own
            // day (`LostHeaders`): here it would push out one the camera signed.
            // So does an old print, whose year nobody knows.
            guard asset.mediaType != .video, asset.asFound == asset,
                  !context.prints.contains(id) else { continue }
            subjectFrames[subject, default: 0] += 1
            if let signal = context.signals[id],
               signal.hasSomebody(filling: 0.01) {
                peopledFrames[subject, default: 0] += 1
            }
            byEra[subject, default: [:]][eraIndex(asset), default: []].append(asset)
        }
        let mergeFloor = max(2, minimumFrames + 1)
        var groups: [String: [AssetRecord]] = [:]
        for (subject, eras) in byEra {
            // The one-third bar the faceless-documentation gate and the recurring-subject
            // budget use.
            if (peopledFrames[subject] ?? 0) * 3 > (subjectFrames[subject] ?? 0) {
                continue
            }
            var merged = eras
            // An era too thin to be a page joins its nearest neighbour rather than shipping
            // as a stub.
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
            // A subject photographed repeatedly on one day is a burst, which the burst rules
            // own. A collection has to span days.
            guard Set(members.map(dayKey)).count >= 3 else { continue }
            let ordered = members.sorted {
                $0.creationDate == $1.creationDate
                    ? $0.stableID < $1.stableID
                    : $0.creationDate < $1.creationDate
            }
            // A year can hold far more of a subject than one carousel should show, so it is
            // cut into consecutive chronological chunks. They do not overlap, so they cover
            // more moments, and each date range is true. A short tail joins the chunk
            // before it.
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
                // `.day` because only the montage lenses may dump. The exclusion exists to stop
                // calendar buckets mixing unrelated content, and a subject collection is
                // coherent by construction. The copy handles the span.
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
            // One telling only, the longest: variants exist for refresh, and shipping two
            // side by side would repeat the collection.
            if let best = generated.max(by: {
                $0.orderedAssetIDs.count < $1.orderedAssetIDs.count
            }) {
                extra.append(best)
            }
    }

    /// Every surviving frame gets at least one candidate. On a dense day the lens
    /// cuts tend to circle the same strong frames, leaving others in no candidate at
    /// all. This pass sweeps each day's unoffered survivors into one extra story per
    /// day. Ranking still arbitrates and most of these lose, but they are on the
    /// ballot.
    public static func fillLeftoverFrames(
        _ candidates: [PostCandidate],
        context: PostGenerationContext
    ) -> [PostCandidate] {
        var offered: Set<String> = []
        for candidate in candidates {
            offered.formUnion(candidate.orderedAssetIDs)
        }
        // Only frames the probe leans toward keeping. The lenses have declined these
        // once, so overruling them takes a lean towards memory, not merely a failure to
        // condemn.
        let leftovers = context.assets.filter { asset in
            guard !offered.contains(asset.stableID) else { return false }
            // An asset with no signal has met no wall, probe or dedupe, so it never sweeps;
            // mid-index that would be most of the library. A missing probe with a signal
            // present still passes, which is the intended no-probe degradation.
            guard let signal = context.signals[asset.stableID] else { return false }
            guard let probe = context.configuration.junkProbe,
                  let p = probe.probability(
                      embedding: signal.featureVector,
                      scalars: JunkProbe.assetScalars(asset: asset, signal: signal)
                  )
            else { return true }
            return p < 0.5
        }
        // `REPLAY_TRACE_FOOTNOTES=<asset-id-prefix|day|"*">` narrates this pass. The
        // sweep's gates are otherwise silent.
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
            ) + (context.prints.contains(asset.stableID) ? SavingSession.mark : "")
        }
        /// "2026-03", and of old prints "2026-03-prints".
        func month(of day: String) -> String { String(day.prefix(7) + day.dropFirst(10)) }
        // Offered frames by day, for the duplicate check below. Near-duplicates are a
        // same-day matter, so the comparison stays local and cheap.
        let assetsByID = Dictionary(
            uniqueKeysWithValues: context.assets.map { ($0.stableID, $0) }
        )
        var offeredLooksByDay: [String: [Look]] = [:]
        for candidate in candidates {
            for id in candidate.orderedAssetIDs {
                guard let asset = assetsByID[id],
                      let look = context.signals[id]?.look,
                      look.count >= 16 else { continue }
                offeredLooksByDay[dayKey(asset), default: []].append(look)
            }
        }
        var extra: [PostCandidate] = []
        var looseEndsByMonth: [String: [AssetRecord]] = [:]
        var sameDayDupeDropped: Set<String> = []
        // A told day mints no sibling bag. Its loose frames were offered to the day's
        // own telling before the draw (`poolLooseDayFrames`), and what that telling left
        // behind does not come back as a second post about the same day.
        let alreadyTold = RuleSwitches.isDisabled("gen.dayPoolsItsFrames")
            ? []
            : daysAlreadyTold(candidates, context: context)
        for (key, dayAssets) in Dictionary(grouping: leftovers, by: dayKey)
            .sorted(by: { $0.key < $1.key }) {
            guard !alreadyTold.contains(key) else {
                trace(key, "bag REFUSED: the day is already told (G0)")
                continue
            }
            // A leftover at duplicate distance from an offered frame of the same day is the
            // same photograph in another file, so it is not swept in as padding.
            let offeredLooks = offeredLooksByDay[key] ?? []
            let beforeDupe = dayAssets.count
            let dayAssets = dayAssets.filter { asset in
                guard let look = context.signals[asset.stableID]?.look
                else { return true }
                let isDupe = offeredLooks.contains { look.isWithin(0.30 * 0.30, of: $0) }
                if isDupe { sameDayDupeDropped.insert(asset.stableID) }
                return !isDupe
            }
            trace(key, "leftovers=\(beforeDupe) afterSameDayDupe=\(dayAssets.count)")
            guard !dayAssets.isEmpty else { continue }
            // A lone frame earns a hero only on the probe's strong word (0.2). Leaning
            // memory is enough to join a story, but borderline one-frame posts would
            // displace real stories.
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
                // A frame demoted on presentation grounds was not doubted, and the 0.2 bar is
                // about borderline rescues, so a demoted frame may join a month grid. Otherwise
                // the demotion would be a deletion.
                let demoted = isPresentationDemoted(asset, context: context)
                trace(key, "lone \(asset.stableID.prefix(8)) vouched=\(vouched) "
                           + "demoted=\(demoted)")
                // A lone photograph somebody would stop for is a post; the interest head can
                // tell it from the other strays.
                if strayIsAPost(asset, context: context) {
                    // Minted under the hero lens's own name, because it is the same claim, one frame
                    // for one moment, made by a better judge.
                    let cluster = ClusterCandidate(
                        id: "hero:\(asset.stableID)",
                        assetIDs: [asset.stableID],
                        lens: .hero,
                        confidence: 0.5,
                        features: ClusterFeatures(),
                        sourceSessionIDs: []
                    )
                    let cards = generateInternal(
                        cluster: cluster,
                        requestedArchetype: .heroShot,
                        context: context,
                        skipWorthiness: true,
                        chaptersDisabled: true
                    )
                    trace(key, "lone \(asset.stableID.prefix(8)) cards=\(cards.count)")
                    if !cards.isEmpty {
                        extra.append(contentsOf: cards)
                        continue
                    }
                }
                guard vouched || demoted else { continue }
                // A lone vouched frame joins its month's loose ends rather than competing for a
                // hero slot: single-frame posts are hard to place next to each other, while a
                // monthly dump of stray moments can be placed.
                looseEndsByMonth[month(of: key), default: []].append(asset)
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
            var cluster = ClusterCandidate(
                id: "day:\(key):footnotes",
                assetIDs: ordered.map(\.stableID),
                lens: .day,
                confidence: 0.4,
                features: ClusterFeatures(),
                sourceSessionIDs: []
            )
            cluster.eventIDs = nil
            // A footnote bag keeps its claim on its occasions, unlike the other aggregate
            // builders: those exist because no occasion was found (`uncovered`), tell a
            // subject (`subject:`) or are a quarter's remainder (`residue`), while each of
            // a day's footnotes is a moment the feed needs to count as told.
            //
            // Withdrawing the claim would also stop the post paying exposure fatigue, since
            // `M2Ranking` reads `provenance.eventIDs` both for the fold graph and for
            // fatigue, and the bags would climb into the opening of the feed.
            //
            // A big footnote bag is not a leftover but an untold day, so at chapterable size
            // it may split at its own seams.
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
            // The story gates (pool spread, single-subject-faceless, static retake) may
            // rightly refuse a leftover group a carousel, but that must not erase the
            // moment: one hero of its best frame is the honest size, if `strayHeroEarnsIt`
            // (it must pass the utility-junk class).
            if generated.isEmpty, ordered.count >= 2 {
                guard strayHeroEarnsIt(ordered, context: context) else {
                    trace(key, "strayHero REFUSED: utility")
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
        // A stray's month is an arbitrary cut. Months that cannot fill a post roll up
        // into their quarter, and a quarter that still cannot fill one ships its strays
        // as heroes rather than dropping them.
        func quarterKey(_ month: String) -> String {
            let parts = month.split(separator: "-")
            guard parts.count == 2, let m = Int(parts[1]) else { return month }
            return "\(parts[0])-Q\((m - 1) / 3 + 1)"
        }
        var buckets: [(key: String, strays: [AssetRecord])] = []
        var rolledUp: [String: [AssetRecord]] = [:]
        for (month, strays) in looseEndsByMonth.sorted(by: { $0.key < $1.key }) {
            if strays.count >= 2 {
                buckets.append((month, strays))
            } else {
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
            var cluster = ClusterCandidate(
                id: "month:\(key):footnotes",
                assetIDs: ordered.map(\.stableID),
                lens: .day,
                confidence: 0.4,
                features: ClusterFeatures(),
                sourceSessionIDs: []
            )
            cluster.eventIDs = nil
            // As with `day:*:footnotes` above: a month of strays is a roll-up of those
            // moments and keeps its claim, since withdrawing it costs coverage.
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
            // The dump refusing says nothing against the strays: a bag of unrelated moments
            // often fails a dump's floors and spread gates, so heroes are the fallback. A
            // pair keeps its heroes even when the dump succeeded, so that refresh has an
            // alternative cut.
            if dumped.isEmpty || ordered.count == 2 {
                // Deliberately one hero for the whole bucket: a hero per stray crowds better
                // posts out of the ranked feed.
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
        // Residue: everything this pass still failed to offer. These frames lean memory
        // (the probe sweep above) and miss out only by structure: they lost their
        // bucket's one hero slot, their day's variants never drew them, or they sat in
        // the unsure band with no hero path. One dump of the remainder per quarter is
        // bounded, ranking still decides, and a declined frame has at least been
        // offered.
        var offeredNow = offered
        for candidate in extra {
            offeredNow.formUnion(candidate.orderedAssetIDs)
        }
        let residue = leftovers.filter {
            !offeredNow.contains($0.stableID)
                && !sameDayDupeDropped.contains($0.stableID)
                // Days already told are excluded here too: their leftovers were offered to that
                // day's own telling and lost, and returning them as a quarter's residue would be
                // the same sibling bag under a longer calendar.
                && !alreadyTold.contains(dayKey($0))
        }
        // The quarter is not cut into smaller grids: a demoted lone frame is usually
        // absorbed by the month footnotes above, so the quarterly cap is not the binding
        // limit; ranking is.
        for (key, group) in Dictionary(
            grouping: residue,
            by: { quarterKey(month(of: dayKey($0))) }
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
        return candidates + extra
    }

    public static func collapseScenerydays(
        _ candidates: [PostCandidate],
        assets: [AssetRecord],
        signals: [String: VisionSignals],
        timeZone: TimeZone,
        configuration: TuningConfiguration = .default,
        prints: Set<String> = []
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
                + (prints.contains(first.stableID) ? SavingSession.mark : "")
        }
        var frames: [String: (alive: Int, total: Int)] = [:]
        for candidate in candidates where candidate.archetype != .heroShot {
            guard let key = dayKey(candidate) else { continue }
            var entry = frames[key] ?? (0, 0)
            for id in candidate.orderedAssetIDs {
                entry.total += 1
                let isVideo = assetsByID[id]?.mediaType == .video
                let hasFace = signals[id]?.hasSomebody(filling: 0.01) ?? false
                if isVideo || hasFace { entry.alive += 1 }
            }
            frames[key] = entry
        }
        // Facelessness alone must not condemn a day: a zoo day has many distinct moments
        // and no faces, unlike forty frames of one scene. What separates them is
        // variety: the dull day sits at duplicate distance in embedding space, and a
        // faceless day with real scene travel keeps its stories.
        var dayLooks: [String: [Look]] = [:]
        for candidate in candidates where candidate.archetype != .heroShot {
            guard let key = dayKey(candidate) else { continue }
            for id in candidate.orderedAssetIDs
            where (dayLooks[key]?.count ?? 0) < 30 {
                if let look = signals[id]?.look, look.count >= 16 {
                    dayLooks[key, default: []].append(look)
                }
            }
        }
        func isLowVariety(_ key: String) -> Bool {
            guard let looks = dayLooks[key], looks.count >= 4 else {
                // Too few prints to judge variety: count the day as varied.
                return true
            }
            var distances: [Double] = []
            for lhs in 0..<(looks.count - 1) {
                for rhs in (lhs + 1)..<looks.count {
                    if let square = looks[lhs].squaredDistance(to: looks[rhs]) {
                        distances.append(sqrt(square))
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
        let assetsByID = context.assetsByID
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

        // Post worthiness: "these belong together" is not "these deserve a post".
        // Coherent clusters of product boxes, documents or appliances are skipped.
        // Heroes keep their own exceptional-asset gate.
        let worthiness = clusterWorthiness(assets, context: context)
        // A single-frame hero cluster is the lens's own verdict: it nominated one frame
        // for one moment, and testing it again against a top-decile aesthetic bar would
        // delete occasions that have no other telling. Multi-asset clusters keep the
        // full gate. The rescue passes (uncovered-lone, footnotes) nominate single
        // frames under the day lens just as deliberately.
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
                context: context
            )
        }

        let cohesionScore = cluster.cohesionScore ?? 1
        let exceptional = exceptionalAssets(assets, context: context)
        // Multi-event clusters tell their stories from worthy events only, so a week
        // away does not mix chores into the show. Heroes keep the full pool, since one
        // exceptional frame can come from anywhere.
        let clusterEventIDs = Set(cluster.eventIDs ?? [])
        let storySelectable: [AssetRecord]
        if cluster.lens == .trip {
            // A trip keeps everything its walls kept. Event worthiness models an ordinary
            // week, where a video-only evening scores low; away from home the mundane is the
            // story, and clutter was already removed by the junk stage.
            storySelectable = assets
        } else if clusterEventIDs.count > 1, !context.events.isEmpty {
            // Half the post bar, not the full one. Here worthiness only decides whether an
            // event's frames may appear in a story that already earned its place; the full
            // bar would starve the story of its small evening events.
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
        // A montage claims that these moments belong together. Season and anniversary
        // buckets span unrelated events and would make random-feeling reels, and place
        // affinity across years reads the same way, so those lenses are left out.
        let montageLenses: Set<LensType> = [
            .trip, .outing, .day, .burstStory, .peopleV2
        ]
        // The one minting rule: one loop, two sources of chapters. The trip path and the
        // occasion path share it so that the merge corroboration, the entry floor
        // (`chapterEntryFloor`), the kind question on an uncut pool and the handling of
        // a single telling cannot drift apart. `ChapterSource` carries what differs:
        // where the chapters came from, their seed domain, and how many tellings may be
        // paced out. `REPLAY_DISABLE=gen.oneMintingLaw` restores the separate
        // behaviours.
        //
        // Chapters serve first generation only (`requestedArchetype == nil`). Refresh
        // regenerates one telling by archetype and needs freely re-cut variants of the
        // whole pool; deterministic time-cut chapters could not clear its novelty bar.
        var chapterSource: ChapterSource?
        if !chaptersDisabled,
           requestedArchetype == nil,
           !cluster.id.contains(":story-"),
           montageLenses.contains(cluster.lens) {
            if cluster.lens == .trip {
                // First generation only: deterministic chapters would hand refresh the same
                // frames every time.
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
                // Rich single occasions are chapters too: a concert night is an arrival, a show
                // and an encore, and one montage would withhold most of it. Chapters are cut at
                // the occasion's longest pauses, so each stays a contiguous stretch, and the
                // occasion shows more frames in total.
                //
                // Whether a pool has beats is for the seam test to say, not a proxy such as
                // faces: a pool with nothing to cut on produces no cuts. Rescue bags of an
                // uncovered day or a day's footnotes can be long days and are asked too.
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
        // The entry counts use the recap floor, the same number the frame ranges use.
        let recapEntry = RuleSwitches.isDisabled("gen.recapProportional")
            ? 8
            : recapFrameRange(
                archetype: .tripRecap, available: assets.count, storyFloor: 2
            ).lowerBound
        if cluster.lens == .trip, assets.count >= recapEntry {
            archetypes.append(.tripRecap)
        }
        // A vignette is one small moment, not two pictures far apart in time. The small
        // answer is three frames (see `drawFloor`), so a two-frame pool is not offered a
        // montage or a dump.
        let clusterSpan = (assets.last?.creationDate.timeIntervalSince(
            assets.first?.creationDate ?? Date()
        )) ?? 0
        // A photoshoot is a story at two frames: survivors that are different shots of
        // one sitting are not a pair of scraps, and without this the pool could only
        // ever be offered one-frame heroes.
        let poolIsShoot = isPhotoshoot(assets, context: context)
        let storyFloor = poolIsShoot || isGoodPair(assets, context: context)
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
        // A dump still asserts "one loose story", which calendar-bucket lenses must not
        // claim: an anniversary cluster groups by month and day across years, and a
        // season bucket mixes months.
        if montageLenses.contains(cluster.lens),
           assets.filter({ $0.mediaType != .video }).count >= storyFloor {
            archetypes.append(.photoDump)
        }
        // A burst may collapse to one keeper, which does not make the keeper
        // exceptional, so a hero must clear a bar. A lens-nominated single frame skips
        // the exceptional-asset gate, which without this would let car parks, screens
        // and projected slides through, so a hero with nobody in it must clear a much
        // higher bar. Heroes with a subject get no extra bar: a person in the frame is
        // the lens's evidence.
        let heroClearsBar: Bool
        if assets.count == 1, let signal = context.signals[assets[0].stableID],
           !EventWorthiness.countsPeople(signal),
           !CoreDedupePolicy.isExperienceMoment(signal) {
            // The probe's vouch is an alternative to the exposure bar, not a replacement:
            // junk scores high and stays out, while a dark frame with nobody in it that is
            // plainly a memory gets in on the probe's word.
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
        // `seasonRecap` keeps the absolute floor of ten. A trip recap summarises and
        // claims one occasion, but a season is a bucket of unrelated ones, so its recap
        // claims a quarter of a year's tellings to show one frame from each, and a lower
        // floor costs the feed posts. The proportional floor goes to `tripRecap` and
        // `thenAndNow`; see `recapFrameRange` and `gen.recapProportional`.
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
            // Heroes rotate `ranked[variant % count]`, so the variant count is the number of
            // distinct frames that ever get a hero candidate.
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
        if results.isEmpty, requestedArchetype == nil, archetypes.contains(.montage),
           let picture = onePictureStory(
               cluster: cluster, assets: storyAssets, context: context
           ) {
            results.append(picture)
        }
        return results
    }

    /// A burst of one embrace counts as one or two pictures, too few for a story, but
    /// the moment must not leave the feed: it runs alone, as the best of its takes.
    /// Only for a pool that had the files for a story; a loose pair is still refused.
    static func onePictureStory(
        cluster: ClusterCandidate,
        assets: [AssetRecord],
        context: PostGenerationContext
    ) -> PostCandidate? {
        let story = context.configuration.minimumShrunkenStoryAssets
        guard !RuleSwitches.isDisabled("gen.sameShotDraw"),
              assets.count >= story else { return nil }
        var pictures: [AssetRecord] = []
        for asset in assets where !pictures.contains(where: {
            SameShot.isSame($0, asset, in: context.sameShot)
        }) {
            pictures.append(asset)
            guard pictures.count < story else { return nil }
        }
        guard let best = assets.sorted(by: qualityOrder(context: context)).first,
              let signal = context.signals[best.stableID],
              EventWorthiness.countsPeople(signal)
                || CoreDedupePolicy.isExperienceMoment(signal)
                || signal.aestheticScore
                    >= context.configuration.heroSubjectlessMinimumAesthetic
        else { return nil }
        return makeCandidate(
            cluster: cluster, archetype: .heroShot, variant: 0,
            seed: context.baseSeed ^ ReplayMath.stableSeed(cluster.id, "one-picture"),
            assets: assets, avoiding: [], context: context
        )
    }

    /// Deterministic 0...1 score of whether a cluster's subject belongs in a memories
    /// feed: people, experience-shaped scenes, quality mass and user signals raise
    /// it; a membership dominated by utility subjects without people collapses it.
    static func clusterWorthiness(
        _ assets: [AssetRecord],
        context: PostGenerationContext
    ) -> Double {
        // One formula for events and clusters; `EventWorthiness` owns it.
        EventWorthiness.score(assets, signals: context.signals)
    }

    private static func generateHeroOnly(
        cluster: ClusterCandidate,
        context: PostGenerationContext
    ) -> [PostCandidate] {
        generateInternal(
            cluster: cluster,
            requestedArchetype: .heroShot,
            context: context,
            skipWorthiness: true
        )
    }

    /// Frames still allowed to become a post all by themselves. The tests are keyed
    /// on the shape the frame is about to take, not on its fate in the library:
    ///
    ///  * `lonePostJunkThreshold`: a probe bar far below the library-wide condemn
    ///    bar, because refusing a card is reversible and dropping an asset is not.
    ///  * `lonePostLongSideBar`: can the frame fill a full-bleed card? It reads only
    ///    the file's shape, and pictures that arrive small are ones acquired rather
    ///    than taken. The bar is relative to the library's own large pictures; see
    ///    `PostGenerationContext.lonePostLongSideBar`.
    ///  * `heroMaximumAspect`: is the frame too wide for one? The same question
    ///    about shape rather than pixel count.
    ///
    /// All return the input unchanged when disabled, and none condemns a frame the
    /// probe cannot score. A frame with no signals at all is dropped, as in every
    /// generation-side filter.
    ///
    /// The two geometric arms are demotions, honoured by `isPresentationDemoted`,
    /// which carries the frames they refuse into `fillLeftoverFrames`' grids. The
    /// probe arm is not a demotion: it is the only one that says something is wrong
    /// with the picture.
    static func filteredForLonePost(
        _ assets: [AssetRecord],
        context: PostGenerationContext
    ) -> [AssetRecord] {
        // A download-session survivor never stands alone: a lone full-bleed card says
        // "this is a memory of yours", and a file whose session says it arrived does not
        // get to say that. It may ride beside real captures.
        //
        // A micro-clip (shorter than `oneMomentSpan`) never stands alone either, being
        // usually a shutter accident. It may ride inside a multi-frame post.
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
        // The absolute bar is a ceiling on a library-relative one, never a floor: in a
        // library shot at 640x480 an absolute bar would refuse every lone card. The bar
        // is computed in the context from the 90th percentile of the library's long
        // edges rather than the median, because dedupe collapses the bursts that are
        // often the camera's full-size frames.
        let longSide = context.lonePostLongSideBar
        guard bar < 1 || longSide > 0 else {
            return assets
        }
        func admitted(aspectArm: Bool) -> [AssetRecord] {
        return assets.filter { asset in
            // The geometry tests run before the signal lookup because they are facts about
            // the file, available before any Vision pass, and must hold mid-index too.
            if failsLonePostGeometry(
                asset, context: context, aspectArm: aspectArm
            ) { return false }
            // The interest floor, the only arm here that asks whether the picture has a
            // subject at all. See `PostGenerationContext.pageAnchorEligible`.
            if !RuleSwitches.isDisabled("assembly.interestFloorLone"),
               !context.pageAnchorEligible.contains(asset.stableID) {
                return false
            }
            guard let signal = context.signals[asset.stableID] else { return false }
            guard bar < 1, let probe = context.configuration.junkProbe else {
                return true
            }
            let scalars = JunkProbe.assetScalars(asset: asset, signal: signal)
            guard let score = probe.probability(
                embedding: signal.featureVector, scalars: scalars
            ) else { return true }
            guard score >= bar else { return true }
            // The probe leans junk, but the interest head is sure: such a still stays.
            if context.pageAnchorEligible.contains(asset.stableID),
               FeedRanker.standsAlone(
                   asset, worth: context.worthinessByID[asset.stableID]
               ) { return true }
            // A probe conviction that rests on a missing camera header alone does not count
            // against a video. The probe's last input is the header, and a clip without one
            // can clear the bar only for that reason. So the model is asked again with the
            // header question withdrawn (`probabilityWithoutTheHeader`), and the clip keeps
            // its card only if the conviction disappears: what remains is the pixels.
            //
            // This applies only when nothing else accuses the clip (a screen recording, a
            // stated save, chrome on the frame). The geometric arms, interest floor,
            // micro-clip floor and publication verdict are unaffected.
            // Switch: `wall.clipJunkNeedsEvidence`.
            if asset.mediaType == .video,
               !RuleSwitches.isDisabled("wall.clipJunkNeedsEvidence"),
               !CoreDedupePolicy.clipStatesAcquisition(
                   asset,
                   signal: signal,
                   configuration: context.configuration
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
        // The shape arm never empties the pool. It says "not this frame as the whole
        // page", which only makes sense when another frame can be promoted; applied
        // absolutely it would delete moments whose every frame is wide. A letterboxed
        // hero is better than no page.
        if !strict.isEmpty { return strict }
        // The readmission applies to all-wide pools of any size, not only one-frame
        // pools: such a pool often has no other telling that wins.
        return admitted(aspectArm: false)
    }

    /// Does this frame name something to look at? The scene-worthiness arm of the
    /// interest floor, with a deliberately small vocabulary: people, an animal, an
    /// occasion, or a place. It is not a junk test. A frame that fails is not
    /// clutter, only not a whole page, and it still ships inside grids and carousels,
    /// which is why it may read labels at all.
    ///
    /// The place arm is void in a documentation scene: a building site under an open
    /// sky is still a building site.
    static func namesSomethingToLookAt(_ signal: VisionSignals) -> Bool {
        func confidence(_ names: Set<String>) -> Double {
            signal.sceneLabels.reduce(0) { best, entry in
                names.contains(CoreDedupePolicy.normalizedLabel(entry.label))
                    ? max(best, entry.confidence)
                    : best
            }
        }
        // Somebody in the frame even when no face is detected: backs turned, too far
        // away, or moving.
        if confidence(["people", "adult", "child", "teen", "baby", "crowd"])
            >= 0.55 {
            return true
        }
        // An animal, at a low bar on purpose: a pet lost in a blanket of its own colour
        // scores low and is still a photograph of it.
        if confidence([
            "animal", "canine", "dog", "cat", "mammal", "pet", "bird",
            "rabbit", "rodent", "horse", "fish", "reptile"
        ]) >= 0.30 {
            return true
        }
        // An occasion, by the same vocabulary the aesthetic floor trusts to keep dark
        // concert frames.
        if CoreDedupePolicy.isExperienceMoment(signal) { return true }
        // A place. An unmistakable one settles it, since a view through a window is
        // still a view. Below that, documentation wins: a building site under an open
        // sky is still a building site.
        let place = confidence(CoreDedupePolicy.naturalSceneLabels)
        if place >= 0.70 { return true }
        if place >= 0.50 {
            return !EventWorthiness.isDocumentationScene(signal, strict: false)
        }
        return false
    }

    /// Whether a frame fails one of the two geometric arms of the lone-post filter:
    /// too few pixels or the wrong shape to cover a page. Split out because only
    /// these two are demotions that `fillLeftoverFrames` must honour.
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
        // The shape of the file. A very wide picture drawn edge to edge on a portrait
        // page covers a small part of the screen, the rest being a blurred plate of
        // itself. This is a demotion like the arms above: `isPresentationDemoted`
        // carries the frame into grids and carousels, where its crop is honest.
        //
        // Width over height, not long side over short: the page is portrait, so a tall
        // frame fills it and is merely cropped. Only a wide one leaves it empty.
        let maximumAspect = context.configuration.heroMaximumAspect
        if aspectArm, maximumAspect > 0,
           !RuleSwitches.isDisabled("assembly.heroAspect"),
           asset.pixelWidth > 0, asset.pixelHeight > 0,
           Double(asset.pixelWidth) / Double(asset.pixelHeight) > maximumAspect {
            return true
        }
        return false
    }

    /// A frame the lone-post filter refused on presentation grounds alone: it cannot
    /// be the whole page, and nothing else about it is in doubt. This carries it into
    /// `fillLeftoverFrames`, whose ordinary bars would otherwise leave it nowhere,
    /// making the demotion a deletion.
    ///
    /// The probe arm is deliberately excluded: a frame the probe put above
    /// `lonePostJunkThreshold` was doubted rather than demoted.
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
        return score < bar || FeedRanker.standsAlone(
            asset, worth: context.worthinessByID[asset.stableID]
        )
    }

    private static func makeCandidate(
        cluster: ClusterCandidate,
        archetype: PostArchetype,
        variant: Int,
        seed: UInt64,
        assets: [AssetRecord],
        avoiding usedAssetIDs: Set<String>,
        // Refresh re-cuts a telling and needs enough media that did not ship before. A
        // post that already holds most of its pool leaves no distinct second cut, so
        // re-tellings draw shorter.
        lengthRatio: Double = 0.75,
        context: PostGenerationContext
    ) -> PostCandidate? {
        var generator = ReplaySeededGenerator(seed: seed)
        let fullPool: [AssetRecord]
        if archetype == .photoDump {
            // A video-heavy occasion is told with its motion: the montage variant carries
            // the clips and should win uncontested.
            let videos = assets.filter { $0.mediaType == .video }
            if videos.count >= 6,
               videos.count * 10 >= assets.count * 4 {
                return nil
            }
            fullPool = assets.filter { $0.mediaType != .video }
        } else if archetype == .heroShot {
            let exceptional = exceptionalAssets(assets, context: context)
            let candidates = exceptional.isEmpty ? assets : exceptional
            // The bar moves with the shape. `heroShot` renders as a single full-bleed card,
            // so the frame is the post. Dropping an asset at the source is irreversible,
            // while refusing it a lone card is not, so this bar is priced for recall and
            // filters the pool rather than vetoing the candidate: a cluster with a cleaner
            // frame promotes that one. It applies whoever is in the frame, since junk
            // (a press photo, a photographed screen) often has faces.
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
        // The post is sized by how many assets clear the quality floor; a cluster that
        // cannot fill an archetype does not tell it. Experience moments (dark concert
        // crowds, fireworks) pass on context. The floor is not waived for `:residue`
        // clusters: that floods the opening of the feed with day-lens dumps.
        let probeQualifiedPool = archetype == .heroShot
            ? fullPool
            : fullPool.filter {
                // Assets without signals fail closed, as in every generation-side filter: an
                // unscored frame cannot be probed, quality-checked or swept for duplicates, and
                // its presence would disable the pool probe veto.
                guard let signal = context.signals[$0.stableID] else {
                    return false
                }
                // The floor is not a worthiness floor: the worthiness head scores how much a
                // frame is a must, and flooring on that deletes pleasant content. Floors are for
                // junk; ordering is the head's job.
                return signal.aestheticScore >= context.libraryQualityFloor
                    || CoreDedupePolicy.isExperienceMoment(signal)
                    // People together outrank exposure here, as at the junk wall: surviving the wall
                    // is pointless if the quality floor then makes a dark clip of friends
                    // unselectable.
                    || signal.faceCount >= 2
            }
        // A two-frame evening is a vignette and a real post. Only genuinely small
        // occasions may tell small: a rich pool keeps the full floor, so a leftover
        // variant of it cannot finish as a two-frame scrap.
        let occasionSpan = (assets.last?.creationDate.timeIntervalSince(
            assets.first?.creationDate ?? Date()
        )) ?? 0
        let occasionIsSmall = assets.count
            <= max(2, context.configuration.vignetteMaximumAssets)
            && occasionSpan <= context.configuration.vignetteMaximumSpan
        // The draw floor and the pool floor are one number (`drawFloor`), or a pool
        // could draw a small target and ship without the floor being consulted. A
        // sitting whose two frames are two set-ups (a photoshoot) may be told in two, so
        // the shoot is allowed for in both places.
        let effectiveStoryFloor = isPhotoshoot(assets, context: context)
            || isGoodPair(assets, context: context)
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
        // The unsure cap. A frame the probe convicted with nothing to corroborate it
        // keeps every post it might have joined, but joins last: only a pool that would
        // otherwise fall below its floor reaches for one.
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
        // There is deliberately no pool-spread gate and no single-subject-faceless gate
        // here. The duplicate sweep, scene caps and pool probe veto do the former's job,
        // and the latter refuses honest collections; it still guards the loose-ends fill
        // path.
        if archetype == .montage || archetype == .photoDump,
           !RuleSwitches.isDisabled("gen.staticRetake"),
           isStaticRetakeSeries(pool, context: context) {
            PostGenerationTrace.log(
                cluster.id, "\(archetype) v\(variant): NIL staticRetakeSeries"
            )
            return nil
        }
        // Accidental-capture series pass every per-frame wall, but the probe
        // half-suspects each frame, and a pool whose mean probe leans junk is not a
        // story. A threshold of 1 or more disables this.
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
            // The occasion's longest deliberate experience recording is the anchor of its
            // montage rather than a candidate, since every aesthetic-driven path would trade
            // it for a prettier short clip. It comes from the full qualified pool, ignoring
            // variant avoidance, so that every variant carries it.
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
                takes: qualifiedPool,
                cluster: cluster,
                archetype: archetype,
                variant: variant,
                seed: seed,
                pinned: pinned,
                context: context
            )
            // The selector defers redundancy to the caps below, which delete from its answer
            // in turn.
            let keep = Set(pinned.map(\.stableID))
            // Each scene keeps its best few frames only: more near-identical poses add only
            // fatigue.
            selected = capFramesPerScene(selected, alwaysKeep: keep, context: context)
            selected = capPoseSessions(selected, alwaysKeep: keep, context: context)
            selected = capVisibleDuplicates(selected, alwaysKeep: keep, context: context)
            // One moment, several files (see `AssetCopies`). This runs after the
            // embedding-based collapses because a resized copy can move a vector further
            // than a real change between two shots does, so they cannot see it.
            selected = collapseFileCopies(selected, alwaysKeep: keep, context: context)
            selected = capRapidSequences(selected, alwaysKeep: keep, context: context)
            selected = capSingleMomentPosts(selected, alwaysKeep: keep, context: context)
            selected = capVideosPerPost(
                selected, alwaysKeep: keep, context: context
            )
            // A post whose whole span is one rapid sequence is one moment, and several
            // frames of it promise a story and deliver a duplicate. Embeddings can call such
            // frames different, so this test uses only the clock: the best frame stands
            // alone. `thenAndNow` is exempt.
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
            // A recap is one frame per occasion. Embedding distance cannot see that several
            // close-ups are one evening, but the event map can: take each event's best
            // frame, and a season with too few has no recap and is told as stories and
            // heroes.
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
                // After the collapse to one frame per event, the floor is the same moment floor
                // the frame range uses (`recapMomentFloor`), since this count is really a number
                // of capture events and a trip may have only a few. Behind
                // `gen.recapProportional`. `seasonRecap` keeps the old floor (see
                // `recapFrameRange`).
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
            // A recap spans events, but "spans" must not mean "unrelated": when the chosen
            // frames are mutually unrelated there is no season story. This runs before any
            // return path, including the early return below for a collapsed set.
            if archetype == .seasonRecap || archetype == .tripRecap,
               let spread = medianPairwiseDistance(selected, context: context),
               spread > context.configuration.recapMaximumSpread {
                return nil
            }
            // A story is several distinct moments, but distinct moments need not be
            // different places: a portrait session in one doorway with changing expressions
            // is an ordinary carousel. True duplicates are already gone (dedupe) and retake
            // fakes are caught by the static-camera rule, so scene variety is asked only to
            // justify length: a long post must show something new every few frames, a short
            // one need not. Roughly half the frames must be distinct scenes, capped at the
            // configured minimum. Skipped when vectors cannot support the judgment
            // (`sceneGroups` returns `nil`).
            if archetype == .montage || archetype == .photoDump,
               !RuleSwitches.isDisabled("gen.sceneLengthJustification"),
               let groups = sceneGroups(selected, context: context),
               groups.count * context.configuration.sceneGroupFramesEach
                   < selected.count {
                return nil
            }
            // Duplicate collapse and the per-scene, per-pose-session and per-video caps
            // often leave fewer frames than the target drew. A shrunken but honest post
            // beats padding with lookalikes and beats losing the occasion, so the floor is
            // the one that stops a rich pool finishing as a scrap, which `target` already
            // carries. A kind of a partition tells small too; see `drawFloor`.
            var floor = drawFloor(
                archetype: archetype,
                occasionIsSmall: occasionIsSmall,
                clusterID: cluster.id,
                configuration: context.configuration
            )
            // A post showing every different picture its pool holds is whole, even below the
            // floor. If those pictures are only seconds apart it is one moment, and
            // `onePictureStory` tells it with the better of the two.
            let moment = selected.map(\.creationDate)
            if selected.count >= 2, selected.count < floor,
               let first = moment.min(), let last = moment.max(),
               last.timeIntervalSince(first) > context.configuration.sameMomentWindow,
               !RuleSwitches.isDisabled("gen.sameShotDraw"),
               pool.allSatisfy({ frame in
                   selected.contains {
                       SameShot.isSame($0, frame, in: context.sameShot)
                   }
               }) { floor = selected.count }
            PostGenerationTrace.log(
                cluster.id,
                "\(archetype) v\(variant): after caps selected=\(selected.count)"
                    + " target=\(target) floor=\(floor)"
            )
            // There is no separate "twin pair" refusal by embedding distance: the greedy
            // sweep already collapses pairs at duplicate distance, and above that the
            // embedding cannot rank whether two frames are the same moment.
            if selected.count < target, selected.count >= floor {
                return finishCandidate(
                    selected, cluster: cluster, archetype: archetype,
                    variant: variant, seed: seed, context: context
                )
            }
        }
        guard selected.count == target else {
            // A below-floor story is dropped rather than degraded to a hero: extra heroes
            // fill the hero-fraction cap and crowd out other posts.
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

    /// Greedy scene grouping: frames within `sceneGroupDistance` of a group's first
    /// member share that scene. `nil` when the vectors cannot support the judgment
    /// (fewer than 3 real vectors), and callers fail open.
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

    /// Collapses runs of posed photos. Rearranging for the camera moves the embedding
    /// enough that scene grouping treats each arrangement as distinct, but a reader
    /// sees one thing, "the group photo". A pose session is close in time, has
    /// several faces in both frames and moderately close embeddings. Two survive, the
    /// full group and one other, and the rest go back to the pool for sibling posts.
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
            // Membership is judged against the session's first frame, not the previous one:
            // frame-to-frame chaining lets an hour of different people merge into one
            // "session". A session is one lineup: same place, arrangement and crowd size.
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
        // One lineup keeps two, even when the session is the whole post: extra posed
        // frames displace better ones elsewhere in the feed.
        var kept: [AssetRecord] = []
        for session in sessions {
            if session.count <= cap {
                kept.append(contentsOf: session)
                continue
            }
            // Keep the frame with the most faces (the whole group made it in) and the best
            // looking of the rest; anchors always survive.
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

    /// No post shows the same photograph twice. Dedupe keeps several survivors of a
    /// near-identical group so that different posts can draw different frames, but
    /// one post must not use two of them, and scene capping does not catch this,
    /// since one place holds several different moments.
    ///
    /// Stills shot seconds apart are one moment whatever the pixels measure (water,
    /// spray or sparks can move an embedding further between two presses than a
    /// change of scene does). So stills are chained while the gap to the previous one
    /// is short, and each chain keeps its best frame plus others that differ. Videos
    /// are exempt: two clips seconds apart hold different footage, and
    /// `capVideosPerPost` bounds them.
    static func capRapidSequences(
        _ selected: [AssetRecord],
        alwaysKeep: Set<String> = [],
        context: PostGenerationContext
    ) -> [AssetRecord] {
        let stills = selected
            .filter { $0.mediaType != .video }
            .sorted {
                $0.creationDate == $1.creationDate
                    ? $0.stableID < $1.stableID
                    : $0.creationDate < $1.creationDate
            }
        guard stills.count > 2 else { return selected }
        // A pause under three minutes is the same sitting (`sittingChainGap`). With a
        // short chain gap one sitting breaks into several chains, each with its own
        // allowance. Ablate the wide gap and the allowance ceiling with
        // `gen.momentSlots`.
        //
        // The allowance below is a greedy cover at radius 0.55, which is only a coin
        // flip for "is this the same picture", so this cap must not be made to bite
        // harder than it does. `capSingleMomentPosts` judges at a tighter bar with the
        // clock and catches the two-frame repeats this cap never sees.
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
            // The chain's budget is the number of coarsely distinct things it holds: time
            // defines the chain, and a wide-radius group count sets its allowance. A burst
            // of one action is one group, while a fast sweep through a party counts many.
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
            // The allowance is never below two. It is also capped at the scene cap
            // (`maximumFramesPerSceneGroup`), since many poses of one subject can spread
            // past the group radius, and one moment should not outrank one scene.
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
                // Each extra frame is the one farthest from everything kept, so the chain's
                // variety is what survives.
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

    /// Two files of one picture never both ride in one post (see `AssetCopies`). The
    /// refused copy stays in the pool, free to carry its moment into another post; a
    /// library-wide sweep would remove moments whose only frame is the copy. A pinned
    /// frame is never the one dropped.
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
        // The copy's kind is logged by name: `screenCopy` undoes the screenshot face
        // guard's exemption and `scaledDerivative` does not. See
        // `AssetCopies.dispositions`.
        PostGenerationTrace.log(
            "copies",
            "collapseFileCopies dropped "
                + dropped.sorted().map {
                    "\($0)[\(copies[$0]?.relation.rawValue ?? "?")]"
                }.joined(separator: ",")
        )
        return selected.filter { !dropped.contains($0.stableID) }
    }

    /// One shot, one page: the backstop behind the draw, for frames that reach a page
    /// without being drawn (pinned ones, and ones a later stage hands back).
    ///
    /// Best frame first; one stays only while no kept frame is the same shot. Nothing
    /// chains, so three frames of a slow pan keep both ends. Clips are judged like
    /// stills, and `SameShot.outranks` keeps the photo when the clip is a small one.
    static func capSingleMomentPosts(
        _ selected: [AssetRecord],
        alwaysKeep: Set<String> = [],
        context: PostGenerationContext
    ) -> [AssetRecord] {
        guard selected.count > 1 else { return selected }
        let ranked = selected.sorted { lhs, rhs in
            let pinned = (
                alwaysKeep.contains(lhs.stableID), alwaysKeep.contains(rhs.stableID)
            )
            if pinned.0 != pinned.1 { return pinned.0 }
            let worth = (
                context.frameWorth(lhs.stableID), context.frameWorth(rhs.stableID)
            )
            return worth.0 == worth.1
                ? lhs.stableID < rhs.stableID : worth.0 > worth.1
        }
        var kept: [AssetRecord] = []
        for asset in ranked {
            guard let at = kept.firstIndex(where: {
                SameShot.isSame($0, asset, in: context.sameShot)
            }) else {
                kept.append(asset)
                continue
            }
            if alwaysKeep.contains(asset.stableID) {
                kept.append(asset)
            } else if !alwaysKeep.contains(kept[at].stableID),
                      SameShot.outranks(
                          asset.stableID, kept[at].stableID, in: context.sameShot
                      ) {
                kept[at] = asset
            }
        }
        let keptIDs = Set(kept.map(\.stableID))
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
        // This collapse keeps the library-wide duplicate bar. Widening it here, frame by
        // frame, catches too much of any dense sequence and starves ranking of stories;
        // "one moment wearing ten frames" is a property of the whole post and is handled
        // by `capSingleMomentPosts`.
        func threshold(_ lhs: AssetRecord, _ rhs: AssetRecord) -> Double {
            context.configuration.dedupeDistance
        }
        // Best first, so each duplicate group is represented by its best frame.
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
                // A frame the vector space cannot judge is never dropped as a duplicate.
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

    /// A retake of one song is one clip. At a show the same chorus is often filmed
    /// several times from the same seat, and every take is a live clip that every
    /// ladder here would seat.
    ///
    /// Within one sitting (`sittingChainGap`) a post keeps one clip: best seat, then
    /// longest, as `capVideosPerPost` ranks. The rest return to the pool for a
    /// sibling telling. Stills are not touched, and the anchor survives
    /// (`alwaysKeep`). Ablate with `gen.clipRetakeCut`.
    static func cutClipRetakes(
        _ selected: [AssetRecord],
        alwaysKeep: Set<String>,
        context: PostGenerationContext
    ) -> [AssetRecord] {
        guard !RuleSwitches.isDisabled("gen.clipRetakeCut") else { return selected }
        let clips = selected
            .filter { $0.mediaType == .video }
            .sorted { $0.creationDate < $1.creationDate }
        guard clips.count >= 2 else { return selected }
        // Greedy around the best, never a chain: chaining would turn a continuously
        // filmed night into one sitting and one short clip. The best clip takes its
        // seat, everything within a sitting gap of it is a retake, and the next survivor
        // takes the next seat.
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

    /// Past the cap, extra clips go back to the pool so that sibling posts carry
    /// them. The anchor and the most experiential clips stay.
    static func capVideosPerPost(
        _ selected: [AssetRecord],
        alwaysKeep: Set<String> = [],
        context: PostGenerationContext
    ) -> [AssetRecord] {
        let cap = max(1, context.configuration.maximumVideosPerPost)
        let selected = cutClipRetakes(
            selected, alwaysKeep: alwaysKeep, context: context
        )
        let videos = selected.filter { $0.mediaType == .video }
        // All-video posts are capped too: `capRapidSequences` exempts clips on the
        // promise that this cap bounds them. It keeps the best `cap` clips, so it never
        // empties a post.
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

    /// Keeps only each scene's best frames, preserving frames the vector space cannot
    /// judge. Output order is arbitrary; callers reorder for presentation.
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
            // Within one scene, a video beats a photo when the scene is an experience (a
            // concert, a party). Pinned anchors always survive.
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

    /// A faceless pool whose every frame leads with the same animal or domestic
    /// subject documents a subject and is not a story.
    private static func isSingleSubjectFacelessPool(
        _ pool: [AssetRecord],
        context: PostGenerationContext
    ) -> Bool {
        // This holds for one sitting. The same subject across many separate days is a
        // collection someone would assemble by hand, and one post of it beats many
        // near-identical one-frame posts, so pools spread across the calendar are
        // exempt.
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
        // Domestic subjects only: wildlife someone stops to photograph is an event, so
        // "animal" and "mammal" are left out. Clothing words are included because
        // accidental pocket shots lead with them.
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
            // A frame is about people only when a face is present at human scale: a "people"
            // label over a buffet counter may be an elbow in the background.
            if signal.hasSomebody(filling: 0.01) {
                peopleFrames += 1
            }
            // Label mass across the leading labels, not only the top one: buffet trays
            // alternate between utensil, tableware and bowl, so no single label leads often
            // enough.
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
        // Someone present only incidentally while the subject dominates, such as an
        // evening of dog close-ups with a person on the sofa.
        return peopleFrames * 3 <= scored && share >= 0.6
    }

    /// Whether all somebody did that day was to press again and again for one thing, in one
    /// sitting and with nobody in it. That is a leaf to ask about or a part to order, and
    /// its sharpest take is no memory. The phone has to be sure of the thing in every take:
    /// where it only guesses, it may be the dog asleep among the pillows. A heart says that it
    /// is a memory, and so does the least sign of somebody, an animal or a flower.
    static func isOneThingTakenAgain(
        _ day: [AssetRecord], context: PostGenerationContext
    ) -> Bool {
        guard !RuleSwitches.isDisabled("gen.oneThingTakenAgain"),
              !day.contains(where: \.isFavorite),
              isSingleSubjectFacelessPool(day, context: context) else { return false }
        let times = day.map(\.creationDate).sorted()
        let words = day.map { context.signals[$0.stableID]?.sceneLabels ?? [] }
        let sure = words.map { Set($0.filter { $0.confidence >= 0.5 }.map(\.label)) }
        return zip(times, times.dropFirst()).allSatisfy { $1.timeIntervalSince($0) <= sittingChainGap }
            && !sure.dropFirst().reduce(sure.first ?? []) { $0.intersection($1) }.isEmpty
            && !words.joined().contains { ["people", "animal", "flower"].contains($0.label.lowercased()) }
            && !day.contains { context.signals[$0.stableID]?.hasSomebody(filling: 0) == true }
    }

    /// A frame with life in it: a person at frame scale, or a recording someone
    /// stayed with. Short pans of an empty room are common clips and do not count.
    static func isLiveFrame(
        _ asset: AssetRecord,
        context: PostGenerationContext
    ) -> Bool {
        let signal = context.signals[asset.stableID]
        // The bar is the library's own (see `faceAreaBar`), so that distant people at a
        // stadium or a stage still count.
        let faceBar = faceAreaBar(context: context)
        if let signal,
           signal.hasSomebody(filling: faceBar) {
            return true
        }
        guard asset.mediaType == .video else { return false }
        if let signal, CoreDedupePolicy.isExperienceMoment(signal) { return true }
        return asset.duration >= 8
    }

    /// A clip that is alive, whatever the exposure score says.
    ///
    /// `isExperienceMoment` requires a minimum aesthetic score to drop pocket videos
    /// and black frames, both claims about whether anything is in the frame. When the
    /// pixels show company, that is already answered, and a dark clip of friends at a
    /// show must not lose to prettier, emptier frames. Three conditions:
    ///
    ///  * it is a clip;
    ///  * someone is in it at the library's frame-scale face bar (`faceAreaBar`);
    ///  * it is in an experience: `hasExperienceContext`, the label vocabulary and
    ///    confidence `isExperienceMoment` reads.
    ///
    /// A dark clip of nobody is still not alive. Behind `rank.aliveClipsWinSeats`.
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

    /// Does this clip deserve to stand alone?
    ///
    /// An exceptional single thing earns a post of its own, but a clip's claim is not
    /// beauty, which the aesthetic model under-grades for video; it is company. So it
    /// must be alive (`isAliveClip`) and run at least the library's median clip
    /// length (`clipMomentBar`), which keeps out a brief glance at a crowd.
    ///
    /// Everything else `exceptionalAssets` refuses still refuses (utility subject,
    /// photographed screen, writing over the frame, faceless match clip, the
    /// lone-card walls). This only passes a clip over the beauty bar. Behind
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

    /// The seat a clip earns, in tiers.
    ///
    /// Merely qualifying alive clips alongside experience moments would leave them
    /// tied with crowd pans, and the tie would fall to the aesthetic score, the very
    /// number the bonus exists to overrule. So company ranks higher:
    ///
    ///  * 2, alive: see `isAliveClip`.
    ///  * 1, an experience moment by `isExperienceMoment`, aesthetic guard included.
    ///  * 0, everything else, including every photograph, so a clip beats the photo
    ///    of the same scene.
    ///
    /// One ladder for three seat contests (`greedySelect`'s bonus,
    /// `capFramesPerScene`, `capVideosPerPost`), so a clip cannot win one and lose
    /// the next.
    static func experienceSeatTier(
        _ asset: AssetRecord,
        context: PostGenerationContext
    ) -> Int {
        guard asset.mediaType == .video,
              let signal = context.signals[asset.stableID] else { return 0 }
        if isAliveClip(asset, context: context) { return 2 }
        return CoreDedupePolicy.isExperienceMoment(signal) ? 1 : 0
    }

    /// Does this clip get the experience seat at all, by aesthetic grade or by being
    /// alive? The gate on `greedySelect`'s duration bonus, a single term with no
    /// tiers.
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
        // Only a pool that is entirely scenery pays: a single person or clip means
        // something was happening, and shortening those loses real frames.
        return share < 0.12 ? 0.45 : 1
    }

    /// Repeated takes of one person from a static camera are not a memory. Video only,
    /// a single face and a stable frame together make a retake series; any one of them
    /// alone is ordinary.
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

    /// One sitting, by the clock and the map.
    ///
    /// The chain is `sittingChainGap`, measured from the end of a frame so that a
    /// clip's running time never counts as a pause. The place clause uses
    /// `occasionMergeMaximumKilometers`, the segmenter's bar for "the camera did not
    /// travel". A missing coordinate never breaks a chain: indoor frames often carry
    /// no GPS.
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

    /// Did the cast change, or did the camera just fire again? Inside one sitting,
    /// two frames of the same shot are a retake and collapse, while two frames where
    /// the people changed (somebody stepped in, the group re-formed) are two shots of
    /// one shoot and belong in one post.
    ///
    /// The test is the face count alone. Arrangement is not used: the same number of
    /// people shifting position is not a different shot.
    ///
    /// Every detected face counts, not only those past the life bar: in a wide shot
    /// five people may each be tiny. Detector jitter does not arise here, because
    /// this runs on dedupe survivors and unchanged pictures were collapsed before.
    ///
    /// A pair with nobody in either frame is never a cast change, so a landscape
    /// photographed twice is a retake.
    static func castChanged(
        _ lhs: AssetRecord,
        _ rhs: AssetRecord,
        context: PostGenerationContext
    ) -> Bool {
        castChanged(lhs, rhs, signals: context.signals)
    }

    /// The context-free form, so that the publication gate, which has no generation
    /// context, asks the same question as the mint.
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

    /// The sitting's frames split into shots, chronologically: a frame joins the shot
    /// in progress while the cast has not changed since that shot opened, and opens a
    /// new one when it has. Deliberately not a clustering, since a shoot is a
    /// sequence of set-ups read in order.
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

    /// A photoshoot is one post.
    ///
    /// Dedupe collapses a burst to the frames that differ, typically one per set-up
    /// (five people, then two). Those survivors are not competitors; they are the
    /// shoot. A pool is a shoot when it never leaves one sitting and holds at least
    /// two distinct shots, and every rule that would break up a pair as "not a story"
    /// asks this first. Retakes within a shot still collapse.
    ///
    /// Deliberately narrow: one sitting and cast evidence, no word lists or absolute
    /// counts. Ablate with `gen.photoshootLaw`.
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

    /// The context-free form, so that the mint and the gate cannot disagree about
    /// what a shoot is.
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

    /// Two good pictures of people, of one small moment, are one post of two pages.
    ///
    /// The three-frame floor keeps scraps from passing for a story. Two pictures of
    /// which each could have a page to itself are no scraps, and without this only one
    /// of them is ever shown. They have to differ: other people, or another scene by
    /// the distance that tells scenes apart, since the same smile ten minutes later is
    /// the same picture. Two frames of one sitting stay with `isPhotoshoot`, where the
    /// clock decides. Ablate with `gen.twoGoodPictures`.
    static func isGoodPair(
        _ pool: [AssetRecord],
        context: PostGenerationContext
    ) -> Bool {
        guard !RuleSwitches.isDisabled("gen.twoGoodPictures"), pool.count == 2,
              let one = context.signals[pool[0].stableID],
              let other = context.signals[pool[1].stableID],
              pool.allSatisfy({ asset in
                  FeedRanker.standsAlone(
                      asset, worth: context.worthinessByID[asset.stableID]
                  ) && carriesLife([asset], context: context)
              }) else { return false }
        let apart = abs(pool[0].creationDate.timeIntervalSince(pool[1].creationDate))
        guard apart > sittingChainGap,
              apart <= context.configuration.vignetteMaximumSpan,
              !SameShot.isSame(pool[0], pool[1], in: context.sameShot),
              let distance = ReplayMath.vectorDistance(
                  one.featureVector, other.featureVector
              ) else { return false }
        return castChanged(pool[0], pool[1], context: context)
            || distance > context.configuration.sceneGroupDistance
    }

    /// The combined face-rect spread of a video-dominated pool in which every frame
    /// holds exactly one face, the signature of one framing filmed over and over;
    /// `nil` when the pool does not have that shape. Two consumers:
    /// `isStaticRetakeSeries` refuses such pools a grouped telling (unless the camera
    /// never stopped), and ranking sinks the ones that ship anyway.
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
        // Two takes are already a retake series when both are video of one motionless
        // face.
        guard let spread = framingSpread(pool, signals: signals)
        else { return false }
        // Was the camera stopped between these, or running most of the time?
        //
        // The face-rect signature cannot tell a static camera from a tracking one:
        // filming a person while walking holds the face in the same place as repeated
        // arm's-length retakes do. Duty cycle separates them from metadata alone. A
        // retake series is separated by construction (shoot, stop, reposition), so
        // recording covers a small share of its span; a continuous experience is not.
        // Above one half the camera ran more than it was stopped, which is not a retake,
        // and the measure does not depend on library size.
        //
        // It is measured on the longest contiguous run, not the outer span: a day-scale
        // pool with clips from morning and afternoon is idle across its whole span
        // however continuously each part was filmed.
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
        // Differing backgrounds do not exempt a pool: a video-dominated run of one
        // motionless face is not a post however much the scene behind it changes.
        return spread < spreadFloor
    }

    /// Median pairwise feature distance of a set, or `nil` when the space cannot
    /// support the judgment (too few vectors, compact dimensions). In unit-vector
    /// Euclidean distance, duplicates are below 0.4, one occasion 0.4 to 0.8, and
    /// unrelated frames about 1.1.
    ///
    /// Aliveness shortens posts of frames with nobody in them, since a faceless pool
    /// is usually one subject shot repeatedly. When nearly every frame is its own
    /// scene (several different landmarks), the pool has earned its length anyway.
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

    /// May this frame be the page a post arrives on, and did the probe doubt it? The
    /// pure form of `PostGenerationContext`'s interest floor, so that ranking, which
    /// re-picks covers after generation, asks the identical question and cannot
    /// rotate an unsure frame to the front.
    static func pageAnchorVerdict(
        asset: AssetRecord,
        signal: VisionSignals,
        configuration: TuningConfiguration,
        worth: Double?
    ) -> (eligible: Bool, unsure: Bool) {
        let vouched = FeedRanker.standsAlone(asset, worth: worth)
        // A doubt about where a file came from is not settled by how good it looks; the
        // camera's own signature settles it.
        let unsure = CoreDedupePolicy.acquisitionVerdict(
            for: asset,
            signal: signal,
            configuration: configuration
        ) == .unsure && !(vouched && asset.provenance.standing == .attested)
        let eligible = !unsure
            && (vouched || signal.faceCount >= 1 || namesSomethingToLookAt(signal))
        return (eligible, unsure)
    }

    /// Nothing with writing on it covers a post while a clean sibling exists. The
    /// cover arrives without being chosen, and a frame with a caption burned across
    /// it makes the post read as a forward.
    ///
    /// This is a preference, not a wall: writing does not make a frame junk (the junk
    /// walls own that). The frame only goes second when the post has something else
    /// to open on; when every member carries writing, the post keeps its cover.
    ///
    /// The bar is the acquisition wall's own geometry
    /// (`CoreDedupePolicy.carriesWritingGeometry`), and a clip is polled across its
    /// sampled frames, because its top-level geometry is that of its prettiest frame,
    /// where an overlay is least likely. Behind `rank.coversPreferCleanFrames`.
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

    /// The pure form, for ranking's re-pick after generation.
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

    /// How much life a frame opens with: face count times total face area, at the
    /// library's own face bar; zero when nobody is in it. Count and area together,
    /// because one large face is a portrait and six specks are a stadium.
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

    /// The opener is chosen rather than inherited from capture order: whoever does
    /// not swipe sees only it.
    ///
    /// 1. A peopled frame always opens while one is eligible, extending
    ///    `coverIsClean` by one rung.
    /// 2. Within that field the most valuable frame opens: life (faces counted and
    ///    measured), then how well the frame is made. With nobody in any frame the
    ///    aesthetic decides.
    ///
    /// Rotation only: the opener moves to the front and the others keep the order the
    /// archetype gave them. `nil` when no member clears the interest floor, and the
    /// post is not built. With `gen.openerIsChosen` ablated, the first eligible clean
    /// frame opens.
    static func openerFirst(
        _ ordered: [AssetRecord],
        context: PostGenerationContext
    ) -> [AssetRecord]? {
        guard !ordered.isEmpty else { return nil }
        func eligible(_ asset: AssetRecord) -> Bool {
            context.pageAnchorEligible.contains(asset.stableID)
        }
        // The clean field first; any eligible member when the post has no clean one.
        var field = ordered.filter {
            eligible($0) && coverIsClean($0, context: context)
        }
        if field.isEmpty { field = ordered.filter(eligible) }
        guard let first = field.first else { return nil }
        var chosen = first
        if !RuleSwitches.isDisabled("gen.openerIsChosen") {
            let peopled = field.filter { openerLife($0, context: context) > 0 }
            let contenders = peopled.isEmpty ? field : peopled
            // Life first, then the frame's making, as a pair rather than a product: a
            // product would need a floor so that a zero-aesthetic frame did not lose its
            // life value. The aesthetic breaks ties, and decides alone when nobody is in any
            // frame.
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
                // Deterministic: the earlier frame keeps the seat.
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
        // One moment is not a story: a pair that never leaves one sitting
        // (`sittingChainGap`) is one instant photographed twice. Pixel distance cannot
        // tell such a pair from a real one; the clock can.
        //
        // Only pairs are refused, since a sitting may give a post up to three frames;
        // three-frame blobs are handled at the publication gate, where embeddings vote.
        // Refusing here is cheap: the cluster's hero lane is still offered and ships the
        // better frame, whereas a decline at the publication gate would delete the
        // moment. A hero never reaches this, and `thenAndNow` keeps its shape. Ablate
        // with `gen.scrapsNeverLead`.
        //
        // The exception is a photoshoot: a pair whose cast changed is two set-ups, not
        // one instant.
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
        // There is deliberately no minimum frame count for an all-download post: it
        // would cost real two-frame moments shared by friends, and junk pairs are
        // already handled by the probe at dedupe and by the lone-card bar.
        let ordered = order(
            chosen,
            archetype: archetype,
            variant: variant,
            seed: seed,
            context: context
        )
        // Nothing opens a post that cannot be a page: the first frame is the one the
        // reader lands on. The interest floor is enforced on the opener, not on
        // membership. The earliest member that clears it moves to the front and the rest
        // keep their order.
        //
        // A post with no member clearing the floor is refused only when the whole post
        // is one page. In a mosaic no tile is the page, a carousel's caption belongs to
        // the post, and refusing the tiled month grid would turn demotion back into
        // deletion; refusing those shapes loses good clusters without removing junk.
        // `assembly.carouselExemption` and `assembly.multiFrameExemption` switch those
        // exemptions off for comparison. The price is that a montage whose members all
        // fail the floor keeps its order. The one-frame case is already refused by
        // `filteredForLonePost` and is repeated here because other paths reach one
        // frame.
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
        return candidate(
            showing: selected, cluster: cluster, archetype: archetype,
            variant: variant, seed: seed, context: context
        )
    }

    /// One occasion with the pictures the last look chose for it, in their order. Asked
    /// for by the ranker, which knows what the finished feed leaves out and has no
    /// places, zones or labels to describe it with.
    ///
    /// `loved` are pictures nothing else here knows of (`DedupeResult.lovedAssetIDs`).
    static func telling(
        of event: CaptureEvent, with ids: [String], context: PostGenerationContext,
        loved: [String: AssetRecord] = [:]
    ) -> PostCandidate? {
        let chosen = ids.compactMap { context.assetsByID[$0] ?? loved[$0] }
        guard !chosen.isEmpty, chosen.count == ids.count else { return nil }
        // Too small for a page of its own, it still has room beside others.
        if chosen.count == 1,
           failsLonePostGeometry(chosen[0], context: context, aspectArm: false) { return nil }
        let cluster = ClusterCandidate(
            id: "\(event.id)\(FeedRanker.toldLast)\(ids.min()?.prefix(8) ?? "")",
            assetIDs: event.assetIDs,
            lens: .outing,
            confidence: 0.5,
            features: ClusterFeatures(),
            eventIDs: [event.id],
            claimsOccasion: true
        )
        return candidate(
            showing: chosen, cluster: cluster,
            archetype: chosen.count == 1 ? .heroShot : .montage, variant: 0,
            seed: ReplayMath.stableSeed(String(context.baseSeed), cluster.id),
            context: context
        )
    }

    private static func candidate(
        showing selected: [AssetRecord],
        cluster: ClusterCandidate,
        archetype: PostArchetype,
        variant: Int,
        seed: UInt64,
        context: PostGenerationContext
    ) -> PostCandidate {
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
        // Event provenance is a claim, and some clusters decline to make it.
        //
        // The bag builders (`day:*:uncovered-lone`, `day:*:uncovered`, `subject:*`,
        // `day:*:footnotes`, `month:*:footnotes`, `quarter:*:residue`) assemble frames
        // that share only a calendar bucket, and those that set `eventIDs = nil` must
        // not have it re-derived here. An aggregate that claims many events becomes a
        // hub in `budgetWall`'s union-find, welding unrelated occasions together, and
        // spends their spacing budget in `spreadRepetition`.
        //
        // `claimsOccasion == nil` still means "unknown, derive it", as for every lens
        // cluster. `REPLAY_DISABLE=generation.eventClaimHonesty` turns this off.
        //
        // Four of the six builders withdraw the claim. The two footnote bags keep it,
        // because `provenance.eventIDs` also drives exposure fatigue: a bag that pays
        // none would climb into the opening of the feed.
        let claimsOccasion = cluster.claimsOccasion ?? true
        let derived = context.events.isEmpty ? nil : context.eventIndex.holders
            .positions(holding: selectedIDs)
            .map { context.events[$0].id }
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
            // Computed here because this is the last stage that holds the `AssetRecord`s;
            // `drawnLayout` works on the spec alone.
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
        // Short posts suit ordinary moments, but length must follow depth: a rich
        // concert night told in six frames would read as the feed not caring. The length
        // stays a range, because a fixed target would make every re-telling draw the
        // same frames and leave refresh no new cut. See `proportional` for the bounds.
        func proportional(_ ceiling: Int) -> ClosedRange<Int> {
            let floor = max(2, min(storyFloor, 6))
            // Both bounds respect the ceiling, or a large pool would force a montage longer
            // than a carousel can be scrolled.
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

    static func greedySelect(
        count: Int,
        from allAssets: [AssetRecord],
        takes everyTake: [AssetRecord] = [],
        cluster: ClusterCandidate,
        archetype: PostArchetype,
        variant: Int,
        seed: UInt64,
        pinned: [AssetRecord] = [],
        context: PostGenerationContext
    ) -> [AssetRecord] {
        // The caller has already restricted this pool to assets above the quality floor
        // and sized `count` against it, so no starvation relaxation is needed. Pinned
        // anchors enter as already selected, so coverage and diversity repel lookalikes
        // of them.
        let pinnedIDs = Set(pinned.map(\.stableID))
        var pool = allAssets.filter { !pinnedIDs.contains($0.stableID) }

        // Near-duplicate collapse within a post: dedupe only collapses rapid captures,
        // and one subject can be photographed all afternoon. The threshold is relative
        // to the pool's own pairwise scale, so it holds in both the compact and the full
        // embedding space.
        let dupeThreshold: Double? = {
            let vectors = pool.prefix(40).compactMap {
                context.signals[$0.stableID]?.featureVector
            }.filter { !$0.isEmpty }
            guard vectors.count >= 4 else { return nil }
            // Distances only mean "same picture" in a space wide enough to discriminate;
            // low-dimensional vectors (synthetic fixtures, degraded adapters) put distinct
            // shots of one occasion almost on top of each other and must not collapse them.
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
            // 0.30 is duplicate territory in unit-vector space whatever the pool, so a pool
            // with a tiny median distance still collapses its takes. The relative term needs
            // a ceiling too: on a broad day pool `median * 0.5` would grow until this sweep
            // removed distinct moments rather than duplicates. Scene redundancy is
            // `capFramesPerScene`'s job after selection.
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
        // Which distinct scene each frame belongs to. The additive diversity term stops
        // discriminating once a post holds several scenes, so a ninth moment scores like
        // a better-lit third take of the first. An unrepresented scene therefore gets a
        // flat bonus large enough to beat any quality gap; once every scene is in, the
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
        // Two frames taken seconds apart need far less visual distance to be the same
        // picture than two taken an hour apart. Inside the rapid-sequence window the bar
        // widens to the lookalike radius; beyond it only the duplicate scale removes, so
        // distinct moments minutes apart survive.
        func sweepBar(_ threshold: Double, _ lhs: AssetRecord, _ rhs: AssetRecord) -> Double {
            let gap = abs(lhs.creationDate.timeIntervalSince(rhs.creationDate))
            guard gap <= context.configuration.burstMaximumGap else { return threshold }
            return max(threshold, context.configuration.dedupeDistance * 1.5)
        }
        // One shot, one seat: every drawn frame takes its other takes out of the pool at
        // once, so the seat goes to the next different picture and the post does not
        // ship a frame short after the page caps.
        let oneSeat = !RuleSwitches.isDisabled("gen.sameShotDraw")
        if oneSeat, !pinned.isEmpty {
            pool.removeAll { candidate in
                pinned.contains {
                    SameShot.isSame($0, candidate, in: context.sameShot)
                }
            }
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
                // A long video of a crowd or a performance is the most rewatchable thing from a
                // night out and exactly what the aesthetic model under-grades (dark, blurred,
                // loud). Duration carries the intent, so the term rises steeply with it, but the
                // knee is low enough that a fifteen-second clip counts too. A clip that is alive
                // rather than pretty gets the same bonus (see `isAliveClip`); gating this on the
                // aesthetic score would undo its purpose. The longest recording is separately
                // pinned as the post's anchor.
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
            var best = scored.sorted {
                $0.1 == $1.1 ? $0.0.stableID < $1.0.stableID : $0.1 > $1.1
            }.first!.0
            pool.removeAll { $0.stableID == best.stableID }
            if oneSeat {
                let takes = (everyTake.isEmpty ? pool : everyTake).filter {
                    $0.stableID != best.stableID && !pinnedIDs.contains($0.stableID)
                        && SameShot.isSame(best, $0, in: context.sameShot)
                }
                // The draw chose the shot by how much it adds to this post. Which take of it to
                // show is a separate question: the best one, unless one is a favourite, a source
                // or far sharper. An earlier variant may have used the best take, and a reader
                // who sees only this variant must still not get the second best.
                for take in takes
                where !SameShot.outranks(
                    best.stableID, take.stableID, in: context.sameShot
                ) {
                    if SameShot.outranks(
                        take.stableID, best.stableID, in: context.sameShot
                    ) || (take.mediaType == best.mediaType
                        && context.frameWorth(take.stableID)
                            > context.frameWorth(best.stableID)) { best = take }
                }
                let gone = Set(takes.map(\.stableID))
                pool.removeAll {
                    gone.contains($0.stableID)
                        || SameShot.isSame(best, $0, in: context.sameShot)
                }
            }
            selected.append(best)
            if let scene = sceneByAssetID[best.stableID] {
                representedScenes.insert(scene)
            }
            if let dupeThreshold,
               let bestVector = context.signals[best.stableID]?.featureVector,
               !bestVector.isEmpty {
                let dupes = pool.filter { candidate in
                    guard let vector = context.signals[candidate.stableID]?
                        .featureVector, !vector.isEmpty else { return false }
                    let distance = ReplayMath.vectorDistance(vector, bestVector)
                    let bar = sweepBar(dupeThreshold, candidate, best)
                    return distance.map { $0 < bar } ?? false
                }
                if !dupes.isEmpty {
                    let dupeIDs = Set(dupes.map(\.stableID))
                    pool.removeAll { dupeIDs.contains($0.stableID) }
                }
            }
        }
        // Collapsing duplicates may return fewer than asked; the caller shrinks the post
        // rather than padding it with lookalikes.
        return selected
    }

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

    /// Merges neighbouring chapters that look like the same thing. A night that
    /// changed rooms is several posts; a night that just kept going is one, however
    /// many frames it has.
    static func mergeSimilarChapters(
        _ chapters: [[AssetRecord]],
        context: PostGenerationContext
    ) -> [[AssetRecord]] {
        guard chapters.count >= 2 else { return chapters }
        // A pause the occasion itself calls long is a chapter boundary whatever the
        // frames look like: a concert, a match or a reception looks the same from first
        // frame to last, so a visual merge alone would fold the whole night into one
        // post. The bar comes from this occasion's own spacing, so it means the same for
        // a four-hour concert and a twenty-minute walk.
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
                // A merge may fold tellings but not kinds. A chapter that splits into two kinds
                // (match play and a posed group) can look like its neighbour, and in the union
                // the two may fall inside one sitting, where the guard folds them again. So if
                // the union reads as one kind while a side read as several, the boundary is a
                // kind boundary and the merge is refused. When the union still splits, merging
                // is free. Switch: `gen.mergeKeepsKinds` (under `gen.oneMintingLaw`).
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

    /// Would folding `right` into `left` destroy a partition one of them had? The
    /// union is asked first: if it still reads as several kinds, nothing is erased.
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

    /// The four things that change when a day moves on, measured between consecutive
    /// frames. A shutter pause alone finds few of the changes in a long day.
    ///
    /// An empty value (`nil`) means the channel cannot speak about this pair (no
    /// GPS, no embedding, no signal). A silent channel neither votes nor blocks; it
    /// is not evidence of sameness.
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

    /// The pool's own bar for one channel.
    ///
    /// Tukey's fence (Q3 + 1.5 IQR) suits a channel with a long tail, as `pause` and
    /// `move` are. It does not suit a bounded one: in the 768-d embedding space the
    /// `look` distance concentrates so much that the fence lies above the largest
    /// value the channel can produce, and the channel could never fire. So a channel
    /// with a tail gets the outlier fence, and one without gets the pool's own top
    /// quartile. Both are read from this pool; a channel whose values are all
    /// identical never fires, which keeps a uniform pool whole.
    static func poolFence(_ values: [Double?]) -> Double? {
        let present = values.compactMap { $0 }.sorted()
        guard present.count >= 4, let low = present.first,
              let high = present.last, high > low else { return nil }
        let quartileOne = ReplayMath.percentile(present, 0.25)
        let quartileThree = ReplayMath.percentile(present, 0.75)
        let outlierFence = quartileThree + 1.5 * (quartileThree - quartileOne)
        return outlierFence <= high ? outlierFence : quartileThree
    }

    /// The library's own idea of a real break, so that a pool cannot invent one out
    /// of its own noise. Spacing within events is what "still the same beat" looks
    /// like for this photographer. Events come from the segmenter; with none to read,
    /// the library's whole distribution of adjacent gaps answers instead.
    static func libraryBreakBars(
        events: [CaptureEvent], assets: [AssetRecord],
        assetsByID: [String: AssetRecord]
    ) -> (pause: Double, move: Double) {
        var gaps: [Double] = []
        var moves: [Double] = []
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
        let events = events.filter { $0.assetIDs.count >= 2 }
        if events.isEmpty {
            accumulate(assets)
        } else {
            for event in events {
                accumulate(event.assetIDs.compactMap { assetsByID[$0] })
            }
        }
        // With no spacing to read there is no bar, and nothing splits.
        let pause = gaps.isEmpty
            ? Double.infinity
            : ReplayMath.percentile(gaps, 0.5)
        let move = moves.isEmpty
            ? Double.infinity
            : ReplayMath.percentile(moves, 0.9)
        return (pause, move)
    }

    /// Great-circle metres. `nil` when either frame has no fix, which is why `move`
    /// may stay silent rather than read zero.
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

    /// How many people are in the frame, at the resolution a face detector can be
    /// trusted with: nobody, one or two, a crowd. The exact count wobbles from frame
    /// to frame; the band does not.
    static func peopleBand(
        _ asset: AssetRecord,
        bar: Double,
        context: PostGenerationContext
    ) -> Double? {
        guard let signal = context.signals[asset.stableID] else { return nil }
        let faces = signal.faceRects.filter { $0.width * $0.height >= bar }.count
        return faces == 0 ? 0 : (faces <= 2 ? 1 : 2)
    }

    /// Sub-scene chapters: splits one long occasion into the posts it supports.
    ///
    /// A seam is where the occasion changed, admitted two ways:
    ///
    ///   * one channel at an undeniable bar: a long pause needs no corroboration,
    ///     since a concert's arrival, set and encore look alike;
    ///   * two channels at the pool's own bar, on a pair that is already a real break
    ///     on the library's scale.
    ///
    /// Both bars are read from distributions, so a uniform pool stays one post and a
    /// varied one splits where it varied. `REPLAY_DISABLE=gen.subSceneChapters`
    /// returns the call site to the shutter-pause rule.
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
        let libraryBars = context.breakBars
        // The solo arm: a pause that is long in absolute terms and an outlier against
        // this occasion's own median spacing, so a slow photographer's normal pace never
        // reads as a seam.
        let poolMedianGap = ReplayMath.percentile(channels.pause, 0.5)
        let soloPauseBar = max(15 * 60, poolMedianGap * 8)

        // The undeniable bar decides precedence only; it adds no seam the two arms above
        // did not find.
        //
        // A gap that clears both the pool's own outlier fence and
        // `pauseUndeniableFactor` times the pool's median spacing is the day stopping.
        // Such a seam is taken first, is exempt from the ceiling, and answers to the
        // story floor rather than the chapter floor, so that the size and pacing limits
        // cannot discard every long break in a day. Near-duplicates still veto it.
        // Ablate with `gen.pauseUndeniable`.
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
            // (a) a real break on the library's scale.
            let realBreak = pause >= libraryBars.pause
                || (move.map { $0 >= libraryBars.move } ?? false)
            // (b) two channels calling it unusual for this pool.
            var votes = 0
            for name in channels.names {
                guard let fence = fences[name],
                      let value = channels.values(name)[offset],
                      value > fence else { continue }
                votes += 1
            }
            let undeniable = undeniableLive && pause >= undeniableBar
            // The two-channel evidence is weighed before the long pause alone. Otherwise
            // every strong seam that was also a long wait would count as "solo", and the
            // pacing cap would treat it as the weaker kind.
            if realBreak, votes >= 2 {
                seams.append((offset + 1, votes, false, undeniable, pause))
            } else if pause >= soloPauseBar {
                seams.append((offset + 1, 1, true, undeniable, pause))
            }
        }
        guard !seams.isEmpty else { return [] }

        // How many chapters the material can carry: never more than the frames fill at
        // the floor, never more than the pacing target wants (about one per `target`
        // frames), and never fewer than two when a seam was found, so that a ten-frame
        // afternoon can become its two halves.
        //
        // Strong seams are not allowed past the pacing target: the extra chapters strand
        // a few frames that then ship alone.
        let ceiling = max(
            2,
            min(
                chronological.count / max(1, minimum),
                chronological.count / max(1, target) + 1
            )
        )
        guard chronological.count / max(1, minimum) >= 2 else { return [] }
        // Strongest evidence first, so that when only a few cuts fit they are the ones
        // the day argued hardest for.
        var accepted: [Int] = []
        // The telling budget is the one cap nothing is exempt from. A day may be told
        // one to three times, and those tellings are cut from its beats: when the day
        // divides into more beats than it may tell, the weakest seams are dropped, which
        // merges adjacent beats and never welds a morning to an evening. So nothing
        // interleaves, by construction.
        // An afternoon of scanning old prints is no occasion but a box of them. There the
        // seams with the strongest evidence answer to the pacing ceiling alone.
        let tellings = max(2, context.configuration.occasionDayDisjointTellings)
        let isABoxOfPrints = chronological.allSatisfy { context.prints.contains($0.stableID) }
        let hardCap = isABoxOfPrints ? max(tellings, ceiling) : tellings
        let softCap = min(hardCap, max(2, ceiling))
        // Undeniable pauses first, longest first among them; then the strongest
        // evidence first, within the pacing ceiling and at the chapter floor.
        for seam in seams.sorted(by: {
            if $0.undeniable != $1.undeniable { return $0.undeniable }
            if $0.undeniable, $0.pause != $1.pause { return $0.pause > $1.pause }
            if $0.solo != $1.solo { return !$0.solo }
            return $0.votes == $1.votes ? $0.index < $1.index : $0.votes > $1.votes
        }) {
            let floorHere = seam.undeniable ? min(minimum, smallestStory) : minimum
            let cap = seam.undeniable ? hardCap : seam.solo ? min(softCap, tellings) : softCap
            guard accepted.count < cap - 1 else { continue }
            // Near-duplicates never straddle a seam, however long the pause between them.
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

    /// Unit-vector distance between two frames' embeddings, `nil` when either side
    /// has nothing to compare, which mid-pass is common.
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

    /// The face-area bar at the library's own scale, which decides whether a frame
    /// counts as having a person in it. A fixed share of the frame would read every
    /// stadium, stage or beach day, where people are far away, as scenery.
    ///
    /// The bar is the library's tenth percentile of detected face area, and it may
    /// only relax: a library shot in close-up must not raise it. An empty
    /// distribution changes nothing. Behind `gen.subSceneGates`. It is computed once
    /// at context build (`discoveredFaceAreaBar`), since it is read per asset inside
    /// per-variant loops.
    static func faceAreaBar(context: PostGenerationContext) -> Double {
        RuleSwitches.isDisabled("gen.subSceneGates")
            ? 0.01
            : context.discoveredFaceAreaBar
    }

    /// The chapter entry floor, read from the library: the median size of its
    /// tellings, held between four and six. A library of long shoots gets a higher
    /// floor than one of quick snatches. Behind `gen.subSceneGates`.
    ///
    /// Only events with at least 3 assets count as tellings: single and paired shots
    /// would pull every percentile down to 2. The median rather than the lower
    /// quartile, because a chapter smaller than a typical capture event is the tail
    /// of one, not a beat.
    static func chapterFloor(context: PostGenerationContext) -> Int {
        let typed = 6
        guard !RuleSwitches.isDisabled("gen.subSceneGates") else { return typed }
        let sizes = context.eventIndex
        // Too few tellings to judge: the hard minimum stands.
        guard sizes.tellable >= 8 else { return 4 }
        let median = Int(sizes.median.rounded())
        return min(max(4, median), typed)
    }

    /// The one entry floor: is this pool bigger than the tellings this library
    /// usually makes?
    ///
    /// This is not twice `chapterFloor`. That is a minimum taken at the median; entry
    /// asks whether a set is big, and doubling a minimum cuts ordinary afternoons
    /// into near-identical siblings. So entry doubles the upper quartile: a pool
    /// holding two of the largest quarter of tellings is very probably more than one.
    /// Same population as `chapterFloor` (events with at least 3 assets), and never
    /// below the chapter floor.
    static func chapterEntryFloor(context: PostGenerationContext) -> Int {
        let floor = chapterFloor(context: context)
        guard oneEntryFloorIsLive else { return 2 * floor }
        let sizes = context.eventIndex
        // Too few tellings to judge: twice the minimum stands.
        guard sizes.tellable >= 8 else { return 2 * floor }
        let upper = Int(sizes.upperQuartile.rounded())
        return 2 * max(floor, upper)
    }

    // MARK: - The one minting law

    /// The three places that ask "is this set big enough to be asked whether it is
    /// several posts?"
    enum PartEntrySite {
        /// A day's footnote bag: the strays a covered day left behind, which at
        /// chapterable size is an untold day.
        case footnoteBag
        /// One day of a trip, deciding whether to cut again at its own pauses.
        case tripDay
        /// A single rich occasion deciding whether it had beats in it.
        case occasion
    }

    /// The one entry question, answered the same way at all three sites by
    /// `chapterEntryFloor`. `REPLAY_DISABLE=gen.oneMintingLaw` restores the two
    /// legacy numbers that the footnote bag and the trip day use instead.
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

    /// The three arms of the one telling rule. Each has its own switch and also
    /// follows the master `gen.oneMintingLaw`. They are written as literal
    /// `isDisabled` calls because the registry test reads the tree for them.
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

    /// Seams propose, the merge corroborates: one expression for both sources.
    ///
    /// The merge runs after the seams, always. A look channel can fire between every
    /// other clip of one concert and cut a single evening into several
    /// near-identical chapters, and chapters pass the occasion walls by design, so
    /// the cutter is what limits the telling. A pause the occasion itself calls long
    /// keeps its boundary whatever the frames look like; chapters with no such pause
    /// and one look fold back together.
    ///
    /// Ablate the merge alone with `gen.chapterMergeCorroborates`. `legacyWithheld`
    /// lets the trip path skip the merge, as a control to compare against.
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

    /// Where a partitioned telling's chapters came from: the only thing on which the
    /// trip path and the occasion path differ.
    struct ChapterSource {
        /// The chapters in feed order, each already chronological.
        var chapters: [(key: String, value: [AssetRecord])]
        /// The pool the kind question is asked of when the cutter found no seam, as with
        /// one two-hour block.
        var wholePool: [AssetRecord]
        /// Which seed domain a whole-chapter unit draws its stable seed in.
        var seedDomain: String
        /// The seed key of the chapter at `index`.
        var seedKey: (Int, String) -> String
        /// How many tellings this source may pace out; `nil` is unpaced.
        var pacingCap: Int?
        /// Set only under `REPLAY_DISABLE=gen.oneMintingLaw` and only by the trip source:
        /// ship on one surviving telling, never ask an uncut pool for kinds, and offer no
        /// ride-along when a chapter overflows.
        var legacyForkBehaviour: Bool = false
    }

    /// The day of the trip each frame belongs to.
    ///
    /// A picture without a place, one a friend passed on, carries no clock of its
    /// own, and on the reader's clock at home an evening abroad can be the next
    /// morning already. Where the trip has pictures of that next day the evening
    /// would open their chapter, so it reads the clock of the frame nearest to it in
    /// time that has one. A day only passed-on pictures tell is a chapter of its own
    /// and stays one.
    ///
    /// And a day ends when people go to bed: what follows an evening past midnight, an hour
    /// apart at most, belongs to that evening. It has to be one occasion or one spot
    /// (`PostCoherence.isOneEvening`), and a night that goes on until the morning, on a
    /// flight or at work, is cut at midnight as before. So is one that would leave a next
    /// day too small to be told, or be too small itself.
    static func tripDays(
        _ pool: [AssetRecord], context: PostGenerationContext
    ) -> [String: String] {
        func day(_ asset: AssetRecord, _ fallback: TimeZone) -> String {
            let parts = ReplayMath.localComponents(
                asset.creationDate,
                timeZone: ReplayMath.timeZone(for: asset, fallback: fallback),
                components: [.year, .month, .day]
            )
            return String(
                format: "%04d-%02d-%02d",
                parts.year ?? 0, parts.month ?? 0, parts.day ?? 0
            )
        }
        let clocks = pool.filter {
            $0.timeZoneIdentifier.flatMap(TimeZone.init(identifier:)) != nil
        }
        var days: [String: String] = [:]
        /// The clock of a neighbour, where the picture has none.
        var zones: [String: TimeZone] = [:]
        for asset in pool { days[asset.stableID] = day(asset, context.deviceTimeZone) }
        let told = Set(clocks.compactMap { days[$0.stableID] })
        for asset in pool where told.contains(days[asset.stableID] ?? "") {
            func away(_ clock: AssetRecord) -> TimeInterval {
                abs(clock.creationDate.timeIntervalSince(asset.creationDate))
            }
            let nearest = clocks.min {
                let left = away($0), right = away($1)
                return left == right ? $0.stableID < $1.stableID : left < right
            }
            guard let nearest else { continue }
            zones[asset.stableID] = ReplayMath.timeZone(
                for: nearest, fallback: context.deviceTimeZone
            )
            days[asset.stableID] = day(asset, zones[asset.stableID] ?? context.deviceTimeZone)
        }
        guard !RuleSwitches.isDisabled("days.endInTheNight") else { return days }
        let ordered = pool.sorted {
            $0.creationDate == $1.creationDate
                ? $0.stableID < $1.stableID : $0.creationDate < $1.creationDate
        }
        func isMorning(_ asset: AssetRecord) -> Bool {
            let zone = zones[asset.stableID]
                ?? ReplayMath.timeZone(for: asset, fallback: context.deviceTimeZone)
            return ReplayMath.localComponents(
                asset.creationDate, timeZone: zone, components: [.hour]
            ).hour ?? 0 >= 5
        }
        func goesOn(_ from: AssetRecord, _ to: AssetRecord) -> Bool {
            if PostCoherence.isOneEvening(
                from.creationDate, from.coordinate, to.creationDate, to.coordinate
            ) { return true }
            return to.creationDate.timeIntervalSince(from.creationDate) <= PostCoherence.nightPause
                && [from, to].contains { $0.coordinate == nil }
                && !context.eventIndex.holders.positions(holding: [from.stableID])
                    .filter(context.eventIndex.holders.positions(holding: [to.stableID]).contains)
                    .isEmpty
        }
        for next in Set(days.values).sorted() {
            let own = ordered.filter { days[$0.stableID] == next }
            guard let first = own.first?.creationDate else { continue }
            /// The end of the evening before, and what goes on from it.
            var evening = ordered.filter {
                days[$0.stableID] ?? "" < next && $0.creationDate <= first
                    && first.timeIntervalSince($0.creationDate) <= PostCoherence.nightPause
            }
            guard let day = evening.last.flatMap({ days[$0.stableID] }) else { continue }
            var night: [AssetRecord] = []
            for asset in own where evening.reversed().contains(where: { goesOn($0, asset) }) {
                evening.append(asset)
                night.append(asset)
            }
            /// A day that made a post still has to make one, and so does the evening:
            /// otherwise the pictures left over are told nowhere.
            func isTold(_ count: Int) -> Bool { count >= smallestStory }
            let rest = own.count - night.count
            let whole = night.count + days.values.count { $0 == day }
            guard !isTold(own.count) || isTold(whole) && (rest == 0 || isTold(rest))
            else { continue }
            if !night.contains(where: isMorning) {
                for asset in night { days[asset.stableID] = day }
            }
        }
        return days
    }

    /// Source one: a trip's days, each cut again at its own pauses when it is big
    /// enough to carry several full chapters.
    ///
    /// One chapter per day of worthy material, not per event: a dense first day holds
    /// many capture events, and per-event chapters would use every chapter slot
    /// before the trip reached day two. A rich day is not automatically one post
    /// either, so it is cut again at its longest pauses, where its beats already are.
    private static func tripDayChapters(
        assets: [AssetRecord],
        storySelectable: [AssetRecord],
        clusterEventIDs: Set<String>,
        clusterID: String,
        context: PostGenerationContext
    ) -> ChapterSource? {
        let floor = max(2, context.configuration.minimumStoryAssets)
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
        let days = tripDays(pool, context: context)
        let chapters = Dictionary(grouping: pool) { days[$0.stableID] ?? "" }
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

    /// Source two: one rich occasion's own beats, cut at its longest pauses.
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

    /// The one minting loop. Both sources go through it.
    ///
    /// Chapters first, kinds within. A pause the library itself calls a break means
    /// the occasion changed, and kinds discovered across seams would weld the
    /// morning's group shots to the evening's, which also breaks the one-beat facts
    /// (venue, weekday, holiday; see `rederiveOccasionFactsForPart`).
    ///
    /// When the cutter found nothing, the whole pool is asked the kind question and
    /// its kinds are minted under `ch0`: a match day is often one block with posed
    /// photos interleaved among clips.
    ///
    /// A chapter that partitions is minted beside its kinds, and the ranker enforces
    /// that either the complete partition or the parent ships. Minting only the kinds
    /// would lose the occasion whenever one of them died downstream. See
    /// `kindsShipWholeOrNotAtAll`.
    ///
    /// `tripRecap` is deliberately not offered for a trip that chapters: a recap is
    /// one frame per moment, and beside its chapters it takes their place near the top
    /// of the feed. It belongs to the trip that did not chapter, in the archetype list
    /// below.
    private static func mintPartitionedTellings(
        cluster: ClusterCandidate,
        source: ChapterSource,
        exceptional: [AssetRecord],
        skipWorthiness: Bool,
        context: PostGenerationContext
    ) -> [PostCandidate] {
        let kindMinimum = kindFloor(context: context)
        var units: [KindMintUnit] = []
        /// The parent of every partitioned unit, kept as the fallback beside its kinds,
        /// minted after the units so that it never displaces one, and marked by having no
        /// `-kind` in its suffix, which is how the ranker recognises it. Held in its own
        /// list so that it takes none of the source's pacing.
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
            // Chapters are story siblings: one occasion told in parts. The sibling id
            // convention lets the ranker's occasion exclusivity, adjacency and semantic
            // cooldown pass them, so a rich night ships as several connected posts. Kinds
            // are named `:story-ch<k>-kind<j>`, the same shape to every consumer (see
            // `CandidateProvenance`).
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
            // A chapter exposes only its own events. With the whole occasion's list, the
            // first chapter to ship would mark every sibling's material as already seen.
            chapterCluster.eventIDs = context.eventIndex.holders
                .positions(holding: chapterCluster.assetIDs)
                .map { context.events[$0].id }
            // A chapter is the telling of an occasion, and it has just named which, so it
            // claims it explicitly.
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
            } else if !unit.suffix.contains("-kind"),
                      let picture = onePictureStory(
                          cluster: chapterCluster, assets: unit.assets, context: context
                      ) {
                results.append(picture)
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
        // A partition that produced a single telling is not a partition, and the
        // occasion is better served by its ordinary archetypes.
        let several = results.count >= 2
            || (source.legacyForkBehaviour && !results.isEmpty)
        guard several else { return [] }
        // Time-cut chapters are deterministic, so frames outside them could never ship
        // through any candidate. The ordinary variant cuts therefore ride along as
        // alternatives, and the ranker's asset-use and occasion budgets arbitrate.
        //
        // A whole-occasion cut outscores every chapter on depth, though, so they ride
        // only when a chapter is too big to be told in one post.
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

    /// The sitting rule's chain gap: a pause under three minutes is the same sitting.
    ///
    /// Named here because every rule about one sitting uses it (`capRapidSequences`,
    /// the guards in absorption and the wall's fold, `verdict.singleMomentPost`). It
    /// is not a knob, and a second number would drift from this one unnoticed.
    static let sittingChainGap: TimeInterval = 180

    /// One thing about to be minted as a `:story-` sibling: a temporal chapter, or
    /// one kind of a chapter. Both minting loops build this list first, so chapters
    /// and kinds take the same path, and with `gen.kindSplit` off the list is the
    /// chapter list itself.
    struct KindMintUnit {
        /// The id suffix after `":story-"` — `ch2` or `ch2-kind1`.
        var suffix: String
        /// Which seed domain this unit's `stableSeed` is drawn in.
        var seedDomain: String
        var seedKey: String
        var assets: [AssetRecord]
    }

    /// Whole or parent: the shipping contract of kind-split.
    ///
    /// A minted kind is not a shipped kind; kinds can die downstream like any other
    /// candidate (`duplicate-media-recipe`, `feed-asset-use-limit`). So the parent is
    /// minted beside its kinds, and the choice is made where what survives is known
    /// (`RankingPolicy` and `resolveKindPartitions`): per `(cluster, chapter)` group
    /// the feed ships either the complete partition or the parent, never a mix and
    /// never a half, and partial survival resolves back to the parent. The ranker's
    /// asset-use limits already stop a parent and its kinds from shipping together,
    /// since they are the same frames.
    ///
    /// Behind `rank.kindsShipWholeOrNotAtAll`; disabled, the parent is not minted and
    /// kinds simply replace it.
    static func kindsShipWholeOrNotAtAll() -> Bool {
        !RuleSwitches.isDisabled("rank.kindsShipWholeOrNotAtAll")
    }

    /// Never a half at the mint either, which the ranker cannot see. `makeCandidate`
    /// may refuse a kind (below the floor, emptied by `capPoseSessions`, or failing
    /// the page floor), and the surviving kinds would then look like a complete
    /// partition. So a group that could not draw every one of its kinds withdraws
    /// them all and leaves the parent, which is already beside them, to tell the
    /// occasion.
    ///
    /// This returns how many kinds each partition group was asked to mint, keyed by
    /// the id its candidates will wear, which `withdrawHalfPartitions` compares with
    /// what was drawn.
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

    /// The floor a drawn post must clear once the caps have taken their cut. It
    /// answers by archetype:
    ///
    /// * `heroShot`: 1. One frame is the point.
    /// * `thenAndNow`: 2. The comparison is the pair.
    /// * every story archetype: at least `storyPairFloor` (3), since two frames are a
    ///   comparison rather than a sequence; otherwise the ordinary shrunken floor,
    ///   which stops a rich pool from finishing as a scrap.
    ///
    /// A kind of a partition is a small unit by construction and never alone, so it
    /// gets relief from the shrunken floor: a kind cannot leave its occasion half
    /// told (`kindsShipWholeOrNotAtAll`), so at worst a thin kind makes the partition
    /// resolve back to the parent.
    ///
    /// Ablate the whole rule with `gen.scrapsNeverLead`, where the small answer is 2.
    /// Ablate the kind arm alone with `gen.kindPartitionDrawFloor`. Split out from
    /// the draw so that both arms of an ablation can be tested.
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

    /// How many times this pool's own median spacing a gap must be before the day is
    /// clearly over. Ten is a design constant, an order of magnitude; because it
    /// multiplies the pool's median it means the same for a fast and a slow
    /// photographer. Ablate the whole arm with `gen.pauseUndeniable`.
    static let pauseUndeniableFactor = 10.0

    /// Three is a design constant: the smallest number of frames that reads as a
    /// sequence rather than a comparison.
    static let storyPairFloor = 3

    /// The smallest a story may be anywhere in this file, ablation included.
    static var smallestStory: Int {
        RuleSwitches.isDisabled("gen.scrapsNeverLead") ? 2 : storyPairFloor
    }

    /// The pacing cap must not cut a partition in half.
    ///
    /// A trip day's tellings are paced by a cap, and a kind-split chapter spends two
    /// of those slots. If the cap landed inside a group, one kind would be dropped,
    /// `withdrawHalfPartitions` would then withdraw its sibling as well, and the
    /// occasion would fall back to its parent. So units are taken in order up to the
    /// cap, and when the cap lands mid-group the rest of that group comes with it.
    /// The overflow is bounded by one group's kind count and happens at most once per
    /// trip.
    ///
    /// Ablate with `gen.kindWholePartitionPacing`, which makes this `prefix(cap)`.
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
        /// The partition group of a unit, read from the suffix the same way the ranker
        /// reads it from a cluster id, so a unit and the candidate it becomes always
        /// agree.
        func group(_ unit: KindMintUnit) -> String? {
            RankingPolicy.kindPartitionGroup("\(cluster):story-\(unit.suffix)")
        }
        var taken = Array(units.prefix(cap))
        guard let boundary = group(units[cap - 1]) else { return taken }
        // Kinds of one chapter are minted consecutively, so the rest of a cut group is
        // the run that immediately follows.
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

    /// The smallest set that reads as its own post: the library's small capture
    /// event, not its typical telling.
    ///
    /// `chapterFloor` takes the median of tellable-event sizes, because a chapter
    /// smaller than a typical event is the tail of one. A kind is often exactly one
    /// event's worth (the posed photos before a game), so it takes the lower
    /// quartile, clamped to `[2, chapterFloor]`. The population is the same: events
    /// with at least 3 assets. With fewer than eight of them the library is too small
    /// to judge and the chapter floor stands.
    static func kindFloor(context: PostGenerationContext) -> Int {
        let ceiling = chapterFloor(context: context)
        let sizes = context.eventIndex
        guard sizes.tellable >= 8 else { return ceiling }
        let quartile = Int(sizes.lowerQuartile.rounded())
        return min(max(2, quartile), max(2, ceiling))
    }

    /// One cell of the kind space, on the one categorical channel used: the cast
    /// band. A cell is pure in it by construction, so the vote below compares two
    /// cells exactly, with no threshold. At most three exist.
    ///
    /// Form (photograph or clip) is deliberately not part of membership: a clip and
    /// a photograph of the same thing belong to the same post. Form decides how a
    /// post plays (`PagePacking`, the reel lock, `rank.spreadByForm` ordering).
    struct KindCell: Hashable, Comparable {
        /// `peopleBand`: 0 nobody, 1 one-or-two, 2 crowd.
        var band: Int

        var label: String { "(\(band))" }

        static func < (lhs: KindCell, rhs: KindCell) -> Bool {
            lhs.band < rhs.band
        }
    }

    /// Kind-split: within one occasion, a post should be one coherent kind of thing,
    /// so that posed group photos and game clips from one match become two posts.
    ///
    /// This is the sub-scene seam rule applied to composition instead of time.
    /// `subSceneChapters` asks where the day changed between adjacent frames; this
    /// asks how many different things the day was made of across all frames, without
    /// using the clock.
    ///
    /// A kind is a set of the unit's frames that the pool can tell apart from the
    /// rest on at least two independent channels, each with a threshold read from the
    /// pool's or the library's own distribution. One channel alone never splits
    /// (stage lights can set off the look channel between every other clip of one
    /// concert). A channel that cannot speak neither votes nor blocks. The channels
    /// are counted as votes, never combined into one metric: in the 768-d embedding
    /// space distance concentration makes a mixed metric useless.
    ///
    /// Returns `[]` for "one kind of thing, leave it whole", which every call site
    /// treats as no change. `REPLAY_DISABLE=gen.kindSplit` returns `[]` at once.
    ///
    /// Deterministic: the input is sorted by `(creationDate, stableID)`, dictionaries
    /// are read through sorted keys and there is no random number generator, so the
    /// result does not depend on the seed or on input order.
    static func kindPartitions(
        _ assets: [AssetRecord],
        minimum: Int,
        context: PostGenerationContext,
        cluster: String = ""
    ) -> [[AssetRecord]] {
        guard !RuleSwitches.isDisabled("gen.kindSplit") else { return [] }
        let floor = max(2, minimum)
        let chronological = assets.sorted(by: kindOrder)
        // Two kinds must both be able to reach the floor, or there is nothing to split.
        guard chronological.count >= 2 * floor else { return [] }

        // MARK: Step 1 — cells propose
        let faceBar = faceAreaBar(context: context)
        var cellMembers: [KindCell: [AssetRecord]] = [:]
        // A missing channel is not evidence of difference: a frame whose cast has not
        // been looked at yet founds nothing and waits for step 5.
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

        // Refusal R1, thin evidence: mid-pass most of a pool may be unscored, and a
        // partition drawn over the scored minority would be a claim about frames nobody
        // has looked at.
        guard 2 * spoken >= chronological.count else {
            trace("refused=R1")
            return []
        }
        // Refusal R2, nothing to tell apart: a uniform pool occupies one cell and stops
        // here, whatever the look channel might say.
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

        // The sittings of this unit, chained at the sitting rule's own gap. Used only by
        // the guard below, and built once because every pair asks the same question.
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

        /// Sitting separation, the guard on a split between adjacent cast bands.
        ///
        /// Cells that differ only in cast band and look can both be artifacts of one
        /// thing: the cast band wobbles when a friend steps into and out of frame, and
        /// the look fence collapses when near-duplicates make the spread tiny. The clock
        /// is independent of both. The unit is chained into sittings, and two cells that
        /// each put more than one frame into the same sitting are one thing seen twice.
        /// A single frame from either side does not count: it is the friend stepping
        /// into the last shot, where the band changes honestly. Cells that are disjoint
        /// in sittings are not affected. Ablate with `gen.kindSittingGuard`.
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

        // A pair with fewer than two votes folds (union-find): a fold moves frames and
        // never deletes them. Union-find is not vote-transitive, which is intended:
        // folds propagate, and folding too much only leaves the unit whole.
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
                // Form casts no vote; see `KindCell`.
                if cells[left].cell.band != cells[right].cell.band {
                    votes += 1
                    reasons.append("cast")
                }
                // The look vote counts only when both cells have enough vectors for a centroid
                // to mean anything, and then only past the pool's own fence over within-cell
                // pairs: a typical A-to-B pair must be an outlier by the standard of the pairs
                // inside each kind.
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
                // The sitting guard applies to every pair of adjacent cast bands, whatever their
                // form. The case it exists for is a band flap, a friend walking in and out of
                // frame, which moves between neighbouring rungs (nobody to one-or-two,
                // one-or-two to crowd). Nobody against a crowd is two rungs and does not happen
                // by accident (a team lining up for a photograph amid clips of an empty pitch),
                // so the guard stands down there. See `coOccupyASitting`.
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
        // Near-identical frames may never land in two posts, whatever their bands say.
        // Same radius as the chapter seams: the calibrated same-picture distance.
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
        // A kind below the floor moves its frames to the nearest kind: nothing is
        // dropped (the partition stays exact) and the rest of the split survives. When
        // no centroid can be computed for the victim, the host is the largest kind,
        // earliest first.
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
        // A cast-silent frame attaches to the kind it looks most like, or failing that
        // to the largest kind. It never founds a kind of its own.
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

        // Refusal R3: one kind left is not a partition.
        guard kinds.count >= 2 else {
            trace("refused=R3 folds=mountain:\(mountainFolds),floor:\(floorFolds)")
            return []
        }
        // The partition must be exact, and this is checked: a splitter that dropped or
        // duplicated a frame would quietly cost coverage.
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

    /// The canonical frame order, so every step of kind-split sorts the same way.
    private static func kindOrder(_ lhs: AssetRecord, _ rhs: AssetRecord) -> Bool {
        lhs.creationDate == rhs.creationDate
            ? lhs.stableID < rhs.stableID
            : lhs.creationDate < rhs.creationDate
    }

    /// Kinds are emitted, and ties broken, by earliest member.
    private static func kindEarliestFirst(
        _ lhs: [AssetRecord],
        _ rhs: [AssetRecord]
    ) -> Bool {
        guard let left = lhs.first else { return false }
        guard let right = rhs.first else { return true }
        return kindOrder(left, right)
    }

    /// Recap variety. `tripRecap`, `seasonRecap` and `thenAndNow` scale their entry
    /// count and frame range with the material, as montage does, instead of using
    /// fixed floors that a short trip or a sparse anniversary can never reach.
    /// Behind `gen.recapProportional`.
    ///
    /// (The range is `recapFrameRange`, below; `recapMomentFloor` is the floor.)

    /// The then-and-now pair bar, at the anniversary's own scale.
    ///
    /// `thenAndNowMaximumPairDistance` is a veto in near-duplicate units, and two
    /// photographs taken a year apart are never near-duplicates: in the 768-d
    /// embedding space no pair may clear it. So the bar becomes the lowest decile of
    /// the anniversary's own candidate pairs, and it may only relax the configured
    /// radius. The semantic gates (a recurring subject: people on both sides, or
    /// agreeing scene vocabulary) decide whether the closest pair is a real pair.
    static func thenAndNowPairBar(
        distances: [Double],
        configured: Double
    ) -> Double {
        guard distances.count >= 4 else { return configured }
        return max(configured, ReplayMath.percentile(distances, 0.1))
    }

    /// The moment floor of a recap. Four distinct moments is the smallest set that
    /// still reads as a whole trip, one frame each. It never rises past five, so that
    /// a library of long shoots cannot demand eight beats before a trip may be
    /// summarised.
    static func recapMomentFloor(storyFloor: Int) -> Int {
        max(4, min(storyFloor, 5))
    }

    /// A recap asks for a share of what qualified, as montage does, rather than a
    /// fixed eight to twelve.
    ///
    /// `seasonRecap` keeps the absolute range: a season is a bucket of occasions, so
    /// its recap claims a quarter of a year's tellings to show one frame from each. A
    /// trip recap claims only the trip it summarises.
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

    // Cuts a long occasion into contiguous chapters at its own longest pauses, which
    // is where it changed: walking to the venue, sitting down to eat. One chapter
    // (no split) unless every chapter clears the minimum, so a rich stretch is never
    // traded for stubs.
    //
    // Over-large chapters are not cut again on running order: the extra chapters
    // collide with burst posts on the one-use-per-asset rule and cost clips their
    // place in the feed.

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
        // A cut is offered only at a gap that is a real pause in absolute terms (fifteen
        // minutes; below that people are still in one beat) and an outlier against this
        // occasion's own median gap, so a slow, deliberate photographer's normal pace
        // never reads as a seam. `mergeSimilarChapters` is the second half of the
        // contract: a cut whose two sides still look alike is re-joined there.
        let sortedGapValues = gaps.map(\.gap).sorted()
        let medianGap = sortedGapValues[sortedGapValues.count / 2]
        let seamBar = max(15 * 60, medianGap * 8)
        // How many chapters the material can hold: never more than the frames can fill
        // at the floor, and never more than the pacing target plus one.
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
            // Near-duplicates never straddle a seam: similar frames on both sides of a pause
            // read as the same post twice. If a frame just before the cut is a lookalike of
            // a frame just after it, the pause is within one beat and the cut is refused.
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

    /// True when the frames flanking a proposed cut contain a lookalike pair across
    /// it, at the radius the caller passes in. Three frames each side: a straddling
    /// burst is adjacent to the cut by construction.
    private static func straddlesLookalikes(
        _ chronological: [AssetRecord],
        at cut: Int,
        context: PostGenerationContext
    ) -> Bool {
        // The radius means "same picture", not "same shutter window". `copyBars.look` is
        // too wide here: at that radius any two frames of one venue straddle and no long
        // occasion could be split. `dedupeDistance` is the calibrated same-picture
        // radius, so near-identical frames may not straddle a cut while different
        // photographs of one place may.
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
        // "The same subject years apart" is a claim about the pair, not about each
        // frame's quality: two unrelated best-of-year frames read as a random diptych.
        // Choose the cross-year pair that looks like the same subject, and when no pair
        // does, make no then-and-now at all. Each frame must also have a subject, so
        // frames with a utility top label are not eligible.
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
        // What this anniversary can offer, measured before any pair is judged against
        // it. See `thenAndNowPairBar`.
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
                // An unverifiable pair gets no benefit of the doubt: without vectors there is no
                // diptych.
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
                // The subject must recur: both frames show people, or the scene vocabulary
                // strongly agrees (the same dog). A sky beside a garden two years later is not a
                // then-and-now.
                let bothHavePeople = (oldSignal?.faceCount ?? 0) > 0
                    && (newSignal?.faceCount ?? 0) > 0
                guard bothHavePeople || labelAffinity >= 0.5 else { continue }
                // People on both sides alone would still pair a party with a cockpit. The frames
                // must share at least one label that names a subject, not only the presence of a
                // person.
                let genericLabels: Set<String> = [
                    "people", "adult", "child", "teen", "baby", "clothing",
                    "outdoor", "indoor", "land", "sky", "blue_sky", "cloudy",
                    "structure", "material", "textile", "plant",
                    "interior_room", "recreation", "light",
                    // Worn accessories describe the person too: a pair of glasses does not make two
                    // pictures the same subject.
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
        let striking = SceneWords.striking.union(["crowd", "night_sky"])
        // Objects the aesthetics model scores highly: fur, fabric, food, plants,
        // eyewear. A single frame led by one of these, with nobody in it at frame scale,
        // is a thing the camera recognised rather than a moment. Stories may contain
        // such frames; a post that is nothing else may not.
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
               !signal.hasSomebody(filling: 0.02) {
                return false
            }
            // A single frame is the whole post, so it gets the strictest screen and caption
            // checks: a match filmed off a television or a photographed notice can pass the
            // library-wide junk pass.
            if CoreDedupePolicy.isPhotographedScreen(signal) { return false }
            if (signal.textRegionCoverage ?? 0) >= 0.12 { return false }
            // A striking label is deliberately not required of a faceless hero: the label
            // vocabulary has no words for many real scenic moments. Scenic heroes are
            // governed by their event's worthiness instead.
            //
            // Video frames score systematically below stills on the aesthetics model, and a
            // clip someone chose to record is often the best single post a moment has, so it
            // gets its own bar. The bar is a fixed one, independent of the library; the
            // worthiness head is used for ordering (quality order, greedy quality), where it
            // beats the aesthetic score by a wide margin. A clip that qualifies through the
            // company in it skips the bar entirely (see `clipStandsAlone`).
            let standsAlone = clipStandsAlone(asset, context: context)
            let threshold = asset.mediaType == .video && asset.duration >= 3
                ? context.heroAestheticThreshold * 0.86
                : context.heroAestheticThreshold
            if !standsAlone, signal.aestheticScore < threshold { return false }
            // A faceless match clip, filmed off a screen or across a pitch, is never the
            // single frame that carries a memory.
            if asset.mediaType == .video,
               signal.sceneLabels.contains(where: {
                   ($0.label == "soccer" || $0.label == "ballgames")
                       && $0.confidence >= 0.6
               }),
               !signal.hasSomebody(filling: 0.018) {
                return false
            }
            let labels = Set(signal.sceneLabels.map(\.label))
            let hasRealFace = EventWorthiness.countsPeople(signal)
            return hasRealFace || standsAlone
                || !labels.isDisjoint(with: striking)
        }
    }

    static func frameKind(for archetype: PostArchetype) -> FrameKind {
        switch archetype {
        case .photoDump: return .gridCell
        case .seasonRecap: return .card4x5
        default: return .fullBleed9x16
        }
    }

    static func bestVideoTrim(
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
        // A fact about the post that the caption writer needs on every path.
        let spanSeconds = (assets.map(\.creationDate).max()?
            .timeIntervalSince(assets.map(\.creationDate).min() ?? .distantPast)) ?? 0
        if assets.count == 1 {
            // A single-image post narrates the image it shows: cluster themes describe the
            // whole day and can name subjects that are not in the frame.
            //
            // A label counts if it is top-ranked or confidently seen. Rank alone loses
            // scenery and subject words the classifier files under generic parents;
            // confidence alone loses a subject that never scores high. The speakable
            // allowlist already removes the background-object words that would make either
            // cut risky.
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
            // Most distinctive labels, not most frequent: by frequency, words a caption can
            // never say ("people", "adult", "outdoor") come first on every gathering. A
            // label earns its place by being in enough of the post's frames that the post is
            // of it, and is ranked by how rare it is across the library.
            var termCounts: [String: Int] = [:]
            var termConfidence: [String: Double] = [:]
            var termMaxConfidence: [String: Double] = [:]
            for asset in assets {
                guard let signal = context.signals[asset.stableID] else { continue }
                // All confident labels, not only the top few: the classifier often ranks
                // background materials above the subject. The floor, rarity and confidence terms
                // below filter the background.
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
            // Present in a clear plurality of frames, but not necessarily half: the
            // classifier misses the subject on some frames even of a single-subject post.
            let honestFloor = max(2, Int((Double(assets.count) * 0.4).rounded(.up)))
            var scored: [(String, Double)] = []
            for (label, count) in termCounts where count >= honestFloor {
                let rawDocuments: Int = context.labelDocumentCounts[label] ?? 1
                let documentCount = Double(max(1, rawDocuments))
                let share = Double(count) / Double(assets.count)
                let rarity = -Foundation.log(documentCount / libraryTotal)
                // Mean confidence keeps rarity honest. With rarity alone, a label that is rare
                // in the library but faint in every frame would outrank the subject the
                // classifier is sure about frame after frame.
                let meanConfidence = termConfidence[label, default: 0]
                    / Double(max(1, count))
                // A spoken label needs conviction, not only rarity: a rare but faint label is
                // the kind that headlines something untrue. The test uses the maximum
                // confidence, not the mean, because a real subject is clear in some frames while
                // a phantom label has no frame the classifier was sure about.
                guard termMaxConfidence[label, default: 0] >= 0.6 else { continue }
                scored.append((label, share * rarity * meanConfidence))
            }
            scored.sort { $0.1 == $1.1 ? $0.0 < $1.0 : $0.1 > $1.1 }
            var distinctive = Array(scored.prefix(6).map(\.0))
            // The cut must not squeeze out the only label a caption may say. Rarity ranks
            // machine words above a frequent subject, so if any speakable label qualified,
            // the best-scoring one leads.
            func speakable(_ label: String) -> Bool {
                SpeakableLabels.spoken[SpeakableLabels.readable(label)] != nil
            }
            if !distinctive.contains(where: speakable),
               let bestSpeakable = scored.first(where: { speakable($0.0) })?.0 {
                distinctive = [bestSpeakable] + distinctive.prefix(5)
            }
            if !distinctive.isEmpty {
                labels = Array(distinctive)
            } else if let theme = cluster.theme {
                // The theme describes the cluster; the caption speaks for the post. A theme
                // label that no frame of this post shows with confidence is not used.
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
        // What the post is of, so that copy can be about the occasion rather than the
        // calendar: the size of the gathering, a lone long clip against many stills,
        // after dark against afternoon.
        let peopleCount = assets
            .compactMap { context.signals[$0.stableID]?.faceCount }
            .max() ?? 0
        let videos = assets.filter { $0.mediaType == .video }
        // How big the biggest face is. A face count cannot say whether two faces fill
        // the frame or are two strangers far away.
        let largestFaceArea = assets
            .compactMap { context.signals[$0.stableID]?.faceRects }
            .flatMap { $0 }
            .map { $0.width * $0.height }
            .max() ?? 0
        // Faces in the frame the post opens on, which is the photograph the people claim
        // is drawn over. `assets` is already in delivered order here.
        let leadFaceCount = assets.first
            .flatMap { context.signals[$0.stableID]?.faceCount } ?? 0
        let favouriteCount = assets.filter(\.isFavorite).count
        // The most frames inside any three-minute window: the shape of someone taking a
        // picture again because the last one was wrong.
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
        // What the player will actually run. Every clip is trimmed to four seconds by
        // `bestVideoTrim`, so the source length would overstate it.
        let playedVideoSeconds = videos
            .map { min(4, max(0, $0.duration)) }
            .reduce(0, +)
        // How seldom the library has a day like this one, judged by the label a caption
        // would actually say: a post full of "structure" is not rare in any useful
        // sense.
        let subjectDayCount = labels
            .first(where: {
                SpeakableLabels.spoken[SpeakableLabels.readable($0)] != nil
            })
            .flatMap { context.labelDayCounts[$0] }
        // What this occasion prints about itself. Every frame is read, not only the
        // lead: `RecognizedTextGate` trusts a sign because it reads the same twice,
        // which is a claim about the whole post.
        let reading = RecognizedTextGate.read(
            frames: assets.map { asset in
                RecognizedTextGate.Frame(
                    lines: context.signals[asset.stableID]?.recognizedText ?? [],
                    // Text on a screen is somebody else's text: a document title, a lecture slide, a
                    // promo.
                    mayBeSpokenAbout: SavedContentProvenance.mayDescribe(asset)
                )
            }
        )
        let namedPlace = cluster.features.placeKey
            .flatMap { context.namedPlaces[$0] }
        // Where this happened, relative to everywhere else the library goes. A pin the
        // user named (`namedPlaces`, above) is still the best word available; this asks
        // what the library can answer without a name. See `PlaceIdentity`.
        let placeFacts = context.placeIdentity.facts(
            for: assets, deviceTimeZone: context.deviceTimeZone
        )
        let anchorDate = earliestAsset?.creationDate ?? context.referenceDate
        let zone = timeFacts.anchorZone
        // What the place is called. The same ladder is asked by every pass that changes
        // these frames. See `PlaceNamer`.
        let named = context.placeNamer?.name(for: assets)
        var inputs = CaptionInputs(
            startDate: anchorDate,
            endDate: latestAsset?.creationDate ?? context.referenceDate,
            // The season is a fact about the frames the post ships, derived from the same
            // anchor as the date facts. The cluster's own `features.season` is a placeholder
            // on every lens but season and trip.
            season: ReplayMath.season(
                for: anchorDate,
                timeZone: zone,
                latitude: earliestAsset?.coordinate?.latitude
            ).0,
            startTimeZoneIdentifier: timeFacts.startZoneIdentifier,
            endTimeZoneIdentifier: timeFacts.endZoneIdentifier,
            deviceTimeZoneIdentifier: earliestAsset?.journeyZone ?? context.deviceTimeZone.identifier,
            // The user's own pin wins, then a name read off a frame, then the gazetteer's
            // town. `placeWasRead` is only true for a name read from a picture.
            placeName: namedPlace ?? reading.placeName ?? named?.town,
            placeWasRead: namedPlace == nil && reading.placeName != nil,
            venueName: named?.venue,
            labels: labels,
            assetCount: assets.count,
            anniversaryYears: anniversaryYears,
            peopleCount: peopleCount,
            videoCount: videos.count,
            longestVideoSeconds: videos.map(\.duration).max() ?? 0,
            isAfterDark: timeFacts.isAfterDark,
            weekday: CaptionOccasionFacts.weekday(anchorDate, timeZone: zone),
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
            placeVisitDays: placeFacts?.visitDays,
            placeVisitCount: placeFacts?.visitCount,
            placeVisitOrdinal: placeFacts?.visitOrdinal,
            placeIsHome: placeFacts?.isHome ?? false,
            kilometresFromHome: placeFacts?.kilometresFromHome,
            placeIsFar: placeFacts?.isFar ?? false,
            placeFirstVisit: placeFacts?.firstVisit ?? false,
            placeEverReturned: placeFacts?.everReturned ?? false,
            placeHomecomingAfterDays: placeFacts?.homecomingAfterDays,
            dayWitness: CaptionOccasionFacts.witness(
                of: assets, zoneIdentifier: timeFacts.startZoneIdentifier, zone: zone,
                context: context
            )
        )
        inputs.dayWitness?.zones = timeFacts.zones
        if SavingSession.areAll(assets, in: context.savingSessions),
           !RuleSwitches.isDisabled("caption.savedDay") {
            inputs.savedIn = context.savingSessions
        } else {
            inputs.holiday = CaptionOccasionFacts.feast(of: inputs)
        }
        return inputs
    }

    // Weekday and holiday names come from `CaptionOccasionFacts`, because every pass
    // that re-cuts a post has to derive them again from the frames it is left with.
    // See the note on that type.

    private static func mood(
        for cluster: ClusterCandidate,
        selected: [AssetRecord],
        context: PostGenerationContext
    ) -> MusicMoodVector {
        // `features.season` is a placeholder on every lens but season and trip, so the
        // season is derived from the frames this post ships.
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
        return PostMood.mood(
            words: selected.map { asset in
                // A quarter of the words come with less, and those are guesses.
                (context.signals[asset.stableID]?.sceneLabels ?? [])
                    .filter { $0.confidence >= 0.3 }.map(\.label)
            },
            features: cluster.features,
            season: season,
            isHard: context.hardDays.isHard(selected.map(\.stableID))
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

/// Resolves the time zone and time-of-day facts a post's caption may claim.
/// Captions print dates, weekdays and dayparts, and each is resolved through a
/// time zone. Offline libraries make that hard in two ways:
///
///  * a geotagged frame's recorded identifier can be the importing machine's
///    zone, so its own GPS outranks it (`ReplayMath.captionTimeZoneIdentifier`);
///  * many frames carry no zone evidence at all, while a frame minutes away in
///    the same post or the same afternoon does, and serves as witness (`zones`).
///
/// Night wording is treated at post level: "after dark" is claimed only when
/// every member's local hour is in the night window (21:00-04:59) and no
/// geotagged member was shot with the sun above the horizon. At high latitudes in
/// summer the clock says late evening while the sky says day.
enum CaptionTimeResolver {
    struct Facts {
        var startZoneIdentifier: String?
        var endZoneIdentifier: String?
        var anchorZone: TimeZone
        var isAfterDark: Bool
        var hasFramePastMidnight: Bool
        /// `year * 100 + month` per member, chronological, in each member's local zone,
        /// so that a caption's month claim can be checked against every member.
        var memberLocalYearMonths: [Int]
        /// By the ID of the member. One that is missing goes by the phone's.
        var zones: [String: String]
    }

    /// - Parameter told: the zones of a post that was told before. Then nobody else is asked.
    static func resolve(
        members: [AssetRecord],
        deviceTimeZone: TimeZone,
        told: ((AssetRecord) -> String?)? = nil,
        neighborZoneIdentifier: (Date) -> String? = { _ in nil }
    ) -> Facts {
        let sorted = members.sorted {
            $0.creationDate == $1.creationDate
                ? $0.stableID < $1.stableID
                : $0.creationDate < $1.creationDate
        }

        let zones = told == nil ? zones(of: members, neighborZoneIdentifier: neighborZoneIdentifier) : [:]
        func zoneIdentifier(for asset: AssetRecord) -> String? {
            told.map { $0(asset) } ?? zones[asset.stableID]
        }

        func zone(for asset: AssetRecord) -> TimeZone {
            (zoneIdentifier(for: asset) ?? asset.journeyZone).flatMap(TimeZone.init(identifier:))
                ?? deviceTimeZone
        }

        var everyMemberAfterDark = !members.isEmpty
        var pastMidnight = false
        var sunUp = false
        // Whether the local clock is known for every member, or guessed.
        //
        // A darkness claim depends only on the local hour, and for an asset with no zone
        // of its own, no witness inside the post and no capture nearby that hour is not
        // known: it is `deviceTimeZone`, which is wherever the reader is now. The
        // solar-altitude test below needs a coordinate, which such frames lack. With no
        // evidence either way the post says nothing about night.
        var everyMemberHasZone = !members.isEmpty
        var memberYearMonths: [Int] = []
        memberYearMonths.reserveCapacity(members.count)
        for asset in sorted {
            if zoneIdentifier(for: asset) == nil { everyMemberHasZone = false }
            // A borrowed zone may date a frame but never darken it. A darkness claim also
            // needs the frame's `creationDate` to be a capture instant, and for a received
            // photo it is only when the file arrived. The clock is its own when the frame
            // carries a zone, when the metadata probe confirmed a camera, or when nothing
            // was probed and the frame is capture-sized (messenger transcodes are smaller).
            // A video keeps its clock either way.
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
            memberLocalYearMonths: memberYearMonths,
            zones: zones
        )
    }

    /// Longer than this between two pictures, and they are two sittings.
    private static let pause: TimeInterval = 3 * 3_600
    /// Then and now lie years apart, and the one says nothing about the other's clock.
    private static let lendsWithin: TimeInterval = 183 * 86_400

    /// The zone of each of these pictures. A sitting has one, and the surest witness any of
    /// its pictures has says which: a place in it, a place close by, the clock most of them
    /// name, then the nearest sitting of the post, then the neighbour. A picture with a place
    /// of its own keeps that one, so a flight has two.
    static func zones(
        of assets: [AssetRecord], neighborZoneIdentifier: (Date) -> String? = { _ in nil }
    ) -> [String: String] {
        let sorted = assets.sorted { ($0.creationDate, $0.stableID) < ($1.creationDate, $1.stableID) }
        var zones: [String: String] = [:]
        var sittings: [[AssetRecord]] = []
        for asset in sorted {
            zones[asset.stableID] = ReplayMath.placeTimeZoneIdentifier(for: asset)
            let last = sittings.last?.last?.creationDate
            if last.map({ asset.creationDate.timeIntervalSince($0) > pause }) ?? true { sittings.append([]) }
            sittings[sittings.count - 1].append(asset)
        }
        func nearest(_ known: [AssetRecord], to sitting: [AssetRecord], within reach: Double = .infinity) -> String? {
            known.compactMap { other in
                let gaps = sitting.map { abs($0.creationDate.timeIntervalSince(other.creationDate)) }
                return zones[other.stableID].map { (gaps.min() ?? .infinity, $0) }
            }.filter { $0.0 <= reach }.min { $0 < $1 }?.1
        }
        let places = sorted.filter { zones[$0.stableID] != nil }
        for sitting in sittings {
            let here = sitting.filter { zones[$0.stableID] != nil }
            guard here.count < sitting.count else { continue }
            let clocks = sitting.compactMap(\.headerClock)
            func named(_ clock: Int) -> Int { clocks.count { $0 == clock } }
            let shared = nearest(places, to: sitting, within: HeaderClock.reachInPost)
                ?? sitting.min { $0.awayFromPlace < $1.awayFromPlace }?.zoneOfPlaceBeside
                ?? clocks.max { named($0) < named($1) }.flatMap(HeaderClock.identifier(minutes:))
            for asset in sitting where zones[asset.stableID] == nil {
                zones[asset.stableID] = nearest(here, to: [asset]) ?? shared
            }
        }
        let known = sorted.filter { zones[$0.stableID] != nil }
        for sitting in sittings where zones[sitting[0].stableID] == nil {
            let zone = nearest(known, to: sitting, within: lendsWithin)
                ?? sitting.compactMap { neighborZoneIdentifier($0.creationDate) }.first
            for asset in sitting { zones[asset.stableID] = zone }
        }
        return zones
    }
}
