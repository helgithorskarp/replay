import XCTest

/// Sound, by touch. The speaker's label is what these read, because it says what
/// is really heard.
///
/// All need a prepared app, and skip without one. The intro needs an app that
/// has no photo access yet: a fresh simulator, or the mirror (`Tools/simmirror`),
/// which honours REPLAY_ACCESS. The feed needs a finished feed whose first post
/// opens on a clip with sound, and TEST_RUNNER_REPLAY_CLIP_FIRST=1 to say so.
final class SoundUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        // Read by UserDefaults, so the three hints have not been used up.
        app.launchArguments = ["-replay.soundHintCount", "0"]
    }

    private var photograph: XCUICoordinate {
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4))
    }

    private func speaker(_ label: String) -> XCUIElement {
        app.buttons[label].firstMatch
    }

    private func keep(_ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    func testTheIntroStartsSilentAndTheSpeakerFollowsTheClip() throws {
        app.launchEnvironment["REPLAY_ACCESS"] = "ask"
        app.launch()
        try XCTSkipUnless(
            speaker("Unmute Replay").waitForExistence(timeout: 60),
            "the intro is not on screen"
        )
        keep("1 silent")
        photograph.tap()
        XCTAssertTrue(speaker("Mute Replay").waitForExistence(timeout: 10))
        keep("2 heard")

        photograph.tap()
        XCTAssertTrue(speaker("Unmute Replay").waitForExistence(timeout: 10))

        speaker("Unmute Replay").tap()
        XCTAssertTrue(speaker("Mute Replay").waitForExistence(timeout: 10))
        keep("3 speaker")
    }

    /// Turned on in the intro, the feed arrives with sound. Turned off again
    /// there, it arrives muted.
    func testTheIntrosChoiceCarriesIntoTheFeed() throws {
        try XCTSkipUnless(
            ProcessInfo.processInfo.environment["REPLAY_CLIP_FIRST"] == "1",
            "needs a feed that opens on a clip"
        )
        app.launchEnvironment["REPLAY_ACCESS"] = "ask"
        for (taps, label) in [(1, "Mute Replay"), (2, "Unmute Replay")] {
            app.launch()
            XCTAssertTrue(speaker("Unmute Replay").waitForExistence(timeout: 60))
            for tap in 1...taps {
                photograph.tap()
                XCTAssertTrue(
                    speaker(tap == 1 ? "Mute Replay" : "Unmute Replay")
                        .waitForExistence(timeout: 10)
                )
            }
            app.buttons.matching(
                NSPredicate(format: "label IN {'Pick photos', 'Make my feed'}")
            ).firstMatch.tap()
            XCTAssertTrue(
                app.otherElements["feed-page-0"].waitForExistence(timeout: 90)
            )
            sleep(2)
            keep("7 feed after \(taps)")
            XCTAssertTrue(speaker(label).exists)
            app.terminate()
        }
    }

    func testAMutedFeedIsHeardOnlyWhereItIsTapped() throws {
        try XCTSkipUnless(
            ProcessInfo.processInfo.environment["REPLAY_CLIP_FIRST"] == "1",
            "needs a feed that opens on a clip"
        )
        app.launch()
        XCTAssertTrue(
            app.otherElements["feed-page-0"].waitForExistence(timeout: 90)
        )
        if speaker("Mute Replay").waitForExistence(timeout: 5) {
            speaker("Mute Replay").tap()
        }
        XCTAssertTrue(speaker("Unmute Replay").waitForExistence(timeout: 5))
        app.terminate()

        // Muted is remembered, and the clip that opens the feed offers itself.
        app.launch()
        XCTAssertTrue(speaker("Unmute Replay").waitForExistence(timeout: 90))
        sleep(2)
        keep("4 muted, offered")

        // One tap is heard, and a second puts the muted feed back.
        photograph.tap()
        XCTAssertTrue(speaker("Mute Replay").waitForExistence(timeout: 5))
        keep("5 clip heard")
        photograph.tap()
        XCTAssertTrue(speaker("Unmute Replay").waitForExistence(timeout: 5))
        keep("6 muted again")

        // Muted straight after a page turn, and still muted a while later.
        speaker("Unmute Replay").tap()
        XCTAssertTrue(speaker("Mute Replay").waitForExistence(timeout: 5))
        app.swipeUp()
        app.bringTheTop()
        speaker("Mute Replay").tap()
        XCTAssertTrue(speaker("Unmute Replay").waitForExistence(timeout: 5))
        sleep(2)
        XCTAssertTrue(speaker("Unmute Replay").exists)

        // The next launch opens where this one ends, and needs the clip.
        app.swipeDown()
        sleep(2)
        XCTAssertTrue(speaker("Unmute Replay").exists)
    }

    /// Whatever covered the clip gives it back: still there, still answering.
    func testAClipAnswersAfterItWasCoveredOrLeft() throws {
        try XCTSkipUnless(
            ProcessInfo.processInfo.environment["REPLAY_CLIP_FIRST"] == "1",
            "needs a feed that opens on a clip"
        )
        app.launch()
        XCTAssertTrue(
            app.otherElements["feed-page-0"].waitForExistence(timeout: 90)
        )
        if speaker("Mute Replay").waitForExistence(timeout: 5) {
            speaker("Mute Replay").tap()
        }
        func assertItAnswers(_ when: String) {
            sleep(1)
            photograph.tap()
            XCTAssertTrue(speaker("Mute Replay").waitForExistence(timeout: 5), when)
            keep("8 \(when)")
            photograph.tap()
            XCTAssertTrue(speaker("Unmute Replay").waitForExistence(timeout: 5), when)
        }
        assertItAnswers("at first")

        app.bringTheTop()
        app.buttons["Menu"].firstMatch.tap()
        app.buttons["Loved"].firstMatch.tap()
        app.buttons["Close"].firstMatch.tap()
        assertItAnswers("after Loved")

        XCUIDevice.shared.press(.home)
        sleep(2)
        app.activate()
        assertItAnswers("after leaving")
    }
}
