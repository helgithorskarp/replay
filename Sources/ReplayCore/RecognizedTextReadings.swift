import Foundation

/// How the readings of a clip's sampled frames become the one line list in
/// `VisionSignals.recognizedText`, and the retention numbers both scoring paths
/// agree on.
///
/// `RecognizedTextGate` rests on the fact that a misread does not repeat: a
/// word is spoken only with a second, independent read of the same characters.
/// A clip is sampled many times, so a sign in shot is read repeatedly, and
/// plain deduplication would delete exactly that evidence.
///
/// The repeats come back just below `speakingConfidence`. `occurrences` counts
/// every line, so a repeat vouches without ever being the source, and
/// `mergedLines` only joins lines at 1.0, so a repeat breaks the run and a
/// phrase is never assembled across two sampled frames.
///
/// The first read of every distinct line comes first, so whatever could be
/// spoken without repeats still can.
///
/// A frame with more than `RecognizedTextGate.documentLineCount` lines is
/// refused as a document, and repeats are lines, so they stop at that bar:
/// every line gets its second read before any gets a third.
///
/// `REPLAY_DISABLE=vision.textReadRepeatsCorroborate` turns the repeats off.
public enum RecognizedTextReadings {
    /// A frame that reads out more than this is a document or a screen and the
    /// gate refuses it anyway; storing the rest of a page of text would grow
    /// every checkpoint for nothing. Deliberately above the gate's own bar so
    /// the count itself stays a usable signal.
    public static let maximumLinesPerFrame = 40
    /// Below two characters a "line" is punctuation.
    public static let minimumCharacters = 2
    /// Below half confidence the string is not evidence of anything even as
    /// corroboration, and storing it only grows the checkpoint.
    public static let minimumConfidence = 0.5
    /// One second read is what corroboration needs. A third adds nothing the
    /// gate asks about and costs a line of the document budget.
    public static let readsPerLine = 2
    /// The ceiling a repeated read is admitted at: high enough to corroborate,
    /// strictly below `RecognizedTextGate.speakingConfidence` so it can never
    /// be spoken from and can never extend an adjacency run.
    public static let corroboratingCeiling = 0.99

    /// How many lines a clip may carry before the gate stops listening. The
    /// gate's own number, read by name rather than retyped.
    static var documentBar: Int { RecognizedTextGate.documentLineCount }

    /// Folds a clip's per-sample readings into the one list the asset stores.
    ///
    /// `perSample` is in sample order, each element in Vision's own order for
    /// that frame — the same order a still's lines arrive in.
    public static func acrossVideoSamples(
        _ perSample: [[RecognizedTextLine]]
    ) -> [RecognizedTextLine] {
        // Without the repeats: the first occurrence of each distinct string, in sample
        // order, at its own confidence.
        var firstReads: [RecognizedTextLine] = []
        var seen: Set<String> = []
        for sample in perSample {
            for line in sample where seen.insert(line.text).inserted {
                firstReads.append(line)
            }
        }
        guard !RuleSwitches.isDisabled("vision.textReadRepeatsCorroborate") else {
            return firstReads
        }

        // The budget: never past the document bar, and never past what a
        // checkpoint should hold.
        let ceiling = min(maximumLinesPerFrame, documentBar)
        guard firstReads.count < ceiling else { return firstReads }

        // Every occurrence except the one already standing in `firstReads`.
        // A line Vision read once in the whole clip contributes nothing here,
        // which is the point: corroboration is found, never manufactured.
        var surplus: [RecognizedTextLine] = []
        var first: Set<String> = []
        for sample in perSample {
            for line in sample {
                if first.insert(line.text).inserted { continue }
                surplus.append(line)
            }
        }

        // Walking `surplus` in sample order is breadth before depth for free:
        // sample two carries every line's second read before sample three
        // carries any line's third. So a clip whose budget runs out has
        // corroborated as many distinct lines as it could rather than having
        // spent itself on the first one.
        var emitted: [String: Int] = [:]
        for line in firstReads { emitted[line.text] = 1 }
        var repeats: [RecognizedTextLine] = []
        for line in surplus {
            guard firstReads.count + repeats.count < ceiling else { break }
            let count = emitted[line.text] ?? 0
            guard count < readsPerLine else { continue }
            emitted[line.text] = count + 1
            repeats.append(
                RecognizedTextLine(
                    text: line.text,
                    confidence: min(line.confidence, corroboratingCeiling)
                )
            )
        }
        return firstReads + repeats
    }
}
