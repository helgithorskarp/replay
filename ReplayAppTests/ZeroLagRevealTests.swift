#if DEBUG
import ReplayCore
import XCTest
@testable import Replay

/// THE DESCRIBE QUEUE'S WIRING. The scheduling arithmetic lives in Core
/// (`DescribeScheduler`, `DescribeQueueEngine`, tested there against scripted
/// phones); what is tested HERE is what the App feeds it — which state the
/// one worker reads, what the plan sees at each phase of a pass, and the two
/// laws that survived every redesign: nothing rewrites under a thumb, and the
/// blind freeze is released exactly once at the first completion.
final class ZeroLagRevealTests: XCTestCase {

    @MainActor
    private func feedModel(
        completedPass: Bool,
        revealOpen: Bool,
        posts: Int,
        written: Set<Int> = []
    ) -> AppModel {
        let model = AppModel(photoLibrary: PhotoLibraryAdapter())
        var state = PersistedReplayState()
        if completedPass { state.checkpoint.lastCompletedAt = .now }
        if revealOpen {
            var reveal = StreamingRevealState()
            reveal.isOpen = true
            state.feedState.streamingReveal = reveal
        }
        // The published depth is capped against scored assets, so a feed that
        // is supposed to be readable needs an index behind it.
        state.checkpoint.scoredAssetIDs = Set((0..<20_000).map { "scored-\($0)" })
        state.feedState.queue = (0..<posts).map { index in
            PostSpec(
                id: "post-\(index)",
                archetype: .heroShot,
                orderedAssetIDs: ["asset-\(index)"],
                cropRects: [:],
                headline: "a blind headline",
                subhead: "written without looking",
                trackID: "track",
                seed: UInt64(index),
                provenance: PostProvenance(
                    lens: .hero,
                    clusterID: "cluster-\(index)",
                    candidateID: "candidate-\(index)"
                ),
                cohesionScore: 1,
                captionStamp: CaptionStamp(
                    source: written.contains(index) ? .model : .template,
                    sawDescription: written.contains(index)
                )
            )
        }
        model.replacePersistedStateForTesting(state)
        return model
    }

    // MARK: - what the plan sees

    /// MID-SCAN, WORDS ARE NOT WORK. The queue is rebuilt by every rerun, so
    /// words written to it are words lost; the plan must offer only bank
    /// work (sentences), and with no scored signals to bank into, nothing at
    /// all — never a caption sprint against a forming queue.
    @MainActor
    func testMidScanPlansNoWordTargets() {
        let model = feedModel(completedPass: false, revealOpen: false, posts: 30)
        let targets = model.describeTargetsForTesting(limit: 50)
        XCTAssertTrue(
            targets.allSatisfy { $0.kind == .sentence },
            "a mid-scan plan may only bank sentences; words do not survive reruns"
        )
    }

    /// POST-REVEAL, THE FEED'S UNWRITTEN WORDS ARE THE WORK, in feed order —
    /// the opening first, because the feed is read from the top.
    @MainActor
    func testOpenRevealPlansWordsInFeedOrder() {
        let model = feedModel(
            completedPass: true, revealOpen: true, posts: 30, written: [0, 2]
        )
        let targets = model.describeTargetsForTesting(limit: 5)
        XCTAssertEqual(targets.map(\.kind), Array(repeating: .words, count: 5))
        XCTAssertEqual(
            targets.map(\.postID),
            ["post-1", "post-3", "post-4", "post-5", "post-6"],
            "finished posts are skipped; the rest are walked from the top"
        )
    }

    /// NOTHING REWRITES UNDER A THUMB. A reached post never gets a word
    /// target, however unwritten its words are.
    @MainActor
    func testReachedPostsAreNeverPlanned() {
        let model = feedModel(completedPass: true, revealOpen: true, posts: 10)
        model.markPostReached("post-0")
        model.markPostReached("post-1")
        let targets = model.describeTargetsForTesting(limit: 3)
        XCTAssertFalse(targets.contains { $0.postID == "post-0" })
        XCTAssertFalse(targets.contains { $0.postID == "post-1" })
        XCTAssertEqual(targets.first?.postID, "post-2")
    }

    // MARK: - the page-turn pre-check

    /// The kick's guard is O(margin) and honest: near unwritten words it
    /// says yes, over a fully written stretch it says no — a swipe must cost
    /// nothing.
    @MainActor
    func testReaderNearUnwrittenPreCheck() {
        let unwritten = feedModel(
            completedPass: true, revealOpen: true, posts: 40
        )
        XCTAssertTrue(unwritten.readerIsNearUnwrittenPostsForTesting(at: 0))
        let written = feedModel(
            completedPass: true, revealOpen: true, posts: 40,
            written: Set(0..<40)
        )
        XCTAssertFalse(written.readerIsNearUnwrittenPostsForTesting(at: 0))
        // The tail: nothing ahead means nothing to wake for.
        XCTAssertFalse(unwritten.readerIsNearUnwrittenPostsForTesting(at: 39))
    }

    // MARK: - the blind freeze

    /// THE FREEZE IS RELEASED ONCE, at the first completion, for every post
    /// but the one under his thumb — a blind template is not a caption he
    /// read.
    @MainActor
    func testBlindFreezeReleasesAllButTheThumb() {
        let model = feedModel(completedPass: false, revealOpen: true, posts: 10)
        model.markPostReached("post-0")
        model.markPostReached("post-1")
        model.markPostReached("post-2")
        XCTAssertEqual(model.describeQueueForTesting.frozen.count, 3)
        model.releaseBlindCaptionFreezeForTesting()
        XCTAssertEqual(
            model.describeQueueForTesting.frozen, ["post-2"],
            "only the post under the thumb stays frozen"
        )
    }

    @MainActor
    func testBlindFreezeReleaseWithNoReaderClearsEverything() {
        let model = feedModel(completedPass: false, revealOpen: true, posts: 4)
        model.releaseBlindCaptionFreezeForTesting()
        XCTAssertTrue(model.describeQueueForTesting.frozen.isEmpty)
    }

    // MARK: - the queue's reach

    /// One drain can reach the WHOLE published feed — the retired sweep's
    /// walk, kept as the backlog class rather than a second walker.
    @MainActor
    func testQueueReachIsTheWholeFeed() {
        let model = feedModel(completedPass: true, revealOpen: true, posts: 40)
        XCTAssertEqual(model.captionSweepReachForTesting, 40)
    }

    /// The storefront counter still counts MODEL words only — a template
    /// that saw a description is finished, but it is not written words.
    @MainActor
    func testStorefrontCountsModelWordsOnly() {
        let model = feedModel(
            completedPass: true, revealOpen: true, posts: 24,
            written: Set(0..<12)
        )
        XCTAssertEqual(model.storefrontWrittenCountForTesting, 12)
        for post in model.posts.prefix(12) {
            XCTAssertTrue(model.captionIsModelWrittenForTesting(post))
        }
    }

    /// The worker starts disarmed and unspent, holding no hardware.
    @MainActor
    func testQueueStartsIdle() {
        let model = feedModel(completedPass: true, revealOpen: true, posts: 4)
        let state = model.describeQueueForTesting
        XCTAssertFalse(state.workPending)
        XCTAssertFalse(state.workerIsArmed)
        XCTAssertFalse(state.holdsHardware)
    }
}
#endif
