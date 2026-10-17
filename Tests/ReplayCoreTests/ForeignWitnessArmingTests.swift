import Foundation
import Testing
@testable import ReplayCore

/// The mid-pass device roll that stood the witness doctrine down: 45 probed
/// capture-sized photos, every one of them camera-true, and the absolute
/// `probed.count >= 50` gate answered "no norm here" — so
/// `attestedNamePhrases` came back empty, the acquired lane never opened,
/// and the probe's pixel-read rescue lost its qualification. Press saves the
/// Mac kills shipped into the feed on the strength of a count.
///
/// The rate bar is unchanged at 60%. What changed is what counts as knowing
/// it: the Wilson 95% lower bound on the true rate, which ranks 45-of-45
/// above 30-of-50 the way evidence actually ranks, and still refuses a
/// sample too small to say anything.
struct ForeignWitnessArmingTests {
    /// The sweep runs the whole suite with rules turned off by name, and a
    /// test that pins armed behaviour unconditionally reports the ablation
    /// as a failure of the build. Every bound test asks the switch first.
    private var bound: Bool {
        !RuleSwitches.isDisabled("wall.evidenceArmsTheNorm")
    }

    /// A capture-sized photo — over the 2400px large-photo floor, not a
    /// screenshot — with its header probed to the given answer.
    private func probedLarge(_ index: Int, cameraTrue: Bool) -> AssetRecord {
        AssetRecord(
            stableID: "probed-\(index)-\(cameraTrue)",
            creationDate: Date(timeIntervalSince1970: 1_723_000_000
                + Double(index) * 60),
            timeZoneIdentifier: "Atlantic/Reykjavik",
            pixelWidth: 3024,
            pixelHeight: 4032,
            hasCameraMetadata: cameraTrue
        )
    }

    private func roll(trueCount: Int, falseCount: Int) -> [AssetRecord] {
        (0..<trueCount).map { probedLarge($0, cameraTrue: true) }
            + (0..<falseCount).map {
                probedLarge(1_000 + $0, cameraTrue: false)
            }
    }

    // MARK: - The bound

    /// THE MOTIVATING CASE. 45/45 → Wilson lower bound 0.921.
    @Test
    func fortyFiveOfFortyFiveArms() {
        #expect(ForeignWitness.trueRateLowerBound(attested: 45, probed: 45)
            > 0.9)
        guard bound else { return }
        #expect(ForeignWitness.headerIsNorm(attested: 45, probed: 45))
        #expect(ForeignWitness.headerIsNorm(
            assets: roll(trueCount: 45, falseCount: 0)
        ))
    }

    /// The old gate's exact boundary — 60% of 50 — passed on a point
    /// estimate sitting ON the bar, which is not evidence of clearing it.
    /// Wilson lower bound 0.462.
    @Test
    func thirtyOfFiftyRefuses() {
        #expect(ForeignWitness.trueRateLowerBound(attested: 30, probed: 50)
            < 0.6)
        guard bound else { return }
        #expect(!ForeignWitness.headerIsNorm(attested: 30, probed: 50))
        #expect(!ForeignWitness.headerIsNorm(
            assets: roll(trueCount: 30, falseCount: 20)
        ))
    }

    /// Small-n still refuses. 5/5 is a perfect sample and still only proves
    /// a true rate above 0.566.
    @Test
    func fiveOfFiveRefuses() {
        guard bound else { return }
        #expect(!ForeignWitness.headerIsNorm(attested: 5, probed: 5))
        #expect(!ForeignWitness.headerIsNorm(
            assets: roll(trueCount: 5, falseCount: 0)
        ))
        #expect(!ForeignWitness.headerIsNorm(attested: 1, probed: 1))
        #expect(!ForeignWitness.headerIsNorm(attested: 0, probed: 0))
    }

    /// All-true collapses to L = n/(n + z²), so the floor the bound implies
    /// is n = 6 — the only absolute count left, and derived rather than
    /// typed. If z or the bar ever moves, this is the test that says so.
    @Test
    func theImpliedFloorIsSixPerfectFrames() {
        guard bound else { return }
        #expect(!ForeignWitness.headerIsNorm(attested: 5, probed: 5))
        #expect(ForeignWitness.headerIsNorm(attested: 6, probed: 6))
    }

    /// A roll that armed for real reasons keeps arming: 140-of-200
    /// camera-true is 70% with the sample to back it (L = 0.633). The
    /// tightening lands only where the old gate was guessing — the same 70%
    /// read off 50 frames (L = 0.562) is now honestly undecided, and the
    /// doctrine stands down there rather than convicting on a coin flip.
    @Test
    func aWellAttestedRollKeepsArming() {
        guard bound else { return }
        #expect(ForeignWitness.headerIsNorm(attested: 140, probed: 200))
        #expect(ForeignWitness.headerIsNorm(
            assets: roll(trueCount: 140, falseCount: 60)
        ))
        #expect(!ForeignWitness.headerIsNorm(attested: 35, probed: 50))
    }

    /// The bar is strictly above 60%: a roll whose true rate IS 60% never
    /// clears it, at any sample size, because the bound approaches 0.6 from
    /// below. Stated so nobody reads the strict comparison as an oversight.
    @Test
    func anExactSixtyPercentRateNeverClears() {
        guard bound else { return }
        #expect(!ForeignWitness.headerIsNorm(attested: 1_800, probed: 3_000))
        #expect(ForeignWitness.headerIsNorm(attested: 1_900, probed: 3_000))
    }

    // MARK: - The norm reaches the doctrine

    /// The stack the count silenced. On the 45/45 roll the attested index
    /// has to speak the owner's names again — an empty index is what let a
    /// press save through, because `speaksOnlyUnattestedNames` cannot fire
    /// on an empty attested set.
    @Test
    func theAttestedIndexSpeaksOnTheMidPassRoll() {
        guard bound else { return }
        let assets = roll(trueCount: 45, falseCount: 0)
        var signals: [String: VisionSignals] = [:]
        for asset in assets {
            signals[asset.stableID] = VisionSignals(
                assetID: asset.stableID,
                aestheticScore: 0.6,
                sceneDescription: "a football match at Old Trafford"
            )
        }
        let attested = ForeignWitness.attestedNamePhrases(
            assets: assets, signals: signals
        )
        #expect(attested.contains("old trafford"))

        let save = AssetRecord(
            stableID: "press-save",
            creationDate: Date(timeIntervalSince1970: 1_723_100_000),
            pixelWidth: 1200,
            pixelHeight: 800,
            hasCameraMetadata: false
        )
        // The header reading is the CALLER'S now (see `ProvenanceVerdict`):
        // this save's header was read and found absent, which is the
        // convicting reading both callers would hand it.
        #expect(save.provenance.headerProvenAbsent)
        #expect(ForeignWitness.speaksOnlyUnattestedNames(
            save,
            headerless: save.provenance.headerProvenAbsent,
            sentence: "a Newcastle United player lifting a trophy",
            attested: attested
        ))
    }

    // MARK: - The switch

    /// The gate the ablation restores, pinned directly. The switch is an
    /// environment flag read once per process, so what it returns to is
    /// stated here in both sweep halves: 45/45 refused, the 30-of-50 point
    /// estimate waved through, small-n refused for the wrong reason.
    @Test
    func theRestoredCountGateIsTheOldOne() {
        #expect(!ForeignWitness.headerIsNormByCount(attested: 45, probed: 45))
        #expect(ForeignWitness.headerIsNormByCount(attested: 30, probed: 50))
        #expect(!ForeignWitness.headerIsNormByCount(attested: 5, probed: 5))
    }

    /// ABLATION: with the rule off, the norm reads exactly as it did before
    /// the fix — `REPLAY_DISABLE=wall.evidenceArmsTheNorm` puts the mid-pass
    /// roll back under the count that silenced it.
    @Test
    func theAblatedRuleRestoresTheFiftyGate() {
        guard !bound else { return }
        #expect(!ForeignWitness.headerIsNorm(attested: 45, probed: 45))
        #expect(!ForeignWitness.headerIsNorm(
            assets: roll(trueCount: 45, falseCount: 0)
        ))
        #expect(ForeignWitness.headerIsNorm(attested: 30, probed: 50))
    }
}
