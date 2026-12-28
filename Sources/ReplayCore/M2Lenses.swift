import Foundation

public struct LensContext: Sendable {
    // `let`, not `var`: `assetsByID` and `sessionIDsByAssetID` are derived
    // from these at init, and a cached index next to a mutable source is a
    // stale-index trap.
    public let assets: [AssetRecord]
    public let sessions: [Session]
    /// Derived once, so lens builders do not rebuild it per cluster on every run.
    public let assetsByID: [String: AssetRecord]
    /// Sessions containing each asset, derived once for the same reason.
    public let sessionIDsByAssetID: [String: [String]]
    let sessionHolders: MembershipIndex
    /// The capture events the library segments into. The event lenses emit
    /// nothing without them.
    public var events: [CaptureEvent]
    public var signals: [String: VisionSignals]
    public var referenceDate: Date
    public var deviceTimeZone: TimeZone
    public var namedPlaces: [String: String]
    public var configuration: TuningConfiguration
    /// Pinned statistical population for percentile-calibrated lenses (hero
    /// eligibility); nil computes from the live context, the historical
    /// behavior. See `CalibrationPopulation`.
    public var calibration: CalibrationPopulation?

    public init(
        assets: [AssetRecord],
        sessions: [Session],
        events: [CaptureEvent] = [],
        signals: [String: VisionSignals] = [:],
        referenceDate: Date = Date(),
        deviceTimeZone: TimeZone = .current,
        namedPlaces: [String: String] = [:],
        configuration: TuningConfiguration = .default,
        calibration: CalibrationPopulation? = nil
    ) {
        self.assets = assets
        self.sessions = sessions
        // Traps on duplicate stableIDs, deliberately — the per-cluster map
        // this replaces used `uniqueKeysWithValues` too, and a silent
        // last-wins merge here would hide a real identity bug.
        assetsByID = Dictionary(
            uniqueKeysWithValues: assets.map { ($0.stableID, $0) }
        )
        var sessionIndex: [String: [String]] = [:]
        for session in sessions {
            for assetID in session.assetIDs {
                sessionIndex[assetID, default: []].append(session.id)
            }
        }
        sessionIDsByAssetID = sessionIndex
        sessionHolders = MembershipIndex(sessions.lazy.map(\.assetIDs))
        self.events = events
        self.signals = signals
        self.referenceDate = referenceDate
        self.deviceTimeZone = deviceTimeZone
        self.namedPlaces = namedPlaces
        self.configuration = configuration
        self.calibration = calibration
    }

    /// The events whose date says when that was. Old prints are in no trip, season or
    /// anniversary of the day on which they were scanned.
    var datedEvents: [CaptureEvent] { events.filter { !$0.isOfPrints } }
}

/// A lens is deliberately just a pure scan over an immutable library context.
/// Adding a new lens does not require changing the engine or any downstream type.
public protocol ReplayLens: Sendable {
    var lensType: LensType { get }
    func discover(in context: LensContext) -> [ClusterCandidate]
}

public struct LensEngine: Sendable {
    private let lenses: [any ReplayLens]

    public init(lenses: [any ReplayLens]) {
        self.lenses = lenses
    }

    public func discover(in context: LensContext) -> [ClusterCandidate] {
        lenses
            .flatMap { $0.discover(in: context) }
            .sorted {
                if $0.confidence != $1.confidence { return $0.confidence > $1.confidence }
                if $0.lens.rawValue != $1.lens.rawValue {
                    return $0.lens.rawValue < $1.lens.rawValue
                }
                return $0.id < $1.id
            }
    }
}

public struct HeroLens: ReplayLens {
    public let lensType: LensType = .hero

    public init() {}

    /// Hero eligibility is intentionally exceptional: top-decile aesthetics and
    /// either a face or a striking scene cue. It runs once signals are available.
    /// A second pass nominates each worthy event's best qualified frame at a
    /// median-quality bar: a moment the library deems worth remembering should
    /// reach the ranker even when no frame is portfolio-grade — occasion
    /// exclusivity ensures these only ship for otherwise-untold events.
    public func discover(in context: LensContext) -> [ClusterCandidate] {
        // Percentile anchors read the pinned calibration when one is set —
        // hero eligibility must not depend on how much of the library
        // happens to be scored (see CalibrationPopulation).
        let scores = context.calibration?.aestheticScores
            ?? context.assets.compactMap { context.signals[$0.stableID]?.aestheticScore }
        guard !scores.isEmpty else { return [] }
        let threshold = ReplayMath.percentile(
            scores,
            context.configuration.heroAestheticPercentile
        )
        let medianQuality = ReplayMath.percentile(scores, 0.5)
        // A moment the library rates worth remembering does not have to be a
        // median-quality frame to be the only record of itself: two figures on
        // the moss at 0.69 and a rooftop panorama at 0.75 both sat under the
        // median and left their days empty.
        let momentQuality = min(
            ReplayMath.percentile(scores, 0.35),
            ReplayMath.percentile(scores, 0.5) * 0.85
        )
        var sessionByAssetID: [String: Session] = [:]
        for session in context.sessions {
            for assetID in session.assetIDs {
                sessionByAssetID[assetID] = session
            }
        }
        let strikingLabels = SceneWords.striking
        // Pet and fabric close-ups score beautifully and mean nothing: the
        // aesthetic model loves fur and texture. Without a face in frame they
        // are documentation of a subject, not a moment worth its own post.
        // Heroes are stricter than stories about animals. A wildlife encounter arrives
        // as several frames, so the story path carries it; a single faceless animal
        // frame is usually the pet on the sofa.
        let subjectOnlyLabels: Set<String> = [
            "animal", "mammal", "canine", "dog", "cat", "pet",
            "material", "textile", "bedding", "food", "tableware", "utensil",
            "cutlery", "dish", "meal", "dessert", "cord", "container",
            "footwear", "shoes",
            "plant", "decorative_plant", "furniture", "housewares",
            "eyeglasses", "optical_equipment"
        ]
        func isSubjectDocumentation(_ signal: VisionSignals) -> Bool {
            guard let top = signal.sceneLabels.first else { return false }
            let label = top.label.lowercased()
            guard subjectOnlyLabels.contains(label) else { return false }
            // A person in the frame rescues a subject shot only when the
            // person is actually the subject: someone at frame scale, not a
            // reflection or a face across the room behind the whisk. Portraits
            // whose leading label is the eyewear rather than the person are
            // the camera describing an object it recognised, not a moment.
            return !signal.hasSomebody(filling: 0.02)
        }
        func qualifies(_ signal: VisionSignals, bar: Double) -> Bool {
            guard !signal.isUtility, signal.aestheticScore >= bar,
                  !isSubjectDocumentation(signal) else {
                return false
            }
            let labels = Set(
                signal.sceneLabels
                    .filter {
                        $0.confidence
                            >= context.configuration.heroMinimumLabelConfidence
                    }
                    .map(\.label)
            )
            return signal.faceCount > 0
                || !labels.isDisjoint(with: strikingLabels)
                || CoreDedupePolicy.isExperienceMoment(signal)
        }
        var clusters: [ClusterCandidate] = []
        var nominated: Set<String> = []
        // An event that is one person re-recording the same take yields no
        // hero: its "best frame" is a portrait against the same blank wall
        // a retake montage is made of. Both nomination passes honor this.
        var retakeAssetIDs: Set<String> = []
        let assetByID = Dictionary(
            uniqueKeysWithValues: context.assets.map { ($0.stableID, $0) }
        )
        for event in context.events {
            let members = event.assetIDs.compactMap { assetByID[$0] }
            if PostCandidateGenerator.isStaticRetakeSeries(
                members,
                signals: context.signals,
                spreadFloor: context.configuration.retakeFaceRectSpread
            ) {
                retakeAssetIDs.formUnion(event.assetIDs)
            }
        }
        for asset in context.assets {
            guard let signal = context.signals[asset.stableID],
                  !retakeAssetIDs.contains(asset.stableID),
                  qualifies(signal, bar: threshold) else { continue }
            nominated.insert(asset.stableID)
            clusters.append(
                LensFeatureBuilder.cluster(
                    id: "hero:\(asset.stableID)",
                    assets: [asset],
                    sourceSessions: sessionByAssetID[asset.stableID].map { [$0] } ?? [],
                    lens: lensType,
                    confidence: ReplayMath.clamp01(0.58 + signal.aestheticScore * 0.42),
                    context: context
                )
            )
        }
        let assetsByID = Dictionary(
            uniqueKeysWithValues: context.assets.map { ($0.stableID, $0) }
        )
        for event in context.events
        where event.worthiness >= context.configuration.minimumPostWorthiness {
            // A moment the library rates highly gets its best frame minted
            // whatever the frame's aesthetics: a lone certificate photo with
            // the family, a newborn held up to the camera, two figures on the
            // moss — all scored below the median bar and left their day with
            // no post at all. Occasion exclusivity and hero suppression drop
            // these the moment a real story exists for the same moment.
            let strongMoment = event.worthiness >= 0.45
            let bar = strongMoment ? 0 : medianQuality
            let best = event.assetIDs
                .compactMap { id -> (AssetRecord, VisionSignals)? in
                    guard let asset = assetsByID[id],
                          !retakeAssetIDs.contains(id),
                          let signal = context.signals[id],
                          strongMoment
                              ? (!signal.isUtility
                                 && !isSubjectDocumentation(signal)
                                 && (signal.faceCount > 0
                                     || signal.aestheticScore >= momentQuality))
                              : qualifies(signal, bar: bar) else { return nil }
                    return (asset, signal)
                }
                .max { $0.1.aestheticScore < $1.1.aestheticScore }
            guard let (asset, signal) = best,
                  !nominated.contains(asset.stableID) else { continue }
            nominated.insert(asset.stableID)
            clusters.append(
                LensFeatureBuilder.cluster(
                    id: "hero:\(asset.stableID)",
                    assets: [asset],
                    sourceSessions: sessionByAssetID[asset.stableID].map { [$0] } ?? [],
                    lens: lensType,
                    confidence: ReplayMath.clamp01(0.48 + signal.aestheticScore * 0.42),
                    context: context
                )
            )
        }
        return clusters
    }
}

public struct BurstStoryLens: ReplayLens {
    public let lensType: LensType = .burstStory

    public init() {}

    /// Explicit burst identifiers always group. Otherwise at least three assets
    /// captured no more than the configured rapid gap apart form one moment.
    public func discover(in context: LensContext) -> [ClusterCandidate] {
        let assetsByID = Dictionary(uniqueKeysWithValues: context.assets.map { ($0.stableID, $0) })
        let prints = Set(context.events.filter(\.isOfPrints).flatMap(\.assetIDs))
        var groups: [[AssetRecord]] = Dictionary(
            grouping: context.assets.filter { $0.burstID != nil },
            by: { $0.burstID! }
        ).values.filter { $0.count >= 2 }.map { burst in
            // In the order they were taken: which of two bursts of one minute is called
            // the second may not hang on the order a dictionary gives them out in.
            (first: burst.map { ($0.creationDate, $0.stableID) }.min { $0 < $1 }!, burst: burst)
        }.sorted { $0.first < $1.first }.map(\.burst)

        for session in context.sessions {
            let assets = session.assetIDs.compactMap { assetsByID[$0] }.sorted {
                $0.creationDate == $1.creationDate
                    ? $0.stableID < $1.stableID
                    : $0.creationDate < $1.creationDate
            }
            var run: [AssetRecord] = []
            for asset in assets {
                if let previous = run.last,
                   asset.creationDate.timeIntervalSince(previous.creationDate)
                    > context.configuration.burstMaximumGap
                    || prints.contains(asset.stableID) != prints.contains(previous.stableID) {
                    if run.count >= 3 { groups.append(run) }
                    run.removeAll(keepingCapacity: true)
                }
                run.append(asset)
            }
            if run.count >= 3 { groups.append(run) }
        }

        var seen: Set<String> = []
        var seenAnchors: [String: Int] = [:]
        return groups.compactMap { rawGroup in
            let group = rawGroup.sorted {
                $0.creationDate == $1.creationDate
                    ? $0.stableID < $1.stableID
                    : $0.creationDate < $1.creationDate
            }
            let signature = group.map(\.stableID).joined(separator: ",")
            guard seen.insert(signature).inserted else { return nil }
            let explicit = group.allSatisfy {
                $0.burstID != nil && $0.burstID == group.first?.burstID
            }
            // A burst is anchored by its opening minute — metadata, and
            // tolerant of its literal first frame being junked mid-stream,
            // where a membership hash renames the burst on every verdict.
            // Two bursts sharing a minute get chronological suffixes
            // (groups arrive time-ordered).
            var anchor = group.first.map {
                String(Int($0.creationDate.timeIntervalSince1970 / 60), radix: 36)
            } ?? "?"
            let anchorCount = seenAnchors[anchor, default: 0] + 1
            seenAnchors[anchor] = anchorCount
            if anchorCount > 1 { anchor += "-\(anchorCount)" }
            return LensFeatureBuilder.cluster(
                id: "burst:\(anchor)",
                assets: group,
                sourceSessions: LensFeatureBuilder.sessions(containing: group, in: context),
                lens: lensType,
                confidence: ReplayMath.clamp01(
                    (explicit ? 0.72 : 0.56) + min(0.24, Double(group.count) * 0.025)
                ),
                context: context
            )
        }
    }
}

private enum LensFeatureBuilder {
    static func cluster(
        id: String,
        assets unsortedAssets: [AssetRecord],
        sourceSessions: [Session],
        lens: LensType,
        confidence: Double,
        context: LensContext
    ) -> ClusterCandidate {
        let assets = Dictionary(grouping: unsortedAssets, by: \.stableID)
            .compactMap { $0.value.first }
            .sorted {
                $0.creationDate == $1.creationDate
                    ? $0.stableID < $1.stableID
                    : $0.creationDate < $1.creationDate
            }
        let start = assets.first?.creationDate ?? context.referenceDate
        let end = assets.last?.creationDate ?? start
        var histogram = Array(repeating: 0, count: 24)
        var faceAssets = 0
        var videos = 0
        var placeCounts: [String: Int] = [:]
        for asset in assets {
            let zone = ReplayMath.timeZone(for: asset, fallback: context.deviceTimeZone)
            let hour = ReplayMath.localComponents(
                asset.creationDate,
                timeZone: zone,
                components: [.hour]
            ).hour ?? 12
            histogram[min(23, max(0, hour))] += 1
            if context.signals[asset.stableID]?.faceCount ?? 0 > 0 { faceAssets += 1 }
            if asset.mediaType == .video { videos += 1 }
            if let coordinate = asset.coordinate {
                let key = ReplayMath.placeKey(
                    for: coordinate,
                    gridDegrees: context.configuration.placeGridDegrees
                )
                placeCounts[key, default: 0] += 1
            }
        }
        let zone = assets.first.map {
            ReplayMath.timeZone(for: $0, fallback: context.deviceTimeZone)
        } ?? context.deviceTimeZone
        let seasonValue = ReplayMath.season(
            for: start,
            timeZone: zone,
            latitude: assets.first?.coordinate?.latitude
        )
        let inferredPlace = placeCounts.sorted {
            $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value
        }.first?.key
        let span = max(0, end.timeIntervalSince(start))
        let hours = max(1, span / 3_600)
        let features = ClusterFeatures(
            span: span,
            pace: Double(assets.count) / hours,
            localHourHistogram: histogram,
            season: seasonValue.0,
            seasonYear: seasonValue.1,
            peopleDensity: Double(faceAssets) / Double(max(1, assets.count)),
            videoShare: Double(videos) / Double(max(1, assets.count)),
            placeKey: inferredPlace
        )
        return ClusterCandidate(
            id: id,
            assetIDs: assets.map(\.stableID),
            lens: lens,
            confidence: confidence,
            features: features,
            sourceSessionIDs: sourceSessions.map(\.id).sorted()
        )
    }

    static func sessions(containing assets: [AssetRecord], in context: LensContext) -> [Session] {
        context.sessionHolders.positions(holding: assets.lazy.map(\.stableID))
            .map { context.sessions[$0] }
    }
}
