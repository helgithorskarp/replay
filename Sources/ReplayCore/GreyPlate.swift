import Foundation

/// A frame reduced to what "is this the same picture" needs: 96 px on its long
/// edge, grey, about two kilobytes.
///
/// The feature print cannot answer that question. It places a retake and an
/// unrelated picture of the same room at the same distance, and it moves
/// further for a crop or a re-export of one file than for two presses of the
/// shutter. Pixels answer it cleanly, and this many of them are enough.
public struct GreyPlate: Sendable, Hashable {
    public static let longEdge = 96

    public let encoded: Data
    /// Names the CONTENT, so an answer about two plates can be kept for as
    /// long as the process lives: an edited photo gets another plate and
    /// therefore another key, and nothing has to be invalidated.
    let key: UInt64

    public init(encoded: Data) {
        self.encoded = encoded
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in encoded { hash = (hash ^ UInt64(byte)) &* 0x100_0000_01b3 }
        key = hash
    }

    /// The size a picture is reduced to before it is handed over.
    public static func size(
        ofPicture width: Int, by height: Int
    ) -> (width: Int, height: Int)? {
        let longest = max(width, height)
        guard min(width, height) > 0 else { return nil }
        let scale = Double(longEdge) / Double(longest)
        return (
            max(1, Int((Double(width) * scale).rounded())),
            max(1, Int((Double(height) * scale).rounded()))
        )
    }

    /// `grey` is one byte a pixel, row by row, at the size above. Whoever has
    /// the picture open does the reducing; nothing in this package opens one.
    public init?(width: Int, height: Int, grey: [UInt8]) {
        guard let encoded = GreyCode.encode(width: width, height: height, grey: grey)
        else { return nil }
        self.init(encoded: encoded)
    }

    func pixels() -> GreyPixels? { GreyCode.decode(encoded) }
}

extension GreyPlate {
    /// The file a roll's plates live in, on the phone and beside a snapshot.
    public static let sidecarName = "plates-v1.bin"

    public static func plates(from data: Data) -> [String: GreyPlate] {
        SidecarRecords.read(data).payloads.mapValues(GreyPlate.init(encoded:))
    }
}

extension GreyPlate {
    /// Whether the picture was laid on something: a band at both ends, above
    /// and below it or on either side, that stops in a straight line. A photo
    /// viewer leaves such bands black, and a story app fills them with one
    /// tone or with a slow change of tones.
    var liesOnAMount: Bool {
        guard let pixels = pixels() else { return false }
        return pixels.isMounted(byRows: true) || pixels.isMounted(byRows: false)
    }
}

/// A plate opened up for arithmetic.
struct GreyPixels: Sendable {
    let width: Int
    let height: Int
    let values: [Float]

    fileprivate func isMounted(byRows: Bool) -> Bool {
        let lines = byRows ? height : width
        let along = 0..<(byRows ? width : height)
        func tone(_ line: Int, _ at: Int) -> Float {
            byRows ? values[line * width + at] : values[at * width + line]
        }
        func differs(_ a: Int, _ b: Int) -> Int {
            along.count { abs(tone(a, $0) - tone(b, $0)) > Self.slack }
        }
        let endsMatch = differs(0, lines - 1) == 0

        /// How many lines belong to the band, counted from this end.
        func band(from edge: Int, step: Int) -> Int {
            var count = 0
            while count < lines {
                let line = edge + step * count
                let tones = along.map { tone(line, $0) }
                let isOneTone = tones.max()! - tones.min()! <= Self.slack
                guard isOneTone || (endsMatch && differs(line, edge) == 0)
                else { break }
                count += 1
            }
            return count
        }
        /// A sky ends where the hills begin, a mount in a straight line. The
        /// line right behind it is half of each on a plate, so the one after
        /// that is asked.
        func stopsStraight(_ count: Int, from edge: Int, step: Int) -> Bool {
            guard count > 0, count + 1 < lines else { return false }
            let last = edge + step * (count - 1), next = edge + step * (count + 1)
            let changed = along.count {
                abs(tone(next, $0) - tone(last, $0)) > 2 * Self.slack
            }
            return 2 * changed >= along.count
        }
        let first = band(from: 0, step: 1), last = band(from: lines - 1, step: -1)
        return first + last < lines
            && Double(min(first, last)) >= Self.leastBand * Double(lines)
            && stopsStraight(first, from: 0, step: 1)
            && stopsStraight(last, from: lines - 1, step: -1)
    }

    /// What the plate's own rounding does to an even tone.
    private static let slack = Float(2 * GreyCode.step)
    /// Of the picture's length, at each end. The narrowest a phone leaves
    /// beside a picture that nearly fills it.
    private static let leastBand = 0.06
}

/// How a plate is written: each pixel is rounded to a multiple of four, guessed
/// from the three before it, and only the error of the guess is kept, in as
/// many bits as errors have lately needed.
///
/// Written out here because the core opens no pictures, and an image format
/// would need a framework that does. It comes out as small as a JPEG this size
/// and the same on every machine, and the matcher ignores differences finer
/// than the rounding.
enum GreyCode {
    static let version: UInt8 = 1
    static let step = 4
    private static let top = 255 / step

    static func encode(width: Int, height: Int, grey: [UInt8]) -> Data? {
        guard (8...255).contains(width), (8...255).contains(height),
              grey.count == width * height else { return nil }
        let levels = grey.map { min(top, (Int($0) + step / 2) / step) }
        var bits = BitWriter()
        var habit = Habit()
        for at in levels.indices {
            let (guess, busy) = guess(levels, at: at, width: width)
            let error = levels[at] - guess
            let folded = error >= 0 ? 2 * error : -2 * error - 1
            let short = habit.shortBits(busy)
            for _ in 0..<(folded >> short) { bits.write(1) }
            bits.write(0)
            for bit in (0..<short).reversed() { bits.write((folded >> bit) & 1) }
            habit.learn(folded, busy)
        }
        return Data([version, UInt8(width), UInt8(height)] + bits.finished())
    }

    static func decode(_ data: Data) -> GreyPixels? {
        let bytes = [UInt8](data)
        guard bytes.count > 3, bytes[0] == version, bytes[1] >= 8, bytes[2] >= 8
        else { return nil }
        let width = Int(bytes[1]), height = Int(bytes[2])
        var bits = BitReader(bytes: bytes, at: 24)
        var habit = Habit()
        var levels = [Int](repeating: 0, count: width * height)
        for at in levels.indices {
            let (guess, busy) = guess(levels, at: at, width: width)
            let short = habit.shortBits(busy)
            var folded = 0
            while true {
                guard let bit = bits.next(), folded <= 2 * top else { return nil }
                if bit == 0 { break }
                folded += 1
            }
            for _ in 0..<short {
                guard let bit = bits.next() else { return nil }
                folded = folded << 1 | bit
            }
            let level = guess + (folded & 1 == 0 ? folded / 2 : -(folded + 1) / 2)
            guard (0...top).contains(level) else { return nil }
            levels[at] = level
            habit.learn(folded, busy)
        }
        return GreyPixels(
            width: width, height: height, values: levels.map { Float($0 * step) }
        )
    }

    /// The pixel to the left, the one above, or the slope through both and the
    /// corner, whichever lies in the middle; and how busy it is around here.
    private static func guess(
        _ levels: [Int], at: Int, width: Int
    ) -> (level: Int, busy: Int) {
        let column = at % width
        let above = at >= width ? levels[at - width] : nil
        let left = column > 0 ? levels[at - 1] : nil
        guard let above, let left else { return (left ?? above ?? top / 2, 1) }
        let corner = levels[at - width - 1]
        let slope = left + above - corner
        let guess = max(min(left, above), min(max(left, above), slope))
        let unrest = abs(left - corner) + abs(corner - above)
        return (guess, unrest < 2 ? 0 : (unrest < 6 ? 1 : 2))
    }

    /// How large errors have been, kept apart for calm and busy surroundings.
    private struct Habit {
        private var sums = [4, 8, 16]
        private var counts = [4, 4, 4]

        func shortBits(_ busy: Int) -> Int {
            var bits = 0
            while counts[busy] << bits < sums[busy] { bits += 1 }
            return bits
        }

        mutating func learn(_ folded: Int, _ busy: Int) {
            sums[busy] += folded
            counts[busy] += 1
            if counts[busy] >= 64 {
                sums[busy] /= 2
                counts[busy] /= 2
            }
        }
    }

    private struct BitWriter {
        private var bytes: [UInt8] = []
        private var held: UInt8 = 0
        private var count = 0

        mutating func write(_ bit: Int) {
            held = held << 1 | UInt8(bit)
            count += 1
            if count == 8 {
                bytes.append(held)
                held = 0
                count = 0
            }
        }

        func finished() -> [UInt8] {
            count == 0 ? bytes : bytes + [held << UInt8(8 - count)]
        }
    }

    private struct BitReader {
        let bytes: [UInt8]
        var at: Int

        mutating func next() -> Int? {
            guard at < bytes.count * 8 else { return nil }
            defer { at += 1 }
            return Int(bytes[at / 8] >> UInt8(7 - at % 8)) & 1
        }
    }
}
