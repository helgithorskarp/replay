import Foundation

/// How the readings of a CLIP's sampled frames become the one line list that
/// `VisionSignals.recognizedText` carries — and the retention numbers both
/// scoring worlds have to agree on.
///
/// ## The dedupe that deleted the evidence
///
/// `RecognizedTextGate`'s entire admission argument is one sentence: *a misread
/// does not repeat*. Vision mangles a word differently each time it sees it
/// (`LOVIS STADIUM`, `MAKE AMBRICA`, `srom Old Traitore`), while real signage
/// is printed several times in one occasion and comes back the SAME. So
/// nothing is ever spoken on the strength of one read: every token of every
/// spoken phrase needs a second, independent read of the same characters.
///
/// A clip is sampled twelve times. A sign in shot is therefore read up to
/// twelve times — the strongest corroboration this pipeline can ever be
/// handed. The video adapter collapsed those reads with
/// `filter { seen.insert($0.text).inserted }`, which keeps the first and
/// deletes the other eleven: exactly, and only, the evidence the gate asks
/// for. Every clip in every library therefore arrived at the gate with a
/// single uncorroborated read of each line and was refused on principle. The
/// stills path never had this problem because a photograph is read once and
/// its corroboration comes from its NEIGHBOURS in the post.
///
/// ## Why the repeats come back at less than speaking confidence
///
/// They are corroboration, not new speech, and the difference matters twice.
///
/// * `RecognizedTextGate` Rule 1 admits a phrase only from a line at
///   `speakingConfidence` (1.0), while `occurrences` — the corroboration
///   index — counts every line whatever its confidence. Capping a repeat just
///   under 1.0 therefore makes it vouch without ever being the source, which
///   is what a second look at nearly the same pixels honestly is.
/// * `mergedLines`' adjacency merge only extends a run through lines at 1.0.
///   A sub-1.0 repeat BREAKS the run, so a phrase can never be assembled
///   across two sampled frames. Without that, a sign whose usable run is not a
///   multiple of `maximumPhraseWords` would merge its own tail with the next
///   sample's head and offer the gate rotations of itself — `Dreams Theatre
///   Of` beside `Theatre of Dreams` — which is a new way to be wrong in
///   exchange for fixing an old way to be silent.
///
/// The result is strictly ADDITIVE: the first read of every distinct line is
/// emitted first, in the order and at the confidence the old dedupe produced,
/// so everything the gate could speak before it can still speak; the repeats
/// only ever let it clear corroboration it used to fail.
///
/// ## And the repeats stop at the document bar
///
/// A frame that reads out more than `RecognizedTextGate.documentLineCount`
/// lines is refused whole as a document or a screen. Repeats are still lines,
/// so an unbounded version of this would push a legible eight-line clip over
/// a fourteen-line bar and silence it — turning a fix into a regression.
/// Corroboration needs exactly one second read, so the budget is spent on
/// breadth (every line gets its second read before any line gets a third) and
/// stops at the bar.
///
/// `REPLAY_DISABLE=vision.textReadRepeatsCorroborate` restores the old dedupe
/// byte for byte, which is the ablation control for what the repeats buy.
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
        // THE OLD SHAPE, EXACTLY. First occurrence of each distinct string,
        // in sample order, at its own confidence.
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

        // Every occurrence EXCEPT the one already standing in `firstReads`.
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
        // sample two carries every line's SECOND read before sample three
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
