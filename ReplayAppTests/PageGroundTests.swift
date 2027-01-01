#if DEBUG
import ReplayCore
import SwiftUI
import XCTest
@testable import Replay

/// The ground, the shades and the caption, read back off the screen.
final class PageGroundTests: XCTestCase {
    /// The largest phone and the smallest one.
    private static let screens = [
        CGSize(width: 440, height: 956), CGSize(width: 375, height: 667),
    ]

    /// The shades lie on the picture and nowhere else, so the ground beside it is
    /// one colour from edge to edge.
    @MainActor
    func testTheGroundIsOneFlatColourAroundAPicture() async throws {
        let ground = PlateColor.derived(from: [[0.20, 0.16, 0.12]])
        for screen in Self.screens {
            for size in [DynamicTypeSize.large, .accessibility5] {
                let picture = PagePicture(
                    assetID: "a", x: 0, y: screen.height * 0.3,
                    width: screen.width, height: screen.height * 0.4
                )
                let page = try await PageSnapshot.of(
                    ZStack(alignment: .topLeading) {
                        PageGround(color: ground)
                        PlacedPicture(
                            place: PicturePlace(
                                picture: picture, page: screen, scale: PageSnapshot.scale
                            ),
                            page: screen
                        ) { Color.white }
                    }
                    .dynamicTypeSize(size),
                    size: screen
                )
                for y in stride(from: CGFloat(1), to: screen.height, by: 3)
                where y < picture.y - 1 || y > picture.y + picture.height + 1 {
                    let seen = page.colour(x: screen.width / 2, y: y)
                    XCTAssertEqual(seen.red, ground.red, accuracy: 0.012, "\(y)")
                    XCTAssertEqual(seen.green, ground.green, accuracy: 0.012, "\(y)")
                    XCTAssertEqual(seen.blue, ground.blue, accuracy: 0.012, "\(y)")
                }
                let middle = page.colour(x: screen.width / 2, y: screen.height * 0.45)
                XCTAssertGreaterThan(middle.red, 0.5)
            }
        }
    }

    /// Words that have grown past the two lines the light was measured under get
    /// the whole shade when they stand on a picture, and only then.
    func testTheShadeFollowsWordsThatHaveGrown() {
        let light = PageShade(top: 0.35, bottom: 0.35)
        func picture(_ foot: Double) -> [PagePicture] {
            [PagePicture(assetID: "a", x: 0, y: 0, width: 440, height: foot)]
        }
        XCTAssertEqual(light.under(picture(956), captionGrowth: 10, on: .reference), light)
        XCTAssertEqual(
            light.under(picture(956), captionGrowth: 60, on: .reference),
            PageShade(top: 0.35, bottom: 1)
        )
        XCTAssertEqual(light.under(picture(700), captionGrowth: 60, on: .reference), light)
        let clip = PageShade(top: 1, bottom: 1, reach: PageMetrics.nearReach)
        XCTAssertEqual(clip.under(picture(956), captionGrowth: 60, on: .reference), clip)
    }

    /// The full shade alone has to carry the words: over a pure white photograph,
    /// everywhere a letter can be, white reads at 4.5 to 1. The caption's own
    /// shadow only adds to it.
    @MainActor
    func testTheCaptionReadsOverAPureWhitePhotograph() async throws {
        let place = "A place with a rather long name"
        for screen in Self.screens {
            for size in [DynamicTypeSize.large, .xxxLarge, .accessibility5] {
                let words = try await caption(
                    place: place, date: "January 1, 2024",
                    screen: screen, textSize: size
                )
                let box = try XCTUnwrap(words.rows(brighterThan: 0.6))
                let ground = try await PageSnapshot.of(
                    ZStack {
                        Color.white
                        PageShades()
                    }
                    .environment(\.captionPlace, place)
                    .dynamicTypeSize(size),
                    size: screen
                )
                for y in stride(from: box.lowerBound, through: box.upperBound, by: 1) {
                    let seen = ground.colour(x: 40, y: y)
                    let contrast = 1.05 / (Self.light(seen) + 0.05)
                    XCTAssertGreaterThanOrEqual(contrast, 4.5, "\(screen) \(size) \(y)")
                }
            }
        }
    }

    /// Nothing darkens the top of a photograph once the name of the app and its
    /// buttons have left it, nor where they never stood. Over the pictures of the
    /// wait they always stand, and over the first post from its first moment on,
    /// so that nothing up there changes when the feed takes over.
    @MainActor
    func testTheShadeAtTheTopLeavesWithTheWordsThere() async throws {
        let look = FeedLook()
        func shades(
            _ look: FeedLook?, stands: Bool = false
        ) async throws -> (top: Double, foot: Double) {
            let page = try await PageSnapshot.of(
                ZStack {
                    Color.white
                    PageShades()
                }
                .environment(look)
                .environment(\.topStands, stands),
                size: Self.screens[0]
            )
            return (Self.light(page.colour(x: 40, y: 8)), Self.light(page.colour(x: 40, y: 890)))
        }
        func top(_ look: FeedLook?) async throws -> Double { try await shades(look).top }
        let waiting = try await shades(nil, stands: true)
        look.isArriving = true
        let arriving = try await shades(look)
        XCTAssertEqual(arriving.top, waiting.top, accuracy: 0.004)
        XCTAssertGreaterThan(arriving.foot, 0.98)
        look.isArriving = false
        let there = try await shades(look)
        XCTAssertEqual(there.top, waiting.top, accuracy: 0.004)
        XCTAssertEqual(there.foot, waiting.foot, accuracy: 0.004)
        let before = try await top(look)
        XCTAssertLessThan(before, 0.4)
        look.leaveTop()
        let after = try await top(look)
        XCTAssertGreaterThan(after, 0.98)
        let without = try await top(nil)
        XCTAssertGreaterThan(without, 0.98)
    }

    /// The words and the buttons stand where the pages are planned for them.
    @MainActor
    func testTheFootIsWhereThePagesArePlannedForIt() throws {
        let scene = try XCTUnwrap(
            UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        )
        let glass = PageSize(scene.screen.bounds.size)
        XCTAssertEqual(ReplayStyle.wordmarkCentre, glass.wordmarkCentre)
        XCTAssertEqual(ReplayStyle.footCentre, glass.height - glass.footCentre)
        XCTAssertEqual(
            CaptionPlace.top(
                ofWords: 2 * PageMetrics.copyLine + PageMetrics.copyGap,
                isLarge: false, on: glass
            ),
            glass.height - glass.captionTop, accuracy: 0.01
        )
    }

    /// SwiftUI lays a fading page out on a thread of its own. A place that is
    /// looked up on the main one ends the app there.
    @MainActor
    func testTheFootCanBeLaidOutOffTheMainThread() async {
        let glass = ReplayStyle.glass
        let top = await Task.detached {
            XCTAssertFalse(Thread.isMainThread)
            return CaptionPlace.top(ofWords: 36, isLarge: true, on: glass)
        }.value
        XCTAssertGreaterThan(top, 36 + glass.line)
    }

    /// The words and the capsule beside them have one middle, whether a post has
    /// a place or only a date.
    @MainActor
    func testTheWordsStandOnTheFootLine() async throws {
        for screen in Self.screens {
            // No letter of these hangs under its line or stands above it.
            let both = try await caption(place: "Tours", date: "2024", screen: screen)
            let alone = try await caption(place: nil, date: "2024", screen: screen)
            let line = screen.height - ReplayStyle.wordmarkCentre
            for page in [both, alone] {
                let rows = try XCTUnwrap(page.rows(brighterThan: 0.6))
                XCTAssertEqual((rows.lowerBound + rows.upperBound) / 2, line, accuracy: 1.5)
            }
        }
    }

    /// However large the type, the words leave the marks and the capsule alone.
    @MainActor
    func testLargeWordsGrowUpwards() async throws {
        let long = "A place whose name is far too long for one line of anything"
        let marks = ReplayStyle.marksCentre + PageMarks.height / 2
        for screen in Self.screens {
            for size in [DynamicTypeSize.large, .xxxLarge, .accessibility1, .accessibility5] {
                let page = try await caption(
                    place: long, date: "22 to 29 December 2023", screen: screen, textSize: size
                )
                let rows = try XCTUnwrap(page.rows(brighterThan: 0.6))
                XCTAssertLessThanOrEqual(rows.upperBound, screen.height - marks - 2, "\(size)")
                XCTAssertGreaterThan(rows.lowerBound, screen.height * 0.55, "\(size)")
                // Nothing behind the capsule, and at the largest sizes the place
                // over it, from one margin to the other.
                let line = screen.height - ReplayStyle.footCentre
                let left = screen.width - ReplayStyle.margin - ReplayStyle.capsule.width
                let button = ReplayStyle.button / 2
                XCTAssertFalse(Self.hasInk(page, x: left...screen.width, y: line - button...line + button))
                XCTAssertEqual(
                    Self.hasInk(page, x: left...screen.width, y: 0...line - button),
                    size.isAccessibilitySize, "\(size)"
                )
            }
        }
    }

    /// A date over two months is the longest there is. Beside the capsule of a narrow phone it
    /// still says its year, at every ordinary text size: two years do not look the same.
    @MainActor
    func testTheLongestDateKeepsItsYear() throws {
        for screen in [375.0, 320.0] {
            for size in DynamicTypeSize.allCases where !size.isAccessibilitySize {
                let drawn = try ["2024", "2025"].map { year in
                    let renderer = ImageRenderer(
                        content: FeedPostCopy(
                            place: nil, date: "28 September to 3 October \(year)", isOnAPicture: false
                        )
                        .environment(\.dynamicTypeSize, size)
                        .frame(
                            width: screen - ReplayStyle.margin - CaptionPlace.besideTheCapsule,
                            height: 40
                        )
                        .background(.black)
                    )
                    renderer.scale = 3
                    return try XCTUnwrap(renderer.uiImage?.pngData())
                }
                XCTAssertNotEqual(drawn[0], drawn[1], "no year at \(screen), \(size)")
            }
        }
    }

    /// What there is from here, over the earth beside its one round button, says its years at
    /// every text size.
    @MainActor
    func testTheLineOnTheEarthKeepsItsYear() throws {
        for size in DynamicTypeSize.allCases {
            for words in ["1,214 photos and videos nearby, 2019 to 202", "114 photos and videos nearby, September 28, 202"] {
                let drawn = try ["4", "5"].map { year in
                    let renderer = ImageRenderer(
                        content: PostCaption(place: "Harbour", date: "5 May 2024", count: words + year)
                            .environment(\.dynamicTypeSize, size)
                            .frame(width: ReplayStyle.glass.width, height: ReplayStyle.glass.height)
                            .background(.black)
                    )
                    renderer.scale = 3
                    return try XCTUnwrap(renderer.uiImage?.pngData())
                }
                XCTAssertNotEqual(drawn[0], drawn[1], "no year at \(ReplayStyle.glass.width), \(size): \(words)")
            }
        }
    }

    /// The first and the last day of two years are more than one line holds beside the
    /// capsule. They stay off the marks and off the edge of a picture, and in the shade.
    @MainActor
    func testADateOfTwoLinesStandsClearOfTheMarks() async throws {
        let marks = ReplayStyle.marksCentre + PageMarks.height / 2
        let date = "Sep 5, 2025 to Jul 18, 2026"
        for (screen, size) in zip(Self.screens, [DynamicTypeSize.accessibility2, .accessibility5]) {
            for (place, foot) in [(nil, nil), ("Tours", nil), (nil, 110), ("Tours", 150)] as [(String?, CGFloat?)] {
                let page = try await caption(
                    place: place, date: date, screen: screen, textSize: size, picturesFoot: foot
                )
                let rows = try XCTUnwrap(page.rows(brighterThan: 0.6))
                let edge = screen.height - (foot ?? 0), at = "\(screen) \(place ?? "-") \(foot ?? 0)"
                // On a picture they have the whole width.
                if foot == nil { XCTAssertGreaterThan(rows.upperBound - rows.lowerBound, 40, at) }
                XCTAssertLessThanOrEqual(rows.upperBound, screen.height - marks - 6, at)
                XCTAssertTrue(rows.upperBound <= edge - 6 || rows.lowerBound >= edge + 4, "\(rows) \(at)")
                guard rows.upperBound < edge else { continue }
                let ground = try await PageSnapshot.of(
                    ZStack {
                        Color.white
                        PageShades()
                    }
                    .environment(\.captionPlace, place)
                    .environment(\.captionDate, date)
                    .environment(\.picturesFoot, foot)
                    .dynamicTypeSize(size),
                    size: screen
                )
                for y in stride(from: rows.lowerBound, through: rows.upperBound, by: 4) {
                    let contrast = 1.05 / (Self.light(ground.colour(x: 40, y: y)) + 0.05)
                    XCTAssertGreaterThanOrEqual(contrast, 4.5, "\(y) \(at)")
                }
            }
        }
    }

    /// At the accessibility sizes no edge of a picture runs through the words.
    /// Where it would, all of them stand on the picture and the shade with them.
    @MainActor
    func testLargeWordsKeepClearOfTheEdgeOfThePicture() async throws {
        let screen = CGSize(width: ReplayStyle.glass.width, height: ReplayStyle.glass.height)
        for foot in stride(from: CGFloat(0), through: 400, by: 20) {
            for place in [nil, "Tours", "A place whose name is far too long for one line of it"] {
                let page = try await caption(
                    place: place, date: "2024", screen: screen, textSize: .accessibility3,
                    picturesFoot: foot
                )
                let rows = try XCTUnwrap(page.rows(brighterThan: 0.6))
                let edge = screen.height - foot
                XCTAssertTrue(
                    rows.upperBound <= edge - 6 || rows.lowerBound >= edge + 4,
                    "\(place ?? "-") \(rows) at \(edge)"
                )
                // As dark behind every letter as white words need.
                guard rows.upperBound < edge else { continue }
                let ground = try await PageSnapshot.of(
                    ZStack {
                        Color.white
                        PageShades()
                    }
                    .environment(\.captionPlace, place)
                    .environment(\.picturesFoot, foot)
                    .dynamicTypeSize(.accessibility3),
                    size: screen
                )
                for y in stride(from: rows.lowerBound, through: rows.upperBound, by: 4) {
                    let contrast = 1.05 / (Self.light(ground.colour(x: 40, y: y)) + 0.05)
                    XCTAssertGreaterThanOrEqual(contrast, 4.5, "\(place ?? "-") \(y)")
                }
            }
        }
    }

    /// The marks under the words have to show on a photograph that is white
    /// there, each as itself.
    @MainActor
    func testThePageMarksShowOverAPureWhitePhotograph() async throws {
        let screen = Self.screens[0]
        let page = try await PageSnapshot.of(
            ZStack {
                Color.white
                PageShades()
                PageMarks(content: .pages(count: 3, current: 0)).underTheFootLine()
            },
            size: screen
        )
        let y = screen.height - ReplayStyle.marksCentre
        let here = Self.light(page.colour(x: ReplayStyle.margin + 6, y: y))
        let other = Self.light(page.colour(x: ReplayStyle.margin + 22, y: y))
        let ground = Self.light(page.colour(x: ReplayStyle.margin + 80, y: y))
        XCTAssertGreaterThan(here, 0.95)
        XCTAssertGreaterThanOrEqual((here + 0.05) / (ground + 0.05), 4.5)
        XCTAssertGreaterThanOrEqual((here + 0.05) / (other + 0.05), 1.8)
    }

    func testAVeryLongPostShowsOnlyTheNearestMarks() {
        XCTAssertEqual(PageMarks.shown(count: 24, current: 20), 0..<24)
        XCTAssertEqual(PageMarks.shown(count: 40, current: 0), 0..<15)
        XCTAssertEqual(PageMarks.shown(count: 40, current: 20), 13..<28)
        XCTAssertEqual(PageMarks.shown(count: 40, current: 39), 25..<40)
    }

    /// On a small phone at the largest text the two shades are together taller
    /// than the screen, and must not make the page taller with them.
    @MainActor
    func testTheShadesNeverStretchThePage() async throws {
        let screen = CGSize(width: 375, height: 667)
        let page = try await PageSnapshot.of(
            ZStack(alignment: .bottom) {
                Color.black
                PageShades(captionLift: 260)
                Color.white.frame(height: 40).padding(.bottom, 100)
            }
            .dynamicTypeSize(.accessibility5),
            size: screen
        )
        let rows = try XCTUnwrap(page.rows(brighterThan: 0.6))
        XCTAssertEqual(rows.upperBound, screen.height - 100, accuracy: 0.7)
    }

    // MARK: -

    private static func light(
        _ colour: (red: Double, green: Double, blue: Double)
    ) -> Double {
        func linear(_ value: Double) -> Double {
            value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(colour.red) + 0.7152 * linear(colour.green)
            + 0.0722 * linear(colour.blue)
    }

    /// Whether anything light stands in this part of a dark page.
    private static func hasInk(
        _ page: PageSnapshot, x: ClosedRange<CGFloat>, y: ClosedRange<CGFloat>
    ) -> Bool {
        stride(from: y.lowerBound, to: y.upperBound, by: 1).contains { y in
            stride(from: x.lowerBound, to: x.upperBound, by: 0.5).contains { x in
                light(page.colour(x: x, y: y)) > 0.3
            }
        }
    }

    /// The caption where every page puts it.
    @MainActor
    private func caption(
        place: String?, date: String, screen: CGSize,
        textSize: DynamicTypeSize = .large, picturesFoot: CGFloat? = nil
    ) async throws -> PageSnapshot {
        try await PageSnapshot.of(
            ZStack {
                Color.black
                PostCaption(place: place, date: date)
            }
            .environment(\.captionPlace, place)
            .environment(\.picturesFoot, picturesFoot)
            .dynamicTypeSize(textSize),
            size: screen
        )
    }
}
#endif
