import Foundation

/// Words that somebody laid over a photograph before sending it on.
///
/// A greeting that goes round has a band across it, in one colour from side to side,
/// with large letters in it. What reads text knows only some scripts, and on others it
/// sees nothing at all, but the band is the same in all of them: it begins and ends in
/// a straight line, one of its ends at least is bare, and a line of nothing but its own
/// tone lies above the letters and below them.
///
/// Writing that was there when the picture was taken does not look like that. A cake, a
/// shirt, a shop sign and a boat lie in some light, end before the picture does, and
/// have the world beside them.
extension GreyPlate {
    var carriesALetteredBand: Bool { pixels()?.carryALetteredBand ?? false }
}

private extension GreyPixels {
    /// What a plate's rounding and a photograph's compression do to one tone.
    static let evenness: Float = 8
    /// Letters are meant to be read.
    static let contrast: Float = 40
    /// Of the picture's height. Narrower is a line, higher is a page.
    static let heights = 0.08...0.4

    /// So many lines higher at one side than at the other: such a picture may have been
    /// turned a little on its way, by two degrees at most.
    static let slants = -3...3

    var carryALetteredBand: Bool {
        let end = max(2, width / 32)
        return Self.slants.contains { slant in
            let level = leaning(by: slant)
            return level.carryABand(bareAt: 0..<end)
                || level.carryABand(bareAt: (width - end)..<width)
        }
    }

    func leaning(by lines: Int) -> GreyPixels {
        guard lines != 0 else { return self }
        var leaning = values
        for column in 0..<width {
            let part = Double(column) / Double(width - 1) - 0.5
            let shift = Int((Double(lines) * part).rounded())
            for line in 0..<height {
                let from = min(max(line + shift, 0), height - 1)
                leaning[line * width + column] = values[from * width + column]
            }
        }
        return GreyPixels(width: width, height: height, values: leaning)
    }

    func carryABand(bareAt end: Range<Int>) -> Bool {
        var line = 0
        while line < height {
            guard let least = row(line).min(), let most = row(line).max(),
                  most - least <= Self.evenness
            else { line += 1; continue }
            let tone = (least + most) / 2
            var last = line
            while last + 1 < height, isEven(last + 1, tone, in: end) { last += 1 }
            // A band that runs out of the picture may cut its letters off.
            if last + 1 < height {
                while !isEven(last, tone, in: 0..<width) { last -= 1 }
            }
            if holdsLetters(line...last, tone),
               isLeft(at: line - 2, tone), isLeft(at: last + 2, tone) { return true }
            line = last + 1
        }
        return false
    }

    func row(_ line: Int) -> ArraySlice<Float> {
        values[(line * width)..<((line + 1) * width)]
    }

    func isEven(_ line: Int, _ tone: Float, in columns: Range<Int>) -> Bool {
        columns.allSatisfy { abs(values[line * width + $0] - tone) <= Self.evenness }
    }

    /// Half of the band at least is bare, and the letters go over half its length.
    func holdsLetters(_ band: ClosedRange<Int>, _ tone: Float) -> Bool {
        guard Self.heights.contains(Double(band.count) / Double(height)) else { return false }
        var bare = 0, inked = 0
        var columns: Set<Int> = []
        for line in band {
            for (column, value) in row(line).enumerated() {
                let difference = abs(value - tone)
                if difference <= Self.evenness { bare += 1 }
                if difference > Self.contrast { inked += 1; columns.insert(column) }
            }
        }
        let all = Double(band.count * width)
        return Double(bare) >= 0.5 * all && Double(inked) >= 0.05 * all
            && 2 * columns.count >= width
    }

    /// Whether the picture behind the band's edge is something else. The line right
    /// behind it is half of each on a plate, so the one after that is asked.
    func isLeft(at line: Int, _ tone: Float) -> Bool {
        guard line >= 0, line < height else { return true }
        return 2 * row(line).count { abs($0 - tone) > 2 * Self.evenness } >= width
    }
}
