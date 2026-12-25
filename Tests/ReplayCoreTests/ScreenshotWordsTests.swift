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
        of shot: AssetRecord = shot,
        regions: Int?, words: [RecognizedTextLine]?, plate: GreyPlate? = nil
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
            configuration: configuration,
            plates: plate.map { [shot.stableID: $0] } ?? [:]
        ).decisions.first?.disposition
    }

    /// A busy picture with this much of the plate flat above and below it, or
    /// on either side.
    private static func plate(
        bars: (first: Int, last: Int), beside: Bool = false, tone: UInt8 = 0
    ) throws -> GreyPlate {
        let (width, height) = beside ? (96, 44) : (44, 96)
        let grey: [UInt8] = (0..<width * height).map { at in
            let line = beside ? at % width : at / width
            let lines = beside ? width : height
            guard line >= bars.first, line < lines - bars.last else { return tone }
            return UInt8(40 + (at * 37 + line * 11) % 180)
        }
        return try #require(GreyPlate(width: width, height: height, grey: grey))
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

    @Test("Somebody's picture between two bars is a photo viewer: it goes", arguments: [
        (false, UInt8(0)), (true, 0), (false, 255),
    ])
    func aPhotoViewerGoes(beside: Bool, tone: UInt8) throws {
        let plate = try Self.plate(bars: (18, 18), beside: beside, tone: tone)
        #expect(
            (Self.disposition(regions: 0, words: nil, plate: plate)
                == .junk(reason: .screenshot))
                != RuleSwitches.isDisabled("wall.pictureBetweenBars")
        )
    }

    @Test("One bar, a thin edge and no bar at all are a picture", arguments: [
        (18, 0), (3, 3), (0, 0),
    ])
    func aPictureWithAnEdgeStays(first: Int, last: Int) throws {
        let plate = try Self.plate(bars: (first, last))
        #expect(Self.disposition(regions: 0, words: nil, plate: plate) == .available)
    }

    @Test("A photograph may have a frame of its own, and a favourite is a choice")
    func onlyAScreenshotIsAViewer() throws {
        let plate = try Self.plate(bars: (18, 18))
        var photograph = Self.shot
        photograph.isScreenshot = false
        var favourite = Self.shot
        favourite.isFavorite = true
        for picture in [photograph, favourite] {
            #expect(
                Self.disposition(of: picture, regions: 0, words: nil, plate: plate)
                    == .available
            )
        }
    }
}
