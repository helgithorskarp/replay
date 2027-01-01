#if DEBUG
import Observation
import ReplayCore
import XCTest
@testable import Replay

/// The step from the loading screen into the feed.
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
        XCTAssertTrue(model.isArriving, "the earth stays until it has landed on post one")
        XCTAssertTrue(model.isWaiting)
        XCTAssertEqual(model.posts.map(\.id), (0..<24).map { "post-\($0)" })
        XCTAssertFalse(model.firstPassComplete)
        XCTAssertEqual(
            model.streamingRevealState?.revealedPostIDs,
            (0..<DeviceFeedDefaults.openingPosts).map { "post-\($0)" },
            "the posts it opens with are promised"
        )
    }

    /// Everything has been looked at, and the last rebuild reads the whole feed.
    @MainActor
    func testTheFeedGrowsWhileTheRestOfItIsRead() {
        let model = modelAtTheEndOfAPass(posts: 30, unread: [24, 27])
        model.phase = .indexing
        model.openFeed()
        XCTAssertEqual(model.posts.count, 24)
        model.visionPassAttemptedAll = true
        model.persisted.signals["asset-24"]?.textReadLongestSide = 1_024
        model.persisted.signals["asset-24"]?.framing = PhotoFraming()
        model.showWhatWasJustRead()
        XCTAssertEqual(model.posts.count, 27)
    }

    /// And the views hear of it, or somebody who stands at its end goes on standing there.
    @MainActor
    func testTheViewsHearOfWhatWasJustRead() {
        let model = modelAtTheEndOfAPass(posts: 30, unread: [24, 27])
        model.phase = .indexing
        model.openFeed()
        model.visionPassAttemptedAll = true
        let isTold = expectation(description: "told")
        withObservationTracking { _ = model.posts } onChange: { isTold.fulfill() }
        model.persisted.signals["asset-24"]?.textReadLongestSide = 1_024
        model.persisted.signals["asset-24"]?.framing = PhotoFraming()
        model.showWhatWasJustRead()
        wait(for: [isTold], timeout: 1)
    }

    /// The earth opens on the first page once that is on the screen at full
    /// quality, and not before.
    @MainActor
    func testTheFirstPageIsWaitedFor() {
        let model = modelAtTheEndOfAPass(posts: 30)
        model.phase = .indexing
        model.openFeed()
        model.photographWasDrawn("asset-7")
        XCTAssertFalse(model.isFirstPageDrawn, "another post's photograph is no reason to go")
        model.photographWasDrawn("asset-0")
        XCTAssertTrue(model.isFirstPageDrawn)
        XCTAssertTrue(model.isArriving, "it is drawn behind the earth, and nobody sees it yet")
        model.land()
        XCTAssertFalse(model.isWaiting)
    }

    /// Whatever happens to the flight, nobody is locked out.
    @MainActor
    func testTheWaitEndsWithoutALandingInTheEnd() async throws {
        let model = modelAtTheEndOfAPass(posts: 30)
        model.isSceneActive = true
        model.phase = .indexing
        model.openFeed()
        try await Task.sleep(for: .seconds(AppModel.longestArrival + 1.5))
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

    /// Photos still in iCloud do not hold the reader back, and do not leave
    /// the feed a draft either: their posts slip in when they come.
    @MainActor
    func testPhotosStillInICloudLeaveTheFeedFinished() {
        let model = modelAtTheEndOfAPass(posts: 30, deferred: 5)
        model.completePassForTesting()
        XCTAssertEqual(model.phase, .ready)
        XCTAssertEqual(model.posts.count, 30)
        XCTAssertFalse(model.feedIsProvisional)
        XCTAssertNil(model.streamingRevealState)
    }

    /// The last wait ended on "Finishing your feed". The next one, after a
    /// Start over, may not begin there.
    @MainActor
    func testANewWaitKeepsNothingOfTheLastOne() {
        let model = modelAtTheEndOfAPass(posts: 30)
        model.phase = .indexing
        model.waitIsFinishing = true
        model.updateWaitLine()
        model.noteOnTheGlobe("asset-3")
        model.openFeed()
        XCTAssertEqual(model.waitLine, .finishing)

        model.phase = .needsPermission
        model.phase = .indexing
        XCTAssertEqual(model.waitLine, .reading)
        XCTAssertTrue(model.photographsOnTheGlobe.isEmpty)
        XCTAssertNil(model.indexingProgress)
    }

    /// "Finishing your feed" means a moment. It is not said with a whole opening
    /// still to be read, and once said it is not taken back.
    @MainActor
    func testFinishingIsSaidWhenItIsAMomentAway() {
        let model = modelAtTheEndOfAPass(posts: 30)
        model.phase = .indexing
        let opening = model.persisted.feedState.queue.prefix(12)
            .flatMap(\.orderedAssetIDs)
        model.openingPhotographs = opening
        model.unmeasurableAssetIDs = Set(opening)
        for id in opening { model.persisted.signals[id]?.textReadLongestSide = nil }
        model.waitIsFinishing = true
        model.updateWaitLine()
        XCTAssertEqual(model.waitLine, .reading)
        for id in opening.dropLast(3) {
            model.persisted.signals[id]?.textReadLongestSide = 1_024
        }
        model.updateWaitLine()
        XCTAssertEqual(model.waitLine, .finishing)
        // One of them was somebody's papers, and a few more are looked at.
        model.waitIsFinishing = false
        model.updateWaitLine()
        XCTAssertEqual(model.waitLine, .finishing)
    }

    /// Once the feed is in order, any story could be one it opens with.
    @MainActor
    func testTheGlobeTellsNothingMoreOnceTheFeedIsReady() {
        let model = modelAtTheEndOfAPass(posts: 30)
        model.phase = .indexing
        model.waitStories = model.persisted.feedState.queue
        XCTAssertFalse(model.formingPosts.isEmpty)
        model.openFeed()
        XCTAssertTrue(model.isArriving)
        XCTAssertTrue(model.formingPosts.isEmpty)
    }

    /// Coming back, the app passes through inactive a second time. That is
    /// still one absence, and the wait screen says it carries on.
    @MainActor
    func testComingBackToAWaitSaysThatItCarriesOn() {
        let model = modelAtTheEndOfAPass(posts: 30)
        model.phase = .indexing
        model.indexingProgress = 0.4
        model.setSceneActive(false)
        model.leftAt = .now - .seconds(60)
        model.setSceneActive(false)
        model.setSceneActive(true)
        XCTAssertEqual(model.waitLine, .resuming)
        XCTAssertNil(model.leftAt)
    }

    @MainActor
    func testAGlanceElsewhereIsNotAnInterruption() {
        let model = modelAtTheEndOfAPass(posts: 30)
        model.phase = .indexing
        model.indexingProgress = 0.4
        model.setSceneActive(false)
        model.setSceneActive(true)
        XCTAssertEqual(model.waitLine, .reading)
    }

    /// The pass sleeps with the app. Taken for a hung one, it was thrown away
    /// and begun again every time somebody came back to a wait.
    @MainActor
    func testTimeAwayDoesNotMakeAPassLookHung() throws {
        let model = modelAtTheEndOfAPass(posts: 30)
        model.lastPassHeartbeat = .now - .seconds(300)
        model.setSceneActive(false)
        model.leftAt = .now - .seconds(299)
        model.setSceneActive(true)
        let heartbeat = try XCTUnwrap(model.lastPassHeartbeat)
        XCTAssertLessThan(ContinuousClock.now - heartbeat, .seconds(10))
    }

    /// A pass that worked on in the background gets no credit into the future,
    /// or nobody would notice it hang for as long as the app had been away.
    @MainActor
    func testAPassThatWorkedMeanwhileIsNotTakenToBeAheadOfTheClock() throws {
        let model = modelAtTheEndOfAPass(posts: 30)
        model.setSceneActive(false)
        model.leftAt = .now - .seconds(3_600)
        model.lastPassHeartbeat = .now
        model.setSceneActive(true)
        XCTAssertLessThanOrEqual(try XCTUnwrap(model.lastPassHeartbeat), .now)
    }

    /// "Swipe up" is for somebody who has never turned a page, and the feed
    /// putting a post on screen by itself is not turning one.
    @MainActor
    func testOnlyATurnedPageEndsTheHint() {
        let key = FeedLesson.hasTurnedAPageKey
        let before = UserDefaults.standard.bool(forKey: key)
        defer { UserDefaults.standard.set(before, forKey: key) }
        UserDefaults.standard.set(false, forKey: key)
        let model = modelAtTheEndOfAPass(posts: 30)
        model.openFeed()
        model.didShowPost(id: "post-0", activation: .automatic)
        XCTAssertFalse(UserDefaults.standard.bool(forKey: key))
        model.didShowPost(id: "post-1", previousID: "post-0", activation: .readerTurn)
        XCTAssertTrue(UserDefaults.standard.bool(forKey: key))
    }
}
#endif
