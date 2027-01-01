import Foundation
import Testing
@testable import ReplayCore

/// What the reader loved and hid comes along to a new iPhone, where Photos gives every
/// photograph another identifier.
@Suite
struct PhotographMarkTests {
    private let day = Date(timeIntervalSince1970: 1_700_000_000)

    /// Named by `phone`, taken `at` seconds after the beginning.
    private func photograph(
        _ id: String, on phone: String, at seconds: Double, kind: MediaType = .photo,
        width: Int = 4_032, length: Double = 0
    ) -> AssetRecord {
        AssetRecord(
            stableID: phone + id, creationDate: day + seconds, mediaType: kind,
            duration: length, pixelWidth: width, pixelHeight: 3_024
        )
    }

    /// Ten photographs a minute apart, the sixth of them a clip.
    private func library(on phone: String) -> [AssetRecord] {
        (0..<10).map {
            photograph(
                "\($0)", on: phone, at: Double($0) * 60 + 0.123,
                kind: $0 == 5 ? .video : .photo, length: $0 == 5 ? 7.25 : 0
            )
        }
    }

    private func post(_ id: String, _ photographs: [String]) -> PostSpec {
        .sample(id: id, assetIDs: photographs)
    }

    /// The library as this iPhone has it, after the one it had before.
    private func read(
        _ photographs: [AssetRecord], after before: [AssetRecord] = [], by state: inout FeedState
    ) {
        func named(_ all: [AssetRecord]) -> [String: AssetRecord] {
            Dictionary(uniqueKeysWithValues: all.map { ($0.stableID, $0) })
        }
        state.recognise(in: photographs, by: named(photographs), before: named(before))
    }

    /// Through the file, as a backup takes it.
    private func movedOver(_ state: FeedState) throws -> FeedState {
        let encoder = JSONEncoder(), decoder = JSONDecoder()
        encoder.dateEncodingStrategy = .millisecondsSince1970
        decoder.dateDecodingStrategy = .millisecondsSince1970
        return try decoder.decode(FeedState.self, from: encoder.encode(state))
    }

    private func hide(_ post: PostSpec, isStory: Bool = false, in state: inout FeedState) {
        state.readerChoices.hide(HiddenChoice(post: post, hiddenAt: day, isStory: isStory))
        if !isStory { state.hiddenAssetIDs.formUnion(post.orderedAssetIDs) }
    }

    // MARK: Another iPhone

    @Test func whatWasLovedAndHiddenIsFoundAgain() throws {
        var state = FeedState()
        var loved = post("loved", ["old3", "old5", "old1"])
        loved.cropRects = ["old3": .init(x: 0.1, y: 0, width: 0.5, height: 1)]
        loved.videoTrims = ["old5": VideoTrim(assetID: "old5", start: 1, duration: 4)]
        state.readerChoices.love(loved, at: day)
        hide(post("away", ["old7"]), in: &state)
        hide(post("story", ["old8", "old9"]), isStory: true, in: &state)
        read(library(on: "old"), by: &state)
        #expect(Set(state.readerChoices.marks.keys) == ["old1", "old3", "old5", "old7", "old8", "old9"])

        state = try movedOver(state)
        read(library(on: "new"), by: &state)
        let shown = try #require(state.readerChoices.readableLoved { $0.hasPrefix("new") }.first)
        #expect(shown.orderedAssetIDs == ["new3", "new5", "new1"])
        #expect(shown.cropRects == ["new3": .init(x: 0.1, y: 0, width: 0.5, height: 1)])
        #expect(shown.videoTrims == ["new5": VideoTrim(assetID: "new5", start: 1, duration: 4)])
        #expect(state.hiddenAssetIDs.contains("new7"))
        #expect(state.hiddenAssetIDs.allSatisfy { $0.hasSuffix("7") })
        #expect(state.readerChoices.mostlyRepeatsAHiddenStory(["new8", "new9"]))
        // And to the one after that.
        state = try movedOver(state)
        read(library(on: "next"), by: &state)
        #expect(state.readerChoices.loved[0].post.orderedAssetIDs == ["next3", "next5", "next1"])
        #expect(state.hiddenAssetIDs.contains("next7"))
        #expect(state.readerChoices.mostlyRepeatsAHiddenStory(["next8", "next9"]))
    }

    /// They come down from iCloud over hours, and the neighbour in a burst can be first.
    @Test func aLibraryThatArrivesInPartsNeverShowsWhatWasHidden() throws {
        func burst(on phone: String) -> [AssetRecord] {
            (0..<5).map { photograph("b\($0)", on: phone, at: 900 + Double($0) * 0.1) }
        }
        var state = FeedState()
        state.readerChoices.love(post("loved", ["old1", "old4", "old8"]), at: day)
        hide(post("away", ["old2", "oldb2", "old9"]), in: &state)
        read(library(on: "old") + burst(on: "old"), by: &state)
        state = try movedOver(state)

        let hidden = ["new2", "newb2", "new9"]
        let whole = library(on: "new") + burst(on: "new")
        var before: [AssetRecord] = []
        read([], by: &state)
        // The burst arrives without the hidden one, which is in the last part.
        for part in [
            whole.filter { ["new0", "new1", "new2", "newb1", "newb3"].contains($0.stableID) },
            whole.filter { !["new8", "new9", "newb2"].contains($0.stableID) }, whole,
        ] {
            read(part, after: before, by: &state)
            let here = Set(part.map(\.stableID))
            #expect(state.hiddenAssetIDs.intersection(here) == Set(hidden).intersection(here))
            before = part
            state = try movedOver(state)
        }
        #expect(state.readerChoices.loved[0].post.orderedAssetIDs == ["new1", "new4", "new8"])
    }

    /// The same picture saved twice. A heart needs one of them, and nobody asked never to
    /// see something wants to meet its twin.
    @Test func twins() throws {
        func twins(on phone: String, _ count: Int) -> [AssetRecord] {
            library(on: phone) + (0..<count).map { photograph("t\($0)", on: phone, at: 2_000.5) }
        }
        var both = FeedState(), away = FeedState()
        both.readerChoices.love(post("both", ["oldt0", "oldt1", "old1"]), at: day)
        hide(post("away", ["oldt0"]), in: &away)
        read(twins(on: "old", 2), by: &both)
        read(twins(on: "old", 2), by: &away)
        (both, away) = try (movedOver(both), movedOver(away))

        read(twins(on: "new", 1), by: &both)
        #expect(both.readerChoices.readableLoved { $0.hasPrefix("new") }[0].orderedAssetIDs == ["newt0", "new1"])
        read(twins(on: "new", 2), after: twins(on: "new", 1), by: &both)
        #expect(both.readerChoices.loved[0].post.orderedAssetIDs == ["newt0", "newt1", "new1"])

        read(twins(on: "new", 1), by: &away)
        read(twins(on: "new", 2), after: twins(on: "new", 1), by: &away)
        #expect(away.hiddenAssetIDs.isSuperset(of: ["newt0", "newt1"]))
        // What "Show again" does, and the library is read once more.
        let choice = away.readerChoices.hidden.removeFirst()
        away.hiddenAssetIDs.subtract(choice.assetIDs)
        read(twins(on: "new", 2), after: twins(on: "new", 2), by: &away)
        #expect(away.hiddenAssetIDs.isEmpty)
        #expect(away.readerChoices.marks.isEmpty)
    }

    /// Hidden by a version that wrote down nothing but the identifier. Settings shows
    /// them again by the names this library knows.
    @Test func aBareHiddenNameIsLeftBehindWhenItIsFound() throws {
        var state = FeedState(hiddenAssetIDs: ["old4"])
        read(library(on: "old"), by: &state)
        state = try movedOver(state)
        read(library(on: "new"), by: &state)
        #expect(state.hiddenAssetIDs == ["new4"])
    }

    // MARK: The same iPhone

    /// Cameras that count whole seconds give a whole burst one mark. Whoever deletes one
    /// of it neither loves nor hides the next.
    @Test func whatIsDeletedHereIsNotReplaced() {
        let burst = (0..<4).map { photograph("b\($0)", on: "", at: 3_000) }
        var state = FeedState()
        state.readerChoices.love(post("loved", ["b0", "1"]), at: day)
        hide(post("away", ["b1"]), in: &state)
        let all = library(on: "") + burst
        read(all, by: &state)
        let before = state
        let left = all.filter { !["b0", "b1"].contains($0.stableID) }
        for known in [all, left, left] { read(left, after: known, by: &state) }
        #expect(state == before)
    }

    /// A photograph out of reach is out of reach, and not another one. When it may be
    /// seen again nothing has changed.
    @Test func accessThatShrinksAndGrowsChangesNothing() {
        var state = FeedState()
        state.readerChoices.love(post("loved", ["1", "2"]), at: day)
        hide(post("away", ["3"]), in: &state)
        let all = library(on: "")
        read(all, by: &state)
        let marks = state.readerChoices.marks.mapValues(\.takenAt)
        let choices = state.readerChoices.loved
        var before = all
        for part in [[all[1], all[4]], [all[8]], all] {
            read(part, after: before, by: &state)
            before = part
            #expect(state.readerChoices.loved == choices)
            #expect(state.hiddenAssetIDs == ["3"])
            #expect(state.readerChoices.marks.mapValues(\.takenAt) == marks)
        }
    }

    @Test func onlyTheSamePhotographHasTheSameMark() throws {
        let one = photograph("a", on: "", at: 10.5)
        let others = [
            photograph("b", on: "", at: 10.503), photograph("c", on: "", at: 10.5, width: 3_024),
            photograph("d", on: "", at: 10.5, kind: .livePhoto),
            photograph("e", on: "", at: 10.5, kind: .video, length: 3),
            AssetRecord(stableID: "f", creationDate: .distantPast),
        ]
        var state = FeedState()
        state.readerChoices.love(post("loved", ["a"]), at: day)
        read([one], by: &state)
        read(others, by: &state)
        #expect(state.readerChoices.loved[0].post.orderedAssetIDs == ["a"])
        // Rounded to the other side of a second, it is the same moment.
        read([photograph("g", on: "", at: 10.4995)], by: &state)
        #expect(state.readerChoices.loved[0].post.orderedAssetIDs == ["g"])
        #expect(PhotographMark(others[4]) == nil)
    }

    // MARK: Everything together

    /// Whoever adds a field to one of these looks whether a photograph is named in it,
    /// and if so gives it its new name in `FeedState.rename` and here a value.
    @Test func everythingThatNamesAPhotographIsRenamed() throws {
        func fields(_ value: Any) -> Set<String> { Set(Mirror(reflecting: value).children.compactMap(\.label)) }
        let old = "oldword"
        var word = post("p", [old])
        word.provenance.clusterID = "hero:\(old)"
        word.cropRects = [old: .init(x: 0, y: 0, width: 1, height: 1)]
        word.videoTrims = [old: VideoTrim(assetID: old, start: 0, duration: 1)]
        var part = word
        part.provenance.clusterID = "\(FeedRanker.gathered)\(old)"
        word.madeOf = [part]
        let telling = TellingRecord(seed: 1, openingAssetID: old, headline: "", assetIDs: [old])
        var state = FeedState(
            queue: [word], tellingHistory: ["hero:\(old)": [telling]],
            hiddenAssetIDs: [old], lastShownPositions: [old: 3]
        )
        state.readerChoices.love(word, at: day)
        state.vouch(for: [old])
        hide(word, in: &state)
        hide(word, isStory: true, in: &state)
        #expect(fields(state) == [
            "queue", "tellingHistory", "likedPostIDs", "hiddenAssetIDs", "excludedDateRanges",
            "lastShownPositions", "streamingReveal", "hiddenPostIDs", "rulesEpoch", "readerChoices",
            "readThroughAt", "vouchedAssetIDs",
        ])
        #expect(fields(state.readerChoices) == ["loved", "hidden", "marks"])
        #expect(fields(state.readerChoices.loved[0]) == ["post", "lovedAt"])
        // The other takes are worked out for each run, and never written down.
        #expect(fields(state.readerChoices.hidden[0]) == ["post", "hiddenAt", "isStory", "otherTakes"])
        #expect(fields(StreamingRevealState()) == [
            "revealedPostIDs", "comingPostIDs", "violationCount", "isOpen", "seenDepth", "movedPostCount",
            "prunedPostCount", "pace",
        ])
        #expect(fields(telling) == ["seed", "openingAssetID", "headline", "assetIDs", "wasSeen", "seenAt"])
        #expect(fields(word) == [
            "id", "archetype", "orderedAssetIDs", "cropRects", "videoTrims", "headline", "subhead",
            "trackID", "seed", "provenance", "cohesionScore", "layout", "tileDimensionsAgree",
            "captionNamesNothing", "captionFamily", "captionInputs", "madeOf",
        ])
        #expect(fields(word.provenance) == ["lens", "clusterID", "candidateID", "eventIDs"])

        read([photograph("word", on: "old", at: 5)], by: &state)
        read([photograph("word", on: "new", at: 5)], by: &state)
        func said(_ value: some Encodable, _ name: String) throws -> Int {
            String(decoding: try JSONEncoder().encode(value), as: UTF8.self)
                .components(separatedBy: name).count - 1
        }
        // Hidden under both names, wherever it was hidden under one.
        for choice in state.readerChoices.hidden {
            #expect(choice.post.orderedAssetIDs == [old, "newword"])
            #expect(Set(choice.post.cropRects.keys) == [old, "newword"])
            #expect(choice.post.videoTrims.allSatisfy { $0 == $1.assetID })
            #expect(choice.post.videoTrims.count == 2)
            #expect(choice.post.madeOf?.first?.orderedAssetIDs == [old, "newword"])
        }
        #expect(state.hiddenAssetIDs == [old, "newword"])
        state.readerChoices.hidden = []
        state.readerChoices.marks[old] = nil
        state.hiddenAssetIDs.remove(old)
        #expect(try said(state, old) == 0)
        #expect(try said(state, "newword") > 10)
        let parts = try #require(state.readerChoices.loved.first?.post.madeOf)
        #expect(parts.map(\.provenance.clusterID) == ["\(FeedRanker.gathered)newword"])
        #expect(state.tellingHistory["hero:newword"]?.count == 1)
    }

    /// The version before this one, reading the file of this one.
    @Test func anOlderVersionReadsTheFile() throws {
        struct Older: Decodable { var loved: [LovedPost], hidden: [HiddenChoice] }
        var state = FeedState()
        state.readerChoices.love(post("loved", ["1"]), at: day)
        hide(post("away", ["2"]), in: &state)
        read(library(on: ""), by: &state)
        #expect(state.readerChoices.marks.count == 2)
        let file = try JSONEncoder().encode(state.readerChoices)
        let read = try JSONDecoder().decode(Older.self, from: file)
        #expect(read.loved == state.readerChoices.loved)
        #expect(read.hidden == state.readerChoices.hidden)
        // A mark that cannot be read costs itself.
        var broken = try #require(JSONSerialization.jsonObject(with: file) as? [String: Any])
        var marks = try #require(broken["marks"] as? [String: Any])
        marks["1"] = "?"
        broken["marks"] = marks
        let left = try JSONDecoder().decode(
            ReaderChoices.self, from: JSONSerialization.data(withJSONObject: broken)
        )
        #expect(Set(left.marks.keys) == ["2"])
        #expect(left.loved.count == 1)
    }

    /// 62,000 photographs and 500 hearts. Optimised it is 0.02 seconds on a new iPhone,
    /// 0.01 on every later day there and 0.003 for everybody else. The limits are wide
    /// for a Mac that is busy with other things.
    @Test func whatItCosts() throws {
        func big(on phone: String) -> [AssetRecord] {
            (0..<62_000).map { photograph("-6F1B2C3D-4E5F-\($0)/L0/001", on: phone, at: Double($0) * 97.531) }
        }
        let old = big(on: "old"), new = big(on: "new")
        let known = Dictionary(uniqueKeysWithValues: old.map { ($0.stableID, $0) })
        let byName = Dictionary(uniqueKeysWithValues: new.map { ($0.stableID, $0) })
        var state = FeedState()
        for heart in 0..<500 {
            state.readerChoices.love(
                post("\(heart)", (0..<5).map { old[heart * 120 + $0].stableID }), at: day
            )
        }
        for at in 0..<20 { hide(post("h\(at)", [old[at * 3_000 + 50].stableID]), in: &state) }
        read(old, by: &state)
        var first = Duration.seconds(9), later = first, ordinary = first
        let clock = ContinuousClock()
        for _ in 0..<5 {
            var moved = state
            ordinary = min(ordinary, clock.measure { moved.recognise(in: old, by: known, before: known) })
            #expect(moved == state)
            first = min(first, clock.measure { moved.recognise(in: new, by: byName, before: [:]) })
            #expect(moved.readerChoices.loved.allSatisfy { $0.post.orderedAssetIDs.allSatisfy { byName[$0] != nil } })
            // What was hidden is looked for on every later day, in case a copy arrives.
            later = min(later, clock.measure { moved.recognise(in: new, by: byName, before: byName) })
        }
        print("marks: another iPhone \(first), later on it \(later), one that stayed \(ordinary)")
        #expect(first < .milliseconds(500))
        #expect(later < .milliseconds(250))
        #expect(ordinary < .milliseconds(100))
    }
}
