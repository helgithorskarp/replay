import Foundation
import Testing
@testable import ReplayCore

/// THE DOOR THAT WAS ONLY CLOSED ON THE HARNESS (post "aston martin and red
/// bull", 0816): the probe's pixel-read rescue is qualified by the witness
/// doctrine, but the qualification asked `hasCameraMetadata == false` — a
/// PROBED answer. Every harness library is fully probed; his phone is not,
/// and mid-pass the press photograph's frame sat at `nil`, so the witness
/// test declined to fire and the rescue swung open.
///
/// The roll's own `CameraHeaderPrior` already answers for an unread header
/// (his photo/no-GPS cell measures 0.07). It answers here for QUALIFICATION
/// only: refusing a rescue returns the frame to the walls it would have faced
/// anyway, so `nil` still convicts nowhere.
@Suite(.serialized)
struct UnprobedRescueDoorTests {
    /// Unprobed, and the roll says a frame in this cell almost never carries
    /// a header: the frame answers the witness test, and its unattested names
    /// refuse it the rescue.
    @Test
    func anUnprobedFrameTheRollCallsHeaderlessAnswersTheWitness() {
        guard !RuleSwitches.isDisabled("wall.unprobedDoesNotUnlockTheRescue")
        else { return }
        var asset = rescueAsset("unprobed-low")
        asset.hasCameraMetadata = nil
        asset.cameraHeaderLikelihood = 0.07
        #expect(CoreDedupePolicy.headerlessForRescueQualification(asset))
        #expect(
            CoreDedupePolicy.speaksOnlyUnattestedNames(
                asset, sentence: pressSentence, attested: attestedNames
            )
        )
    }

    /// Unprobed, but this roll's cell overwhelmingly carries headers: the
    /// estimate is not evidence of acquisition, and the rescue stands. A guess
    /// that leans the other way must not become a conviction by the back door.
    @Test
    func anUnprobedFrameTheRollExpectsAHeaderFromKeepsTheRescue() {
        var asset = rescueAsset("unprobed-high")
        asset.hasCameraMetadata = nil
        asset.cameraHeaderLikelihood = 0.85
        #expect(!CoreDedupePolicy.headerlessForRescueQualification(asset))
        #expect(
            !CoreDedupePolicy.speaksOnlyUnattestedNames(
                asset, sentence: pressSentence, attested: attestedNames
            )
        )
    }

    /// A roll with no prior at all — a brand-new library, nothing attested —
    /// reads exactly as it did before.
    @Test
    func anUnprobedFrameWithNoPriorReadsAsBefore() {
        var asset = rescueAsset("unprobed-no-prior")
        asset.hasCameraMetadata = nil
        asset.cameraHeaderLikelihood = nil
        #expect(!CoreDedupePolicy.headerlessForRescueQualification(asset))
        #expect(
            !CoreDedupePolicy.speaksOnlyUnattestedNames(
                asset, sentence: pressSentence, attested: attestedNames
            )
        )
    }

    /// The probed-headerless frame the rule was written for still answers,
    /// whatever the prior would have said.
    @Test
    func aProbedHeaderlessFrameStillAnswers() {
        var asset = rescueAsset("probed-headerless")
        asset.hasCameraMetadata = false
        asset.cameraHeaderLikelihood = 0.9
        #expect(CoreDedupePolicy.headerlessForRescueQualification(asset))
        #expect(
            CoreDedupePolicy.speaksOnlyUnattestedNames(
                asset, sentence: pressSentence, attested: attestedNames
            )
        )
    }

    /// A camera-attested frame is never asked the question — a known header
    /// answers for itself and nothing here can override it.
    @Test
    func anAttestedFrameIsUntouched() {
        var asset = rescueAsset("attested")
        asset.hasCameraMetadata = true
        asset.cameraHeaderLikelihood = 0.05
        #expect(!CoreDedupePolicy.headerlessForRescueQualification(asset))
        #expect(
            !CoreDedupePolicy.speaksOnlyUnattestedNames(
                asset, sentence: pressSentence, attested: attestedNames
            )
        )
    }

    /// GPS is still a full answer: a located frame was made by a capture
    /// device with Location Services on, and the witness test never fires on
    /// it however the header reads.
    @Test
    func aLocatedFrameNeverAnswers() {
        var asset = rescueAsset("unprobed-located")
        asset.hasCameraMetadata = nil
        asset.cameraHeaderLikelihood = 0.07
        asset.coordinate = Coordinate(latitude: 53.4631, longitude: -2.2913)
        #expect(
            !CoreDedupePolicy.speaksOnlyUnattestedNames(
                asset, sentence: pressSentence, attested: attestedNames
            )
        )
    }

    /// A frame whose names the roll's own camera HAS spoken keeps its rescue,
    /// unprobed or not. The doctrine is about unattested names, not about
    /// missing headers.
    @Test
    func anUnprobedFrameSpeakingTheRollsOwnNamesKeepsTheRescue() {
        var asset = rescueAsset("unprobed-lived")
        asset.hasCameraMetadata = nil
        asset.cameraHeaderLikelihood = 0.07
        #expect(
            !CoreDedupePolicy.speaksOnlyUnattestedNames(
                asset,
                sentence: "The stands fill up at Old Trafford before kickoff.",
                attested: attestedNames
            )
        )
    }

    /// ABLATION: with the rule off, an unprobed frame reads exactly as it did
    /// before the fix — the `== false` test alone.
    @Test
    func theAblatedRuleRestoresTheProbedOnlyTest() {
        guard RuleSwitches.isDisabled("wall.unprobedDoesNotUnlockTheRescue")
        else { return }
        var asset = rescueAsset("unprobed-low-ablated")
        asset.hasCameraMetadata = nil
        asset.cameraHeaderLikelihood = 0.07
        #expect(!CoreDedupePolicy.headerlessForRescueQualification(asset))
        #expect(
            !CoreDedupePolicy.speaksOnlyUnattestedNames(
                asset, sentence: pressSentence, attested: attestedNames
            )
        )
    }
}

/// The press photograph's sentence: names the roll's camera has never spoken.
private let pressSentence =
    "Two mechanics work beside an Aston Martin car in the Red Bull garage."

/// Names spoken by this roll's attested, camera-born frames.
private let attestedNames: Set<String> = ["old trafford", "hallgrimskirkja"]

private func rescueAsset(_ id: String) -> AssetRecord {
    var asset = AssetRecord(
        stableID: id,
        creationDate: Date(timeIntervalSince1970: 1_700_000_000)
    )
    asset.pixelWidth = 1200
    asset.pixelHeight = 800
    asset.mediaType = .photo
    return asset
}
