import Foundation
import Testing

@testable import ReplayCore

/// The wall nobody knew was there.
///
/// On the owner's 0816 device trace 18 of 19 looks at thermal `fair` came back
/// with no sentence after ~9 s of 4B inference each, and the shipped weights
/// reproduce it on macOS: asked for `DESCRIPTION:`, Qwen3-VL-4B answers in
/// prose — "Looking at the image, I can see two people on jet skis…" — and the
/// reader, which required the trimmed line to *begin* with the bare uppercase
/// label, found nothing. A model that merely bolds its own label failed the
/// same way.
///
/// The prompt asked for three fields until 0821; the other two were the
/// caption, and the caption is a place and a date now. The wall stays,
/// because the sentence it protects is the evidence the editor's arms and the
/// junk walls stand on — the nine seconds are still either kept or thrown
/// away here, and it is pure string work, so it is tested rather than hidden
/// behind Metal.
@Suite("Writer answer")
struct WriterAnswerTests {

    @Test("The format the prompt asks for still reads")
    func canonical() {
        let parsed = WriterAnswer.parse(
            "DESCRIPTION: Two people on jet skis under a blue sky."
        )
        #expect(parsed.description == "Two people on jet skis under a blue sky.")
    }

    /// A THREE-FIELD ANSWER FROM A ONE-FIELD PROMPT still yields its
    /// sentence. Nothing asks for the other two any more, but a model that
    /// remembers the old shape (or invents one) must not cost the look — and
    /// the first-sentence rule in `SceneDescriber.tidyReporting`, not the
    /// parser, is what cuts the rest off.
    @Test("A model that answers with more fields than asked still reads")
    func extraFields() {
        let parsed = WriterAnswer.parse("""
            DESCRIPTION: Two people on jet skis under a blue sky.
            HEADLINE: nobody checked the forecast
            """)
        #expect(parsed.description?.hasPrefix(
            "Two people on jet skis under a blue sky."
        ) == true)
    }

    /// The single most common instruction-tuned habit there is, and the one
    /// that returned three nils after a full generation.
    @Test("Markdown emphasis around the label no longer hides the answer")
    func markdownLabels() {
        let parsed = WriterAnswer.parse(
            "**DESCRIPTION:** Two people on jet skis under a blue sky."
        )
        #expect(parsed.description == "Two people on jet skis under a blue sky.")
    }

    @Test("Bullets and numbering are decoration, not content")
    func bulletsAndNumbers() {
        let parsed = WriterAnswer.parse("1. DESCRIPTION - Two people on jet skis.")
        #expect(parsed.description == "Two people on jet skis.")
    }

    /// A model that talks its way up to the format must not lose the format.
    @Test("A preamble before the label does not eat it")
    func preamble() {
        let parsed = WriterAnswer.parse("""
            Sure! Here is the line you asked for:

            DESCRIPTION: Two people on jet skis.
            """)
        #expect(parsed.description == "Two people on jet skis.")
    }

    /// THE FAILURE ITSELF. This is what the Mac produced on five real
    /// photographs out of five: a good sentence about the photo, wearing none
    /// of the labels. Nothing may be invented from it — the empty parse is the
    /// honest answer, and it is what the new `unlabelled` outcome reports.
    @Test("Prose with no labels stays empty rather than guessing")
    func prose() {
        let parsed = WriterAnswer.parse("""
            Looking at the image, I can see two people on jet skis in the \
            water. The sky is a deep blue with scattered white clouds.
            """)
        #expect(parsed.isEmpty)
    }

    /// The word inside a sentence is not a label. If it were, the tolerant
    /// reading would cut descriptions in half and call it a fix.
    @Test("A label word used as an ordinary word is not a boundary")
    func labelWordInProse() {
        let parsed = WriterAnswer.parse(
            "DESCRIPTION: A newspaper whose headline names the mayor."
        )
        #expect(parsed.description == "A newspaper whose headline names the mayor.")
    }

    /// FIRST OCCURRENCE WINS, and the tail is somebody else's job.
    ///
    /// With three labels the value of one ran to the start of the next, so a
    /// model that restated the format at the end was bounded by its own
    /// restatement. With one label there is no next, and the value runs to the
    /// end of the answer — the boundary moved to `SceneDescriber.tidyReporting`,
    /// which has always kept the first sentence only. What must not happen is
    /// the restatement REPLACING the answer, and that is what this pins.
    @Test("A model restating the format at the end cannot overwrite the answer")
    func firstOccurrenceWins() {
        let parsed = WriterAnswer.parse("""
            DESCRIPTION: Two people on jet skis.

            Answer in exactly this format:
            DESCRIPTION: ...
            """)
        #expect(parsed.description?.hasPrefix("Two people on jet skis.") == true)
    }

    @Test("An empty answer parses to nothing rather than to blanks")
    func empty() {
        #expect(WriterAnswer.parse("").isEmpty)
        #expect(WriterAnswer.parse("\n\n   \n").isEmpty)
    }

    /// The ablation has to put the wall back exactly where it was, or the
    /// comparison it exists for is not a comparison.
    @Test("The strict reading is the one that shipped")
    func strictIsUnchanged() {
        let decorated = "**DESCRIPTION:** Two people on jet skis."
        #expect(WriterAnswer.strict(decorated).isEmpty)
        #expect(
            WriterAnswer.strict("DESCRIPTION: Two people on jet skis.")
                .description == "Two people on jet skis."
        )
        // Last line wins, as it always did.
        #expect(
            WriterAnswer.strict("DESCRIPTION: first\nDESCRIPTION: second")
                .description == "second"
        )
    }
}
