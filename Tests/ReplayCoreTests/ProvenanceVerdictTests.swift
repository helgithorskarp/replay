import Foundation
import Testing

@testable import ReplayCore

/// One provenance verdict, derived in one place.
///
/// `hasCameraMetadata` is `true`, `false` or `nil`: a camera named itself, a reader
/// looked and found nothing, or nobody has looked. Most of a phone's library can be
/// `nil`, so the readings must agree. This pins the derivation and its questions.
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
        for hint in [SourceHint.screenRecording, .savedFromWeb, .imported, .madeByReplay] {
            let record = Self.asset("h", hasCameraMetadata: true, hints: [hint])
            #expect(record.provenance.standing == ProvenanceVerdict.Standing.stated)
            #expect(record.provenance.statesAcquisition)
        }
        let shot = Self.asset("s", hasCameraMetadata: true, screenshot: true)
        #expect(shot.provenance.standing == .stated)
        // A screenshot of a photograph often carries the photograph's header, so the screen
        // flag must win over EXIF.
        #expect(shot.provenance.headerAttested)
    }

    @Test("A camera header and a Live Photo pairing both attest a capture")
    func attestation() {
        #expect(Self.asset("c", hasCameraMetadata: true).provenance.attestsCapture)
        #expect(Self.asset("l", media: .livePhoto).provenance.attestsCapture)
        #expect(Self.asset("l", media: .livePhoto).provenance.headerAttested)
        let saved = Self.asset("s", media: .livePhoto, hasCameraMetadata: false).provenance
        #expect(saved.headerProvenAbsent && !saved.attestsCapture && saved.standing == .estimated)
        #expect(!Self.asset("u").provenance.attestsCapture)
        #expect(!Self.asset("f", hasCameraMetadata: false).provenance.attestsCapture)
    }

    /// Apps make wallpapers that move. They are as large as a screen and know no place.
    @Test("A Live Photo no larger than a screen has to be asked who made it")
    func movingWallpaper() {
        func origin(_ width: Int, _ height: Int, placed: Bool = false) -> ProvenanceVerdict {
            ProvenanceVerdict(AssetRecord(
                stableID: "w", creationDate: Date(timeIntervalSince1970: 1_700_000_000),
                coordinate: placed ? Coordinate(latitude: 52, longitude: -21) : nil,
                mediaType: .livePhoto, pixelWidth: width, pixelHeight: height
            ))
        }
        for (width, height) in [(1080, 1920), (1290, 2796), (1320, 2868)] {
            #expect(!origin(width, height).headerWasRead)
            #expect(origin(width, height).cameraConfidence == nil)
            #expect(origin(width, height, placed: true).headerAttested)
        }
        // The front cameras of older phones.
        #expect(origin(1932, 2576).headerAttested && origin(2316, 3088).headerAttested)
    }

    /// An unread header is a question and a read, absent one is an answer; only the answer
    /// may convict.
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

    /// A confident estimate may spare a file, never accuse one.
    @Test("A confident estimate vouches and never accuses")
    func vouchingIsOneDirectional() {
        let confident = Self.asset("v", likelihood: 0.9).provenance
        let doubtful = Self.asset("d", likelihood: 0.07).provenance
        #expect(confident.attestsCapture(vouchingAt: 0.8))
        #expect(!doubtful.attestsCapture(vouchingAt: 0.8))
        // Doubt does not become a verdict: the doubtful frame is still not
        // "proven headerless" to anything that convicts.
        #expect(!doubtful.headerProvenAbsent)
        // A read absence is never vouched by any estimate.
        #expect(
            !Self.asset("f", hasCameraMetadata: false, likelihood: 0.99)
                .provenance.attestsCapture(vouchingAt: 0.8)
        )
    }

    // MARK: - the four hand-copied disjunctions, now one

    /// Every consumer of stated acquisition must agree, including with a new `SourceHint`.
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

    /// `videoRelation` must not read an unread header as a proven-absent one.
    @Test("Two clips are only a provenance split when both sides answered")
    func answersDiffer() {
        let attested = Self.asset("t", media: .video, hasCameraMetadata: true).provenance
        let absent = Self.asset("f", media: .video, hasCameraMetadata: false).provenance
        let unread = Self.asset("n", media: .video).provenance
        let screen = Self.asset("s", media: .video, hints: [.screenRecording]).provenance

        #expect(ProvenanceVerdict.answersDiffer(attested, absent))
        #expect(ProvenanceVerdict.answersDiffer(absent, attested))
        #expect(ProvenanceVerdict.answersDiffer(screen, attested))
        // A camera clip beside an unprobed one is not a split.
        #expect(!ProvenanceVerdict.answersDiffer(attested, unread))
        #expect(!ProvenanceVerdict.answersDiffer(unread, attested))
        #expect(!ProvenanceVerdict.answersDiffer(unread, unread))
        #expect(!ProvenanceVerdict.answersDiffer(attested, attested))
    }

    /// The relation itself, over two files of one clip: equal size and equal
    /// duration, one probed and one not, is not a copy pair.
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

    /// A library whose headers are mostly unread: the prior fills the probe's feature, and
    /// nothing that convicts moves.
    @Test("A roll whose headers are mostly unread convicts nothing new")
    func deviceShapedRoll() {
        var assets: [AssetRecord] = []
        for index in 0..<500 {
            // 19% read, the rest unread.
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

    /// The first evening: no file has been opened yet. A place or a moving picture says
    /// what a file would, and the rest says nothing.
    @Test("Before any header is read a place speaks for its picture")
    func firstEvening() {
        func ask(_ media: MediaType, placed: Bool, of others: [AssetRecord] = []) -> Double? {
            var asset = Self.asset(
                "new", hasCameraMetadata: nil,
                coordinate: placed ? Coordinate(latitude: 51.5, longitude: -0.1) : nil
            )
            asset.mediaType = media
            return CameraHeaderPrior(assets: others + [asset])?
                .applied(to: [asset])[0].provenance.cameraConfidence
        }
        #expect(ask(.photo, placed: true) == CameraHeaderPrior.witnessed)
        #expect(ask(.livePhoto, placed: false) == 1)
        #expect(ask(.photo, placed: false) == nil)
        #expect(ask(.video, placed: false) == nil)
        // Most headers that were read are those of saved pictures, and they say nothing about
        // a photograph that knows where it was taken.
        let saved = (0..<100).map { Self.asset("saved-\($0)", hasCameraMetadata: false) }
        #expect(ask(.photo, placed: true, of: saved) == CameraHeaderPrior.witnessed)
        #expect(ask(.photo, placed: false, of: saved) ?? 1 < 0.1)
        // Where the library has answered for its own kind, that counts.
        let lost = (0..<100).map {
            Self.asset("old-\($0)", hasCameraMetadata: false, coordinate: Coordinate(latitude: 51.5, longitude: -0.1))
        }
        #expect(ask(.photo, placed: true, of: lost) ?? 1 < 0.1)
        // What was saved says nothing of a Live Photo, and a Live Photo nothing of the rest.
        #expect(ask(.livePhoto, placed: false, of: lost) == 1)
        let live = (0..<100).map { Self.asset("live-\($0)", media: .livePhoto) }
        #expect(ask(.photo, placed: false, of: live) == nil)
    }

    /// What a messenger sends is small and knows no place, and those files are opened first.
    @Test("Small pictures without a place say nothing about the others")
    func openedForTheirSize() {
        func pictures(
            _ count: Int, _ media: MediaType = .photo, isSmall: Bool = false, signed: Bool? = nil
        ) -> [AssetRecord] {
            (0..<count).map {
                var asset = Self.asset("\(media)-\(isSmall)-\($0)", media: media, hasCameraMetadata: signed)
                if isSmall { (asset.pixelWidth, asset.pixelHeight) = (1_200, 1_600) }
                return asset
            }
        }
        func thought(of picture: [AssetRecord], after opened: [AssetRecord]) -> Double? {
            CameraHeaderPrior(assets: opened + picture)?.applied(to: picture)[0].cameraHeaderLikelihood
        }
        let sent = pictures(200, isSmall: true, signed: false)
        let small = pictures(1, isSmall: true), large = pictures(1), clip = pictures(1, .video)
        var placed = clip
        placed[0].coordinate = Coordinate(latitude: 10, longitude: 20)
        #expect(thought(of: small, after: sent) ?? 1 < 0.1)
        #expect(thought(of: large, after: sent) == nil)
        #expect(thought(of: clip, after: sent) == nil)
        #expect(thought(of: placed, after: sent) == CameraHeaderPrior.witnessed)
        // Once enough others were opened, a clip is thought of as the clips, and a large still as the
        // large ones.
        let clips = pictures(60, .video, signed: true)
        #expect(thought(of: clip, after: sent + pictures(20, signed: true) + clips) ?? 0 > 0.9)
        #expect(thought(of: large, after: sent + pictures(20, signed: true) + clips) == nil)
        #expect(thought(of: large, after: sent + pictures(40, signed: true) + clips) ?? 0 > 0.9)
        #expect(thought(of: large, after: sent + pictures(40, signed: false) + clips) ?? 1 < 0.1)
        // Those say something about the small ones too.
        #expect(thought(of: small, after: sent + pictures(200, signed: true)).map { abs($0 - 0.5) < 0.01 } == true)
    }

    // MARK: - the grep acceptance

    /// The tri-state is unpacked in one place, and this check keeps it there.
    ///
    /// `ProvenanceVerdict` derives it, `Models` declares and codes it, and `LibraryIngest`
    /// writes it. Comments may name the field freely.
    @Test("hasCameraMetadata is read only inside the verdict builder")
    func oneDerivationSite() throws {
        let allowed: Set<String> = [
            // The derivation.
            "ProvenanceVerdict.swift",
            // The declaration and its Codable.
            "Models.swift",
            // The field's lifecycle: `LibraryIngest` takes the Photos database's answer, `AppModel`
            // reads it from original files and clears answers a new reader version invalidates,
            // and `AppPersistence` writes them down. None of them decides anything about a frame.
            "LibraryIngest.swift",
            "AppModel.swift",
            "AppPersistence.swift",
            // Invents photographs, and with them what their headers say.
            "RandomLibrary.swift",
        ]
        // The harness lever that blanks the field to imitate a phone. Allowed by path, since
        // every binary has a `main.swift`.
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
