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
        let reading = RecognizedTextGate.read(frames: [frame([
            ("AURORA STADIUM", 1.0), ("AURORA STADIUM", 1.0),
            ("AURORA STADIUM", 1.0), ("AURORA STADIUM", 1.0)
        ])])
        #expect(reading.placeName == "Aurora Stadium")
    }

    @Test
    func threeSeparatePanelsAreOneName() {
        let reading = RecognizedTextGate.read(frames: [
            frame([("SILVER", 1.0), ("WILLOW", 1.0), ("GARDENS", 1.0)]),
            frame([("SILVER", 1.0), ("WILLOW", 1.0), ("DENS", 1.0)])
        ])
        #expect(reading.placeName == "Silver Willow Gardens")
    }

    @Test
    func aRunOfCapitalisedFragmentsIsNotAName() {
        let reading = RecognizedTextGate.read(frames: [
            frame([("QZX", 1.0), ("VPK", 1.0), ("MNB", 1.0)]),
            frame([("SILVER", 1.0), ("WILLOW", 1.0), ("GARDENS", 1.0)]),
            frame([("SILVER", 1.0), ("WILLOW", 1.0), ("DENS", 1.0)])
        ])
        #expect(reading.placeName == "Silver Willow Gardens")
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

    @Test
    func theCertificateIsRecognisedWithoutBeingQuoted() {
        let reading = RecognizedTextGate.read(
            frames: [frame([("Einar Por Gudmundsson", 0.5)])],
            ownerNames: ["Einar Þór Guðmundsson"]
        )
        #expect(reading.ownerNameInFrame)
        #expect(reading.placeName == nil)
    }

    @Test
    func nobodyElsesNameMatches() {
        let reading = RecognizedTextGate.read(
            frames: [frame([("Freyr Sigurdur Olafsson", 1.0)])],
            ownerNames: ["Einar Þór Guðmundsson"]
        )
        #expect(!reading.ownerNameInFrame)
    }

    @Test
    func withoutANameToCompareAgainstNothingMatches() {
        let reading = RecognizedTextGate.read(frames: [
            frame([("Einar Por Gudmundsson", 0.5)])
        ])
        #expect(!reading.ownerNameInFrame)
    }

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
