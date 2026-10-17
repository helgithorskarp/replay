import Foundation
import Testing

@testable import ReplayCore

/// THE CLIP'S OWN REPEATS ARE THE CORROBORATION, AND THEY USED TO BE DELETED.
///
/// `RecognizedTextGate` speaks nothing on the strength of one read: every
/// token of every spoken phrase needs a second, independent read of the same
/// characters. A clip is sampled twelve times, so a sign in shot is the
/// strongest corroboration this pipeline can be handed — and the video
/// adapter's fold kept the first read of each string and threw the rest away,
/// which left every clip at the gate with exactly the evidence the gate
/// refuses.
///
/// These are the ablation controls for `vision.textReadRepeatsCorroborate`.
@Suite(.serialized)
struct VideoTextCorroborationTests {
    private func line(_ text: String, _ confidence: Double = 1) -> RecognizedTextLine {
        RecognizedTextLine(text: text, confidence: confidence)
    }

    /// Three samples of one gate: the same three words, read the same way.
    private var stadiumSamples: [[RecognizedTextLine]] {
        [
            [line("THEATRE"), line("OF"), line("DREAMS")],
            [line("THEATRE"), line("OF"), line("DREAMS")],
            [line("THEATRE"), line("OF"), line("DREAMS")]
        ]
    }

    @Test("a repeated read survives the fold as corroboration")
    func repeatsSurvive() {
        let folded = RecognizedTextReadings.acrossVideoSamples(stadiumSamples)
        // First reads, in sample order, at their own confidence.
        #expect(folded.prefix(3).map(\.text) == ["THEATRE", "OF", "DREAMS"])
        #expect(folded.prefix(3).allSatisfy { $0.confidence == 1 })
        // One second read per line, and no third — corroboration needs one.
        #expect(folded.count == 6)
        #expect(
            folded.filter { $0.text == "THEATRE" }.count
                == RecognizedTextReadings.readsPerLine
        )
    }

    @Test("a corroborating repeat may vouch but never speak")
    func repeatsCannotBeSpokenFrom() {
        let folded = RecognizedTextReadings.acrossVideoSamples(stadiumSamples)
        let repeats = folded.dropFirst(3)
        // Strictly under the speaking bar, so Rule 1 can never source a phrase
        // from one and `mergedLines` can never extend a run through one — the
        // two properties that keep this additive instead of inventive.
        #expect(repeats.allSatisfy { $0.confidence < RecognizedTextGate.speakingConfidence })
        #expect(
            repeats.allSatisfy {
                $0.confidence >= RecognizedTextGate.corroboratingConfidence
            }
        )
    }

    @Test("a line read once is never duplicated into corroboration")
    func singleReadsAreNotManufactured() {
        let folded = RecognizedTextReadings.acrossVideoSamples([
            [line("THEATRE"), line("OF"), line("DREAMS")],
            [line("THEATRE")]
        ])
        #expect(folded.filter { $0.text == "THEATRE" }.count == 2)
        #expect(folded.filter { $0.text == "DREAMS" }.count == 1)
        #expect(folded.filter { $0.text == "OF" }.count == 1)
    }

    @Test("repeats stop at the gate's document bar")
    func repeatsRespectTheDocumentBar() {
        // A clip whose every sample reads out one line short of the bar. The
        // fold may not push it over: a frame past `documentLineCount` is
        // refused whole, so an unbounded version of this would silence a
        // legible clip in the name of corroborating it.
        let bar = RecognizedTextGate.documentLineCount
        let sample = (0..<(bar - 1)).map { line("SIGN\($0)") }
        let folded = RecognizedTextReadings.acrossVideoSamples([sample, sample])
        #expect(folded.count <= bar)
        #expect(folded.count == bar)
    }

    @Test("the fold is a pure superset of the dedupe it replaces")
    func foldExtendsRatherThanRewrites() {
        let samples = [
            [line("SUPER"), line("NINTENDO"), line("WORLD")],
            [line("SUPER"), line("NINTENDO")],
            [line("PUP", 0.7), line("SUPER")]
        ]
        let folded = RecognizedTextReadings.acrossVideoSamples(samples)
        var seen: Set<String> = []
        let oldShape = samples.flatMap { $0 }.filter { seen.insert($0.text).inserted }
        #expect(Array(folded.prefix(oldShape.count)) == oldShape)
    }

    @Test("REPLAY_DISABLE restores the old dedupe byte for byte")
    func ablationRestoresTheDedupe() throws {
        // The switch is read from the process environment once, so this arm is
        // asserted against the registry rather than by mutating the process:
        // the name has to be one `RuleSwitches` knows, or the ablation this
        // whole design hangs on would silently do nothing — which is the exact
        // failure `RuleSwitchRegistryTests` exists to catch.
        #expect(
            RuleSwitches.knownNames.contains("vision.textReadRepeatsCorroborate")
        )
        // And with the rule ON (the shipping state, and the state a test
        // process runs in unless REPLAY_DISABLE says otherwise) the fold's
        // first N entries are the dedupe's whole output — proved above — so
        // the disabled branch is the same list truncated at that point.
        let samples = stadiumSamples
        let folded = RecognizedTextReadings.acrossVideoSamples(samples)
        var seen: Set<String> = []
        let deduped = samples.flatMap { $0 }.filter { seen.insert($0.text).inserted }
        #expect(
            RuleSwitches.isDisabled("vision.textReadRepeatsCorroborate")
                ? folded == deduped
                : Array(folded.prefix(deduped.count)) == deduped
        )
    }
}
