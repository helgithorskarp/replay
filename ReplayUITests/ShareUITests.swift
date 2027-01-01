import XCTest

/// Sharing, by hand. These run over a folder library (`Tools/simmirror`), which
/// can pretend that every photograph takes some seconds to come from iCloud, or
/// that it never comes.
final class ShareUITests: XCTestCase {
    private var app: XCUIApplication!

    private func launch(_ environment: [String: String] = [:]) {
        continueAfterFailure = false
        app = XCUIApplication()
        // At the top, not where the test before this one left the feed.
        app.launchArguments = ["-replay.resumePostID", ""]
        app.launchEnvironment = environment
        app.launch()
        XCTAssertTrue(
            app.otherElements["feed-page-0"].waitForExistence(timeout: 90),
            "feed never became ready"
        )
        // The globe dissolves into the first photograph, and a finger that is
        // quicker than that finds nothing.
        sleep(2)
    }

    /// The control on the page in front, not on a neighbour waiting its turn.
    private func visible(_ label: String) -> XCUIElement? {
        app.buttons.matching(NSPredicate(format: "label == %@", label))
            .allElementsBoundByIndex.first { $0.isHittable }
    }

    private func waitForVisible(_ label: String, seconds: Double = 5) -> XCUIElement? {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if let found = visible(label) { return found }
            usleep(100_000)
        }
        return nil
    }

    private var menuAll: XCUIElement {
        app.buttons.matching(NSPredicate(format: "label MATCHES 'All [0-9]+ .+'"))
            .firstMatch
    }

    private var menuPost: XCUIElement {
        app.buttons.matching(NSPredicate(format: "label MATCHES 'This post, .+ with its words'")).firstMatch
    }

    private var sheet: XCUIElement {
        app.otherElements["ActivityListView"].firstMatch
    }

    private func snapshot(_ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    /// Swipes until Share offers everything in the post, or until it does not. The
    /// menu stays open.
    private func findPost(withSeveralPages several: Bool) throws {
        for _ in 0..<25 {
            let share = try XCTUnwrap(waitForVisible("Share"))
            share.tap()
            XCTAssertTrue(menuPost.waitForExistence(timeout: 3))
            if menuAll.exists == several { return }
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.2)).tap()
            sleep(1)
            app.swipeUp()
            sleep(1)
        }
        throw XCTSkip("no such post among the first twenty-five")
    }

    private func closeSheet() {
        guard sheet.exists else { return }
        // The photograph above it, which is how most people put a sheet away.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2)).tap()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 5))
    }

    func testOnePageIsSentAsAPostOrByItself() throws {
        launch()
        try findPost(withSeveralPages: false)
        snapshot("one-page-menu")
        menuPost.tap()
        XCTAssertTrue(sheet.waitForExistence(timeout: 10))
        snapshot("post-sheet")
        closeSheet()
        try XCTUnwrap(waitForVisible("Share")).tap()
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'This '")).firstMatch.tap()
        XCTAssertTrue(sheet.waitForExistence(timeout: 10))
        snapshot("one-page-sheet")
        closeSheet()
        XCTAssertNotNil(waitForVisible("Share"))
    }

    /// Whatever kind of post comes next, its share opens, closes, and leaves
    /// the feed free to turn.
    func testTheFeedGoesOnAfterEveryShare() throws {
        launch()
        for index in 0..<5 {
            snapshot("post-\(index)")
            try XCTUnwrap(waitForVisible("Share")).tap()
            XCTAssertTrue(menuPost.waitForExistence(timeout: 3))
            menuPost.tap()
            XCTAssertTrue(sheet.waitForExistence(timeout: 20), "post \(index)")
            sleep(2)
            snapshot("post-\(index)-sheet")
            closeSheet()
            app.swipeUp()
            sleep(1)
        }
    }

    func testSeveralPagesAskWhich() throws {
        launch()
        try findPost(withSeveralPages: true)
        let this = app.buttons.matching(
            NSPredicate(format: "label IN {'This photo', 'This video', 'This page'}")
        ).firstMatch
        XCTAssertTrue(this.exists)
        snapshot("menu")
        XCTAssertTrue(menuPost.label.contains("pictures"), menuPost.label)
        menuPost.tap()
        XCTAssertTrue(sheet.waitForExistence(timeout: 20))
        snapshot("pages-sheet")
        closeSheet()
        try XCTUnwrap(waitForVisible("Share")).tap()
        XCTAssertTrue(menuAll.waitForExistence(timeout: 3))
        menuAll.tap()
        XCTAssertTrue(sheet.waitForExistence(timeout: 20))
        snapshot("all-sheet")
        closeSheet()
    }

    func testTheRingCancels() throws {
        launch(["REPLAY_SHARE_SECONDS": "6"])
        try findPost(withSeveralPages: true)
        menuAll.tap()
        let ring = try XCTUnwrap(waitForVisible("Cancel sharing"))
        sleep(2)
        snapshot("ring")
        ring.tap()
        XCTAssertNotNil(waitForVisible("Share", seconds: 2))
        XCTAssertFalse(sheet.waitForExistence(timeout: 8))
    }

    func testTurningThePageCancels() throws {
        launch(["REPLAY_SHARE_SECONDS": "4"])
        try findPost(withSeveralPages: true)
        menuAll.tap()
        XCTAssertNotNil(waitForVisible("Cancel sharing"))
        app.swipeUp()
        XCTAssertFalse(sheet.waitForExistence(timeout: 7), "a sheet over another post")
        app.swipeDown()
        XCTAssertNotNil(waitForVisible("Share"), "and nothing is still running")
    }

    func testTurningTheCarouselCancels() throws {
        launch(["REPLAY_SHARE_SECONDS": "4"])
        try findPost(withSeveralPages: true)
        menuAll.tap()
        XCTAssertNotNil(waitForVisible("Cancel sharing"))
        app.swipeLeft()
        XCTAssertNotNil(waitForVisible("Share", seconds: 3))
        XCTAssertFalse(sheet.waitForExistence(timeout: 6))
    }

    func testOfflineSaysSoAndSendsNothing() throws {
        launch(["REPLAY_SHARE_OFFLINE": "1"])
        try XCTUnwrap(waitForVisible("Share")).tap()
        XCTAssertTrue(menuPost.waitForExistence(timeout: 3))
        menuPost.tap()
        let alert = app.alerts["Some of this is still in iCloud"]
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        XCTAssertTrue(
            alert.staticTexts["Connect to the internet and try again."].exists
        )
        snapshot("offline")
        // Either button closes the message. It is back because it was tried
        // again, and there is still no connection.
        alert.buttons["Try again"].tap()
        sleep(2)
        XCTAssertTrue(alert.exists)
        alert.buttons["Cancel"].tap()
        XCTAssertFalse(sheet.exists)
    }

    /// The message comes at once, while the menu is still closing.
    func testAFailureRightAfterTheMenuIsStillSaid() throws {
        launch(["REPLAY_SHARE_OFFLINE": "1"])
        try XCTUnwrap(waitForVisible("Share")).tap()
        XCTAssertTrue(menuPost.waitForExistence(timeout: 3))
        menuPost.tap()
        let alert = app.alerts["Some of this is still in iCloud"]
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        alert.buttons["Cancel"].tap()
        XCTAssertNotNil(waitForVisible("Share"), "and it can be tried again")
    }

    /// The files are ready while the reader has another menu open. It waits
    /// for them.
    func testAnOpenMenuDoesNotSwallowTheSheet() throws {
        launch(["REPLAY_SHARE_SECONDS": "4"])
        try findPost(withSeveralPages: true)
        menuAll.tap()
        XCTAssertNotNil(waitForVisible("Cancel sharing"))
        app.bringTheTop()
        app.buttons["Menu"].tap()
        XCTAssertTrue(app.buttons["Hide this post"].waitForExistence(timeout: 2))
        sleep(12)
        snapshot("menu-over-share")
        XCTAssertTrue(app.buttons["Hide this post"].exists, "the menu kept its place")
        XCTAssertFalse(sheet.exists)
        // Below the menu, which is half as tall as the smallest phone.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.7)).tap()
        XCTAssertTrue(sheet.waitForExistence(timeout: 5))
        snapshot("sheet-after-menu")
    }

    /// The same button in the other feed.
    func testSharingFromLoved() throws {
        launch()
        if let heart = waitForVisible("Love", seconds: 2) { heart.tap() }
        try XCTUnwrap(waitForVisible("Menu")).tap()
        app.buttons["Loved"].firstMatch.tap()
        app.openALovedPost()
        try XCTUnwrap(waitForVisible("Share")).tap()
        XCTAssertTrue(menuPost.waitForExistence(timeout: 3))
        menuPost.tap()
        XCTAssertTrue(sheet.waitForExistence(timeout: 20))
        snapshot("loved-sheet")
        closeSheet()
        XCTAssertNotNil(waitForVisible("Close"), "still among the loved ones")
    }
}
