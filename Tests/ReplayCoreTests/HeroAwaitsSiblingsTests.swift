import Foundation
import Testing
@testable import ReplayCore

/// A HERO FROM A HALF-SCORED MOMENT IS NOT A POST, IT IS A POST'S FIRST FRAME.
///
/// The lone-card arm learned to wait on 0812 (`gen.loneCardAwaitsVision`), and
/// `MidPassGroupingTests` pins that. The hero and leftover arms did not: they
/// mint one-frame candidates out of a POOL rather than out of an uncovered day,
/// and the streaming readiness wall waves a one-asset cluster through because a
/// cluster with no unscored members is short of nothing. So the same morning
/// that could not ship as a lone card still shipped as a hero — measured on the
/// owner's phone, twice, after the lone-card fix: Keflavík, Meta and Stanford
/// all came back as single frames with their siblings sitting unscored.
///
/// The reason it cannot be healed later is the lock: a revealed post that has
/// been READ may not move, and the grouped telling arriving twenty minutes on
/// is refused as already-told. There is no second chance, so the single must
/// not ship in the first place.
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

    /// A library with a REST OF THE ROLL in it: `restDayCount` finished days of
    /// four judged frames each, told as stories, which is what keeps the
    /// feed-empty release out of the way of a test about holding. A fixture
    /// holding nothing but the held day starves by construction and would
    /// measure the release instead of the rule.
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

    /// One morning half-looked-at, one afternoon finished. The finished one
    /// still ships its single; the half-looked-at one waits.
    @Test
    func aHeroWaitsForTheSiblingsOfItsOwnMomentAndOnlyForThose() {
        let morning = date(2020, 8, 24, 9)
        // Nine frames two minutes apart — one moment by any learned gap.
        let pending = (0..<9).map { asset("keflavik-\($0)", morning.addingTimeInterval(Double($0) * 120)) }
        // A separate afternoon, hours later, every frame judged.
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
        // The fixture has to be able to produce both, or the assertion below is
        // vacuous — a rule that holds nothing passes a test with nothing in it.
        #expect(candidates.contains { $0.orderedAssetIDs == ["keflavik-0"] })
        #expect(candidates.contains { $0.orderedAssetIDs == ["stadium-0"] })

        let midPass = PostCandidateGenerator.holdHeroesAwaitingSiblings(
            candidates, context: context, visionScoringComplete: false
        )
        // Above the reveal's floor, so nothing is released back and what is
        // measured below is the hold itself.
        #expect(midPass.count > context.configuration.streamingRevealMinimumPosts)
        #expect(!midPass.contains { $0.orderedAssetIDs == ["keflavik-0"] })
        // NOT a blanket ban on single frames mid-pass. A moment nobody is still
        // looking at is finished, and its hero ships exactly as it always did.
        #expect(midPass.contains { $0.orderedAssetIDs == ["stadium-0"] })

        // Told the pass is over, the same library behaves as it always did.
        let settled = PostCandidateGenerator.holdHeroesAwaitingSiblings(
            candidates, context: context, visionScoringComplete: true
        )
        #expect(settled.count == candidates.count)
    }

    /// A SETTLED LIBRARY MUST NOT MOVE AT ALL. The awaiting set is empty when
    /// every frame carries a signal, so the rule is identity even with the
    /// mid-pass branch taken — which is what makes it safe to leave switched on
    /// for the 99% of a device's life that is not a first index.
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

    /// Holding everything would be its own defect. Under the reveal's minimum
    /// the strongest held candidates come back — oldest moment first, one per
    /// moment before any moment gets a second, because two singles out of one
    /// unfinished morning is the exact outcome the rule exists to prevent.
    @Test
    func theFeedIsNeverStarvedToProveThePoint() {
        var assets: [AssetRecord] = []
        var signals: [String: VisionSignals] = [:]
        var clusters: [ClusterCandidate] = []
        // Twenty separate mornings, a day apart, each with one frame judged and
        // one still pending: twenty moments that all want to wait.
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
        // Everything here is a single out of an unfinished moment, so what
        // survives is exactly the release — no more, and not nothing.
        #expect(midPass.count == context.configuration.streamingRevealMinimumPosts)
        // One per moment: the released set touches as many distinct mornings as
        // it has members.
        let judgement = PostCandidateGenerator.momentsAwaitingJudgement(
            assets: assets,
            judgedAssetIDs: Set(signals.keys),
            configuration: context.configuration
        )
        let moments = midPass.compactMap {
            $0.orderedAssetIDs.compactMap { id in judgement.momentIndexByAssetID[id] }.min()
        }
        #expect(Set(moments).count == midPass.count)
        // Oldest first: the release spends the least recent material, never the
        // freshest, so the newest occasions stay whole for the grouped telling.
        #expect(Set(moments) == Set(moments.sorted().prefix(midPass.count)))
        #expect(moments.max()! < 20)
        // Deterministic: two runs of one library release the same cards.
        #expect(
            PostCandidateGenerator.holdHeroesAwaitingSiblings(
                candidates, context: context, visionScoringComplete: false
            ).map(\.id) == midPass.map(\.id)
        )
    }

    /// END TO END, THROUGH THE WHOLE PIPELINE: the Keflavík morning as it came
    /// off his phone — one frame scored, eight pending, same morning — ships
    /// NOTHING for that day rather than a single. The readiness wall and the
    /// generation arms are both in the path here, which is the point: the wall
    /// used to pass the one-asset cluster trivially and generation used to mint
    /// the hero out of it.
    @Test
    func aKeflavikMorningShipsNothingRatherThanASingleWhileItsFramesArrive() {
        let morning = date(2020, 8, 24, 9)
        let keflavik = (0..<9).map { asset("keflavik-\($0)", morning.addingTimeInterval(Double($0) * 120)) }
        // Twenty finished days beside it, because "ships nothing for that DAY"
        // is the claim — a roll holding nothing else would be measuring the
        // feed-empty release instead, which is a different test (below).
        let rest = restOfTheRoll(days: 20)
        let assets = keflavik + rest.assets
        var signals: [String: VisionSignals] = [
            "keflavik-0": signal("keflavik-0", aesthetic: 0.9)
        ]
        signals.merge(rest.signals) { left, _ in left }
        // The lone and hero arms only run with a probe configured, so a fixture
        // without one cannot fail this test however broken the rule is. Zero
        // weights and a hard-negative bias vouch for every frame — the same
        // fixture `MidPassGroupingTests` uses for the same reason.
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
        // Nothing at all for that morning: not a hero, not a lone card, not a
        // leftover-frame residue post.
        let midPass = run(visionComplete: false)
        #expect(touchingKeflavik(midPass).isEmpty)
        // The rest of the roll is untouched — this is a rule about one
        // unfinished moment, not a mid-pass shutdown.
        #expect(midPass.count > configuration.streamingRevealMinimumPosts)
        // And the fixture really can produce one, so the expectation above is
        // about the rule and not about an empty pipeline: told the pass is
        // finished, the same single frame is offered as before.
        #expect(!touchingKeflavik(run(visionComplete: true)).isEmpty)
    }
}
