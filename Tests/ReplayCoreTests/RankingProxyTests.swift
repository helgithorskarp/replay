import Foundation
import Testing

@testable import ReplayCore

/// Four places where ranking could read a proxy that no longer stands for what it judges:
///
///  * depth counting frames when it means a day that happened;
///  * depth mapped through a fixed ten-frame ramp, so shallow libraries have no deep posts;
///  * the opening picked by how many posts can follow it, with quality as a tiebreak;
///  * a post the publication verdict refused still reported as minted.
@Suite("Ranking proxies")
struct RankingProxyTests {

    // MARK: - 1. depth is a day, not a frame count

    /// A twelve-frame catalogue of one pet drawn from twelve months is not as deep as a
    /// twelve-frame afternoon. A rollup's depth is one frame per day.
    @Test("A multi-year rollup is shallower than an afternoon of the same size")
    func rollupScoresShallowerThanAnAfternoonOfEqualFrameCount() throws {
        let afternoon = (0..<10).map {
            rpAsset("afternoon-\($0)", rpDate(2023, 6, 10, 12).addingTimeInterval(Double($0) * 240))
        }
        // One frame a month for ten months.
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

    /// A fixed ramp (`(depth - 1) / 9`) keeps every post of a library whose deepest day is
    /// four frames below a third of the depth weight. Where a full telling sits is read off
    /// the library.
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

    /// The same four-frame day is ordinary in a library with thirty-frame days.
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

    /// The ladder's top is a percentile of the library's own depths, so it reads the same at
    /// 300 candidates and at 15,000.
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

    /// A lone photograph earns nothing from depth, ever. Libraries are bottom-heavy, so a
    /// midrank percentile would give single-frame posts half their group's mass.
    @Test("The shallowest posts a roll holds earn no depth at all")
    func theShallowestPostEarnsNoDepth() throws {
        let ranked = rpRank(groups: rpLadder(sizes: [1, 2, 3, 4]))
        let shallowest = try #require(ranked.explanation(for: "g1")?.components["storyDepth"])
        #expect(shallowest == 0, "a one-frame post was paid \(shallowest) for depth")
    }

    /// A ramp with a discovered top rather than a percentile: in a bottom-heavy library a
    /// percentile pays a two-frame post most of the depth weight. A fuller story earns it,
    /// and libraries differ only in where "full" sits.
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

    /// Successor count answers one question, whether the feed can continue past an opening.
    /// Among openings that can, the composite score decides.
    @Test("Among openings the feed can continue past, the better one wins")
    func qualityLeadsAmongContinuableOpenings() {
        #expect(
            FeedRanker.compareOpeningFinalists(
                lhsScore: 9.0, lhsSuccessors: 12,
                rhsScore: 8.0, rhsSuccessors: 40
            ) == .before
        )
    }

    /// An opening nothing can follow ends the feed, so it loses to any that can continue.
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

    /// `mintedCandidates` lets a caller look up a post ranking cut, so a post the verdict
    /// declined may not appear in it.
    @Test("A minted part the verdict declined is not reported as minted")
    func aDeclinedMintedPartIsNotReportedUpward() throws {
        let ranked = rpSplitRoll()
        let shipped = Set(ranked.selectedCandidateIDs)
        let minted = ranked.mintedCandidates ?? []
        #expect(!minted.isEmpty, "the fixture must mint something to be worth anything")
        let declined = ranked.explanations.filter {
            $0.rejectedReasons.contains { $0.hasPrefix("publication-verdict.") }
        }
        // The verdict runs at the mint, so a part that would decline is never lifted: the
        // refusal shows in the coherence warning and its frames stay with the anchor.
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

/// Eight bags of three frames on one day plus two frames 400 days away with no feature
/// vectors, so the far pair is lifted as a minted part. Bag 0's pair is scored far below
/// the fifth percentile, so its part is refused rather than trimmed.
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
