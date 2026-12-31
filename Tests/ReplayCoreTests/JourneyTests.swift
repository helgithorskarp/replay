import Foundation
import Testing

@testable import ReplayCore

/// What the posts of a journey left over is one post.
@Suite("What a journey left over")
struct JourneyTests {
    private struct Picture {
        var id: String
        /// Days since the first of May 2024.
        var day: Double
        var spot: Coordinate? = harbour
        /// Two on one axis are as far apart as they are turned, and any others have nothing
        /// in common.
        var axis: Int?
        var off = 0.0
        var worth = 0.5
        var clip = false
        var faces = 0
        var holiday: String?
    }

    private static let may = Date(timeIntervalSince1970: 1_714_521_600)
    /// Towns that never were, in the open sea and a day apart.
    private static let home = Coordinate(latitude: -30.0, longitude: -20.0)
    private static let harbour = Coordinate(latitude: -36.0, longitude: -12.0)
    private static let island = Coordinate(latitude: -38.0, longitude: -9.0)
    /// Thirty days at home, every other one, and twenty more after a summer.
    private static let atHome = ((0..<15).map { $0 * 2 } + (0..<20).map { 60 + $0 }).map {
        Picture(id: "home\($0)", day: Double($0), spot: home)
    }

    private static func spec(
        _ ids: [String], at date: Date, place: String?, holiday: String? = nil
    ) -> PostSpec {
        var inputs = CaptionInputs(
            startDate: date, endDate: date, season: .summer, assetCount: ids.count, placeIsHome: false
        )
        (inputs.placeName, inputs.holiday) = (place, holiday)
        return PostSpec(
            id: "post \(ids[0])", archetype: ids.count == 1 ? .heroShot : .montage,
            orderedAssetIDs: ids, cropRects: [:], headline: ids[0], subhead: "", trackID: "t", seed: 1,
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
                    id: "t", filename: "t.m4a", moodTags: [], bpm: 100, energy: 0.5, valence: 0.5,
                    loopable: true, license: "CC0"
                ),
                distance: 0, topMatches: []
            )
        )
    }

    /// The posts behind the first ten, after the step. No post shows what is in `library`.
    private func feed(
        _ posts: [[Picture]], library: [Picture] = atHome, ahead: Int = 10,
        place: String? = nil, arrived: Set<String> = [], loved: [PostSpec] = [],
        elsewhere: Set<String> = [], withJourneys: Bool = true, namer: Bool = false,
        whileItIsRead: Bool = false
    ) throws -> [PostSpec] {
        let others = (0..<ahead).map { [Picture(id: "other\($0)", day: -500 - 9 * Double($0), spot: Self.home)] }
        var assets: [AssetRecord] = [], signals: [String: VisionSignals] = [:]
        let all = (others + posts + [library]).flatMap { $0 }
        for (at, one) in all.enumerated() {
            assets.append(AssetRecord(
                stableID: one.id, creationDate: Self.may.addingTimeInterval((one.day + 0.5) * 86_400),
                coordinate: one.spot, mediaType: one.clip ? .video : .photo, duration: one.clip ? 6 : 0,
                pixelWidth: 3024, pixelHeight: 4032, hasCameraMetadata: true
            ))
            var vector = [Double](repeating: 0, count: 256)
            let axis = one.axis ?? 20 + at, turned = 2 * asin(one.off / 2)
            (vector[2 * axis], vector[2 * axis + 1]) = (cos(turned), sin(turned))
            signals[one.id] = VisionSignals(
                assetID: one.id, aestheticScore: 0.6,
                faceRects: (0..<one.faces).map { _ in
                    NormalizedRect(x: 0.4, y: 0.3, width: 0.2, height: 0.2)
                },
                featureVector: vector
            )
        }
        let byID = Dictionary(uniqueKeysWithValues: assets.map { ($0.stableID, $0) })
        let places = PlaceIdentity.build(assets: assets, deviceTimeZone: .gmt)
        var state = FeedState()
        for post in loved { state.readerChoices.love(post, at: Self.may) }
        var prepared = (others + posts).map {
            Self.prepared(Self.spec(
                $0.map(\.id), at: byID[$0[0].id]!.creationDate, place: place, holiday: $0[0].holiday
            ))
        }
        var selected = Array(prepared.indices)
        let outcome = FeedRanker.gather(
            selected: &selected, prepared: &prepared, assetsByID: byID,
            context: RankingContext(
                assets: assets, signals: signals, clusters: [], feedState: state, deviceTimeZone: .gmt,
                isStoryByStory: whileItIsRead, placeIdentity: places,
                placeNamer: namer ? PlaceNamer(
                    resolver: try GazetteerFixture.resolver([
                        GazetteerFixture.town("Harbour City", -36.0, -12.0, population: 2_592_413),
                        GazetteerFixture.town("Island Town", -38.0, -9.0, population: 1_592_413),
                    ]),
                    assets: assets, signals: signals, placeIdentity: places, deviceTimeZone: .gmt
                ) : nil,
                eventOfAsset: Dictionary(uniqueKeysWithValues: all.map {
                    ($0.id, "event \($0.id)" + (elsewhere.contains($0.id) ? SessionClusterer.otherPhoneMark : ""))
                }),
                worthByID: Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0.worth) }),
                prints: [], offered: Set(byID.keys), arrived: arrived
            ),
            withJourneys: withJourneys
        )
        #expect(outcome.gone.count + selected.count == prepared.count)
        #expect(selected.prefix(min(ahead, 10)).elementsEqual(0..<min(ahead, 10)))
        return selected.dropFirst(ahead).map { prepared[$0].spec }
    }

    private func away(_ days: [Double], at spot: Coordinate? = harbour) -> [[Picture]] {
        days.map { [Picture(id: "a\(Int($0))", day: $0, spot: spot)] }
    }
    private func pictures(_ posts: [PostSpec]) -> [[String]] { posts.map(\.orderedAssetIDs) }

    // MARK: - What belongs together

    /// It opens on the best of them, goes on by the clock, and stands where the first stood.
    @Test func whatAWeekAwayLeftOverIsOnePost() throws {
        var week = away([41, 40, 43])
        week[2] = [Picture(id: "a43", day: 43, worth: 0.9), Picture(id: "b43", day: 43.1)]
        week[1][0].clip = true
        let posts = try feed(week + away([20], at: Self.home))
        #expect(pictures(posts) == [["a43", "a40", "a41", "b43"], ["a20"]])
        #expect(posts[0].id == "post a41")
        #expect(posts[0].madeOf?.map(\.orderedAssetIDs) == [["a41"], ["a40"], ["a43", "b43"]])
        #expect(try feed(week, withJourneys: false).count == 3)
        // It is over, however much of the library nobody has looked at yet.
        #expect(pictures(try feed(week, whileItIsRead: true)) == [["a43", "a40", "a41", "b43"]])
    }

    /// At home one day has nothing to do with the next, and neither where somebody goes all
    /// the time or lived for a summer.
    @Test func daysAtHomeStayApart() throws {
        #expect(try feed(away([1, 3, 5], at: Self.home)).count == 3)
        let summer = (0..<21).map { Picture(id: "summer\($0)", day: 31 + Double($0), spot: Self.harbour) }
        #expect(try feed(away([40, 41, 43]), library: Self.atHome + summer).count == 3)
        #expect(try feed(away([40, 41, 43]), library: Self.atHome + summer.dropLast()).count == 1)
        // Nobody knows where home is, nor then what is away from it.
        #expect(try feed(away([40, 41, 43]), library: []).count == 3)
        let often = (0..<8).map { Picture(id: "often\($0)", day: 100 + Double($0 * 20), spot: Self.harbour) }
        #expect(try feed(away([40, 41, 43]), library: Self.atHome + often).count == 3)
    }

    @Test func aDayAtHomeEndsAJourney() throws {
        let days: [Double] = [40, 41, 43, 45, 46, 47]
        #expect(pictures(try feed(away(days))) == [days.map { "a\(Int($0))" }])
        let back = Self.atHome + [Picture(id: "back", day: 44, spot: Self.home)]
        #expect(pictures(try feed(away(days), library: back)) == [["a40", "a41", "a43"], ["a45", "a46", "a47"]])
        // Four days without a picture may be any four days.
        #expect(pictures(try feed(away([40, 41, 45, 46]))) == [["a40"], ["a41"], ["a45"], ["a46"]])
        // No post is longer than a heading of days.
        #expect(try feed(away([40, 42, 44, 46, 48, 50])).map(\.orderedAssetIDs.count) == [4, 1, 1])
    }

    /// Two days out with a night at home between them are no journey from one town to the other.
    @Test func aNightAtHomeEndsAJourney() throws {
        let days = [
            [Picture(id: "a", day: 40), Picture(id: "b", day: 40.1)],
            [Picture(id: "c", day: 41, spot: Self.island)],
        ]
        func count(_ home: [Double], arrived: Set<String> = []) throws -> Int {
            try feed(days, library: Self.atHome + home.map {
                Picture(id: "at home \($0)", day: $0, spot: Self.home)
            }, arrived: arrived).count
        }
        #expect(try count([]) == 1)
        #expect(try count([40.4]) == 2)
        #expect(try count([40.6]) == 2)
        // They set out from there, and in the end they came back to it.
        #expect(try count([39.7, 41.3]) == 1)
        // Somebody else was at home, and sent it.
        #expect(try count([40.4], arrived: ["at home 40.4"]) == 1)
    }

    /// Two people share a library, and for three days one of them is in another town.
    @Test func twoPhonesInTwoTownsAreNoJourney() throws {
        let days = away([40, 41.2, 42]) + [[Picture(id: "b41", day: 41, spot: Self.island)]]
        #expect(try feed(days).count == 1)
        #expect(Set(pictures(try feed(days, elsewhere: ["b41"])).map(Set.init))
            == [["a40", "a41", "a42"], ["b41"]])
        // The other one is at home. That ends no journey.
        let home = Self.atHome + [Picture(id: "at home", day: 41, spot: Self.home)]
        #expect(try feed(away([40, 41.2, 42]), library: home, elsewhere: ["at home"]).count == 1)
    }

    /// A week in one town is one stay, whatever of it other posts tell. Four days that nobody
    /// photographed are still any four days, and a week later in another town is another journey.
    @Test func aWeekInOneTownIsOnePost() throws {
        func posts(_ between: [Double], at spot: Coordinate = Self.harbour) throws -> Int {
            try feed(away([40, 45, 46]), library: Self.atHome + between.map {
                Picture(id: "told\($0)", day: $0, spot: spot)
            }).count
        }
        #expect(try posts([42]) == 1)
        #expect(try posts([43], at: Self.island) == 1)
        #expect(try posts([]) == 3)
        #expect(try posts([41]) == 3)
        #expect(try posts([42, 43], at: Self.home) == 3)
        let told = Self.atHome + [Picture(id: "told", day: 42, spot: Self.harbour)]
        for there in [Self.island, nil] {
            #expect(try feed(away([40]) + away([45, 46], at: there), library: told).count == 3)
        }
    }

    /// A lone picture of a holiday is a day of the journey. Two under its name are a post, and
    /// only more of that day joins them. The days before and after it are one journey still.
    @Test func aHolidayOnAJourneyIsADayOfIt() throws {
        var days = away([40, 41, 42, 43])
        days[1][0].holiday = "Midsummer"
        #expect(pictures(try feed(days)) == [["a40", "a41", "a42", "a43"]])
        days[1].append(Picture(id: "b41", day: 41.1))
        #expect(pictures(try feed(days)) == [["a40", "a42", "a43"], ["a41", "b41"]])
        days[0][0].holiday = "Midsummer"
        #expect(pictures(try feed(days)) == [["a40", "a41", "b41"], ["a42"], ["a43"]])
        var year = withOthers([41, 120, 200])
        year[1][0].holiday = "Midsummer"
        #expect(try feed(year).count == 3)
    }

    /// Many cameras do not say where. The days beside it do.
    @Test func aPictureWithoutAPlaceGoesByTheDaysBesideIt() throws {
        func count(_ library: [Picture]) throws -> Int {
            try feed(away([40, 41, 42], at: nil), library: Self.atHome + library).count
        }
        let there = Picture(id: "there", day: 40, spot: Self.harbour)
        #expect(try count([there]) == 1)
        #expect(try count([]) == 3, "nobody knows")
        #expect(try count([there, Picture(id: "back", day: 44, spot: Self.home)]) == 3)
        // What came by message says when it came.
        #expect(pictures(try feed(
            away([40, 41, 43]) + away([42], at: nil), arrived: ["a42", "a41"]
        )) == [["a40", "a41", "a43"], ["a42"]])
    }

    /// Two pictures of the same friends are a post already, and a view that comes again says
    /// nothing new.
    @Test func whatIsToldAndWhatComesTwiceStaysApart() throws {
        func posts(_ apart: Double) throws -> [[String]] {
            pictures(try feed(away([40, 41, 43]) + [[
                Picture(id: "one", day: 42, axis: 1), Picture(id: "two", day: 42.1, axis: 1, off: apart),
            ]]))
        }
        #expect(try posts(0.7) == [["a40", "a41", "a43"], ["one", "two"]])
        #expect(try posts(0.9) == [["a40", "a41", "one", "two", "a43"]])
        let again = away([40, 41, 43]) + [
            [Picture(id: "c1", day: 42, axis: 1)], [Picture(id: "c2", day: 43, axis: 1, off: 0.35)],
        ]
        #expect(pictures(try feed(again)) == [["a40", "a41", "c1", "a43"], ["c2"]])
    }

    @Test func theFirstTenAndALovedOneStay() throws {
        let days = away([40, 41, 43])
        #expect(pictures(try feed(days, ahead: 9)) == [["a40"], ["a41"], ["a43"]])
        let loved = Self.spec(["a41"], at: Self.may, place: nil)
        #expect(try feed(days, loved: [loved]).count == 3)
        let two = days.prefix(2).map { $0 }
        #expect(try feed(two).count == 2, "two pictures are no journey")
    }

    // MARK: - Where somebody goes and does not live

    /// A club five kilometres from home, and a hall next to it.
    private static let club = Coordinate(latitude: -30.05, longitude: -20.0)
    private static let hall = Coordinate(latitude: -30.056, longitude: -20.0)

    private func withOthers(_ days: [Double], at spot: Coordinate = club) -> [[Picture]] {
        days.map { [Picture(id: "a\(Int($0))", day: $0, spot: spot, faces: 1)] }
    }

    /// It opens on the best of them, goes on by the clock, and names the time and no place.
    @Test func whatAYearAtOnePlaceLeftOverIsOnePost() throws {
        var year = withOthers([41, 120, 400])
        year[1][0].worth = 0.9
        let posts = try feed(year + withOthers([90], at: Self.hall))
        #expect(pictures(posts) == [["a120", "a41", "a400"], ["a90"]])
        #expect(posts[0].id == "post a41")
        #expect(posts[0].captionInputs?.placeName == nil)
        #expect(try feed(year, withJourneys: false).count == 3)
        // Somebody goes there again. While the library is read a picture of that may still come.
        #expect(try feed(year, whileItIsRead: true).count == 3)
        // One of them shows nobody.
        year[2][0].faces = 0
        #expect(try feed(year).count == 3)
        year[2][0].faces = 1
        // A town stands over each of them already.
        #expect(try feed(year, place: "Harbour City").count == 3)
        #expect(try feed(withOthers([41, 120, 407])).count == 3)
    }

    /// Who takes a picture there at night may sleep there, and who is there on every fourth of
    /// their days lives there as well.
    @Test func aPlaceSomebodyLivesInTooStaysApart() throws {
        let year = withOthers([41, 120, 200])
        #expect(try feed(year).count == 1)
        for hour in [23.0, 4] {
            let night = Picture(id: "night", day: 80 + (hour - 12) / 24, spot: Self.club)
            #expect(try feed(year, library: Self.atHome + [night]).count == 3)
        }
        let days = (0..<9).map { Picture(id: "day\($0)", day: 210 + Double($0), spot: Self.club) }
        #expect(try feed(year, library: Self.atHome + days).count == 3)
        #expect(try feed(year, library: Self.atHome + days.dropLast()).count == 1)
    }

    @Test func whatComesTwiceThereStaysApart() throws {
        var year = withOthers([41, 80, 120, 200])
        (year[0][0].axis, year[1][0].axis, year[1][0].off) = (1, 1, 0.39)
        #expect(pictures(try feed(year)) == [["a41", "a120", "a200"], ["a80"]])
        year[1][0].off = 0.41
        #expect(pictures(try feed(year)) == [["a41", "a80", "a120", "a200"]])
        // Eight pictures, and the ninth begins another post, which one alone is not.
        let many = (0..<9).map { 41 + Double($0) * 20 }
        #expect(try feed(withOthers(many)).map(\.orderedAssetIDs.count) == [8, 1])
    }

    // MARK: - What it says

    /// The town, where it is that of every picture. One that does not know goes by its
    /// neighbour.
    @Test func aTownOnlyIfAllOfItWasThere() throws {
        func heading(_ days: [[Picture]], namer: Bool = true) throws -> [String] {
            try feed(days, place: "Harbour City", namer: namer).map(\.headline)
        }
        #expect(try heading(away([40, 41, 43])) == ["Harbour City"])
        #expect(try heading(away([40, 43]) + away([41], at: nil)) == ["Harbour City"])
        #expect(try heading(away([40, 41]) + away([43], at: Self.island)) == ["June 10 to 13, 2024"])
    }

    /// The same journey to an island without a town.
    @Test func anIslandAsWellAsATown() throws {
        let days = away([40, 43]) + away([41], at: nil)
        let post = try #require(try feed(days).first)
        let assets = (days.flatMap { $0 } + Self.atHome).map { one in
            AssetRecord(
                stableID: one.id, creationDate: Self.may.addingTimeInterval((one.day + 0.5) * 86_400),
                coordinate: one.spot
            )
        }
        let namer = PlaceNamer(
            resolver: try GazetteerFixture.resolver(
                [GazetteerFixture.town("Far Town", -30, -20, population: 60_000)],
                lands: Lands("Harbour Island|island|XX|-36 -12 8||")
            ),
            assets: assets, signals: [:],
            placeIdentity: PlaceIdentity.build(assets: assets, deviceTimeZone: .gmt), deviceTimeZone: .gmt
        )
        let byID = Dictionary(uniqueKeysWithValues: assets.map { ($0.stableID, $0) })
        #expect(post.orderedAssetIDs.count == 3 && post.headline == "June 10 to 13, 2024")
        #expect(namer.withItsJourney(post, of: post.orderedAssetIDs.compactMap { byID[$0] }).headline
            == "Harbour Island")
    }

    // MARK: - In a whole feed

    /// Behind ten posts that are up, among forty-four pictures of home. With a heart it is that
    /// post again when the feed is made anew.
    @Test(arguments: [[], ["a0", "a1", "a3"]]) func theFeedTellsItAsOnePost(loved: [String]) throws {
        func shot(_ day: Int) -> InventedDay.Shot {
            .init(
                id: "a\(day)", day: day, hour: 12, event: "a\(day)", worth: 0.8, faces: 1, spot: Self.harbour
            )
        }
        var feed = InventedDay()
        feed.home = Self.home
        feed.loved = loved
        feed.queued = (0..<10).map {
            .init(id: "up\($0)", day: -20 - 45 * $0, hour: 12, event: "up\($0)", worth: 0.8, spot: Self.home)
        }
        let posts = try feed.posts(of: [shot(0)], beside: [shot(1), shot(3)])
        #expect(posts.dropFirst(10) == [["a0", "a1", "a3"]])
    }

    /// Whoever counts the posts of a feed counts what it was made of.
    @Test func itCountsAsThePostsItWasMadeOf() throws {
        let pair = [Picture(id: "one", day: 42), Picture(id: "two", day: 42.1)]
        var state = FeedState()
        state.queue = try feed(away([40, 43]) + [pair])
        #expect(state.queue.count == 1)
        let counted = RankingContext(assets: [], signals: [:], clusters: [], feedState: state).postsCounted
        #expect(Set(counted.map(\.orderedAssetIDs)) == [["a40"], ["a43"], ["one", "two"]])
    }
}
