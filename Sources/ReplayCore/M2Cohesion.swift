import Foundation

public struct CohesionJudgement: Codable, Hashable, Sendable {
    public var originalClusterID: String
    public var clusters: [ClusterCandidate]
    public var decisions: [AssetDecision]
    public var didSplit: Bool

    public init(
        originalClusterID: String,
        clusters: [ClusterCandidate],
        decisions: [AssetDecision],
        didSplit: Bool
    ) {
        self.originalClusterID = originalClusterID
        self.clusters = clusters
        self.decisions = decisions
        self.didSplit = didSplit
    }
}

public enum CohesionJudge {
    public static func judge(
        clusters: [ClusterCandidate],
        signals: [String: VisionSignals],
        configuration: TuningConfiguration = .default
    ) -> [CohesionJudgement] {
        clusters.map {
            judge(cluster: $0, signals: signals, configuration: configuration)
        }
    }

    /// Builds a deterministic label/embedding theme, records off-theme assets,
    /// then accepts a two-story split only when both halves are large, tight,
    /// and separated by the configured margin.
    public static func judge(
        cluster: ClusterCandidate,
        signals: [String: VisionSignals],
        configuration: TuningConfiguration = .default
    ) -> CohesionJudgement {
        let initial = assess(
            cluster: cluster,
            assetIDs: cluster.assetIDs,
            signals: signals,
            configuration: configuration
        )
        let splitInput = initial.assetCohesion.filter { !$0.isDemoted }.map(\.assetID)
        let usableInput = splitInput.count >= configuration.splitMinimumGroupSize * 2
            ? splitInput
            : cluster.assetIDs

        guard let split = splitAssetIDs(
            usableInput,
            signals: signals,
            configuration: configuration
        ) else {
            return judgement(
                originalID: cluster.id,
                clusters: [initial],
                didSplit: false
            )
        }

        let orderedGroups = [split.0, split.1].sorted {
            ($0.min() ?? "") < ($1.min() ?? "")
        }
        let originalOrder = Dictionary(
            uniqueKeysWithValues: cluster.assetIDs.enumerated().map {
                ($0.element, $0.offset)
            }
        )
        let children = orderedGroups.enumerated().map { index, ids -> ClusterCandidate in
            var child = cluster
            child.id = "\(cluster.id):story-\(index == 0 ? "a" : "b")"
            child.assetIDs = ids.sorted { lhs, rhs in
                let lhsIndex = originalOrder[lhs] ?? .max
                let rhsIndex = originalOrder[rhs] ?? .max
                return lhsIndex == rhsIndex ? lhs < rhs : lhsIndex < rhsIndex
            }
            return assess(
                cluster: child,
                assetIDs: child.assetIDs,
                signals: signals,
                configuration: configuration
            )
        }
        // THE THIRD SPLITTER'S OWN INSTRUMENT — `REPLAY_SWEEP_COHESIONSPLIT=1`.
        //
        // This arm was on the 0820 audit's retirement list as the oldest of
        // three stacked splitters, to be deleted "if it fires ~0 times". It
        // does fire nearly zero times: THREE cuts on the 15,446-asset reference
        // roll (two six-frame outings into 3+3, one eleven-frame day into 7+4),
        // ONE on his 2,614-asset window, ZERO on lib2 and lib300. It was
        // deleted on that measurement and the deletion was RETRACTED the same
        // night, because rarity is not deadness: it owns the one class the two
        // discovered splitters refuse BY DESIGN. An evening whose two stories
        // are interleaved in time has no temporal seam for `subSceneChapters`,
        // and two stories that differ on APPEARANCE ALONE give
        // `kindPartitions` one channel where its two-vote law requires two —
        // the law that exists so stage lights cannot cut a concert into five.
        // Without this arm the fused-evening scenario ships as a single
        // 22-frame post with the concert and the afterparty mixed together.
        //
        // So it stays, and the instrument stays with it: the next agent asked
        // to price it can re-run the sweep instead of re-deriving the census.
        if ProcessInfo.processInfo.environment["REPLAY_SWEEP_COHESIONSPLIT"] != nil {
            print(
                "COHESIONSPLIT \(cluster.id) \(cluster.assetIDs.count) -> "
                    + children.map { "\($0.assetIDs.count)" }.joined(separator: "+")
            )
        }
        var splitJudgement = judgement(
            originalID: cluster.id,
            clusters: children,
            didSplit: true
        )
        let childAssetIDs = Set(children.flatMap(\.assetIDs))
        let initialDemotions = initial.assetCohesion.compactMap { value -> AssetDecision? in
            guard value.isDemoted, !childAssetIDs.contains(value.assetID) else { return nil }
            return AssetDecision(
                assetID: value.assetID,
                disposition: .cohesionDemoted(
                    clusterID: cluster.id,
                    featureDistance: value.featureDistance,
                    labelOverlap: value.labelOverlap
                )
            )
        }
        splitJudgement.decisions.append(contentsOf: initialDemotions)
        return splitJudgement
    }

    private static func judgement(
        originalID: String,
        clusters: [ClusterCandidate],
        didSplit: Bool
    ) -> CohesionJudgement {
        let decisions = clusters.flatMap { cluster in
            cluster.assetCohesion.compactMap { value -> AssetDecision? in
                guard value.isDemoted else { return nil }
                return AssetDecision(
                    assetID: value.assetID,
                    disposition: .cohesionDemoted(
                        clusterID: cluster.id,
                        featureDistance: value.featureDistance,
                        labelOverlap: value.labelOverlap
                    )
                )
            }
        }
        return CohesionJudgement(
            originalClusterID: originalID,
            clusters: clusters,
            decisions: decisions,
            didSplit: didSplit
        )
    }

    private static func assess(
        cluster: ClusterCandidate,
        assetIDs: [String],
        signals: [String: VisionSignals],
        configuration: TuningConfiguration
    ) -> ClusterCandidate {
        let theme = aggregateTheme(assetIDs: assetIDs, signals: signals)
        let maximumThemeWeight = theme.labelWeights.values.max() ?? 0
        let topThemeLabels = Set(
            theme.labelWeights
                .filter { $0.value >= maximumThemeWeight * 0.25 }
                .sorted {
                    $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value
                }
                .prefix(8)
                .map(\.key)
        )
        let cohesion = assetIDs.map { assetID -> AssetCohesion in
            guard let signal = signals[assetID] else {
                return AssetCohesion(
                    assetID: assetID,
                    featureDistance: 0,
                    labelOverlap: 1,
                    fit: 1,
                    isDemoted: false
                )
            }
            let distance = ReplayMath.vectorDistance(
                signal.featureVector,
                theme.featureCentroid
            ) ?? 0
            // Calibrated for Euclidean distance on unit-normalized vectors:
            // members of one real occasion sit 0.3–0.6 from their centroid
            // (fit 1.0–0.6), unrelated content at ≥1.05 reads as zero fit.
            let featureFit = signal.featureVector.isEmpty || theme.featureCentroid.isEmpty
                ? 1
                : ReplayMath.clamp01((1.05 - distance) / 0.75)
            let assetLabels = Set(
                signal.sceneLabels
                    .filter { $0.confidence >= 0.20 }
                    .prefix(6)
                    .map(\.label)
            )
            let labelOverlap: Double
            if topThemeLabels.isEmpty {
                labelOverlap = 1
            } else if assetLabels.isEmpty {
                labelOverlap = 0
            } else {
                let sharedWeight = assetLabels.intersection(topThemeLabels).reduce(0.0) {
                    $0 + (theme.labelWeights[$1] ?? 0)
                }
                let availableWeight = topThemeLabels.reduce(0.0) {
                    $0 + (theme.labelWeights[$1] ?? 0)
                }
                labelOverlap = availableWeight > 0 ? min(1, sharedWeight / availableWeight * 2.4) : 1
            }
            let fit = ReplayMath.clamp01(
                configuration.cohesionFeatureWeight * featureFit
                    + configuration.cohesionLabelWeight * labelOverlap
            )
            return AssetCohesion(
                assetID: assetID,
                featureDistance: distance,
                labelOverlap: labelOverlap,
                fit: fit,
                isDemoted: fit < configuration.cohesionDemotionThreshold
                    || (labelOverlap < 0.05 && distance > 0.85)
            )
        }
        // A frame nobody has scored yet carries NO OPINION. It stays a full
        // member (pendingVision is not a verdict, and the record above keeps
        // it undemoted so nothing downstream drops it) — but its placeholder
        // fit of 1.0 may not enter the mean. NOTE the honest scope: the
        // pipeline trims cluster members to scored assets before judging, so
        // in-pipeline this arm is a belt for DIRECT callers (refresh paths,
        // tools, tests) and for any future caller that forgets the trim —
        // not the fix for a live pipeline defect. A cluster with no scored
        // member answers 0.5, neither vouched nor condemned.
        let survivors = cohesion.filter {
            !$0.isDemoted && signals[$0.assetID] != nil
        }
        let score = survivors.isEmpty
            ? (cohesion.contains { !$0.isDemoted } ? 0.5 : 0)
            : survivors.map(\.fit).reduce(0, +) / Double(survivors.count)
        var result = cluster
        result.assetIDs = assetIDs
        result.theme = theme
        result.assetCohesion = cohesion
        result.cohesionScore = ReplayMath.clamp01(score)
        return result
    }

    private static func aggregateTheme(
        assetIDs: [String],
        signals: [String: VisionSignals]
    ) -> AggregateTheme {
        var labels: [String: Double] = [:]
        var vectors: [[Double]] = []
        for assetID in assetIDs {
            guard let signal = signals[assetID] else { continue }
            if !signal.featureVector.isEmpty { vectors.append(signal.featureVector) }
            for label in signal.sceneLabels {
                labels[label.label, default: 0] += ReplayMath.clamp01(label.confidence)
            }
        }
        let total = ReplayMath.stableSum(labels)
        let normalized = total > 0
            ? labels.mapValues { $0 / total }
            : [:]
        return AggregateTheme(
            labelWeights: normalized,
            featureCentroid: ReplayMath.centroid(vectors)
        )
    }

    private static func splitAssetIDs(
        _ assetIDs: [String],
        signals: [String: VisionSignals],
        configuration: TuningConfiguration
    ) -> ([String], [String])? {
        let vectorIDs = assetIDs.filter { !(signals[$0]?.featureVector.isEmpty ?? true) }.sorted()
        guard vectorIDs.count >= configuration.splitMinimumGroupSize * 2,
              let firstID = vectorIDs.first,
              let firstVector = signals[firstID]?.featureVector else { return nil }

        let seedA = vectorIDs.max { lhs, rhs in
            let lhsDistance = ReplayMath.vectorDistance(
                signals[lhs]?.featureVector ?? [],
                firstVector
            ) ?? 0
            let rhsDistance = ReplayMath.vectorDistance(
                signals[rhs]?.featureVector ?? [],
                firstVector
            ) ?? 0
            return lhsDistance == rhsDistance ? lhs > rhs : lhsDistance < rhsDistance
        } ?? firstID
        guard let vectorA = signals[seedA]?.featureVector else { return nil }
        let seedB = vectorIDs.max { lhs, rhs in
            let lhsDistance = ReplayMath.vectorDistance(
                signals[lhs]?.featureVector ?? [],
                vectorA
            ) ?? 0
            let rhsDistance = ReplayMath.vectorDistance(
                signals[rhs]?.featureVector ?? [],
                vectorA
            ) ?? 0
            return lhsDistance == rhsDistance ? lhs > rhs : lhsDistance < rhsDistance
        } ?? seedA
        guard seedA != seedB, let vectorB = signals[seedB]?.featureVector else { return nil }

        var centroidA = vectorA
        var centroidB = vectorB
        var groupA: [String] = []
        var groupB: [String] = []
        for _ in 0..<10 {
            groupA.removeAll(keepingCapacity: true)
            groupB.removeAll(keepingCapacity: true)
            for assetID in vectorIDs {
                let vector = signals[assetID]?.featureVector ?? []
                let distanceA = ReplayMath.vectorDistance(vector, centroidA) ?? .greatestFiniteMagnitude
                let distanceB = ReplayMath.vectorDistance(vector, centroidB) ?? .greatestFiniteMagnitude
                if distanceA == distanceB {
                    if assetID <= seedB {
                        groupA.append(assetID)
                    } else {
                        groupB.append(assetID)
                    }
                } else if distanceA < distanceB {
                    groupA.append(assetID)
                } else {
                    groupB.append(assetID)
                }
            }
            guard !groupA.isEmpty, !groupB.isEmpty else { return nil }
            let nextA = ReplayMath.centroid(groupA.compactMap { signals[$0]?.featureVector })
            let nextB = ReplayMath.centroid(groupB.compactMap { signals[$0]?.featureVector })
            if nextA == centroidA, nextB == centroidB { break }
            centroidA = nextA
            centroidB = nextB
        }

        guard groupA.count >= configuration.splitMinimumGroupSize,
              groupB.count >= configuration.splitMinimumGroupSize else { return nil }
        let separation = ReplayMath.vectorDistance(centroidA, centroidB) ?? 0
        let tightnessA = meanDistance(groupA, to: centroidA, signals: signals)
        let tightnessB = meanDistance(groupB, to: centroidB, signals: signals)
        guard separation >= configuration.splitSeparationThreshold,
              tightnessA <= configuration.splitTightnessThreshold,
              tightnessB <= configuration.splitTightnessThreshold else { return nil }

        // Preserve assets with missing embeddings. Timeline proximity is a
        // conservative deterministic assignment; they remain eligible for each
        // child's label-based outlier assessment.
        let vectorIDSet = Set(vectorIDs)
        let missing = assetIDs.filter { !vectorIDSet.contains($0) }
        let originalIndex = Dictionary(
            uniqueKeysWithValues: assetIDs.enumerated().map { ($0.element, Double($0.offset)) }
        )
        let meanIndexA = groupA.compactMap { originalIndex[$0] }.reduce(0, +)
            / Double(max(1, groupA.count))
        let meanIndexB = groupB.compactMap { originalIndex[$0] }.reduce(0, +)
            / Double(max(1, groupB.count))
        for assetID in missing {
            let index = originalIndex[assetID] ?? 0
            if abs(index - meanIndexA) <= abs(index - meanIndexB) {
                groupA.append(assetID)
            } else {
                groupB.append(assetID)
            }
        }
        return (groupA, groupB)
    }

    private static func meanDistance(
        _ assetIDs: [String],
        to centroid: [Double],
        signals: [String: VisionSignals]
    ) -> Double {
        let values = assetIDs.compactMap {
            ReplayMath.vectorDistance(signals[$0]?.featureVector ?? [], centroid)
        }
        return values.isEmpty ? 0 : values.reduce(0, +) / Double(values.count)
    }
}
