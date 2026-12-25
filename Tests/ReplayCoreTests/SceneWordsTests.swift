import Foundation
import Testing
#if canImport(Vision)
import Vision
#endif

@testable import ReplayCore

@Suite("The words the classifier can say")
struct SceneWordsTests {
    #if canImport(Vision)
    @Test("Every word a rule waits for is one Apple's classifier can say")
    func everyWordIsReal() throws {
        let names = Set(try VNClassifyImageRequest().supportedIdentifiers())
        try #require(names.count > 1_000)
        let waitedFor = SceneWords.anyScene
            .union(SceneWords.show).union(SceneWords.striking)
        #expect(waitedFor.subtracting(names).sorted() == [])
        // The mistake this suite exists for.
        #expect(!names.contains("sunset") && names.contains("sunset_sunrise"))
        // Each kind of animal is a name the classifier uses itself…
        #expect(SceneWords.companions.subtracting(names).sorted() == [])
        // …and every breed of dog it knows by those endings is a dog.
        #expect(names.filter { SceneWords.companion($0) != nil }.count > 40)
    }
    #endif

    @Test("A sunset is a view, a night out is an occasion")
    func sunsetsAndNightsOut() {
        func frame(_ label: String) -> VisionSignals {
            VisionSignals(
                assetID: label, aestheticScore: 0.3,
                sceneLabels: [SceneLabel(label, confidence: 0.8)]
            )
        }
        #expect(PostCandidateGenerator.namesSomethingToLookAt(frame("sunset_sunrise")))
        for night in ["nightclub", "deejay", "parade", "ceremony"] {
            #expect(CoreDedupePolicy.isExperienceMoment(frame(night)), "\(night)")
        }
        #expect(!CoreDedupePolicy.isExperienceMoment(frame("sofa")))
    }

    @Test("The animal at home has one name, whatever kind it is")
    func companions() {
        for (label, name) in [
            "dog": "dog", "canine": "dog", "jack_russell_terrier": "dog",
            "adult_cat": "cat", "horse": "horse", "hamster": "rabbit",
            "rodent": "rabbit", "parakeet": "bird", "tortoise": "reptile",
        ] {
            #expect(SceneWords.companion(label) == name, "\(label)")
        }
        #expect(SceneWords.companion("sofa") == nil)
        #expect(SceneWords.companion("stuffed_animals") == nil)
        // What is not an animal is never paced as one.
        #expect(RecurringSubjectBudget.normalizedKey("dessert") == "food")
        #expect(RecurringSubjectBudget.pet("food") == nil)
        #expect(RecurringSubjectBudget.pet("plant") == nil)
    }
}
