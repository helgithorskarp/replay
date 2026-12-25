import Foundation
import Testing
@testable import ReplayCore

/// A screenshot of a photograph of people is a photograph of people. A profile
/// page with people on it is not, and the text detector alone cannot tell them
/// apart: it finds nothing on half of all screenshots.
@Suite("A screenshot with words on it is a screen")
struct ScreenshotWordsTests {
    private static let shot = AssetRecord(
        stableID: "shot",
        creationDate: Date(timeIntervalSince1970: 1_700_000_000),
        mediaType: .photo,
        pixelWidth: 1_290,
        pixelHeight: 2_796,
        isScreenshot: true
    )

    private static func disposition(
        regions: Int?, words: [RecognizedTextLine]?
    ) -> AssetDisposition? {
        var signal = VisionSignals(
            assetID: shot.stableID,
            aestheticScore: 0.7,
            faceRects: [NormalizedRect(x: 0.3, y: 0.2, width: 0.3, height: 0.2)],
            sceneLabels: [SceneLabel("people", confidence: 0.9)],
            featureVector: [0.2, 0.4]
        )
        signal.textRegionCount = regions
        signal.recognizedText = words
        var configuration = TuningConfiguration.default
        // Neither convicts nor vouches, so only the rule under test speaks.
        configuration.junkProbe = JunkProbe(
            weights: Array(
                repeating: 0,
                count: 2 + JunkProbe.assetScalars(asset: shot, signal: signal).count
            ),
            bias: 0
        )
        return CoreDedupePolicy.run(
            assets: [shot],
            sessions: [Session(
                id: "s", assetIDs: [shot.stableID],
                startDate: shot.creationDate, endDate: shot.creationDate,
                representativeCoordinate: nil, localTimeZoneIdentifier: nil
            )],
            signals: [shot.stableID: signal],
            configuration: configuration
        ).decisions.first?.disposition
    }

    @Test("Faces and no text at all: somebody's picture, and it stays")
    func aPictureOfPeopleStays() {
        #expect(Self.disposition(regions: 0, words: nil) == .available)
        #expect(Self.disposition(regions: 0, words: []) == .available)
    }

    @Test("A word off a shirt is not a screen")
    func aShirtMaySpeak() {
        let shirt = [RecognizedTextLine(text: "United", confidence: 1)]
        #expect(Self.disposition(regions: 0, words: shirt) == .available)
    }

    @Test("Three lines the detector did not see are an app's page: it goes")
    func aPageOfWordsGoes() {
        let page = ["Posts", "Follow", "Message"].map {
            RecognizedTextLine(text: $0, confidence: 1)
        }
        #expect(
            (Self.disposition(regions: 0, words: page)
                == .junk(reason: .screenshot))
                != RuleSwitches.isDisabled("wall.screenshotWords")
        )
    }

    @Test("So does the clock over a phone's screen", arguments: ["9:41", "21:07 |"])
    func theClockGivesItAway(time: String) {
        let clock = [RecognizedTextLine(text: time, confidence: 1)]
        #expect(
            (Self.disposition(regions: 0, words: clock)
                == .junk(reason: .screenshot))
                != RuleSwitches.isDisabled("wall.screenshotWords")
        )
    }

    @Test("Stray marks, a score and a year are neither", arguments: [
        ["|", "o", "-"], ["2:1"], ["2024"], ["99:99"],
    ])
    func marksAreNotWords(read: [String]) {
        let lines = read.map { RecognizedTextLine(text: $0, confidence: 1) }
        #expect(Self.disposition(regions: 0, words: lines) == .available)
    }

    @Test("Text the detector did see still settles it alone")
    func regionsStillCount() {
        #expect(
            Self.disposition(regions: 3, words: nil) == .junk(reason: .screenshot)
        )
    }
}
