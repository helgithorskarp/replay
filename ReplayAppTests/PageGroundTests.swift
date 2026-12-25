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
        XCTAssertEqual(light.under(picture(956), captionGrowth: 10, pageHeight: 956), light)
        XCTAssertEqual(
            light.under(picture(956), captionGrowth: 60, pageHeight: 956),
            PageShade(top: 0.35, bottom: 1)
        )
        XCTAssertEqual(light.under(picture(700), captionGrowth: 60, pageHeight: 956), light)
    }

    /// The full shade alone has to carry the words: over a pure white photograph,
    /// everywhere a letter can be, white reads at 4.5 to 1. The caption's own
    /// shadow only adds to it.
    @MainActor
    func testTheCaptionReadsOverAPureWhitePhotograph() async throws {
        for screen in Self.screens {
            for size in [DynamicTypeSize.large, .xxxLarge, .accessibility5] {
                let words = try await caption(
                    place: "A place with a rather long name", date: "January 1, 2024",
                    screen: screen, textSize: size
                )
                let box = try XCTUnwrap(words.rows(brighterThan: 0.6))
                let ground = try await PageSnapshot.of(
                    ZStack {
                        Color.white
                        PageShades()
                    }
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

    @MainActor
    func testTheDateStandsOnOneLineWithAPlaceOrWithout() async throws {
        for screen in Self.screens {
            // No letter of this date hangs under the line.
            let date = "March 1 to 3 2024"
            let alone = try await caption(place: nil, date: date, screen: screen)
            let under = try await caption(
                place: "Somewhere", date: date, screen: screen
            )
            let foot = screen.height - ReplayStyle.captionFloor
            for page in [alone, under] {
                let rows = try XCTUnwrap(page.rows(brighterThan: 0.6))
                XCTAssertEqual(rows.upperBound, foot, accuracy: 0.7)
            }
            XCTAssertEqual(
                Double(ReplayStyle.captionFloor),
                PageMetrics.height - PageMetrics.copyBaseline
            )
        }
    }

    /// A tall photograph reaches under the position bar, and may be white there.
    @MainActor
    func testThePositionBarShowsOverAPureWhitePhotograph() async throws {
        let screen = Self.screens[0]
        let page = try await PageSnapshot.of(
            ZStack(alignment: .top) {
                Color.white
                PageShades()
                CarouselSegments(selectedIndex: 0, count: 2)
                    .padding(.horizontal, ReplayStyle.margin)
                    .padding(.top, 102)
            },
            size: screen
        )
        let middle: CGFloat = 103.5
        let here = Self.light(page.colour(x: 100, y: middle))
        let edge = Self.light(page.colour(x: 100, y: 101.7))
        let other = Self.light(page.colour(x: 340, y: middle))
        XCTAssertGreaterThan(here, 0.95)
        XCTAssertGreaterThanOrEqual((here + 0.05) / (edge + 0.05), 3)
        XCTAssertGreaterThanOrEqual((here + 0.05) / (other + 0.05), 2.5)
    }

    /// The pages are planned around the header the phone draws, and it stands on
    /// one line whatever a phone reports as its safe area.
    @MainActor
    func testTheHeaderStandsWhereThePagesArePlannedForIt() {
        for screen in [CGSize(width: 375, height: 812), CGSize(width: 440, height: 956)] {
            let centre = ReplayStyle.wordmarkCentre(screen: screen)
            XCTAssertEqual(Double(centre), PageMetrics.wordmarkCentre)
            let bar = centre + ReplayStyle.button / 2
                + CGFloat(PageMetrics.positionBarGap + PageMetrics.positionBarHeight)
            XCTAssertEqual(Double(bar), PageMetrics.chromeInk)
        }
        // A home button: the header clears two stacked photographs, which
        // start 76 points down.
        let small = ReplayStyle.wordmarkCentre(screen: CGSize(width: 375, height: 667))
        XCTAssertLessThan(small + ReplayStyle.button / 2, 76)
        XCTAssertGreaterThan(small - ReplayStyle.button / 2, 20)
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

    /// The caption where every page puts it.
    @MainActor
    private func caption(
        place: String?, date: String, screen: CGSize,
        textSize: DynamicTypeSize = .large
    ) async throws -> PageSnapshot {
        try await PageSnapshot.of(
            ZStack {
                Color.black
                VStack {
                    Spacer()
                    HStack(alignment: .bottom, spacing: 14) {
                        FeedPostCopy(place: place, date: date)
                        Color.clear.frame(width: ReplayStyle.button, height: 98)
                    }
                    .padding(.horizontal, ReplayStyle.margin)
                    .padding(.bottom, ReplayStyle.captionFloor)
                }
            }
            .dynamicTypeSize(textSize),
            size: screen
        )
    }
}
#endif
