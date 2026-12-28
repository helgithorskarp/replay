import Foundation
import Testing
@testable import ReplayCore

/// Synthetic OCR observations exercise corroboration, confidence and provenance.
/// Names, phrases and scenes are invented; no device-library readings are used.
@Suite
struct RecognizedTextGateTests {
    private func frame(
        _ lines: [(String, Double)],
        speakable: Bool = true
    ) -> RecognizedTextGate.Frame {
        RecognizedTextGate.Frame(
            lines: lines.map { RecognizedTextLine(text: $0.0, confidence: $0.1) },
            mayBeSpokenAbout: speakable
        )
    }

    @Test
    func theRingBoardsNameTheStadium() {
        // Four ring boards in one photograph are one photograph: a name on a wrapper repeats
        // as well. A second picture has to carry it.
        let boards = frame([
            ("AURORA STADIUM", 1.0), ("AURORA STADIUM", 1.0),
            ("AURORA STADIUM", 1.0), ("AURORA STADIUM", 1.0)
        ])
        #expect(RecognizedTextGate.read(frames: [boards]).placeName == nil)
        #expect(RecognizedTextGate.read(frames: [
            boards, frame([("AURORA STADIUM", 0.5)])
        ]).placeName == "Aurora Stadium")
    }

    @Test
    func threeSeparatePanelsAreOneName() {
        // Three observations off three panels of a gate; the second frame reads the third short
        // as `RIUM`, which corroborates it.
        let reading = RecognizedTextGate.read(frames: [
            frame([("CITY", 1.0), ("HARBOUR", 1.0), ("AQUARIUM", 1.0)]),
            frame([("CITY", 1.0), ("HARBOUR", 1.0), ("RIUM", 1.0)])
        ])
        #expect(reading.placeName == "City Harbour Aquarium")
    }

    /// A second picture that has the banner only as far as its edge has seen it too, though
    /// the letter at the edge is half a letter and read as another.
    @Test
    func aBannerCutOffInTheSecondPictureIsTheSameBanner() {
        func read(_ words: String, _ cut: String, _ confidence: Double = 0.5) -> String? {
            RecognizedTextGate.read(
                frames: [frame([(words, 1.0)]), frame([(cut, confidence)])]
            ).placeName
        }
        #expect(read("Harbour Festival", "Harbour Fel") == "Harbour Festival")
        #expect(read("CITY HARBOUR MARKET", "CITY HARBOUR MAF") == "City Harbour Market")
        // Not without the word before it, in its place, nor with more than one letter wrong.
        #expect(read("Harbour Festival", "Fel") == nil)
        #expect(read("Harbour Festival", "Fel Harbour") == nil)
        #expect(read("Harbour Festival", "Harbour Fel You") == nil)
        #expect(read("Harbour Festival", "Harbour Fair") == nil)
        #expect(read("Harbour Festival", "Harbour F") == nil)
        // What was read without a doubt is a word of its own.
        #expect(read("CITY MARKET", "CITY MAP", 1.0) == nil)
        #expect(read("SCHOOL BUS", "SCHOOL BU") == nil)
        // The words cut off in the same picture are no second one.
        #expect(RecognizedTextGate.read(frames: [
            frame([("Harbour Festival", 1.0), ("Harbour Fel", 0.5)])
        ]).placeName == nil)
    }

    /// A child in the same shirt twice, the school bus, the place where the car stood.
    @Test(arguments: [
        "SCHOOL BUS", "LINCOLN SCHOOL BUS", "CAR PARK", "CITY CENTRE CAR PARK",
        "JURASSIC WORLD", "HARBOUR TAXI STATION", "COACH STATION", "BUS LANE",
        "MUSEUM BUS STOP", "VILLAGE CAR LOT",
    ])
    func whatDrivesAndWhatIsWornIsNoPlace(_ words: String) {
        let seen = frame([(words, 1.0)])
        #expect(RecognizedTextGate.read(frames: [seen, seen]).placeName == nil)
    }

    /// A painter, an airport and an inn have such a word in their names, and a museum may
    /// be about cars.
    @Test(arguments: [
        "Van Gogh Museum", "Van Nuys Airport", "Van Cortlandt Park", "Coach House Museum",
        "Harbour Car Museum", "City Bus Museum",
    ])
    func aNameWithAVehicleInItIsAPlace(_ name: String) {
        let seen = frame([(name.uppercased(), 1.0)])
        #expect(RecognizedTextGate.read(frames: [seen, seen]).placeName == name)
    }

    @Test
    func aRunOfCapitalisedFragmentsIsNotAName() {
        let reading = RecognizedTextGate.read(frames: [
            frame([
                ("PUP", 1.0), ("TIC", 1.0), ("HASE", 1.0),
                ("ETS", 1.0), ("ALL", 1.0), ("HA", 1.0)
            ]),
            frame([("CITY", 1.0), ("HARBOUR", 1.0), ("AQUARIUM", 1.0)]),
            frame([("CITY", 1.0), ("HARBOUR", 1.0), ("RIUM", 1.0)])
        ])
        #expect(reading.placeName == "City Harbour Aquarium")
    }

    @Test
    func theAbbreviationIsDroppedAndTheUniversitySurvives() {
        let reading = RecognizedTextGate.read(frames: [
            frame([("Q&ZX NORTHWOOD DINING", 1.0)]),
            frame([("NORTHWOOD DINING", 1.0)]),
            frame([("NORTHW DINING", 1.0)])
        ])
        #expect(reading.placeName == "Northwood Dining")
    }

    // MARK: - The refusals, which are most of the file's value

    @Test
    func aSingleConfidentMisreadIsNeverSpoken() {
        let reading = RecognizedTextGate.read(frames: [
            frame([("41", 1.0), ("ZEPHYR STADIUM", 1.0), ("ORBIT MUSIC", 1.0)])
        ])
        #expect(reading.placeName == nil)
    }

    @Test
    func aSecondReadIsWhatMakesANameSpeakable() {
        // The same perfect read is refused from a single frame and spoken once
        // a second frame agrees.
        let sign = frame([("LANTERN THEATRE", 1.0)])
        #expect(RecognizedTextGate.read(frames: [sign]).placeName == nil)
        #expect(
            RecognizedTextGate.read(frames: [sign, sign]).placeName
                == "Lantern Theatre"
        )
    }

    @Test
    func aSloganReadTwiceIsStillNotAPlace() {
        for lines in [
            [("MAKE TOMORROW", 1.0), ("BETTER AGAIN", 1.0)],
            [("ANOTHER ITEM FROM", 1.0), ("THE DISPLAY", 1.0)],
            [("ORBIT MIX", 1.0)], [("WHO COULD", 1.0)], [("SPECIAL X-ZONE", 1.0)]
        ] {
            let reading = RecognizedTextGate.read(frames: [frame(lines), frame(lines)])
            #expect(reading.placeName == nil)
        }
    }

    @Test
    func oneWordIsNotEnough() {
        let reading = RecognizedTextGate.read(frames: [
            frame([("BELLAMORE", 1.0)]), frame([("BELLAMORE", 1.0)])
        ])
        #expect(reading.placeName == nil)
    }

    @Test
    func aHalfConfidenceLineNeverSpeaks() {
        let reading = RecognizedTextGate.read(frames: [
            frame([("SUNRISE GARDEN", 0.5)]), frame([("SUNRISE GARDEN", 0.5)])
        ])
        #expect(reading.placeName == nil)
    }

    @Test
    func navigationChainsAreInterfaceTextNotPlaces() {
        let reading = RecognizedTextGate.read(frames: [
            frame([("Campus Hub > Store > Catalog", 1.0), ("Choose A Category", 1.0)]),
            frame([("Campus Hub > Store > Catalog", 1.0), ("Confirm Selection", 1.0)])
        ])
        #expect(reading.placeName == nil)
    }

    @Test
    func aScreenIsNotAPlace() {
        let reading = RecognizedTextGate.read(frames: [
            frame([("AURORA STADIUM", 1.0)], speakable: false),
            frame([("AURORA STADIUM", 1.0)], speakable: false)
        ])
        #expect(reading.placeName == nil)
    }

    @Test
    func aDocumentIsNotASign() {
        var lines = (0..<20).map { ("SYNTHETIC PARAGRAPH \($0)", 1.0) }
        lines.append(("DOCUMENT HEADING", 1.0))
        let reading = RecognizedTextGate.read(frames: [frame(lines), frame(lines)])
        #expect(reading.placeName == nil)
    }

    @Test
    func measurementsAndScorelinesAreRefused() {
        let reading = RecognizedTextGate.read(frames: [
            frame([("24/300 VAC", 1.0), ("600 HZ", 1.0)]),
            frame([("24/300 VAC", 1.0), ("600 HZ", 1.0)])
        ])
        #expect(reading.placeName == nil)
    }

    @Test
    func greetingsAreStrippedAndShopFurnitureIsRefused() {
        #expect(RecognizedTextGate.namePhrase(["welcome", "to", "the", "exit"]) == nil)
        #expect(RecognizedTextGate.namePhrase(["juniper", "market"]) == "juniper market")
        #expect(RecognizedTextGate.display("juniper market") == "Juniper Market")
        #expect(RecognizedTextGate.display("MUSEUM OF WONDERS") == "Museum of Wonders")
    }

    @Test
    func noFrameMeansNoClaim() {
        #expect(RecognizedTextGate.read(frames: []).isEmpty)
        #expect(RecognizedTextGate.read(frames: [frame([])]).isEmpty)
    }
}
