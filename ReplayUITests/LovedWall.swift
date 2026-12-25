import XCTest

/// Loved, as the runner sees it. A modal container is an alert to it. The feed
/// behind is still there, and VoiceOver does not go to it.
extension XCUIApplication {
    var loved: XCUIElement { alerts.firstMatch }

    /// The tiles of the wall. Each says how much is in its post.
    var lovedTiles: XCUIElementQuery {
        loved.buttons.matching(
            NSPredicate(format: "label MATCHES %@", ".*[0-9] (photo|video)s?")
        )
    }

    /// Goes to a loved post. More than three of them are a wall, and what is
    /// loved in one test is still loved in the next.
    func openALovedPost() {
        XCTAssertTrue(loved.buttons["Close"].waitForExistence(timeout: 5))
        if !loved.buttons["Share"].waitForExistence(timeout: 1) { lovedTiles.firstMatch.tap() }
        XCTAssertTrue(loved.buttons["Share"].waitForExistence(timeout: 5), "no loved post")
    }

    /// Leaves the post, and the wall when there is one.
    func closeLoved() {
        loved.buttons["Close"].firstMatch.tap()
        if lovedTiles.firstMatch.waitForExistence(timeout: 2) {
            loved.buttons["Close"].firstMatch.tap()
        }
    }
}
