import XCTest

/// The gesture matrix: after every gesture the feed must sit exactly on the
/// page these tests predict. Pages carry positional `feed-page-<index>`
/// accessibility identifiers; carousels say "Page i of n" as their
/// accessibility value.
final class FeedGestureUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        // At the top, not where the test before this one left the feed.
        // And as somebody who has learned everything, so nothing moves by itself.
        app.launchArguments = [
            "-replay.resumePostID", "", "-replay.hasTurnedAPage", "YES",
            "-replay.hasTurnedSideways", "YES", "-replay.hasHeld", "YES",
            "-replay.hasSeenAPlace", "YES",
        ]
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
    private func settledPageIndex(of kind: String = "feed-page-") -> Int? {
        let appFrame = app.frame
        let pages = app.otherElements.matching(
            NSPredicate(format: "identifier BEGINSWITH %@", kind)
        )
        for element in pages.allElementsBoundByIndex {
            let frame = element.frame
            guard frame.height > appFrame.height * 0.8,
                  abs(frame.midY - appFrame.midY) < appFrame.height * 0.25,
                  abs(frame.midX - appFrame.midX) < appFrame.width * 0.25
            else { continue }
            return Int(element.identifier.dropFirst(kind.count))
        }
        return nil
    }

    private func assertSettledPage(
        _ expected: Int,
        _ message: String = "",
        of kind: String = "feed-page-",
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        var current: Int?
        let deadline = Date().addingTimeInterval(4)
        repeat {
            current = settledPageIndex(of: kind)
            if current == expected { return }
            usleep(200_000)
        } while Date() < deadline
        let pages = app.otherElements.matching(
            NSPredicate(format: "identifier BEGINSWITH %@", kind)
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
        let carousels = app.descendants(matching: .any)
            .matching(identifier: "post-carousel")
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
        // "Page 3 of 7"
        let scanner = Scanner(string: value)
        _ = scanner.scanString("Page")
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
            "expected carousel page \(expected), on \(String(describing: current))",
            file: file,
            line: line
        )
    }

    /// Pages to the first post with more than one page.
    private func goToACarousel() throws -> Int {
        var pageIndex = 0
        while visibleCarousel() == nil, pageIndex < 8 {
            app.swipeUp()
            pageIndex += 1
            assertSettledPage(pageIndex)
        }
        guard visibleCarousel() != nil else {
            throw XCTSkip("no post with several pages within the first 9 posts")
        }
        return pageIndex
    }

    private var middle: XCUICoordinate {
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45))
    }

    /// Given or not: what is loved in one test is still loved in the next.
    private var heart: XCUIElement {
        app.buttons.matching(
            NSPredicate(format: "label IN {'Love', 'Remove from Loved'}")
        ).firstMatch
    }

    private func choose(_ item: String) {
        app.bringTheTop()
        app.buttons["Menu"].tap()
        let button = app.buttons[item]
        XCTAssertTrue(button.waitForExistence(timeout: 3), "no \(item) in the menu")
        button.tap()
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

    /// Carousel and feed gestures interleaved: horizontal swipes must never page
    /// the feed, and a vertical swipe right after a carousel fling, while it is
    /// still decelerating, must page.
    func testCarouselAndFeedArbitration() throws {
        let pageIndex = try goToACarousel()

        waitForCarouselPosition(1)
        app.swipeLeft()
        waitForCarouselPosition(2)
        assertSettledPage(pageIndex, "horizontal carousel swipe must not page the feed")

        // Vertical swipe launched while the carousel may still be settling.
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

    /// Press and hold is a second recogniser on the paging view and can leave the
    /// feed stuck. The swipes come straight after it, in both directions, and
    /// more than once.
    func testSwipesWorkRightAfterAHold() throws {
        let page = try goToACarousel()
        waitForCarouselPosition(1)

        middle.press(forDuration: 0.9)
        app.swipeLeft()
        waitForCarouselPosition(2)
        assertSettledPage(page, "a sideways swipe after a hold stays on the post")

        middle.press(forDuration: 0.9)
        app.swipeUp()
        assertSettledPage(page + 1, "a swipe right after a hold must page")

        middle.press(forDuration: 0.9)
        app.swipeDown()
        assertSettledPage(page, "and back")

        app.swipeUp(velocity: .fast)
        assertSettledPage(page + 1, "feed wedged after a hold")
        XCTAssertTrue(heart.isHittable, "the capsule came back")
        XCTAssertFalse(app.buttons["Menu"].isHittable, "and the top did not")
    }

    /// A finger that rests and then drags is looking, not swiping: nothing may
    /// move under it.
    func testDraggingDuringAHoldMovesNothing() throws {
        let page = try goToACarousel()
        waitForCarouselPosition(1)
        middle.press(
            forDuration: 0.9,
            thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1))
        )
        assertSettledPage(page)
        middle.press(
            forDuration: 0.9,
            thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.45))
        )
        waitForCarouselPosition(1)
        app.swipeUp()
        assertSettledPage(page + 1)
    }

    func testSwipesWorkRightAfterAPinch() throws {
        let page = try goToACarousel()
        waitForCarouselPosition(1)

        app.pinch(withScale: 2.5, velocity: 3)
        assertSettledPage(page, "a pinch pages nothing")
        app.swipeLeft()
        waitForCarouselPosition(2)
        assertSettledPage(page)

        app.pinch(withScale: 2.5, velocity: 3)
        app.swipeUp()
        assertSettledPage(page + 1, "a swipe right after a pinch must page")

        // Never inwards: that pinch is made from the corners of the screen,
        // and the system keeps the finger that lands beside the island.
        app.pinch(withScale: 3, velocity: 5)
        app.swipeDown()
        assertSettledPage(page, "and back")
        XCTAssertTrue(heart.isHittable, "the capsule came back")
        XCTAssertTrue(app.buttons["Menu"].isHittable, "and so did the top, on the way up")
    }

    func testTheNameGoesBackToTheTopFromNearAndFar() {
        for steps in [1, 5] {
            for step in 1...steps {
                app.swipeUp(velocity: .fast)
                assertSettledPage(step)
            }
            app.bringTheTop()
            app.buttons["Manstu, back to the top"].tap()
            assertSettledPage(0, "from \(steps) away")
        }
        app.swipeUp()
        assertSettledPage(1, "and the feed still pages")
    }

    /// The name is back half way through a swipe down, and a quick thumb is on it
    /// before the page has landed. Then it goes to the top all the same.
    func testTheNamePressedBeforeThePageHasLanded() {
        let name = app.buttons["Manstu, back to the top"].frame
        let (width, height) = (app.frame.width, app.frame.height)
        for step in 1...3 {
            app.swipeUp(velocity: .fast)
            assertSettledPage(step)
        }
        var hands = Fingers()
        hands.drag(from: (width / 2, height * 0.3), to: (width / 2, height * 0.75), for: 0.12)
        hands.tap(name.minX + 30, name.midY, after: 0.1)
        hands.play()
        assertSettledPage(0, "pressed while the page was still on its way")
        app.swipeUp()
        assertSettledPage(1, "and the feed still pages")
    }

    /// The loved posts are the same pager, and their name does the same.
    func testLovedPressedBeforeThePageHasLanded() {
        for page in 0..<3 {
            assertSettledPage(page)
            let love = app.buttons["Love"].firstMatch
            if love.exists, love.isHittable { middle.doubleTap() }
            XCTAssertTrue(app.buttons["Remove from Loved"].firstMatch.waitForExistence(timeout: 3))
            app.swipeUp()
        }
        assertSettledPage(3)
        choose("Loved")
        app.openALovedPost()
        let kind = "loved-page-"
        assertSettledPage(0, of: kind)
        let name = app.loved.buttons["Loved, back to the top"].firstMatch.frame
        let (width, height) = (app.frame.width, app.frame.height)
        for step in 1...2 {
            app.swipeUp(velocity: .fast)
            assertSettledPage(step, of: kind)
        }
        var hands = Fingers()
        hands.drag(from: (width / 2, height * 0.3), to: (width / 2, height * 0.75), for: 0.12)
        hands.tap(name.minX + 30, name.midY, after: 0.1)
        hands.play()
        assertSettledPage(0, "pressed while the page was still on its way", of: kind)
    }

    /// There on the first post, gone with the first swipe on, back with a tap or
    /// a swipe the other way.
    func testTheTopComesAndGoes() {
        let menu = app.buttons["Menu"]
        XCTAssertTrue(menu.isHittable)
        app.swipeUp()
        assertSettledPage(1)
        XCTAssertFalse(menu.exists && menu.isHittable, "nothing at the top while reading")
        XCTAssertTrue(heart.isHittable, "the capsule stays")
        app.bringTheTop()
        assertSettledPage(1, "a tap turns nothing")
        app.swipeUp()
        assertSettledPage(2)
        XCTAssertFalse(menu.exists && menu.isHittable)
        app.swipeDown()
        assertSettledPage(1)
        XCTAssertTrue(menu.isHittable, "on the way back up")
        // Longer than it stays after a tap on a clip: an open menu keeps the
        // button it grew out of.
        menu.tap()
        sleep(4)
        XCTAssertTrue(app.buttons["Settings"].isHittable)
    }

    /// The capsule stands still inside the pager: a swipe that begins on it turns
    /// the page and presses nothing.
    func testASwipeThatBeginsOnTheCapsuleTurnsThePage() {
        let share = app.buttons["Share"].firstMatch
        for (page, button) in [heart, share].enumerated() {
            XCTAssertTrue(button.isHittable)
            let place = button.frame, given = heart.label
            let from = button.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            from.press(
                forDuration: 0.02, thenDragTo: from.withOffset(CGVector(dx: 0, dy: -400)),
                withVelocity: .fast, thenHoldForDuration: 0
            )
            assertSettledPage(page + 1)
            XCTAssertEqual(button.frame, place, "it did not travel")
            app.swipeDown()
            assertSettledPage(page)
            XCTAssertEqual(heart.label, given, "and pressed nothing")
            app.swipeUp()
            assertSettledPage(page + 1)
        }
    }

    /// It never stands on the next post. Only the first three hearts say it, so
    /// this comes before the tests that leave some behind.
    func testAHeartSaysWhereItGoesOnlyOnItsOwnPost() throws {
        app.launchArguments += ["-replay.hasLoved", "NO", "-replay.timesKeptWasSaid", "0"]
        app.launch()
        assertSettledPage(0)
        let message = app.staticTexts["Kept in Loved"].firstMatch
        if heart.label != "Love" { heart.tap() }
        heart.tap()
        guard message.waitForExistence(timeout: 2) else {
            throw XCTSkip("more than three posts are loved already")
        }
        heart.tap()
        XCTAssertTrue(message.waitForNonExistence(timeout: 1), "the heart was taken back")
        heart.tap()
        XCTAssertTrue(message.waitForExistence(timeout: 2))
        app.swipeUp()
        XCTAssertFalse(message.exists, "it stands on the next post")
        assertSettledPage(1)
        app.swipeDown()
        assertSettledPage(0)
        heart.tap()
    }

    func testHideAndUndo() {
        app.swipeUp()
        assertSettledPage(1)
        let story = app.otherElements["feed-page-1"]
            .descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH 'post-'")).firstMatch
        let hidden = story.label
        choose("Hide this post")
        let undo = app.buttons["Undo"]
        XCTAssertTrue(undo.waitForExistence(timeout: 2))
        // At once and by its place, which a slow Mac finds soonest: it is there
        // for five seconds.
        undo.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        assertSettledPage(1)
        XCTAssertEqual(story.label, hidden, "it came back to its place")
        XCTAssertFalse(undo.exists)

        choose("Hide this post")
        XCTAssertTrue(undo.waitForExistence(timeout: 2))
        XCTAssertNotEqual(story.label, hidden, "the story went at once")
        XCTAssertTrue(story.label.hasPrefix("Post 2,"), story.label)
        XCTAssertTrue(undo.waitForNonExistence(timeout: 12), "and the offer ends")
        XCTAssertNotEqual(story.label, hidden, "it stays away")
    }

    func testNeverShowAsksFirst() {
        app.buttons["Menu"].tap()
        let item = app.buttons.matching(
            NSPredicate(format: "label BEGINSWITH 'Never show th'")
        ).firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 3))
        item.tap()
        let alert = app.alerts.firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 3))
        XCTAssertTrue(alert.label.hasPrefix("Never show th"), alert.label)
        alert.buttons["Cancel"].tap()
        assertSettledPage(0, "asking changed nothing")
    }

    /// What is said under an open menu nobody reads.
    func testNoHintIsSaidUnderAnOpenMenu() {
        app.terminate()
        app.launchArguments += ["-replay.hasTurnedAPage", "NO"]
        app.launch()
        XCTAssertTrue(app.buttons["Menu"].waitForExistence(timeout: 90))
        app.buttons["Menu"].tap()
        XCTAssertTrue(app.buttons["Settings"].waitForExistence(timeout: 3))
        let hint = app.staticTexts["Swipe up"]
        XCTAssertFalse(hint.waitForExistence(timeout: 10))
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.9)).tap()
        XCTAssertTrue(hint.waitForExistence(timeout: 10), "it comes when the menu has gone")
    }

    /// The heart is still on its way to the button, and somebody taps the button too.
    func testATapOnTheHeartWhileOneIsFlyingTakesNothingAway() {
        if heart.label != "Love" { heart.tap() }
        XCTAssertEqual(heart.label, "Love")
        let button = heart.frame, page = app.frame
        var hand = Fingers()
        hand.tap(page.midX, page.height * 0.45)
        hand.tap(page.midX, page.height * 0.45, after: 0.08)
        hand.tap(button.midX, button.midY, after: 0.2)
        hand.play()
        XCTAssertTrue(app.buttons["Remove from Loved"].firstMatch.waitForExistence(timeout: 3))
        // Once it has landed the button takes it back.
        sleep(1)
        XCTAssertEqual(heart.label, "Remove from Loved")
        heart.tap()
        XCTAssertEqual(heart.label, "Love")
    }

    func testALovedStoryOpensInItsOwnFeed() {
        let story = app.otherElements["feed-page-0"]
        if app.buttons["Love"].firstMatch.isHittable { middle.doubleTap() }
        XCTAssertTrue(app.buttons["Remove from Loved"].firstMatch.waitForExistence(timeout: 3))
        middle.doubleTap()
        XCTAssertTrue(app.buttons["Remove from Loved"].firstMatch.exists, "never un-hearts")
        choose("Loved")
        app.openALovedPost()
        XCTAssertTrue(app.otherElements["loved-page-0"].exists)
        app.closeLoved()
        assertSettledPage(0)
        XCTAssertTrue(story.exists)
        app.swipeUp()
        assertSettledPage(1, "the feed still pages after Loved")
    }

    /// Four hearts make a wall. A tile grows into its post, and closing the
    /// post leads back to the wall, not to the feed.
    func testFourLovedPostsAreAWall() {
        for page in 0..<4 {
            assertSettledPage(page)
            let love = app.buttons["Love"].firstMatch
            if love.exists, love.isHittable { middle.doubleTap() }
            XCTAssertTrue(app.buttons["Remove from Loved"].firstMatch.waitForExistence(timeout: 3))
            app.swipeUp()
        }
        choose("Loved")
        let tiles = app.lovedTiles
        XCTAssertTrue(tiles.firstMatch.waitForExistence(timeout: 5))
        XCTAssertGreaterThanOrEqual(tiles.count, 4)
        XCTAssertFalse(app.loved.buttons["Share"].exists, "a wall has no post in front")
        tiles.element(boundBy: 1).tap()
        XCTAssertTrue(app.loved.buttons["Share"].waitForExistence(timeout: 5), "a tile is its post")
        app.loved.buttons["Close"].firstMatch.tap()
        XCTAssertTrue(tiles.firstMatch.waitForExistence(timeout: 5), "back at the wall")
        app.loved.buttons["Close"].firstMatch.tap()
        assertSettledPage(4, "the feed is where it was")
    }
}
