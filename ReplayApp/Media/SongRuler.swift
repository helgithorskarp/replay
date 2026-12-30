import Accelerate
import AVFoundation

/// How loud a song is, the way broadcasters measure it (ITU-R BS.1770, with its two
/// gates). It hears a piece at a time, so a mix of two hours needs no more room than
/// a song.
struct SongRuler {
    /// Where every song is brought to, in LUFS: low enough that none of the app's has
    /// to be turned up.
    static let wanted = -17.5

    private let step: Int
    private var filters: [vDSP.Biquad<Double>]
    /// What does not fill a tenth of a second yet.
    private var rest: [[Double]]
    /// The power of every tenth of a second, all channels together.
    private var power: [Double] = []

    init?(rate: Double, channels: Int) {
        step = Int(0.1 * rate)
        filters = (0..<channels).compactMap { _ in
            vDSP.Biquad(
                coefficients: Self.weighting(rate), channelCount: 1, sectionCount: 2,
                ofType: Double.self
            )
        }
        rest = Array(repeating: [], count: channels)
        guard step > 0, channels > 0, filters.count == channels else { return nil }
    }

    /// In LUFS, or nil when the file cannot be read or is silent.
    static func loudness(of song: URL, seconds: Double = 90) -> Double? {
        guard let file = try? AVAudioFile(forReading: song) else { return nil }
        let format = file.processingFormat
        guard var ruler = SongRuler(rate: format.sampleRate, channels: Int(format.channelCount)),
              let piece = AVAudioPCMBuffer(
                  pcmFormat: format, frameCapacity: AVAudioFrameCount(format.sampleRate)
              )
        else { return nil }
        var left = seconds * format.sampleRate
        while left >= 1 {
            let count = AVAudioFrameCount(min(left, Double(piece.frameCapacity)))
            // A damaged file is as loud as what can be heard of it.
            guard (try? file.read(into: piece, frameCount: count)) != nil,
                  piece.frameLength > 0, let samples = piece.floatChannelData else { break }
            ruler.hear((0..<Int(format.channelCount)).map {
                vDSP.floatToDouble(
                    UnsafeBufferPointer(start: samples[$0], count: Int(piece.frameLength))
                )
            })
            left -= Double(piece.frameLength)
        }
        return ruler.loudness
    }

    mutating func hear(_ channels: [[Double]]) {
        for (at, samples) in channels.enumerated() {
            rest[at] += filters[at].apply(input: samples)
        }
        let whole = rest[0].count / step
        for tenth in 0..<whole {
            power.append(rest.reduce(0) {
                $0 + vDSP.meanSquare($1[(tenth * step)..<((tenth + 1) * step)])
            })
        }
        for at in rest.indices { rest[at].removeFirst(whole * step) }
    }

    var loudness: Double? {
        func level(_ power: Double) -> Double { -0.691 + 10 * log10(max(power, 1e-12)) }
        // Blocks of four tenths, one every tenth.
        let blocks = power.indices.dropLast(3).map { vDSP.mean(power[$0..<($0 + 4)]) }
        let audible = blocks.filter { level($0) > -70 }
        guard !audible.isEmpty else { return nil }
        let gate = level(vDSP.mean(audible)) - 10
        return level(vDSP.mean(audible.filter { level($0) > gate }))
    }

    /// The two filters of the standard, a shelf for the head and a high pass, worked
    /// out for this sample rate.
    private static func weighting(_ rate: Double) -> [Double] {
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
