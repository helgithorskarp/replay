import Foundation

/// THE LAST LOOK, over the whole finished feed.
///
/// Every door upstream refuses what it can see, and none of them sees
/// everything: a bag and a chapter are drawn from different pools, a fold and a
/// merge move frames between them, and the reader's queue was built on another
/// day. This runs after all of it, once, over every post at the same time.
extension FeedRanker {
    struct RepeatSweep {
        var frames = 0
        /// Prepared indices of posts that showed nothing of their own.
        var withdrawn: [Int] = []
        /// Copies whose place their own source took.
        var sources = 0
    }

    static func takeDownRepeats(
        selected: inout [Int],
        prepared: inout [PreparedPost],
        assetsByID: [String: AssetRecord],
        context: RankingContext
    ) -> RepeatSweep {
        var outcome = RepeatSweep()
        guard !RuleSwitches.isDisabled("rank.sameShotSweep") else { return outcome }
        // Sources first: a source brings its own day along, and on that day the
        // feed may already show another take of it.
        outcome.sources = showSources(
            of: selected, prepared: &prepared, assetsByID: assetsByID, context: context
        )
        let queue = context.feedState.queue
        let tellings = queue.map {
            SameShot.Telling(frames: $0.orderedAssetIDs, isLocked: true)
        } + selected.map { index in
            let spec = prepared[index].spec
            return SameShot.Telling(
                frames: spec.orderedAssetIDs,
                isBag: spec.archetype == .photoDump
                    || RankingPolicy.isAggregateBag(spec.provenance.clusterID)
            )
        }
        let leaving = SameShot.leaving(tellings, in: context.sameShot)
        for (position, index) in selected.enumerated() {
            let gone = leaving[queue.count + position]
            guard !gone.isEmpty else { continue }
            let kept = prepared[index].spec.orderedAssetIDs.filter { !gone.contains($0) }
            guard !kept.isEmpty else {
                outcome.withdrawn.append(index)
                continue
            }
            outcome.frames += gone.count
            show(kept, in: &prepared[index], assetsByID: assetsByID, context: context)
        }
        let withdrawn = Set(outcome.withdrawn)
        selected.removeAll { withdrawn.contains($0) }
        return outcome
    }

    /// A photo saved again carries the day it was saved. When that copy is all
    /// the feed shows of the picture, its source takes the seat and the post
    /// says the day the picture was taken.
    ///
    /// "Shown" is the test and never "exists": refusing a copy because its
    /// source is somewhere on the roll takes the memory out of the feed.
    private static func showSources(
        of selected: [Int],
        prepared: inout [PreparedPost],
        assetsByID: [String: AssetRecord],
        context: RankingContext
    ) -> Int {
        guard !RuleSwitches.isDisabled("rank.copyGivesWayToSource") else { return 0 }
        let shot = context.sameShot
        var up = Set(context.feedState.queue.flatMap(\.orderedAssetIDs))
        for index in selected { up.formUnion(prepared[index].spec.orderedAssetIDs) }
        var swapped = 0
        for index in selected {
            let frames = prepared[index].spec.orderedAssetIDs
            var sources: [String: String] = [:]
            for id in frames {
                // What the camera wrote is the source.
                guard let copy = assetsByID[id], !shot.fromCamera.contains(id)
                else { continue }
                let better = shot.copies(of: id)
                    .filter {
                        SameShot.isSource($0, of: copy)
                            && !context.feedState.hiddenAssetIDs.contains($0.stableID)
                    }
                    .reduce(nil as AssetRecord?) { best, next in
                        best.map { SameShot.isSource(next, of: $0) ? next : $0 } ?? next
                    }
                // Already up in another post: the last look takes this copy out.
                if let better, !up.contains(better.stableID),
                   !sources.values.contains(better.stableID) {
                    sources[id] = better.stableID
                }
            }
            guard !sources.isEmpty else { continue }
            // The source brings its own day along. A telling of one day may
            // not turn into two because one of its frames was a forward.
            let days = frames.filter { sources[$0] == nil }
                .compactMap { assetsByID[$0]?.creationDate }
            if let first = days.min(), let last = days.max() {
                let reach = context.configuration.coherenceAttachHours * 3_600
                sources = sources.filter { _, source in
                    guard let date = assetsByID[source]?.creationDate else { return false }
                    return date >= first.addingTimeInterval(-reach)
                        && date <= last.addingTimeInterval(reach)
                }
            }
            guard !sources.isEmpty else { continue }
            swapped += sources.count
            up.formUnion(sources.values)
            for source in sources.values {
                guard let asset = assetsByID[source] else { continue }
                let signal = context.signals[source]
                prepared[index].spec.cropRects[source] = CropPlanner.resolvedRect(
                    from: CropPlanner.hint(
                        for: asset, signal: signal,
                        frame: PostCandidateGenerator.frameKind(
                            for: prepared[index].spec.archetype
                        )
                    )
                )
                if asset.mediaType == .video {
                    prepared[index].spec.videoTrims[source] =
                        PostCandidateGenerator.bestVideoTrim(for: asset, signal: signal)
                }
            }
            show(
                frames.map { sources[$0] ?? $0 },
                in: &prepared[index], assetsByID: assetsByID, context: context
            )
        }
        return swapped
    }

    /// The post now holds these frames, and says so everywhere it says anything.
    private static func show(
        _ frames: [String],
        in post: inout PreparedPost,
        assetsByID: [String: AssetRecord],
        context: RankingContext
    ) {
        post.spec.orderedAssetIDs = frames
        post.candidate.orderedAssetIDs = frames
        post.spec.cropRects = post.spec.cropRects.filter { frames.contains($0.key) }
        post.spec.videoTrims = post.spec.videoTrims.filter { frames.contains($0.key) }
        post.spec.tileDimensionsAgree = PostLayout.framesTile(
            dimensions: frames.compactMap { assetsByID[$0] }
                .map { ($0.pixelWidth, $0.pixelHeight) }
        )
        post.candidate.tileDimensionsAgree = post.spec.tileDimensionsAgree
        post.spec.layout = nil
        refreshCaptionAfterTrim(&post, assetsByID: assetsByID, context: context)
    }
}
