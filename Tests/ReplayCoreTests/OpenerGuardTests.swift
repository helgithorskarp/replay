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

/// A STOREFRONT SEAT NEEDS A SECOND WITNESS.
///
/// The defect: a lone frame of two boys holding yellow-handled bolt cutters,
/// headlined "here for the metal barbell", at slot 3 of the reference feed.
/// The roll held another frame of that sitting nine seconds earlier whose own
/// sentence said nothing about a barbell — the only independent look at the
/// moment, and it refused the noun.
@Suite
struct StorefrontVouchingTests {
    private let zone = TimeZone(identifier: "Atlantic/Reykjavik") ?? .gmt

    private func post(
        _ id: String, headline: String, frames: [String],
        month: Int, namesNothing: Bool = false,
        archetype: PostArchetype = .heroShot, lens: LensType = .hero
    ) -> PostSpec {
        var spec = PostSpec(
            id: id,
            archetype: archetype,
            orderedAssetIDs: frames,
            cropRects: [:],
            headline: headline,
            subhead: "month \(month)",
            trackID: "t",
            seed: 1,
            provenance: PostProvenance(
                lens: lens, clusterID: "cluster-\(id)", candidateID: "candidate-\(id)"
            ),
            cohesionScore: 1
        )
        spec.captionNamesNothing = namesNothing
        return spec
    }

    private func asset(_ id: String, month: Int, second: Int = 0) -> AssetRecord {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        var components = DateComponents()
        components.year = 2025
        components.month = month
        components.day = 4
        components.hour = 12
        components.second = second
        return AssetRecord(
            stableID: id,
            creationDate: calendar.date(from: components)
                ?? Date(timeIntervalSince1970: 0),
            timeZoneIdentifier: zone.identifier
        )
    }

    /// Fourteen posts: a solo naming a barbell at slot 3, a solo naming a
    /// hedge at slot 12 to take its seat, filler either side.
    private func feed() -> [PostSpec] {
        var posts: [PostSpec] = []
        for index in 0..<14 {
            let month = 1 + index % 6
            switch index {
            case 3:
                posts.append(
                    post("barbell", headline: "here for the metal barbell",
                         frames: ["barbell-f0"], month: month)
                )
            case 12:
                posts.append(
                    post("hedge", headline: "the clipped hedge, again",
                         frames: ["hedge-f0"], month: 4)
                )
            default:
                posts.append(
                    post("p\(index)", headline: "one from month \(month)",
                         frames: ["p\(index)-f0", "p\(index)-f1"],
                         month: month, archetype: .photoDump, lens: .day)
                )
            }
        }
        return posts
    }

    private func assets(_ posts: [PostSpec]) -> [String: AssetRecord] {
        var out: [String: AssetRecord] = [:]
        for (index, spec) in posts.enumerated() {
            for id in spec.orderedAssetIDs {
                out[id] = asset(id, month: 1 + index % 6)
            }
        }
        // The witness: the same sitting as the barbell frame, nine seconds on.
        out["barbell-witness"] = asset("barbell-witness", month: 4, second: 9)
        out["hedge-witness"] = asset("hedge-witness", month: 4, second: 9)
        return out
    }

    private func signals(barbellWitness: String) -> [String: VisionSignals] {
        var out: [String: VisionSignals] = [:]
        var witness = VisionSignals(assetID: "barbell-witness", aestheticScore: 0.5)
        witness.sceneDescription = barbellWitness
        out["barbell-witness"] = witness
        var own = VisionSignals(assetID: "barbell-f0", aestheticScore: 0.5)
        own.sceneDescription = "A person holds a metal barbell in a workshop."
        out["barbell-f0"] = own
        var hedge = VisionSignals(assetID: "hedge-witness", aestheticScore: 0.5)
        hedge.sceneDescription = "A clipped hedge beside a gravel path."
        out["hedge-witness"] = hedge
        return out
    }

    private func run(
        _ posts: [PostSpec], _ signals: [String: VisionSignals]
    ) -> [PostSpec] {
        OpenerGuard.deferUnvouchedNamers(
            posts,
            assetsByID: assets(posts),
            signals: signals,
            timeZone: zone,
            configuration: TuningConfiguration()
        )
    }

    /// The witness exists and says something else: the seat changes hands.
    @Test
    func aNounNoWitnessWillSayLosesItsStorefrontSeat() {
        let posts = feed()
        #expect(posts[3].id == "barbell")
        let guarded = run(
            posts,
            signals(barbellWitness: "Two boys hold long yellow tools indoors.")
        )
        let opening = guarded.prefix(OpenerGuard.storefrontPostCount).map(\.id)
        #expect(!opening.contains("barbell"))
        #expect(opening.contains("hedge"))
        // Moved back, never dropped, never rewritten.
        #expect(Set(guarded.map(\.id)) == Set(posts.map(\.id)))
        #expect(guarded.count == posts.count)
        for spec in guarded {
            #expect(
                posts.first { $0.id == spec.id }?.orderedAssetIDs
                    == spec.orderedAssetIDs
            )
        }
    }

    /// The witness says the noun: nothing moves.
    @Test
    func aVouchedNounKeepsItsSeat() {
        let posts = feed()
        let guarded = run(
            posts,
            signals(
                barbellWitness: "A boy lifts a metal barbell over his head."
            )
        )
        #expect(guarded.map(\.id) == posts.map(\.id))
    }

    /// SILENCE IS NOT EVIDENCE. No second frame of the sitting carries a
    /// sentence, so the roll has said nothing and the ranker's order stands —
    /// the case that protects "the floral tank, right there".
    @Test
    func aSittingWithNoOtherWitnessIsNeverJudged() {
        let posts = feed()
        var only: [String: VisionSignals] = [:]
        var own = VisionSignals(assetID: "barbell-f0", aestheticScore: 0.5)
        own.sceneDescription = "A person holds a metal barbell in a workshop."
        only["barbell-f0"] = own
        #expect(run(posts, only).map(\.id) == posts.map(\.id))
    }

    /// A frame's own sentence never testifies for itself.
    @Test
    func theFramesOwnSentenceCannotVouchForIt() {
        let posts = feed()
        // The witness echoes nothing; the barbell's own sentence says
        // "barbell" and is present in the signals. It must not save it.
        let guarded = run(
            posts, signals(barbellWitness: "A cluttered workbench and a window.")
        )
        #expect(
            !guarded.prefix(OpenerGuard.storefrontPostCount)
                .map(\.id).contains("barbell")
        )
    }

    /// English headlines are right-headed, and the extraction the publication
    /// verdict's twin arm reads is the one this guard reads.
    @Test
    func theHeadlineSubjectIsTheRightmostContentWord() {
        #expect(
            DescriptionEditor.headlineSubject("here for the metal barbell")
                == "barbell"
        )
        #expect(DescriptionEditor.headlineSubject("one from june 14") == "june")
        #expect(DescriptionEditor.headlineSubject("here, like always") == nil)
    }
}
