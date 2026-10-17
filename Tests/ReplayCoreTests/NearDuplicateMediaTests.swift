import Foundation
import Testing
@testable import ReplayCore

/// THE DEFECT HE READ OFF HIS OWN PHONE: *"I saw the exact same pictures
/// twice."*
///
/// Measured on the 178-post device queue: 27 pairs of frames sitting in
/// DIFFERENT posts at cosine > 0.92 within 48 hours of each other — one of
/// them an identical photograph (cosine 1.000, a duplicate save carrying a
/// different asset id) shipped in two posts, three "baby" posts sharing
/// near-identical frames, a hero shot reappearing inside a day dump, three
/// concert posts sharing frames.
///
/// Every existing guard walks past this class:
/// `duplicate-media-recipe` compares exact asset-id SETS, `feed-asset-use-limit`
/// counts exact ids, and `semantic-event-cooldown` compares LABELS — it fired
/// eight times on his whole feed. The fixtures below therefore give the two
/// posts DISJOINT scene labels on purpose: the point is that nothing in the
/// label vocabulary can see the repeat, and only the pictures can.
@Suite(.serialized)
struct NearDuplicateMediaTests {
    /// The pair that shipped as posts 71 and 152: one photograph, two posts.
    /// Two candidates whose OPENERS are the same picture minutes apart may not
    /// both ship it — the cover is the frame the reader cannot miss.
    @Test
    func twoPostsMayNotBothOpenOnTheSamePicture() throws {
        let noon = ndDate(2024, 6, 12)
        let shared = ndVector(seed: 1)

        let first = ndPost(
            id: "left",
            cluster: "outing:event-left",
            start: noon,
            vectors: [shared, ndVector(seed: 11), ndVector(seed: 12),
                      ndVector(seed: 13), ndVector(seed: 14)],
            labels: ["harbour"]
        )
        // Three minutes later, a different file of the same photograph.
        let second = ndPost(
            id: "right",
            cluster: "outing:event-right",
            start: noon.addingTimeInterval(180),
            vectors: [shared, ndVector(seed: 21), ndVector(seed: 22),
                      ndVector(seed: 23), ndVector(seed: 24)],
            labels: ["bookshelf"]
        )

        let ranked = try ndRank([first, second])

        #expect(ranked.posts.count == 1, "both tellings of one picture shipped")
        let refused = ranked.explanations.flatMap(\.rejectedReasons)
        #expect(
            refused.contains("near-duplicate-media"),
            "the refusal was not explained as a near-duplicate: \(refused)"
        )
        #expect(ndCrossPostNearDuplicatePairs(ranked, posts: [first, second]) == 0)
    }

    /// THE ARM THAT DOES THE MEASURED WORK. A cover that is merely SIMILAR to
    /// a shown frame is not evidence enough to kill a post — reading the cover
    /// at the fitted page bar cost nine `must` clusters — but a post whose
    /// DOMINANT SHARE of frames are pictures the feed already showed is a
    /// repeat whatever its cover is. Three of four frames is over
    /// `coherenceDominantShare`.
    @Test
    func aPostMadeMostlyOfShownPicturesIsRefused() throws {
        let noon = ndDate(2024, 6, 12)
        let shared = [ndVector(seed: 31), ndVector(seed: 32), ndVector(seed: 33)]

        let first = ndPost(
            id: "left",
            cluster: "outing:event-left",
            start: noon,
            vectors: [ndVector(seed: 10)] + shared,
            labels: ["harbour"]
        )
        // Its own cover, then three quarters of a post the feed already holds.
        let second = ndPost(
            id: "right",
            cluster: "outing:event-right",
            start: noon.addingTimeInterval(180),
            vectors: [ndVector(seed: 20)] + shared,
            labels: ["bookshelf"]
        )

        let ranked = try ndRank([first, second])
        #expect(ranked.posts.count == 1)
        #expect(
            ranked.explanations
                .flatMap(\.rejectedReasons)
                .contains("near-duplicate-media")
        )
    }

    /// COVERAGE IS PROTECTED. One shared rider frame inside an otherwise
    /// different post is not the feed repeating itself, and refusing the post
    /// over it would re-buy a measured loss — the frame-level lookalike spend
    /// cost 22 covered memories the first time it ran flat. Five frames, one of
    /// them a lookalike, is a fifth of a post.
    @Test
    func oneSharedRiderFrameDoesNotKillAPost() throws {
        let noon = ndDate(2024, 6, 12)
        let shared = ndVector(seed: 1)

        let first = ndPost(
            id: "left",
            cluster: "outing:event-left",
            start: noon,
            vectors: [ndVector(seed: 10), ndVector(seed: 11), shared,
                      ndVector(seed: 13), ndVector(seed: 14)],
            labels: ["harbour"]
        )
        let second = ndPost(
            id: "right",
            cluster: "outing:event-right",
            start: noon.addingTimeInterval(180),
            vectors: [ndVector(seed: 20), ndVector(seed: 21), shared,
                      ndVector(seed: 23), ndVector(seed: 24)],
            labels: ["bookshelf"]
        )

        let ranked = try ndRank([first, second])
        #expect(
            ranked.posts.count == 2,
            "a single shared rider frame killed a whole post"
        )
    }

    /// CHAPTER SIBLINGS OF ONE OCCASION LEGITIMATELY SHARE VISUAL TERRITORY.
    /// `…:story-ch0` and `…:story-ch1` are two beats of one evening, cut apart
    /// by the generator on purpose; they are already exempt from
    /// `adjacent-same-lens`, `adjacent-same-event`, `semantic-event-cooldown`
    /// and the `occasion-already-told` spend, and this rule joins that list.
    @Test
    func storySiblingsMayShareTheirPictures() throws {
        let noon = ndDate(2024, 6, 12)
        let shared = ndVector(seed: 1)

        let first = ndPost(
            id: "chapter-one",
            cluster: "outing:event-evening:story-ch0",
            start: noon,
            vectors: [shared, ndVector(seed: 11), ndVector(seed: 12),
                      ndVector(seed: 13), ndVector(seed: 14)],
            labels: ["harbour"]
        )
        let second = ndPost(
            id: "chapter-two",
            cluster: "outing:event-evening:story-ch1",
            start: noon.addingTimeInterval(180),
            vectors: [shared, ndVector(seed: 21), ndVector(seed: 22),
                      ndVector(seed: 23), ndVector(seed: 24)],
            labels: ["bookshelf"]
        )

        let ranked = try ndRank([first, second])
        #expect(
            ranked.posts.count == 2,
            "two chapters of one occasion refused each other"
        )
    }

    /// The retained queue is the other half of the wall: a rerun ranks fresh
    /// candidates against posts the reader already holds, and a picture already
    /// sitting in the queue is exactly as shown as one picked this pass.
    @Test
    func aRetainedQueuePostSpendsItsPictureToo() throws {
        let noon = ndDate(2024, 6, 12)
        let shared = ndVector(seed: 1)

        let first = ndPost(
            id: "left",
            cluster: "outing:event-left",
            start: noon,
            vectors: [shared, ndVector(seed: 11), ndVector(seed: 12),
                      ndVector(seed: 13), ndVector(seed: 14)],
            labels: ["harbour"]
        )
        let second = ndPost(
            id: "right",
            cluster: "outing:event-right",
            start: noon.addingTimeInterval(180),
            vectors: [shared, ndVector(seed: 21), ndVector(seed: 22),
                      ndVector(seed: 23), ndVector(seed: 24)],
            labels: ["bookshelf"]
        )

        // Rank the first alone, retain what it produced, then offer the
        // second against that queue.
        let opening = try ndRank([first])
        #expect(opening.posts.count == 1)
        var state = FeedState()
        state.queue = opening.posts

        let ranked = try ndRank([first, second], feedState: state)
        #expect(
            ranked.posts.isEmpty,
            "a picture the queue already holds shipped a second time"
        )
    }
}

// MARK: - fixtures

private struct NDPost {
    var id: String
    var cluster: String
    var assets: [AssetRecord]
    var signals: [String: VisionSignals]
    var candidate: PostCandidate
    var clusterCandidate: ClusterCandidate
}

private func ndPost(
    id: String,
    cluster: String,
    start: Date,
    vectors: [[Double]],
    labels: [String]
) -> NDPost {
    // Ninety seconds apart so every frame sits in one local day and one
    // capture afternoon: `splitIncoherentPosts` sees one component and
    // `mergeThinMonthTellings` never reaches a five-frame post.
    let assets = vectors.indices.map {
        AssetRecord(
            stableID: "\(id)-\($0)",
            creationDate: start.addingTimeInterval(Double($0) * 90)
        )
    }
    let signals = Dictionary(uniqueKeysWithValues: assets.indices.map { index in
        (
            assets[index].stableID,
            VisionSignals(
                assetID: assets[index].stableID,
                aestheticScore: 0.8,
                sceneLabels: labels.map { SceneLabel($0, confidence: 0.85) },
                featureVector: vectors[index]
            )
        )
    })
    let clusterCandidate = ClusterCandidate(
        id: cluster,
        assetIDs: assets.map(\.stableID),
        lens: .outing,
        confidence: 0.9,
        features: ClusterFeatures(
            span: assets.last!.creationDate.timeIntervalSince(assets[0].creationDate)
        ),
        cohesionScore: 0.9
    )
    return NDPost(
        id: id,
        cluster: cluster,
        assets: assets,
        signals: signals,
        candidate: ndCandidate(id, cluster: clusterCandidate, assets: assets, labels: labels),
        clusterCandidate: clusterCandidate
    )
}

private func ndRank(
    _ posts: [NDPost],
    feedState: FeedState = FeedState()
) throws -> RankingResult {
    let assets = posts.flatMap(\.assets)
    var signals: [String: VisionSignals] = [:]
    for post in posts { signals.merge(post.signals) { lhs, _ in lhs } }
    let prepared = try PostMaterializer.prepare(
        candidates: posts.map(\.candidate),
        tracks: [ndTrack()]
    )
    var configuration = TuningConfiguration.default
    // No opening beam: the greedy loop is the path under test, and a designed
    // opening would pick both posts for diversity before the wall is asked.
    configuration.openingCount = 0
    configuration.maximumFeedPosts = 40
    configuration.maximumHeroFraction = 0.9
    return FeedRanker.rank(
        prepared,
        context: RankingContext(
            assets: assets,
            signals: signals,
            clusters: posts.map(\.clusterCandidate),
            feedState: feedState,
            referenceDate: ndDate(2026, 1, 1),
            configuration: configuration
        )
    )
}

/// The measurement the defect was counted with, run over what shipped: pairs of
/// frames in DIFFERENT posts inside the lookalike radius and the occasion's own
/// clock reach.
private func ndCrossPostNearDuplicatePairs(
    _ ranked: RankingResult,
    posts: [NDPost]
) -> Int {
    var signals: [String: VisionSignals] = [:]
    var assets: [String: AssetRecord] = [:]
    for post in posts {
        signals.merge(post.signals) { lhs, _ in lhs }
        for asset in post.assets { assets[asset.stableID] = asset }
    }
    let configuration = TuningConfiguration.default
    let bar = configuration.sameMomentPageDistance
    let window = configuration.coherenceAttachHours * 3_600
    var found = 0
    for left in ranked.posts.indices {
        for right in (left + 1)..<ranked.posts.count {
            for lhs in ranked.posts[left].orderedAssetIDs {
                for rhs in ranked.posts[right].orderedAssetIDs {
                    guard let lv = signals[lhs]?.featureVector,
                          let rv = signals[rhs]?.featureVector,
                          let la = assets[lhs], let ra = assets[rhs],
                          abs(la.creationDate.timeIntervalSince(ra.creationDate))
                            <= window,
                          let distance = ReplayMath.vectorDistance(lv, rv),
                          distance < bar
                    else { continue }
                    found += 1
                }
            }
        }
    }
    return found
}

/// A deterministic unit vector wide enough for the distance code to trust it
/// (`>= 16` dimensions everywhere in the pipeline).
private func ndVector(seed: Int) -> [Double] {
    var state = UInt64(seed &* 2_654_435_761 &+ 1)
    var raw: [Double] = []
    for _ in 0..<32 {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        raw.append(Double(state >> 11) / Double(UInt64(1) << 53) - 0.5)
    }
    let norm = (raw.reduce(0) { $0 + $1 * $1 }).squareRoot()
    return raw.map { $0 / norm }
}

private func ndDate(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 12) -> Date {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .gmt
    return calendar.date(
        from: DateComponents(year: year, month: month, day: day, hour: hour)
    )!
}

private func ndCandidate(
    _ id: String,
    cluster: ClusterCandidate,
    assets: [AssetRecord],
    labels: [String]
) -> PostCandidate {
    let start = assets.map(\.creationDate).min()!
    let end = assets.map(\.creationDate).max()!
    return PostCandidate(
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
            startDate: start,
            endDate: end,
            season: .summer,
            labels: labels,
            assetCount: assets.count
        ),
        musicMood: MusicMoodVector(energy: 0.5, valence: 0.5, warmth: 0.5, night: 0),
        cohesionScore: 0.9,
        noveltySeed: ReplayMath.stableSeed(id)
    )
}

private func ndTrack() -> MusicTrack {
    MusicTrack(
        id: "near-duplicate-track",
        filename: "near-duplicate.m4a",
        moodTags: ["warm"],
        bpm: 100,
        energy: 0.5,
        valence: 0.5,
        loopable: true,
        license: "generated"
    )
}
