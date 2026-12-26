import Foundation
import Testing
@testable import ReplayCore

/// The attach bar is a property of the library, and a foreign day is a fact.
///
/// A typed subject distance of 0.90 can be satisfied by coincidence between unrelated
/// photographs, welding two occasions into one post, and a dominant-share test passes a
/// nine-plus-three split. So the distance is read off the library's own cross-day
/// distribution at a stated rarity, and a component that shares no capture day with the
/// dominant one is its own telling whatever its share.
@Suite
struct CoherenceRollBarTests {
    /// The bar is the rarity quantile of the library's cross-day pairs. Same-day pairs here
    /// are 0.02 apart while cross-day pairs are √2 or, for one blob, 0.60, so only a sampler
    /// that skips same-day pairs lands at 0.60.
    @Test
    func theBarIsReadOffCrossDayPairsAndNotSameDayOnes() {
        let frames = rbLibrary()
        let bar = PostCoherence.attachDistanceBar(frames: frames, rarity: 0.01)
        let measured = try! #require(bar)
        // The blob is the only cross-day population under √2 and owns the 1% tail.
        #expect(measured > 0.5)
        #expect(measured < 0.7)
        // Same-day distances are far tighter and must not be in the population.
        #expect(measured > 0.1)
    }

    /// Two captures of one app's screen are nearly one picture. In a library full of them
    /// the photographs still say what is alike.
    @Test
    func aLibraryFullOfScreensIsMeasuredByItsPhotographs() throws {
        func bar(screens: Int) -> Double? {
            var assets: [AssetRecord] = []
            var signals: [String: VisionSignals] = [:]
            var state: UInt64 = 7
            func number() -> Double {
                state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
                return Double(state >> 33) / Double(1 << 31) - 0.5
            }
            for at in 0..<(160 + screens) {
                let asset = AssetRecord(
                    stableID: "a\(at)",
                    creationDate: rbDate(2024, 1, 1).addingTimeInterval(Double(at) * 90_000),
                    mediaType: .photo, pixelWidth: 1_170, pixelHeight: 2_532,
                    isScreenshot: at >= 160
                )
                let look = (0..<64).map { at >= 160 ? ($0 == 0 ? 1.0 : 0) : number() }
                let length = sqrt(look.reduce(0) { $0 + $1 * $1 })
                assets.append(asset)
                signals[asset.stableID] = VisionSignals(
                    assetID: asset.stableID, aestheticScore: 0,
                    featureVector: look.map { $0 / length }
                )
            }
            var configuration = TuningConfiguration.default
            configuration.coherenceAttachRarity = 0.01
            configuration.coherenceAttachDistance = 0.9
            return FeedRanker.measuredAttachBar(context: RankingContext(
                assets: assets, signals: signals, clusters: [],
                referenceDate: rbDate(2026, 1, 1), configuration: configuration
            ))
        }
        let photographs = try #require(bar(screens: 0))
        #expect(photographs > 0.1)
        #expect(bar(screens: 320) == photographs)
    }

    /// A tighter rarity must never return a looser distance.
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

    /// Runs are compared parse for parse, so the sampler may add no difference of its own.
    @Test
    func theSamplerIsDeterministic() {
        let frames = rbLibrary()
        let first = PostCoherence.attachDistanceBar(frames: frames, rarity: 0.01)
        let second = PostCoherence.attachDistanceBar(frames: frames, rarity: 0.01)
        #expect(first == second)
    }

    /// Too thin a library says so and the caller keeps its constant: six frames cannot
    /// support a 1% quantile.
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
        // A library shot on one day has no cross-day pair.
        let oneDay = (0..<400).map { index in
            PostCoherence.Frame(
                dayKey: "2025-01-01",
                date: rbDate(2025, 1, 1),
                vector: rbBasis(index, dimension: 400)
            )
        }
        #expect(PostCoherence.attachDistanceBar(frames: oneDay, rarity: 0.01) == nil)
    }

    /// The harness's synthetic libraries use three-dimensional vectors whose whole
    /// cross-day range is under 0.84. A 1% quantile there would replace the 0.90 rule
    /// rather than sharpen it, so the measurement declines.
    @Test
    func aLibraryWhereTheConstantIsNotATailBarKeepsTheConstant() {
        // Every frame within 0.02 of the origin, far below any constant in the relation.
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
        // And on a library where the constant is a tail bar, it speaks.
        #expect(
            PostCoherence.attachDistanceBar(
                frames: rbLibrary(), rarity: 0.01, replacing: 0.90
            ) != nil
        )
    }

    /// Nine frames of one day, three of a day five days later, and one cross-occasion pair
    /// alike enough for the constant but not for the measured bar. Both halves are asserted,
    /// since either alone leaves the post shipping.
    @Test
    func theForeignOccasionIsInvisibleToProportionAndVisibleToTheDay() {
        let frames = rbGreatAmericaShape()
        let atConstant = PostCoherence.attachComponents(
            frames: frames, attachHours: 8, attachDistance: 0.90
        )
        // One component: the coincidental link welds the two occasions.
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
        // The proportion test still passes it (75% dominant, no lone frame), which is why the
        // day clause exists.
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

    /// The day clause decides on size, never on share, and never on a lone frame, which
    /// stays with its anchor.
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

    /// A component that shares a day with the dominant one is not foreign, however far apart
    /// they look.
    @Test
    func aComponentSharingACaptureDayIsNeverLifted() {
        // Two islands eleven hours apart on one local day, nothing visual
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

/// The same two mechanisms through the ranker, which has ways to skip a post before the
/// relation is consulted.
@Suite(.serialized)
struct CoherenceRollBarRankingTests {
    /// A twelve-frame post of two occasions ships as one while the bar is a constant and as
    /// two once it is read off the library. The library's own 1% quantile is 0.60 and the
    /// coincidental link sits at 0.88.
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
        // No frame leaves the feed: this reshapes and does not delete.
        #expect(
            Set(measured.flatMap(\.orderedAssetIDs)) == Set(rbPostIDs)
        )
        // The lifted part is the foreign day, not an arbitrary three frames.
        let part = try #require(
            measured.first { $0.orderedAssetIDs.count == 3 }
        )
        #expect(part.orderedAssetIDs.allSatisfy { $0.hasPrefix("concert") })
    }

    /// The leftover bag binds on a place, not a calendar. Of three thin posts in one month,
    /// those in one place cell are bagged; one that is elsewhere, looks unlike and is about
    /// nothing else stays as it was.
    @Test
    func aThinPostThatSharesOnlyTheMonthIsNotBagged() throws {
        func run(
            thirdIsElsewhere: Bool, worth: [Double] = [], ofABaby: Set<Int> = []
        ) throws -> [PostSpec] {
            var worthByID: [String: Double] = [:]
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
                        // Twenty minutes apart: a pair inside one sitting would be refused by the publication
                        // gate, and this test is about where a thin post is gathered.
                        creationDate: rbDate(2024, 6, day)
                            .addingTimeInterval(Double(frame) * 1_200)
                    )
                    asset.coordinate = elsewhere
                        ? Coordinate(latitude: 64.13, longitude: -21.90)
                        : Coordinate(latitude: 37.40, longitude: -122.10)
                    assets.append(asset)
                    frames.append(asset)
                    if !worth.isEmpty { worthByID[asset.stableID] = worth[post] }
                    signals[asset.stableID] = VisionSignals(
                        assetID: asset.stableID,
                        aestheticScore: 0.8,
                        sceneLabels: [SceneLabel("outdoor", confidence: 0.85)]
                            + (ofABaby.contains(post) ? [SceneLabel("baby", confidence: 0.8)] : []),
                        // Orthogonal, so look never binds these.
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
                var candidate = rbCandidate("thin\(post)", cluster: cluster, assets: frames)
                candidate.eventIDs = ["event\(post)"]
                candidates.append(candidate)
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
                    configuration: configuration,
                    worthByID: worthByID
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
        // Four frames: the third post shared only the calendar and was left where it was.
        #expect(partial.first?.orderedAssetIDs.count == 4)
        #expect(
            split.contains {
                !$0.provenance.clusterID.contains(":merged")
                    && $0.orderedAssetIDs.allSatisfy { $0.hasPrefix("thin2-") }
            }
        )
        // And nothing was dropped for failing to bind.
        #expect(split.flatMap(\.orderedAssetIDs).count == 6)

        // Once the app knows what a picture is worth, the bag is asked what it is
        // about. Three days with nobody in them share only the place, so they part, and
        // the one the bag was built on is the post it was before.
        let parted = try run(thirdIsElsewhere: false, worth: [0.7, 0.8, 0.7])
        #expect(parted.map(\.orderedAssetIDs.count) == [2, 2, 2])
        let itself = parted.filter { !$0.provenance.clusterID.contains(":merged") }
        #expect(itself.count == 1)
        #expect(itself.first?.orderedAssetIDs.allSatisfy { $0.hasPrefix("thin1-") } == true)
        #expect(itself.first?.provenance.eventIDs == ["event1"])
        #expect(parted.filter { $0.provenance.eventIDs?.contains("event1") == true }.count == 1)

        // Each of them had a post before the month was gathered, so each has one again,
        // though neither is a picture that would be lifted out of any other page.
        let plain = try run(thirdIsElsewhere: false, worth: [0.5, 0.8, 0.5])
        #expect(plain.map(\.orderedAssetIDs.count) == [2, 2, 2])

        // Two of the days are about one baby. What stays is more than any post the bag
        // was built on, so it stays a telling of the month.
        let together = try run(
            thirdIsElsewhere: false, worth: [0.8, 0.8, 0.7], ofABaby: [0, 1]
        )
        #expect(together.contains {
            $0.provenance.clusterID.hasSuffix(":merged") && $0.orderedAssetIDs.count == 4
        })
    }
}

// MARK: - fixtures

/// A library with a known cross-day distribution:
///
///  * 200 frames, one per day, mutually √2 apart;
///  * each with a same-day sibling 0.02 away, which counted would drag the 1% quantile
///    to 0.02;
///  * a 70-frame blob, each on its own day, mutually 0.60 apart: 2.2% of the cross-day
///    pairs, so it alone owns the 1% tail.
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

/// Nine frames of July 4, three of July 9 and one cross pair at 0.88, under the typed
/// constant and over the bar this library would measure.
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
        // The first concert frame sits 0.88 from one park frame.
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

/// 470 frames whose 1% cross-day quantile is 0.60, plus the twelve of the post under
/// test. The filler belongs to no candidate: the bar is a fact about the library.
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
