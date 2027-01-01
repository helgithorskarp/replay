import Foundation
import Testing

@testable import ReplayCore

/// A feed that is up can have been arranged before anybody asked who took its pictures. What
/// it has to let go of then is what the next one would be made without.
@Suite("What no post is made of")
struct RefusedTests {
    /// Six pictures on each of so many days, by a camera that names itself. All are as good as
    /// each other, and none is a twin.
    private static func library(days: Int = 15) -> ([AssetRecord], [String: VisionSignals]) {
        var (assets, signals) = InventedRoll.days(days, framesPerDay: 6)
        for at in assets.indices {
            (assets[at].pixelWidth, assets[at].pixelHeight) = (4_032, 3_024)
            assets[at].hasCameraMetadata = true
        }
        for (number, asset) in assets.enumerated() {
            signals[asset.stableID]?.aestheticScore = 0.7
            signals[asset.stableID]?.featureVector = print(Double(number))
        }
        return (assets, signals)
    }

    /// Long enough that two are held against each other.
    private static func print(_ angle: Double) -> [Double] {
        [cos(angle), sin(angle), 1] + Array(repeating: 0, count: 13)
    }

    /// One that came without the name of a camera, so long after this one.
    private static func add(
        _ id: String, _ seconds: Double, after other: AssetRecord, showsSomebody: Bool = true,
        to library: inout ([AssetRecord], [String: VisionSignals])
    ) {
        library.0.append(AssetRecord(
            stableID: id, creationDate: other.creationDate.addingTimeInterval(seconds),
            coordinate: nil, mediaType: .photo, pixelWidth: 1_500, pixelHeight: 1_125,
            hasCameraMetadata: false
        ))
        library.1[id] = VisionSignals(
            assetID: id, aestheticScore: 0.7,
            faceRects: showsSomebody
                ? [NormalizedRect(x: 0.35, y: 0.3, width: 0.22, height: 0.26)] : [],
            sceneLabels: [SceneLabel("outdoor", confidence: 0.8)],
            featureVector: print(0.5 + Double(library.0.count))
        )
    }

    /// What leaves posts of these pictures, when something was heard about `asked`, or all.
    private static func refused(
        _ input: ReplayPipelineInput, _ posts: [[String]], about asked: Set<String>? = nil
    ) -> Set<String> {
        ReplayPipeline.refused(
            in: input, about: asked ?? Set(posts.joined()),
            of: posts.enumerated().map { number, ids in
                PostSpec(
                    id: "post-\(number)", archetype: .montage, orderedAssetIDs: ids, cropRects: [:],
                    headline: "", subhead: "", trackID: "t", seed: 1,
                    provenance: PostProvenance(
                        lens: .day, clusterID: "day-\(number)", candidateID: "\(number)"
                    ),
                    cohesionScore: 1
                )
            }
        )
    }

    @Test("A picture out of a chat is refused, and a friend's of the same evening is not")
    func aStrangerAndAFriend() throws {
        var library = Self.library()
        let evening = library.0[63]
        Self.add("friend", 300, after: evening, to: &library)
        Self.add("chat", 4 * 86_400, after: evening, to: &library)
        let input = InventedRoll.input(assets: library.0, signals: library.1)
        let posts = [[evening.stableID, "friend"], ["chat"]]
        #expect(Self.refused(input, posts) == ["chat"])
        // Only the posts that something was heard about are judged.
        #expect(Self.refused(input, posts, about: ["friend"]).isEmpty)
        #expect(Self.refused(input, posts, about: ["nobody's"]).isEmpty)

        // Nobody has asked about either yet, and both may be told.
        var unasked = input
        for at in unasked.assets.indices.suffix(2) { unasked.assets[at].hasCameraMetadata = nil }
        #expect(!Self.refused(unasked, posts).contains("friend"))

        // Whoever gave it a heart sees it.
        var loved = input
        loved.assets[loved.assets.count - 1].isFavorite = true
        #expect(Self.refused(loved, posts).isEmpty)

        // It is what the arrangement itself goes by.
        let output = ReplayPipeline.run(input)
        #expect(output.dedupeResult.decisions.filter {
            if case .junk = $0.disposition { true } else { false }
        }.map(\.assetID) == ["chat"])
    }

    /// Four views that somebody saved in one go. One of them is welcome beside what they took
    /// themselves, and no page.
    @Test("A saved view leaves the feed where it stands alone, and stays in a post of their own")
    func aViewByItself() throws {
        var library = Self.library(days: 40)
        let morning = library.0[63]
        for (number, id) in ["view", "lake", "hill", "beach"].enumerated() {
            Self.add(id, 300 + Double(number) * 60, after: morning, showsSomebody: false, to: &library)
            library.1[id]?.aestheticScore = 0.9
        }
        let input = InventedRoll.input(assets: library.0, signals: library.1)
        let view = try #require(input.assets.firstIndex { $0.stableID == "view" })
        #expect(Self.refused(input, [[morning.stableID, "view"]]).isEmpty)
        #expect(Self.refused(input, [[morning.stableID], ["view"]]) == ["view"])
        // So does one whose company has to go.
        Self.add("chat", 4 * 86_400, after: morning, to: &library)
        let both = InventedRoll.input(assets: library.0, signals: library.1)
        #expect(Self.refused(both, [["view", "chat"]], about: ["chat"]) == ["view", "chat"])
        // A heart asks for it all the same, and so does the phone when it knows the camera.
        var loved = input
        loved.assets[view].isFavorite = true
        #expect(Self.refused(loved, [["view"]]).isEmpty)
        var signed = input
        signed.assets[view].hasCameraMetadata = true
        #expect(Self.refused(signed, [["view"]]).isEmpty)
    }

    @Test("What was made out of a photograph of the feed leaves it", arguments: MadeFromTests.edits)
    func whatWasMade(_ name: String, _ made: GreyPlate, _ photograph: GreyPlate) {
        var library = Self.library()
        let first = library.0[63], other = library.0[70]
        Self.add("made", 219, after: first, to: &library)
        var print = library.1[first.stableID]?.featureVector ?? []
        print[2] += 0.7
        library.1["made"]?.featureVector = print
        var input = InventedRoll.input(assets: library.0, signals: library.1)
        input.plates = [first.stableID: photograph, "made": made]
        #expect(Self.refused(input, [[first.stableID, "made"]]) == ["made"])
        #expect(Self.refused(input, [[first.stableID], ["made", other.stableID]]) == ["made"])
        #expect(Self.refused(input, [["made", other.stableID]]).isEmpty, "it tells that moment alone")
    }

    @Test("The second take of a picture is not refused, and a hidden one is")
    func aTwinAndAHiddenOne() throws {
        var library = Self.library()
        var twin = library.0[63]
        twin.stableID = "twin"
        twin.creationDate += 1
        library.0.append(twin)
        library.1["twin"] = library.1[library.0[63].stableID]
        library.1["twin"]?.assetID = "twin"
        var input = InventedRoll.input(assets: library.0, signals: library.1)
        let output = ReplayPipeline.run(input)
        #expect(output.dedupeResult.availableAssetIDs.count == library.0.count - 1)
        let posts = [[library.0[63].stableID, "twin"], [library.0[10].stableID, library.0[11].stableID]]
        #expect(Self.refused(input, posts).isEmpty)
        input.feedState.hiddenAssetIDs = [library.0[10].stableID]
        #expect(Self.refused(input, posts) == [library.0[10].stableID])
    }

    @Test("Whoever has nothing but what others sent keeps it")
    func onlySent() {
        var library: ([AssetRecord], [String: VisionSignals]) = ([], [:])
        let (days, _) = InventedRoll.days(30, framesPerDay: 1)
        for (number, day) in days.enumerated() { Self.add("sent-\(number)", 0, after: day, to: &library) }
        let input = InventedRoll.input(assets: library.0, signals: library.1)
        let feed = ReplayPipeline.run(input).state.queue
        #expect(!feed.isEmpty)
        #expect(ReplayPipeline.refused(
            in: input, about: Set(feed.flatMap(\.orderedAssetIDs)), of: feed
        ).isEmpty)
    }
}
