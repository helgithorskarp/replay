import Foundation
import Testing
@testable import ReplayCore

/// HIS WEIRD POST (0808): a single 1–2 second video as an entire feed post,
/// captioned with its date. A clip shorter than the codebase's own idea of
/// one moment (`oneMomentSpan`, 4s — the span at which a whole POST
/// collapses to a single frame) cannot carry a full-bleed card: there is
/// nothing to watch. It may still ride inside a multi-frame post, where the
/// stills carry the page and the clip is a beat.
@Suite(.serialized)
struct LoneMicroVideoTests {
    private func video(_ id: String, seconds: Double) -> AssetRecord {
        var asset = AssetRecord(
            stableID: id,
            creationDate: Date(timeIntervalSince1970: 1_720_000_000)
        )
        asset.mediaType = .video
        asset.duration = seconds
        asset.pixelWidth = 2160
        asset.pixelHeight = 3840
        asset.hasCameraMetadata = true
        return asset
    }

    @Test
    func aMicroClipNeverStandsAlone() {
        let clip = video("micro", seconds: 1.2)
        let context = PostGenerationContext(
            assets: [clip],
            signals: [
                "micro": VisionSignals(
                    assetID: "micro", aestheticScore: 0.9,
                    sceneLabels: [SceneLabel("outdoor", confidence: 0.9)]
                )
            ],
            configuration: .default
        )
        #expect(
            PostCandidateGenerator.filteredForLonePost([clip], context: context).isEmpty,
            "a 1.2s clip was offered a lone card"
        )
    }

    @Test
    func aRealClipStillStandsAlone() {
        let clip = video("real", seconds: 21)
        let context = PostGenerationContext(
            assets: [clip],
            signals: [
                "real": VisionSignals(
                    assetID: "real", aestheticScore: 0.9,
                    sceneLabels: [SceneLabel("outdoor", confidence: 0.9)]
                )
            ],
            configuration: .default
        )
        #expect(
            !PostCandidateGenerator.filteredForLonePost([clip], context: context).isEmpty,
            "a 21s clip lost its lone card to the micro floor"
        )
    }
}
