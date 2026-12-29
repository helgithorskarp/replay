import Foundation
import Testing

@testable import ReplayCore

/// Lone pictures that belong together are one post.
@Suite("Lone pictures that belong together")
struct GatheredTests {
    private struct Lone {
        var id: String
        /// Days since the first of May 2024.
        var day: Double
        var shows: [String: Double] = ["baby": 0.9]
        /// Pictures on different axes have nothing in common, 1.41 apart. On one axis they
        /// are as far apart as their `off` say.
        var axis: Int?
        var off = 0.0
        /// How far they are from each other whatever the axis says, each in its own way.
        var apart = 0.0
        var faces = 1
        var clip = false
        var favorite = false
        var place: String?
        var holiday: String?
        var archetype = PostArchetype.heroShot
    }

    private static let may = Date(timeIntervalSince1970: 1_714_521_600)

    private static func spec(_ ids: [String], at date: Date, _ archetype: PostArchetype, place: String? = nil) -> PostSpec {
        var inputs = CaptionInputs(
            startDate: date, endDate: date, season: .summer, assetCount: ids.count, placeIsHome: false
        )
        inputs.placeName = place
        return PostSpec(
            id: "post \(ids[0])", archetype: archetype, orderedAssetIDs: ids, cropRects: [:],
            headline: "\(ids[0])", subhead: "", trackID: "song of \(ids[0])", seed: 1,
            provenance: PostProvenance(
                lens: .day, clusterID: "day:\(ids[0])", candidateID: ids[0], eventIDs: ["event \(ids[0])"]
            ),
            cohesionScore: 0.8, captionInputs: inputs
        )
    }

    private static func prepared(_ spec: PostSpec) -> PreparedPost {
        PreparedPost(
            candidate: PostCandidate(
                id: spec.id, clusterID: spec.provenance.clusterID, lens: .day,
                archetype: spec.archetype, orderedAssetIDs: spec.orderedAssetIDs, cropHints: [:],
                captionInputs: spec.captionInputs!,
                musicMood: MusicMoodVector(energy: 0.5, valence: 0.5, warmth: 0.5, night: 0),
                cohesionScore: 0.8, noveltySeed: 1
            ),
            spec: spec,
            musicMatch: MusicMatch(
                track: MusicTrack(
                    id: "t", filename: "t.m4a", moodTags: [], bpm: 100,
                    energy: 0.5, valence: 0.5, loopable: true, license: "CC0"
                ),
                distance: 0, topMatches: []
            )
        )
    }

    /// What the feed shows behind `ahead` posts of two pictures of another year. `unseen` are
    /// pictures of the library that no post shows.
    private func feed(
        _ lone: [Lone], ahead: Int = 10, unseen: [Lone] = [], queue: [PostSpec] = [],
        of queued: [Lone] = [], choices: ReaderChoices = ReaderChoices(), liked: Set<String> = [],
        read: Set<String> = [], first: Bool = false, finished: Bool = false
    ) -> (posts: [PostSpec], grown: [PostSpec]) {
        let others = (0..<ahead).map { n in
            (0..<2).map { Lone(id: "other\(n)-\($0)", day: -500 - Double(n), shows: [:]) }
        }
        var assets: [AssetRecord] = [], signals: [String: VisionSignals] = [:]
        for (at, one) in (others.joined() + lone + unseen + queued).enumerated() {
            assets.append(AssetRecord(
                stableID: one.id, creationDate: Self.may.addingTimeInterval((one.day + 0.5) * 86_400),
                mediaType: LivePhotoTests.media(clip: one.clip), pixelWidth: 3024, pixelHeight: 4032,
                isFavorite: one.favorite
            ))
            var vector = [Double](repeating: 0, count: 512)
            let axis = one.axis ?? 40 + at, turned = 2 * asin(one.off / 2)
            let own = one.apart / 2.0.squareRoot(), rest = (1 - own * own).squareRoot()
            vector[2 * axis] = cos(turned) * rest
            vector[2 * axis + 1] = sin(turned) * rest
            vector[511 - at] += own
            signals[one.id] = VisionSignals(
                assetID: one.id, aestheticScore: 0.6,
                faceRects: (0..<one.faces).map { _ in NormalizedRect(x: 0.4, y: 0.4, width: 0.2, height: 0.2) },
                sceneLabels: one.shows.sorted { $0.key < $1.key }.map { SceneLabel($0.key, confidence: $0.value) },
                featureVector: vector
            )
        }
        let byID = Dictionary(uniqueKeysWithValues: assets.map { ($0.stableID, $0) })
        var state = FeedState()
        state.readerChoices = choices
        state.likedPostIDs = liked
        state.queue = queue
        state = TellingHistory.markSeen(postIDs: read, at: Self.may, in: state)
        var prepared = others.map { Self.prepared(Self.spec($0.map(\.id), at: Self.may, .montage)) }
        prepared += lone.map {
            var spec = Self.spec([$0.id], at: byID[$0.id]!.creationDate, $0.archetype, place: $0.place)
            spec.captionInputs?.holiday = $0.holiday
            return Self.prepared(spec)
        }
        var selected = Array(prepared.indices)
        let outcome = FeedRanker.gather(
            selected: &selected, prepared: &prepared, assetsByID: byID,
            context: RankingContext(
                assets: assets, signals: signals, clusters: [], feedState: state,
                deviceTimeZone: .gmt, isFirstChapter: first, feedIsFinished: finished,
                offered: Set(assets.map(\.stableID))
            )
        )
        #expect(outcome.gone.count + selected.count == prepared.count)
        #expect(selected.prefix(min(ahead, 10)).elementsEqual(0..<min(ahead, 10)))
        return (selected.dropFirst(ahead).map { prepared[$0].spec }, outcome.grown)
    }

    private func pictures(_ feed: (posts: [PostSpec], grown: [PostSpec])) -> [[String]] {
        feed.posts.map(\.orderedAssetIDs)
    }
    // MARK: - One kind of thing

    private func birds(_ days: [Double], off: [Double] = [], apart: Double = 0.6) -> [Lone] {
        days.enumerated().map { at, day in
            Lone(
                id: "bird\(Int(day))", day: day, shows: [:], axis: 200, off: off.isEmpty ? 0 : off[at],
                apart: off.isEmpty ? apart : 0, faces: 0
            )
        }
    }

    /// Three birds, of May, October and December.
    @Test func threeBirdsOfThreeMonthsAreOnePost() {
        let feed = feed([birds([240])[0], Lone(id: "gate", day: 3, shows: [:], faces: 0)] + birds([0, 160]))
        #expect(pictures(feed) == [["bird0", "bird160", "bird240"], ["gate"]], "oldest first")
        let post = feed.posts[0]
        #expect(post.id == "post bird240" && post.trackID == "song of bird240", "where the first stood")
        #expect(post.headline == "May to December 2024")
        #expect(post.provenance.clusterID.hasPrefix(FeedRanker.gathered))
        #expect(feed.posts[1].headline == "gate", "nothing else changes")
    }

    @Test func aSeriesIsThreeOfThreeDays() {
        #expect(feed(birds([0, 40])).posts.count == 2)
        var sameDay = birds([0, 1, 40]); sameDay[1].day = 0.2
        #expect(feed(sameDay).posts.count == 3)
        // The fourth is like the third of them and unlike the first.
        #expect(pictures(feed(birds([0, 40, 80, 120], off: [0, 0.409, 0.8, 1.488]))) == [["bird0", "bird40", "bird80"], ["bird120"]])
        #expect(feed(birds([0, 30, 60, 90, 120, 150])).posts.map(\.orderedAssetIDs.count).max() == 5, "never six")
        #expect(feed(birds([0, 30, 60, 90, 120])).posts.map(\.orderedAssetIDs.count).max() == 5)
    }

    /// The same tit on the same feeder three Sundays in a row is three times one page.
    @Test func theSameViewAgainIsNoSeries() {
        #expect(feed(birds([0, 7, 14], apart: 0.35)).posts.count == 3)
        #expect(feed(birds([0, 7, 14], apart: 0.45)).posts.count == 1)
    }

    /// Three flowers from three towns are no year of flowers.
    @Test func aSeriesTakesNoPlaceAway() {
        func headings(_ places: [String?]) -> [String] {
            let trips = zip(birds([0, 40, 80]), places).map { one, place in
                var one = one; one.place = place; return one
            }
            return feed(trips).posts.map(\.headline)
        }
        #expect(headings(["Cannes", "Kyoto", "Uttoxeter"]).count == 3)
        #expect(headings(["Kyoto", nil, nil]).count == 3)
        #expect(headings(["Kyoto", "Kyoto", "Kyoto"]) == ["Kyoto"])
    }

    /// Made anew, a series with a heart is told by the clock again.
    @Test func aSeriesWithAHeartIsThatPostAgain() {
        let three = birds([80, 0, 40])
        let series = feed(three).posts[0]
        var choices = ReaderChoices()
        choices.love(series, at: Self.may)
        #expect(pictures(feed(three, choices: choices)) == [["bird0", "bird40", "bird80"]])
        #expect(feed(three, choices: choices).posts[0].id == series.id)
    }
}
