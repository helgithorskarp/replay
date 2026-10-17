import Foundation

/// THE EMBEDDING EVERY FITTED NUMBER IN THIS PROJECT IS FITTED TO.
///
/// `GenerateImageFeaturePrintRequest` took the OS's current revision at every
/// call site in this tree — four of them, none of them saying which space they
/// were asking for. That is a silent dependency on a version number Apple
/// owns, and the blast radius is the whole calibration surface:
///
/// * `JunkProbe` is a linear head fitted over the print plus eleven scalars on
///   7,869 hand labels (held-out AUC 0.954). A revision bump re-bases every
///   coefficient it carries and it would keep answering, confidently, with
///   weights fitted to a space that no longer exists.
/// * `dedupeDistance` (0.30), `sameMomentPageDistance` (0.45) and the whole
///   `copyBars` family are distances in this space, fitted against his own hand
///   clustering over 8,358 labelled same-day pairs.
/// * `poolFence`, `straddlesLookalikes` and the kind-split look channel all
///   read distances relative to those bars.
///
/// None of them would fail. They would all quietly mean something else, and the
/// only symptom would be a feed that got worse for no reason anybody could
/// name. Every one of those bars was bought with measurement; a version number
/// nobody wrote down can spend the lot.
///
/// So the revision is PINNED, in one place, and named at every call site. Today
/// the framework offers exactly one — `revision2`, which is what the 768-d
/// sidecar was decoded and confirmed to be on 0821 — so the pin costs nothing
/// and buys the guarantee. When a `revision3` appears, this is the one line
/// that has to change and the refit is a decision somebody makes on purpose.
///
/// `ReplayCore` does not import Vision (it builds without the framework and
/// runs in harnesses that never touch it), so the pin is a NUMBER here and the
/// enum case is written at each Vision call site. `FeaturePrintPinTests` scans
/// the tree and fails on any bare `GenerateImageFeaturePrintRequest()`, which
/// is what keeps the two in step.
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
    /// A COMPANION RATHER THAN A HEADER, deliberately. The sidecar format is
    /// "uint16 id length, id bytes, uint16 dimension, float16 values, repeat",
    /// with no header of any kind, and every pull already on disk is written
    /// that way. Adding a header would strand them — including the device
    /// pulls this run's whole evidence base is made of. A companion file is
    /// additive: an old sidecar simply has none, and says so.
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
