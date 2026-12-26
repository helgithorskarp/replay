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
        /// By a better take of the same shot, the picture whose place it took.
        var betterTakes: [String: String] = [:]
        /// By the picture shown: it and its takes, when somebody still has to look who
        /// smiles in one of them.
        var unasked: [String: [String]] = [:]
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
        showBetterTakes(
            of: selected, prepared: &prepared, assetsByID: assetsByID, context: context,
            outcome: &outcome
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
            exchange(sources, in: &prepared[index], assetsByID: assetsByID, context: context)
        }
        return swapped
    }

    /// Whatever chose a picture knew how it is composed and nothing about the
    /// faces in it. So the finished feed is asked once more, picture by
    /// picture: did the same people come out better a few seconds later? That
    /// take may have lost to this one at the duplicate wall long ago.
    private static func showBetterTakes(
        of selected: [Int],
        prepared: inout [PreparedPost],
        assetsByID: [String: AssetRecord],
        context: RankingContext,
        outcome: inout RepeatSweep
    ) {
        guard !context.takes.isEmpty else { return }
        let window = PostCandidateGenerator.sittingChainGap
        func minute(_ asset: AssetRecord) -> Int {
            Int((asset.creationDate.timeIntervalSinceReferenceDate / window).rounded(.down))
        }
        var up = Set(context.feedState.queue.flatMap(\.orderedAssetIDs))
        for index in selected { up.formUnion(prepared[index].spec.orderedAssetIDs) }
        // Only the minutes the feed shows people in are worth looking through.
        var near: [Int: [String]] = [:]
        for id in up where context.signals[id]?.faceQuality != nil {
            guard let at = assetsByID[id].map(minute) else { continue }
            for neighbour in (at - 1)...(at + 1) { near[neighbour] = [] }
        }
        guard !near.isEmpty else { return }
        for asset in context.assets
        where context.signals[asset.stableID]?.faceQuality != nil
            && context.takes.contains(asset.stableID) {
            near[minute(asset)]?.append(asset.stableID)
        }
        let shot = context.sameShot
        for index in selected {
            var better: [String: String] = [:]
            for id in prepared[index].spec.orderedAssetIDs {
                guard let at = assetsByID[id].map(minute) else { continue }
                let others = ((at - 1)...(at + 1)).flatMap { near[$0] ?? [] }
                    .filter { !up.contains($0) }
                let rivals = SameShot.rivals(of: id, among: others, in: shot)
                let unasked = rivals.isEmpty ? [] : ([id] + rivals).filter {
                    context.signals[$0]?.expression == nil
                }
                let take = SameShot.betterTake(
                    of: id, among: rivals, in: shot, worth: context.worthByID
                )
                if !unasked.isEmpty { outcome.unasked[take ?? id] = unasked }
                if let take {
                    better[id] = take
                    outcome.betterTakes[take] = id
                    up.insert(take)
                }
            }
            guard !better.isEmpty else { continue }
            exchange(better, in: &prepared[index], assetsByID: assetsByID, context: context)
        }
    }

    /// Puts other pictures in the places of these, with their own crop and trim.
    private static func exchange(
        _ places: [String: String],
        in post: inout PreparedPost,
        assetsByID: [String: AssetRecord],
        context: RankingContext
    ) {
        for new in places.values {
            guard let asset = assetsByID[new] else { continue }
            let signal = context.signals[new]
            post.spec.cropRects[new] = CropPlanner.resolvedRect(
                from: CropPlanner.hint(
                    for: asset, signal: signal,
                    frame: PostCandidateGenerator.frameKind(for: post.spec.archetype)
                )
            )
            if asset.mediaType == .video {
                post.spec.videoTrims[new] =
                    PostCandidateGenerator.bestVideoTrim(for: asset, signal: signal)
            }
        }
        show(
            post.spec.orderedAssetIDs.map { places[$0] ?? $0 },
            in: &post, assetsByID: assetsByID, context: context
        )
    }

    /// The post now holds these frames, and says so everywhere it says anything.
    static func show(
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
