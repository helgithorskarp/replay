import Foundation
import ReplayCore

/// What was met half told is told whole at the next visit (`ToldWhole`). In the first one it is
/// only written down. Until the new posts are ready the feed is not touched, and they are owed.
extension AppModel {
    func noteWhatWasMetInPart() {
        let reveal = persisted.feedState.streamingReveal
        persisted.checkpoint.metInPart = reveal.map { MetInPart(postIDs: $0.reachedPostIDs) }
    }

    /// Those that can be told whole now.
    var owedWhole: ToldWhole? {
        guard let met = persisted.checkpoint.metInPart, met.visitBeganAt != nil else { return nil }
        let whole = ToldWhole(
            met: met.postIDs, in: persisted.feedState.queue, assets: assetsByStableID,
            away: outOfReachAssetIDs, deviceTimeZone: .current, stays: postsThatStay
        )
        return whole.posts.isEmpty ? nil : whole
    }

    /// Those with a heart, the one they are at, and what they have come to in this visit.
    private var postsThatStay: Set<String> {
        let state = persisted.feedState
        let since = persisted.checkpoint.metInPart?.visitBeganAt
        let reached = VisitOrder.readDates(queue: state.queue, tellingHistory: state.tellingHistory, since: since)
        return state.likedPostIDs.union(reached.keys).union([readerPlace(in: state.queue)].compactMap(\.self))
            .union(state.queue.filter(state.readerChoices.hasAHeart).map(\.id))
    }

    func tellWholeWhatWasMetInPart(passGen: Int) async {
        guard let whole = owedWhole else { return }
        func hidden() -> Set<String> {
            persisted.feedState.hiddenAssetIDs.union(persisted.feedState.readerChoices.hidden.flatMap(\.assetIDs))
        }
        func place(_ result: [PostSpec], _ current: [PostSpec]) -> [PostSpec] {
            let (new, gone) = whole.told(by: result, in: current, hidden: hidden(), stays: postsThatStay)
            let state = persisted.feedState, rest = current.filter { !gone.contains($0.id) }
            let told = state.tellingHistory
            let readAt = VisitOrder.readDates(queue: rest + new, tellingHistory: told, since: state.readThroughAt)
            return VisitOrder.slippingIn(
                rest + new, into: rest, startingIDs: Set(rest.map(\.id)), visibleID: readerPlace(in: rest),
                newAssetIDs: Set(new.flatMap(\.orderedAssetIDs)), shown: VisitOrder.shown(in: told),
                others: new.count, isUnread: { readAt[$0.id] == nil }
            )
        }
        let couldFetch = mayFetchToRead, shortened = persisted.checkpoint.shortened, putAway = hidden()
        guard let output = await rebuiltFeed(
            readingThrough: .max, tellingWhole: whole, settled: Set(persisted.feedState.queue.map(\.id)),
            passGen: passGen, placing: { place($0, self.persisted.feedState.queue) }
        ) else { return }
        // Without the network it is made of what was read by then.
        guard mayFetchToRead || !couldFetch else { return persisted.checkpoint.shortened = shortened }
        apply(output, placing: place)
        // Once for each. What they came to meanwhile has its turn at the next visit, and so has a
        // day when something was put away or brought back.
        let done = putAway == hidden() ? whole.posts.subtracting(postsThatStay) : []
        persisted.checkpoint.metInPart?.postIDs.subtract(done)
        await savePersisted()
    }
}
