#if DEBUG
import ReplayCore
import SwiftUI
import UIKit
import XCTest
@testable import Replay

/// A post over several days says on every page which day it is, under the page, in the
/// picture that is shared and to VoiceOver. The towns lie in the open sea.
@MainActor
final class PageWordsTests: XCTestCase {
    private static let noon = Date(timeIntervalSince1970: 1_717_243_200)
    private static let spots = [
        Coordinate(latitude: -36, longitude: -12), Coordinate(latitude: -37, longitude: -12),
        Coordinate(latitude: -38, longitude: -12),
    ]

    /// Four pages over three days, the second and third of one day and one town.
    private func trip(
        place: String?, from noon: Date = noon, way: [String]? = nil
    ) throws -> (AppModel, PostSpec) {
        let ids = ["a", "b", "c", "d"], days = [0.0, 1, 1.1, 2], at = [0, 1, 1, 2]
        var post = PostSpec(
            id: "trip", archetype: .photoDump, orderedAssetIDs: ids, cropRects: [:],
            headline: "", subhead: "", trackID: "track", seed: 1,
            provenance: PostProvenance(lens: .trip, clusterID: "trip", candidateID: "trip"),
            cohesionScore: 1
        )
        var facts = CaptionInputs(
            startDate: noon, endDate: noon + 2 * 86_400, season: .summer,
            timeZoneIdentifier: "UTC", placeName: place, assetCount: 4
        )
        facts.route = way
        let towns = zip(ids, at).map { id, at in
            #""\#(id)":{"name":"\#(["North Haven", "Mill Haven", "South Haven"][at])","at":{"latitude":\#(Self.spots[at].latitude),"longitude":-12}}"#
        }.joined(separator: ",")
        facts.dayWitness = try JSONDecoder().decode(DayWitness.self, from: Data("""
            {"keepsChristmas":false,"shown":[],"clocks":[],"zones":{},"towns":{\(towns)}}
            """.utf8))
        post.captionInputs = facts
        let model = AppModel(photoLibrary: PhotoLibraryAdapter())
        var state = PersistedReplayState()
        state.checkpoint.lastCompletedAt = .now
        state.feedState.queue = [post]
        state.assets = ids.indices.map {
            AssetRecord(
                stableID: ids[$0], creationDate: noon + days[$0] * 86_400,
                coordinate: Self.spots[at[$0]], timeZoneIdentifier: "UTC", mediaType: .photo
            )
        }
        for id in ids {
            state.signals[id] = VisionSignals(assetID: id, aestheticScore: 0.5, textReadLongestSide: 1_024)
        }
        model.replacePersistedStateForTesting(state)
        model.phase = .ready
        // A page that is measured later is planned anew.
        let glass = ReplayStyle.glass
        model.pageMeasured(
            CGSize(width: glass.width, height: glass.height), pixels: UITraitCollection.current.displayScale
        )
        model.restingOn = (post.id, 0)
        model.pagePlans[post] = ids.map {
            PlannedPage(shape: .full, assetIDs: [$0], composition: PageComposition(
                name: "whole", rects: [NormalizedRect(x: 0, y: 0, width: 1, height: 1)], crops: [.full]
            ))
        }
        addTeardownBlock { @MainActor in
            model.pendingSaveTask?.cancel()
            model.refillTask?.cancel()
        }
        return (model, post)
    }

    private func day(_ day: Double) -> String {
        SpokenDate.day(Self.noon + day * 86_400, timeZone: .gmt)
    }

    func testEveryPageThatIsSharedSaysItsDay() throws {
        for (place, towns) in [("Sea", ["Sea", "Sea", "Sea", "Sea"]),
                               (nil, [nil, "Mill Haven", "Mill Haven", "South Haven"])] {
            let (model, post) = try trip(place: place)
            let sent = model.shareItems(
                for: post, page: 0, scope: .post, pageSize: CGSize(width: 375, height: 667)
            ).compactMap { if case let .post(sent) = $0 { sent } else { nil } }
            XCTAssertEqual(sent.map(\.place), towns)
            XCTAssertEqual(sent.map(\.date), [post.caption().date, day(1), day(1), day(2)])
        }
    }

    /// Whoever swipes through what was sent sees the words change and nothing jump.
    func testTheWordsStandAtOneHeightInAllPicturesThatAreSent() async throws {
        for place in ["Sea", nil] {
            let (model, post) = try trip(place: place)
            var feet: [CGFloat] = []
            for case let .post(sent) in model.shareItems(
                for: post, page: 0, scope: .post, pageSize: CGSize(width: 375, height: 667)
            ) {
                let black = UIGraphicsImageRenderer(size: CGSize(width: 40, height: 30)).image {
                    $0.fill(CGRect(x: 0, y: 0, width: 40, height: 30))
                }
                let image = try XCTUnwrap(sent.draw(sent.page.pictures.map { _ in try XCTUnwrap(black.cgImage) }))
                let drawn = try await PageSnapshot.of(
                    Image(decorative: image, scale: SharedPost.scale),
                    size: CGSize(width: SharedPost.glass.width, height: SharedPost.glass.height)
                )
                feet.append(try XCTUnwrap(drawn.rows(brighterThan: 0.6)).upperBound)
            }
            XCTAssertEqual(feet.count, 4)
            // The tail of a comma or a J may end a hair lower.
            for foot in feet { XCTAssertEqual(foot, feet[0], accuracy: 1, "\(place ?? "none") \(feet)") }
        }
    }

    func testVoiceOverSaysADayWhenItIsAnother() throws {
        let (model, post) = try trip(place: nil)
        let said = model.captions(of: post)
        XCTAssertEqual((0..<4).map { PostSpeech.news(on: $0, after: max(0, $0 - 1), of: said) }, [
            nil, "Mill Haven, \(day(1))", nil, "South Haven, \(day(2))",
        ])
        XCTAssertEqual((0..<4).map { PostSpeech.news(on: $0, after: min(3, $0 + 1), of: said) }, [
            post.caption().date, nil, "Mill Haven, \(day(1))", nil,
        ])
    }

    /// Back on a page, they hear its day again when they come from another one.
    func testVoiceOverSaysTheDayOnTheWayBackToo() async throws {
        try XCTSkipUnless(ListenerTests.elementsAreMade(true), "no elements without a listener")
        addTeardownBlock { @MainActor in _ = ListenerTests.elementsAreMade(false) }
        let (model, post) = try trip(place: "Sea")
        let window = UIWindow(windowScene: try XCTUnwrap(PageSnapshot.scene))
        window.rootViewController = UIHostingController(rootView: FeedView().environment(model))
        window.isHidden = false
        addTeardownBlock { @MainActor in
            window.isHidden = true
            model.playback.stop()
        }
        func photograph() -> NSObject? {
            Listener.element(in: window) { $0.accessibilityValue?.contains(" of 4") == true }
        }
        func value(at page: Int) async throws -> String? {
            for _ in 0..<200 where photograph()?.accessibilityValue?.contains("Page \(page) of 4") != true {
                try await Task.sleep(for: .milliseconds(50))
            }
            // What is drawn after the turn must not say anything else.
            try await Task.sleep(for: .milliseconds(300))
            // The pictures of these pages are nowhere.
            return photograph()?.accessibilityValue?.replacingOccurrences(of: ", Not downloaded", with: "")
        }
        var said = [try await value(at: 1)]
        for page in [2, 3, 4, 3, 2, 1] {
            let name = said.count < 4 ? "Next page" : "Previous page"
            let turn = try XCTUnwrap(photograph()?.accessibilityCustomActions?.first { $0.name == name })
            XCTAssertEqual(turn.actionHandler?(turn), true)
            said.append(try await value(at: page))
        }
        XCTAssertEqual(said, [
            "Page 1 of 4", "\(day(1)), Page 2 of 4", "Page 3 of 4", "\(day(2)), Page 4 of 4",
            "\(day(1)), Page 3 of 4", "Page 2 of 4", "\(post.caption().date), Page 1 of 4",
        ])
    }

    /// The rows of the glass on which the words stand.
    private func rows(_ model: AppModel, _ post: PostSpec, page: Int, of size: DynamicTypeSize) async throws
        -> ClosedRange<CGFloat> {
        let glass = ReplayStyle.glass
        let drawn = try await PageSnapshot.of(
            ZStack {
                Color.black
                PageCaption(post: post, page: page)
            }
            .environment(model).dynamicTypeSize(size),
            size: CGSize(width: glass.width, height: glass.height)
        )
        return try XCTUnwrap(drawn.rows(brighterThan: 0.6))
    }

    func testTheDateStandsAtOneHeightWithAndWithoutAPlace() async throws {
        let (model, post) = try trip(place: nil)
        for size in [DynamicTypeSize.large, .xxxLarge, .accessibility2] {
            let whole = try await rows(model, post, page: 0, of: size)
            for page in 1..<4 {
                let own = try await rows(model, post, page: page, of: size)
                // The tail of a comma or a J may end a hair lower.
                XCTAssertEqual(own.upperBound, whole.upperBound, accuracy: 1, "\(size) \(page)")
                XCTAssertLessThan(own.lowerBound, whole.lowerBound - 8, "a town over it")
            }
        }
    }

    /// The heading of a journey over the turn of a year takes two lines beside the capsule on
    /// every phone, and the days under the other pages take one. The place stays where it is.
    func testThePlaceStandsStillOverALongHeading() async throws {
        let (model, post) = try trip(place: "Sea", from: Self.noon + 212 * 86_400)
        for size in [DynamicTypeSize.accessibility1, .accessibility2, .accessibility5] {
            let whole = try await rows(model, post, page: 0, of: size)
            for page in 1..<4 {
                let own = try await rows(model, post, page: page, of: size)
                XCTAssertEqual(own.lowerBound, whole.lowerBound, accuracy: 0.5, "\(size) \(page)")
            }
        }
    }

    func testASpanOverTwoLinesBreaksBetweenItsDays() {
        func said(_ date: String, in letters: Int) -> String {
            CaptionGrowth.dayByDay(date) { $0.count <= letters }
        }
        XCTAssertEqual(said("30 December to 1 January 2025", in: 20), "30 December to\n1 January 2025")
        // It fits, or a day alone does not, or there is only one.
        for (date, letters) in [("30 December to 1 January 2025", 40), ("30 December to 1 January 2025", 12),
                                ("1 January 2025", 8)] {
            XCTAssertEqual(said(date, in: letters), date)
        }
    }

    /// The words wait for the finger, and the marks under them do not.
    func testTheWordsStandStillWhileAFingerDragsOverTheMiddle() async throws {
        let (model, post) = try trip(place: nil)
        let window = UIWindow(windowScene: try XCTUnwrap(PageSnapshot.scene))
        window.rootViewController = UIHostingController(rootView: FeedView().environment(model))
        window.isHidden = false
        addTeardownBlock { @MainActor in
            window.isHidden = true
            model.playback.stop()
        }
        func carousel(in view: UIView) -> UIScrollView? {
            if let found = view as? UIScrollView, !(found is UICollectionView),
               found.contentSize.width > found.bounds.width + 1 { return found }
            return view.subviews.lazy.compactMap { carousel(in: $0) }.first
        }
        /// The light of the words alone.
        func words() -> Data? {
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            let y = ReplayStyle.glass.height - ReplayStyle.footCentre - 24
            return UIGraphicsImageRenderer(size: CGSize(width: 200, height: 40), format: format).pngData { _ in
                window.drawHierarchy(
                    in: window.bounds.offsetBy(dx: -ReplayStyle.margin, dy: -y), afterScreenUpdates: true
                )
            }
        }
        var found: UIScrollView?
        for _ in 0..<200 where found == nil {
            found = carousel(in: window)
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertEqual(model.plannedPages(for: post).count, 4)
        let pages = try XCTUnwrap(found), width = pages.bounds.width
        try await Task.sleep(for: .seconds(1.5))
        let whole = words()
        pages.delegate?.scrollViewWillBeginDragging?(pages)
        for (turn, share) in [0.7, 0.3, 0.8].enumerated() {
            pages.contentOffset.x = width * share
            try await Task.sleep(for: .milliseconds(500))
            XCTAssertEqual(model.carouselPage(for: "trip"), share > 0.5 ? 1 : 0)
            XCTAssertEqual(words(), whole, "turn \(turn)")
        }
        pages.contentOffset.x = width
        pages.delegate?.scrollViewDidEndDragging?(pages, willDecelerate: false)
        try await Task.sleep(for: .seconds(1))
        XCTAssertNotEqual(words(), whole)
    }

    // MARK: From a page to the earth and back

    private static let way = ["North Haven", "South Haven"]

    /// Three towns a hundred kilometres apart: each page closes into the light it names, in the
    /// feed and in Loved, and the heading of all of them into the one with most of the pictures.
    func testTheTownUnderAPageLeadsToItsOwnLight() async throws {
        for (way, first) in [(nil, nil), (Self.way, "2 photos nearby, \(day(1))")] {
            let (model, post) = try trip(place: nil, way: way)
            for kind in [FeedPagerView.Kind.feed, .loved] {
                for (page, words, latitude) in [
                    (0, first, -37.0), (1, "2 photos, \(day(1))", -37), (3, "1 photo, \(day(2))", -38),
                ] {
                    model.recordCarouselPage(page, for: post.id)
                    let look = FeedLook()
                    look.showOnTheEarth(post, of: kind, in: model)
                    let visit = try XCTUnwrap(look.visit)
                    for _ in 0..<500 where look.visit != nil && visit.stage != .standing {
                        try await Task.sleep(for: .milliseconds(10))
                    }
                    XCTAssertEqual(look.visit?.words, words, "page \(page) of \(way ?? [])")
                    if words != nil {
                        XCTAssertEqual(visit.globe.viewLatitude, latitude, accuracy: 0.1, "page \(page)")
                    }
                    look.visit?.end()
                }
            }
        }
    }

    /// They turn to another page while the photograph still grows, and touch the town there.
    func testAnotherPageTurnedToWhileItOpensLeadsToItsOwnLight() async throws {
        let (model, post) = try trip(place: nil)
        let look = FeedLook()
        model.recordCarouselPage(3, for: post.id)
        look.showOnTheEarth(post, of: .feed, in: model)
        let left = try XCTUnwrap(look.visit)
        left.open()
        for _ in 0..<500 where left.stage != .opening { try await Task.sleep(for: .milliseconds(2)) }
        model.recordCarouselPage(1, for: post.id)
        look.showOnTheEarth(post, of: .feed, in: model)
        for _ in 0..<500 where look.visit?.stage != .standing { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(look.visit?.words, "2 photos, \(day(1))")
        look.visit?.end()
    }

    /// Where the heading is only a date, the page with a town can be tapped and the first cannot,
    /// by a finger and by VoiceOver.
    func testOnlyAPageThatNamesAPlaceLeadsToTheEarth() async throws {
        try XCTSkipUnless(ListenerTests.elementsAreMade(true), "no elements without a listener")
        addTeardownBlock { @MainActor in _ = ListenerTests.elementsAreMade(false) }
        for page in [0, 1] {
            let (model, post) = try trip(place: nil)
            let window = try open(model, on: page, of: post)
            func canShowIt() -> Bool? {
                Listener.element(in: window) { $0.accessibilityValue?.contains("Page \(page + 1) of 4") == true }?
                    .accessibilityCustomActions?.contains { $0.name == "Show on the earth" }
            }
            for _ in 0..<200 where canShowIt() != (page == 1) { try await Task.sleep(for: .milliseconds(50)) }
            XCTAssertEqual(canShowIt(), page == 1, "page \(page)")
            let press = try XCTUnwrap(pager(in: window)?.gestureRecognizers?.lazy.compactMap { $0 as? CaptionPress }.first)
            let there = CGPoint(x: 30, y: window.bounds.height - ReplayStyle.footCentre)
            for _ in 0..<40 where PageInFrontTests.answers(press, at: there) != (page == 1) {
                try await Task.sleep(for: .milliseconds(50))
            }
            XCTAssertEqual(PageInFrontTests.answers(press, at: there), page == 1, "page \(page)")
        }
    }

    /// While the photograph grows out of its light its own words are there again, and over the
    /// earth stand the same ones in the same place.
    func testTheWordsOverTheEarthAreThoseOfThePageThatWasLeft() async throws {
        for size in [UIContentSizeCategory.large, .accessibilityLarge] {
            let (model, post) = try trip(place: nil, way: Self.way)
            let window = try open(model, on: 3, of: post, at: size)
            for _ in 0..<200 where pager(in: window).flatMap(look) == nil { try await Task.sleep(for: .milliseconds(50)) }
            let look = try XCTUnwrap(pager(in: window).flatMap(look))
            look.leaveTop()
            try await Task.sleep(for: .seconds(1.5))
            let page = letters(in: window)
            XCTAssertGreaterThan(page.count, 200)
            for isDragged in [false, true] {
                var worst: Int?
                // On a busy Mac the moment can be missed.
                for _ in 0..<10 where worst == nil {
                    look.showOnTheEarth(post, of: .feed, in: model)
                    let visit = try XCTUnwrap(look.visit)
                    for _ in 0..<500 where visit.stage != .standing { try await Task.sleep(for: .milliseconds(10)) }
                    visit.open()
                    for _ in 0..<500 where visit.stage != .opening { try await Task.sleep(for: .milliseconds(2)) }
                    // A finger has dragged the next page over the middle, and the words wait for it.
                    if isDragged { model.recordCarouselPage(2, for: post.id) }
                    // What they have from there gives its place to the date first.
                    try await Task.sleep(for: .milliseconds(300))
                    while look.visit != nil {
                        let now = letters(in: window)
                        if look.visit != nil { worst = max(worst ?? 0, now.subtracting(page).count) }
                        try await Task.sleep(for: .milliseconds(10))
                    }
                    model.recordCarouselPage(3, for: post.id)
                }
                let others = try XCTUnwrap(worst)
                XCTAssertLessThan(others, page.count / 10, "other words at \(size.rawValue), dragged: \(isDragged)")
            }
        }
    }

    /// iOS ended the app on the last page of a post, and the photograph of that page is deleted
    /// since. The feed shows the first one, and share and the earth are about that one too.
    func testAPageThatIsGoneIsNotTheOneTheyAreAt() async throws {
        let key = AppModel.resumePageDefaultsKey, before = UserDefaults.standard.object(forKey: key)
        addTeardownBlock { @MainActor in UserDefaults.standard.set(before, forKey: key) }
        let (model, post) = try trip(place: nil, way: Self.way)
        UserDefaults.standard.set([post.id, "4"], forKey: key)
        model.goBackToThePage(of: post.id)
        XCTAssertEqual(model.plannedPages(for: post).count, 4)
        let window = try open(model, on: model.carouselPage(for: post.id), of: post)
        for _ in 0..<200 where pager(in: window).flatMap(look) == nil { try await Task.sleep(for: .milliseconds(50)) }
        let look = try XCTUnwrap(pager(in: window).flatMap(look))
        look.leaveTop()
        try await Task.sleep(for: .seconds(1.5))
        XCTAssertEqual(model.restingOn?.page, 0)
        XCTAssertEqual(model.carouselPage(for: post.id), 0)
        let page = letters(in: window)
        XCTAssertGreaterThan(page.count, 200)
        var worst: Int?
        // On a busy Mac the moment can be missed.
        for _ in 0..<10 where worst == nil {
            look.showOnTheEarth(post, of: .feed, in: model)
            let visit = try XCTUnwrap(look.visit)
            for _ in 0..<500 where visit.stage != .standing { try await Task.sleep(for: .milliseconds(10)) }
            visit.open()
            for _ in 0..<500 where visit.stage != .opening { try await Task.sleep(for: .milliseconds(2)) }
            try await Task.sleep(for: .milliseconds(300))
            while look.visit != nil {
                let now = letters(in: window)
                if look.visit != nil { worst = max(worst ?? 0, now.subtracting(page).count) }
                try await Task.sleep(for: .milliseconds(10))
            }
        }
        XCTAssertLessThan(try XCTUnwrap(worst), page.count / 10, "other words over the earth")
    }

    private func open(
        _ model: AppModel, on page: Int, of post: PostSpec, at size: UIContentSizeCategory = .large
    ) throws -> UIWindow {
        // Nothing is taught meanwhile.
        for key in [FeedLesson.hasTurnedAPageKey, FeedLesson.hasTurnedSidewaysKey] {
            let before = UserDefaults.standard.object(forKey: key)
            FeedLesson.learnt(key)
            addTeardownBlock { @MainActor in UserDefaults.standard.set(before, forKey: key) }
        }
        model.recordCarouselPage(page, for: post.id)
        let window = UIWindow(windowScene: try XCTUnwrap(PageSnapshot.scene))
        window.traitOverrides.preferredContentSizeCategory = size
        window.rootViewController = UIHostingController(rootView: FeedView().environment(model))
        window.isHidden = false
        addTeardownBlock { @MainActor in
            window.isHidden = true
            model.playback.stop()
        }
        return window
    }

    private func pager(in view: UIView) -> PagerCollectionView? {
        (view as? PagerCollectionView) ?? view.subviews.lazy.compactMap { self.pager(in: $0) }.first
    }

    private func look(of pager: PagerCollectionView) -> FeedLook? {
        func part(_ name: String, of whole: Any) -> Any? {
            Mirror(reflecting: whole).children.first { $0.label == name }?.value
        }
        return pager.delegate.flatMap { part("parent", of: $0) as? FeedPagerView }?.look
    }

    /// The points of the glass on which there are words, left of the heart.
    private func letters(in window: UIWindow) -> Set<Int> {
        let width = Int(window.bounds.width) - 130, height = 170, top = window.bounds.height - CGFloat(height) - 20
        var bytes = [UInt8](repeating: 0, count: width * height)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format).image { _ in
            window.drawHierarchy(in: window.bounds.offsetBy(dx: 0, dy: -top), afterScreenUpdates: false)
        }
        CGContext(
            data: &bytes, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue
        )?.draw(image.cgImage!, in: CGRect(x: 0, y: 0, width: width, height: height))
        return Set(bytes.indices.filter { bytes[$0] > 100 })
    }
}
#endif
