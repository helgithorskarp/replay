import XCTest

/// The feed as VoiceOver and a reader with large text meet it.
final class FeedAccessibilityUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        // At the top, not where the test before this one left the feed.
        app.launchArguments = ["-replay.resumePostID", ""]
        app.launch()
        XCTAssertTrue(
            app.otherElements["feed-page-0"].waitForExistence(timeout: 90),
            "feed never became ready"
        )
    }

    /// Everything Apple's audit can judge over a photograph. Contrast is left
    /// out because it measures the photograph, and text size because the
    /// wordmark is a mark with a fixed size on purpose.
    private func audit() throws {
        // The song says its name for a few seconds, and while the glass opens
        // and closes around it the audit takes it for clipped.
        sleep(6)
        try app.performAccessibilityAudit(for: [
            .elementDetection, .hitRegion, .sufficientElementDescription,
            .textClipped, .trait,
        ])
    }

    func testTheFeedAndLovedPassTheAudit() throws {
        try audit()
        app.buttons["Menu"].tap()
        app.buttons["Loved"].tap()
        XCTAssertTrue(app.buttons["Close"].waitForExistence(timeout: 5))
        try audit()
    }

    /// The loved posts cover the feed and are one screen: whatever is on it
    /// stands inside the one thing VoiceOver is held to.
    func testEverythingInLovedCanBeReached() {
        if app.buttons["Love"].firstMatch.isHittable { app.buttons["Love"].firstMatch.tap() }
        app.buttons["Menu"].tap()
        app.buttons["Loved"].tap()
        app.openALovedPost()
        XCTAssertTrue(app.loved.otherElements["loved-page-0"].exists)
        XCTAssertTrue(app.loved.buttons["Share"].exists)
        app.loved.buttons["Remove from Loved"].firstMatch.tap()
    }

    func testAPostIsOneSentence() {
        let post = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH 'post-'")).firstMatch
        XCTAssertTrue(post.exists)
        XCTAssertNotNil(
            post.label.range(
                of: #"^Post 1, .+ \d{4}, \d+ (photo|video)s?( and \d+ videos?)?$"#,
                options: .regularExpression
            ),
            post.label
        )
    }
}
