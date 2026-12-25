import Foundation
import Testing

@testable import ReplayCore

/// A photoshoot is one post.
///
/// After near-duplicate removal, the survivors of one short sitting can be distinct
/// shots (five people, then two). Without this rule they ship as separate one-frame
/// heroes far apart, or not at all. Retakes collapse; distinct shots ship together.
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

    /// Two survivors 26 seconds apart, five faces then two, each about a tenth of a percent
    /// of the frame. The cast test must not use the library's life bar.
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

    /// Three faces then four, 57 seconds apart: a 1.33 ratio, which a 1.5x face mercy in
    /// the publication gate would refuse.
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

    /// The same cast standing elsewhere is not a shot change. There is deliberately no
    /// arrangement clause: the count arm covers the real cases, and a moved-faces clause
    /// pairs two frames of one room where a person shifted.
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

    /// Same cast, same places, one second apart: a retake.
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

    /// Nobody in either frame is never a cast change, or every pair of scenery frames would
    /// be a shoot.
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

    /// Two different pictures four minutes apart are two moments, not one shoot.
    /// `sittingChainGap` bounds "the same beat".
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

    /// Inside the clock window but 100 km apart means a wrong clock; the limit is the
    /// segmenter's `occasionMergeMaximumKilometers`.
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
