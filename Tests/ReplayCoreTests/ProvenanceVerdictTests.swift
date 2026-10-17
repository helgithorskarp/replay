import Foundation
import Testing

@testable import ReplayCore

/// ONE PROVENANCE VERDICT — the tri-state, unpacked in exactly one place.
///
/// `hasCameraMetadata` is `true` / `false` / `nil`, and those are three
/// different facts: a camera named itself, a reader looked and found nothing,
/// nobody has looked. Eleven sites unpacked it, in six spellings, and two of
/// those spellings disagree about 3,153 assets of the reference roll and about
/// four fifths of a real phone's. This pins the single derivation and the
/// questions the tree used to ask by hand.
@Suite("Provenance verdict")
struct ProvenanceVerdictTests {

    private static func asset(
        _ id: String,
        media: MediaType = .photo,
        hasCameraMetadata: Bool? = nil,
        screenshot: Bool = false,
        hints: Set<SourceHint> = [],
        coordinate: Coordinate? = nil,
        likelihood: Double? = nil
    ) -> AssetRecord {
        var record = AssetRecord(
            stableID: id,
            creationDate: Date(timeIntervalSince1970: 1_700_000_000),
            coordinate: coordinate,
            mediaType: media,
            pixelWidth: 3024,
            pixelHeight: 4032,
            isScreenshot: screenshot,
            sourceHints: hints,
            hasCameraMetadata: hasCameraMetadata
        )
        record.cameraHeaderLikelihood = likelihood
        return record
    }

    // MARK: - the three standings

    @Test("A stated acquisition outranks everything, including a header")
    func statedOutranksAttested() {
        for hint in [SourceHint.screenRecording, .savedFromWeb, .imported] {
            let record = Self.asset("h", hasCameraMetadata: true, hints: [hint])
            #expect(record.provenance.standing == ProvenanceVerdict.Standing.stated)
            #expect(record.provenance.statesAcquisition)
        }
        let shot = Self.asset("s", hasCameraMetadata: true, screenshot: true)
        #expect(shot.provenance.standing == .stated)
        // A screenshot of a photograph carries the photograph's header often
        // enough that the reverse order would let the screen flag be argued
        // away by EXIF the screen never wrote.
        #expect(shot.provenance.headerAttested)
    }

    @Test("A camera header and a Live Photo pairing both attest a capture")
    func attestation() {
        #expect(Self.asset("c", hasCameraMetadata: true).provenance.attestsCapture)
        #expect(Self.asset("l", media: .livePhoto).provenance.attestsCapture)
        #expect(!Self.asset("u").provenance.attestsCapture)
        #expect(!Self.asset("f", hasCameraMetadata: false).provenance.attestsCapture)
    }

    /// The distinction the whole doctrine rests on: an unread header is a
    /// QUESTION and a read-and-absent one is an ANSWER, and only the answer
    /// may ever convict.
    @Test("Unread is not absent, and only absent convicts")
    func unreadIsNotAbsent() {
        let unread = Self.asset("u").provenance
        let absent = Self.asset("f", hasCameraMetadata: false).provenance
        #expect(unread.standing == .estimated)
        #expect(!unread.headerWasRead)
        #expect(!unread.headerProvenAbsent)
        #expect(absent.standing == .estimated)
        #expect(absent.headerWasRead)
        #expect(absent.headerProvenAbsent)
        // …and the estimate is what separates them for the consumers that are
        // allowed to lean on one.
        #expect(unread.cameraConfidence == nil)
        #expect(absent.cameraConfidence == 0)
    }

    @Test("The camera confidence is read, estimated, or absent — never guessed at")
    func cameraConfidence() {
        #expect(Self.asset("t", hasCameraMetadata: true).provenance.cameraConfidence == 1)
        #expect(Self.asset("f", hasCameraMetadata: false).provenance.cameraConfidence == 0)
        #expect(Self.asset("n").provenance.cameraConfidence == nil)
        #expect(
            Self.asset("e", likelihood: 0.07).provenance.cameraConfidence == 0.07
        )
        // A read header answers for itself; the estimate cannot overrule it.
        #expect(
            Self.asset("t2", hasCameraMetadata: true, likelihood: 0.07)
                .provenance.cameraConfidence == 1
        )
    }

    /// The vouching arm is ONE-DIRECTIONAL by construction: a confident
    /// estimate may spare a file, never accuse one.
    @Test("A confident estimate vouches and never accuses")
    func vouchingIsOneDirectional() {
        let confident = Self.asset("v", likelihood: 0.9).provenance
        let doubtful = Self.asset("d", likelihood: 0.07).provenance
        #expect(confident.attestsCapture(vouchingAt: 0.8))
        #expect(!doubtful.attestsCapture(vouchingAt: 0.8))
        // Doubt does not become a verdict: the doubtful frame is still not
        // "proven headerless" to anything that convicts.
        #expect(!doubtful.headerProvenAbsent)
        // A READ absence is never vouched by any estimate.
        #expect(
            !Self.asset("f", hasCameraMetadata: false, likelihood: 0.99)
                .provenance.attestsCapture(vouchingAt: 0.8)
        )
    }

    @Test("The qualification reading asks a question the conviction never would")
    func rescueQualification() {
        let doubtful = Self.asset("d", likelihood: 0.07).provenance
        #expect(doubtful.readsHeaderless(estimatingBelow: 0.2))
        #expect(!doubtful.headerProvenAbsent)
        let ordinary = Self.asset("o", likelihood: 0.5).provenance
        #expect(!ordinary.readsHeaderless(estimatingBelow: 0.2))
        // No prior at all: the estimate vanishes and nothing is asked.
        #expect(!Self.asset("n").provenance.readsHeaderless(estimatingBelow: 0.2))
        // A read header answers for itself either way.
        #expect(
            Self.asset("f", hasCameraMetadata: false)
                .provenance.readsHeaderless(estimatingBelow: 0.2)
        )
        #expect(
            !Self.asset("t", hasCameraMetadata: true)
                .provenance.readsHeaderless(estimatingBelow: 0.2)
        )
    }

    // MARK: - the four hand-copied disjunctions, now one

    /// `AssetCopies`, `SavedContentProvenance` and the publication verdict all
    /// used to write the stated-acquisition disjunction out for themselves. A
    /// fourth `SourceHint` would have reached three of them.
    @Test("Every consumer of stated acquisition gives the same answer")
    func oneDisjunction() {
        let matrix: [(String, AssetRecord, Bool)] = [
            ("plain", Self.asset("a"), false),
            ("screenshot", Self.asset("b", screenshot: true), true),
            ("recording", Self.asset("c", hints: [.screenRecording]), true),
            ("web", Self.asset("d", hints: [.savedFromWeb]), true),
            ("imported", Self.asset("e", hints: [.imported]), true),
            ("camera", Self.asset("f", hasCameraMetadata: true), false),
        ]
        for (name, record, expected) in matrix {
            #expect(
                record.provenance.statesAcquisition == expected,
                "verdict disagreed for \(name)"
            )
            #expect(
                AssetCopies.isScreenAcquired(record) == expected,
                "AssetCopies disagreed for \(name)"
            )
            // `SavedContentProvenance` answers `.saved` on exactly the stated
            // set when no camera-shape vocabulary is available.
            #expect(
                (SavedContentProvenance.verdict(for: record) == .saved) == expected,
                "SavedContentProvenance disagreed for \(name)"
            )
        }
    }

    // MARK: - the nil/false collapse in the copy relation

    /// `videoRelation` asked
    /// `(lhs.hasCameraMetadata == true) != (rhs.hasCameraMetadata == true)`,
    /// which reads an UNREAD header as a proven-absent one. On the reference
    /// roll that is 3,153 assets; on a phone it is four fifths of them.
    @Test("Two clips are only a provenance split when both sides answered")
    func answersDiffer() {
        let attested = Self.asset("t", media: .video, hasCameraMetadata: true).provenance
        let absent = Self.asset("f", media: .video, hasCameraMetadata: false).provenance
        let unread = Self.asset("n", media: .video).provenance
        let screen = Self.asset("s", media: .video, hints: [.screenRecording]).provenance

        #expect(ProvenanceVerdict.answersDiffer(attested, absent))
        #expect(ProvenanceVerdict.answersDiffer(absent, attested))
        #expect(ProvenanceVerdict.answersDiffer(screen, attested))
        // The collapse this retires: a camera clip beside an unprobed one.
        #expect(!ProvenanceVerdict.answersDiffer(attested, unread))
        #expect(!ProvenanceVerdict.answersDiffer(unread, attested))
        #expect(!ProvenanceVerdict.answersDiffer(unread, unread))
        #expect(!ProvenanceVerdict.answersDiffer(attested, attested))
    }

    /// The relation itself, over two files of one clip: equal size and equal
    /// duration, one probed and one not, is NOT a copy pair.
    @Test("An unprobed clip is not a copy of the camera clip beside it")
    func unprobedClipIsNotACopy() {
        func clip(_ id: String, header: Bool?, long: Int) -> AssetRecord {
            var record = AssetRecord(
                stableID: id,
                creationDate: Date(timeIntervalSince1970: 1_700_000_000),
                mediaType: .video,
                duration: 12,
                pixelWidth: long,
                pixelHeight: long * 9 / 16,
                hasCameraMetadata: header
            )
            record.cameraHeaderLikelihood = nil
            return record
        }
        let camera = clip("camera", header: true, long: 1920)
        let unprobed = clip("unprobed", header: nil, long: 1920)
        let absent = clip("absent", header: false, long: 1920)
        #expect(AssetCopies.videoRelation(camera, unprobed) == nil)
        #expect(AssetCopies.videoRelation(camera, absent) == .scaledDerivative)
        // A genuine re-encode still lands: different sizes are evidence on
        // their own and never needed the header.
        #expect(
            AssetCopies.videoRelation(camera, clip("small", header: nil, long: 1280))
                == .scaledDerivative
        )
    }

    // MARK: - the device-shaped roll

    /// FOUR FIFTHS OF A REAL ROLL HAS NO HEADER VERDICT, and until the harness
    /// could say so every gate keyed on this field was measured on a library
    /// nobody owns. This is that state in miniature: the walls run, the prior
    /// fills the probe's feature, and nothing that CONVICTS moves — a guess
    /// never sends a frame to the wall.
    @Test("A roll whose headers are mostly unread convicts nothing new")
    func deviceShapedRoll() {
        var assets: [AssetRecord] = []
        for index in 0..<500 {
            // 19% read, the owner's own measured rate; the rest evicted.
            let read: Bool? = index % 100 < 19 ? (index % 3 != 0) : nil
            assets.append(
                Self.asset(
                    "dev-\(index)",
                    hasCameraMetadata: read,
                    coordinate: index % 2 == 0
                        ? Coordinate(latitude: 53.4, longitude: -2.2)
                        : nil
                )
            )
        }
        let unread = assets.filter { !$0.provenance.headerWasRead }
        #expect(unread.count == 405)
        let prior = CameraHeaderPrior(assets: assets)
        #expect(prior != nil, "a roll with 95 read headers has a prior")
        let stamped = prior!.applied(to: assets)
        for asset in stamped where !asset.provenance.headerWasRead {
            // The estimate reaches `cameraConfidence` …
            #expect(asset.provenance.cameraConfidence != nil)
            // …and reaches nothing that convicts.
            #expect(!asset.provenance.headerProvenAbsent)
            #expect(asset.provenance.standing == .estimated)
            #expect(SavedContentProvenance.verdict(for: asset) == .unknown)
        }
        // Every read header still answers for itself, unchanged by the stamp.
        for asset in stamped where asset.provenance.headerWasRead {
            #expect(
                asset.provenance.cameraConfidence
                    == (asset.provenance.headerAttested ? 1 : 0)
            )
        }
    }

    // MARK: - the grep acceptance

    /// THE TRI-STATE IS UNPACKED IN ONE PLACE, and this is the mechanism that
    /// keeps it there. A comment is not a mechanism: the eleven readings grew
    /// one call site at a time, each of them locally reasonable.
    ///
    /// Three files may name the field. `ProvenanceVerdict` is the derivation.
    /// `Models` declares it and codes it. `LibraryIngest` is the WRITER — it
    /// is where the Photos framework's answer arrives — and a writer is not a
    /// reading.
    ///
    /// Prose is exempt, deliberately: half this codebase's value is in the
    /// paragraphs explaining what a field cost, and a check that forced those
    /// paragraphs to launder the name would be a check against the one habit
    /// that keeps it honest.
    @Test("hasCameraMetadata is read only inside the verdict builder")
    func oneDerivationSite() throws {
        let allowed: Set<String> = [
            // The derivation.
            "ProvenanceVerdict.swift",
            // The declaration and its Codable.
            "Models.swift",
            // THE EARNERS. Reading the header out of an original file, and
            // remembering which originals still owe one, is the field's
            // LIFECYCLE, not a provenance policy: `LibraryIngest` takes the
            // Photos database's answer, `AppModel` pays the per-asset
            // round-trip that earns the rest and clears the ones a new reader
            // version invalidates, and `AppPersistence` writes them down. None
            // of them decides anything about a frame.
            "LibraryIngest.swift",
            "AppModel.swift",
            "AppPersistence.swift",
        ]
        // The harness lever that UNFILLS the field, so a device-shaped roll
        // (four fifths unread) is expressible from a command line instead of a
        // throwaway script. Allowed by PATH, not by basename: every binary in
        // this tree has a `main.swift`, and exactly one of them writes here.
        let allowedPathSuffix = "Sources/ReplayDiag/main.swift"
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        var offenders: [String] = []
        var scanned = 0
        for directory in ["Sources", "ReplayApp"] {
            let base = root.appendingPathComponent(directory)
            guard let walker = FileManager.default.enumerator(
                at: base, includingPropertiesForKeys: nil
            ) else { continue }
            for case let url as URL in walker where url.pathExtension == "swift" {
                scanned += 1
                guard !allowed.contains(url.lastPathComponent),
                      !url.path.hasSuffix(allowedPathSuffix)
                else { continue }
                let text = try String(contentsOf: url, encoding: .utf8)
                let code = RetiredSeedScanTests.code(of: text)
                if code.contains("hascamerametadata") {
                    offenders.append(
                        url.pathComponents.suffix(2).joined(separator: "/")
                    )
                }
            }
        }
        #expect(scanned > 50, "the scan found \(scanned) files — wrong root?")
        let names = offenders.sorted().joined(separator: ", ")
        #expect(
            offenders.isEmpty,
            "the tri-state is unpacked outside ProvenanceVerdict in: \(names)"
        )
    }
}
