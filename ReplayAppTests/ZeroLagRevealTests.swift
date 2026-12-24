#if DEBUG
import Observation
import ReplayCore
import XCTest
@testable import Replay

/// THE STEP FROM THE LOADING SCREEN INTO THE FEED.
///
/// A first feed is shown whole: nothing is published while the scan runs, and
/// the end of the pass opens all of it at once. The gate and depth arithmetic
/// is Core's and is tested there; what is tested here is that `AppModel` has
/// opened the feed by the time `completePass` returns, and that the views are
/// told. `completePass` is synchronous, so these tests are too — a wait put
/// into that step would stop them compiling.
final class ZeroLagRevealTests: XCTestCase {

    @MainActor
    private func modelAtTheEndOfAPass(
        posts: Int, deferred: Int = 0
    ) -> AppModel {
        let model = AppModel(photoLibrary: PhotoLibraryAdapter())
        var state = PersistedReplayState()
        state.feedState.queue = (0..<posts).map { index in
            PostSpec(
                id: "post-\(index)",
                archetype: .heroShot,
                orderedAssetIDs: ["asset-\(index)"],
                cropRects: [:],
                headline: "Kitchen",
                subhead: "May 2, 2024",
                trackID: "track",
                seed: UInt64(index),
                provenance: PostProvenance(
                    lens: .hero,
                    clusterID: "cluster-\(index)",
                    candidateID: "candidate-\(index)"
                ),
                cohesionScore: 1
            )
        }
        state.checkpoint.scoredAssetIDs = Set((0..<posts).map { "asset-\($0)" })
        for index in 0..<deferred {
            state.ioFailureReasons["icloud-\(index)"] = AppModel.deferredFetchReason
        }
        model.replacePersistedStateForTesting(state)
        return model
    }

    @MainActor
    func testNothingIsPublishedWhileTheFirstPassRuns() {
        let model = modelAtTheEndOfAPass(posts: 30)
        XCTAssertTrue(model.posts.isEmpty)
        XCTAssertFalse(model.firstPassComplete)
        XCTAssertEqual(
            model.formingPosts.count, 30,
            "the loading screen can still show the feed forming"
        )
    }

    @MainActor
    func testTheEndOfThePassOpensTheWholeFeed() {
        let model = modelAtTheEndOfAPass(posts: 30)
        model.completePassForTesting()
        XCTAssertEqual(model.phase, .ready)
        XCTAssertEqual(model.posts.map(\.id), (0..<30).map { "post-\($0)" })
        XCTAssertTrue(model.firstPassComplete)
        XCTAssertNil(model.indexingProgress)
        XCTAssertNil(
            model.streamingRevealState,
            "a finished library has nothing left to stream"
        )
    }

    @MainActor
    func testARollWithNoStoriesOpensTheEmptyFeed() {
        let model = modelAtTheEndOfAPass(posts: 0)
        model.completePassForTesting()
        XCTAssertEqual(model.phase, .emptyLibrary)
    }

    /// `persisted` is not observed, so a view learns of the new depth and the
    /// new footer only if the completion publishes them.
    @MainActor
    func testTheEndOfThePassReachesTheViews() {
        let model = modelAtTheEndOfAPass(posts: 30)
        let postsChanged = expectation(description: "posts invalidated")
        withObservationTracking {
            _ = model.posts
        } onChange: {
            postsChanged.fulfill()
        }
        let footerChanged = expectation(description: "footer invalidated")
        withObservationTracking {
            _ = model.firstPassComplete
        } onChange: {
            footerChanged.fulfill()
        }
        model.completePassForTesting()
        wait(for: [postsChanged, footerChanged], timeout: 1)
    }

    /// Photos still in iCloud do not hold the reader back, and the feed they
    /// get stays a draft: the lock is open and holds nothing they have not
    /// read, so the pass that brings those photos home can rebuild the rest.
    @MainActor
    func testPhotosStillInICloudLeaveTheFeedADraft() {
        let model = modelAtTheEndOfAPass(posts: 30, deferred: 5)
        model.completePassForTesting()
        XCTAssertEqual(model.phase, .ready)
        XCTAssertEqual(model.posts.count, 30)
        XCTAssertEqual(model.streamingRevealState?.isOpen, true)
        XCTAssertEqual(model.streamingRevealState?.seenDepth, 0)
    }
}
#endif
