import Foundation
import Testing

@testable import ReplayCore

/// THE ROUND TRIP HAS TO BE A NO-OP, or every sweep arm carries a phantom.
///
/// `TuningOverlay` sweeps a knob by encoding the whole configuration, merging
/// one field over it and decoding the result. Every arm of every sweep pays
/// that round trip, so a single field that does not survive it — a Double
/// rounded, an Optional dropped, an enum re-spelt — would put the SAME
/// difference into the arm and into the control, and the difference would then
/// be invisible in the diff and present in the numbers.
@Suite("Tuning overlay")
struct TuningOverlayTests {
    private func fields(_ configuration: TuningConfiguration) throws -> [String: String] {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(configuration)
        let object = try JSONSerialization.jsonObject(with: data)
        guard let dictionary = object as? [String: Any] else {
            Issue.record("TuningConfiguration did not encode as an object")
            return [:]
        }
        return dictionary.mapValues { String(describing: $0) }
    }

    /// Field-by-field drift, for the message when the equality below fails.
    /// Not the assertion itself: `archetypeMinimumCohesion` is a keyed
    /// dictionary and `Codable` writes it as a FLAT ARRAY whose element order
    /// Foundation does not promise, so a text comparison reports a difference
    /// that does not exist — and would go on doing so on every run, until
    /// somebody made the test pass by loosening it and lost the real check
    /// with it.
    private func drift(
        _ before: TuningConfiguration, _ after: TuningConfiguration
    ) -> [String] {
        guard let mine = try? fields(before), let theirs = try? fields(after)
        else { return ["<unencodable>"] }
        return Set(mine.keys).union(theirs.keys).sorted().compactMap { key in
            guard mine[key] != theirs[key] else { return nil }
            return "\(key): \(mine[key] ?? "<absent>") -> \(theirs[key] ?? "<absent>")"
        }
    }

    @Test("an empty overlay returns the configuration unchanged")
    func emptyOverlayIsIdentity() throws {
        let before = TuningConfiguration.default
        let after = try TuningOverlay.apply("{}", to: before)
        // VALUE equality, which `TuningConfiguration: Hashable` gives for free
        // and which is both stricter and fairer than comparing encoded text.
        #expect(before == after)
        if before != after {
            Issue.record(
                """
                the encode/merge/decode round trip is not lossless, so every \
                sweep arm carries this difference: \
                \(drift(before, after).joined(separator: "; "))
                """
            )
        }
    }

    @Test("the tuned profile survives the round trip too")
    func tunedProfileRoundTrips() throws {
        // The app's configuration, not just the default — the probe rides in
        // it as an Optional model object, which is the field most likely to be
        // dropped by a naive round trip.
        let before = TunedProfile.configuration()
        let after = try TuningOverlay.apply("{}", to: before)
        #expect(before == after)
        if before != after {
            Issue.record("\(drift(before, after).joined(separator: "; "))")
        }
    }

    @Test("a top-level knob is set")
    func setsATopLevelKnob() throws {
        let after = try TuningOverlay.apply(
            "{\"occasionDayDisjointTellings\": 2}", to: .default
        )
        #expect(after.occasionDayDisjointTellings == 2)
        // …and nothing else moved.
        #expect(after.maximumFeedPosts == TuningConfiguration.default.maximumFeedPosts)
        #expect(after.maximumHeroFraction == TuningConfiguration.default.maximumHeroFraction)
    }

    @Test("a nested weight is set without erasing its siblings")
    func setsANestedKnob() throws {
        let after = try TuningOverlay.apply(
            "{\"rankingWeights\": {\"depthRhythm\": 0.4}}", to: .default
        )
        #expect(after.rankingWeights.depthRhythm == 0.4)
        #expect(
            after.rankingWeights.mutedHero
                == TuningConfiguration.default.rankingWeights.mutedHero,
            """
            a nested overlay REPLACED its group instead of merging into it — \
            every unnamed weight in that group would silently reset
            """
        )
    }

    @Test("an unknown key is refused rather than ignored")
    func unknownKeysAreLoud() {
        // The failure this exists for: a knob name that is one character out
        // decodes to the default configuration, and the sweep arm becomes a
        // second copy of the control.
        #expect(throws: TuningOverlay.Failure.self) {
            _ = try TuningOverlay.apply(
                "{\"occasionDayDisjointTelling\": 2}", to: .default
            )
        }
        // …including a typo NESTED inside a group whose own name is right.
        #expect(throws: TuningOverlay.Failure.self) {
            _ = try TuningOverlay.apply(
                "{\"rankingWeights\": {\"depthRhythmm\": 0.4}}", to: .default
            )
        }
    }

    @Test("the failure message names the key that was wrong")
    func failureNamesTheKey() {
        do {
            _ = try TuningOverlay.apply(
                "{\"rankingWeights\": {\"depthRhythmm\": 0.4}}", to: .default
            )
            Issue.record("an unknown nested key was accepted")
        } catch {
            #expect(String(describing: error).contains("rankingWeights.depthRhythmm"))
        }
    }

    @Test("a knob given the wrong type fails loudly, not silently")
    func wrongTypeIsLoud() {
        #expect(throws: TuningOverlay.Failure.self) {
            _ = try TuningOverlay.apply(
                "{\"occasionDayDisjointTellings\": \"two\"}", to: .default
            )
        }
    }

    @Test("an overlay that is not an object is refused")
    func nonObjectOverlayIsRefused() {
        #expect(throws: TuningOverlay.Failure.self) {
            _ = try TuningOverlay.apply("[1, 2, 3]", to: .default)
        }
        #expect(throws: TuningOverlay.Failure.self) {
            _ = try TuningOverlay.apply("not json at all", to: .default)
        }
    }

    @Test("inline JSON and a file path are both accepted")
    func acceptsInlineAndPath() throws {
        #expect(try TuningOverlay.text(from: "  {\"a\":1}  ") == "{\"a\":1}")
        let url = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("replay-overlay-test.json")
        try "{\"maximumFeedPosts\": 7}".write(to: url, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: url) }
        let text = try TuningOverlay.text(from: url.path)
        #expect(try TuningOverlay.apply(text, to: .default).maximumFeedPosts == 7)
        #expect(throws: TuningOverlay.Failure.self) {
            _ = try TuningOverlay.text(from: "/no/such/overlay.json")
        }
    }

    @Test("the knob surface is the whole configuration, not a transcription")
    func knobSurfaceIsComplete() {
        let names = TuningOverlay.knobNames()
        // The hand-mirrored table in replay-diag covered about half of these.
        // The exact count is not the assertion — that it is LARGE, and that
        // the knobs the table forgot are in it, is.
        #expect(names.count > 150)
        #expect(names.contains("occasionClaimSpanDays"))
        #expect(names.contains("streamingRevealMinimumScoredFraction"))
        #expect(names.contains("maximumFramesPerSceneGroup"))
    }
}
