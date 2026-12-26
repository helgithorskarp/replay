import Foundation
import ReplayCore

/// The feed as somebody who has not paid sees it. With `UnlockSwitch` off
/// there is no store, every post is readable and nothing here has an effect.
extension AppModel {
    static let freePostIDsDefaultsKey = "replay.unlock.freePosts"

    private var freePostIDs: [String] {
        UnlockPolicy.freePosts(
            remembered: UserDefaults.standard
                .stringArray(forKey: Self.freePostIDsDefaultsKey) ?? [],
            feed: posts.map(\.id),
            hidden: persisted.preferences.hiddenPostIDs,
            feedIsWhole: feedIsWhole
        )
    }

    private var unlockGate: UnlockPolicy.Gate {
        guard let purchases else { return .open }
        return UnlockPolicy.gate(
            isForSale: true,
            isOwned: purchases.isOwned,
            feed: posts.map(\.id),
            free: freePostIDs
        )
    }

    /// The posts the pager holds.
    var readablePosts: [PostSpec] {
        guard case let .closed(readable, _) = unlockGate else { return posts }
        let allowed = Set(readable)
        return posts.filter { allowed.contains($0.id) }
    }

    /// How many posts wait behind the page, or nil when there is no page.
    var waitingPostCount: Int? {
        guard case let .closed(_, waiting) = unlockGate else { return nil }
        return waiting
    }

    /// While the feed is still being read nobody knows whether the few posts that
    /// wait would not be free in the end, so more of them are on the way until then.
    var isWorthAsking: Bool { (waitingPostCount ?? 0) >= UnlockPolicy.fewestWorthAsking }

    /// The posts behind the page, in the order they will be read.
    var waitingPosts: [PostSpec] {
        guard case let .closed(readable, _) = unlockGate else { return [] }
        let allowed = Set(readable)
        return posts.filter { !allowed.contains($0.id) }
    }

    /// Fixes which posts stay readable, once they have been on offer.
    func rememberFreePosts() {
        guard purchases != nil else { return }
        UserDefaults.standard.set(
            freePostIDs, forKey: Self.freePostIDsDefaultsKey
        )
    }
}
