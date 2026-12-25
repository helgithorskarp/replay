import XCTest

/// The first open, by touch: the welcome, the wait, the feed.
///
/// Needs an app that has no photo access and no feed yet, and skips without one:
/// a fresh install of the mirror (`Tools/simmirror`), which honours REPLAY_ACCESS.
final class FirstOpenUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchEnvironment["REPLAY_ACCESS"] = "ask"
    }

    private var firstPage: XCUIElement { app.otherElements["feed-page-0"] }

    private func keep(_ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    private func goOnFromTheWelcome() throws {
        app.launch()
        let button = app.buttons["Make my feed"].firstMatch
        try XCTSkipUnless(
            button.waitForExistence(timeout: 60), "the welcome is not on screen"
        )
        keep("1 welcome")
        button.tap()
    }

    func testFromTheWelcomeToTheFeed() throws {
        try goOnFromTheWelcome()
        sleep(4)
        keep("2 wait")
        XCTAssertTrue(firstPage.waitForExistence(timeout: 180))
        sleep(1)
        keep("3 feed")
    }

    /// Another app for a while, then back: the wait goes on where it was.
    func testLeavingInTheMiddleOfTheWait() throws {
        try goOnFromTheWelcome()
        sleep(5)
        XCUIDevice.shared.press(.home)
        sleep(6)
        app.activate()
        keep("4 back in the wait")
        XCTAssertTrue(firstPage.waitForExistence(timeout: 180))
        sleep(1)
        keep("5 feed after leaving")
    }
}
