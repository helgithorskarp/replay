import Foundation
import Testing
@testable import ReplayCore

/// Round 14 shipped a saved Twitter video into a month bin — `@Treeez`,
/// "Which FOOTBALLER made 2020 their year?", 11.3K quote tweets, 196.9K likes
/// — welded to three photographs of a white dog under "dog took over
/// january". Every signal below is the REAL Vision output for that clip, read
/// out of `library-bloom.json` (stableID DA9D0C96), and the shape of the
/// defect is the whole point: the clip's TOP-LEVEL signal is ONE sampled
/// frame chosen by aesthetic score, and the prettiest of these twelve is the
/// football footage the tweet was carrying.
@Suite
struct ScreenRecordedClipTests {
    private func frame(
        _ time: TimeInterval,
        aesthetic: Double,
        utility: Bool,
        labels: [SceneLabel],
        faces: [NormalizedRect] = []
    ) -> VideoFrameSignal {
        VideoFrameSignal(
            time: time,
            aestheticScore: aesthetic,
            isUtility: utility,
            faceRects: faces,
            sceneLabels: labels
        )
    }

    /// The saved tweet, verbatim: four opening frames of the tweet UI at
    /// `document`/`screenshot` 0.81–0.89, then the football clip it carries,
    /// then a black tail.
    private var savedTweet: VisionSignals {
        let screen = [
            SceneLabel("document", confidence: 0.82),
            SceneLabel("screenshot", confidence: 0.82),
            SceneLabel("people", confidence: 0.11),
            SceneLabel("adult", confidence: 0.11)
        ]
        let footballFace = NormalizedRect(
            x: 0.2866, y: 0.7148, width: 0.3223, height: 0.1813
        )
        return VisionSignals(
            assetID: "saved-tweet",
            // The aesthetic pick: the clip's best-looking frame is the match
            // footage, and it reads as people with a face at company scale.
            aestheticScore: 0.8918,
            isUtility: false,
            faceRects: [footballFace],
            sceneLabels: [
                SceneLabel("adult", confidence: 0.8394),
                SceneLabel("people", confidence: 0.8394)
            ],
            videoFrames: [
                frame(0, aesthetic: 0.63, utility: false, labels: screen),
                frame(2.1, aesthetic: 0.58, utility: false, labels: [
                    SceneLabel("document", confidence: 0.8896),
                    SceneLabel("screenshot", confidence: 0.8896)
                ]),
                frame(4.2, aesthetic: 0.56, utility: true, labels: [
                    SceneLabel("document", confidence: 0.8105),
                    SceneLabel("screenshot", confidence: 0.8105)
                ]),
                frame(6.3, aesthetic: 0.59, utility: true, labels: [
                    SceneLabel("document", confidence: 0.6079),
                    SceneLabel("screenshot", confidence: 0.6079)
                ]),
                frame(8.4, aesthetic: 0.89, utility: false, labels: [
                    SceneLabel("adult", confidence: 0.8394),
                    SceneLabel("people", confidence: 0.8394)
                ], faces: [footballFace]),
                frame(10.5, aesthetic: 0.79, utility: false, labels: [
                    SceneLabel("people", confidence: 0.82),
                    SceneLabel("adult", confidence: 0.82)
                ], faces: [footballFace]),
                frame(12.6, aesthetic: 0.79, utility: false, labels: [
                    SceneLabel("people", confidence: 0.81),
                    SceneLabel("adult", confidence: 0.81)
                ], faces: [footballFace]),
                frame(14.7, aesthetic: 0.83, utility: false, labels: [
                    SceneLabel("people", confidence: 0.70),
                    SceneLabel("soccer", confidence: 0.39)
                ], faces: [footballFace]),
                frame(16.8, aesthetic: 0.04, utility: false, labels: [
                    SceneLabel("outdoor", confidence: 0.49),
                    SceneLabel("sky", confidence: 0.49)
                ]),
                frame(18.9, aesthetic: 0.04, utility: false, labels: [
                    SceneLabel("outdoor", confidence: 0.49),
                    SceneLabel("sky", confidence: 0.49)
                ]),
                frame(21, aesthetic: 0.04, utility: false, labels: [
                    SceneLabel("outdoor", confidence: 0.49),
                    SceneLabel("sky", confidence: 0.49)
                ]),
                frame(23.1, aesthetic: 0.04, utility: false, labels: [
                    SceneLabel("outdoor", confidence: 0.49),
                    SceneLabel("sky", confidence: 0.49)
                ])
            ],
            textRegionCount: 0,
            textRegionCoverage: 0
        )
    }

    /// A family evening with the television on in the corner: ONE sampled
    /// frame reads the screen, the rest read the room.
    private var eveningWithATVInIt: VisionSignals {
        VisionSignals(
            assetID: "evening",
            aestheticScore: 0.62,
            isUtility: false,
            faceRects: [
                NormalizedRect(x: 0.3, y: 0.3, width: 0.2, height: 0.2)
            ],
            sceneLabels: [SceneLabel("people", confidence: 0.8)],
            videoFrames: (0..<8).map { index in
                frame(
                    Double(index) * 2,
                    aesthetic: 0.6,
                    utility: false,
                    labels: index == 0
                        ? [SceneLabel("screenshot", confidence: 0.85)]
                        : [SceneLabel("people", confidence: 0.8)]
                )
            }
        )
    }

    @Test
    func theClipIsPolledAndNotJustItsPrettiestFrame() {
        // The top-level signal — the aesthetic pick — says people, carries a
        // face at company scale and no text at all. Every wall that reads it
        // alone passes the clip, which is exactly what round 14 shipped.
        #expect(!CoreDedupePolicy.isPhotographedScreen(savedTweet))
        #expect(savedTweet.hasBigFace)
        // The clip's own frames say what it is.
        #expect(CoreDedupePolicy.recordsAScreen(savedTweet))
        #expect(
            CoreDedupePolicy.junkAttribution(savedTweet)
                == "semantic.screenRecordedClip"
        )
    }

    @Test
    func oneScreenFrameIsNotARecordingOfAScreen() {
        #expect(!CoreDedupePolicy.recordsAScreen(eveningWithATVInIt))
    }

    @Test
    func aStillIsNeverJudgedByThisRule() {
        // No sampled frames, no verdict: the arm is about clips and must not
        // reach a photograph, which the other screen walls already own.
        let still = VisionSignals(
            assetID: "still",
            aestheticScore: 0.5,
            isUtility: true,
            sceneLabels: [SceneLabel("screenshot", confidence: 0.99)]
        )
        #expect(!CoreDedupePolicy.recordsAScreen(still))
    }

    @Test
    func theRuleAblates() {
        #expect(
            CoreDedupePolicy.recordsAScreen(savedTweet)
                != RuleSwitches.isDisabled("wall.screenRecordedClip")
        )
    }
}
