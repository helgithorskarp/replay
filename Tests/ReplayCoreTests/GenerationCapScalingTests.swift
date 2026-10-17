import Foundation
import Testing
@testable import ReplayCore

/// Grouping must not degrade as the roll grows.
///
/// The measured defect: `postGenerationMaximumClusters` was an ABSOLUTE 480,
/// and the harness library already builds 538 cohesive clusters while the
/// device snapshot builds 606 — so 58 and 126 real occasions respectively
/// never reached `PostCandidateGenerator.generate`. A cluster that falls off
/// that cap does not vanish quietly: its day is then "uncovered", and
/// `fillUncoveredDays` mints a single-frame `day:<key>:uncovered-lone` post
/// for it. That is the owner's reported symptom exactly — "pictures that were
/// grouped became standalone posts" — and it gets worse, not better, with roll
/// size, because cluster count scales with asset count while 480 does not.
@Suite
struct GenerationCapScalingTests {

    // MARK: - The cap scales with the library

    /// The limit is now derived from the library's own cluster count, with the
    /// old 480 kept as a FLOOR (small rolls behave exactly as before) and an
    /// absolute ceiling that exists only to bound generation compute.
    @Test
    func generationLimitScalesWithClusterCountInsteadOfTruncatingAtOneCount() {
        let configuration = TuningConfiguration.default

        // A small roll is untouched: the floor still governs, so nothing that
        // already worked changes shape.
        #expect(
            ReplayPipeline.generationClusterLimit(
                cohesiveClusterCount: 100,
                configuration: configuration
            ) == configuration.postGenerationMaximumClusters
        )

        // His two measured libraries. Every cohesive cluster must reach
        // generation; being over 480 is not a reason to delete an occasion.
        #expect(
            ReplayPipeline.generationClusterLimit(
                cohesiveClusterCount: 538,
                configuration: configuration
            ) >= 538
        )
        #expect(
            ReplayPipeline.generationClusterLimit(
                cohesiveClusterCount: 606,
                configuration: configuration
            ) >= 606
        )

        // RELATIVE, not absolute: twice the clusters admits twice as many.
        let single = ReplayPipeline.generationClusterLimit(
            cohesiveClusterCount: 1_000,
            configuration: configuration
        )
        let doubled = ReplayPipeline.generationClusterLimit(
            cohesiveClusterCount: 2_000,
            configuration: configuration
        )
        #expect(single >= 1_000)
        #expect(doubled >= 2_000)
        #expect(Double(doubled) / Double(single) >= 1.9)

        // The ceiling is a compute guard and still binds, so a pathological
        // library cannot make generation unbounded.
        #expect(
            ReplayPipeline.generationClusterLimit(
                cohesiveClusterCount: 10_000_000,
                configuration: configuration
            ) == configuration.postGenerationClusterCeiling
        )
        #expect(
            configuration.postGenerationClusterCeiling
                > configuration.postGenerationMaximumClusters
        )
    }

    /// End to end through the priority sort: a 600-cluster library loses none
    /// of them, and the order is identical on repeat runs.
    @Test
    func everyCohesiveClusterOfARealSizedLibraryReachesGeneration() {
        let clusters = (0..<600).map { capCluster(index: $0) }
        let limit = ReplayPipeline.generationClusterLimit(
            cohesiveClusterCount: clusters.count,
            configuration: .default
        )
        let admitted = ReplayPipeline.prioritizedGenerationClusters(
            clusters,
            feedState: FeedState(),
            limit: limit
        )
        #expect(admitted.count == clusters.count)
        #expect(Set(admitted.map(\.id)) == Set(clusters.map(\.id)))

        // Same inputs, same feed: the sort stays a total order.
        let again = ReplayPipeline.prioritizedGenerationClusters(
            clusters,
            feedState: FeedState(),
            limit: limit
        )
        #expect(admitted.map(\.id) == again.map(\.id))
    }

    // MARK: - A capped-out day is deferred, not uncovered

    /// Whatever still falls off the ceiling must not come back as a standalone
    /// post. Being capped out means "not this pass", and the priority order
    /// rotates (untold sorts first), so the occasion is told properly on a
    /// later pass. Minting a lone frame for it instead is content deletion
    /// wearing a post's clothes.
    @Test
    func aDayWhoseClusterWasCutByTheCapMintsNoUncoveredLone() {
        let deferredDay = capDay(year: 2025, month: 3, day: 4)
        let toldDay = capDay(year: 2025, month: 3, day: 9)
        let deferredAsset = capAsset(id: "deferred-frame", date: deferredDay)
        let toldAsset = capAsset(id: "told-frame", date: toldDay)
        let assets = [deferredAsset, toldAsset]
        let signals = Dictionary(
            uniqueKeysWithValues: assets.map { ($0.stableID, capSignal($0.stableID)) }
        )
        let context = PostGenerationContext(
            assets: assets,
            signals: signals,
            deviceTimeZone: .gmt,
            configuration: capConfiguration()
        )

        // Control: with nothing deferred, both quiet days mint their lone.
        let unfiltered = PostCandidateGenerator.fillUncoveredDays(
            [],
            context: context
        )
        #expect(unfiltered.contains { $0.clusterID == "day:2025-03-04:uncovered-lone" })
        #expect(unfiltered.contains { $0.clusterID == "day:2025-03-09:uncovered-lone" })

        // The fix: the deferred day is skipped, the other one is untouched.
        let filtered = PostCandidateGenerator.fillUncoveredDays(
            [],
            context: context,
            deferredAssetIDs: [deferredAsset.stableID]
        )
        #expect(!filtered.contains { $0.clusterID == "day:2025-03-04:uncovered-lone" })
        #expect(filtered.contains { $0.clusterID == "day:2025-03-09:uncovered-lone" })
    }

    /// The wiring, not just the predicate: clusters the cap actually cut are
    /// the ones whose days get deferred.
    @Test
    func theCutSetIsExactlyWhatTheCapDidNotAdmit() {
        let clusters = (0..<40).map { capCluster(index: $0) }
        let admitted = ReplayPipeline.prioritizedGenerationClusters(
            clusters,
            feedState: FeedState(),
            limit: 10
        )
        let admittedIDs = Set(admitted.map(\.id))
        let deferred = ReplayPipeline.deferredGenerationAssetIDs(
            cohesive: clusters,
            admitted: admitted
        )
        let expected = Set(
            clusters.filter { !admittedIDs.contains($0.id) }.flatMap(\.assetIDs)
        )
        #expect(deferred == expected)
        #expect(!deferred.isEmpty)

        // Nothing cut means nothing deferred — the common case must cost
        // neither an allocation nor a behaviour change.
        let all = ReplayPipeline.prioritizedGenerationClusters(
            clusters,
            feedState: FeedState(),
            limit: clusters.count
        )
        #expect(
            ReplayPipeline.deferredGenerationAssetIDs(
                cohesive: clusters,
                admitted: all
            ).isEmpty
        )
    }
}

// MARK: - Fixtures

private func capDay(year: Int, month: Int, day: Int) -> Date {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .gmt
    return calendar.date(
        from: DateComponents(year: year, month: month, day: day, hour: 12)
    )!
}

private func capAsset(id: String, date: Date) -> AssetRecord {
    AssetRecord(
        stableID: id,
        creationDate: date,
        mediaType: .photo,
        pixelWidth: 4_032,
        pixelHeight: 3_024
    )
}

/// One clearly-alive frame: a face big enough for `isLiveFrame`, clean
/// exposure, no text, no utility flag.
private func capSignal(_ id: String) -> VisionSignals {
    VisionSignals(
        assetID: id,
        aestheticScore: 0.82,
        faceRects: [NormalizedRect(x: 0.3, y: 0.3, width: 0.3, height: 0.3)],
        sceneLabels: [SceneLabel("people", confidence: 0.8)],
        featureVector: [0.4, 0.4],
        textRegionCount: 0,
        textRegionCoverage: 0
    )
}

/// The lone path only runs when a junk probe is configured. A probe of zero
/// weights and a hard-negative bias vouches for everything, which isolates the
/// coverage question from the probe's own judgement.
private func capConfiguration() -> TuningConfiguration {
    var configuration = TuningConfiguration.default
    let scalars = JunkProbe.assetScalars(
        asset: capAsset(id: "shape", date: capDay(year: 2025, month: 1, day: 1)),
        signal: capSignal("shape")
    )
    configuration.junkProbe = JunkProbe(
        weights: Array(repeating: 0, count: 2 + scalars.count),
        bias: -8,
        provenance: "test"
    )
    return configuration
}

/// `index` days running from 2020-01-01, one cluster each.
private func capDayKey(_ index: Int) -> String {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .gmt
    let start = calendar.date(from: DateComponents(year: 2020, month: 1, day: 1))!
    let day = calendar.date(byAdding: .day, value: index, to: start)!
    let parts = calendar.dateComponents([.year, .month, .day], from: day)
    return String(
        format: "day:%04d-%02d-%02d", parts.year!, parts.month!, parts.day!
    )
}

private func capCluster(index: Int) -> ClusterCandidate {
    var cluster = ClusterCandidate(
        // One cluster per distinct day, ids in the real `day:<key>` shape so
        // the sort's final tiebreak (id order) is exercised as it ships.
        id: capDayKey(index),
        assetIDs: ["cap-\(index)-a", "cap-\(index)-b"],
        lens: .day,
        confidence: 0.8,
        features: ClusterFeatures()
    )
    cluster.cohesionScore = 0.9
    return cluster
}
