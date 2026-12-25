import Foundation
import Testing

@testable import ReplayCore

/// THE POSTS A FEED OPENED WITH, THROUGH THE REST OF THE SCAN.
@Suite("The opening keeps its photographs")
struct OpeningSurvivesTheScanTests {
    /// Every photograph the feed opened with gets a sharper copy of itself
    /// later in the scan. Dedupe prefers the copy, and used to take the post
    /// with it.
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
}
