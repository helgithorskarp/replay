import Foundation
import Testing
@testable import ReplayCore

/// THE ENDING MUST HOLD SOMETHING BIG. His delivered feed had zero posts over
/// 7 frames after position 98 — 82 consecutive small posts, "the feed just
/// runs out of breath". The closing reserve exists to make the ending a
/// decision, but its strength key was size-blind and its candidate pool was
/// the back half only — which by construction is where the big posts are NOT.
/// A feed with depth to spend must spend some of it at the end.
struct ClosingReserveDepthTests {
    private func asset(_ id: String, _ date: Date) -> AssetRecord {
        AssetRecord(stableID: id, creationDate: date)
    }

    private func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 12) -> Date {
        var parts = DateComponents()
        parts.year = y; parts.month = m; parts.day = d; parts.hour = h
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "GMT")!
        return calendar.date(from: parts)!
    }

    @Test
    func theLastScreenfulHoldsADeepPost() throws {
        var assets: [AssetRecord] = []
        var signals: [String: VisionSignals] = [:]
        var clusters: [ClusterCandidate] = []
        var candidates: [PostCandidate] = []

        func makePost(
            _ id: String, day: Date, frames: Int, aesthetic: Double,
            lens: LensType, eventID: String
        ) {
            var postAssets: [AssetRecord] = []
            for f in 0..<frames {
                let a = asset("\(id)-\(f)", day.addingTimeInterval(Double(f) * 600))
                postAssets.append(a)
                assets.append(a)
                signals[a.stableID] = VisionSignals(
                    assetID: a.stableID,
                    aestheticScore: aesthetic,
                    faceRects: [NormalizedRect(x: 0.4, y: 0.4, width: 0.2, height: 0.2)],
                    sceneLabels: [SceneLabel("outdoor", confidence: 0.7)]
                )
            }
            let cluster = ClusterCandidate(
                id: "outing:\(id)",
                assetIDs: postAssets.map(\.stableID),
                lens: lens,
                confidence: 0.9,
                features: ClusterFeatures(),
                cohesionScore: 0.9
            )
            clusters.append(cluster)
            var candidate = PostCandidate(
                id: id,
                clusterID: cluster.id,
                lens: lens,
                archetype: frames >= 8 ? .montage : .photoDump,
                orderedAssetIDs: postAssets.map(\.stableID),
                cropHints: Dictionary(
                    uniqueKeysWithValues: postAssets.map {
                        ($0.stableID, CropHint(frame: .fullBleed9x16))
                    }
                ),
                captionInputs: CaptionInputs(
                    startDate: postAssets.first!.creationDate,
                    endDate: postAssets.last!.creationDate,
                    season: .summer,
                    labels: ["outdoor"],
                    assetCount: frames
                ),
                musicMood: MusicMoodVector(energy: 0.5, valence: 0.5, warmth: 0.5, night: 0),
                cohesionScore: 0.9,
                noveltySeed: ReplayMath.stableSeed(id)
            )
            candidate.eventIDs = [eventID]
            candidate.frameEventIDs = [eventID]
            candidates.append(candidate)
        }

        // Six deep stories with staggered quality, spread across years so no
        // month wall binds them — greedy selection spreads them through the
        // first half and spends every one before the tail, the delivered
        // feed's exact shape (last big post at position 98 of 181).
        for (index, when) in [
            date(2022, 3, 5), date(2023, 6, 12), date(2024, 9, 20),
            date(2025, 1, 8), date(2022, 10, 2), date(2023, 11, 15)
        ].enumerated() {
            makePost("deep-\(index)", day: when, frames: 10,
                     aesthetic: 0.85 - Double(index) * 0.03,
                     lens: .outing, eventID: "event-deep-\(index)")
        }
        // Twenty-four small stories across distinct months — two frames each
        // so the hero-flood cap has nothing to cull.
        for index in 0..<24 {
            let when = date(2022 + index / 8, 1 + (index * 5) % 12, 3 + index % 20)
            makePost("small-\(index)", day: when, frames: 2,
                     aesthetic: 0.7, lens: .outing, eventID: "event-small-\(index)")
        }

        let prepared = try PostMaterializer.prepare(
            candidates: candidates,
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
        configuration.maximumFeedPosts = 30
        let result = FeedRanker.rank(
            prepared,
            context: RankingContext(
                assets: assets,
                signals: signals,
                clusters: clusters,
                feedState: FeedState(),
                referenceDate: date(2026, 8, 1),
                deviceTimeZone: TimeZone(identifier: "GMT")!,
                configuration: configuration,
                seed: 11
            )
        )
        let sizes = result.posts.map { Set($0.orderedAssetIDs).count }
        #expect(sizes.count >= 20, "scenario collapsed: only \(sizes.count) posts")
        let window = min(12, sizes.count)
        let tail = sizes.suffix(window)
        #expect(
            tail.contains { $0 >= 8 },
            "no deep post in the last screenful — sizes: \(sizes)"
        )
    }
}
