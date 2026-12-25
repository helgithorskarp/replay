import Foundation
import Testing
@testable import ReplayCore

@Suite("What the globe may tell")
struct WaitStoriesTests {
    private func queue(_ count: Int) -> [PostSpec] {
        (0..<count).map { index in
            PostSpec(
                id: "post-\(index)", archetype: .montage,
                orderedAssetIDs: ["photo-\(index)"], cropRects: [:],
                headline: "", subhead: "", trackID: "t", seed: 1,
                provenance: PostProvenance(
                    lens: .day, clusterID: "cluster-\(index)",
                    candidateID: "candidate-\(index)"
                ),
                cohesionScore: 1
            )
        }
    }

    @Test func theBestPostsOfTheSketchAreNeverTold() {
        let told = WaitStories.tellable(queue(30)).map(\.id)
        #expect(told == (20..<30).reversed().map { "post-\($0)" })
    }

    /// What the globe tells is held back from the opening, so an early arrangement
    /// with nothing but the best posts in it must not be told.
    @Test func aShortFeedIsKeptForTheFeed() {
        #expect(WaitStories.tellable(queue(20)).isEmpty)
        #expect(WaitStories.tellable([]).isEmpty)
        #expect(WaitStories.tellable(queue(21)).count == 10)
    }

    @Test func whatTheGlobeHasShownLeavesTheOpening() {
        let feed = WaitStories.holdingBack(
            queue(30), told: ["photo-0", "photo-4", "photo-25"]
        ).map(\.id)
        #expect(feed.count == 30 && Set(feed).count == 30)
        #expect(!feed.prefix(10).contains("post-0"))
        #expect(!feed.prefix(10).contains("post-4"))
        #expect(Array(feed.prefix(3)) == ["post-1", "post-2", "post-3"])
        #expect(Array(feed[10...12]) == ["post-0", "post-4", "post-12"])
        #expect(Array(feed.suffix(17)) == (13..<30).map { "post-\($0)" })
    }

    @Test func aSmallLibraryKeepsItsOrder() {
        #expect(WaitStories.holdingBack(queue(12), told: ["photo-0"]) == queue(12))
    }
}
