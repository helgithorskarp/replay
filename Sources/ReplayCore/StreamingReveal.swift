import Foundation

/// What the reader holds while the scan goes on.
///
/// A first open does not wait for the whole roll. It waits for a first
/// chapter: the best occasions, looked at whole and put through the same final
/// passes as a finished feed (`OpeningScanPlan`). Then the feed opens, and the
/// rest of the roll arrives behind the reader.
///
/// Three depths, and keeping them apart is the whole job:
///
///   Assembled — everything the last rebuild made. Free to change.
///   Published — the part of it a reader may reach: posts whose photographs
///               have been read for paperwork (`ReadBeforeShow`).
///   Locked    — the posts the feed opened with, and everything the reader has
///               reached since. A rebuild keeps these first, in order, with
///               their photographs. Rearranging what nobody has looked at is
///               just ranking.
public struct StreamingRevealState: Codable, Hashable, Sendable {
    /// The locked prefix, in feed order. Rebuilds are handed these as their
    /// retained queue and are pinned back if they disagree.
    public var revealedPostIDs: [String]
    /// The rest of what the feed opened with: nobody had read these by then. A rebuild keeps
    /// them behind the locked ones as they were arranged, and they are locked once they can be
    /// seen. Until then no picture in them counts as shown, and one that must not be may go.
    public var comingPostIDs: [String]
    /// Rebuilds that failed to keep a locked post at its position. `pinned`
    /// puts it back, so this never reaches the reader, but the bar is zero.
    public var violationCount: Int
    /// Whether the feed has opened. Distinct from `revealedPostIDs` being
    /// non-empty: the lock can be pruned back to nothing while the feed stays
    /// open and visible.
    public var isOpen: Bool
    /// How deep into the feed the reader has actually gone, as a count of
    /// posts.
    public var seenDepth: Int
    /// Individual locked posts a rebuild put somewhere else, summed over the
    /// scan. `violationCount` counts the rebuilds that misbehaved.
    public var movedPostCount: Int
    /// Locked posts a rebuild did not carry at all, summed over the scan. They
    /// leave quietly (their photographs were hidden, deleted or refused), and
    /// this is how a whole read prefix evaporating stays visible afterwards.
    public var prunedPostCount: Int
    public internal(set) var pace = ReaderPace()
    private enum CodingKeys: String, CodingKey {
        case revealedPostIDs, comingPostIDs, violationCount, isOpen, seenDepth, movedPostCount, prunedPostCount
    }

    public init() {
        revealedPostIDs = []
        comingPostIDs = []
        violationCount = 0
        isOpen = false
        seenDepth = 0
        movedPostCount = 0
        prunedPostCount = 0
    }

    /// Every post a rebuild leaves where it is, in feed order.
    public var keptPostIDs: [String] {
        revealedPostIDs + comingPostIDs.filter { !revealedPostIDs.contains($0) }
    }

    /// The posts the reader has been to. The one a feed opens on is on the screen before
    /// anybody turns a page.
    public var reachedPostIDs: Set<String> {
        isOpen ? Set(revealedPostIDs.prefix(max(1, seenDepth))) : []
    }

    // Hand-written so an older snapshot still decodes: a state that had locked
    // posts was, by definition, open.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        revealedPostIDs = try container.decodeIfPresent(
            [String].self, forKey: .revealedPostIDs) ?? []
        comingPostIDs = try container.decodeIfPresent(
            [String].self, forKey: .comingPostIDs) ?? []
        violationCount = try container.decodeIfPresent(
            Int.self, forKey: .violationCount) ?? 0
        isOpen = try container.decodeIfPresent(Bool.self, forKey: .isOpen)
            ?? !revealedPostIDs.isEmpty
        seenDepth = try container.decodeIfPresent(Int.self, forKey: .seenDepth) ?? 0
        movedPostCount = try container.decodeIfPresent(
            Int.self, forKey: .movedPostCount) ?? 0
        prunedPostCount = try container.decodeIfPresent(
            Int.self, forKey: .prunedPostCount) ?? 0
    }
}

/// How long somebody gives a post, from their last few page turns. It belongs to this visit: it
/// is not written down, and does not make one state another.
public struct ReaderPace: Hashable, Sendable {
    private var turned: ContinuousClock.Instant?
    /// Without a next post they wait for it, which says nothing about them.
    private var hadMore = false
    private var stays: [Double] = []
    public static func == (one: Self, other: Self) -> Bool { true }
    public func hash(into hasher: inout Hasher) {}

    mutating func turn(at now: ContinuousClock.Instant, hasMore: Bool) {
        if let turned, hadMore { stays = [turned.duration(to: now) / .seconds(1)] + stays.prefix(4) }
        (turned, hadMore) = (now, hasMore)
    }

    /// Nil before their third turn. Who rests on a post is in no hurry now, whether there is a next
    /// one or not. Who `isWaiting` for it behind the last one looks at none.
    public func seconds(at now: ContinuousClock.Instant = .now, isWaiting: Bool = false) -> Double? {
        guard stays.count > 1, let turned else { return nil }
        let usual = stays.sorted()[stays.count / 2]
        return isWaiting ? usual : max(usual, turned.duration(to: now) / .seconds(1))
    }
}

public enum StreamingRevealPolicy {
    /// Opens the feed on its first chapter, and promises the reader the posts
    /// it opens with: whatever the rest of the scan turns up, these keep their
    /// place and their photographs. Those that nobody has read yet are only kept.
    ///
    /// - Parameter opensInPieces: these tell a part of their days, and the ones that nobody has
    ///   read make room for the whole.
    public static func open(
        _ state: StreamingRevealState,
        assembledQueueIDs: [String],
        publishedDepth: Int,
        promisedPosts: Int = DeviceFeedDefaults.openingPosts,
        opensInPieces: Bool = false
    ) -> StreamingRevealState {
        var next = state
        next.isOpen = true
        lock(&next, through: min(publishedDepth, promisedPosts), of: assembledQueueIDs)
        if !opensInPieces, !RuleSwitches.isDisabled("opening.tellsItsDays") {
            next.comingPostIDs = assembledQueueIDs.prefix(promisedPosts)
                .filter { !next.revealedPostIDs.contains($0) }
        }
        return next
    }

    /// Folds one rebuild into the reveal. Pure: the caller persists the result
    /// and keeps using the previous one if a pass is thrown away.
    ///
    /// - Parameter publishedDepth: how much of this rebuild a reader may
    ///   reach, from `ReadBeforeShow.clearedDepth`.
    /// - Parameter libraryIsComplete: false while photographs are still being
    ///   looked at or are waiting in iCloud. It decides only how far AHEAD of
    ///   the reader the lock runs, never whether what they reached is locked.
    public static func advance(
        state: StreamingRevealState,
        assembledQueueIDs: [String],
        publishedDepth: Int,
        configuration: TuningConfiguration,
        libraryIsComplete: Bool = true
    ) -> StreamingRevealState {
        var next = state

        // A locked post the rebuild no longer carries at all lost its
        // photographs, which is the one legitimate way out of the lock.
        let assembledSet = Set(assembledQueueIDs)
        let lockedBeforePrune = next.revealedPostIDs.count
        next.revealedPostIDs.removeAll { !assembledSet.contains($0) }
        next.prunedPostCount += lockedBeforePrune - next.revealedPostIDs.count
        next.comingPostIDs.removeAll { !assembledSet.contains($0) }

        // A locked post still present but moved is the failure this design
        // exists to prevent. Counted per post, not once per rebuild.
        var movedHere = 0
        for (position, postID) in next.revealedPostIDs.enumerated()
        where position >= assembledQueueIDs.count
            || assembledQueueIDs[position] != postID {
            movedHere += 1
        }
        if movedHere > 0 {
            next.violationCount += 1
            next.movedPostCount += movedHere
        }
        guard next.isOpen else { return next }
        lockAheadOfReader(
            &next, assembledQueueIDs: assembledQueueIDs,
            publishedDepth: publishedDepth, configuration: configuration,
            libraryIsComplete: libraryIsComplete
        )
        return next
    }

    /// Records that the reader has reached a depth in the feed and extends the
    /// lock to cover it, without waiting for the next rebuild. Otherwise the
    /// reader could look at a post, keep swiping, and have it moved by a
    /// rebuild that knew nothing about where they were.
    public static func recordSeen(
        state: StreamingRevealState,
        depth: Int,
        assembledQueueIDs: [String],
        publishedDepth: Int,
        configuration: TuningConfiguration,
        libraryIsComplete: Bool = true,
        at now: ContinuousClock.Instant = .now
    ) -> StreamingRevealState {
        guard state.isOpen else { return state }
        var next = state
        // A reader cannot have reached past what was published to them. The
        // clamp is here because this is the function that turns "reached"
        // into "kept for good".
        next.seenDepth = max(next.seenDepth, min(publishedDepth, max(0, depth)))
        if next.seenDepth > state.seenDepth {
            next.pace.turn(at: now, hasMore: publishedDepth > next.seenDepth)
        }
        lockAheadOfReader(
            &next, assembledQueueIDs: assembledQueueIDs,
            publishedDepth: publishedDepth, configuration: configuration,
            libraryIsComplete: libraryIsComplete
        )
        return next
    }

    /// Records that the FEED put a post on screen without the reader turning a
    /// page: the activation that happens the instant the pager appears, and
    /// again whenever a rebuilt queue reconciles the visible post.
    ///
    /// Opening the app is not reading it, so while the library is incomplete
    /// this locks nothing for somebody who has not turned a page. Once they
    /// have, the post under their eyes must not be swapped, and it locks
    /// through that one post and no deeper.
    public static func recordActivated(
        state: StreamingRevealState,
        depth: Int,
        assembledQueueIDs: [String],
        publishedDepth: Int,
        configuration: TuningConfiguration,
        libraryIsComplete: Bool = true
    ) -> StreamingRevealState {
        guard libraryIsComplete || state.seenDepth > 0 else { return state }
        return recordSeen(
            state: state,
            depth: libraryIsComplete ? depth : min(depth, state.seenDepth + 1),
            assembledQueueIDs: assembledQueueIDs,
            publishedDepth: publishedDepth,
            configuration: configuration,
            libraryIsComplete: libraryIsComplete
        )
    }

    /// The reader's depth belongs to the queue they read it in. An epoch bump
    /// retires that whole queue, so the depth and the lock go with it. `isOpen`
    /// stays: the reader is in a feed, and closing it under them would be the
    /// very reorder the lock exists to prevent.
    public static func afterQueueRetirement(
        _ state: StreamingRevealState?
    ) -> StreamingRevealState? {
        guard var next = state else { return nil }
        guard !RuleSwitches.isDisabled("stream.retirementResetsTheReader")
        else { return next }
        next.prunedPostCount += next.revealedPostIDs.count
        next.revealedPostIDs = []
        next.comingPostIDs = []
        next.seenDepth = 0
        return next
    }

    /// The margin this rebuild locks ahead of the reader.
    public static func lookahead(
        configuration: TuningConfiguration,
        libraryIsComplete: Bool
    ) -> Int {
        max(
            0,
            libraryIsComplete
                ? configuration.streamingRevealLookahead
                : configuration.streamingRevealIncompleteLibraryLookahead
        )
    }

    private static func lockAheadOfReader(
        _ state: inout StreamingRevealState,
        assembledQueueIDs: [String],
        publishedDepth: Int,
        configuration: TuningConfiguration,
        libraryIsComplete: Bool
    ) {
        lock(
            &state,
            through: min(publishedDepth, state.seenDepth + lookahead(
                configuration: configuration, libraryIsComplete: libraryIsComplete
            )),
            of: assembledQueueIDs
        )
        // What the feed opened with is promised as soon as it has been read.
        let coming = Set(state.comingPostIDs)
        guard !coming.isEmpty else { return }
        let read = assembledQueueIDs.prefix(publishedDepth).dropFirst(state.revealedPostIDs.count)
            .prefix(while: coming.contains)
        lock(&state, through: state.revealedPostIDs.count + read.count, of: assembledQueueIDs)
        state.comingPostIDs.removeAll(where: state.revealedPostIDs.contains)
    }

    /// Extends the lock to `depth`. It only ever grows here; pruning is the
    /// way back. It stops at an id it already holds instead of skipping it,
    /// because a lock that is not a prefix of the feed is not a lock.
    private static func lock(
        _ state: inout StreamingRevealState, through depth: Int, of queueIDs: [String]
    ) {
        let target = min(depth, queueIDs.count)
        guard target > state.revealedPostIDs.count else { return }
        var alreadyLocked = Set(state.revealedPostIDs)
        for position in state.revealedPostIDs.count..<target {
            let id = queueIDs[position]
            guard alreadyLocked.insert(id).inserted else { return }
            state.revealedPostIDs.append(id)
        }
    }

    /// A rebuild takes seconds and the reader does not stand still for it.
    /// Posts they reached meanwhile were not locked when it began, so it may
    /// have come out without them. They go back where the reader met them, and
    /// whatever the rebuild made of the same photographs gives way. Where it had put
    /// several posts into one, only those they have met do.
    public static func keeping(
        reached: [PostSpec], in assembled: [PostSpec], state: StreamingRevealState
    ) -> [PostSpec] {
        guard !reached.isEmpty else { return assembled }
        let reachedIDs = Set(reached.map(\.id))
        let shown = Set(reached.flatMap(\.orderedAssetIDs))
        let locked = Set(state.revealedPostIDs)
        return pinned(
            assembled: assembled.flatMap { post in
                if !reachedIDs.contains(post.id),
                   locked.contains(post.id) || shown.isDisjoint(with: post.orderedAssetIDs) {
                    return [post]
                }
                return left(of: post, beside: reached)
            },
            state: state,
            fallback: Dictionary(reached.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        )
    }

    /// A rebuild does not know the posts somebody came to while it was being made. They stand in
    /// front of its own now, and one of those may tell the same day again. It goes behind the
    /// next ones that do not, until a screenful lies between the two.
    ///
    /// - Parameter fixed: so many posts from the front keep their places.
    public static func spaced(_ queue: [PostSpec], behind fixed: Int, window: Int) -> [PostSpec] {
        guard window > 0, fixed > 0, fixed < queue.count,
              !RuleSwitches.isDisabled("stream.keepsItsDistance") else { return queue }
        /// The days of each post that is about one or two of them.
        let days = queue.map { post -> Set<DateComponents> in
            guard let inputs = post.captionInputs, TimePlaceCaption.localDays(inputs) <= 2 else { return [] }
            let ends = TimePlaceCaption.localEnds(inputs)
            return [ends.start, ends.end]
        }
        var order = Array(0..<fixed), left = Array(fixed..<queue.count)
        while !left.isEmpty {
            let near = order.suffix(window)
            let next = left.prefix(2 * window).firstIndex { post in
                near.allSatisfy { days[$0].isDisjoint(with: days[post]) }
            } ?? 0
            order.append(left.remove(at: next))
        }
        return order.map { queue[$0] }
    }

    /// The post at `ready` waits for a photograph, and the next one that `isReady` goes in front
    /// of it. Not a hard day before its place (`HardDays`), and not beside its own day.
    public static func passing(
        _ queue: [PostSpec], at ready: Int, window: Int, isReady: (PostSpec) -> Bool
    ) -> [PostSpec] {
        let easy = min(HardDays.postsBefore, (queue.count + 1) / 2)
        for place in queue.indices.dropFirst(ready + 1).prefix(8)
        where (place < easy || ready >= easy) && isReady(queue[place]) {
            var order = queue
            order.insert(order.remove(at: place), at: ready)
            if spaced(order, behind: ready, window: window)[ready] == queue[place] { return order }
        }
        return queue
    }

    /// Somebody hides a post while a rebuild puts it into one with others. They have not met
    /// that one, and it must not go for what was hidden: the others stand in its place as
    /// posts of their own. Of a post that was hidden after it was joined, every part was.
    public static func withoutWhatWasHidden(
        in assembled: [PostSpec], postIDs: Set<String>, assetIDs: Set<String>,
        choices: ReaderChoices
    ) -> [PostSpec] {
        assembled.flatMap { post in
            // By its pictures too: the rebuild may have made what was hidden under another id.
            let hidden = (post.madeOf ?? []).filter { part in
                postIDs.contains(part.id) || !assetIDs.isDisjoint(with: part.orderedAssetIDs)
                    || choices.mostlyRepeatsAHiddenStory(part.orderedAssetIDs)
            }
            return hidden.isEmpty ? [post] : left(of: post, beside: hidden)
        }
    }

    /// Of a post that was made of several, those that somebody has not met. Their pictures
    /// are nowhere else.
    static func left(of post: PostSpec, beside reached: [PostSpec]) -> [PostSpec] {
        (post.madeOf ?? []).compactMap { part in
            guard !reached.contains(where: {
                $0.id == part.id || !Set($0.orderedAssetIDs).isDisjoint(with: part.orderedAssetIDs)
            }) else { return nil }
            return part.keepingOnly(post.orderedAssetIDs.contains)
        }
    }

    /// Pictures may join a promised post while nobody has been to it. A rebuild cannot know
    /// how far the reader came while it was made, so what joined a post they reached in the
    /// meantime is taken out of it again.
    public static func withoutCompany(
        forReached shown: [PostSpec], in assembled: [PostSpec], state: StreamingRevealState
    ) -> [PostSpec] {
        let reached = state.reachedPostIDs
        let asSeen = Dictionary(
            shown.lazy.filter { reached.contains($0.id) }.map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        return pinned(assembled: assembled.flatMap { post in
            guard let seen = asSeen[post.id], seen.orderedAssetIDs != post.orderedAssetIDs,
                  Set(seen.orderedAssetIDs).isSubset(of: post.orderedAssetIDs)
            else { return [post] }
            return [seen] + left(of: post, beside: Array(asSeen.values))
        }, state: state)
    }

    /// The queue with everything locked pinned to the front in its locked
    /// order. `fallback` supplies the spec for a locked id the rebuild no
    /// longer carries. Returns `assembled` untouched when the lock is already
    /// its prefix, which after the pipeline's own guarantee is every time.
    public static func pinned(
        assembled: [PostSpec],
        state: StreamingRevealState,
        fallback: [String: PostSpec] = [:]
    ) -> [PostSpec] {
        guard !state.revealedPostIDs.isEmpty else { return assembled }
        let prefix = assembled.prefix(state.revealedPostIDs.count).map(\.id)
        if prefix == state.revealedPostIDs { return assembled }
        var byID: [String: PostSpec] = [:]
        for post in assembled { byID[post.id] = post }
        var pinned: [PostSpec] = []
        pinned.reserveCapacity(state.revealedPostIDs.count)
        for id in state.revealedPostIDs {
            if let live = byID[id] {
                pinned.append(live)
            } else if let kept = fallback[id] {
                pinned.append(kept)
            }
        }
        let pinnedIDs = Set(pinned.map(\.id))
        return pinned + assembled.filter { !pinnedIDs.contains($0.id) }
    }
}

/// When a scan stops to rebuild the feed behind the reader.
///
/// Every rebuild runs every stage over the whole library and rewrites the
/// index on disk, and nobody is waiting for it: the reader has a feed. So they
/// are spaced geometrically, about ten of them on fifteen thousand photographs,
/// and a reader who is running out gets one straight away.
public enum PassRerunSchedule {
    /// The first appointment, in photographs looked at by this pass.
    public static let first = 288

    /// With fewer posts than this ahead of the reader there is a rebuild as soon
    /// as it has something to add. It has to be arranged and read before they get
    /// there.
    public static let postsInHand = 16

    /// Fewer new photographs than this rarely make another post.
    public static let worthAnother = 60

    /// - Parameter readerPressure: the reader has outrun the feed since the
    ///   last rebuild, which overrides every backoff.
    public static func shouldRerun(
        completed: Int, nextRerunAt: Int, readerPressure: Bool
    ) -> Bool {
        readerPressure || completed >= nextRerunAt
    }

    /// The next appointment after a rebuild that kept one.
    public static func advanced(nextRerunAt: Int, completed: Int) -> Int {
        completed >= nextRerunAt ? completed + completed / 2 : nextRerunAt
    }
}
