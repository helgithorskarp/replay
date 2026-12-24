import Foundation
import Testing
@testable import ReplayCore

/// The opening must not be one long run of the same post.
///
/// Measured on the owner's roll: the local-only assembly opened with a
/// ten-page post — ONE distinct post in the reader's first ten swipes — and
/// the full pass with nothing evicted opened 1, 2, 6 frames and then a
/// twenty-three frame post at swipe 10.
@Suite
struct OpenerGuardTests {
    private func post(
        _ id: String,
        frames: Int,
        month: Int = 1,
        lens: LensType = .day,
        archetype: PostArchetype = .heroShot,
        cluster: String? = nil
    ) -> PostSpec {
        PostSpec(
            id: id,
            archetype: archetype,
            orderedAssetIDs: (0..<max(1, frames)).map { "\(id)-m\(month)-f\($0)" },
            cropRects: [:],
            headline: id,
            subhead: id,
            trackID: "t",
            seed: 1,
            provenance: PostProvenance(
                lens: lens, clusterID: cluster ?? "cluster-\(id)",
                candidateID: "candidate-\(id)"
            ),
            cohesionScore: 1
        )
    }

    /// Every frame of a post carries its month in the id, so the diversity
    /// backstop sees whatever the case sets up.
    private func assets(for posts: [PostSpec]) -> [String: AssetRecord] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Atlantic/Reykjavik") ?? .gmt
        var out: [String: AssetRecord] = [:]
        for post in posts {
            for id in post.orderedAssetIDs {
                let month = Int(
                    id.split(separator: "-")
                        .first { $0.hasPrefix("m") }?.dropFirst() ?? "1"
                ) ?? 1
                var components = DateComponents()
                components.year = 2025
                components.month = month
                components.day = 4
                components.hour = 12
                out[id] = AssetRecord(
                    stableID: id,
                    creationDate: calendar.date(from: components)
                        ?? Date(timeIntervalSince1970: 0),
                    timeZoneIdentifier: "Atlantic/Reykjavik"
                )
            }
        }
        return out
    }

    private func apply(
        _ posts: [PostSpec],
        pagesAlreadyShown: Int = 0,
        configuration: TuningConfiguration = TuningConfiguration()
    ) -> [PostSpec] {
        OpenerGuard.apply(
            posts,
            pagesAlreadyShown: pagesAlreadyShown,
            assetsByID: assets(for: posts),
            timeZone: TimeZone(identifier: "Atlantic/Reykjavik") ?? .gmt,
            configuration: configuration
        )
    }

    /// Counts what the reader actually experiences, exactly as the streaming
    /// simulator's run-length metric does.
    private func distinctPosts(in posts: [PostSpec], swipes: Int) -> Int {
        var pages = 0
        var distinct = 0
        for post in posts {
            guard pages < swipes else { break }
            distinct += 1
            pages += OpenerGuard.pageDepth(post)
        }
        return distinct
    }

    /// The measured shape of the local-only opening: a ten-page run at
    /// position 0, then singles, then more long runs.
    @Test
    func aLongRunAtPositionZeroIsMovedBehindTheOpening() {
        let frames = [10, 1, 2, 16, 17, 1, 3, 17, 11, 1, 4, 2]
        let posts = frames.enumerated().map { index, count in
            post("p\(index)", frames: count, month: 1 + index % 6)
        }
        #expect(distinctPosts(in: posts, swipes: 10) == 1)

        let guarded = apply(posts)
        #expect(distinctPosts(in: guarded, swipes: 10) >= 4)
        // Nothing is dropped, shrunk or duplicated — this is a reordering.
        #expect(Set(guarded.map(\.id)) == Set(posts.map(\.id)))
        #expect(guarded.count == posts.count)
        for spec in guarded {
            let original = posts.first { $0.id == spec.id }
            #expect(original?.orderedAssetIDs == spec.orderedAssetIDs)
        }
        // The long runs still ship, in their ranked order relative to each
        // other. The lens is moved, never suppressed.
        let long = guarded.filter { OpenerGuard.pageDepth($0) > 4 }.map(\.id)
        #expect(long == ["p0", "p3", "p4", "p7", "p8"])
    }

    /// A reader already past the window is past the rule.
    @Test
    func aReaderPastTheOpeningIsNotReordered() {
        let posts = [10, 1, 2, 16].enumerated().map { index, count in
            post("p\(index)", frames: count)
        }
        let guarded = apply(posts, pagesAlreadyShown: 10)
        #expect(guarded.map(\.id) == posts.map(\.id))
    }

    /// The whole point is placement, not suppression: a feed made entirely of
    /// long runs must come back exactly as it was rather than be shuffled for
    /// no gain.
    @Test
    func aFeedOfNothingButLongRunsIsUntouched() {
        let posts = [12, 14, 9, 20].enumerated().map { index, count in
            post("p\(index)", frames: count)
        }
        let guarded = apply(posts)
        #expect(guarded.map(\.id) == posts.map(\.id))
    }

    /// THE BACKSTOP. The opening is a designed beam search over month and
    /// lens diversity; a reorder that bought page variety by flattening month
    /// variety would trade one monotony for another, so it backs off whole.
    @Test
    func aReorderThatWouldFlattenTheOpeningsMonthsIsRefused() {
        var configuration = TuningConfiguration()
        configuration.openingCount = 3
        // Ranked order opens on three different months. Every short post
        // behind them is January, so promoting them would cost two months.
        let posts = [
            post("a", frames: 9, month: 1),
            post("b", frames: 9, month: 2),
            post("c", frames: 9, month: 3),
            post("d", frames: 1, month: 1),
            post("e", frames: 1, month: 1),
            post("f", frames: 1, month: 1)
        ]
        let guarded = apply(posts, configuration: configuration)
        #expect(guarded.map(\.id) == posts.map(\.id))
    }

    /// THE GRADED BACKOFF. Moving EVERY long run can break the contract while
    /// moving two of them does not, and a rule that answers a refusal with
    /// "then nothing" throws away everything it could have had.
    @Test
    func aRefusedFullReorderFallsBackToTheMostTheContractAllows() {
        let configuration = TuningConfiguration()
        let window = configuration.openerGuardPages
        // Three of the short posts are heroes; the shipped opening allows one.
        let posts = [
            post("a", frames: 12, month: 1, lens: .day, archetype: .photoDump),
            post("b", frames: 14, month: 2, lens: .trip, archetype: .photoDump),
            post("c", frames: 1, month: 3, lens: .hero, archetype: .heroShot),
            post("d", frames: 2, month: 4, lens: .day, archetype: .photoDump),
            post("e", frames: 16, month: 5, lens: .season, archetype: .photoDump),
            post("f", frames: 1, month: 6, lens: .hero, archetype: .heroShot),
            post("g", frames: 3, month: 1, lens: .day, archetype: .photoDump),
            post("h", frames: 1, month: 2, lens: .hero, archetype: .heroShot)
        ]
        #expect(
            OpenerGuard.distinctPosts(
                in: posts, pagesAlreadyShown: 0, window: window
            ) == 1
        )
        let guarded = apply(posts, configuration: configuration)
        #expect(
            OpenerGuard.distinctPosts(
                in: guarded, pagesAlreadyShown: 0, window: window
            ) > 1
        )
        // The full reorder would have opened on three hero shots.
        #expect(
            guarded.prefix(configuration.openingCount)
                .filter { $0.archetype == .heroShot }.count
                <= configuration.openingMaximumHeroPosts
        )
        #expect(Set(guarded.map(\.id)) == Set(posts.map(\.id)))
    }

    /// AND IT DECLINES RATHER THAN TRADE ONE MONOTONY FOR ANOTHER.
    ///
    /// This is camroll1's real ranked opening: 9, 11, 1, 10, 26, 1, 8, 1, 9,
    /// 1, 9, 1 — two distinct posts in ten swipes — where every short post is
    /// a hero shot and the shipped opening allows exactly one. There is no
    /// reordering here that raises the count without opening the feed on a
    /// row of single photographs, so the rule does nothing, and the foreign
    /// roll's opening is a problem this change does not fix.
    @Test
    func aRollWhoseOnlyShortPostsAreHeroesIsLeftAlone() {
        let frames = [9, 11, 1, 10, 26, 1, 8, 1, 9, 1, 9, 1]
        let posts = frames.enumerated().map { index, count in
            post(
                "p\(index)",
                frames: count,
                month: 1 + index % 6,
                lens: count == 1 ? .hero : (index.isMultiple(of: 2) ? .day : .trip),
                archetype: count == 1 ? .heroShot : .photoDump
            )
        }
        #expect(apply(posts).map(\.id) == posts.map(\.id))
    }

    /// AND IT MAY NOT DELIVER A FEED THE RANKER WOULD HAVE REFUSED.
    ///
    /// The deferred long runs are re-emitted as one contiguous block, so two
    /// tellings of one cluster that ranking took care to keep apart arrive
    /// side by side — the one adjacency every pass upstream treats as a hard
    /// invariant, broken by the pass that runs after all of them. Found on the
    /// `commuterYear` generator at seed 33, where two `month:2024-05:footnotes`
    /// posts ranked two slots apart and shipped adjacent.
    @Test
    func aReorderThatWouldSitTwoTellingsOfOneClusterTogetherIsRefused() {
        // Ranked: a long run, three shorts, and two long runs of ONE cluster
        // with a short between them. Deferring all three long runs closes that
        // gap; the guard has to notice.
        let posts = [
            post("a", frames: 10, month: 1, lens: .day, archetype: .photoDump),
            post("b", frames: 1, month: 2, lens: .hero),
            post("c", frames: 2, month: 3, lens: .day, archetype: .photoDump),
            post("d", frames: 16, month: 4, lens: .trip, archetype: .photoDump,
                 cluster: "trip:paris"),
            post("e", frames: 1, month: 5, lens: .hero),
            post("f", frames: 17, month: 6, lens: .trip, archetype: .photoDump,
                 cluster: "trip:paris"),
            post("g", frames: 3, month: 2, lens: .day, archetype: .photoDump),
            post("h", frames: 2, month: 3, lens: .day, archetype: .photoDump)
        ]
        func adjacentSameCluster(_ specs: [PostSpec]) -> Int {
            zip(specs, specs.dropFirst()).filter {
                $0.provenance.clusterID == $1.provenance.clusterID
            }.count
        }
        #expect(adjacentSameCluster(posts) == 0)
        #expect(adjacentSameCluster(apply(posts)) == 0)
    }

    /// Off is off.
    @Test
    func zeroPagesDisablesTheRule() {
        var configuration = TuningConfiguration()
        configuration.openerGuardPages = 0
        let posts = [10, 1, 2, 16].enumerated().map { index, count in
            post("p\(index)", frames: count, month: 1 + index)
        }
        #expect(
            apply(posts, configuration: configuration).map(\.id) == posts.map(\.id)
        )
    }
}

/// THE STOREFRONT SPEAKS.
///
/// The first dozen posts are what the paywall decision is made on, and a
/// caption that is only a date earns no seat there while a later post can
/// print a place. Same covenant as the long-run rule: posts move back, never
/// drop, and nothing about them is rewritten.
@Suite
struct StorefrontNamersTests {
    private let zone = TimeZone(identifier: "Atlantic/Reykjavik") ?? .gmt

    private var bound: Bool {
        !RuleSwitches.isDisabled("rank.storefrontNamers")
    }

    /// `nil` is a post written before the field existed: unknown, which is
    /// not the same as naming nothing.
    private func post(
        _ id: String, frames: Int, namesNothing: Bool?
    ) -> PostSpec {
        var spec = PostSpec(
            id: id,
            archetype: frames == 1 ? .heroShot : .photoDump,
            orderedAssetIDs: (0..<frames).map { "\(id)-f\($0)" },
            cropRects: [:],
            headline: id,
            subhead: id,
            trackID: "t",
            seed: 1,
            provenance: PostProvenance(
                lens: frames == 1 ? .hero : .day,
                clusterID: "cluster-\(id)", candidateID: "candidate-\(id)"
            ),
            cohesionScore: 1
        )
        spec.captionNamesNothing = namesNothing
        return spec
    }

    /// Fourteen posts that all print a place, but for the lone frame at
    /// `slot`. Another lone frame waits just past the storefront.
    private func feed(
        muteAt slot: Int = 3, namesNothing: Bool? = true
    ) -> [PostSpec] {
        (0..<14).map { index in
            switch index {
            case slot: post("mute", frames: 1, namesNothing: namesNothing)
            case 12: post("named", frames: 1, namesNothing: false)
            default: post("p\(index)", frames: 2, namesNothing: false)
            }
        }
    }

    private func run(
        _ posts: [PostSpec], clips: Set<String> = []
    ) -> [PostSpec] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        var assets: [String: AssetRecord] = [:]
        for (index, spec) in posts.enumerated() {
            for id in spec.orderedAssetIDs {
                // Six months in rotation, so no reorder can cost the opening
                // its spread and the rule is judged on its own terms.
                let date = calendar.date(from: DateComponents(
                    year: 2025, month: 1 + index % 6, day: 4, hour: 12
                )) ?? Date(timeIntervalSince1970: 0)
                assets[id] = AssetRecord(
                    stableID: id,
                    creationDate: date,
                    timeZoneIdentifier: zone.identifier,
                    mediaType: clips.contains(spec.id) ? .video : .photo
                )
            }
        }
        return OpenerGuard.promoteNamers(
            posts,
            assetsByID: assets,
            timeZone: zone,
            configuration: TuningConfiguration()
        )
    }

    /// The mute post yields its seat, and that is all that happens to it.
    @Test
    func aPostThatNamesNothingYieldsItsStorefrontSeat() {
        let posts = feed()
        let guarded = run(posts)
        guard bound else {
            #expect(guarded.map(\.id) == posts.map(\.id))
            return
        }
        #expect(guarded[3].id == "named")
        #expect(
            !guarded.prefix(OpenerGuard.storefrontPostCount)
                .map(\.id).contains("mute")
        )
        #expect(guarded.count == posts.count)
        #expect(Set(guarded) == Set(posts))
    }

    @Test
    func aPostThatPrintsItsPlaceKeepsItsSeat() {
        let posts = feed(namesNothing: false)
        #expect(run(posts).map(\.id) == posts.map(\.id))
    }

    /// SILENCE IS NOT EVIDENCE. A queue written before the field existed says
    /// nothing about what its captions name, so nothing moves.
    @Test
    func aPostNobodyAskedIsNeverJudged() {
        let posts = feed(namesNothing: nil)
        #expect(run(posts).map(\.id) == posts.map(\.id))
    }

    /// A lone clip needs its play to begin before it sells anything, so the
    /// seat goes to the next still behind it.
    @Test
    func aLoneClipIsNotPulledIntoTheStorefront() {
        guard bound else { return }
        let guarded = run(feed(muteAt: 7), clips: ["named"])
        #expect(guarded[7].id == "p13")
        #expect(
            !guarded.prefix(OpenerGuard.storefrontPostCount)
                .map(\.id).contains("named")
        )
    }

    /// The opening's own contract outranks the swap. Here the mute frame is
    /// the first five's only second lens and the one still left to take its
    /// seat is another day post, so the seat is not for sale.
    @Test
    func aSwapThatCostsTheOpeningItsVarietyIsRefused() {
        let posts = feed()
        #expect(run(posts, clips: ["named"]).map(\.id) == posts.map(\.id))
    }
}
