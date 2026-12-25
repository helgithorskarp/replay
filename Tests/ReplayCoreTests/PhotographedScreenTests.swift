import Foundation
import Testing
@testable import ReplayCore

/// Camera photos of a TV showing a game's menu must not ship as a post. The signals are
/// realistic Vision output, and each test pins one way they pass the other walls.
///
/// The classifier reads the screen's content: the top labels are `people` and `adult`,
/// and the screen surfaces only at fourth place (`consumer_electronics` 0.33,
/// `screenshot` 0.21, `sign` 0.28), outside a top-three window. The faces are card
/// portraits, each under 0.7% of the frame.
@Suite
struct PhotographedScreenTests {
    /// A TV across a desk showing a transfer menu.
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

    /// The same screen closer: seven card portraits, `sign` at 0.28 in fourth place.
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

    /// One card zoomed: a sub-percent face and `computer` at 0.38, corroborating screen
    /// vocabulary that a blanket faces veto would ignore.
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

    /// Four faces of company size with a TV behind them: company protects a frame.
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
