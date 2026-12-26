import XCTest

/// Settings and everything reached from it, driven the way a reader does.
/// Needs a finished feed on the simulator, like the gesture tests.
final class SettingsUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
    }

    private func openSettings(largestText: Bool = false, hiding stories: Int = 0) {
        if largestText {
            app.launchArguments += [
                "-UIPreferredContentSizeCategoryName",
                "UICTContentSizeCategoryAccessibilityXXXL",
            ]
        }
        app.launch()
        let menu = app.buttons["Menu"]
        XCTAssertTrue(menu.waitForExistence(timeout: 240), "feed never became ready")
        for _ in 0..<stories {
            menu.tap()
            app.buttons["Hide this post"].tap()
            XCTAssertTrue(app.buttons["Undo"].waitForExistence(timeout: 5))
            sleep(1)
        }
        menu.tap()
        let settings = app.buttons["Settings"]
        // With large text the menu is taller than the screen and scrolls.
        for _ in 0..<4 where !settings.waitForExistence(timeout: 2) {
            app.swipeUp()
        }
        settings.tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 10))
    }

    private func shoot(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    /// Scrolls until the element can be tapped.
    private func reach(_ element: XCUIElement, by swipes: Int = 24) {
        for _ in 0..<swipes where !(element.exists && element.isHittable) {
            app.swipeUp(velocity: .slow)
        }
        XCTAssertTrue(element.isHittable, "\(element) cannot be reached")
    }

    private func back() {
        app.navigationBars.buttons.element(boundBy: 0).tap()
    }

    func testEveryRowLeadsSomewhere() throws {
        openSettings()
        shoot("settings-top")
        // The audit reads words off the picture, the feed's behind the glass
        // too. At its full height the sheet has the screen to itself.
        app.swipeUp()
        sleep(1)
        // Here the audit only guesses what larger text would do, and guesses
        // wrong about system rows. The test below looks at the largest itself.
        try app.performAccessibilityAudit(
            for: .all.subtracting([.contrast, .dynamicType, .textClipped])
        )

        reach(app.buttons["Privacy policy"])
        shoot("settings-middle")
        app.buttons["Privacy policy"].tap()
        XCTAssertTrue(app.staticTexts["In short"].waitForExistence(timeout: 5))
        shoot("privacy-policy")
        back()

        reach(app.buttons["Credits and licences"])
        app.buttons["Credits and licences"].tap()
        XCTAssertTrue(app.staticTexts["Broke For Free"].waitForExistence(timeout: 5))
        shoot("credits")
        back()

        reach(app.buttons["Start over"])
        shoot("settings-bottom")
        app.buttons["Start over"].tap()
        XCTAssertTrue(app.staticTexts["Start over?"].waitForExistence(timeout: 5))
        shoot("start-over")
        XCTAssertTrue(app.alerts.buttons["Cancel"].exists)
    }

    func testTheLargestTextStillReachesEverything() throws {
        openSettings(largestText: true)
        shoot("large-settings-top")
        // The audit's own look at clipped text changes the size while it
        // measures, and then calls every row that wraps clipped. So: a long row
        // is taller than a short one, and has not lost its end.
        try app.performAccessibilityAudit(for: .hitRegion)
        let oneLine = app.switches["Sound"].firstMatch.frame.height
        for row in ["Your own songs", "Privacy policy"] {
            XCTAssertGreaterThan(
                app.buttons[row].firstMatch.frame.height, oneLine * 1.3, "\(row) is cut short"
            )
        }
        reach(app.buttons["Privacy policy"])
        shoot("large-settings-middle")
        app.buttons["Privacy policy"].tap()
        XCTAssertTrue(app.staticTexts["In short"].waitForExistence(timeout: 5))
        shoot("large-privacy-policy")
        back()
        reach(app.buttons["Credits and licences"])
        app.buttons["Credits and licences"].tap()
        XCTAssertTrue(app.staticTexts["Broke For Free"].waitForExistence(timeout: 5))
        shoot("large-credits")
        back()
        reach(app.buttons["Start over"])
        shoot("large-settings-bottom")
    }

    func testHiddenThingsCanBeShownAgain() throws {
        openSettings(hiding: 2)
        let row = app.buttons.matching(
            NSPredicate(format: "label BEGINSWITH 'Hidden photos and posts'")
        ).firstMatch
        reach(row)
        row.tap()
        let buttons = app.buttons.matching(
            NSPredicate(format: "label BEGINSWITH 'Unhide ' AND label != 'Unhide all'")
        )
        XCTAssertTrue(buttons.firstMatch.waitForExistence(timeout: 5))
        sleep(2)
        shoot("hidden")
        let before = buttons.count
        XCTAssertGreaterThanOrEqual(before, 2)
        buttons.firstMatch.tap()
        sleep(1)
        XCTAssertEqual(buttons.count, before - 1)
        while buttons.firstMatch.exists {
            buttons.firstMatch.tap()
            sleep(1)
        }
        XCTAssertTrue(app.staticTexts["Nothing is hidden"].waitForExistence(timeout: 5))
        back()
        XCTAssertFalse(row.exists, "nothing is left to list")
    }

    /// The feed is made anew from that year on, and then from the beginning again.
    func testTheFeedCanBeginWithAYear() throws {
        openSettings()
        let row = app.buttons.matching(
            NSPredicate(format: "label BEGINSWITH 'Photos since'")
        ).firstMatch
        try XCTSkipUnless(row.waitForExistence(timeout: 5), "everything is from one year")
        func choose(_ label: String) {
            app.buttons[label].firstMatch.tap()
            let menu = app.buttons["Menu"]
            XCTAssertTrue(menu.waitForExistence(timeout: 240), "no feed after \(label)")
            menu.tap()
            app.buttons["Settings"].tap()
            XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 10))
        }
        row.tap()
        XCTAssertTrue(app.buttons["The beginning"].waitForExistence(timeout: 5))
        shoot("years")
        let years = app.buttons.allElementsBoundByIndex.map(\.label).filter { Int($0) != nil }
        let year = try XCTUnwrap(years.last)
        choose(year)
        let summary = app.staticTexts.matching(
            NSPredicate(format: "label ENDSWITH %@", "since \(year)")
        ).firstMatch
        XCTAssertTrue(summary.waitForExistence(timeout: 5))
        shoot("since-a-year")
        row.tap()
        choose("The beginning")
        XCTAssertTrue(app.staticTexts.matching(
            NSPredicate(format: "label CONTAINS 'photos and videos'")
        ).firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(summary.exists)
    }

    /// A debug build with the unlock switched on for this launch only.
    private func openTheUnlockPage(shop: String, largestText: Bool = false) {
        app = XCUIApplication()
        if largestText {
            app.launchArguments += [
                "-UIPreferredContentSizeCategoryName",
                "UICTContentSizeCategoryAccessibilityXXXL",
            ]
        }
        app.launchArguments += [
            "-replay.resumePostID", "", "-replay.unlock.owned", "NO",
            // A free post that comes back to the feed is an eleventh.
            "-replay.unlock.freePosts", "()",
        ]
        app.launchEnvironment["REPLAY_UNLOCK"] = shop
        app.launch()
        XCTAssertTrue(app.otherElements["feed-page-0"].waitForExistence(timeout: 240))
        for page in 1...9 {
            app.swipeUp()
            XCTAssertTrue(app.otherElements["feed-page-\(page)"].waitForExistence(timeout: 10))
        }
        XCTAssertFalse(app.otherElements["feed-page-10"].exists)
        app.swipeUp()
        XCTAssertTrue(app.buttons["Restore purchase"].waitForExistence(timeout: 10))
    }

    func testAStoreThatCannotBeReachedSaysSo() throws {
        openTheUnlockPage(shop: "offline")
        XCTAssertTrue(app.buttons["Try again"].waitForExistence(timeout: 30))
        app.buttons["Restore purchase"].tap()
        XCTAssertTrue(
            app.staticTexts["That did not go through. You can try again."]
                .waitForExistence(timeout: 10),
            "Restore says nothing without a price"
        )
        shoot("unlock-unreachable")
        app.swipeUp()
        XCTAssertTrue(app.buttons["Restore purchase"].exists, "nothing comes after the page")
    }

    func testBuyingOpensTheRestWhereTheReaderStands() throws {
        openTheUnlockPage(shop: "pretend")
        let buy = app.buttons["Open everything for $4.99"]
        XCTAssertTrue(buy.waitForExistence(timeout: 10))
        shoot("unlock")
        app.buttons["Privacy"].tap()
        XCTAssertTrue(app.staticTexts["If you buy the full feed"].waitForExistence(timeout: 10)
            || app.staticTexts["In short"].exists)
        app.buttons["Done"].tap()
        buy.tap()
        // A story they could not read before, wherever the free ones stand.
        XCTAssertTrue(app.buttons["Share"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["Restore purchase"].exists)
        XCTAssertFalse(app.staticTexts["Your life, so far"].exists)
        sleep(2)
        shoot("unlock-bought")
    }

    func testTheUnlockPageAtTheLargestText() throws {
        openTheUnlockPage(shop: "pretend", largestText: true)
        shoot("large-unlock-top")
        reach(app.buttons["Terms"], by: 6)
        shoot("large-unlock-bottom")
    }
}
