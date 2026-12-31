import Foundation
import ReplayCore

/// What was met half told is told whole at the next visit (`ToldWhole`). In the first one it is
/// only written down. Until the new posts are ready the feed is not touched, and they are owed.
extension AppModel {
    func noteWhatWasMetInPart() {
        let state = persisted.feedState, gathered = state.queue.filter(\.isGathered).map(\.id)
        persisted.checkpoint.metInPart = state.streamingReveal.map {
            MetInPart(postIDs: $0.reachedPostIDs.subtracting(gathered))
        }
    }

    /// Those that can be told whole now.
    var owedWhole: ToldWhole? {
        toldWhole(in: persisted.feedState.queue).flatMap { $0.posts.isEmpty ? nil : $0 }
    }

    private func toldWhole(in queue: [PostSpec]) -> ToldWhole? {
        guard let met = persisted.checkpoint.metInPart, met.visitBeganAt != nil,
              !met.postIDs.isEmpty else { return nil }
        let state = persisted.feedState
        // Nobody will ever fetch a film of an hour, so no day waits for it.
        let away = outOfReachAssetIDs.filter { assetsByStableID[$0].map(Self.isTooLongToFetch) != true }
        return ToldWhole(
            met: met.postIDs, in: queue, assets: assetsByStableID,
            away: away.union(pagesTheyAreAt(in: queue).flatMap(\.orderedAssetIDs)), deviceTimeZone: .current,
            stays: state.likedPostIDs.union(queue.filter(state.readerChoices.hasAHeart).map(\.id))
        )
    }

    /// The page on screen, the one after it, and what they have come to in this visit.
    private func pagesTheyAreAt(in queue: [PostSpec]) -> [PostSpec] {
        let reached = VisitOrder.readDates(
            queue: queue, tellingHistory: persisted.feedState.tellingHistory,
            since: persisted.checkpoint.metInPart?.visitBeganAt
        )
        let place = readerPlace(in: queue).flatMap { id in queue.firstIndex { $0.id == id } } ?? -1
        return queue.enumerated().filter { $0 == place || $0 == place + 1 || reached[$1.id] != nil }.map(\.element)
    }

    /// - Parameter startingIDs: the feed before this pass. What came in since stands before these.
    func tellWholeWhatWasMetInPart(startingIDs: Set<String>, passGen: Int) async {
        guard !libraryHasNews, let whole = owedWhole else { return }
        func hidden() -> Set<String> {
            persisted.feedState.hiddenAssetIDs.union(persisted.feedState.readerChoices.hidden.flatMap(\.assetIDs))
        }
        /// They belong into one post with a day that waits.
        var waits: Set<String> = []
        func place(_ result: [PostSpec], _ current: [PostSpec]) -> [PostSpec] {
            guard let now = toldWhole(in: current) else { return current }
            var leftOut = hidden()
            func tell() -> (new: [PostSpec], gone: Set<String>, waits: Set<String>) {
                whole.told(
                    by: result.compactMap {
                        leftOut.isDisjoint(with: $0.orderedAssetIDs) ? $0 : without($0, leftOut.contains)
                    },
                    in: current, now: now, assets: assetsByStableID, hidden: leftOut
                )
            }
            var (new, gone, others) = tell()
            // A piece that stays keeps its picture, and no other take of it comes.
            while case let again = whole.repeats(
                in: new, of: result, gone: gone, beside: current, assets: assetsByStableID,
                signals: persisted.signals, plates: plates, configuration: Self.pipelineConfiguration
            ), !again.isEmpty {
                leftOut.formUnion(again)
                (new, gone, others) = tell()
            }
            waits.formUnion(others)
            let state = persisted.feedState, rest = current.filter { !gone.contains($0.id) }
            let told = state.tellingHistory
            let readAt = VisitOrder.readDates(queue: rest + new, tellingHistory: told, since: state.readThroughAt)
            let place = readerPlace(in: rest), at = rest.firstIndex { $0.id == place } ?? -1
            let next = rest.indices.first { $0 > at && readAt[rest[$0].id] == nil } ?? at + 1
            let news = rest.dropFirst(next + 1).prefix { !startingIDs.contains($0.id) }
            return VisitOrder.slippingIn(
                rest + new, into: rest, startingIDs: Set(rest.map(\.id)), visibleID: news.last?.id ?? place,
                newAssetIDs: Set(new.flatMap(\.orderedAssetIDs)), shown: VisitOrder.shown(in: told),
                others: new.count, isUnread: { readAt[$0.id] == nil }
            )
        }
        let couldFetch = mayFetchToRead, shortened = persisted.checkpoint.shortened, putAway = hidden()
        guard let output = await rebuiltFeed(
            readingThrough: .max, tellingWhole: whole, settled: Set(persisted.feedState.queue.map(\.id)),
            passGen: passGen, placing: { place($0, self.persisted.feedState.queue) },
            // Somebody has just taken a photograph, and these can take a while.
            isOutdated: { self.libraryHasNews }
        ) else { return }
        // Without the network it is made of what was read by then.
        guard mayFetchToRead || !couldFetch else { return persisted.checkpoint.shortened = shortened }
        let old = persisted.feedState.queue, now = toldWhole(in: old)
        apply(output, placing: place)
        takeSongsAlong(from: old)
        // Once for each. A day that waits, for iCloud or for them to turn the page, is owed still,
        // and so is every one when something was put away or brought back.
        if putAway == hidden() {
            let done = whole.posts.intersection(now?.posts ?? []).subtracting(waits)
            persisted.checkpoint.metInPart?.postIDs.subtract(done)
            // One that waits for the day of another is not asked for again before the next visit.
            if !waits.isEmpty, owedWhole != nil { persisted.checkpoint.metInPart?.visitBeganAt = nil }
        }
        await savePersisted()
    }
}
