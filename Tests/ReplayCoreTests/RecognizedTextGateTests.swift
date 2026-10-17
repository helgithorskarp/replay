import Foundation
import Testing
@testable import ReplayCore

/// Synthetic OCR observations exercise corroboration, confidence and provenance.
/// Names, phrases and scenes are invented; no device-library readings are used.
@Suite
struct RecognizedTextGateTests {
    private func frame(
        _ lines: [(String, Double)],
        described: String? = nil,
        speakable: Bool = true
    ) -> RecognizedTextGate.Frame {
        RecognizedTextGate.Frame(
            lines: lines.map { RecognizedTextLine(text: $0.0, confidence: $0.1) },
            sceneDescription: described,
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
    func aDescriberThatAgreesRescuesTheSameFrame() {
        let reading = RecognizedTextGate.read(frames: [frame(
            [("ZEPHYR STADIUM", 1.0)],
            described: "A screen shows an unrelated musical performance"
        )])
        #expect(reading.placeName == nil)
        let named = RecognizedTextGate.read(frames: [frame(
            [("LANTERN THEATRE", 1.0)],
            described: "A lantern theatre entrance has bright windows"
        )])
        #expect(named.placeName == "Lantern Theatre")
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

/// Invented scene descriptions preserve the subject-versus-backdrop contracts.
@Suite
struct SceneDescriptionRoleTests {
    @Test
    func whatTheyStandInFrontOfIsASetting() {
        let sentence = "Four people pose for a photo in front of a cabin "
            + "surrounded by shrubs, with a path and a blue fence visible"
        #expect(SceneDescriptionReader.peopleAreSubject(of: sentence))
        let read = SceneDescriptionReader.reading(of: sentence, avoiding: [])
        #expect(read?.phrase == "cabin")
        #expect(read?.role == .setting)
    }

    @Test
    func whatTheyAreHoldingIsACompanion() {
        let sentence = "Three people are standing outside, holding a small trophy"
        #expect(SceneDescriptionReader.peopleAreSubject(of: sentence))
        let read = SceneDescriptionReader.reading(of: sentence, avoiding: [])
        #expect(read?.phrase == "trophy")
        #expect(read?.role == .companion)
    }

    @Test
    func aBabyIsASubjectEvenInAPhotographOfPeople() {
        let sentence = "A woman and a baby are sitting beside a window, "
            + "with the woman holding the baby's hand"
        #expect(SceneDescriptionReader.peopleAreSubject(of: sentence))
        let read = SceneDescriptionReader.reading(of: sentence, avoiding: [])
        #expect(read?.phrase == "baby")
        #expect(read?.role == .subject)
    }

    @Test
    func adogIsStillASubject() {
        let dog = "A large brown dog with short fur is lying beside a green chair"
        #expect(!SceneDescriptionReader.peopleAreSubject(of: dog))
        #expect(SceneDescriptionReader.reading(of: dog, avoiding: [])?.role == .subject)
        let baby = "A newborn baby is sleeping beneath a yellow blanket"
        #expect(!SceneDescriptionReader.peopleAreSubject(of: baby))
    }

    @Test
    func furnitureIsTheRefusal() {
        #expect(SceneDescriptionReader.isFurniture("green chair"))
        #expect(SceneDescriptionReader.isFurniture("room"))
        #expect(!SceneDescriptionReader.isFurniture("brick arches"))
        #expect(!SceneDescriptionReader.isFurniture("brown dog"))
    }

    @Test
    func rolesDoNotReorderTheNouns() {
        let sentences = [
            "A woman is taking a selfie near shrubs and a fountain in the background",
            "Four people pose for a photo in front of a cabin surrounded by shrubs",
            "A striped tiger is walking up a grassy hillside near tall pine trees"
        ]
        for sentence in sentences {
            #expect(SceneDescriptionReader.readings(of: sentence).map(\.phrase)
                == SceneDescriptionReader.subjects(of: sentence))
        }
    }
}
