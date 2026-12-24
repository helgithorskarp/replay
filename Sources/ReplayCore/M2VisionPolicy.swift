import Foundation

public struct VisionPromiseRequest: Codable, Hashable, Sendable {
    public var clusterID: String
    public var lens: LensType
    public var promiseScore: Double
    public var components: [String: Double]
    public var assetIDs: [String]

    public init(
        clusterID: String,
        lens: LensType,
        promiseScore: Double,
        components: [String: Double],
        assetIDs: [String]
    ) {
        self.clusterID = clusterID
        self.lens = lens
        self.promiseScore = promiseScore
        self.components = components
        self.assetIDs = assetIDs
    }
}

public struct VisionPromisePlan: Codable, Hashable, Sendable {
    public var requests: [VisionPromiseRequest]
    /// Globally deduplicated decode order for the App adapter.
    public var orderedAssetIDs: [String]
    public var deferredClusterIDs: [String]

    public init(
        requests: [VisionPromiseRequest],
        orderedAssetIDs: [String],
        deferredClusterIDs: [String]
    ) {
        self.requests = requests
        self.orderedAssetIDs = orderedAssetIDs
        self.deferredClusterIDs = deferredClusterIDs
    }
}

public enum VisionPromisePrioritizer {
    /// The pause that ends a moment, learned from this roll's own rhythm.
    ///
    /// Deliberately the same statistic `EventSegmenter.adaptiveEventGap` uses
    /// — percentile of observed inter-frame gaps, scaled, clamped to
    /// [eventMinimumGap, sessionTimeGap] — because the scoring plan and the
    /// segmenter should not disagree about where one occasion stops. The
    /// segmenter learns it per session, from wall-clock dates it has already
    /// resolved; this runs before any of that exists, so it reads capture
    /// order over the whole library. Same shape, same knobs, one idea.
    ///
    /// A roll with too few observations to learn from falls back to the
    /// session boundary, which is what the segmenter does too.
    static func learnedMomentGap(
        assets: [AssetRecord],
        configuration: TuningConfiguration
    ) -> TimeInterval {
        let ceiling = max(configuration.eventMinimumGap, configuration.sessionTimeGap)
        let ordered = assets.map(\.creationDate).sorted()
        guard ordered.count > 1 else { return ceiling }
        var gaps: [Double] = []
        gaps.reserveCapacity(ordered.count - 1)
        for index in 1..<ordered.count {
            let gap = ordered[index].timeIntervalSince(ordered[index - 1])
            // A same-second burst says nothing about the pause between
            // occasions, and a gap that spans a session is a different
            // question entirely.
            if gap >= 1, gap <= ceiling { gaps.append(gap) }
        }
        guard gaps.count >= 24 else { return ceiling }
        let seed = ReplayMath.percentile(
            gaps, ReplayMath.clamp01(configuration.eventGapPercentile)
        )
        let scaled = seed * max(1, configuration.eventGapMultiplier)
        return min(ceiling, max(configuration.eventMinimumGap, scaled))
    }

    /// Ranks cheap metadata candidates before any decode, then emits them
    /// INTERLEAVED: chunks round-robin across era buckets, highest-promise
    /// cluster within each bucket, low-discrepancy order within a cluster.
    ///
    /// The first shipped plan emitted whole clusters sequentially, oldest
    /// frame first inside each — so the single biggest cluster (someone's
    /// home) ate the entire opening of the scoring order, starting at its
    /// oldest era. On the measured roll that made the first 400 scored
    /// assets 33% one pet and the mid-index feed a portrait of 2022.
    /// Interleaving makes every prefix of the plan a miniature of the roll:
    /// each round visits every era, each visit spends one chunk on that
    /// era's most promising remaining cluster, and no cluster — however
    /// large — can outrun the rotation.
    public static func plan(
        clusters: [ClusterCandidate],
        assets: [AssetRecord],
        referenceDate: Date,
        alreadyScoredAssetIDs: Set<String> = [],
        assetBudget: Int? = nil,
        configuration: TuningConfiguration = .default,
        frontloadAssetIDs: [String] = []
    ) -> VisionPromisePlan {
        let assetsByID = Dictionary(uniqueKeysWithValues: assets.map { ($0.stableID, $0) })
        let maximumSize = max(1, clusters.map(\.assetIDs.count).max() ?? 1)
        let budget = max(0, assetBudget ?? Int.max)
        let weights = configuration.visionPromiseWeights

        let scored: [(cluster: ClusterCandidate, score: Double, components: [String: Double])] =
            clusters.map { cluster in
                let clusterAssets = cluster.assetIDs.compactMap { assetsByID[$0] }
                let size = log1p(Double(cluster.assetIDs.count)) / log1p(Double(maximumSize))
                let months = Set(clusterAssets.map {
                    ReplayMath.monthKey(for: $0, fallback: .gmt)
                }).count
                let temporalSpread = min(1, Double(months) / 6)
                let newestDate = clusterAssets.map(\.creationDate).max() ?? referenceDate
                let ageYears = max(0, referenceDate.timeIntervalSince(newestDate))
                    / (365.25 * 24 * 60 * 60)
                let recency = exp(-ageYears / 8)
                // A moment already part-scored is a debt the plan owes itself.
                // See `VisionPromiseWeights.completion`: below the readiness
                // gate a half-told moment is not half a post, it is no post,
                // and every frame already decoded for it is spent for nothing.
                // Finishing it is also the cheapest post available — the
                // remainder of a 3-frame moment is two decodes, where a fresh
                // moment is three.
                let unscored = cluster.assetIDs.contains { !alreadyScoredAssetIDs.contains($0) }
                let started = cluster.assetIDs.contains { alreadyScoredAssetIDs.contains($0) }
                let completion = (started && unscored)
                    && !RuleSwitches.isDisabled("plan.finishStartedMoments") ? 1.0 : 0.0
                let components = [
                    "size": weights.size * size,
                    "lensConfidence": weights.lensConfidence * cluster.confidence,
                    "temporalSpread": weights.temporalSpread * temporalSpread,
                    "recency": weights.recency * recency,
                    "completion": weights.completion * completion
                ]
                return (cluster, ReplayMath.stableSum(components), components)
            }

        let ordered = scored.sorted {
            if $0.score != $1.score { return $0.score > $1.score }
            if $0.cluster.confidence != $1.cluster.confidence {
                return $0.cluster.confidence > $1.cluster.confidence
            }
            return $0.cluster.id < $1.cluster.id
        }

        var seen = alreadyScoredAssetIDs
        var globallyOrdered: [String] = []
        var requestedByClusterID: [String: [String]] = [:]
        var deferred: [String] = []

        // The calibration sample rides in front: its members must be scored
        // before any feed can be revealed, because every pinned statistical
        // threshold is computed from them (see CalibrationPopulation). They
        // are also perfectly stratified, so the front of the plan is already
        // a miniature of the roll.
        var frontloaded: Set<String> = []
        for assetID in frontloadAssetIDs
        where !seen.contains(assetID) && assetsByID[assetID] != nil {
            guard globallyOrdered.count < budget else { break }
            seen.insert(assetID)
            frontloaded.insert(assetID)
            globallyOrdered.append(assetID)
        }

        // A low-discrepancy walk over a list, returned as indices. Never starts
        // at "the oldest" and each successive draw fills the largest remaining
        // gap, so any prefix is spread over the whole span rather than being
        // its opening stretch.
        func lowDiscrepancyOrder(count: Int) -> [Int] {
            guard count > 2 else { return Array(0..<count) }
            var width = 1
            while width < count { width <<= 1 }
            var order: [Int] = []
            order.reserveCapacity(count)
            var visited = [Bool](repeating: false, count: count)
            for slot in 0..<width {
                var reversed = 0
                var bits = width >> 1
                var value = slot
                while bits > 0 {
                    reversed = (reversed << 1) | (value & 1)
                    value >>= 1
                    bits >>= 1
                }
                let index = reversed * count / width
                if !visited[index] {
                    visited[index] = true
                    order.append(index)
                }
            }
            for index in 0..<count where !visited[index] { order.append(index) }
            return order
        }

        // THE UNIT OF SPREAD IS THE MOMENT, NOT THE FRAME.
        //
        // The first shipped plan walked the frames of a cluster in
        // low-discrepancy order, which spread every prefix evenly over the
        // cluster's whole span. That is the right instinct applied at the
        // wrong grain: it guarantees that at partial coverage NO occasion is
        // ever complete, because the walk is designed never to take
        // consecutive frames. Measured on the owner's roll at 18% scored —
        // 52% of his multi-frame moments were partly scored and only 16% were
        // whole, so the grouper had almost nothing it was allowed to group,
        // and 37% of his feed came out as one-frame posts with their siblings
        // sitting unscored beside them.
        //
        // Spreading over MOMENTS keeps every property the frame-level walk was
        // defending — no era leads the plan, no cluster marches chronologically
        // from its oldest frame, deterministic, favourites first — while making
        // each chunk land somewhere a story can actually form. Same compute,
        // same number of assets scored; what changes is that the frames scored
        // are ones that belong together.
        //
        // The boundary is the rhythm of this roll, not a number: the same
        // percentile-of-observed-gaps statistic `EventSegmenter` already learns
        // a library's occasions with, so a dense shooter's moments break at
        // minutes and a sparse one's stay together.
        let momentGap = Self.learnedMomentGap(
            assets: assets, configuration: configuration
        )
        func moments(_ members: [AssetRecord]) -> [[AssetRecord]] {
            var out: [[AssetRecord]] = []
            var current: [AssetRecord] = []
            for member in members {
                if let last = current.last,
                   member.creationDate.timeIntervalSince(last.creationDate) > momentGap {
                    out.append(current)
                    current = []
                }
                current.append(member)
            }
            if !current.isEmpty { out.append(current) }
            return out
        }

        func emissionOrder(_ cluster: ClusterCandidate) -> [AssetRecord] {
            let members = cluster.assetIDs.compactMap { assetsByID[$0] }.sorted {
                if $0.creationDate != $1.creationDate { return $0.creationDate < $1.creationDate }
                return $0.stableID < $1.stableID
            }
            guard members.count > 2 else { return members }
            if RuleSwitches.isDisabled("plan.momentComplete") {
                let walk = lowDiscrepancyOrder(count: members.count).map { members[$0] }
                let favorites = walk.filter(\.isFavorite)
                return favorites + walk.filter { !$0.isFavorite }
            }
            let grouped = moments(members)
            // Moments carrying a favourite lead, for the same reason single
            // favourites used to: he already told us those matter.
            let order = lowDiscrepancyOrder(count: grouped.count).map { grouped[$0] }
            let favored = order.filter { $0.contains(where: \.isFavorite) }
            let rest = order.filter { !$0.contains(where: \.isFavorite) }
            return (favored + rest).flatMap { $0 }
        }

        // Era buckets: half-years over the cluster pool's own span — relative
        // to whatever roll this is, never to a particular library's shape.
        func eraKey(_ cluster: ClusterCandidate) -> String {
            let newest = cluster.assetIDs.compactMap { assetsByID[$0]?.creationDate }.max()
                ?? referenceDate
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(identifier: "GMT") ?? .current
            let components = calendar.dateComponents([.year, .month], from: newest)
            let half = ((components.month ?? 1) - 1) / 6
            return "\(components.year ?? 0)-h\(half)"
        }

        struct PendingCluster {
            var cluster: ClusterCandidate
            var score: Double
            var components: [String: Double]
            var remaining: [AssetRecord]
        }
        var requestOrder: [String] = []
        var buckets: [String: [PendingCluster]] = [:]
        for value in ordered {
            let remaining = emissionOrder(value.cluster).filter {
                !seen.contains($0.stableID)
            }
            if remaining.isEmpty {
                if value.cluster.assetIDs.contains(where: {
                    !alreadyScoredAssetIDs.contains($0) && !frontloaded.contains($0)
                }) {
                    // Starved by the budget, not satisfied: same deferral
                    // semantics the sequential plan had.
                    deferred.append(value.cluster.id)
                } else {
                    // Every member already scored or riding in the sample:
                    // an empty live request keeps downstream accounting
                    // seeing the cluster, as before.
                    requestedByClusterID[value.cluster.id] = []
                    requestOrder.append(value.cluster.id)
                }
                continue
            }
            buckets[eraKey(value.cluster), default: []].append(
                PendingCluster(
                    cluster: value.cluster,
                    score: value.score,
                    components: value.components,
                    remaining: remaining
                )
            )
        }
        // Buckets keep their internal promise order (they were filled from
        // `ordered`); the bucket rotation starts at a different era each
        // round so no single era permanently leads the plan.
        var bucketKeys = buckets.keys.sorted(by: >)
        let chunk = max(1, configuration.visionPromiseChunkSize)
        var round = 0
        while !bucketKeys.isEmpty, globallyOrdered.count < budget {
            var nextKeys: [String] = []
            let rotation = bucketKeys.count > 0 ? round % bucketKeys.count : 0
            for offset in 0..<bucketKeys.count {
                let key = bucketKeys[(offset + rotation) % bucketKeys.count]
                guard var pending = buckets[key], !pending.isEmpty else { continue }
                var value = pending.removeFirst()
                var emitted = 0
                while emitted < chunk, !value.remaining.isEmpty,
                      globallyOrdered.count < budget {
                    let asset = value.remaining.removeFirst()
                    guard !seen.contains(asset.stableID) else { continue }
                    seen.insert(asset.stableID)
                    globallyOrdered.append(asset.stableID)
                    if requestedByClusterID[value.cluster.id] == nil {
                        requestOrder.append(value.cluster.id)
                    }
                    requestedByClusterID[value.cluster.id, default: []]
                        .append(asset.stableID)
                    emitted += 1
                }
                value.remaining.removeAll { seen.contains($0.stableID) }
                if !value.remaining.isEmpty {
                    // Back of its bucket: every cluster in the era gets a
                    // chunk before anyone gets a second one.
                    pending.append(value)
                } else if requestedByClusterID[value.cluster.id] == nil {
                    deferred.append(value.cluster.id)
                }
                buckets[key] = pending
                if !pending.isEmpty { nextKeys.append(key) }
            }
            bucketKeys = nextKeys.sorted(by: >)
            round += 1
        }
        // Budget exhausted with material still queued: those clusters are
        // deferred, same as the sequential plan reported them.
        for pending in buckets.values {
            for value in pending
            where !value.remaining.isEmpty
                && requestedByClusterID[value.cluster.id] == nil {
                deferred.append(value.cluster.id)
            }
        }

        var requests: [VisionPromiseRequest] = []
        let scoredByID = Dictionary(
            uniqueKeysWithValues: ordered.map { ($0.cluster.id, $0) }
        )
        for clusterID in requestOrder {
            guard let value = scoredByID[clusterID] else { continue }
            requests.append(
                VisionPromiseRequest(
                    clusterID: clusterID,
                    lens: value.cluster.lens,
                    promiseScore: value.score,
                    components: value.components,
                    assetIDs: requestedByClusterID[clusterID] ?? []
                )
            )
        }

        // A metadata lens cannot know that an isolated frame is exceptional.
        // Score assets not covered by any Stage-C cluster after the promising
        // clusters, so HeroLens can bootstrap sparse libraries on a later pass.
        let clusteredAssetIDs = Set(clusters.flatMap(\.assetIDs))
        let orphanAssets = assets
            .filter {
                !clusteredAssetIDs.contains($0.stableID)
                    && !alreadyScoredAssetIDs.contains($0.stableID)
            }
            .sorted {
                if $0.isFavorite != $1.isFavorite {
                    return $0.isFavorite && !$1.isFavorite
                }
                let lhsArea = $0.pixelArea
                let rhsArea = $1.pixelArea
                if lhsArea != rhsArea { return lhsArea > rhsArea }
                if $0.creationDate != $1.creationDate {
                    return $0.creationDate > $1.creationDate
                }
                return $0.stableID < $1.stableID
            }
        var orphanRequestIDs: [String] = []
        // `seen` matters here: a frontloaded sample member that belongs to
        // no cluster is an orphan too, and without the check it was planned
        // twice.
        for asset in orphanAssets where !seen.contains(asset.stableID) {
            guard globallyOrdered.count < budget else { break }
            seen.insert(asset.stableID)
            globallyOrdered.append(asset.stableID)
            orphanRequestIDs.append(asset.stableID)
        }
        if !orphanRequestIDs.isEmpty {
            requests.append(
                VisionPromiseRequest(
                    clusterID: "vision:orphan-assets",
                    lens: .hero,
                    promiseScore: 0,
                    components: ["orphanCoverage": 0],
                    assetIDs: orphanRequestIDs
                )
            )
        }
        if orphanRequestIDs.count < orphanAssets.count {
            deferred.append("vision:orphan-assets")
        }

        return VisionPromisePlan(
            requests: requests,
            orderedAssetIDs: globallyOrdered,
            deferredClusterIDs: deferred
        )
    }
}

public struct DedupeResult: Codable, Hashable, Sendable {
    public var availableAssetIDs: [String]
    public var decisions: [AssetDecision]
    /// Refresh may replace a keeper with one of these visually equivalent frames.
    public var siblingsByKeptID: [String: [String]]
    /// The third way: frames the learned probe convicted with no provenance
    /// evidence to corroborate it. They are AVAILABLE — nothing here condemns
    /// them — and post assembly refuses them a page of their own. Optional so
    /// older checkpoints stay decodable.
    public var unsureAssetIDs: [String]
    /// Survivors of a download-shaped session (zero attested members, every
    /// member acquisition-suspect, in a library where attestation is the
    /// norm). The probe vouched for their pixels, but the SESSION is still a
    /// place files arrived rather than a place photographs were taken — so
    /// post assembly holds two structural rules over them: never a lone
    /// card, and never a post of nothing but them below the shared-batch
    /// floor. Optional so older checkpoints stay decodable.
    public var downloadSessionAssetIDs: [String]

    public init(
        availableAssetIDs: [String],
        decisions: [AssetDecision],
        siblingsByKeptID: [String: [String]],
        unsureAssetIDs: [String] = [],
        downloadSessionAssetIDs: [String] = []
    ) {
        self.availableAssetIDs = availableAssetIDs
        self.decisions = decisions
        self.siblingsByKeptID = siblingsByKeptID
        self.unsureAssetIDs = unsureAssetIDs
        self.downloadSessionAssetIDs = downloadSessionAssetIDs
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        availableAssetIDs = try container.decode([String].self, forKey: .availableAssetIDs)
        decisions = try container.decode([AssetDecision].self, forKey: .decisions)
        siblingsByKeptID = try container.decode(
            [String: [String]].self, forKey: .siblingsByKeptID
        )
        unsureAssetIDs = try container.decodeIfPresent(
            [String].self, forKey: .unsureAssetIDs
        ) ?? []
        downloadSessionAssetIDs = try container.decodeIfPresent(
            [String].self, forKey: .downloadSessionAssetIDs
        ) ?? []
    }

    public func decision(for assetID: String) -> AssetDecision? {
        decisions.first { $0.assetID == assetID }
    }
}

/// What the learned probe's conviction is actually WORTH on a frame.
///
/// The 2026-08-05 doctrine, in the owner's words: acquired-from-a-screen is
/// junk, everything else is UNSURE — never "keep", but never condemned either.
/// The probe cannot make that distinction on its own: measured on a foreign
/// roll it convicts by SEMANTICS, and the frames it is surest about there are a
/// newborn in a hospital cap (0.985), a newborn breastfeeding (0.944) and a
/// handwritten "IT'S A BOY" card carrying the son's name (0.988). Its ability
/// on classes it has met transfers perfectly and by pixels (100% of planted
/// screenshots and receipts stay condemned with the screenshot flag zeroed AND
/// the camera header neutralised); its OVERKILL is what does not travel —
/// 0% of the owner's own memories, 7.7% and 14.1% of two foreign rolls'.
public enum AcquisitionVerdict: String, Codable, Hashable, Sendable {
    /// Probe-high AND corroborated by evidence about where the file came
    /// from. This is the only state that condemns.
    case condemned
    /// Probe-high with nothing to corroborate it. Not junk — it keeps every
    /// post it might have joined — but it may not anchor a page either. The
    /// interest floor in post assembly, not the junk wall, decides that.
    case unsure
    /// The probe did not raise its hand.
    case clear
}

public enum CoreDedupePolicy {
    /// Scene labels that name a SCREEN rather than a room. Shared by the
    /// corroborator and the photographed-screen wall so the two cannot drift.
    static let screenFamilyLabels: Set<String> = [
        "television", "tv", "screen", "computer screen", "display", "monitor",
        "computer monitor", "laptop", "computer", "projection screen",
        "consumer electronics", "screenshot", "screen shot", "screen capture",
        "web page", "website", "interface", "terminal", "source code"
    ]

    /// Scene labels that name a document. Kept separate from the screen family
    /// because the two carry different transfer risk: `document` is what
    /// convicted the handwritten birth card and a black-and-white photobooth
    /// strip on the foreign roll, and it is the entire difference between the
    /// two measured corroboration variants (V3 87.3% of the owner's junk catch
    /// retained, V4 without it 71.9%). V3 ships; `wall.documentCorroborates`
    /// switches to V4 for the ablation.
    static let documentFamilyLabels: Set<String> = [
        "document", "printed page", "handwriting", "receipt", "invoice",
        "form", "spreadsheet", "whiteboard", "document scan", "chart",
        "diagram", "presentation slide", "menu"
    ]

    static func normalizedLabel(_ label: String) -> String {
        label
            .lowercased()
            .replacingOccurrences(of: "_", with: " ")
            .replacingOccurrences(of: "-", with: " ")
    }

    /// The share of the frame a face has to fill before it is somebody who was
    /// THERE rather than somebody who was on the thing being photographed.
    ///
    /// `isPhotographedScreen` states the doctrine in one line — *faces on
    /// screens are content, not company* — and the walls below have been
    /// deciding it with a bare `>= 0.01` written out three separate times
    /// (`isSavedMediaWithoutContext`'s `realFaces`, `isPhotographedScreen`'s
    /// exemption, `isSemanticUtility`'s group-photo exemption). Three copies
    /// of a number is three chances to drift, and the number is load-bearing:
    /// it is the entire difference between a photographed transfer list of a
    /// dozen card portraits and a group photo of a dozen friends.
    public static let companyFaceMinimumArea = 0.01

    /// Is anyone actually in the room with the camera?
    ///
    /// Deliberately NOT `faceCount > 0`. A saved press photograph of a driver
    /// beside his car carries exactly one face at 0.69% of the frame, and a
    /// detector that counts it the same as a friend across a table is how a
    /// picture of somebody else's afternoon earns a page of its own — see
    /// `PostVerdict.declinesAsAcquiredSolo`, which exists because it did.
    ///
    /// WHAT THIS IS NOT, MEASURED 2026-08-14. It is not a provenance detector,
    /// and the roll says so flatly. Across the owner's 15,445-asset evening
    /// index, the largest face in a camera-attested frame and the largest face
    /// in a frame the OS states came off a screen are drawn from the same
    /// distribution — medians 0.0193 and 0.0183 of frame, with 34.7% and 35.4%
    /// respectively falling under this bar. Face size tells you NOTHING about
    /// where a file came from. So this is a deliberate false-negative device:
    /// its job is to make the acquisition arm decline less often than the
    /// evidence would allow, on the side of a photograph a friend sent him,
    /// and a caller must not read a passing face as a vote for provenance. The
    /// corollary is the one that would bite: a stated screenshot with a big
    /// face on it is still a screenshot, and any future caller that lets this
    /// overrule STATED acquisition would be overruling provenance with a
    /// number measured to be uninformative about it.
    /// How many faces in this frame read as SOMEONE IN THE ROOM — the same
    /// area bar `hasCompanyInFrame` draws, counted instead of tested. Two is
    /// the shape of a sent family photo; a portrait-style press save has
    /// exactly one by construction.
    public static func companyFaceCount(_ signal: VisionSignals) -> Int {
        signal.faceRects.filter {
            $0.width * $0.height >= companyFaceMinimumArea
        }.count
    }

    public static func hasCompanyInFrame(_ signal: VisionSignals) -> Bool {
        signal.faceRects.contains {
            $0.width * $0.height >= companyFaceMinimumArea
        }
    }

    /// Is there EVIDENCE, beyond what the picture depicts, that this file was
    /// acquired from a screen rather than taken by a camera?
    ///
    /// Every clause here is about provenance or about writing on the frame —
    /// never about the subject. That is the whole point: the doctrine holds
    /// that semantic classification of photo content does not generalise, and
    /// the external benchmark measured exactly that failure.
    public static func screenAcquisitionCorroborated(
        _ asset: AssetRecord,
        signal: VisionSignals,
        configuration: TuningConfiguration
    ) -> Bool {
        // The single strongest transferable signal there is, and the one that
        // is switched off wherever nothing fills the field: 96% of headerless
        // photos and 91% of headerless videos were clutter on the labelled
        // roll. `nil` is unknown and corroborates nothing.
        //
        // IT IS ALSO AN ABSENCE, and that is why it lives here rather than in
        // `statesScreenOrSaved` below: a caller that may only convict on
        // something AFFIRMATIVE reads the other function, and gets every
        // clause of this one except the empty header.
        //
        // PROVEN absent, never merely unread — see `ProvenanceVerdict`. The
        // two used to be spelled six different ways across the tree, and they
        // are different facts about 3,153 assets of this roll alone.
        if asset.provenance.headerProvenAbsent { return true }
        return statesScreenOrSaved(
            asset, signal: signal, configuration: configuration
        )
    }

    /// WRITING ON THE FRAME, AS GEOMETRY RATHER THAN AS RECOGNISED TEXT.
    ///
    /// Half the semantic wall's bar: a screenshot, a receipt or a meme carries
    /// writing the way a photograph does not, and the SHAPE of that writing —
    /// how many blocks, how much of the frame — says so without anybody
    /// reading a word of it. The privacy boundary is the reason it is
    /// expressed this way (see `VisionSignals.textRegionCount`), and the
    /// corroboration bars are the ones the acquisition wall already stands on.
    ///
    /// Named here because a SECOND consumer arrived: `coverIsClean` asks the
    /// identical question of a frame about to become a post's cover. Two
    /// spellings of one bar drift invisibly, so there is one.
    public static func carriesWritingGeometry(
        regions: Int?,
        coverage: Double?,
        configuration: TuningConfiguration
    ) -> Bool {
        (regions ?? 0) >= max(1, configuration.corroborationTextRegionCount)
            || (coverage ?? 0)
                >= max(0.01, configuration.corroborationTextCoverage)
    }

    /// The asset's own answer. For a CLIP this reads the aesthetic pick's
    /// geometry and nothing else — see the note at `recordsAScreen` for why
    /// that is the wrong frame to ask about provenance — so a caller that
    /// cares about every sampled frame polls `videoFrames` with the call
    /// above, exactly as `recordsAScreen` polls them for labels.
    public static func carriesWritingGeometry(
        _ signal: VisionSignals,
        configuration: TuningConfiguration
    ) -> Bool {
        carriesWritingGeometry(
            regions: signal.textRegionCount,
            coverage: signal.textRegionCoverage,
            configuration: configuration
        )
    }

    /// The affirmative half of the question above: does anything here SAY
    /// screen, or SAY saved — as opposed to merely failing to say camera?
    ///
    /// THE DISTINCTION IS THE DOCTRINE (`JUNK = PROVENANCE`): acquired-from-a-
    /// screen is junk, and everything else is UNSURE rather than keep. A
    /// missing header, a missing coordinate and an odd frame size are three
    /// ways of not knowing; none of them is a witness. This function holds
    /// only witnesses.
    public static func statesScreenOrSaved(
        _ asset: AssetRecord,
        signal: VisionSignals,
        configuration: TuningConfiguration
    ) -> Bool {
        // Stated by the system: a screenshot is a picture of a screen by
        // definition, a screen recording is the same thing moving,
        // `savedFromWeb` is PNG/WebP/GIF stills which no camera writes, and
        // `imported` came off a computer. ONE SENTENCE, SPELLED ONCE — see
        // `ProvenanceVerdict.statesAcquisition`, which retired the four
        // hand-copied versions of this disjunction.
        if asset.provenance.statesAcquisition { return true }
        if carriesWritingGeometry(signal, configuration: configuration) {
            return true
        }
        let labels = signal.sceneLabels.map {
            (label: normalizedLabel($0.label), confidence: $0.confidence)
        }
        if labels.contains(where: {
            $0.confidence >= 0.30 && screenFamilyLabels.contains($0.label)
        }) {
            return true
        }
        if RuleSwitches.isDisabled("wall.documentCorroborates") { return false }
        return labels.contains {
            $0.confidence >= 0.45 && documentFamilyLabels.contains($0.label)
        }
    }

    /// A CLIP IS CONVICTED BY WHAT SPEAKS, NOT BY WHAT IS MISSING.
    ///
    /// `isSavedMediaWithoutContext` decides a video on three absences —
    /// no coordinate, a long side under 2000, no camera header — and every
    /// one of them is a fact about what the file does NOT carry. The owner
    /// filmed 78 seconds of a 10cc concert on his own phone: `people 0.80 /
    /// adult 0.78 / performance 0.54 / concert 0.52`, aesthetic 0.75, no
    /// text at all, and twelve sampled frames that are twelve frames of a
    /// band playing. It carried no GPS and no header, it was the only thing
    /// he filmed that night so nothing sat beside it to vouch for it, and it
    /// died `junk.savedImage` in every build — with `junkRule` EMPTY, because
    /// no semantic rule had anything to say about it. Nothing accused it. It
    /// simply failed to produce papers.
    ///
    /// That is the exact inversion the provenance doctrine forbids:
    /// *acquired-from-a-screen is junk; everything else is UNSURE, not keep* —
    /// and UNSURE must not be CONVICTED. So this asks the affirmative question
    /// instead, and a clip only meets the saved-media wall when the answer is
    /// yes:
    ///
    ///  * `statesScreenOrSaved` — the system says screenshot/screen-recording/
    ///    saved/imported, or the frame carries writing at the corroboration
    ///    geometry, or its labels name a screen or a document. Chrome and
    ///    social-media smell live here.
    ///  * `recordsAScreen` — the clip's OWN sampled frames, a quarter of them
    ///    and never fewer than three, read `screenshot`/`document`. This is
    ///    the evidence a still can never have and a clip always can, which is
    ///    why the affirmative bar is affordable here and is not asked of
    ///    photographs (their 49 kills on the reference roll are untouched).
    ///  * the foreign-name witness — a headerless, GPS-less clip whose
    ///    sentence names only entities this roll's own camera has never spoken
    ///    is the press-save shape itself.
    ///
    /// Nothing behind this wall moved. The download-session arm still condemns
    /// a save binge wholesale, the metadata prefilter still kills sub-1100px
    /// short-form saves before Vision ever runs, the learned probe still
    /// convicts with corroboration, `recordsAScreen` still fires as a semantic
    /// wall of its own ahead of this one, and the publication verdict still
    /// judges content. This narrows ONE wall, the one that was convicting on
    /// silence.
    static func clipStatesAcquisition(
        _ asset: AssetRecord,
        signal: VisionSignals,
        configuration: TuningConfiguration,
        speaksOnlyUnattestedNames: Bool
    ) -> Bool {
        if statesScreenOrSaved(
            asset, signal: signal, configuration: configuration
        ) { return true }
        if recordsAScreen(signal) { return true }
        return speaksOnlyUnattestedNames
    }

    /// The condemnation bar this frame faces. Provenance tiers it the same way
    /// faces tier the rescue bar.
    ///
    /// The tier used to be a step function on a fact the device usually does
    /// not have: `hasCameraMetadata == false` bought the lower bar, and
    /// `nil` — three quarters of a real roll — silently bought the *lenient*
    /// one. That is why an unattested library ships MORE junk than the loop
    /// ever sees (measured 24 -> 30 frames at a 73% unknown rate): the frames
    /// this tier exists to convict simply stopped facing it.
    ///
    /// So the step becomes a ramp between the same two bars, walked by the
    /// probability that a camera wrote the header. A known header still sits
    /// on an end of the ramp and faces exactly the bar it always faced — this
    /// is a no-op wherever the field is filled — and an unknown one faces a
    /// bar proportioned to the evidence, which is the whole difference
    /// between "we do not know" and "we have no opinion".
    static func condemnBar(
        for asset: AssetRecord,
        configuration: TuningConfiguration
    ) -> Double {
        let ordinary = configuration.junkProbeJunkThreshold
        guard !RuleSwitches.isDisabled("wall.noCameraTier") else { return ordinary }
        let headerless = min(configuration.junkProbeNoCameraJunkThreshold, ordinary)
        // A read header answers 1 or 0 for itself; an unread one answers with
        // the roll's own prior; nil is NO OPINION, and no opinion falls back
        // to the old lenient bar, because a bar is not a place to guess. All
        // three cases live in `ProvenanceVerdict.cameraConfidence`.
        guard let camera = asset.provenance.cameraConfidence else {
            return ordinary
        }
        return ordinary + (headerless - ordinary) * (1 - camera)
    }

    /// The three-way verdict, from the probe score alone plus provenance.
    ///
    /// Pure in (asset, signal, configuration) so the junk wall and post
    /// assembly read ONE definition rather than two that drift. Pass
    /// `probeScore` when the caller already has it; the probe is a 779-d dot
    /// product and generation asks this question inside per-variant loops.
    public static func acquisitionVerdict(
        for asset: AssetRecord,
        signal: VisionSignals,
        configuration: TuningConfiguration,
        probeScore: Double? = nil
    ) -> AcquisitionVerdict {
        let score: Double?
        if let probeScore {
            score = probeScore
        } else if let probe = configuration.junkProbe {
            score = probe.probability(
                embedding: signal.featureVector,
                scalars: JunkProbe.assetScalars(asset: asset, signal: signal)
            ) ?? probe.probability(of: signal.featureVector)
        } else {
            score = nil
        }
        guard let score,
              score >= condemnBar(for: asset, configuration: configuration)
        else { return .clear }
        if RuleSwitches.isDisabled("wall.corroboration") { return .condemned }
        return screenAcquisitionCorroborated(
            asset, signal: signal, configuration: configuration
        ) ? .condemned : .unsure
    }

    /// Whether the pixel-read rescue owes this frame the witness test.
    ///
    /// The qualification asked `hasCameraMetadata == false` — a PROBED answer
    /// — and on his phone 76% of the roll answers `nil`, because the original
    /// is evicted to iCloud and nobody will pay 49 GB to read one bit. So the
    /// door the witness doctrine closed on the harness stood open on the
    /// device: the live "aston martin and red bull" post's frame sat unprobed
    /// mid-pass, the test declined to fire, and a press photograph wearing
    /// memory-shaped pixels was rescued. A frame the roll's own prior puts far
    /// below its header norm (`CameraHeaderPrior`; his photo/no-GPS cell
    /// measures 0.07) is headerless enough to be ASKED the question.
    ///
    /// QUALIFICATION ONLY, NEVER CONVICTION. Refusing a rescue returns the
    /// frame to the walls it would have faced anyway — nothing here condemns,
    /// so a guess still sends no frame to the wall. A roll with no prior at
    /// all, and any frame whose header is known, read exactly as before.
    /// Far below the norm, not merely under it: the bar sits where the
    /// estimate is a statement rather than a shrug, the mirror of the
    /// download-session gate's 0.8 vouching bar.
    static let estimatedHeaderlessBar = 0.2

    static func headerlessForRescueQualification(_ asset: AssetRecord) -> Bool {
        let provenance = asset.provenance
        if provenance.headerWasRead { return !provenance.headerAttested }
        guard !RuleSwitches.isDisabled("wall.unprobedDoesNotUnlockTheRescue")
        else { return false }
        return provenance.readsHeaderless(estimatingBelow: estimatedHeaderlessBar)
    }

    /// The witness test as the wall asks it, on the qualification's reading of
    /// the header rather than the record's.
    ///
    /// THE FORGERY IS GONE. This used to copy the record, stamp
    /// `hasCameraMetadata = false` onto the copy, and hand the fake to
    /// `ForeignWitness` — because the witness demanded a proven-false header
    /// and the device produces `nil` for four fifths of a roll. A lie told to
    /// get past an over-strict reader means the reader was asking the wrong
    /// question: the witness now takes the CALLER'S reading of the header as
    /// an argument, and the two callers hand it the two different readings
    /// they always meant (this one qualifies, the publication verdict
    /// convicts). Same decisions, no fabricated record.
    static func speaksOnlyUnattestedNames(
        _ asset: AssetRecord,
        sentence: String?,
        attested: Set<String>
    ) -> Bool {
        ForeignWitness.speaksOnlyUnattestedNames(
            asset,
            headerless: headerlessForRescueQualification(asset),
            sentence: sentence,
            attested: attested
        )
    }

    /// Stage-D Core policy. Vision utility and the adaptive bottom-percentile
    /// floor are recorded first. Remaining assets only compare within a session;
    /// explicit bursts collapse regardless of feature distance.
    public static func run(
        assets: [AssetRecord],
        sessions: [Session],
        signals: [String: VisionSignals],
        configuration: TuningConfiguration = .default,
        calibration: CalibrationPopulation? = nil
    ) -> DedupeResult {
        let sortedAssets = assets.sorted {
            $0.creationDate == $1.creationDate
                ? $0.stableID < $1.stableID
                : $0.creationDate < $1.creationDate
        }
        let assetsByID = Dictionary(uniqueKeysWithValues: sortedAssets.map { ($0.stableID, $0) })
        // Provenance context for the saved-media wall. GPS-is-norm: when this
        // library's real captures overwhelmingly carry location (measured 89%
        // of ≥2400px photos vs 5.7% of the saved-size band), its absence is
        // evidence. Real-capture timestamps power the event-adjacency veto.
        let largePhotos = sortedAssets.filter {
            $0.mediaType == .photo && !$0.isScreenshot
                && max($0.pixelWidth, $0.pixelHeight) >= 2400
        }
        let gpsIsNorm = largePhotos.count >= 50
            && largePhotos.filter { $0.coordinate != nil }.count * 10
                >= largePhotos.count * 6
        // Header-is-norm, the attestation twin of GPS-is-norm: the probe's
        // "no camera header" answer convicts only on a roll whose PROBED
        // capture-sized photos overwhelmingly carry one — on an unattested
        // or barely-probed library the answer means "the probe has not been
        // here", not "this file is foreign".
        // ONE GATE, NOT TWO. This local used to inline its own copy of the
        // 50-count test, and the copy is exactly how the evidence-based
        // arming fix shipped inert: the mid-pass device roll (45 probed
        // capture-sized photos, 45 camera-true) armed `ForeignWitness` and
        // still met a wall whose private gate demanded the magic 50.
        let probedLarge = largePhotos.filter { $0.provenance.headerWasRead }
        let headerIsNorm = ForeignWitness.headerIsNorm(
            attested: probedLarge.filter { $0.provenance.headerAttested }.count,
            probed: probedLarge.count
        )
        // THE ROLL'S OWN NAMES, spoken from attested frames. A press
        // photograph is MADE to look like a memory, so the probe's
        // pixel-read rescue cannot see acquisition — but the witness
        // doctrine can: the owner's lived names ("Old Trafford") are
        // spoken all over the roll's camera-born sentences, while a saved
        // transfer photo's names are witnessed only by other saves. Built
        // once per wall pass; empty when the roll has no attestation norm
        // or the arm is off.
        // The witness doctrine at roll scale, shared with the publication
        // verdict — see `ForeignWitness`. The suspect frame's own names
        // count in FULL, branding included: a headerless, GPS-less frame
        // whose only names are a team on a jersey is the press-photo shape
        // itself. The branding discount protects only the ATTESTED index —
        // the owner's own hoodie vouches nothing. (Their real kit photos
        // are camera-born and never reach this test.)
        let attestedNamePhrases: Set<String> =
            headerIsNorm && !RuleSwitches.isDisabled("wall.probedForeignNames")
                ? ForeignWitness.attestedNamePhrases(
                    assets: sortedAssets, signals: signals
                )
                : []
        func speaksOnlyUnattestedNames(_ asset: AssetRecord) -> Bool {
            CoreDedupePolicy.speaksOnlyUnattestedNames(
                asset,
                sentence: signals[asset.stableID]?.sceneDescription,
                attested: attestedNamePhrases
            )
        }
        // What a download looks like is relative to what this library's camera
        // produces. The wall used a flat 1600px, which silently encodes "an
        // iPhone photo is about four thousand pixels wide" — run against a
        // real 2007-2012 collection it condemned 39% of the library as saved
        // media, because every frame in it was smaller than a modern capture.
        // A download is notably smaller than this owner's own photos.
        let cameraLongSides = sortedAssets
            .filter { $0.mediaType == .photo && !$0.isScreenshot }
            .map { max($0.pixelWidth, $0.pixelHeight) }
            .sorted()
        let typicalLongSide = cameraLongSides.isEmpty
            ? 0
            : cameraLongSides[cameraLongSides.count / 2]
        let realCaptureTimes = largePhotos
            .filter { $0.coordinate != nil }
            .map { $0.creationDate.timeIntervalSince1970 }
            .sorted()
        func nearRealCapture(_ asset: AssetRecord) -> Bool {
            guard !realCaptureTimes.isEmpty else { return false }
            let time = asset.creationDate.timeIntervalSince1970
            var low = 0
            var high = realCaptureTimes.count - 1
            while low < high {
                let mid = (low + high) / 2
                if realCaptureTimes[mid] < time { low = mid + 1 } else { high = mid }
            }
            let candidates = [low - 1, low].compactMap {
                realCaptureTimes.indices.contains($0) ? realCaptureTimes[$0] : nil
            }
            return candidates.contains { abs($0 - time) <= 3 * 3_600 }
        }

        // How many other same-band assets share this asset's afternoon: the
        // signature that separates a capture session from a download.
        let suspectTimes = sortedAssets
            .filter { asset in
                guard !asset.isScreenshot, !asset.isFavorite else { return false }
                let longSide = max(asset.pixelWidth, asset.pixelHeight)
                return longSide < 2400
            }
            .map { $0.creationDate.timeIntervalSince1970 }
            .sorted()
        func sessionCompanions(_ asset: AssetRecord) -> Int {
            let time = asset.creationDate.timeIntervalSince1970
            let window = 2.0 * 3_600
            var count = 0
            for other in suspectTimes where abs(other - time) <= window {
                count += 1
            }
            return max(0, count - 1)
        }

        // THE DOWNLOAD SESSION. Acquired media travels in packs — a save
        // binge puts several screen-sized, headerless items into one capture
        // session, which is exactly the signature the per-frame walls read as
        // a camera burst and wave through (the sessionCompanions hatch). The
        // session itself is the provenance: the owner's real sessions carry
        // camera headers or live photos, and a multi-frame session with ZERO
        // attested members where EVERY member is acquisition-suspect is a
        // binge, wholesale. His leaked post's session: 4 items, none
        // camera-shaped (576x1024 headerless video + three small headerless
        // stills). A real night out with friends' WhatsApp shares between his
        // own live photos stays untouched — one attested member re-classes
        // the whole session as a place where sharing happened.
        //
        // ARMED ONLY WHEN ATTESTATION IS THE NORM. A roll that is itself
        // mostly re-encoded shares (a WhatsApp-export roll, an old collection
        // migrated through a messenger) has no norm to deviate from, and this
        // rule stands down rather than condemn somebody's library — the same
        // shape as gpsIsNorm above.
        let downloadSessionMemberIDs: Set<String> = {
            // 81% of his real roll has no header verdict — iCloud-evicted
            // originals nobody has read — and treating nil as "not a camera"
            // left the attestation norm at 29% and the whole gate standing
            // down on the very phone it was built for, while every
            // fully-attested harness library armed it. The prior
            // (`CameraHeaderPrior`, estimated from the roll's own
            // GPS/live-photo cell rates) answers for an unknown header at a
            // HIGH bar: a guess never convicts, but a confident one may VOUCH
            // a session as camera-born. `attestsCapture(vouchingAt:)` is that
            // one-directional reading, named once.
            func isAttested(_ asset: AssetRecord) -> Bool {
                asset.provenance.attestsCapture(vouchingAt: 0.8)
            }
            func isAcquisitionSuspect(_ asset: AssetRecord) -> Bool {
                guard !isAttested(asset) else { return false }
                let longSide = max(asset.pixelWidth, asset.pixelHeight)
                if asset.isScreenshot { return true }
                if asset.mediaType == .video {
                    return longSide < configuration.lonePostMinimumLongSide
                }
                // Relative only — no absolute band. The per-frame wall's
                // <1600 conjunct let a 1774px save ride through the exact
                // session this rule exists for; "notably below what this
                // owner's camera produces" is the whole test, and it is the
                // formulation that survives a 500px-camera roll.
                return typicalLongSide > 0 && longSide * 10 < typicalLongSide * 7
            }
            let multiMemberSessions = sessions.filter { session in
                session.assetIDs.compactMap { assetsByID[$0] }.count >= 2
            }
            guard multiMemberSessions.count >= 8 else { return [] }
            let attestedSessions = multiMemberSessions.filter { session in
                session.assetIDs.compactMap { assetsByID[$0] }.contains(where: isAttested)
            }
            // The norm test: at least 60% of this library's real multi-frame
            // sessions carry an attested member.
            guard attestedSessions.count * 10 >= multiMemberSessions.count * 6 else {
                return []
            }
            var members: Set<String> = []
            for session in multiMemberSessions {
                let present = session.assetIDs.compactMap { assetsByID[$0] }
                guard !present.contains(where: isAttested),
                      present.allSatisfy(isAcquisitionSuspect)
                else { continue }
                for asset in present where !asset.isFavorite {
                    members.insert(asset.stableID)
                }
            }
            return members
        }()

        // The floor's population comes from the pinned calibration when one
        // is set: a percentile over the currently-scored subset moves as
        // indexing progresses, and a moving floor flips junk verdicts
        // between streamed passes (see CalibrationPopulation).
        let floorAssets = calibration?.assets ?? sortedAssets
        let floorSignals = calibration?.signals ?? signals
        let nonUtilityScores = floorAssets.compactMap { asset -> Double? in
            guard let signal = floorSignals[asset.stableID],
                  !(signal.isUtility
                    && isCorroboratedUtility(signal, configuration: configuration)),
                  !isSemanticUtility(signal, configuration: configuration) else {
                return nil
            }
            return signal.aestheticScore
        }
        let floor = ReplayMath.percentile(
            nonUtilityScores,
            configuration.utilityAestheticPercentileFloor
        )
        // Tiny libraries relax the aesthetic floor before they starve the feed.
        let enforceAestheticFloor =
            sortedAssets.count >= max(24, configuration.minimumFeedPosts * 6)

        // The learned probe reads the same embedding the distance math uses —
        // `resolvedSignals()` has already substituted the full vector in — so
        // it costs one dot product per asset and nothing at index time. It
        // speaks only at the two ends of its range: condemn what it is sure is
        // clutter, and wave through what it is sure is a memory. In between it
        // stays quiet and the rules below decide, which is where they are
        // actually good.
        let probe = configuration.junkProbe
        var probeScores: [String: Double] = [:]
        if let probe {
            for asset in sortedAssets {
                guard let signal = signals[asset.stableID] else { continue }
                let p = probe.probability(
                    embedding: signal.featureVector,
                    scalars: JunkProbe.assetScalars(asset: asset, signal: signal)
                ) ?? probe.probability(of: signal.featureVector)
                if let p { probeScores[asset.stableID] = p }
            }
        }

        // The rescue bar is tiered by whether anyone is in the frame. A
        // faceless frame the walls condemned is usually documentation — the
        // summer-house build, the empty new rooms — and the probe reads its
        // real-camera outdoor texture as memory-ish, so a flat bar re-shipped
        // twelve jobsite frames. With people in it, the walls' kill is far
        // more likely wrong (the concert group shot the aesthetic floor
        // hated), so the probe's word is worth more. Measured on the labelled
        // roll: the tiered bar keeps 103 of the flat bar's 128 rescued
        // memories while re-admitting 1 junk frame instead of 14.
        func rescueThreshold(
            for signal: VisionSignals,
            configuration: TuningConfiguration
        ) -> Double {
            signal.faceRects.isEmpty
                ? min(configuration.junkProbeFacelessKeepThreshold,
                      configuration.junkProbeKeepThreshold)
                : configuration.junkProbeKeepThreshold
        }

        // What was happening AROUND a frame, which the probe cannot see: it
        // scores every photograph alone. In the gray zone — where all the
        // remaining junk and all the remaining misses live — the mean probe
        // score of a frame's neighbours within ten minutes separates junk on
        // its own at AUC 0.79 (median neighbour score: 0.13 for `must`, 0.32
        // for `nice`, 0.76 for `never`), and it holds on the held-out year.
        // The intuition is ordinary: people photograph in bouts. A frame
        // surrounded by memories is part of one; a frame surrounded by
        // screenshots is another screenshot.
        let contextWindow = configuration.neighbourhoodContextWindow
        var neighbourhoodScores: [String: Double] = [:]
        if contextWindow > 0, !probeScores.isEmpty {
            let scored = sortedAssets
                .compactMap { asset -> (Date, Double)? in
                    probeScores[asset.stableID].map { (asset.creationDate, $0) }
                }
                .sorted { $0.0 < $1.0 }
            let times = scored.map(\.0)
            // Prefix sums make each lookup O(log n) instead of O(window).
            var prefix: [Double] = [0]
            prefix.reserveCapacity(scored.count + 1)
            for entry in scored { prefix.append(prefix[prefix.count - 1] + entry.1) }
            func bound(_ date: Date) -> Int {
                var low = 0, high = times.count
                while low < high {
                    let mid = (low + high) / 2
                    if times[mid] < date { low = mid + 1 } else { high = mid }
                }
                return low
            }
            for asset in sortedAssets {
                guard let own = probeScores[asset.stableID] else { continue }
                let lower = bound(asset.creationDate.addingTimeInterval(-contextWindow))
                let upper = bound(asset.creationDate.addingTimeInterval(contextWindow))
                let count = upper - lower - 1
                guard count > 0 else { continue }
                let sum = prefix[upper] - prefix[lower] - own
                neighbourhoodScores[asset.stableID] = sum / Double(count)
            }
        }

        var dispositions: [String: AssetDisposition] = [:]
        // Frames the probe convicted with nothing to corroborate it. Reported
        // so a run can be audited and so the diag can count the third way;
        // post assembly recomputes the same verdict from the same pure
        // function rather than depending on this being plumbed to it.
        var unsureAssetIDs: Set<String> = []
        for asset in sortedAssets {
            // A download-shaped session is a SUSPICION the probe arbitrates,
            // not a verdict. Measured on his own roll: the same
            // zero-attestation signature covers both the meme binge (the
            // TikTok pair that leaked) and a friend's whole shared batch of
            // a real evening — 20 must-clusters died when this junked
            // wholesale. The probe separates them frame by frame: the saved
            // tiktoker still reads 0.83, the wedding shares read 0.05–0.29.
            // The session flag IS the corroboration: every other wall wants
            // provenance evidence beside a high probe score before it
            // condemns, and "this frame's whole session is download-shaped"
            // is that evidence — so the no-camera condemn bar applies here
            // with nothing further. NOT the vouch bar: condemning the
            // genuinely-uncertain middle band (0.30–0.75) took three must
            // clusters of friends' shares in one measured pass, the exact
            // blanket-wall failure the doctrine forbids. Members the bar
            // spares survive carrying the flag, and post assembly holds the
            // structural rule pixels cannot decide: never a lone card.
            if downloadSessionMemberIDs.contains(asset.stableID),
               probeScores[asset.stableID].map({
                   $0 >= configuration.junkProbeNoCameraJunkThreshold
               }) == true {
                dispositions[asset.stableID] = .junk(reason: .savedImage)
                continue
            }
            guard let signal = signals[asset.stableID] else {
                dispositions[asset.stableID] = .pendingVision
                continue
            }
            // Before anything below is allowed to vouch. See `PersonalDocument`.
            if !RuleSwitches.isDisabled("wall.personalDocument"),
               PersonalDocument.isPresent(in: signal) {
                dispositions[asset.stableID] = .junk(reason: .semanticUtility)
                continue
            }
            // Provenance tiers the condemnation bar the same way faces tier
            // the rescue bar: a frame whose header names no camera is
            // overwhelmingly saved content (96% junk among photos, 91% among
            // videos on the labelled roll), so the probe needs less
            // conviction to condemn it. The frames this catches are exactly
            // the saved press photography whose people-and-stadium pixels
            // keep it just under the flat bar.
            let condemnBar = Self.condemnBar(for: asset, configuration: configuration)
            // THE THREE-WAY WALL. A high score is a suspicion, not a verdict:
            // it condemns only when something about where the file CAME FROM
            // agrees. Uncorroborated, the frame is UNSURE — it keeps every
            // post it could have joined, and post assembly refuses it a page
            // of its own. Measured: this keeps 87.3% of the owner's junk
            // catch at zero cost in his own memories, and on a foreign roll it
            // takes 4 of 5 eye-confirmed real-memory kills back off the wall.
            if let p = probeScores[asset.stableID], p >= condemnBar {
                switch Self.acquisitionVerdict(
                    for: asset,
                    signal: signal,
                    configuration: configuration,
                    probeScore: p
                ) {
                case .condemned:
                    dispositions[asset.stableID] = .junk(reason: .learnedJunk)
                    continue
                case .unsure:
                    // Fall through to the rules below exactly as a frame the
                    // probe never flagged would. They are the walls that read
                    // evidence — metadata class, photographed screen, text
                    // geometry — and a suspicion should not buy immunity from
                    // them. What it must not do is condemn on its own.
                    unsureAssetIDs.insert(asset.stableID)
                case .clear:
                    break
                }
            }
            // Neighbourhood only ever breaks a tie. It applies inside the
            // gray zone, where the probe has already declined to decide, and
            // never overrules a confident score in either direction — the
            // signal is a prior about the bout a frame belongs to, not
            // evidence about the frame.
            if contextWindow > 0,
               let p = probeScores[asset.stableID],
               p > rescueThreshold(for: signal, configuration: configuration),
               p < condemnBar,
               let neighbourhood = neighbourhoodScores[asset.stableID] {
                if neighbourhood >= configuration.neighbourhoodJunkThreshold {
                    dispositions[asset.stableID] = .junk(reason: .learnedJunk)
                    continue
                }
                if neighbourhood <= configuration.neighbourhoodKeepThreshold {
                    dispositions[asset.stableID] = .available
                    continue
                }
            }
            // Metadata suspects the prefilter passed through for a look at
            // their pixels. The bar is the *keep* threshold, not the junk
            // one: the metadata class is itself strong evidence (screenshots
            // ran 99% junk on the labelled roll), so the probe must actively
            // vouch for the frame — anything short of that and the original
            // metadata verdict stands, under its original name.
            if probe != nil,
               !RuleSwitches.isDisabled("wall.metadataSuspects"),
               let reason = MetadataPrefilter.suspectClass(
                   asset, configuration: configuration
               ) {
                // Flat bar here, deliberately not the face-tiered one. The
                // tiering exists because the *Vision* walls' faceless kills
                // are usually right (jobsite documentation); the metadata
                // classes' faceless kills are usually thumbnails and
                // received re-encodes of real photographs, whose tiny frames
                // often defeat face detection — and the measured re-admission
                // cost of the flat bar on this class was 4 junk frames
                // against 11 memories.
                let p = probeScores[asset.stableID]
                // THE SCREENSHOT ARM IS 0/5 ON HIS OWN ROLL. Of the five
                // frames this rule kills in the reference feed, five are
                // hand-labelled `nice` and none is `never`: zero precision,
                // and four of the five carry faces. A screenshot flag says
                // how a file was made, and a screenshot of a photograph of
                // people is a photograph of people — the counterexample class
                // the doctrine has always had.
                //
                // So the arm spares a frame that shows a face and reads as no
                // text at all. Text geometry is what keeps chat screenshots,
                // memes-with-people and photographed squad lists condemned;
                // without it this would be a hole rather than a guard.
                // Measured cost on his roll: zero junk frames.
                let screenshotFaceSpared = reason == .screenshot
                    && !RuleSwitches.isDisabled("wall.screenshotFaceGuard")
                    && signal.faceCount > 0
                    // Explicitly zero, not `?? 0`: nil means the text
                    // question was never asked (the simulator's stand-in
                    // signals), and an unasked question must not buy an
                    // exemption.
                    && signal.textRegionCount == 0
                if screenshotFaceSpared {
                    dispositions[asset.stableID] = .available
                } else if let p, p <= configuration.junkProbeKeepThreshold {
                    dispositions[asset.stableID] = .available
                } else {
                    dispositions[asset.stableID] = .junk(reason: reason)
                }
                continue
            }
            if let p = probeScores[asset.stableID],
               p <= rescueThreshold(for: signal, configuration: configuration),
               !speaksOnlyUnattestedNames(asset),
               // …and qualified the same way for a CLIP. The probe reads one
               // frame's pixels; `recordsAScreen` reads the clip's own
               // sampled frames, and a vouch off the prettiest of twelve is
               // not evidence against the four that say `screenshot 0.89`.
               !recordsAScreen(signal) {
                // A rescue, not a promotion. Near-duplicate collapsing below
                // still applies: this says the frame is a memory, not that it
                // is the best frame of its moment. And it is QUALIFIED by
                // the witness doctrine above: a headerless, GPS-less frame
                // whose sentence names only entities this roll's own camera
                // has never spoken falls through to the provenance rules,
                // whatever its pixels look like — the Verstappen garage
                // save and the Newcastle transfer photo both wore
                // memory-shaped pixels through this exact door. Headerless
                // there means the qualification's reading of the header, not
                // the probe's: unprobed is the state every real pass is in.
                dispositions[asset.stableID] = .available
                continue
            }
            // SOMEONE IS IN THE ROOM. `isDocumentationScene` has had this
            // guard since it was written; the semantic walls beside it did
            // not, and `aestheticFloor` had `faceCount < 2` instead — which
            // means one large face never saved anything.
            //
            // Measured on camroll1, a real 2007-2012 family roll: the
            // semantic stack and the aesthetic floor kill 132 frames there,
            // and 18 of them contain a face filling 1.8% or more of the
            // frame. All 18 were rendered and looked at; 17 are unambiguous
            // family memories — two newborns in hospital caps, a baby at a
            // keyboard, a mother reading, the B&W boy holding a camera, the
            // girl in a pirate eye-patch. The whole bill on the owner's own
            // roll is ONE junk frame: none of his 53 aestheticFloor kills has
            // any face at all, and exactly 1 of his 354 semanticUtility kills
            // has a big one.
            //
            // Semantic classification of photo content does not travel
            // between rolls — that is the doctrine. A face filling real frame
            // area is the exception that does, because it is a fact about
            // acquisition as much as about subject: no screenshot of a
            // spreadsheet has one.
            //
            // WITH ONE EXCLUSION, and it is the failure mode the research
            // named: a photographed squad list and a passport spread both
            // carry card portraits ABOVE the area bar at close range, and
            // `isSemanticUtility` opens by condemning a confident screenshot
            // "even when it is full of people" because that rule was measured
            // against real screenshots that reached the feed. A face may not
            // override a label that names the artefact outright. Costs
            // nothing on either roll: with the exclusion in place the guard
            // still takes all 18 camroll1 frames off the wall and still moves
            // exactly one frame on his.
            //
            // AND ONE CLAUSE THE RESEARCH DID NOT HAVE. A blanket face guard
            // re-admits the meme: `QualityRankingRegressionTests` pins a
            // frame with a face filling 9% of it and text covering 38%, and
            // the un-clauses guard freed it. A photograph of a person and a
            // caption laid over a person are the same pixels to a face
            // detector and different things entirely, and text geometry is
            // the only signal that separates them — which is exactly what the
            // learned-wall face-veto research concluded independently. So the
            // guard applies only where the frame reads as clean.
            //
            // The bill is real and it is stated here rather than in a
            // footnote: 4 of the 18 camroll1 frames stay on the wall (three
            // `semantic.textOrDocument` kills at 0.26-0.88 coverage and one
            // aesthetic-floor frame at 0.067), because by text geometry they
            // are indistinguishable from the meme the test pins. 14 come off.
            let textCoverage = signal.textRegionCoverage ?? 1
            let bigFaceSpared = !RuleSwitches.isDisabled("wall.bigFaceGuard")
                && signal.hasBigFace
                && !Self.hasDefinitiveUtilityLabel(signal)
                && textCoverage < Self.bigFaceGuardTextCoverageCeiling
            if recordsAScreen(signal) {
                // Ahead of the big-face guard on purpose: the face this clip
                // offers is a face ON the screen it recorded. See
                // `recordsAScreen`.
                dispositions[asset.stableID] = .junk(reason: .semanticUtility)
            } else if signal.isUtility,
               !RuleSwitches.isDisabled("wall.utilityVision"),
               isCorroboratedUtility(signal, configuration: configuration) {
                dispositions[asset.stableID] = .junk(reason: .utilityVision)
            } else if !bigFaceSpared,
                      !RuleSwitches.isDisabled("wall.semanticUtility"),
                      isSemanticUtility(signal, configuration: configuration) {
                dispositions[asset.stableID] = .junk(reason: .semanticUtility)
            } else if !bigFaceSpared,
                      !RuleSwitches.isDisabled("wall.photographedScreen"),
                      isPhotographedScreen(signal) {
                dispositions[asset.stableID] = .junk(reason: .semanticUtility)
            } else if !bigFaceSpared,
                      !RuleSwitches.isDisabled("wall.definiteUtilitySubject"),
                      isDefiniteUtilitySubject(signal) {
                dispositions[asset.stableID] = .junk(reason: .semanticUtility)
            } else if !RuleSwitches.isDisabled("wall.savedImage"),
                      isSavedMediaWithoutContext(
                asset,
                signal: signal,
                gpsIsNorm: gpsIsNorm,
                nearRealCapture: nearRealCapture(asset),
                sessionCompanions: sessionCompanions(asset),
                headerIsNorm: headerIsNorm,
                typicalLongSide: typicalLongSide,
                speaksOnlyUnattestedNames: speaksOnlyUnattestedNames(asset),
                configuration: configuration
            ) {
                dispositions[asset.stableID] = .junk(reason: .savedImage)
            } else if enforceAestheticFloor,
                      !bigFaceSpared,
                      !RuleSwitches.isDisabled("wall.aestheticFloor"),
                      signal.aestheticScore < floor,
                      !isExperienceMoment(signal),
                      // Two or more faces is people together, and people
                      // together are never discarded for exposure. The clip the
                      // owner missed most — three friends arm in arm at a night
                      // concert — scored 0.10 and died here, and it could not
                      // be saved by the experience-moment escape because that
                      // has an aesthetic guard of its own. A dark, noisy frame
                      // of your friends is not a bad photo of a landscape; it
                      // is the photo.
                      signal.faceCount < 2 {
                dispositions[asset.stableID] = .junk(reason: .aestheticFloor)
            } else {
                dispositions[asset.stableID] = .available
            }
        }

        var union = ReplayUnionFind(ids: sortedAssets.map(\.stableID))
        for session in sessions {
            let eligible = session.assetIDs
                .compactMap { assetsByID[$0] }
                .filter {
                    if case .available? = dispositions[$0.stableID] { return true }
                    return false
                }
                .sorted {
                    $0.creationDate == $1.creationDate
                        ? $0.stableID < $1.stableID
                        : $0.creationDate < $1.creationDate
                }
            guard eligible.count > 1 else { continue }
            let burstGroups = Dictionary(
                grouping: eligible.filter { $0.burstID != nil },
                by: { $0.burstID! }
            )
            for group in burstGroups.values {
                guard let first = group.first else { continue }
                for sibling in group.dropFirst() {
                    union.join(first.stableID, sibling.stableID)
                }
            }
            let rapidWindow = max(60, configuration.burstMaximumGap * 5)
            for lhsIndex in 0..<(eligible.count - 1) {
                for rhsIndex in (lhsIndex + 1)..<eligible.count {
                    let lhs = eligible[lhsIndex]
                    let rhs = eligible[rhsIndex]
                    let captureGap = rhs.creationDate.timeIntervalSince(lhs.creationDate)
                    if captureGap > rapidWindow { break }
                    // A label-identity collapse was tried here (sparkler-cake
                    // shots defeat embeddings) and REMOVED after a device
                    // discard audit: generic vocabularies (people/child/baby)
                    // made it collapse entire real sessions — a jet-ski ride,
                    // a whole baby photoshoot — starving every story
                    // archetype. Embedding distance under rapid capture is
                    // the only session-time collapse — and only truly rapid:
                    // uniform scenes (open water, sky) measure under the
                    // dupe distance between genuinely different moments, and
                    // union-find chains a whole ride together across a
                    // minute-scale window. Twelve seconds is a tap-storm.
                    let nearDuplicate: Bool
                    if let lhsVector = signals[lhs.stableID]?.featureVector,
                       let rhsVector = signals[rhs.stableID]?.featureVector,
                       let distance = ReplayMath.vectorDistance(lhsVector, rhsVector) {
                        // Fitted, not asserted. Distance alone at 0.30
                        // recalls 43.6% of hand-labelled same-moment pairs
                        // (F1 0.62, held-out 0.47); the clock alone beats it
                        // (AUC 0.958 to 0.946) and the two together reach
                        // F1 0.87, held-out 0.78, over 13,260 labelled
                        // same-day pairs. Both axes, or neither.
                        nearDuplicate = distance <= configuration.sameMomentDistance
                            && captureGap
                                <= min(configuration.sameMomentWindow, rapidWindow)
                    } else {
                        nearDuplicate = false
                    }
                    if nearDuplicate {
                        union.join(lhs.stableID, rhs.stableID)
                    }
                }
            }
        }

        let availableIDs = sortedAssets.compactMap { asset -> String? in
            if case .available? = dispositions[asset.stableID] { return asset.stableID }
            return nil
        }
        let groups = Dictionary(grouping: availableIDs, by: { union.root(of: $0) })
        var siblings: [String: [String]] = [:]
        for group in groups.values where group.count > 1 {
            // ONE scoring closure for keeper choice and keep ordering. These
            // used to be two hand-copied sorts that disagreed on the
            // isFavorite bonus, so a favourite could win the keeper sort yet
            // fall outside `ordered.prefix(keepCount)` — and then be written
            // as `.deduped(keptSiblingID: <itself>)`, silently dropping the
            // one frame the user starred (real instance: 2830D0F9).
            let dedupeScore: (String) -> Double = { id in
                (signals[id]?.aestheticScore ?? 0.5)
                    + min(0.09, Double(signals[id]?.faceCount ?? 0) * 0.03)
                    + ((assetsByID[id]?.isFavorite ?? false) ? 0.015 : 0)
            }
            // Faces change between "identical" frames — the expression is the
            // memory, and collapsing a portrait burst to one keeper left whole
            // sessions (a mother and baby, a cohort at a sign) with too little
            // material to form a story at all, so the day shipped a lone hero
            // or nothing. Keep a few of the best when people are in frame;
            // landscapes and objects still collapse to one.
            // MEASURED, do not re-buy: loosening this — either the audited
            // "faceCount >= 2 of any size" trigger or a 0.4% area bar —
            // LOST 3-4 covered clusters and added 1-2 junk on the labelled
            // roll. Keeping more siblings floods pools and displaces better
            // material downstream. The 1%-of-frame bar stays; the knob
            // exists for the rules-on-trial ablation.
            let peopled = group.contains { id in
                signals[id]?.faceRects.contains {
                    $0.width * $0.height
                        >= configuration.dedupePeopledMinimumFaceArea
                } ?? false
            }
            let ordered = group.sorted { lhs, rhs in
                let lhsScore = dedupeScore(lhs)
                let rhsScore = dedupeScore(rhs)
                return lhsScore == rhsScore ? lhs < rhs : lhsScore > rhsScore
            }
            let keeper = ordered.first!
            let keepCount = peopled
                ? min(ordered.count, max(1, configuration.dedupePeopleKeepCount))
                : 1
            let kept = Set(ordered.prefix(keepCount))
            assert(kept.contains(keeper), "dedupe keeper must be among kept frames")
            let collapsed = group.filter { !kept.contains($0) }.sorted()
            siblings[keeper] = collapsed
            for assetID in collapsed {
                dispositions[assetID] = .deduped(keptSiblingID: keeper)
            }
        }

        let decisions = sortedAssets.map {
            AssetDecision(
                assetID: $0.stableID,
                disposition: dispositions[$0.stableID] ?? .pendingVision
            )
        }
        let surviving = decisions.compactMap { decision -> String? in
            if case .available = decision.disposition { return decision.assetID }
            return nil
        }
        let survivingSet = Set(surviving)
        return DedupeResult(
            availableAssetIDs: surviving,
            decisions: decisions,
            siblingsByKeptID: siblings,
            unsureAssetIDs: unsureAssetIDs.sorted(),
            downloadSessionAssetIDs: downloadSessionMemberIDs
                .filter(survivingSet.contains).sorted()
        )
    }

    /// Vision's general-purpose utility bit misses photographed monitors and
    /// text-heavy saved images on real libraries. Combine high-confidence
    /// semantic evidence with text *geometry* (never recognized text) so a
    /// small street sign remains eligible while screenshots, documents,
    /// receipts, whiteboards, code screens, and large-caption memes do not.
    /// Vision's `isUtility` asks whether an image looks non-memorable, not
    /// whether it is a document. Measured on a real camera roll it fires on
    /// roughly half of all photos — most with no text at all and an aesthetic
    /// score near the library median — so trusting it alone discards ordinary
    /// snapshots and starves the feed. Require it to be corroborated by actual
    /// evidence of a utility capture, and never discard a photo of people.
    static func isCorroboratedUtility(
        _ signal: VisionSignals,
        configuration: TuningConfiguration
    ) -> Bool {
        // COMPANY vetoes, not faces. The blanket faces-veto kept four camera
        // photos of a game's transfer screen in the feed: the player cards
        // ON the screen read as one to seven faces, every one under 0.7% of
        // the frame, and the veto handed the whole frame an exemption from
        // its own utility bit. Faces on screens are content, not company —
        // `isPhotographedScreen` says so in as many words — so the veto is
        // the same company bar the acquisition and utility-solo arms use:
        // someone whose face covers real area is in the room with the
        // camera, and their photo is never discarded here.
        if RuleSwitches.isDisabled("wall.contentFaces") {
            guard signal.faceCount == 0 else { return false }
        } else {
            guard !hasCompanyInFrame(signal) else { return false }
        }
        if isSemanticUtility(signal, configuration: configuration) {
            return true
        }
        // A photographed screen is a utility capture whatever else is in the
        // frame. `isSemanticUtility` only accepts a screen alongside a document
        // label, which misses the common case: a phone photo of a TV or monitor
        // whose on-screen text is too blurry for text detection to register.
        let screenLabels: Set<String> = [
            "television", "tv", "screen", "computer screen", "display",
            "monitor", "laptop", "computer", "projection screen"
        ]
        if signal.sceneLabels.contains(where: {
            $0.confidence >= 0.30
                && screenLabels.contains(
                    $0.label
                        .lowercased()
                        .replacingOccurrences(of: "_", with: " ")
                        .replacingOccurrences(of: "-", with: " ")
                )
        }) {
            return true
        }
        // Half the semantic-utility text bar still indicates a captured screen,
        // sign, or document rather than a scene.
        let textRegions = signal.textRegionCount ?? 0
        let textCoverage = signal.textRegionCoverage ?? 0
        if textRegions >= max(1, configuration.semanticUtilityTextRegionCount / 2)
            || textCoverage >= configuration.semanticUtilityTextCoverage / 2 {
            return true
        }
        // A genuinely poor frame that Vision also calls utility is junk; a
        // merely average one is somebody's ordinary photo.
        return signal.aestheticScore < configuration.utilityVisionAestheticCeiling
    }

    /// Names the first semantic rule that condemns a signal — used by tooling
    /// to attribute discard-audit kills to the exact rule so mistuned walls
    /// can be found and loosened, and by `PostVerdict.declinesAsUtilitySolo`
    /// as the roll's own utility vocabulary.
    ///
    /// IT ANSWERS FOR THE WALL THAT ACTUALLY RAN. Every arm below is gated on
    /// the same `RuleSwitches` name the wall gates its own arm on, because
    /// the arms were previously switch-BLIND: an ablation sweep that took
    /// `wall.semanticUtility` off still read `semantic.textOrDocument` in the
    /// attribution histogram, so the instrument that prices a rule reported
    /// the rule firing in the very run that proved it was not. Worse, the
    /// solo-utility verdict arm reads these names to convict, so an ablated
    /// wall kept declining posts through the gate's back door. With every
    /// switch at its default — which is every shipping run — nothing here
    /// moves; the whole change is visible only under `REPLAY_DISABLE`.
    public static func junkAttribution(
        _ signal: VisionSignals,
        configuration: TuningConfiguration = .default
    ) -> String? {
        if !RuleSwitches.isDisabled("wall.personalDocument"),
           PersonalDocument.isPresent(in: signal) {
            return "semantic.personalDocument"
        }
        // Same order as the wall: the clip poll runs first there too.
        // (`recordsAScreen` asks `wall.screenRecordedClip` for itself.)
        if recordsAScreen(signal) { return "semantic.screenRecordedClip" }
        if signal.isUtility,
           !RuleSwitches.isDisabled("wall.utilityVision"),
           isCorroboratedUtility(signal, configuration: configuration) {
            if isSemanticUtility(signal, configuration: configuration) {
                return "utilityVision.semantic"
            }
            let textRegions = signal.textRegionCount ?? 0
            let textCoverage = signal.textRegionCoverage ?? 0
            if textRegions >= max(1, configuration.semanticUtilityTextRegionCount / 2)
                || textCoverage >= configuration.semanticUtilityTextCoverage / 2 {
                return "utilityVision.halfText"
            }
            if signal.aestheticScore < configuration.utilityVisionAestheticCeiling {
                return "utilityVision.lowAesthetic"
            }
            return "utilityVision.screenLabel"
        }
        if !RuleSwitches.isDisabled("wall.semanticUtility"),
           isSemanticUtility(signal, configuration: configuration) {
            return "semantic.textOrDocument"
        }
        if !RuleSwitches.isDisabled("wall.photographedScreen"),
           isPhotographedScreen(signal) {
            return "semantic.photographedScreen"
        }
        if !RuleSwitches.isDisabled("wall.definiteUtilitySubject"),
           let top = signal.sceneLabels.first,
           top.confidence >= definiteUtilityTopConfidence,
           EventWorthiness.utilitySubjects.contains(top.label),
           !EventWorthiness.countsPeople(signal) {
            return "semantic.utilityTopLabel(\(top.label))"
        }
        // DELIBERATELY UNGATED, and the one arm that is. The documentation
        // wall STOOD DOWN at intake (see `isDefiniteUtilitySubject`) and the
        // stand-down's own note says the arm "still names frames
        // diagnostically via `junkAttribution`" — naming a class the wall
        // chose not to convict is exactly this arm's remaining job. Nothing
        // that CONVICTS reads it: `declinesAsUtilitySolo` admits only the
        // `utilityVision.*` / text / screen family and excludes this name by
        // hand, for the reason recorded there.
        if EventWorthiness.isDocumentationScene(signal, strict: true) {
            return "semantic.documentationScene"
        }
        return nil
    }

    /// Downloaded and messenger-received media wear non-camera shapes: small
    /// long sides, missing GPS on a library where real captures carry it,
    /// press-photo aspect ratios no capture mode emits. But the same
    /// metadata describes the group photo a friend AirDropped from last
    /// night — a device discard audit found concert group shots, a baby in
    /// sunglasses, and portraits of friends dying to metadata-only rules.
    /// Two things spare a suspicious frame: people in it AND capture-time
    /// adjacency to this user's own real photography (the friend's photo
    /// arrives around the shared moment; the Mbappé press save at homework
    /// o'clock is temporally alone).
    static func isSavedMediaWithoutContext(
        _ asset: AssetRecord,
        signal: VisionSignals,
        gpsIsNorm: Bool,
        nearRealCapture: Bool,
        sessionCompanions: Int = 0,
        /// Whether this roll's probed capture-sized photos overwhelmingly
        /// carry a camera header — the attestation twin of `gpsIsNorm`.
        /// False (the default) keeps the probed-foreign arm silent.
        headerIsNorm: Bool = false,
        /// Median long side of this library's own photos. Zero means unknown,
        /// which keeps the original absolute behaviour.
        typicalLongSide: Int = 0,
        /// The witness test's answer for this asset, computed by the wall
        /// against the roll's attested name index. False (the default) simply
        /// withholds one of the three affirmative witnesses below.
        speaksOnlyUnattestedNames: Bool = false,
        configuration: TuningConfiguration = .default
    ) -> Bool {
        guard !asset.isFavorite, !asset.isScreenshot else { return false }
        let longSide = max(asset.pixelWidth, asset.pixelHeight)
        let shortSide = min(asset.pixelWidth, asset.pixelHeight)
        guard longSide > 0, shortSide > 0 else { return false }
        // A CLIP NEEDS AN ACCUSER — see `clipStatesAcquisition`. Every band
        // below is an absence, and the owner's own 10cc footage is what
        // absences convict. Ahead of the bands rather than behind them so the
        // shape arm and the probed-foreign arm are re-founded together: both
        // read "no coordinate", and neither is a witness.
        if asset.mediaType == .video,
           !RuleSwitches.isDisabled("wall.clipJunkNeedsEvidence"),
           !clipStatesAcquisition(
               asset,
               signal: signal,
               configuration: configuration,
               speaksOnlyUnattestedNames: speaksOnlyUnattestedNames
           ) {
            return false
        }

        let suspicious: Bool
        // Small in absolute terms AND small for this library. A collection
        // whose own camera tops out at 500px has no "too small to be a photo"
        // band, and treating one as if it did discards the whole roll.
        let smallForLibrary = typicalLongSide <= 0
            || longSide * 10 < typicalLongSide * 7
        if asset.mediaType == .video {
            suspicious = gpsIsNorm && longSide < 2000 && asset.coordinate == nil
        } else if longSide < 1600, smallForLibrary {
            suspicious = true
        } else if gpsIsNorm, asset.coordinate == nil {
            if longSide < 2400 {
                suspicious = true
            } else {
                let aspect = Double(longSide) / Double(shortSide)
                let cameraAspects = [1.0, 4.0 / 3.0, 3.0 / 2.0, 16.0 / 9.0, 2.16]
                suspicious = !cameraAspects.contains { abs(aspect - $0) <= 0.05 }
            }
        } else {
            suspicious = false
        }
        // THE PROBE'S OWN ANSWER OUTRANKS SHAPE. When the metadata probe has
        // RUN and found no camera header, and the frame carries no
        // coordinate either, the file did not come off this camera — the
        // shape tests above exist to guess exactly this fact from proxies.
        // A De Gea stat graphic, a Hamilton trophy press photo and a
        // five-frame Mourinho video-call strip all shipped wearing sizes the
        // shape bands happen to permit. The rescues below still stand
        // unchanged — the family-sent group photo keeps its faces-and-
        // adjacency escape — and `nil` (unprobed) stays exactly as it was.
        let probedForeign = headerIsNorm
            && asset.provenance.headerProvenAbsent
            && !asset.provenance.hasCaptureCoordinate
            && !RuleSwitches.isDisabled("wall.probedForeign")
        guard suspicious || probedForeign else { return false }
        // Downloads arrive alone or in twos; a whole afternoon of them is a
        // camera. Seventeen frames and six videos of an ATV ride across the
        // highlands — shot on a mount, so no GPS and an odd frame size — were
        // discarded to the last frame until this ran.
        if sessionCompanions >= 3 { return false }
        // A group of real-sized faces with no caption text is a moment
        // someone shared BECAUSE it matters — a 1290×968 WhatsApp photo of
        // three suited friends died here while single-face celebrity saves
        // (the meme heartland) still need the adjacency escape below.
        let realFaces = signal.faceRects.filter {
            $0.width * $0.height >= companyFaceMinimumArea
        }.count
        // A crowd is a group photo of people who were there. Faces measured
        // at frame scale miss it — a ten-person team shot from six feet back
        // puts every face under a percent of the frame — so the raw count
        // carries this one, with text coverage keeping captioned memes out.
        if signal.faceCount >= 4, (signal.textRegionCoverage ?? 0) < 0.25 {
            return false
        }
        if realFaces >= 3 { return false }
        if realFaces >= 2, (signal.textRegionCoverage ?? 0) < 0.05 {
            return false
        }
        let hasPeople = signal.faceCount > 0
        return !(hasPeople && nearRealCapture)
    }

    /// A CLIP'S PROVENANCE IS NOT ITS PRETTIEST FRAME.
    ///
    /// Round 14 shipped a saved Twitter video — `@Treeez`, "Which FOOTBALLER
    /// made 2020 their year?", 11.3K quote tweets and 196.9K likes printed
    /// across it — welded to three photographs of a white dog under the
    /// headline "dog took over january". Every provenance wall passed it, and
    /// the trace says why in one line: a video's TOP-LEVEL `VisionSignals` is
    /// the signal of ONE sampled frame, chosen by aesthetic score, and this
    /// clip's prettiest frame is the football footage the tweet was carrying.
    /// It reads `people 0.84 / adult 0.84` with a face filling 5.8% of it —
    /// a footballer's face, at company scale, which the big-face guard then
    /// spends on sparing the whole frame from every semantic wall.
    ///
    /// The evidence was never missing. Four of the clip's twelve sampled
    /// frames read `document`/`screenshot` at **0.81–0.89**, and two of them
    /// carry Vision's own utility bit. Nobody looked, because
    /// `isPhotographedScreen` and its neighbours read `signal.sceneLabels`
    /// and `signal.sceneLabels` on a clip is the aesthetic pick.
    /// `PostVerdict.topLabelConfidence` already states the doctrine for the
    /// other direction — *"a clip's own frames are considered too"* — and
    /// this is the same sentence said about provenance.
    ///
    /// SO THE CLIP IS POLLED, and the bars are what the roll measured:
    ///
    ///  * `screenClipConfidence` 0.70 — the label bar. The convicted frames
    ///    on his roll sit at 0.81–0.89; nothing near the bar is marginal.
    ///  * `screenClipMinimumFrames` 3 AND `screenClipShare` 0.25 — a QUARTER
    ///    of the clip, never fewer than three frames. One frame that pans
    ///    across a television is a moment; a third of a clip that is a
    ///    screen is a recording of one.
    ///
    /// MEASURED, ON ALL THREE ROLLS. `library-bloom` (15,446 assets, 3,667
    /// clips): 96 clips convicted, of which **exactly one had been delivered**
    /// — the offender. `lib2run` and `lib300run`: zero, at every bar swept
    /// (0.60–0.85 × 0.25–0.60), so the synthetic rolls come out unchanged.
    /// Fourteen convictions read at random are a TikTok save, a Twitter save,
    /// a Snapchat capture, a FIFA draft screen, a betting stream, an iOS
    /// screen-mirroring capture, a video-editor UI — every one of them a
    /// recording of a screen, and not one a memory.
    ///
    /// AND IT IS NOT BEHIND THE BIG-FACE GUARD, for the reason the guard's
    /// own neighbours already give: *faces on screens are content, not
    /// company*. A clip whose sampled frames are a third screenshot has
    /// answered the question the face was being asked to answer.
    static func recordsAScreen(_ signal: VisionSignals) -> Bool {
        guard !RuleSwitches.isDisabled("wall.screenRecordedClip"),
              !signal.videoFrames.isEmpty
        else { return false }
        let screenish = signal.videoFrames.filter { frame in
            frame.sceneLabels.contains {
                $0.confidence >= screenClipConfidence
                    && screenClipLabels.contains($0.label.lowercased())
            }
        }.count
        let share = Int(
            (Double(signal.videoFrames.count) * screenClipShare).rounded()
        )
        return screenish >= max(screenClipMinimumFrames, share)
    }

    /// The two labels Vision emits for a captured interface. Deliberately not
    /// the wider `screenLabels` vocabulary below: `television`, `monitor` and
    /// `laptop` are things that appear IN somebody's living room, and a clip
    /// of a family evening with a TV in the corner must keep its seat.
    static let screenClipLabels: Set<String> = ["screenshot", "document"]
    static let screenClipConfidence = 0.70
    static let screenClipMinimumFrames = 3
    static let screenClipShare = 0.25

    /// A camera photo *of* a screen — TV across the room, laptop lecture,
    /// game UI, projector slide. The screenshot flag and PNG provenance
    /// cannot catch these (they are real HEIC camera captures), and the
    /// utility bit is vetoed by the faces that appear ON the screen: a
    /// lecturer, game-card portraits. Faces on screens are content, not
    /// company, so here only a *large* face (someone actually in the room)
    /// protects the photo, and stage/performance context keeps concert
    /// screens as part of the moment.
    static func isPhotographedScreen(_ signal: VisionSignals) -> Bool {
        func normalized(_ label: String) -> String {
            label
                .lowercased()
                .replacingOccurrences(of: "_", with: " ")
                .replacingOccurrences(of: "-", with: " ")
        }
        let screenLabels: Set<String> = [
            "television", "tv", "screen", "computer screen", "display",
            "monitor", "computer monitor", "laptop", "computer",
            "projection screen", "consumer electronics", "screenshot"
        ]
        // Two ways in: a screen-named top label, or a grid of sub-percent
        // faces under a document/screenshot/sign label — the signature of a
        // filmed game screen or card collection (a FIFA squad screen shipped
        // with people:0.85 as its top label; its seven "faces" together
        // covered under 3% of the frame, while every real group photo
        // measured has at least one face near 1%).
        let screenTopLabel = signal.sceneLabels.prefix(3).contains {
            $0.confidence >= 0.34 && screenLabels.contains(normalized($0.label))
        }
        let flatMediaLabels: Set<String> = ["document", "screenshot", "sign"]
        // Nobody films a television outdoors under open sky: a cohort posed
        // in front of a big logo sign reads as tiny faces + "sign" too, and
        // nineteen frames of a real Meta-HQ visit died that way.
        let outdoors = signal.sceneLabels.contains {
            $0.confidence >= 0.5
                && ["outdoor", "sky", "land", "grass"].contains(normalized($0.label))
        }
        // The original arm required a flat-media label in the top three at
        // 0.34, and four FIFA transfer screens shipped past it: the
        // classifier reads the screen's CONTENT — `people` 0.47–0.78 off the
        // player-card portraits — and the screen itself surfaces at position
        // four (`consumer_electronics` 0.33, `sign` 0.28, `screenshot` 0.21).
        // So when the face evidence is a card grid (three or more faces, all
        // sub-0.7%), any screen or flat-media word in the top FOUR at 0.20
        // convicts. Bars swept against the full 15,447-asset device roll:
        // this exact shape convicts 20 frames, every reviewable one of them
        // a filmed game screen, a stream capture or a flyer, and all six
        // that had been DELIVERED; one label-window step tighter loses two
        // of the shipped screens. Company and big faces still walk (below),
        // and outdoors still vetoes — the Meta-HQ cohort keeps its frames.
        let cardGrid = !RuleSwitches.isDisabled("wall.screenCardGrid")
        let gridVocabulary = cardGrid
            ? flatMediaLabels.union(screenLabels) : flatMediaLabels
        let tinyFaceGrid = !outdoors
            && signal.faceCount >= (cardGrid ? 3 : 4)
            && !signal.faceRects.contains { $0.width * $0.height >= 0.007 }
            && signal.sceneLabels.prefix(cardGrid ? 4 : 3).contains {
                $0.confidence >= (cardGrid ? 0.20 : 0.34)
                    && gridVocabulary.contains(normalized($0.label))
            }
        // A PROJECTED SLIDE IS A SCREEN WEARING A CLASSROOM. The lecture
        // frame reads people 0.73 / adult 0.73 / office_supplies 0.35 /
        // whiteboard 0.35 — the board one position outside the top-three
        // window, in vocabulary the screen list never carried — and the solo
        // it anchored was the exact post the utility-solo verdict was built
        // on. Indoors only: swept on the device roll, the fourth-position
        // widening convicts four delivered frames, and the two that are not
        // screens are gadgets on grass, which the outdoors veto keeps.
        let boardLabels: Set<String> = [
            "whiteboard", "blackboard", "projector", "projection"
        ]
        let projectedBoard = cardGrid && !outdoors
            && signal.sceneLabels.prefix(4).contains {
                $0.confidence >= 0.34
                    && (screenLabels.contains(normalized($0.label))
                        || boardLabels.contains(normalized($0.label)))
            }
        guard screenTopLabel || tinyFaceGrid || projectedBoard else {
            return false
        }
        let experienceContext: Set<String> = [
            "concert", "crowd", "stage", "performance", "festival",
            "audience", "night club", "musician", "band"
        ]
        if signal.sceneLabels.contains(where: {
            $0.confidence >= 0.25 && experienceContext.contains(normalized($0.label))
        }) {
            return false
        }
        // Someone physically present reads as a face covering real frame
        // area; a face on a distant TV or a game card does not. A group of
        // real-sized faces is exempt even when no single face is large —
        // but a dozen sub-percent card portraits is a screen, not a group.
        if signal.faceCount >= 3,
           hasCompanyInFrame(signal) {
            return false
        }
        return !signal.hasBigFace
    }

    /// How confidently this roll must name a utility subject before the top
    /// label alone convicts the frame.
    ///
    /// One definition, two consumers — the rule below and `junkAttribution`'s
    /// `semantic.utilityTopLabel` arm — because a bar that two sites spell
    /// separately is a bar that drifts.
    ///
    /// SWEPT AGAINST THE ROLL'S OWN DISTRIBUTION, not chosen. On his library
    /// 1,015 of 2,771 scored frames (37%) top-label as a utility subject, and
    /// 0.55 sits near the 30th percentile of their confidences — it condemns
    /// 710 of the 1,015. Walking the bar up the percentiles of that same
    /// distribution (p40 0.67, p50 0.77, p60 0.83, p75 0.90) is what the
    /// sweep measured; see the value chosen below for what it bought and what
    /// the publication verdict caught on the way through.
    ///
    /// Overridable for that sweep by `REPLAY_CFG_definiteUtilityTopConfidence`
    /// so walking it costs a run rather than a rebuild. Read once: this sits
    /// inside a per-asset loop and `ProcessInfo.environment` bridges the whole
    /// environ block on every access (see `EnvironmentFlags`).
    static let definiteUtilityTopConfidence: Double = {
        let fallback = 0.55
        guard let raw = ProcessInfo.processInfo
            .environment["REPLAY_CFG_definiteUtilityTopConfidence"],
              let value = Double(raw) else { return fallback }
        return value
    }()

    /// A frame whose *top* label is a utility subject at high confidence and
    /// which shows no real person is an appliance/errand photo, whatever
    /// event it was captured inside. Feed audits found machine:0.98 frames
    /// riding into montages because event-level worthiness averaged them
    /// away. Confidence is deliberately high: a 0.17 "machine" is a scene
    /// that merely contains machinery.
    static func isDefiniteUtilitySubject(_ signal: VisionSignals) -> Bool {
        if let top = signal.sceneLabels.first,
           top.confidence >= definiteUtilityTopConfidence,
           EventWorthiness.utilitySubjects.contains(top.label),
           !EventWorthiness.countsPeople(signal) {
            return true
        }
        // THE DOCUMENTATION ARM STANDS DOWN AT INTAKE (the owner's
        // generous-in / strict-out doctrine, measured before believed).
        // The wall sweep found intake is not the binding constraint —
        // ablating this arm alone buys 69% of everything loosening can
        // ever buy (+24 shipped frames, +9 whole moments, 0 provenance
        // violations, verdict declines 4 -> 5, holds at 300 assets) — and
        // the eyes-pass over its 41 marginal admits found the white dog
        // four times, the owner's father with a medal round his neck, his
        // parents in front of the Bay Bridge, and a studio-lot Ferrari,
        // against two frames of genuine documentation (a bearing heater,
        // wall wiring). A wall that eats ten memories to stop two errands
        // is doing the verdict's job, badly, in the wrong place; the junk
        // probe, the screen walls and PostVerdict remain, and the arm
        // still names frames diagnostically via `junkAttribution`.
        // WRITING KEEPS THE WALL. A passport spread, a printed page, a
        // handwritten list — frames whose labels say the subject IS a
        // document — are the class this wall exists for and the class the
        // eyes-pass found none of among its false kills. The stand-down is
        // for the CO-OCCURRENCE convictions (errands, construction,
        // interiors), which is where the dog and the medal died. World
        // signage ("sign") deliberately does not keep the wall: a sign is
        // place evidence before it is a document, and the Meta-HQ cohort
        // died to sign-vocabulary once already.
        let writing: Set<String> = [
            "document", "printed page", "handwriting", "screenshot"
        ]
        let carriesWriting = signal.sceneLabels.prefix(6).contains {
            $0.confidence >= 0.15
                && writing.contains(
                    $0.label
                        .lowercased()
                        .replacingOccurrences(of: "_", with: " ")
                        .replacingOccurrences(of: "-", with: " ")
                )
        }
        if carriesWriting
            || RuleSwitches.isDisabled("wall.documentationDefersToVerdict") {
            // Construction shots, snag lists, and projected slides are
            // named by label co-occurrence, not by any single label; the
            // strict form carries guards for real interiors, ruins, pets.
            return EventWorthiness.isDocumentationScene(signal, strict: true)
        }
        return false
    }

    /// Concerts, festivals, fireworks, parties: dark, blurred, and loud —
    /// and exactly the frames people keep forever. Vision's aesthetic model
    /// grades them like failed landscape photography (a beloved 80-second
    /// crowd video died at ae=0.38), so experience context earns an exemption
    /// from the adaptive floor. A tiny absolute bar still drops pocket
    /// videos and pure-black frames, and every semantic wall still applies.
    static let experienceContextLabels: Set<String> = [
        "concert", "crowd", "stage", "performance", "festival", "audience",
        "musician", "band", "celebration", "fireworks", "night_club",
        "party", "dancing"
    ]

    /// Is this frame IN an experience — concert, crowd, stage, party? The
    /// label half of `isExperienceMoment`, on its own, because the aesthetic
    /// half answers a different question (see `M2PostGeneration.isAliveClip`)
    /// and one caller needs this one without it.
    static func hasExperienceContext(_ signal: VisionSignals) -> Bool {
        signal.sceneLabels.contains {
            $0.confidence >= 0.30
                && experienceContextLabels.contains($0.label.lowercased())
        }
    }

    static func isExperienceMoment(_ signal: VisionSignals) -> Bool {
        guard signal.aestheticScore >= 0.15 else { return false }
        return hasExperienceContext(signal)
    }

    /// A CLIP WITH COMPANY IN IT, whatever the exposure meter thinks.
    ///
    /// The predicate itself lives here rather than in generation because two
    /// stages ask it — `M2PostGeneration.isAliveClip` at the in-post seat
    /// contests, and the ranker's budget wall when it decides which frames of
    /// a folded sitting travel — and a question two stages answer by two
    /// different rules is a question nobody has answered. The reasoning, the
    /// clip it was written for and the cost are all recorded at
    /// `M2PostGeneration.isAliveClip`; this is only the shape of the test.
    ///
    /// `faceBar` is the caller's own frame-scale bar for "somebody is in this"
    /// — `faceAreaBar`, discovered per library — because a typed 1% calls
    /// every distant person not a person, which is most of what a stadium
    /// looks like. Behind `rank.aliveClipsWinSeats`.
    ///
    /// **A CLIP'S LIFE IS THE LIFE ANYWHERE IN IT (H3, 0822).** The top-level
    /// `faceRects` of a video are one SAMPLED FRAME's answer — the first — and
    /// asking a still's question of something that moves is how the owner's
    /// missing concert video went missing. `AF171A43`, sixteen seconds of the
    /// crowd he was standing in, carries no face at t=0 and TWO at t=5.3 and
    /// one at t=6.6; the stage washes that shipped instead carry none in any
    /// sampled frame at all. So every sampled frame gets a vote, from
    /// `videoFrames`, which the pipeline has been storing all along. A still
    /// is unaffected: it has one frame and this reads it.
    public static func clipIsAlive(
        _ asset: AssetRecord,
        signal: VisionSignals?,
        faceBar: Double
    ) -> Bool {
        guard !RuleSwitches.isDisabled("rank.aliveClipsWinSeats"),
              asset.mediaType == .video,
              let signal,
              hasExperienceContext(signal)
        else { return false }
        if signal.faceRects.contains(where: { $0.width * $0.height >= faceBar }) {
            return true
        }
        guard !RuleSwitches.isDisabled("rank.clipLifeIsTheWholeClip")
        else { return false }
        return signal.videoFrames.contains { sampled in
            sampled.faceRects.contains { $0.width * $0.height >= faceBar }
        }
    }

    /// Swipe from one of these frames to the other: does the picture change?
    ///
    /// One definition, three consumers — the in-post cap, the whole-post wall,
    /// and stranded-frame absorption — because a page that three stages judge
    /// by three different rules is a page nobody has judged.
    ///
    /// Two frames are one moment on one page when they are close in BOTH the
    /// clock and the embedding. Each axis alone was measured and each alone is
    /// wrong, in opposite directions:
    ///
    /// * **Distance alone** was tried twice here and reverted twice
    ///   (269 → 192 posts), and it cannot see a serving line: nine frames of
    ///   one buffet counter sit 0.55–0.90 apart because the embedding is
    ///   looking at the food in the tray, not the counter it sits on.
    /// * **The clock alone** calls a concert a retake. Eight frames of one
    ///   show inside eighteen seconds are two performers, a stage screen, a
    ///   crowd in red smoke and a lone figure on the catwalk — eight different
    ///   photographs — and 46 seconds of a buffet line is nine different
    ///   dishes. Measured over every labelled same-day still pair, two frames
    ///   shot 0–5 s apart are the same picture to the owner only 48% of the
    ///   time. A rate rule would have deleted both of those posts.
    ///
    /// Together they decide: inside `sameMomentWindow` and under
    /// `sameMomentPageDistance`, 87% of pairs are ones the owner himself
    /// grouped as one picture.
    ///
    /// A frame the vector space cannot judge is never called a repeat — the
    /// same stance `capVisibleDuplicates` takes, for the same reason.
    public static func isSameMomentOnPage(
        lhsDate: Date,
        lhsVector: [Double]?,
        rhsDate: Date,
        rhsVector: [Double]?,
        configuration: TuningConfiguration
    ) -> Bool {
        guard abs(lhsDate.timeIntervalSince(rhsDate))
                <= configuration.sameMomentWindow
        else { return false }
        guard let lhsVector, let rhsVector,
              lhsVector.count >= 16, rhsVector.count >= 16,
              let distance = ReplayMath.vectorDistance(lhsVector, rhsVector)
        else { return false }
        return distance <= configuration.sameMomentPageDistance
    }

    /// How much text geometry a frame may carry and still be spared by the
    /// big-face guard. 0.06 is the same bar the learned-wall face-veto study
    /// arrived at from the other direction; the meme the regression suite
    /// pins sits at 0.38.
    static let bigFaceGuardTextCoverageCeiling = 0.06

    /// The labels that condemn a frame on their own, whatever else is in it.
    ///
    /// Includes the vocabulary Vision actually emits on a real camera roll
    /// (measured: document, printed page, handwriting, chart, diagram), not
    /// only the words a taxonomy would guess. Lifted out of
    /// `isSemanticUtility` so the big-face guard can refuse to override them:
    /// "a confident screenshot is a screenshot even when it is full of
    /// people" is a measured rule, and a face must not undo it.
    static let definitiveUtilityLabels: Set<String> = [
        "screenshot", "screen shot", "screen capture", "receipt",
        "whiteboard", "document scan", "source code", "spreadsheet",
        "presentation slide", "printed page", "handwriting", "chart",
        "diagram"
    ]

    /// True when one of those labels is present at strength — the frames the
    /// big-face guard must leave alone (a photographed squad list and a
    /// passport spread both carry card portraits above the area bar).
    static func hasDefinitiveUtilityLabel(_ signal: VisionSignals) -> Bool {
        signal.sceneLabels.contains { label in
            label.confidence >= 0.50
                && definitiveUtilityLabels.contains(
                    label.label
                        .lowercased()
                        .replacingOccurrences(of: "_", with: " ")
                        .replacingOccurrences(of: "-", with: " ")
                )
        }
    }

    private static func isSemanticUtility(
        _ signal: VisionSignals,
        configuration: TuningConfiguration
    ) -> Bool {
        // Three or more REAL-sized faces is a group photo whatever the
        // labels say — Vision co-fires document/screenshot on flash-lit
        // groups. The size requirement keeps FIFA squad screens out: a
        // photographed transfer list carries a dozen card portraits, every
        // one under a percent of the frame.
        func normalized(_ label: String) -> String {
            label
                .lowercased()
                .replacingOccurrences(of: "_", with: " ")
                .replacingOccurrences(of: "-", with: " ")
        }

        let labels = signal.sceneLabels.map {
            (label: normalized($0.label), confidence: $0.confidence)
        }
        let definitiveLabels = definitiveUtilityLabels
        // A confident screenshot is a screenshot even when it is full of
        // people. This is checked BEFORE the group-photo exemption below:
        // measured against a library seeded with real phone screenshots, the
        // only three that reached the feed were app screens showing avatars —
        // four and thirteen detected faces, and `screenshot: 0.95`. Vision had
        // named them correctly and the exemption overrode it.
        // Raising this bar when many faces are present was tried and reverted:
        // the frames it was meant to rescue turned out to be FIFA squad screens
        // photographed off a monitor, which carry a dozen card portraits and
        // score screenshot ~0.80. A confident screenshot label wins outright.
        if labels.contains(where: {
            $0.confidence >= 0.50 && definitiveLabels.contains($0.label)
        }) {
            return true
        }
        // Three or more REAL-sized faces is a group photo whatever the weaker
        // labels say — Vision co-fires document/screenshot on flash-lit groups
        // (a seven-face scarf photo died to document:0.21). The size
        // requirement keeps photographed squad lists out: a transfer screen
        // carries a dozen card portraits, every one under a percent of frame.
        if signal.faceCount >= 3,
           hasCompanyInFrame(signal) {
            return false
        }

        let documentLabels: Set<String> = [
            "document", "paper", "form", "invoice", "presentation",
            "spreadsheet", "whiteboard", "receipt", "printed page",
            "handwriting", "chart", "diagram"
        ]
        let screenOrTextLabels: Set<String> = [
            "text", "computer", "computer screen", "display", "monitor",
            "laptop", "web page", "website", "interface", "code",
            "source code", "terminal", "consumer electronics",
            "printed page", "handwriting"
        ]
        let hasDocument = labels.contains {
            $0.confidence >= 0.45 && documentLabels.contains($0.label)
        }
        let hasScreenOrText = labels.contains {
            $0.confidence >= 0.30 && screenOrTextLabels.contains($0.label)
        }
        if hasDocument && hasScreenOrText {
            // Labels alone, with nothing written in the frame. Vision co-fires
            // document/printed_page on ordinary scenes — a couple at a New York
            // restaurant (people:0.82, two faces, document:0.48) died here with
            // a text coverage of 0.007, i.e. no text at all. A real document or
            // printed page carries text geometry; a face plus a caption (the
            // meme case this branch exists for) carries much more than this.
            let coverage = signal.textRegionCoverage ?? 0
            if signal.faceCount >= 1, coverage < 0.02 { return false }
            return true
        }

        // Text geometry alone cannot condemn a live moment: a jumbotron full
        // of lyrics reads as dense text, and it killed concert crowd videos
        // (one at ae=0.77) as "utility". Experience context keeps the frame;
        // documents and screens never carry it. A bare "people" label is NOT
        // enough — memes are exactly a face plus dense caption text.
        if signal.sceneLabels.contains(where: {
            $0.confidence >= 0.25
                && CoreDedupePolicy.experienceContextLabels.contains(
                    $0.label.lowercased()
                )
        }) {
            return false
        }
        // Text *geometry* is unreliable on exactly the scenes worth keeping.
        // `DetectTextRectangles` fires on the grain of a dark sky and on
        // rippling water, so dense-text alone condemned an aurora over the bay
        // (aesthetic 0.84, label aurora:0.72), a lagoon (water_body:0.85), and
        // a nine-person group photo at night. A document never carries one of
        // these labels at strength, so a confident natural-scene subject means
        // the rectangles are detector noise rather than writing.
        if signal.sceneLabels.contains(where: {
            $0.confidence >= 0.60
                && naturalSceneLabels.contains(
                    $0.label
                        .lowercased()
                        .replacingOccurrences(of: "_", with: " ")
                )
        }) {
            return false
        }
        // A crowd of real people is a group photo, whatever the rectangles
        // say — but only when nothing names a document or a screen, which is
        // what keeps photographed squad lists (a dozen tiny card portraits)
        // condemned even though they count as faces.
        if signal.faceCount >= 3, !hasDocument, !hasScreenOrText {
            return false
        }
        let textCount = signal.textRegionCount ?? 0
        let textCoverage = signal.textRegionCoverage ?? 0
        let denseText = textCoverage
                >= max(0, configuration.semanticUtilityTextCoverage)
            || (
                textCount >= max(1, configuration.semanticUtilityTextRegionCount)
                    && textCoverage
                        >= max(0.08, configuration.semanticUtilityTextCoverage * 0.55)
            )
        return denseText
    }

    /// Subjects a document, screenshot or whiteboard never registers as. Used
    /// to spare real scenes from the text-geometry wall.
    static let naturalSceneLabels: Set<String> = [
        "outdoor", "sky", "blue sky", "cloudy", "cloud", "aurora", "sunset",
        "sunrise", "water", "water body", "liquid", "sea", "ocean", "lake",
        "river", "beach", "land", "grass", "hill", "mountain", "snow",
        "forest", "tree", "plant", "nature", "landscape", "sand", "rocks"
    ]
}

private struct ReplayUnionFind {
    private var parents: [String: String]

    init(ids: [String]) {
        parents = Dictionary(uniqueKeysWithValues: ids.map { ($0, $0) })
    }

    mutating func root(of id: String) -> String {
        let parent = parents[id] ?? id
        guard parent != id else { return id }
        let root = root(of: parent)
        parents[id] = root
        return root
    }

    mutating func join(_ lhs: String, _ rhs: String) {
        let lhsRoot = root(of: lhs)
        let rhsRoot = root(of: rhs)
        guard lhsRoot != rhsRoot else { return }
        if lhsRoot < rhsRoot {
            parents[rhsRoot] = lhsRoot
        } else {
            parents[lhsRoot] = rhsRoot
        }
    }
}
