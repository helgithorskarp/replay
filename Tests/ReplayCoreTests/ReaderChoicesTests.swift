import Foundation
import Testing
@testable import ReplayCore

extension PostSpec {
    static func sample(id: String, assetIDs: [String]) -> PostSpec {
        PostSpec(
            id: id, archetype: .photoDump, orderedAssetIDs: assetIDs,
            cropRects: [:], headline: "Lisbon", subhead: "May 2021",
            trackID: "track", seed: 1,
            provenance: PostProvenance(
                lens: .outing, clusterID: "cluster", candidateID: "candidate"
            ),
            cohesionScore: 1
        )
    }
}

@Suite
struct ReaderChoicesTests {
    private let day = Date(timeIntervalSince1970: 1_700_000_000)

    // MARK: Loved

    @Test func theNewestHeartIsFirst() {
        var choices = ReaderChoices()
        choices.love(.sample(id: "one", assetIDs: ["a"]), at: day)
        choices.love(.sample(id: "two", assetIDs: ["b"]), at: day + 1)
        #expect(choices.loved.map(\.id) == ["two", "one"])
    }

    @Test func aRemadePostKeepsItsHeart() {
        var choices = ReaderChoices()
        choices.love(.sample(id: "one", assetIDs: ["a", "b", "c"]), at: day)
        let remade = PostSpec.sample(id: "remade", assetIDs: ["c", "a", "b"])
        #expect(choices.isLoved(remade))
        #expect(!choices.isLoved(.sample(id: "other", assetIDs: ["a", "b"])))

        choices.love(remade, at: day + 1)
        #expect(choices.loved.count == 1)
        #expect(choices.unlove(remade) == ["one"])
        #expect(choices.loved.isEmpty)
    }

    /// The day of a post they loved is told with more of it around. The heart is on that post
    /// while it is on the screen, and it is still another story.
    @Test func theHeartIsOnThePostThatTellsAllOfIt() {
        var choices = ReaderChoices()
        choices.love(.sample(id: "one", assetIDs: ["a", "b"]), at: day)
        let whole = PostSpec.sample(id: "day", assetIDs: ["c", "b", "a"])
        #expect(choices.hasAHeart(whole) && !choices.isLoved(whole))
        #expect(!choices.hasAHeart(.sample(id: "half", assetIDs: ["a", "c"])))
        #expect(choices.unlove(whole) == ["one"])
        #expect(choices.loved.isEmpty)
    }

    /// One of the pictures they loved was deleted in Photos, and an update tells the others in a
    /// post of another name. The heart asks for what there still is, and for one at least.
    @Test func theHeartDoesNotAskForWhatWasDeleted() {
        var choices = ReaderChoices()
        choices.love(.sample(id: "one", assetIDs: ["a", "b", "x"]), at: day)
        let left = PostSpec.sample(id: "left", assetIDs: ["a", "b", "c"])
        #expect(!choices.hasAHeart(left))
        #expect(choices.hasAHeart(left) { $0 == "x" } && !choices.isLoved(left))
        #expect(!choices.hasAHeart(.sample(id: "half", assetIDs: ["a", "c"])) { $0 == "x" })
        #expect(!choices.hasAHeart(.sample(id: "other", assetIDs: ["c"])) { _ in true })
        #expect(choices.unlove(left).isEmpty)
        #expect(choices.unlove(left) { $0 == "x" } == ["one"])
        #expect(choices.loved.isEmpty)
    }

    /// They loved the whole day once and one picture of it another time. A tap that left the
    /// heart as red as it was would look like no tap at all.
    @Test func oneTapPutsTheHeartOut() {
        var choices = ReaderChoices()
        let whole = PostSpec.sample(id: "day", assetIDs: ["a", "b", "c"])
        choices.love(whole, at: day)
        choices.love(.sample(id: "one", assetIDs: ["a"]), at: day + 1)
        choices.love(.sample(id: "other", assetIDs: ["d"]), at: day + 2)
        #expect(choices.unlove(.sample(id: "alone", assetIDs: ["a"])) == ["one"])
        #expect(choices.hasAHeart(whole), "the day keeps its own")
        choices.love(.sample(id: "one", assetIDs: ["a"]), at: day + 1)
        #expect(choices.unlove(whole) == ["day", "one"])
        #expect(!choices.hasAHeart(whole) && choices.loved.map(\.id) == ["other"])
    }

    @Test func deletedPhotographsDropOutWhenItIsRead() {
        var choices = ReaderChoices()
        choices.love(.sample(id: "gone", assetIDs: ["x"]), at: day)
        choices.love(.sample(id: "partly", assetIDs: ["a", "x", "b"]), at: day + 1)
        choices.love(.sample(id: "whole", assetIDs: ["a", "b"]), at: day + 2)

        let readable = choices.readableLoved { $0 != "x" }
        #expect(readable.map(\.id) == ["whole", "partly"])
        #expect(readable[1].orderedAssetIDs == ["a", "b"])
        #expect(choices.loved.count == 3)
    }

    // MARK: Hidden

    /// Earlier versions wrote down the id alone, and an update gives every
    /// story a new one.
    @Test func aStoryHiddenByIdAloneStaysHiddenWhenTheFeedIsRemade() throws {
        func telling(_ seed: UInt64, _ ids: Set<String>) -> TellingRecord {
            TellingRecord(
                seed: seed, openingAssetID: "a", headline: "", assetIDs: ids
            )
        }
        let assets = Dictionary(uniqueKeysWithValues: ["a", "b", "c", "d"]
            .enumerated().map {
                ($1, AssetRecord(stableID: $1, creationDate: day - Double($0) * 86_400))
            })
        var choices = ReaderChoices()
        func adopt(_ ids: Set<String>) {
            choices.adoptHiddenStories(
                ids: ids,
                tellingHistory: [
                    "outing:x": [telling(7, ["a"]), telling(7, ["a", "b", "c"])],
                    "outing:y": [telling(8, ["d"])],
                ],
                assets: assets, trackID: "track", at: day
            )
        }
        adopt(["post:outing:x:photoDump:v1:7#part2", "post:outing:z:montage:v0:9", "?"])
        #expect(choices.hidden.count == 1)
        let hidden = try #require(choices.hidden.first)
        #expect(hidden.isStory)
        #expect(hidden.assetIDs == ["c", "b", "a"])
        #expect(!hidden.post.caption().date.isEmpty)
        #expect(choices.mostlyRepeatsAHiddenStory(["a", "b", "d"]))
        #expect(!choices.mostlyRepeatsAHiddenStory(["d"]))
        // Every launch asks again.
        adopt(["post:outing:x:photoDump:v1:7#part2"])
        #expect(choices.hidden.count == 1)
    }

    @Test func anotherTellingOfAHiddenStoryIsRecognised() {
        var choices = ReaderChoices()
        choices.hide(HiddenChoice(
            post: .sample(id: "day", assetIDs: ["a", "b", "c", "d"]),
            hiddenAt: day, isStory: true
        ))
        #expect(choices.mostlyRepeatsAHiddenStory(["a", "b", "e"]))
        #expect(choices.mostlyRepeatsAHiddenStory(["d"]))
        #expect(!choices.mostlyRepeatsAHiddenStory(["a", "e", "f"]))
        #expect(!choices.mostlyRepeatsAHiddenStory(["e", "f"]))
        #expect(!choices.mostlyRepeatsAHiddenStory([]))
        // Beside three of its own a post keeps two of them, beside one it does not. One
        // that lost nothing is not asked.
        func told(_ ids: [String]) -> PostSpec { .sample(id: "other", assetIDs: ids) }
        let whole = told(["a", "b", "e", "f", "g", "h"])
        let more = told(["a", "b", "e", "f", "g"]), less = told(["a", "b", "e"])
        #expect(choices.stillTold(more, of: whole) == more)
        #expect(choices.stillTold(less, of: whole) == nil)
        #expect(choices.stillTold(less, of: less) == less)
        #expect(choices.stillTold(nil, of: whole) == nil)
    }

    /// The next press of each of its pictures tells it as well. That is known only while a
    /// feed is made.
    @Test func aHiddenStoryIsRecognisedByItsOtherTakes() throws {
        var hidden = HiddenChoice(
            post: .sample(id: "day", assetIDs: ["a", "b"]), hiddenAt: day, isStory: true
        )
        hidden.otherTakes = ["a again", "b again"]
        let choices = ReaderChoices(hidden: [hidden])
        #expect(choices.mostlyRepeatsAHiddenStory(["a again", "b"]))
        #expect(choices.mostlyRepeatsAHiddenStory(["a again", "b again", "c", "d"]))
        #expect(!choices.mostlyRepeatsAHiddenStory(["a again", "c", "d"]))
        let loaded = try JSONDecoder().decode(
            ReaderChoices.self, from: JSONEncoder().encode(choices)
        )
        #expect(loaded.hidden.map(\.assetIDs) == [["a", "b"]])
        #expect(loaded.hidden.map(\.otherTakes) == [[]])
    }

    @Test func aStoryHiddenInPartsIsRecognisedAsAWhole() {
        var choices = ReaderChoices()
        for part in [["a", "b"], ["c", "d"], ["e", "f"]] {
            choices.hide(HiddenChoice(
                post: .sample(id: part[0], assetIDs: part), hiddenAt: day, isStory: true
            ))
        }
        #expect(choices.mostlyRepeatsAHiddenStory(["a", "c", "e"]))
        #expect(choices.mostlyRepeatsAHiddenStory(["a", "c", "g", "h"]))
        #expect(!choices.mostlyRepeatsAHiddenStory(["a", "c", "g", "h", "i"]))
    }

    /// One hidden portrait does not take the whole day it was taken on.
    @Test func hidingOnePhotographDoesNotHideItsDay() {
        var choices = ReaderChoices()
        choices.hide(HiddenChoice(
            post: .sample(id: "hero", assetIDs: ["a"]), hiddenAt: day, isStory: true
        ))
        #expect(!choices.mostlyRepeatsAHiddenStory(["a", "b", "c", "d"]))
    }

    // MARK: Decoding

    @Test func oneUnreadableEntryCostsOnlyItself() throws {
        var state = FeedState()
        state.readerChoices.love(.sample(id: "kept", assetIDs: ["a"]), at: day)
        state.readerChoices.love(.sample(id: "broken", assetIDs: ["b"]), at: day)
        state.readerChoices.hide(HiddenChoice(
            post: .sample(id: "hidden", assetIDs: ["c"]), hiddenAt: day, isStory: true
        ))
        var root = try #require(JSONSerialization.jsonObject(
            with: JSONEncoder().encode(state)
        ) as? [String: Any])
        var choices = try #require(root["readerChoices"] as? [String: Any])
        var loved = try #require(choices["loved"] as? [[String: Any]])
        loved[0]["lovedAt"] = "yesterday"
        choices["loved"] = loved
        root["readerChoices"] = choices

        let read = try JSONDecoder().decode(
            FeedState.self, from: JSONSerialization.data(withJSONObject: root)
        )
        #expect(read.readerChoices.loved.map(\.id) == ["kept"])
        #expect(read.readerChoices.hidden.map(\.id) == ["hidden"])
    }

    @Test func aStateFromBeforeTheFieldHasNoChoices() throws {
        let old = #"{"queue":[],"likedPostIDs":["p"]}"#
        let state = try JSONDecoder().decode(FeedState.self, from: Data(old.utf8))
        #expect(state.readerChoices == ReaderChoices())
        #expect(state.likedPostIDs == ["p"])
    }

    // MARK: Undo

    private func feed(_ ids: [String]) -> FeedState {
        FeedState(queue: ids.map { .sample(id: $0, assetIDs: ["asset-\($0)"]) })
    }

    @Test func undoPutsAPostBackWhereItStood() throws {
        for victim in ["a", "b", "c", "d"] {
            var state = feed(["a", "b", "c", "d"])
            let before = state.queue
            let slot = try #require(state.slot(of: victim))
            state.queue.removeAll { $0.id == victim }
            state.restore(slot)
            #expect(state.queue == before)
            state.restore(slot)
            #expect(state.queue == before)
        }
    }

    @Test func undoFollowsTheNeighbourWhenTheFeedHasMoved() throws {
        var state = feed(["a", "b", "c"])
        let slot = try #require(state.slot(of: "c"))
        state.queue = feed(["new", "a", "b", "d"]).queue
        state.restore(slot)
        #expect(state.queue.map(\.id) == ["new", "a", "b", "c", "d"])
    }

    @Test func undoAlsoRestoresWhatTheReaderHasReached() throws {
        var state = feed(["a", "b", "c"])
        var reveal = StreamingRevealState()
        reveal.revealedPostIDs = ["a", "b"]
        state.streamingReveal = reveal
        let slot = try #require(state.slot(of: "a"))
        state.queue.removeFirst()
        state.streamingReveal?.revealedPostIDs = ["b"]
        state.restore(slot)
        #expect(state.streamingReveal?.revealedPostIDs == ["a", "b"])
    }
}
