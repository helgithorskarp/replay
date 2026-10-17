import Foundation
import Testing
@testable import ReplayCore

/// Pins the documentation wall to signals measured from a real library where
/// these classes shipped into posts: a passport spread whose card portraits
/// register as faces, and an ID badge with structure/wood vocabulary.
struct DocumentationWallTests {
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

    @Test
    func passportSpreadWithCardPortraitFacesIsJunk() {
        let signal = VisionSignals(
            assetID: "passport",
            aestheticScore: 0.55,
            faceRects: [
                NormalizedRect(x: 0.2, y: 0.3, width: 0.05, height: 0.06),
                NormalizedRect(x: 0.6, y: 0.3, width: 0.05, height: 0.06),
            ],
            sceneLabels: [
                SceneLabel("people", confidence: 0.705),
                SceneLabel("adult", confidence: 0.705),
                SceneLabel("document", confidence: 0.205),
                SceneLabel("printed_page", confidence: 0.174),
                SceneLabel("handwriting", confidence: 0.171),
            ],
            featureVector: [0.4, 0.1]
        )
        #expect(EventWorthiness.isDocumentationScene(signal, strict: true))
        let result = CoreDedupePolicy.run(
            assets: [asset("passport")],
            sessions: [
                Session(
                    id: "s",
                    assetIDs: ["passport"],
                    startDate: Date(timeIntervalSince1970: 1_722_400_000),
                    endDate: Date(timeIntervalSince1970: 1_722_400_100),
                    representativeCoordinate: nil,
                    localTimeZoneIdentifier: "Atlantic/Reykjavik"
                )
            ],
            signals: ["passport": signal]
        )
        #expect(!result.availableAssetIDs.contains("passport"))
    }

    /// The wider sibling shot: the card portraits register as *large* faces
    /// (2.8% of frame), which must not exempt a document photo.
    @Test
    func passportWithLargeCardPortraitFacesIsStillJunk() {
        let signal = VisionSignals(
            assetID: "passport-wide",
            aestheticScore: 0.49,
            faceRects: [
                NormalizedRect(x: 0.0, y: 0.80, width: 0.193, height: 0.145),
                NormalizedRect(x: 0.12, y: 0.42, width: 0.122, height: 0.092),
            ],
            sceneLabels: [
                SceneLabel("people", confidence: 0.705),
                SceneLabel("adult", confidence: 0.705),
                SceneLabel("document", confidence: 0.205),
                SceneLabel("printed_page", confidence: 0.174),
                SceneLabel("handwriting", confidence: 0.171),
            ],
            featureVector: [0.4, 0.1]
        )
        #expect(EventWorthiness.isDocumentationScene(signal, strict: true))
    }
}
