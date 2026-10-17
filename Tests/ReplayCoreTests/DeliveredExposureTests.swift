import Foundation
import Testing
@testable import ReplayCore

/// EXPOSURE IS A DELIVERY QUESTION. The fatigue ledger asked what a post
/// CLAIMS (`eventIDs`), so a footnote bag that claims no occasion while
/// shipping the occasion's own frames paid nothing and charged nothing —
/// bags climbed over fresh stories, a direct lever of the review's back-half
/// decay (zero posts over 7 frames after position 98). The named fix
/// (M2PostGeneration's own comment): fatigue must read `deliveredEventIDs`
/// — the moments the frames were SHOT at. The fold graph stays on the claim.
struct DeliveredExposureTests {
    private func asset(_ id: String, _ date: Date) -> AssetRecord {
        AssetRecord(stableID: id, creationDate: date)
    }

    private func date(_ y: Int, _ m: Int, _ d: Int) -> Date {
        var parts = DateComponents()
        parts.year = y; parts.month = m; parts.day = d; parts.hour = 12
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "GMT")!
        return calendar.date(from: parts)!
    }

    private func cluster(_ id: String, ids: [String], lens: LensType) -> ClusterCandidate {
        ClusterCandidate(
            id: id, assetIDs: ids, lens: lens,
            confidence: 0.9, features: ClusterFeatures(), cohesionScore: 0.9
        )
    }

    private func candidate(
        _ id: String,
        cluster: ClusterCandidate,
        assets: [AssetRecord]
    ) -> PostCandidate {
        let start = assets.map(\.creationDate).min()!
        let end = assets.map(\.creationDate).max()!
        return PostCandidate(
            id: id,
            clusterID: cluster.id,
            lens: cluster.lens,
            archetype: .montage,
            orderedAssetIDs: assets.map(\.stableID),
            cropHints: Dictionary(
                uniqueKeysWithValues: assets.map {
                    ($0.stableID, CropHint(frame: .fullBleed9x16))
                }
            ),
            captionInputs: CaptionInputs(
                startDate: start, endDate: end, season: .summer,
                labels: ["outdoor"], assetCount: assets.count
            ),
            musicMood: MusicMoodVector(energy: 0.5, valence: 0.5, warmth: 0.5, night: 0),
            cohesionScore: 0.9,
            noveltySeed: ReplayMath.stableSeed(id)
        )
    }

    /// One June occasion already on screen. Two contenders for the last slot:
    /// a footnote bag shipping MORE FRAMES OF THAT SAME OCCASION (claiming
    /// nothing, marginally prettier) and a fresh June story. The bag's frames
    /// have been seen; the fresh story wins the slot.
    @Test
    func aBagPaysExposureForTheFramesItActuallyShips() throws {
        let eventAssets = (0..<4).map {
            asset("e-\($0)", date(2024, 6, 1).addingTimeInterval(Double($0) * 600))
        }
        let bagAssets = (0..<2).map {
            asset("b-\($0)", date(2024, 6, 1).addingTimeInterval(30_000 + Double($0) * 600))
        }
        let freshAssets = (0..<2).map {
            asset("f-\($0)", date(2024, 6, 10).addingTimeInterval(Double($0) * 600))
        }
        let all = eventAssets + bagAssets + freshAssets

        let eventCluster = cluster(
            "outing:event-2024-06-01-e",
            ids: eventAssets.map(\.stableID), lens: .outing
        )
        let bagCluster = cluster(
            "day:2024-06-01:footnotes",
            ids: bagAssets.map(\.stableID), lens: .day
        )
        let freshCluster = cluster(
            "outing:event-2024-06-10-f",
            ids: freshAssets.map(\.stableID), lens: .outing
        )

        var eventPost = candidate("event-post", cluster: eventCluster, assets: eventAssets)
        eventPost.eventIDs = ["event-2024-06-01-e"]
        eventPost.frameEventIDs = ["event-2024-06-01-e"]

        var bag = candidate("bag-post", cluster: bagCluster, assets: bagAssets)
        bag.eventIDs = nil
        bag.frameEventIDs = ["event-2024-06-01-e"]

        var fresh = candidate("fresh-post", cluster: freshCluster, assets: freshAssets)
        fresh.eventIDs = ["event-2024-06-10-f"]
        fresh.frameEventIDs = ["event-2024-06-10-f"]

        var signals: [String: VisionSignals] = [:]
        for a in eventAssets {
            signals[a.stableID] = VisionSignals(assetID: a.stableID, aestheticScore: 0.9)
        }
        for a in bagAssets {
            signals[a.stableID] = VisionSignals(assetID: a.stableID, aestheticScore: 0.75)
        }
        for a in freshAssets {
            signals[a.stableID] = VisionSignals(assetID: a.stableID, aestheticScore: 0.72)
        }

        let prepared = try PostMaterializer.prepare(
            candidates: [eventPost, bag, fresh],
            tracks: [
                MusicTrack(
                    id: "track", filename: "track.m4a", moodTags: ["warm"],
                    bpm: 100, energy: 0.5, valence: 0.5,
                    loopable: true, license: "generated"
                )
            ]
        )
        var configuration = TuningConfiguration.default
        configuration.openingCount = 0
        configuration.maximumFeedPosts = 2
        let result = FeedRanker.rank(
            prepared,
            context: RankingContext(
                assets: all,
                signals: signals,
                clusters: [eventCluster, bagCluster, freshCluster],
                feedState: FeedState(),
                referenceDate: date(2026, 8, 1),
                deviceTimeZone: TimeZone(identifier: "GMT")!,
                configuration: configuration,
                seed: 5
            )
        )
        let ids = result.posts.map(\.id)
        #expect(
            ids.contains { $0.contains("event-post") },
            "the occasion post itself was not selected: \(ids)"
        )
        #expect(
            ids.contains { $0.contains("fresh-post") },
            "the bag outranked a fresh story while shipping already-seen frames: \(ids)"
        )
    }
}
