import AVFoundation
import os
import XCTest
@testable import Replay

/// The next page must not be suddenly louder, whoever brought its song. These listen
/// to files, never to a phone.
@MainActor
final class SongLoudnessTests: XCTestCase {
    private var folder: URL!
    private var kept: URL { folder.appending(path: "numbers.bin") }

    override func setUp() async throws {
        folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        PhoneState.tell(["REPLAY_HEAT": "nominal", "REPLAY_LOW_POWER": "0"])
    }

    override func tearDown() async throws {
        PhoneState.tell()
        try FileManager.default.removeItem(at: folder)
    }

    // MARK: The app's songs

    /// Every song in `Music`, turned down by the `gainDB` its entry in the manifest
    /// gives it. The highest peak of the quietest one keeps a decibel of room.
    func testEverySongOfTheAppIsEquallyLoudAndNoneIsTurnedUp() throws {
        struct Manifest: Decodable {
            struct Track: Decodable {
                let filename: String
                let gainDB: Double?
            }
            let tracks: [Track]
        }
        let place = try XCTUnwrap(
            Bundle.main.url(forResource: "manifest", withExtension: "json", subdirectory: "Music")
                ?? Bundle.main.url(forResource: "manifest", withExtension: "json")
        )
        let tracks = try JSONDecoder().decode(Manifest.self, from: Data(contentsOf: place)).tracks
        XCTAssertFalse(tracks.isEmpty)
        for track in tracks {
            let song = place.deletingLastPathComponent().appending(path: track.filename)
            let gain = track.gainDB ?? 0
            let loudness = try XCTUnwrap(SongRuler.loudness(of: song, seconds: .infinity))
            XCTAssertLessThanOrEqual(gain, 0, "\(track.filename) is turned up")
            XCTAssertEqual(loudness + gain, SongRuler.wanted, accuracy: 0.3, track.filename)
            XCTAssertLessThanOrEqual(try peak(of: song) + gain, -0.9, "\(track.filename) peaks")
        }
    }

    private func peak(of song: URL) throws -> Double {
        let file = try AVAudioFile(forReading: song)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(
            pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)
        ))
        try file.read(into: buffer)
        let samples = try XCTUnwrap(buffer.floatChannelData)
        var peak: Float = 1e-9
        for channel in 0..<Int(file.processingFormat.channelCount) {
            for at in 0..<Int(buffer.frameLength) { peak = max(peak, abs(samples[channel][at])) }
        }
        return Double(20 * log10(peak))
    }

    /// The ruler itself: by definition a full sine of 997 Hz in one channel is -3.01,
    /// in whatever pieces it is heard.
    func testTheRulerReadsTheStandardTone() throws {
        let tone = (0..<96_000).map { sin(2 * .pi * 997 * Double($0) / 48_000) }
        for piece in [96_000, 48_000, 1_152, 4_801] {
            var ruler = try XCTUnwrap(SongRuler(rate: 48_000, channels: 1))
            for start in stride(from: 0, to: tone.count, by: piece) {
                ruler.hear([Array(tone[start..<min(tone.count, start + piece)])])
            }
            XCTAssertEqual(try XCTUnwrap(ruler.loudness), -3.01, accuracy: 0.05, "\(piece)")
        }
    }

    // MARK: The reader's songs

    /// A tone in both channels: at half of full scale -6 LUFS, louder than any record.
    static func write(_ height: Float, to song: URL, seconds: Int = 5) throws {
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 2))
        let file = try AVAudioFile(forWriting: song, settings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 44_100,
            AVNumberOfChannelsKey: 2, AVLinearPCMBitDepthKey: 16,
        ])
        let count = 44_100 * seconds
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(
            pcmFormat: format, frameCapacity: AVAudioFrameCount(count)
        ))
        buffer.frameLength = AVAudioFrameCount(count)
        let samples = try XCTUnwrap(buffer.floatChannelData)
        for at in 0..<count {
            let value = height * Float(sin(2 * .pi * 997 * Double(at) / 44_100))
            samples[0][at] = value
            samples[1][at] = value
        }
        try file.write(from: buffer)
    }

    private func gain(of song: URL) -> Float { SongLoudness.gain(of: song, in: NSObject()) }

    func testALoudSongComesOutAsLoudAsTheAppsAndAQuietOneIsNotRaised() async throws {
        let loud = folder.appending(path: "loud.wav"), quiet = folder.appending(path: "quiet.wav")
        try Self.write(0.5, to: loud)
        try Self.write(0.02, to: quiet)
        let before = try [loud, quiet].map { try Data(contentsOf: $0) }
        let names = [loud, quiet].map(OwnSongNumbers.name)
        await OwnSongNumbers(file: kept).measure([loud, quiet])

        let heard = folder.appending(path: "heard.wav")
        try Self.write(0.5 * gain(of: loud), to: heard)
        XCTAssertEqual(
            try XCTUnwrap(SongRuler.loudness(of: heard)), SongRuler.wanted, accuracy: 0.5
        )
        XCTAssertEqual(gain(of: quiet), 1)
        XCTAssertEqual(try [loud, quiet].map { try Data(contentsOf: $0) }, before)
        XCTAssertEqual([loud, quiet].map(OwnSongNumbers.name), names, "their files stay as they are")
    }

    func testWhatCannotBeReadPlaysAtMinusSix() async throws {
        let broken = folder.appending(path: "broken.mp3"), empty = folder.appending(path: "empty.m4a")
        try Data((0..<5_000).map { UInt8($0 % 251) }).write(to: broken)
        try Data().write(to: empty)
        let good = folder.appending(path: "good.wav")
        try Self.write(0.5, to: good)
        XCTAssertEqual(gain(of: good), 0.501, accuracy: 0.001, "not measured yet")
        await OwnSongNumbers(file: kept).measure([broken, empty, good])
        XCTAssertEqual(gain(of: broken), 0.501, accuracy: 0.001)
        XCTAssertEqual(gain(of: empty), 0.501, accuracy: 0.001)
        XCTAssertLessThan(gain(of: good), 0.3, "the others have their turn all the same")
        XCTAssertEqual(gain(of: URL(filePath: "/none.mp3")), 0.501, accuracy: 0.001)
    }

    /// Two hours in one file: quiet where the app starts it, loud a minute and a half
    /// later, where hardly anybody still listens.
    func testOfAMixOnlyTheBeginningIsHeard() throws {
        let mix = folder.appending(path: "mix.wav"), rate = 8_000, length = 7_200 * 8_000 * 2
        func bytes(_ number: Int, _ count: Int) -> Data {
            Data((0..<count).map { UInt8(truncatingIfNeeded: number >> (8 * $0)) })
        }
        var data = Data("RIFF".utf8) + bytes(36 + length, 4) + Data("WAVEfmt ".utf8)
        data += bytes(16, 4) + bytes(1, 2) + bytes(1, 2) + bytes(rate, 4) + bytes(rate * 2, 4)
        data += bytes(2, 2) + bytes(16, 2) + Data("data".utf8) + bytes(length, 4)
        for at in 0..<(120 * rate) {
            let height = at < 90 * rate ? 1_000.0 : 30_000
            data += bytes(Int(height * sin(2 * .pi * 997 * Double(at) / Double(rate))), 2)
        }
        try data.write(to: mix)
        let handle = try FileHandle(forWritingTo: mix)
        try handle.truncate(atOffset: UInt64(44 + length))
        try handle.close()
        XCTAssertEqual(try AVAudioFile(forReading: mix).length, AVAudioFramePosition(7_200 * rate))
        let wanted = -3.01 + 20 * log10(1_000.0 / 32_768)
        XCTAssertEqual(try XCTUnwrap(SongRuler.loudness(of: mix)), wanted, accuracy: 0.3)
    }

    func testEverySongIsMeasuredOnceAndAnotherUnderItsNameAnew() async throws {
        let listened = OSAllocatedUnfairLock(initialState: [String]())
        func launch() -> OwnSongNumbers {
            OwnSongNumbers(file: kept) { song in
                listened.withLock { $0.append(song.lastPathComponent) }
                return SongRuler.loudness(of: song)
            }
        }
        func heard() -> [String] {
            listened.withLock { heard in
                defer { heard = [] }
                return heard
            }
        }
        let one = folder.appending(path: "one.wav"), two = folder.appending(path: "two.wav")
        try Self.write(0.5, to: one)
        try Self.write(0.25, to: two)
        let first = launch()
        await first.measure([one, two])
        await first.measure([one, two])
        XCTAssertEqual(heard(), ["one.wav", "two.wav"])
        let gains = [one, two].map(gain)

        // The next launch, before anything is measured.
        let second = launch()
        await second.recall()
        XCTAssertEqual([one, two].map(gain), gains)
        await second.measure([one, two])
        XCTAssertEqual(heard(), [])

        try FileManager.default.removeItem(at: one)
        try Self.write(0.02, to: one, seconds: 4)
        XCTAssertEqual(gain(of: one), 0.501, accuracy: 0.001, "not the number of the other one")
        await second.measure([one, two])
        XCTAssertEqual(heard(), ["one.wav"])
        XCTAssertEqual(gain(of: one), 1)

        // One that is gone is forgotten, on the disk too.
        try FileManager.default.removeItem(at: two)
        await second.measure([one])
        let left = try String(decoding: Data(contentsOf: kept), as: UTF8.self)
        XCTAssertTrue(left.contains("one.wav"))
        XCTAssertFalse(left.contains("two.wav"))
    }

    func testAHotPhoneOrOneThatSavesPowerDoesItAnotherTime() async throws {
        let song = folder.appending(path: "later.wav")
        try Self.write(0.5, to: song)
        let numbers = OwnSongNumbers(file: kept)
        for state in [["REPLAY_HEAT": "serious"], ["REPLAY_LOW_POWER": "1"]] {
            PhoneState.tell(state)
            await numbers.measure([song])
            XCTAssertEqual(gain(of: song), 0.501, accuracy: 0.001)
        }
        PhoneState.tell(["REPLAY_HEAT": "nominal", "REPLAY_LOW_POWER": "0"])
        await numbers.measure([song])
        XCTAssertLessThan(gain(of: song), 0.3)
    }
}
