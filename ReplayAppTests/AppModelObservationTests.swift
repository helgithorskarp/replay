#if DEBUG
import Observation
import ReplayCore
import XCTest
@testable import Replay

final class AppModelObservationTests: XCTestCase {
    @MainActor
    func testPublishingPersistedStateInvalidatesPostsObservation() {
        let model = AppModel(photoLibrary: PhotoLibraryAdapter())
        XCTAssertTrue(model.posts.isEmpty)

        let invalidated = expectation(description: "posts observation invalidated")
        withObservationTracking {
            _ = model.posts
        } onChange: {
            invalidated.fulfill()
        }

        let post = PostSpec(
            id: "observation-post",
            archetype: .heroShot,
            orderedAssetIDs: ["observation-asset"],
            cropRects: [:],
            headline: "A visible story",
            subhead: "Published without remounting",
            trackID: "observation-track",
            seed: 1,
            provenance: PostProvenance(
                lens: .hero,
                clusterID: "observation-cluster",
                candidateID: "observation-candidate"
            ),
            cohesionScore: 1
        )
        var state = PersistedReplayState()
        // A feed is published only once a pass has completed.
        state.checkpoint.lastCompletedAt = .now
        state.feedState.queue = [post]
        // And only what has been read for words.
        state.signals["observation-asset"] = VisionSignals(
            assetID: "observation-asset", aestheticScore: 0.5, textReadLongestSide: 1_024
        )

        model.replacePersistedStateForTesting(state)

        wait(for: [invalidated], timeout: 1)
        XCTAssertEqual(model.posts.map(\.id), [post.id])
    }
}
#endif
