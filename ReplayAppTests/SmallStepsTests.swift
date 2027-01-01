#if DEBUG
import AVFoundation
import ReplayCore
import SwiftUI
import UIKit
import XCTest
@testable import Replay

/// Small steps that went wrong: where a post opens, what counts as read, a feed that
/// changes under a finger, and a hint nobody saw.
@MainActor
final class SmallStepsTests: XCTestCase {
    private var before: [String: Any] = [:]
    private static let lessons = [
        FeedLesson.hasTurnedAPageKey, FeedLesson.hasTurnedSidewaysKey, FeedLesson.hasHeldKey,
        FeedLesson.hasBroughtTheTopKey, FeedLesson.hasSeenAPlaceKey,
    ]
    private static let keys = lessons
        + [
            AppModel.resumePostIDDefaultsKey, AppModel.lastActiveAtDefaultsKey,
            AppModel.resumePageDefaultsKey, AppModel.openingDefaultsKey,
        ]

    override func setUp() async throws {
        PretendPhone.removeLibraryFile()
        for key in Self.keys { before[key] = UserDefaults.standard.object(forKey: key) }
        for key in Self.lessons { FeedLesson.learnt(key) }
        UserDefaults.standard.set("", forKey: AppModel.resumePostIDDefaultsKey)
        for key in [AppModel.resumePageDefaultsKey, AppModel.openingDefaultsKey] {
            UserDefaults.standard.removeObject(forKey: key)
        }
        Drag.isOn = false
    }

    override func tearDown() async throws {
        Drag.isOn = false
        for key in Self.keys { UserDefaults.standard.set(before[key], forKey: key) }
        PhoneState.tell()
        PretendPhone.removeLibraryFile()
    }

    // MARK: Read or not

    func testTheFirstPostOfAGrowingFeedIsReadWhenThePageIsTurned() {
        let model = model(story(4), finished: false)
        model.didShowPost(id: "p0", activation: .automatic)
        XCTAssertEqual(read(model), [], "it put itself there a moment ago")
        model.didShowPost(id: "p1", previousID: "p0", activation: .readerTurn)
        XCTAssertEqual(read(model), ["p0", "p1"])
    }

    /// Somebody looks at the first post, turns no page, and closes the app.
    func testAPostThatStoodInFrontForAMomentIsRead() async throws {
        let model = model(story(4), finished: false)
        let window = try open(model)
        let isThere = try await until { model.onScreenPostID == "p0" }
        XCTAssertTrue(isThere)
        let isRead = try await until { self.read(model) == ["p0"] }
        XCTAssertTrue(isRead)
        XCTAssertEqual(model.persisted.feedState.streamingReveal?.seenDepth, 0, "and moves nothing")
        window.isHidden = true
    }

    /// A small library: all of it has been looked at while the earth still flew to the
    /// first post. Somebody looks at that one, turns no page, and closes the app.
    func testTheFirstPostIsReadWhenThePassEndsDuringTheFlight() async throws {
        let model = model(story(4), finished: false)
        model.isArriving = true
        let window = try open(model)
        let isThere = try await until { model.onScreenPostID == "p0" }
        XCTAssertTrue(isThere)
        model.persisted.checkpoint.lastCompletedAt = .now
        model.persisted.feedState.streamingReveal = nil
        model.publishPersistedState()
        try await Task.sleep(for: .milliseconds(1_500))
        XCTAssertEqual(read(model), [], "nobody has seen it behind the earth")
        model.land()
        let isRead = try await until(4) { self.read(model) == ["p0"] }
        XCTAssertTrue(isRead)
        window.isHidden = true
    }

    /// The app was in memory over night and the library is not looked through yet.
    func testTheNextDayGoesOnBelowWhatWasReadInAGrowingFeed() async throws {
        let model = model(story(8), finished: false)
        let window = try open(model)
        let isThere = try await until { model.onScreenPostID == "p0" }
        XCTAssertTrue(isThere)
        for page in 1...3 { try await turn(to: page, in: window, of: model) }
        let order = model.posts.map(\.id)
        model.beginVisitIfDue(lastVisitAt: .now.addingTimeInterval(-3_600))
        XCTAssertEqual(model.visitNumber, 0, "an hour is no new visit")

        model.beginVisitIfDue(lastVisitAt: .now.addingTimeInterval(-24 * 3_600))
        let goesOn = try await until { model.onScreenPostID == "p4" }
        XCTAssertTrue(goesOn, "opened at \(model.onScreenPostID ?? "nothing")")
        let stands = try await until { self.page(in: window) == 4 }
        XCTAssertTrue(stands)
        XCTAssertEqual(model.posts.map(\.id), order, "the feed keeps its order")
    }

    /// The app was ended, and the whole of it is opened again on the second day.
    func testTheSecondDayOfAnUnfinishedLibraryBeginsWithSomethingUnread() async throws {
        let records = await PhotoLibraryAdapter().fetchMetadata()
            .filter { $0.mediaType == .photo && !$0.isScreenshot }
        try XCTSkipIf(records.count < 700, "only over a folder of photographs")
        let days = Dictionary(grouping: records) { Calendar.current.startOfDay(for: $0.creationDate) }
            .sorted { ($0.value.count, $0.key) > ($1.value.count, $1.key) }
        let phone = try PretendPhone()
        phone.readsNothing = true
        phone.inLibrary = Set(
            days.flatMap { $0.value.sorted { $0.stableID < $1.stableID } }.prefix(700).map(\.stableID)
        )
        phone.writeLibrary()
        PhoneState.tell(["REPLAY_PACE": "40", "REPLAY_HEAT": "nominal,7:critical"])
        await phone.open()
        let hasAFeed = try await until(90) { phone.look(); return phone.page != nil }
        XCTAssertTrue(hasAFeed)
        phone.swipe(by: 1)
        let order = phone.posts.map(\.id), seen = Set(order.prefix(2))
        XCTAssertGreaterThan(order.count, 2)
        PhoneState.tell(["REPLAY_HEAT": "critical"])
        await phone.leave()
        try await phone.end()
        phone.pass(hours: 24)

        await phone.open()
        let isBack = try await until(60) { phone.look(); return phone.page != nil }
        XCTAssertTrue(isBack)
        XCTAssertFalse(phone.model.firstPassComplete)
        XCTAssertEqual(Array(phone.posts.map(\.id).prefix(order.count)), order, "the same order")
        XCTAssertFalse(seen.contains(try XCTUnwrap(phone.page)), "it begins with what was read")
        XCTAssertEqual(phone.page, order[2])
        try await phone.end()
    }

    // MARK: A feed that changes under a finger

    /// The page a finger has begun to uncover is promised like one that was reached.
    func testThePostSomebodySwipesToIsTheirsWhenThePageMoves() async throws {
        let model = model(story(14), finished: false, promised: 9)
        let window = try open(model)
        try await turn(to: 8, in: window, of: model)
        XCTAssertEqual(promised(model), (0..<9).map { "p\($0)" })
        let feed = try XCTUnwrap(pager(in: window))
        Drag.isOn = true
        feed.delegate?.scrollViewWillBeginDragging?(feed)
        feed.contentOffset.y = feed.bounds.height * 8.1
        XCTAssertEqual(promised(model).last, "p9")
        XCTAssertFalse(promised(model).contains("p10"))
    }

    /// Somebody stands at the loading page and goes on swiping. The post that comes takes its
    /// place, and neither the swipe under way nor one that follows at once sweeps it past.
    func testASwipeUnderWayDoesNotTakeAwayThePostThatCame() async throws {
        for isSwiping in [true, false] {
            let model = model(story(4), finished: false, promised: 3)
            let whole = model.persisted.feedState.queue
            model.persisted.feedState.queue.removeLast()
            model.publishPersistedState()
            let window = try open(model)
            try await turn(to: 2, in: window, of: model)
            let feed = try XCTUnwrap(pager(in: window)), card = feed.bounds.height * 3
            feed.contentOffset.y = card
            feed.delegate?.scrollViewDidEndDecelerating?(feed)
            XCTAssertTrue(model.readerIsAtTheEnd)

            // A finger has pulled the page up a little, and is still down.
            if isSwiping { feed.contentOffset.y = card + 60 }
            Drag.isOn = isSwiping
            model.persisted.feedState.queue = whole
            model.publishPersistedState()
            let isHeld = try await until { !feed.panGestureRecognizer.isEnabled }
            XCTAssertTrue(isHeld, "no swipe takes it away, swiping \(isSwiping)")
            XCTAssertEqual(feed.contentOffset.y, card, accuracy: 0.5)
            Drag.isOn = false
            let isShown = try await until { model.onScreenPostID == "p3" }
            XCTAssertTrue(isShown, "swiping \(isSwiping)")
            let mayGoOn = try await until { feed.panGestureRecognizer.isEnabled }
            XCTAssertTrue(mayGoOn, "and the next one turns the page")
            XCTAssertEqual(page(in: window), 3)
            window.isHidden = true
        }
    }

    /// Whoever goes back from the loading page to the last post does not wait any more, and
    /// resting there is no hurry.
    func testWhoeverGoesBackFromTheLoadingPageIsNotWaiting() async throws {
        let model = model(story(4), finished: false, promised: 3)
        model.persisted.feedState.queue.removeLast()
        model.publishPersistedState()
        let window = try open(model)
        try await turn(to: 1, in: window, of: model)
        try await turn(to: 2, in: window, of: model)
        let feed = try XCTUnwrap(pager(in: window)), page = feed.bounds.height
        feed.contentOffset.y = page * 3
        feed.delegate?.scrollViewDidEndDecelerating?(feed)
        XCTAssertTrue(model.readerIsAtTheEnd)
        feed.contentOffset.y = page * 2
        feed.delegate?.scrollViewDidEndDecelerating?(feed)
        XCTAssertFalse(model.readerIsAtTheEnd)
        XCTAssertEqual(model.onScreenPostID, model.posts.last?.id)
    }

    /// Whoever passes the time among their loved posts still waits at the end of the feed: the
    /// phone stays awake, and the next posts are made for somebody in a hurry.
    func testWhoeverTurnsLovedPostsStillWaitsAtTheLoadingPage() async throws {
        let model = model(story(4), finished: false, promised: 3)
        model.persisted.feedState.queue.removeLast()
        model.publishPersistedState()
        let window = try open(model)
        try await turn(to: 1, in: window, of: model)
        try await turn(to: 2, in: window, of: model)
        let feed = try XCTUnwrap(pager(in: window))
        feed.contentOffset.y = feed.bounds.height * 3
        feed.delegate?.scrollViewDidEndDecelerating?(feed)
        XCTAssertTrue(model.readerIsAtTheEnd)
        model.lovedShelf = Array(model.posts.prefix(2))
        let isOpen = try await until {
            self.pagers(in: window).contains { $0 !== feed && $0.contentSize.height > 1 }
        }
        XCTAssertTrue(isOpen)
        let loved = try XCTUnwrap(pagers(in: window).first { $0 !== feed })
        loved.contentOffset.y = loved.bounds.height
        loved.delegate?.scrollViewDidEndDecelerating?(loved)
        XCTAssertTrue(model.readerIsAtTheEnd)
        model.lovedShelf = nil
        XCTAssertTrue(model.readerIsAtTheEnd)
    }

    /// Whoever pulls the last post back into sight at that moment is on their way to it.
    func testWhoeverTurnsBackFromTheLoadingPageGoesBack() async throws {
        let model = model(story(4), finished: false, promised: 3)
        let whole = model.persisted.feedState.queue
        model.persisted.feedState.queue.removeLast()
        model.publishPersistedState()
        let window = try open(model)
        try await turn(to: 2, in: window, of: model)
        let feed = try XCTUnwrap(pager(in: window)), back = feed.bounds.height * 2.8
        feed.contentOffset.y = back
        Drag.isOn = true
        model.persisted.feedState.queue = whole
        model.publishPersistedState()
        let hasCome = try await until { feed.numberOfItems(inSection: 0) == 5 }
        XCTAssertTrue(hasCome)
        XCTAssertEqual(feed.contentOffset.y, back, accuracy: 0.5)
        XCTAssertTrue(feed.panGestureRecognizer.isEnabled)
    }

    /// All the same it was gone when the page landed: a rebuild was in place a moment before
    /// the finger moved. Where they landed is where they are.
    func testWhereAPageLandsIsWhereTheReaderIs() async throws {
        let model = model(story(14), finished: false, promised: 9)
        let window = try open(model)
        try await turn(to: 8, in: window, of: model)
        let feed = try XCTUnwrap(pager(in: window)), height = feed.bounds.height
        Drag.isOn = true
        feed.delegate?.scrollViewWillBeginDragging?(feed)
        feed.contentOffset.y = height * 8.4
        model.persisted.feedState.queue = story(9) + ["x1", "x2", "p10", "p11", "p12"].map { post($0) }
        model.publishPersistedState()
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertEqual(feed.numberOfItems(inSection: 0), 15, "nothing moves under the finger")
        feed.contentOffset.y = height * 9
        Drag.isOn = false
        feed.delegate?.scrollViewDidEndDecelerating?(feed)

        let landed = try await until { model.onScreenPostID == "x1" }
        XCTAssertTrue(landed, "the song, the clip and the menu are about \(model.onScreenPostID ?? "nothing")")
        XCTAssertEqual(page(in: window), 9)
        // The next change of the feed throws nobody to the top.
        model.persisted.feedState.queue.append(post("x3"))
        model.publishPersistedState()
        try await Task.sleep(for: .milliseconds(600))
        XCTAssertEqual(page(in: window), 9)
        XCTAssertEqual(model.onScreenPostID, "x1")
    }

    /// Somebody flicks on and on, and no page comes to rest. The next swipe goes along the feed as
    /// it is now, or what stands between would be counted as seen.
    func testWhoeverFlicksOnGoesAlongTheNewFeed() async throws {
        let model = model(story(14), finished: false, promised: 9)
        let window = try open(model)
        try await turn(to: 8, in: window, of: model)
        let feed = try XCTUnwrap(pager(in: window)), height = feed.bounds.height
        Drag.isOn = true
        feed.delegate?.scrollViewWillBeginDragging?(feed)
        feed.contentOffset.y = height * 8.4
        // The one after the next stands further down now.
        model.persisted.feedState.queue = story(10) + ["x1", "x2", "x3", "p10", "p11"].map { post($0) }
        model.publishPersistedState()
        let isTheirs = try await until { feed.numberOfItems(inSection: 0) == 16 }
        XCTAssertTrue(isTheirs)
        XCTAssertEqual(feed.contentOffset.y, height * 8.4, accuracy: 0.5, "nothing moves under the finger")

        feed.delegate?.scrollViewWillBeginDragging?(feed)
        feed.contentOffset.y = height * 9.2
        XCTAssertEqual(promised(model), (0..<10).map { "p\($0)" } + ["x1"])
        feed.contentOffset.y = height * 10
        Drag.isOn = false
        feed.delegate?.scrollViewDidEndDecelerating?(feed)
        let hasLanded = try await until { model.onScreenPostID == "x1" }
        XCTAssertTrue(hasLanded)
        XCTAssertEqual(page(in: window), 10)
    }

    /// The photograph is in the post above as well, and both go.
    func testNeverShowGoesToThePostThatCameNext() async throws {
        var posts = story(5)
        posts[1] = post("p1", ["same", "one"])
        posts[2] = post("p2", ["same", "two"])
        let model = model(posts)
        let window = try open(model)
        try await turn(to: 2, in: window, of: model)
        model.neverShowMedia(in: posts[2])
        let goesOn = try await until { model.onScreenPostID == "p3" }
        XCTAssertTrue(goesOn, "at \(model.onScreenPostID ?? "nothing")")
        let stands = try await until { self.page(in: window) == 1 }
        XCTAssertTrue(stands)
        XCTAssertEqual(UserDefaults.standard.string(forKey: AppModel.resumePostIDDefaultsKey), "p3")
    }

    func testWhoeverLosesAPostGoesOnBehindTheOneAbove() {
        let old = ["a", "b", "c", "d"]
        func place(_ id: String, _ new: [String]) -> Int? {
            FeedPagerRules.place(of: id, in: old, now: new)
        }
        XCTAssertEqual(place("c", ["a", "d"]), 1, "the one above left as well")
        XCTAssertEqual(place("c", ["a", "b", "x", "d"]), 2, "a rebuild put another there")
        XCTAssertEqual(place("a", ["b", "c", "d"]), 0)
        XCTAssertEqual(place("d", ["a", "b", "c"]), 2, "the last one")
        XCTAssertNil(place("d", []))
        XCTAssertNil(place("unknown", ["a"]))
    }

    /// The post above leaves, and the one they read moves up a number. Nobody went back.
    func testTheTopStaysAwayWhenAPostAboveLeaves() async throws {
        let model = model(story(6))
        let window = try open(model)
        try await turn(to: 3, in: window, of: model)
        let look = try XCTUnwrap(look(in: window))
        look.leaveTop()
        UserDefaults.standard.set(false, forKey: FeedLesson.hasBroughtTheTopKey)
        model.persisted.feedState.queue.remove(at: 1)
        model.publishPersistedState()
        let moved = try await until { self.page(in: window) == 2 }
        XCTAssertTrue(moved)
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(model.onScreenPostID, "p3")
        XCTAssertFalse(look.showsTop)
        XCTAssertFalse(UserDefaults.standard.bool(forKey: FeedLesson.hasBroughtTheTopKey))
        // Somebody who does go back brings it.
        try await turn(to: 1, in: window, of: model)
        XCTAssertTrue(look.showsTop)
    }

    // MARK: Where a post and the feed open

    func testANewVisitOpensEveryPostOnItsFirstPage() {
        let model = model(story(4))
        model.recordCarouselPage(2, for: "p1")
        model.beginVisitIfDue(lastVisitAt: .now.addingTimeInterval(-3_600))
        XCTAssertEqual(model.carouselPage(for: "p1"), 2, "within a visit it keeps its page")
        model.beginVisitIfDue(lastVisitAt: .now.addingTimeInterval(-7 * 3_600))
        XCTAssertEqual(model.carouselPage(for: "p1"), 0)
    }

    /// They are at the ninth picture of an evening, go to a message, and iOS ends the app.
    func testANewStartOpensThePostOnThePageTheyWereAt() {
        let place = AppModel.resumePostIDDefaultsKey
        let model = model(story(4))
        model.didShowPost(id: "p1")
        UserDefaults.standard.set("p1", forKey: place)
        model.recordCarouselPage(2, for: "p1")
        XCTAssertEqual(self.model(story(4)).carouselPage(for: "p1"), 2)
        // The page belongs to the post they are at, and to no other.
        model.didShowPost(id: "p2", previousID: "p1")
        UserDefaults.standard.set("p2", forKey: place)
        let again = self.model(story(4))
        XCTAssertEqual([again.carouselPage(for: "p1"), again.carouselPage(for: "p2")], [0, 0])
        // And going back to the first page is kept like any other.
        model.recordCarouselPage(1, for: "p2")
        model.recordCarouselPage(0, for: "p2")
        XCTAssertEqual(self.model(story(4)).carouselPage(for: "p2"), 0)
    }

    func testStartingOverForgetsThePagesOfTheFeedBefore() async {
        let model = model(story(4))
        model.recordCarouselPage(2, for: "p1")
        await model.startOverFromScratch()
        XCTAssertEqual(model.carouselPage(for: "p1"), 0)
    }

    func testAfterBackToTheTopTheNextLaunchOpensThere() async throws {
        let model = model(story(8))
        let window = try open(model)
        try await turn(to: 5, in: window, of: model)
        let place = { UserDefaults.standard.string(forKey: AppModel.resumePostIDDefaultsKey) }
        XCTAssertEqual(place(), "p5")
        model.requestBackToTop()
        let isThere = try await until { self.page(in: window) == 0 && model.onScreenPostID == "p0" }
        XCTAssertTrue(isThere)
        XCTAssertEqual(place(), "p0")
    }

    /// Flicked sideways, and home in the same moment.
    func testLeavingWhileAPageOfAPostTurnsLandsOnAPage() async throws {
        let long = post("long", (0..<8).map { "l\($0)" })
        let model = model([long] + story(2))
        XCTAssertGreaterThan(model.plannedPages(for: long).count, 2)
        let window = try open(model)
        var pages: UIScrollView?
        let isThere = try await until { pages = self.carousel(in: window); return pages != nil }
        XCTAssertTrue(isThere)
        try await Task.sleep(for: .milliseconds(500))
        let turning = try XCTUnwrap(pages), width = turning.bounds.width
        // The page is told that a finger drags it, or it does not follow.
        turning.delegate?.scrollViewWillBeginDragging?(turning)
        turning.contentOffset.x = width * 1.4
        let isKnown = try await until { model.carouselPage(for: "long") == 1 }
        XCTAssertTrue(isKnown)
        NotificationCenter.default.post(
            name: UIApplication.didEnterBackgroundNotification, object: nil
        )
        XCTAssertEqual(turning.contentOffset.x, width, accuracy: 0.5)
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertEqual(turning.contentOffset.x, width, accuracy: 0.5)
        XCTAssertEqual(model.carouselPage(for: "long"), 1, "and share is about that page")
    }

    // MARK: Hints

    func testAHintIsLearntWhenItHasBeenRead() async throws {
        let model = model(story(8))
        let window = try open(model)
        try await turn(to: 5, in: window, of: model)
        let look = try XCTUnwrap(look(in: window))
        look.leaveTop()
        let knows = { UserDefaults.standard.bool(forKey: FeedLesson.hasSeenAPlaceKey) }
        UserDefaults.standard.set(false, forKey: FeedLesson.hasSeenAPlaceKey)

        // Settings over the feed. Any sheet is the same to it.
        let root = try XCTUnwrap(keyWindow?.rootViewController)
        let sheet = UIViewController()
        await withCheckedContinuation { done in
            root.present(sheet, animated: false) { done.resume() }
        }
        try await turn(to: 6, in: window, of: model)
        try await Task.sleep(for: .seconds(5))
        XCTAssertNil(look.messages.current, "nothing is said under a sheet")
        XCTAssertFalse(knows())
        await withCheckedContinuation { done in
            root.dismiss(animated: false) { done.resume() }
        }
        let isSaid = try await until { look.messages.current == .place }
        XCTAssertTrue(isSaid, "it comes when the feed is back")
        XCTAssertFalse(knows(), "it has only just begun to stand there")
        let isLearnt = try await until(3) { knows() }
        XCTAssertTrue(isLearnt)
    }

    // MARK: Loved and the earth

    func testADeletedPhotographLeavesAnOpenLovedAtOnce() async throws {
        let posts = story(4)
        let model = model(posts)
        model.toggleLike(posts[0])
        model.toggleLike(posts[1])
        let window = try open(model)
        model.lovedShelf = model.lovedPosts
        XCTAssertEqual(model.lovedShelf?.map(\.id), ["p1", "p0"])
        let isOpen = try await until { self.pagers(in: window).count == 2 }
        XCTAssertTrue(isOpen)

        // A heart taken away in here stays until they leave.
        model.toggleLike(posts[0])
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertEqual(model.lovedShelf?.map(\.id), ["p1", "p0"])
        model.persisted.assets.removeAll { $0.stableID.hasPrefix("p1-") }
        model.rebuildAssetIndex()
        model.publishPersistedState()
        let isGone = try await until { model.lovedShelf?.map(\.id) == ["p0"] }
        XCTAssertTrue(isGone)
    }

    /// The words stand over the post in Loved, can be pressed there, and leave with it.
    func testAHeartTakenAwayInLovedCanBeGivenBackThere() async throws {
        let posts = story(3)
        let model = model(posts)
        posts.prefix(2).forEach { model.toggleLike($0) }
        let window = try open(model)
        model.lovedShelf = model.lovedPosts
        var loved: PagerState?
        let isOpen = try await until {
            loved = self.pagers(in: window).lazy.compactMap(self.state).first { $0.kind == .loved }
            return loved?.front?.id == "p1"
        }
        XCTAssertTrue(isOpen)
        let look = try XCTUnwrap(look(in: window))
        try await Task.sleep(for: .milliseconds(500))
        model.toggleLike(posts[1])
        let isSaid = try await until(3) { loved?.messageFrame != nil }
        XCTAssertTrue(isSaid)
        look.messages.answered = .unloved
        let isBack = try await until(3) { model.isLiked(posts[1]) }
        XCTAssertTrue(isBack)

        model.toggleLike(posts[1])
        let isSaidAgain = try await until(3) { look.messages.current == .unloved }
        XCTAssertTrue(isSaidAgain)
        model.lovedShelf = nil
        let isGone = try await until(2) { look.messages.current == nil }
        XCTAssertTrue(isGone)
    }

    /// The name was tapped while "Post hidden" stood there, and that one went first.
    func testBackAtTheTopIsNotSaidFurtherDown() async throws {
        let model = model(story(8))
        let window = try open(model)
        try await turn(to: 5, in: window, of: model)
        let look = try XCTUnwrap(look(in: window))
        func goUp() async throws {
            look.messages.say(.wentUp)
            model.requestBackToTop()
            let isUp = try await until { model.onScreenPostID == "p0" }
            XCTAssertTrue(isUp)
        }
        model.hide(post: model.posts[5], undoLifetime: .seconds(60))
        let isSaid = try await until { look.messages.current == .hidden }
        XCTAssertTrue(isSaid)
        try await goUp()
        look.messages.answered = .hidden
        let isBack = try await until { model.onScreenPostID == "p5" }
        XCTAssertTrue(isBack)
        XCTAssertNil(look.messages.current)

        try await goUp()
        XCTAssertEqual(look.messages.current, .wentUp, "here it is true")
        try await turn(to: 1, in: window, of: model)
        XCTAssertNil(look.messages.current)
    }

    func testSharingTheEarthEndsWhenThePageIsLeft() {
        let model = model(story(3))
        model.shareTheEarth()
        XCTAssertTrue(model.needsScreen)
        XCTAssertNotNil(model.shareTask)
        model.cancelShare(unlessShowing: "p2")
        XCTAssertNil(model.shareTask)
        XCTAssertNil(model.sharing)
    }

    /// Nothing can be written where the files of a share go.
    func testSharingTheEarthOnAFullPhoneSaysSo() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "Share")
        try? FileManager.default.removeItem(at: folder)
        try Data().write(to: folder)
        defer { try? FileManager.default.removeItem(at: folder) }
        let model = model(story(3))
        model.shareTheEarth()
        let root = try XCTUnwrap(keyWindow?.rootViewController)
        let isSaid = try await until(30) { root.presentedViewController is UIAlertController }
        XCTAssertTrue(isSaid)
        XCTAssertNil(model.sharing)
        guard root.presentedViewController != nil else { return }
        await withCheckedContinuation { done in root.dismiss(animated: false) { done.resume() } }
    }

    /// The post leaves the screen a moment after Loved has closed over it.
    func testTheClipOfTheFeedPlaysOnWhenLovedIsClosedFromAPost() async throws {
        let model = model(story(5))
        for post in story(5) { model.toggleLike(post) }
        await model.playback.putClipForTesting(AVPlayer(), id: "p0-0")
        model.lovedShelf = model.lovedPosts
        model.cameBackToTheWall()
        XCTAssertNil(model.playback.activeVideoAssetID, "the wall shows no clip")

        model.lovedShelf = nil
        await model.playback.putClipForTesting(AVPlayer(), id: "p1-0")
        model.cameBackToTheWall()
        XCTAssertEqual(model.playback.activeVideoAssetID, "p1-0")
    }

    // MARK: What works behind the reader

    /// Four lanes look at the library while a page rests, and two while a finger is on it. When
    /// the feed is gone nobody moves it, whatever it said last.
    func testAFingerOnTheFeedLeavesTwoLanes() async throws {
        PhoneState.tell(["REPLAY_HEAT": "nominal", "REPLAY_LOW_POWER": "0"])
        defer { PhoneState.tell() }
        let model = model(story(4), finished: false)
        let window = try open(model)
        weak var feed: PagerCollectionView?
        weak var coordinator: AnyObject?
        let isThere = try await until {
            feed = pager(in: window)
            coordinator = feed?.delegate
            return (feed?.contentSize.height ?? 0) > 1
        }
        XCTAssertTrue(isThere)
        XCTAssertNotNil(coordinator)
        XCTAssertEqual(model.scoringWidth, DeviceFeedDefaults.visionScoringWidth)
        Drag.isOn = true
        XCTAssertEqual(model.scoringWidth, DeviceFeedDefaults.visionScoringWidthSettled)
        Drag.isOn = false
        XCTAssertEqual(model.scoringWidth, DeviceFeedDefaults.visionScoringWidth)
        Drag.isOn = true
        window.rootViewController = nil
        let isGone = try await until { feed == nil && coordinator == nil }
        XCTAssertTrue(isGone, "nothing holds on to it")
        XCTAssertEqual(model.scoringWidth, DeviceFeedDefaults.visionScoringWidth)
    }

    // MARK: The stage

    private func post(_ id: String, _ photographs: [String]? = nil) -> PostSpec {
        PostSpec(
            id: id, archetype: .photoDump, orderedAssetIDs: photographs ?? ["\(id)-0"],
            cropRects: [:], headline: "Harbour", subhead: "14 November 2023",
            trackID: "track", seed: id.utf8.reduce(7) { $0 &* 31 &+ UInt64($1) },
            provenance: PostProvenance(lens: .hero, clusterID: id, candidateID: id),
            cohesionScore: 1
        )
    }

    private func story(_ count: Int) -> [PostSpec] { (0..<count).map { post("p\($0)") } }

    private func model(
        _ posts: [PostSpec], finished: Bool = true, promised: Int = 8
    ) -> AppModel {
        let model = AppModel(photoLibrary: PhotoLibraryAdapter())
        var state = PersistedReplayState()
        state.feedState.rulesEpoch = PipelineRules.epoch
        state.feedState.queue = posts
        if finished {
            state.checkpoint.lastCompletedAt = .now
        } else {
            var reveal = StreamingRevealState()
            reveal.isOpen = true
            reveal.revealedPostIDs = posts.prefix(promised).map(\.id)
            state.feedState.streamingReveal = reveal
        }
        // Also of the posts that a rebuild brings later.
        let later = (posts + ["x1", "x2", "x3"].map { post($0) }).flatMap(\.orderedAssetIDs)
        state.assets = Set(later).sorted().map {
            AssetRecord(
                stableID: $0, creationDate: Date(timeIntervalSince1970: 1_700_000_000),
                coordinate: Coordinate(latitude: 12, longitude: -38), mediaType: .photo,
                pixelWidth: 3_000, pixelHeight: 4_000
            )
        }
        for asset in state.assets {
            state.signals[asset.stableID] = VisionSignals(
                assetID: asset.stableID, aestheticScore: 0.5, textReadLongestSide: 1_024,
                framing: PhotoFraming()
            )
        }
        model.replacePersistedStateForTesting(state)
        model.phase = .ready
        addTeardownBlock { @MainActor in
            model.cancelShare()
            model.pendingSaveTask?.cancel()
            model.pendingReaderSave?.cancel()
            model.refillTask?.cancel()
            model.playback.stop()
        }
        return model
    }

    private func read(_ model: AppModel) -> [String] {
        let state = model.persisted.feedState
        return VisitOrder.readDates(queue: state.queue, tellingHistory: state.tellingHistory).keys.sorted()
    }

    private func promised(_ model: AppModel) -> [String] {
        model.persisted.feedState.streamingReveal?.revealedPostIDs ?? []
    }

    private func open(_ model: AppModel) throws -> UIWindow {
        let window = UIWindow(windowScene: try XCTUnwrap(PageSnapshot.scene))
        window.rootViewController = UIHostingController(rootView: FeedView().environment(model))
        window.isHidden = false
        addTeardownBlock { @MainActor in window.isHidden = true }
        return window
    }

    private func until(_ seconds: Double = 10, _ isTrue: () -> Bool) async throws -> Bool {
        let end = ContinuousClock.now + .seconds(seconds)
        while !isTrue(), ContinuousClock.now < end { try await Task.sleep(for: .milliseconds(50)) }
        return isTrue()
    }

    private var keyWindow: UIWindow? {
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows).first(where: \.isKeyWindow)
    }

    private func pagers(in view: UIView) -> [PagerCollectionView] {
        (view as? PagerCollectionView).map { [$0] } ?? view.subviews.flatMap(pagers)
    }

    private func pager(in window: UIWindow) -> PagerCollectionView? { pagers(in: window).first }

    private func page(in window: UIWindow) -> Int? {
        pager(in: window).map { Int(($0.contentOffset.y / max(1, $0.bounds.height)).rounded()) }
    }

    private func carousel(in view: UIView) -> UIScrollView? {
        if let found = view as? UIScrollView, !(found is UICollectionView),
           found.contentSize.width > found.bounds.width + 1 { return found }
        return view.subviews.lazy.compactMap { self.carousel(in: $0) }.first
    }

    private func part(_ name: String, of whole: Any) -> Any? {
        Mirror(reflecting: whole).children.first { $0.label == name }?.value
    }

    private func look(in window: UIWindow) -> FeedLook? {
        pager(in: window)?.delegate.flatMap { part("parent", of: $0) as? FeedPagerView }?.look
    }

    private func state(of pager: PagerCollectionView) -> PagerState? {
        pager.delegate.flatMap { part("activeState", of: $0) as? PagerState }
    }

    /// A page turned by hand: it is dragged, let go, and comes to rest.
    private func turn(to page: Int, in window: UIWindow, of model: AppModel) async throws {
        let id = model.readablePosts[page].id
        let isLaidOut = try await until {
            (self.pager(in: window)?.contentSize.height ?? 0) > 1 && model.onScreenPostID != nil
        }
        XCTAssertTrue(isLaidOut)
        let feed = try XCTUnwrap(pager(in: window))
        feed.layoutIfNeeded()
        Drag.isOn = true
        feed.delegate?.scrollViewWillBeginDragging?(feed)
        feed.contentOffset.y = feed.bounds.height * CGFloat(page)
        Drag.isOn = false
        feed.delegate?.scrollViewDidEndDecelerating?(feed)
        let hasLanded = try await until { model.onScreenPostID == id }
        XCTAssertTrue(hasLanded, "turned to \(id)")
    }

    /// A test has no finger, so the pager is told that one is on it.
    private enum Drag {
        nonisolated(unsafe) static var isOn = false {
            didSet { _ = isTaught }
        }
        private static let isTaught: Bool = {
            let answer: @convention(block) (AnyObject) -> Bool = { _ in isOn }
            return class_addMethod(
                PagerCollectionView.self, #selector(getter: UIScrollView.isDragging),
                imp_implementationWithBlock(answer), "B@:"
            )
        }()
    }
}
#endif
