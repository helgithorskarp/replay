import Foundation
import ReplayCore

/// A post of a finished feed as it was before it lost a picture that nobody has read yet.
struct ShortenedPost: Codable, Hashable, Sendable {
    var whole: PostSpec
    /// The post that stood before it. Nil is the top of the feed.
    var after: String?
}

/// When a post of a finished feed loses a picture that nobody has read yet, the whole post is
/// written down with the feed, and it gets everything back that has been read by then, as long
/// as nobody has seen it.
///
/// Why nobody has read it makes no difference: it was in iCloud, no reader answered, or the app
/// was not in front.
extension AppModel {
    /// Writes down the posts that have lost such a picture between `before` and `now`, and
    /// those that have left with one.
    ///
    /// - Parameter mayBe: false for a post that has left for another reason.
    func writeDownWhatWasCut(
        from before: [PostSpec], to now: [PostSpec], mayBe: (PostSpec) -> Bool = { _ in true }
    ) {
        guard persisted.checkpoint.lastCompletedAt != nil, before != now else { return }
        let known = Set(before.map(\.id)), standing = Set(now.flatMap(\.orderedAssetIDs))
        var short = persisted.checkpoint.shortened ?? []
        for (place, post) in before.enumerated()
        where post.orderedAssetIDs.contains(where: { waitsToBeRead($0) && !standing.contains($0) })
            && !short.contains(where: { $0.whole.id == post.id }) && mayBe(post) {
            var after = place > 0 ? before[place - 1].id : nil
            // Those that left from there earlier stood before this one too.
            for one in short where one.after == after && !known.contains(one.whole.id) {
                after = one.whole.id
            }
            short.append(ShortenedPost(whole: post, after: after))
        }
        // What has left one of them for any other reason stays out of it.
        for at in short.indices {
            guard let was = before.first(where: { $0.id == short[at].whole.id }),
                  let post = now.first(where: { $0.id == was.id }) else { continue }
            let refused = Set(was.orderedAssetIDs).subtracting(post.orderedAssetIDs)
                .filter { !waitsToBeRead($0) }
            if !refused.isEmpty, let whole = without(short[at].whole, refused.contains) {
                short[at].whole = whole
            }
        }
        persisted.checkpoint.shortened = short.isEmpty ? nil : short
    }

    /// Reads what those posts have lost and gives it back to them. What iCloud did not bring
    /// in this pass waits for the next one (`takeBackWhatWaited`).
    func putBackWhatWasCut(passGen: Int) async {
        // Posts of another feed.
        if PipelineRules.retiresQueue(persisted.feedState) { persisted.checkpoint.shortened = nil }
        var line = (persisted.checkpoint.shortened ?? []).map(\.whole.id)[...]
        while !line.isEmpty {
            let some = line.prefix(8)
            line = line.dropFirst(8)
            letGoOfWhatSomebodyHasSeen()
            let lost = (persisted.checkpoint.shortened ?? []).filter { some.contains($0.whole.id) }
                .flatMap(\.whole.orderedAssetIDs)
            _ = await read(
                unread(among: lost.filter {
                    let reason = persisted.ioFailureReasons[$0]
                    return (reason == nil || reason == Self.failedReadingReason)
                        && (mayFetchToRead || !isCopy($0) || !needsWords($0))
                        && !persisted.feedState.hiddenAssetIDs.contains($0)
                }),
                width: { scoringWidth }, passGen: passGen
            )
            guard !Task.isCancelled, passGen == passGeneration else { return }
            letGoOfWhatSomebodyHasSeen()
            await askAboutWhatComesBack(to: Set(some), passGen: passGen)
            guard !Task.isCancelled, passGen == passGeneration else { return }
            letGoOfWhatSomebodyHasSeen()
            let before = persisted.feedState.queue
            for id in some { giveBack(to: id) }
            if persisted.feedState.queue != before { publishPersistedState() }
        }
    }

    /// Nobody had read them when the post was made, so the walls are asked before they go back, in
    /// the post as it would be. What a feed made now would leave out of it is owed to the next
    /// arrangement instead. What stands there is not touched.
    private func askAboutWhatComesBack(to ids: Set<String>, passGen: Int) async {
        let short = (persisted.checkpoint.shortened ?? []).filter { ids.contains($0.whole.id) }
        var whole = Dictionary(
            short.compactMap { without($0.whole, waitsToBeRead) }.map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        let queue = persisted.feedState.queue
        let back = Set(whole.values.flatMap(\.orderedAssetIDs))
            .subtracting(queue.lazy.flatMap(\.orderedAssetIDs))
            .subtracting(persisted.feedState.hiddenAssetIDs)
            .filter { !isGone($0) }
        guard !back.isEmpty else { return }
        let feed = queue.map { whole.removeValue(forKey: $0.id) ?? $0 } + whole.values
        let refused = await whatTheWallsRefuse { (back, feed) }.refused.intersection(back)
        guard !Task.isCancelled, passGen == passGeneration else { return }
        picturesInDoubt.settle(back, refused: refused)
        guard !refused.isEmpty else { return }
        owe(refused)
        persisted.checkpoint.shortened = persisted.checkpoint.shortened?.map { short in
            var short = short
            short.whole = without(short.whole, refused.contains) ?? short.whole
            return short
        }
    }

    /// Unread pictures that were cut from a post nobody has seen.
    var lostToTheirPosts: Set<String> {
        Set((persisted.checkpoint.shortened ?? []).lazy.flatMap(\.whole.orderedAssetIDs)
            .filter(waitsToBeRead))
    }

    private func giveBack(to id: String) {
        guard let short = persisted.checkpoint.shortened?.first(where: { $0.whole.id == id })
        else { return }
        var queue = persisted.feedState.queue
        let place = queue.firstIndex { $0.id == id }
        let hidden = persisted.feedState.hiddenAssetIDs
        let own = short.whole.orderedAssetIDs
        // "Never show these" took out the rest of it.
        if place == nil, !hidden.isDisjoint(with: own) { return letGo(of: id, isHidden: true) }
        let now = Set(place.map { queue[$0].orderedAssetIDs } ?? [])
        // Others have joined it since.
        guard now.isSubset(of: own) else { return letGo(of: id) }
        let others = Set(queue.lazy.filter { $0.id != id }.flatMap(\.orderedAssetIDs))
        func isOut(_ id: String) -> Bool {
            hidden.contains(id) || others.contains(id) || isGone(id)
        }
        if let post = without(short.whole, { isOut($0) || !isCleared($0, isNew: false) }),
           now.isStrictSubset(of: post.orderedAssetIDs) {
            if let place { queue[place] = post } else {
                guard !persisted.feedState.readerChoices
                    .mostlyRepeatsAHiddenStory(post.orderedAssetIDs)
                else { return letGo(of: id, isHidden: true) }
                queue.insert(post, at: self.place(after: short.after, in: queue))
            }
            persisted.feedState.queue = queue
            applyCropHintsAndHardFilters()
            setQueue(persisted.feedState.queue)
            guard persisted.feedState.queue.contains(where: { $0.id == id })
            else { return letGo(of: id, isHidden: true) }
        }
        if !own.contains(where: { waitsToBeRead($0) && !isOut($0) }) { letGo(of: id) }
    }

    /// Where a post that had left comes back: behind `earlier`, or before everything that
    /// nobody has seen when the reader is past that.
    private func place(after earlier: String?, in queue: [PostSpec]) -> Int {
        let seen = seenIDs(of: queue)
        let reader = readerPlace(in: queue).flatMap { id in queue.firstIndex { $0.id == id } }
        let next = min((reader ?? -1) + 1, queue.count)
        let front = queue[next...].firstIndex { !seen.contains($0.id) } ?? next
        // One that is still away itself stood behind another.
        var earlier = earlier
        for away in (persisted.checkpoint.shortened ?? []).reversed()
        where away.whole.id == earlier && !queue.contains(where: { $0.id == earlier }) {
            earlier = away.after
        }
        guard let earlier else { return front }
        guard !seen.contains(earlier), let at = queue.firstIndex(where: { $0.id == earlier })
        else { return front }
        return max(front, at + 1)
    }

    private func seenIDs(of posts: [PostSpec]) -> Set<String> {
        Set(VisitOrder.readDates(
            queue: posts, tellingHistory: persisted.feedState.tellingHistory,
            since: persisted.feedState.readThroughAt
        ).keys)
    }

    /// A post somebody has seen or is on stays as they saw it. Where the feed will open says
    /// nothing about that: in a new one nobody has been there yet.
    private func letGoOfWhatSomebodyHasSeen() {
        let queue = persisted.feedState.queue
        let short = (persisted.checkpoint.shortened ?? []).map(\.whole)
        let ids = Set(short.map(\.id))
        let standing = queue.filter { ids.contains($0.id) }
        let there = Set(standing.map(\.id))
        let seen = seenIDs(of: standing + short.filter { !there.contains($0.id) })
            .union(there.intersection([onScreenPostID].compactMap(\.self)))
        for post in short where seen.contains(post.id) { letGo(of: post.id) }
    }

    /// What it has not got back is owed to the feed like a new picture, unless it was hidden.
    private func letGo(of id: String, isHidden: Bool = false) {
        guard var short = persisted.checkpoint.shortened,
              let at = short.firstIndex(where: { $0.whole.id == id }) else { return }
        let gone = short.remove(at: at)
        for other in short.indices where short[other].after == id
            && !persisted.feedState.queue.contains(where: { $0.id == id }) {
            short[other].after = gone.after
        }
        persisted.checkpoint.shortened = short.isEmpty ? nil : short
        guard !isHidden else { return }
        let standing = Set(persisted.feedState.queue.flatMap(\.orderedAssetIDs))
        owe(Set(gone.whole.orderedAssetIDs.filter {
            persisted.signals[$0] != nil && !standing.contains($0)
                && !persisted.feedState.hiddenAssetIDs.contains($0)
        }))
    }
}
