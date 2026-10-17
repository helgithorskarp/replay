import Foundation
import Testing
@testable import ReplayCore

/// Every case is a real defect from the 2026-08-15 audit, restated as the
/// descriptions its frames would carry — the editor-catchable set the
/// per-defect study measured at 29 of 31.
struct DescriptionEditorTests {
    @Test
    func threeSchnitzelsAreOnePicture() {
        // Slot 98, "Reykjavík, briefly": all three frames one hand holding
        // the same breaded fried food. Cover stays, twins trim.
        let judgment = DescriptionEditor.judge(
            orderedMemberIDs: ["s1", "s2", "s3"],
            descriptions: [
                "s1": "A hand holding a torn piece of breaded fried meat over a kitchen sink",
                "s2": "A hand holding a torn piece of breaded fried meat over a kitchen sink",
                "s3": "A hand holds the torn breaded fried meat piece over the kitchen sink",
            ]
        )
        #expect(judgment.twinFrames == ["s2", "s3"])
    }

    @Test
    func theCeilingBugIsAnOutlier() {
        // Slot 33: a pest-documentation shot between dog photos.
        let judgment = DescriptionEditor.judge(
            orderedMemberIDs: ["d1", "d2", "bug", "d3"],
            descriptions: [
                "d1": "A white fluffy dog lying on a grey sofa under blankets",
                "d2": "A white dog resting on the sofa beside a red cushion",
                "bug": "An insect stuck on a bare white ceiling above plastic-wrapped window frames",
                "d3": "The white dog asleep on the grey sofa in a daylit room",
            ]
        )
        #expect(judgment.outlierFrames == ["bug"])
    }

    @Test
    func stetsonIsUngrounded() {
        // Slot 0: the model hallucinated a hat brand from Stanford scarves
        // and the caption asserted it with a confidence register. The
        // name-shaped token appears in no description, no label, no place
        // fact — the caption must re-derive.
        let judgment = DescriptionEditor.judge(
            orderedMemberIDs: ["g1", "g2"],
            descriptions: [
                "g1": "A group of people in red and white scarves posing on a doorstep at night",
                "g2": "Twelve people wearing matching red scarves with a white S crest outside a building",
            ],
            headline: "went to Stetson",
            groundedVocabulary: ["august"]
        )
        #expect(judgment.ungroundedNouns == ["Stetson"])
    }

    @Test
    func aGroundedNameSpeaksFreely() {
        // "Premier League" appears in the description — no complaint.
        let judgment = DescriptionEditor.judge(
            orderedMemberIDs: ["m1", "m2"],
            descriptions: [
                "m1": "Footballers warming up on a green pitch with Premier League boards behind",
                "m2": "Players in red kits near the goal at a packed stadium",
            ],
            headline: "April at the Premier League",
            groundedVocabulary: ["april"]
        )
        #expect(judgment.ungroundedNouns.isEmpty)
    }

    @Test
    func aDifferentBeatIsNotAnOutlier() {
        // Measured false positives of the first cut: the sea lion on the
        // waterfront walk, the glowing stage figure at the concert, the
        // smiling baby on the city trip. Isolation alone is not a verdict —
        // a frame is cut only when its own sentence sounds like
        // documentation.
        let judgment = DescriptionEditor.judge(
            orderedMemberIDs: ["w1", "w2", "w3", "seal"],
            descriptions: [
                "w1": "A suspension bridge over the bay behind a couple posing",
                "w2": "A seagull perched on a wooden railing by the water",
                "w3": "A selfie of a man with the bridge far behind",
                "seal": "A brown sea lion resting on a concrete floor next to a thick rope",
            ]
        )
        #expect(judgment.outlierFrames.isEmpty)
    }

    @Test
    func twoScenesAreNotOutliersOfEachOther() {
        // A dinner-and-fireworks evening must not convict its second half:
        // the outlier arm demands four described members and TOTAL noun
        // isolation.
        let judgment = DescriptionEditor.judge(
            orderedMemberIDs: ["a", "b", "c", "d"],
            descriptions: [
                "a": "Friends around a dinner table with wine glasses raised",
                "b": "The dinner table seen from the end, plates cleared",
                "c": "Fireworks bursting over the harbour at night",
                "d": "A crowd watching fireworks from the pier",
            ]
        )
        #expect(judgment.outlierFrames.isEmpty)
    }

    @Test
    func aSittingJudgesItsTwinsByTheClock() {
        // The sparklers pair: one second apart, sentences agreeing on half
        // their words — one beat photographed twice. The SAME sentences
        // months apart are the dog living its life and both stay.
        let woman1 = "A woman with short white hair and glasses smiling while resting her chin on her hand at a dark table"
        let woman2 = "A woman with short white hair and glasses smiling while sitting at a dark table with a lit sparkler"
        let base = Date(timeIntervalSince1970: 1_700_000_000)
        let sitting = DescriptionEditor.judge(
            orderedMemberIDs: ["s1", "s2"],
            descriptions: ["s1": woman1, "s2": woman2],
            captureDates: ["s1": base, "s2": base.addingTimeInterval(1)]
        )
        #expect(sitting.twinFrames == ["s2"])
        let months = DescriptionEditor.judge(
            orderedMemberIDs: ["s1", "s2"],
            descriptions: ["s1": woman1, "s2": woman2],
            captureDates: ["s1": base, "s2": base.addingTimeInterval(86_400 * 60)]
        )
        #expect(months.twinFrames.isEmpty)
        // A different grouping is a different photo: the boys-only shot and
        // the everyone shot describe near-identically, and the face counts
        // are the witness the sentences can't be.
        let g1 = "A group of young men in red and white scarves posing on a doorstep outside a lit building"
        let g2 = "A group of young people in red and white scarves posing on the doorstep outside the lit building"
        let regrouped = DescriptionEditor.judge(
            orderedMemberIDs: ["g1", "g2"],
            descriptions: ["g1": g1, "g2": g2],
            captureDates: ["g1": base, "g2": base.addingTimeInterval(30)],
            faceCounts: ["g1": 4, "g2": 11]
        )
        #expect(regrouped.twinFrames.isEmpty)
    }

    @Test
    func theDogYearKeepsItsVariety() {
        // "a white dog on the couch" and "the dog asleep in its bed by the
        // window" share the dog and survive each other — 0.8 is a verbatim
        // bar, not a subject bar.
        let judgment = DescriptionEditor.judge(
            orderedMemberIDs: ["y1", "y2", "y3"],
            descriptions: [
                "y1": "A white dog lying on a grey couch",
                "y2": "The white dog asleep in its bed by the window",
                "y3": "A white dog running across snowy grass in a garden",
            ]
        )
        #expect(judgment.twinFrames.isEmpty)
    }

    @Test
    func appChromeSmellsLikeAScreen() {
        // The zoo post carried a home clip with a Reels music sticker
        // ("Beat it / Michael Ja…"); a party photo wore a Snapchat caption
        // bar with the username "Sveinar". The describer transcribes both.
        let judgment = DescriptionEditor.judge(
            orderedMemberIDs: ["z1", "sticker"],
            descriptions: [
                "z1": "Two parrots perched on a branch in a tropical enclosure",
                "sticker": "A man in a living room lifting a straw hat, with an Instagram music sticker reading Beat it on the right edge",
            ]
        )
        #expect(judgment.screenSmellFrames == ["sticker"])
        // A bare app name is not chrome: the first cut of this arm trimmed
        // footballers whose kits carry "TikTok" sponsorship from a real
        // stadium afternoon at Old Trafford.
        let clean = DescriptionEditor.judge(
            orderedMemberIDs: ["a", "b", "kit"],
            descriptions: [
                "a": "A man texting on his phone at a cafe table",
                "b": "Friends laughing over coffee cups",
                "kit": "Several footballers in black kits with TikTok sponsorship on the front, standing on a green pitch",
            ]
        )
        #expect(clean.screenSmellFrames.isEmpty)
    }

    @Test
    func wholeFrameBlurSmellsInTheOpeningWords() {
        // Slot 42: every page a smear the aesthetic head scored 0.66-0.71.
        // Bokeh never convicts — the word arrives late, or "in focus" is
        // there to say the photograph has a subject.
        // The first cut of this arm trimmed a laughing baby and a concert
        // crowd on the describer's word alone — so a TRIM needs double
        // evidence: blur in the opening words AND an admission that nothing
        // is readable. Soft-but-readable frames stay.
        let judgment = DescriptionEditor.judge(
            orderedMemberIDs: ["b1", "b2", "baby", "sharp", "bokeh", "focus"],
            descriptions: [
                "b1": "Two blurred figures in a dimly lit indoor space with indistinct background details",
                "b2": "A blurry abstract image of dark shapes against a background of blurred lights",
                "baby": "A blurry photo of a young child with light brown curly hair, mouth open",
                "sharp": "A boy in a yellow hoodie sitting at a classroom desk covered in drawings",
                "bokeh": "A woman smiling at the camera in a dimly lit room with a dark, blurred background",
                "focus": "A blurred background of a person holding a phone, a coffee cup in focus on the table",
            ]
        )
        #expect(judgment.blurFrames == ["b1", "b2"])
        #expect(DescriptionEditor.isWholeFrameBlur(
            "Two blurred figures in motion against a bright background"
        ))
    }

    @Test
    func anAccentedNameIsGroundedByItsFoldedFact() {
        // The caller folds place facts diacritic-insensitive ("reykjavik");
        // the headline keeps its accents ("Reykjavík"). One un-folded side
        // made every accented place name read as a hallucination.
        let judgment = DescriptionEditor.judge(
            orderedMemberIDs: ["r1"],
            descriptions: [
                "r1": "A rainy street with colourful houses under a hillside",
            ],
            headline: "went to Reykjavík",
            groundedVocabulary: ["reykjavik", "august"]
        )
        #expect(judgment.ungroundedNouns.isEmpty)
    }

    @Test
    func undescribedPostsJudgeNothing() {
        let judgment = DescriptionEditor.judge(
            orderedMemberIDs: ["a", "b"],
            descriptions: [:],
            headline: "went to Stetson"
        )
        #expect(judgment.isEmpty)
    }

    /// A FILTER'S TEXT BAND IS CHROME. "A Snapchat filter overlay reading
    /// 'Exposed'" is a sender's typed words burned into pixels — the same
    /// conviction as the caption bar — and two of them rode a formal evening
    /// they never attended. A filter with no text band says neither word and
    /// stays: dog-ears over a grinning kid is somebody's own photograph.
    @Test
    func aFilterTextBandSmellsOfScreensButABareFilterDoesNot() {
        let judgment = DescriptionEditor.judge(
            orderedMemberIDs: ["e1", "e2", "e3"],
            descriptions: [
                "e1": "A young man wearing a black hooded puffer jacket, "
                    + "standing outdoors against a wooden fence, with a "
                    + "Snapchat filter overlay reading \"Exposed\" on the "
                    + "image",
                "e2": "A person sleeping on grass under trees, with a filter "
                    + "text overlay reading \"Vakna\" across the frame",
                "e3": "A smiling child with a dog-ears filter effect on their "
                    + "face, sitting at a kitchen table",
            ]
        )
        #expect(judgment.screenSmellFrames.contains("e1"))
        #expect(judgment.screenSmellFrames.contains("e2"))
        #expect(!judgment.screenSmellFrames.contains("e3"))
    }

    /// THE COVER FALLS WHEN THE REST OF THE POST AGREES WITHOUT IT. A
    /// lecture slide LED a three-frame post whose other two members were one
    /// terrier — the cover exemption and the four-member floor each blocked
    /// the cut on its own. The narrow door demands both: the documentation
    /// frame alone in meaning, and every sibling sharing meaning with
    /// another sibling.
    @Test
    func aDocumentationCoverFallsWhenTheSiblingsCohere() {
        let judgment = DescriptionEditor.judge(
            orderedMemberIDs: ["slide", "dog1", "dog2"],
            descriptions: [
                "slide": "A presentation slide with text projected on a "
                    + "screen in a lecture room with a projector overhead",
                "dog1": "A small white dog lying on a textured gray couch "
                    + "with a blanket",
                "dog2": "A close-up of a white dog's nose surrounded by fur "
                    + "on the couch",
            ]
        )
        #expect(judgment.outlierFrames == ["slide"])
    }

    /// THE MEASURED CASE, VERBATIM. "somewhere in september" opened on
    /// projected Icelandic coursework and then showed a terrier twice; the
    /// synthetic test above passed while the real sentences did not, so the
    /// real sentences are the pin.
    @Test
    func theLectureSlideCoverFallsFromTheRealSentences() {
        let judgment = DescriptionEditor.judge(
            orderedMemberIDs: ["slide", "dog1", "dog2"],
            descriptions: [
                "slide": "In a presentation slide with text in Icelandic, "
                    + "likely in a lecture or conference room, with a person "
                    + "presenting and audience members seated in front of a "
                    + "projector screen",
                "dog1": "A small white dog lying on a textured gray couch "
                    + "with a person\u{2019}s arm and blue clothing visible "
                    + "in the background",
                "dog2": "A close-up of a dog\u{2019}s nose surrounded by "
                    + "white fur",
            ]
        )
        #expect(judgment.outlierFrames == ["slide"])
    }

    /// …AND A TRIO OF STRANGERS CONVICTS NOBODY. Dinner, fireworks and a
    /// receipt share nothing pairwise — there is no agreeing majority for
    /// the receipt to be an outlier FROM, so the two-scene protection the
    /// four-member floor encodes still holds at three.
    @Test
    func aTrioOfStrangersConvictsNobody() {
        let judgment = DescriptionEditor.judge(
            orderedMemberIDs: ["dinner", "fireworks", "receipt"],
            descriptions: [
                "dinner": "Friends around a restaurant table sharing plates "
                    + "of pasta and glasses of wine",
                "fireworks": "Bright bursts exploding over a dark harbour "
                    + "crowded with boats at night",
                "receipt": "A printed receipt with an itemised bill lying on "
                    + "a wooden counter",
            ]
        )
        #expect(judgment.outlierFrames.isEmpty)
    }
}
