import Foundation
import Testing
@testable import ReplayCore

/// THE BAR IS A PROPERTY OF THE LIBRARY, AND THE FOREIGN DAY IS A FACT.
///
/// Two defects the owner named on 0814 share one mechanism. His
/// *"California's Great America day"* shipped nine frames of a theme park and
/// three frames of a concert five days later under one headline, and neither
/// half of the grouping rule could see it:
///
///  * the SUBJECT clause was a typed constant, 0.90, which on his roll is the
///    1.81st percentile of random cross-day pairs — 1.8% of any two unrelated
///    photographs satisfy it, so a twelve-frame post making twenty-seven
///    cross-day pairs was welded into one component by coincidence roughly two
///    times in five. His was: the two links that bridged five days measured
///    0.892 and 0.888;
///  * and the PROPORTION test that decides whether a post is a bag reads 75%
///    dominant with no lone frame on a nine-plus-three split, which is
///    coherent by that predicate and wrong by eye.
///
/// So the distance is now measured off the reader's own cross-day distribution
/// at a stated rarity, and a component that shares no capture day with the
/// dominant one is its own telling whatever its share.
@Suite
struct CoherenceRollBarTests {
    /// The bar is the rarity quantile of the library's own CROSS-DAY pairs.
    ///
    /// The library below is built so the two answers are far apart and only
    /// one of them can be right: same-day pairs are near-identical (0.02
    /// apart) while cross-day pairs are either far (√2) or, for one blob of
    /// frames, 0.60. If the sampler counted same-day pairs the bar would come
    /// back near 0.02; reading only cross-day pairs it lands at 0.60.
    @Test
    func theBarIsReadOffCrossDayPairsAndNotSameDayOnes() {
        let frames = rbLibrary()
        let bar = PostCoherence.attachDistanceBar(frames: frames, rarity: 0.01)
        let measured = try! #require(bar)
        // The blob is the only cross-day population under √2, and it is wide
        // enough to own the 1% tail.
        #expect(measured > 0.5)
        #expect(measured < 0.7)
        // And nothing like the same-day distances, which are two orders of
        // magnitude tighter and must never have been in the population.
        #expect(measured > 0.1)
    }

    /// A rarity is a claim about evidence, so a tighter rarity must never
    /// return a LOOSER distance. Monotonicity is the property that makes the
    /// knob mean anything at all.
    @Test
    func aTighterRarityNeverReturnsALooserBar() {
        let frames = rbLibrary()
        let loose = try! #require(
            PostCoherence.attachDistanceBar(frames: frames, rarity: 0.05)
        )
        let tight = try! #require(
            PostCoherence.attachDistanceBar(frames: frames, rarity: 0.01)
        )
        #expect(tight <= loose)
    }

    /// The feed is compared parse-for-parse between runs, so the sampler may
    /// not introduce a difference of its own.
    @Test
    func theSamplerIsDeterministic() {
        let frames = rbLibrary()
        let first = PostCoherence.attachDistanceBar(frames: frames, rarity: 0.01)
        let second = PostCoherence.attachDistanceBar(frames: frames, rarity: 0.01)
        #expect(first == second)
    }

    /// A LIBRARY TOO THIN TO SAY MUST SAY SO, and the caller keeps its
    /// constant. Six frames cannot support a 1% quantile, and inventing one
    /// from them would let a brand-new roll's first eight photographs decide
    /// how the whole feed groups.
    @Test
    func aThinLibraryRefusesToGuess() {
        let frames = (0..<6).map { index in
            PostCoherence.Frame(
                dayKey: String(format: "2025-01-%02d", index + 1),
                date: rbDate(2025, 1, index + 1),
                vector: rbBasis(index, dimension: 8)
            )
        }
        #expect(PostCoherence.attachDistanceBar(frames: frames, rarity: 0.01) == nil)
        // A roll shot entirely on one day has no cross-day pair at all.
        let oneDay = (0..<400).map { index in
            PostCoherence.Frame(
                dayKey: "2025-01-01",
                date: rbDate(2025, 1, 1),
                vector: rbBasis(index, dimension: 400)
            )
        }
        #expect(PostCoherence.attachDistanceBar(frames: oneDay, rarity: 0.01) == nil)
    }

    /// A SPACE WHERE THE CONSTANT WAS NEVER A BAR KEEPS THE CONSTANT.
    ///
    /// The evaluation harness's synthetic libraries carry three-dimensional
    /// stand-in vectors whose whole cross-day range sits under 0.84 — every
    /// pair satisfies a 0.90 clause and the coherence pass has never fired on
    /// them. Reading a 1% quantile there does not sharpen that bar, it replaces
    /// the rule, so the measurement declines and says so.
    @Test
    func aLibraryWhereTheConstantIsNotATailBarKeepsTheConstant() {
        // Every frame within 0.02 of the origin: the median cross-day distance
        // is far below any constant the relation ships with.
        let frames = (0..<400).map { index -> PostCoherence.Frame in
            let date = rbDate(2020, 1, 1).addingTimeInterval(Double(index) * 86_400)
            var vector = Array(repeating: 0.0, count: 8)
            vector[index % 8] = 0.01 + 0.0001 * Double(index)
            return PostCoherence.Frame(
                dayKey: rbDayKey(date), date: date, vector: vector
            )
        }
        // Asked without a constant to port, it answers — the arithmetic works.
        #expect(PostCoherence.attachDistanceBar(frames: frames, rarity: 0.01) != nil)
        // Asked to replace 0.90 in that space, it refuses.
        #expect(
            PostCoherence.attachDistanceBar(
                frames: frames, rarity: 0.01, replacing: 0.90
            ) == nil
        )
        // And on a library where the constant IS a tail bar, it speaks.
        #expect(
            PostCoherence.attachDistanceBar(
                frames: rbLibrary(), rarity: 0.01, replacing: 0.90
            ) != nil
        )
    }

    /// HIS POST, AS A RELATION. Nine frames of one day, three of a day five
    /// days later, and one cross-occasion pair that looks alike enough to
    /// satisfy the old constant and not the measured bar.
    ///
    /// Both halves of the fix are asserted here because either one alone
    /// leaves the post shipping: at the constant there is nothing to lift, and
    /// at the measured bar the proportion test still passes the post.
    @Test
    func theForeignOccasionIsInvisibleToProportionAndVisibleToTheDay() {
        let frames = rbGreatAmericaShape()
        let atConstant = PostCoherence.attachComponents(
            frames: frames, attachHours: 8, attachDistance: 0.90
        )
        // ONE component: the coincidental link welds the two occasions.
        #expect(atConstant.count == 1)
        #expect(
            PostCoherence.dayDisjointParts(
                components: atConstant, frames: frames, minimumPart: 2
            ).isEmpty
        )

        let atMeasured = PostCoherence.attachComponents(
            frames: frames, attachHours: 8, attachDistance: 0.60
        )
        #expect(atMeasured.map(\.count) == [9, 3])
        // AND THE PROPORTION TEST STILL PASSES IT — 75% dominant, no lone
        // frame. This is the assertion that justifies the second clause.
        #expect(
            !PostCoherence.isUnionOfStrangers(
                components: atMeasured, frameCount: frames.count, dominantShare: 0.70
            )
        )
        let lifted = PostCoherence.dayDisjointParts(
            components: atMeasured, frames: frames, minimumPart: 2
        )
        #expect(lifted.count == 1)
        #expect(lifted.first?.count == 3)
    }

    /// The day clause convicts on SIZE, never on share, and never on a lone
    /// frame — a single stranger is the residue arm's business and stays with
    /// its anchor rather than becoming a one-frame post.
    @Test
    func aLoneForeignFrameIsNotLiftedByTheDayClause() {
        var frames = rbGreatAmericaShape()
        frames.removeLast(2)
        let components = PostCoherence.attachComponents(
            frames: frames, attachHours: 8, attachDistance: 0.60
        )
        #expect(components.map(\.count) == [9, 1])
        #expect(
            PostCoherence.dayDisjointParts(
                components: components, frames: frames, minimumPart: 2
            ).isEmpty
        )
    }

    /// A component that SHARES a day with the dominant one is not foreign,
    /// however far apart the two look. An evening that runs past midnight and
    /// back is the case, and splitting it would be the bug.
    @Test
    func aComponentSharingACaptureDayIsNeverLifted() {
        // Two islands eleven hours apart on ONE local day, nothing visual
        // between them: the temporal clause cannot bridge eleven hours, so
        // they are separate components — but they are the same day.
        let day = "2025-07-04"
        var frames: [PostCoherence.Frame] = []
        for index in 0..<4 {
            frames.append(
                PostCoherence.Frame(
                    dayKey: day,
                    date: rbDate(2025, 7, 4, hour: 8).addingTimeInterval(
                        Double(index) * 60
                    ),
                    vector: rbBasis(index, dimension: 32)
                )
            )
        }
        for index in 0..<3 {
            frames.append(
                PostCoherence.Frame(
                    dayKey: day,
                    date: rbDate(2025, 7, 4, hour: 22).addingTimeInterval(
                        Double(index) * 60
                    ),
                    vector: rbBasis(index + 16, dimension: 32)
                )
            )
        }
        // The relation attaches them anyway — same day is the first clause —
        // so the guard is asserted on the components a caller could construct.
        let split = [[0, 1, 2, 3], [4, 5, 6]]
        #expect(
            PostCoherence.dayDisjointParts(
                components: split, frames: frames, minimumPart: 2
            ).isEmpty
        )
    }
}

/// THE TWO MECHANISMS, THROUGH THE RANKER.
///
/// The relation tests above prove the arithmetic. These prove the feed acts on
/// it, and they are separate because the pass has three ways to walk past a
/// post before the relation is ever consulted.
@Suite(.serialized)
struct CoherenceRollBarRankingTests {
    /// A twelve-frame post of two occasions ships as one post while the bar is
    /// a constant, and as two the moment the bar is read off the library.
    ///
    /// The library underneath is engineered so its own 1% cross-day quantile is
    /// 0.60 — nothing in the test names that number, the pass measures it — and
    /// the coincidental cross-occasion link sits at 0.88, under the constant
    /// and over the measurement.
    @Test
    func aForeignOccasionLeavesThePostWhenTheBarIsReadOffTheLibrary() throws {
        func run(rarity: Double) throws -> [PostSpec] {
            let (assets, signals) = rbRankingLibrary()
            let cluster = ClusterCandidate(
                id: "outing:great-america",
                assetIDs: rbPostIDs,
                lens: .day,
                confidence: 0.9,
                features: ClusterFeatures(span: 5 * 86_400),
                cohesionScore: 0.9
            )
            let postAssets = rbPostIDs.compactMap { id in
                assets.first { $0.stableID == id }
            }
            let prepared = try PostMaterializer.prepare(
                candidates: [
                    rbCandidate("great-america", cluster: cluster, assets: postAssets)
                ],
                tracks: [rbTrack()]
            )
            var configuration = TuningConfiguration.default
            configuration.openingCount = 0
            configuration.maximumFeedPosts = 40
            configuration.maximumHeroFraction = 0.9
            configuration.coherenceAttachRarity = rarity
            return FeedRanker.rank(
                prepared,
                context: RankingContext(
                    assets: assets,
                    signals: signals,
                    clusters: [cluster],
                    referenceDate: rbDate(2026, 1, 1),
                    configuration: configuration
                )
            ).posts
        }

        // rarity 0 turns the measurement off and the typed 0.90 stands.
        let atConstant = try run(rarity: 0)
        #expect(atConstant.count == 1)
        #expect(atConstant.first?.orderedAssetIDs.count == 12)

        let measured = try run(rarity: 0.01)
        #expect(measured.count == 2)
        #expect(measured.map(\.orderedAssetIDs.count).sorted() == [3, 9])
        // NO FRAME LEAVES THE FEED. This is a re-shaping, and deletion here
        // was priced at four points of coverage.
        #expect(
            Set(measured.flatMap(\.orderedAssetIDs)) == Set(rbPostIDs)
        )
        // The lifted part is the foreign DAY, not an arbitrary three frames.
        let part = try #require(
            measured.first { $0.orderedAssetIDs.count == 3 }
        )
        #expect(part.orderedAssetIDs.allSatisfy { $0.hasPrefix("concert") })
    }

    /// THE LEFTOVER BAG BINDS ON A PLACE, NOT ON A CALENDAR.
    ///
    /// Three posts too thin to be a page, in one month, in a run. When all
    /// three sit in one place cell they are one bag. When the third is
    /// somewhere else, looks like nothing else and is about nothing else, it
    /// stays the post it was — the month alone may not gather it.
    @Test
    func aThinPostThatSharesOnlyTheMonthIsNotBagged() throws {
        func run(thirdIsElsewhere: Bool) throws -> [PostSpec] {
            var assets: [AssetRecord] = []
            var signals: [String: VisionSignals] = [:]
            var clusters: [ClusterCandidate] = []
            var candidates: [PostCandidate] = []
            for post in 0..<3 {
                let day = 3 + post * 5
                var frames: [AssetRecord] = []
                for frame in 0..<2 {
                    let elsewhere = thirdIsElsewhere && post == 2
                    var asset = AssetRecord(
                        stableID: "thin\(post)-\(frame)",
                        // Twenty minutes apart, not two: a pair inside one
                        // sitting is a twin pair to the publication gate now
                        // (wave G, G2), and this test is about where a thin
                        // post is GATHERED, not about whether it is a retake.
                        creationDate: rbDate(2024, 6, day)
                            .addingTimeInterval(Double(frame) * 1_200)
                    )
                    asset.coordinate = elsewhere
                        ? Coordinate(latitude: 64.13, longitude: -21.90)
                        : Coordinate(latitude: 37.40, longitude: -122.10)
                    assets.append(asset)
                    frames.append(asset)
                    signals[asset.stableID] = VisionSignals(
                        assetID: asset.stableID,
                        aestheticScore: 0.8,
                        sceneLabels: [SceneLabel("outdoor", confidence: 0.85)],
                        // Orthogonal: the look rung must never be what binds
                        // these, or the test proves nothing about the place.
                        featureVector: rbBasis(post * 4 + frame, dimension: 32)
                    )
                }
                let cluster = ClusterCandidate(
                    id: "day:2024-06-\(day)",
                    assetIDs: frames.map(\.stableID),
                    lens: .day,
                    confidence: 0.9,
                    features: ClusterFeatures(span: 120),
                    cohesionScore: 0.9
                )
                clusters.append(cluster)
                candidates.append(
                    rbCandidate("thin\(post)", cluster: cluster, assets: frames)
                )
            }
            var configuration = TuningConfiguration.default
            configuration.openingCount = 0
            configuration.maximumFeedPosts = 40
            configuration.maximumHeroFraction = 0.9
            let prepared = try PostMaterializer.prepare(
                candidates: candidates,
                tracks: [rbTrack()]
            )
            return FeedRanker.rank(
                prepared,
                context: RankingContext(
                    assets: assets,
                    signals: signals,
                    clusters: clusters,
                    referenceDate: rbDate(2026, 1, 1),
                    configuration: configuration
                )
            ).posts
        }

        let oneCell = try run(thirdIsElsewhere: false)
        let bagged = oneCell.filter { $0.provenance.clusterID.contains(":merged") }
        #expect(bagged.count == 1)
        #expect(bagged.first?.orderedAssetIDs.count == 6)

        let split = try run(thirdIsElsewhere: true)
        let partial = split.filter { $0.provenance.clusterID.contains(":merged") }
        #expect(partial.count == 1)
        // Four frames, not six: the third post shared the calendar and nothing
        // else, so it was left where it was.
        #expect(partial.first?.orderedAssetIDs.count == 4)
        #expect(
            split.contains {
                !$0.provenance.clusterID.contains(":merged")
                    && $0.orderedAssetIDs.allSatisfy { $0.hasPrefix("thin2-") }
            }
        )
        // And nothing was dropped for failing to bind.
        #expect(split.flatMap(\.orderedAssetIDs).count == 6)
    }
}

// MARK: - fixtures

/// A library whose cross-day distance distribution is known by construction:
///
///  * 200 frames, one per day, mutually √2 apart — the roll's "unrelated";
///  * each with a SAME-DAY sibling 0.02 away. Those 200 pairs are the trap:
///    counted, they would drag the 1% quantile to 0.02 and the subject clause
///    would attach nothing ever again;
///  * a 70-frame blob, every member on its own day, mutually 0.60 apart. It is
///    2.2% of the cross-day pairs, so it owns the 1% tail and nothing else can.
private func rbLibrary() -> [PostCoherence.Frame] {
    let dimension = 512
    let base = rbDate(2020, 1, 1)
    var frames: [PostCoherence.Frame] = []
    for index in 0..<200 {
        let date = base.addingTimeInterval(Double(index) * 86_400)
        frames.append(
            PostCoherence.Frame(
                dayKey: rbDayKey(date), date: date,
                vector: rbBasis(index, dimension: dimension)
            )
        )
        var sibling = rbBasis(index, dimension: dimension)
        sibling[256 + index] = 0.02
        frames.append(
            PostCoherence.Frame(
                dayKey: rbDayKey(date), date: date.addingTimeInterval(600),
                vector: sibling
            )
        )
    }
    // Distance between any two blob members is √(4 × 0.3²) = 0.60 exactly:
    // four coordinates differ, each by 0.3, and the shared coordinate cancels.
    for index in 0..<70 {
        let date = rbDate(2022, 1, 1).addingTimeInterval(Double(index) * 86_400)
        var vector = Array(repeating: 0.0, count: dimension)
        vector[511] = 1.0
        vector[300 + index] = 0.3
        vector[380 + index] = -0.3
        frames.append(
            PostCoherence.Frame(dayKey: rbDayKey(date), date: date, vector: vector)
        )
    }
    return frames
}

/// Nine frames of July 4 and three of July 9, plus one cross-occasion pair at
/// 0.88 — under the shipped constant, over a bar this library would measure.
private func rbGreatAmericaShape() -> [PostCoherence.Frame] {
    let dimension = 24
    var frames: [PostCoherence.Frame] = []
    for index in 0..<9 {
        frames.append(
            PostCoherence.Frame(
                dayKey: "2025-07-04",
                date: rbDate(2025, 7, 4, hour: 11).addingTimeInterval(
                    Double(index) * 300
                ),
                vector: rbBasis(index, dimension: dimension)
            )
        )
    }
    for index in 0..<3 {
        // The first concert frame sits 0.88 from one park frame — the
        // coincidence that bridged five days on his roll measured 0.888.
        var vector = Array(repeating: 0.0, count: dimension)
        if index == 0 {
            vector[0] = 1 - 0.88 * 0.88 / 2
            vector[12] = sqrt(1 - vector[0] * vector[0])
        } else {
            vector[12 + index] = 1
        }
        frames.append(
            PostCoherence.Frame(
                dayKey: "2025-07-09",
                date: rbDate(2025, 7, 9, hour: 20).addingTimeInterval(
                    Double(index) * 300
                ),
                vector: vector
            )
        )
    }
    return frames
}

/// The post's frames, named so an assertion can tell the two occasions apart.
private let rbPostIDs: [String] =
    (0..<9).map { "park-\($0)" } + (0..<3).map { "concert-\($0)" }

/// A library the measurement can read: 470 frames whose own 1% cross-day
/// quantile is 0.60, plus the twelve frames of the post under test. The filler
/// carries vision signals and belongs to no candidate — it is the LIBRARY, and
/// the bar is a fact about the library rather than about the feed.
private func rbRankingLibrary() -> ([AssetRecord], [String: VisionSignals]) {
    var assets: [AssetRecord] = []
    var signals: [String: VisionSignals] = [:]
    func add(_ id: String, _ date: Date, _ vector: [Double]) {
        let asset = AssetRecord(stableID: id, creationDate: date)
        assets.append(asset)
        signals[id] = VisionSignals(
            assetID: id,
            aestheticScore: 0.5,
            sceneLabels: [SceneLabel("outdoor", confidence: 0.6)],
            featureVector: vector
        )
    }
    for frame in rbLibrary().enumerated() {
        add("filler-\(frame.offset)", frame.element.date, frame.element.vector)
    }
    for (offset, frame) in rbGreatAmericaShape().enumerated() {
        var vector = Array(repeating: 0.0, count: 512)
        for (index, value) in frame.vector.enumerated() { vector[128 + index] = value }
        add(rbPostIDs[offset], frame.date, vector)
    }
    return (assets, signals)
}

private func rbCandidate(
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
            season: .summer,
            labels: ["outdoor"],
            assetCount: assets.count
        ),
        musicMood: MusicMoodVector(energy: 0.5, valence: 0.5, warmth: 0.5, night: 0),
        cohesionScore: 0.9,
        noveltySeed: ReplayMath.stableSeed(id)
    )
}

private func rbTrack() -> MusicTrack {
    MusicTrack(
        id: "roll-bar-track",
        filename: "rollbar.m4a",
        moodTags: ["warm"],
        bpm: 100,
        energy: 0.5,
        valence: 0.5,
        loopable: true,
        license: "generated"
    )
}

private func rbBasis(_ index: Int, dimension: Int) -> [Double] {
    var vector = Array(repeating: 0.0, count: dimension)
    vector[index % dimension] = 1
    return vector
}

private func rbDayKey(_ date: Date) -> String {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .gmt
    let parts = calendar.dateComponents([.year, .month, .day], from: date)
    return String(
        format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0
    )
}

private func rbDate(_ year: Int, _ month: Int, _ day: Int, hour: Int = 12) -> Date {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .gmt
    return calendar.date(
        from: DateComponents(year: year, month: month, day: day, hour: hour)
    )!
}
