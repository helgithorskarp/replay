import Foundation
import Testing
@testable import ReplayCore

/// The one content signal the junk doctrine tolerates: SOMEONE IN THE ROOM.
///
/// Measured on camroll1, a foreign 2007-2012 family roll, the semantic walls
/// and the aesthetic floor kill 130 frames and 18 of them carry a face filling
/// at least 1.8% of the frame — two newborns in hospital caps, a baby at a
/// keyboard, a mother reading. 14 of those 18 come off the wall with this
/// guard; the other four carry text over a quarter of the frame and are
/// indistinguishable from a meme by every signal the pipeline has, so they
/// stay condemned. On the owner's own roll the guard moves nothing.
struct BigFaceGuardTests {
    private func asset(_ id: String) -> AssetRecord {
        AssetRecord(
            stableID: id,
            creationDate: Date(timeIntervalSince1970: 1_722_400_000),
            coordinate: nil,
            timeZoneIdentifier: "Atlantic/Reykjavik",
            mediaType: .photo,
            duration: 0,
            pixelWidth: 3024,
            pixelHeight: 4032,
            isFavorite: false,
            isScreenshot: false,
            burstID: nil,
            sourceHints: []
        )
    }

    private func session(_ ids: [String]) -> Session {
        Session(
            id: "s",
            assetIDs: ids,
            startDate: Date(timeIntervalSince1970: 1_722_400_000),
            endDate: Date(timeIntervalSince1970: 1_722_400_600),
            representativeCoordinate: nil,
            localTimeZoneIdentifier: "Atlantic/Reykjavik"
        )
    }

    /// A machine-labelled frame is a utility subject and dies for it — unless
    /// somebody is standing in it. This is camroll1's `ingest-000229`.
    private func machineSignal(
        id: String,
        faces: [NormalizedRect],
        textCoverage: Double,
        textCount: Int
    ) -> VisionSignals {
        VisionSignals(
            assetID: id,
            aestheticScore: 0.60,
            faceRects: faces,
            sceneLabels: [
                SceneLabel("machine", confidence: 0.90),
                SceneLabel("indoor", confidence: 0.40)
            ],
            featureVector: [0.3, 0.2],
            textRegionCount: textCount,
            textRegionCoverage: textCoverage
        )
    }

    @Test
    func oneBigFaceSparesAUtilitySubjectFrame() {
        let signal = machineSignal(
            id: "family",
            faces: [.init(x: 0.35, y: 0.30, width: 0.20, height: 0.20)],
            textCoverage: 0,
            textCount: 0
        )
        #expect(signal.hasBigFace)
        let result = CoreDedupePolicy.run(
            assets: [asset("family")],
            sessions: [session(["family"])],
            signals: ["family": signal]
        )
        #expect(result.availableAssetIDs.contains("family"))
    }

    /// The control: the identical frame with card-sized faces stays junk. A
    /// count-based guard would free both, which is why the bar is an area.
    @Test
    func tinyFacesDoNotSpareAUtilitySubjectFrame() {
        let signal = machineSignal(
            id: "cards",
            faces: [
                .init(x: 0.10, y: 0.10, width: 0.06, height: 0.06),
                .init(x: 0.40, y: 0.10, width: 0.06, height: 0.06)
            ],
            textCoverage: 0,
            textCount: 0
        )
        #expect(!signal.hasBigFace)
        let result = CoreDedupePolicy.run(
            assets: [asset("cards")],
            sessions: [session(["cards"])],
            signals: ["cards": signal]
        )
        #expect(!result.availableAssetIDs.contains("cards"))
    }

    /// A caption laid over a person and a photograph of a person are the same
    /// pixels to a face detector. Text geometry is the only thing that
    /// separates them, so the guard stands down where the frame is full of
    /// writing — the meme case the quality regression suite pins.
    @Test
    func denseTextKeepsABigFaceFrameOnTheWall() {
        let signal = machineSignal(
            id: "meme",
            faces: [.init(x: 0.30, y: 0.30, width: 0.30, height: 0.30)],
            textCoverage: 0.38,
            textCount: 4
        )
        #expect(signal.hasBigFace)
        let result = CoreDedupePolicy.run(
            assets: [asset("meme")],
            sessions: [session(["meme"])],
            signals: ["meme": signal]
        )
        #expect(!result.availableAssetIDs.contains("meme"))
    }

    /// "A confident screenshot is a screenshot even when it is full of
    /// people" is a measured rule, and a face may not undo it: a photographed
    /// squad list and a passport spread both carry card portraits above the
    /// area bar at close range.
    @Test
    func aDefinitiveUtilityLabelOutranksABigFace() {
        let signal = VisionSignals(
            assetID: "shot",
            aestheticScore: 0.60,
            faceRects: [.init(x: 0.30, y: 0.30, width: 0.30, height: 0.30)],
            sceneLabels: [
                SceneLabel("screenshot", confidence: 0.72),
                SceneLabel("people", confidence: 0.60)
            ],
            featureVector: [0.3, 0.2],
            textRegionCount: 0,
            textRegionCoverage: 0
        )
        #expect(CoreDedupePolicy.hasDefinitiveUtilityLabel(signal))
        let result = CoreDedupePolicy.run(
            assets: [asset("shot")],
            sessions: [session(["shot"])],
            signals: ["shot": signal]
        )
        #expect(!result.availableAssetIDs.contains("shot"))
    }
}
