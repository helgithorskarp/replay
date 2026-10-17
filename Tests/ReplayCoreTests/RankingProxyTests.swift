import Foundation
import Testing

@testable import ReplayCore

/// FOUR PROXIES THAT STOPPED STANDING FOR THE THING THEY MEASURE.
///
/// Ranking is where the feed's opinions live, and an opinion is only worth the
/// quantity it reads. Each suite below names one place where the quantity had
/// drifted away from the judgement it was standing in for:
///
///  * depth counted FRAMES when what it meant was a day that happened;
///  * that count was mapped through a fixed ten-frame ramp, so a roll whose
///    deepest afternoon is four frames had no deep posts at all;
///  * the opening was picked by how many posts could follow it, with quality
///    demoted to a tiebreak — a feasibility heuristic wearing the storefront's
///    clothes;
///  * and a post the publication verdict REFUSED was still reported upward as
///    a candidate this stage minted, so a post nobody may see stayed nameable.
@Suite("Ranking proxies")
struct RankingProxyTests {

    // MARK: - 1. depth is a day, not a frame count

    /// The reference feed opened with twenty-two dog photographs inside its
    /// first ten posts, because a twelve-frame catalogue of one dog assembled
    /// out of twelve different months scored exactly as deep as a twelve-frame
    /// afternoon. The rollup has no occasion at all: its depth is one frame
    /// per day, twelve times over.
    @Test("A multi-year rollup is shallower than an afternoon of the same size")
    func rollupScoresShallowerThanAnAfternoonOfEqualFrameCount() throws {
        let afternoon = (0..<10).map {
            rpAsset("afternoon-\($0)", rpDate(2023, 6, 10, 12).addingTimeInterval(Double($0) * 240))
        }
        // One frame a month for ten months: ten days, never twice in a day.
        let rollup = (0..<10).map {
            rpAsset("rollup-\($0)", rpDate(2021 + $0 / 12, 1 + $0 % 12, 4, 12))
        }
        let ranked = rpRank(groups: [("afternoon", afternoon), ("rollup", rollup)])
        let deep = try #require(ranked.explanation(for: "afternoon")?.components["storyDepth"])
        let flat = try #require(ranked.explanation(for: "rollup")?.components["storyDepth"])
        #expect(
            flat < deep,
            "a ten-day rollup scored \(flat) depth against an afternoon's \(deep)"
        )
    }

    // MARK: - 2. the ramp is the roll's own ladder

    /// `clamp01((depth - 1) / 9)` said ten frames in a day is a full story and
    /// everything under it is a fraction of one. That is a claim about
    /// photography in general, and it is false about most rolls: on a library
    /// whose deepest day is four frames, EVERY post scored below a third of
    /// the depth weight and the component stopped separating anything. The
    /// only thing that has to be discovered is where a roll's full telling
    /// sits; the shape of the ramp was never the problem.
    @Test("The deepest day a roll actually holds earns near the full depth value")
    func theDeepestDayOnAShallowRollIsScoredAsDeep() throws {
        let ranked = rpRank(groups: rpLadder(sizes: [1, 2, 3, 4]))
        let weight = TuningConfiguration.default.rankingWeights.storyDepth
        let top = try #require(ranked.explanation(for: "g4")?.components["storyDepth"])
        #expect(
            top / weight > 0.8,
            "the deepest post on a four-frame roll scored \(top / weight) of the depth weight"
        )
    }

    /// The other half of the same claim: the identical four-frame day is an
    /// ordinary post on a roll that holds thirty-frame days, and has to score
    /// like one. A ladder whose top is the roll's own says both with one rule.
    @Test("The same four-frame day is ordinary on a roll that goes deeper")
    func theSameDayIsScoredShallowOnADeeperRoll() throws {
        let shallow = rpRank(groups: rpLadder(sizes: [1, 2, 3, 4]))
        let deep = rpRank(groups: rpLadder(sizes: Array(1...12) + [20, 30]))
        let onShallow = try #require(shallow.explanation(for: "g4")?.components["storyDepth"])
        let onDeep = try #require(deep.explanation(for: "g4")?.components["storyDepth"])
        #expect(
            onDeep < onShallow / 2,
            "four frames scored \(onDeep) on a deep roll against \(onShallow) on a shallow one"
        )
    }

    /// The ladder's top is READ OFF the roll, so the same shape of library
    /// must score the same at 300 posts and at 15,000. A ramp with a 9 written
    /// into it cannot say that; one whose top is a percentile of the roll's
    /// own depths can.
    @Test("The depth ladder reads the same at 300 candidates and at 15,000")
    func theDepthLadderIsScaleFree() {
        let small = FeedRanker.DepthScale.measure((0..<300).map { $0 % 12 + 1 })
        let large = FeedRanker.DepthScale.measure((0..<15_000).map { $0 % 12 + 1 })
        for depth in 1...12 {
            #expect(
                abs(small.depthValue(depth) - large.depthValue(depth)) < 0.01,
                "depth \(depth): \(small.depthValue(depth)) vs \(large.depthValue(depth))"
            )
        }
    }

    /// THE ONE PROPERTY A DEPTH LADDER MAY NOT GIVE UP, and the one a plain
    /// midrank percentile takes away on the first try.
    ///
    /// A hero is the zero-depth baseline: a lone photograph earns nothing from
    /// this component, ever. His roll is sparse — most candidates are one
    /// frame — so a midrank hands the shallowest group half of its own mass,
    /// which on the reference roll paid single-frame posts a depth bonus they
    /// had never had and shipped three more of them (39 -> 42 singles).
    /// Single-frame posts are his standing complaint; a rule that pays them is
    /// wrong however good its statistics are.
    @Test("The shallowest posts a roll holds earn no depth at all")
    func theShallowestPostEarnsNoDepth() throws {
        let ranked = rpRank(groups: rpLadder(sizes: [1, 2, 3, 4]))
        let shallowest = try #require(ranked.explanation(for: "g1")?.components["storyDepth"])
        #expect(shallowest == 0, "a one-frame post was paid \(shallowest) for depth")
    }

    /// WHY THIS IS A RAMP WITH A DISCOVERED TOP AND NOT A PERCENTILE, paid for
    /// in the measurement that rejected the percentile.
    ///
    /// His roll is bottom-heavy: most candidates are one frame, a few are
    /// deep. On a roll like that a two-frame post is genuinely deeper than
    /// ninety per cent of everything — so a percentile pays it ninety per cent
    /// of the depth weight. That is a true statistic and the wrong reward.
    /// What this component buys is A FULLER STORY, and two frames is not one
    /// on any roll; what varies between libraries is only WHERE full sits.
    /// Shipped as a percentile it cost four single-frame posts on the
    /// reference roll (39 -> 43) and a whole moment, which is the complaint
    /// this whole run exists to reduce.
    @Test("On a bottom-heavy roll a two-frame post is still a shallow post")
    func aTwoFramePostIsShallowEvenWhenItBeatsMostOfTheRoll() {
        let scale = FeedRanker.DepthScale.measure(Array(repeating: 1, count: 20) + [2, 20])
        #expect(
            scale.depthValue(2) < 0.2,
            "two frames scored \(scale.depthValue(2)) of the depth weight"
        )
        #expect(scale.depthValue(20) == 1)
    }

    @Test("A roll with no depth to speak of pays nobody, and divides by nothing")
    func aRollWithNoSpreadGivesNobodyDepth() {
        #expect(FeedRanker.DepthScale.measure([]).depthValue(4) == 0)
        #expect(FeedRanker.DepthScale.measure([1, 1, 1]).depthValue(1) == 0)
    }

    // MARK: - 3. the opening is chosen for what it is, not for what may follow

    /// The finished beam used to be sorted by successor count FIRST, with the
    /// composite score as a tiebreak. Successor count answers "can the feed
    /// continue past this?" — a real question, worth exactly one bit. Spending
    /// the whole ordering on it let a duller opening beat a better one because
    /// it left forty continuations instead of twelve, and the opening is the
    /// storefront.
    @Test("Among openings the feed can continue past, the better one wins")
    func qualityLeadsAmongContinuableOpenings() {
        #expect(
            FeedRanker.compareOpeningFinalists(
                lhsScore: 9.0, lhsSuccessors: 12,
                rhsScore: 8.0, rhsSuccessors: 40
            ) == .before
        )
    }

    /// The one bit successor count is worth. An opening nothing can follow
    /// ends the feed there, so it loses to any opening that can continue no
    /// matter how much better it scores.
    @Test("An opening nothing can follow loses to one that can")
    func aDeadEndOpeningLosesToAContinuableOne() {
        #expect(
            FeedRanker.compareOpeningFinalists(
                lhsScore: 99.0, lhsSuccessors: 0,
                rhsScore: 1.0, rhsSuccessors: 1
            ) == .after
        )
    }

    @Test("Successor count breaks a tie in score")
    func successorCountIsTheTiebreak() {
        #expect(
            FeedRanker.compareOpeningFinalists(
                lhsScore: 5.0, lhsSuccessors: 4,
                rhsScore: 5.0, rhsSuccessors: 9
            ) == .after
        )
        #expect(
            FeedRanker.compareOpeningFinalists(
                lhsScore: 5.0, lhsSuccessors: 4,
                rhsScore: 5.0, rhsSuccessors: 4
            ) == .tie
        )
    }

    // MARK: - 4. a refused post is not a minted candidate

    /// `mintedCandidates` exists so a caller can look up a post ranking CUT
    /// rather than received. A post the publication verdict declined is not in
    /// `posts` at all — reporting its candidate upward invites every reader of
    /// that list to treat a refused post as one of this pass's outputs.
    @Test("A minted part the verdict declined is not reported as minted")
    func aDeclinedMintedPartIsNotReportedUpward() throws {
        let ranked = rpSplitRoll()
        let shipped = Set(ranked.selectedCandidateIDs)
        let minted = ranked.mintedCandidates ?? []
        #expect(!minted.isEmpty, "the fixture must mint something to be worth anything")
        let declined = ranked.explanations.filter {
            $0.rejectedReasons.contains { $0.hasPrefix("publication-verdict.") }
        }
        // The verdict now runs AT THE MINT: a part that would decline is
        // never lifted at all, so no publication-verdict rejection is
        // recorded for it — the refusal shows in the coherence warning and
        // the part's frames stay with the anchor. Either door proves the
        // fixture exercised a refusal.
        let refusedAtMint = ranked.constraintWarnings.contains {
            $0.contains("judged at the mint and never lifted")
                && !$0.contains("0 parts the publication verdict")
        }
        #expect(
            !declined.isEmpty || refusedAtMint,
            "the fixture must get a post refused somewhere"
        )
        for candidate in minted {
            #expect(
                shipped.contains(candidate.id),
                "\(candidate.id) was reported as minted but never shipped"
            )
        }
    }
}

// MARK: - fixtures

private func rpDate(_ year: Int, _ month: Int, _ day: Int, _ hour: Int) -> Date {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .gmt
    return calendar.date(
        from: DateComponents(year: year, month: month, day: day, hour: hour)
    )!
}

private func rpAsset(_ id: String, _ date: Date) -> AssetRecord {
    AssetRecord(stableID: id, creationDate: date)
}

private func rpTrack() -> MusicTrack {
    MusicTrack(
        id: "proxy-track",
        filename: "proxy.m4a",
        moodTags: ["warm"],
        bpm: 100,
        energy: 0.5,
        valence: 0.5,
        loopable: true,
        license: "generated"
    )
}

private func rpCandidate(
    _ id: String,
    cluster: ClusterCandidate,
    assets: [AssetRecord]
) -> PostCandidate {
    PostCandidate(
        id: id,
        clusterID: cluster.id,
        lens: cluster.lens,
        archetype: .photoDump,
        orderedAssetIDs: assets.map(\.stableID),
        cropHints: Dictionary(
            uniqueKeysWithValues: assets.map {
                ($0.stableID, CropHint(frame: .fullBleed9x16))
            }
        ),
        captionInputs: CaptionInputs(
            startDate: assets.map(\.creationDate).min()!,
            endDate: assets.map(\.creationDate).max()!,
            season: .spring,
            labels: ["outdoor"],
            assetCount: assets.count
        ),
        musicMood: MusicMoodVector(energy: 0.5, valence: 0.5, warmth: 0.5, night: 0),
        cohesionScore: 0.9,
        noveltySeed: ReplayMath.stableSeed(id)
    )
}

/// One candidate per group, every frame a normal frame, scored by the ranker
/// with nothing else in the way.
private func rpRank(groups: [(String, [AssetRecord])]) -> RankingResult {
    var assets: [AssetRecord] = []
    var clusters: [ClusterCandidate] = []
    var candidates: [PostCandidate] = []
    for (name, frames) in groups {
        assets.append(contentsOf: frames)
        let cluster = ClusterCandidate(
            id: "cluster-\(name)",
            assetIDs: frames.map(\.stableID),
            lens: .day,
            confidence: 0.9,
            features: ClusterFeatures(),
            cohesionScore: 0.9
        )
        clusters.append(cluster)
        candidates.append(rpCandidate(name, cluster: cluster, assets: frames))
    }
    let signals = Dictionary(uniqueKeysWithValues: assets.map {
        (
            $0.stableID,
            VisionSignals(
                assetID: $0.stableID,
                aestheticScore: 0.8,
                sceneLabels: [SceneLabel("outdoor", confidence: 0.85)]
            )
        )
    })
    let prepared = try! PostMaterializer.prepare(
        candidates: candidates,
        tracks: [rpTrack()]
    )
    var configuration = TuningConfiguration.default
    configuration.openingCount = 2
    configuration.maximumFeedPosts = 60
    return FeedRanker.rank(
        prepared,
        context: RankingContext(
            assets: assets,
            signals: signals,
            clusters: clusters,
            referenceDate: rpDate(2026, 1, 1, 12),
            deviceTimeZone: .gmt,
            configuration: configuration
        )
    )
}

/// A ladder of single-day posts, `g<n>` holding `n` frames on its own day.
/// Sizes are distinct so a post can be named by the depth it carries.
private func rpLadder(sizes: [Int]) -> [(String, [AssetRecord])] {
    sizes.enumerated().map { position, size in
        let day = rpDate(2023, 1, 1, 12).addingTimeInterval(Double(position) * 40 * 86_400)
        return (
            "g\(size)",
            (0..<size).map {
                rpAsset("g\(size)-\($0)", day.addingTimeInterval(Double($0) * 180))
            }
        )
    }
}

/// Eight bags, each three frames on one day plus two more four hundred days
/// away with no feature vectors to attach them — so every bag is a union of
/// strangers and the far pair is lifted out as a minted part. The far pair of
/// bag 0 is scored far below the roll's own fifth percentile, which is what
/// gets its minted part refused rather than trimmed: a two-frame part cannot
/// lose both its frames and remain a post.
private func rpSplitRoll() -> RankingResult {
    var assets: [AssetRecord] = []
    var clusters: [ClusterCandidate] = []
    var candidates: [PostCandidate] = []
    var aesthetics: [String: Double] = [:]
    for bag in 0..<8 {
        let near = rpDate(2015 + bag, 3, 4, 12)
        let far = near.addingTimeInterval(400 * 86_400)
        var frames = (0..<3).map {
            rpAsset("b\(bag)-near-\($0)", near.addingTimeInterval(Double($0) * 300))
        }
        let farFrames = (0..<2).map {
            rpAsset("b\(bag)-far-\($0)", far.addingTimeInterval(Double($0) * 300))
        }
        frames.append(contentsOf: farFrames)
        for frame in frames { aesthetics[frame.stableID] = bag < 3 ? 0.60 : 0.80 }
        if bag == 0 {
            for frame in farFrames { aesthetics[frame.stableID] = 0.02 }
        }
        assets.append(contentsOf: frames)
        let cluster = ClusterCandidate(
            id: "bag-\(bag)",
            assetIDs: frames.map(\.stableID),
            lens: .season,
            confidence: 0.9,
            features: ClusterFeatures(span: 400 * 86_400),
            cohesionScore: 0.9
        )
        clusters.append(cluster)
        candidates.append(rpCandidate("bag-\(bag)", cluster: cluster, assets: frames))
    }
    let signals = Dictionary(uniqueKeysWithValues: assets.map {
        (
            $0.stableID,
            VisionSignals(
                assetID: $0.stableID,
                aestheticScore: aesthetics[$0.stableID] ?? 0.8,
                sceneLabels: [SceneLabel("outdoor", confidence: 0.85)]
            )
        )
    })
    let prepared = try! PostMaterializer.prepare(
        candidates: candidates,
        tracks: [rpTrack()]
    )
    var configuration = TuningConfiguration.default
    configuration.openingCount = 3
    configuration.maximumFeedPosts = 40
    configuration.maximumHeroFraction = 0.9
    return FeedRanker.rank(
        prepared,
        context: RankingContext(
            assets: assets,
            signals: signals,
            clusters: clusters,
            referenceDate: rpDate(2026, 1, 1, 12),
            deviceTimeZone: .gmt,
            configuration: configuration
        )
    )
}
