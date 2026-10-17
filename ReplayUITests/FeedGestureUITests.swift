import XCTest

/// The PITFALLS #20 gesture matrix, automated: after every gesture the feed
/// must sit exactly on the page these tests predict. Pages carry positional
/// `feed-page-<index>` accessibility identifiers; carousels expose
/// "Photo i of n" through their accessibility value.
final class FeedGestureUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launch()
        let firstPage = app.otherElements["feed-page-0"]
        XCTAssertTrue(
            firstPage.waitForExistence(timeout: 90),
            "feed never became ready"
        )
        assertSettledPage(0)
    }

    // MARK: Helpers

    /// The page centred on screen. Prefetched neighbours sit a full page
    /// height away. Centre-based on purpose: accessibility frames union
    /// decorative children and ignore clipping, so a page's reported frame
    /// can outgrow the screen (the 1.12× ambient blur) — but its centre
    /// stays put.
    private func settledPageIndex() -> Int? {
        let appFrame = app.frame
        let pages = app.otherElements.matching(
            NSPredicate(format: "identifier BEGINSWITH 'feed-page-'")
        )
        for element in pages.allElementsBoundByIndex {
            let frame = element.frame
            guard frame.height > appFrame.height * 0.8,
                  abs(frame.midY - appFrame.midY) < appFrame.height * 0.25,
                  abs(frame.midX - appFrame.midX) < appFrame.width * 0.25
            else { continue }
            return Int(element.identifier.dropFirst("feed-page-".count))
        }
        return nil
    }

    private func assertSettledPage(
        _ expected: Int,
        _ message: String = "",
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        var current: Int?
        let deadline = Date().addingTimeInterval(4)
        repeat {
            current = settledPageIndex()
            if current == expected { return }
            usleep(200_000)
        } while Date() < deadline
        let pages = app.otherElements.matching(
            NSPredicate(format: "identifier BEGINSWITH 'feed-page-'")
        )
        for element in pages.allElementsBoundByIndex {
            NSLog(
                "PAGEDUMP %@ frame=%@",
                element.identifier,
                NSCoder.string(for: element.frame)
            )
        }
        NSLog("PAGEDUMP app frame=%@", NSCoder.string(for: app.frame))
        XCTFail(
            "expected page \(expected), settled on \(String(describing: current)). \(message)",
            file: file,
            line: line
        )
    }

    /// The carousel belonging to the currently settled page, if that post has
    /// one.
    private func visibleCarousel() -> XCUIElement? {
        let appFrame = app.frame
        let carousels = app.otherElements.matching(
            NSPredicate(format: "label CONTAINS 'carousel'")
        )
        for element in carousels.allElementsBoundByIndex {
            let frame = element.frame
            if frame.height > appFrame.height * 0.5,
               abs(frame.midY - appFrame.midY) < appFrame.height * 0.25 {
                return element
            }
        }
        return nil
    }

    private func carouselPosition(_ carousel: XCUIElement) -> Int? {
        guard let value = carousel.value as? String else { return nil }
        // "Photo 3 of 7. <description>"
        let scanner = Scanner(string: value)
        _ = scanner.scanString("Photo")
        return scanner.scanInt()
    }

    private func waitForCarouselPosition(
        _ expected: Int,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        var current: Int?
        let deadline = Date().addingTimeInterval(4)
        repeat {
            current = visibleCarousel().flatMap(carouselPosition)
            if current == expected { return }
            usleep(200_000)
        } while Date() < deadline
        XCTFail(
            "expected carousel photo \(expected), on \(String(describing: current))",
            file: file,
            line: line
        )
    }

    // MARK: Tests

    /// Uniform paging: every swipe — gentle or violent — moves exactly one
    /// post, in both directions. `.fast` is the hardest fling the event
    /// synthesizer renders with enough touch samples for pan recognition;
    /// raw velocities ≥4000 produce sequences UIKit never recognizes as a
    /// scroll at all (verified empirically), so they test nothing.
    func testVerticalPagingMovesExactlyOnePost() {
        app.swipeUp()
        assertSettledPage(1, "gentle swipe should advance one post")

        app.swipeUp(velocity: .fast)
        assertSettledPage(2, "hard fling must still advance exactly one post")

        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.72))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.12))
        start.press(
            forDuration: 0.02,
            thenDragTo: end,
            withVelocity: XCUIGestureVelocity(3_000),
            thenHoldForDuration: 0
        )
        assertSettledPage(3, "long violent drag-fling must advance exactly one post")

        app.swipeDown()
        assertSettledPage(2, "backward paging")

        app.swipeDown(velocity: .fast)
        assertSettledPage(1, "hard backward fling must move exactly one post")

        app.swipeDown()
        assertSettledPage(0)
        app.swipeDown()
        assertSettledPage(0, "top of feed rubber-bands back to the first post")
    }

    /// The carousel/feed interleavings that broke the SwiftUI lock design:
    /// horizontal swipes must never page the feed, and a vertical swipe
    /// immediately after a carousel fling (mid-deceleration) must page.
    func testCarouselAndFeedArbitration() throws {
        var pageIndex = 0
        while visibleCarousel() == nil, pageIndex < 8 {
            app.swipeUp()
            pageIndex += 1
            assertSettledPage(pageIndex)
        }
        guard let carousel = visibleCarousel() else {
            throw XCTSkip("no multi-photo post within the first 9 posts")
        }

        waitForCarouselPosition(1)
        app.swipeLeft()
        waitForCarouselPosition(2)
        assertSettledPage(pageIndex, "horizontal carousel swipe must not page the feed")

        // Vertical swipe launched while the carousel may still be settling —
        // the old lock pinned this back to the same post.
        app.swipeLeft()
        app.swipeUp()
        assertSettledPage(pageIndex + 1, "vertical swipe right after a carousel fling must page")

        app.swipeDown()
        assertSettledPage(pageIndex, "return to the carousel post")

        // Mostly-horizontal diagonal drag: stays on the post.
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.75, dy: 0.5))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.42))
        start.press(forDuration: 0.05, thenDragTo: end)
        sleep(1)
        assertSettledPage(pageIndex, "diagonal carousel drag must not page the feed")

        // And after all of that the feed must still page — the wedge check.
        app.swipeUp()
        assertSettledPage(pageIndex + 1, "feed wedged after carousel interleaving")
        app.swipeDown()
        assertSettledPage(pageIndex)
    }
}
