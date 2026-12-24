import Foundation

/// THE FIRST SWIPES MUST NOT ALL BE THE SAME POST.
///
/// The recurring-subject lens is the best thing in the feed — it is what puts
/// a year of the same dog, the same kitchen table, the same commute into one
/// telling instead of scattering them. Nothing here weakens it. What this
/// moves is WHERE it lands.
///
/// The measurement that forced the question: with a quarter of the roll still
/// in iCloud, the local-only assembly opened with a ten-page run of one
/// subject at position 0 — one distinct post in the reader's first ten
/// swipes. A specific occasion loses its post when a quarter of its frames
/// are missing; the most-photographed subject does not, because it has
/// hundreds of frames and can spare them. So eviction does not thin the feed
/// evenly, it promotes the recurring subject, and the first thing a new
/// install shows is the one page-shape that reads as "this app has one idea".
///
/// THE RULE. While the reader is inside the first `openerGuardPages` pages,
/// no single post may occupy more than `openerGuardMaximumPagesPerPost` of
/// them. A post that would is not dropped, not shrunk, and not re-ranked —
/// it is moved to just after the posts that fill the window, keeping its
/// order relative to every other deferred post. The long run still ships,
/// intact, a few swipes later.
///
/// WHAT IT REFUSES TO BREAK. The opening is a designed beam search over
/// month, lens, era and archetype diversity (`M2Ranking`), and a reorder that
/// improved page variety by flattening month variety — or by opening the feed
/// on a row of single photographs — would be trading one monotony for
/// another. So a proposed opening is measured against the three bars the
/// pipeline already owes (`openingMinimumMonths`, `openingMinimumLenses`,
/// `openingMaximumHeroPosts`) and the rule keeps stepping back — moving one
/// fewer long run each time — until a proposal passes all three AND actually
/// raises the distinct-post count. If none does, the ranked order stands.
///
/// WHAT THAT MEANS IN PRACTICE, MEASURED. On a fully scored library the rule
/// does nothing at all: his own roll and the foreign roll both come out
/// parse-identical with it on and off, because their ranked openings are
/// already as diverse as the contract requires and every reordering that
/// would shorten the first page-run breaks one of the three bars. It fires on
/// the DEGRADED assembly — the local-only first pass, where eviction has
/// promoted the recurring subject — and there it takes the reader's first ten
/// swipes from one distinct post to three or four. That is the shape a
/// correct rule should have: it is not a re-ranking, it is a floor under the
/// worst case.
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
            // IT MUST ACTUALLY BUY SOMETHING. Without this, a feed made of
            // nothing but long runs swaps a twelve-page opener for a
            // twenty-page one and calls it a repair, and a three-month
            // opening of nine-frame posts gets rotated for no gain at all —
            // both measured. Reordering a reader's feed is only ever paid for
            // by more distinct posts in front of them.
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

    /// THE STOREFRONT SPEAKS. The paywall decision spans the first dozen
    /// posts, not the five the opening beam optimises — and the calendar
    /// fallback ("one from june 14") is honest but earns no seat there
    /// while a later post CAN name its day. Same covenant as the long-run
    /// rule: posts move back, never drop; the month/lens/hero contract
    /// holds; a reorder that buys nothing is refused.
    static let storefrontPostCount = 12
    static let storefrontDeferralBudget = 3

    /// A donor pulled forward must sell the feed at a glance: a still shows
    /// instantly, a lone clip needs its play to begin — and the one the namer
    /// pass first promoted was a video of a television.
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
                // THE RULE ONLY EVER MOVES A LONG RUN BACK. It never promotes
                // one, so when the budget runs out the walk stops rather than
                // dropping the next long run into the opening ahead of the
                // one before it: a feed made of nothing but long runs would
                // otherwise swap a twelve-page opener for a twenty-page one
                // and score that as an improvement.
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

    /// THE OTHER BACKSTOP: this pass runs last, so it can hand the reader an
    /// arrangement every pass before it would have refused.
    ///
    /// The deferred long runs come back as one contiguous block, and two
    /// tellings of one cluster that ranking kept apart close up inside it. Two
    /// `month:2024-05:footnotes` posts ranked two slots apart shipped side by
    /// side on the `commuterYear` generator at seed 33 — the one adjacency the
    /// selector, the delay pass and the sequencer each treat as hard, broken
    /// after all three had signed off. It is a placement rule, so it is fixed
    /// where the placement is decided rather than re-checked downstream.
    ///
    /// Relative, not absolute, exactly like the diversity bar above: a ranked
    /// order that already holds such a pair (the delay pass ships one when
    /// nothing else is left) must not make this rule a permanent no-op.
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
        // The backstop. Judged over the same prefix the pipeline's other
        // opening rules judge (`openingCount`), by the same three measures,
        // and against the same bars: `openingMinimumMonths`,
        // `openingMinimumLenses` and `openingMaximumHeroPosts` — what
        // `EvaluationHarness` audits and what the opening beam search is
        // required to deliver.
        //
        // THE HERO CAP IS HERE BECAUSE THE RULE BROKE IT. The short posts a
        // long-run opening leaves lying around are, by definition, one-frame
        // posts, and one-frame posts are usually heroShots — so the first
        // version of this promoted FOUR of them onto the front of the foreign
        // roll, where the shipped opening is allowed exactly one. That is
        // trading a page-shape monotony for an archetype monotony, which is
        // precisely the trade this backstop exists to refuse.
        //
        // The bar is the CONTRACT, not the ranked order's score. Demanding
        // "no fewer months than ranking happened to achieve" reads like the
        // safer test and is in fact a refusal to ever act: ranking's opening
        // is a beam search that maximizes exactly this, so it is never
        // improvable and the guard would be a permanent no-op — measured, it
        // was, on both the local-only assembly and the full pass. A ranked
        // order already outside a bar (a library with two months in it, or an
        // opening the ranker itself gave two heroes) caps the bar at what it
        // managed, so a thin library is not held to a standard its own
        // photographs cannot meet.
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
