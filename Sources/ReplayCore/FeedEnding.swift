import Foundation

/// The feed ends while it is still good.
///
/// The strongest posts come first, so the last thing somebody saw of their own life
/// was the weakest stretch of it, and no order helps against that. A post of the last
/// third goes when it falls clearly behind what the posts of this library usually have
/// to offer and shows nobody up close. Somebody near the lens is somebody they know, and
/// a plain picture of them is still a picture of them.
///
/// It asks for what a post has to offer by itself and not for what it adds at its
/// place. Its neighbours change with every new photograph; this does not, and a post
/// that went stays away.
extension FeedRanker {
    /// What the end of a feed has to know about one post.
    struct LastingPost {
        /// `StorefrontCard.appeal`.
        var appeal: Double
        /// How many people its pictures show up close, on the average.
        var company: Double
        /// A favourite, a photograph of the last weeks, half of a story told in two, or
        /// a pet.
        var stays = false
    }

    /// Below the lower quarter of the feed by this much of the distance between the
    /// quarters is clearly behind. The feed itself says how far apart its posts are.
    /// On test libraries four of five posts this far down were weak. Of the next ones,
    /// down from half the distance, every third was good, and that is too many.
    private static let clearlyBehind = 0.75
    /// Never more than one in ten of the posts the first opening does not promise: where
    /// many are behind, that is the library, and a small one keeps what it has.
    private static let mostlyKept = 10
    /// New photographs have a place in the feed however plain they are.
    static let stillNew: TimeInterval = 28 * 86_400

    /// The posts the feed is better without. `earlier` is what the posts in front of
    /// these, which nobody may take away, have to offer.
    ///
    /// A finished feed is all in front. It is the measure then, and what it ended
    /// before is offered again with other plain posts and does not come back.
    static func behindTheRest(
        _ posts: [LastingPost], after earlier: [Double] = [], isFinished: Bool = false
    ) -> Set<Int> {
        let all = (isFinished ? earlier : earlier + posts.map(\.appeal)).sorted()
        let more = all.count - DeviceFeedDefaults.openingPosts
        guard more > 0 else { return [] }
        let spared = isFinished ? posts.count : more / mostlyKept
        let lower = all[(all.count - 1) / 4], upper = all[(all.count - 1) * 3 / 4]
        let bar = lower - clearlyBehind * (upper - lower)
        return Set(posts.indices.filter {
            !posts[$0].stays && posts[$0].appeal < bar && posts[$0].company < EditorDesk.speck
        }.sorted {
            posts[$0].appeal == posts[$1].appeal
                ? $0 > $1 : posts[$0].appeal < posts[$1].appeal
        }.prefix(spared))
    }
}
