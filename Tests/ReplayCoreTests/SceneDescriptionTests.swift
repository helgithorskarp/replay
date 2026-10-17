import Foundation
import Testing
@testable import ReplayCore

/// Invented descriptions exercise subject extraction without private image records.
@Suite
struct SceneDescriptionTests {
    @Test
    func theSubjectIsTheThingThePhotographIsOf() {
        let cases: [(String, String)] = [
            ("A lizard is resting on a flat stone ledge, with a small "
             + "fountain visible in the background", "lizard"),
            ("A white tiger is crossing a grassy enclosure surrounded by pine "
             + "trees and reeds, with a pale cloudy sky in the background",
             "white tiger"),
            ("A bird is standing on a shallow birdbath, with its feet submerged "
             + "in the water", "bird"),
            ("An orange and green tractor is parked on a muddy lane at "
             + "dawn, with a shed and fence visible", "green tractor"),
            ("Several penguins are resting on a sandy platform in an "
             + "aquarium, with a low barrier beside the water",
             "penguins")
        ]
        for (sentence, want) in cases {
            #expect(SceneDescriptionReader.subject(of: sentence) == want)
        }
    }

    @Test
    func theModifierIsNotTheSubject() {
        #expect(
            SceneDescriptionReader.subject(
                of: "A large brown dog with short fur is sitting on a patterned "
                    + "blue couch, appearing alert and curious"
            ) == "brown dog"
        )
        for sentence in [
            "Three women are posing for a selfie in a cafe, with one "
                + "wearing glasses and another in a green shirt",
            "Four people are rowing on a windy day, with a forest edge "
                + "visible in the background"
        ] {
            let got = SceneDescriptionReader.subject(of: sentence)
            #expect(got != "glasses")
            #expect(got != "green shirt")
            #expect(got != "windy day")
        }
    }

    @Test
    func peopleAreNotASubjectAndTheirSettingIsReadInstead() {
        let sentence = "Four people pose for a photo in front of a cabin "
            + "surrounded by shrubs, with a path and a blue fence visible"
        let got = SceneDescriptionReader.subject(of: sentence)
        #expect(got != nil)
        #expect(got != "people")
        #expect(got == "cabin")
        #expect(
            SceneDescriptionReader.subject(
                of: "A woman and a baby are sitting beside a window, with the woman "
                    + "holding the baby's hand"
            ) == "baby"
        )
    }

    @Test
    func aRepeatIsNeverBoughtWithAnUntrueSubject() {
        let sentence = "A brown dog is resting on a blue couch, with its "
            + "head resting on a striped cushion"
        #expect(
            SceneDescriptionReader.subject(of: sentence, avoiding: [])
                == "brown dog"
        )
        #expect(
            SceneDescriptionReader.subject(
                of: sentence, avoiding: ["brown dog"]
            ) == "dog",
            "\(SceneDescriptionReader.subjects(of: sentence))"
        )
        let onlyFurniture = SceneDescriptionReader.subject(
            of: sentence, avoiding: ["brown dog", "dog"]
        )
        #expect(onlyFurniture != nil)
    }

    @Test
    func readTextIsNotSpokenAndRecognisedNamesAre() {
        let misread = "Four people pose together in a hall with a banner in "
            + "the background that reads \"ZEPHYR OAKWILLOW\""
        let got = SceneDescriptionReader.subject(of: misread)
        #expect(got?.contains("oakwillow") != true)
        #expect(got?.contains("zephyr") != true)

        #expect(
            SceneDescriptionReader.subject(
                of: "Four visitors gather beside a new sign for Meta 1 "
                    + "Hacker Way, with shrubs and a cloudy sky in the background"
            ) == "meta"
        )
        #expect(
            SceneDescriptionReader.properNouns(
                in: "An empty hall with the words I AM MUSIC on a poster"
            ).allSatisfy { !$0.hasPrefix("am ") }
        )
    }

    @Test
    func provenanceRefusesSavedPicturesWithoutLookingAtThem() {
        let shot = AssetRecord(
            stableID: "camera", creationDate: .init(), hasCameraMetadata: true
        )
        #expect(SavedContentProvenance.verdict(for: shot) == .ownCamera)

        let screenshot = AssetRecord(
            stableID: "shot", creationDate: .init(), isScreenshot: true
        )
        #expect(SavedContentProvenance.verdict(for: screenshot) == .saved)
        #expect(!SavedContentProvenance.mayDescribe(screenshot))

        let saved = AssetRecord(
            stableID: "png", creationDate: .init(),
            sourceHints: [.savedFromWeb]
        )
        #expect(SavedContentProvenance.verdict(for: saved) == .saved)

        let headerless = AssetRecord(
            stableID: "airdrop", creationDate: .init(), hasCameraMetadata: false
        )
        #expect(SavedContentProvenance.verdict(for: headerless) == .unknown)
        #expect(SavedContentProvenance.mayDescribe(headerless))

        let roll = (0..<250).map {
            AssetRecord(
                stableID: "roll-\($0)", creationDate: .init(),
                pixelWidth: 4032, pixelHeight: 3024, hasCameraMetadata: true
            )
        }
        let shapes = SavedContentProvenance.CameraShapes(assets: roll)
        #expect(shapes.isUsable)
        let oddSize = AssetRecord(
            stableID: "odd", creationDate: .init(),
            pixelWidth: 1080, pixelHeight: 1080, hasCameraMetadata: false
        )
        #expect(
            SavedContentProvenance.verdict(for: oddSize, shapes: shapes)
                == .saved
        )
        let portrait = AssetRecord(
            stableID: "portrait", creationDate: .init(),
            pixelWidth: 3024, pixelHeight: 4032, hasCameraMetadata: false
        )
        #expect(
            SavedContentProvenance.verdict(for: portrait, shapes: shapes)
                == .unknown
        )
        let thin = SavedContentProvenance.CameraShapes(assets: Array(roll.prefix(10)))
        #expect(!thin.isUsable)
        #expect(
            SavedContentProvenance.verdict(for: oddSize, shapes: thin)
                == .unknown
        )
    }
}

@Suite(.serialized)
struct SceneReaderBannedHeadTests {
    private func spokenPhrases(_ sentence: String) -> [String] {
        SceneDescriptionReader.readings(of: sentence).map(\.phrase)
    }

    @Test
    func whatAppearsToBeNeverYieldsWhat() {
        let phrases = spokenPhrases(
            "Four adults are talking in what appears to be a covered courtyard"
        )
        #expect(!phrases.contains { $0 == "what" || $0.hasSuffix(" what") }, "\(phrases)")
    }

    @Test
    func quotedGarmentTextNeverYieldsDone() {
        let phrases = spokenPhrases(
            "Three adults in green shirts with \"DONE\" on them are standing beside a garden wall"
        )
        #expect(!phrases.contains { $0 == "done" || $0.hasSuffix(" done") }, "\(phrases)")
    }

    @Test
    func subordinateClauseNeverLeaksIntoThePhrase() {
        let phrases = spokenPhrases(
            "A man is seated beside a window with a baby, while a woman is moving a chair"
        )
        #expect(!phrases.contains { $0.contains("while") }, "\(phrases)")
        #expect(phrases.contains { $0.hasSuffix("baby") }, "\(phrases)")
    }

    @Test
    func trailingAdverbNeverEndsAPhrase() {
        let phrases = spokenPhrases(
            "A study with a blue velvet chair and green curtains partially drawn"
        )
        #expect(!phrases.contains { $0.hasSuffix("partially") }, "\(phrases)")
    }

    @Test
    func predicativeAdjectiveIsNotAHead() {
        let phrases = spokenPhrases(
            "An older woman poses against a plain blue wall, with her expression neutral"
        )
        #expect(!phrases.contains { $0.hasSuffix("neutral") }, "\(phrases)")
    }

    @Test
    func aLogoIsNeverTheSubject() {
        let description = "Four adults wearing matching green and yellow "
            + "scarves with a 'Q' logo, gathering together beside a "
            + "small pavilion with round windows and soft lighting"
        let phrases = SceneDescriptionReader.readings(of: description)
            .map(\.phrase)
        #expect(!phrases.contains { $0.hasSuffix("logo") }, "\(phrases)")
        let read = SceneDescriptionReader.reading(
            of: description,
            avoiding: ["people", "young people"]
        )
        #expect(read?.phrase.hasSuffix("logo") != true, "\(String(describing: read))")
    }

    @Test
    func aCommaEndsANounPhrase() {
        let scarves = "people gather outside at night, all wearing green and "
            + "yellow scarves with \u{201C}Q\u{201D} logo"
        let phrases = SceneDescriptionReader.readings(of: scarves).map(\.phrase)
        #expect(!phrases.contains { $0.contains("night all") }, "\(phrases)")
        #expect(
            !phrases.contains { $0 == "all" || $0.hasSuffix(" all") },
            "\(phrases)"
        )
        #expect(SceneDescriptionReader.subject(of: scarves) != "night all")
        #expect(phrases.isEmpty, "\(phrases)")
    }

    @Test
    func aLightLevelIsNeverTheLead() {
        let sentence = "A man sits on a chair, a spotted dog looks toward "
            + "the window, both in dim, soft lighting"
        #expect(
            SceneDescriptionReader.subject(of: sentence) != "dim",
            "\(SceneDescriptionReader.subjects(of: sentence))"
        )
    }

    @Test
    func aCommaEndsACapitalisedRun() {
        let sentence = "Spectators gather at Amber Stadium, Winter Festival "
            + "flags displayed"
        #expect(
            SceneDescriptionReader.properNouns(in: sentence)
                .contains("amber stadium"),
            "\(SceneDescriptionReader.properNouns(in: sentence))"
        )
        #expect(SceneDescriptionReader.subject(of: sentence) == "amber stadium")
    }

    @Test
    func aFrontedClauseIsNotTheSubject() {
        #expect(
            SceneDescriptionReader.subject(
                of: "in grayscale, a fluffy brown dog sleeps on a textured "
                    + "blanket"
            ) == "brown dog"
        )
    }

    @Test
    func thePromptsOwnFieldLabelIsNeverASubject() {
        for sentence in [
            "DESCRIPTION: A bicycle with a blank decorative plate, "
                + "painted blue, parked near a fence",
            "description: woman holds fluffy brown dog outdoors, sunlit "
                + "wall, no signs or writing visible"
        ] {
            let phrases = SceneDescriptionReader.subjects(of: sentence)
            #expect(!phrases.contains("description"), "\(phrases)")
        }
    }

    @Test
    func aParticipleNeverQualifiesTheHead() {
        let phrases = SceneDescriptionReader.subjects(
            of: "baby sucking thumb, striped curtain background"
        )
        #expect(!phrases.contains("sucking thumb"), "\(phrases)")
    }

    @Test
    func aPositionallyQualifiedNounNeverLeads() {
        let couch = "a man on a chair with a dog nearby"
        #expect(SceneDescriptionReader.subject(of: couch) != "dog", "\(SceneDescriptionReader.subjects(of: couch))")
        #expect(
            SceneDescriptionReader.reading(of: couch, avoiding: [])?.phrase
                != "dog"
        )
        #expect(
            SceneDescriptionReader.subjects(of: couch).contains("dog"),
            "\(SceneDescriptionReader.subjects(of: couch))"
        )
        #expect(
            SceneDescriptionReader.subject(
                of: "a dog is resting on a blue couch"
            ) == "dog"
        )
    }

    @Test
    func aRepetitionLoopIsNotAWitness() {
        let loop = "Goat" + String(repeating: "oat", count: 40)
        #expect(SceneDescriptionReader.looksDegenerate(loop))
        #expect(SceneDescriptionReader.looksDegenerate(
            "a woman a woman a woman a woman a woman a woman on a path"
        ))
        #expect(SceneDescriptionReader.looksDegenerate(
            "the the the the road home"
        ))
        #expect(!SceneDescriptionReader.looksDegenerate(
            "Several goats grazing on a flat grassy field under warm "
            + "sunlight, with a few animals standing by a fence"
        ))
        #expect(!SceneDescriptionReader.looksDegenerate(
            "Three women in a cafe, one wearing a blue shirt and glasses "
            + "with the other in a green shirt"
        ))
        #expect(SceneDescriptionReader.readings(of: loop).isEmpty)
    }
}
