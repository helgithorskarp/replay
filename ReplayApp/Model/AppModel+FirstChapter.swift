import Foundation
import ReplayCore

/// The first open of a library.
///
/// Nobody waits for a whole library. The best occasions are looked at whole
/// (`OpeningScanPlan`), arranged by the same final passes as a finished feed,
/// read, and shown. The rest of the library follows behind the reader, who
/// keeps every post they were given.
extension AppModel {
    /// True until this library has been given a feed once.
    var isMakingFirstChapter: Bool {
        persisted.checkpoint.lastCompletedAt == nil
            && persisted.feedState.streamingReveal?.isOpen != true
    }

    /// Looks at the first chapter and opens the feed on it.
    ///
    /// - Parameter resumes: whether part of this library was looked at before
    ///   the app was closed on it.
    /// - Returns: nil when the pass may go on, the reason when it has to stop.
    func makeFirstChapter(resumes: Bool, passGen: Int) async -> PassInterruption? {
        chapterFrames = DeviceFeedDefaults.openingFrames
        waitEstimate = WaitEstimate()
        waitIsFinishing = false
        updateWaitLine()
        var looked = 0
        let failedBefore = persisted.ioFailureReasons.count
        // Nothing is asked for twice, whatever became of it the first time.
        var asked = Set<String>()
        var isSketched = false
        while true {
            let candidates = await chapterPlan()
            if Task.isCancelled || passGen != passGeneration { return .atBoundary }
            let pending = candidates.frames.filter {
                !persisted.checkpoint.scoredAssetIDs.contains($0) && !asked.contains($0)
            }
            asked.formUnion(pending)
            if resumes, looked == 0, !pending.isEmpty,
               pending.count < candidates.frames.count {
                noteWaitResumed()
            }
            // Those that could not be looked at were replaced by the next
            // best, so the total is what has been done and what is left.
            let done = candidates.frames.count - pending.count
            let total = candidates.frames.count
            if !pending.isEmpty {
                let half = max(1, total / 2 - done)
                let stop = await look(
                    at: pending, readsHeaders: false, passGen: passGen
                ) { count in
                    looked += 1
                    noteLooked(
                        done: done + count, of: total,
                        left: WaitEstimate.leftToLook(
                            wanted: pending.count - count, looked: looked,
                            failed: persisted.ioFailureReasons.count - failedBefore,
                            untried: candidates.readable - done - count
                        )
                    )
                    if !isSketched, count >= half, total >= 200 {
                        isSketched = true
                        Task { await sketchWaitStories(passGen: passGen) }
                    }
                    return nil
                }
                if let stop { return stop }
                continue
            }
            waitIsFinishing = true
            updateWaitLine()
            applyCameraMetadataUpdates(&stagedCameraHeaders)
            guard let output = await rebuiltFeed(
                readingThrough: DeviceFeedDefaults.openingPosts,
                asWholeFeed: true, passGen: passGen
            ) else { return .atBoundary }
            apply(output)
            persisted.feedState.queue = WaitStories.holdingBack(
                persisted.feedState.queue, told: photographsOnTheGlobe
            )
            let hasEnough = clearedDepth >= DeviceFeedDefaults.openingPosts
            if hasEnough || candidates.isWholeLibrary { break }
            // Too much of it was nothing anybody would post. Look further.
            waitIsFinishing = false
            updateWaitLine()
            chapterFrames += DeviceFeedDefaults.openingFrames
        }
        guard clearedDepth > 0 else {
            // Nothing in the whole library makes a post. The end of the pass
            // says so, and offers what can be done about it.
            await savePersisted()
            return nil
        }
        openFeed()
        await FirstOpenTrace.shared.mark("reveal.open", [
            "scored": Double(persisted.checkpoint.scoredAssetIDs.count),
            "planned": Double(chapterFrames),
            "queue": Double(persisted.feedState.queue.count),
            "published": Double(posts.count),
        ])
        await FirstOpenTrace.shared.markStageTotals(
            "stage.totals.reveal",
            totals: await StageProfiler.shared.totalsSnapshot()
        )
        await savePersisted()
        // The rest is work behind a reader and has to run as such. A task's
        // priority cannot be lowered once it is running, so this one ends and
        // the next carries on from the same place. With nobody there it just
        // goes on.
        return isSceneActive ? .demoteAfterReveal : nil
    }

    /// Lets the reader in and promises them the posts they open with.
    func openFeed() {
        let opened = StreamingRevealPolicy.open(
            persisted.feedState.streamingReveal ?? StreamingRevealState(),
            assembledQueueIDs: persisted.feedState.queue.map(\.id),
            publishedDepth: clearedDepth
        )
        persisted.feedState.streamingReveal = opened
        rememberLockedPosts(opened)
        publishPersistedState()
        arrive()
    }

    private struct ChapterPlan: Sendable {
        var frames: [String]
        /// How many photographs of this library could be in a chapter.
        var readable: Int
        var isWholeLibrary: Bool
    }

    /// The best occasions among the photographs that can be looked at. Those
    /// that failed are passed over, and the next best take their place.
    private func chapterPlan() async -> ChapterPlan {
        let assets = persisted.assets
        let failed = Set(persisted.ioFailureReasons.keys)
        let exclusions = MetadataExclusions(feedState: persisted.feedState)
        let configuration = Self.pipelineConfiguration
        let limit = chapterFrames
        return await Task.detached(priority: .userInitiated) {
            let readable = MetadataPrefilter.run(
                assets: assets, exclusions: exclusions, configuration: configuration
            ).includedAssets.filter { !failed.contains($0.stableID) }
            let frames = OpeningScanPlan.order(assets: readable, limit: limit)
            return ChapterPlan(
                frames: frames, readable: readable.count,
                isWholeLibrary: frames.count >= readable.count
            )
        }.value
    }
}
