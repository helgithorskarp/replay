import Foundation

/// The embedding revision every fitted number here is fitted to.
///
/// `GenerateImageFeaturePrintRequest` takes the OS's current revision unless
/// told otherwise, and the calibration depends on it: the `JunkProbe` weights,
/// `dedupeDistance`, `sameMomentPageDistance`, `copyBars` and the bars that
/// `poolFence` and the kind split read are all distances or coefficients in
/// one embedding space. A new revision would fail nothing and change what all
/// of them mean, so the revision is pinned here and named at every call site.
///
/// `ReplayCore` builds without Vision, so the pin is a number and each Vision
/// call site writes the enum case. `FeaturePrintPinTests` fails on a bare
/// `GenerateImageFeaturePrintRequest()`.
public enum FeaturePrintPin {

    /// The revision every print in this project is generated at.
    public static let revision = 2

    /// The Vision enum case, as it must be written at a call site. The scan
    /// test looks for exactly this text.
    public static let revisionCaseName = "revision2"

    /// A sidecar of embeddings records the revision it was generated at in a
    /// companion file beside it — `<sidecar>.rev`, holding the number and
    /// nothing else.
    ///
    /// A companion file rather than a header, because the sidecar format has no
    /// header ("uint16 id length, id bytes, uint16 dimension, float16 values,
    /// repeat") and existing files must stay readable.
    public static func revisionCompanion(for sidecar: URL) -> URL {
        sidecar.appendingPathExtension("rev")
    }

    /// What the companion says, or `nil` when there is none. Malformed reads
    /// as absent: a file nobody can parse is not evidence of a revision.
    public static func recordedRevision(besides sidecar: URL) -> Int? {
        guard let data = try? Data(contentsOf: revisionCompanion(for: sidecar)),
              let text = String(data: data, encoding: .utf8)
        else { return nil }
        return Int(text.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// Write the companion beside a sidecar this process just generated.
    public static func recordRevision(besides sidecar: URL) {
        try? Data("\(revision)\n".utf8)
            .write(to: revisionCompanion(for: sidecar))
    }

    /// The line a harness prints about a sidecar it has just loaded. Silence
    /// where the revision agrees; a shout where it does not, because a
    /// mismatch invalidates every distance the run is about to compute.
    public static func banner(for sidecar: URL) -> String? {
        guard let recorded = recordedRevision(besides: sidecar) else {
            return "sidecar revision: UNRECORDED (pin is \(revision)) — "
                + "this pull predates the pin; distances are trusted on faith"
        }
        guard recorded != revision else { return nil }
        return "sidecar revision MISMATCH: the file was written at revision "
            + "\(recorded), this build is pinned to \(revision). Every fitted "
            + "distance in the run is about a different space. Re-ingest."
    }
}
