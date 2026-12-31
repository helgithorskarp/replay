import Foundation
import Testing

@testable import ReplayCore

/// The posts a feed opened with, through the rest of the scan.
@Suite("The opening keeps its photographs")
struct OpeningSurvivesTheScanTests {
    /// Every photograph the feed opened with gets a sharper copy later in the scan. Dedupe
    /// prefers the copy, which must not take the post with it.
    @Test("a better copy that arrives later does not take a shown post away")
    func lateTwins() throws {
        let days = 30, frames = 4, opened = 20
        let (assets, signals) = InventedRoll.days(days, framesPerDay: frames)
        var input = InventedRoll.input(assets: assets, signals: signals)
        let first = ReplayPipeline.run(input).state
        try #require(first.queue.count >= opened)
        let shown = Array(first.queue.prefix(opened))

        var allAssets = assets
        var allSignals = signals
        for id in shown.flatMap(\.orderedAssetIDs) {
            let original = try #require(assets.first { $0.stableID == id })
            let twin = "twin-\(id)"
            allAssets.append(AssetRecord(
                stableID: twin,
                creationDate: original.creationDate.addingTimeInterval(1),
                coordinate: original.coordinate,
                timeZoneIdentifier: original.timeZoneIdentifier
            ))
            var signal = try #require(signals[id])
            signal.assetID = twin
            signal.aestheticScore = 0.99
            allSignals[twin] = signal
        }

        input = InventedRoll.input(assets: allAssets, signals: allSignals)
        input.feedState = FeedState().carryingPipelineResult(first)
        var reveal = StreamingRevealState()
        reveal.isOpen = true
        reveal.revealedPostIDs = shown.map(\.id)
        input.feedState.streamingReveal = reveal
        input.retainedQueueIsLocked = true
        let later = ReplayPipeline.run(input)

        let kept = later.state.queue.prefix(opened)
        #expect(kept.map(\.id) == shown.map(\.id))
        #expect(kept.map(\.orderedAssetIDs) == shown.map(\.orderedAssetIDs))
        // The copy is the same picture, so it is not shown as another post.
        // Faces are left out: of a portrait burst, dedupe keeps a few on
        // purpose, because the expression changes between them.
        let twins = Set(shown.flatMap(\.orderedAssetIDs).filter {
            signals[$0]?.faceRects.isEmpty == true
        }.map { "twin-\($0)" })
        #expect(!twins.isEmpty)
        #expect(!later.state.queue.contains {
            !twins.isDisjoint(with: $0.orderedAssetIDs)
        })
    }

    /// The feed opens when five of its first posts are read. Then the rest of the library is
    /// looked at, and the last three stand where they stood, with all their pictures.
    @Test("the posts nobody had read when the feed opened are kept whole")
    func theUnreadOnesOfTheOpening() throws {
        var (assets, signals) = InventedRoll.days(90, framesPerDay: 5)
        for (at, asset) in assets.enumerated() {
            signals[asset.stableID]?.featureVector = Roll.print(at + 1, off: 0)
        }
        // A third of the days, and not all of each.
        let known = signals.filter { id, _ in
            let part = id.split(separator: "-").compactMap { Int($0) }
            return part[0] % 3 == 0 && part[1] < 4
        }
        var input = InventedRoll.input(assets: assets, signals: known)
        input.isFirstChapter = true
        let first = ReplayPipeline.run(input).state
        let opening = Array(first.queue.prefix(DeviceFeedDefaults.openingPosts))
        let reveal = StreamingRevealPolicy.open(
            StreamingRevealState(), assembledQueueIDs: first.queue.map(\.id), publishedDepth: 5
        )
        func next(_ signals: [String: VisionSignals], without gone: Set<String> = []) -> [PostSpec] {
            var input = InventedRoll.input(assets: assets, signals: signals)
            input.feedState = FeedState().carryingPipelineResult(first)
            input.feedState.queue = first.queue.filter { reveal.keptPostIDs.contains($0.id) }
            input.feedState.streamingReveal = reveal
            input.retainedQueueIsLocked = true
            input.isStoryByStory = true
            input.unavailableAssetIDs = gone
            return Array(ReplayPipeline.run(input).state.queue.prefix(opening.count))
        }
        let whole = next(signals)
        #expect(whole.map(\.id) == opening.map(\.id))
        for (now, before) in zip(whole, opening) {
            #expect(Set(now.orderedAssetIDs).isSuperset(of: before.orderedAssetIDs))
        }
        // Reading them says that one picture is somebody's papers, and that another cannot be had.
        // It goes, and the three that stood beside it stay. (Two are no story: that post leaves.)
        let place = try #require(opening.indices.dropFirst(5).first { opening[$0].orderedAssetIDs.count > 3 })
        let bad = opening[place].orderedAssetIDs[1]
        var papers = signals
        papers[bad]?.sceneLabels = [SceneLabel("document", confidence: 0.95)]
        papers[bad]?.isUtility = true
        for now in [next(papers), next(signals, without: [bad])] {
            #expect(!now.contains { $0.orderedAssetIDs.contains(bad) })
            #expect(now.map(\.id) == opening.map(\.id))
            #expect(Set(now[place].orderedAssetIDs).isSuperset(of: opening[place].orderedAssetIDs.filter { $0 != bad }))
        }
    }

    /// A picture was alone when the feed opened, and another one of its minute is looked at
    /// later. While the library is read it may join as long as nobody has been to the post;
    /// then it waits until the feed is finished.
    @Test("a post that was read gets no company behind the reader while the library is read")
    func noCompanyForWhatWasRead() throws {
        var (assets, signals) = InventedRoll.days(12, framesPerDay: 2)
        for at in assets.indices {
            assets[at].hasCameraMetadata = true
            assets[at].isFavorite = true
            signals[assets[at].stableID]?.featureVector = Roll.print(at + 1, off: 0)
        }
        let first = ReplayPipeline.run(
            InventedRoll.input(assets: assets, signals: signals)
        ).state
        var shown = Array(first.queue.prefix(6))
        try #require(shown.count == 6)
        // Two of the days have one picture, and another of its minute that nobody had
        // looked at.
        for place in [0, 2] {
            let id = shown[place].orderedAssetIDs[0]
            let others = Set(shown[place].orderedAssetIDs.dropFirst())
            shown[place].orderedAssetIDs = [id]
            assets.removeAll { others.contains($0.stableID) }
            var soon = try #require(assets.first { $0.stableID == id })
            soon.stableID = "soon-\(place)"
            soon.creationDate += 45
            assets.append(soon)
            var signal = try #require(signals[id])
            signal.assetID = soon.stableID
            signal.featureVector = Roll.print(200 + place, off: 0)
            signals[soon.stableID] = signal
        }

        func feed(seen: Int, isStillOpening: Bool = true) -> [[String]] {
            var input = InventedRoll.input(assets: assets, signals: signals)
            // Every picture is worth as much as the next, and none is junk.
            let nothing = [Double](repeating: 0, count: 32 + 11)
            input.configuration.worthinessProbe = JunkProbe(weights: nothing, bias: 1)
            input.configuration.junkProbe = JunkProbe(weights: nothing, bias: -4)
            var state = FeedState().carryingPipelineResult(first)
            state.queue = shown
            if isStillOpening {
                var reveal = StreamingRevealState()
                reveal.isOpen = true
                reveal.revealedPostIDs = shown.map(\.id)
                reveal.seenDepth = seen
                state.streamingReveal = reveal
            } else {
                state = TellingHistory.markSeen(
                    postIDs: Set(shown.prefix(seen).map(\.id)), at: input.referenceDate, in: state
                )
            }
            input.feedState = state
            input.retainedQueueIsLocked = true
            input.retainedQueueIsFinished = !isStillOpening
            return ReplayPipeline.run(input).state.queue.prefix(6).map(\.orderedAssetIDs)
        }
        let before = shown.map(\.orderedAssetIDs)
        func joined(_ now: [[String]]) -> [Int] {
            now.indices.filter { now[$0] != before[$0] }
        }
        // The first one is on the screen before anybody turns a page.
        #expect(joined(feed(seen: 0)) == [2])
        #expect(joined(feed(seen: 2)) == [2])
        #expect(joined(feed(seen: 3)).isEmpty)
        // A finished feed takes them in, read or not: no other post will tell them. And the
        // second one gets the rest of its day for as long as nobody has been to it.
        for seen in [0, 1, 3, 6] {
            let now = feed(seen: seen, isStillOpening: false)
            #expect(joined(now) == (seen < 2 ? [0, 1, 2] : [0, 2]))
            #expect(Set(now.joined()).isSuperset(of: ["soon-0", "soon-2"]))
        }
    }

    /// The shown photo lost its place to a sharper twin, and still it is what
    /// the reader sees. A forward of it, saved a year on, is that picture.
    @Test("a copy of a shown photo stays out even after a twin outranked the photo")
    func copyOfAShownTwin() throws {
        var (assets, signals) = InventedRoll.days(30, framesPerDay: 4)
        for (at, asset) in assets.enumerated() {
            signals[asset.stableID]?.featureVector = Roll.print(at + 1, off: 0)
        }
        let first = ReplayPipeline.run(
            InventedRoll.input(assets: assets, signals: signals)
        ).state
        // Of a portrait burst the wall keeps a few, so the photo has no face.
        let shown = try #require(first.queue.first)
        let id = try #require(shown.orderedAssetIDs.first {
            signals[$0]?.faceRects.isEmpty == true
        })
        let at = try #require(assets.firstIndex { $0.stableID == id })
        let original = assets[at]
        func add(
            _ name: String, after seconds: Double, off: Double = 0, camera: Bool?
        ) throws {
            var asset = AssetRecord(
                stableID: name,
                creationDate: original.creationDate.addingTimeInterval(seconds),
                coordinate: original.coordinate, timeZoneIdentifier: "UTC"
            )
            asset.hasCameraMetadata = camera
            assets.append(asset)
            var signal = try #require(signals[id])
            signal.assetID = name
            signal.aestheticScore = 0.99
            signal.featureVector = Roll.print(at + 1, off: off)
            signals[name] = signal
        }
        try add("twin", after: 1, camera: true)
        // Squeezed on the way: near enough to ask the pixels, not to do without.
        try add("forward", after: 400 * 86_400, off: 0.30, camera: nil)

        // Somebody is at that post, or the feed is finished and nobody has come to it.
        func ships(plates: Bool, isFinished: Bool = false) -> Bool {
            var input = InventedRoll.input(assets: assets, signals: signals)
            if plates {
                input.plates = [id: Scene(1).plate(), "forward": Scene(1).plate(gain: 0.9)]
            }
            input.feedState = FeedState().carryingPipelineResult(first)
            if !isFinished {
                var reveal = StreamingRevealState()
                reveal.isOpen = true
                reveal.revealedPostIDs = [shown.id]
                input.feedState.streamingReveal = reveal
            }
            input.retainedQueueIsLocked = true
            input.retainedQueueIsFinished = isFinished
            let result = ReplayPipeline.run(input)
            let queue = result.state.queue
            #expect(!result.dedupeResult.availableAssetIDs.contains(id))
            #expect(queue.first?.orderedAssetIDs == shown.orderedAssetIDs)
            return queue.contains { $0.orderedAssetIDs.contains("forward") }
        }
        #expect(ships(plates: false))
        #expect(!ships(plates: true))
        #expect(!ships(plates: true, isFinished: true))
    }
}
