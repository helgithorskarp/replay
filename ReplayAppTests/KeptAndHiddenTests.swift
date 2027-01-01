#if DEBUG
import Photos
import ReplayCore
import SwiftUI
import UIKit
import XCTest
@testable import Replay

/// Loved, hidden and brought back: the choices only the reader can make, and
/// the ones a new feed must not undo.
@MainActor
final class KeptAndHiddenTests: XCTestCase {
    private func post(_ id: String, _ assetIDs: [String]) -> PostSpec {
        PostSpec(
            id: id, archetype: .photoDump, orderedAssetIDs: assetIDs,
            cropRects: [:], headline: "A place", subhead: "A day",
            trackID: "track", seed: 1,
            provenance: PostProvenance(
                lens: .hero, clusterID: "cluster-\(id)", candidateID: id
            ),
            cohesionScore: 1
        )
    }

    private func model(
        _ posts: [PostSpec], videos: Set<String> = [],
        edit: (inout PersistedReplayState) -> Void = { _ in }
    ) -> AppModel {
        let model = AppModel(photoLibrary: PhotoLibraryAdapter())
        var state = PersistedReplayState()
        state.checkpoint.lastCompletedAt = .now
        state.feedState.queue = posts
        state.assets = Set(posts.flatMap(\.orderedAssetIDs)).sorted().map {
            AssetRecord(
                stableID: $0, creationDate: Date(timeIntervalSince1970: 1_700_000_000),
                mediaType: videos.contains($0) ? .video : .photo
            )
        }
        // The feed shows only what has been read for words.
        for asset in state.assets {
            state.signals[asset.stableID] = VisionSignals(
                assetID: asset.stableID, aestheticScore: 0.5,
                textReadLongestSide: 1_024
            )
        }
        edit(&state)
        model.replacePersistedStateForTesting(state)
        addTeardownBlock { @MainActor in
            model.pendingSaveTask?.cancel()
            model.refillTask?.cancel()
        }
        return model
    }

    /// Hiding asks for new stories a second later. Start over can come in between.
    func testStartOverIsNotUndoneByAFeedStillBeingMade() async {
        let model = model([post("a", ["1", "2"]), post("b", ["3", "4"])])
        let making = Task { await model.rerankCurrentIndex() }
        await Task.yield()
        await model.startOverFromScratch()
        await making.value
        XCTAssertTrue(model.persisted.assets.isEmpty)
        XCTAssertTrue(model.persisted.feedState.queue.isEmpty)
        XCTAssertEqual(model.phase, .needsPermission)
    }

    /// Nobody who has just hidden the last one is told that they have only
    /// screenshots.
    func testAnEmptyFeedSaysThatItsStoriesAreHidden() {
        let only = post("only", ["1", "2"])
        let model = model([only])
        model.hide(post: only)
        XCTAssertTrue(model.posts.isEmpty)
        XCTAssertEqual(model.emptyFeed, .allHidden)
        model.undoHide()
        XCTAssertEqual(model.posts.map(\.id), ["only"])
    }

    /// The way back to them is Settings, whatever else is still in iCloud. Once
    /// their photographs are deleted there is nothing in Settings to go to.
    func testHiddenPostsAreTheReasonWhileTheyCanBeShownAgain() {
        let only = post("only", ["1", "2"])
        let model = model([only]) { state in
            state.assets += ["3", "4", "5"].map {
                AssetRecord(stableID: $0, creationDate: .now)
            }
            for id in ["3", "4", "5"] {
                state.ioFailureReasons[id] = AppModel.deferredFetchReason
            }
        }
        model.hide(post: only)
        XCTAssertEqual(model.emptyFeed, .allHidden)

        model.persisted.assets.removeAll { ["1", "2"].contains($0.stableID) }
        model.rebuildAssetIndex()
        XCTAssertTrue(model.hiddenItems.isEmpty)
        XCTAssertEqual(model.emptyFeed, .inICloud(most: true))
    }

    /// A page without a photograph has no speaker to turn a song off with.
    func testTheSongLeavesWithTheLastPost() async throws {
        let only = post("only", ["1", "2"])
        let model = model([only])
        model.musicLibrary = try MusicLibrary.load()
        let track = try XCTUnwrap(
            model.musicLibrary.flatMap { all in all.tracks.first.flatMap { all.song(id: $0.id) } }
        )
        model.persisted.preferences.otherSongs["only"] = [track.id]
        model.phase = .ready
        let scene = try XCTUnwrap(
            UIApplication.shared.connectedScenes.first as? UIWindowScene
        )
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(
            rootView: FeedView().environment(model)
        )
        window.isHidden = false
        defer { window.isHidden = true; model.playback.stop() }
        func plays(_ song: URL?) async throws -> Bool {
            for _ in 0..<100 where model.playback.songWanted != song {
                try await Task.sleep(for: .milliseconds(50))
            }
            return model.playback.songWanted == song
        }
        let began = try await plays(track.url)
        XCTAssertTrue(began)
        model.hide(post: only, undoLifetime: .seconds(60))
        let stopped = try await plays(nil)
        XCTAssertTrue(stopped)
        model.undoHide()
        let isBack = try await plays(track.url)
        XCTAssertTrue(isBack, "with its song")

        // With Loved open over it the song is Loved's, until that is empty too.
        let loved = post("loved", ["3"])
        let other = try XCTUnwrap(model.musicLibrary.flatMap { all in
            all.tracks.last.flatMap { all.song(id: $0.id) }
        })
        model.persisted.preferences.otherSongs["loved"] = [other.id]
        model.lovedShelf = [loved]
        let lovedPlays = try await plays(other.url)
        XCTAssertTrue(lovedPlays)
        model.hide(post: only, undoLifetime: .seconds(60))
        try await Task.sleep(for: .seconds(1))
        XCTAssertEqual(model.playback.songWanted, other.url)
        model.lovedShelf = []
        let nothingLoved = try await plays(nil)
        XCTAssertTrue(nothingLoved)
    }

    /// And so does its clip: nothing on that page could turn it off.
    func testTheClipLeavesWithTheLastPost() async throws {
        let only = post("only", ["v"])
        let model = model([only], videos: ["v"])
        model.phase = .ready
        // A clip is made ready for a screen that has been measured.
        model.pageMeasured(CGSize(width: 440, height: 956), pixels: 3)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: FeedView().environment(model))
        window.isHidden = false
        defer { window.isHidden = true; model.playback.stop() }
        func shows(_ clip: String?) async throws -> Bool {
            for _ in 0..<100 where model.playback.activeVideoAssetID != clip {
                try await Task.sleep(for: .milliseconds(50))
            }
            return model.playback.activeVideoAssetID == clip
        }
        let began = try await shows("v")
        XCTAssertTrue(began)
        model.hide(post: only, undoLifetime: .seconds(60))
        let stopped = try await shows(nil)
        XCTAssertTrue(stopped)
        model.undoHide()
        let isBack = try await shows("v")
        XCTAssertTrue(isBack)
    }

    /// The wall of loved posts is quiet. A post plays while it is open, and the feed goes
    /// on with its own song when Loved closes.
    func testTheWallOfLovedPostsIsQuiet() async throws {
        let feed = (1...5).map { post("p\($0)", ["a\($0)", "b\($0)"]) }
        let model = model(feed)
        model.musicLibrary = try MusicLibrary.load()
        let tracks = try XCTUnwrap(model.musicLibrary?.tracks)
        for (post, track) in zip(feed, tracks) {
            model.persisted.preferences.otherSongs[post.id] = [track.id]
        }
        model.phase = .ready
        let scene = try XCTUnwrap(
            UIApplication.shared.connectedScenes.first as? UIWindowScene
        )
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: FeedView().environment(model))
        window.isHidden = false
        defer { window.isHidden = true; model.playback.stop() }
        func plays(_ song: URL?) async throws -> Bool {
            for _ in 0..<100 where model.playback.songWanted != song {
                try await Task.sleep(for: .milliseconds(50))
            }
            return model.playback.songWanted == song
        }
        let first = try XCTUnwrap(model.song(for: feed[0]))
        let began = try await plays(first.url)
        XCTAssertTrue(began)
        model.lovedShelf = feed.reversed()
        let isQuiet = try await plays(nil)
        XCTAssertTrue(isQuiet, "the song of the feed goes on under the wall")
    }

    /// The tests run inside the installed app, beside a real feed.
    func testAMadeUpStateIsNeverWrittenOverTheRealOne() async throws {
        let model = model([post("made-up-for-a-test", ["1"])])
        _ = await model.savePersisted()
        let saved = try await model.persistence.load()
        XCTAssertFalse(saved.feedState.queue.contains { $0.id == "made-up-for-a-test" })
    }

    // MARK: Loved

    func testAHeartOutlivesTheFeedItWasGivenIn() {
        let first = post("a", ["1", "2"])
        let second = post("b", ["3"])
        let model = model([first, second])
        model.toggleLike(first)
        model.toggleLike(second)
        XCTAssertEqual(model.lovedPosts.map(\.id), ["b", "a"], "newest heart first")

        // The same photographs, told again under a new id, in a new order.
        model.persisted.feedState.queue = [post("z", ["2", "1"])]
        model.publishPersistedState()
        XCTAssertTrue(model.isLiked(post("z", ["2", "1"])))
        XCTAssertEqual(model.lovedPosts.map(\.id), ["b", "a"])

        model.toggleLike(post("z", ["2", "1"]))
        XCTAssertFalse(model.isLiked(first))
        XCTAssertFalse(model.persisted.feedState.likedPostIDs.contains("a"))
    }

    /// Somebody who is handed the phone taps the heart because they like it too.
    func testAHeartTakenAwayByASlipIsGivenBackWhereItWas() {
        let posts = ["a", "b", "c"].map { post($0, [$0 + "1", $0 + "2"]) }
        let model = model(posts)
        posts.forEach(model.toggleLike)
        XCTAssertEqual(model.lovedPosts.map(\.id), ["c", "b", "a"])
        model.toggleLike(posts[1])
        XCTAssertEqual(model.lovedPosts.map(\.id), ["c", "a"])
        model.giveTheHeartBack()
        XCTAssertEqual(model.lovedPosts.map(\.id), ["c", "b", "a"])
        XCTAssertTrue(model.persisted.feedState.likedPostIDs.contains("b"))
        model.giveTheHeartBack()
        XCTAssertEqual(model.lovedPosts.map(\.id), ["c", "b", "a"], "once")

        // A second tap on the heart says the same, also on a post that shows it and tells more
        // of that day.
        for shown in [posts[0], post("day", ["a1", "a2", "a3"])] {
            model.toggleLike(shown)
            XCTAssertEqual(model.lovedPosts.map(\.id), ["c", "b"])
            model.toggleLike(shown)
            XCTAssertEqual(model.lovedPosts.map(\.id), ["c", "b", "a"])
        }
    }

    /// They take the heart off a small post in Loved and love the fuller one of that day, which
    /// they meet in the feed a moment later. That is no slip.
    func testTheHeartOnAnotherPostIsANewOne() {
        let small = post("a", ["a1", "a2"]), other = post("b", ["b1"]), day = post("day", ["a1", "a2", "a3"])
        let model = model([other, day])
        [small, other].forEach(model.toggleLike)
        model.toggleLike(small)
        model.toggleLike(day)
        XCTAssertEqual(model.lovedPosts.map(\.id), ["day", "b"])
        XCTAssertEqual(model.lovedPosts.first?.orderedAssetIDs, ["a1", "a2", "a3"])
        model.toggleLike(day)
        XCTAssertEqual(model.lovedPosts.map(\.id), ["b"], "the small one has not come back with it")
        model.toggleLike(day)
        XCTAssertEqual(model.lovedPosts.map(\.id), ["day", "b"])
    }

    /// They loved a day once and a smaller post of it another time. One tap puts the heart
    /// out, and Undo gives back both, whichever was given first.
    func testUndoGivesBackEveryHeartThatTheTapTookAway() {
        let day = post("day", ["1", "2", "3"]), half = post("half", ["1", "2"]), other = post("b", ["4"])
        for order in [[day, other, half], [half, other, day]] {
            let model = model([day, half, other])
            for (hours, post) in zip([3.0, 2, 1], order) {
                model.persisted.feedState.readerChoices
                    .love(post, at: .now.addingTimeInterval(-hours * 3_600))
            }
            let all = order.reversed().map(\.id)
            XCTAssertEqual(model.lovedPosts.map(\.id), all)
            model.toggleLike(day)
            XCTAssertFalse(model.isLiked(day))
            XCTAssertEqual(model.lovedPosts.map(\.id), ["b"])
            model.giveTheHeartBack()
            XCTAssertEqual(model.lovedPosts.map(\.id), all)
            model.toggleLike(half)
            XCTAssertEqual(model.lovedPosts.map(\.id), all.filter { $0 != "half" })
            model.giveTheHeartBack()
            XCTAssertEqual(model.lovedPosts.map(\.id), all)
        }
    }

    /// One tap on the day took its heart and that of a smaller post of it. The small one gets
    /// its own back, by a tap on itself.
    func testAHeartThatWentWithAnotherIsGivenBackToItsOwnPost() {
        let day = post("day", ["1", "2", "3"]), half = post("half", ["1", "2"]), other = post("b", ["4"])
        let model = model([day, half, other])
        for (hours, post) in zip([3.0, 2, 1], [half, day, other]) {
            model.persisted.feedState.readerChoices.love(post, at: .now.addingTimeInterval(-hours * 3_600))
        }
        let given = model.persisted.feedState.readerChoices.loved.last
        model.toggleLike(day)
        XCTAssertEqual(model.lovedPosts.map(\.id), ["b"])
        model.toggleLike(half)
        XCTAssertEqual(model.lovedPosts.map(\.id), ["b", "half"], "where it was")
        XCTAssertEqual(model.persisted.feedState.readerChoices.loved.last, given, "with its date")
    }

    /// Days later it is no slip. They love what they see, with every photograph in it.
    func testAHeartGivenLaterIsANewHeart() {
        let posts = ["a", "b"].map { post($0, [$0 + "1", $0 + "2"]) }
        let day = post("day", ["a1", "a2", "a3"])
        let model = model(posts + [day])
        posts.forEach(model.toggleLike)
        model.toggleLike(posts[0])
        model.heartsTakenAway[0].at -= .seconds(120)
        model.toggleLike(day)
        XCTAssertEqual(model.lovedPosts.map(\.id), ["day", "b"])
        XCTAssertEqual(model.lovedPosts.first?.orderedAssetIDs, ["a1", "a2", "a3"])
        XCTAssertTrue(model.heartsTakenAway.isEmpty)
    }

    /// A remade feed may tell the day of a loved post with more of it around. The heart is
    /// on that post, and taking it back there takes it back.
    func testTheHeartIsOnThePostThatTellsAllOfIt() {
        let loved = post("a", ["1", "2"]), day = post("day", ["3", "1", "4", "2"])
        let model = model([loved, day])
        model.toggleLike(loved)
        XCTAssertTrue(model.isLiked(day))
        XCTAssertFalse(model.isLiked(post("half", ["1", "3"])), "one of the two is not in it")
        XCTAssertEqual(model.lovedPosts.map(\.orderedAssetIDs), [["1", "2"]], "Loved keeps what they loved")

        model.toggleLike(day)
        XCTAssertTrue(model.lovedPosts.isEmpty)
        XCTAssertFalse(model.isLiked(loved))
        XCTAssertFalse(model.persisted.feedState.likedPostIDs.contains("a"))
    }

    func testPhotosThatLeftTheLibraryDropOutOfLoved() {
        let kept = post("a", ["1", "2"]), gone = post("b", ["3"])
        let model = model([kept, gone])
        model.toggleLike(gone)
        model.toggleLike(kept)
        model.persisted.assets.removeAll { $0.stableID != "1" }
        model.rebuildAssetIndex()
        model.publishPersistedState()
        XCTAssertEqual(model.lovedPosts.map(\.orderedAssetIDs), [["1"]])
    }

    func testHeartsFromBeforeThePostWasKeptAreAdopted() {
        let model = model([post("a", ["1"]), post("b", ["2"])]) {
            $0.feedState.likedPostIDs = ["b"]
        }
        model.adoptEarlierHearts()
        XCTAssertEqual(model.lovedPosts.map(\.id), ["b"])
    }

    /// A loved post may have left the feed long ago, and its clip still plays.
    func testAClipPlaysAmongTheLovedWhenTheFeedNoLongerHasIt() {
        let clip = post("clip", ["v"])
        let model = model([clip, post("b", ["2"])], videos: ["v"])
        model.pageMeasured(CGSize(width: 400, height: 800), pixels: 3)
        model.toggleLike(clip)
        model.persisted.feedState.queue.removeAll { $0.id == "clip" }
        model.publishPersistedState()
        model.lovedShelf = model.lovedPosts
        model.keepReady(postID: "clip", page: 0)
        XCTAssertEqual(model.playback.activeVideoAssetID, "v")

        // What the feed does underneath meanwhile takes nothing away.
        model.didShowPost(id: "b", activation: .automatic)
        XCTAssertEqual(model.playback.activeVideoAssetID, "v")
    }

    /// A heart is a hundred bytes in the reader's file, not a reason to write
    /// the whole index again.
    func testAHeartDoesNotAskForTheIndexToBeWritten() {
        let first = post("a", ["1"])
        let model = model([first])
        model.indexNeedsSaving = false
        model.toggleLike(first)
        XCTAssertFalse(model.indexNeedsSaving)
        model.hide(post: first)
        XCTAssertTrue(model.indexNeedsSaving)
    }

    // MARK: Hide and Undo

    func testUndoPutsTheStoryBackWhereItWas() {
        let posts = ["a", "b", "c"].map { post($0, [$0]) }
        let model = model(posts)
        model.hide(post: posts[1])
        XCTAssertEqual(model.posts.map(\.id), ["a", "c"])
        XCTAssertEqual(model.justHidden?.postID, "b")
        XCTAssertEqual(model.hiddenItems.map(\.isStory), [true])

        model.undoHide()
        XCTAssertEqual(model.posts.map(\.id), ["a", "b", "c"])
        XCTAssertEqual(model.requestedVisiblePostID, "b")
        XCTAssertNil(model.justHidden)
        XCTAssertTrue(model.hiddenItems.isEmpty)
        XCTAssertTrue(model.persisted.preferences.hiddenPostIDs.isEmpty)
    }

    func testAPassDuringTheFiveSecondsStillSeesTheStory() {
        let posts = ["a", "b", "c"].map { post($0, [$0]) }
        let model = model(posts)
        model.hide(post: posts[1])
        XCTAssertEqual(model.feedStateForRanking.queue.map(\.id), ["a", "b", "c"])
        XCTAssertEqual(model.feedStateForRanking.hiddenPostIDs, [])
        // And what that pass brings back does not put it on screen.
        model.persisted.feedState.queue = posts
        model.applyCropHintsAndHardFilters()
        XCTAssertEqual(model.persisted.feedState.queue.map(\.id), ["a", "c"])
    }

    /// A pass that ran meanwhile may have put the story into one with another, which
    /// nobody has hidden.
    func testAStoryStaysThatWasJoinedToAHiddenOneMeanwhile() {
        let posts = ["a", "b", "c", "d"].map { post($0, [$0]) }
        var joined = post("b", ["b", "c"])
        joined.madeOf = [posts[1], posts[2]]
        for (hidden, left) in [(1, ["a", "c", "d"]), (2, ["a", "b", "d"])] {
            for forGood in [false, true] {
                let model = model(posts)
                if forGood {
                    model.neverShowMedia(in: posts[hidden])
                } else {
                    model.hide(post: posts[hidden])
                }
                model.persisted.feedState.queue = [posts[0], joined, posts[3]]
                model.applyCropHintsAndHardFilters()
                XCTAssertEqual(model.persisted.feedState.queue.map(\.id), left)
                XCTAssertEqual(model.persisted.feedState.queue.flatMap(\.orderedAssetIDs), left)
            }
        }
    }

    /// A photograph is deleted in Photos while the pass that puts its post into one with
    /// another is running. Only that photograph goes.
    func testAPhotographDeletedMeanwhileTakesNobodyWithIt() async {
        let posts = ["a", "b", "c", "d"].map { post($0, [$0]) }
        var joined = post("b", ["b", "c"])
        joined.madeOf = [posts[1], posts[2]]
        for (gone, left) in [("b", ["a", "c", "d"]), ("c", ["a", "b", "d"])] {
            for arrives in [posts, [posts[0], joined, posts[3]]] {
                let model = model(posts)
                model.takeOut([gone])
                XCTAssertEqual(model.persisted.feedState.queue.flatMap(\.orderedAssetIDs), left)
                model.persisted.feedState.queue = arrives
                model.applyCropHintsAndHardFilters()
                XCTAssertEqual(model.persisted.feedState.queue.flatMap(\.orderedAssetIDs), left)
                await model.reconcile(
                    with: model.persisted.assets.filter { $0.stableID != gone }
                )
                XCTAssertEqual(model.persisted.feedState.queue.flatMap(\.orderedAssetIDs), left)
            }
        }
    }

    /// The pass began with a list that still has the deleted photograph, and brings each
    /// story back whole. What stays of it is what stayed when the photograph went: a story of
    /// four, and one of three that began as one good picture. One of three that never was
    /// less is no story with two.
    func testAStoryThatLosesOnePhotographMeanwhileStays() {
        var grown = post("b", ["5", "6", "7"])
        grown.archetype = .montage
        grown.provenance.candidateID = "b:\(PostArchetype.heroShot.rawValue):1"
        let posts = [post("a", ["1", "2", "3", "4"]), grown, post("c", ["8", "9", "10"])]
        let left = [["1", "3", "4"], ["5", "7"]]
        let model = model(posts)
        model.takeOut(["2", "6", "9"])
        XCTAssertEqual(model.persisted.feedState.queue.map(\.orderedAssetIDs), left)
        model.persisted.feedState.queue = posts
        model.applyCropHintsAndHardFilters()
        XCTAssertEqual(model.persisted.feedState.queue.map(\.orderedAssetIDs), left)
    }

    /// Nothing changes under somebody's eyes. The photograph goes when the page is turned.
    func testThePostOnScreenKeepsADeletedPhotographUntilItIsLeft() {
        let posts = [post("a", ["1", "2", "3", "6"]), post("b", ["4"]), post("c", ["5"])]
        var joined = post("b", ["4", "5"])
        joined.madeOf = [posts[1], posts[2]]
        for (onScreen, gone, arrives, held, left) in [
            ("a", "2", posts,
             [["1", "2", "3", "6"], ["4"], ["5"]], [["1", "3", "6"], ["4"], ["5"]]),
            ("b", "4", [posts[0], joined],
             [["1", "2", "3", "6"], ["4", "5"]], [["1", "2", "3", "6"], ["5"]]),
        ] {
            let model = model(posts)
            model.didShowPost(id: onScreen)
            model.takeOut([gone])
            model.persisted.feedState.queue = arrives
            model.applyCropHintsAndHardFilters()
            XCTAssertEqual(model.persisted.feedState.queue.map(\.orderedAssetIDs), held)
            model.publishPersistedState()
            model.didShowPost(id: onScreen == "a" ? "b" : "a", previousID: onScreen)
            XCTAssertEqual(model.persisted.feedState.queue.map(\.orderedAssetIDs), left)
        }
    }

    /// They turned no page after it was deleted, but came back the next day.
    func testANewVisitLetsGoOfADeletedPhotograph() {
        let posts = [post("a", ["1", "2", "3", "6"]), post("b", ["4"]), post("c", ["5"])]
        for (onScreen, gone, left) in [
            ("a", "2", ["1", "3", "4", "5", "6"]), ("b", "4", ["1", "2", "3", "5", "6"]),
        ] {
            let model = model(posts)
            model.didShowPost(id: onScreen)
            model.takeOut([gone])
            XCTAssertEqual(model.persisted.feedState.queue, posts, "it is still on the screen")
            model.beginVisit(lastVisitAt: .now.addingTimeInterval(-30 * 3_600))
            XCTAssertEqual(
                model.persisted.feedState.queue.flatMap(\.orderedAssetIDs).sorted(), left
            )
        }
    }

    func testSeveralChoicesShareOneRefillAfterTheLastCanBeUndone() async throws {
        let posts = ["a", "b", "c", "d"].map { post($0, [$0]) }
        // Without a library the refill is counted and has nothing to rank or
        // to save.
        let model = model(posts) { $0.assets = [] }
        model.hide(post: posts[0], undoLifetime: .milliseconds(1_500))
        try await Task.sleep(for: .milliseconds(700))
        model.neverShowMedia(in: posts[1])
        model.hide(post: posts[2], undoLifetime: .milliseconds(1_500))
        try await Task.sleep(for: .milliseconds(1_100))
        XCTAssertNotNil(model.justHidden, "the second one can still be undone")
        XCTAssertEqual(model.refillCount, 0, "nothing refills under a capsule")
        try await Task.sleep(for: .milliseconds(900))
        XCTAssertNil(model.justHidden)
        XCTAssertEqual(model.refillCount, 1)
    }

    func testAnUndoneHideAsksForNoRefill() async throws {
        let posts = ["a", "b"].map { post($0, [$0]) }
        let model = model(posts) { $0.assets = [] }
        model.hide(post: posts[0], undoLifetime: .milliseconds(300))
        model.undoHide()
        try await Task.sleep(for: .milliseconds(1_400))
        XCTAssertEqual(model.refillCount, 0)
    }

    /// The story that takes a hidden one's place has not been read yet, and
    /// nothing else is running that would read it.
    func testAStoryThatComesInForAHiddenOneIsRead() async {
        let posts = ["a", "b", "c"].map { post($0, [$0]) }
        let model = model(posts) {
            $0.feedState.rulesEpoch = PipelineRules.epoch
            $0.signals["c"]?.textReadLongestSide = nil
        }
        model.photoAuthorization = .authorized
        XCTAssertFalse(model.feedIsWhole)
        await model.rerankCurrentIndex()
        XCTAssertTrue(model.feedIsWhole || model.libraryCheck != nil)
        XCTAssertFalse(model.feedIsWhole, "the test needs one that is unread")
        model.libraryCheck?.cancel()
    }

    /// The refill after the last post was hidden has nothing to show, and nothing runs
    /// that would end a wait.
    func testAfterTheLastPostIsHiddenNobodyWaits() async throws {
        let only = post("only", ["1", "2"])
        let model = model([only]) { $0.feedState.rulesEpoch = PipelineRules.epoch }
        model.photoAuthorization = .authorized
        model.phase = .ready
        model.hide(post: only)
        model.refillTask?.cancel()
        model.justHidden = nil
        // A look at the library ends in between, and finds that there is no feed.
        model.completePassForTesting()
        XCTAssertEqual(model.phase, .emptyLibrary)
        await model.rerankCurrentIndex()
        XCTAssertFalse(model.isIndexing)
        XCTAssertEqual(model.phase, .emptyLibrary)
        XCTAssertEqual(model.emptyFeed, .allHidden)

        // And the way back is open.
        model.showAgain(try XCTUnwrap(model.hiddenItems.first))
        model.refillTask?.cancel()
        await model.rerankCurrentIndex()
        XCTAssertEqual(model.phase, .ready)
        XCTAssertEqual(model.posts.map(\.orderedAssetIDs), [["1", "2"]])
        model.libraryCheck?.cancel()
    }

    /// The refill can bring a post that nobody has read for words yet. Until it is read
    /// the page must not say that every post is hidden.
    func testARefillThatIsStillReadIsWaitedFor() async {
        let only = post("only", ["1"]), next = post("next", ["2"])
        let model = model([only, next]) {
            $0.feedState.rulesEpoch = PipelineRules.epoch
            $0.signals["2"]?.textReadLongestSide = nil
        }
        model.photoAuthorization = .authorized
        model.phase = .ready
        model.hide(post: only)
        model.refillTask?.cancel()
        model.justHidden = nil
        model.completePassForTesting()
        XCTAssertEqual(model.phase, .emptyLibrary)
        await model.rerankCurrentIndex()
        XCTAssertEqual(model.persisted.feedState.queue.map(\.id), ["next"])
        XCTAssertTrue(model.posts.isEmpty, "the test needs one that is unread")
        XCTAssertEqual(model.phase, .indexing)
        XCTAssertNotNil(model.libraryCheck, "a wait that nobody ends")
        model.libraryCheck?.cancel()

        // The pass that was asked for reads it, and its end lets the reader in.
        model.persisted.signals["2"]?.textReadLongestSide = 1_024
        model.unmeasurableAssetIDs = ["2"]
        model.completePassForTesting()
        XCTAssertEqual(model.phase, .ready)
        XCTAssertEqual(model.posts.map(\.id), ["next"])
    }

    /// A pass behind a finished feed can stop while Control Center is open. The wait it
    /// had put up is somebody's again when they are back.
    func testAWaitWithoutAPassIsTakenUpAgain() {
        let model = model([]) { $0.checkpoint.hasDeferredLibraryChange = true }
        model.photoAuthorization = .authorized
        model.phase = .indexing
        XCTAssertNil(model.libraryCheck)
        model.setSceneActive(false)
        model.setSceneActive(true)
        XCTAssertNotNil(model.libraryCheck)
        model.libraryCheck?.cancel()
    }

    /// A pass that has given up still finishes its looks and writes the index. Whoever is
    /// back before that is waiting for the next one.
    func testAWaitIsTakenUpAgainWhileItsPassIsLeaving() async throws {
        let model = model([]) {
            $0.checkpoint.hasDeferredLibraryChange = true
            $0.assets = [AssetRecord(stableID: "1", creationDate: .now)]
        }
        model.photoAuthorization = .authorized
        model.phase = .indexing
        model.launchIndex(reason: .libraryChange)
        // A pass gives up over a photograph, so it knows the library by then.
        while !model.passHasReadTheLibrary { await Task.yield() }
        XCTAssertTrue(model.isIndexing)
        XCTAssertEqual(model.phase, .indexing)
        let leaving = model.indexTask
        let passes = model.passesEnteredThisProcess
        model.setSceneActive(false)
        model.setSceneActive(true)
        model.ensurePassAlive()
        leaving?.cancel()
        await leaving?.value
        for _ in 0..<100 where model.passesEnteredThisProcess == passes {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertGreaterThan(model.passesEnteredThisProcess, passes, "a wait that nobody ends")
        model.libraryCheck?.cancel()
        model.indexTask?.cancel()
    }

    /// A pass that began before a story was hidden tells it again under another id.
    func testAHiddenStoryStaysHiddenUnderAnotherName() async throws {
        let story = post("a", ["1", "2"]), other = post("b", ["2", "3"])
        let model = model([story, other])
        model.phase = .ready
        var made = await model.runPipeline()
        made.state.queue = [post("a-again", ["2", "1"]), other]
        model.hide(post: story)
        model.apply(made)
        XCTAssertEqual(model.persisted.feedState.queue.map(\.id), ["b"])

        model.showAgain(try XCTUnwrap(model.hiddenItems.first))
        XCTAssertEqual(Set(model.persisted.feedState.queue.map(\.id)), ["a", "b"])
        model.applyCropHintsAndHardFilters()
        XCTAssertEqual(model.persisted.feedState.queue.count, 2)
    }

    /// One of the photographs they loved was deleted, and an update tells the others in a post of
    /// another name. It has its heart and its song, and one tap takes the heart back. Where the
    /// photograph may only be out of sight, the heart is on no other post.
    func testAHeartOutlivesADeletedPhotograph() throws {
        let left = post("left", ["1", "2", "3"]), loved = post("loved", ["1", "2", "gone"])
        let model = model([left, post("other", ["1", "4"])]) { state in
            state.feedState.readerChoices.love(loved, at: .now)
            state.feedState.likedPostIDs = ["loved"]
        }
        model.musicLibrary = try MusicLibrary.load()
        let song = try XCTUnwrap(model.musicLibrary?.tracks.last?.id)
        model.persisted.preferences.otherSongs["loved"] = [song]
        for (access, list) in [
            (PHAuthorizationStatus.limited, AppModel.chosenLibrary), (.authorized, AppModel.chosenLibrary),
            (.limited, ""),
        ] {
            // Now, or when the library was listed last.
            model.photoAuthorization = access
            model.persisted.checkpoint.libraryFingerprint = list
            XCTAssertFalse(model.isLiked(left))
        }
        model.photoAuthorization = .authorized
        XCTAssertTrue(model.isLiked(left))
        XCTAssertFalse(model.isLiked(model.posts[1]), "one that is still there is not in it")
        XCTAssertEqual(model.song(for: left)?.id, song)
        XCTAssertEqual(model.persisted.feedState.readerChoices.loved.map(\.post), [loved], "as it was given")
        model.toggleLike(left)
        XCTAssertFalse(model.isLiked(left))
        XCTAssertTrue(model.lovedPosts.isEmpty)
        XCTAssertTrue(model.persisted.feedState.likedPostIDs.isEmpty)
        // A second tap says that it was a slip, and a heart of days later is on what there is now.
        model.toggleLike(left)
        XCTAssertEqual(model.persisted.feedState.readerChoices.loved.map(\.post), [loved])
        XCTAssertTrue(model.isLiked(left))
        model.toggleLike(left)
        model.heartsTakenAway[0].at -= .seconds(120)
        model.toggleLike(left)
        XCTAssertEqual(model.lovedPosts.map(\.id), ["left"])
    }

    /// Hidden twice, because it had come back under another id: shown again once.
    func testAStoryHiddenUnderTwoNamesComesBack() throws {
        let story = post("a", ["1", "2"]), again = post("a-again", ["2", "1"])
        let model = model([again, post("b", ["3"])]) { state in
            state.preferences.hiddenPostIDs = ["a"]
            state.feedState.readerChoices.hide(
                HiddenChoice(post: story, hiddenAt: .now, isStory: true)
            )
        }
        model.hide(post: again)
        XCTAssertEqual(model.hiddenItems.count, 2)
        model.showAgain(try XCTUnwrap(model.hiddenItems.last))
        XCTAssertTrue(model.hiddenItems.isEmpty)
        XCTAssertTrue(model.persisted.preferences.hiddenPostIDs.isEmpty)
        XCTAssertEqual(Set(model.posts.map(\.id)), ["a", "b"])
    }

    /// Asked of every post at every pass, on the thread that also scrolls.
    func testManyHiddenStoriesCostNothing() {
        let hidden = (0..<400).map { post("hidden-\($0)", ["h\($0)"]) }
        let feed = (0..<4_000).map { post("p\($0)", ["a\($0)"]) }
        let model = model(feed) { state in
            for post in hidden {
                state.feedState.readerChoices.hide(
                    HiddenChoice(post: post, hiddenAt: .now, isStory: true)
                )
            }
        }
        let filled = ContinuousClock().measure { model.applyCropHintsAndHardFilters() }
        model.persisted.feedState.readerChoices.hidden = []
        let empty = ContinuousClock().measure { model.applyCropHintsAndHardFilters() }
        print("HIDDEN 400 of 4000: \(filled), none: \(empty)")
        XCTAssertEqual(model.persisted.feedState.queue.count, 4_000)
        XCTAssertLessThan(filled, empty + .milliseconds(250))
    }

    /// The choice is on disk before the feed without the story is. What the feed had
    /// promised of it goes too, or the pages after it would not be held in their place.
    func testAPostLeftOutAtLaunchIsNoLongerPromised() {
        let model = model(["a", "b", "c"].map { post($0, [$0]) }) {
            var reveal = StreamingRevealState()
            reveal.isOpen = true
            reveal.revealedPostIDs = ["a", "b"]
            $0.checkpoint.lastCompletedAt = nil
            $0.feedState.streamingReveal = reveal
            $0.preferences.hiddenPostIDs = ["a"]
        }
        model.leaveOutWhatWasHidden()
        XCTAssertEqual(model.persisted.feedState.streamingReveal?.revealedPostIDs, ["b"])
    }

    /// The choice is on disk before the feed without the story is.
    func testAnAppStoppedRightAfterAChoiceStillHonoursIt() {
        let model = model([post("a", ["1"]), post("b", ["2"]), post("c", ["3"])]) {
            $0.preferences.hiddenPostIDs = ["a"]
            $0.feedState.hiddenAssetIDs = ["2"]
        }
        model.indexNeedsSaving = false
        model.leaveOutWhatWasHidden()
        XCTAssertEqual(model.posts.map(\.id), ["c"])
        XCTAssertTrue(model.indexNeedsSaving)
        model.indexNeedsSaving = false
        model.leaveOutWhatWasHidden()
        XCTAssertFalse(model.indexNeedsSaving, "nothing changed")
    }

    /// The app was ended right after a story was hidden, and comes back with the feed of a
    /// moment earlier, in which one of the hidden photographs stood alone.
    func testAPhotographOfAHiddenStoryDoesNotStandAloneAfterwards() {
        let story = post("story", ["1", "2", "3"]), other = post("other", ["4", "5"])
        let feed = [post("alone", ["1"]), post("two", ["5", "2"]), post("half", ["3", "6"]), post("b", ["7"])]
        func left(_ edit: (inout PersistedReplayState) -> Void = { _ in }) -> AppModel {
            let model = model(feed) { state in
                for hidden in [story, other] {
                    state.preferences.hiddenPostIDs.insert(hidden.id)
                    state.feedState.readerChoices.hide(
                        HiddenChoice(post: hidden, hiddenAt: .now, isStory: true)
                    )
                }
                edit(&state)
            }
            model.leaveOutWhatWasHidden()
            return model
        }
        XCTAssertEqual(left().persisted.feedState.queue.map(\.id), ["half", "b"])
        let loved = left { $0.feedState.readerChoices.love(feed[0], at: .now) }
        XCTAssertEqual(loved.persisted.feedState.queue.map(\.id), ["alone", "half", "b"])

        // Nothing goes from under somebody's eyes.
        let reader = model(feed)
        reader.didShowPost(id: "alone")
        reader.persisted.feedState.readerChoices.hide(
            HiddenChoice(post: story, hiddenAt: .now, isStory: true)
        )
        reader.applyCropHintsAndHardFilters()
        XCTAssertEqual(reader.persisted.feedState.queue.map(\.id), feed.map(\.id))
    }

    /// Part of another hidden story, and asked for by name.
    func testWhatIsShownAgainStaysBesideAHiddenStoryThatHadIt() throws {
        let one = post("one", ["1"]), story = post("story", ["1", "2"])
        for isUndone in [false, true] {
            let model = model([one, story, post("b", ["3"])])
            model.hide(post: story)
            model.hide(post: one)
            if isUndone {
                model.undoHide()
            } else {
                model.showAgain(try XCTUnwrap(model.hiddenItems.first { $0.id == "story:one" }))
            }
            model.applyCropHintsAndHardFilters()
            XCTAssertEqual(Set(model.persisted.feedState.queue.map(\.id)), ["one", "b"])
            XCTAssertEqual(model.hiddenItems.map(\.assetIDs), [["2"]], "and what is left of it is still hidden")
        }
    }

    /// A picture of a hidden post was told in another one since. The post is there again without
    /// it, and no picture stands in two.
    func testWhatIsShownAgainTakesNothingOutOfAnotherPost() throws {
        let model = model([post("a", ["1", "2"]), post("b", ["3", "4", "5"])])
        model.hide(post: model.posts[1])
        model.refillTask?.cancel()
        model.persisted.feedState.queue[0].orderedAssetIDs.append("4")
        model.showAgain(try XCTUnwrap(model.hiddenItems.first))
        XCTAssertEqual(
            Set(model.persisted.feedState.queue.map(\.orderedAssetIDs)), [["1", "2", "4"], ["3", "5"]]
        )
    }

    /// A feed that is still being made. Somebody has turned to these posts of it. The pass
    /// has begun, and stands still.
    private func making(_ posts: [PostSpec], shown: [String]) async -> AppModel {
        let model = model(posts) {
            var reveal = StreamingRevealState()
            reveal.isOpen = true
            reveal.revealedPostIDs = shown
            $0.checkpoint.lastCompletedAt = nil
            $0.feedState.streamingReveal = reveal
            $0.feedState.rulesEpoch = PipelineRules.epoch
            for index in $0.assets.indices {
                let id = $0.assets[index].stableID
                $0.assets[index].pixelWidth = 3_000
                $0.assets[index].pixelHeight = 4_000
                $0.assets[index].hasCameraMetadata = true
                $0.assets[index].creationDate += Double(index) * 9 * 86_400
                $0.signals[id]?.framing = PhotoFraming()
                $0.checkpoint.scoredAssetIDs.insert(id)
            }
        }
        model.photoAuthorization = .authorized
        model.phase = .ready
        let hold = Task { _ = try? await Task.sleep(for: .seconds(600)) }
        model.embeddingLoad = hold
        let pass = Task { await model.indexLibrary(reason: .initial) }
        while !model.isIndexing { await Task.yield() }
        // It waits for the prints. The arrangements of the test do not.
        model.embeddingLoad = nil
        addTeardownBlock { @MainActor in
            model.passGeneration += 1
            pass.cancel()
            hold.cancel()
            await pass.value
        }
        for id in shown { model.didShowPost(id: id) }
        return model
    }

    /// An arrangement that began while the story was hidden does not know that it is back.
    func testAStoryShownAgainDuringTheFirstPassStays() async throws {
        let posts = ["a", "b", "c", "d"].map { post($0, [$0 + "1", $0 + "2"]) }
        for hidden in [[0], [1], [2], [0, 1, 2]] {
            let model = await making(posts, shown: ["a", "b"])
            for index in hidden { model.hide(post: posts[index]) }
            model.justHidden = nil
            // It would look at the photographs of this phone.
            model.refillTask?.cancel()
            let made = await model.rebuiltFeed(
                readingThrough: 8, passGen: model.passGeneration,
                placing: { arranged in
                    XCTAssertFalse(arranged.contains { post in hidden.contains { posts[$0].id == post.id } })
                    for item in model.hiddenItems { model.showAgain(item) }
                    return arranged
                }
            )
            model.apply(try XCTUnwrap(made))
            XCTAssertTrue(model.hiddenItems.isEmpty)
            let queue = Set(model.persisted.feedState.queue.map(\.id))
            XCTAssertTrue(queue.isSuperset(of: hidden.map { posts[$0].id }), "\(hidden): \(queue)")
            model.refillTask?.cancel()
        }
    }

    /// Somebody has turned to it, and reading it says that it is a passport, or a picture
    /// out of a web page. The arrangement leaves it out, and out it stays.
    func testWhatAnArrangementTookOutDoesNotComeBack() async throws {
        for isPassport in [true, false] {
            let model = await making(["a", "b", "c", "d", "e"].map { post($0, [$0]) }, shown: ["a", "b", "c"])
            if isPassport {
                model.persisted.signals["b"]?.recognizedText = [RecognizedTextLine(
                    text: "P<UTOERIKSSON<<ANNA<MARIA<<<<<<<<<<<<<<<<<<<", confidence: 0.9
                )]
                model.clearedAssetIDs.remove("b")
            } else {
                let index = try XCTUnwrap(model.persisted.assets.firstIndex { $0.stableID == "b" })
                model.persisted.assets[index].pixelWidth = 1_200
                model.persisted.assets[index].pixelHeight = 800
                model.persisted.assets[index].hasCameraMetadata = false
                model.rebuildAssetIndex()
            }
            let made = await model.rebuiltFeed(readingThrough: 8, passGen: model.passGeneration)
            model.apply(try XCTUnwrap(made))
            let queue = model.persisted.feedState.queue.map(\.id)
            XCTAssertFalse(queue.contains("b"), "\(isPassport): \(queue)")
            XCTAssertEqual(Array(model.posts.map(\.id).prefix(2)), ["a", "c"], "\(isPassport)")
            model.completePassForTesting()
            XCTAssertTrue(model.feedIsWhole, "and the last page can come")
        }
    }

    /// What is left of it is told by its own days.
    func testAStoryThatComesBackWithoutAPhotographSaysTheDaysOfTheOthers() throws {
        func day(_ year: Int) -> Date {
            Calendar.current.date(from: DateComponents(year: year, month: 6, day: 15, hour: 12))!
        }
        var story = post("a", ["1", "2"])
        story.archetype = .thenAndNow
        story.captionInputs = CaptionInputs(
            startDate: day(2015), endDate: day(2024), season: .summer, assetCount: 2
        )
        let model = model([story, post("b", ["3"])]) { state in
            state.assets[0].creationDate = day(2015)
            state.assets[1].creationDate = day(2024)
        }
        XCTAssertTrue(story.caption().date.contains("2015"))
        model.hide(post: story)
        model.persisted.assets.removeAll { $0.stableID == "1" }
        model.rebuildAssetIndex()
        model.showAgain(try XCTUnwrap(model.hiddenItems.first))
        let back = try XCTUnwrap(model.persisted.feedState.queue.first { $0.id == "a" })
        XCTAssertEqual(back.orderedAssetIDs, ["2"])
        XCTAssertFalse(back.caption().date.contains("2015"), back.caption().date)
        XCTAssertTrue(back.caption().date.contains("2024"), back.caption().date)
    }

    // MARK: Settings

    func testShowAgainBringsAStoryBackIntoTheFeed() throws {
        let posts = ["a", "b", "c"].map { post($0, [$0]) }
        let model = model(posts)
        model.hide(post: posts[2])
        let item = try XCTUnwrap(model.hiddenItems.first)
        XCTAssertEqual(item.title, "A place")
        model.showAgain(item)
        XCTAssertTrue(model.hiddenItems.isEmpty)
        XCTAssertEqual(Set(model.posts.map(\.id)), ["a", "b", "c"])
        XCTAssertNil(model.justHidden)
    }

    func testShowAgainKeepsAPhotoThatAnotherChoiceHides() throws {
        let one = post("a", ["1", "2"]), two = post("b", ["2", "3"])
        let model = model([one, two])
        model.neverShowMedia(in: one)
        XCTAssertTrue(model.posts.isEmpty, "every story with one of the photos goes")
        model.neverShowMedia(in: two)
        XCTAssertEqual(model.hiddenItems.map(\.isStory), [false, false])
        model.showAgain(try XCTUnwrap(model.hiddenItems.last))
        XCTAssertEqual(model.persisted.feedState.hiddenAssetIDs, ["2", "3"])
        model.showAllHiddenAgain()
        XCTAssertTrue(model.persisted.feedState.hiddenAssetIDs.isEmpty)
        XCTAssertTrue(model.hiddenItems.isEmpty)
    }

    /// With access to some photographs only, the list and its question name those. What is
    /// out of reach stays hidden, for when it is within reach again.
    func testUnhideAllLeavesWhatIsNotInTheList() {
        let posts = ["a", "b", "c", "d"].map { post($0, [$0]) }
        let model = model(posts) { $0.feedState.hiddenAssetIDs = ["d", "old"] }
        model.hide(post: posts[0])
        model.hide(post: posts[1])
        model.neverShowMedia(in: posts[2])
        let all = model.persisted.assets
        model.persisted.assets.removeAll { ["b", "c"].contains($0.stableID) }
        model.rebuildAssetIndex()
        XCTAssertEqual(model.hiddenItems.count, 2)
        model.showAllHiddenAgain()
        XCTAssertTrue(model.hiddenItems.isEmpty)
        XCTAssertTrue(model.persisted.feedState.queue.contains { $0.id == "a" })

        model.persisted.assets = all
        model.rebuildAssetIndex()
        XCTAssertEqual(Set(model.hiddenItems.flatMap(\.assetIDs)), ["b", "c"])
        XCTAssertEqual(model.persisted.preferences.hiddenPostIDs, ["b"])
        XCTAssertEqual(model.persisted.feedState.hiddenAssetIDs, ["c", "old"])
    }

    /// Two photographs that are never to be shown, and one of them out of reach. The list
    /// offers the other.
    func testAPhotographOutOfReachStaysHiddenWhenTheOneBesideItIsShown() throws {
        for isAll in [false, true] {
            let posts = [post("a", ["1", "2"]), post("b", ["3"])]
            let model = model(posts)
            model.neverShowMedia(in: posts[0])
            let all = model.persisted.assets
            model.persisted.assets.removeAll { $0.stableID == "2" }
            model.rebuildAssetIndex()
            XCTAssertEqual(model.hiddenItems.map(\.assetIDs), [["1"]])
            if isAll { model.showAllHiddenAgain() } else { model.showAgain(try XCTUnwrap(model.hiddenItems.first)) }
            XCTAssertTrue(model.hiddenItems.isEmpty)
            XCTAssertEqual(model.persisted.feedState.hiddenAssetIDs, ["2"])
            XCTAssertEqual(Set(model.persisted.feedState.queue.map(\.orderedAssetIDs)), [["1"], ["3"]])

            // Within reach again it is in the list, and comes when it is asked for.
            model.persisted.assets = all
            model.rebuildAssetIndex()
            XCTAssertEqual(model.hiddenItems.map(\.assetIDs), [["2"]])
            model.showAgain(try XCTUnwrap(model.hiddenItems.first))
            XCTAssertTrue(model.persisted.feedState.hiddenAssetIDs.isEmpty)
            XCTAssertEqual(Set(model.persisted.feedState.queue.flatMap(\.orderedAssetIDs)), ["1", "2", "3"])
        }
    }

    /// Every post is hidden, and the hearts are where they always are.
    func testAnEmptyFeedLeadsToTheLovedPosts() async throws {
        let only = post("only", ["1", "2"])
        let model = model([only])
        let size = ReplayStyle.glass
        /// The middle dot of the menu, at the end of the line with the name of the app.
        func menu() async throws -> Double {
            let page = try await PageSnapshot.of(
                EmptyFeedView(showSettings: {}).environment(model),
                size: CGSize(width: size.width, height: size.height)
            )
            let glass = 2 * ReplayStyle.button - ReplayStyle.capsule.width
            return page.colour(
                x: size.width - ReplayStyle.margin - ReplayStyle.button / 2 + glass / 2,
                y: ReplayStyle.wordmarkCentre
            ).green
        }
        model.hide(post: only)
        let without = try await menu()
        XCTAssertLessThan(without, 0.5, "nothing is loved")
        model.persisted.feedState.readerChoices.love(only, at: .now)
        model.publishPersistedState()
        let with = try await menu()
        XCTAssertGreaterThan(with, 0.7)
    }

    /// A post that was put together from others, or took pictures in, goes by its parts. The
    /// photograph that is out of reach is in one of them, and stays hidden.
    func testAJoinedPostComesBackWithoutThePhotographOutOfReach() throws {
        for parts in [[["1", "2"], ["3"]], [["1", "2"]], [["1", "2", "3"]]] {
            var joined = post("a", ["1", "2", "3"])
            joined.madeOf = parts.enumerated().map { post("p\($0)", $1) }
            let model = model([joined, post("b", ["9"])])
            model.neverShowMedia(in: joined)
            model.persisted.assets.removeAll { $0.stableID == "2" }
            model.rebuildAssetIndex()
            model.showAgain(try XCTUnwrap(model.hiddenItems.first))
            XCTAssertEqual(
                Set(model.persisted.feedState.queue.flatMap(\.orderedAssetIDs)), ["1", "3", "9"], "\(parts)"
            )
            XCTAssertEqual(model.persisted.feedState.hiddenAssetIDs, ["2"])
        }
    }

    /// In the feed such a post goes. In Loved it stays, and says when its photograph was taken.
    func testALovedPostSaysWhenWhatIsLeftOfItWasTaken() throws {
        func day(_ year: Int) -> Date {
            Calendar.current.date(from: DateComponents(year: year, month: 6, day: 15, hour: 12))!
        }
        var story = post("a", ["1", "2"])
        story.archetype = .thenAndNow
        story.captionInputs = CaptionInputs(startDate: day(2015), endDate: day(2024), season: .summer, assetCount: 2)
        let model = model([story, post("b", ["3"])]) { state in
            state.assets[0].creationDate = day(2015)
            state.assets[1].creationDate = day(2024)
        }
        model.toggleLike(story)
        model.persisted.feedState.queue.removeAll { $0.id == "a" }
        model.publishPersistedState()
        XCTAssertTrue(try XCTUnwrap(model.lovedPosts.first).caption().date.contains("2015"))
        model.persisted.assets.removeAll { $0.stableID == "1" }
        model.rebuildAssetIndex()
        model.publishPersistedState()
        let left = try XCTUnwrap(model.lovedPosts.first)
        XCTAssertEqual(left.orderedAssetIDs, ["2"])
        XCTAssertFalse(left.caption().date.contains("2015"), left.caption().date)
        XCTAssertTrue(left.caption().date.contains("2024"), left.caption().date)
    }

    func testPhotosHiddenByAnEarlierVersionAreListed() throws {
        let model = model([post("a", ["1", "2"])]) {
            $0.feedState.hiddenAssetIDs = ["1", "2"]
        }
        let item = try XCTUnwrap(model.hiddenItems.first)
        XCTAssertEqual(item.assetIDs.count, 2)
        XCTAssertEqual(item.title, "", "no place is known, so none is made up")
        XCTAssertFalse(item.dateText.isEmpty)
        model.showAgain(item)
        XCTAssertTrue(model.hiddenItems.isEmpty)
        XCTAssertTrue(model.persisted.feedState.hiddenAssetIDs.isEmpty)
    }

    // MARK: Words

    func testNeverShowSaysTheTrueNumberAndNoun() {
        XCTAssertEqual(
            NeverShowWording(photos: 12, videos: 0).question,
            "Never show these 12 photos?"
        )
        XCTAssertEqual(
            NeverShowWording(photos: 1, videos: 0).question, "Never show this photo?"
        )
        XCTAssertEqual(
            NeverShowWording(photos: 0, videos: 1).question, "Never show this video?"
        )
        XCTAssertEqual(
            NeverShowWording(photos: 3, videos: 2).question,
            "Never show these 5 photos and videos?"
        )
        let mixed = post("a", ["1", "2"])
        XCTAssertEqual(
            model([mixed], videos: ["2"]).neverShowWording(for: mixed).question,
            "Never show these 2 photos and videos?"
        )
    }

    // MARK: Pinch

    func testAPinchKeepsThePointUnderTheFingersAndNeverShowsAnEdge() {
        let zoom = PinchZoom(
            pageSize: CGSize(width: 400, height: 800), start: CGPoint(x: 50, y: -100)
        )
        let doubled = zoom.transform(scale: 2, fingers: CGPoint(x: 50, y: -100))
        XCTAssertEqual(doubled.m11, 2)
        XCTAssertEqual(2 * 50 + doubled.m41, 50)
        XCTAssertEqual(2 * -100 + doubled.m42, -100)

        let dragged = zoom.transform(scale: 2, fingers: CGPoint(x: 900, y: 0))
        XCTAssertEqual(dragged.m41, 200, "stops at the photograph's own edge")
        XCTAssertEqual(zoom.transform(scale: 9, fingers: .zero).m11, PinchZoom.limit)
        XCTAssertTrue(CATransform3DIsIdentity(
            zoom.transform(scale: 0.5, fingers: CGPoint(x: 200, y: 0))
        ))
    }
}
#endif
