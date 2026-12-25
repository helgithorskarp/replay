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

    /// A busy picture on a mount that shows this much above and below it, or
    /// on either side. The mount's tone may change from top to bottom.
    private static func plate(
        bands: (first: Int, last: Int), beside: Bool = false,
        tone: (Int) -> UInt8 = { _ in 0 }
    ) throws -> GreyPlate {
        let (width, height) = beside ? (96, 54) : (54, 96)
        let grey: [UInt8] = (0..<width * height).map { at in
            let line = beside ? at % width : at / width
            let lines = beside ? width : height
            guard line >= bands.first, line < lines - bands.last
            else { return tone(at / width) }
            return UInt8(60 + (at * 37 + line * 11) % 180)
        }
        return try #require(GreyPlate(width: width, height: height, grey: grey))
    }

    private static let story = AssetRecord(
        stableID: "story", creationDate: shot.creationDate, mediaType: .photo,
        pixelWidth: 1_242, pixelHeight: 2_208, hasCameraMetadata: false
    )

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

    @Test("A picture on a mount came off a screen: it goes", arguments: [
        false, true,
    ])
    func aPictureOnAMountGoes(beside: Bool) throws {
        let black = try Self.plate(bands: (18, 18), beside: beside)
        let changing = try Self.plate(bands: (18, 18), beside: beside) {
            UInt8(40 + $0)
        }
        for plate in [black, changing] {
            for picture in [Self.shot, Self.story] {
                #expect(
                    (Self.disposition(
                        of: picture, regions: 0, words: nil, plate: plate
                    ) != .available)
                        != RuleSwitches.isDisabled("wall.pictureOnAMount")
                )
            }
        }
    }

    @Test("One band, a thin edge and no band at all are a picture", arguments: [
        (18, 0), (3, 3), (0, 0),
    ])
    func aPictureWithAnEdgeStays(first: Int, last: Int) throws {
        let plate = try Self.plate(bands: (first, last))
        for picture in [Self.shot, Self.story] {
            #expect(
                Self.disposition(of: picture, regions: 0, words: nil, plate: plate)
                    == .available
            )
        }
    }

    @Test("A clear sky over dark water ends where the land begins")
    func aSkyIsNotABand() throws {
        let grey: [UInt8] = (0..<54 * 96).map { at in
            let (x, y) = (at % 54, at / 54)
            let hill = 30 + (x * 5) % 24
            return y < hill ? UInt8(200 - y) : y < 70 ? UInt8(40 + (x * y) % 90) : 12
        }
        let plate = try #require(GreyPlate(width: 54, height: 96, grey: grey))
        #expect(!plate.liesOnAMount)
    }

    @Test("A frame around a photograph is its own, and a favourite is a choice")
    func onlyAScreenIsAMount() throws {
        let plate = try Self.plate(bands: (18, 18))
        var taken = Self.story
        taken.hasCameraMetadata = true
        var unread = Self.story
        unread.hasCameraMetadata = nil
        var squarer = Self.story
        squarer.pixelHeight = 1_600
        var favourite = Self.shot
        favourite.isFavorite = true
        for picture in [taken, unread, squarer, favourite] {
            #expect(
                Self.disposition(of: picture, regions: 0, words: nil, plate: plate)
                    == .available
            )
        }
    }
}
