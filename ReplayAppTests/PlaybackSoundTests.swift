import AVFoundation
import SwiftUI
import XCTest
@testable import Replay

/// The real controller and its real clock, over players that only take notes.
@MainActor
final class PlaybackSoundTests: XCTestCase {
    private final class FakeSong: SongPlaying {
        var volume: Float = 0
        var currentTime: TimeInterval
        private(set) var isPlaying = false
        init(at time: TimeInterval) { currentTime = time }
        func play() -> Bool {
            isPlaying = true
            return true
        }
        func stop() { isPlaying = false }
    }

    private actor FakeSession: AudioSessionHolding {
        private(set) var log: [String] = []
        private var isBusy = false
        func setBusy(_ busy: Bool) { isBusy = busy }
        func take(_ session: SoundDesk.Session) -> Bool {
            log.append("take \(session)")
            return true
        }
        func release() { log.append("release") }
        func isAnotherAppPlaying() -> Bool { isBusy }
        private var loudness = OutputVolume(level: 0.5, output: ["speaker"])
        func turn(to level: Float, on output: String = "speaker") {
            loudness = OutputVolume(level: level, output: [output])
        }
        func volume() -> OutputVolume { loudness }
        func wasTakenAway() { log.append("lost") }
        func prepareForSilentPlayback() { log.append("quiet") }
    }

    private let session = FakeSession()
    private var opened: [(url: URL, song: FakeSong)] = []
    private let first = URL(filePath: "/first.m4a")
    private let second = URL(filePath: "/second.m4a")

    private var openingTakes = 0
    /// Files that are damaged or gone.
    private var broken: Set<URL> = []
    private var output = AVAudioSession.Port.builtInSpeaker

    private func makeController(onScreen: Bool = true) -> PlaybackController {
        let playback = PlaybackController(
            photoLibrary: PhotoLibraryAdapter(),
            session: session,
            openSong: { url, time in
                await self.wait(self.openingTakes)
                if self.broken.contains(url) { return nil }
                let song = FakeSong(at: time)
                self.opened.append((url, song))
                return song
            },
            outputs: { [self.output] }
        )
        if onScreen { playback.enter() }
        return playback
    }

    private func wait(_ milliseconds: Int) async {
        try? await Task.sleep(for: .milliseconds(milliseconds))
    }

    private func post(_ name: Notification.Name, _ info: [String: UInt]) {
        NotificationCenter.default.post(name: name, object: nil, userInfo: info)
    }

    func testMadeAndMutedItNeverTouchesTheSession() async {
        let playback = makeController()
        playback.restore(isMuted: true)
        playback.transitionMusic(to: first)
        await wait(600)
        let log = await session.log
        XCTAssertEqual(log, [])
        XCTAssertTrue(opened.isEmpty, "a muted feed does not even open the song")
    }

    /// The system may open the app unseen, to work on the library.
    func testNothingPlaysBeforeTheAppIsOnScreen() async {
        let playback = makeController(onScreen: false)
        playback.transitionMusic(to: first)
        await wait(600)
        let log = await session.log
        XCTAssertEqual(log, [])
        XCTAssertTrue(opened.isEmpty)
        playback.enter()
        await wait(400)
        XCTAssertEqual(opened.last?.song.isPlaying, true)
    }

    /// Opening a song wakes the session, so one that opens too late to be
    /// wanted has to be followed by giving it back.
    func testMutingWhileASongOpensLeavesNothingHeld() async {
        openingTakes = 500
        let playback = makeController()
        playback.transitionMusic(to: first)
        await wait(400)
        playback.setMuted(true)
        await wait(100)
        var log = await session.log
        XCTAssertEqual(log, ["take ambient", "release"])
        await wait(500)
        XCTAssertEqual(opened.last?.song.isPlaying, false)
        log = await session.log
        XCTAssertEqual(log, ["take ambient", "release", "release"])
    }

    func testEveryChangeOfMuteIsReportedOnce() {
        let playback = makeController()
        var reported: [Bool] = []
        playback.muteDidChange = { reported.append($0) }
        playback.setMuted(true)
        playback.setMuted(true)
        playback.toggleSpeaker()
        XCTAssertEqual(reported, [true, false])
    }

    /// What is stored is the reader's lasting choice, also if the app ends right now.
    func testListeningToOneClipIsNotStoredAsUnmuting() async {
        let playback = makeController()
        playback.restore(isMuted: true)
        var reported: [Bool] = []
        playback.muteDidChange = { reported.append($0) }
        await playback.putClipForTesting(AVPlayer(), id: "clip")
        playback.toggleClipSound()
        XCTAssertTrue(playback.isClipHeard)
        XCTAssertFalse(playback.isSpeakerOff)
        XCTAssertTrue(playback.isMuted)
        XCTAssertEqual(reported, [])
        playback.toggleSpeaker()
        XCTAssertFalse(playback.isClipHeard)
        playback.toggleSpeaker()
        XCTAssertFalse(playback.isMuted)
        XCTAssertEqual(reported, [false])
    }

    /// The switch in Settings stands on while a clip is heard that was tapped in a muted feed.
    /// Whoever turns it off wants silence, and the feed stays muted.
    func testTheSwitchInSettingsSilencesATappedClip() async {
        let model = AppModel(photoLibrary: PhotoLibraryAdapter())
        let playback = model.playback
        playback.enter()
        defer { playback.stop() }
        playback.restore(isMuted: true)
        await playback.putClipForTesting(AVPlayer(), id: "clip")
        playback.toggleClipSound()
        XCTAssertTrue(playback.isClipHeard)
        model.setMuted(true)
        XCTAssertFalse(playback.isClipHeard)
        XCTAssertTrue(playback.isMuted)
    }

    func testMuteWinsOverATransitionInFlight() async {
        let playback = makeController()
        playback.transitionMusic(to: first)
        await wait(800)
        playback.transitionMusic(to: second)
        // Both can be heard for a tenth of a second and a little more.
        var isFading = false
        for _ in 0..<200 where !isFading {
            await wait(5)
            isFading = opened.count == 2 && opened.allSatisfy { $0.song.volume > 0 }
        }
        XCTAssertTrue(isFading)

        playback.setMuted(true)

        XCTAssertTrue(opened.allSatisfy { $0.song.volume == 0 && !$0.song.isPlaying })
        await wait(2_000)
        XCTAssertTrue(opened.allSatisfy { $0.song.volume == 0 && !$0.song.isPlaying })
        let log = await session.log
        XCTAssertEqual(log, ["take ambient", "release"])
    }

    /// The files are not equally loud, so each is turned down by what the manifest
    /// says. `SongLoudnessTests` listens to whether those numbers are right.
    func testEverySongPlaysAsLoudAsTheManifestSays() async throws {
        struct Manifest: Decodable {
            struct Track: Decodable {
                let id: String
                let gainDB: Float
            }
            let tracks: [Track]
        }
        let place = try XCTUnwrap(
            Bundle.main.url(forResource: "manifest", withExtension: "json", subdirectory: "Music")
                ?? Bundle.main.url(forResource: "manifest", withExtension: "json")
        )
        let tracks = try JSONDecoder().decode(Manifest.self, from: Data(contentsOf: place)).tracks
        let songs = try MusicLibrary.load()
        let playback = makeController()
        for track in [
            try XCTUnwrap(tracks.min { $0.gainDB < $1.gainDB }),
            try XCTUnwrap(tracks.max { $0.gainDB < $1.gainDB }),
        ] {
            let url = try XCTUnwrap(songs.song(id: track.id)).url
            playback.transitionMusic(to: url)
            let loudness = pow(10, track.gainDB / 20)
            try await until {
                self.opened.last?.url == url
                    && self.opened.last?.song.volume ?? 0 >= loudness - 0.001
            }
            await wait(300)
            XCTAssertEqual(try XCTUnwrap(opened.last).song.volume, loudness, accuracy: 0.001)
        }
        XCTAssertEqual(opened.count, 2)

        // A song the reader brought has no number there, whatever it is called.
        let name = try XCTUnwrap(opened.last).url.lastPathComponent
        playback.transitionMusic(to: URL(filePath: "/own/\(name)"))
        try await until {
            self.opened.count == 3 && abs((self.opened.last?.song.volume ?? 0) - 0.501) < 0.001
        }
    }

    /// A song the reader brought comes out as loud as the app's. A number that arrives
    /// while it plays is not heard before the song begins again.
    func testAnOwnSongIsAsLoudAsTheAppsFromTheNextTimeOn() async throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        PhoneState.tell(["REPLAY_HEAT": "nominal", "REPLAY_LOW_POWER": "0"])
        defer {
            PhoneState.tell()
            try? FileManager.default.removeItem(at: folder)
        }
        let own = folder.appending(path: "own.wav")
        try SongLoudnessTests.write(0.5, to: own)
        let loudness = try XCTUnwrap(SongRuler.loudness(of: own))
        let playback = makeController()
        playback.transitionMusic(to: own)
        try await until { abs((self.opened.last?.song.volume ?? 0) - 0.501) < 0.001 }
        await OwnSongNumbers(file: folder.appending(path: "numbers.bin")).measure([own])
        await playback.volumeChanged()
        playback.coverClip(false)
        XCTAssertEqual(try XCTUnwrap(opened.last).song.volume, 0.501, accuracy: 0.001)

        playback.transitionMusic(to: first)
        try await until { self.opened.count == 2 && self.opened.first?.song.isPlaying == false }
        playback.transitionMusic(to: own)
        try await until { self.opened.count == 3 && self.opened[1].song.isPlaying == false }
        await wait(500)
        let volume = try XCTUnwrap(opened.last).song.volume
        XCTAssertEqual(loudness + 20 * log10(Double(volume)), -17.5, accuracy: 0.5)
    }

    /// The best part of a song is where it begins, and few songs go round many posts.
    func testEveryPageStartsItsSongFromTheBeginning() async throws {
        let playback = makeController()
        playback.transitionMusic(to: first)
        await wait(500)
        try XCTUnwrap(opened.first).song.currentTime = 31
        playback.transitionMusic(to: second)
        await wait(1_000)
        playback.transitionMusic(to: first)
        await wait(500)
        XCTAssertEqual(opened.map(\.url), [first, second, first])
        XCTAssertEqual(opened.last?.song.currentTime, 0)
    }

    /// On the same page it goes on, after a mute as after anything else.
    func testASongThatHadToStopGoesOnWhereItWas() async throws {
        let playback = makeController()
        playback.transitionMusic(to: first)
        await wait(500)
        try XCTUnwrap(opened.first).song.currentTime = 31
        playback.setMuted(true)
        await wait(600)
        playback.setMuted(false)
        await wait(600)
        XCTAssertEqual(opened.map(\.url), [first, first])
        XCTAssertEqual(opened.last?.song.currentTime, 31)
        // Muted here, and heard again only after the page was left and opened again.
        try XCTUnwrap(opened.last).song.currentTime = 40
        playback.setMuted(true)
        await wait(600)
        playback.transitionMusic(to: second)
        playback.transitionMusic(to: first)
        playback.setMuted(false)
        await wait(600)
        XCTAssertEqual(opened.last?.song.currentTime, 0)
    }

    func testTheSystemsNotificationsReachTheDesk() async throws {
        let playback = makeController()
        playback.transitionMusic(to: first)
        await wait(600)
        let song = try XCTUnwrap(opened.first).song
        XCTAssertTrue(song.isPlaying)

        post(AVAudioSession.interruptionNotification, [
            AVAudioSessionInterruptionTypeKey:
                AVAudioSession.InterruptionType.began.rawValue,
        ])
        XCTAssertFalse(song.isPlaying)
        XCTAssertTrue(playback.isSpeakerOff)
        post(AVAudioSession.interruptionNotification, [
            AVAudioSessionInterruptionTypeKey:
                AVAudioSession.InterruptionType.ended.rawValue,
            AVAudioSessionInterruptionOptionKey:
                AVAudioSession.InterruptionOptions.shouldResume.rawValue,
        ])
        await wait(600)
        XCTAssertEqual(opened.count, 2)
        XCTAssertEqual(opened.last?.song.isPlaying, true)

        post(AVAudioSession.silenceSecondaryAudioHintNotification, [
            AVAudioSessionSilenceSecondaryAudioHintTypeKey:
                AVAudioSession.SilenceSecondaryAudioHintType.begin.rawValue,
        ])
        await wait(700)
        XCTAssertEqual(opened.last?.song.isPlaying, false)
        post(AVAudioSession.silenceSecondaryAudioHintNotification, [
            AVAudioSessionSilenceSecondaryAudioHintTypeKey:
                AVAudioSession.SilenceSecondaryAudioHintType.end.rawValue,
        ])
        await wait(500)
        XCTAssertEqual(opened.last?.song.isPlaying, false, "they asked for nothing")
        XCTAssertTrue(playback.isSpeakerOff)
        playback.toggleSpeaker()
        await wait(500)
        XCTAssertEqual(opened.last?.song.isPlaying, true)

        post(AVAudioSession.routeChangeNotification, [
            AVAudioSessionRouteChangeReasonKey:
                AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue,
        ])
        XCTAssertEqual(opened.last?.song.isPlaying, false)
        let count = opened.count
        await wait(600)
        XCTAssertEqual(opened.count, count)
        playback.toggleSpeaker()
        await wait(500)
        XCTAssertEqual(opened.last?.song.isPlaying, true)
        let log = await session.log
        XCTAssertEqual(log.last, "take playback")
    }

    /// The one thing somebody on silent does to hear more that an app is told of.
    func testTurningTheVolumeUpAsksForSound() async {
        let playback = makeController()
        func turn(to level: Float, on output: String = "speaker") async {
            await session.turn(to: level, on: output)
            await playback.volumeChanged()
            await wait(200)
        }
        // Not this app's sound yet. What the system says then may be old.
        await turn(to: 0.6)
        playback.transitionMusic(to: first)
        await wait(500)
        await turn(to: 0.6)
        await turn(to: 0.3)
        await turn(to: 0.9, on: "headphones")
        await turn(to: 0.4)
        var log = await session.log
        XCTAssertEqual(log, ["take ambient"], "nobody has turned anything up")
        await turn(to: 0.45)
        log = await session.log
        XCTAssertEqual(log, ["take ambient", "take playback"])
        XCTAssertEqual(opened.count, 1, "the song goes on")
        XCTAssertFalse(playback.isSpeakerOff)
    }

    /// The first song eases in after the wait. From then on a song is there at once,
    /// and one that had to stop comes back gently.
    func testASongIsThereAtOnceOnTheNextPage() async throws {
        let playback = makeController()
        playback.transitionMusic(to: first)
        try await until { self.opened.first?.song.isPlaying == true }
        await wait(400)
        XCTAssertLessThan(opened[0].song.volume, 0.4)
        playback.transitionMusic(to: second)
        try await until { self.opened.last?.song.isPlaying == true && self.opened.count == 2 }
        await wait(500)
        XCTAssertEqual(opened[1].song.volume, 0.501, accuracy: 0.001, "nobody has measured it")
        XCTAssertFalse(opened[0].song.isPlaying)
        opened[1].song.currentTime = 12
        playback.setMuted(true)
        await wait(100)
        playback.setMuted(false)
        try await until { self.opened.last?.song.isPlaying == true && self.opened.count == 3 }
        await wait(400)
        XCTAssertLessThan(opened[2].song.volume, 0.4)
    }

    func testTheSpeakerIsHeardInsteadOfWhateverElsePlays() async {
        await session.setBusy(true)
        let playback = makeController()
        playback.transitionMusic(to: first)
        await wait(600)
        XCTAssertTrue(opened.isEmpty, "what they put on themselves goes first")
        playback.toggleSpeaker()
        await wait(600)
        XCTAssertEqual(opened.last?.song.isPlaying, true)
        let log = await session.log
        XCTAssertEqual(log, ["take ambient", "take playback"])
    }

    /// The model says when Loved is open.
    func testThePlayerKnowsThatLovedIsOpen() {
        let model = AppModel(photoLibrary: PhotoLibraryAdapter())
        func isOpen() -> Bool? {
            Mirror(reflecting: model.playback).children.first { $0.label == "desk" || $0.label == "_desk" }
                .flatMap { $0.value as? SoundDesk }?.lovedIsOpen
        }
        XCTAssertEqual(isOpen(), false)
        model.lovedShelf = []
        XCTAssertEqual(isOpen(), true)
        model.lovedShelf = nil
        XCTAssertEqual(isOpen(), false)
    }

    /// Nobody says that music has begun to an app that holds no session.
    func testMusicPutOnInSilenceIsNotTurnedDownForTheNextClip() async throws {
        let playback = makeController()
        await playback.putClipForTesting(AVPlayer(), id: "clip")
        playback.toggleClipSound()
        await wait(600)
        await playback.putClipForTesting(AVPlayer(), id: "photograph")
        playback.dropClipForTesting("photograph")
        var log: [String] = []
        for _ in 0..<100 where log.last != "release" {
            await wait(50)
            log = await session.log
        }
        XCTAssertEqual(log, ["quiet", "take playback", "quiet", "release"])
        await session.setBusy(true)
        await playback.putClipForTesting(AVPlayer(), id: "next")
        await wait(600)
        XCTAssertFalse(playback.isClipHeard)
        log = await session.log
        XCTAssertEqual(log.last, "quiet", "no session that turns them down")
        playback.toggleClipSound()
        await wait(600)
        XCTAssertTrue(playback.isClipHeard)
        log = await session.log
        XCTAssertEqual(log.last, "take overOthers")
    }

    /// The headphones come out while the app is away, over a clip that nobody had tapped.
    /// Minutes later a tap on it is heard where the side switch allows it, and the next day
    /// it is a tap like any other.
    func testHeadphonesThatCameOutInALongBreakDoNotSpoilTheTap() async throws {
        for (seconds, wanted) in [(60, "take ambient"), (600, "take playback")] {
            output = .headphones
            let playback = makeController()
            playback.setMuted(false)
            playback.transitionMusic(to: first)
            await playback.putClipForTesting(AVPlayer(), id: "clip")
            await wait(600)
            playback.leave()
            await wait(300)
            output = .builtInSpeaker
            playback.now = { .now + .seconds(seconds) }
            playback.enter()
            await wait(900)
            XCTAssertNil(playback.songHeard, "nothing aloud unasked")
            playback.toggleClipSound()
            await wait(900)
            XCTAssertTrue(playback.isClipHeard)
            let log = await session.log
            XCTAssertEqual(log.last { $0.hasPrefix("take") }, wanted, "\(seconds) s")
        }
    }

    func testComingBackAsksWhoIsPlayingFirst() async {
        let playback = makeController()
        playback.setMuted(false)
        playback.transitionMusic(to: first)
        await wait(600)
        playback.leave()
        XCTAssertEqual(opened.last?.song.isPlaying, false)
        await wait(100)
        await session.setBusy(true)
        playback.enter()
        // A machine that is busy takes its time.
        var log = await session.log
        for _ in 0..<100 where log.count < 3 {
            await wait(50)
            log = await session.log
        }
        await wait(400)
        log = await session.log
        XCTAssertEqual(log, ["take playback", "release", "take ambient"])
        XCTAssertEqual(opened.count, 1)
    }

    /// An app that sleeps may never be told that the headphones came off.
    func testWhatOnePersonHeardIsNotPlayedToTheRoomOnReturn() async throws {
        for (before, after, isHeard) in [
            (AVAudioSession.Port.headphones, .builtInSpeaker, false),
            (.bluetoothA2DP, .builtInSpeaker, false),
            (.headphones, .headphones, true),
            (.builtInSpeaker, .builtInSpeaker, true),
            (.builtInSpeaker, .headphones, true),
        ] as [(AVAudioSession.Port, AVAudioSession.Port, Bool)] {
            opened = []
            output = before
            let playback = makeController()
            playback.setMuted(false)
            playback.transitionMusic(to: first)
            try await until { self.opened.last?.song.isPlaying == true }
            playback.leave()
            await wait(200)
            output = after
            playback.enter()
            if isHeard {
                try await until { self.opened.count == 2 && self.opened[1].song.isPlaying }
                XCTAssertFalse(playback.isSpeakerOff)
                continue
            }
            await wait(1_200)
            XCTAssertEqual(opened.count, 1, "\(before)")
            XCTAssertTrue(playback.isSpeakerOff)
            XCTAssertFalse(playback.isMuted, "their choice is another matter")
            playback.toggleSpeaker()
            try await until { self.opened.count == 2 && self.opened[1].song.isPlaying }
        }
    }

    /// The tap that asks for sound is never the one that is refused.
    func testATapForSoundAfterComingBackWithoutHeadphonesIsHeard() async throws {
        output = .headphones
        let playback = makeController()
        playback.restore(isMuted: true)
        playback.transitionMusic(to: first)
        await wait(100)
        playback.leave()
        output = .builtInSpeaker
        playback.enter()
        await wait(500)
        XCTAssertTrue(opened.isEmpty)
        playback.toggleSpeaker()
        try await until { self.opened.last?.song.isPlaying == true }
        XCTAssertFalse(playback.isSpeakerOff)
    }

    /// Its file is damaged or gone: another one plays at once and goes on when the app comes
    /// back. The first is tried again when a page asks for it.
    func testASongThatDoesNotOpenIsReplacedAndTriedAgain() async throws {
        broken = [first]
        let playback = makeController()
        playback.songOfThePage = { [unowned playback, first, second] in
            [playback.songWanted, first, second].compactMap(\.self)
                .first { !playback.unplayableSongs.contains($0) }
        }
        playback.transitionMusic(to: first)
        try await until { self.opened.last?.song.isPlaying == true }
        XCTAssertEqual(opened.map(\.url), [second])
        XCTAssertFalse(playback.isSpeakerOff)

        broken = []
        playback.leave()
        await wait(200)
        playback.enter()
        try await until { playback.unplayableSongs.isEmpty }
        await wait(500)
        XCTAssertEqual(playback.songWanted, second)
        XCTAssertFalse(opened.contains { $0.url == first && $0.song.isPlaying })
        playback.transitionMusic(to: first)
        try await until { self.opened.last?.url == self.first && self.opened.last?.song.isPlaying == true }

        // Every one is broken: it is tried once and not without end.
        broken = [first, second]
        playback.transitionMusic(to: nil)
        await wait(800)
        playback.transitionMusic(to: second)
        await wait(1_500)
        XCTAssertEqual(playback.unplayableSongs, [first, second])

        // Neither opens when the app comes back, and nobody is offered them.
        playback.leave()
        await wait(200)
        playback.enter()
        await wait(500)
        XCTAssertEqual(playback.unplayableSongs, [first, second])
    }

    /// Lying on a table, the phone locks on a clip as it does on a photograph.
    func testAClipKeepsTheScreenAwakeOnlyWhileItIsNew() async throws {
        let playback = makeController()
        let player = AVPlayer(playerItem: AVPlayerItem(asset: AVMutableComposition()))
        await playback.putClipForTesting(player, id: "clip")
        XCTAssertTrue(player.preventsDisplaySleepDuringVideoPlayback)
        NotificationCenter.default.post(
            name: AVPlayerItem.didPlayToEndTimeNotification, object: AVPlayerItem(asset: AVMutableComposition())
        )
        XCTAssertTrue(player.preventsDisplaySleepDuringVideoPlayback, "another clip")
        NotificationCenter.default.post(
            name: AVPlayerItem.didPlayToEndTimeNotification, object: player.currentItem
        )
        XCTAssertFalse(player.preventsDisplaySleepDuringVideoPlayback)
        // Another page of the same post asks for its clips again.
        playback.prepareVideos(currentAssetID: "clip", nextAssetID: nil)
        XCTAssertFalse(player.preventsDisplaySleepDuringVideoPlayback)
        // Left and opened again it is new.
        playback.suspendVideoPlayback()
        playback.prepareVideos(currentAssetID: "clip", nextAssetID: nil)
        XCTAssertTrue(player.preventsDisplaySleepDuringVideoPlayback)
    }

    /// A photograph is looked at for as long as its song is heard, but nobody looks at one for
    /// minutes.
    func testASongKeepsTheScreenAwakeForAWhile() async throws {
        let model = AppModel(photoLibrary: PhotoLibraryAdapter())
        XCTAssertFalse(model.needsScreen)
        let listening = Task {
            await model.listen(to: .init(song: first, post: nil, page: nil), for: .milliseconds(400))
        }
        await wait(100)
        XCTAssertTrue(model.needsScreen)
        model.isSceneActive = false
        XCTAssertFalse(model.needsScreen, "nobody is there")
        model.isSceneActive = true
        await listening.value
        XCTAssertFalse(model.needsScreen)
        await model.listen(to: nil)
        XCTAssertFalse(model.needsScreen)
    }

    /// The song goes on behind the last post, and nobody says that it is heard when they are
    /// back at its photograph.
    func testTheSongKeepsTheScreenAwakeAfterThePageBehindTheLastPost() async throws {
        let model = AppModel(photoLibrary: PhotoLibraryAdapter())
        model.isListenedTo = true
        let scene = try XCTUnwrap(PageSnapshot.scene), screen = UIApplication.shared
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(
            rootView: LoadingMorePageView().environment(model)
        )
        window.isHidden = false
        defer {
            window.isHidden = true
            screen.isIdleTimerDisabled = false
        }
        await wait(1_500)
        XCTAssertTrue(screen.isIdleTimerDisabled)
        window.rootViewController = UIViewController()
        await wait(500)
        XCTAssertTrue(screen.isIdleTimerDisabled, "the song is still heard")
    }

    /// The system's audio process died and took every player with it.
    func testAfterTheSystemStartsItsAudioAgainTheSongIsOpenedAgain() async throws {
        let playback = makeController()
        playback.transitionMusic(to: first)
        await wait(600)
        XCTAssertEqual(opened.count, 1)
        post(AVAudioSession.mediaServicesWereResetNotification, [:])
        await wait(600)
        XCTAssertEqual(opened.map(\.url), [first, first])
        XCTAssertEqual(opened.last?.song.isPlaying, true)
        let log = await session.log
        XCTAssertEqual(log.filter { $0 == "lost" }.count, 1)
        XCTAssertEqual(log.last, "take ambient")
    }

    /// The other part they replace: a song off the disk.
    func testARealSongOpensSilentWhereItWasLeft() async throws {
        guard await Loudspeaker.works else { throw XCTSkip("no sound starts on this machine") }
        let songs = try MusicLibrary.load()
        let url = try XCTUnwrap(songs.tracks.lazy.compactMap { songs.song(id: $0.id)?.url }.first)
        let opened = await SongFile.open(url, at: 20)
        let song = try XCTUnwrap(opened)
        XCTAssertEqual(song.volume, 0)
        XCTAssertEqual(song.currentTime, 20, accuracy: 0.5)
        XCTAssertTrue(song.play())
        await wait(500)
        XCTAssertGreaterThan(song.currentTime, 20)
        XCTAssertLessThan(song.currentTime, 25)
        song.stop()
        let missing = await SongFile.open(URL(filePath: "/none.m4a"), at: 0)
        XCTAssertNil(missing)
    }

    /// The one part the other tests replace: what the system is really told.
    func testEachSessionIsTheCategoryItPromises() async {
        let system = SystemAudioSession()
        let shared = AVAudioSession.sharedInstance()
        await system.prepareForSilentPlayback()
        XCTAssertEqual(shared.category, .ambient, "silent clips disturb nobody")
        let isLoud = await system.take(.playback)
        XCTAssertTrue(isLoud)
        XCTAssertEqual(shared.category, .playback, "heard over the side switch")
        XCTAssertFalse(shared.categoryOptions.contains(.mixWithOthers))
        await system.prepareForSilentPlayback()
        XCTAssertEqual(
            shared.category, .playback,
            "a page with a clip does not take back the sound the reader asked for"
        )
        await system.release()
        XCTAssertEqual(shared.category, .ambient)
        let isQuiet = await system.take(.ambient)
        XCTAssertTrue(isQuiet)
        XCTAssertEqual(shared.category, .ambient)

        let isOver = await system.take(.overOthers)
        XCTAssertTrue(isOver)
        XCTAssertEqual(shared.category, .playback)
        XCTAssertTrue(shared.categoryOptions.contains(.duckOthers), "theirs plays on, quieter")
        _ = await system.take(.playback)
        XCTAssertFalse(shared.categoryOptions.contains(.duckOthers))
        await system.release()

        _ = await system.take(.playback)
        await system.wasTakenAway()
        await system.prepareForSilentPlayback()
        XCTAssertEqual(shared.category, .ambient, "lost to a call, then muted")
    }

    /// A silent clip must not count as this app playing audio.
    func testASilentClipHasItsSoundtrackSwitchedOff() async throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).mov")
        defer { try? FileManager.default.removeItem(at: url) }
        try await ShareExportTests.makeClip(at: url)
        let playback = makeController()
        let player = AVPlayer(url: url)
        // It is two seconds long, and this goes on for longer.
        player.actionAtItemEnd = .none
        await playback.putClipForTesting(player, id: "clip")
        try await until { self.soundtracks(of: player) == [false] }
        XCTAssertNotEqual(player.timeControlStatus, .paused)
        XCTAssertEqual(player.volume, 0)

        playback.toggleClipSound()
        try await until { self.soundtracks(of: player) == [true] }
        await wait(700)
        XCTAssertEqual(player.volume, 1, accuracy: 0.001)

        playback.setMuted(true)
        XCTAssertEqual(player.volume, 0)
        XCTAssertEqual(soundtracks(of: player), [false])
        XCTAssertNotEqual(player.timeControlStatus, .paused, "silent, still moving")
        playback.coverClip(true)
        XCTAssertEqual(player.timeControlStatus, .paused)
    }

    /// A call or an alarm: the film goes on, and it may not take the sound back for that.
    func testASilentClipGoesOnThroughAnInterruption() async throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).mov")
        defer { try? FileManager.default.removeItem(at: url) }
        try await ShareExportTests.makeClip(at: url)
        let playback = makeController()
        let player = AVPlayer(url: url)
        player.actionAtItemEnd = .none
        await playback.putClipForTesting(player, id: "clip")
        try await until { self.soundtracks(of: player) == [false] }
        playback.setMuted(false)
        playback.transitionMusic(to: first)
        try await until { self.opened.last?.song.isPlaying == true }

        // The system stops every player before it says so.
        player.pause()
        post(AVAudioSession.interruptionNotification, [
            AVAudioSessionInterruptionTypeKey:
                AVAudioSession.InterruptionType.began.rawValue,
        ])
        XCTAssertEqual(opened.last?.song.isPlaying, false)
        XCTAssertEqual(
            player.timeControlStatus, .paused, "not while the session is still a loud one"
        )
        try await until { player.timeControlStatus != .paused }
        let log = await session.log
        XCTAssertEqual(log.suffix(2), ["lost", "quiet"])
        XCTAssertFalse(playback.isClipWaiting)
    }

    /// Another song has the name of the one that was playing.
    func testAnExchangedSongBeginsAtItsStart() async throws {
        let playback = makeController()
        playback.transitionMusic(to: first)
        try await until { self.opened.last?.song.isPlaying == true }
        opened[0].song.currentTime = 31
        playback.leave()
        playback.songsHaveChanged(new: [first])
        await wait(200)
        playback.enter()
        try await until { self.opened.count == 2 && self.opened[1].song.isPlaying }
        XCTAssertEqual(opened[1].song.currentTime, 0)
    }

    /// A page that comes back must not show the player it left with.
    func testALayerFollowsItsClipFromPlayerToPlayer() async {
        let playback = makeController()
        let screen = PlayerLayerView()
        playback.show("clip", on: screen)
        XCTAssertNil(screen.player)
        for _ in 0..<2 {
            let player = AVPlayer()
            await playback.putClipForTesting(player, id: "clip")
            XCTAssertIdentical(screen.player, player)
            playback.dropClipForTesting("clip")
            XCTAssertNil(screen.player, "a discarded player is let go")
        }
    }

    private func soundtracks(of player: AVPlayer) -> [Bool] {
        (player.currentItem?.tracks ?? [])
            .filter { $0.assetTrack?.mediaType == .audio }
            .map(\.isEnabled)
    }

    private func until(
        _ condition: () -> Bool, file: StaticString = #filePath, line: UInt = #line
    ) async throws {
        for _ in 0..<100 where !condition() { await wait(50) }
        XCTAssertTrue(condition(), file: file, line: line)
    }
}
