import Foundation

/// The first swipes must not all be the same post.
///
/// The recurring-subject lens gathers a year of one subject into one telling.
/// This does not weaken it; it moves where it lands. On a partly downloaded
/// library a specific occasion loses its post when its frames are missing,
/// while the most photographed subject can spare them, so the opening can be
/// one long run.
///
/// The rule: within the first `openerGuardPages` pages no single post may take
/// more than `openerGuardMaximumPagesPerPost`. A post that would is neither
/// dropped nor shrunk; it moves to just after the posts that fill the window,
/// keeping its order among the deferred ones.
///
/// The opening is a beam search over month, lens, era and archetype diversity
/// (`M2Ranking`), so a proposal must still pass `openingMinimumMonths`,
/// `openingMinimumLenses` and `openingMaximumHeroPosts`, and must raise the
/// distinct-post count, or the rule steps back (one fewer long run moved each
/// time) until the ranked order stands. On a fully scored library it usually
/// does nothing: it is a floor under the worst case, not a re-ranking.
public enum OpenerGuard {
    /// Pages the reader spends on one post.
    ///
    /// Frames, not laid-out pages: it is the number the streaming simulator's
    /// run-length metric uses, and packing can only ever merge frames onto
    /// fewer pages, so a cap on frames is a cap on pages too.
    static func pageDepth(_ post: PostSpec) -> Int {
        max(1, post.orderedAssetIDs.count)
    }

    /// Reorders `posts` so the opening window holds several distinct posts.
    ///
    /// `pagesAlreadyShown` is the depth of the retained/locked prefix these
    /// posts are appended to. A reader already past the window is past the
    /// guard: it returns `posts` untouched.
    public static func apply(
        _ posts: [PostSpec],
        pagesAlreadyShown: Int,
        assetsByID: [String: AssetRecord],
        timeZone: TimeZone,
        configuration: TuningConfiguration
    ) -> [PostSpec] {
        let window = max(0, configuration.openerGuardPages)
        let cap = max(1, configuration.openerGuardMaximumPagesPerPost)
        let scanLimit = max(0, configuration.openerGuardMaximumPostsScanned)
        guard window > 0, scanLimit > 0, pagesAlreadyShown < window,
              !RuleSwitches.isDisabled("rank.openerGuard"),
              posts.count > 1
        else { return posts }

        // How many long runs the rule is allowed to push back. Walked from
        // "all of them" down to one, because the backstop below can refuse an
        // opening and a rule that answers a refusal with "then nothing" gives
        // up most of what it could have had. Moving every long run tends to
        // pull four or five one-frame posts to the front at once, which is
        // where the month, lens and hero bars break; moving two of them
        // usually does not. Take the most the contract allows.
        let ceiling = min(posts.count, scanLimit)
        let baseline = distinctPosts(
            in: posts, pagesAlreadyShown: pagesAlreadyShown, window: window
        )
        for budget in stride(from: ceiling, through: 1, by: -1) {
            guard let reordered = reorder(
                posts, pagesAlreadyShown: pagesAlreadyShown,
                window: window, cap: cap, scanLimit: scanLimit,
                deferralBudget: budget
            ) else { continue }
            // It must buy something: a reorder is only paid for by more distinct posts in
            // front of the reader, or a feed of long runs would swap one long opener for
            // another.
            guard distinctPosts(
                in: reordered, pagesAlreadyShown: pagesAlreadyShown,
                window: window
            ) > baseline else { continue }
            guard passesDiversity(
                reordered, against: posts,
                assetsByID: assetsByID, timeZone: timeZone,
                configuration: configuration
            ) else { continue }
            guard keepsClusterSpacing(reordered, against: posts) else { continue }
            return reordered
        }
        return posts
    }

    /// The storefront is the first dozen posts, more than the five the opening
    /// beam optimises, and a date-only caption earns no seat there while a later
    /// post can name its day. Posts move back, never drop; the month, lens and
    /// hero bars hold; a reorder that buys nothing is refused.
    static let storefrontPostCount = 12
    static let storefrontDeferralBudget = 3

    /// A donor pulled forward must sell the feed at a glance: a still shows
    /// instantly, a lone clip needs its play to begin.
    static func sellsAtAGlance(
        _ post: PostSpec, assetsByID: [String: AssetRecord]
    ) -> Bool {
        let ids = post.orderedAssetIDs
        guard ids.count == 1, let only = ids.first,
              let asset = assetsByID[only] else { return true }
        return asset.mediaType != .video
    }

    public static func promoteNamers(
        _ posts: [PostSpec],
        assetsByID: [String: AssetRecord],
        timeZone: TimeZone,
        configuration: TuningConfiguration
    ) -> [PostSpec] {
        func sellsAtAGlance(_ post: PostSpec) -> Bool {
            OpenerGuard.sellsAtAGlance(post, assetsByID: assetsByID)
        }
        guard !RuleSwitches.isDisabled("rank.storefrontNamers"),
              posts.count > storefrontPostCount
        else { return posts }
        let window = storefrontPostCount
        let cap = max(1, configuration.openerGuardMaximumPagesPerPost)
        var result = posts
        var moved = 0
        var index = 0
        while index < window, moved < storefrontDeferralBudget {
            guard result[index].captionNamesNothing == true else {
                index += 1
                continue
            }
            // The nearest later post that names something and is shallow
            // enough to sit in an opening. Reach is bounded: dragging a
            // post forward from the deep feed would fight the ranker over
            // material it deliberately placed late.
            let reach = min(result.count, window + 30)
            guard let donor = (window..<reach).first(where: {
                result[$0].captionNamesNothing != true
                    && pageDepth(result[$0]) <= cap
                    && sellsAtAGlance(result[$0])
            }) else { break }
            let donorPost = result.remove(at: donor)
            let nameless = result.remove(at: index)
            result.insert(donorPost, at: index)
            // Just past the storefront, order among deferred kept.
            result.insert(nameless, at: min(window + moved, result.count))
            moved += 1
            index += 1
        }
        guard moved > 0,
              passesDiversity(
                  result, against: posts,
                  assetsByID: assetsByID, timeZone: timeZone,
                  configuration: configuration
              ),
              keepsClusterSpacing(result, against: posts)
        else { return posts }
        return result
    }

    /// Distinct posts the reader meets inside the opening window — the number
    /// this whole rule exists to raise, counted the way the streaming
    /// simulator counts it.
    static func distinctPosts(
        in posts: [PostSpec],
        pagesAlreadyShown: Int,
        window: Int
    ) -> Int {
        var pages = pagesAlreadyShown
        var distinct = 0
        for post in posts {
            guard pages < window else { break }
            distinct += 1
            pages += pageDepth(post)
        }
        return distinct
    }

    /// One pass of the rule at a given deferral budget. `nil` when it changes
    /// nothing — no long run in the window, or nothing left to open with.
    private static func reorder(
        _ posts: [PostSpec],
        pagesAlreadyShown: Int,
        window: Int,
        cap: Int,
        scanLimit: Int,
        deferralBudget: Int
    ) -> [PostSpec]? {
        var pages = pagesAlreadyShown
        var opening: [PostSpec] = []
        var deferred: [PostSpec] = []
        var index = 0
        while index < min(posts.count, scanLimit), pages < window {
            let post = posts[index]
            let depth = pageDepth(post)
            if depth > cap {
                // The rule only moves a long run back. When the budget runs out the walk stops,
                // rather than dropping the next long run into the opening ahead of the one
                // before it.
                guard deferred.count < deferralBudget else { break }
                deferred.append(post)
            } else {
                opening.append(post)
                pages += depth
            }
            index += 1
        }
        guard !deferred.isEmpty, !opening.isEmpty else { return nil }
        return opening + deferred + Array(posts[index...])
    }

    /// The other backstop: this pass runs last, so it can produce an arrangement
    /// earlier passes would have refused. Deferred long runs come back as one
    /// block, where two tellings of one cluster that ranking kept apart can end up
    /// adjacent. Relative, like the diversity bar: a ranked order that already
    /// holds such a pair must not make the rule a permanent no-op.
    /// `rank.openerGuardClusterSpacing` ablates it.
    static func keepsClusterSpacing(
        _ reordered: [PostSpec],
        against posts: [PostSpec]
    ) -> Bool {
        guard !RuleSwitches.isDisabled("rank.openerGuardClusterSpacing")
        else { return true }
        func adjacencies(_ specs: [PostSpec]) -> Int {
            zip(specs, specs.dropFirst()).reduce(into: 0) { total, pair in
                guard pair.0.provenance.clusterID == pair.1.provenance.clusterID,
                      !RankingPolicy.areStorySiblings(
                          pair.0.provenance.clusterID, pair.1.provenance.clusterID
                      )
                else { return }
                total += 1
            }
        }
        return adjacencies(reordered) <= adjacencies(posts)
    }

    private static func passesDiversity(
        _ reordered: [PostSpec],
        against posts: [PostSpec],
        assetsByID: [String: AssetRecord],
        timeZone: TimeZone,
        configuration: TuningConfiguration
    ) -> Bool {
        // The backstop, judged over the prefix the other opening rules judge
        // (`openingCount`) by the same measures and bars. The hero cap matters because
        // the short posts that fill a long-run opening are usually one-frame heroes.
        //
        // The bar is the contract, not the ranked order's score: ranking's beam search
        // maximises exactly this, so demanding its score would make the guard a no-op.
        // A ranked order already outside a bar caps the bar at what it managed, so a
        // thin library is not held to a standard its photographs cannot meet.
        let openingCount = max(0, configuration.openingCount)
        guard openingCount > 0 else { return true }
        let before = diversity(
            Array(posts.prefix(openingCount)),
            assetsByID: assetsByID,
            timeZone: timeZone
        )
        let after = diversity(
            Array(reordered.prefix(openingCount)),
            assetsByID: assetsByID,
            timeZone: timeZone
        )
        let requiredMonths = min(
            before.months, max(0, configuration.openingMinimumMonths)
        )
        let requiredLenses = min(
            before.lenses, max(0, configuration.openingMinimumLenses)
        )
        let heroCeiling = max(
            before.heroes, max(0, configuration.openingMaximumHeroPosts)
        )
        return after.months >= requiredMonths
            && after.lenses >= requiredLenses
            && after.heroes <= heroCeiling
    }

    /// Months, lenses and hero posts in a prefix. Mirrors
    /// `repairOpeningPrefix`: a post's month is its earliest frame's month.
    private static func diversity(
        _ posts: [PostSpec],
        assetsByID: [String: AssetRecord],
        timeZone: TimeZone
    ) -> (months: Int, lenses: Int, heroes: Int) {
        let months = Set(posts.compactMap { post -> String? in
            let earliest = post.orderedAssetIDs.compactMap { assetsByID[$0] }.min {
                $0.creationDate == $1.creationDate
                    ? $0.stableID < $1.stableID
                    : $0.creationDate < $1.creationDate
            }
            return earliest.map { ReplayMath.monthKey(for: $0, fallback: timeZone) }
        })
        return (
            months.count,
            Set(posts.map(\.provenance.lens)).count,
            posts.filter { $0.archetype == .heroShot }.count
        )
    }
}
