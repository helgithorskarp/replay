import Foundation
import Testing
@testable import ReplayCore

/// A hero cut from a half-scored moment is not a post yet.
///
/// `gen.loneCardAwaitsVision` makes lone cards wait (see `MidPassGroupingTests`), but
/// hero and leftover candidates are minted from a pool, and a one-asset cluster passes
/// the streaming readiness wall. It cannot be healed later: a read post may not move,
/// and the grouped telling that arrives afterwards is refused as already told.
@Suite
struct HeroAwaitsSiblingsTests {
    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 9)
        -> Date {
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = day
        components.hour = hour
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Atlantic/Reykjavik") ?? .gmt
        return calendar.date(from: components) ?? Date(timeIntervalSince1970: 0)
    }

    private func asset(_ id: String, _ when: Date) -> AssetRecord {
        AssetRecord(
            stableID: id,
            creationDate: when,
            coordinate: Coordinate(latitude: 64.00, longitude: -22.56),
            timeZoneIdentifier: "Atlantic/Reykjavik",
            pixelWidth: 4032,
            pixelHeight: 3024
        )
    }

    private func signal(_ id: String, aesthetic: Double = 0.8) -> VisionSignals {
        VisionSignals(
            assetID: id,
            aestheticScore: aesthetic,
            faceRects: [NormalizedRect(x: 0.35, y: 0.25, width: 0.3, height: 0.3)],
            sceneLabels: [SceneLabel("people", confidence: 0.9)],
            featureVector: [0.3, 0.4]
        )
    }

    private func heroCluster(_ id: String, _ assetID: String) -> ClusterCandidate {
        ClusterCandidate(
            id: id,
            assetIDs: [assetID],
            lens: .hero,
            confidence: 0.9,
            features: ClusterFeatures(),
            assetCohesion: [
                AssetCohesion(
                    assetID: assetID,
                    featureDistance: 0.1,
                    labelOverlap: 0.8,
                    fit: 0.9,
                    isDemoted: false
                )
            ],
            cohesionScore: 0.9
        )
    }

    /// A library with `restDayCount` finished days of four judged frames each, so the
    /// feed-empty release does not interfere with a test about holding.
    private func restOfTheRoll(
        days: Int
    ) -> (assets: [AssetRecord], signals: [String: VisionSignals], clusters: [ClusterCandidate]) {
        var assets: [AssetRecord] = []
        var signals: [String: VisionSignals] = [:]
        var clusters: [ClusterCandidate] = []
        for index in 0..<days {
            let start = date(2021, 1, 4, 13).addingTimeInterval(Double(index) * 86_400)
            let members = (0..<4).map {
                asset("rest\(index)-\($0)", start.addingTimeInterval(Double($0) * 90))
            }
            assets.append(contentsOf: members)
            for record in members { signals[record.stableID] = signal(record.stableID) }
            clusters.append(
                ClusterCandidate(
                    id: "rest-\(index)",
                    assetIDs: members.map(\.stableID),
                    lens: .day,
                    confidence: 0.9,
                    features: ClusterFeatures(),
                    assetCohesion: members.map {
                        AssetCohesion(
                            assetID: $0.stableID,
                            featureDistance: 0.1,
                            labelOverlap: 0.8,
                            fit: 0.9,
                            isDemoted: false
                        )
                    },
                    cohesionScore: 0.9
                )
            )
        }
        return (assets, signals, clusters)
    }

    /// The finished moment ships its single; the half-scored one waits.
    @Test
    func aHeroWaitsForTheSiblingsOfItsOwnMomentAndOnlyForThose() {
        let morning = date(2020, 8, 24, 9)
        // Nine frames two minutes apart: one moment by any learned gap.
        let pending = (0..<9).map { asset("keflavik-\($0)", morning.addingTimeInterval(Double($0) * 120)) }
        // A separate afternoon with every frame judged.
        let afternoon = date(2020, 8, 24, 18)
        let finished = (0..<3).map { asset("stadium-\($0)", afternoon.addingTimeInterval(Double($0) * 120)) }
        let rest = restOfTheRoll(days: 8)
        let assets = pending + finished + rest.assets
        var signals: [String: VisionSignals] = ["keflavik-0": signal("keflavik-0")]
        for record in finished { signals[record.stableID] = signal(record.stableID) }
        signals.merge(rest.signals) { left, _ in left }

        let context = PostGenerationContext(
            assets: assets,
            signals: signals,
            referenceDate: date(2026, 1, 1),
            deviceTimeZone: TimeZone(identifier: "Atlantic/Reykjavik") ?? .gmt,
            baseSeed: 9
        )
        let candidates = PostCandidateGenerator.generate(
            clusters: [
                heroCluster("hero-pending", "keflavik-0"),
                heroCluster("hero-finished", "stadium-0")
            ] + rest.clusters,
            context: context
        )
        // The fixture must be able to produce both, or the assertion below is vacuous.
        #expect(candidates.contains { $0.orderedAssetIDs == ["keflavik-0"] })
        #expect(candidates.contains { $0.orderedAssetIDs == ["stadium-0"] })

        let midPass = PostCandidateGenerator.holdHeroesAwaitingSiblings(
            candidates, context: context, visionScoringComplete: false
        )
        // Above the reveal's floor, so nothing is released back.
        #expect(midPass.count > context.configuration.streamingRevealMinimumPosts)
        #expect(!midPass.contains { $0.orderedAssetIDs == ["keflavik-0"] })
        // A finished moment's hero still ships mid-scan.
        #expect(midPass.contains { $0.orderedAssetIDs == ["stadium-0"] })

        // With the scan over, the same library behaves normally.
        let settled = PostCandidateGenerator.holdHeroesAwaitingSiblings(
            candidates, context: context, visionScoringComplete: true
        )
        #expect(settled.count == candidates.count)
    }

    /// With every frame signalled the awaiting set is empty, so the rule is identity even
    /// on the mid-scan branch.
    @Test
    func aFullyJudgedLibraryIsUntouchedEvenOnTheMidPassBranch() {
        let morning = date(2021, 6, 12, 10)
        let assets = (0..<9).map { asset("whole-\($0)", morning.addingTimeInterval(Double($0) * 120)) }
        var signals: [String: VisionSignals] = [:]
        for record in assets { signals[record.stableID] = signal(record.stableID) }
        let context = PostGenerationContext(
            assets: assets,
            signals: signals,
            referenceDate: date(2026, 1, 1),
            deviceTimeZone: TimeZone(identifier: "Atlantic/Reykjavik") ?? .gmt,
            baseSeed: 5
        )
        let candidates = PostCandidateGenerator.generate(
            clusters: [heroCluster("hero-whole", "whole-0")], context: context
        )
        #expect(!candidates.isEmpty)
        let judgement = PostCandidateGenerator.momentsAwaitingJudgement(
            assets: assets,
            judgedAssetIDs: Set(signals.keys),
            configuration: context.configuration
        )
        #expect(judgement.isEmpty)
        #expect(
            PostCandidateGenerator.holdHeroesAwaitingSiblings(
                candidates, context: context, visionScoringComplete: false
            ).map(\.id) == candidates.map(\.id)
        )
    }

    /// Under the reveal's minimum the strongest held candidates come back, oldest moment
    /// first and one per moment before any gets a second.
    @Test
    func theFeedIsNeverStarvedToProveThePoint() {
        var assets: [AssetRecord] = []
        var signals: [String: VisionSignals] = [:]
        var clusters: [ClusterCandidate] = []
        // Twenty mornings, each with one frame judged and one pending.
        for index in 0..<20 {
            let start = date(2022, 3, 1, 9).addingTimeInterval(Double(index) * 86_400)
            let judged = asset("m\(index)-judged", start)
            let waiting = asset("m\(index)-waiting", start.addingTimeInterval(120))
            assets.append(contentsOf: [judged, waiting])
            signals[judged.stableID] = signal(judged.stableID)
            clusters.append(heroCluster("hero-\(index)", judged.stableID))
        }
        let context = PostGenerationContext(
            assets: assets,
            signals: signals,
            referenceDate: date(2026, 1, 1),
            deviceTimeZone: TimeZone(identifier: "Atlantic/Reykjavik") ?? .gmt,
            baseSeed: 3
        )
        let candidates = PostCandidateGenerator.generate(
            clusters: clusters, context: context
        )
        #expect(candidates.count > context.configuration.streamingRevealMinimumPosts)
        let midPass = PostCandidateGenerator.holdHeroesAwaitingSiblings(
            candidates, context: context, visionScoringComplete: false
        )
        // Everything here is a single from an unfinished moment, so only the release survives.
        #expect(midPass.count == context.configuration.streamingRevealMinimumPosts)
        // One per moment.
        let judgement = PostCandidateGenerator.momentsAwaitingJudgement(
            assets: assets,
            judgedAssetIDs: Set(signals.keys),
            configuration: context.configuration
        )
        let moments = midPass.compactMap {
            $0.orderedAssetIDs.compactMap { id in judgement.momentIndexByAssetID[id] }.min()
        }
        #expect(Set(moments).count == midPass.count)
        // Oldest first, so the newest occasions stay whole for the grouped telling.
        #expect(Set(moments) == Set(moments.sorted().prefix(midPass.count)))
        #expect(moments.max()! < 20)
        // Deterministic.
        #expect(
            PostCandidateGenerator.holdHeroesAwaitingSiblings(
                candidates, context: context, visionScoringComplete: false
            ).map(\.id) == midPass.map(\.id)
        )
    }

    /// Through the whole pipeline: one morning with one frame scored and eight pending ships
    /// nothing for that day. Both the readiness wall and the generation arms are in the path.
    @Test
    func aKeflavikMorningShipsNothingRatherThanASingleWhileItsFramesArrive() {
        let morning = date(2020, 8, 24, 9)
        let keflavik = (0..<9).map { asset("keflavik-\($0)", morning.addingTimeInterval(Double($0) * 120)) }
        // Twenty finished days beside it, so the feed-empty release is not what is measured.
        let rest = restOfTheRoll(days: 20)
        let assets = keflavik + rest.assets
        var signals: [String: VisionSignals] = [
            "keflavik-0": signal("keflavik-0", aesthetic: 0.9)
        ]
        signals.merge(rest.signals) { left, _ in left }
        // The lone and hero arms run only with a probe configured. Zero weights and a
        // hard-negative bias vouch for every frame, as in `MidPassGroupingTests`.
        var configuration = TuningConfiguration.default
        configuration.junkProbe = JunkProbe(
            weights: Array(
                repeating: 0,
                count: 2 + JunkProbe.assetScalars(
                    asset: assets[0], signal: signals["keflavik-0"]!
                ).count
            ),
            bias: -8,
            provenance: "test"
        )
        func run(visionComplete: Bool) -> [PostCandidate] {
            ReplayPipeline.run(
                ReplayPipelineInput(
                    assets: assets,
                    signals: signals,
                    referenceDate: date(2026, 1, 1),
                    deviceTimeZone: TimeZone(identifier: "Atlantic/Reykjavik") ?? .gmt,
                    namedPlaces: [:],
                    musicTracks: [
                        MusicTrack(
                            id: "sibling-track",
                            filename: "sibling-track.m4a",
                            moodTags: ["warm"],
                            bpm: 100,
                            energy: 0.5,
                            valence: 0.6,
                            loopable: true,
                            license: "generated"
                        )
                    ],
                    configuration: configuration,
                    seed: 77,
                    visionScoringComplete: visionComplete
                )
            ).candidates
        }
        let keflavikIDs = Set(keflavik.map(\.stableID))
        func touchingKeflavik(_ candidates: [PostCandidate]) -> [PostCandidate] {
            candidates.filter { $0.orderedAssetIDs.contains { keflavikIDs.contains($0) } }
        }
        // No hero, lone card or leftover post for that morning.
        let midPass = run(visionComplete: false)
        #expect(touchingKeflavik(midPass).isEmpty)
        // The rest of the library is untouched.
        #expect(midPass.count > configuration.streamingRevealMinimumPosts)
        // With the scan finished the same single frame is offered, so the fixture can produce it.
        #expect(!touchingKeflavik(run(visionComplete: true)).isEmpty)
    }
}
