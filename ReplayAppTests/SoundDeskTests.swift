import XCTest
@testable import Replay

/// What is audible, decided without a player or a clock.
final class SoundDeskTests: XCTestCase {
    private let first = URL(filePath: "/first.m4a")
    private let second = URL(filePath: "/second.m4a")
    private let third = URL(filePath: "/third.m4a")

    /// Moves time forward the way the controller does: the session before the
    /// sound, songs opened at once, twenty milliseconds at a time. A song goes on
    /// where it was, unless the test is about one that starts. Whether another app is
    /// playing is asked before a session is taken, if the test says so.
    private func run(
        _ desk: inout SoundDesk, _ seconds: Float, sessionGranted: Bool = true,
        fromItsStart: Bool = false, busy: Bool? = nil
    ) {
        for _ in 0..<Int((seconds / 0.02).rounded()) {
            let step = desk.sessionStep
            if case .take = step, let busy {
                desk.anotherApp(isPlaying: busy)
                guard desk.sessionStep == step else { continue }
            }
            switch step {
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
            for voice in desk.voices where !voice.isReady {
                if case .song(let url) = voice.source {
                    desk.songIsReady(url, fromItsStart: fromItsStart)
                }
            }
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

    /// Its first notes are what people know a song by.
    func testASongThatStartsAtItsBeginningIsThereAtOnce() {
        var desk = SoundDesk()
        desk.showSong(first)
        run(&desk, 0.7, fromItsStart: true)
        XCTAssertLessThan(desk.gain(of: .song(first)), 0.2, "the first after the wait eases in")
        run(&desk, 1.2)

        desk.showSong(second)
        run(&desk, 0.26, fromItsStart: true)
        var (last, loudest, together): (Float, Float, Float) = (0, 0, 0)
        for step in 1...30 {
            run(&desk, 0.02, fromItsStart: true)
            let (old, new) = (desk.gain(of: .song(first)), desk.gain(of: .song(second)))
            XCTAssertGreaterThanOrEqual(new, last)
            XCTAssertLessThan(new - last, 0.2, "a rise, not a jump")
            last = new
            loudest = max(loudest, old * old + new * new)
            // Both within 20 dB of their full level.
            if min(old, new) > 0.1 { together += 0.02 }
            if step == 14 { XCTAssertEqual(new, 1, "within 0.3 seconds") }
        }
        XCTAssertLessThanOrEqual(together, 0.2, "one song hands over to the next")
        XCTAssertLessThanOrEqual(loudest, 1.01, "and the two are never louder than one")

        // What goes on, goes on gently.
        desk.interrupt()
        desk.interruptionEnded(mayResume: true)
        run(&desk, 0.4)
        XCTAssertLessThan(desk.gain(of: .song(second)), 0.2)
    }

    func testAnOpeningSongThatIsTurnedRoundDoesNotJump() {
        var desk = playing(first)
        desk.showSong(second)
        run(&desk, 0.42, fromItsStart: true)
        desk.glance()
        run(&desk, 0.06)
        desk.enter(awayFor: 0, anotherAppIsPlaying: false)
        var last = desk.gain(of: .song(second))
        XCTAssertGreaterThan(last, 0)
        for _ in 0..<80 {
            run(&desk, 0.02)
            let now = desk.gain(of: .song(second))
            XCTAssertLessThan(now - last, 0.05)
            last = now
        }
        XCTAssertEqual(last, 1)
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

    func testTheEarthSilencesTheClipBehindIt() {
        var desk = onClip()
        desk.tapClip()
        run(&desk, 1)
        desk.coverClip(true)
        run(&desk, 0.5)
        XCTAssertTrue(desk.voices.isEmpty)
        XCTAssertFalse(desk.shouldMove("clip"))
        XCTAssertTrue(desk.isClipHeard, "its sound is still on")
        XCTAssertEqual(desk.held, .playback)
        desk.coverClip(false)
        run(&desk, 1)
        XCTAssertEqual(desk.gain(of: .clip("clip")), 1)
    }

    func testTheEarthStopsOnlyTheClipBehindIt() {
        var desk = onClip()
        desk.coverClip(true)
        XCTAssertFalse(desk.shouldMove("clip"))
        desk.coverClip(false)
        XCTAssertTrue(desk.shouldMove("clip"))
        desk.coverClip(true)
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
        XCTAssertTrue(desk.voices.isEmpty, "they paused it, and asked for nothing else")
        XCTAssertTrue(desk.isSpeakerOff)
        desk.showSong(second)
        desk.volumeWentUp()
        run(&desk, 2)
        XCTAssertTrue(desk.voices.isEmpty, "nor on the next page")
        XCTAssertEqual(desk.held, .ambient)
        desk.turnOn()
        run(&desk, 2)
        XCTAssertEqual(desk.gain(of: .song(second)), 1)
        XCTAssertFalse(desk.isSpeakerOff)
    }

    /// The feed was heard, and gave way to what they put on.
    func testTheFeedStaysSilentWhenTheirMusicStops() {
        func afterTheirs(away seconds: Float? = nil) -> SoundDesk {
            var desk = playing(first)
            desk.anotherApp(isPlaying: true)
            run(&desk, 2)
            if let seconds {
                desk.leave()
                run(&desk, 0.1)
                desk.enter(awayFor: seconds, anotherAppIsPlaying: false)
            } else {
                desk.anotherApp(isPlaying: false)
            }
            run(&desk, 3)
            return desk
        }
        XCTAssertTrue(afterTheirs().voices.isEmpty)
        XCTAssertTrue(afterTheirs(away: 20).voices.isEmpty, "paused in the other app")
        XCTAssertEqual(afterTheirs(away: 600).gain(of: .song(first)), 1, "another visit")

        // It was on when they came back, and stops later.
        var desk = playing(first)
        desk.leave()
        run(&desk, 0.1)
        desk.enter(awayFor: 60, anotherAppIsPlaying: true)
        run(&desk, 1)
        desk.anotherApp(isPlaying: false)
        run(&desk, 3)
        XCTAssertTrue(desk.voices.isEmpty)

        // It took the sound away from a loud feed, and nobody says that Manstu may go on.
        desk = loud(over: nil)
        desk.interrupt()
        run(&desk, 1, busy: true)
        desk.interruptionEnded(mayResume: false)
        run(&desk, 3, busy: false)
        XCTAssertTrue(desk.voices.isEmpty)
        XCTAssertTrue(desk.isSpeakerOff)
    }

    /// A tap on a clip is for the clip.
    func testAClipThatIsTappedAfterTheirMusicIsHeardAlone() {
        for stopsFirst in [true, false] {
            var desk = onClip(over: first)
            desk.anotherApp(isPlaying: true)
            run(&desk, 1)
            if stopsFirst { desk.anotherApp(isPlaying: false) }
            desk.tapClip()
            run(&desk, 1)
            if !stopsFirst { desk.anotherApp(isPlaying: false) }
            run(&desk, 1)
            XCTAssertEqual(desk.gain(of: .clip("clip")), 1)
            XCTAssertEqual(desk.held, .playback)
            desk.showClip(nil)
            desk.showSong(second)
            run(&desk, 4)
            XCTAssertTrue(desk.voices.isEmpty, "stops first: \(stopsFirst)")
            XCTAssertTrue(desk.isSpeakerOff)
            desk.showClip("next")
            desk.clipLoaded("next", hasSound: true)
            run(&desk, 1)
            XCTAssertEqual(desk.gain(of: .clip("next")), 1)
        }
    }

    // MARK: Their music after a tap on the speaker

    /// The speaker was tapped, over their podcast if `busy`, and Manstu is heard.
    private func loud(over busy: Bool?) -> SoundDesk {
        var desk = SoundDesk()
        desk.showSong(first)
        if busy == true { run(&desk, 1, busy: true) }
        desk.turnOn()
        run(&desk, 2, busy: busy)
        XCTAssertEqual(desk.held, .playback)
        XCTAssertEqual(desk.gain(of: .song(first)), 1)
        return desk
    }

    func testMusicThatBeginsAfterTheSpeakerIsNotStoppedAgain() {
        // On the silent wall nobody is told that it has begun.
        var desk = loud(over: false)
        desk.lovedIsOpen = true
        desk.showSong(nil)
        run(&desk, 2)
        XCTAssertEqual(desk.held, .none)
        for song in [second, nil, third, nil] {
            desk.showSong(song)
            for _ in 0..<100 {
                run(&desk, 0.02, busy: true)
                XCTAssertNotEqual(desk.held, .playback, "a loved post stops their music")
            }
            XCTAssertTrue(desk.voices.isEmpty)
        }
        desk.lovedIsOpen = false
        desk.showSong(first)
        desk.showClip("clip")
        desk.clipLoaded("clip", hasSound: true)
        run(&desk, 2, busy: true)
        XCTAssertEqual(desk.held, .ambient, "nor does the feed")
        XCTAssertTrue(desk.isSpeakerOff)
        desk.tapClip()
        run(&desk, 1, busy: true)
        XCTAssertEqual(desk.held, .overOthers, "a clip is heard over it")
        desk.showClip(nil)
        run(&desk, 2, busy: true)
        XCTAssertEqual(desk.held, .ambient, "and gives back no loud feed")
        desk.turnOn()
        run(&desk, 2, busy: true)
        XCTAssertEqual(desk.held, .playback, "one tap, and Manstu is heard")
    }

    /// From Control Center it takes the sound away at once.
    func testAClipTappedAfterTheirMusicTookTheSoundLeavesItOn() {
        for over in [false, true] {
            var desk = loud(over: over)
            desk.showClip("clip")
            desk.clipLoaded("clip", hasSound: true)
            run(&desk, 1, busy: false)
            desk.glance()
            desk.interrupt()
            desk.enter(awayFor: 0, anotherAppIsPlaying: false)
            run(&desk, 1, busy: true)
            XCTAssertTrue(desk.voices.isEmpty)
            desk.tapClip()
            for _ in 0..<60 {
                run(&desk, 0.02, busy: true)
                XCTAssertNotEqual(desk.held, .playback, "over a podcast: \(over)")
            }
            XCTAssertEqual(desk.gain(of: .clip("clip")), 1)
            desk.showClip(nil)
            desk.showSong(second)
            run(&desk, 3, busy: true)
            XCTAssertEqual(desk.held, .ambient)
            XCTAssertTrue(desk.voices.isEmpty)
        }
    }

    /// It was heard when their music began, goes on over it, and is the last one.
    func testAClipInALoudFeedGoesOnOverMusicThatBegins() {
        var desk = loud(over: false)
        desk.showClip("clip")
        desk.clipLoaded("clip", hasSound: true)
        desk.tapClip()
        run(&desk, 1, busy: false)
        desk.anotherApp(isPlaying: true)
        run(&desk, 1, busy: true)
        XCTAssertEqual(desk.gain(of: .clip("clip")), 1)
        XCTAssertEqual(desk.held, .overOthers)
        desk.anotherApp(isPlaying: false)
        run(&desk, 1, busy: false)
        XCTAssertEqual(desk.held, .playback, "still over the side switch")
        desk.anotherApp(isPlaying: true)
        desk.showClip("next")
        desk.clipLoaded("next", hasSound: true)
        run(&desk, 2, busy: true)
        XCTAssertFalse(desk.isClipHeard)
        XCTAssertEqual(desk.held, .ambient)
    }

    /// The speaker took over from their podcast. Until Loved is closed it does not come and
    /// go with every post they open there.
    func testLovedDoesNotHandTheSoundBackAndForth() {
        var desk = loud(over: true)
        desk.lovedIsOpen = true
        for song in [nil, second, nil, third, nil] {
            desk.showSong(song)
            for _ in 0..<100 {
                run(&desk, 0.02, busy: false)
                XCTAssertEqual(desk.held, .playback)
            }
            XCTAssertEqual(desk.voices.map(\.source), song.map { [.song($0)] } ?? [])
            XCTAssertTrue(desk.isSettled)
        }
        desk.lovedIsOpen = false
        desk.showSong(first)
        for _ in 0..<100 {
            run(&desk, 0.02, busy: false)
            XCTAssertEqual(desk.held, .playback, "nor when it is closed")
        }
        XCTAssertEqual(desk.gain(of: .song(first)), 1)
        desk.lovedIsOpen = true
        desk.showSong(nil)
        run(&desk, 2)
        var away = desk
        away.leave()
        run(&away, 0.1)
        XCTAssertEqual(away.held, .none, "not in the background")
        desk.mute()
        run(&desk, 0.1)
        XCTAssertEqual(desk.held, .none, "nor in a muted Loved")
        desk = loud(over: true)
        desk.showSong(nil)
        run(&desk, 2)
        XCTAssertEqual(desk.held, .none, "nor where there is no post any more")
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
        func waits(_ desk: inout SoundDesk, _ name: String) {
            run(&desk, 0.6)
            XCTAssertEqual(desk.held, .none, name)
            run(&desk, 0.3)
            XCTAssertEqual(desk.held, .none, "not straight back on top of it: \(name)")
            XCTAssertFalse(desk.isSettled, name)
            run(&desk, 1)
            XCTAssertEqual(desk.held, .ambient, name)
        }
        var desk = onClip(over: first)
        desk.anotherApp(isPlaying: true)
        desk.tapClip()
        run(&desk, 1)
        desk.anotherApp(isPlaying: false)
        run(&desk, 1)
        desk.tapClip()
        waits(&desk, "a clip over a podcast")

        desk = playing(first)
        desk.anotherApp(isPlaying: true)
        run(&desk, 1)
        desk.turnOn()
        // Said while the session is still being taken.
        desk.anotherApp(isPlaying: false)
        run(&desk, 1)
        XCTAssertEqual(desk.held, .playback)
        desk.leave()
        run(&desk, 0.04)
        desk.enter(awayFor: 400, anotherAppIsPlaying: false)
        waits(&desk, "the speaker instead of a podcast")

        // It has had its time. The next clip interrupts nobody.
        desk.showClip("clip")
        desk.clipLoaded("clip", hasSound: true)
        desk.tapClip()
        run(&desk, 1)
        desk.tapClip()
        run(&desk, 0.6)
        XCTAssertEqual(desk.held, .ambient)
    }

    /// Nobody was interrupted by the clip before it, so nobody is waited for.
    func testAfterATappedClipTheNextPageIsHeardAtOnce() {
        var desk = tapped(muted: false)
        desk.clipLoaded("next", hasSound: true)
        desk.showClip("next")
        run(&desk, 0.3)
        XCTAssertGreaterThan(desk.gain(of: .clip("next")), 0, "it moves, so it is heard")
        run(&desk, 0.4)
        XCTAssertEqual(desk.gain(of: .clip("next")), 1)
        XCTAssertEqual(desk.held, .playback)

        desk = tapped(muted: false)
        desk.showClip(nil)
        desk.showSong(second)
        run(&desk, 0.7, fromItsStart: true)
        XCTAssertEqual(desk.gain(of: .song(second)), 1, "a song as well")
    }

    // MARK: Calls and headphones

    func testACallPausesEverythingAndItEasesBack() {
        var desk = playing(first)
        desk.showClip("clip")
        desk.clipLoaded("clip", hasSound: true)
        desk.interrupt()
        XCTAssertTrue(desk.voices.isEmpty)
        XCTAssertTrue(desk.shouldMove("clip"), "it made no sound, so there is nothing to stop")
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
        desk.tapClip()
        run(&desk, 1)
        desk.headphonesRemoved()
        XCTAssertTrue(desk.voices.isEmpty)
        XCTAssertFalse(desk.shouldMove("clip"), "it was heard, and stands still")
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

    /// The song came through the headphones, and the clip only moved. It goes on moving,
    /// and a tap on it is not heard over the side switch.
    func testAClipThatWasNotHeardGoesOnWhenHeadphonesComeOut() {
        func pulledOut(_ how: (inout SoundDesk) -> Void) -> SoundDesk {
            var desk = onClip(over: first)
            XCTAssertFalse(desk.isClipHeard)
            how(&desk)
            run(&desk, 1)
            XCTAssertTrue(desk.shouldMove("clip"))
            XCTAssertTrue(desk.voices.isEmpty)
            XCTAssertTrue(desk.isSpeakerOff)
            return desk
        }
        var desk = pulledOut { $0.headphonesRemoved() }
        _ = pulledOut {
            $0.interrupt()
            $0.headphonesRemoved()
            XCTAssertTrue($0.shouldMove("clip"), "nor does the call stop it")
            $0.interruptionEnded(mayResume: true)
        }
        _ = pulledOut {
            $0.leave()
            $0.headphonesRemoved()
            $0.enter(awayFor: 60, anotherAppIsPlaying: false)
        }

        desk.tapClip()
        run(&desk, 1)
        XCTAssertNotEqual(desk.held, .playback)
        XCTAssertTrue(desk.shouldMove("clip"))
        // The speaker asks for sound, and so does a tap on the next clip.
        var speaker = desk
        speaker.turnOn()
        run(&speaker, 1)
        XCTAssertEqual(speaker.held, .playback)
        desk.showClip("next")
        desk.clipLoaded("next", hasSound: true)
        run(&desk, 2)
        XCTAssertTrue(desk.voices.isEmpty, "the feed still waits")
        desk.tapClip()
        run(&desk, 1)
        XCTAssertEqual(desk.held, .playback)
    }

    /// A look at a message or a call stops no clip that only moved. One that was heard
    /// when the headphones came out still waits for its tap.
    func testAfterAShortBreakOnlyAClipThatWasHeardWaitsForATap() {
        func look(_ desk: inout SoundDesk, busy: Bool = false) {
            desk.glance()
            desk.leave()
            run(&desk, 0.1)
            desk.enter(awayFor: 20, anotherAppIsPlaying: busy)
        }
        func call(_ desk: inout SoundDesk) {
            desk.interrupt()
            desk.interruptionEnded(mayResume: true)
        }
        // One clip was tapped, and the headphones came out on the photograph after it.
        var silent = tapped(muted: false)
        silent.showClip(nil)
        silent.showSong(second)
        run(&silent, 2)
        silent.headphonesRemoved()
        silent.showClip("next")
        silent.clipLoaded("next", hasSound: true)
        run(&silent, 1)
        var heard = tapped(muted: false)
        heard.headphonesRemoved()

        for pause in [{ look(&$0) }, call] as [(inout SoundDesk) -> Void] {
            pause(&silent)
            run(&silent, 1)
            XCTAssertTrue(silent.shouldMove("next"))
            XCTAssertTrue(silent.voices.isEmpty, "the feed still waits for a tap")
            pause(&heard)
            run(&heard, 1)
            XCTAssertFalse(heard.shouldMove("clip"))
            XCTAssertTrue(heard.voices.isEmpty)
        }
        silent.tapClip()
        run(&silent, 1)
        XCTAssertEqual(silent.gain(of: .clip("next")), 1)
        // With something else playing its sound is no longer asked for, and it moves.
        look(&heard, busy: true)
        run(&heard, 1)
        XCTAssertTrue(heard.shouldMove("clip"))
        XCTAssertTrue(heard.voices.isEmpty)
    }

    /// Much later the headphones are forgotten, and a tap on that clip is like any other.
    func testAfterALongBreakATapIsHeardThoughHeadphonesCameOut() {
        for seconds in [60, 600] as [Float] {
            var desk = onClip(over: first)
            desk.headphonesRemoved()
            run(&desk, 1)
            desk.leave()
            run(&desk, 0.1)
            desk.enter(awayFor: seconds, anotherAppIsPlaying: false)
            run(&desk, 2)
            desk.tapClip()
            run(&desk, 2)
            XCTAssertEqual(desk.gain(of: .clip("clip")), 1)
            let tapped = desk.held
            XCTAssertEqual(tapped, seconds > 300 ? .playback : .ambient)
            desk.showClip("next")
            desk.clipLoaded("next", hasSound: true)
            run(&desk, 2)
            XCTAssertEqual(desk.isClipHeard, seconds > 300)
            XCTAssertEqual(desk.held == .playback, tapped == .playback, "never louder than asked")
        }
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

    // MARK: One tap asks for one clip

    private func tapped(muted: Bool, busy: Bool = false) -> SoundDesk {
        var desk = SoundDesk()
        desk.restore(isMuted: muted)
        desk.anotherApp(isPlaying: busy)
        desk.showSong(first)
        desk.showClip("clip")
        desk.clipLoaded("clip", hasSound: true)
        run(&desk, 2)
        desk.tapClip()
        run(&desk, 1)
        XCTAssertEqual(desk.gain(of: .clip("clip")), 1)
        return desk
    }

    func testAMutedReaderIsMutedAgainOnTheNextPage() {
        for next in [nil, "next"] as [String?] {
            var desk = tapped(muted: true)
            desk.showClip(next)
            desk.showSong(second)
            if let next { desk.clipLoaded(next, hasSound: true) }
            XCTAssertTrue(desk.isMuted)
            XCTAssertTrue(desk.isSpeakerOff)
            run(&desk, 3)
            XCTAssertTrue(desk.voices.isEmpty, "neither the next song nor the next clip")
            XCTAssertEqual(desk.held, .none)
        }
    }

    /// They asked for clips, not for a loud feed: the songs between them go by the side
    /// switch, and every clip is heard over it, until a tap says no.
    func testAfterATapEveryClipIsHeardAndTheSongsGoByTheSideSwitch() {
        var desk = tapped(muted: false)
        XCTAssertEqual(desk.held, .playback)
        desk.showClip(nil)
        desk.showSong(second)
        run(&desk, 4)
        XCTAssertEqual(desk.held, .ambient)
        XCTAssertEqual(desk.gain(of: .song(second)), 1)

        desk.showClip("next")
        desk.clipLoaded("next", hasSound: true)
        run(&desk, 1)
        XCTAssertEqual(desk.gain(of: .clip("next")), 1, "later clips stay on")
        XCTAssertEqual(desk.held, .playback)
        desk.tapClip()
        run(&desk, 4)
        XCTAssertFalse(desk.isClipHeard, "one tap, and it is silent")
        XCTAssertEqual(desk.held, .ambient)
        XCTAssertEqual(desk.gain(of: .song(second)), 1)

        desk.showClip("third")
        desk.clipLoaded("third", hasSound: true)
        run(&desk, 1)
        XCTAssertFalse(desk.isClipHeard, "and so are those after it")
        desk.tapClip()
        run(&desk, 1)
        XCTAssertEqual(desk.held, .playback, "one tap, and it is heard")
        XCTAssertEqual(desk.gain(of: .clip("third")), 1)
    }

    /// On a silent phone the song of the page before may not be heard for a moment only
    /// because the next page has a clip.
    func testASongIsGoneBeforeAClipIsHeardOverTheSideSwitch() {
        var desk = tapped(muted: false)
        desk.showClip(nil)
        desk.showSong(second)
        run(&desk, 4)
        XCTAssertEqual(desk.gain(of: .song(second)), 1)
        desk.showClip("next")
        desk.clipLoaded("next", hasSound: true)
        for _ in 0..<50 {
            run(&desk, 0.02)
            if desk.held == .playback {
                XCTAssertEqual(desk.gain(of: .song(second)), 0)
            }
        }
        XCTAssertEqual(desk.gain(of: .clip("next")), 1)

        // Turned up here, it is the clip that is turned up.
        desk.volumeWentUp()
        desk.showClip(nil)
        run(&desk, 4)
        XCTAssertEqual(desk.held, .ambient)
    }

    func testMusicThatBeginsAfterATappedClipIsLeftAlone() {
        // From Control Center: the app is never really left.
        func start(_ desk: inout SoundDesk) {
            desk.glance()
            desk.anotherApp(isPlaying: true)
            desk.enter(awayFor: 0, anotherAppIsPlaying: false)
        }
        var desk = tapped(muted: false)
        desk.showClip(nil)
        desk.showSong(second)
        run(&desk, 2)
        start(&desk)
        run(&desk, 1)
        desk.showClip("next")
        desk.clipLoaded("next", hasSound: true)
        run(&desk, 2)
        XCTAssertFalse(desk.isClipHeard)
        XCTAssertTrue(desk.voices.isEmpty)
        XCTAssertEqual(desk.held, .ambient, "nobody is turned down")
        desk.tapClip()
        run(&desk, 1)
        XCTAssertEqual(desk.held, .overOthers, "until somebody asks")
        XCTAssertEqual(desk.gain(of: .clip("next")), 1)

        // The clip that is being heard goes on.
        desk = tapped(muted: false)
        start(&desk)
        run(&desk, 2)
        XCTAssertEqual(desk.gain(of: .clip("clip")), 1)
        XCTAssertEqual(desk.held, .overOthers)
    }

    /// On the wall of loved posts nothing plays and no session is held, so nobody says
    /// that their music has begun. It is found out when the next clip asks for one.
    func testMusicThatBeginsOnTheSilentWallIsLeftAlone() {
        func afterTheWall(_ desk: SoundDesk, busy: Bool) -> SoundDesk {
            var desk = desk
            desk.showClip(nil)
            desk.showSong(nil)
            run(&desk, 2)
            XCTAssertEqual(desk.held, .none)
            desk.showSong(second)
            desk.showClip("next")
            desk.clipLoaded("next", hasSound: true)
            run(&desk, 3, busy: busy)
            return desk
        }
        var desk = afterTheWall(tapped(muted: false), busy: true)
        XCTAssertFalse(desk.isClipHeard)
        XCTAssertTrue(desk.voices.isEmpty)
        XCTAssertEqual(desk.held, .ambient, "nobody is turned down")
        desk.tapClip()
        run(&desk, 1, busy: true)
        XCTAssertEqual(desk.held, .overOthers, "until somebody asks")
        XCTAssertEqual(desk.gain(of: .clip("next")), 1)

        desk = afterTheWall(tapped(muted: false), busy: false)
        XCTAssertEqual(desk.gain(of: .clip("next")), 1, "nothing began")
        desk = afterTheWall(tapped(muted: false, busy: true), busy: true)
        XCTAssertEqual(desk.gain(of: .clip("next")), 1, "it played before the tap")

        // The first tap of all, on a page without a song. It played before that one too.
        desk = onClip()
        XCTAssertEqual(desk.held, .none)
        desk.tapClip()
        run(&desk, 1, busy: true)
        XCTAssertEqual(desk.gain(of: .clip("clip")), 1)
        desk.showClip("next")
        desk.clipLoaded("next", hasSound: true)
        run(&desk, 1, busy: true)
        XCTAssertEqual(desk.gain(of: .clip("next")), 1)
    }

    /// They put their own music on while a clip was heard, the tapped one or one after it.
    /// That one goes on, and the ones that follow leave the music alone.
    func testMusicThatBeginsOverAClipIsLeftAloneByTheNextOne() {
        func turnedPage(_ desk: SoundDesk, to id: String, busy: Bool = true) -> SoundDesk {
            var desk = desk
            desk.showClip(id)
            desk.clipLoaded(id, hasSound: true)
            run(&desk, 2, busy: busy)
            return desk
        }
        for (isTapped, interrupts) in [(true, false), (false, false), (true, true), (false, true)] {
            let words = "tapped \(isTapped), interrupted \(interrupts)"
            var desk = tapped(muted: false)
            if !isTapped { desk = turnedPage(desk, to: "next", busy: false) }
            if interrupts {
                desk.glance()
                desk.interrupt()
            }
            desk.anotherApp(isPlaying: true)
            if interrupts {
                desk.enter(awayFor: 0, anotherAppIsPlaying: false)
                desk.interruptionEnded(mayResume: true)
            }
            run(&desk, 2, busy: true)
            XCTAssertTrue(desk.isClipHeard, "it goes on: \(words)")

            var after = turnedPage(turnedPage(desk, to: "after"), to: "later")
            XCTAssertFalse(after.isClipHeard, words)
            XCTAssertEqual(after.held, .ambient, "nobody is turned down: \(words)")
            after.tapClip()
            run(&after, 1, busy: true)
            XCTAssertEqual(after.held, .overOthers, "until somebody asks: \(words)")
            XCTAssertTrue(turnedPage(after, to: "last").isClipHeard, words)

            desk.anotherApp(isPlaying: false)
            run(&desk, 1)
            XCTAssertTrue(turnedPage(desk, to: "after", busy: false).isClipHeard, "it ended: \(words)")
        }
    }

    /// The clip was heard when their music took the sound, or the speaker asked for it.
    func testAClipThatWasHeardIsNotTurnedOffWithItsSession() {
        func heardUnasked() -> SoundDesk {
            var desk = tapped(muted: false)
            desk.showClip("next")
            desk.clipLoaded("next", hasSound: true)
            run(&desk, 1)
            XCTAssertEqual(desk.gain(of: .clip("next")), 1)
            return desk
        }
        var desk = heardUnasked()
        desk.interrupt()
        desk.anotherApp(isPlaying: true)
        desk.interruptionEnded(mayResume: true)
        run(&desk, 2, busy: true)
        XCTAssertEqual(desk.gain(of: .clip("next")), 1)

        desk = heardUnasked()
        desk.mute()
        run(&desk, 1)
        XCTAssertEqual(desk.held, .none)
        desk.turnOn()
        run(&desk, 2, busy: true)
        XCTAssertEqual(desk.gain(of: .clip("next")), 1)
    }

    /// A podcast that stopped for the clip and goes on after it is not one that begins.
    func testAnAppThatComesBackAfterAClipDoesNotTurnTheNextOneOff() {
        var desk = tapped(muted: false, busy: true)
        desk.anotherApp(isPlaying: false)
        run(&desk, 1)
        desk.showClip(nil)
        run(&desk, 0.6)
        XCTAssertEqual(desk.held, .none)
        desk.anotherApp(isPlaying: true)
        run(&desk, 2)
        desk.showClip("next")
        desk.clipLoaded("next", hasSound: true)
        run(&desk, 1)
        XCTAssertEqual(desk.gain(of: .clip("next")), 1)
    }

    /// A call, an alarm, their own music: only what was heard has to stop.
    func testAnInterruptionStopsOnlyAClipThatWasHeard() {
        func interrupted(_ desk: SoundDesk) -> SoundDesk {
            var desk = desk
            desk.glance()
            desk.interrupt()
            desk.anotherApp(isPlaying: true)
            desk.enter(awayFor: 0, anotherAppIsPlaying: false)
            run(&desk, 1)
            XCTAssertTrue(desk.voices.isEmpty)
            return desk
        }
        var loud = onClip(over: first)
        loud.turnOn()
        run(&loud, 1)
        XCTAssertEqual(loud.held, .playback)
        XCTAssertFalse(loud.isClipHeard)
        XCTAssertTrue(interrupted(loud).shouldMove("clip"))
        // Muted after it was tapped, it is silent as well.
        var muted = tapped(muted: false)
        muted.mute()
        XCTAssertTrue(interrupted(muted).shouldMove("clip"))

        for isMuted in [true, false] {
            var heard = interrupted(tapped(muted: isMuted))
            XCTAssertFalse(heard.shouldMove("clip"))
            heard.interrupt()
            XCTAssertFalse(heard.shouldMove("clip"), "told twice")
            heard.tapClip()
            run(&heard, 1)
            XCTAssertTrue(heard.shouldMove("clip"))
            XCTAssertEqual(heard.gain(of: .clip("clip")), 1)
        }
    }

    func testTheSpeakerStaysLoudFromClipToClip() {
        var desk = onClip(over: first)
        desk.turnOn()
        desk.tapClip()
        run(&desk, 1)
        desk.showClip(nil)
        desk.showSong(second)
        run(&desk, 2)
        XCTAssertEqual(desk.held, .playback)
        XCTAssertEqual(desk.gain(of: .song(second)), 1)
        // Tapped after the clip, it is about the feed.
        desk = tapped(muted: true)
        desk.mute()
        desk.turnOn()
        desk.showClip(nil)
        run(&desk, 2)
        XCTAssertFalse(desk.isMuted)
        XCTAssertEqual(desk.held, .playback)
    }

    func testAMutedReaderIsMutedAgainAfterACallOrALongBreak() {
        for mayResume in [true, false] {
            var desk = tapped(muted: true)
            desk.interrupt()
            desk.interruptionEnded(mayResume: mayResume)
            run(&desk, 4)
            XCTAssertTrue(desk.isMuted)
            XCTAssertTrue(desk.voices.isEmpty)
            XCTAssertEqual(desk.held, .none)
            XCTAssertTrue(desk.shouldMove("clip"), "silent, and moving")
        }
        var desk = tapped(muted: true)
        desk.leave()
        run(&desk, 0.1)
        desk.enter(awayFor: 400, anotherAppIsPlaying: false)
        run(&desk, 4)
        XCTAssertTrue(desk.isMuted)
        XCTAssertTrue(desk.voices.isEmpty)

        desk = tapped(muted: true)
        desk.leave()
        run(&desk, 0.1)
        desk.enter(awayFor: 60, anotherAppIsPlaying: false)
        run(&desk, 2)
        XCTAssertEqual(desk.gain(of: .clip("clip")), 1, "a look at a message ends nothing")
        desk.tapClip()
        XCTAssertTrue(desk.isMuted)
    }

    /// Headphones out, and the clip tapped again to hear it all the same.
    func testASecondRequestForAClipDoesNotForgetTheMute() {
        var desk = tapped(muted: true)
        desk.headphonesRemoved()
        desk.tapClip()
        run(&desk, 1)
        XCTAssertEqual(desk.gain(of: .clip("clip")), 1)
        desk.showClip(nil)
        run(&desk, 3)
        XCTAssertTrue(desk.isMuted)
        XCTAssertTrue(desk.voices.isEmpty)

        desk = tapped(muted: false)
        desk.headphonesRemoved()
        desk.tapClip()
        run(&desk, 1)
        desk.showClip(nil)
        run(&desk, 3)
        XCTAssertTrue(desk.voices.isEmpty, "the feed still waits for a tap of its own")
        XCTAssertTrue(desk.isSpeakerOff)
    }

    func testHeadphonesPulledOutOnTheSilentWallWaitForATap() {
        for isLoud in [true, false] {
            var desk = playing(first)
            if isLoud { desk.turnOn() }
            desk.showSong(nil)
            run(&desk, 3)
            XCTAssertTrue(desk.voices.isEmpty)
            desk.headphonesRemoved()
            desk.showSong(second)
            run(&desk, 3)
            XCTAssertTrue(desk.voices.isEmpty)
            XCTAssertTrue(desk.isSpeakerOff)
            desk.turnOn()
            run(&desk, 3)
            XCTAssertEqual(desk.gain(of: .song(second)), 1)
        }
    }

    // MARK: The volume buttons

    func testTurningTheVolumeUpIsHeardOverTheSideSwitch() {
        var desk = playing(first)
        XCTAssertEqual(desk.held, .ambient)
        desk.volumeWentUp()
        for _ in 0..<50 {
            run(&desk, 0.02)
            XCTAssertEqual(desk.gain(of: .song(first)), 1, "where it was audible nothing changes")
        }
        XCTAssertEqual(desk.held, .playback)
        desk.showSong(second)
        run(&desk, 3)
        XCTAssertEqual(desk.held, .playback)
        // Like the speaker: not for ever.
        desk.leave()
        run(&desk, 0.1)
        desk.enter(awayFor: 400, anotherAppIsPlaying: false)
        run(&desk, 3)
        XCTAssertEqual(desk.held, .ambient)
    }

    func testTurningTheVolumeUpIsNotAlwaysMeantForManstu() {
        func check(_ name: String, _ desk: SoundDesk, then change: (inout SoundDesk) -> Void) {
            var (desk, same) = (desk, desk)
            desk.volumeWentUp()
            change(&desk)
            change(&same)
            run(&desk, 4)
            run(&same, 4)
            XCTAssertEqual(desk.held, same.held, name)
            XCTAssertEqual(desk.voices, same.voices, name)
            XCTAssertEqual(desk.isMuted, same.isMuted, name)
        }
        var desk = SoundDesk()
        desk.restore(isMuted: true)
        desk.showSong(first)
        check("muted", desk) { _ in }
        check("a clip in a muted feed", tapped(muted: true)) { $0.showClip(nil) }
        check("a clip in a feed on silent", tapped(muted: false)) { $0.showClip(nil) }
        desk = playing(first)
        desk.anotherApp(isPlaying: true)
        check("a podcast", desk) { _ in }
        desk = playing(first)
        desk.interrupt()
        check("a call", desk) { $0.interruptionEnded(mayResume: true) }
        desk = playing(first)
        desk.headphonesRemoved()
        check("headphones out", desk) { _ in }
        desk = SoundDesk()
        check("nothing to hear yet", desk) { [first] in $0.showSong(first) }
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
}
