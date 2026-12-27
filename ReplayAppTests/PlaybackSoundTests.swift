import AVFoundation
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
        func wasTakenAway() { log.append("lost") }
        func prepareForSilentPlayback() { log.append("quiet") }
    }

    private let session = FakeSession()
    private var opened: [(url: URL, song: FakeSong)] = []
    private let first = URL(filePath: "/first.m4a")
    private let second = URL(filePath: "/second.m4a")

    private var openingTakes = 0

    private func makeController(onScreen: Bool = true) -> PlaybackController {
        let playback = PlaybackController(
            photoLibrary: PhotoLibraryAdapter(),
            session: session,
            openSong: { url, time in
                await self.wait(self.openingTakes)
                let song = FakeSong(at: time)
                self.opened.append((url, song))
                return song
            }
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

    func testMuteWinsOverATransitionInFlight() async {
        let playback = makeController()
        playback.transitionMusic(to: first)
        await wait(800)
        playback.transitionMusic(to: second)
        await wait(400)
        XCTAssertEqual(opened.count, 2)
        XCTAssertTrue(opened.allSatisfy { $0.song.volume > 0 }, "a fade is under way")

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

        // A song the reader brought is played as it is, whatever it is called.
        let name = try XCTUnwrap(opened.last).url.lastPathComponent
        playback.transitionMusic(to: URL(filePath: "/own/\(name)"))
        try await until { self.opened.count == 3 && self.opened.last?.song.volume == 1 }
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
        // Its second of handover is longer on a machine that is busy.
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
