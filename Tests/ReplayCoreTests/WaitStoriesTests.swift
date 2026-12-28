import Foundation
import Testing
@testable import ReplayCore

@Suite("What the globe may tell")
struct WaitStoriesTests {
    private func queue(_ count: Int) -> [PostSpec] {
        (0..<count).map { index in
            PostSpec(
                id: "post-\(index)", archetype: .montage,
                orderedAssetIDs: ["photo-\(index)"], cropRects: [:],
                headline: "", subhead: "", trackID: "t", seed: 1,
                provenance: PostProvenance(
                    lens: .day, clusterID: "cluster-\(index)",
                    candidateID: "candidate-\(index)"
                ),
                cohesionScore: 1
            )
        }
    }

    /// The better half is met in the feed. Of the other one the globe tells what
    /// somebody would like best to see, and that first.
    @Test func theBestPostsOfTheSketchAreNeverTold() {
        let liked = ["photo-3": 1, "photo-14": 0.99, "photo-28": 0.9, "photo-17": 0.7]
        let told = WaitStories.tellable(queue(30)) { liked[$0] ?? 0.5 }.map(\.id)
        #expect(told == ["post-28", "post-17", "post-15", "post-16", "post-18", "post-19"])
    }

    @Test func nothingIsToldTwice() {
        let told = WaitStories.tellable(queue(30), told: ["photo-15", "photo-17"]) { _ in 0 }
        #expect(told.map(\.id).prefix(3) == ["post-16", "post-18", "post-19"])
    }

    /// Somebody's face before a prettier view, but not a face that nobody would miss
    /// before the best view of the year.
    @Test func aFaceIsWhatSomebodyIsGladToSee() {
        func gladness(faces: Int, worth: Double, isClip: Bool = false) -> Double {
            let signal = VisionSignals(
                assetID: "a", aestheticScore: 0.5, isUtility: false,
                faceRects: Array(
                    repeating: NormalizedRect(x: 0.4, y: 0.4, width: 0.2, height: 0.2),
                    count: faces
                ),
                sceneLabels: [], featureVector: []
            )
            return WaitStories.gladness(of: signal, worth: worth, isClip: isClip)
        }
        #expect(gladness(faces: 1, worth: 0.55) > gladness(faces: 0, worth: 0.7))
        #expect(gladness(faces: 2, worth: 0.3) < gladness(faces: 0, worth: 0.7))
        #expect(gladness(faces: 2, worth: 0.9, isClip: true) < gladness(faces: 0, worth: 0.2))
    }

    @Test func theGlobeNeverTellsAHardDay() {
        func gladness(_ words: [String: Double], faces: Int = 0) -> Double {
            WaitStories.gladness(
                of: HardDaysTests.signal("a", words, faces: faces), worth: 0.9, isClip: false
            )
        }
        #expect(gladness(["grave": 0.4, "wreath": 0.5]) == -.infinity)
        #expect(gladness(["hospital": 0.9]) == -.infinity)
        #expect(gladness(["hospital": 0.7, "baby": 0.9], faces: 1) > 0.9)
        let told = WaitStories.tellable(queue(21)) {
            $0 == "photo-15" ? -.infinity : $0 == "photo-16" ? -10 : 0.5
        }
        #expect(told.map(\.id) == ["post-10", "post-11", "post-12", "post-13", "post-14", "post-17"])
        #expect(!WaitStories.tellable(queue(22), told: Set((17...21).map { "photo-\($0)" })) {
            $0 == "photo-15" ? -.infinity : -10
        }.map(\.id).contains("post-15"))
    }

    /// What the globe tells is held back from the opening, so an early arrangement
    /// with nothing but the best posts in it must not be told.
    @Test func aShortFeedIsKeptForTheFeed() {
        #expect(WaitStories.tellable(queue(20)) { _ in 0 }.isEmpty)
        #expect(WaitStories.tellable([]) { _ in 0 }.isEmpty)
        #expect(WaitStories.tellable(queue(21)) { _ in 0 }.count == WaitStories.atOnce)
    }

    @Test func whatTheGlobeHasShownLeavesTheOpening() {
        let feed = WaitStories.holdingBack(
            queue(30), told: ["photo-0", "photo-4", "photo-25"]
        ).map(\.id)
        #expect(feed.count == 30 && Set(feed).count == 30)
        #expect(!feed.prefix(10).contains("post-0"))
        #expect(!feed.prefix(10).contains("post-4"))
        #expect(Array(feed.prefix(3)) == ["post-1", "post-2", "post-3"])
        #expect(Array(feed[10...12]) == ["post-0", "post-4", "post-12"])
        #expect(Array(feed.suffix(17)) == (13..<30).map { "post-\($0)" })
    }

    @Test func aSmallLibraryKeepsItsOrder() {
        #expect(WaitStories.holdingBack(queue(12), told: ["photo-0"]) == queue(12))
    }
}
