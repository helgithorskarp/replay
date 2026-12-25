#if DEBUG
import Observation
import ReplayCore
import XCTest
@testable import Replay

/// THE STEP FROM THE LOADING SCREEN INTO THE FEED.
///
/// Nothing is published while the first chapter is being made, and nothing
/// ever is that has not been read. The depth arithmetic is Core's and is
/// tested there; what is tested here is that `AppModel` has opened the feed by
/// the time `openFeed` or `completePass` returns, and that the views are told.
/// Both are synchronous, so these tests are too: a wait put into either step
/// would stop them compiling.
final class ZeroLagRevealTests: XCTestCase {

    @MainActor
    private func modelAtTheEndOfAPass(
        posts: Int, deferred: Int = 0, unread: Set<Int> = []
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
        for index in 0..<posts {
            state.signals["asset-\(index)"] = VisionSignals(
                assetID: "asset-\(index)", aestheticScore: 0.5,
                textReadLongestSide: unread.contains(index) ? nil : 1_024
            )
        }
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
    }

    @MainActor
    func testTheFirstChapterOpensWithWhatHasBeenRead() {
        let model = modelAtTheEndOfAPass(posts: 30, unread: [24])
        model.phase = .indexing
        model.openFeed()
        XCTAssertEqual(model.phase, .ready)
        XCTAssertTrue(model.isArriving, "the wait screen stays until post one is drawn")
        XCTAssertTrue(model.isWaiting)
        XCTAssertEqual(model.posts.map(\.id), (0..<24).map { "post-\($0)" })
        XCTAssertFalse(model.firstPassComplete)
        XCTAssertEqual(
            model.streamingRevealState?.revealedPostIDs,
            (0..<20).map { "post-\($0)" },
            "the posts it opens with are promised"
        )
    }

    /// The dissolve starts once the first page is on the screen at full
    /// quality, and not before.
    @MainActor
    func testTheWaitEndsWhenTheFirstPhotographIsDrawn() async throws {
        let model = modelAtTheEndOfAPass(posts: 30)
        model.phase = .indexing
        model.openFeed()
        model.photographWasDrawn("asset-7")
        try await Task.sleep(for: .milliseconds(700))
        XCTAssertTrue(model.isArriving, "another post's photograph is no reason to go")
        model.photographWasDrawn("asset-0")
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertFalse(model.isWaiting)
    }

    /// A photograph that will not load does not lock anybody out.
    @MainActor
    func testTheWaitEndsWithoutThePhotographInTheEnd() async throws {
        let model = modelAtTheEndOfAPass(posts: 30)
        model.phase = .indexing
        model.openFeed()
        try await Task.sleep(for: .seconds(3))
        XCTAssertFalse(model.isWaiting)
    }

    @MainActor
    func testWithoutASinglePostThereIsNoArrival() {
        let model = modelAtTheEndOfAPass(posts: 0)
        model.phase = .indexing
        model.completePassForTesting()
        XCTAssertEqual(model.phase, .emptyLibrary)
        XCTAssertFalse(model.isArriving)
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
