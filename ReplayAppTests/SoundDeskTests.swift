import XCTest
@testable import Replay

/// What is audible, decided without a player or a clock.
final class SoundDeskTests: XCTestCase {
    private let first = URL(filePath: "/first.m4a")
    private let second = URL(filePath: "/second.m4a")
    private let third = URL(filePath: "/third.m4a")

    /// Moves time forward the way the controller does: the session before the
    /// sound, songs opened at once, twenty milliseconds at a time.
    private func run(
        _ desk: inout SoundDesk, _ seconds: Float, sessionGranted: Bool = true
    ) {
        for _ in 0..<Int((seconds / 0.02).rounded()) {
            switch desk.sessionStep {
            case .take(let session):
                if sessionGranted {
                    desk.sessionBecame(session)
                } else {
                    desk.sessionWasRefused()
                }
            case .release:
                desk.sessionBecame(.none)
            case nil:
                break
            }
            desk.advance(0.02)
            for case .song(let url) in desk.voices.map(\.source) { desk.songIsReady(url) }
        }
    }

    private func playing(_ url: URL) -> SoundDesk {
        var desk = SoundDesk()
        desk.showSong(url)
        run(&desk, 2)
        XCTAssertEqual(desk.gain(of: .song(url)), 1)
        return desk
    }

    private func onClip(_ id: String = "clip", over url: URL? = nil) -> SoundDesk {
        var desk = SoundDesk()
        desk.showSong(url)
        desk.showClip(id)
        desk.clipLoaded(id, hasSound: true)
        run(&desk, 2)
        return desk
    }

    // MARK: Launch and mute

    func testNothingIsHeldBeforeThereIsSomethingToHear() {
        var desk = SoundDesk()
        desk.restore(isMuted: false)
        run(&desk, 1)
        XCTAssertEqual(desk.held, .none)
        XCTAssertTrue(desk.isSettled)
    }

    func testMutedReplayNeverTakesTheSession() {
        var desk = SoundDesk()
        desk.restore(isMuted: true)
        desk.showSong(first)
        desk.showClip("clip")
        desk.clipLoaded("clip", hasSound: true)
        for _ in 0..<100 {
            run(&desk, 0.02)
            XCTAssertEqual(desk.held, .none)
            XCTAssertTrue(desk.voices.isEmpty)
        }
        XCTAssertTrue(desk.shouldMove("clip"), "the clip still plays, in silence")
    }

    func testFeedMusicAsksOnlyForTheQuietSession() {
        XCTAssertEqual(playing(first).held, .ambient)
    }

    func testMuteDuringAFadeIsImmediateAndLasts() {
        var desk = playing(first)
        desk.showSong(second)
        run(&desk, 0.35)
        XCTAssertEqual(desk.voices.count, 2, "one leaving, one arriving")

        desk.mute()

        XCTAssertEqual(desk.gain(of: .song(first)), 0)
        XCTAssertEqual(desk.gain(of: .song(second)), 0)
        run(&desk, 3)
        XCTAssertTrue(desk.voices.isEmpty)
        XCTAssertEqual(desk.held, .none)
        XCTAssertTrue(desk.isSpeakerOff)
    }

    func testTheSpeakerIsHeardOverTheSideSwitch() {
        var desk = SoundDesk()
        desk.restore(isMuted: true)
        desk.showSong(first)
        run(&desk, 1)
        desk.turnOn()
        run(&desk, 2)
        XCTAssertEqual(desk.held, .playback)
        XCTAssertEqual(desk.gain(of: .song(first)), 1)
    }

    // MARK: Turning pages

    func testAPageRestsBeforeItsMusicChanges() {
        var desk = playing(first)
        desk.showSong(second)
        run(&desk, 0.2)
        XCTAssertEqual(desk.gain(of: .song(first)), 1)
        XCTAssertEqual(desk.gain(of: .song(second)), 0)

        run(&desk, 0.6)
        XCTAssertEqual(desk.gain(of: .song(first)), 0, "out within half a second")
        XCTAssertGreaterThan(desk.gain(of: .song(second)), 0)
        XCTAssertLessThan(desk.gain(of: .song(second)), 0.5, "still arriving")
        run(&desk, 1)
        XCTAssertEqual(desk.gain(of: .song(second)), 1)
    }

    func testSkimmingKeepsOneCalmTrack() {
        var desk = playing(first)
        for page in 0..<8 {
            desk.showSong(page.isMultiple(of: 2) ? second : third)
            run(&desk, 0.2)
            XCTAssertEqual(desk.gain(of: .song(first)), 1)
            XCTAssertEqual(desk.voices.count, 1)
        }
        desk.showSong(first)
        XCTAssertTrue(desk.isSettled, "back where it started: nothing to do")
    }

    func testTurningBackDuringAFadeNeverJumps() {
        var desk = playing(first)
        desk.showSong(second)
        run(&desk, 0.5)
        desk.showSong(first)
        var last = desk.gain(of: .song(first))
        for _ in 0..<150 {
            run(&desk, 0.02)
            let now = desk.gain(of: .song(first))
            XCTAssertLessThan(abs(now - last), 0.1)
            last = now
        }
        XCTAssertEqual(last, 1)
        XCTAssertEqual(desk.voices.count, 1)
    }

    // MARK: Clips

    func testATapOnAClipIsHeardEvenWhenReplayIsMuted() {
        var desk = SoundDesk()
        desk.restore(isMuted: true)
        desk.showSong(first)
        desk.showClip("clip")
        desk.clipLoaded("clip", hasSound: true)
        run(&desk, 1)
        XCTAssertFalse(desk.isClipHeard)

        desk.tapClip()
        run(&desk, 1)
        XCTAssertTrue(desk.isClipHeard)
        XCTAssertFalse(desk.isMuted)
        XCTAssertEqual(desk.held, .playback)
        XCTAssertEqual(desk.gain(of: .clip("clip")), 1)
        XCTAssertEqual(desk.gain(of: .song(first)), 0)

        desk.tapClip()
        run(&desk, 2)
        XCTAssertTrue(desk.isMuted, "the second tap takes back the first")
        XCTAssertTrue(desk.voices.isEmpty)
        XCTAssertEqual(desk.held, .none)
    }

    func testAClipFadesTheMusicOutAndGivesItBack() {
        var desk = onClip(over: first)
        XCTAssertEqual(desk.gain(of: .song(first)), 1, "a silent clip has music")
        desk.tapClip()
        run(&desk, 1)
        XCTAssertEqual(desk.voices.map(\.source), [.clip("clip")])
        desk.tapClip()
        run(&desk, 4)
        XCTAssertEqual(desk.voices.map(\.source), [.song(first)])
        XCTAssertEqual(desk.held, .ambient, "and the side switch counts again")
    }

    func testMutingAnAudibleClipTellsTheTruth() {
        var desk = onClip()
        desk.tapClip()
        run(&desk, 1)
        desk.mute()
        XCTAssertFalse(desk.isClipHeard)
        XCTAssertEqual(desk.gain(of: .clip("clip")), 0)
    }

    func testAClipRecordedWithoutSoundLeavesEverythingAlone() {
        var desk = SoundDesk()
        desk.restore(isMuted: true)
        desk.showClip("clip")
        desk.clipLoaded("clip", hasSound: false)
        desk.tapClip()
        run(&desk, 1)
        XCTAssertTrue(desk.isMuted)
        XCTAssertFalse(desk.isClipHeard)
        XCTAssertFalse(desk.clipHasSound)
        XCTAssertEqual(desk.held, .none)
    }

    func testMusicPlaysOnUntilTheNextClipCanBeHeard() {
        var desk = onClip(over: first)
        desk.tapClip()
        run(&desk, 1)
        desk.showClip(nil)
        run(&desk, 2)
        desk.showClip("next")
        run(&desk, 1)
        XCTAssertEqual(desk.gain(of: .song(first)), 1)
        desk.clipLoaded("next", hasSound: true)
        run(&desk, 1)
        XCTAssertEqual(desk.gain(of: .clip("next")), 1)
        XCTAssertEqual(desk.gain(of: .song(first)), 0)
    }

    /// Slow storage: the tap is remembered, not guessed at.
    func testATapOnAClipStillLoadingWaitsForIt() {
        var desk = SoundDesk()
        desk.restore(isMuted: true)
        desk.showSong(first)
        desk.showClip("clip")
        desk.tapClip()
        run(&desk, 1)
        XCTAssertTrue(desk.voices.isEmpty, "the reader asked for the clip, not for music")
        desk.clipLoaded("clip", hasSound: true)
        run(&desk, 1)
        XCTAssertEqual(desk.voices.map(\.source), [.clip("clip")])
        desk.tapClip()
        XCTAssertTrue(desk.isMuted)
    }

    func testTwoTapsOnAClipStillLoadingCancelOut() {
        var desk = SoundDesk()
        desk.restore(isMuted: true)
        desk.showClip("clip")
        desk.tapClip()
        desk.tapClip()
        desk.clipLoaded("clip", hasSound: true)
        XCTAssertTrue(desk.isMuted)
        XCTAssertFalse(desk.isClipHeard)
    }

    func testATapIsForgottenWithItsClip() {
        var desk = SoundDesk()
        desk.restore(isMuted: true)
        desk.showSong(first)
        desk.showClip("silent")
        desk.tapClip()
        desk.clipLoaded("silent", hasSound: false)
        XCTAssertTrue(desk.isMuted, "there was nothing to hear")
        desk.showClip("left")
        desk.tapClip()
        desk.showClip("next")
        desk.clipLoaded("left", hasSound: true)
        desk.clipLoaded("next", hasSound: true)
        XCTAssertTrue(desk.isMuted)
    }

    func testTheOldSongDoesNotStirWhenAnAudibleClipIsLeft() {
        var desk = onClip(over: first)
        desk.tapClip()
        run(&desk, 1)
        desk.showClip(nil)
        desk.showSong(second)
        for _ in 0..<150 {
            run(&desk, 0.02)
            XCTAssertFalse(desk.voices.contains { $0.source == .song(first) })
        }
        XCTAssertEqual(desk.gain(of: .song(second)), 1)
    }

    func testAFingerSilencesTheClipItHolds() {
        var desk = onClip()
        desk.tapClip()
        run(&desk, 1)
        desk.holdClip(true)
        run(&desk, 0.5)
        XCTAssertTrue(desk.voices.isEmpty)
        XCTAssertFalse(desk.shouldMove("clip"))
        XCTAssertTrue(desk.isClipHeard, "its sound is still on")
        XCTAssertEqual(desk.held, .playback)
        desk.holdClip(false)
        run(&desk, 1)
        XCTAssertEqual(desk.gain(of: .clip("clip")), 1)
    }

    func testAFingerHoldsOnlyTheClipItIsOn() {
        var desk = onClip()
        desk.holdClip(true)
        XCTAssertFalse(desk.shouldMove("clip"))
        desk.holdClip(false)
        XCTAssertTrue(desk.shouldMove("clip"))
        desk.holdClip(true)
        desk.showClip("next")
        XCTAssertTrue(desk.shouldMove("next"))
    }

    // MARK: Other apps

    func testTheFeedStaysSilentWhileAnotherAppPlays() {
        var desk = SoundDesk()
        desk.anotherApp(isPlaying: true)
        desk.showSong(first)
        run(&desk, 2)
        XCTAssertTrue(desk.voices.isEmpty)
        XCTAssertNotEqual(desk.held, .playback)
        XCTAssertTrue(desk.isSpeakerOff, "the speaker does not claim to be on")

        desk.anotherApp(isPlaying: false)
        run(&desk, 2)
        XCTAssertEqual(desk.gain(of: .song(first)), 1)
    }

    func testAnotherAppStartingFadesTheMusicOut() {
        var desk = playing(first)
        desk.anotherApp(isPlaying: true)
        run(&desk, 0.6)
        XCTAssertTrue(desk.voices.isEmpty)
    }

    func testTheSpeakerTakesOverFromAnotherAppAndMuteGivesItBack() {
        var desk = SoundDesk()
        desk.anotherApp(isPlaying: true)
        desk.showSong(first)
        run(&desk, 1)
        desk.turnOn()
        run(&desk, 2)
        XCTAssertEqual(desk.held, .playback)
        XCTAssertEqual(desk.gain(of: .song(first)), 1)
        desk.mute()
        XCTAssertEqual(desk.sessionStep, .release)
    }

    func testAClipIsHeardOverAnotherAppWhichComesBack() {
        var desk = onClip(over: first)
        desk.anotherApp(isPlaying: true)
        run(&desk, 1)
        XCTAssertTrue(desk.voices.isEmpty)

        desk.tapClip()
        run(&desk, 1)
        XCTAssertEqual(desk.held, .overOthers)
        XCTAssertEqual(desk.gain(of: .clip("clip")), 1)
        XCTAssertFalse(desk.isSpeakerOff)

        // The photograph after it has no sound of its own, and the feed's song
        // does not step in front of theirs.
        desk.showClip(nil)
        run(&desk, 2)
        XCTAssertEqual(desk.held, .ambient)
        XCTAssertTrue(desk.voices.isEmpty)
        XCTAssertTrue(desk.isSpeakerOff)

        desk.showClip("next")
        desk.clipLoaded("next", hasSound: true)
        run(&desk, 1)
        XCTAssertEqual(desk.held, .overOthers)
        XCTAssertEqual(desk.gain(of: .clip("next")), 1)
    }

    func testAClipPlaysOnWhenTheOtherAppStops() {
        var desk = onClip(over: first)
        desk.anotherApp(isPlaying: true)
        desk.tapClip()
        run(&desk, 1)
        desk.anotherApp(isPlaying: false)
        run(&desk, 0.04)
        XCTAssertEqual(desk.held, .playback)
        XCTAssertEqual(desk.gain(of: .clip("clip")), 1, "without a dip")
    }

    func testAfterAClipTheOtherAppIsGivenTimeToComeBack() {
        var desk = onClip(over: first)
        desk.tapClip()
        run(&desk, 1)
        desk.tapClip()
        run(&desk, 0.6)
        XCTAssertEqual(desk.held, .none)
        run(&desk, 0.5)
        XCTAssertEqual(desk.held, .none, "not straight back on top of it")
        XCTAssertFalse(desk.isSettled)
        run(&desk, 1)
        XCTAssertEqual(desk.held, .ambient)
    }

    // MARK: Calls and headphones

    func testACallPausesEverythingAndItEasesBack() {
        var desk = playing(first)
        desk.showClip("clip")
        desk.clipLoaded("clip", hasSound: true)
        desk.interrupt()
        XCTAssertTrue(desk.voices.isEmpty)
        XCTAssertFalse(desk.shouldMove("clip"))
        run(&desk, 2)
        XCTAssertTrue(desk.voices.isEmpty)
        XCTAssertTrue(desk.isSettled)

        desk.interruptionEnded(mayResume: true)
        XCTAssertTrue(desk.shouldMove("clip"))
        run(&desk, 0.3)
        XCTAssertLessThan(desk.gain(of: .song(first)), 0.2, "from silence")
        run(&desk, 1.5)
        XCTAssertEqual(desk.gain(of: .song(first)), 1)
    }

    func testWhatInterruptedAndIsStillPlayingIsLeftAlone() {
        var desk = SoundDesk()
        desk.showSong(first)
        desk.turnOn()
        run(&desk, 2)
        XCTAssertEqual(desk.held, .playback)
        desk.interrupt()
        desk.anotherApp(isPlaying: true)
        desk.interruptionEnded(mayResume: false)
        run(&desk, 2)
        XCTAssertTrue(desk.voices.isEmpty)
        XCTAssertNotEqual(desk.held, .playback)
    }

    func testARefusedSessionIsNotAskedForAgain() {
        var desk = SoundDesk()
        desk.showSong(first)
        run(&desk, 1, sessionGranted: false)
        XCTAssertNil(desk.sessionStep)
        XCTAssertTrue(desk.isSettled)
        XCTAssertTrue(desk.isSpeakerOff)
        desk.turnOn()
        run(&desk, 2)
        XCTAssertEqual(desk.gain(of: .song(first)), 1)
    }

    /// Replay opened during a call: no sound, but nothing stands still.
    func testARefusedSessionDoesNotFreezeTheClip() {
        var desk = SoundDesk()
        desk.showSong(first)
        desk.showClip("clip")
        desk.clipLoaded("clip", hasSound: true)
        run(&desk, 1, sessionGranted: false)
        XCTAssertTrue(desk.shouldMove("clip"))
        desk.tapClip()
        run(&desk, 1, sessionGranted: false)
        XCTAssertFalse(desk.isClipHeard)
        XCTAssertTrue(desk.shouldMove("clip"))
    }

    func testUnpluggedHeadphonesWaitForATap() {
        var desk = onClip(over: first)
        desk.headphonesRemoved()
        XCTAssertTrue(desk.voices.isEmpty)
        XCTAssertFalse(desk.shouldMove("clip"))
        desk.showSong(second)
        desk.showClip("next")
        run(&desk, 3)
        XCTAssertTrue(desk.voices.isEmpty, "turning the page is not a tap for sound")
        XCTAssertTrue(desk.shouldMove("next"), "but the next clip does move")
        XCTAssertTrue(desk.isSpeakerOff)

        desk.turnOn()
        run(&desk, 2)
        XCTAssertEqual(desk.gain(of: .song(second)), 1)
    }

    func testHeadphonesPulledOutInSilenceChangeNothing() {
        var desk = SoundDesk()
        desk.headphonesRemoved()
        desk.showSong(first)
        run(&desk, 2)
        XCTAssertEqual(desk.gain(of: .song(first)), 1)
    }

    func testHeadphonesPulledOutDuringACallOrWhileAwayStillWaitForATap() {
        var desk = playing(first)
        desk.interrupt()
        desk.headphonesRemoved()
        desk.interruptionEnded(mayResume: true)
        run(&desk, 2)
        XCTAssertTrue(desk.voices.isEmpty)

        desk = playing(first)
        desk.leave()
        run(&desk, 0.1)
        desk.headphonesRemoved()
        desk.enter(awayFor: 60, anotherAppIsPlaying: false)
        run(&desk, 2)
        XCTAssertTrue(desk.voices.isEmpty)
    }

    func testARefusedSongIsNotAskedForAgainUntilATap() {
        var desk = playing(first)
        desk.songWasRefused()
        run(&desk, 1)
        XCTAssertTrue(desk.isSpeakerOff)
        XCTAssertTrue(desk.isSettled)
        XCTAssertEqual(desk.held, .none)
        desk.turnOn()
        run(&desk, 2)
        XCTAssertEqual(desk.gain(of: .song(first)), 1, "the song itself was never at fault")
    }

    // MARK: Leaving and coming back

    func testAGlanceAwayIsAShortFadeAndKeepsTheSession() {
        var desk = playing(first)
        desk.glance()
        XCTAssertGreaterThan(desk.gain(of: .song(first)), 0)
        run(&desk, 0.3)
        XCTAssertTrue(desk.voices.isEmpty)
        XCTAssertEqual(desk.held, .ambient)
        desk.enter(awayFor: 0, anotherAppIsPlaying: false)
        run(&desk, 2)
        XCTAssertEqual(desk.gain(of: .song(first)), 1)
    }

    func testTheBackgroundIsSilentAtOnceAndHoldsNothing() {
        var desk = playing(first)
        desk.leave()
        XCTAssertTrue(desk.voices.isEmpty)
        run(&desk, 0.1)
        XCTAssertEqual(desk.held, .none)
        desk.glance()
        XCTAssertEqual(desk.wantedSession, .none, "on the way back is still away")
    }

    private func loudThenAway(_ seconds: Float, busy: Bool) -> SoundDesk {
        var desk = SoundDesk()
        desk.showSong(first)
        desk.turnOn()
        run(&desk, 2)
        desk.leave()
        run(&desk, 0.1)
        desk.enter(awayFor: seconds, anotherAppIsPlaying: busy)
        run(&desk, 3)
        return desk
    }

    func testAChoiceToBeLoudOutlivesAShortCallButNotTheEvening() {
        XCTAssertEqual(loudThenAway(60, busy: false).held, .playback)
        XCTAssertEqual(loudThenAway(3_600, busy: false).held, .ambient)
    }

    func testComingBackNeverStopsWhatTheReaderPutOnMeanwhile() {
        let desk = loudThenAway(60, busy: true)
        XCTAssertNotEqual(desk.held, .playback)
        XCTAssertTrue(desk.voices.isEmpty)
    }

    // MARK: Videos that do not start by themselves

    func testAClipWaitsForATapWhenVideosDoNotStartByThemselves() {
        var desk = playing(first)
        desk.clipsStartByThemselves = false
        for id in ["one", "two"] {
            desk.showClip(id)
            desk.clipLoaded(id, hasSound: true)
            run(&desk, 2)
            XCTAssertFalse(desk.shouldMove(id))
            XCTAssertTrue(desk.isClipWaiting)
            XCTAssertEqual(
                desk.gain(of: .song(first)), 1, "nothing else plays, so the music does"
            )

            desk.tapClip()
            run(&desk, 2)
            XCTAssertTrue(desk.shouldMove(id))
            XCTAssertEqual(desk.gain(of: .clip(id)), 1, "one tap starts it, with sound")
        }
        desk.tapClip()
        run(&desk, 2)
        XCTAssertTrue(desk.shouldMove("two"), "the next tap is only about its sound")
        XCTAssertFalse(desk.isClipHeard)
    }

    func testAWaitingClipStartsWithoutSoundToOffer() {
        var desk = SoundDesk()
        desk.clipsStartByThemselves = false
        desk.showClip("clip")
        desk.clipLoaded("clip", hasSound: false)
        XCTAssertFalse(desk.shouldMove("clip"))
        desk.tapClip()
        run(&desk, 1)
        XCTAssertTrue(desk.shouldMove("clip"))
    }

    func testAWaitingIntroClipStartsOnItsTap() {
        var desk = SoundDesk()
        desk.clipsStartByThemselves = false
        for id in ["one", "two"] {
            desk.showClip(id)
            desk.clipLoaded(id, hasSound: true)
            XCTAssertFalse(desk.areSamplesHeard)
            desk.toggleSamples()
            run(&desk, 1)
            XCTAssertTrue(desk.areSamplesHeard)
            XCTAssertTrue(desk.shouldMove(id))
        }
    }

    // MARK: The intro

    func testTheIntroStartsSilentAndMakesNoClaim() {
        var desk = onClip()
        XCTAssertFalse(desk.areSamplesHeard)
        XCTAssertEqual(desk.held, .none)
        XCTAssertFalse(desk.isMuted, "no choice was made, so the feed has its music")

        desk.toggleSamples()
        run(&desk, 1)
        XCTAssertTrue(desk.areSamplesHeard)
        XCTAssertEqual(desk.gain(of: .clip("clip")), 1)
    }

    func testTurningTheIntroOffTurnsTheFeedOff() {
        var desk = onClip()
        desk.toggleSamples()
        run(&desk, 1)
        desk.toggleSamples()
        XCTAssertTrue(desk.voices.isEmpty)
        desk.showClip(nil)
        desk.showSong(first)
        run(&desk, 3)
        XCTAssertTrue(desk.isMuted)
        XCTAssertTrue(desk.voices.isEmpty)
    }

    func testTurningTheIntroOnIsHeardInTheFeed() {
        var desk = onClip()
        desk.toggleSamples()
        run(&desk, 1)
        desk.showClip(nil)
        desk.showSong(first)
        run(&desk, 4)
        XCTAssertEqual(desk.gain(of: .song(first)), 1)
        XCTAssertEqual(desk.held, .playback)
    }
}
