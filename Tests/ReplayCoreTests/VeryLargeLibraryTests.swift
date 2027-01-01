import Foundation
import Testing
@testable import ReplayCore

/// Somebody with forty thousand photographs has more good days than one with four thousand,
/// and none of them may be missing only because there are so many.
@Suite("A very large library")
struct VeryLargeLibraryTests {
    private let start = Date(timeIntervalSince1970: 1_600_000_000)

    /// The feed ends where nothing good is left, and not at a round number.
    @Test func everyGoodDayIsTold() throws {
        let days = (0..<460).map { Day(name: "day\($0)", at: $0 * 4, looks: 0.8) }
        #expect(try rank(days, configuration: .default).posts.count > 440)
        // As it was.
        var short = TuningConfiguration.default
        short.maximumFeedPosts = 400
        #expect(try rank(days, configuration: short).posts.count <= 400)
    }

    /// While the library is read the feed is made anew every few minutes, story by story.
    @Test func aFeedThatIsStillBeingMadeStaysShort() throws {
        let days = (0..<460).map { Day(name: "day\($0)", at: $0 * 4, looks: 0.8) }
        #expect(try rank(days) { $0.isStoryByStory = true }.posts.count <= 400)
        #expect(try rank(days) { $0.isFirstChapter = true }.posts.count <= 400)
        #expect(try rank(days) { $0.evidenceFraction = 0.9 }.posts.count <= 400)
        // Whoever has come a long way in it meanwhile does not stand at its end.
        #expect(try rank(days) {
            ($0.isStoryByStory, $0.feedState.streamingReveal) = (true, StreamingRevealState())
            $0.feedState.streamingReveal?.seenDepth = 390
        }.posts.count > 440)
        // One that is finished holds what it holds, also when it is told again story by story.
        #expect(try rank(days) { ($0.isStoryByStory, $0.feedIsFinished) = (true, true) }.posts.count > 440)
    }

    private struct Day {
        var name: String
        var at: Int
        var looks: Double
    }

    private func rank(
        _ days: [Day], configuration: TuningConfiguration = .default,
        _ change: (inout RankingContext) -> Void = { _ in }
    ) throws -> RankingResult {
        var configuration = configuration
        configuration.openingCount = 0
        var assets: [AssetRecord] = [], signals: [String: VisionSignals] = [:]
        var clusters: [ClusterCandidate] = [], candidates: [PostCandidate] = []
        var events: [String: String] = [:]
        for day in days {
            let date = start.addingTimeInterval(Double(day.at) * 86_400)
            let frames = (0..<5).map {
                AssetRecord(
                    stableID: "\(day.name)-\($0)",
                    creationDate: date.addingTimeInterval(Double($0) * 1_200),
                    mediaType: .photo, pixelWidth: 3_024, pixelHeight: 4_032,
                    hasCameraMetadata: true
                )
            }
            assets += frames
            for frame in frames {
                events[frame.stableID] = day.name
                signals[frame.stableID] = VisionSignals(
                    assetID: frame.stableID, aestheticScore: day.looks,
                    sceneLabels: [SceneLabel("outdoor", confidence: 0.85)]
                )
            }
            clusters.append(ClusterCandidate(
                id: day.name, assetIDs: frames.map(\.stableID), lens: .day, confidence: 0.9,
                features: ClusterFeatures(span: 4_800), cohesionScore: 0.9
            ))
            candidates.append(PostCandidate(
                id: day.name, clusterID: day.name, lens: .day, archetype: .photoDump,
                orderedAssetIDs: frames.map(\.stableID), cropHints: [:],
                captionInputs: CaptionInputs(
                    startDate: date, endDate: date.addingTimeInterval(4_800),
                    season: .summer, assetCount: frames.count
                ),
                musicMood: MusicMoodVector(energy: 0.5, valence: 0.5, warmth: 0.5, night: 0),
                cohesionScore: 0.9, noveltySeed: ReplayMath.stableSeed(day.name)
            ))
        }
        let track = MusicTrack(
            id: "t", filename: "t.m4a", moodTags: [], bpm: 90, energy: 0.5, valence: 0.5,
            loopable: true, license: "CC0"
        )
        var context = RankingContext(
            assets: assets, signals: signals, clusters: clusters,
            referenceDate: start.addingTimeInterval(3_000 * 86_400), deviceTimeZone: .gmt,
            configuration: configuration, eventOfAsset: events
        )
        change(&context)
        return FeedRanker.rank(
            try PostMaterializer.prepare(candidates: candidates, tracks: [track]), context: context
        )
    }
}
