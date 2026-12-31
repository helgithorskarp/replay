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
    /// The pause that ends a moment, learned from this library's rhythm.
    ///
    /// The same statistic `EventSegmenter.adaptiveEventGap` uses (a percentile of
    /// inter-frame gaps, scaled, clamped to [eventMinimumGap, sessionTimeGap]), so
    /// planning and segmenting agree about where an occasion stops. This runs before
    /// sessions exist, so it reads capture order over the whole library. Too few
    /// observations fall back to the session boundary.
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
            // Skip same-second bursts and gaps longer than a session.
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
    /// interleaved: chunks round-robin across era buckets, the most promising
    /// cluster first within each, low-discrepancy order within a cluster.
    ///
    /// Emitting whole clusters in turn would let one large cluster fill the start of
    /// the order. Interleaving keeps every prefix of the plan a miniature of the
    /// library.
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
                // Finishing a part-scored moment comes first (see
                // `VisionPromiseWeights.completion`): below the readiness gate half a moment is
                // no post, and the remainder is the cheapest post available.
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

        // The calibration sample goes first: its members must be scored before a feed
        // can be revealed, because pinned thresholds are computed from them (see
        // `CalibrationPopulation`). It is stratified, so it spans the library.
        var frontloaded: Set<String> = []
        for assetID in frontloadAssetIDs
        where !seen.contains(assetID) && assetsByID[assetID] != nil {
            guard globallyOrdered.count < budget else { break }
            seen.insert(assetID)
            frontloaded.insert(assetID)
            globallyOrdered.append(assetID)
        }

        // A low-discrepancy walk returned as indices: each draw fills the largest
        // remaining gap, so any prefix is spread over the whole span.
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

        // The unit of spread is the moment, not the frame.
        //
        // A walk over single frames avoids consecutive ones, so at partial coverage no
        // occasion would be complete and the grouper would have little to group.
        // Spreading over moments keeps the other properties (no era leads, favourites
        // first, deterministic) and scores frames that belong together. The boundary
        // is this library's own rhythm (`learnedMomentGap`).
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
            // Moments carrying a favourite lead.
            let order = lowDiscrepancyOrder(count: grouped.count).map { grouped[$0] }
            let favored = order.filter { $0.contains(where: \.isFavorite) }
            let rest = order.filter { !$0.contains(where: \.isFavorite) }
            return (favored + rest).flatMap { $0 }
        }

        // Era buckets: half-years over the cluster pool's own span.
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
            /// Last one first, so that taking the next one moves nothing.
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
                    // Starved by the budget rather than satisfied, so it is deferred.
                    deferred.append(value.cluster.id)
                } else {
                    // Every member is already scored or in the sample. An empty request keeps the
                    // cluster visible to downstream accounting.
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
                    remaining: remaining.reversed()
                )
            )
        }
        // Buckets keep their promise order. The rotation starts at a different era
        // each round so none permanently leads.
        var bucketKeys = buckets.keys.sorted(by: >)
        let chunk = max(1, configuration.visionPromiseChunkSize)
        var round = 0
        // Whose turn it is in each era. Taking the first out of an array moves all the
        // others, which in a very large library was a third of the wait.
        var turn: [String: Int] = [:]
        while !bucketKeys.isEmpty, globallyOrdered.count < budget {
            var nextKeys: [String] = []
            let rotation = bucketKeys.count > 0 ? round % bucketKeys.count : 0
            for offset in 0..<bucketKeys.count {
                let key = bucketKeys[(offset + rotation) % bucketKeys.count]
                let next = turn[key, default: 0]
                guard next < buckets[key]?.count ?? 0,
                      var value = buckets[key]?[next] else { continue }
                buckets[key]?[next].remaining = []
                turn[key] = next + 1
                var emitted = 0
                while emitted < chunk, !value.remaining.isEmpty,
                      globallyOrdered.count < budget {
                    let asset = value.remaining.removeLast()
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
                while let next = value.remaining.last, seen.contains(next.stableID) {
                    value.remaining.removeLast()
                }
                if !value.remaining.isEmpty {
                    // Back of its bucket: every cluster in the era gets a
                    // chunk before anyone gets a second one.
                    buckets[key]?.append(value)
                } else if requestedByClusterID[value.cluster.id] == nil {
                    deferred.append(value.cluster.id)
                }
                if next + 1 < buckets[key]?.count ?? 0 { nextKeys.append(key) }
            }
            bucketKeys = nextKeys.sorted(by: >)
            round += 1
        }
        // Budget exhausted with material still queued: those clusters are deferred.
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
        // A frontloaded sample member in no cluster is an orphan too; `seen` keeps it
        // from being planned twice.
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
    /// Frames the learned probe convicted with no provenance evidence. Nothing
    /// here condemns them, but post assembly refuses them a page of their own.
    /// Optional so older checkpoints stay decodable.
    public var unsureAssetIDs: [String]
    /// Survivors of a download-shaped session (no attested member, every member
    /// suspect, in a library where attestation is the norm). Post assembly never
    /// makes one a lone card, nor a post of only them below the shared-batch
    /// floor. Optional so older checkpoints stay decodable.
    public var downloadSessionAssetIDs: [String]
    /// Pictures with a heart from Photos that a wall refuses all the same, for guessing
    /// what is worth seeing, or that lost to another take. Only the last pass of a
    /// finished feed asks for them (`FeedRanker.tellMore`), so that they move nothing.
    public var lovedAssetIDs: [String] = []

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
        lovedAssetIDs = try container.decodeIfPresent(
            [String].self, forKey: .lovedAssetIDs
        ) ?? []
    }

    public func decision(for assetID: String) -> AssetDecision? {
        decisions.first { $0.assetID == assetID }
    }
}

/// What the learned probe's conviction is worth on a frame.
///
/// Acquired from a screen is junk; everything else is at worst unsure. The probe
/// alone cannot tell them apart: it convicts on semantics and can be sure about
/// precious frames of a kind it has not seen, so a high score needs
/// corroboration.
public enum AcquisitionVerdict: String, Codable, Hashable, Sendable {
    /// Probe-high and corroborated by evidence about where the file came
    /// from. This is the only state that condemns.
    case condemned
    /// Probe-high with nothing to corroborate it. It keeps every post it might have
    /// joined but may not anchor a page; post assembly's interest floor decides
    /// that.
    case unsure
    /// The probe did not raise its hand.
    case clear
}

public enum CoreDedupePolicy {
    /// Scene labels that name a screen rather than a room. Shared by the
    /// corroborator and the photographed-screen wall so the two cannot drift.
    static let screenFamilyLabels: Set<String> = [
        "television", "tv", "screen", "computer screen", "display", "monitor",
        "computer monitor", "laptop", "computer", "projection screen",
        "consumer electronics", "screenshot", "screen shot", "screen capture",
        "web page", "website", "interface", "terminal", "source code"
    ]

    /// Scene labels that name a document. Kept apart from the screen family because
    /// `document` also convicts cards and photo strips;
    /// `wall.documentCorroborates` switches it off for ablation.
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

    /// The share of the frame a face has to fill to be somebody who was there
    /// rather than somebody on the thing being photographed. It separates a
    /// photographed list of card portraits from a group photo.
    public static let companyFaceMinimumArea = 0.01

    /// How many faces in this frame read as someone in the room: the area bar of
    /// `hasCompanyInFrame`, counted. A sent family photo has two or more, a
    /// portrait-style press save one.
    ///
    /// A face bar says nothing about where a file came from, so a passing face must
    /// never overrule stated acquisition.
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

    /// Is there evidence, beyond what the picture depicts, that this file was
    /// acquired from a screen rather than taken by a camera? Every clause is about
    /// provenance or writing on the frame, never the subject.
    public static func screenAcquisitionCorroborated(
        _ asset: AssetRecord,
        signal: VisionSignals,
        configuration: TuningConfiguration
    ) -> Bool {
        // A header read as absent is the strongest signal here. `nil` corroborates
        // nothing. It is an absence, so it lives here and not in
        // `statesScreenOrSaved`, which callers use when they may only convict on
        // something affirmative.
        if asset.provenance.headerProvenAbsent { return true }
        return statesScreenOrSaved(
            asset, signal: signal, configuration: configuration
        )
    }

    /// Writing on the frame, as geometry rather than recognised text: how many
    /// blocks and how much of the frame. `coverIsClean` asks the same question of a
    /// cover, so the bar is spelled once.
    public static func carriesWritingGeometry(
        regions: Int?,
        coverage: Double?,
        configuration: TuningConfiguration
    ) -> Bool {
        (regions ?? 0) >= max(1, configuration.corroborationTextRegionCount)
            || (coverage ?? 0)
                >= max(0.01, configuration.corroborationTextCoverage)
    }

    /// The asset's own answer. For a clip this reads the aesthetic pick's geometry
    /// only; a caller that cares about every sampled frame polls `videoFrames`, as
    /// `recordsAScreen` does for labels.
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

    /// The affirmative half of the question above: does anything say screen or
    /// saved, as opposed to failing to say camera? A missing header, a missing
    /// coordinate and an odd frame size are not witnesses.
    public static func statesScreenOrSaved(
        _ asset: AssetRecord,
        signal: VisionSignals,
        configuration: TuningConfiguration
    ) -> Bool {
        // Stated by the system; see `ProvenanceVerdict.statesAcquisition`.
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

    /// A clip is convicted by what speaks, not by what is missing.
    ///
    /// `isSavedMediaWithoutContext` judges a video on absences (no coordinate, a
    /// small long side, no header), which a clip the reader filmed can easily
    /// show. So a clip meets the saved-media wall only when something affirmative
    /// says acquired:
    ///
    ///  * `statesScreenOrSaved`, or
    ///  * `recordsAScreen`: a quarter of the clip's sampled frames, never fewer
    ///    than three, read screenshot or document.
    ///
    /// The download-session arm, the metadata prefilter, the learned probe and the
    /// publication verdict are unaffected.
    static func clipStatesAcquisition(
        _ asset: AssetRecord,
        signal: VisionSignals,
        configuration: TuningConfiguration
    ) -> Bool {
        if statesScreenOrSaved(
            asset, signal: signal, configuration: configuration
        ) { return true }
        return recordsAScreen(signal)
    }

    /// The condemnation bar this frame faces, tiered by provenance.
    ///
    /// A ramp between two bars, walked by the probability that a camera wrote the
    /// header. A known header sits at one end; an unread one gets a bar in
    /// proportion to the library's prior, so an unattested library is not simply
    /// judged leniently.
    static func condemnBar(
        for asset: AssetRecord,
        configuration: TuningConfiguration
    ) -> Double {
        let ordinary = configuration.junkProbeJunkThreshold
        guard !RuleSwitches.isDisabled("wall.noCameraTier") else { return ordinary }
        let headerless = min(configuration.junkProbeNoCameraJunkThreshold, ordinary)
        // `cameraConfidence` is 1 or 0 for a read header and the library's prior for an
        // unread one; nil is no opinion and takes the lenient bar.
        guard let camera = asset.provenance.cameraConfidence else {
            return ordinary
        }
        return ordinary + (headerless - ordinary) * (1 - camera)
    }

    /// The three-way verdict, from the probe score alone plus provenance.
    ///
    /// Pure in (asset, signal, configuration) so the junk wall and post
    /// assembly read one definition rather than two that drift. Pass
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

    /// Whose picture it is has marked it in Photos. That is their own word, and the walls
    /// that guess whether anybody wants to see a drawing, a dark picture or one that somebody
    /// sent have none against it. What came off a screen is no guess about that, and
    /// a heart on somebody's papers is none (`PersonalDocument.withoutTheirHearts`).
    private static func isMarked(_ asset: AssetRecord, signal: VisionSignals) -> Bool {
        asset.isFavorite && !RuleSwitches.isDisabled("heart.opensWalls")
            && !asset.isScreenshot && !asset.sourceHints.contains(.savedFromWeb)
            && !asset.sourceHints.contains(.screenRecording) && !recordsAScreen(signal)
    }

    /// Whether the hearts of this library mark what somebody wants to find again: the
    /// whiteboard, the wiring, the slide of a lecture. A third of them on such pictures is
    /// enough. Then no heart says that anybody wants to see the picture in a feed.
    ///
    /// A child's drawing is none of those: Vision finds paper on it and not that it is of
    /// use. And a staircase is of use without being a note.
    static func heartsAreNotes(
        _ assets: [AssetRecord], signals: [String: VisionSignals]
    ) -> Bool {
        guard !RuleSwitches.isDisabled("heart.onNotes") else { return false }
        var hearts = 0, notes = 0
        for asset in assets where asset.isFavorite {
            guard let signal = signals[asset.stableID] else { continue }
            hearts += 1
            if asset.isScreenshot || signal.isUtility && signal.sceneLabels.contains(where: {
                let label = normalizedLabel($0.label)
                return $0.confidence >= 0.3
                    && (documentFamilyLabels.contains(label) || screenFamilyLabels.contains(label))
            }) { notes += 1 }
        }
        return notes > 0 && notes * 3 >= hearts
    }

    /// Stage-D Core policy. Vision utility and the adaptive bottom-percentile
    /// floor are recorded first. Remaining assets only compare within a session;
    /// explicit bursts collapse regardless of feature distance.
    public static func run(
        assets: [AssetRecord],
        sessions: [Session],
        signals: [String: VisionSignals],
        configuration: TuningConfiguration = .default,
        calibration: CalibrationPopulation? = nil,
        plates: [String: GreyPlate] = [:],
        given: Set<String>? = nil
    ) -> DedupeResult {
        let sortedAssets = assets.sorted {
            $0.creationDate == $1.creationDate
                ? $0.stableID < $1.stableID
                : $0.creationDate < $1.creationDate
        }
        let assetsByID = Dictionary(uniqueKeysWithValues: sortedAssets.map { ($0.stableID, $0) })
        // Provenance context for the saved-media wall: when this library's real
        // captures almost always carry location, its absence is evidence. Capture
        // times of those photos feed the event-adjacency veto.
        let largePhotos = sortedAssets.filter {
            $0.mediaType != .video && !$0.isScreenshot
                && max($0.pixelWidth, $0.pixelHeight) >= 2400
        }
        let gpsIsNorm = largePhotos.count >= 50
            && largePhotos.filter { $0.coordinate != nil }.count * 10
                >= largePhotos.count * 6
        // The attestation twin of GPS-is-norm: a missing camera header convicts only on
        // a library whose probed capture-sized photos overwhelmingly carry one.
        // `ForeignWitness.headerIsNorm` is the single gate.
        let ownKeepTheirHeaders = ForeignWitness.headerIsNorm(among: largePhotos)
        // Where clearly more was sent than taken, that says nothing about a photograph with
        // somebody in it. A landscape or a thing without a header is still a saved one, and
        // so is what has the shape of a screen.
        let mostWereSent = ownKeepTheirHeaders && ForeignWitness.mostWereSent(sortedAssets)
        func headerIsNorm(for asset: AssetRecord, _ signal: VisionSignals) -> Bool {
            ownKeepTheirHeaders && !(mostWereSent && LostHeaders.isShapedLikeAPhotograph(asset)
                && (hasCompanyInFrame(signal)
                    || FacesThatDoNotShow.showsPeople(signal, configuration: configuration)))
        }
        // What a download looks like is relative to what this library's camera
        // produces: notably smaller than its own photos. A fixed pixel width would
        // condemn a library shot on older cameras.
        let cameraLongSides = sortedAssets
            .filter { $0.mediaType != .video && !$0.isScreenshot }
            .map { max($0.pixelWidth, $0.pixelHeight) }
            .sorted()
        let typicalLongSide = cameraLongSides.isEmpty
            ? 0
            : cameraLongSides[cameraLongSides.count / 2]
        let ordinarySmall = MetadataPrefilter.ordinarySmallStills(
            in: sortedAssets, configuration: configuration
        )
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

        // Old prints that somebody scanned all afternoon are no download.
        let sittings = SavingSession.all(in: sortedAssets)

        // The download session. A save binge puts several small, headerless items into
        // one capture session, which the per-frame walls read as a camera burst. A
        // multi-frame session with no attested member, where every member is suspect,
        // is a binge. One attested member marks the session as a real occasion where
        // files were shared.
        //
        // Armed only when attestation is the norm: a library that is mostly re-encoded
        // shares has no norm to deviate from, and the rule stands down, like
        // `gpsIsNorm`.
        let downloadSessionMemberIDs: Set<String> = {
            // Most headers may be unread (originals in iCloud), so the library's prior
            // (`CameraHeaderPrior`) may vouch for a session at a high bar. It can only
            // vouch, never accuse.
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
                // Relative to this library only: notably below what its camera produces.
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
                for asset in present
                where !asset.isFavorite && SavingSession.judged(asset, in: sittings) == asset {
                    members.insert(asset.stableID)
                }
            }
            return members
        }()

        // The floor's population comes from the pinned calibration when one is set, so
        // that the floor does not move as indexing progresses and flip verdicts
        // between streamed passes (see `CalibrationPopulation`).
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

        // The learned probe reads the same embedding as the distance math, one dot
        // product per asset. It speaks only at the ends of its range: condemn what it
        // is sure is clutter and wave through what it is sure is a memory. The rules
        // below decide the rest.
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

        // The rescue bar depends on whether anyone is in the frame. A faceless frame
        // the walls condemned is usually documentation, which the probe reads as
        // memory-like; with people in it the kill is more likely wrong, so the probe's
        // word counts for more.
        func rescueThreshold(
            for signal: VisionSignals,
            configuration: TuningConfiguration
        ) -> Double {
            signal.faceCount == 0
                ? min(configuration.junkProbeFacelessKeepThreshold,
                      configuration.junkProbeKeepThreshold)
                : configuration.junkProbeKeepThreshold
        }

        // The probe scores every photograph alone, but people photograph in bouts: the
        // mean score of a frame's neighbours within a few minutes helps decide the gray
        // zone.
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

        func cameOffAPage(among assets: [AssetRecord]) -> Set<String> {
            RuleSwitches.isDisabled("wall.savedImage") ? [] : PageSizes.saved(
                among: assets, signals: signals, plates: plates, configuration: configuration,
                given: given
            )
        }
        let offAPage = cameOffAPage(among: sortedAssets)
        // A heart takes a picture out of those. It opens no other wall for them.
        let offAPageButForAHeart = sortedAssets.contains(where: \.isFavorite)
            ? cameOffAPage(among: sortedAssets.map(\.withoutItsHeart)) : []
        var marked: [String] = []
        // Only the few with a little writing on them are asked.
        lazy var isCut = CaptureShapes.isCut(among: sortedAssets)

        var dispositions: [String: AssetDisposition] = [:]
        // Frames the probe convicted with nothing to corroborate it, reported for audit.
        // Post assembly recomputes the verdict with the same pure function.
        var unsureAssetIDs: Set<String> = []
        for asset in sortedAssets {
            let asset = SavingSession.judged(asset, in: sittings)
            // A download-shaped session is a suspicion the probe arbitrates. A batch of
            // files a friend shared has the same signature as a save binge, so each frame
            // is judged: the session counts as corroboration and the no-camera condemn bar
            // applies. Spared members keep the flag, and post assembly never makes one of
            // them a lone card.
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
            // Checked before anything below is allowed to vouch. See `PersonalDocument`.
            if !RuleSwitches.isDisabled("wall.personalDocument"),
               PersonalDocument.isPresent(in: signal)
                || PersonalDocument.isADrawingLikeAPaper(signal) {
                dispositions[asset.stableID] = .junk(reason: .semanticUtility)
                if Self.isMarked(asset, signal: signal), !PersonalDocument.isPresent(in: signal),
                   !offAPageButForAHeart.contains(asset.stableID) { marked.append(asset.stableID) }
                continue
            }
            // So is this: a stranger's portrait looks as much like a memory as a friend's.
            // And what was put on top of a picture is seen by nothing below.
            if offAPage.contains(asset.stableID)
                || asset.provenance.evidence.contains(.putOnTop) {
                dispositions[asset.stableID] = .junk(reason: .savedImage)
                continue
            }
            if Self.isMarked(asset, signal: signal),
               !offAPageButForAHeart.contains(asset.stableID) { marked.append(asset.stableID) }
            if LetteredPicture.isOne(
                asset, signal: signal, plate: plates[asset.stableID], isCut: isCut(asset)
            ) {
                dispositions[asset.stableID] = .junk(reason: .savedImage)
                continue
            }
            // Provenance tiers the condemnation bar as faces tier the rescue bar: a frame
            // with no camera header is usually saved content, so the probe needs less
            // conviction.
            let condemnBar = Self.condemnBar(for: asset, configuration: configuration)
            // The three-way wall. A high score is a suspicion: it condemns only when
            // evidence about where the file came from agrees. Uncorroborated, the frame is
            // unsure, keeps every post it could join, and gets no page of its own.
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
                    // Fall through to the rules below as an unflagged frame would: a suspicion
                    // must not condemn on its own, nor buy immunity from the walls that read
                    // evidence.
                    unsureAssetIDs.insert(asset.stableID)
                case .clear:
                    break
                }
            }
            // Neighbourhood only breaks ties inside the gray zone. It is a prior about the
            // bout a frame belongs to, not evidence about the frame.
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
            // Metadata suspects the prefilter passed through for a look at their pixels.
            // The bar is the keep threshold: the metadata class is itself strong evidence,
            // so the probe has to vouch actively or the original verdict stands.
            if probe != nil,
               !RuleSwitches.isDisabled("wall.metadataSuspects"),
               let reason = MetadataPrefilter.suspectClass(
                   asset, configuration: configuration
               ),
               // Small, but no smaller than what the library's own camera made at the
               // time: the size accuses nobody, and the walls below decide.
               reason != .tooSmall || !ordinarySmall.contains(asset.stableID)
                   || probeScores[asset.stableID].map({
                       $0 <= configuration.junkProbeKeepThreshold
                   }) == true {
                // A flat bar, not the face-tiered one: faceless frames in the metadata classes
                // are often received re-encodes of real photographs, whose tiny frames defeat
                // face detection.
                let p = probeScores[asset.stableID]
                // A screenshot flag says how a file was made, and a screenshot of a photograph
                // of people is still a photograph of people. So a screenshot that shows a face
                // and reads as no text is spared. Text geometry keeps chat screenshots,
                // memes and photographed lists condemned; geometry misses many of them, so the
                // recognised words count too once they are read.
                let screenshotFaceSpared = reason == .screenshot
                    && !RuleSwitches.isDisabled("wall.screenshotFaceGuard")
                    && signal.faceCount > 0
                    // Explicitly zero: nil means the text question was never asked (the
                    // simulator's stand-in signals), and that must not buy an exemption.
                    && signal.textRegionCount == 0
                    && (RuleSwitches.isDisabled("wall.screenshotWords")
                        || !Self.readsAsAScreen(signal))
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
               // This also asks about the clip as a whole: the probe reads one frame, and
               // that vouch is not evidence against sampled frames that read as a screen.
               !recordsAScreen(signal) {
                // A rescue, not a promotion. Near-duplicate collapsing below
                // still applies: this says the frame is a memory, not that it
                // is the best frame of its moment.
                dispositions[asset.stableID] = .available
                continue
            }
            // Someone is in the room. The semantic walls and the aesthetic floor do not
            // travel well between libraries, and they can kill family memories; a face
            // filling real frame area is a fact about acquisition as much as subject, since
            // no screenshot of a spreadsheet has one.
            //
            // Two limits. A label that names the artefact outright (screenshot, document)
            // is not overridden, because photographed lists and passport spreads carry
            // card portraits above the bar. And the frame must read as clean by text
            // geometry, which is all that separates a portrait from a meme with a caption
            // over a face (pinned by `QualityRankingRegressionTests`).
            let textCoverage = signal.textRegionCoverage ?? 1
            let bigFaceSpared = !RuleSwitches.isDisabled("wall.bigFaceGuard")
                && signal.hasBigFace
                && !Self.hasDefinitiveUtilityLabel(signal)
                && textCoverage < Self.bigFaceGuardTextCoverageCeiling
            if !bigFaceSpared, isAMachineToRide(signal), !EventWorthiness.countsPeople(signal) {
                unsureAssetIDs.insert(asset.stableID)
            }
            if recordsAScreen(signal) {
                // Ahead of the big-face guard on purpose: the face in this clip is on the
                // screen it recorded. See `recordsAScreen`.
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
                headerIsNorm: headerIsNorm(for: asset, signal),
                typicalLongSide: typicalLongSide,
                configuration: configuration
            ) {
                dispositions[asset.stableID] = .junk(reason: .savedImage)
            } else if enforceAestheticFloor,
                      !bigFaceSpared,
                      !RuleSwitches.isDisabled("wall.aestheticFloor"),
                      signal.aestheticScore < floor,
                      !isExperienceMoment(signal),
                      // Two or more faces is people together, and they are never discarded for
                      // exposure: a dark, noisy frame of friends is the photo.
                      signal.faceCount < 2 {
                dispositions[asset.stableID] = .junk(reason: .aestheticFloor)
            } else {
                dispositions[asset.stableID] = .available
            }
        }
        // A picture that lies on a mount came off a screen: a photo viewer with black
        // bars, or a saved story. The walls above often have nothing to read on it,
        // and the copy would otherwise stand beside the picture itself.
        if !RuleSwitches.isDisabled("wall.pictureOnAMount") {
            for asset in sortedAssets
            where asset.mediaType != .video && !asset.isFavorite
                && (asset.isScreenshot || Self.mayBeASavedStory(asset)) {
                guard case .available? = dispositions[asset.stableID],
                      plates[asset.stableID]?.liesOnAMount == true
                else { continue }
                dispositions[asset.stableID] = .junk(
                    reason: asset.isScreenshot ? .screenshot : .savedImage
                )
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
                    // Embedding distance under rapid capture is the only session-time collapse.
                    // Label identity is not used: generic labels (people, child) collapse whole
                    // sessions. And only truly rapid capture counts, because uniform scenes such
                    // as water or sky measure as duplicates and union-find would chain a long
                    // stretch together.
                    let nearDuplicate: Bool
                    if let lhsVector = signals[lhs.stableID]?.featureVector,
                       let rhsVector = signals[rhs.stableID]?.featureVector,
                       let distance = ReplayMath.vectorDistance(lhsVector, rhsVector) {
                        // Both axes, or neither: distance alone and clock alone each recall
                        // same-moment pairs much worse than the two together.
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
            // One scoring closure for both keeper choice and keep ordering. Two sorts that
            // disagree can put a favourite outside the kept prefix and record it as a
            // duplicate of itself.
            let dedupeScore: (String) -> Double = { id in
                (signals[id]?.aestheticScore ?? 0.5)
                    + min(0.09, Double(signals[id]?.faceCount ?? 0) * 0.03)
                    + ((assetsByID[id]?.isFavorite ?? false) ? 0.015 : 0)
            }
            // Faces change between "identical" frames, and collapsing a portrait burst to
            // one keeper leaves too little for a story, so a few of the best are kept when
            // people are in frame. Loosening the area bar or counting faces of any size
            // floods pools and displaces better material. The knob exists for ablation.
            let peopled = group.contains { id in
                signals[id]?.hasSomebody(
                    filling: configuration.dedupePeopledMinimumFaceArea
                ) ?? false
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
        var result = DedupeResult(
            availableAssetIDs: surviving,
            decisions: decisions,
            siblingsByKeptID: siblings,
            unsureAssetIDs: unsureAssetIDs.sorted(),
            downloadSessionAssetIDs: downloadSessionMemberIDs
                .filter(survivingSet.contains).sorted()
        )
        result.lovedAssetIDs = marked.filter {
            !survivingSet.contains($0) || unsureAssetIDs.contains($0)
        }
        return result
    }

    /// Vision's `isUtility` asks whether an image looks non-memorable, not whether
    /// it is a document, and it fires on many ordinary snapshots. So it must be
    /// corroborated by evidence of a utility capture (semantic labels and text
    /// geometry, never recognised text), and a photo of people is never discarded.
    static func isCorroboratedUtility(
        _ signal: VisionSignals,
        configuration: TuningConfiguration
    ) -> Bool {
        // Company vetoes, not faces: faces on a screen (player cards, say) are
        // content. Only somebody whose face covers real area, the same bar as the
        // acquisition and utility-solo arms, is in the room with the camera.
        if RuleSwitches.isDisabled("wall.contentFaces") {
            guard signal.faceCount == 0 else { return false }
        } else {
            guard !hasCompanyInFrame(signal) else { return false }
        }
        if isSemanticUtility(signal, configuration: configuration) {
            return true
        }
        // A photographed screen is a utility capture whatever else is in the frame.
        // This catches a phone photo of a monitor whose text is too blurry for text
        // detection.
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

    /// Names the first semantic rule that condemns a signal, used by tooling to
    /// attribute discard-audit kills and by `PostVerdict.declinesAsUtilitySolo` as
    /// the utility vocabulary.
    ///
    /// Every arm is gated on the same `RuleSwitches` name as the wall's own arm, so
    /// an ablated wall neither shows in the histogram nor declines posts through
    /// the gate.
    public static func junkAttribution(
        _ signal: VisionSignals,
        configuration: TuningConfiguration = .default
    ) -> String? {
        if !RuleSwitches.isDisabled("wall.personalDocument"),
           PersonalDocument.isPresent(in: signal) {
            return "semantic.personalDocument"
        }
        // Same order as the wall: the clip poll runs first. `recordsAScreen` checks
        // `wall.screenRecordedClip` itself.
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
        // Ungated on purpose. The documentation wall does not convict at intake (see
        // `isDefiniteUtilitySubject`), and this arm only names the class for
        // diagnostics. `declinesAsUtilitySolo` excludes it.
        if EventWorthiness.isDocumentationScene(signal, strict: true) {
            return "semantic.documentationScene"
        }
        return nil
    }

    /// Downloaded and messenger media wear non-camera shapes: small long sides,
    /// missing GPS, odd aspect ratios. So does a group photo a friend AirDropped,
    /// so a suspicious frame is spared when it has people in it and was captured
    /// near this library's own photography.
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
        configuration: TuningConfiguration = .default
    ) -> Bool {
        guard !asset.isFavorite, !asset.isScreenshot else { return false }
        let longSide = max(asset.pixelWidth, asset.pixelHeight)
        let shortSide = min(asset.pixelWidth, asset.pixelHeight)
        guard longSide > 0, shortSide > 0 else { return false }
        // A clip needs an accuser (see `clipStatesAcquisition`). Every band below is
        // an absence, so this goes ahead of them, covering the shape arm and the
        // probed-foreign arm together.
        if asset.mediaType == .video,
           !RuleSwitches.isDisabled("wall.clipJunkNeedsEvidence"),
           !clipStatesAcquisition(
               asset,
               signal: signal,
               configuration: configuration
           ) {
            return false
        }

        let suspicious: Bool
        // Small in absolute terms and small for this library. A library whose camera
        // tops out at 500px has no "too small to be a photo" band.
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
        // The probe's own answer outranks shape. A header read as absent, with no
        // coordinate, means the file did not come off this camera, which the shape
        // bands only guess at. The rescues below still apply, and an unread header
        // changes nothing.
        let probedForeign = headerIsNorm
            && asset.provenance.headerProvenAbsent
            && !asset.provenance.hasCaptureCoordinate
            && !RuleSwitches.isDisabled("wall.probedForeign")
        guard suspicious || probedForeign else { return false }
        // Downloads arrive alone or in twos; a whole afternoon of such files is
        // a camera, such as a mounted one with no GPS and an odd frame size.
        if sessionCompanions >= 3 { return false }
        // A few real-sized faces with no caption text is a moment someone shared
        // because it matters; single-face saves still need the adjacency escape below.
        let realFaces = signal.faceRects.filter {
            $0.width * $0.height >= companyFaceMinimumArea
        }.count
        // A crowd is a group photo even when every face is tiny at frame scale, so the
        // raw count carries this one, with text coverage keeping captioned memes out.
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

    /// As tall as a phone's screen, and its file names no camera. A photograph
    /// with a frame around it is squarer, or knows what took it.
    static func mayBeASavedStory(_ asset: AssetRecord) -> Bool {
        let sides = [asset.pixelWidth, asset.pixelHeight]
        return asset.provenance.headerProvenAbsent
            && Double(sides.max()!) >= 1.6 * Double(max(1, sides.min()!))
    }

    /// Whether the words read off a flagged screenshot are those of an app. A shirt
    /// says one word; a phone's screen says many and tells the time. A clock or
    /// several lines marks an app's page; with less, the frame is usually a
    /// photograph of people that somebody kept.
    static func readsAsAScreen(_ signal: VisionSignals) -> Bool {
        let lines = signal.recognizedText ?? []
        let words = lines.filter {
            $0.confidence >= 0.5 && $0.text.filter(\.isLetter).count >= 2
        }
        return words.count >= 3 || lines.contains { tellsTheTime($0.text) }
    }

    /// `9:41`, with at most a few stray marks around it.
    private static func tellsTheTime(_ line: String) -> Bool {
        let bare = line.trimmingCharacters(in: .decimalDigits.inverted)
        guard line.count - bare.count <= 4 else { return false }
        let parts = bare.split(
            separator: bare.contains(":") ? ":" : ".",
            omittingEmptySubsequences: false
        )
        guard parts.count == 2, (1...2).contains(parts[0].count),
              parts[1].count == 2,
              let hour = Int(parts[0]), let minute = Int(parts[1])
        else { return false }
        return hour < 24 && minute < 60
    }

    /// A clip's provenance is not its prettiest frame.
    ///
    /// A video's top-level signal is one sampled frame, chosen by aesthetic score,
    /// which in a saved screen recording can be the footage it was carrying. So
    /// every sampled frame is polled: at least `screenClipMinimumFrames` and
    /// `screenClipShare` of them reading screenshot or document at
    /// `screenClipConfidence` convicts. One frame that pans across a television is a
    /// moment. This is not behind the big-face guard, because faces on screens are
    /// content, not company.
    public static func recordsAScreen(_ signal: VisionSignals) -> Bool {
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

    /// The two labels Vision gives a captured interface. Narrower than
    /// `screenLabels` on purpose: a television or a laptop can be part of a living
    /// room, and such a clip keeps its seat.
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
        // Two ways in: a screen-named top label, or a grid of sub-percent faces under
        // a document, screenshot or sign label, the signature of a filmed game screen
        // or card collection.
        let screenTopLabel = signal.sceneLabels.prefix(3).contains {
            $0.confidence >= 0.34 && screenLabels.contains(normalized($0.label))
        }
        let flatMediaLabels: Set<String> = ["document", "screenshot", "sign"]
        // Nobody films a television under open sky, and a group posed before a big
        // sign also reads as tiny faces plus "sign".
        let outdoors = signal.sceneLabels.contains {
            $0.confidence >= 0.5
                && ["outdoor", "sky", "land", "grass"].contains(normalized($0.label))
        }
        // A card grid of portraits makes the classifier read the screen's content as
        // people, with the screen words further down. With three or more sub-0.7%
        // faces, any screen or flat-media word in the top four convicts. Company and
        // big faces still pass, and outdoors still vetoes.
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
        // A projected slide reads as a classroom, with `whiteboard` or `projector`
        // outside the top three. Indoors only.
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
        if signal.sceneLabels.contains(where: {
            $0.confidence >= 0.25 && SceneWords.show.contains($0.label.lowercased())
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

    /// How confidently a utility subject has to be named before the top label alone
    /// convicts. One definition for the rule below and `junkAttribution`'s
    /// `semantic.utilityTopLabel` arm. Overridable for sweeps by
    /// `REPLAY_CFG_definiteUtilityTopConfidence`, and read once because
    /// `ProcessInfo.environment` is costly inside a per-asset loop.
    static let definiteUtilityTopConfidence: Double = {
        let fallback = 0.55
        guard let raw = ProcessInfo.processInfo
            .environment["REPLAY_CFG_definiteUtilityTopConfidence"],
              let value = Double(raw) else { return fallback }
        return value
    }()

    /// What somebody photographs for its own sake and Vision calls a machine too. What the
    /// alphabet puts before *machine*, such as an aircraft and a boat, comes first anyway.
    /// A car's wheel, a pram and an exercise machine are none of these.
    private static let ridesThatAreMachines: Set<String> = [
        "monorail", "motorcycle", "rowboat", "sailboat", "semi_truck", "speedboat", "streetcar",
        "tractor", "train", "train_real", "tramway", "truck", "warship", "watercraft", "yacht",
    ]

    /// Whether Vision is as sure of a train as of the machine it calls it too. Then the
    /// alphabet put the machine first, and that is a suspicion and no verdict. Of other
    /// things such a tie says nothing: every bottle is as surely a container.
    static func isAMachineToRide(_ signal: VisionSignals) -> Bool {
        guard let top = signal.sceneLabels.first, top.confidence >= definiteUtilityTopConfidence,
              top.label == "machine",
              !RuleSwitches.isDisabled("wall.aTieConvictsNoTrain") else { return false }
        return signal.sceneLabels.prefix { $0.confidence == top.confidence }.contains {
            ridesThatAreMachines.contains($0.label)
        }
    }

    /// A top label that is a utility subject at high confidence, with no real
    /// person, marks an appliance or errand photo whatever event it was in. The bar
    /// is high because a weak "machine" only means the scene contains machinery.
    static func isDefiniteUtilitySubject(_ signal: VisionSignals) -> Bool {
        if let top = signal.sceneLabels.first,
           top.confidence >= definiteUtilityTopConfidence,
           EventWorthiness.utilitySubjects.contains(top.label),
           !EventWorthiness.countsPeople(signal), !isAMachineToRide(signal) {
            return true
        }
        // The documentation arm does not convict at intake: it caught too many real
        // memories. The junk probe, the screen walls and `PostVerdict` remain, and
        // `junkAttribution` still names the class. Frames whose labels say the subject
        // is writing keep the wall. `sign` does not count, since a sign is evidence of
        // a place before it is a document.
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

    /// Concerts, fireworks and parties are dark and blurred, and the aesthetic
    /// model grades them low, so experience context exempts them from the adaptive
    /// floor. A small absolute bar still drops pocket videos and black frames, and
    /// every semantic wall still applies.
    static let experienceContextLabels = SceneWords.experience

    /// Whether this frame is in an experience (concert, crowd, stage, party): the
    /// label half of `isExperienceMoment`, for callers that do not want the
    /// aesthetic half.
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

    /// A clip with company in it, whatever its exposure.
    ///
    /// Generation's seat contests (`M2PostGeneration.isAliveClip`) and the ranker's
    /// budget wall share this one test. `faceBar` is the caller's per-library bar
    /// for "somebody is in this". Every sampled frame in `videoFrames` gets a say,
    /// because the top-level `faceRects` are one frame's answer and people can
    /// appear seconds later. Behind `rank.aliveClipsWinSeats`.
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

    /// Swipe from one of these frames to the other: does the picture change? Used by
    /// the in-post cap, the whole-post wall and stranded-frame absorption.
    ///
    /// Two frames are one moment when close in both clock and embedding
    /// (`sameMomentWindow`, `sameMomentPageDistance`). Distance alone misses a row
    /// of similar scenes, and the clock alone calls a concert a retake. A frame
    /// without an embedding is never called a repeat.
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

    /// How much text geometry a frame may carry and still be spared by the big-face
    /// guard.
    static let bigFaceGuardTextCoverageCeiling = 0.06

    /// The labels that condemn a frame on their own, in the vocabulary Vision emits.
    /// Kept apart from `isSemanticUtility` so the big-face guard can refuse to
    /// override them.
    static let definitiveUtilityLabels: Set<String> = [
        "screenshot", "screen shot", "screen capture", "receipt",
        "whiteboard", "document scan", "source code", "spreadsheet",
        "presentation slide", "printed page", "handwriting", "chart",
        "diagram"
    ]

    /// True when one of those labels is present at strength. The big-face guard
    /// leaves such frames alone, since photographed lists and passports carry card
    /// portraits above the area bar.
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
        // Three or more real-sized faces is a group photo whatever the labels say. The
        // size requirement keeps photographed card lists out.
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
        // A confident screenshot is a screenshot even when it is full of people, so
        // this comes before the group exemption. Raising the bar when there are many
        // faces would let photographed card screens through.
        if labels.contains(where: {
            $0.confidence >= 0.50 && definitiveLabels.contains($0.label)
        }) {
            return true
        }
        // Three or more real-sized faces is a group photo whatever the weaker labels
        // say; Vision co-fires document on flash-lit groups.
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
            // Labels alone, with nothing written in the frame. Vision co-fires document on
            // ordinary scenes, while a real document or a captioned meme carries far more
            // text than this.
            let coverage = signal.textRegionCoverage ?? 0
            if signal.faceCount >= 1, coverage < 0.02 { return false }
            return true
        }

        // Text geometry alone cannot condemn a live moment: a screen of lyrics at a
        // concert reads as dense text. Experience context keeps the frame. A bare
        // "people" label is not enough, since memes are a face plus caption text.
        if signal.sceneLabels.contains(where: {
            $0.confidence >= 0.25
                && CoreDedupePolicy.experienceContextLabels.contains(
                    $0.label.lowercased()
                )
        }) {
            return false
        }
        // `DetectTextRectangles` fires on sky grain and rippling water. A document
        // never carries a natural-scene label at strength, so a confident one means
        // the rectangles are noise.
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
        // A crowd of real people is a group photo whatever the rectangles say, unless
        // something names a document or a screen.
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
    static let naturalSceneLabels = Set(SceneWords.nature.map(normalizedLabel))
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

extension AssetRecord {
    /// The same picture as it would be judged if nobody had marked it.
    var withoutItsHeart: AssetRecord {
        var asset = self
        asset.isFavorite = false
        return asset
    }
}
