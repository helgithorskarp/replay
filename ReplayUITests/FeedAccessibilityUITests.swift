import XCTest

/// The feed as VoiceOver and a reader with large text meet it.
final class FeedAccessibilityUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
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

    /// The loved posts cover the feed and are a screen of their own: everything
    /// on it can be reached, and nothing underneath.
    func testEverythingInLovedCanBeReached() {
        app.buttons["Like"].firstMatch.tap()
        app.buttons["Menu"].tap()
        app.buttons["Loved"].tap()
        XCTAssertTrue(app.buttons["Close"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.otherElements["loved-page-0"].exists)
        XCTAssertTrue(app.buttons["Liked"].exists)
        XCTAssertTrue(app.buttons["Share"].exists)
        XCTAssertFalse(app.buttons["Menu"].exists)
        app.buttons["Liked"].firstMatch.tap()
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
