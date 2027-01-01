#if DEBUG
import ReplayCore
import SwiftUI
import UIKit
import XCTest
@testable import Replay

/// One photograph that has its page to itself, in the real feed: what two fingers get to
/// see of it, and how it comes to rest.
@MainActor
final class StillMomentTests: XCTestCase {
    private var model: AppModel!
    private var window: UIWindow!
    /// How many pixels wide a photograph was asked for while two fingers had it open.
    private var asked: [CGFloat] = []

    override func tearDown() async throws {
        window?.isHidden = true
        window?.rootViewController = nil
        window = nil
        model?.playback.stop()
        model?.pendingSaveTask?.cancel()
        model?.refillTask?.cancel()
        model = nil
        PhoneState.tell()
    }

    // MARK: The feed

    private struct Photograph {
        var id: String
        var kind = MediaType.photo
        var pixels = CGSize(width: 4_032, height: 3_024)
        var framing: PhotoFraming?
        /// Of what the photo library hands over, where that is no longer what was read.
        var delivered: CGSize?
    }

    /// One post for each of them, green on the left and blue on the right.
    ///
    /// - Parameter isHeld: a finger is there before the first photograph is.
    private func open(
        _ photographs: [Photograph], startsByItself: Bool = true, isHeld: Bool = false
    ) async throws {
        UserDefaults.standard.removeObject(forKey: "replay.resumePostID")
        let model = AppModel(photoLibrary: PhotoLibraryAdapter())
        self.model = model
        asked = []
        let scene = try XCTUnwrap(PageSnapshot.scene)
        window = UIWindow(windowScene: scene)
        model.pageMeasured(window.bounds.size, pixels: UITraitCollection.current.displayScale)
        var state = PersistedReplayState()
        state.checkpoint.lastCompletedAt = .now
        state.feedState.queue = photographs.map {
            PostSpec(
                id: $0.id, archetype: .photoDump, orderedAssetIDs: [$0.id], cropRects: [:],
                headline: "Harbour", subhead: "14 November 2023", trackID: "track", seed: 1,
                provenance: PostProvenance(lens: .hero, clusterID: $0.id, candidateID: $0.id),
                cohesionScore: 1
            )
        }
        state.assets = photographs.map {
            AssetRecord(
                stableID: $0.id, creationDate: Date(timeIntervalSince1970: 1_700_000_000),
                coordinate: Coordinate(latitude: 44.0, longitude: -30.0), mediaType: $0.kind,
                pixelWidth: Int($0.pixels.width), pixelHeight: Int($0.pixels.height)
            )
        }
        for photograph in photographs {
            state.signals[photograph.id] = VisionSignals(
                assetID: photograph.id, aestheticScore: 0.5, textReadLongestSide: 1_024
            )
            state.signals[photograph.id]?.framing = photograph.framing
        }
        model.replacePersistedStateForTesting(state)
        model.phase = .ready
        model.playback.setMuted(true)
        stage.startsByItself = { startsByItself }
        stage.fetch = { _, _ in nil }
        stage.closer = { [weak self] _, _, size in
            self?.asked.append(size.width)
            return UIGraphicsImageRenderer(size: size, format: .init(for: .init(displayScale: 1)))
                .image { UIColor.red.setFill(); $0.fill(CGRect(origin: .zero, size: size)) }
        }
        for (photograph, post) in zip(photographs, state.feedState.queue) {
            for picture in model.plannedPages(for: post).flatMap({
                $0.pictures(on: PageSize(window.bounds.size))
            }) {
                let pixels = photograph.delivered ?? photograph.pixels
                PageSnapshot.store(
                    .green, as: picture.assetID, page: window.bounds.size,
                    pixels: CGSize(width: 900, height: 900 * pixels.height / pixels.width),
                    at: picture, rightHalf: .blue
                )
            }
        }
        window.rootViewController = UIHostingController(rootView: FeedView().environment(model))
        window.isHidden = false
        if isHeld {
            let end = ContinuousClock.now + .seconds(5)
            while pager?.delegate == nil, .now < end {
                window.layoutIfNeeded()
                await Task.yield()
            }
            XCTAssertEqual(stills.map(\.assetID), [], "the finger comes first")
            try hold(true)
        }
        let isThere = try await until { self.model.picturesInFront == [photographs[0].id] }
        XCTAssertTrue(isThere)
    }

    private func all<View: UIView>(_ kind: View.Type, in view: UIView) -> [View] {
        (view as? View).map { [$0] } ?? view.subviews.flatMap { all(kind, in: $0) }
    }
    private var pager: PagerCollectionView? {
        window.flatMap { all(PagerCollectionView.self, in: $0).first }
    }
    private var stage: LiveStage { model.photoLibrary.liveStage }

    /// The page is turned, and the pager says that it has landed.
    private func turn(to page: Int) throws {
        let pager = try XCTUnwrap(pager)
        pager.contentOffset.y = CGFloat(page) * pager.bounds.height
        pager.layoutIfNeeded()
        pager.delegate?.scrollViewDidEndDecelerating?(pager)
    }

    private func until(_ seconds: Double = 10, _ isTrue: () -> Bool) async throws -> Bool {
        let end = ContinuousClock.now + .seconds(seconds)
        while !isTrue(), .now < end { try await Task.sleep(for: .milliseconds(20)) }
        return isTrue()
    }

    private func look() throws -> FeedLook {
        func part(_ name: String, of whole: Any) -> Any? {
            Mirror(reflecting: whole).children.first { $0.label == name }?.value
        }
        let delegate = try XCTUnwrap(pager?.delegate)
        return try XCTUnwrap(part("parent", of: delegate) as? FeedPagerView).look
    }

    /// What is on the glass there: red, green and blue.
    private func colour(at point: CGPoint) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: 4)
        let context = CGContext(
            data: &bytes, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        context.translateBy(x: 0, y: 1)
        context.scaleBy(x: 1, y: -1)
        context.translateBy(x: -point.x, y: -point.y)
        UIGraphicsPushContext(context)
        window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        UIGraphicsPopContext()
        return Array(bytes[0..<3])
    }

    /// The picture with more pixels is red.
    private var showsMorePixels: Bool {
        let colour = colour(at: CGPoint(x: window.bounds.midX - 20, y: window.bounds.midY))
        return colour[0] > 100 && colour[1] < 80 && colour[2] < 80
    }

    /// The recogniser of the feed itself, told what a finger or two do.
    private func gesture<Kind: UIGestureRecognizer>(
        _ kind: Kind.Type, as other: Kind.Type, _ action: String
    ) throws {
        let gesture = try XCTUnwrap(pager?.gestureRecognizers?.first {
            $0 is Kind && $0.delegate is FeedLookGestures
        })
        object_setClass(gesture, other)
        (gesture.delegate as? FeedLookGestures)?.perform(Selector((action)))
        object_setClass(gesture, kind)
    }

    private func pinch(_ state: UIGestureRecognizer.State, to scale: CGFloat = 1) throws {
        (Two.now, Two.times) = (state, scale)
        try gesture(UIPinchGestureRecognizer.self, as: Two.self, "pinchChanged")
    }

    private func hold(_ isHeld: Bool) throws {
        try gesture(
            UILongPressGestureRecognizer.self, as: isHeld ? Down.self : Up.self, "holdChanged"
        )
        XCTAssertEqual(try look().isHolding, isHeld)
    }

    private final class Down: UILongPressGestureRecognizer {
        override var state: UIGestureRecognizer.State { get { .began } set {} }
    }
    private final class Up: UILongPressGestureRecognizer {
        override var state: UIGestureRecognizer.State { get { .ended } set {} }
    }
    private final class Two: UIPinchGestureRecognizer {
        nonisolated(unsafe) static var now = UIGestureRecognizer.State.began
        nonisolated(unsafe) static var times: CGFloat = 1
        override var state: UIGestureRecognizer.State { get { Self.now } set {} }
        override var scale: CGFloat { get { Self.times } set {} }
        override var numberOfTouches: Int { 2 }
        override func location(in view: UIView?) -> CGPoint { CGPoint(x: 200, y: 400) }
    }

    // MARK: A closer look

    /// As many pixels as the zoom needs, out of the file, and let go of afterwards.
    func testTwoFingersSeeMoreOfThePhotographAndNothingOfItStays() async throws {
        try await open([Photograph(id: "sign"), Photograph(id: "next")])
        let look = try look(), scale = UITraitCollection.current.displayScale
        XCTAssertFalse(showsMorePixels)
        try pinch(.began)
        try pinch(.changed, to: 1.2)
        XCTAssertEqual(look.closeness, 1)
        try pinch(.changed, to: 1.4)
        try pinch(.changed, to: 1.3)
        let comes = try await until { self.showsMorePixels }
        XCTAssertTrue(comes, "more of the photograph")
        XCTAssertEqual(asked, [2 * window.bounds.width * scale], "of the page in front alone")
        try pinch(.changed, to: 3.2)
        try pinch(.changed, to: 1.1)
        let more = try await until { self.asked.count == 2 }
        XCTAssertTrue(more)
        XCTAssertEqual(try XCTUnwrap(asked.last), min(4_032, 4 * window.bounds.width * scale))
        try pinch(.ended)
        let goes = try await until(3) { !self.showsMorePixels }
        XCTAssertTrue(goes, "it is let go of when the page is at rest")
    }

    /// Never more than twenty-four million, and a small file is not asked twice for what is
    /// there already.
    func testACloserLookAsksForNoMoreThanThereIs() async throws {
        try await open([
            Photograph(id: "huge", pixels: CGSize(width: 8_064, height: 6_048)),
            Photograph(id: "small", pixels: CGSize(width: 900, height: 675)),
            Photograph(id: "clip", kind: .video),
        ])
        let look = try look()
        look.closeness = 4
        let comes = try await until { !self.asked.isEmpty }
        XCTAssertTrue(comes)
        XCTAssertLessThanOrEqual(asked[0] * asked[0] * 3 / 4, 24_000_001)
        look.closeness = 1
        asked = []
        for page in [1, 2] {
            try turn(to: page)
            try await Task.sleep(for: .milliseconds(300))
            look.closeness = 4
            try await Task.sleep(for: .milliseconds(500))
            XCTAssertEqual(asked, [], "page \(page)")
            look.closeness = 1
        }
    }

    /// The phone may have less of it at hand than was asked for. That never takes the place
    /// of what is there already.
    func testACloserLookIsNeverSofter() async throws {
        try await open([Photograph(id: "sign"), Photograph(id: "next")])
        var pixels = CGFloat(480), answers = 0
        stage.closer = { _, _, _ in
            answers += 1
            let size = CGSize(width: pixels, height: pixels * 3 / 4)
            return UIGraphicsImageRenderer(size: size, format: .init(for: .init(displayScale: 1)))
                .image { UIColor.red.setFill(); $0.fill(CGRect(origin: .zero, size: size)) }
        }
        try pinch(.began)
        try pinch(.changed, to: 1.4)
        let isSofter = try await until(1.5) { self.showsMorePixels }
        XCTAssertFalse(isSofter, "480 pixels in the place of 900")
        pixels = 1_800
        try pinch(.changed, to: 3)
        let comes = try await until(3) { self.showsMorePixels }
        XCTAssertTrue(comes)
        XCTAssertEqual(answers, 2)
        try pinch(.ended)
    }

    // MARK: It settles

    private static let measured = PhotoFraming(
        inFront: [], attentionColumns: [0, 0, 9, 0, 0], attentionRows: [0, 0, 9, 0, 0],
        objectColumns: [0, 0, 9, 0, 0], objectRows: [0, 0, 9, 0, 0]
    )
    private var stills: [StillMomentView] { all(StillMomentView.self, in: window) }
    private func still(_ id: String) -> StillMomentView? { stills.last { $0.assetID == id } }
    /// How much larger than at rest it is drawn at this moment.
    private func size(_ view: StillMomentView?) -> CGFloat {
        guard let layer = view?.picture.layer else { return 0 }
        return (layer.presentation() ?? layer).affineTransform().a
    }
    private func isMoving(_ view: StillMomentView?) -> Bool {
        view?.picture.layer.animationKeys()?.isEmpty == false
    }

    /// It waits a little larger, begins when the page rests, and ends exactly where it was
    /// composed, in a box that never moves. Whoever comes back finds it at rest.
    func testItComesToRestOnceInFrontOfTheReader() async throws {
        try await open([
            Photograph(id: "first", kind: .livePhoto), Photograph(id: "lake", framing: Self.measured),
            Photograph(id: "last"),
        ])
        try turn(to: 1)
        let isThere = try await until(3) { self.size(self.still("lake")) > 1.04 }
        XCTAssertTrue(isThere, "it stands a little larger")
        let view = try XCTUnwrap(still("lake")), frame = view.convert(view.bounds, to: nil)
        let begins = try await until(3) { self.isMoving(view) }
        XCTAssertTrue(begins)
        XCTAssertEqual(size(view), 1.05, accuracy: 0.002, "from where it stood")
        var last = CGFloat(2)
        while isMoving(view) {
            let now = size(view)
            XCTAssertLessThanOrEqual(now, last + 0.0001, "only ever nearer to rest")
            XCTAssertGreaterThanOrEqual(now, 1)
            last = now
            XCTAssertEqual(view.convert(view.bounds, to: nil), frame)
            try await Task.sleep(for: .milliseconds(200))
        }
        XCTAssertLessThan(last, 1.0005, "and nobody sees it stop")
        XCTAssertTrue(view.picture.transform.isIdentity)
        XCTAssertEqual(view.picture.frame, view.bounds, "exactly the crop of the page")

        try turn(to: 2)
        try await Task.sleep(for: .milliseconds(500))
        try turn(to: 1)
        for _ in 1...20 {
            XCTAssertFalse(isMoving(still("lake")))
            if let view = still("lake") { XCTAssertEqual(size(view), 1) }
            try await Task.sleep(for: .milliseconds(40))
        }
    }

    /// The system lets a move begin some milliseconds after it has heard of it. Whoever touches
    /// the page before that finds the photograph where it stood, and not at the end of its way.
    func testTheMoveBeginsWhereThePhotographStood() async throws {
        try await open([
            Photograph(id: "first", kind: .livePhoto), Photograph(id: "lake", framing: Self.measured),
        ])
        try turn(to: 1)
        let begins = try await until(3) { self.isMoving(self.still("lake")) }
        XCTAssertTrue(begins)
        let view = try XCTUnwrap(still("lake")), layer = view.picture.layer
        CATransaction.flush()
        let begin = try XCTUnwrap(layer.animation(forKey: "settle")).beginTime
        layer.speed = 0
        layer.timeOffset = begin - 0.005
        CATransaction.flush()
        XCTAssertEqual(size(view), 1.05, accuracy: 0.002)
        view.touch = .pinched
        XCTAssertFalse(isMoving(view))
        XCTAssertEqual(size(view), 1.05, accuracy: 0.002, "two fingers keep it where they met it")
    }

    /// Nothing moves on a page that is not on the glass, and it is found at rest there.
    func testAPageThatIsLeftIsAtRest() async throws {
        try await open([Photograph(id: "lake", framing: Self.measured), Photograph(id: "last")])
        let begins = try await until(5) { self.isMoving(self.still("lake")) }
        XCTAssertTrue(begins)
        let view = try XCTUnwrap(still("lake"))
        try turn(to: 1)
        let stops = try await until(0.5) { !self.isMoving(view) }
        XCTAssertTrue(stops)
        XCTAssertTrue(view.picture.transform.isIdentity)
    }

    func testAHoldTakesOverWithoutAJump() async throws {
        try await open([Photograph(id: "lake", framing: Self.measured), Photograph(id: "last")])
        let isUnderWay = try await until(8) { (1.01...1.04).contains(self.size(self.still("lake"))) }
        XCTAssertTrue(isUnderWay)
        let view = try XCTUnwrap(still("lake"))
        var last = size(view)
        try hold(true)
        let end = ContinuousClock.now + .seconds(0.8)
        while .now < end {
            let now = size(view)
            XCTAssertLessThan(abs(now - last), 0.02)
            last = now
            try await Task.sleep(for: .milliseconds(8))
        }
        XCTAssertEqual(last, 1, accuracy: 0.0001)
        try hold(false)
        try await Task.sleep(for: .milliseconds(600))
        XCTAssertFalse(isMoving(view))
        XCTAssertEqual(size(view), 1)
    }

    /// Two fingers keep the photograph as they met it, and it is at rest when they leave.
    func testAPinchKeepsItWhereItIs() async throws {
        try await open([Photograph(id: "lake", framing: Self.measured), Photograph(id: "last")])
        let isUnderWay = try await until(8) { (1.01...1.04).contains(self.size(self.still("lake"))) }
        XCTAssertTrue(isUnderWay)
        let view = try XCTUnwrap(still("lake"))
        try pinch(.began)
        try pinch(.changed, to: 1.1)
        try await Task.sleep(for: .milliseconds(100))
        let met = size(view)
        XCTAssertGreaterThan(met, 1.004)
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertEqual(size(view), met, accuracy: 0.0001)
        try pinch(.ended)
        let rests = try await until(1) { self.size(view) == 1 && !self.isMoving(view) }
        XCTAssertTrue(rests)
    }

    /// Reduce Motion and films that do not start by themselves, a phone that saves power or
    /// is hot, a clip, a Live Photo, and a picture nobody has measured: as it always was.
    func testWhereItStandsStill() async throws {
        let lake = Photograph(id: "lake", framing: Self.measured), last = Photograph(id: "last")
        var clip = lake, live = lake, unknown = lake
        (clip.kind, live.kind, unknown.framing) = (.video, .livePhoto, nil)
        for (words, photograph, starts) in [
            ([:], lake, false), (["REPLAY_LOW_POWER": "1"], lake, true),
            (["REPLAY_HEAT": "serious"], lake, true), ([:], clip, true), ([:], live, true),
            ([:], unknown, true),
        ] as [([String: String], Photograph, Bool)] {
            PhoneState.tell(words)
            try await open([photograph, last], startsByItself: starts)
            try await Task.sleep(for: .milliseconds(900))
            XCTAssertEqual(stills.count, 0, "\(words) \(photograph.kind) \(starts)")
        }
    }

    // MARK: A panorama

    private static let coast: Photograph = {
        var framing = measured
        // Everybody looks to the right.
        (framing.attentionColumns, framing.objectColumns) = ([0, 0, 0, 9, 0], [0, 0, 0, 9, 0])
        return Photograph(id: "coast", pixels: CGSize(width: 12_000, height: 3_000), framing: framing)
    }()

    /// As wide as the page and as high as a tall picture, from one end to the other, and the
    /// whole strip under a finger. Whoever comes back finds it where it came to rest.
    func testAPanoramaGlidesFromEndToEnd() async throws {
        try await open([Self.coast, Photograph(id: "last")])
        let page = window.bounds.size
        let isThere = try await until { self.still("coast")?.picture.image != nil }
        XCTAssertTrue(isThere)
        let view = try XCTUnwrap(still("coast"))
        XCTAssertEqual(view.bounds.height, 0.55 * page.height, accuracy: 1)
        XCTAssertEqual(view.bounds.width, 4 * view.bounds.height, accuracy: 2)
        /// The left edge of the picture on the glass, wherever it is just now.
        func edge() -> CGFloat {
            let layer = view.picture.layer.presentation() ?? view.picture.layer
            return view.convert(layer.frame, to: nil).minX
        }
        XCTAssertEqual(edge(), 0, accuracy: 1, "from the end that is farther away")
        var farthest = CGFloat(0), last = edge()
        let begins = try await until(3) { self.isMoving(view) }
        XCTAssertTrue(begins)
        while isMoving(view) {
            let now = edge()
            XCTAssertLessThanOrEqual(now, 0.5, "the page is never bare")
            XCTAssertGreaterThanOrEqual(now + view.bounds.width, page.width - 0.5)
            XCTAssertLessThan(abs(now - last), 120)
            farthest = min(farthest, now)
            last = now
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertEqual(farthest, page.width - view.bounds.width, accuracy: 8, "to the other")
        XCTAssertTrue(view.picture.transform.isIdentity)
        let seen = -edge() / view.bounds.width
        XCTAssertTrue(seen < 0.7 && seen + page.width / view.bounds.width > 0.7, "at rest where people look")

        try hold(true)
        let opens = try await until(2) { abs(view.bounds.width - page.width) < 1 }
        XCTAssertTrue(opens, "a hold shows all of it")
        try hold(false)
        try turn(to: 1)
        try await Task.sleep(for: .milliseconds(300))
        try turn(to: 0)
        try await Task.sleep(for: .milliseconds(600))
        XCTAssertFalse(isMoving(still("coast")))
    }

    /// A hold takes over from wherever the picture is, and the page is never bare beside it
    /// while the strip closes, whichever way it glides.
    func testAHoldNeverBaresThePageBesideAPanorama() async throws {
        var other = Self.coast
        other.framing?.attentionColumns = [0, 9, 0, 0, 0]
        other.framing?.objectColumns = [0, 9, 0, 0, 0]
        // The third is let go of again before the strip has closed.
        for (photograph, moments, held) in [
            (Self.coast, [0, 0, 0, 0.4, 1, 1.5, 2, 2.5, 3, 6], 0.8), (other, [0, 0.6, 1.5, 2.5], 0.8),
            (Self.coast, [0, 1, 2.5], 0.15),
        ] {
            for moment in moments {
                try await open([photograph, Photograph(id: "last")])
                let begins = try await until {
                    let view = self.still("coast")
                    return moment > 0 ? self.isMoving(view) : self.stage.front === view && view != nil
                }
                XCTAssertTrue(begins)
                let view = try XCTUnwrap(still("coast")), page = window.bounds.width
                try await Task.sleep(for: .seconds(moment))
                let look = try look()
                try hold(true)
                let began = ContinuousClock.now
                var bare = CGFloat(0)
                while began.duration(to: .now) < .seconds(0.8) {
                    if held < 0.8, look.isHolding, began.duration(to: .now) > .seconds(held) {
                        try hold(false)
                    }
                    let layer = view.picture.layer.presentation() ?? view.picture.layer
                    let frame = layer.convert(layer.bounds, to: window.layer.presentation())
                    bare = max(bare, frame.minX, page - frame.maxX)
                    try await Task.sleep(for: .milliseconds(8))
                }
                XCTAssertLessThan(bare, 2, "points beside it, held after \(moment) s")
                if held == 0.8 { XCTAssertEqual(view.bounds.width, page, accuracy: 1, "all of it") }
                XCTAssertEqual(view.picture.frame.minX, view.bounds.minX, accuracy: 1)
                if held == 0.8 { try hold(false) }
            }
        }
    }

    /// One out of iCloud comes when the page is held already, and nothing of it glides then.
    func testAPanoramaThatComesUnderAFingerLiesStill() async throws {
        try await open([Self.coast, Photograph(id: "last")], isHeld: true)
        let isInFront = try await until { self.stage.front?.assetID == "coast" }
        XCTAssertTrue(isInFront)
        let view = try XCTUnwrap(still("coast")), page = window.bounds.width
        func bare() -> CGFloat {
            let layer = view.picture.layer.presentation() ?? view.picture.layer
            let frame = layer.convert(layer.bounds, to: window.layer.presentation())
            return max(frame.minX, page - frame.maxX)
        }
        for _ in 0..<12 {
            XCTAssertLessThan(bare(), 2, "points beside it")
            try await Task.sleep(for: .milliseconds(80))
        }
        XCTAssertEqual(view.bounds.width, page, accuracy: 1, "all of it")
        try hold(false)
        for _ in 0..<12 {
            XCTAssertLessThan(bare(), 2, "points beside it, let go of")
            try await Task.sleep(for: .milliseconds(80))
        }
        XCTAssertGreaterThan(view.bounds.width, page * 2)
        XCTAssertFalse(isMoving(view), "it has been seen")
    }

    /// The page in front has the pixels of a panorama that is seen from end to end. What
    /// waits beside it has those of a page, and lets go of the rest.
    func testOnlyThePanoramaInFrontIsLarge() async throws {
        let coasts = (0..<3).map { number in
            var coast = Self.coast
            coast.id = "coast\(number)"
            return coast
        }
        try await open(coasts)
        let page = window.bounds.size, scale = UITraitCollection.current.displayScale
        for picture in model.photographsToFetch(postID: "coast0", page: 0) {
            XCTAssertLessThanOrEqual(
                picture.size.width * picture.size.height,
                page.width * page.height * scale * scale + 1, picture.assetID
            )
        }
        var large: [String] {
            stills.filter { ($0.picture.image?.size.width ?? 0) > 5_000 }.map(\.assetID)
        }
        for (step, number) in [0, 1, 2, 1].enumerated() {
            if step > 0 { try turn(to: number) }
            let end = ContinuousClock.now + .seconds(1.5)
            while .now < end {
                XCTAssertLessThanOrEqual(large.count, 1)
                try await Task.sleep(for: .milliseconds(20))
            }
            XCTAssertEqual(large, ["coast\(number)"])
        }
        XCTAssertLessThanOrEqual(asked.reduce(0) { max($0, $1 * $1 / 4) }, 12e6)
        XCTAssertEqual(asked.count, 4, "once for every time it is in front")
    }

    func testAPanoramaIsTheStripWhereNothingMoves() async throws {
        try await open([Self.coast, Photograph(id: "last")], startsByItself: false)
        try await Task.sleep(for: .milliseconds(600))
        XCTAssertEqual(stills.count, 0)
        // Bare ground above and below it, where the high one would stand.
        XCTAssertFalse(isBare(at: window.bounds.midY))
        XCTAssertTrue(isBare(at: 0.3 * window.bounds.height))

        PhoneState.tell(["REPLAY_LOW_POWER": "1"])
        try await open([Self.coast, Photograph(id: "last")])
        try await Task.sleep(for: .milliseconds(600))
        XCTAssertEqual(stills.count, 0)
        XCTAssertTrue(isBare(at: 0.3 * window.bounds.height))
    }

    /// Loved lies over the feed and may open on the page that was in front a moment ago.
    func testAPanoramaStandsAsHighInLoved() async throws {
        try await open([Self.coast, Photograph(id: "last")])
        let begins = try await until { self.isMoving(self.still("coast")) }
        XCTAssertTrue(begins)
        let below = try XCTUnwrap(still("coast"))
        model.lovedShelf = Array(model.posts.prefix(1))
        let isThere = try await until(4) {
            self.stills.contains { $0 !== below && $0.assetID == "coast" && $0.picture.image != nil }
        }
        XCTAssertTrue(isThere, "it stands high there too")
        let above = try XCTUnwrap(stills.last { $0 !== below && $0.assetID == "coast" })
        XCTAssertEqual(above.bounds.size, below.bounds.size)
        let isInFront = try await until(3) { self.stage.front === above }
        XCTAssertTrue(isInFront)
        try await Task.sleep(for: .milliseconds(600))
        XCTAssertFalse(isBare(at: 0.3 * window.bounds.height))
        XCTAssertFalse(isMoving(above), "it has been seen")

        model.lovedShelf = nil
        let isBack = try await until(3) { self.stage.front === below }
        XCTAssertTrue(isBack)
        XCTAssertFalse(isBare(at: 0.3 * window.bounds.height))
    }

    /// Loved is opened before anything has moved: it glides there.
    func testAPanoramaNobodyHasSeenGlidesInLoved() async throws {
        try await open([Self.coast, Photograph(id: "last")])
        let isInFront = try await until { self.stage.front?.assetID == "coast" }
        XCTAssertTrue(isInFront)
        let below = try XCTUnwrap(still("coast"))
        XCTAssertFalse(isMoving(below))
        model.lovedShelf = Array(model.posts.prefix(1))
        let glides = try await until(4) {
            self.stills.contains { $0 !== below && self.isMoving($0) }
        }
        XCTAssertTrue(glides)
        XCTAssertFalse(isMoving(below), "and only there")
    }

    /// Somebody cut it to another shape in Photos after it was read.
    func testAPanoramaOfAnotherShapeLiesStill() async throws {
        var cut = Self.coast
        cut.delivered = CGSize(width: 3_000, height: 2_000)
        try await open([cut, Photograph(id: "last")])
        let y = window.bounds.midY, right = window.bounds.width - 4
        let isThere = try await until(4) { !self.isBare(at: y) }
        XCTAssertTrue(isThere)
        let end = ContinuousClock.now + .seconds(4)
        while .now < end {
            let edges = (colour(at: CGPoint(x: 4, y: y)), colour(at: CGPoint(x: right, y: y)))
            XCTAssertGreaterThan(edges.0[1], 90, "all of it from the left edge")
            XCTAssertGreaterThan(edges.1[2], 90, "to the right one")
            try await Task.sleep(for: .milliseconds(200))
        }
        XCTAssertFalse(stills.contains(where: isMoving))
        try hold(true)
        try await Task.sleep(for: .milliseconds(600))
        XCTAssertGreaterThan(colour(at: CGPoint(x: 4, y: y))[1], 90)
        try hold(false)
    }

    /// What is sent of a page is the page at rest: high where it stands high, and the strip
    /// where that is what the reader sees.
    func testAPanoramaIsSentAsItStands() async throws {
        for moves in [true, false] {
            try await open([Self.somebody, Photograph(id: "last")], startsByItself: moves)
            try await Task.sleep(for: .milliseconds(300))
            let post = try XCTUnwrap(model.posts.first), page = PageSize(window.bounds.size)
            let onThePage = try XCTUnwrap(model.plannedPages(for: post).first?.pictures(on: page).first)
            let stands = moves ? onThePage.standingTall : onThePage
            let items = model.shareItems(for: post, page: 0, scope: .post, pageSize: window.bounds.size)
            guard case let .post(sent)? = items.first, let picture = sent.page.pictures.first
            else { return XCTFail("a post is sent as its pages") }
            XCTAssertEqual(picture.crop.x, stands.crop.x, accuracy: 0.001)
            XCTAssertEqual(picture.crop.width, stands.crop.width, accuracy: 0.001)
            XCTAssertEqual(picture.width, SharedPost.glass.width, accuracy: 0.01)
            XCTAssertEqual(
                picture.height / picture.width, stands.height / stands.width, accuracy: 0.001
            )
            XCTAssertLessThanOrEqual(picture.y + picture.height, SharedPost.glass.captionTop)
            XCTAssertGreaterThanOrEqual(picture.y, 0)
            let face = Self.face
            XCTAssertLessThan(picture.crop.x, face.x)
            XCTAssertGreaterThan(picture.crop.x + picture.crop.width, face.x + face.width)
        }
    }

    /// The phone begins or ends to save power while Loved is open, and the two pages of one
    /// panorama stand differently. What is sent and the circle go by the one that is seen.
    func testThePageOfTheFeedIsSentAsItStandsAfterLoved() async throws {
        for (feed, loved) in [("1", "0"), ("0", "1")] {
            PhoneState.tell(["REPLAY_LOW_POWER": feed])
            try await open([Self.somebody, Photograph(id: "last")])
            let size = window.bounds.size, post = try XCTUnwrap(model.posts.first)
            let page = try XCTUnwrap(model.plannedPages(for: post).first)
            func assertAsSeen(isTall: Bool, _ words: String, line: UInt = #line) async throws {
                let words = "\(words), saving power there \(feed)"
                let stands = try await until(4) { self.isBare(at: 0.3 * size.height) != isTall }
                XCTAssertTrue(stands, words, line: line)
                let items = model.shareItems(for: post, page: 0, scope: .post, pageSize: size)
                guard case let .post(sent)? = items.first, let picture = sent.page.pictures.first
                else { return XCTFail("a post is sent as its pages", line: line) }
                XCTAssertEqual(picture.height > picture.width, isTall, words, line: line)
                // Nil where the middle of the circle lies outside of the strip.
                let height = model.closeUp(of: page, on: PageSize(size))?.picture.height ?? 0
                XCTAssertEqual(height > 0.5 * size.height, isTall, words, line: line)
            }
            try await assertAsSeen(isTall: feed == "0", "in the feed")
            PhoneState.tell(["REPLAY_LOW_POWER": loved])
            model.lovedShelf = [post]
            try await Task.sleep(for: .seconds(1))
            try await assertAsSeen(isTall: loved == "0", "in Loved")
            model.lovedShelf = nil
            try await Task.sleep(for: .seconds(1))
            try await assertAsSeen(isTall: feed == "0", "back in the feed")
        }
    }

    private static let face = NormalizedRect(x: 0.585, y: 0.62, width: 0.03, height: 0.16)
    private static let somebody: Photograph = {
        var somebody = coast
        somebody.framing?.faces = [face]
        return somebody
    }()

    /// The circle that closes into the earth stays on the face where that is drawn: at the
    /// end the page opens on, half way of the glide, and at rest. It lies still for the circle.
    func testTheCircleClosesOnTheFaceOfAPanorama() async throws {
        try await open([Self.somebody, Photograph(id: "last")])
        let glass = PageSize(window.bounds.size), post = try XCTUnwrap(model.posts.first)
        let page = try XCTUnwrap(model.plannedPages(for: post).first)
        func aimed() throws -> CloseUp { try XCTUnwrap(model.closeUp(of: page, on: glass)) }
        /// The middle of the face on the glass, wherever the picture is just now.
        func drawn() throws -> CGPoint {
            let view = try XCTUnwrap(still("coast")), face = Self.face
            let layer = view.picture.layer.presentation() ?? view.picture.layer
            let frame = view.convert(layer.frame, to: nil)
            return CGPoint(
                x: frame.minX + (face.x + face.width / 2) * frame.width,
                y: frame.minY + (face.y + face.height / 2) * frame.height
            )
        }
        func assertAimed(_ words: String, line: UInt = #line) throws {
            let aimed = try aimed(), drawn = try drawn()
            XCTAssertEqual(aimed.picture.height, 0.55 * window.bounds.height, accuracy: 1, words, line: line)
            XCTAssertEqual(aimed.head.x, drawn.x, accuracy: 3, words, line: line)
            XCTAssertEqual(aimed.head.y, drawn.y, accuracy: 3, words, line: line)
        }
        let isThere = try await until { self.still("coast")?.picture.image != nil }
        XCTAssertTrue(isThere)
        // It begins at one end, and the face is not on the glass there.
        XCTAssertFalse(window.bounds.contains(try drawn()))
        XCTAssertTrue(window.bounds.contains(try aimed().head), "where people look on what is seen")

        let isHalfWay = try await until(8) {
            let x = (try? drawn().x) ?? 0
            return self.isMoving(self.still("coast")) && x > 80 && x < self.window.bounds.width - 40
        }
        XCTAssertTrue(isHalfWay)
        let view = try XCTUnwrap(still("coast"))
        view.earth = .closing
        XCTAssertFalse(isMoving(view), "it lies still for the circle")
        try await Task.sleep(for: .milliseconds(60))
        XCTAssertTrue(window.bounds.contains(try drawn()))
        try assertAimed("half way")
        // Turned round before it had closed.
        view.earth = nil
        let rests = try await until(2) { view.picture.transform.isIdentity && !self.isMoving(view) }
        XCTAssertTrue(rests)
        try assertAimed("at rest")
    }

    /// The photographs of the wait stand as strips, and the first page of the feed does not.
    func testTheCircleOfTheWaitClosesOnTheStrip() async throws {
        try await open([Self.somebody, Photograph(id: "last")])
        let glass = PageSize(window.bounds.size), post = try XCTUnwrap(model.posts.first)
        let page = try XCTUnwrap(model.plannedPages(for: post).first)
        let strip = CGFloat(try XCTUnwrap(page.pictures(on: glass).first).height)
        XCTAssertLessThan(strip, 0.4 * window.bounds.height)
        (model.phase, model.isArriving) = (.indexing, true)
        // Nil where the middle of the circle lies outside of the strip.
        XCTAssertEqual(model.closeUp(of: page, on: glass)?.picture.height ?? strip, strip, accuracy: 1)
        model.phase = .ready
        XCTAssertEqual(
            try XCTUnwrap(model.closeUp(of: page, on: glass)).picture.height,
            0.55 * window.bounds.height, accuracy: 1, "it lands on the page of the feed"
        )
        model.isArriving = false
    }

    /// Neither half of a photograph, nor the one with more pixels.
    private func isBare(at y: CGFloat) -> Bool {
        let colour = colour(at: CGPoint(x: window.bounds.midX - 30, y: y))
        return colour.allSatisfy { $0 < 90 }
    }
}
#endif
