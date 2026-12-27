import Accelerate
import AVFoundation
import Testing

/// The next page must not be suddenly louder. This listens to every song in `Music`
/// the way broadcasters measure loudness (ITU-R BS.1770, with its two gates), turned
/// down by the `gainDB` its entry in the manifest gives it.
@Suite
struct SongLoudnessTests {
    private struct Manifest: Decodable {
        struct Track: Decodable {
            let filename: String
            let gainDB: Double?
        }
        let tracks: [Track]
    }

    /// Where every song is brought to, in LUFS: low enough that no song has to be
    /// turned up, and that the highest peak of the quietest one keeps a decibel of room.
    private let wanted = -17.5

    @Test func everySongIsEquallyLoudAndNoneIsTurnedUp() throws {
        let folder = URL(filePath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "Music")
        let manifest = try JSONDecoder().decode(
            Manifest.self, from: Data(contentsOf: folder.appending(path: "manifest.json"))
        )
        #expect(!manifest.tracks.isEmpty)
        for track in manifest.tracks {
            let gain = track.gainDB ?? 0
            let heard = try measure(folder.appending(path: track.filename))
            #expect(gain <= 0, "\(track.filename) is turned up")
            #expect(
                abs(heard.loudness + gain - wanted) <= 0.3,
                "\(track.filename) wants a gainDB of \(((wanted - heard.loudness) * 10).rounded() / 10)"
            )
            #expect(heard.peak + gain <= -0.9, "\(track.filename) peaks")
        }
    }

    /// The ruler itself: by definition a full sine of 997 Hz in one channel is -3.01.
    @Test func theRulerReadsTheStandardTone() {
        let tone = (0..<96_000).map { sin(2 * .pi * 997 * Double($0) / 48_000) }
        #expect(abs(loudness(of: [tone], rate: 48_000) + 3.01) < 0.05)
    }

    private func measure(_ url: URL) throws -> (loudness: Double, peak: Double) {
        let file = try AVAudioFile(forReading: url)
        let buffer = try #require(AVAudioPCMBuffer(
            pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)
        ))
        try file.read(into: buffer)
        let samples = try #require(buffer.floatChannelData)
        let channels = (0..<Int(file.processingFormat.channelCount)).map {
            vDSP.floatToDouble(
                UnsafeBufferPointer(start: samples[$0], count: Int(buffer.frameLength))
            )
        }
        let peak = channels.map { vDSP.maximumMagnitude($0) }.max() ?? 0
        return (
            loudness(of: channels, rate: file.processingFormat.sampleRate),
            20 * log10(max(peak, 1e-9))
        )
    }

    private func loudness(of channels: [[Double]], rate: Double) -> Double {
        let block = Int(0.4 * rate), step = Int(0.1 * rate)
        var power: [Double] = []
        for channel in channels {
            var filter = vDSP.Biquad(
                coefficients: weighting(rate), channelCount: 1, sectionCount: 2, ofType: Double.self
            )!
            let weighted = filter.apply(input: channel)
            let own = stride(from: 0, through: weighted.count - block, by: step).map {
                vDSP.meanSquare(weighted[$0..<($0 + block)])
            }
            power = power.isEmpty ? own : vDSP.add(power, own)
        }
        func level(_ power: Double) -> Double { -0.691 + 10 * log10(max(power, 1e-12)) }
        let audible = power.filter { level($0) > -70 }
        let gate = level(vDSP.mean(audible)) - 10
        return level(vDSP.mean(audible.filter { level($0) > gate }))
    }

    /// The two filters of the standard, a shelf for the head and a high pass, worked
    /// out for this sample rate.
    private func weighting(_ rate: Double) -> [Double] {
        var k = tan(.pi * 1681.974450955533 / rate)
        var q = 0.7071752369554196
        let high = pow(10, 3.999843853973347 / 20), band = pow(high, 0.4996667741545416)
        var a = 1 + k / q + k * k
        let shelf = [
            (high + band * k / q + k * k) / a, 2 * (k * k - high) / a,
            (high - band * k / q + k * k) / a, 2 * (k * k - 1) / a, (1 - k / q + k * k) / a,
        ]
        k = tan(.pi * 38.13547087602444 / rate)
        q = 0.5003270373238773
        a = 1 + k / q + k * k
        return shelf + [1, -2, 1, 2 * (k * k - 1) / a, (1 - k / q + k * k) / a]
    }
}
