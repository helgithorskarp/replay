import Foundation
import Testing
@testable import ReplayCore

/// Several pictures of one moment, and the feed shows the one where nobody
/// looks away.
@Suite("The better take")
struct BetterTakeTests {
    private func take(_ id: String, of roll: Roll) -> String? {
        SameShot.betterTake(
            of: id, among: roll.assets.map(\.stableID), in: roll.context
        )
    }

    @Test("Of the shots of one moment, the one where they came out best")
    func theBestOfThree() {
        var roll = Roll()
        roll.add("looks away", at: 0, print: 1, faces: 2, quality: 0.41)
        roll.add("smiles", at: 4, print: 1, off: 0.2, faces: 2, quality: 0.60)
        roll.add("blinks", at: 7, print: 1, off: 0.2, faces: 2, quality: 0.48)
        #expect(take("looks away", of: roll) == "smiles")
        #expect(take("blinks", of: roll) == "smiles")
        #expect(take("smiles", of: roll) == nil)
    }

    @Test("A hair better is no better")
    func aHairBetter() {
        var roll = Roll()
        roll.add("shown", at: 0, print: 1, faces: 1, quality: 0.50)
        roll.add("a hair", at: 3, print: 1, off: 0.2, faces: 1, quality: 0.53)
        #expect(take("shown", of: roll) == nil)
    }

    @Test("A laugh is worth more than a face held still")
    func theWholePictureCounts() {
        var roll = Roll()
        roll.add("laughs", at: 0, print: 1, faces: 1, quality: 0.40)
        roll.add("poses", at: 3, print: 1, off: 0.2, faces: 1, quality: 0.50)
        func take(worth: [String: Double]) -> String? {
            SameShot.betterTake(
                of: "laughs", among: ["poses"], in: roll.context, worth: worth
            )
        }
        #expect(take(worth: ["laughs": 0.85, "poses": 0.70]) == nil)
        #expect(take(worth: ["laughs": 0.85, "poses": 0.80]) == "poses")
    }

    @Test("Other people, another place or another evening are another picture")
    func notTheSameShot() {
        var roll = Roll()
        roll.add("two", at: 0, print: 1, faces: 2, quality: 0.30)
        roll.add("one of them", at: 5, print: 1, off: 0.2, faces: 1, quality: 0.90)
        roll.add("four", at: 9, print: 1, off: 0.2, faces: 4, quality: 0.90)
        roll.add("round the corner", at: 14, print: 2, faces: 2, quality: 0.90)
        roll.add("the evening after", at: 86_400, print: 1, off: 0.2, faces: 2, quality: 0.90)
        #expect(take("two", of: roll) == nil)
    }

    @Test("What somebody gave a heart stays, and so does a picture of the dog")
    func leftAlone() {
        var roll = Roll()
        roll.add("loved", at: 0, print: 1, faces: 1, star: true, quality: 0.30)
        roll.add("sharper", at: 3, print: 1, off: 0.2, faces: 1, quality: 0.80)
        roll.add("dog", at: 900, print: 2, faces: 1, label: "dog", quality: 0.10)
        roll.add("dog again", at: 903, print: 2, off: 0.2, faces: 1, label: "dog", quality: 0.50)
        #expect(take("loved", of: roll) == nil)
        #expect(take("dog", of: roll) == nil)
    }

    @Test("Neither a clip nor a small copy takes a photograph's place")
    func clipsAndCopies() {
        var roll = Roll()
        roll.add("photo", at: 0, print: 1, faces: 1, quality: 0.30)
        roll.add("clip", at: 2, print: 1, off: 0.2, faces: 1, video: true, quality: 0.80)
        roll.add("small", at: 3, print: 1, off: 0.2, faces: 1, size: 1_200, quality: 0.80)
        #expect(take("photo", of: roll) == nil)
    }

    @Test("Without the measure nothing changes")
    func notMeasured() {
        var roll = Roll()
        roll.add("shown", at: 0, print: 1, faces: 1)
        roll.add("other", at: 3, print: 1, off: 0.2, faces: 1, quality: 0.80)
        #expect(take("shown", of: roll) == nil)
    }

    @Test("The finished feed shows it, once, also when it had lost before")
    func theFeedShowsIt() throws {
        var roll = Roll()
        roll.add("lunch", at: 0, print: 1, faces: 2, quality: 0.40)
        roll.add("lunch, smiling", at: 5, print: 1, off: 0.2, faces: 2, quality: 0.62)
        roll.add("boat", at: 3_000, print: 2, faces: 1, quality: 0.50)
        roll.add("boat, too", at: 3_004, print: 2, off: 0.2, faces: 1, quality: 0.70)
        let tellings = [("day", ["lunch", "boat"])]
        let before = try roll.rank(tellings)
        #expect(before.posts.map(\.orderedAssetIDs) == [["lunch", "boat"]])
        let after = try roll.rank(tellings, takes: ["lunch, smiling", "lunch", "boat"])
        #expect(after.posts.map(\.orderedAssetIDs) == [["lunch, smiling", "boat"]])
        #expect(after.posts.first?.cropRects["lunch, smiling"] != nil)
        #expect(after.posts.first?.cropRects["lunch"] == nil)
    }

    @Test("What the reader already has in front of them does not change")
    func notUnderTheReadersEyes() throws {
        var roll = Roll()
        roll.add("lunch", at: 0, print: 1, faces: 2, quality: 0.40)
        roll.add("lunch, smiling", at: 5, print: 1, off: 0.2, faces: 2, quality: 0.62)
        roll.add("boat", at: 90_000, print: 2, faces: 1, quality: 0.50)
        let first = try roll.rank([("day", ["lunch"])])
        var state = FeedState()
        state.queue = first.posts
        let later = try roll.rank(
            [("next", ["boat"])], feedState: state,
            takes: ["lunch", "lunch, smiling", "boat"]
        )
        #expect(!later.posts.flatMap(\.orderedAssetIDs).contains("lunch, smiling"))
    }

    @Test("The faces a picture is of count, the larger the more")
    func oneNumber() throws {
        func face(_ side: Double) -> NormalizedRect {
            NormalizedRect(x: 0.1, y: 0.1, width: side, height: side)
        }
        #expect(FaceQuality.of([]) == nil)
        #expect(FaceQuality.of([(face(0.03), 0.9)]) == nil)
        #expect(FaceQuality.of([(face(0.2), 0.6), (face(0.05), 0.1)]) == 0.6)
        let two = try #require(FaceQuality.of([(face(0.3), 0.6), (face(0.2), 0.1)]))
        #expect(abs(two - 0.4) < 1e-9)
        #expect(FaceQuality.of([(face(0.2), .nan), (face(0.2), 0.5)]) == 0.5)
    }
}
