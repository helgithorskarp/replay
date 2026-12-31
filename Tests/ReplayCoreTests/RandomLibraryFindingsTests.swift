import Foundation
import Testing

@testable import ReplayCore

/// What thousands of random libraries (`replay-dice`) broke, each as the
/// smallest library that still broke.
struct RandomLibraryFindingsTests {
    /// Two trips between the same two days, with a day at home in between: the
    /// second flies back over the date line and lives those days again. Two
    /// clusters of one name ended the app.
    @Test func twoTripsOverTheSameDaysAreTwoTrips() {
        let start = Date(timeIntervalSince1970: 1_717_200_000)
        let home = Coordinate(latitude: 0, longitude: 1)
        func event(_ name: String, _ hour: Double, _ day: String, _ at: Coordinate) -> CaptureEvent {
            CaptureEvent(
                id: name, assetIDs: ["\(name)-1", "\(name)-2"],
                startDate: start.addingTimeInterval(hour * 3_600),
                endDate: start.addingTimeInterval(hour * 3_600 + 600),
                representativeCoordinate: at, localDayKey: day
            )
        }
        let west = Coordinate(latitude: 0, longitude: -160)
        let east = Coordinate(latitude: 0, longitude: 170)
        let events = [
            event("a", 0, "2024-06-01", east), event("b", 20, "2024-06-02", east),
            event("home", 24, "2024-06-02", home),
            event("c", 30, "2024-06-01", west), event("d", 44, "2024-06-02", west),
        ]
        let assets = events.flatMap { event in
            event.assetIDs.enumerated().map { offset, id in
                AssetRecord(
                    stableID: id,
                    creationDate: event.startDate.addingTimeInterval(Double(offset) * 300),
                    coordinate: event.representativeCoordinate
                )
            }
        } + (0..<30).map {
            AssetRecord(
                stableID: "at-home-\($0)",
                creationDate: start.addingTimeInterval(Double($0 - 40) * 86_400), coordinate: home
            )
        }
        let trips = EventTripLens().discover(in: LensContext(
            assets: assets, sessions: [], events: events, deviceTimeZone: .gmt
        ))
        #expect(trips.count == 2)
        #expect(Set(trips.map(\.id)).count == trips.count)
    }

    /// One broken tag in one photograph ended the app in the first minute, and
    /// one broken measurement kept the whole index from ever being saved.
    @Test func whatIsNotANumberStaysOutOfTheIndex() throws {
        let hole = NormalizedRect(x: .nan, y: 0, width: 1, height: 1)
        let assets = (0..<4).map {
            AssetRecord(
                stableID: "\($0)", creationDate: Date(timeIntervalSince1970: 1_700_000_000 + Double($0)),
                coordinate: Coordinate(latitude: .nan, longitude: .nan), duration: .infinity
            )
        }
        #expect(OpeningScanPlan.order(assets: assets, limit: 10).count == 4)
        let signals = VisionSignals(
            assetID: "0", aestheticScore: 0.5, faceRects: [hole],
            sceneLabels: [SceneLabel("sky", confidence: .nan)],
            featureVector: [.nan, 1],
            framing: PhotoFraming(faces: [hole], people: [hole], animals: [hole], words: [hole])
        )
        #expect(signals.faceRects.isEmpty && signals.framing?.faces.isEmpty == true)
        _ = try JSONEncoder().encode(assets)
        _ = try JSONEncoder().encode(signals)
        // Where to cut the picture is worked out from the same faces.
        _ = try JSONEncoder().encode(CropHint(
            frame: .card4x5, preferredRect: hole, faceRects: [hole]
        ))
    }

    /// A day that was made into a post and found the feed full had no score, and the report on
    /// the ranking ended the app: in a very large library, each time it was opened.
    @Test func whatFoundNoPlaceHasAScoreToo() {
        let base = [1, 0].map { RankedValue(index: $0, total: Double($0) + 0.5, components: [:]) }
        let all = FeedRanker.withScores(base, for: 0..<4)
        #expect(all.map(\.index).sorted() == [0, 1, 2, 3])
        #expect(all.filter { $0.index < 2 }.map(\.total) == [1.5, 0.5])
        #expect(all.filter { $0.index > 1 }.allSatisfy { $0.total == 0 })
    }

    /// A photograph without a date was told as "New Year's Day 1".
    @Test func aPhotographWithoutADateIsNotGivenOne() {
        var (assets, signals) = InventedRoll.days(6, framesPerDay: 6)
        let undated = Set(assets.prefix(6).map(\.stableID))
        for index in 0..<6 {
            assets[index].creationDate = Date.distantPast.addingTimeInterval(Double(index) * 600)
            signals[assets[index].stableID]?.aestheticScore = 0.95
        }
        let feed = ReplayPipeline.run(InventedRoll.input(assets: assets, signals: signals)).state.queue
        #expect(!feed.isEmpty)
        #expect(undated.isDisjoint(with: feed.flatMap(\.orderedAssetIDs)))

        // The zero of the clock photographs count from, written as local time in the
        // east and in the west or some minutes later, and of the one clips count from.
        let zeros = [0, -36_000, 28_800, 754, -2_082_844_800].map {
            AssetRecord(stableID: "\($0)", creationDate: Date(timeIntervalSince1970: $0))
        }
        #expect(MetadataPrefilter.run(assets: zeros).includedAssets.isEmpty)
        // Old prints somebody has scanned and dated.
        let scans = [-14_000_000, 14_000_000, -2_000_000_000].map {
            AssetRecord(stableID: "\($0)", creationDate: Date(timeIntervalSince1970: $0))
        }
        #expect(MetadataPrefilter.run(assets: scans).includedAssets.count == scans.count)
    }

    /// The weights of a theme were added up in a set's own order, which is
    /// another one in every run: the last digit moved, and one library could
    /// give two feeds.
    @Test func theSameLibraryIsJudgedTheSameEveryTime() {
        let often = ["sky", "sea", "sand"], seldom = ["boat", "tree", "rock", "sun", "path"]
        var signals: [String: VisionSignals] = [:]
        for shot in 0..<9 {
            signals["\(shot)"] = VisionSignals(
                assetID: "\(shot)", aestheticScore: 0.5,
                sceneLabels: shot < 5
                    ? seldom.enumerated().map {
                        SceneLabel($0.element, confidence: 0.21 + Double(($0.offset * 7 + shot * 3) % 11) / 110)
                    }
                    : often.map { SceneLabel($0, confidence: 0.97) }
            )
        }
        let cluster = ClusterCandidate(
            id: "c", assetIDs: (0..<9).map(String.init), lens: .outing, confidence: 1,
            features: ClusterFeatures()
        )
        let first = CohesionJudge.judge(cluster: cluster, signals: signals)
        // A set's order hangs on where it lies in memory, so each one is kept.
        var held: [Set<String>] = []
        for _ in 0..<200 {
            held.append(Set(seldom))
            #expect(CohesionJudge.judge(cluster: cluster, signals: signals) == first)
        }
        #expect(held.count == 200)
    }

    /// Whether two posts tell one event is a sum over their labels against a bar.
    @Test func twoPostsAreOneEventEveryTimeOrNever() {
        let labels = (0..<12).map { "label \($0)" }
        func post(_ step: Int) -> StoryDescriptor {
            StoryDescriptor(
                startDate: Date(timeIntervalSince1970: 1_700_000_000),
                endDate: Date(timeIntervalSince1970: 1_700_003_600),
                labelWeights: Dictionary(uniqueKeysWithValues: labels.enumerated().map {
                    ($0.element, 0.2 + Double(($0.offset * step) % 11) / 14)
                }),
                lens: .outing
            )
        }
        let one = post(3), other = post(7)
        // The bar is the likeness of the two, so the last digit decides.
        #expect(one.labels.map(\.label) == labels.sorted())
        let weights = zip(one.labels, other.labels).map { ($0.weight, $1.weight) }
        let shared = weights.reduce(0.0) { $0 + min($1.0, $1.1) }
        let all = weights.reduce(0.0) { $0 + max($1.0, $1.1) }
        var configuration = TuningConfiguration()
        configuration.semanticEventMinimumLabelSimilarity = shared / all
        var held: [Set<String>] = []
        for _ in 0..<200 {
            held.append(Set(labels))
            #expect(FeedRanker.semanticEventRelated(one, other, configuration: configuration))
        }
        #expect(held.count == 200)
    }

    /// The long print of a picture lives in a file of its own. Where it is
    /// missing the short one stands in, and posts that open alike with a long
    /// one first and a short one later ended the app.
    @Test func printsOfTwoLengthsStandSideBySide() {
        var (assets, signals) = InventedRoll.days(24, framesPerDay: 6)
        for (offset, asset) in assets.enumerated() {
            let day = offset / 6, shot = offset % 6
            var print = [Double](repeating: 0, count: day % 5 == 4 ? 64 : 768)
            print[0] = 1
            print[1 + shot] = 0.35
            signals[asset.stableID]?.featureVector = print
        }
        let input = InventedRoll.input(assets: assets, signals: signals)
        #expect(!ReplayPipeline.run(input).state.queue.isEmpty)
    }

    /// The feed opens on its first chapter, and its posts are promised to stay.
    /// Better pictures further back raised the bar, and a post went from in
    /// front of the reader because one of its pictures no longer reached it.
    @Test func aShownPostOutlivesTheBarThatRises() throws {
        var (assets, signals) = InventedRoll.days(34, framesPerDay: 6)
        for (offset, asset) in assets.enumerated() {
            signals[asset.stableID]?.aestheticScore = offset < 12 ? 0.3 : 0.7
        }
        let chapter = Set(assets.prefix(12).map(\.stableID))
        var first = InventedRoll.input(
            assets: assets, signals: signals.filter { chapter.contains($0.key) }
        )
        first.visionScoringComplete = false
        var opened = ReplayPipeline.run(first).state
        let shown = opened.queue
        try #require(!shown.isEmpty)
        opened.streamingReveal = StreamingRevealPolicy.open(
            StreamingRevealState(), assembledQueueIDs: shown.map(\.id), publishedDepth: shown.count
        )
        var rest = InventedRoll.input(assets: assets, signals: signals)
        rest.feedState = opened
        rest.retainedQueueIsLocked = true
        let feed = ReplayPipeline.run(rest).state.queue
        #expect(feed.count > shown.count)
        #expect(feed.prefix(shown.count).map(\.id) == shown.map(\.id))
        #expect(feed.prefix(shown.count).map(\.orderedAssetIDs) == shown.map(\.orderedAssetIDs))
    }
}
