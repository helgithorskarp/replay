#if DEBUG
import AVFoundation
import Photos
import PhotosUI
import ReplayCore
import SwiftUI
import UIKit
import XCTest
@testable import Replay

/// A Live Photo that has a page to itself plays its moment when the reader comes to
/// rest there, once, and again while it is held: in the real feed, with a pair of files
/// where the photo library would be.
@MainActor
final class LiveMomentTests: XCTestCase {
    private var folder = URL.temporaryDirectory
    private var model: AppModel!
    private var window: UIWindow!
    private var moment: PHLivePhoto?
    /// What was asked of the photo library, and whether a page was moving then.
    private var asked: [String] = []

    override func setUp() async throws {
        folder = URL.temporaryDirectory.appending(path: "live-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let files = try await LivePair.make(in: folder, named: "pair", seconds: 2)
        let made = await Self.livePhoto(
            of: files, pixels: CGSize(width: 720, height: 960)
        )
        moment = try XCTUnwrap(made, "the pair is no Live Photo")
        asked = []
    }

    override func tearDown() async throws {
        window?.isHidden = true
        window?.rootViewController = nil
        window = nil
        model?.playback.stop()
        model?.pendingSaveTask?.cancel()
        model?.refillTask?.cancel()
        model = nil
        moment = nil
        try? FileManager.default.removeItem(at: folder)
    }

    /// Out of two files instead of the photo library.
    private static func livePhoto(of files: [URL], pixels: CGSize) async -> PHLivePhoto? {
        await withCheckedContinuation { waiting in
            PHLivePhoto.request(
                withResourceFileURLs: files, placeholderImage: nil, targetSize: pixels,
                contentMode: .aspectFit
            ) { moment, info in
                guard (info[PHLivePhotoInfoIsDegradedKey] as? Bool) != true else { return }
                waiting.resume(returning: moment)
            }
        }
    }

    // MARK: The feed

    private func post(_ id: String, photographs: Int = 1) -> PostSpec {
        PostSpec(
            id: id, archetype: .photoDump,
            orderedAssetIDs: (0..<photographs).map { "\(id)-\($0)" },
            cropRects: [:], headline: "Harbour", subhead: "14 November 2023",
            trackID: "track", seed: 1,
            provenance: PostProvenance(lens: .hero, clusterID: id, candidateID: id),
            cohesionScore: 1
        )
    }

    /// Every photograph of a post whose name begins with "live" is a Live Photo.
    /// `fills`: everything worth seeing is in the middle of the pictures, and each takes as
    /// much of its page as it can.
    private func open(
        _ posts: [PostSpec], startsByItself: Bool = true, fills: Bool = false
    ) async throws {
        // Another test may have left the feed on a page further down.
        UserDefaults.standard.removeObject(forKey: "replay.resumePostID")
        let model = AppModel(photoLibrary: PhotoLibraryAdapter())
        self.model = model
        model.pageMeasured(CGSize(width: 440, height: 956), pixels: 3)
        var state = PersistedReplayState()
        state.checkpoint.lastCompletedAt = .now
        state.feedState.queue = posts
        state.assets = Set(posts.flatMap(\.orderedAssetIDs)).sorted().map {
            AssetRecord(
                stableID: $0, creationDate: Date(timeIntervalSince1970: 1_700_000_000),
                coordinate: Coordinate(latitude: 44.0, longitude: -30.0),
                mediaType: $0.hasPrefix("live") ? .livePhoto : .photo,
                pixelWidth: 3_024, pixelHeight: 4_032
            )
        }
        for asset in state.assets {
            state.signals[asset.stableID] = VisionSignals(
                assetID: asset.stableID, aestheticScore: 0.5, textReadLongestSide: 1_024
            )
            if fills {
                let middle: [UInt8] = [0, 0, 9, 0, 0]
                state.signals[asset.stableID]?.framing = PhotoFraming(
                    inFront: [], attentionColumns: middle, attentionRows: middle,
                    objectColumns: middle, objectRows: middle
                )
            }
        }
        model.replacePersistedStateForTesting(state)
        model.phase = .ready
        model.playback.setMuted(true)
        let stage = model.photoLibrary.liveStage
        stage.startsByItself = { startsByItself }
        stage.fetch = { [weak self] id, _ in
            self?.asked.append(id)
            return self?.moment
        }
        let scene = try XCTUnwrap(PageSnapshot.scene)
        window = UIWindow(windowScene: scene)
        for post in posts {
            for page in model.plannedPages(for: post) {
                for picture in page.pictures(on: PageSize(window.bounds.size)) {
                    PageSnapshot.store(
                        .init(red: 0, green: 0.7, blue: 0.2, alpha: 1), as: picture.assetID,
                        page: window.bounds.size, pixels: CGSize(width: 720, height: 960),
                        at: picture
                    )
                }
            }
        }
        window.rootViewController = UIHostingController(rootView: FeedView().environment(model))
        window.isHidden = false
        let isThere = try await until { self.pager?.visibleCells.isEmpty == false }
        XCTAssertTrue(isThere)
    }

    private func all<View: UIView>(_ kind: View.Type, in view: UIView) -> [View] {
        (view as? View).map { [$0] } ?? view.subviews.flatMap { all(kind, in: $0) }
    }

    private var pager: PagerCollectionView? {
        window.flatMap { all(PagerCollectionView.self, in: $0).first }
    }
    /// The pages of the post in front lie beside each other in it.
    private var carousel: UIScrollView? {
        pager?.visibleCells.flatMap { all(UIScrollView.self, in: $0) }
            .first { $0.contentSize.width > $0.bounds.width + 1 }
    }
    private var views: [LiveMomentView] { all(LiveMomentView.self, in: window) }
    private var stage: LiveStage { model.photoLibrary.liveStage }

    /// The page is turned, and the pager says that it has landed.
    private func turn(to page: Int) throws {
        let pager = try XCTUnwrap(pager)
        pager.contentOffset.y = CGFloat(page) * pager.bounds.height
        pager.layoutIfNeeded()
        pager.delegate?.scrollViewDidEndDecelerating?(pager)
    }

    private func until(
        _ seconds: Double = 10, _ isTrue: () -> Bool
    ) async throws -> Bool {
        let end = ContinuousClock.now + .seconds(seconds)
        while !isTrue(), .now < end { try await Task.sleep(for: .milliseconds(20)) }
        return isTrue()
    }

    /// How many times something began to move in this time.
    private func beginnings(in seconds: Double) async throws -> Int {
        var count = 0, was = false
        let end = ContinuousClock.now + .seconds(seconds)
        while .now < end {
            let isMoving = views.contains(where: \.isMoving)
            if isMoving, !was { count += 1 }
            was = isMoving
            try await Task.sleep(for: .milliseconds(20))
        }
        return count
    }

    private func assertCovers(_ view: LiveMomentView, _ words: String = "") {
        let frame = view.player?.frame ?? .null
        XCTAssertFalse(view.bounds.isEmpty)
        XCTAssertTrue(
            frame.insetBy(dx: -0.01, dy: -0.01).contains(view.bounds)
                && view.bounds.insetBy(dx: -0.01, dy: -0.01).contains(frame),
            "\(words) \(frame) \(view.bounds)"
        )
    }

    private func look() throws -> FeedLook {
        func part(_ name: String, of whole: Any) -> Any? {
            Mirror(reflecting: whole).children.first { $0.label == name }?.value
        }
        let delegate = try XCTUnwrap(pager?.delegate)
        return try XCTUnwrap(part("parent", of: delegate) as? FeedPagerView).look
    }

    /// What an `AVPlayerLayer` somewhere under this view plays.
    private func player(in layer: CALayer) -> AVPlayer? {
        (layer as? AVPlayerLayer)?.player
            ?? layer.sublayers?.lazy.compactMap { self.player(in: $0) }.first
    }

    // MARK: Tests

    /// You land, it lives, it comes to rest as the photograph. Nothing is asked for before
    /// the page rests, and nothing about the sound is touched.
    func testItPlaysOnceWhenThePageRestsAndAgainWhenTheReaderIsBack() async throws {
        let session = AVAudioSession.sharedInstance()
        try await open([post("still"), post("live"), post("other")])
        try await Task.sleep(for: .seconds(1))
        XCTAssertEqual(asked, [], "another page is in front")
        func sound() -> [String] {
            [
                session.category.rawValue, session.mode.rawValue,
                "\(session.categoryOptions.rawValue)", "\(session.routeSharingPolicy.rawValue)",
                "\(session.secondaryAudioShouldBeSilencedHint)",
            ]
        }
        // As it is while somebody listens to a song of this app.
        try session.setCategory(.playback, mode: .default, options: .duckOthers)
        let before = sound()

        try turn(to: 1)
        let plays = try await until { self.views.contains(where: \.isMoving) }
        XCTAssertTrue(plays, "it plays")
        XCTAssertEqual(asked, ["live-0"])
        let view = try XCTUnwrap(stage.front), player = try XCTUnwrap(view.player)
        XCTAssertTrue(player.isMuted)
        assertCovers(view, "exactly over its photograph")
        let moves = try await until { (self.player(in: player.layer)?.currentTime().seconds ?? 0) > 0.3 }
        XCTAssertTrue(moves, "and something moves")
        XCTAssertEqual(player.alpha, 1)
        if let item = self.player(in: player.layer)?.currentItem {
            XCTAssertFalse(
                item.tracks.contains { $0.assetTrack?.mediaType == .audio && $0.isEnabled },
                "a silent soundtrack that is played stops the music of others"
            )
        }
        let rests = try await until { !view.isMoving && player.alpha == 0 }
        XCTAssertTrue(rests, "and rests on the photograph")
        let again = try await beginnings(in: 3)
        XCTAssertEqual(again, 0, "once")
        XCTAssertEqual(sound(), before)

        try turn(to: 2)
        let isGone = try await until(0.5) { view.player == nil }
        XCTAssertTrue(isGone, "all of it is let go of")
        try turn(to: 1)
        let back = try await beginnings(in: 5)
        XCTAssertEqual(back, 1, "somebody came back to it")
    }

    func testAPageThatIsLeftInTheMiddleStopsAtOnce() async throws {
        try await open([post("live"), post("still")])
        let plays = try await until { self.views.contains(where: \.isMoving) }
        XCTAssertTrue(plays)
        weak var player = views.first?.player
        XCTAssertNotNil(player)
        try turn(to: 1)
        let stops = try await until(0.3) {
            !self.views.contains { $0.isMoving || $0.player != nil }
        }
        XCTAssertTrue(stops)
        let isNobody = try await until(0.3) { self.stage.front == nil }
        XCTAssertTrue(isNobody)
        let isGone = try await until { player == nil }
        XCTAssertTrue(isGone, "nothing holds on to it")
    }

    /// Several to a page stay still, and in the same post one that is alone moves.
    func testPicturesThatShareAPageStayStill() async throws {
        let shared = post("live", photographs: 7)
        try await open([shared, post("still")])
        let pages = model.plannedPages(for: shared)
        let several = try XCTUnwrap(pages.firstIndex { $0.assetIDs.count > 1 })
        let alone = try XCTUnwrap(pages.firstIndex { $0.assetIDs.count == 1 })
        for (page, count) in [(several, 0), (alone, 1)] {
            model.recordCarouselPage(page, for: shared.id)
            try turn(to: 1)
            asked = []
            window.rootViewController = UIHostingController(
                rootView: FeedView().environment(model)
            )
            let isThere = try await until {
                self.model.restingOn.map { $0.postID == "live" && $0.page == page } == true
            }
            XCTAssertTrue(isThere, "page \(page)")
            let moved = try await beginnings(in: 4)
            XCTAssertEqual(moved, count, "\(pages[page].assetIDs.count) on page \(page)")
            XCTAssertEqual(asked, count == 0 ? [] : pages[page].assetIDs)
        }
    }

    /// Reduce Motion, or no videos that start by themselves: it is a photograph, and
    /// somebody who holds it asks for more.
    func testWithoutMovingByItselfOnlyAHoldPlaysIt() async throws {
        try await open([post("live"), post("still")], startsByItself: false)
        let byItself = try await beginnings(in: 2)
        XCTAssertEqual(byItself, 0)
        XCTAssertEqual(asked, [])
        try await hold(true)
        let held = try await until { self.views.contains(where: \.isMoving) }
        XCTAssertTrue(held)
        try await hold(false)
    }

    func testAHoldPlaysItAgainForAsLongAsItLasts() async throws {
        try await open([post("live"), post("still")])
        let began = try await until { self.views.contains(where: \.isMoving) }
        XCTAssertTrue(began)
        let view = try XCTUnwrap(stage.front)
        let ended = try await until { !view.isMoving }
        XCTAssertTrue(ended)

        try await hold(true)
        // The film ends and begins again under the finger.
        var rewinds = 0, last = 0.0
        let end = ContinuousClock.now + .seconds(7)
        while .now < end {
            let now = view.player.flatMap { player(in: $0.layer) }?.currentTime().seconds ?? 0
            if now.isFinite {
                if now < last - 0.5 { rewinds += 1 }
                last = now
            }
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertGreaterThanOrEqual(rewinds, 2, "from its beginning, and again")
        XCTAssertEqual(asked, ["live-0"], "it is there already")
        assertCovers(view, "also when the hold has opened the window")
        try await hold(false)
        let rests = try await until(1.5) { !view.isMoving && view.player?.alpha == 0 }
        XCTAssertTrue(rests, "and rests when the finger has left")
        let after = try await beginnings(in: 2)
        XCTAssertEqual(after, 0)
    }

    /// Whoever holds it while it plays by itself sees it from the beginning, once and not
    /// again and again.
    func testAHoldInTheMiddleBeginsAnew() async throws {
        try await open([post("live"), post("still")])
        func time() -> Double {
            let now = views.first?.player.flatMap { player(in: $0.layer) }?.currentTime().seconds
            return now.map { $0.isFinite ? $0 : 0 } ?? 0
        }
        let isUnderWay = try await until { time() > 0.8 }
        XCTAssertTrue(isUnderWay)
        try await hold(true)
        var last = 9.0, rewinds = 0
        let end = ContinuousClock.now + .seconds(1.5)
        while .now < end {
            let now = time()
            if now < last - 0.02 { rewinds += 1 }
            last = now
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertLessThanOrEqual(rewinds, 2)
        XCTAssertGreaterThan(last, 0.5, "and goes on")
        XCTAssertTrue(views.first?.isMoving == true)
        try await hold(false)
        let rests = try await until(1.5) {
            self.views.first.map { !$0.isMoving && $0.player?.alpha == 0 } == true
        }
        XCTAssertTrue(rests)
    }

    /// The finger has left before the film could begin, and it does not begin for nobody.
    func testAHoldLetGoBeforeItBeginsPlaysNothing() async throws {
        try await open([post("live"), post("still")], startsByItself: false)
        let isInFront = try await until { self.stage.front != nil }
        XCTAssertTrue(isInFront)
        let view = try XCTUnwrap(stage.front)
        stage.fetch = { [moment] _, _ in
            Task { view.isHeld = false }
            return moment
        }
        view.isHeld = true
        let isThere = try await until { view.player != nil }
        XCTAssertTrue(isThere)
        XCTAssertFalse(view.isHeld)
        let after = try await beginnings(in: 2)
        XCTAssertEqual(after, 0)
    }

    /// Its other half is in iCloud, or an edit has taken it away.
    func testWithoutItsMovingHalfThePhotographStands() async throws {
        moment = nil
        try await open([post("live"), post("still")])
        let isAsked = try await until { self.asked == ["live-0"] }
        XCTAssertTrue(isAsked)
        let moved = try await beginnings(in: 1)
        XCTAssertEqual(moved, 0)
        XCTAssertNil(stage.front?.player)
    }

    /// While a page moves nothing is asked for, and what stands behind the earth or the
    /// first glance waits.
    func testNothingPlaysBehindTheFirstGlanceOrTheEarth() async throws {
        try await open([post("still"), post("live")])
        model.isArriving = true
        try turn(to: 1)
        let behind = try await beginnings(in: 1.5)
        XCTAssertEqual(behind, 0)
        XCTAssertEqual(asked, [])
        model.isArriving = false
        model.keepReady(postID: "live", page: 0)
        let plays = try await until { self.views.contains(where: \.isMoving) }
        XCTAssertTrue(plays)
        let view = try XCTUnwrap(stage.front)
        view.earth = .standing
        let stops = try await until(1) { view.player == nil }
        XCTAssertTrue(stops)
        view.earth = nil
        let isBack = try await until { view.isMoving }
        XCTAssertTrue(isBack)
    }

    /// A tap on the place closes the page into its light, and what moves goes on in the
    /// circle until there is no circle. It is not cut off in sight.
    func testItMovesUntilThePageHasClosedIntoTheEarth() async throws {
        try await open([post("live"), post("still")])
        let plays = try await until { self.views.contains(where: \.isMoving) }
        XCTAssertTrue(plays)
        try await Task.sleep(for: .milliseconds(300))
        let view = try XCTUnwrap(stage.front), look = try look()
        look.showOnTheEarth(model.posts[0], of: .feed, in: model)
        let visit = try XCTUnwrap(look.visit)
        var wasClosing = false
        let end = ContinuousClock.now + .seconds(5)
        while visit.stage == .closing, .now < end {
            wasClosing = wasClosing || visit.isShut
            guard view.player != nil else {
                XCTFail("cut off, and the circle \(visit.isShut ? "is closing" : "is open")")
                break
            }
            try await Task.sleep(for: .milliseconds(4))
        }
        XCTAssertTrue(wasClosing)
        let isGone = try await until(1) { view.player == nil }
        XCTAssertTrue(isGone, "nothing plays behind the earth")
        XCTAssertEqual(visit.stage, .standing)

        visit.open()
        while look.visit != nil, .now < end {
            XCTAssertFalse(view.isMoving, "the page is still opening")
            try await Task.sleep(for: .milliseconds(20))
        }
        let isBack = try await until(3) { view.isMoving }
        XCTAssertTrue(isBack)
    }

    /// Whoever taps the place at once does not see it begin in the circle that closes.
    func testNothingBeginsWhileThePageCloses() async throws {
        try await open([post("still"), post("live")])
        try turn(to: 1)
        let look = try look()
        look.showOnTheEarth(model.posts[1], of: .feed, in: model)
        let visit = try XCTUnwrap(look.visit)
        let moved = try await beginnings(in: 2)
        XCTAssertEqual(moved, 0)
        XCTAssertEqual(asked, [])
        XCTAssertEqual(visit.stage, .standing)
    }

    /// The carousel says half way that the next page is in front. What moves goes with its own
    /// page until that is out of sight, and only then may another begin.
    func testItMovesUntilItsPageHasGoneSideways() async throws {
        try await goesWithItsPage(fills: false)
    }

    /// It is cut off by its page on both sides, and what is cut off lies over the next one.
    func testAPictureWiderThanItsPageGoesWithItToo() async throws {
        try await goesWithItsPage(fills: true)
    }

    private func goesWithItsPage(fills: Bool) async throws {
        let shared = post("live", photographs: 7)
        try await open([shared, post("still")], fills: fills)
        XCTAssertEqual(model.plannedPages(for: shared).first?.assetIDs.count, 1)
        let isThere = try await until { self.carousel != nil }
        XCTAssertTrue(isThere)
        let sideways = try XCTUnwrap(carousel), width = sideways.bounds.width
        for time in ["once", "and again"] {
            let plays = try await until { self.views.contains(where: \.isMoving) }
            XCTAssertTrue(plays, time)
            let view = try XCTUnwrap(stage.front)
            XCTAssertEqual(view.bounds.width > width, fills)
            sideways.setContentOffset(CGPoint(x: width, y: 0), animated: true)
            var isToldAt: CGFloat?, isLetGoAt: CGFloat?
            let end = ContinuousClock.now + .seconds(3)
            while isLetGoAt == nil, .now < end {
                if isToldAt == nil, sideways.contentOffset.x > width / 2 {
                    isToldAt = sideways.contentOffset.x
                    model.keepReady(postID: "live", page: 1)
                }
                if view.player == nil { isLetGoAt = sideways.contentOffset.x }
                try await Task.sleep(for: .milliseconds(5))
            }
            XCTAssertLessThan(isToldAt ?? width, width - 20, "\(time): told on the way")
            XCTAssertGreaterThan(isLetGoAt ?? 0, width - 2, time)
            let isNext = try await until(0.5) { self.stage.front !== view }
            XCTAssertTrue(isNext, time)
            sideways.setContentOffset(.zero, animated: false)
            model.keepReady(postID: "live", page: 0)
        }
    }

    /// The card at the end is no page that anybody rests on, and it stops there too.
    func testItStopsOnTheCardAtTheEndAndPlaysAgainOnTheWayBack() async throws {
        try await open([post("still"), post("live")])
        try turn(to: 1)
        for time in ["in the middle", "when it has ended"] {
            let plays = try await until { self.views.contains(where: \.isMoving) }
            XCTAssertTrue(plays, time)
            let view = try XCTUnwrap(stage.front)
            if time != "in the middle" {
                let ended = try await until { !view.isMoving }
                XCTAssertTrue(ended)
            }
            try turn(to: 2)
            let stops = try await until(0.5) { !view.isMoving && view.player == nil }
            XCTAssertTrue(stops, time)
            let onTheCard = try await beginnings(in: 1)
            XCTAssertEqual(onTheCard, 0, time)
            try turn(to: 1)
        }
        let back = try await beginnings(in: 5)
        XCTAssertEqual(back, 1)
    }

    /// The finger has left at once, and what is there already does not begin either.
    func testAHoldLetGoAtOncePlaysNothingAgain() async throws {
        try await open([post("live"), post("still")])
        let began = try await until { self.views.contains(where: \.isMoving) }
        XCTAssertTrue(began)
        let view = try XCTUnwrap(stage.front)
        let ended = try await until { !view.isMoving }
        XCTAssertTrue(ended)
        XCTAssertNotNil(view.player)
        view.isHeld = true
        view.isHeld = false
        let after = try await beginnings(in: 2)
        XCTAssertEqual(after, 0)
    }

    /// Laying it out places what is in it and never the view itself.
    func testLayingItOutMovesNothing() async throws {
        try await open([post("live")])
        let plays = try await until { self.views.contains(where: \.isMoving) }
        XCTAssertTrue(plays)
        let view = try XCTUnwrap(stage.front), frame = view.frame
        for _ in 1...8 {
            view.setNeedsLayout()
            view.layoutIfNeeded()
            XCTAssertEqual(view.frame, frame)
            assertCovers(view)
        }
    }

    /// The long press of the feed itself, told that a finger is down or has left.
    private func hold(_ isHeld: Bool) async throws {
        let press = try XCTUnwrap(pager?.gestureRecognizers?.first {
            $0 is UILongPressGestureRecognizer && $0.delegate is FeedLookGestures
        })
        object_setClass(press, isHeld ? FingerDown.self : FingerUp.self)
        (press.delegate as? FeedLookGestures)?.perform(Selector(("holdChanged")))
        object_setClass(press, UILongPressGestureRecognizer.self)
        XCTAssertEqual(try look().isHolding, isHeld)
        try await Task.sleep(for: .milliseconds(50))
    }

    private final class FingerDown: UILongPressGestureRecognizer {
        override var state: UIGestureRecognizer.State { get { .began } set {} }
    }

    private final class FingerUp: UILongPressGestureRecognizer {
        override var state: UIGestureRecognizer.State { get { .ended } set {} }
    }
}
#endif
