import Foundation
import Testing
@testable import ReplayCore

/// A funeral is part of a life, and its post stays in the feed. Nobody is met by it.
@Suite("Hard days")
struct HardDaysTests {
    private func picture(_ words: [String: Double], faces: Int = 0) -> HardDays.Picture {
        HardDays.Picture(Self.signal("a", words, faces: faces))
    }

    static func signal(
        _ id: String, _ words: [String: Double], faces: Int = 0
    ) -> VisionSignals {
        VisionSignals(
            assetID: id, aestheticScore: 0.7,
            faceRects: Array(
                repeating: NormalizedRect(x: 0.4, y: 0.4, width: 0.2, height: 0.2), count: faces
            ),
            sceneLabels: words.sorted { $0.value > $1.value }
                .map { SceneLabel($0.key, confidence: $0.value) }
        )
    }

    private func isHard(_ pictures: [HardDays.Picture]) -> Bool { HardDays.isHard(pictures) }

    @Test func aFuneralAndAWardAreHardDays() {
        let flowers = picture(["flower": 0.84])
        let family = picture(["people": 0.89, "grave": 0.51])
        let wreaths = picture(["celebration": 0.45, "wreath": 0.45, "grave": 0.4])
        #expect(isHard([flowers, family, wreaths]))
        #expect(isHard([picture(["interior_room": 0.91, "hospital": 0.91])]))
        #expect(isHard([picture(["stretcher": 0.6]), picture(["outdoor": 0.9])]))
    }

    @Test func aBirthIsNot() {
        let ward = picture(["hospital": 0.7])
        let mother = picture(["people": 0.92, "hospital": 0.74], faces: 2)
        let child = picture(["people": 0.9, "baby": 0.9, "hospital": 0.73], faces: 1)
        #expect(!isHard([ward, mother, child]))
    }

    @Test func aDayAtWorkInAHospitalIsNot() {
        let friends = picture(["people": 0.8, "hospital": 0.6], faces: 3)
        let lunch = picture(["food": 0.9])
        #expect(!isHard([friends, friends, lunch]))
        #expect(isHard([friends, lunch, lunch]))
        #expect(isHard([friends, friends, picture(["hospital": 0.9])]))
    }

    @Test func whatOnlyLooksLikeOneIsNot() {
        let sea = picture(["beach": 0.9])
        #expect(!isHard([]))
        #expect(!isHard([sea, sea, sea, sea, picture(["grave": 0.8])]))
        #expect(!isHard([picture(["wreath": 0.9, "celebration": 0.9])]))
        #expect(!isHard([picture(["wheelchair": 0.9])]))
        #expect(!isHard([picture(["crutch": 0.9])]))
        #expect(!isHard([picture(["hospital": 0.2, "office_supplies": 0.3])]))
        #expect(!isHard([picture(["grave": 0.11, "rocks": 0.4])]))
    }

    /// Vision says "grave" of one take and only "flower" of the next.
    @Test func aPictureKnowsWhatWasTakenBesideIt() {
        let assets = ["grave": 0.0, "flowers": 1, "chapel": -50, "supper": 300]
        let days = HardDays(
            assets: Dictionary(uniqueKeysWithValues: assets.map {
                ($0.key, Self.asset($0.key, minutes: $0.value))
            }),
            signals: [
                "grave": Self.signal("grave", ["snow": 0.82, "grave": 0.23]),
                "flowers": Self.signal("flowers", ["snow": 0.77, "carnation": 0.51]),
                "chapel": Self.signal("chapel", ["door": 0.96]),
                "supper": Self.signal("supper", ["food": 0.9]),
            ]
        )
        #expect(days.isHard(Self.post("flowers")))
        #expect(days.isHard(Self.post("chapel")))
        #expect(!days.isHard(Self.post("supper")))
        #expect(!days.isHard(Self.post("not known")))
    }

    /// One old stone behind the church is not a visit to a grave, whatever the post
    /// shows of the hour: the couple and the guests, or the rings and the cake.
    @Test func aWeddingBesideAnOldChurchyardIsNot() {
        for count in [8, 20, 40] {
            var assets = ["stone": Self.asset("stone", minutes: 5.5)]
            var signals = ["stone": Self.signal("stone", ["grass": 0.8, "grave": 0.21])]
            for index in 0..<count {
                let id = "w\(index)"
                assets[id] = Self.asset(id, minutes: Double(index))
                signals[id] = index.isMultiple(of: 2)
                    ? Self.signal(id, ["people": 0.9, "wedding": 0.8], faces: 2)
                    : Self.signal(id, ["wedding_cake": 0.8])
            }
            let days = HardDays(assets: assets, signals: signals)
            let guests = stride(from: 0, to: count, by: 2).map { "w\($0)" }
            let table = stride(from: 1, to: count, by: 2).map { "w\($0)" }
            #expect(!days.isHard(Self.post(guests)), "\(count) pictures")
            #expect(!days.isHard(Self.post(table)), "\(count) pictures")
            #expect(!days.isHard(Self.post(guests + table)), "\(count) pictures")
        }
    }

    /// Vision names the grave in one of two takes, and six other pictures of the day
    /// are of something else.
    @Test func anotherTakeOfAGraveIsAGrave() {
        var assets = [
            "take": Self.asset("take", minutes: 0.03), "grave": Self.asset("grave", minutes: 0),
        ]
        var signals = [
            "take": Self.signal("take", ["snow": 0.8]),
            "grave": Self.signal("grave", ["snow": 0.8, "grave": 0.23]),
        ]
        for index in 1...6 {
            assets["\(index)"] = Self.asset("\(index)", minutes: Double(index))
            signals["\(index)"] = Self.signal("\(index)", ["snow": 0.8])
        }
        let days = HardDays(assets: assets, signals: signals)
        #expect(days.isHard(Self.post("take")))
        #expect(!days.isHard(Self.post("6")))
    }

    /// The post shows the take of which Vision says only "plant".
    @Test func theSongOfAGraveIsQuietWhicheverTakeIsShown() throws {
        func energies(_ words: [String: Double]) -> [Double] {
            var assets = [Self.asset("beside", minutes: 0.03)]
            var signals = ["beside": Self.signal("beside", words)]
            for index in 0..<6 {
                let id = "p\(index)"
                assets.append(Self.asset(id, minutes: Double(index) * 16))
                signals[id] = Self.signal(id, ["plant": 0.8], faces: index == 0 ? 0 : 1)
                signals[id]?.featureVector = (0..<32).map { $0 == index * 4 ? 0.8 : 0.1 }
            }
            let context = PostGenerationContext(
                assets: assets, signals: signals, configuration: .default
            )
            return PostCandidateGenerator.generate(
                cluster: ClusterCandidate(
                    id: "day:2023-11-14", assetIDs: (0..<6).map { "p\($0)" }, lens: .day,
                    confidence: 0.9, features: ClusterFeatures(), cohesionScore: 0.8
                ),
                context: context
            ).filter { $0.orderedAssetIDs.contains("p0") }.map(\.musicMood.energy)
        }
        let usual = energies(["plant": 0.8]), quiet = energies(["plant": 0.8, "grave": 0.23])
        #expect(!usual.isEmpty && usual.allSatisfy { $0 > 0.2 })
        #expect(!quiet.isEmpty && quiet.allSatisfy { $0 == 0 })
    }

    /// The better of two takes gets a post, and only of the other one does Vision say what
    /// it is of. That one was put aside before any post was made.
    @Test func aPictureTakenSecondsAfterAGraveGetsAQuietSong() throws {
        func song(ofTheOtherTake words: [String: Double]) throws -> Double {
            var assets: [AssetRecord] = [], signals: [String: VisionSignals] = [:]
            func add(_ id: String, minutes: Double, words: [String: Double], looks: Int, worth: Double) {
                assets.append(Self.asset(id, minutes: minutes))
                signals[id] = Self.signal(id, words)
                signals[id]?.aestheticScore = worth
                signals[id]?.featureVector = (0..<64).map { $0 == looks ? 1 : 0 }
            }
            for index in 0..<16 {
                add("p\(index)", minutes: Double(index) * 40 * 1_440,
                    words: index == 9 ? ["fireworks": 0.8, "concert": 0.8] : ["mountain": 0.9],
                    looks: index, worth: 0.8)
            }
            add("other", minutes: 9 * 40 * 1_440 + 0.15, words: words, looks: 9, worth: 0.5)
            let tracks = (0..<10).map { index in
                MusicTrack(
                    id: "\(index)", filename: "\(index).m4a", moodTags: ["warm"], bpm: 100,
                    energy: Double(index) / 10, valence: Double(index) / 10, loopable: true,
                    license: "generated"
                )
            }
            let queue = ReplayPipeline.run(ReplayPipelineInput(
                assets: assets, signals: signals,
                referenceDate: Self.asset("now", minutes: 1_000 * 1_440).creationDate,
                deviceTimeZone: .gmt, musicTracks: tracks, seed: 1
            )).state.queue
            #expect(!queue.contains { $0.orderedAssetIDs.contains("other") })
            let post = try #require(queue.first { $0.orderedAssetIDs == ["p9"] })
            return try #require(tracks.first { $0.id == post.trackID }).energy
        }
        #expect(try song(ofTheOtherTake: ["concert": 0.8]) > 0.5)
        #expect(try song(ofTheOtherTake: ["grave": 0.55]) < 0.3)
    }

    /// Two friends met an hour after the flowers were laid.
    @Test func somebodyInThePictureIsNotAGrave() {
        let days = HardDays(
            assets: [
                "grave": Self.asset("grave", minutes: 0),
                "friends": Self.asset("friends", minutes: 40),
            ],
            signals: [
                "grave": Self.signal("grave", ["grave": 0.8]),
                "friends": Self.signal("friends", ["people": 0.9], faces: 2),
            ]
        )
        #expect(days.isHard(Self.post("grave")))
        #expect(!days.isHard(Self.post("friends")))
    }

    /// A burial is mostly photographed by its people, and Vision sees nothing of it in
    /// them. The visit a year later, the song and the order all ask the same question.
    @Test func aBurialWithTheFamilyInItIsAHardDay() throws {
        for (graves, family, flowers) in [
            (1, 3, 1), (1, 4, 0), (1, 4, 1), (1, 5, 0), (2, 4, 3), (2, 7, 1), (3, 6, 4), (3, 10, 3),
        ] {
            let burial = Self.day(
                Array(repeating: (["grave": 0.8], 0), count: graves)
                    + Array(repeating: (["people": 0.9], 2), count: family)
                    + (0..<flowers).map { index in
                        ([["flower": 0.8], ["wreath": 0.8, "celebration": 0.8]][index % 2], 0)
                    },
                minutesApart: 4
            )
            let mix = "\(graves) graves, \(family) of the family, \(flowers) flowers"
            #expect(burial.days.isHard(burial.post), "\(mix)")
            #expect(try Self.opener(aYearAfter: burial) != "the day", "\(mix)")
            let posts = Self.posts(of: burial)
            #expect(posts.contains { burial.days.isHard(Self.post($0.orderedAssetIDs)) }, "\(mix)")
            for post in posts {
                let isHard = burial.days.isHard(Self.post(post.orderedAssetIDs))
                #expect((post.musicMood.energy == 0) == isHard, "\(mix): \(post.orderedAssetIDs)")
            }
        }
    }

    /// The same day with an old stone behind the church in it, among 8, 20 or 40 pictures.
    @Test func aWeddingWithTheStoneInItIsNot() throws {
        for count in [8, 20, 40] {
            let wedding = Self.day(
                [(["grass": 0.8, "grave": 0.8], 0)] + (0..<count).map {
                    $0.isMultiple(of: 2) ? (["people": 0.9, "wedding": 0.8], 2) : (["wedding_cake": 0.8], 0)
                },
                minutesApart: 1
            )
            #expect(!wedding.days.isHard(wedding.post), "\(count) pictures")
            #expect(try Self.opener(aYearAfter: wedding) == "the day", "\(count) pictures")
        }
    }

    /// One day in one post, its pictures in the order they were taken.
    private struct Day {
        var assets: [String: AssetRecord]
        var signals: [String: VisionSignals]
        var post: PostSpec
        var days: HardDays { HardDays(assets: assets, signals: signals) }
    }

    private static func day(
        _ pictures: [(words: [String: Double], faces: Int)], minutesApart: Double
    ) -> Day {
        var assets: [String: AssetRecord] = [:], signals: [String: VisionSignals] = [:]
        let ids = pictures.indices.map { "d\($0)" }
        for (index, picture) in pictures.enumerated() {
            assets[ids[index]] = asset(ids[index], minutes: Double(index) * minutesApart)
            signals[ids[index]] = signal(ids[index], picture.words, faces: picture.faces)
            signals[ids[index]]?.featureVector = (0..<64).map { $0 == index ? 0.9 : 0.1 }
        }
        var post = post(ids)
        post.id = "the day"
        return Day(assets: assets, signals: signals, post: post)
    }

    /// What the app opens on, a year later and a day after the last visit. The day is
    /// post 26, among thirty by the sea.
    private static func opener(aYearAfter day: Day) throws -> String {
        var assets = day.assets, signals = day.signals
        var queue: [PostSpec] = []
        for index in 0..<30 {
            let id = "sea\(index)"
            assets[id] = asset(id, minutes: -Double(index + 40) * 1_440)
            signals[id] = signal(id, ["beach": 0.9])
            queue.append(post(id))
        }
        queue.insert(day.post, at: 25)
        let now = try #require(day.assets["d0"]).creationDate.addingTimeInterval(366 * 86_400)
        return VisitOrder.arrange(
            queue: queue, assets: assets, signals: signals, tellingHistory: [:],
            lastVisitAt: now.addingTimeInterval(-86_400), now: now, deviceTimeZone: .gmt
        )[0].id
    }

    /// The posts that can be made of this day.
    private static func posts(of day: Day) -> [PostCandidate] {
        let ids = day.post.orderedAssetIDs
        return PostCandidateGenerator.generate(
            cluster: ClusterCandidate(
                id: "day:2023-11-14", assetIDs: ids, lens: .day, confidence: 0.9,
                features: ClusterFeatures(), cohesionScore: 0.8
            ),
            context: PostGenerationContext(
                assets: ids.compactMap { day.assets[$0] }, signals: day.signals,
                configuration: .default
            )
        )
    }

    static func asset(_ id: String, minutes: Double) -> AssetRecord {
        AssetRecord(
            stableID: id,
            creationDate: Date(timeIntervalSince1970: 1_700_000_000 + minutes * 60)
        )
    }

    static func post(_ id: String) -> PostSpec { post([id]) }

    static func post(_ ids: [String]) -> PostSpec {
        let id = ids[0]
        return PostSpec(
            id: id, archetype: .heroShot, orderedAssetIDs: ids, cropRects: [:],
            headline: "", subhead: "", trackID: "t", seed: 1,
            provenance: PostProvenance(lens: .day, clusterID: id, candidateID: id),
            cohesionScore: 1
        )
    }

    @Test func aNewFeedDoesNotBeginWithThem() {
        func later(_ count: Int, _ hard: Set<Int>, behind shown: Int = 0) -> [Int] {
            HardDays.later(Array(1...count), behind: shown) { hard.contains($0) }
        }
        #expect(later(60, [3, 30]) == [1, 2] + Array(4...21) + [3] + Array(22...60))
        #expect(later(60, [2, 9]).firstIndex(of: 2) == 20)
        #expect(later(60, [2, 9]).firstIndex(of: 9) == 21)
        #expect(later(60, [21, 50]) == Array(1...60))
        // The second half of a short feed.
        #expect(later(18, [7]).firstIndex(of: 7) == 9)
        #expect(later(23, [7]).firstIndex(of: 7) == 12)
        // Posts that are there already count.
        #expect(later(30, [1], behind: 15).firstIndex(of: 1) == 5)
        #expect(later(30, [1], behind: 40) == Array(1...30))
        // Nothing is lost when there is little else.
        #expect(later(3, [1, 2, 3]) == [1, 2, 3])
        #expect(HardDays.later([Int](), behind: 0) { _ in true }.isEmpty)
    }

    /// The ranker likes the picture of the grave best.
    @Test func theRankerPutsAHardDayBehindTheFirstHalf() throws {
        func ranked(words: [String: Double]) throws -> [String] {
            try Self.ranked([5: words]).result.posts.map { $0.orderedAssetIDs[0] }
        }
        let usual = try ranked(words: ["flower": 0.8])
        let gentle = try ranked(words: ["flower": 0.8, "grave": 0.6])
        let place = try #require(usual.firstIndex(of: "p5"))
        #expect(place * 2 < usual.count, "it is among the first otherwise")
        #expect(try #require(gentle.firstIndex(of: "p5")) * 2 >= gentle.count)
        #expect(Set(gentle) == Set(usual))
    }

    /// Vision names the grave in a picture no post shows, and only the flowers in the
    /// one that has a post.
    @Test func theGlobeDoesNotTellTheFlowersOnAGrave() throws {
        let (result, signals) = try Self.ranked([5: ["snow": 0.8, "carnation": 0.5]], graveBeside: 5)
        func gladness(_ id: String) throws -> Double {
            WaitStories.gladness(
                of: try #require(signals[id]), worth: result.worth?[id], isClip: false
            )
        }
        #expect(result.posts.contains { $0.orderedAssetIDs == ["p5"] })
        #expect(try gladness("p5") == -.infinity)
        #expect(try gladness("p4") > 0)
    }

    /// Twelve posts of one picture a month, the sixth of them the most beautiful.
    private static func ranked(
        _ words: [Int: [String: Double]], graveBeside beside: Int? = nil
    ) throws -> (result: RankingResult, signals: [String: VisionSignals]) {
        let track = MusicTrack(
            id: "t", filename: "t.m4a", moodTags: ["warm"], bpm: 100, energy: 0.5,
            valence: 0.5, loopable: true, license: "generated"
        )
        let lenses: [LensType] = [.trip, .outing, .season]
        var assets: [AssetRecord] = [], clusters: [ClusterCandidate] = []
        var candidates: [PostCandidate] = []
        var signals: [String: VisionSignals] = [:]
        for index in 0..<12 {
            let id = "p\(index)"
            let asset = AssetRecord(
                stableID: id,
                creationDate: Date(
                    timeIntervalSince1970: 1_600_000_000 + Double(index) * 31 * 86_400
                )
            )
            assets.append(asset)
            signals[id] = signal(id, words[index] ?? [:])
            signals[id]?.aestheticScore = index == 5 ? 0.99 : 0.6
            if index == beside {
                assets.append(AssetRecord(
                    stableID: "grave", creationDate: asset.creationDate.addingTimeInterval(60)
                ))
                signals["grave"] = signal("grave", ["grave": 0.6])
            }
            let cluster = ClusterCandidate(
                id: "c\(index)", assetIDs: [id], lens: lenses[index % 3], confidence: 0.8,
                features: ClusterFeatures(), cohesionScore: 0.9
            )
            clusters.append(cluster)
            candidates.append(PostCandidate(
                id: "k\(index)", clusterID: cluster.id, lens: cluster.lens,
                archetype: .heroShot, orderedAssetIDs: [id],
                cropHints: [id: CropHint(frame: .fullBleed9x16)],
                captionInputs: CaptionInputs(
                    startDate: asset.creationDate, endDate: asset.creationDate,
                    season: .summer, labels: ["city"], assetCount: 1
                ),
                musicMood: MusicMoodVector(
                    energy: 0.5, valence: 0.5, warmth: 0.5, night: 0.2
                ),
                cohesionScore: 0.9, noveltySeed: UInt64(index + 100)
            ))
        }
        let result = FeedRanker.rank(
            try PostMaterializer.prepare(candidates: candidates, tracks: [track]),
            context: RankingContext(
                assets: assets, signals: signals, clusters: clusters,
                feedState: FeedState(),
                referenceDate: Date(timeIntervalSince1970: 1_700_000_000),
                deviceTimeZone: .gmt, configuration: .default, seed: 33
            )
        )
        return (result, signals)
    }
}
