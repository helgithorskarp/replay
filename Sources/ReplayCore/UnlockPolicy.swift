import Foundation

/// When the one payment is asked for, and what stays readable without it.
///
/// Pure, so every promise on that page has a test: a post that could be read is
/// never taken back, nobody is asked to pay for a handful of posts, and being
/// offline never takes away something that was bought.
public enum UnlockPolicy {
    public static let freePostCount = 10
    /// The fewest posts worth asking for. A finished feed with fewer than this
    /// behind the first ten is simply open.
    public static let fewestWorthAsking = 10

    public enum Gate: Equatable, Sendable {
        /// Every post can be read.
        case open
        /// These posts can be read, in feed order, and then the page comes.
        case closed(readable: [String], waiting: Int)
    }

    /// The posts that stay readable forever.
    ///
    /// They are remembered by id and not by position: the feed changes its
    /// order between visits, and "the first ten of today" would lock a post
    /// somebody has already read. A remembered post that a new feed no longer
    /// has gives its place to another, and is still remembered, so that it can
    /// be read if a later feed brings it back. One the reader hid keeps its
    /// place, or hiding would be a way to page through the rest.
    ///
    /// A whole feed with only a few more than those is free, and what was read
    /// in it stays free when the feed grows.
    public static func freePosts(
        remembered: [String], feed: [String], hidden: Set<String>, feedIsWhole: Bool
    ) -> [String] {
        guard !feed.isEmpty else { return remembered }
        let present = Set(feed)
        var free = remembered
        var taken = Set(remembered)
        var held = taken.count { present.contains($0) || hidden.contains($0) }
        for id in feed where held < freePostCount && taken.insert(id).inserted {
            free.append(id)
            held += 1
        }
        let rest = feed.filter { !taken.contains($0) }
        return feedIsWhole && rest.count < fewestWorthAsking ? free + rest : free
    }

    public static func gate(
        isForSale: Bool, isOwned: Bool, feed: [String], free: [String]
    ) -> Gate {
        guard isForSale, !isOwned, feed.count > freePostCount else { return .open }
        let allowed = Set(free)
        let readable = feed.filter(allowed.contains)
        let waiting = feed.count - readable.count
        return waiting > 0 ? .closed(readable: readable, waiting: waiting) : .open
    }

    /// What the App Store's records on this phone say about the purchase.
    public enum Evidence: Equatable, Sendable {
        case bought
        /// Refunded, or no longer shared by the family.
        case takenBack
        /// Nothing on record: offline on a new phone, another Apple Account,
        /// or a record that could not be verified.
        case none
    }

    /// Only a refund takes the purchase away. Finding nothing is not an answer.
    public static func isOwned(remembered: Bool, evidence: Evidence) -> Bool {
        switch evidence {
        case .bought: true
        case .takenBack: false
        case .none: remembered
        }
    }
}
