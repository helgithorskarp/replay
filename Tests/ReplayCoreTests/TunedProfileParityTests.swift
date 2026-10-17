import Foundation
import Testing

@testable import ReplayCore

/// PARITY IS PERMANENT.
///
/// `TunedProfile.configuration()` is the configuration the APP runs
/// (`AppModel`); `TuningConfiguration.default` is the configuration the
/// harness, `replay-eval`, `replay-diag` and every measured verdict run. The
/// doc comment on `TunedProfile` has claimed they are byte-identical since
/// `2c87b92` — and for a fortnight they were not: `occasionAssetsPerTelling`
/// was calibrated 3 -> 20 against the owner's own verdicts on 2026-08-15
/// (`91636647`) in `TuningConfiguration` only, while `TunedProfile` went on
/// assigning 3 over the top of it. His phone ran the pre-calibration occasion
/// budget; every number that judged the feed came from the calibrated one.
///
/// A sentence in a doc comment cannot notice that. This can. A divergence that
/// is ever genuinely wanted belongs HERE, as a named exception with its reason
/// written down — never as a quiet assignment nobody re-reads.
@Suite("TunedProfile parity")
struct TunedProfileParityTests {
    /// Fields allowed to differ, each with the reason it may.
    ///
    /// Empty, and meant to stay that way.
    static let justifiedDivergences: [String: String] = [:]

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

    @Test("the app's configuration is the harness's, field for field")
    func tunedProfileMatchesTheCalibratedDefault() throws {
        let tuned = try fields(TunedProfile.configuration())
        let calibrated = try fields(TuningConfiguration.default)
        var divergences: [String] = []
        for key in Set(tuned.keys).union(calibrated.keys).sorted() {
            let mine = tuned[key] ?? "<absent>"
            let theirs = calibrated[key] ?? "<absent>"
            guard mine != theirs else { continue }
            guard Self.justifiedDivergences[key] == nil else { continue }
            divergences.append("\(key): TunedProfile=\(mine) default=\(theirs)")
        }
        #expect(
            divergences.isEmpty,
            "the phone and the harness disagree: \(divergences.joined(separator: "; "))"
        )
    }

    /// The one that actually bit, asserted by name so a re-introduction reads
    /// as the regression it is rather than as an anonymous field diff.
    @Test("the calibrated occasion budget reaches the phone")
    func occasionBudgetIsTheCalibratedOne() {
        #expect(TuningConfiguration.default.occasionAssetsPerTelling == 20)
        #expect(
            TunedProfile.configuration().occasionAssetsPerTelling
                == TuningConfiguration.default.occasionAssetsPerTelling
        )
    }

    /// The encoding the parity test reads has to be able to SEE a divergence.
    /// A `TuningConfiguration` whose `Codable` conformance quietly stopped
    /// carrying a field would make the test above pass by blindness.
    @Test("the parity check can see a divergence when there is one")
    func theCheckIsNotBlind() throws {
        var forked = TunedProfile.configuration()
        forked.occasionAssetsPerTelling = 3
        let mine = try fields(forked)
        let theirs = try fields(TuningConfiguration.default)
        #expect(mine["occasionAssetsPerTelling"] != theirs["occasionAssetsPerTelling"])
    }
}
