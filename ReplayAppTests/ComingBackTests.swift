#if DEBUG
import Photos
import ReplayCore
import SwiftUI
import XCTest
@testable import Replay

/// Opening the app when there is already a feed, and what may and may not
/// happen to it from then on.
final class ComingBackTests: XCTestCase {
    private let hour: TimeInterval = 3_600

    @MainActor
    private func finishedModel(
        posts: Int = 6, photosEach: Int = 4, addedYesterday: Set<Int> = []
    ) -> AppModel {
        let model = AppModel(photoLibrary: PhotoLibraryAdapter())
        var state = PersistedReplayState()
        for index in 0..<posts {
            let ids = (0..<photosEach).map { "asset-\(index)-\($0)" }
            state.assets += ids.map {
                AssetRecord(
                    stableID: $0,
                    creationDate: .now.addingTimeInterval(
                        (addedYesterday.contains(index) ? -1 : -500 - Double(index))
                            * 24 * hour
                    ),
                    mediaType: .photo, pixelWidth: 3_000, pixelHeight: 4_000
                )
            }
            state.feedState.queue.append(PostSpec(
                id: "post-\(index)",
                archetype: .montage,
                orderedAssetIDs: ids,
                cropRects: [:],
                headline: "Kitchen",
                subhead: "May 2, 2024",
                trackID: "track",
                seed: UInt64(index),
                provenance: PostProvenance(
                    lens: .outing,
                    clusterID: "cluster-\(index)",
                    candidateID: "candidate-\(index)"
                ),
                cohesionScore: 1
            ))
        }
        for asset in state.assets {
            state.signals[asset.stableID] = Self.read(asset.stableID)
        }
        state.feedState.rulesEpoch = PipelineRules.epoch
        state.checkpoint.lastCompletedAt = .now
        model.replacePersistedStateForTesting(state)
        addTeardownBlock { @MainActor in
            // These models are not the app's, and must not write its index.
            model.pendingSaveTask?.cancel()
            UserDefaults.standard.removeObject(forKey: AppModel.openingDefaultsKey)
        }
        return model
    }

    /// Looked at, and read: nothing is written on it.
    private static func read(_ id: String) -> VisionSignals {
        var signals = VisionSignals(
            assetID: id, aestheticScore: 0.5, featureVector: [1]
        )
        signals.textReadLongestSide = 1_024
        return signals
    }

    @MainActor
    private func ids(_ model: AppModel) -> [String] { model.posts.map(\.id) }

    // MARK: Opening

    /// The library can take seconds to answer after a restart, and cannot be
    /// interrupted. The feed does not wait for it.
    @MainActor
    func testASlowLibraryDoesNotHoldTheFeed() async {
        let began = ContinuousClock.now
        let late = await AppModel.answer(within: .milliseconds(50)) {
            await Task.detached {
                try? await Task.sleep(for: .seconds(5))
                return 1
            }.value
        }
        XCTAssertNil(late)
        XCTAssertLessThan(ContinuousClock.now - began, .seconds(3))
        let prompt = await AppModel.answer(within: .seconds(5)) { 2 }
        XCTAssertEqual(prompt, 2)
    }

    /// The rules changed while the first feed was still being made. Neither
    /// the old posts nor the promise made with them may hold up the new ones.
    @MainActor
    func testAnUnfinishedFeedOfOldRulesIsBegunAgain() {
        let model = finishedModel()
        var state = model.persisted
        state.checkpoint.lastCompletedAt = nil
        state.feedState.streamingReveal = StreamingRevealState()
        state.feedState.streamingReveal?.isOpen = true
        model.replacePersistedStateForTesting(state)
        model.forgetRetiredDraft()
        XCTAssertEqual(model.persisted.feedState.queue.count, 6, "same rules, same feed")

        state.feedState.rulesEpoch = PipelineRules.epoch - 1
        model.replacePersistedStateForTesting(state)
        model.forgetRetiredDraft()
        XCTAssertTrue(model.posts.isEmpty)
        XCTAssertTrue(model.isMakingFirstChapter)
        XCTAssertEqual(model.persisted.signals.count, 24, "nothing is looked at again")
    }

    /// What is still owed to a very large library outlives the app.
    func testAFeedArrangedInPartIsRemembered() throws {
        var checkpoint = IndexCheckpoint()
        checkpoint.arrangedInPartAssetIDs = ["new"]
        let read = try JSONDecoder().decode(
            IndexCheckpoint.self, from: JSONEncoder().encode(checkpoint)
        )
        XCTAssertEqual(read, checkpoint)
        let older = try JSONDecoder().decode(IndexCheckpoint.self, from: Data("{}".utf8))
        XCTAssertNil(older.arrangedInPartAssetIDs)
    }

    /// What an update knows better about a picture reaches a finished feed without a new
    /// photograph, and only once.
    @MainActor
    func testAFinishedFeedIsGoneOverOnceAfterAnUpdate() throws {
        let model = finishedModel()
        XCTAssertTrue(model.owesTheWalls, "a feed from before there was a count")
        model.completePassForTesting()
        XCTAssertFalse(model.owesTheWalls)
        let read = try JSONDecoder().decode(
            IndexCheckpoint.self, from: JSONEncoder().encode(model.persisted.checkpoint)
        )
        XCTAssertEqual(read.walls, PipelineRules.walls)
    }

    // MARK: The order of a visit

    @MainActor
    func testWithinSixHoursNothingMoves() {
        let model = finishedModel()
        model.didShowPost(id: "post-0")
        model.beginVisitIfDue(lastVisitAt: .now.addingTimeInterval(-5 * hour))
        XCTAssertEqual(ids(model), (0..<6).map { "post-\($0)" })
        XCTAssertEqual(model.visitNumber, 0)
    }

    @MainActor
    func testANewVisitBeginsWithWhatIsNewThenUnread() {
        let model = finishedModel(addedYesterday: [4])
        model.didShowPost(id: "post-0")
        model.didShowPost(id: "post-1", previousID: "post-0")
        model.beginVisitIfDue(lastVisitAt: .now.addingTimeInterval(-72 * hour))
        XCTAssertEqual(
            ids(model),
            ["post-0", "post-1", "post-4", "post-2", "post-3", "post-5"]
        )
        XCTAssertEqual(model.visitNumber, 1)
        XCTAssertEqual(model.launchOpening(in: ids(model)), .top)
        XCTAssertEqual(model.openingPostID, "post-4", "and what they read is above it")
    }

    /// Yesterday's posts stand above the one of today. The top of the feed is where the visit
    /// opened, also when that post is hidden.
    @MainActor
    func testTheTopOfAVisitIsWhereItOpened() {
        let model = finishedModel(posts: 8)
        for index in 0..<3 { model.didShowPost(id: "post-\(index)") }
        model.beginVisitIfDue(lastVisitAt: .now.addingTimeInterval(-24 * hour))
        XCTAssertEqual(ids(model), (0..<8).map { "post-\($0)" })
        let place = { UserDefaults.standard.string(forKey: AppModel.resumePostIDDefaultsKey) }
        XCTAssertEqual(place(), "post-3")
        XCTAssertEqual(model.postsAboveTheOpening, 3)
        model.requestBackToTop()
        XCTAssertEqual(model.requestedVisiblePostID, "post-3")
        XCTAssertEqual(ids(model).filter(model.isFarFromTheOpening), ["post-0", "post-6", "post-7"])
        model.hide(post: model.posts[3])
        XCTAssertEqual(model.openingPostID, "post-4")
        // Nobody has read anything since. The day after there is nothing new to put above.
        model.beginVisitIfDue(lastVisitAt: .now.addingTimeInterval(-24 * hour))
        XCTAssertEqual(model.openingPostID, "post-4")
    }

    /// The post a visit would open on waits for its words to be read, and so does the one that
    /// is about this day in an earlier year. The next one they have not read opens it.
    @MainActor
    func testAVisitNeverOpensOnYesterdayBecauseAPostIsStillRead() {
        for isAnniversary in [false, true] {
            let model = finishedModel(posts: 8), waiting = isAnniversary ? 7 : 3
            if isAnniversary {
                let then = Calendar.current.date(byAdding: .year, value: -1, to: .now)!
                for at in model.persisted.assets.indices
                where model.persisted.assets[at].stableID.hasPrefix("asset-7-") {
                    model.persisted.assets[at].creationDate = then
                }
                model.rebuildAssetIndex()
            }
            for index in 0..<3 { model.didShowPost(id: "post-\(index)") }
            model.persisted.signals["asset-\(waiting)-0"]?.textReadLongestSide = nil
            model.clearedAssetIDs = []
            model.beginVisitIfDue(lastVisitAt: .now.addingTimeInterval(-24 * hour))
            XCTAssertFalse(ids(model).contains("post-\(waiting)"))
            let first = isAnniversary ? "post-3" : "post-4"
            XCTAssertEqual(model.openingPostID, first)
            XCTAssertEqual(model.postsAboveTheOpening, 3)
            XCTAssertEqual(
                UserDefaults.standard.string(forKey: AppModel.resumePostIDDefaultsKey), first
            )
        }
    }

    /// What was right above the opening leaves, hidden or with its photographs.
    @MainActor
    func testTheTopStaysWhereTheVisitOpenedWhenAPostAboveItLeaves() {
        for isHidden in [true, false] {
            let model = finishedModel(posts: 8)
            for index in 0..<3 { model.didShowPost(id: "post-\(index)") }
            model.beginVisitIfDue(lastVisitAt: .now.addingTimeInterval(-24 * hour))
            XCTAssertEqual(model.openingPostID, "post-3")
            if isHidden { model.hide(post: model.posts[2]) } else {
                model.persisted.assets.removeAll { $0.stableID.hasPrefix("asset-2-") }
                model.rebuildAssetIndex()
                model.trimDeletedPhotographs()
            }
            model.refillTask?.cancel()
            XCTAssertEqual(ids(model), [0, 1, 3, 4, 5, 6, 7].map { "post-\($0)" })
            XCTAssertEqual(model.openingPostID, "post-3", isHidden ? "hidden" : "deleted")
            XCTAssertEqual(model.postsAboveTheOpening, 2)
        }
    }

    /// iOS has ended the app over night, and the library is not looked through yet. The start
    /// is a visit like any other: its top is where it opens, and every post is on its first page.
    @MainActor
    func testAColdStartIntoAGrowingFeedIsAVisitToo() async throws {
        // See `testTheFirstPageOfTheMorningIsTheOneOfTheVisit`.
        try PretendPhone().writeLibrary()
        defer { PretendPhone.removeLibraryFile() }
        let store = UserDefaults.standard
        let keys = [
            AppModel.resumePostIDDefaultsKey, AppModel.lastActiveAtDefaultsKey,
            AppModel.resumePageDefaultsKey,
        ]
        let before = keys.map(store.object)
        defer { for (key, value) in zip(keys, before) { store.set(value, forKey: key) } }
        // They have read half of it, or all there is so far.
        for (last, opening) in [(5, "post-6"), (11, "post-11")] {
            let model = finishedModel(posts: 12)
            var reveal = StreamingRevealState()
            reveal.isOpen = true
            model.persisted.feedState.streamingReveal = reveal
            model.persisted.checkpoint.lastCompletedAt = nil
            for index in 0..<2 { model.didShowPost(id: "post-\(index)") }
            model.beginVisitIfDue(lastVisitAt: .now.addingTimeInterval(-24 * hour))
            XCTAssertEqual(model.openingPostID, "post-2")
            for index in 2...last { model.didShowPost(id: "post-\(index)") }
            model.recordCarouselPage(2, for: "post-\(last)")
            store.set("post-\(last)", forKey: AppModel.resumePostIDDefaultsKey)
            model.lastActiveAt = .now.addingTimeInterval(-24 * hour)

            let next = finishedModel(posts: 12)
            XCTAssertEqual(next.carouselPage(for: "post-\(last)"), 2)
            next.replacePersistedStateForTesting(model.persisted)
            await next.openLibrary()
            next.passGeneration &+= 1
            next.indexTask?.cancel()
            XCTAssertEqual(next.launchResumePostID, opening)
            XCTAssertEqual(next.openingPostID, opening)
            XCTAssertEqual(next.carouselPage(for: "post-\(last)"), 0)
        }
    }

    /// Nobody gives a feed that is still being made another order, and the first post they have
    /// not read is of a funeral. The visit begins with the next one.
    @MainActor
    func testAVisitToAGrowingFeedOpensOnNoHardDayEither() {
        let model = finishedModel()
        for index in 0..<4 {
            model.persisted.signals["asset-2-\(index)"]?.sceneLabels = [
                SceneLabel("grave", confidence: 0.5)
            ]
        }
        var reveal = StreamingRevealState()
        (reveal.isOpen, reveal.seenDepth) = (true, 2)
        model.persisted.feedState.streamingReveal = reveal
        for index in 0..<2 { model.didShowPost(id: "post-\(index)") }
        model.persisted.checkpoint.lastCompletedAt = nil
        XCTAssertTrue(model.feedIsProvisional)
        model.beginVisitIfDue(lastVisitAt: .now.addingTimeInterval(-24 * hour))
        XCTAssertEqual(ids(model), (0..<6).map { "post-\($0)" }, "in the order it had")
        XCTAssertEqual(model.openingPostID, "post-3")
        XCTAssertEqual(
            UserDefaults.standard.string(forKey: AppModel.resumePostIDDefaultsKey), "post-3"
        )
    }

    /// The photographs of yesterday are of a funeral. They keep their place, and the
    /// app opens on something else.
    @MainActor
    func testAVisitNeverOpensOnAHardDay() {
        let model = finishedModel(addedYesterday: [4])
        for index in 0..<4 {
            model.persisted.signals["asset-4-\(index)"]?.sceneLabels = [
                SceneLabel("grave", confidence: 0.5)
            ]
        }
        model.beginVisitIfDue(lastVisitAt: .now.addingTimeInterval(-72 * hour))
        XCTAssertEqual(
            ids(model), ["post-0", "post-4", "post-1", "post-2", "post-3", "post-5"]
        )
    }

    /// The rules have changed and the feed is made anew. What was read of it goes to the
    /// end, and that alone would bring the funeral to the front.
    @MainActor
    func testAFeedMadeAnewKeepsAHardDayBehindItsFirstHalf() async throws {
        let model = finishedModel(posts: 16, photosEach: 1)
        model.musicLibrary = try MusicLibrary.load()
        for index in 0..<16 {
            let id = "asset-\(index)-0"
            model.persisted.assets[index].creationDate
                = .now.addingTimeInterval(-(500 + 40 * Double(index)) * 24 * hour)
            model.persisted.assets[index].hasCameraMetadata = true
            model.persisted.signals[id]?.featureVector = (0..<64).map { $0 == index ? 1 : 0 }
            model.persisted.signals[id]?.framing = PhotoFraming()
            model.persisted.signals[id]?.aestheticScore = 0.8
            model.persisted.signals[id]?.sceneLabels = [
                SceneLabel("mountain", confidence: 0.9),
                SceneLabel(index == 5 ? "grave" : "sky", confidence: 0.8),
            ]
            model.persisted.checkpoint.scoredAssetIDs.insert(id)
        }
        model.rebuildAssetIndex()
        func madeAnew() async -> [PostSpec] {
            model.persisted.feedState.rulesEpoch = PipelineRules.epoch - 1
            await model.catchUp(
                reason: .libraryChange, passGen: model.passGeneration, isOwed: false
            )
            return model.persisted.feedState.queue
        }
        func place(in feed: [PostSpec]) throws -> Int {
            try XCTUnwrap(feed.firstIndex { $0.orderedAssetIDs == ["asset-5-0"] })
        }
        let first = await madeAnew()
        XCTAssertGreaterThanOrEqual(first.count, 12)
        XCTAssertGreaterThanOrEqual(try place(in: first) * 2, first.count)

        let read = first.prefix(first.count / 2)
        model.persisted.feedState = TellingHistory.markSeen(
            postIDs: Set(read.map(\.id)), at: .now, in: model.persisted.feedState
        )
        let second = await madeAnew()
        XCTAssertEqual(second.count, first.count)
        XCTAssertGreaterThanOrEqual(try place(in: second) * 2, second.count)
        // It still opens on something they have not read.
        XCTAssertFalse(read.contains { $0.orderedAssetIDs == second[0].orderedAssetIDs })

        // Whoever has read nearly all of it gets the new one from its beginning.
        model.persisted.feedState = TellingHistory.markSeen(
            postIDs: Set(second.dropLast().map(\.id)), at: .now, in: model.persisted.feedState
        )
        let third = await madeAnew()
        XCTAssertEqual(third.map(\.orderedAssetIDs), first.map(\.orderedAssetIDs))

        // The version before called this post something else. The song they chose for it
        // is still the one it plays.
        var post = third[2]
        post.id = "as it was called before"
        model.persisted.feedState.queue[2] = post
        let given = model.song(for: post)?.id
        model.playAnotherSong(for: post)
        let chosen = model.song(for: post)?.id
        XCTAssertNotEqual(chosen, given)
        let fourth = await madeAnew()
        let same = try XCTUnwrap(fourth.first { $0.orderedAssetIDs == post.orderedAssetIDs })
        XCTAssertNotEqual(same.id, post.id)
        XCTAssertEqual(model.song(for: same)?.id, chosen)
    }

    /// Jumping to a page does not read the ones above it.
    @MainActor
    func testOnlyThePageOnScreenIsRead() {
        let model = finishedModel()
        model.didShowPost(id: "post-3")
        model.beginVisitIfDue(lastVisitAt: .now.addingTimeInterval(-7 * hour))
        // Of all six only that one stands above the page the visit opens on.
        XCTAssertEqual(ids(model).first, "post-3")
        XCTAssertEqual(ids(model)[1], "post-0")
        XCTAssertEqual(model.openingPostID, "post-0")
        XCTAssertEqual(ids(model).last, "post-5")
    }

    // MARK: A heart

    @MainActor
    func testAHeartMovesNothingAndRanksNothing() async {
        let model = finishedModel()
        let before = model.persisted.feedState
        let generation = model.queueGeneration
        // Every ranking writes down how long it took.
        model.rebuildSeconds = -1
        model.toggleLike(model.posts[2])
        try? await Task.sleep(for: .milliseconds(300))
        XCTAssertTrue(model.isLiked(model.posts[2]))
        XCTAssertEqual(model.rebuildSeconds, -1, "nothing was ranked")
        XCTAssertEqual(model.queueGeneration, generation)
        var after = model.persisted.feedState
        after.likedPostIDs = before.likedPostIDs
        after.readerChoices = before.readerChoices
        XCTAssertEqual(after, before)
    }

    /// One given in Photos, days later: its picture is asked for as if it were new. What the
    /// feed shows has nothing to ask for, and neither has a heart that was taken away.
    @MainActor
    func testAHeartGivenInPhotosBringsItsPicture() async {
        let model = finishedModel()
        model.persisted.checkpoint.lastCompletedAt = .now
        var list = model.persisted.assets
        list.append(AssetRecord(stableID: "left out", creationDate: .now.addingTimeInterval(-90_000)))
        await model.reconcile(with: list)
        XCTAssertNil(model.persisted.checkpoint.unrankedAssetIDs)
        for at in list.indices where ["left out", "asset-0-0"].contains(list[at].stableID) {
            list[at].isFavorite = true
        }
        await model.reconcile(with: list)
        XCTAssertEqual(model.persisted.checkpoint.unrankedAssetIDs, ["left out"])
        model.persisted.checkpoint.unrankedAssetIDs = nil
        list[list.count - 1].isFavorite = false
        await model.reconcile(with: list)
        XCTAssertNil(model.persisted.checkpoint.unrankedAssetIDs)
    }

    /// They saw it in an earlier feed, and it stands in no post now. With a heart it comes
    /// back like a new one, once. What they hid does not.
    @MainActor
    func testAHeartGivenInPhotosBringsBackWhatWasSeen() async {
        let model = finishedModel()
        model.didShowPost(id: "post-0")
        model.didShowPost(id: "post-1", previousID: "post-0")
        var back = model.persisted.feedState.queue.removeFirst()
        back.id = "back"
        back.seed = 99
        back.orderedAssetIDs = ["asset-0-0"]
        let left = model.persisted.feedState.queue
        model.feedLength = left.count
        model.persisted.feedState.hiddenAssetIDs = ["asset-0-1"]
        func arrived() -> [String] {
            let place = model.slippingIn(
                startingIDs: Set(left.map(\.id)), newAssetIDs: ["asset-0-0"]
            )
            return place(left + [back], left).map(\.id)
        }
        XCTAssertEqual(arrived(), left.map(\.id), "what was seen is no news by itself")

        var list = model.persisted.assets
        for at in list.indices where ["asset-0-0", "asset-0-1"].contains(list[at].stableID) {
            list[at].isFavorite = true
        }
        await model.reconcile(with: list)
        XCTAssertEqual(model.persisted.checkpoint.unrankedAssetIDs, ["asset-0-0"])
        XCTAssertEqual(
            arrived(), ["post-1", "post-2", "back", "post-3", "post-4", "post-5"]
        )
        // Whoever has not come to it by the next visit still finds it below the opening,
        // and what they read above it.
        model.persisted.feedState.queue = left + [back]
        model.beginVisitIfDue(lastVisitAt: .now.addingTimeInterval(-7 * hour))
        XCTAssertEqual(ids(model).first, "post-1")
        XCTAssertEqual(model.openingPostID, "post-2")
        XCTAssertEqual(ids(model).last, "back")
        // And then they have.
        model.didShowPost(id: "back")
        XCTAssertEqual(arrived(), left.map(\.id))
    }

    // MARK: Deleted photographs

    /// Photos offers to merge two files of one picture, and the one that goes may be the one they
    /// loved, or the one they never want to see. The post keeps its picture and its heart, nobody
    /// waits until the other file has been read, and what was put away stays away.
    @MainActor
    func testTwoFilesOfOnePictureAreMergedInPhotos() async throws {
        let model = finishedModel()
        let story = (0..<4).map { "asset-4-\($0)" }, merged = ["asset-0-1", "asset-5-0"] + story
        for (at, id) in merged.enumerated() {
            let twin = "twin of \(id)"
            var record = try XCTUnwrap(model.assetsByStableID[id])
            record.stableID = twin
            model.persisted.assets.append(record)
            var signals = Self.read(id)
            signals.featureVector = (0..<64).map { $0 == at ? 1 : 0 }
            model.persisted.signals[id] = signals
            signals.assetID = twin
            signals.textReadLongestSide = nil
            model.persisted.signals[twin] = signals
            model.persisted.ioFailureReasons[twin] = AppModel.deferredFetchReason
        }
        model.rebuildAssetIndex()
        model.toggleLike(model.posts[0])
        var never = try XCTUnwrap(model.persisted.feedState.queue.last)
        never.orderedAssetIDs = ["asset-5-0"]
        model.persisted.feedState.readerChoices.hide(
            HiddenChoice(post: never, hiddenAt: .now, isStory: false)
        )
        model.persisted.feedState.hiddenAssetIDs = ["asset-5-0"]
        model.persisted.feedState.queue.removeLast()
        // And a whole post of which each picture was there twice.
        let post = model.persisted.feedState.queue.removeLast()
        XCTAssertEqual(post.orderedAssetIDs, story)
        model.persisted.feedState.readerChoices.hide(
            HiddenChoice(post: post, hiddenAt: .now, isStory: true)
        )

        await model.reconcile(with: model.persisted.assets.filter { !merged.contains($0.stableID) })
        model.publishPersistedState()
        let its = ["asset-0-0", "twin of asset-0-1", "asset-0-2", "asset-0-3"]
        XCTAssertEqual(model.posts.first?.orderedAssetIDs, its)
        XCTAssertTrue(model.isLiked(model.posts[0]))
        XCTAssertEqual(model.lovedPosts.map(\.orderedAssetIDs), [its])
        XCTAssertFalse(model.needsWords("twin of asset-0-1"))
        XCTAssertNil(model.persisted.ioFailureReasons["twin of asset-0-1"])
        XCTAssertNil(model.persisted.signals["asset-0-1"])

        XCTAssertTrue(model.persisted.feedState.hiddenAssetIDs.contains("twin of asset-5-0"))
        // Settings lists it in the file that is there, and asked for again it is one picture.
        let files = story.map { "twin of \($0)" }
        XCTAssertEqual(Set(model.hiddenItems.map(\.assetIDs)), [["twin of asset-5-0"], files])
        model.showAgain(try XCTUnwrap(model.hiddenItems.first { !$0.isStory }))
        XCTAssertEqual(model.hiddenItems.map(\.assetIDs), [files])
        XCTAssertFalse(model.persisted.feedState.hiddenAssetIDs.contains("twin of asset-5-0"))
        XCTAssertEqual(model.posts.filter { $0.orderedAssetIDs == ["twin of asset-5-0"] }.count, 1)
        // The post that was hidden comes back whole.
        model.showAgain(try XCTUnwrap(model.hiddenItems.first))
        XCTAssertTrue(model.hiddenItems.isEmpty)
        XCTAssertEqual(model.posts.filter { $0.orderedAssetIDs == files }.count, 1)
    }

    @MainActor
    func testDeletedPhotographsLeaveAndThePageOnScreenWaits() async {
        let model = finishedModel()
        model.didShowPost(id: "post-1")
        var remaining = model.persisted.assets
        remaining.removeAll {
            // Post 0 loses one of four, posts 1 and 2 lose three.
            $0.stableID == "asset-0-2"
                || ($0.stableID.hasPrefix("asset-1") && $0.stableID != "asset-1-0")
                || ($0.stableID.hasPrefix("asset-2") && $0.stableID != "asset-2-0")
        }
        await model.reconcile(with: remaining)
        model.publishPersistedState()
        XCTAssertEqual(
            ids(model), ["post-0", "post-1", "post-3", "post-4", "post-5"]
        )
        XCTAssertEqual(
            model.posts[0].orderedAssetIDs, ["asset-0-0", "asset-0-1", "asset-0-3"]
        )
        XCTAssertEqual(model.posts[1].orderedAssetIDs.count, 4)

        model.didShowPost(id: "post-3", previousID: "post-1")
        XCTAssertEqual(ids(model), ["post-0", "post-3", "post-4", "post-5"])
    }

    /// The list is compared beside the main thread. What a file tells meanwhile, and
    /// what others told before, is still known when the new list is in.
    @MainActor
    func testWhatAFileToldOutlivesANewListOfTheLibrary() async {
        let model = finishedModel()
        let list = model.persisted.assets
        var before = ["asset-0-0": false]
        model.applyCameraMetadataUpdates(&before)
        let comparing = Task { await model.reconcile(with: list) }
        await Task.yield()
        var meanwhile = ["asset-1-0": true]
        model.applyCameraMetadataUpdates(&meanwhile)
        await comparing.value
        XCTAssertEqual(model.assetsByStableID["asset-0-0"]?.hasCameraMetadata, false)
        XCTAssertEqual(model.assetsByStableID["asset-1-0"]?.hasCameraMetadata, true)
        XCTAssertEqual(
            model.persisted.assets.first { $0.stableID == "asset-1-0" }?.hasCameraMetadata,
            true
        )
    }

    /// A film that names nobody says the same every time. It is opened once, and not again
    /// after every look at the library.
    @MainActor
    func testAFilmThatNamesNobodyIsAskedOnce() async {
        let model = finishedModel()
        for at in model.persisted.assets.indices {
            model.persisted.assets[at].mediaType = .video
            model.persisted.assets[at].hasCameraMetadata = nil
        }
        let films = Set(model.persisted.assets.map(\.stableID))
        model.persisted.checkpoint.scoredAssetIDs = films
        defer { FilmMaker.nameless.withLock { $0.subtract(films) } }
        var headers: [String: Bool] = [:]
        // Photos has not answered about them. The place it stops at is kept as long as there
        // is one to ask.
        for _ in 0..<2 {
            model.persisted.checkpoint.cameraHeaderCursor = 1
            await model.backfillCameraHeaders(into: &headers)
            XCTAssertTrue(headers.isEmpty)
            XCTAssertEqual(model.persisted.checkpoint.cameraHeaderCursor, 1)
        }
        // Now they were opened, and said nothing.
        FilmMaker.nameless.withLock { $0.formUnion(films) }
        await model.backfillCameraHeaders(into: &headers)
        XCTAssertEqual(model.persisted.checkpoint.cameraHeaderCursor, 0)
    }

    /// The clock a file names is kept as well, and gives way to the one of a place.
    @MainActor
    func testTheClockAFileNamedOutlivesANewListOfTheLibrary() async {
        let model = finishedModel()
        for at in model.persisted.assets.indices { model.persisted.assets[at].timeZoneIdentifier = nil }
        model.persisted.assets[1].timeZoneIdentifier = "Europe/London"
        let ids = model.persisted.assets.prefix(2).map(\.stableID)
        let list = model.persisted.assets
        model.rebuildAssetIndex()
        var headers = [ids[0]: true, ids[1]: true]
        model.stagedClocks = [ids[0]: 540, ids[1]: 540]
        model.applyCameraMetadataUpdates(&headers)
        XCTAssertTrue(model.stagedClocks.isEmpty)
        for _ in 0..<2 {
            XCTAssertEqual(model.assetsByStableID[ids[0]]?.headerClock, 540)
            XCTAssertNil(model.assetsByStableID[ids[1]]?.headerClock)
            XCTAssertEqual(model.assetsByStableID[ids[1]]?.timeZoneIdentifier, "Europe/London")
            await model.reconcile(with: list)
        }
    }

    /// Whoever has read everything that may be shown is waited for with every lane.
    @MainActor
    func testAReaderAtTheLastReadPostIsWaitingAndOneBeforeItIsNot() {
        let model = finishedModel()
        XCTAssertFalse(model.isAtTheLastReadPost, "every post is read")
        model.persisted.signals["asset-3-0"]?.textReadLongestSide = nil
        model.clearedAssetIDs = []
        XCTAssertEqual(model.clearedDepth, 3)
        var reveal = StreamingRevealState()
        reveal.seenDepth = 2
        model.persisted.feedState.streamingReveal = reveal
        XCTAssertFalse(model.isAtTheLastReadPost, "one more to turn to")
        model.persisted.feedState.streamingReveal?.seenDepth = 3
        XCTAssertTrue(model.isAtTheLastReadPost)
        // Every post there is has been read. While the feed is still made there will be more.
        let all = model.persisted.feedState.queue.count
        (reveal.isOpen, reveal.seenDepth) = (true, all)
        model.persisted.feedState.streamingReveal = reveal
        model.clearedAssetIDs = Set(model.persisted.feedState.queue.flatMap(\.orderedAssetIDs))
        XCTAssertFalse(model.isAtTheLastReadPost, "a finished feed ends here")
        XCTAssertFalse(model.isShortOfPosts)
        model.persisted.checkpoint.lastCompletedAt = nil
        XCTAssertTrue(model.isAtTheLastReadPost)
        XCTAssertTrue(model.isShortOfPosts)
    }

    /// The first pass goes on with the list it began with, which still has
    /// what was deleted meanwhile.
    @MainActor
    func testAPhotographDeletedDuringTheFirstPassLeavesAtOnce() async {
        let model = finishedModel()
        model.didShowPost(id: "post-1")
        model.takeOut(["asset-0-2", "asset-1-1", "asset-2-0", "asset-2-1", "asset-2-2"])
        XCTAssertEqual(
            ids(model), ["post-0", "post-1", "post-3", "post-4", "post-5"]
        )
        XCTAssertEqual(
            model.posts[0].orderedAssetIDs, ["asset-0-0", "asset-0-1", "asset-0-3"]
        )
        XCTAssertTrue(
            model.unavailableAssetIDs.isSuperset(of: ["asset-0-2", "asset-2-0"])
        )
        // The page on screen keeps what it shows until it is turned.
        model.enforceHardExclusions()
        XCTAssertEqual(model.posts[1].orderedAssetIDs.count, 4)
        model.didShowPost(id: "post-3", previousID: "post-1")
        XCTAssertEqual(
            model.posts[1].orderedAssetIDs, ["asset-1-0", "asset-1-2", "asset-1-3"]
        )

        // The next list is the truth again, also for one that was put back.
        await model.reconcile(with: model.persisted.assets)
        XCTAssertTrue(model.unavailableAssetIDs.isEmpty)
    }

    /// While the feed is still being made, a post that went with its photographs is no
    /// longer among the promised ones. The pages somebody turns to after it are held.
    @MainActor
    func testPagesReadAfterADeletedPostKeepTheirPlace() {
        let model = finishedModel(posts: 8)
        var state = model.persisted
        state.checkpoint.lastCompletedAt = nil
        var reveal = StreamingRevealState()
        reveal.isOpen = true
        reveal.revealedPostIDs = ["post-0", "post-1", "post-2"]
        state.feedState.streamingReveal = reveal
        model.replacePersistedStateForTesting(state)
        model.didShowPost(id: "post-2")
        model.takeOut(Set((0..<4).map { "asset-1-\($0)" }))
        XCTAssertEqual(ids(model).prefix(3), ["post-0", "post-2", "post-3"])

        for id in ["post-3", "post-4", "post-5"] {
            model.didShowPost(id: id)
            let promised = model.persisted.feedState.streamingReveal?.revealedPostIDs ?? []
            XCTAssertTrue(promised.contains(id), "\(id) is read and not held: \(promised)")
            XCTAssertEqual(promised, Array(ids(model).prefix(promised.count)))
        }
    }

    /// A photograph that would not load just now is not a photograph that is
    /// gone.
    @MainActor
    func testAFailedLoadDoesNotTakeAPostAway() {
        let model = finishedModel()
        model.localMediaBecameUnavailable(assetID: "asset-2-0")
        model.enforceHardExclusions()
        XCTAssertEqual(ids(model).count, 6)
    }

    /// Its vector was lost and it is asked again while it is in iCloud. What
    /// was seen in it the first time is still true.
    @MainActor
    func testAskingAgainInVainForgetsNothing() async {
        let model = finishedModel()
        model.persisted.checkpoint.scoredAssetIDs = []
        await model.keep(AppModel.ScoredAsset(
            sequence: 0, assetID: "asset-2-0", signals: nil, cropHint: nil,
            fullFeatureVector: [], plate: nil,
            failureReason: AppModel.deferredFetchReason, wasCancelled: false,
            hasCameraMake: nil, origin: nil, visionDuration: .zero
        ), cameraMetadataUpdates: [:])
        model.enforceHardExclusions()
        XCTAssertNotNil(model.persisted.signals["asset-2-0"])
        XCTAssertEqual(ids(model).count, 6)
    }

    /// An update that changes the rules finds a first feed half made. The old
    /// one's length is nothing the new one has to reach before it is shown.
    @MainActor
    func testAHalfMadeFeedBeginsAgainUnderNewRules() {
        let model = finishedModel()
        var state = model.persisted
        state.checkpoint.lastCompletedAt = nil
        var reveal = StreamingRevealState()
        reveal.isOpen = true
        state.feedState.streamingReveal = reveal
        model.replacePersistedStateForTesting(state)
        model.beginAgainUnderNewRules()
        XCTAssertEqual(ids(model).count, 6, "the rules are the same")

        state.feedState.rulesEpoch = PipelineRules.epoch - 1
        model.replacePersistedStateForTesting(state)
        model.beginAgainUnderNewRules()
        XCTAssertTrue(ids(model).isEmpty)
        XCTAssertTrue(model.isMakingFirstChapter)
        XCTAssertEqual(model.persisted.signals.count, 24)
    }

    /// No stories under the old rules is not an answer to the new ones, so
    /// nobody is told that there is nothing while the new feed is made.
    @MainActor
    func testAnEmptyFeedOfOldRulesIsMadeAgainBeforeItIsCalledEmpty() async {
        let model = finishedModel(posts: 0)
        var state = model.persisted
        state.assets = [AssetRecord(stableID: "a", creationDate: .now)]
        model.replacePersistedStateForTesting(state)
        await model.openLibrary()
        XCTAssertEqual(model.phase, .emptyLibrary)

        state.feedState.rulesEpoch = PipelineRules.epoch - 1
        model.replacePersistedStateForTesting(state)
        await model.openLibrary()
        XCTAssertEqual(model.phase, .indexing)
    }

    /// After an update most of the feed is still being read when it opens. A
    /// post nobody has read is not shown, and does not hide the next one.
    @MainActor
    func testAFinishedFeedShowsWhatHasBeenRead() {
        let model = finishedModel()
        XCTAssertTrue(model.feedIsWhole)
        var state = model.persisted
        state.signals["asset-1-2"]?.textReadLongestSide = nil
        model.replacePersistedStateForTesting(state)
        XCTAssertEqual(
            ids(model), ["post-0", "post-2", "post-3", "post-4", "post-5"]
        )
        XCTAssertFalse(model.feedIsWhole)
    }

    // MARK: Arrivals

    @MainActor
    func testNewPostsLandBehindTheNextUnreadPage() {
        let model = finishedModel()
        model.didShowPost(id: "post-0")
        model.didShowPost(id: "post-1", previousID: "post-0")
        let current = model.persisted.feedState.queue
        var new = current[0]
        new.id = "new"
        new.seed = 99
        new.orderedAssetIDs = ["n-0", "n-1"]
        let place = model.slippingIn(
            startingIDs: Set(current.map(\.id)), newAssetIDs: ["n-0"]
        )
        XCTAssertEqual(
            place(current + [new], current).map(\.id),
            ["post-0", "post-1", "post-2", "new", "post-3", "post-4", "post-5"]
        )
        model.didReachFeedTail()
        XCTAssertEqual(place(current + [new], current).last?.id, "new")
    }

    /// A post left out when the feed was made comes in only for one that left.
    @MainActor
    func testTheFeedKeepsItsLengthAndNoMore() {
        let model = finishedModel()
        model.feedLength = 6
        model.didShowPost(id: "post-0")
        let current = model.persisted.feedState.queue
        let spare = ["spare-1", "spare-2"].map { id in
            var post = current[0]
            post.id = id
            post.orderedAssetIDs = [id]
            return post
        }
        let place = model.slippingIn(startingIDs: Set(current.map(\.id)))
        XCTAssertEqual(place(current + spare, current).count, 6)
        let left = Array(current.dropLast())
        XCTAssertEqual(
            place(left + spare, left).map(\.id),
            ["post-0", "post-1", "spare-1", "post-2", "post-3", "post-4"]
        )
    }

    /// A post lost a photograph and left the feed, and its others come back as a
    /// post of their own. The reader has seen them.
    @MainActor
    func testWhatIsLeftOfAReadPostStandsBehindTheUnreadOnes() {
        let model = finishedModel()
        model.feedLength = 6
        model.didShowPost(id: "post-0")
        model.didShowPost(id: "post-1", previousID: "post-0")
        let queue = model.persisted.feedState.queue
        var remnant = queue[0]
        remnant.id = "remnant"
        remnant.seed = 99
        remnant.orderedAssetIDs = Array(queue[0].orderedAssetIDs.dropFirst())
        let left = Array(queue.dropFirst())
        let place = model.slippingIn(startingIDs: Set(left.map(\.id)))
        XCTAssertEqual(
            place(left + [remnant], left).map(\.id),
            ["post-1", "post-2", "post-3", "post-4", "post-5", "remnant"]
        )
    }

    /// The post with the latest photographs was read and has left the feed, so they count
    /// as photographed since. When it comes back it is no news.
    @MainActor
    func testWhatWasOnTheScreenIsNoNews() {
        let model = finishedModel()
        model.feedLength = 6
        model.didShowPost(id: "post-0")
        model.didShowPost(id: "post-1", previousID: "post-0")
        let queue = model.persisted.feedState.queue
        let left = Array(queue.dropFirst())
        func arrived(_ post: PostSpec) -> [String] {
            let place = model.slippingIn(
                startingIDs: Set(left.map(\.id)), newAssetIDs: Set(post.orderedAssetIDs)
            )
            return place(left + [post], left).map(\.id)
        }
        XCTAssertEqual(
            arrived(queue[0]), ["post-1", "post-2", "post-3", "post-4", "post-5", "post-0"]
        )
        // One picture more, that nobody has seen, is.
        var grown = queue[0]
        grown.id = "grown"
        grown.orderedAssetIDs.append("n-0")
        XCTAssertEqual(
            arrived(grown), ["post-1", "post-2", "grown", "post-3", "post-4", "post-5"]
        )
    }

    /// Somebody deletes a post they have read, by mistake, and the app is started again with the
    /// shorter feed. Then they recover it. It is there again, behind the rest, and takes
    /// nobody's place.
    @MainActor
    func testAReadPostThatWasRecoveredComesBack() async {
        let model = finishedModel()
        model.didShowPost(id: "post-0")
        model.didShowPost(id: "post-1", previousID: "post-0")
        let all = model.persisted.assets, queue = model.persisted.feedState.queue
        let its = Set(queue[0].orderedAssetIDs)
        func place(_ arriving: [PostSpec], new: Set<String>) -> [String] {
            let left = model.persisted.feedState.queue
            return model.slippingIn(startingIDs: Set(left.map(\.id)), newAssetIDs: new)(
                left + arriving, left
            ).map(\.id)
        }
        let rest = ["post-1", "post-2", "post-3", "post-4", "post-5"]
        await model.reconcile(with: all.filter { !its.contains($0.stableID) })
        XCTAssertEqual(model.persisted.feedState.queue.map(\.id), rest)
        model.feedLength = 5
        // Nobody has taken these away and put them back. They are owed for another reason.
        XCTAssertEqual(place([queue[0]], new: its), rest)

        await model.reconcile(with: all)
        XCTAssertEqual(place([queue[0]], new: its), rest + ["post-0"])
        // A seat that is free is still free for another.
        model.feedLength = 6
        var spare = queue[0]
        (spare.id, spare.seed, spare.orderedAssetIDs) = ("spare", 99, ["spare"])
        XCTAssertEqual(
            place([queue[0], spare], new: its),
            ["post-1", "post-2", "spare", "post-3", "post-4", "post-5", "post-0"]
        )
        // What else was shown once and has no post stays out of it.
        model.feedLength = 5
        var mixed = queue[0]
        (mixed.id, mixed.seed) = ("mixed", 98)
        mixed.orderedAssetIDs[0] = "asset-1-0"
        XCTAssertEqual(place([mixed], new: its.union(["asset-1-0"])), rest)
    }

    func testAStoryArrivingUnderAParkedReaderIsTheirPage() {
        XCTAssertEqual(
            FeedPagerRules.arrival(atTheEndOf: ["a", "b"], in: ["a", "b", "c", "d"]),
            2
        )
        // A post above them left at the same moment.
        XCTAssertEqual(
            FeedPagerRules.arrival(atTheEndOf: ["a", "b"], in: ["b", "c"]), 1
        )
        // One slipped in above them, and one left: they stay on the card.
        XCTAssertNil(
            FeedPagerRules.arrival(atTheEndOf: ["a", "b"], in: ["a", "c", "b"])
        )
        XCTAssertNil(FeedPagerRules.arrival(atTheEndOf: ["a", "b"], in: ["a"]))
        // Bought with a free story standing last: what opened is before it.
        XCTAssertEqual(
            FeedPagerRules.firstNew(after: ["a", "b"], in: ["a", "c", "d", "b"]), 1
        )
        XCTAssertNil(FeedPagerRules.firstNew(after: ["a", "b"], in: ["b", "a"]))
    }

    /// Somebody turns a page and goes straight to the Home Screen. The system
    /// stops the page where it is, and it would still be there days later.
    @MainActor
    func testLeavingWhileAPageTurnsLandsOnAPage() async throws {
        let model = finishedModel()
        model.phase = .ready
        let scene = try XCTUnwrap(
            UIApplication.shared.connectedScenes.first as? UIWindowScene
        )
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(
            rootView: FeedView().environment(model)
        )
        window.isHidden = false
        defer { window.isHidden = true }
        func pager(in view: UIView) -> UICollectionView? {
            if let found = view as? UICollectionView, found.isPagingEnabled { return found }
            return view.subviews.lazy.compactMap { pager(in: $0) }.first
        }
        var feed: UICollectionView?
        for _ in 0..<60 where (feed?.contentSize.height ?? 0) < 1 {
            try await Task.sleep(for: .milliseconds(50))
            feed = pager(in: window)
        }
        let turning = try XCTUnwrap(feed)
        let page = turning.bounds.height
        turning.contentOffset.y = page * 1.8
        NotificationCenter.default.post(
            name: UIApplication.didEnterBackgroundNotification, object: nil
        )
        XCTAssertEqual(turning.contentOffset.y, page * 2, accuracy: 0.5)
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(model.onScreenPostID, "post-2")
    }

    /// Stopped where it stands, the app never says when it was left, and the
    /// next launch took the time of the visit before for it.
    @MainActor
    func testReadingAPostSaysThatTheReaderWasHere() throws {
        let model = finishedModel(posts: 3)
        model.lastActiveAt = .now.addingTimeInterval(-8 * 3_600)
        model.didShowPost(id: "post-1", previousID: "post-0", activation: .readerTurn)
        XCTAssertLessThan(-(try XCTUnwrap(model.lastActiveAt)).timeIntervalSinceNow, 60)
    }

    /// After an update the feed is made anew. Whoever leaves while it is was in no feed, and
    /// their photographs since yesterday are still new when it opens.
    @MainActor
    func testWaitingForAFeedIsNoVisit() throws {
        let model = finishedModel(posts: 3)
        let yesterday = Date.now.addingTimeInterval(-86_400)
        model.lastActiveAt = yesterday
        model.phase = .indexing
        model.setSceneActive(true)
        model.setSceneActive(false)
        XCTAssertEqual(try XCTUnwrap(model.lastActiveAt).timeIntervalSince(yesterday), 0, accuracy: 1)
        model.phase = .ready
        model.setSceneActive(true)
        model.setSceneActive(false)
        XCTAssertLessThan(-(try XCTUnwrap(model.lastActiveAt)).timeIntervalSinceNow, 60)
    }

    /// The app knew all of them, and nothing about them is new but that they were picked.
    @MainActor
    func testWhoPicksAFewOfThemAllGetsThoseTold() async {
        let model = finishedModel()
        model.persisted.checkpoint.lastCompletedAt = .now
        let spare = (0..<3).map {
            AssetRecord(stableID: "spare-\($0)", creationDate: .now.addingTimeInterval(-90_000))
        }
        await model.reconcile(with: model.persisted.assets + spare)
        model.persisted.checkpoint.scoredAssetIDs = Set(model.persisted.assets.map(\.stableID))
        let shown = model.persisted.assets.filter { $0.stableID.hasPrefix("asset-0-") }

        // One that is deleted is no reason to arrange anything.
        await model.reconcile(with: model.persisted.assets.filter { $0.stableID != "spare-2" })
        XCTAssertNil(model.persisted.checkpoint.unrankedAssetIDs)
        model.photoAuthorization = .limited
        await model.reconcile(with: shown + spare.prefix(2))
        XCTAssertEqual(model.persisted.checkpoint.unrankedAssetIDs, ["spare-0", "spare-1"])

        // From then on what they leave out goes, and nothing comes for it.
        model.persisted.checkpoint.unrankedAssetIDs = nil
        await model.reconcile(with: shown + spare.prefix(1))
        XCTAssertNil(model.persisted.checkpoint.unrankedAssetIDs)
        await model.reconcile(with: Array(shown.dropFirst()) + spare.prefix(1))
        XCTAssertNil(model.persisted.checkpoint.unrankedAssetIDs)

        // All of them once more, and a few again: those that stand in no post by now.
        model.photoAuthorization = .authorized
        await model.reconcile(with: shown + spare)
        model.persisted.checkpoint.scoredAssetIDs = Set(model.persisted.assets.map(\.stableID))
        model.photoAuthorization = .limited
        await model.reconcile(with: shown + spare.suffix(1))
        XCTAssertEqual(model.persisted.checkpoint.unrankedAssetIDs, ["asset-0-0", "spare-2"])
    }

    // MARK: Nothing to show

    @MainActor
    func testAnEmptyFeedSaysWhy() {
        let model = finishedModel(posts: 0)
        XCTAssertEqual(model.emptyFeed, .noPhotos)
        model.photoAuthorization = .limited
        XCTAssertEqual(model.emptyFeed, .nothingChosen)

        var state = PersistedReplayState()
        state.assets = [AssetRecord(stableID: "a", creationDate: .now)]
        model.replacePersistedStateForTesting(state)
        XCTAssertEqual(model.emptyFeed, .tooFewChosen(1))
        // Everything unpicked: the index is kept, and is not what they see.
        model.libraryLooksEmpty = true
        XCTAssertEqual(model.emptyFeed, .nothingChosen)
        model.libraryLooksEmpty = false
        model.photoAuthorization = .authorized
        XCTAssertEqual(model.emptyFeed, .nothingUsable(1))
        state.ioFailureReasons["a"] = AppModel.deferredFetchReason
        model.replacePersistedStateForTesting(state)
        XCTAssertEqual(model.emptyFeed, .inICloud(most: true))
        // Tried over Wi-Fi and still not here: nobody has looked at it yet.
        state.ioFailureReasons["a"] = AppModel.failedFetchReason
        state.assets += ["b", "c"].map {
            AssetRecord(stableID: $0, creationDate: .now)
        }
        model.replacePersistedStateForTesting(state)
        XCTAssertEqual(model.emptyFeed, .inICloud(most: false))
        // All of it is on the phone, and looking at it or reading it went wrong.
        state.ioFailureReasons = [
            "a": AppModel.failedLookReason, "b": AppModel.failedReadingReason,
        ]
        model.replacePersistedStateForTesting(state)
        XCTAssertEqual(model.emptyFeed, .nothingUsable(3))
        // A film of an hour is never downloaded, so nobody may be told that it can be.
        state.assets.append(AssetRecord(
            stableID: "film", creationDate: .now, mediaType: .video, duration: 3_600
        ))
        state.ioFailureReasons = ["film": AppModel.failedFetchReason]
        model.replacePersistedStateForTesting(state)
        XCTAssertEqual(model.emptyFeed, .nothingUsable(4))
        // A short one can be.
        state.assets[3].duration = 60
        model.replacePersistedStateForTesting(state)
        XCTAssertEqual(model.emptyFeed, .inICloud(most: false))
    }

    /// Every photograph of the feed went while somebody looked at a post, and others came. That
    /// post stays until they turn the page, and behind it is not the end of their life so far.
    @MainActor
    func testBehindTheLastPostThatIsGoneItSaysThatItLooks() {
        let model = finishedModel(posts: 2)
        model.photoAuthorization = .authorized
        model.isLookingAtPhotos = true
        XCTAssertFalse(model.isWaitedForAtTheEnd, "there is a feed, and nobody is told to wait")
        model.setSceneActive(true)
        model.onScreenPostID = model.posts.first?.id
        var state = model.persisted
        state.assets = [AssetRecord(stableID: "new", creationDate: .now)]
        model.replacePersistedStateForTesting(state)
        XCTAssertEqual(model.postsWithPhotographs, 0)
        XCTAssertTrue(model.isWaitedForAtTheEnd)
        model.isLookingAtPhotos = false
        XCTAssertFalse(model.isWaitedForAtTheEnd)
        // Whoever picks some stands there to see them, whatever is above.
        model.isLookingAtPhotos = true
        model.photoAuthorization = .limited
        XCTAssertTrue(model.isWaitedForAtTheEnd)
    }

    /// After a few posts somebody asks what became of the rest. After many nobody does.
    @MainActor
    func testTheLastPageOfAShortFeedSaysWhatStaysOut() {
        let few = finishedModel(posts: 2)
        few.photoAuthorization = .authorized
        XCTAssertEqual(
            few.whatIsBehindTheFeed,
            "2 posts from 8 photos.\nScreenshots, saved pictures and near repeats stay out. "
                + "Your feed grows with your photos."
        )
        few.photoAuthorization = .limited
        XCTAssertEqual(
            few.whatIsBehindTheFeed,
            "2 posts from 8 photos you picked.\nScreenshots, saved pictures and near repeats "
                + "stay out. Add more photos and Manstu will look for more posts."
        )
        let many = finishedModel(posts: 8)
        many.photoAuthorization = .authorized
        XCTAssertEqual(
            many.whatIsBehindTheFeed,
            "8 posts from 32 photos.\nManstu looks through new ones on its own."
        )
        many.photoAuthorization = .limited
        XCTAssertEqual(
            many.whatIsBehindTheFeed, "Add more photos and Manstu will look for more posts."
        )
    }

    /// Most of them have not been looked at, and nobody is told that they were turned down.
    @MainActor
    func testTheLastPageSaysThatPhotosWaitInICloud() {
        let model = finishedModel(posts: 2, photosEach: 15)
        for asset in model.persisted.assets.dropFirst(5) {
            model.persisted.ioFailureReasons[asset.stableID] = AppModel.deferredFetchReason
        }
        let rest = "Manstu still has to look through the rest."
        model.photoAuthorization = .authorized
        XCTAssertEqual(model.whatIsBehindTheFeed, "2 posts from 5 of 30 photos.\n\(rest)")
        model.photoAuthorization = .limited
        XCTAssertEqual(model.whatIsBehindTheFeed, "2 posts from 5 of 30 photos you picked.\n\(rest)")

        // Nothing comes by itself onto a phone without room.
        model.storageIsFull = true
        let asked = "The rest is only in iCloud, and you can fetch it in Settings."
        XCTAssertEqual(model.whatIsBehindTheFeed, "2 posts from 5 of 30 photos you picked.\n\(asked)")
        model.photoAuthorization = .authorized
        XCTAssertEqual(model.whatIsBehindTheFeed, "2 posts from 5 of 30 photos.\n\(asked)")
    }

    /// They have come out of iCloud, and the feed has not got their posts yet.
    @MainActor
    func testTheLastPageSaysThatMorePostsComeWhileTheyArePutIn() {
        let model = finishedModel(posts: 2, photosEach: 15)
        model.persisted.checkpoint.unrankedAssetIDs = ["asset-1-0", "asset-1-1", "asset-1-2"]
        let more = "Manstu still has to make posts from the rest."
        model.photoAuthorization = .authorized
        XCTAssertEqual(model.whatIsBehindTheFeed, "2 posts from 30 photos.\n\(more)")
        model.photoAuthorization = .limited
        XCTAssertEqual(model.whatIsBehindTheFeed, "2 posts from 30 photos you picked.\n\(more)")
        // One or two are nothing that anybody waits for.
        model.persisted.checkpoint.unrankedAssetIDs = ["asset-1-0"]
        XCTAssertFalse(model.whatIsBehindTheFeed.contains(more))
    }

    /// What the night finds. It would read the phone's own feed over this one otherwise.
    @MainActor
    private func feedOfTheNight() -> AppModel {
        let model = finishedModel(posts: 3)
        model.stateLoaded = true
        return model
    }

    /// iOS starts the app at night and keeps it. In the morning its feed is not drawn
    /// before the new visit has begun.
    @MainActor
    func testTheFirstPageOfTheMorningIsTheOneOfTheVisit() async throws {
        // The photographs of this feed are in no library. With others there they would count as
        // deleted.
        try PretendPhone().writeLibrary()
        defer { PretendPhone.removeLibraryFile() }
        let model = feedOfTheNight()
        _ = await model.prepareForBackgroundPass()
        XCTAssertFalse(model.isSceneActive)
        model.phase = .ready
        XCTAssertFalse(model.showsTheFeed)
        await model.openLibrary()
        XCTAssertTrue(model.showsTheFeed)
        XCTAssertEqual(model.posts.count, 3)

        // One that was open before has its order.
        let open = feedOfTheNight()
        open.started = true
        _ = await open.prepareForBackgroundPass()
        open.phase = .ready
        XCTAssertTrue(open.showsTheFeed)
    }

    /// Somebody opens the app while the night is still reading its state.
    @MainActor
    func testTheNightDoesNotTakeTheAppFromWhoeverOpenedIt() async {
        let model = feedOfTheNight()
        model.setSceneActive(true)
        _ = await model.prepareForBackgroundPass()
        XCTAssertTrue(model.isSceneActive)
        model.setSceneActive(false)
        _ = await model.prepareForBackgroundPass()
        XCTAssertFalse(model.isSceneActive)
    }

    /// iOS may start the app at night before anybody has given it access. There is nothing to
    /// open yet, and the first feed is drawn as soon as there is one.
    @MainActor
    func testANightBeforeAnyAccessHidesNothing() async {
        let model = feedOfTheNight()
        model.photoLibrary.pretendedStatus = .notDetermined
        let isAdmitted = await model.prepareForBackgroundPass()
        XCTAssertFalse(isAdmitted)
        model.photoAuthorization = .authorized
        model.phase = .ready
        XCTAssertTrue(model.showsTheFeed)
    }

    /// Somebody hid a story, and later deletes what a post beside it showed of its own.
    @MainActor
    func testWhatIsLeftOfAPostIsNotTheStoryTheyHid() {
        let model = finishedModel(posts: 2, photosEach: 5)
        var state = model.persisted
        let hidden = state.feedState.queue.removeFirst()
        state.feedState.readerChoices.hide(
            HiddenChoice(post: hidden, hiddenAt: .now, isStory: true)
        )
        state.feedState.queue[0].orderedAssetIDs += hidden.orderedAssetIDs.prefix(3)
        func withoutItsOwn(_ count: Int) -> [PostSpec] {
            let gone = Set((0..<count).map { "asset-1-\($0)" })
            state.assets.removeAll { gone.contains($0.stableID) }
            model.replacePersistedStateForTesting(state)
            model.trimDeletedPhotographs()
            return model.persisted.feedState.queue
        }
        XCTAssertEqual(withoutItsOwn(1).map(\.orderedAssetIDs.count), [7])
        XCTAssertEqual(withoutItsOwn(3), [])
    }

    /// The index outlives the photographs, in case they come back. What Settings says
    /// is about the ones there are.
    @MainActor
    func testSettingsDoesNotCountPhotographsThatAreGone() {
        let model = finishedModel(posts: 2)
        XCTAssertEqual(model.feedSummary, "2 posts from 8 photos")
        model.libraryLooksEmpty = true
        XCTAssertEqual(model.feedSummary, "0 posts from 0 photos")
        // They took back access to the post they are at, and it stays until they leave it.
        model.libraryLooksEmpty = false
        var state = model.persisted
        state.assets.removeAll { $0.stableID.hasPrefix("asset-0-") }
        model.replacePersistedStateForTesting(state)
        XCTAssertEqual(model.posts.count, 2)
        XCTAssertEqual(model.feedSummary, "1 post from 4 photos")
    }

    /// Wi-Fi without internet. Every photograph asked for uses up its one try, and
    /// nobody asks again for those that failed, so not all of them are asked for.
    @MainActor
    func testADeadConnectionIsNotEveryPhotographsFault() {
        let model = finishedModel(posts: 0)
        model.indexingAllowsNetworkFetch = true
        let few = (1..<AppModel.failedFetchesInARow).map { "few-\($0)" }
        for id in few { model.noteFetch(of: id, came: false) }
        XCTAssertTrue(model.indexingAllowsNetworkFetch)
        // One that came says that the connection is there.
        model.noteFetch(of: "came", came: true)
        for id in few { model.noteFetch(of: id, came: false) }
        XCTAssertTrue(model.indexingAllowsNetworkFetch)
        // Damaged files never come, and must not stand in the way of the others.
        model.askedForBefore = ["damaged"]
        for _ in few { model.noteFetch(of: "damaged", came: false) }
        XCTAssertTrue(model.indexingAllowsNetworkFetch)
        model.noteFetch(of: "another", came: false)
        XCTAssertFalse(model.indexingAllowsNetworkFetch)
    }

    /// "Fetch over Wi-Fi", when it was tapped once before and nothing came.
    @MainActor
    func testAskingAgainAsksForWhatDidNotComeTheFirstTime() {
        let model = finishedModel(posts: 1, photosEach: 1)
        var state = model.persisted
        state.assets.append(AssetRecord(stableID: "away", creationDate: .now))
        state.assets.append(AssetRecord(
            stableID: "an-hour", creationDate: .now, mediaType: .video, duration: 3_600
        ))
        state.ioFailureReasons = [
            "away": AppModel.failedFetchReason,
            // Too long to be downloaded, so it waits for nothing.
            "an-hour": AppModel.failedFetchReason,
            // Seen before, so nothing of it is missing.
            "asset-0-0": AppModel.failedFetchReason,
        ]
        state.checkpoint.didNotComeAt = ["away": .now]
        model.replacePersistedStateForTesting(state)
        XCTAssertEqual(model.deferredAssetCount, 1, "Settings says that it is missing")
        XCTAssertFalse(model.hasDeferredFetchWork, "it was asked for today")
        model.waitAgainForWhatDidNotCome(atOnce: false)
        XCTAssertFalse(model.hasDeferredFetchWork)
        model.waitAgainForWhatDidNotCome()
        XCTAssertTrue(model.hasDeferredFetchWork)
        XCTAssertEqual(model.deferredAssetCount, 1)
        XCTAssertEqual(model.persisted.ioFailureReasons["an-hour"], AppModel.failedFetchReason)
    }

    /// Half a library in iCloud is not a feed made from all of it, and the number
    /// they were told while it was made is still the number of all of it.
    @MainActor
    func testSettingsCountsOnlyPhotosSomebodyLookedAt() {
        let model = finishedModel(posts: 0)
        var state = PersistedReplayState()
        state.checkpoint.lastCompletedAt = .now
        state.assets = ["a", "b", "c"].map {
            AssetRecord(stableID: $0, creationDate: .now)
        }
        state.ioFailureReasons["c"] = AppModel.deferredFetchReason
        model.replacePersistedStateForTesting(state)
        XCTAssertEqual(model.feedSummary, "0 posts from 2 of 3 photos")
        XCTAssertEqual(model.waitingInICloud, "1 photo")
        state.assets[0].mediaType = .video
        model.replacePersistedStateForTesting(state)
        XCTAssertEqual(model.feedSummary, "0 posts from 2 of 3 photos and videos")
        XCTAssertEqual(model.waitingInICloud, "1 photo")
        XCTAssertNil(model.libraryRead)
    }

    /// While it reads, how far it has come is said in the same breath.
    @MainActor
    func testSettingsSaysHowMuchOfTheLibraryIsRead() {
        let model = finishedModel(posts: 0)
        var state = PersistedReplayState()
        state.assets = ["a", "b", "c"].map {
            AssetRecord(stableID: $0, creationDate: .now)
        }
        state.checkpoint.scoredAssetIDs = ["a"]
        model.replacePersistedStateForTesting(state)
        XCTAssertEqual(model.feedSummary, "0 posts so far, from 1 of 3 photos")
        XCTAssertEqual(model.libraryRead, "1 of 3 photos")
        XCTAssertEqual(model.whatIsDoneBehindTheLastPost, "Still looking for more posts")
        // All seen but the screenshot, which nobody looks at, and still at work.
        model.persisted.checkpoint.scoredAssetIDs = ["a", "b"]
        model.visionPassAttemptedAll = true
        XCTAssertEqual(model.libraryRead, "2 of 3 photos")
        XCTAssertEqual(model.whatIsDoneBehindTheLastPost, "Putting the last posts together")
        // The last one was seen a moment ago, and some posts are still being read.
        model.persisted.checkpoint.scoredAssetIDs = ["a", "b", "c"]
        model.visionPassAttemptedAll = false
        XCTAssertEqual(model.whatIsDoneBehindTheLastPost, "Putting the last posts together")
    }
}
#endif
