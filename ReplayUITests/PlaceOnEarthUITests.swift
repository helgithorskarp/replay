import XCTest

/// A tap on the words of a post closes its photograph into its light on the
/// earth, and whatever is done next the feed is where it was.
final class PlaceOnEarthUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() { continueAfterFailure = false }

    private func launch(_ arguments: [String] = []) {
        app = XCUIApplication()
        app.launchArguments = [
            "-replay.resumePostID", "", "-replay.hasTurnedAPage", "YES",
            "-replay.hasTurnedSideways", "YES", "-replay.hasHeld", "YES",
        ] + arguments
        app.launch()
        XCTAssertTrue(app.otherElements["feed-page-0"].waitForExistence(timeout: 90), "no feed")
        XCTAssertTrue(share.waitForExistence(timeout: 10))
    }

    // MARK: Helpers

    private var share: XCUIElement { app.buttons["Share"].firstMatch }
    private var back: XCUIElement { app.buttons["Back to the photo"].firstMatch }
    /// The words stand on the line of the buttons, from the left margin.
    private var words: XCUICoordinate {
        app.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: 48, dy: share.frame.midY))
    }
    private var photo: XCUIElement? {
        app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier IN {'post-carousel', 'post-photo'}")
        ).allElementsBoundByIndex.first { abs($0.frame.midY - app.frame.midY) < 100 }
    }
    /// What a listener is told about the page in front, which names it.
    private var page: String { photo.map { "\($0.label), \($0.value as? String ?? "")" } ?? "none" }

    private func isAway(_ place: XCUICoordinate) -> Bool {
        place.tap()
        return back.waitForExistence(timeout: 2)
    }

    /// Turns pages to the first post that leads to the earth, and stays away.
    private func goAway(where isRight: (String) -> Bool = { _ in true }) throws -> String {
        for _ in 0..<12 {
            let before = page
            if isRight(before), isAway(words) { return before }
            app.swipeUp()
            sleep(1)
        }
        throw XCTSkip("no such post with a known place among the first")
    }

    /// As a hand does it: `doubleTap` is over before anything has moved.
    private func pressTwice(at point: CGPoint) {
        var hand = Fingers()
        hand.tap(point.x, point.y)
        hand.tap(point.x, point.y, after: 0.15)
        hand.play()
    }

    private func assertBack(at before: String, _ line: UInt = #line) {
        XCTAssertTrue(share.waitForExistence(timeout: 4), "no photograph", line: line)
        XCTAssertTrue(back.waitForNonExistence(timeout: 2), line: line)
        XCTAssertEqual(page, before, "another page", line: line)
    }

    // MARK: Tests

    /// Where the capsule stood, and the top stands as long as the earth does.
    func testTheWayBackIsAButton() throws {
        launch()
        app.swipeUp()
        sleep(1)
        let before = try goAway()
        XCTAssertTrue(app.buttons["Menu"].firstMatch.isHittable, "no photograph, so the top")
        XCTAssertEqual(back.frame.width, 44, accuracy: 0.5)
        XCTAssertEqual(back.frame.height, 44, accuracy: 0.5)
        XCTAssertEqual(back.frame.maxX, app.frame.width - 18, accuracy: 0.5)
        let line = back.frame.midY
        back.tap()
        assertBack(at: before)
        XCTAssertEqual(share.frame.midY, line, accuracy: 0.5, "on the line of the words")
        XCTAssertTrue(app.buttons["Menu"].firstMatch.waitForNonExistence(timeout: 2))
    }

    /// The photograph is back at once, and share stands where the button was: the
    /// second press of an impatient finger is for neither.
    func testTheSecondPressOfTheButtonDoesNothing() throws {
        launch()
        app.swipeUp()
        sleep(1)
        let before = try goAway()
        pressTwice(at: CGPoint(x: back.frame.midX, y: back.frame.midY))
        assertBack(at: before)
        sleep(2)
        XCTAssertTrue(share.isHittable, "nothing is being shared")
        let menu = app.buttons["Menu"].firstMatch
        XCTAssertFalse(menu.exists)
        XCTAssertTrue(isAway(words))
        pressTwice(at: CGPoint(x: app.frame.midX, y: app.frame.height * 0.4))
        assertBack(at: before)
        XCTAssertTrue(menu.waitForNonExistence(timeout: 2), "the top leaves with the earth")
    }

    /// Said once, after everything else, on the line of the date, and the words
    /// still lead there.
    func testTheHintLeadsThereToo() throws {
        launch(["-replay.hasBroughtTheTop", "YES", "-replay.hasSeenAPlace", "NO"])
        let hint = app.staticTexts["Tap to see where"].firstMatch
        for _ in 0..<5 { app.swipeUp(); usleep(600_000) }
        var isSaid = false
        for _ in 0..<8 where !isSaid {
            isSaid = hint.waitForExistence(timeout: 6)
            if !isSaid { app.swipeUp() }
        }
        guard isSaid else { throw XCTSkip("no post with a known place after the fifth") }
        XCTAssertGreaterThan(hint.frame.minY, share.frame.midY, "under the name")
        let before = page
        words.tap()
        XCTAssertTrue(back.waitForExistence(timeout: 2), "the words lead nowhere")
        XCTAssertFalse(hint.exists)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4)).tap()
        assertBack(at: before)
    }

    func testATapAndEverySwipeOpenItAgain() throws {
        launch()
        let before = try goAway()
        XCTAssertFalse(share.exists, "there is nothing to share")
        // A listener hears the place and what they have from there as one.
        let spoken = NSPredicate(format: "label MATCHES %@", ".+, [0-9,.]+ (photo|video).*")
        XCTAssertTrue(app.staticTexts.matching(spoken).firstMatch.waitForExistence(timeout: 2))
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4)).tap()
        assertBack(at: before)
        for isUp in [true, false] {
            XCTAssertTrue(isAway(words))
            if isUp { app.swipeUp() } else { app.swipeDown() }
            assertBack(at: before)
        }
        XCTAssertTrue(isAway(words))
        let edge = app.coordinate(withNormalizedOffset: CGVector(dx: 0.01, dy: 0.5))
        edge.press(
            forDuration: 0.02,
            thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.5))
        )
        assertBack(at: before)
    }

    func testAnEarthThatWasTurnedComesBackToo() throws {
        launch()
        let before = try goAway()
        let middle = app.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.4))
        for _ in 0..<2 {
            middle.press(
                forDuration: 0.05,
                thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.45)),
                withVelocity: .slow, thenHoldForDuration: 0.2
            )
        }
        XCTAssertTrue(back.exists, "turning it does not open the photograph")
        middle.tap()
        assertBack(at: before)
    }

    func testTheSecondPageOfAPostIsStillThere() throws {
        launch()
        let several = { (page: String) in page.contains("Page 1 of") }
        let first = try goAway(where: several)
        back.tap()
        assertBack(at: first)
        app.swipeLeft()
        sleep(1)
        let second = page
        XCTAssertTrue(second.contains("Page 2 of"), second)
        XCTAssertTrue(isAway(words))
        back.tap()
        assertBack(at: second)
    }

    func testAClipGoesOn() throws {
        launch()
        let before = try goAway { $0.contains("video") }
        back.tap()
        assertBack(at: before)
    }

    func testTheSecondTapTurnsItRound() throws {
        launch()
        let before = try goAway()
        back.tap()
        assertBack(at: before)
        for _ in 0..<4 {
            words.doubleTap()
            assertBack(at: before)
        }
    }

    func testASwipeThatBeginsOnTheWordsTurnsThePage() throws {
        launch()
        let before = try goAway { $0.contains("Page 1 of") }
        back.tap()
        assertBack(at: before)
        words.press(forDuration: 0.02, thenDragTo: words.withOffset(CGVector(dx: -300, dy: 0)))
        sleep(1)
        XCTAssertTrue(page.contains("Page 2 of"), page)
        words.press(forDuration: 0.02, thenDragTo: words.withOffset(CGVector(dx: 0, dy: -500)))
        sleep(1)
        XCTAssertNotEqual(page.prefix(12), before.prefix(12), "the next post")
        XCTAssertFalse(back.exists)
    }

    func testTheAppIsLeftInTheMiddle() throws {
        launch()
        let before = try goAway()
        back.tap()
        assertBack(at: before)
        words.tap()
        XCUIDevice.shared.press(.home)
        sleep(2)
        app.activate()
        XCTAssertTrue(back.waitForExistence(timeout: 5) || share.exists)
        if back.exists { back.tap() }
        assertBack(at: before)
    }

    func testTenTimesInARow() throws {
        launch()
        let before = try goAway()
        back.tap()
        for _ in 0..<10 {
            assertBack(at: before)
            XCTAssertTrue(isAway(words))
            back.tap()
        }
        assertBack(at: before)
    }

    func testInLoved() throws {
        launch()
        let before = try goAway()
        back.tap()
        assertBack(at: before)
        if app.buttons["Love"].firstMatch.exists { app.buttons["Love"].firstMatch.tap() }
        app.bringTheTop()
        app.buttons["Menu"].firstMatch.tap()
        app.buttons["Loved"].firstMatch.tap()
        app.openALovedPost()
        // Whatever else has been loved may be from nowhere.
        let loved = try goAway()
        app.swipeDown()
        XCTAssertTrue(app.loved.buttons["Share"].waitForExistence(timeout: 4))
        XCTAssertEqual(page, loved)
        app.closeLoved()
        assertBack(at: before)
    }

    func testThePostIsHiddenMeanwhile() throws {
        launch()
        let before = try goAway()
        back.tap()
        assertBack(at: before)
        app.bringTheTop()
        XCTAssertTrue(isAway(words))
        app.buttons["Menu"].firstMatch.tap()
        app.buttons["Hide this post"].firstMatch.tap()
        XCTAssertTrue(share.waitForExistence(timeout: 4), "the feed is simply there")
        XCTAssertFalse(back.exists)
        XCTAssertNotEqual(page, before)
        app.buttons["Undo"].firstMatch
            .coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        assertBack(at: before)
    }

    func testAtTheLargestText() throws {
        launch([
            "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL",
        ])
        let before = try goAway()
        back.tap()
        assertBack(at: before)
    }

    /// The room of a long date reaches under the heart at these sizes. Where a tap just
    /// beside the capsule leads to the earth, it does.
    func testAtLargeTextTheHeartIsOnlyAHeart() throws {
        launch(["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"])
        var tried = 0
        for _ in 0..<14 where tried < 4 {
            let before = page
            let heart = app.buttons.matching(
                NSPredicate(format: "label IN {'Love', 'Remove from Loved'}")
            ).firstMatch
            let beside = app.coordinate(withNormalizedOffset: .zero)
                .withOffset(CGVector(dx: heart.frame.minX - 13, dy: heart.frame.midY))
            if isAway(beside) {
                tried += 1
                back.tap()
                assertBack(at: before)
                for _ in 0..<2 {
                    let was = heart.label
                    heart.tap()
                    XCTAssertFalse(back.waitForExistence(timeout: 1.5), "the earth came")
                    XCTAssertNotEqual(heart.label, was)
                }
            }
            app.swipeUp()
            sleep(1)
        }
        if tried == 0 { throw XCTSkip("no words that reach so far among the first") }
    }
}
