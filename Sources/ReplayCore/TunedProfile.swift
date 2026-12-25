import Foundation

/// The configuration the app runs — which is, and must stay, the configuration
/// everything else runs.
///
/// This began as the knobs the 2026-08-02 full-roll loop converged on: 25
/// assignments over the stock defaults, behind the frozen `p8` reference
/// generation (88% `must` coverage, 66% `nice`, 42 junk frames on a
/// 5,008-asset four-year roll, held-out-2023 within two points of the tuned
/// years). It existed so the app and the loop ran the same pipeline while the
/// defaults were still untuned.
///
/// **The promotion happened in `2c87b92`**: every one of those values became a
/// `TuningConfiguration` default, because leaving them out meant his phone ran
/// the untuned pipeline for months while every number the loop reported came
/// from the tuned one. From that commit the assignments here were SHADOWS —
/// each one re-asserting a value already identical underneath it.
///
/// **A shadow is not harmless, and this file is the proof.**
/// `occasionAssetsPerTelling` was calibrated `3 -> 20` against the owner's own
/// verdicts on 2026-08-15 (`91636647`, "Old Trafford 21f -> 2") in
/// `TuningConfiguration` alone — and this file went on assigning the
/// pre-calibration 3 over the top of it for a fortnight. The app runs
/// `TunedProfile` (`AppModel`); the harness, `replay-eval`, `replay-diag` and
/// every measured verdict run `TuningConfiguration.default`. So the PHONE ran
/// the pre-calibration occasion budget while every verdict that judged it was
/// measured on the calibrated one — a silent fork between the pipeline that
/// ships and the pipeline that is watched, which is exactly the failure the
/// promotion existed to end. Twenty-four more assignments sat here in the same
/// posture, each one a fortnight away from doing the same thing.
///
/// **2026-08-20: the shadows are gone.** Every assignment that merely restated
/// a default has been deleted, and what remains is the probe injection, which
/// is not a knob: it is a model file the caller supplies. The values did not
/// change — `TunedProfileParityTests` encoded both configurations field by
/// field before the deletion and found zero divergences, and asserts the same
/// identity after it. The measurement history that justified each value lives
/// where the value lives, in `TuningConfiguration`'s own doc comments, and the
/// deleted lines are in `git log` for anyone who wants the original ledger.
///
/// **If you are adding a knob, add it to `TuningConfiguration` as a default.**
/// A value that lives only here, or only in the environment, is a value his
/// phone does not have. PARITY IS PERMANENT — a divergence that is ever
/// genuinely wanted belongs in `TunedProfileParityTests.justifiedDivergences`
/// as a named exception with its reason written down, never as a quiet
/// assignment nobody re-reads.
public enum TunedProfile {
    /// `TuningConfiguration.default`, plus the learned junk probe when the
    /// caller has weights for it.
    ///
    /// The probe is the one thing this function still does, and it is not a
    /// shadow: it is a MODEL, loaded from a file the app bundles and the
    /// harness points at, and a configuration cannot carry a default for it
    /// without embedding the weights in the source. `nil` is a normal state —
    /// the pipeline then runs on the hand-written walls alone, exactly as it
    /// did before the probe existed.
    ///
    /// `interest` is the head that answers "would you stop on this photo?". It
    /// has the probe's shape and the same normal state when it is missing: the
    /// pipeline orders frames by the system's aesthetic score instead, and the
    /// editor stands down.
    public static func configuration(
        probe: JunkProbe? = nil, interest: JunkProbe? = nil
    ) -> TuningConfiguration {
        var configuration = TuningConfiguration.default
        configuration.junkProbe = probe
        configuration.worthinessProbe = interest
        return configuration
    }

    /// Decode probe weights from a bundled JSON file. `nil` (missing or
    /// unreadable file) is a normal state, for the reason above.
    public static func probe(at url: URL?) -> JunkProbe? {
        guard let url, let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(JunkProbe.self, from: data)
    }
}
