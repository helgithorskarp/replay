import AVFoundation
import Foundation
import os
import ReplayCore

/// Reading and measuring the photographs that are about to be shown.
///
/// The scan does neither: reading words costs more than all it does together,
/// and both are needed for a few hundred photographs, not for the roll, and only
/// those are fetched from iCloud where they are not on the phone. So a
/// post is read just before it joins the feed, and `posts` stops at the first
/// photograph nobody has read (`ReadBeforeShow`) or measured. What a crop may not
/// lose is measured on the same pixels at the same time (`FramingReader`), so a
/// page is as large as it will ever be when somebody first sees it.
extension AppModel {
    /// How much of the queue a reader may reach.
    var clearedDepth: Int { clearedDepth(of: persisted.feedState.queue) }

    /// - Parameter isNew: `queue` is the latest arrangement and not up yet.
    func clearedDepth(of queue: [PostSpec], isNew: Bool = false) -> Int {
        queue.firstIndex { !isCleared($0, isNew: isNew) } ?? queue.count
    }

    func isCleared(_ post: PostSpec, isNew: Bool = false) -> Bool {
        post.orderedAssetIDs.allSatisfy { isCleared($0, isNew: isNew) }
    }

    func isCleared(_ id: String, isNew: Bool) -> Bool {
        if picturesInDoubt.holdsBack(id, inLatest: isNew) { return false }
        if clearedAssetIDs.contains(id) { return true }
        guard ReadBeforeShow.isCleared(persisted.signals[id]),
              !needsFraming(id) || shownUnmeasuredAssetIDs.contains(id),
              !isOwnPage(id) else { return false }
        clearedAssetIDs.insert(id)
        return true
    }

    /// A post without the pictures that cannot be shown: somebody's papers, a page Replay
    /// made, one that is still in iCloud or would not open. They are no reason to take
    /// the others away, so it leaves only when too little of it is left (nil).
    func without(
        _ post: PostSpec, _ cannotBeShown: (String) -> Bool
    ) -> PostSpec? {
        persisted.feedState.readerChoices.stillTold(post.removing(
            Set(post.orderedAssetIDs.filter(cannotBeShown)), assets: assetsByStableID,
            deviceTimeZone: .current, configuration: Self.pipelineConfiguration
        ), of: post)
    }

    /// The first `depth` posts of a new arrangement, each without what cannot be shown.
    ///
    /// - Parameter had: the posts somebody has, as they have them. They keep that, however
    ///   far down they stand and whatever has joined them.
    func withoutWhatCannotBeShown(
        _ queue: [PostSpec], through depth: Int, had: [String: PostSpec]
    ) -> [PostSpec] {
        queue.enumerated().compactMap { position, post in
            let theirs = had[post.id]
            guard position < depth || theirs != nil else { return post }
            return without(post) {
                theirs?.orderedAssetIDs.contains($0) != true && !isCleared($0, isNew: true)
            } ?? theirs
        }
    }

    /// The pages of a saved feed are shown again as they were. Where one was laid out
    /// without its measurements, those are made behind the reader (`readOn`).
    func keepShowingWhatWasNeverMeasured() {
        shownUnmeasuredAssetIDs = Set(
            persisted.feedState.queue.flatMap(\.orderedAssetIDs).filter {
                !needsWords($0) && !isMeasured($0)
            }
        )
    }

    /// Whether Replay made this picture itself. The file says so, and it is
    /// read together with the words, after the feed was arranged.
    private func isOwnPage(_ id: String) -> Bool {
        stagedOrigins[id] == .madeByReplay
            || assetsByStableID[id]?.sourceHints.contains(.madeByReplay) == true
    }

    /// Arranges the feed, and reads what its first `most` posts want to show
    /// before anybody can see them.
    ///
    /// Reading can take a photograph out (it was somebody's papers, or came
    /// off the web) and can put a name to a place, so the feed is arranged
    /// again when it taught the app something. New posts can move up when it
    /// does, and they are read too. What is still unread after that is left out
    /// rather than waited for.
    ///
    /// - Parameter libraryIsRead, base, part: see `runPipeline`.
    /// - Parameter plan: the stories the library is being looked at by. Those that are only
    ///   begun are left out.
    /// - Parameter whole: posts that take in what is left of their days, read or not.
    /// - Parameter fewer: asked of every arrangement, for one that needs less read than that.
    /// - Parameter settled: posts the reader already has. They are not read
    ///   again and not judged again, but for what has joined them.
    /// - Parameter placing: puts the posts in the order they will be shown in,
    ///   before the first of them are read.
    /// - Parameter isOutdated: asked while they are read. True when it is better to
    ///   arrange again than to read on.
    /// - Parameter isEnough: asked while they are read. True when nobody should wait for
    ///   the others. They keep their places and are read later.
    /// - Parameter patience: how many seconds an arrangement may take for somebody to wait
    ///   until it has been made once more. When it takes longer, what cannot be shown is
    ///   left out, and a finished feed owes what the next arrangement may bring.
    /// - Returns: nil when it was outdated, or the pass was called off half way.
    func rebuiltFeed(
        readingThrough most: Int,
        orOnly fewer: (([PostSpec]) -> Int)? = nil,
        asWholeFeed: Bool = false,
        libraryIsRead: Bool = true,
        around base: [PostSpec]? = nil,
        near part: Set<String>? = nil,
        storyByStory plan: StoryPlan? = nil,
        tellingWhole whole: ToldWhole? = nil,
        settled: Set<String> = [],
        passGen: Int,
        placing: (([PostSpec]) -> [PostSpec])? = nil,
        isOutdated: () -> Bool = { false },
        isEnough: () -> Bool = { false },
        patience: Double = .infinity
    ) async -> ReplayPipelineOutput? {
        await lookAtWhatWasPutAway(passGen: passGen)
        guard !Task.isCancelled, passGen == passGeneration else { return nil }
        // What reading taught is put into the same feed. With the photographs that
        // were looked at meanwhile it would be another one, with an opening of its
        // own to read.
        var known = Set(persisted.signals.keys)
        if let plan {
            // One that nobody can get does not hold its story back.
            let seen = known, tried = persisted.checkpoint.scoredAssetIDs
            let told = persisted.feedState.queue.flatMap(\.orderedAssetIDs)
            known = await Task.detached(priority: .userInitiated) {
                seen.intersection(plan.ready(looked: seen.union(tried), told: told))
            }.value
        }
        @MainActor func arranged() async -> ReplayPipelineOutput {
            picturesInDoubt.arrangementBegins()
            let isMade = OSAllocatedUnfairLock(initialState: false)
            let others = Task { await readOnInAHurry(until: isMade, passGen: passGen) }
            var output = await withTaskCancellationHandler {
                await runPipeline(
                    asWholeFeed: asWholeFeed, libraryIsRead: libraryIsRead, around: base,
                    near: part, madeOf: known, isStoryByStory: plan != nil, tellingWhole: whole
                )
            } onCancel: { others.cancel() }
            isMade.withLock { $0 = true }
            // What was begun for them gets a second, as in `read`. Then it stays unread.
            _ = await Self.answer(within: .seconds(1)) { await others.value }
            others.cancel()
            await others.value
            // A story of an earlier sketch keeps its worth: nothing else is on that scale.
            if phase == .indexing, let worth = output.rankingResult.worth {
                sketchWorth.merge(worth) { $1 }
            }
            if let placing { output.state.queue = placing(output.state.queue) }
            return output
        }
        // A feed that is still being made takes everything it can get.
        if persisted.checkpoint.lastCompletedAt == nil { takeBackWhatWaited() }
        var promised = promisedPostIDs
        let had = Dictionary(
            persisted.feedState.queue.lazy
                .filter { settled.contains($0.id) || promised.contains($0.id) }
                .map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        let couldFetch = mayFetchToRead
        // Whoever was in a hurry once has been given posts ahead of it.
        var isHurried = plan != nil && hurry != nil, tried: Set<String> = []
        var output = await arranged()
        var asked: Set<String> = []
        var depth = most
        // Nobody waits for the others any more. Those that are read are finished as always.
        var isShortened = false
        for round in 0..<12 {
            guard !Task.isCancelled, passGen == passGeneration else { return nil }
            isHurried = isHurried || plan != nil && hurry != nil
            // Arranging is what takes long, and for them it is not done again.
            guard round < 4 || isHurried else { break }
            if isHurried {
                // What was read for them while this was arranged has said something since.
                await settleDoubts(in: output.state.queue, isNew: true, passGen: passGen)
                // What they met goes in front, and what tells it again makes room. So the next few
                // are others now, and those are read: without them the whole feed would be thrown
                // away.
                keepWhatWasReached(since: promised, in: &output)
            }
            let met = promisedPostIDs
            output.state.queue = output.state.queue.compactMap { post in
                let theirs = had[post.id]
                return without(post) {
                    theirs?.orderedAssetIDs.contains($0) != true && (wasRefused($0)
                        || isHurried && (picturesInDoubt.holdsBack($0, inLatest: true)
                            || tried.contains($0) && !isCleared($0, isNew: true)))
                } ?? theirs
            }
            if let fewer, !isShortened { depth = min(most, fewer(output.state.queue)) }
            // What they met stands in front, then as many as they have left now, or the next few.
            let next = output.state.queue.indices.filter { !met.contains(output.state.queue[$0].id) }
            if isHurried, let last = next.prefix(max(4, posts.count - met.count)).last { depth = last + 1 }
            let coming = output.state.queue.filter { !settled.contains($0.id) }
            let longer = output.state.queue.filter {
                settled.contains($0.id) && had[$0.id]?.orderedAssetIDs != $0.orderedAssetIDs
            }
            let unread = unread(
                among: (coming.prefix(max(0, depth)) + longer.prefix(max(0, depth)))
                    .flatMap(\.orderedAssetIDs)
            )
            // Those that were read before are shown as soon as this feed is up.
            let unjudged = isShortened
                ? [] : unjudged(among: (coming + longer).flatMap(\.orderedAssetIDs))
            // Also while somebody waits for their first feed: it costs them a second or
            // two, and what they see first is the take where people laugh.
            let first = coming.prefix(max(0, depth))
            let takes = wanted(output.rankingResult.unaskedTakes, of: first)
            // And the take that fills the phone, if it is as good.
            let fuller = wanted(output.rankingResult.fullerTakes, of: first)
            let unmeasured = Set(fuller.values.joined()).filter(needsFraming)
            // One that nobody could look at is left for the next rebuild.
            let unasked = Set(takes.values.joined()).subtracting(asked)
            asked.formUnion(unasked)
            guard !unread.isEmpty || !unasked.isEmpty || !unmeasured.isEmpty
                || !unjudged.isEmpty else { break }
            let mayStop = !isShortened || !unread.isEmpty
            let lesson = await read(
                unread, smilesIn: unasked, framingOf: unmeasured, filesOf: unjudged,
                width: {
                    isLookingAtChapter && !waitIsFinishing
                        ? DeviceFeedDefaults.readingWidthWhileLooking : scoringWidth
                },
                isOutdated: { isOutdated() || mayStop && isEnough() }, passGen: passGen
            )
            if isOutdated() { return nil }
            tried.formUnion(unread)
            /// No camera took these, say their files now, and no arrangement has heard it yet.
            func doubt(but known: Set<String> = []) {
                unjudged.filter {
                    !known.contains($0) && assetsByStableID[$0]?.provenance.headerProvenAbsent == true
                }.forEach { picturesInDoubt.doubt($0) }
            }
            if isHurried { doubt(but: promisedPictures) }
            if mayStop, isEnough() {
                depth = min(depth, depthInHand(of: output.state.queue.prefix(depth)))
                isShortened = true
                asked = asked.filter { persisted.signals[$0]?.expression != nil }
            }
            let happier = unasked.isEmpty ? [] : whereSomebodyIsHappier(in: takes)
            // Who took one of them may have been heard beside it (`hearWhoTookThem`).
            let isInDoubt = first.contains {
                $0.orderedAssetIDs.contains { picturesInDoubt.isOpen($0, inLatest: true) }
            }
            if lesson.isWorthArranging(inRound: round) || isInDoubt || !happier.isEmpty
                || FeedRanker.somethingFillsThePhone(
                    in: fuller, assetsByID: assetsByStableID, signals: persisted.signals,
                    on: devicePage
                ) {
                // Somebody in a hurry does not wait for it: the next rebuild hears all of it.
                if isHurried { continue }
                // Without the network an arrangement leaves out everything that nobody has read. Of a
                // finished feed the posts are cut instead, and get it back (`ShortenedPost`).
                let hasLostTheNetwork = persisted.checkpoint.lastCompletedAt != nil
                    && couldFetch && !mayFetchToRead
                guard rebuildSeconds <= patience, !hasLostTheNetwork else {
                    doubt()
                    owe(happier)
                    break
                }
                promised = promisedPostIDs
                output = await arranged()
            }
            // Of these nobody has heard who took them. They count as unread, so they are
            // asked again before they are shown.
            for id in output.state.queue.prefix(DeviceFeedDefaults.openingPosts)
                .flatMap(\.orderedAssetIDs) where isShortened && mayFetchItsFile(id) {
                persisted.signals[id]?.textReadLongestSide = nil
                clearedAssetIDs.remove(id)
            }
        }
        await settleDoubts(in: output.state.queue, isNew: true, passGen: passGen)
        guard !Task.isCancelled, passGen == passGeneration else { return nil }
        // The next arrangement hears what speaks against these, and brings back the others.
        if persisted.checkpoint.lastCompletedAt != nil {
            owe(Set(output.state.queue.flatMap(\.orderedAssetIDs)
                .filter { picturesInDoubt.holdsBack($0, inLatest: true) }))
        }
        let whole = output.state.queue
        if let fewer, !isShortened { depth = min(most, fewer(whole)) }
        output.state.queue = withoutWhatCannotBeShown(whole, through: depth, had: had)
        writeDownWhatWasCut(from: whole, to: output.state.queue)
        keepWhatWasReached(since: promised, in: &output)
        return output
    }

    /// Looks at the photographs that are never to be shown, and offers them to nobody.
    ///
    /// They are in no plan, so on a new iPhone nobody has looked at them, and what nobody has
    /// looked at has no other takes (`SameShot.others`): the one taken two seconds later would
    /// be shown. So this comes before any feed is arranged, once for each.
    func lookAtWhatWasPutAway(passGen: Int) async {
        let unknown = persisted.feedState.hiddenAssetIDs.filter {
            assetsByStableID[$0] != nil && !isLeftOut($0)
                && !persisted.checkpoint.scoredAssetIDs.contains($0)
        }
        guard !unknown.isEmpty else { return }
        _ = await look(
            at: LookLine(unknown.sorted()), readsHeaders: false, glancesAtClips: true,
            waitsForTheHeat: false, passGen: passGen
        ) { _ in nil }
    }

    /// Of what the ranking wants to know about other takes, by the photograph it shows,
    /// the part that concerns these posts.
    private func wanted(
        _ takes: [String: [String]]?, of posts: ArraySlice<PostSpec>
    ) -> [String: [String]] {
        guard let takes else { return [:] }
        let shown = Set(posts.flatMap(\.orderedAssetIDs))
        return takes.filter { shown.contains($0.key) }
    }

    /// The pictures shown for which looking found a take that could go in their place.
    private func whereSomebodyIsHappier(in takes: [String: [String]]) -> Set<String> {
        Set(takes.filter { shown, others in
            guard let mine = persisted.signals[shown]?.expression else { return false }
            return others.contains {
                persisted.signals[$0]?.expression?.maySpeak(against: mine) == true
            }
        }.keys)
    }

    func unread(among ids: [String]) -> [String] {
        var seen: Set<String> = []
        return ids.filter {
            (needsWords($0) || needsFraming($0)) && seen.insert($0).inserted
        }
    }

    func needsWords(_ id: String) -> Bool {
        ReadBeforeShow.isOwed(persisted.signals[id])
    }

    func needsFraming(_ id: String) -> Bool {
        // One that has gone cannot be measured, though its post keeps it while it is on
        // screen.
        persisted.signals[id] != nil && !isMeasured(id) && !unmeasurableAssetIDs.contains(id)
    }

    /// Whether it is known what a page may not cut off. Of a wide clip an earlier version
    /// asked the still only, and whoever is in it moves. Nor did it ask where a horse stands.
    private func isMeasured(_ id: String) -> Bool {
        guard let signals = persisted.signals[id], let framing = signals.framing,
              !framing.shouldAskWhatIsInFront(signals.sceneLabels) else { return false }
        return framing.peopleInFilm != nil || assetsByStableID[id]?.isWideClip != true
    }

    /// Reads the posts of a finished feed that nobody has read yet, from the
    /// top, and shows each as it is done.
    func readTheRestOfTheFeed(passGen: Int) async {
        while await readOn(posts: 8, width: { scoringWidth }, passGen: passGen) {}
    }

    /// Reads the next `count` posts that nobody has read or measured yet and shows
    /// them, without what turns out to be nothing to show.
    ///
    /// - Returns: false when there was nothing left to read, or nothing came of it.
    func readOn(
        posts count: Int, width: () -> Int, isUrgent: Bool = false,
        isOutdated: () -> Bool = { false }, passGen: Int
    ) async -> Bool {
        func toRead() -> [PostSpec] {
            Array(persisted.feedState.queue.lazy.filter {
                $0.id != self.heldDeletedPostID && (!self.isCleared($0)
                    || $0.orderedAssetIDs.contains(where: self.needsFraming))
            }.prefix(count))
        }
        let next = toRead()
        guard !next.isEmpty, !Task.isCancelled, passGen == passGeneration
        else { return false }
        _ = await read(
            unread(among: next.flatMap(\.orderedAssetIDs)),
            width: width, isUrgent: isUrgent, isOutdated: isOutdated, passGen: passGen
        )
        await settleDoubts(in: next, passGen: passGen)
        // What was not read any more was not refused.
        guard !Task.isCancelled, passGen == passGeneration, !isOutdated() else { return false }
        // Those that are in doubt now are left out until the feed has been arranged with that.
        if persisted.checkpoint.lastCompletedAt != nil {
            owe(Set(next.flatMap(\.orderedAssetIDs).filter { picturesInDoubt.holdsBack($0) }))
        }
        let refused = Set(next.filter { !isCleared($0) }.map(\.id))
        if !refused.isEmpty {
            // The one on screen waits until the page is turned (`letGoOfDeletedPost`).
            cut(refused.subtracting([heldDeletedPostID].compactMap(\.self))) {
                !isCleared($0, isNew: false)
            }
        }
        publishPersistedState()
        if phase == .indexing, !posts.isEmpty { arrive() }
        return toRead() != next
    }

    /// These posts go on without the pictures that cannot be shown.
    func cut(_ postIDs: Set<String>, _ cannotBeShown: (String) -> Bool) {
        let before = persisted.feedState.queue
        setQueue(before.compactMap {
            postIDs.contains($0.id) ? without($0, cannotBeShown) : $0
        })
        writeDownWhatWasCut(from: before, to: persisted.feedState.queue)
    }

    /// The last rebuild of a first scan reads the whole feed before it takes the old
    /// one's place, which can be hundreds of photographs. Somebody at the end of the
    /// old one gets its next posts meanwhile, each as soon as it has been read.
    /// So does whoever is in a hurry, and past one that still waits for a photograph.
    func showWhatWasJustRead(beyond depth: Int = 0, isUrgent: Bool = false) {
        guard visionPassAttemptedAll || isUrgent || hurry != nil, feedIsProvisional,
              let reveal = persisted.feedState.streamingReveal, reveal.isOpen else { return }
        let ready = clearedDepth
        if hurry != nil, ready < reveal.seenDepth + 2, ready >= reveal.revealedPostIDs.count {
            // As in `readOn`, what was read and cannot be shown is left out.
            let read = persisted.feedState.queue.dropFirst(ready).prefix(8).filter {
                !isCleared($0) && left(of: $0).isEmpty
                    && !$0.orderedAssetIDs.contains { picturesInDoubt.isOpen($0) }
            }.map(\.id)
            if !read.isEmpty { cut(Set(read)) { !isCleared($0, isNew: false) } }
            let queue = persisted.feedState.queue, order = StreamingRevealPolicy.passing(
                queue, at: ready, window: Self.pipelineConfiguration.occasionSpacingPositions
            ) { isCleared($0) }
            if order != queue { setQueue(order) }
        }
        if clearedDepth > depth { publishPersistedState() }
    }

    /// While a feed is arranged, somebody in a hurry gets the next posts of the one that is up.
    private func readOnInAHurry(until isMade: OSAllocatedUnfairLock<Bool>, passGen: Int) async {
        guard feedIsProvisional, persisted.feedState.streamingReveal?.isOpen == true else { return }
        while !isMade.withLock({ $0 }), !Task.isCancelled, passGen == passGeneration {
            if !nextInAHurry(besides: []).isEmpty, await readOn(
                posts: 1, width: { scoringWidth }, isUrgent: true,
                isOutdated: { isMade.withLock { $0 } }, passGen: passGen
            ) { continue }
            try? await Task.sleep(for: .milliseconds(50))
        }
    }

    /// What nobody has read of the posts somebody in a hurry comes to in the next ten seconds.
    /// When they have no other, not of those that wait for what was `begun`.
    ///
    /// - Parameter isHere: only of those for which nothing has to come out of iCloud.
    private func nextInAHurry(besides begun: Set<String>, onThePhone isHere: Bool = false) -> [String] {
        guard let hurry, let seen = persisted.feedState.streamingReveal?.seenDepth else { return [] }
        let isShort = clearedDepth < seen + 2
        return persisted.feedState.queue.dropFirst(seen).lazy
            .filter { !isShort || self.isCleared($0) || !self.left(of: $0, besides: begun).isEmpty }
            .prefix(Int(min(16, 10 / max(0.1, hurry))))
            .filter {
                !isHere || self.isOnThePhone($0)
                    && !$0.orderedAssetIDs.contains(where: self.mayFetchItsFile)
            }
            .flatMap { self.left(of: $0, besides: begun) }
    }

    /// What nobody has tried to read of a post.
    private func left(of post: PostSpec, besides begun: Set<String> = []) -> [String] {
        unread(among: post.orderedAssetIDs)
            .filter { !begun.contains($0) && persisted.ioFailureReasons[$0] == nil }
    }

    var promisedPostIDs: Set<String> {
        Set(persisted.feedState.streamingReveal?.revealedPostIDs ?? [])
    }

    /// Those on pages that somebody knows, or is about to turn to.
    private var promisedPictures: Set<String> {
        let promised = promisedPostIDs
        return Set(persisted.feedState.queue.lazy.filter { promised.contains($0.id) }
            .flatMap(\.orderedAssetIDs))
    }

    /// Puts back the posts somebody turned to while `output` was being made, and leaves
    /// those it knew as the reader saw them.
    private func keepWhatWasReached(
        since promised: Set<String>, in output: inout ReplayPipelineOutput
    ) {
        guard let reveal = persisted.feedState.streamingReveal else { return }
        output.state.queue = StreamingRevealPolicy.withoutCompany(
            forReached: persisted.feedState.queue, in: output.state.queue, state: reveal
        )
        let late = Set(reveal.revealedPostIDs).subtracting(promised)
        guard !late.isEmpty else { return }
        let reached = persisted.feedState.queue.filter { late.contains($0.id) && isCleared($0) }
        output.state.queue = StreamingRevealPolicy.keeping(
            reached: reached, in: output.state.queue, state: reveal
        )
        picturesInDoubt.takeOver(reached.flatMap(\.orderedAssetIDs), intoLatest: true)
        // The rebuild knew nothing of these, and may tell one of their days again right behind.
        output.state.queue = StreamingRevealPolicy.spaced(
            output.state.queue, behind: reveal.keptPostIDs.count,
            window: Self.pipelineConfiguration.occasionSpacingPositions
        )
    }

    /// How many of these posts could be shown now, each without what has turned out to be
    /// nothing to show, and as far as every file has been heard that is worth asking.
    func depthInHand(of opening: ArraySlice<PostSpec>) -> Int {
        let left = opening.compactMap { post in
            without(post) {
                needsWords($0) ? persisted.ioFailureReasons[$0] != nil
                    : !needsFraming($0) && !isCleared($0, isNew: true)
            }
        }
        return left.firstIndex {
            !isCleared($0, isNew: true) || $0.orderedAssetIDs.contains(where: mayFetchItsFile)
        } ?? left.count
    }

    /// Whether a photograph was read and may not be shown, or nobody could read it.
    func wasRefused(_ id: String) -> Bool {
        guard let signal = persisted.signals[id] else { return true }
        return !ReadBeforeShow.isOwed(signal) && !ReadBeforeShow.isCleared(signal)
    }

    /// What reading a batch of photographs changed, the least first.
    enum Lesson: Int, Comparable {
        case nothing
        /// Words, or a camera's name: it can put a name to a place.
        case learned
        /// The file names no camera, or there is a sentence on a picture without one, so
        /// the rules for saved pictures now have something to say about it, and have not
        /// said it yet.
        case doubted
        case refused

        static func < (one: Lesson, other: Lesson) -> Bool {
            one.rawValue < other.rawValue
        }

        /// A name for a place is worth one more arrangement, not four. A
        /// photograph that should not be shown is worth every one.
        func isWorthArranging(inRound round: Int) -> Bool {
            self >= .doubted || (self == .learned && round == 0)
        }
    }

    /// Reads photographs, a few at a time, and says what came of it.
    ///
    /// - Parameter smilesIn: those in which somebody has to look who smiles.
    /// - Parameter framingOf: those of which only the crop has to be measured. Of one that
    ///   is not among `shown` nothing is read.
    /// - Parameter filesOf: those of which only the file is asked who made it.
    /// - Parameter changed: those among `shown` that are read once more.
    /// - Parameter width: how many at once. Asked again after each of them.
    /// - Parameter isUrgent: somebody is about to get to them, so they do not wait
    ///   behind the rest of the work of a pass.
    /// - Parameter isOutdated: asked again after each. True leaves the rest unread.
    func read(
        _ shown: [String], smilesIn takes: Set<String> = [],
        framingOf others: Set<String> = [], filesOf unjudged: Set<String> = [],
        again changed: Set<String> = [], width: () -> Int,
        isUrgent: Bool = false, isOutdated: () -> Bool = { false }, passGen: Int
    ) async -> Lesson {
        var onAPage = Set(shown), begun: Set<String> = []
        let ids = shown + takes.union(others).union(unjudged).subtracting(onAPage).sorted()
        guard !ids.isEmpty, !isOutdated() else { return .nothing }
        let start = ContinuousClock.now
        let asked = Double(ids.count)
        Task { await FirstOpenTrace.shared.mark("reading.begun", ["photographs": asked]) }
        var waiting = ids.compactMap { assetsByStableID[$0] }[...]
        /// Its own wishes. They take turns with those of somebody in a hurry, or it would never end.
        var left = Set(waiting.map(\.stableID)), moments = 4
        var coming: [String: OnItsWay] = [:]
        var lesson = Lesson.nothing
        var lanes = 0, running = 0, count = 0
        var files = 0, filesThatCame = 0
        // Waiting for iCloud is no work, so several are on their way at once.
        @MainActor func sendForTheNext() {
            guard mayFetchToRead else { return }
            let pictures = picturesToRead
            let priority: TaskPriority = isUrgent ? .userInitiated : .utility
            for record in waiting.prefix(PicturesToRead.onTheirWay) {
                let id = record.stableID
                guard coming[id] == nil, record.mediaType != .video else { continue }
                let isShown = onAPage.contains(id)
                var sent = OnItsWay()
                if isShown, isCopy(id), needsWords(id) || changed.contains(id) {
                    sent.picture = Task.detached(priority: priority) {
                        await pictures.photograph(id, true)
                    }
                }
                if isShown || unjudged.contains(id), mayFetchItsFile(id) {
                    sent.file = Task.detached(priority: priority) {
                        await Self.whatTheFileSays(of: id, nil, pictures, mayFetch: true)
                    }
                }
                coming[id] = sent
            }
        }
        defer { coming.values.forEach { $0.cancel() } }
        // What is on the phone is read to its end, unless the feed is about to open. Each is
        // let go of as soon as it was heard: a task that is done still holds its picture.
        var sent: [String: OnItsWay] = [:]
        var films: [String: Task<ReadPhotograph, Never>] = [:]
        /// Of these the film is not on the phone, and comes while it is read.
        let filmsOnTheirWay = OSAllocatedUnfairLock(initialState: Set<String>())
        var isCalledOff = false
        let hadWiFi = DeferredFetchGate.shared.lastKnownReading.hasUnmeteredNetwork
        // On a phone that is dangerously hot it stands still, as the looking does, but for
        // what the reader is about to get to.
        var isTooHot: Bool { PhoneState.heat == .critical && !isWaiting && !isShortOfPosts }
        await withTaskGroup(of: ReadPhotograph?.self) { group in
            @MainActor func dispatch() {
                let wanted = isTooHot ? 0 : width()
                lanesReading += wanted - lanes
                lanes = wanted
                if hurry != nil { showWhatWasJustRead(beyond: clearedDepth) }
                while !isOutdated() {
                    // To wait for iCloud is no work. Where every lane does, somebody in a hurry
                    // gets one more, for what is on the phone.
                    let isBeside = running == lanes && running > 0
                        && running == films.count + sent.values.count(where: \.isComing)
                    guard running < lanes || isBeside else { break }
                    if !left.isEmpty, isBeside || waiting.isEmpty || begun.count.isMultiple(of: 2),
                       let id = nextInAHurry(besides: begun, onThePhone: isBeside).first,
                       let next = assetsByStableID[id] {
                        onAPage.insert(id)
                        waiting = ([next] + waiting.filter { $0.stableID != id })[...]
                    } else if isBeside { break }
                    guard let record = waiting.first else { break }
                    sendForTheNext()
                    waiting.removeFirst()
                    begun.insert(record.stableID)
                    let film = picturesToRead.film
                    var pictures = picturesToRead
                    pictures.film = { id, mayFetch in
                        if mayFetch { filmsOnTheirWay.withLock { _ = $0.insert(id) } }
                        return await film(id, mayFetch)
                    }
                    let reader = vision
                    let mayFetch = mayFetchToRead
                    let id = record.stableID
                    let onItsWay = coming.removeValue(forKey: id)
                    let isShown = onAPage.contains(id)
                    let isAgain = isShown && changed.contains(id)
                    let isUnread = isShown && needsWords(id) || isAgain
                    let isUnmeasured = (isShown || others.contains(id)) && needsFraming(id)
                        || isAgain
                    let asked = ReadPhotograph.Questions(
                        words: isUnread,
                        rest: isShown && persisted.signals[id]?.isGlance == true,
                        // Of a clip nobody has read only the poster can have been measured,
                        // while its film was away.
                        framing: isUnmeasured || isUnread && record.mediaType == .video,
                        still: isUnmeasured && !isUnread ? persisted.signals[id]?.framing : nil,
                        labels: persisted.signals[id]?.sceneLabels ?? [],
                        header: (isShown || unjudged.contains(id))
                            && Self.headerIsUnread(record),
                        smile: takes.contains(id), again: isAgain
                    )
                    running += 1
                    let work = Task(priority: isUrgent ? .userInitiated : nil) { [pictures] in
                        await Self.read(
                            record, asked, mayFetch: mayFetch, onItsWay: onItsWay,
                            pictures: pictures, vision: reader
                        )
                    }
                    sent[id] = onItsWay
                    guard record.mediaType == .video, isCopy(id) else {
                        group.addTask { await Self.hear(work) }
                        continue
                    }
                    films[id] = work
                    let patience = patienceWithAFilm, isSilent = photosIsSilent
                    group.addTask {
                        // It comes while it is read, and a frame that does not come
                        // cannot be called off.
                        await Self.answer(within: patience, unless: { isSilent(.seconds(2)) }) {
                            await Self.hear(work)
                        }
                            ?? ReadPhotograph(
                                assetID: id, asked: asked, words: nil, whole: nil,
                                framing: nil, expression: nil, hasCameraMake: nil,
                                origin: nil, clock: nil, wasRefused: false, isAway: true,
                                fetch: .failed
                            )
                    }
                }
            }
            /// Somebody looks at the clock while every lane waits for iCloud, or for the phone
            /// to cool down.
            func tick() {
                group.addTask {
                    try? await Task.sleep(for: .milliseconds(250))
                    return nil
                }
            }
            dispatch()
            tick()
            while running > 0 || !waiting.isEmpty && !isCalledOff && !isOutdated(),
                  let answer = await group.next() {
                guard !Task.isCancelled, passGen == passGeneration else {
                    group.cancelAll()
                    return
                }
                if !isCalledOff, isOutdated() {
                    isCalledOff = true
                    sent.values.forEach { $0.cancel() }
                    if waitIsFinishing { group.cancelAll() } else { films.values.forEach { $0.cancel() } }
                }
                // Nothing that was begun on Wi-Fi goes on without it. It is asked for again.
                let isCutOff = hadWiFi
                    && !DeferredFetchGate.shared.lastKnownReading.hasUnmeteredNetwork
                if isCutOff {
                    (Array(coming.values) + sent.values).forEach { $0.cancel() }
                    for id in filmsOnTheirWay.withLock({ $0 }) { films[id]?.cancel() }
                }
                if answer == nil, !isCalledOff {
                    // Its own are read, and what was begun beside them for somebody in a hurry gets
                    // a second. It stays unread then: iCloud may take a minute for it, and a whole
                    // feed would wait.
                    if left.isEmpty { moments -= 1 }
                    guard moments > 0 else {
                        group.cancelAll()
                        return
                    }
                    tick()
                    if running == 0 {
                        // Standing still on purpose is not a pass that hangs.
                        notePassHeartbeat()
                        dispatch()
                    } else if hurry != nil { dispatch() }
                }
                guard var result = answer else { continue }
                sent[result.assetID] = nil
                films[result.assetID] = nil
                if result.wasRefused {
                    // iOS does not let the app read behind the lock screen. The
                    // photograph stays unread, and so do the others: the pass
                    // stops, and goes on when the app is opened.
                    group.cancelAll()
                    withUnsafeCurrentTask { $0?.cancel() }
                    return
                }
                running -= 1
                if left.remove(result.assetID) != nil, left.isEmpty { waiting = [] }
                // It stays unread, and is no download that failed. So does one of which its
                // file was about to say who took it.
                let isUnheard = (result.fileWasFetched || result.fileWasLeft)
                    && result.hasCameraMake == nil && result.origin == nil
                if isCalledOff, result.asked.words
                    ? result.words == nil || isUnheard
                    : result.asked.framing && result.framing == nil { continue }
                if isCalledOff || isCutOff, result.hasCameraMake == nil { result.fileWasFetched = false }
                count += 1
                if result.fileWasFetched {
                    files += 1
                    if result.hasCameraMake != nil { filesThatCame += 1 }
                }
                let depth = clearedDepth
                lesson = max(lesson, await keep(result))
                showWhatWasJustRead(beyond: depth, isUrgent: isUrgent)
                if waitIsFinishing { updateWaitLine() }
                if !isCalledOff { dispatch() }
            }
            group.cancelAll()
        }
        lanesReading -= lanes
        let took = start.duration(to: .now)
        await FirstOpenTrace.shared.mark("reading.done", [
            "photographs": Double(count), "lanes": Double(lanes),
            "files": Double(files), "files.came": Double(filesThatCame),
            "published": Double(posts.count),
            "ms": Double(took.components.seconds) * 1_000
                + Double(took.components.attoseconds) / 1e15,
        ])
        return lesson
    }

    /// Writes down what was read, in memory and in the journal a killed app
    /// carries on from.
    func keep(_ result: ReadPhotograph) async -> Lesson {
        let id = result.assetID
        let said: FileOrigin = (result.hasCameraMake, result.origin, result.clock)
        var lesson = Lesson.nothing
        // In one turn with the doubt. What was heard before an arrangement begins is not in doubt
        // in that one, and it can begin before the others have been read.
        note(said, of: id)
        if let hasMake = result.hasCameraMake {
            // A scanner's name leaves as much to be said about a picture as no name at all.
            let isACameras = hasMake && result.origin != .scanned
            lesson = isACameras ? .learned : .doubted
            // One that was read before may be on a page somebody knows.
            if !isACameras, result.asked.words { picturesInDoubt.doubt(id) }
        }
        // Wherever the file was, it has been heard, and nobody waits for it any more.
        if result.hasCameraMake != nil { askedForTheirFile.insert(id) }
        // While Photos answers nobody, that nothing comes says nothing about iCloud.
        let isSilent = photosIsSilent(.zero)
        if result.fileWasFetched, result.hasCameraMake != nil || !isSilent {
            noteFile(of: id, came: result.hasCameraMake != nil)
        }
        if let origin = result.origin, origin != .scanned {
            clearedAssetIDs.remove(id)
            lesson = .refused
        }
        if let whole = result.whole {
            let glance = persisted.signals[id]
            if picturesInDoubt.learn(whole.signals, after: glance) {
                lesson = max(lesson, .doubted)
            }
            persisted.signals[id] = ReadBeforeShow.keepingWords(of: glance, in: whole.signals)
            persisted.cropHints[id] = whole.cropHint
            persisted.checkpoint.scoredAssetIDs.insert(id)
            // All of it before a file is waited for, as in a scan.
            printsInMemory.ids.insert(id)
            fullEmbeddings[id] = FeaturePrint(whole.fullFeatureVector)
            if let plate = whole.plate { plates[id] = plate }
            try? await persistence.appendEmbedding(
                assetID: id, vector: whole.fullFeatureVector
            )
            if let plate = whole.plate {
                try? await persistence.appendPlate(assetID: id, plate: plate)
            }
        }
        if result.fetch == .came { noteFetchedToRead() }
        if result.asked.framing {
            if result.framing != nil || result.asked.again && !result.isAway {
                persisted.signals[id]?.framing = result.framing
            }
            if !result.isAway, !isMeasured(id) { unmeasurableAssetIDs.insert(id) }
        }
        if let expression = result.expression {
            persisted.signals[id]?.expression = expression
        }
        // Photos did not say what the file of one says that somebody may have saved.
        let isUnjudged = result.asked.header && result.hasCameraMake == nil
            && result.origin == nil && UnopenedFiles.shared.isFileUnheard(id)
            && assetsByStableID[id].map(Self.wantsItsCamera) == true
        if !result.asked.words {
            // Read before, and only measured now.
        } else if isUnjudged {
            // Nobody sees it before that is known. The next pass asks again.
            persisted.ioFailureReasons[id] = Self.unopenedReason
            lesson = .refused
        } else if let words = result.words {
            persisted.signals[id]?.recognizedText = words.lines.isEmpty ? nil : words.lines
            persisted.signals[id]?.textReadLongestSide = words.longestSide
            // It was looked at just before, or could not be.
            if result.asked.again, persisted.ioFailureReasons[id] == nil,
               persisted.checkpoint.scoredAssetIDs.contains(id) {
                persisted.checkpoint.changedAssetIDs?.remove(id)
            }
            if persisted.ioFailureReasons[id] == Self.failedReadingReason {
                persisted.ioFailureReasons[id] = nil
            }
            if !ReadBeforeShow.isCleared(persisted.signals[id]) {
                lesson = .refused
            } else if ReadBeforeShow.mayBeAGreeting(assetsByStableID[id], persisted.signals[id]) {
                lesson = max(lesson, .doubted)
                picturesInDoubt.doubt(id)
            } else if !words.lines.isEmpty, lesson == .nothing {
                lesson = .learned
            }
        } else if result.isAway {
            // It is as good as it was, and nobody can show it now.
            letItWait(id, wasAsked: result.fetch == .failed && !wasJustAsleep && !isSilent)
            lesson = .refused
        } else if isLeftAlone {
            // Perhaps the system took its means away. It stays unread, and is not
            // shown before it was.
        } else if result.wasUnheard || result.asked.again {
            // Nobody has looked at it. It is as good as it was, and a later pass asks again.
            persisted.ioFailureReasons[id] = Self.failedReadingReason
            lesson = .refused
        } else {
            // Nobody could read it, so it cannot be shown. It goes back to the
            // photographs that could not be looked at, and is tried again with
            // them.
            persisted.signals.removeValue(forKey: id)
            persisted.cropHints.removeValue(forKey: id)
            persisted.ioFailureReasons[id] = Self.failedReadingReason
            lesson = .refused
        }
        if result.fetch == .came { await writeDownWhatIsOwed() }
        notePassHeartbeat()
        await writeDown(id, said: said)
        return lesson
    }

    /// What is known of a picture, in the journal.
    ///
    /// - Parameter said: what its file has said that is new.
    func writeDown(_ id: String, said: FileOrigin = (nil, nil, nil)) async {
        try? await persistence.appendVisionCheckpoint(
            assetID: id,
            signal: persisted.signals[id],
            cropHint: persisted.cropHints[id],
            failureReason: persisted.ioFailureReasons[id],
            hasCameraMake: said.hasMake,
            origin: said.origin,
            clock: said.clock,
            isInDoubt: picturesInDoubt.holdsBack(id)
        )
    }

    /// What has been sent for before it is a photograph's turn. Nil is not on its way.
    struct OnItsWay {
        var picture: Task<ReadablePicture?, Never>?
        var file: Task<FileAnswer, Never>?
        var isComing: Bool { picture != nil || file != nil }

        func cancel() {
            picture?.cancel()
            file?.cancel()
        }
    }

    /// One photograph read off the main actor.
    struct ReadPhotograph: Sendable {
        /// What nobody knows about it yet.
        struct Questions: Sendable {
            /// Of a clip that was only glanced at, together with what is in it.
            let words: Bool
            let rest: Bool
            let framing: Bool
            /// What was measured of it before. Then only what is missing is asked.
            let still: PhotoFraming?
            /// What the scan says it shows.
            let labels: [SceneLabel]
            let header: Bool
            /// Who smiles, of a picture with other takes.
            let smile: Bool
            /// It was read before, and has been cropped since.
            var again = false
        }

        let assetID: String
        let asked: Questions
        /// nil when nobody could read it, which is not the same as no words.
        let words: (lines: [RecognizedTextLine], longestSide: Double)?
        /// The whole of a clip, where only a moment of it was looked at before.
        let whole: VisionAnalysis?
        let framing: PhotoFraming?
        let expression: FaceExpression?
        let hasCameraMake: Bool?
        let origin: SourceHint?
        let clock: Int?
        /// iCloud was asked for its file, whatever came.
        var fileWasFetched = false
        /// It was called off before its file had said anything.
        var fileWasLeft = false
        /// Nobody was allowed to read it now, which says nothing about it.
        let wasRefused: Bool
        /// No reader has looked at it, which says nothing about it either.
        var wasUnheard = false
        /// What words could be read off is only in iCloud.
        var isAway = false
        /// What came of asking iCloud for it. Nil when it was not asked.
        var fetch: Fetch?

        enum Fetch { case came, failed }
    }

    nonisolated private static func read(
        _ record: AssetRecord,
        _ asked: ReadPhotograph.Questions,
        mayFetch: Bool,
        onItsWay: OnItsWay?,
        pictures: PicturesToRead,
        vision: VisionAdapter
    ) async -> ReadPhotograph {
        let id = record.stableID
        let start = ContinuousClock.now
        let isClip = record.mediaType == .video
        // Beside the reading, because the file may have to come out of iCloud.
        async let said: FileAnswer = asked.header && !isClip
            ? whatTheFileSays(of: id, onItsWay?.file, pictures)
            : ((nil, nil, nil) as FileOrigin, false)
        // The original when it is on the phone. Else it is fetched to be read, and is
        // only measured on the copy that was looked at. A clip is measured on the
        // poster that stands for it.
        var readable: ReadablePicture?
        var fetch: ReadPhotograph.Fetch?
        if !isClip, asked.words || asked.framing {
            let picture = onItsWay?.picture
            let asks = picture != nil || mayFetch && asked.words
            readable = if let picture {
                await hear(picture)
            } else {
                await pictures.photograph(id, asks)
            }
            if asks, readable == nil { fetch = .failed }
            if readable?.wasFetched == true { fetch = .came }
        }
        var isAway = !isClip && asked.words && readable == nil
        let needsCopy = readable == nil && !isAway
            && (asked.framing && asked.still?.shouldAskWhatIsInFront(asked.labels) != false
                || !isClip && (asked.words || asked.smile))
        let copy = needsCopy
            ? await pictures.copy(id, isClip ? PicturesToRead.longestSide : 512) : nil
        let image = readable?.image ?? copy
        let isHere = image != nil || asked.still != nil
        async let framing = asked.framing
            ? measure(image, known: asked.still, labels: asked.labels) : nil
        async let expression = asked.smile ? lookWhoSmiles(in: image) : nil
        var words: (lines: [RecognizedTextLine], longestSide: Double)?
        var whole: VisionAnalysis?
        // A page can show a part of a wide clip, and whoever is in it at another moment
        // than the poster's is not cut out of that. Where one of its moments could not be
        // looked at, the clip has not been measured.
        let isWide = asked.framing && record.isWideClip
        var people: [ReplayCore.NormalizedRect]?
        var wasLookedThrough = true
        var wasRefused = false
        var wasUnheard = false
        if !asked.words {
            // Only measured.
            if isWide, let film = await pictures.film(id, false) {
                people = await FramingReader.people(in: film)
                wasLookedThrough = people != nil
            }
        } else if isClip {
            let (film, iCloudWasAsked) = await hereOrOutOfICloud(
                mayFetch: mayFetch && !isTooLongToFetch(record), isThere: { $0 != nil }
            ) { await pictures.film(id, $0) }
            if iCloudWasAsked { fetch = film == nil ? .failed : .came }
            isAway = film == nil
            if let film {
                if isWide {
                    people = await FramingReader.people(in: film)
                    wasLookedThrough = people != nil
                }
                do {
                    (whole, words) = try await vision.read(
                        film, assetID: id, looksAgain: asked.rest
                    )
                } catch is WordReader.NobodyLooked {
                    wasUnheard = true
                } catch { wasRefused = !Task.isCancelled }
                // It comes while it is read, and can break off.
                if fetch == .came, words == nil, !wasRefused, !wasUnheard {
                    fetch = .failed
                    isAway = true
                }
            }
        } else if let image {
            do {
                words = try await vision.readWords(in: image).map {
                    ($0, Double(max(image.width, image.height)))
                }
            } catch { wasUnheard = true }
        }
        // A film's is read off the film, which had to come first.
        let (probe, fileWasFetched) = asked.header && isClip
            ? await whatTheFileSays(of: id, nil, pictures) : await said
        let fileWasLeft = asked.header && probe.hasMake == nil && Task.isCancelled
        var measured = await framing
        measured?.peopleInFilm = people ?? asked.still?.peopleInFilm
        // Behind the lock screen iOS refuses to look, and the clip is asked again. With the app
        // in front it is the film's own fault, and it is judged by its still, like one whose
        // film lies in iCloud.
        if !wasLookedThrough || measured?.shouldAskWhatIsInFront(asked.labels) == true,
           await vision.isRefusedInBackground(whenReading: false) {
            measured = nil
        }
        let smile = await expression
        await StageProfiler.shared.record(
            "app.text-read", duration: start.duration(to: .now), itemCount: 1
        )
        // A picture that could not be measured behind the lock screen is asked about
        // again as well: without it the page would stay a small one until the next start.
        // What was called off here, because enough is read, was refused by nobody.
        let isUnread = asked.words && words == nil
        if isUnread || asked.framing && measured == nil && isHere, !wasRefused, !Task.isCancelled {
            wasRefused = await vision.isRefusedInBackground(whenReading: isUnread)
        }
        return ReadPhotograph(
            assetID: id, asked: asked, words: words, whole: whole, framing: measured,
            expression: smile, hasCameraMake: probe.hasMake, origin: probe.origin,
            clock: probe.clock, fileWasFetched: fileWasFetched, fileWasLeft: fileWasLeft,
            wasRefused: wasRefused, wasUnheard: wasUnheard, isAway: isAway, fetch: fetch
        )
    }

    /// What was sent for before.
    nonisolated static func hear<Value: Sendable>(
        _ sent: Task<Value, Never>
    ) async -> Value {
        await withTaskCancellationHandler {
            await sent.value
        } onCancel: {
            sent.cancel()
        }
    }

    /// Who made it, off the file that was sent for or else off the one on the phone.
    nonisolated private static func whatTheFileSays(
        of id: String, _ sent: Task<FileAnswer, Never>?,
        _ pictures: PicturesToRead, mayFetch: Bool = false
    ) async -> FileAnswer {
        if let sent { return await hear(sent) }
        return await hereOrOutOfICloud(mayFetch: mayFetch, isThere: { $0.hasMake != nil }) {
            await pictures.file(id, $0)
        }
    }

    nonisolated private static func lookWhoSmiles(in image: CGImage?) async -> FaceExpression? {
        guard let image else { return nil }
        return await withCheckedContinuation { answer in
            DispatchQueue.global(qos: .utility).async {
                answer.resume(returning: autoreleasepool { ExpressionReader.read(image) })
            }
        }
    }

    /// Vision works on the thread that asks, so it is asked on one of its own.
    ///
    /// - Parameter known: what was measured before and is not measured again.
    nonisolated static func measure(
        _ image: CGImage?, known: PhotoFraming? = nil, labels: [SceneLabel] = []
    ) async -> PhotoFraming? {
        guard let image, known?.shouldAskWhatIsInFront(labels) != false else { return known }
        if let pretended = FramingReader.pretended { return pretended.still }
        let start = ContinuousClock.now
        // Behind a reader it runs as such, like the task it is part of.
        let isWaitedFor = Task.currentPriority >= .userInitiated
        let framing = await withCheckedContinuation { answer in
            DispatchQueue.global(qos: isWaitedFor ? .userInitiated : .utility).async {
                answer.resume(returning: autoreleasepool {
                    (known ?? FramingReader.read(image)).map {
                        FramingReader.asked($0, whatIsInFrontIn: image, labels: labels)
                    }
                })
            }
        }
        await StageProfiler.shared.record(
            "app.framing", duration: start.duration(to: .now), itemCount: 1
        )
        return framing
    }
}

private extension AssetRecord {
    /// A page can show a part of it, and who is in it moves.
    var isWideClip: Bool { mediaType == .video && pixelWidth > pixelHeight }
}
