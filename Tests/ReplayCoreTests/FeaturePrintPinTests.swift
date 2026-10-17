import Foundation
import Testing

@testable import ReplayCore

/// AN UNPINNED FEATURE PRINT IS A SILENT DEPENDENCY ON A NUMBER APPLE OWNS.
///
/// `GenerateImageFeaturePrintRequest()` takes the OS's CURRENT revision. Every
/// fitted distance in this project — `dedupeDistance` 0.30,
/// `sameMomentPageDistance` 0.45, the whole `copyBars` family — and every one
/// of `JunkProbe`'s coefficients lives in the space that revision defines. A
/// bump would break none of them: it would make all of them quietly mean
/// something else, and the only symptom would be a feed that got worse for a
/// reason nobody could name.
///
/// A comment is not a mechanism, and this project has the receipts on that
/// (see `RetiredSeedScanTests`, whose retired seed was still being retyped
/// months after the fix). So: every call site says which revision it wants,
/// and this scan fails on any that does not.
@Suite("Feature print pin")
struct FeaturePrintPinTests {

    /// The bare form — the constructor with no revision argument.
    static let bareCall = "GenerateImageFeaturePrintRequest()"

    /// A scanner is allowed to name what it bans: this file carries the needle
    /// in a string literal, and `FeaturePrintPin`'s own doc block quotes the
    /// bare call in the paragraph explaining what it costs. Comments are
    /// stripped, so only this file needs the exemption.
    static let scannerFile = "FeaturePrintPinTests.swift"

    @Test("Every feature-print request names its revision")
    func noBareFeaturePrintRequestSurvives() {
        var offenders: [String] = []
        var pinned = 0
        for url in RetiredSeedScanTests.swiftFiles()
        where url.lastPathComponent != Self.scannerFile {
            guard let text = try? String(contentsOf: url, encoding: .utf8),
                  text.contains("GenerateImageFeaturePrintRequest")
            else { continue }
            let code = RetiredSeedScanTests.code(of: text)
            // `RetiredSeedScanTests.code(of:)` lower-cases what it returns —
            // it was written for hex literals — so the needles do too.
            if code.contains(Self.bareCall.lowercased()) {
                offenders.append(url.lastPathComponent)
            }
            let needle = ("GenerateImageFeaturePrintRequest("
                + "." + FeaturePrintPin.revisionCaseName + ")").lowercased()
            pinned += code.components(separatedBy: needle).count - 1
        }
        #expect(
            offenders.isEmpty,
            "unpinned feature-print requests in \(offenders.sorted())"
        )
        // A scan that finds nothing to approve of has stopped scanning.
        #expect(pinned >= 4, "the pinned call sites went missing: \(pinned)")
    }

    @Test("The pin and the case name agree")
    func theNumberAndTheCaseAgree() {
        #expect(
            FeaturePrintPin.revisionCaseName
                == "revision\(FeaturePrintPin.revision)"
        )
    }

    // MARK: - the sidecar's own record

    /// A SIDECAR REMEMBERS WHICH SPACE IT WAS WRITTEN IN, in a companion file
    /// rather than a header: every device pull already on disk was written
    /// without one, and a header would strand the entire evidence base this
    /// project's numbers are made of.
    @Test("A sidecar records and reports its revision")
    func theCompanionRoundTrips() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("fpp-\(UUID().uuidString)")
        try FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true
        )
        defer { try? FileManager.default.removeItem(at: directory) }
        let sidecar = directory.appendingPathComponent("embeddings-v1.bin")
        try Data([0]).write(to: sidecar)

        // No companion: trusted on faith, and the banner says so.
        #expect(FeaturePrintPin.recordedRevision(besides: sidecar) == nil)
        #expect(FeaturePrintPin.banner(for: sidecar)?.contains("UNRECORDED") == true)

        FeaturePrintPin.recordRevision(besides: sidecar)
        #expect(
            FeaturePrintPin.recordedRevision(besides: sidecar)
                == FeaturePrintPin.revision
        )
        // Agreement is silence.
        #expect(FeaturePrintPin.banner(for: sidecar) == nil)

        // And a disagreement shouts, because every distance in the run is then
        // about a different space.
        try Data("99\n".utf8).write(
            to: FeaturePrintPin.revisionCompanion(for: sidecar)
        )
        #expect(FeaturePrintPin.banner(for: sidecar)?.contains("MISMATCH") == true)

        // A file nobody can parse is not evidence of a revision.
        try Data("not a number".utf8).write(
            to: FeaturePrintPin.revisionCompanion(for: sidecar)
        )
        #expect(FeaturePrintPin.recordedRevision(besides: sidecar) == nil)
    }
}
