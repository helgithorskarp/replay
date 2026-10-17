import Foundation
import Testing
@testable import ReplayCore

/// Four camera photos of a TV showing a football game's transfer-market UI
/// shipped as a feed post captioned "made it to Hub Store Newitem" on
/// 2026-08-15. Every signal below is the REAL Vision output for those frames,
/// read out of the device snapshot (`index-noon.json`, stableIDs 7EE5BE71,
/// A1A934CD, A2954111, 5C200ECD). They defeated every wall at once, and each
/// test here pins the specific hole they went through.
///
/// WHY THE CLASSIFIER CANNOT SAVE US: the screen shows a grid of player
/// cards, so the top labels are `people` and `adult` — the classifier reads
/// the screen's CONTENT, and the screen itself surfaces only at position four
/// (`consumer_electronics` 0.33, `screenshot` 0.21, `sign` 0.28), under the
/// old arm's prefix(3)/0.34 window. The faces are the card portraits: three
/// to seven rects, every one under 0.7% of the frame.
@Suite
struct PhotographedScreenTests {
    /// stableID 7EE5BE71: TV across a desk, FUT "Send To Transfer List".
    private var fifaTV: VisionSignals {
        VisionSignals(
            assetID: "fifa-tv",
            aestheticScore: 0.61,
            isUtility: true,
            faceRects: [
                NormalizedRect(x: 0.30, y: 0.40, width: 0.060, height: 0.048),
                NormalizedRect(x: 0.45, y: 0.40, width: 0.052, height: 0.040),
                NormalizedRect(x: 0.60, y: 0.40, width: 0.047, height: 0.036)
            ],
            sceneLabels: [
                SceneLabel("people", confidence: 0.47),
                SceneLabel("adult", confidence: 0.47),
                SceneLabel("machine", confidence: 0.33),
                SceneLabel("consumer_electronics", confidence: 0.33),
                SceneLabel("computer", confidence: 0.28),
                SceneLabel("computer_monitor", confidence: 0.28)
            ],
            textRegionCount: 1,
            textRegionCoverage: 0.011
        )
    }

    /// stableID A1A934CD: the same screen closer up — seven card portraits,
    /// `sign` at 0.28 in fourth place.
    private var fifaCards: VisionSignals {
        VisionSignals(
            assetID: "fifa-cards",
            aestheticScore: 0.63,
            isUtility: true,
            faceRects: (0..<7).map {
                NormalizedRect(
                    x: 0.1 + Double($0) * 0.11, y: 0.42,
                    width: 0.058, height: 0.055
                )
            },
            sceneLabels: [
                SceneLabel("adult", confidence: 0.78),
                SceneLabel("people", confidence: 0.78),
                SceneLabel("structure", confidence: 0.28),
                SceneLabel("sign", confidence: 0.28),
                SceneLabel("document", confidence: 0.21),
                SceneLabel("screenshot", confidence: 0.21)
            ],
            textRegionCount: 3,
            textRegionCoverage: 0.05
        )
    }

    /// stableID A2954111: one card zoomed — a single sub-percent face, and
    /// `computer` at 0.38, which IS corroborating screen vocabulary. Only the
    /// blanket faces-veto kept the utility bit from converting.
    private var fifaZoom: VisionSignals {
        VisionSignals(
            assetID: "fifa-zoom",
            aestheticScore: 0.64,
            isUtility: true,
            faceRects: [
                NormalizedRect(x: 0.4, y: 0.35, width: 0.08, height: 0.075)
            ],
            sceneLabels: [
                SceneLabel("people", confidence: 0.63),
                SceneLabel("adult", confidence: 0.63),
                SceneLabel("cord", confidence: 0.45),
                SceneLabel("machine", confidence: 0.39),
                SceneLabel("consumer_electronics", confidence: 0.39),
                SceneLabel("computer", confidence: 0.38)
            ],
            textRegionCount: 0,
            textRegionCoverage: 0
        )
    }

    /// A real group photo shot from across a room: four faces of company
    /// size, indoors, with a TV visible behind them. The widened arm must
    /// not touch it — company is what protects a frame.
    private var groupWithTV: VisionSignals {
        VisionSignals(
            assetID: "group-tv",
            aestheticScore: 0.71,
            isUtility: false,
            faceRects: (0..<4).map {
                NormalizedRect(
                    x: 0.15 + Double($0) * 0.2, y: 0.3,
                    width: 0.11, height: 0.13
                )
            },
            sceneLabels: [
                SceneLabel("people", confidence: 0.93),
                SceneLabel("adult", confidence: 0.9),
                SceneLabel("television", confidence: 0.4)
            ]
        )
    }

    @Test
    func aGridOfCardPortraitsOnAScreenIsAScreen() {
        #expect(CoreDedupePolicy.isPhotographedScreen(fifaTV))
        #expect(CoreDedupePolicy.isPhotographedScreen(fifaCards))
    }

    @Test
    func facesOnTheScreenDoNotVetoTheUtilityBit() {
        // `computer` 0.38 corroborates the utility bit; the one face in the
        // frame is a card portrait covering 0.6% — content, not company.
        #expect(
            CoreDedupePolicy.isCorroboratedUtility(
                fifaZoom, configuration: .default
            )
        )
    }

    @Test
    func companyStillVetoesEverything() {
        #expect(!CoreDedupePolicy.isPhotographedScreen(groupWithTV))
        #expect(
            !CoreDedupePolicy.isCorroboratedUtility(
                groupWithTV, configuration: .default
            )
        )
    }

    @Test
    func junkAttributionNamesTheScreen() {
        for signal in [fifaTV, fifaCards] {
            #expect(
                CoreDedupePolicy.junkAttribution(signal) != nil,
                Comment(rawValue: signal.assetID)
            )
        }
    }
}
