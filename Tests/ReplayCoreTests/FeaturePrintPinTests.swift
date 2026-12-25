import Foundation
import Testing

@testable import ReplayCore

/// An unpinned feature print depends on a revision the OS chooses.
///
/// Every fitted distance (`dedupeDistance`, `sameMomentPageDistance`, `copyBars`) and
/// every `JunkProbe` coefficient lives in that space, so a bump would silently change
/// their meaning. Every call site names its revision, and this scan fails on any that
/// does not.
@Suite("Feature print pin")
struct FeaturePrintPinTests {

    /// The bare form — the constructor with no revision argument.
    static let bareCall = "GenerateImageFeaturePrintRequest()"

    /// This file carries the banned call in a string literal, so it is exempt. Comments are
    /// stripped before the scan.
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

    /// A sidecar records its space in a companion file, not a header, so sidecars written
    /// without one stay readable.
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

        // A disagreement is reported, since every distance in the run is then about another space.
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
