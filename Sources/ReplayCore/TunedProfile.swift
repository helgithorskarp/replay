import Foundation

/// The configuration the app runs, which must stay the configuration
/// everything else runs.
///
/// Every tuned value is a `TuningConfiguration` default, so what is left here
/// is the probe injection, a model file the caller supplies.
/// `TunedProfileParityTests` encodes both configurations field by field and
/// asserts they are identical.
///
/// Add a new knob to `TuningConfiguration` as a default. A value that lives only
/// here, or only in the environment, is one the harness and the phone do not
/// share, and an assignment restating a default silently overrides a later
/// change to it. A divergence that is really wanted belongs in
/// `TunedProfileParityTests.justifiedDivergences` with its reason.
public enum TunedProfile {
    /// `TuningConfiguration.default`, plus the learned junk probe when the
    /// caller has weights for it.
    ///
    /// The probe is the one thing this function still does, and it is not a
    /// shadow: it is a model, loaded from a file the app bundles and the
    /// harness points at, and a configuration cannot carry a default for it
    /// without embedding the weights in the source. `nil` is a normal state:
    /// the pipeline then runs on the hand-written walls alone.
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
