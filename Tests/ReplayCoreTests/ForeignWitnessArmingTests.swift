import Foundation
import Testing
@testable import ReplayCore

/// The saved-media wall arms on evidence, not a count. A fixed `probed.count >= 50` gate
/// would ignore 45 camera-true photos out of 45. The rate bar is 60%, judged by the
/// Wilson 95% lower bound, which still refuses a sample too small to say anything.
struct ForeignWitnessArmingTests {
    /// The sweep runs with rules disabled by name, so every test of armed behaviour asks the
    /// switch first.
    private var bound: Bool {
        !RuleSwitches.isDisabled("wall.evidenceArmsTheNorm")
    }

    // MARK: - The bound

    /// 45 of 45: Wilson lower bound 0.921.
    @Test
    func fortyFiveOfFortyFiveArms() {
        #expect(ForeignWitness.trueRateLowerBound(attested: 45, probed: 45)
            > 0.9)
        guard bound else { return }
        #expect(ForeignWitness.headerIsNorm(attested: 45, probed: 45))
    }

    /// 30 of 50 sits on the bar, which is not evidence of clearing it (bound 0.462).
    @Test
    func thirtyOfFiftyRefuses() {
        #expect(ForeignWitness.trueRateLowerBound(attested: 30, probed: 50)
            < 0.6)
        guard bound else { return }
        #expect(!ForeignWitness.headerIsNorm(attested: 30, probed: 50))
    }

    /// 5 of 5 only proves a rate above 0.566.
    @Test
    func fiveOfFiveRefuses() {
        guard bound else { return }
        #expect(!ForeignWitness.headerIsNorm(attested: 5, probed: 5))
        #expect(!ForeignWitness.headerIsNorm(attested: 1, probed: 1))
        #expect(!ForeignWitness.headerIsNorm(attested: 0, probed: 0))
    }

    /// All-true collapses to n/(n + z^2), so the implied floor is n = 6, derived rather than typed.
    @Test
    func theImpliedFloorIsSixPerfectFrames() {
        guard bound else { return }
        #expect(!ForeignWitness.headerIsNorm(attested: 5, probed: 5))
        #expect(ForeignWitness.headerIsNorm(attested: 6, probed: 6))
    }

    /// 140 of 200 arms (bound 0.633). The same 70% on 50 frames (0.562) is undecided.
    @Test
    func aWellAttestedRollKeepsArming() {
        guard bound else { return }
        #expect(ForeignWitness.headerIsNorm(attested: 140, probed: 200))
        #expect(!ForeignWitness.headerIsNorm(attested: 35, probed: 50))
    }

    /// The bar is strictly above 60%: a true rate of 60% never clears it at any size.
    @Test
    func anExactSixtyPercentRateNeverClears() {
        guard bound else { return }
        #expect(!ForeignWitness.headerIsNorm(attested: 1_800, probed: 3_000))
        #expect(ForeignWitness.headerIsNorm(attested: 1_900, probed: 3_000))
    }

    // MARK: - The norm reaches the wall

    /// Capture-sized photographs with headers read and naming a camera, an hour apart with no
    /// coordinates, so the header is the only provenance.
    private func attestedRoll(_ count: Int, located: Bool = false) -> [AssetRecord] {
        (0..<count).map { index in
            AssetRecord(
                stableID: "attested-\(index)",
                creationDate: Date(timeIntervalSince1970: 1_723_000_000
                    + Double(index) * 3_600),
                coordinate: located ? Coordinate(latitude: 52, longitude: -21) : nil,
                timeZoneIdentifier: "Atlantic/Azores",
                mediaType: LivePhotoTests.media(),
                pixelWidth: 3024,
                pixelHeight: 4032,
                hasCameraMetadata: LivePhotoTests.read(true)
            )
        }
    }

    /// A saved picture wearing a camera's own dimensions, so its size gives
    /// nothing away: the header was read, and it names no camera.
    private let save = AssetRecord(
        stableID: "press-save",
        creationDate: Date(timeIntervalSince1970: 1_724_000_000),
        timeZoneIdentifier: "Atlantic/Reykjavik",
        pixelWidth: 3024,
        pixelHeight: 4032,
        hasCameraMetadata: false
    )

    private func disposition(
        of asset: AssetRecord, on roll: [AssetRecord]
    ) -> AssetDisposition? {
        // As the pipeline hands them to the wall.
        let assets = ReplayPipelineInput(assets: roll + [asset], signals: [:], musicTracks: [])
            .normalized().assets.map(\.asFound)
        return CoreDedupePolicy.run(
            assets: assets,
            sessions: [],
            signals: Dictionary(uniqueKeysWithValues: assets.map {
                (
                    $0.stableID,
                    VisionSignals(
                        assetID: $0.stableID,
                        aestheticScore: 0.9,
                        sceneLabels: [SceneLabel("sport", confidence: 0.9)]
                    )
                )
            })
        ).decisions.first { $0.assetID == asset.stableID }?.disposition
    }

    /// On 45 attested photos a read, absent header is foreign; on five the wall stands down.
    @Test
    func theWallConvictsAMissingHeaderOnlyWhereHeadersAreTheNorm() {
        #expect(save.provenance.headerProvenAbsent)
        guard bound,
              !RuleSwitches.isDisabled("wall.probedForeign"),
              !RuleSwitches.isDisabled("wall.savedImage")
        else { return }
        #expect(
            disposition(of: save, on: attestedRoll(45))
                == .junk(reason: .savedImage)
        )
        #expect(disposition(of: save, on: attestedRoll(5)) == .available)
    }

    /// Where the originals lie in iCloud nobody opens the reader's own photographs, and that
    /// says nothing against them.
    @Test
    func whatNobodyHasOpenedCountsAsSigned() {
        guard bound, !RuleSwitches.isDisabled("foreign.unopenedAreOwn") else { return }
        func roll(
            _ name: String, _ count: Int, header: Bool?, located: Bool, small: Bool = false
        ) -> [AssetRecord] {
            (0..<count).map { index in
                AssetRecord(
                    stableID: "\(name)-\(index)",
                    creationDate: Date(timeIntervalSince1970: 1_723_000_000 + Double(index) * 3_600),
                    coordinate: located ? Coordinate(latitude: 52, longitude: -21) : nil,
                    pixelWidth: small ? 1_800 : 3_024, pixelHeight: small ? 2_400 : 4_032,
                    hasCameraMetadata: header
                )
            }
        }
        for located in [false, true] {
            let unopened = roll("unopened", 60, header: nil, located: located)
            #expect(disposition(of: save, on: unopened) == .junk(reason: .savedImage))
            #expect(disposition(of: save, on: Array(unopened.prefix(5))) == .available)
            // They never outvote the ones that were opened.
            let unsigned = roll("unsigned", 60, header: false, located: located)
            #expect(disposition(of: save, on: unopened + unsigned) == .available)
        }
        // A smaller one without a place could be anybody's.
        let small = roll("small", 60, header: nil, located: false, small: true)
        #expect(disposition(of: save, on: small) == .available)
    }

    /// A picture out of a browser, in a size that no photograph has.
    private var wide: AssetRecord {
        var wide = save
        (wide.pixelWidth, wide.pixelHeight) = (1_920, 1_080)
        return wide
    }

    /// So many photographs of one size, one a day.
    private func roll(
        _ name: String, _ count: Int, header: Bool?, _ media: MediaType = .photo, since: Int = 0,
        size: (Int, Int) = (4_032, 3_024)
    ) -> [AssetRecord] {
        (0..<count).map {
            AssetRecord(
                stableID: "\(name)-\($0)",
                creationDate: Date(timeIntervalSince1970: 1_700_000_000 + Double(since + $0) * 86_400),
                mediaType: media, pixelWidth: size.0, pixelHeight: size.1, hasCameraMetadata: header
            )
        }
    }

    /// What was copied from the phone before this one lost its headers, and all of it was
    /// opened. It says nothing about the photographs of today, which lie in iCloud. Where both
    /// phones took the same size, the greater number decides.
    @Test
    func aFormerPhoneSaysNothingAboutTheOneAfterIt() {
        guard bound, !RuleSwitches.isDisabled("wall.probedForeign"),
              !RuleSwitches.isDisabled("wall.savedImage"),
              !RuleSwitches.isDisabled("foreign.unopenedAreOwn") else { return }
        for (count, size) in [(20, (3_264, 2_448)), (136, (3_264, 2_448)), (400, (3_264, 2_448)), (136, (4_032, 3_024))] {
            let former = roll("former", count, header: false, size: size)
            let own = roll("own", 287, header: nil, since: 400)
            #expect(disposition(of: wide, on: former + own) == .junk(reason: .savedImage), "\(count) \(size)")
        }
    }

    /// Scans, or an export that drops the headers: every file was opened, none names a camera,
    /// and `LostHeaders` keeps no doubt of them. They still say that headers are not the norm.
    @Test
    func openedFilesThatNameNoCameraOutvoteTheOthers() {
        guard bound else { return }
        for media in [MediaType.photo, .livePhoto] {
            let opened = roll("opened", 100, header: false, media)
            #expect(disposition(of: wide, on: opened) == .available, "\(media)")
            let unopened = roll("unopened", 30, header: nil, .photo, since: 100)
            #expect(disposition(of: wide, on: opened + unopened) == .available, "\(media)")
            // Beside a camera that signs they are the phone before this one, and the norm stands.
            let signed = roll("signed", 60, header: true, .photo, since: 100)
            guard !RuleSwitches.isDisabled("wall.probedForeign"),
                  !RuleSwitches.isDisabled("wall.savedImage") else { continue }
            #expect(disposition(of: wide, on: opened + signed) == .junk(reason: .savedImage), "\(media)")
        }
    }

    /// What was saved is known by how it differs from the reader's own photographs, and those
    /// are Live Photos on most phones.
    @Test
    func whatIsSavedIsAsForeignAmongLivePhotos() {
        var told: Set<AssetDisposition?> = []
        for located in [false, true] {
            for header in [false, nil] {
                for size in [(3024, 4032), (1200, 1600), (1080, 1920), (900, 700)] {
                    var saved = save
                    (saved.hasCameraMetadata, saved.pixelWidth, saved.pixelHeight) = (header, size.0, size.1)
                    let own = disposition(of: saved, on: attestedRoll(60, located: located))
                    told.insert(own)
                    let live = LivePhotoTests.$everywhere.withValue(true) {
                        disposition(of: saved, on: attestedRoll(60, located: located))
                    }
                    #expect(live == own, "\(size), header \(String(describing: header)), located \(located)")
                    // A wallpaper that moves is saved like one that stands still.
                    saved.mediaType = .livePhoto
                    if header == false {
                        #expect(disposition(of: saved, on: attestedRoll(60, located: located)) == own, "\(size)")
                    }
                }
            }
        }
        #expect(told.count > 1)
    }

    // MARK: - The switch

    /// The gate the ablation restores: 45/45 refused, 30 of 50 passed, small samples refused.
    @Test
    func theRestoredCountGateIsTheOldOne() {
        #expect(!ForeignWitness.headerIsNormByCount(attested: 45, probed: 45))
        #expect(ForeignWitness.headerIsNormByCount(attested: 30, probed: 50))
        #expect(!ForeignWitness.headerIsNormByCount(attested: 5, probed: 5))
    }

    /// `REPLAY_DISABLE=wall.evidenceArmsTheNorm` restores the count gate.
    @Test
    func theAblatedRuleRestoresTheFiftyGate() {
        guard !bound else { return }
        #expect(!ForeignWitness.headerIsNorm(attested: 45, probed: 45))
        #expect(ForeignWitness.headerIsNorm(attested: 30, probed: 50))
    }
}
