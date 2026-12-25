#if DEBUG
import ReplayCore
import SwiftUI
import XCTest
@testable import Replay

/// The mount, the scrims and the caption, read back off the screen.
final class PageGroundTests: XCTestCase {
    /// The largest phone and the smallest one.
    private static let screens = [
        CGSize(width: 440, height: 956), CGSize(width: 375, height: 667),
    ]

    @MainActor
    func testTheMountIsOneFlatColourUnderTheScrims() async throws {
        let mount = PlateColor.derived(from: [[0.20, 0.16, 0.12]])
        for screen in Self.screens {
            for size in [DynamicTypeSize.large, .accessibility5] {
                let page = try await PageSnapshot.of(
                    ZStack {
                        MountView(color: mount)
                        FeedScrims()
                    }
                    .dynamicTypeSize(size),
                    size: screen
                )
                for y in stride(from: CGFloat(1), to: screen.height, by: 3) {
                    let seen = page.colour(x: screen.width / 2, y: y)
                    XCTAssertEqual(seen.red, mount.red, accuracy: 0.012, "\(y)")
                    XCTAssertEqual(seen.green, mount.green, accuracy: 0.012, "\(y)")
                    XCTAssertEqual(seen.blue, mount.blue, accuracy: 0.012, "\(y)")
                }
            }
        }
    }

    /// The scrims alone have to carry the words: over a pure white photograph,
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
                        FeedScrims()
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

    /// On a small phone at the largest text the two scrims are together taller
    /// than the screen, and must not make the page taller with them.
    @MainActor
    func testTheScrimsNeverStretchThePage() async throws {
        let screen = CGSize(width: 375, height: 667)
        let page = try await PageSnapshot.of(
            ZStack(alignment: .bottom) {
                Color.black
                FeedScrims(captionLift: 260)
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
