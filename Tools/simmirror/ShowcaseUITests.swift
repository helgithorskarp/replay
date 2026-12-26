import XCTest

/// The app's pictures for its own pages, taken on one walk from a first open to
/// the end. `showcase.py` puts this file into a mirror and runs it there.
final class ShowcaseUITests: XCTestCase {
    private let environment = ProcessInfo.processInfo.environment
    private let app = XCUIApplication()

    private func keep(_ name: String) throws {
        let folder = environment["SHOWCASE_OUT"] ?? NSTemporaryDirectory()
        try XCUIScreen.main.screenshot().pngRepresentation
            .write(to: URL(fileURLWithPath: folder).appendingPathComponent(name + ".png"))
    }

    private func pause(_ seconds: Double) { Thread.sleep(forTimeInterval: seconds) }

    private func point(_ x: Double, _ y: Double) -> XCUICoordinate {
        app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y))
    }

    private func next() {
        app.swipeUp(velocity: .fast)
        pause(2.5)
    }

    /// The name, the speaker and the menu leave when somebody starts to read.
    private func choose(_ row: String) {
        let menu = app.buttons["Menu"].firstMatch
        if !(menu.exists && menu.isHittable) { point(0.5, 0.45).tap(); pause(1) }
        menu.tap()
        let button = app.buttons[row].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 5), "no \(row) in the menu")
        button.tap()
        pause(2)
    }

    func testEveryPicture() throws {
        continueAfterFailure = true
        app.launchEnvironment["REPLAY_READ_MS"] = environment["SHOWCASE_READ_MS"] ?? "60"
        app.launchArguments = [
            // Somebody who has swiped before is not shown how.
            "-replay.hasTurnedAPage", "YES", "-replay.hasSeenAPlace", "YES",
            // Every launch begins at the first post.
            "-replay.resumePostID", "",
            "-AppleLanguages", "(en)", "-AppleLocale", "en_US",
        ]
        app.launch()
        let first = app.otherElements["feed-page-0"]
        for index in 0..<90 where !first.exists {
            try keep(String(format: "earth-%02d", index))
            pause(0.3)
        }
        XCTAssertTrue(first.waitForExistence(timeout: 120), "no feed")
        pause(5)

        let end = app.buttons["Back to the top"].firstMatch
        let more = app.staticTexts["More posts on the way"].firstMatch
        var posts = 0
        while posts < 24, !(end.exists && end.isHittable) {
            try keep(String(format: "post-%02d", posts))
            posts += 1
            next()
            // The next post takes the place of that page by itself.
            for _ in 0..<60 where more.exists { pause(2) }
        }
        try keep("end")

        app.terminate()
        app.launch()
        XCTAssertTrue(first.waitForExistence(timeout: 60), "no feed the second time")
        pause(4)
        choose("Settings")
        try keep("settings")
        app.buttons["Close"].firstMatch.tap()
        pause(1.5)

        for _ in 0..<min(posts, 15) { point(0.5, 0.45).doubleTap(); pause(1.5); next() }
        choose("Loved")
        try keep("loved")
    }
}
