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
        /// What went because the feed shows it already.
        var taken: Set<String> = []
        /// Prepared indices of posts that showed nothing of their own.
        var withdrawn: [Int] = []
        /// Copies whose place their own source took.
        var sources = 0
        /// By a better take of the same shot, the picture whose place it took.
        var betterTakes: [String: String] = [:]
        /// By the picture shown: it and its takes, when somebody still has to look who
        /// smiles in one of them.
        var unasked: [String: [String]] = [:]
        /// By the picture shown: takes that are as good and may fill the phone, when it
        /// does not, or nobody knows.
        var fuller: [String: [String]] = [:]
        /// The pixels of brighter takes that had lost before and are shown now. The feed
        /// has to know them by those, like the rest of what it shows.
        var plates: [String: GreyPlate] = [:]
        /// Pictures the feed shows for a copy that somebody marked. They have its heart.
        var loved: Set<String> = []

        /// These records, in which whoever asks later finds that heart.
        func handingOnHearts(
            to assetsByID: [String: AssetRecord]
        ) -> [String: AssetRecord] {
            loved.reduce(into: assetsByID) { $0[$1]?.isFavorite = true }
        }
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
        var context = context
        context.sameShot.hidden = context.feedState.hiddenAssetIDs
        var loved: Set<String> = []
        outcome.sources = showSources(
            of: selected, prepared: &prepared, assetsByID: assetsByID, context: context,
            loved: &loved, hearts: &outcome.loved
        )
        context.sameShot.inherited = loved.union(outcome.loved)
        showBetterTakes(
            of: selected, prepared: &prepared, assetsByID: assetsByID, context: context,
            outcome: &outcome
        )
        context.sameShot.learn(outcome.plates)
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
        var leaving = SameShot.leaving(tellings, in: context.sameShot)
        // What somebody made out of a photograph leaves for it, and nobody brings it in behind
        // this.
        let made = made(
            outOf: Set(tellings.indices.flatMap { at in tellings[at].frames.filter { !leaving[at].contains($0) } }),
            beside: selected.map { prepared[$0].spec }, in: context
        )
        outcome.taken = made
        for at in tellings.indices { leaving[at].formUnion(made.intersection(tellings[at].frames)) }
        for (position, index) in selected.enumerated() {
            let gone = leaving[queue.count + position]
            guard !gone.isEmpty else { continue }
            outcome.taken.formUnion(gone)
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
        // Of what is shown now, a file that came in because another is marked has that heart.
        // So has the file that a copy with a heart was made of, if the copy left for it.
        // Another take has not.
        let shot = context.sameShot
        let shown = Set(queue.flatMap(\.orderedAssetIDs)
            + selected.flatMap { prepared[$0].spec.orderedAssetIDs })
        let left = leaving.flatMap { $0 }.compactMap { shot.assets[$0] }
        let hearts = outcome.loved
        outcome.loved = shown.filter { id in
            let others = left + (loved.contains(id) ? shot.copies(of: id) : [])
            return hearts.contains(id) || others.contains {
                (shot.isLoved($0.stableID) || hearts.contains($0.stableID))
                    && SameShot.isMade(id, of: $0.stableID, in: shot)
            }
        }
        return outcome
    }

    /// Everything that was made out of one of the pictures that are `up`, but for what the reader
    /// has seen or gave its post a heart.
    private static func made(
        outOf up: Set<String>, beside posts: [PostSpec], in context: RankingContext
    ) -> Set<String> {
        let state = context.feedState
        let kept = state.queue + state.readerChoices.loved.map(\.post)
            + posts.filter { state.likedPostIDs.contains($0.id) }
        // A better take that had lost before is known by its pixels for this one question.
        var known = context.sameShot
        known.learn(known.lostPlates.filter { up.contains($0.key) })
        return SameShot.madeOut(of: up, in: known).subtracting(kept.flatMap(\.orderedAssetIDs))
    }

    /// Asked once more when nothing comes in any longer: the last pass may have brought the
    /// photograph of something that was up already. Returns the posts that showed nothing else.
    static func takeDownWhatWasMade(
        selected: inout [Int], prepared: inout [PreparedPost], fuller: inout FullerFeed,
        assetsByID: [String: AssetRecord], context: RankingContext
    ) -> [Int] {
        guard !RuleSwitches.isDisabled("rank.sameShotSweep") else { return [] }
        let posts = selected.map { prepared[$0].spec }
        let up = Set((context.feedState.queue + fuller.rejoined + posts).flatMap(\.orderedAssetIDs))
        let made = made(outOf: up, beside: posts, in: context)
            .filter { up.contains($0) && assetsByID[$0]?.isFavorite != true }
        /// The post in the words for what is left of it, also where it was made of several.
        func without(_ post: PostSpec) -> PostSpec? {
            guard var left = post.telling(
                only: { !made.contains($0) }, assets: assetsByID, deviceTimeZone: context.deviceTimeZone
            ) else { return nil }
            hold(left.orderedAssetIDs, in: &left, assetsByID: assetsByID)
            return left
        }
        for post in fuller.rejoined where !made.isDisjoint(with: post.orderedAssetIDs) {
            without(post).map { fuller.rejoin($0) }
        }
        var withdrawn: [Int] = []
        for index in selected where !made.isDisjoint(with: prepared[index].spec.orderedAssetIDs) {
            guard let left = without(prepared[index].spec) else {
                withdrawn.append(index)
                continue
            }
            prepared[index].spec = left
            prepared[index].candidate.orderedAssetIDs = left.orderedAssetIDs
            prepared[index].candidate.tileDimensionsAgree = left.tileDimensionsAgree
        }
        selected.removeAll(where: withdrawn.contains)
        return withdrawn
    }

    /// A photo saved again carries the day it was saved. When that copy is all
    /// the feed shows of the picture, its source takes the seat and the post
    /// says the day the picture was taken.
    ///
    /// "Shown" is the test and never "exists": refusing a copy because its
    /// source is somewhere on the roll takes the memory out of the feed.
    ///
    /// - Parameter loved: the sources of the copies with a heart, wherever they stand.
    /// - Parameter hearts: those of them that are the source because of that heart.
    private static func showSources(
        of selected: [Int],
        prepared: inout [PreparedPost],
        assetsByID: [String: AssetRecord],
        context: RankingContext,
        loved: inout Set<String>,
        hearts: inout Set<String>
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
                guard !shot.fromCamera.contains(id) else { continue }
                let found = SameShot.source(of: id, in: shot), source = found.id
                guard source != id else { continue }
                if found.hasTheirHeart { hearts.insert(source) }
                // The takes seconds beside it count as copies too, and have hearts of their own.
                if shot.copies(of: source).contains(where: {
                    $0.isFavorite && SameShot.isMade(source, of: $0.stableID, in: shot)
                }) {
                    loved.insert(source)
                }
                // Nobody sees a source that cannot be opened now, and the post with it goes.
                let canBeShown = context.takes.isEmpty || context.takes.contains(source)
                    || context.arrived.contains(source)
                // Already up in another post: the last look takes this copy out.
                if canBeShown, !up.contains(source), !sources.values.contains(source) {
                    sources[id] = source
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
    ///
    /// And a picture that has a page to itself gives it to another take that fills the
    /// phone, when nobody in that one came out worse.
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
        // Only the minutes the feed shows something of are worth looking through.
        var near: [Int: [String]] = [:]
        for id in up {
            guard let asset = assetsByID[id], asset.mediaType != .video else { continue }
            for neighbour in (minute(asset) - 1)...(minute(asset) + 1) { near[neighbour] = [] }
        }
        guard !near.isEmpty else { return }
        for asset in context.assets
        where asset.mediaType != .video && context.takes.contains(asset.stableID) {
            near[minute(asset)]?.append(asset.stableID)
        }
        var shot = context.sameShot
        // A brighter take may have lost to another before, and is known by its pixels too.
        lazy var all = {
            var all = shot
            all.learn(shot.lostPlates)
            return all
        }()
        // Somebody gave the posts of these a heart, with this take of each.
        let chosen = Set(context.feedState.readerChoices.loved.flatMap(\.post.orderedAssetIDs))
        var replaced: Set<String> = []
        for index in selected {
            let post = prepared[index].spec
            var pages = FullPages(of: post, assetsByID: assetsByID, context: context)
            var better: [String: String] = [:]
            for id in post.orderedAssetIDs where !chosen.contains(id) {
                guard let at = assetsByID[id].map(minute) else { continue }
                let around = ((at - 1)...(at + 1)).flatMap { near[$0] ?? [] }
                let others = around.filter { !up.contains($0) }
                guard !others.isEmpty else { continue }
                let beside = around.filter {
                    $0 != id && up.contains($0) && !replaced.contains($0)
                }
                // A take can be the same shot as this picture and as the next one, which
                // are two. It would come in for the one and take the other down.
                func isFree(_ take: String) -> Bool {
                    !beside.contains { SameShot.isSame($0, take, in: shot) }
                }
                func isFreeByPixels(_ take: String) -> Bool {
                    !beside.contains { SameShot.isSame($0, take, in: all) }
                }
                if let loved = lovedTake(of: id, among: others, beside: beside, in: context) {
                    better[id] = loved
                    outcome.betterTakes[loved] = id
                    up.insert(loved)
                    replaced.insert(id)
                    continue
                }
                var rivals = SameShot.rivals(of: id, among: others, in: shot)
                let worth = context.worths(of: rivals.isEmpty ? [] : [id] + rivals)
                var shown = id
                while let best = SameShot.bestTake(
                    of: id, among: rivals, in: shot, worth: worth
                ) {
                    if isFree(best) {
                        shown = best
                        break
                    }
                    rivals.removeAll { $0 == best }
                }
                let soft = shown
                func sharper(
                    among takes: [String], if isWanted: (String) -> Bool = { _ in true }
                ) -> String? {
                    SameShot.sharperTake(
                        of: soft, among: takes, in: shot, worth: context.worth, if: isWanted
                    )
                }
                func brighter(
                    among takes: [String], if isWanted: (String) -> Bool = { _ in true }
                ) -> String? {
                    SameShot.brighterTake(
                        of: soft, among: takes, in: shot, worth: context.worth, if: isWanted
                    )
                }
                // Asked last of all, because it compares the pixels of every neighbour.
                let sharp = sharper(among: others, if: isFree)
                let bright = sharp == nil ? brighter(among: others, if: isFreeByPixels) : nil
                if let clear = sharp ?? bright { shown = clear }
                let unasked = rivals.isEmpty ? [] : ([id] + rivals).filter {
                    context.signals[$0]?.expression == nil
                }
                if pages.hasRoom(around: id, showing: shown) {
                    var takes = rivals.isEmpty
                        ? SameShot.views(of: id, among: others, in: shot) : [id] + rivals
                    // No page is worth the blurred or dim take that was just exchanged, nor one
                    // that nobody can say is better in the same way: a brighter one may be as
                    // blurred.
                    if sharp != nil { takes = takes.filter { sharper(among: [$0]) != nil } }
                    if bright != nil { takes = takes.filter { brighter(among: [$0]) != nil } }
                    let fuller = pages.fuller(
                        than: shown, among: takes, if: bright == nil ? isFree : isFreeByPixels
                    )
                    if let first = fuller.first, first.isCertain {
                        shown = first.id
                    } else if !fuller.isEmpty {
                        outcome.fuller[shown] = fuller.map(\.id)
                    }
                }
                if bright != nil, shot.plates[shown] == nil, let plate = shot.lostPlates[shown] {
                    shot.learn([shown: plate])
                    outcome.plates[shown] = plate
                }
                if !unasked.isEmpty { outcome.unasked[shown] = unasked }
                if shown != id {
                    better[id] = shown
                    outcome.betterTakes[shown] = id
                    up.insert(shown)
                    replaced.insert(id)
                }
            }
            guard !better.isEmpty else { continue }
            exchange(better, in: &prepared[index], assetsByID: assetsByID, context: context)
        }
    }

    /// The take of this shot that somebody gave a heart in Photos. They have seen them all,
    /// so nothing measured is asked, neither faces nor sharpness. Another picture of the
    /// shot that is up already and has a heart itself is enough.
    private static func lovedTake(
        of id: String, among others: [String], beside: [String], in context: RankingContext
    ) -> String? {
        let shot = context.sameShot
        func isLoved(_ id: String) -> Bool { shot.assets[id]?.isFavorite == true }
        guard !RuleSwitches.isDisabled("heart.choosesTheTake"), !isLoved(id) else { return nil }
        let loved = others.filter { take in
            isLoved(take) && SameShot.isSame(id, take, in: shot)
                && !beside.contains { isLoved($0) && SameShot.isSame($0, take, in: shot) }
        }
        let worth = context.worths(of: loved)
        return loved.max { (worth[$0] ?? 0, $1) < (worth[$1] ?? 0, $0) }
    }

    /// Whether what was measured since then found a take that fills the phone for a
    /// picture that does not (`RankingResult.fullerTakes`), so that it is worth arranging
    /// once more.
    public static func somethingFillsThePhone(
        in takes: [String: [String]],
        assetsByID: [String: AssetRecord],
        signals: [String: VisionSignals],
        on page: PageSize
    ) -> Bool {
        func fills(_ id: String) -> Bool? {
            assetsByID[id].flatMap {
                PageComposer.fillsThePhone(
                    TemplateFrame(record: $0, signals: signals[id]), on: page
                )
            }
        }
        return takes.contains { shown, others in
            fills(shown) == false && others.contains { other in
                guard fills(other) == true else { return false }
                // Of a view with nobody in it nothing else has to be known.
                guard signals[shown]?.faceQuality != nil else { return true }
                guard let mine = signals[shown]?.expression else { return false }
                return signals[other]?.expression?.isAsHappy(as: mine) == true
            }
        }
    }

    /// The pages of one post, asked which of its pictures leave ground around them.
    private struct FullPages {
        private let context: RankingContext
        private let assetsByID: [String: AssetRecord]
        private let post: PostSpec
        /// Its pictures that have a page to themselves. Worked out when it is asked for,
        /// which most posts never are.
        private lazy var alone: Set<String> = Set(
            FeedPagePlanner.pages(
                of: post, on: context.page, assetsByID: assetsByID,
                templateFrame: { frame($0) }
            ).filter { $0.assetIDs.count == 1 }.flatMap(\.assetIDs)
        )
        /// How many takes of one picture are worth measuring for its page.
        private static let candidates = 3
        /// How much smaller somebody may stand on a full page than before. A crop that
        /// fills the phone draws them larger, and another take was taken from elsewhere.
        private static let smaller = 0.8

        init(
            of post: PostSpec, assetsByID: [String: AssetRecord], context: RankingContext
        ) {
            self.post = post
            self.assetsByID = assetsByID
            self.context = context
        }

        private func frame(_ id: String) -> TemplateFrame? {
            assetsByID[id].map { TemplateFrame(record: $0, signals: context.signals[id]) }
        }

        private func fills(_ id: String) -> Bool? {
            guard let frame = frame(id) else { return false }
            return PageComposer.fillsThePhone(frame, on: context.page)
        }

        /// Whether `id` has a page to itself, and `shown` in its place may not fill it.
        mutating func hasRoom(around id: String, showing shown: String) -> Bool {
            assetsByID[id]?.mediaType != .video && fills(shown) != true && alone.contains(id)
        }

        /// The takes that are as good a picture as `shown` and may fill the phone. The
        /// first is certain when it does, `shown` does not, and nobody in it came out
        /// worse; then it is the one to show, and the rest need not be measured.
        func fuller(
            than shown: String, among takes: [String], if isFree: (String) -> Bool
        ) -> [(id: String, isCertain: Bool)] {
            let equals = SameShot.equals(
                of: shown, among: takes, in: context.sameShot,
                worth: context.worths(of: [shown] + takes)
            )
            guard !equals.isEmpty, let here = frame(shown) else { return [] }
            let face = PageComposer.largestFace(of: here, on: context.page)
            let isSmall = fills(shown) == false
            var maybe: [(id: String, isCertain: Bool)] = []
            for take in equals {
                let fills = fills(take.id)
                guard fills != false, let frame = frame(take.id) else { continue }
                if fills == nil {
                    // One in thirty that is wider than tall fills the phone. The others
                    // are not worth measuring to find it.
                    guard frame.aspect < 1 else { continue }
                } else {
                    guard PageComposer.largestFace(of: frame, on: context.page)
                        >= Self.smaller * face else { continue }
                }
                guard isFree(take.id) else { continue }
                if isSmall, take.isKnown, fills == true { return [(take.id, true)] }
                maybe.append((take.id, false))
            }
            return Array(maybe.prefix(Self.candidates))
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
            measure(new, for: &post.spec, assetsByID: assetsByID, context: context)
        }
        show(
            post.spec.orderedAssetIDs.map { places[$0] ?? $0 },
            in: &post, assetsByID: assetsByID, context: context
        )
    }

    /// The crop and the trim of a picture that is new to this post.
    static func measure(
        _ new: String, for spec: inout PostSpec,
        assetsByID: [String: AssetRecord], context: RankingContext
    ) {
        guard let asset = assetsByID[new] else { return }
        let signal = context.signals[new]
        spec.cropRects[new] = CropPlanner.resolvedRect(
            from: CropPlanner.hint(
                for: asset, signal: signal,
                frame: PostCandidateGenerator.frameKind(for: spec.archetype)
            )
        )
        if asset.mediaType == .video {
            spec.videoTrims[new] =
                PostCandidateGenerator.bestVideoTrim(for: asset, signal: signal)
        }
    }

    /// The post now holds these frames, and says so everywhere it says anything.
    static func show(
        _ frames: [String],
        in post: inout PreparedPost,
        assetsByID: [String: AssetRecord],
        context: RankingContext
    ) {
        post.candidate.orderedAssetIDs = frames
        hold(frames, in: &post.spec, assetsByID: assetsByID)
        post.candidate.tileDimensionsAgree = post.spec.tileDimensionsAgree
        refreshCaptionAfterTrim(&post, assetsByID: assetsByID, context: context)
    }

    /// The same without its words.
    static func hold(
        _ frames: [String], in spec: inout PostSpec, assetsByID: [String: AssetRecord]
    ) {
        spec.orderedAssetIDs = frames
        spec.cropRects = spec.cropRects.filter { frames.contains($0.key) }
        spec.videoTrims = spec.videoTrims.filter { frames.contains($0.key) }
        spec.tileDimensionsAgree = PostLayout.framesTile(
            dimensions: frames.compactMap { assetsByID[$0] }
                .map { ($0.pixelWidth, $0.pixelHeight) }
        )
        spec.layout = nil
    }
}
