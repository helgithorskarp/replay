import XCTest

/// One hundred and fifty posts, as fast as a thumb goes. Skipped unless a feed
/// that long is installed: `REPLAY_LONG_SCROLL=<posts>`.
final class LongScrollUITests: XCTestCase {
    func testAFastThumbThroughALongFeed() throws {
        guard let wanted = ProcessInfo.processInfo.environment["REPLAY_LONG_SCROLL"]
            .flatMap(Int.init)
        else { throw XCTSkip("no long feed asked for") }
        let app = XCUIApplication()
        app.launch()
        XCTAssertTrue(
            app.otherElements["feed-page-0"].waitForExistence(timeout: 120),
            "feed never became ready"
        )
        let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.72))
        let to = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.22))
        let started = Date()
        for _ in 0..<wanted {
            from.press(
                forDuration: 0, thenDragTo: to, withVelocity: 3_000, thenHoldForDuration: 0
            )
        }
        NSLog("LONGSCROLL %d swipes in %.1f s", wanted, Date().timeIntervalSince(started))
        XCTAssertEqual(app.state, .runningForeground)
        XCTAssertFalse(app.otherElements["feed-page-0"].isHittable, "the feed moved")
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.lifetime = .keepAlways
        add(shot)
    }
}
