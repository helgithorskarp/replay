import Foundation
import Testing

@testable import ReplayCore

/// H1 — A PHOTOSHOOT IS ONE POST.
///
/// The defect, measured on the feed the owner judged on 0822: his Meta-sign
/// shoot is thirty-three frames inside thirty-five seconds. The near-dupe
/// wall collapsed thirty-one of them, correctly, and the two that survived
/// are the two SHOTS — five people, then two. The feed shipped them as
/// separate one-frame heroes twenty-four slots apart, one of them out of a
/// month footnotes bag. His January family shoot is the same shape at
/// fifty-seven seconds — three faces, then four — and neither frame shipped
/// at all: every candidate either event ever produced was a one-frame hero,
/// because at two frames no story archetype was offered.
///
/// So the law is about what survives dedupe inside one sitting: retakes
/// collapse, distinct shots ship together.
@Suite("The photoshoot law")
struct PhotoshootLawTests {

    private static let epoch = Date(timeIntervalSince1970: 1_754_351_629)

    /// A frame at `second`, holding `faces` faces of `faceWidth`, laid out
    /// left to right from `originX`.
    private func frame(
        _ id: String,
        second: Double,
        faces: Int,
        faceWidth: Double = 0.03,
        originX: Double = 0.3,
        coordinate: Coordinate? = nil
    ) -> (AssetRecord, VisionSignals) {
        var asset = AssetRecord(
            stableID: id,
            creationDate: Self.epoch.addingTimeInterval(second)
        )
        asset.pixelWidth = 4284
        asset.pixelHeight = 5712
        asset.hasCameraMetadata = true
        asset.coordinate = coordinate
        let signal = VisionSignals(
            assetID: id,
            aestheticScore: 0.75,
            faceRects: (0..<faces).map {
                NormalizedRect(
                    x: originX + faceWidth * 2.5 * Double($0),
                    y: 0.45,
                    width: faceWidth,
                    height: faceWidth * 1.35
                )
            },
            sceneLabels: [SceneLabel("people", confidence: 0.9)],
            featureVector: [Double](repeating: 0.1, count: 32)
        )
        return (asset, signal)
    }

    private func context(
        _ built: [(AssetRecord, VisionSignals)]
    ) -> PostGenerationContext {
        var signals: [String: VisionSignals] = [:]
        for (_, signal) in built { signals[signal.assetID] = signal }
        return PostGenerationContext(
            assets: built.map(\.0),
            signals: signals,
            configuration: .default
        )
    }

    // MARK: - The law fires

    /// HIS META SHOOT, in its own numbers: two dedupe survivors twenty-six
    /// seconds apart, five faces then two, every face at roughly a tenth of a
    /// percent of the frame. The wide shot is exactly why the roll's life bar
    /// must not be the cast test's bar.
    @Test
    func theMetaShootIsOneShootOfTwoShots() {
        let built = [
            frame("meta-a", second: 0, faces: 5, faceWidth: 0.032),
            frame("meta-b", second: 26, faces: 2, faceWidth: 0.028),
        ]
        let ctx = context(built)
        let pool = built.map(\.0)
        #expect(PostCandidateGenerator.isOneSitting(pool, context: ctx))
        if RuleSwitches.isDisabled("gen.photoshootLaw") {
            #expect(!PostCandidateGenerator.isPhotoshoot(pool, context: ctx))
        } else {
            #expect(PostCandidateGenerator.isPhotoshoot(pool, context: ctx))
            #expect(
                PostCandidateGenerator.shootShots(pool, context: ctx).count == 2
            )
        }
    }

    /// HIS JANUARY FAMILY, fifty-seven seconds and three faces then four. The
    /// old face mercy in the publication gate asked for a 1.5x ratio and
    /// convicted this pair, because four over three is 1.33.
    @Test
    func aThreeToFourCastChangeIsAShootAndNotATwin() {
        let built = [
            frame("jan-a", second: 0, faces: 3, faceWidth: 0.14),
            frame("jan-b", second: 57, faces: 4, faceWidth: 0.09),
        ]
        let ctx = context(built)
        guard !RuleSwitches.isDisabled("gen.photoshootLaw") else { return }
        #expect(PostCandidateGenerator.isPhotoshoot(built.map(\.0), context: ctx))
        #expect(
            PostCandidateGenerator.castChanged(
                built[0].0, built[1].0, context: ctx
            )
        )
    }

    /// THE SAME CAST STANDING SOMEWHERE ELSE IS NOT A SHOT CHANGE, and this
    /// is a REMOVED arm rather than a missing one. An arrangement clause was
    /// built here — same count, faces moved further than `retakeFaceRectSpread`
    /// — and measured off again: it carried no case on his roll the count arm
    /// did not already carry, and it produced a false one (two frames of a
    /// room five seconds apart where one person had shifted, which the
    /// publication gate then had no arm left to convict).
    @Test
    func theSameCountRearrangedIsNotAShootOnItsOwn() {
        let built = [
            frame("pose-a", second: 0, faces: 2, faceWidth: 0.10, originX: 0.1),
            frame("pose-b", second: 30, faces: 2, faceWidth: 0.22, originX: 0.55),
        ]
        #expect(
            !PostCandidateGenerator.isPhotoshoot(
                built.map(\.0), context: context(built)
            )
        )
    }

    // MARK: - The law stands down

    /// A RE-TAKE IS STILL A RE-TAKE. Same cast, same places, one second
    /// apart: nothing changed, so there is no shoot and every twin rule keeps
    /// its target.
    @Test
    func oneShotFiredTwiceIsNotAShoot() {
        let built = [
            frame("take-a", second: 0, faces: 3),
            frame("take-b", second: 1, faces: 3),
        ]
        #expect(
            !PostCandidateGenerator.isPhotoshoot(
                built.map(\.0), context: context(built)
            )
        )
    }

    /// NOBODY IN EITHER FRAME IS NEVER A CAST CHANGE. A landscape
    /// photographed twice is a re-take; if this said otherwise every pair of
    /// scenery frames in the library would become a "shoot".
    @Test
    func sceneryPhotographedTwiceIsNotAShoot() {
        let built = [
            frame("view-a", second: 0, faces: 0),
            frame("view-b", second: 40, faces: 0),
        ]
        #expect(
            !PostCandidateGenerator.isPhotoshoot(
                built.map(\.0), context: context(built)
            )
        )
    }

    /// THE SITTING IS THE UNIT. Two genuinely different pictures four minutes
    /// apart are two moments of a day, not two set-ups of one shoot —
    /// `sittingChainGap` is what the rest of the pipeline means by "still the
    /// same beat" and this rule may not mean anything wider.
    @Test
    func acrossASittingGapThereIsNoShoot() {
        let built = [
            frame("far-a", second: 0, faces: 3),
            frame("far-b", second: 240, faces: 5),
        ]
        let ctx = context(built)
        #expect(!PostCandidateGenerator.isOneSitting(built.map(\.0), context: ctx))
        #expect(!PostCandidateGenerator.isPhotoshoot(built.map(\.0), context: ctx))
    }

    /// THE CAMERA MAY NOT HAVE TRAVELLED. Inside the clock window but a
    /// hundred kilometres apart is a clock that is lying — an import, a
    /// restored file, a wrong timestamp — and the place clause is the
    /// segmenter's own `occasionMergeMaximumKilometers`.
    @Test
    func aSittingCannotCrossThePlaceBar() {
        let built = [
            frame(
                "here", second: 0, faces: 3,
                coordinate: Coordinate(latitude: 37.48, longitude: -122.15)
            ),
            frame(
                "there", second: 30, faces: 5,
                coordinate: Coordinate(latitude: 64.14, longitude: -21.94)
            ),
        ]
        #expect(
            !PostCandidateGenerator.isPhotoshoot(
                built.map(\.0), context: context(built)
            )
        )
    }
}
