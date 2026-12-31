import Foundation
import Testing

@testable import ReplayCore

/// What was cut into two occasions and belongs together is one post.
@Suite("One day in one post")
struct OneDayTests {
    private struct Picture {
        var id: String
        /// Hours since the midnight the library begins with.
        var hour: Double
        /// Pictures on different axes have nothing in common, 1.41 apart. On one axis they
        /// are as far apart as their `turned` say.
        var axis: Int
        var turned = 0.0
        var outdoors = false
        /// Whether a camera's header came with it.
        var header: Bool? = true
        var spot: Coordinate?
        var clip = false
        var size = (3024, 4032)
        var shows: String?
        var heart = false
        /// Where the clock is another than at home.
        var zone: String?
    }

    private struct Post {
        var name: String
        var pictures: [Picture]
        var cluster: String?
        var archetype: PostArchetype?
        var place: String?
        var venue: String?
        var atHome = false
        var holiday: String?
    }

    /// How far to turn on an axis to be this far from where it begins.
    private static func off(_ distance: Double) -> Double { 2 * asin(distance / 2) }

    private static func record(_ picture: Picture) -> AssetRecord {
        AssetRecord(
            stableID: picture.id,
            creationDate: midnight.addingTimeInterval(picture.hour * 3_600),
            coordinate: picture.spot, timeZoneIdentifier: picture.zone,
            mediaType: LivePhotoTests.media(clip: picture.clip, header: picture.header),
            duration: picture.clip ? 6 : 0, pixelWidth: picture.size.0,
            pixelHeight: picture.size.1, isFavorite: picture.heart,
            hasCameraMetadata: LivePhotoTests.read(picture.header)
        )
    }

    /// The feed after the step: what every post shows, first to last, and what it says.
    private func feed(
        _ posts: [Post], under top: [Post] = [], choices: ReaderChoices = ReaderChoices(),
        liked: Set<String> = [], arrived: Set<String> = [], first: Bool = false,
        namer: Bool = false
    ) throws -> [PostSpec] {
        var assets: [AssetRecord] = []
        var signals: [String: VisionSignals] = [:]
        for picture in (top + posts).flatMap(\.pictures) {
            assets.append(Self.record(picture))
            var vector = [Double](repeating: 0, count: 128)
            vector[2 * picture.axis] = cos(picture.turned)
            vector[2 * picture.axis + 1] = sin(picture.turned)
            signals[picture.id] = VisionSignals(
                assetID: picture.id, aestheticScore: 0.6,
                sceneLabels: [picture.outdoors ? "outdoor" : nil, picture.shows]
                    .compactMap { $0.map { SceneLabel($0, confidence: 0.8) } },
                featureVector: vector
            )
        }
        let byID = Dictionary(uniqueKeysWithValues: assets.map { ($0.stableID, $0) })
        var state = FeedState()
        state.readerChoices = choices
        state.likedPostIDs = liked
        state.queue = top.map { Self.prepared($0).spec }
        let places = PlaceIdentity.build(assets: assets, deviceTimeZone: .gmt)
        let context = RankingContext(
            assets: assets, signals: signals, clusters: [], feedState: state,
            deviceTimeZone: .gmt, isFirstChapter: first, placeIdentity: places,
            placeNamer: namer ? PlaceNamer(
                resolver: try GazetteerFixture.resolver([
                    GazetteerFixture.cannes,
                    GazetteerFixture.town("Harbour City", 10.6937, 10.5023, population: 2_592_413),
                    GazetteerFixture.town("Near Town", 10.95, 10.5023, population: 100_000),
                    GazetteerFixture.town("Far Town", 12.5, 10.5023, population: 100_000),
                    GazetteerFixture.venue("Harbour Park", .stadium, 10.76, 10.52),
                ]),
                assets: assets, signals: signals, placeIdentity: places, deviceTimeZone: .gmt
            ) : nil,
            arrived: arrived
        )
        var prepared = posts.map(Self.prepared)
        var selected = Array(prepared.indices)
        var descriptors = prepared.map {
            FeedRanker.storyDescriptor(
                assetIDs: $0.spec.orderedAssetIDs, lens: .day, assetsByID: byID, signals: signals
            )
        }
        var sets = prepared.map { Set($0.spec.orderedAssetIDs) }
        var recipes = prepared.map { $0.spec.orderedAssetIDs.joined() }
        var gone = FeedRanker.tellTogether(
            selected: &selected, prepared: &prepared, descriptors: &descriptors,
            candidateAssetSets: &sets, candidateRecipes: &recipes, assetsByID: byID,
            pageLaw: PageLaw(assetsByID: byID, signals: signals), context: context
        )
        #expect(gone.count + selected.count == posts.count)
        for index in selected {
            #expect(sets[index] == Set(prepared[index].spec.orderedAssetIDs))
        }
        return selected.map { prepared[$0].spec }
    }

    /// The first of June 2024.
    private static let midnight = Date(timeIntervalSince1970: 1_717_200_000)

    private static func prepared(_ post: Post) -> PreparedPost {
        let dates = post.pictures.map { midnight.addingTimeInterval($0.hour * 3_600) }
        let ids = post.pictures.map(\.id)
        let archetype = post.archetype ?? (ids.count == 1 ? .heroShot : .montage)
        let cluster = post.cluster ?? "day:\(post.name)"
        var inputs = CaptionInputs(
            startDate: dates.min()!, endDate: dates.max()!, season: .summer,
            assetCount: ids.count, placeIsHome: post.atHome
        )
        inputs.placeName = post.place
        inputs.venueName = post.venue
        inputs.holiday = post.holiday
        inputs.deviceTimeZoneIdentifier = "GMT"
        if let zone = post.pictures[0].zone {
            inputs.startTimeZoneIdentifier = zone
            inputs.endTimeZoneIdentifier = zone
            inputs.dayWitness = DayWitness(
                keepsChristmas: true, shown: [], clocks: [],
                zones: Dictionary(uniqueKeysWithValues: ids.map { ($0, zone) })
            )
        }
        return PreparedPost(
            candidate: PostCandidate(
                id: post.name, clusterID: cluster, lens: .day, archetype: archetype,
                orderedAssetIDs: ids, cropHints: [:], captionInputs: inputs,
                musicMood: MusicMoodVector(energy: 0.5, valence: 0.5, warmth: 0.5, night: 0),
                cohesionScore: 0.8, noveltySeed: 1
            ),
            spec: PostSpec(
                id: post.name, archetype: archetype, orderedAssetIDs: ids, cropRects: [:],
                headline: post.name, subhead: "", trackID: "song of \(post.name)", seed: 1,
                provenance: PostProvenance(
                    lens: .day, clusterID: cluster, candidateID: post.name,
                    eventIDs: ["event-\(post.name)"]
                ),
                cohesionScore: 0.8, captionInputs: inputs
            ),
            musicMatch: MusicMatch(
                track: MusicTrack(
                    id: "t", filename: "t.m4a", moodTags: [], bpm: 100,
                    energy: 0.5, valence: 0.5, loopable: true, license: "CC0"
                ),
                distance: 0, topMatches: []
            )
        )
    }

    private func alone(
        _ id: String, _ hour: Double, _ axis: Int, off distance: Double = 0,
        outdoors: Bool = false, header: Bool? = true
    ) -> Post {
        Post(name: id, pictures: [Picture(
            id: id, hour: hour, axis: axis, turned: Self.off(distance), outdoors: outdoors,
            header: header
        )])
    }
    private func pictures(_ feed: [PostSpec]) -> [[String]] { feed.map(\.orderedAssetIDs) }
    /// The pictures of a post at noon and of one so many hours later that looks so different.
    private func two(
        hours: Double, apart: Double, outdoors: Bool = false, header: Bool? = true,
        arrived: Set<String> = []
    ) throws -> [[String]] {
        pictures(try feed(
            [alone("one", 12, 0, outdoors: outdoors),
             alone("two", 12 + hours, 0, off: apart, outdoors: outdoors, header: header)],
            arrived: arrived
        ))
    }
    private let apart = [["one"], ["two"]], together = [["one", "two"]]

    // MARK: - What belongs together

    /// Two pictures of one walk, half an hour apart, that stood far from each other.
    @Test func whatWasFoundHalfAnHourLaterJoinsTheDay() throws {
        let feed = try feed([
            alone("gate", 12, 0), alone("sheep", 60, 5), alone("kite", 90, 6),
            alone("pond", 12.55, 0, off: 1.06), alone("train", 200, 7),
        ])
        #expect(pictures(feed) == [["gate", "pond"], ["sheep"], ["kite"], ["train"]])
        // The earlier one is still that post, and draws both of its pictures now.
        #expect(feed[0].id == "gate" && feed[0].trackID == "song of gate")
        #expect(feed[0].archetype == .montage)
        #expect(feed[0].provenance.eventIDs == ["event-gate", "event-pond"])
        // It is found again by the pictures it shows, and not by the day it was cut from.
        #expect(feed[0].provenance.clusterID == "occasion:day:gate:folded")
    }

    /// Every join was once followed by a look at all pairs of posts again. A feed in which
    /// half of them go into another took minutes longer than one that stays as it is.
    @Test func aLongFeedIsNotComparedAnewAfterEveryJoin() throws {
        func feed(apart: Double) throws -> (posts: [[String]], seconds: Double) {
            let posts = (0..<150).flatMap { day in
                [("a", 12.0, 0.0), ("b", 17.0, apart)].map { name, hour, off in
                    alone("\(name)\(day)", Double(day) * 24 + hour, day % 60, off: off)
                }
            }
            var began = timespec(), ended = timespec()
            clock_gettime(CLOCK_THREAD_CPUTIME_ID, &began)
            let told = pictures(try self.feed(posts))
            clock_gettime(CLOCK_THREAD_CPUTIME_ID, &ended)
            return (told, Double(ended.tv_sec - began.tv_sec)
                + Double(ended.tv_nsec - began.tv_nsec) / 1e9)
        }
        let asItIs = try feed(apart: 0.9), joined = try feed(apart: 0.7)
        #expect(asItIs.posts.count == 300)
        #expect(joined.posts == (0..<150).map { ["a\($0)", "b\($0)"] })
        #expect(joined.seconds < 15 * asItIs.seconds)
    }

    /// Pictures of one day may have nothing to do with each other.
    @Test func aDayInCommonIsNotEnough() throws {
        #expect(try two(hours: 0.5, apart: 1.1) == together)
        #expect(try two(hours: 0.5, apart: 1.21) == apart)
        #expect(try two(hours: 1, apart: 1.05) == apart)
        // The same people or thing, whenever on that day.
        #expect(try two(hours: 9, apart: 0.7) == together)
        #expect(try two(hours: 9, apart: 0.82) == apart)
        #expect(try two(hours: 13, apart: 0.7) == apart)
    }

    /// A walk goes on for longer than what happens in a room.
    @Test func whatIsMetOnOneWalkIsOnePost() throws {
        #expect(try two(hours: 2, apart: 1.05, outdoors: true) == together)
        #expect(try two(hours: 2, apart: 1.05) == apart)
        #expect(try two(hours: 2, apart: 1.13, outdoors: true) == apart)
        #expect(try two(hours: 4, apart: 1.05, outdoors: true) == apart)
    }

    /// What a friend sent says when it was sent.
    @Test func theClockOfWhatWasSentSaysNothing() throws {
        #expect(try two(hours: 0.5, apart: 1.05, header: false) == apart)
        #expect(try two(hours: 0.5, apart: 1.05, arrived: ["two"]) == apart)
        #expect(try two(hours: 0.5, apart: 1.05, header: nil) == together)
        #expect(try two(hours: 0.5, apart: 0.7, header: false) == together)
    }

    /// Nobody is in another town a quarter of an hour later. After two hours they may be, or it
    /// is the other person's picture in a shared library, and would stand under the wrong town.
    @Test func aPictureWithoutAPlaceIsInThatTownForThreeQuartersOfAnHour() throws {
        let city = Coordinate(latitude: 10.6937, longitude: 10.5023)
        func two(
            _ hours: Double, apart: Double, _ spots: [Coordinate?], header: Bool? = true
        ) throws -> [[String]] {
            pictures(try feed(zip(["one", "two"], spots).enumerated().map { at, its in
                Post(name: its.0, pictures: [Picture(
                    id: its.0, hour: 12 + hours * Double(at), axis: 0,
                    turned: at == 0 ? 0 : Self.off(apart), outdoors: true,
                    header: its.1 == nil ? header : true, spot: its.1
                )])
            }))
        }
        for spots in [[city, nil], [nil, city]] {
            #expect(try two(0.22, apart: 1.05, spots) == together)
            #expect(try two(0.5, apart: 1.05, spots) == together)
            #expect(try two(0.5, apart: 1.21, spots) == apart)
            #expect(try two(2, apart: 1.05, spots) == apart)
            #expect(try two(2, apart: 0.7, spots) == together, "the same people")
            // Somebody sent it.
            #expect(try two(0.22, apart: 1.05, spots, header: false) == apart)
        }
        // Both say it, or neither does.
        #expect(try two(2, apart: 1.05, [city, city]) == together)
        #expect(try two(2, apart: 1.05, [nil, nil]) == together)
    }

    // MARK: - One minute

    /// Two at their table, in the story of a trip and in a post beside it.
    @Test func aMinuteThatIsToldTwiceIsOnePost() throws {
        let hour = 18.0, second = 1.0 / 3_600
        func trip(_ ids: [String] = ["table", "gate", "field"]) -> Post {
            Post(
                name: "trip", pictures: ids.enumerated().map { at, id in
                    Picture(id: id, hour: hour - 3 * Double(at), axis: at)
                }, cluster: "trip:one" + CandidateProvenance.storyMarker + "0"
            )
        }
        func pair(
            after seconds: Double = 20, off distance: Double = 0.6, header: Bool? = true,
            heart: Bool = false
        ) -> Post {
            Post(name: "pair", pictures: [
                Picture(id: "laughs", hour: hour + seconds * second, axis: 0,
                        turned: Self.off(distance), header: header),
                // Three seconds from the table, and as it was.
                Picture(id: "again", hour: hour + 3 * second, axis: 0, turned: -Self.off(0.44),
                        heart: heart),
            ])
        }
        func told(
            _ posts: [Post], choices: ReaderChoices = ReaderChoices(),
            liked: Set<String> = [], arrived: Set<String> = []
        ) throws -> [[String]] {
            pictures(try feed(posts, choices: choices, liked: liked, arrived: arrived))
        }
        let one = [["table", "gate", "field", "laughs"]]
        #expect(try told([trip(), pair()]) == one)
        // The earlier one keeps its place and its opener.
        #expect(try told([pair(), trip()]) == [["laughs", "field", "gate", "table"]])
        // Later in the evening, or something else in the same minute: another post.
        #expect(try told([trip(), pair(after: 300)]).count == 2)
        #expect(try told([trip(), pair(off: 0.9)]).count == 2)
        // What was sent says when that was. What somebody loves stays as it is.
        #expect(try told([trip(), pair(header: false)]).count == 2)
        #expect(try told([trip(), pair()], arrived: ["laughs"]).count == 2)
        #expect(try told([trip(), pair()], liked: ["pair"]).count == 2)
        #expect(try told([trip(), pair()], liked: ["trip"]).count == 2)
        #expect(try told([trip(), pair(heart: true)]).count == 2)
        // Ten are full.
        let many = ["table"] + (0..<9).map { "p\($0)" }
        #expect(try told([trip(many), pair()]).count == 2)
        // The minute comes before the day, which has another picture that is alone.
        let laughs = alone("laughs", hour + 20 * second, 0, off: 0.6)
        let terrace = alone("terrace", hour + 0.5, 0, off: 1.1)
        #expect(try told([laughs, terrace]) == [["laughs", "terrace"]])
        #expect(try told([trip(), laughs, terrace]) == one + [["terrace"]])
    }

    /// The last look finds two more pictures of that table, and an occasion they are.
    @Test func aMinuteIsOnePostInAWholeFeed() throws {
        func feed(_ minutes: Double, faces: Int = 2) throws -> [[String]] {
            func shot(_ id: String, _ hour: Double, _ event: String) -> InventedDay.Shot {
                InventedDay.Shot(id: id, hour: hour, event: event, worth: 0.8, faces: event == "a" ? 2 : faces)
            }
            let story = ["table", "gate", "field", "hill", "lake"].enumerated().map { at, id in
                shot(id, at == 0 ? 18 : 9 + Double(at), "a")
            }
            let hour = 18 + minutes / 60
            return try InventedDay(
                cluster: "trip:one" + CandidateProvenance.storyMarker + "0",
                akin: [["table", "laughs", "points"]], isComplete: true
            ).posts(of: story, leaving: [shot("laughs", hour, "b"), shot("points", hour + 0.004, "b")])
        }
        let story = ["table", "gate", "field", "hill", "lake"], more = ["laughs", "points"]
        #expect(try feed(0.5) == [story + more])
        // Later, and nobody is in them: another post of the day.
        #expect(try feed(90, faces: 0) == [story, more])
    }

    /// The library is cut at midnight, and a party is not. Its last hour goes to the post of
    /// the evening, and the next day keeps what is its own.
    @Test func aNightStandsWithItsEvening() throws {
        func picture(_ id: String, _ hour: Double, _ axis: Int) -> Picture { Picture(id: id, hour: hour, axis: axis) }
        let evening = Post(name: "evening", pictures: [
            picture("dinner", 20, 0), picture("toast", 22, 2), picture("song", 23.5, 4),
        ])
        func shown(_ others: [Post], _ choices: ReaderChoices = ReaderChoices()) throws -> [[String]] {
            try feed([evening] + others, choices: choices).map(\.orderedAssetIDs)
        }
        let night = [picture("dance", 24.5, 6), picture("taxi", 25.5, 8)]
        let beach = [picture("beach", 38, 10), picture("boat", 39, 12)]
        let next = Post(name: "next", pictures: night + beach)
        #expect(try shown([next]) == [["dinner", "toast", "song", "dance", "taxi"], ["beach", "boat"]])
        // Also when nothing else was photographed on the next day, or one picture was.
        #expect(try shown([Post(name: "late", pictures: night)]) == [["dinner", "toast", "song", "dance", "taxi"]])
        #expect(try shown([Post(name: "quiet", pictures: night + [beach[0]])])
            == [["dinner", "toast", "song", "dance", "taxi"], ["beach"]])
        // Three hours east of home it is midnight there.
        func abroad(_ post: Post) -> Post {
            var post = post
            for at in post.pictures.indices {
                post.pictures[at].hour -= 3
                post.pictures[at].zone = "Etc/GMT-3"
            }
            return post
        }
        #expect(try feed([abroad(evening), abroad(next)]).map(\.orderedAssetIDs)
            == [["dinner", "toast", "song", "dance", "taxi"], ["beach", "boat"]])
        // Somebody slept in between.
        let early = Post(name: "early", pictures: [picture("sunrise", 28.5, 6)] + beach)
        #expect(try shown([early]) == [evening, early].map { $0.pictures.map(\.id) })
        // What somebody loved stays as it is.
        let loved = ReaderChoices(loved: [LovedPost(post: Self.prepared(next).spec, lovedAt: Self.midnight)])
        #expect(try shown([next], loved) == [evening, next].map { $0.pictures.map(\.id) })
        // Loved with its night, the evening gets that back, and nothing they did not see there.
        let whole = try feed([evening, next])[0]
        let heart = LovedPost(post: whole, lovedAt: Self.midnight)
        let later = Post(name: "next", pictures: [night[0], picture("train", 24.8, 14), night[1]] + beach)
        for (day, rest) in [(next, ["beach", "boat"]), (later, ["train", "beach", "boat"])] {
            let anew = try feed([evening, day], choices: ReaderChoices(loved: [heart]), liked: [whole.id])
            #expect(anew.map { Set($0.orderedAssetIDs) } == [Set(whole.orderedAssetIDs), Set(rest)])
            #expect(anew[0].orderedAssetIDs == whole.orderedAssetIDs)
            #expect(anew[0].id == whole.id && anew[0].headline == whole.headline)
        }
        // Also when the night stood alone, and when it stays away from an evening loved without it.
        #expect(try shown([Post(name: "late", pictures: night)], ReaderChoices(loved: [heart]))
            == [whole.orderedAssetIDs])
        let before = ReaderChoices(loved: [LovedPost(post: Self.prepared(evening).spec, lovedAt: Self.midnight)])
        #expect(try shown([next], before) == [evening, next].map { $0.pictures.map(\.id) })
        // Unless that day has a heart of its own.
        let both = ReaderChoices(loved: [heart, LovedPost(post: Self.prepared(next).spec, lovedAt: Self.midnight)])
        #expect(try shown([next], both) == [evening, next].map { $0.pictures.map(\.id) })
    }

    /// Somebody drove on after dinner. What they photographed at the inn is of the town where
    /// the inn is, however late it was, and the evening keeps the name of its own.
    @Test func aNightInAnotherTownStaysThere() throws {
        func told(
            _ latitude: Double?, _ town: String?, evening: (Double, String?) = (10.6937, "Harbour City")
        ) throws -> [PostSpec] {
            func post(_ name: String, _ hours: [Double], _ axis: Int, _ latitude: Double?, _ town: String?) -> Post {
                Post(name: name, pictures: hours.enumerated().map { at, hour in
                    Picture(
                        id: "\(name)\(at)", hour: hour, axis: axis + at,
                        spot: latitude.map { Coordinate(latitude: $0, longitude: 10.5023) }
                    )
                }, place: town)
            }
            return try feed([
                post("evening", [20, 22, 23], 0, evening.0, evening.1),
                post("next", [25.5, 38, 39], 10, latitude, town),
            ], namer: true)
        }
        let evening = ["evening0", "evening1", "evening2"], next = ["next0", "next1", "next2"]
        for (latitude, town) in [(10.95, "Near Town"), (12.5, "Far Town")] {
            let posts = try told(latitude, town)
            #expect(posts.map(\.orderedAssetIDs) == [evening, next])
            #expect(posts.map(\.captionInputs?.placeName) == ["Harbour City", town])
        }
        // On the road no place has a name.
        let onTheRoad = try told(12.5, nil, evening: (20, nil))
        #expect(onTheRoad.map(\.orderedAssetIDs) == [evening, next])
        #expect(try told(20.1, nil, evening: (20, nil)).map(\.orderedAssetIDs) != [evening, next])
        // A few streets on it is the same town.
        let posts = try told(10.70, "Harbour City")
        #expect(posts.map(\.orderedAssetIDs) == [evening + ["next0"], ["next1", "next2"]])
        #expect(posts.map(\.captionInputs?.placeName) == ["Harbour City", "Harbour City"])
    }

    // MARK: - What comes out

    /// The opener stays, and the others follow by the clock.
    @Test func theOthersFollowByTheClock() throws {
        let story = Post(name: "story", pictures: [
            Picture(id: "cake", hour: 15, axis: 0), Picture(id: "flour", hour: 14, axis: 1),
            Picture(id: "guests", hour: 16, axis: 2),
        ])
        let lone = alone("bowl", 14.6, 0, off: 1)
        #expect(pictures(try feed([story, lone])) == [["cake", "flour", "bowl", "guests"]])
        #expect(pictures(try feed([lone, story])) == [["bowl", "flour", "cake", "guests"]])
        // Four are a post somebody swipes to the end.
        let full = try feed([story, lone, alone("candle", 15.2, 0, off: 0.7)])
        #expect(full.map(\.orderedAssetIDs.count) == [4, 1])
    }

    /// Two stories of a day are two posts. Only what is alone looks for company.
    @Test func twoStoriesOfADayStayTwo() throws {
        func story(_ name: String, _ hour: Double) -> Post {
            Post(name: name, pictures: [
                Picture(id: name + "1", hour: hour, axis: 0, turned: hour / 40),
                Picture(id: name + "2", hour: hour + 0.3, axis: 1, turned: hour / 40),
            ])
        }
        #expect(try feed([story("morning", 9), story("evening", 20)]).count == 2)
    }

    @Test func noShotTwiceAndNoFourthOfOneSitting() throws {
        // One view half a minute later: one of them is enough.
        #expect(try two(hours: 0.01, apart: 0.3) == [["one"]])
        let minutes = Post(name: "story", pictures: (0..<3).map {
            Picture(id: "s\($0)", hour: 12 + Double($0) / 30, axis: $0)
        })
        #expect(try feed([minutes, alone("fourth", 12.1, 0, off: 1)]).count == 2)
        #expect(try feed([minutes, alone("later", 12.4, 0, off: 1)]).count == 1)
    }

    /// Nothing that moves shares a page, and no page is emptier than it was.
    @Test func thePagesStayAsFull() throws {
        func filmed(_ id: String, _ hour: Double, off distance: Double) -> Post {
            Post(name: id, pictures: [Picture(
                id: id, hour: hour, axis: 0, turned: Self.off(distance), clip: true,
                size: (1080, 1920)
            )])
        }
        let posts = [filmed("a", 12, off: 0), filmed("b", 12.3, off: 0.9), filmed("c", 12.6, off: 1.1)]
        let feed = try feed(posts)
        #expect(pictures(feed) == [["a", "b", "c"]])
        #expect(pages(feed[0], posts) == [["a"], ["b"], ["c"]])
    }

    // MARK: - A page that was full stays that page

    private func pages(_ post: PostSpec, _ posts: [Post], without gone: String? = nil) -> [[String]] {
        let assets = posts.flatMap(\.pictures).filter { $0.id != gone }.map(Self.record)
        return PageLaw(assetsByID: Dictionary(uniqueKeysWithValues: assets.map { ($0.stableID, $0) }))
            .pages(of: post).map(\.assetIDs)
    }
    private func shot(
        _ id: String, _ hour: Double, _ axis: Int, off distance: Double = 0, size: (Int, Int)
    ) -> Picture {
        Picture(id: id, hour: hour, axis: axis, turned: Self.off(distance), size: size)
    }
    private let tall = (3024, 3780), square = (3024, 3024)

    /// A pond that filled the screen, and half a page of it beside the gate. Whether it
    /// fills the screen is known only when somebody has looked at what is on it.
    @Test func aPictureThatFilledThePageKeepsIt() throws {
        let posts = [
            Post(name: "pond", pictures: [shot("pond", 12, 0, size: tall)]),
            Post(name: "gate", pictures: [shot("gate", 12.5, 0, off: 1, size: square)]),
        ]
        func looked(_ posts: [Post], pond across: ClosedRange<Double>) throws -> [[String]] {
            let assets = posts.flatMap(\.pictures).map(Self.record)
            return FeedPagePlanner.pages(
                of: try feed(posts)[0],
                assetsByID: Dictionary(uniqueKeysWithValues: assets.map { ($0.stableID, $0) })
            ) { $0 == "gate" ? .made(1, across: 0...1) : .made(0.8, across: across) }
                .map(\.assetIDs)
        }
        let turned = Array(posts.reversed())
        #expect(try looked(posts, pond: 0.35...0.65) == [["pond"], ["gate"]])
        #expect(try looked(turned, pond: 0.35...0.65) == [["gate"], ["pond"]])
        // One that reaches from side to side stood between empty bands, and shares.
        #expect(try looked(posts, pond: 0...1) == [["pond", "gate"]])
    }

    /// Two that stood between empty bands are what shares a page.
    @Test func twoThatFilledNoPageShareOne() throws {
        let posts = [
            Post(name: "a", pictures: [shot("a", 12, 0, size: square)]),
            Post(name: "b", pictures: [shot("b", 12.5, 0, off: 1, size: square)]),
        ]
        #expect(pages(try feed(posts)[0], posts) == [["a", "b"]])
    }

    /// A room in two pictures that fill a page, and a chair that was between them by the clock.
    @Test func aPairThatFilledThePageStaysAPair() throws {
        let room = Post(name: "room", pictures: [
            shot("door", 12, 1, size: square), shot("window", 13, 2, size: square),
        ])
        for (hour, order) in [(12.5, ["door", "window", "chair"]), (14, ["door", "window", "chair"])] {
            let chair = Post(name: "chair", pictures: [
                shot("chair", hour, 1, off: 0.7, size: square),
            ])
            let feed = try feed([room, chair])
            #expect(pictures(feed) == [order])
            #expect(pages(feed[0], [room, chair]) == [["door", "window"], ["chair"]])
            // The chair opens the post that stood earlier, and the room follows as it was.
            let other = try self.feed([chair, room])
            #expect(pages(other[0], [room, chair]) == [["chair"], ["door", "window"]])
        }
        // A pair whose better picture was the later one is not turned round.
        let turned = Post(name: "room", pictures: room.pictures.reversed())
        let chair = Post(name: "chair", pictures: [shot("chair", 12.5, 1, off: 0.7, size: square)])
        #expect(pages(try feed([chair, turned])[0], [room, chair]) == [["chair"], ["window", "door"]])
    }

    /// Three rows on a page were a makeshift, and are laid anew with what has come.
    @Test func aPageOfThreeMayBeLaidAnew() throws {
        let wide = (4032, 2688)
        let story = Post(name: "story", pictures: [
            shot("a", 12, 1, size: wide), shot("b", 13, 2, size: wide), shot("c", 14, 3, size: wide),
        ])
        #expect(pages(Self.prepared(story).spec, [story]) == [["a", "b", "c"]])
        let lone = Post(name: "lone", pictures: [shot("d", 12.5, 1, off: 0.7, size: square)])
        let feed = try feed([story, lone])
        #expect(pages(feed[0], [story, lone]).map(\.count) == [2, 2])
    }

    /// The feed is kept on the phone, and photographs are deleted from under it.
    @Test func thePagesOutliveSavingAndDeleting() throws {
        let room = Post(name: "room", pictures: [
            shot("door", 12, 1, size: square), shot("window", 13, 2, size: square),
        ])
        let chair = Post(name: "chair", pictures: [shot("chair", 12.5, 1, off: 0.7, size: square)])
        let post = try feed([room, chair])[0]
        let saved = try JSONEncoder().encode(post)
        let opened = try JSONDecoder().decode(PostSpec.self, from: saved)
        #expect(opened == post)
        #expect(pages(opened, [room, chair]) == [["door", "window"], ["chair"]])
        // With half of it gone there is no page left to keep.
        #expect(pages(opened.keepingOnly { $0 != "door" }!, [room, chair]) == [["window", "chair"]])
        for gone in ["door", "window", "chair"] {
            let pages = pages(opened, [room, chair], without: gone)
            #expect(pages.flatMap { $0 }.sorted() == ["chair", "door", "window"])
        }
        // One that nothing joined says nothing of it, as every post saved before.
        let lone = try JSONEncoder().encode(feed([chair])[0])
        #expect(!String(decoding: lone, as: UTF8.self).contains("madeOf"))
        #expect(try JSONDecoder().decode(PostSpec.self, from: lone).id == "chair")
    }

    // MARK: - What stays as it is

    @Test func wholeTellingsAndJudgedOnesAreLeftAlone() throws {
        let lone = alone("lone", 12.5, 0, off: 1)
        func with(_ cluster: String, _ archetype: PostArchetype = .montage) throws -> Int {
            let host = Post(name: "host", pictures: [
                Picture(id: "h1", hour: 12, axis: 0), Picture(id: "h2", hour: 13, axis: 2),
            ], cluster: cluster, archetype: archetype)
            return try feed([host, lone]).count
        }
        #expect(try with("day:2024-06-01") == 1)
        #expect(try with("day:2024-06-01:story-ch1") == 2)
        #expect(try with("occasion:day:2024-06-01:story-a:folded") == 2)
        #expect(try with("day:2024-06-01:story-ch1-kind0") == 2)
        #expect(try with("subject:dog") == 2)
        #expect(try with("day:2024-06-01", .thenAndNow) == 2)

        let host = alone("host", 12, 0)
        let heart = ReaderChoices(loved: [LovedPost(post: Self.prepared(host).spec, lovedAt: Self.midnight)])
        #expect(try feed([host, lone]).count == 1)
        #expect(try feed([host, lone], choices: heart).count == 2)
        #expect(try feed([host, lone], liked: ["lone"]).count == 2)
        let hidden = ReaderChoices(hidden: [
            HiddenChoice(post: Self.prepared(lone).spec, hiddenAt: Self.midnight, isStory: true),
        ])
        #expect(try feed([host, lone], choices: hidden).count == 2)
        // Nor one that was in the feed before.
        #expect(pictures(try feed([lone], under: [host])) == [["lone"]])
    }

    /// Somebody gave the joined post a heart, and the feed is made anew. It is that post
    /// again, and what it did not hold then stays outside.
    @Test func aPostWithAHeartTakesBackWhatItHeld() throws {
        let story = Post(name: "guests", pictures: [
            Picture(id: "a", hour: 13, axis: 0), Picture(id: "b", hour: 14, axis: 1),
        ])
        let lone = alone("cake", 12, 0, off: 0.7), kite = alone("kite", 90, 6)
        for posts in [[lone, story, kite], [story, lone, kite]] {
            var post = try feed(posts)[0]
            #expect(post.orderedAssetIDs.count == 3)
            (post.headline, post.trackID) = ("as it was", "its song")
            let heart = ReaderChoices(loved: [LovedPost(post: post, lovedAt: Self.midnight)])
            for again in [posts, [kite, story, lone], [kite, lone, story]] {
                let anew = try feed(again, choices: heart, liked: [post.id])
                #expect(anew.count == 2)
                let whole = try #require(anew.first { $0.id != "kite" })
                #expect(whole.id == post.id && whole.orderedAssetIDs == post.orderedAssetIDs)
                #expect(whole.headline == "as it was" && whole.trackID == "its song")
                #expect(whole.archetype == .montage && whole.madeOf?.count == 2)
                #expect(anew.map(\.id).firstIndex(of: "kite") == (again[0].name == "kite" ? 0 : 1))
            }
            // It takes in nothing new, of the same hour either.
            let more = alone("candle", 12.3, 0, off: 0.75)
            #expect(try Set(pictures(feed(posts + [more], choices: heart)))
                == [post.orderedAssetIDs, ["kite"], ["candle"]])
            // A post with one picture of another day besides is not what it held.
            var other = story
            other.pictures.append(Picture(id: "c", hour: 15, axis: 3))
            #expect(try feed([lone, other], choices: heart).count == 2)
            // It is up already, and nobody needs it twice.
            #expect(try feed([lone, story], under: [
                Post(name: post.id, pictures: [Picture(id: "up", hour: 300, axis: 9)]),
            ], choices: heart).filter { $0.id == post.id }.count <= 1)
        }
    }

    /// Two hearts are two posts, and what was hidden stays away.
    @Test func aHeartTakesNothingFromAnotherOne() throws {
        let one = alone("one", 12, 0), two = alone("two", 12.5, 0, off: 1)
        let post = try feed([one, two])[0]
        let heart = LovedPost(post: post, lovedAt: Self.midnight)
        #expect(try feed([one, two], choices: ReaderChoices(loved: [heart])).count == 1)
        let second = LovedPost(post: Self.prepared(two).spec, lovedAt: Self.midnight)
        #expect(try feed([one, two], choices: ReaderChoices(loved: [heart, second])).count == 2)
        let hidden = HiddenChoice(
            post: Self.prepared(two).spec, hiddenAt: Self.midnight, isStory: true
        )
        #expect(try feed(
            [one, two], choices: ReaderChoices(loved: [heart], hidden: [hidden])
        ).count == 2)
    }

    /// What a split left of a series of birds is one bird of one day.
    @Test func onePictureIsNoSeries() throws {
        var bird = alone("one", 12, 0)
        bird.cluster = "subject:bird"
        #expect(pictures(try feed([bird, alone("two", 12.5, 0, off: 1)])) == together)
    }

    /// What a first feed opens with is promised, and nobody puts it together later.
    @Test func aFirstFeedTellsADayOnceToo() throws {
        let day = [alone("one", 12, 0), alone("two", 12.5, 0, off: 1)]
        #expect(pictures(try feed(day, first: true)) == together)
    }

    /// Behind its opening it has a post for each of them still, so that nobody who turns its
    /// pages quickly gets to the end before the next feed is there.
    @Test func aFirstFeedIsAsLongBehindItsOpening() {
        var input = noonAndEvening(12)
        input.isFirstChapter = true
        let first = ReplayPipeline.run(input).state.queue.map(\.orderedAssetIDs.count)
        let promised = DeviceFeedDefaults.openingPosts
        #expect(first == Array(repeating: 2, count: promised) + Array(repeating: 1, count: 8))
        // A slow phone has to read each of these before anybody sees them.
        input.opensInPieces = true
        #expect(ReplayPipeline.run(input).state.queue.map(\.orderedAssetIDs.count) == Array(repeating: 1, count: 24))
    }

    /// Nor does a picture of one minute go to a post back there.
    @Test func aMinuteBehindTheOpeningWaits() throws {
        let days = (0..<DeviceFeedDefaults.openingPosts).map {
            alone("day\($0)", 100 + Double($0) * 48, 2 + $0)
        }
        let minute = [alone("one", 12, 0), alone("two", 12.01, 0, off: 0.75)]
        #expect(try feed(days + minute).count == days.count + 1)
        #expect(try feed(days + minute, first: true).count == days.count + 2)
        #expect(try feed(minute + days, first: true).count == days.count + 1)
    }

    // MARK: - A trip or a holiday

    private func evening(
        _ id: String, day: Double, off distance: Double = 0, place: String? = nil,
        atHome: Bool = false, holiday: String? = nil
    ) -> Post {
        var post = alone(id, 24 * day + 20, 0, off: distance)
        post.place = place; post.atHome = atHome; post.holiday = holiday
        return post
    }

    /// Christmas has two days, and a post of both would be headed 'December 24 to 25, 2024'.
    @Test func aHolidayKeepsItsName() throws {
        func christmas(_ id: String, _ day: Double, _ off: Double, _ place: String?) -> Post {
            evening(id, day: day, off: off, place: place, holiday: "Christmas")
        }
        for place in [nil, "Kyoto"] {
            let two = [christmas("eve", 206, 0, place), christmas("day", 207, 0.67, place)]
            #expect(pictures(try feed(two)) == [["eve"], ["day"]])
        }
        // Nor does a trip take the name from its best picture.
        let trip = Post(name: "trip", pictures: [
            Picture(id: "snow", hour: 24 * 205, axis: 0), Picture(id: "ice", hour: 24 * 208, axis: 1),
        ], place: "Kyoto")
        #expect(try feed([christmas("day", 207, 0.67, "Kyoto"), trip]).count == 2)
        #expect(try feed([evening("day", day: 207, off: 0.67, place: "Kyoto"), trip]).count == 1)
        // One that only begins on a holiday never said its name, and has none to lose.
        var from = trip; from.holiday = "Christmas"
        #expect(try feed([evening("next", day: 207, off: 0.67, place: "Kyoto"), from]).count == 1)
        // One day of it is one post, and says so.
        let one = try feed([christmas("eve", 206, 0, nil), christmas("late", 206.1, 0.67, nil)])
        #expect(pictures(one) == [["eve", "late"]])
        #expect(one[0].headline == "Christmas 2024")
    }

    /// Three visits to one town in two years are a series, and what lies between them is no
    /// part of it.
    @Test func aSeriesOverYearsIsNoTrip() throws {
        func count(_ days: [Double], _ lone: Double, _ cluster: String? = nil) throws -> Int {
            let host = Post(name: "host", pictures: days.enumerated().map {
                Picture(id: "s\($0)", hour: 24 * $1 + 12, axis: $0)
            }, cluster: cluster, place: "Kyoto")
            return try feed([host, evening("lone", day: lone, off: 0.7, place: "Kyoto")]).count
        }
        for cluster in ["place:abc", "quarter:2024-Q2:residue", "anniversary:day:06-01"] {
            #expect(try count([0, 366, 731], 200, cluster) == 2)
            #expect(try count([0, 30, 60], 1, cluster) == 2)
        }
        // A trip is as long as the days a heading names, a week from its first to its last.
        #expect(try count([0, 3, 7], 2) == 1)
        #expect(try count([0, 3, 8], 2) == 2)
        #expect(try count([0, 3, 7], 8) == 2)
    }

    /// A lone picture of a trip joins the post of that trip.
    @Test func oneTripIsOnePost() throws {
        var trip = Post(name: "trip", pictures: [
            Picture(id: "snow", hour: 12, axis: 0), Picture(id: "street", hour: 60, axis: 1),
            Picture(id: "ice", hour: 90, axis: 2), Picture(id: "supper", hour: 130, axis: 3),
        ])
        trip.place = "Kyoto"
        let corn = evening("corn", day: 1, off: 0.7, place: "Kyoto")
        #expect(pictures(try feed([corn, trip])) == [["corn", "snow", "street", "ice", "supper"]])
        // Not another town, and not a week later.
        #expect(try feed([evening("corn", day: 1, off: 0.7, place: "Cannes"), trip]).count == 2)
        #expect(try feed([evening("corn", day: 9, off: 0.7, place: "Kyoto"), trip]).count == 2)
        // Nor two evenings that share their people only.
        #expect(try feed([evening("a", day: 0), evening("b", day: 1, off: 0.67)]).count == 2)
        // Never the town somebody lives in.
        let home = evening("home", day: 200, off: 1.4, place: "Kyoto", atHome: true)
        #expect(try feed([corn, trip, home]).count == 3)
    }

    // MARK: - The words

    /// A town that is true of one picture only is not said of all, and two towns are two
    /// posts.
    @Test func theWordsHoldForEveryPicture() throws {
        let cannes = Coordinate(latitude: 43.55135, longitude: 7.01275)
        let city = Coordinate(latitude: 10.6937, longitude: 10.5023)
        func post(_ id: String, _ hour: Double, _ spot: Coordinate?, _ place: String?) -> Post {
            Post(name: id, pictures: [Picture(
                id: id, hour: hour, axis: 0, turned: Self.off(hour / 20), spot: spot
            )], place: place)
        }
        let both = try feed(
            [post("a", 12, cannes, "Cannes"), post("b", 12.4, cannes, "Cannes")], namer: true
        )
        #expect(both.map(\.headline) == ["Cannes"])
        let two = try feed(
            [post("a", 12, cannes, "Cannes"), post("b", 12.4, city, "Harbour City")], namer: true
        )
        #expect(two.count == 2)
        let one = Post(name: "story", pictures: [
            Picture(id: "x", hour: 12, axis: 0), Picture(id: "y", hour: 15, axis: 1),
        ])
        let three = try feed([one, post("b", 12.4, cannes, "Cannes")], namer: true)
        #expect(three.map(\.headline) == ["June 1, 2024"])
        #expect(three[0].orderedAssetIDs.count == 3)
    }

    /// A post headed by a venue takes in no picture that would cost it that name.
    @Test func aGroundKeepsItsName() throws {
        func post(_ id: String, _ hour: Double, _ latitude: Double, _ longitude: Double) -> Post {
            Post(name: id, pictures: [Picture(
                id: id, hour: hour, axis: 0, turned: Self.off(hour > 12 ? 0.7 : 0),
                spot: Coordinate(latitude: latitude, longitude: longitude), shows: "stadium"
            )], place: "Harbour City")
        }
        var noon = post("noon", 12, 10.76, 10.52)
        noon.venue = "Harbour Park"
        let supper = post("supper", 20, 10.6937, 10.5023)
        #expect(pictures(try feed([noon, supper], namer: true)) == [["noon"], ["supper"]])
        #expect(pictures(try feed([supper, noon], namer: true)) == [["supper"], ["noon"]])
        // What was there with it joins it under that name.
        var later = post("later", 13, 10.7601, 10.5199)
        later.venue = "Harbour Park"
        let both = try feed([noon, later], namer: true)
        #expect(both.map(\.headline) == ["Harbour Park"])
    }

    // MARK: - The whole way

    /// Days with one person at noon, and the same one in the evening somewhere else.
    private func noonAndEvening(_ days: Int) -> ReplayPipelineInput {
        var (assets, signals) = InventedRoll.days(days, framesPerDay: 2)
        for (at, asset) in assets.enumerated() {
            let isEvening = at % 2 == 1, axis = at - at % 2
            if isEvening {
                assets[at].creationDate = asset.creationDate.addingTimeInterval(7 * 3_600)
                assets[at].coordinate?.latitude += 0.09
            }
            var vector = [Double](repeating: 0, count: 64)
            vector[axis] = cos(isEvening ? Self.off(0.7) : 0)
            vector[axis + 1] = sin(isEvening ? Self.off(0.7) : 0)
            signals[asset.stableID]?.featureVector = vector
            signals[asset.stableID]?.aestheticScore = 0.8
        }
        return InventedRoll.input(assets: assets, signals: signals)
    }

    /// Ten days were twenty posts. Told as ten they stay as they are when photographs come
    /// in, and the new days are told the same way.
    @Test func aFeedTellsADayOnceAndKeepsItSo() throws {
        let first = ReplayPipeline.run(noonAndEvening(10)).state
        let told = first.queue.map { $0.orderedAssetIDs.sorted() }
        #expect(Set(told) == Set((0..<10).map { ["roll-\($0)-0", "roll-\($0)-1"] }))
        #expect(told.count == 10)

        for shown in [10, 3] {
            var later = noonAndEvening(13)
            later.feedState = FeedState().carryingPipelineResult(first)
            later.feedState.streamingReveal = StreamingRevealPolicy.open(
                StreamingRevealState(), assembledQueueIDs: first.queue.map(\.id),
                publishedDepth: shown
            )
            later.retainedQueueIsLocked = true
            let second = ReplayPipeline.run(later).state.queue
            #expect(second.prefix(10).map(\.id) == first.queue.map(\.id))
            #expect(pictures(Array(second.prefix(10))) == pictures(first.queue))
            #expect(Set(second.dropFirst(10).map { $0.orderedAssetIDs.sorted() })
                == Set((10..<13).map { ["roll-\($0)-0", "roll-\($0)-1"] }))
        }
    }

    /// The app was opened on a day that went on. It is still that day when it is opened again,
    /// and what was photographed in between is told.
    @Test func whatIsPhotographedAfterTheFeedWasMadeIsTold() throws {
        var (assets, signals) = InventedRoll.days(10, framesPerDay: 6)
        for (at, asset) in assets.enumerated() {
            var vector = [Double](repeating: 0, count: 64)
            vector[at] = 1
            signals[asset.stableID]?.featureVector = vector
            // Good, and none of them so good that it would be a post without the others.
            signals[asset.stableID]?.aestheticScore = 0.7
        }
        let late = Set(assets.suffix(2).map(\.stableID)), noon = Array(assets.dropLast(2))
        let now = try #require(assets.last).creationDate.addingTimeInterval(3_600)
        func made(of assets: [AssetRecord], around state: FeedState? = nil) -> FeedState {
            var input = InventedRoll.input(assets: assets, signals: signals)
            // The last pass asks how much each picture is worth.
            let scalars = JunkProbe.assetScalars(asset: assets[0], signal: signals[assets[0].stableID]!)
            input.configuration.worthinessProbe = JunkProbe(
                weights: Array(repeating: 0, count: 64 + scalars.count), bias: 0.2
            )
            input.referenceDate = ReplayMath.calendar(timeZone: .gmt).startOfDay(for: now)
            input.feedState = state ?? FeedState()
            input.retainedQueueIsLocked = state != nil
            input.retainedQueueIsFinished = state != nil
            input.newAssetIDs = state == nil ? [] : late
            return ReplayPipeline.run(input).state
        }
        let first = made(of: noon)
        let day = try #require(first.queue.first { $0.orderedAssetIDs.contains("roll-9-0") })
        #expect(day.orderedAssetIDs.count == 4)
        let second = made(of: assets, around: first)
        #expect(second.queue.first { $0.id == day.id }?.orderedAssetIDs == day.orderedAssetIDs + late.sorted())
        #expect(second.queue.count == first.queue.count)
        #expect(made(of: noon, around: first).queue == first.queue)
    }

    /// Somebody has one photograph, and it is a plain one.
    @Test func aHandfulOfPhotographsMakesAFeed() {
        var (assets, _) = InventedRoll.days(1, framesPerDay: 1)
        let id = assets[0].stableID
        let signal = VisionSignals(
            assetID: id, aestheticScore: 0.7, featureVector: Array(repeating: 0.125, count: 64)
        )
        func made(junk: Double) -> [[String]] {
            var input = InventedRoll.input(assets: assets, signals: [id: signal])
            let numbers = 64 + JunkProbe.assetScalars(asset: assets[0], signal: signal).count
            func says(_ odds: Double) -> JunkProbe {
                JunkProbe(weights: Array(repeating: 0, count: numbers), bias: odds)
            }
            input.configuration.worthinessProbe = says(-0.3)
            input.configuration.junkProbe = says(junk)
            return ReplayPipeline.run(input).state.queue.map(\.orderedAssetIDs)
        }
        assets[0].hasCameraMetadata = true
        #expect(made(junk: -2) == [[id]])
        #expect(made(junk: 0.5).isEmpty)
    }

    /// Somebody gives the app twelve photographs, some of which it would never tell by itself: a
    /// dress on a bed, a table, and what the nursery sent. Each is there because they tapped on
    /// it. Whoever drags a finger over the rows takes every other take along, and vouches for
    /// none.
    @Test func whatSomebodyPickedForTheAppIsTold() {
        var (assets, _) = InventedRoll.days(12, framesPerDay: 1)
        for at in 8..<12 {
            assets[at].coordinate = nil
            assets[at].hasCameraMetadata = false
            (assets[at].pixelWidth, assets[at].pixelHeight) = (1200, 900)
        }
        func told(_ assets: [AssetRecord], werePicked: Bool = true) -> Set<String> {
            var signals: [String: VisionSignals] = [:]
            for asset in assets {
                let name = asset.stableID.split(separator: "-")
                let day = Int(name[1])!
                var look = [Double](repeating: 0, count: 64)
                look[day * 2 + Int(name[2])!] = 1
                // A little doubt about what nobody signed.
                look[62] = asset.hasCameraMetadata == false ? 1 : 0
                look[63] = day < 8 && day % 2 == 0 ? 0.5 : 0
                signals[asset.stableID] = VisionSignals(
                    assetID: asset.stableID, aestheticScore: 0.5,
                    isUtility: asset.isScreenshot,
                    sceneLabels: asset.isScreenshot
                        ? ["document", "screenshot"].map { SceneLabel($0, confidence: 0.9) } : [],
                    featureVector: look
                )
            }
            var input = InventedRoll.input(assets: assets, signals: signals)
            let scalars = JunkProbe.assetScalars(asset: assets[0], signal: signals[assets[0].stableID]!)
            var weights = [Double](repeating: 0, count: 64 + scalars.count)
            input.configuration.worthinessProbe = JunkProbe(weights: weights, bias: -1)
            (weights[62], weights[63]) = (0.4, 10)
            input.configuration.junkProbe = JunkProbe(weights: weights, bias: -3)
            input.wereChosen = werePicked
            return Set(ReplayPipeline.run(input).state.queue.flatMap(\.orderedAssetIDs))
        }
        #expect(told(assets) == Set(assets.map(\.stableID)))
        #expect(told(assets, werePicked: false).count < 4)
        // One of a screen among them is not told, and speaks against no other.
        var screen = assets[5]
        screen.stableID = "roll-12-0"
        screen.creationDate += 90 * 86_400
        (screen.pixelWidth, screen.pixelHeight, screen.isScreenshot) = (1179, 2556, true)
        #expect(told(assets + [screen]) == Set(assets.map(\.stableID)))
        let takes = assets.prefix(4).map { asset in
            var take = asset
            take.stableID += "-again"
            take.creationDate += 1
            return take
        }
        #expect(told(assets + takes).count < 8)

        // Two small ones that were saved one after the other, as whoever empties a chat does.
        // By itself the app shows no such pair.
        var (days, _) = InventedRoll.days(10, framesPerDay: 2)
        for at in 18..<20 {
            days[at].coordinate = nil
            days[at].hasCameraMetadata = false
            (days[at].pixelWidth, days[at].pixelHeight) = (1200, 900)
        }
        let pair = days.suffix(2).map(\.stableID)
        #expect(!told(days).isDisjoint(with: pair))
        #expect(told(days, werePicked: false).isDisjoint(with: pair))
    }

    /// The same through all of the making of a feed: every heart is on the post it was given to.
    @Test func aFeedMadeAnewKeepsWhatWasLovedWhole() {
        let first = ReplayPipeline.run(noonAndEvening(10)).state.queue
        var input = noonAndEvening(10)
        for post in first.prefix(4) {
            input.feedState.readerChoices.love(post, at: Self.midnight)
            input.feedState.likedPostIDs.insert(post.id)
        }
        let anew = ReplayPipeline.run(input).state.queue
        #expect(anew.map(\.id).sorted() == first.map(\.id).sorted())
        for post in first.prefix(4) {
            let again = anew.first { $0.id == post.id }
            #expect(again?.orderedAssetIDs == post.orderedAssetIDs)
            #expect(again?.headline == post.headline && again?.subhead == post.subhead)
        }
    }

    private static func open(_ depth: Int, of feed: [PostSpec]) -> StreamingRevealState {
        StreamingRevealPolicy.open(
            StreamingRevealState(), assembledQueueIDs: feed.map(\.id),
            publishedDepth: depth, promisedPosts: depth
        )
    }

    /// The first feed, and what a rebuild makes of it that began when three posts of it
    /// were promised.
    private func joinedWhileReading() -> (first: [PostSpec], second: [PostSpec]) {
        let sketch = ReplayPipeline.run(noonAndEvening(10).firstFeedInPieces()).state
        var again = noonAndEvening(10)
        again.feedState = FeedState().carryingPipelineResult(sketch)
        again.feedState.queue = Array(sketch.queue.prefix(3))
        again.feedState.streamingReveal = Self.open(3, of: sketch.queue)
        again.retainedQueueIsLocked = true
        return (sketch.queue, ReplayPipeline.run(again).state.queue)
    }

    /// The evenings of the days that were promised with their noon only. They wait for the next
    /// visit, unless somebody has come to them meanwhile.
    private func waiting(_ first: [PostSpec], _ second: [PostSpec]) -> Set<String> {
        Set(first.flatMap(\.orderedAssetIDs)).subtracting(second.flatMap(\.orderedAssetIDs))
    }

    /// The first feed tells noon and evening apart. The next one joins them, and somebody
    /// turned pages while it was made: what they saw comes back as they saw it, and what
    /// had joined it must not leave the feed with it.
    @Test func whatHadJoinedAPostTheReaderReachedIsStillThere() throws {
        let (first, second) = joinedWhileReading()
        #expect(first.count == 20)
        let waiting = waiting(first, second)
        #expect(waiting.count == 3)
        #expect(Set(waiting.map { $0.dropLast(2) })
            == Set(first.prefix(3).flatMap(\.orderedAssetIDs).map { $0.dropLast(2) }))
        for depth in 4...20 {
            var state = Self.open(depth, of: first)
            state.seenDepth = depth
            // In this order, as the app does it.
            let kept = StreamingRevealPolicy.keeping(
                reached: Array(first[3..<depth]),
                in: StreamingRevealPolicy.withoutCompany(
                    forReached: first, in: second, state: state
                ),
                state: state
            )
            #expect(kept.prefix(depth).map(\.id) == first.prefix(depth).map(\.id))
            let left = waiting.subtracting(first.prefix(depth).flatMap(\.orderedAssetIDs))
            #expect(kept.flatMap(\.orderedAssetIDs).sorted()
                == first.flatMap(\.orderedAssetIDs).filter { !left.contains($0) }.sorted())
            #expect(Set(kept.map(\.id)).count == kept.count)
            // It says what it said before it was joined, and no more.
            for post in kept {
                #expect(post.captionInputs?.assetCount == post.orderedAssetIDs.count)
            }
        }
    }

    /// Evenings that go on past midnight, each with an afternoon behind it. The last pass of the
    /// feed asks how much a picture is worth, and does nothing where nobody can say it. Those of
    /// one `scene` have something in common.
    private func nights(
        _ hours: [Double] = [20, 21, 22.5, 24.5, 25, 38, 39.5], scenes: [Int]? = nil,
        withLastPass isWhole: Bool = false
    ) -> ReplayPipelineInput {
        var (assets, signals) = InventedRoll.days(10, framesPerDay: hours.count)
        for at in assets.indices {
            let (day, shot) = at.quotientAndRemainder(dividingBy: hours.count)
            assets[at].creationDate = Self.midnight
                .addingTimeInterval((Double(day) * 96 + hours[shot]) * 3_600)
            var vector = [Double](repeating: 0, count: 160)
            vector[at] = 1
            if let scenes {
                vector[at] = 0.51.squareRoot()
                vector[assets.count + 3 * day + scenes[shot]] = 0.7
            }
            signals[assets[at].stableID]?.featureVector = vector
            signals[assets[at].stableID]?.aestheticScore = 0.8
        }
        var input = InventedRoll.input(assets: assets, signals: signals)
        if isWhole {
            let scalars = JunkProbe.assetScalars(asset: assets[0], signal: signals[assets[0].stableID]!)
            input.configuration.worthinessProbe = JunkProbe(
                weights: Array(repeating: 0, count: 160 + scalars.count), bias: 0.2
            )
        }
        return input
    }

    /// The first feed tells the night with the afternoon, and the next one with its evening.
    private func nightsWhileReading() -> (first: [PostSpec], second: [PostSpec]) {
        let sketch = ReplayPipeline.run(nights().firstFeedInPieces()).state
        var again = nights()
        again.feedState = FeedState().carryingPipelineResult(sketch)
        again.feedState.queue = Array(sketch.queue.prefix(3))
        again.feedState.streamingReveal = Self.open(3, of: sketch.queue)
        again.retainedQueueIsLocked = true
        return (sketch.queue, ReplayPipeline.run(again).state.queue)
    }

    /// Somebody gives a heart to an evening that has its night, and the feed is made anew. It is
    /// that post again, whether the last pass looks at it or not, and the next day has the rest,
    /// also when that has a heart too or every post does. And so it is the next time.
    @Test(arguments: [[20, 21, 22.5, 24.5, 25, 38, 39.5], [20, 21, 22.5, 24.5, 25, 38]], [false, true])
    func anEveningWithAHeartGetsItsNightBack(_ hours: [Double], withLastPass isWhole: Bool) {
        func feed(loving loved: [PostSpec], byName: Bool = true) -> [PostSpec] {
            var input = nights(hours, withLastPass: isWhole)
            for post in loved { input.feedState.readerChoices.love(post, at: Self.midnight) }
            if byName { input.feedState.likedPostIDs = Set(loved.map(\.id)) }
            return ReplayPipeline.run(input).state.queue
        }
        func pictures(_ feed: [PostSpec]) -> Set<Set<String>> { Set(feed.map { Set($0.orderedAssetIDs) }) }
        let first = feed(loving: []), moved = first.filter { $0.madeOf?.count == 2 }
        #expect(moved.count > 4)
        for post in moved.prefix(3) {
            var now = post
            for time in 1...2 {
                let anew = feed(loving: [now]), again = anew.first { $0.id == post.id }
                #expect(again?.orderedAssetIDs == post.orderedAssetIDs, "time \(time)")
                #expect(again?.headline == post.headline)
                #expect(pictures(anew) == pictures(first), "time \(time)")
                #expect(Set(anew.map(\.id)).count == anew.count)
                now = again ?? post
            }
        }
        for byName in [false, true] {
            let all = feed(loving: first, byName: byName)
            #expect(pictures(all) == pictures(first))
            #expect(Set(all.map(\.id)).isSuperset(of: moved.map(\.id)))
        }
    }

    /// The evening was put together from pictures that stood alone, and the day behind the night
    /// holds more of what was loved than any of them. It is not the loved post for that.
    @Test func theNextDayTakesNothingOfALovedEvening() {
        func feed(loving loved: PostSpec? = nil) -> [PostSpec] {
            var input = nights(
                [20.07, 21.93, 24.62, 25.07, 38.31], scenes: [0, 0, 1, 1, 2], withLastPass: true
            )
            if let loved {
                input.feedState.readerChoices.love(loved, at: Self.midnight)
                input.feedState.likedPostIDs = [loved.id]
            }
            return ReplayPipeline.run(input).state.queue
        }
        func shown(_ feed: [PostSpec]) -> Set<Set<String>> { Set(feed.map { Set($0.orderedAssetIDs) }) }
        let first = feed(), evenings = first.filter { $0.endOfItsEvening != nil }
        #expect(evenings.count == 10)
        for evening in evenings {
            let anew = feed(loving: evening)
            #expect(shown(anew) == shown(first))
            #expect(anew.first { $0.id == evening.id }.map { Set($0.orderedAssetIDs) }
                == Set(evening.orderedAssetIDs))
        }
    }

    /// Whoever hides an evening hides the night that was told with it, and not the day behind.
    @Test(arguments: [
        ([20.34, 22.56, 24.35, 25.18, 34.15, 35.64], [0, 0, 1, 1, 2, 2]),
        ([20.05, 21.58, 22.23, 24.41, 25.09, 35.72, 37.65, 37.66, 38.67], [0, 0, 0, 1, 1, 2, 2, 2, 2]),
    ], [false, true])
    func aHiddenEveningStaysAwayWithItsNight(
        _ day: (hours: [Double], scenes: [Int]), isFirstChapter: Bool
    ) {
        func feed(without hidden: PostSpec? = nil) -> [PostSpec] {
            var input = nights(day.hours, scenes: day.scenes, withLastPass: true)
            if let hidden {
                input.isFirstChapter = isFirstChapter
                input.feedState.readerChoices.hide(
                    HiddenChoice(post: hidden, hiddenAt: Self.midnight, isStory: true)
                )
                input.feedState.hiddenPostIDs = [hidden.id]
            }
            return ReplayPipeline.run(input).state.queue
        }
        let first = feed(), evenings = first.filter { $0.endOfItsEvening != nil }
        #expect(evenings.count > 5)
        for evening in evenings {
            let shown = Set(feed(without: evening).flatMap(\.orderedAssetIDs))
            #expect(shown.isDisjoint(with: evening.orderedAssetIDs))
            guard !isFirstChapter else { continue }
            #expect(shown == Set(first.flatMap(\.orderedAssetIDs)).subtracting(evening.orderedAssetIDs))
        }
    }

    /// The day that gave up its night was made of two posts. When the evening is hidden, or a
    /// picture of the night, nothing of that day goes with it.
    @Test func theDayForgetsTheNightItGaveAway() throws {
        func post(_ id: String, _ hours: [Double], _ axis: Int, _ off: Double = 0) -> Post {
            Post(name: id, pictures: hours.enumerated().map { at, hour in
                Picture(id: "\(id)\(at)", hour: hour, axis: axis + at, turned: Self.off(off))
            })
        }
        let told = try feed([
            post("evening", [20, 22, 23.5], 0), post("next", [24.5, 25.5, 38, 39], 4),
            post("sand", [38.01], 6, 0.7),
        ])
        #expect(pictures(told)
            == [["evening0", "evening1", "evening2", "next0", "next1"], ["next2", "sand0", "next3"]])
        let day = try #require(told.last)
        #expect(day.madeOf?.map(\.orderedAssetIDs) == [["next2", "next3"], ["sand0"]])
        #expect(day.madeOf?.first?.captionInputs?.assetCount == 2)
        func left(hiding evening: PostSpec?, never ids: Set<String> = []) -> [PostSpec] {
            StreamingRevealPolicy.withoutWhatWasHidden(
                in: [day], postIDs: Set([evening?.id].compactMap(\.self)), assetIDs: ids,
                choices: ReaderChoices(hidden: [evening].compactMap(\.self).map {
                    HiddenChoice(post: $0, hiddenAt: Self.midnight, isStory: true)
                })
            )
        }
        #expect(left(hiding: told[0]) == [day])
        #expect(left(hiding: nil, never: ["next0"]) == [day])
    }

    /// The night moved to its evening while somebody read that evening, or put it away. It
    /// stands alone then, and the afternoon it came from is still a post of its own.
    @Test func aNightThatComesBackIsNotTheNextDay() throws {
        let (first, second) = nightsWhileReading()
        let moved = second.filter { $0.madeOf?.count == 2 }
        #expect(!moved.isEmpty)
        for depth in 4...first.count {
            var state = Self.open(depth, of: first)
            state.seenDepth = depth
            let kept = StreamingRevealPolicy.keeping(
                reached: Array(first[3..<depth]),
                in: StreamingRevealPolicy.withoutCompany(
                    forReached: first, in: second, state: state
                ),
                state: state
            )
            #expect(Set(kept.map(\.id)).count == kept.count)
            #expect(Set(kept.flatMap(\.orderedAssetIDs)).isSuperset(of: second.flatMap(\.orderedAssetIDs)))
        }
        for evening in moved {
            let left = StreamingRevealPolicy.withoutWhatWasHidden(
                in: second, postIDs: [evening.id], assetIDs: [], choices: ReaderChoices()
            )
            #expect(Set(left.map(\.id)).count == left.count)
        }
        // Also where the day was two posts before.
        func post(_ id: String, _ hours: [Double], _ axis: Int, _ off: Double = 0) -> Post {
            Post(name: id, pictures: hours.enumerated().map { at, hour in
                Picture(
                    id: "\(id)\(at)", hour: hour, axis: axis - at, turned: Self.off(off), size: (4032, 3024)
                )
            })
        }
        let told = try feed([
            post("evening", [20, 22, 23.5], 5), post("next", [25.5, 34], 11), post("beach", [38], 10, 0.7),
        ])
        #expect(told.map(\.orderedAssetIDs)
            == [["evening0", "evening1", "evening2", "next0"], ["next1", "beach0"]])
        let parts = try #require(told.first?.madeOf)
        #expect(parts.map(\.orderedAssetIDs) == [["evening0", "evening1", "evening2"], ["next0"]])
        #expect(Set(parts.map(\.id)).isDisjoint(with: [told[1].id]))
    }

    /// The reader changes the year the feed begins with, and it is made anew under the post
    /// they are looking at. That one stays as they see it, and what would have joined it
    /// stands right behind it.
    @Test func aFeedMadeAnewUnderTheReaderLosesNobody() throws {
        let first = ReplayPipeline.run(noonAndEvening(10).firstFeedInPieces()).state
        let anew = ReplayPipeline.run(noonAndEvening(10)).state
        #expect(first.queue.count == 20)
        #expect(anew.queue.count == 10)
        var opened = 0
        for post in first.queue {
            let now = first.carryingPipelineResult(anew, reading: post.id).queue
            #expect(now.flatMap(\.orderedAssetIDs).sorted()
                == first.queue.flatMap(\.orderedAssetIDs).sorted())
            #expect(Set(now.map(\.id)).count == now.count)
            guard let place = anew.queue.firstIndex(where: { $0.id == post.id }) else {
                #expect(now == anew.queue)
                continue
            }
            opened += 1
            let other = try #require(
                anew.queue[place].orderedAssetIDs.first { !post.orderedAssetIDs.contains($0) }
            )
            #expect(now[place] == post)
            #expect(now[place + 1].orderedAssetIDs == [other])
            #expect(now[place + 1].captionInputs?.assetCount == 1)
            #expect(Array(now[..<place]) == Array(anew.queue[..<place]))
            #expect(Array(now[(place + 2)...]) == Array(anew.queue[(place + 1)...]))
        }
        #expect(opened == 10)
    }

    /// Somebody hides a post while the rebuild that puts it into another is running. Only
    /// that one goes, and what was beside it stands where the two would have stood.
    @Test func whatIsHiddenMeanwhileTakesNobodyWithIt() {
        let (first, second) = joinedWhileReading()
        for depth in 4...20 {
            let gone = first[depth - 1], current = first.filter { $0.id != gone.id }
            for forGood in [false, true] {
                var state = Self.open(depth - 1, of: current)
                state.seenDepth = depth - 1
                let late = Set(state.revealedPostIDs).subtracting(first.prefix(3).map(\.id))
                // In this order, as the app does it.
                let arrived = StreamingRevealPolicy.keeping(
                    reached: current.filter { late.contains($0.id) },
                    in: StreamingRevealPolicy.withoutCompany(
                        forReached: current, in: second, state: state
                    ),
                    state: state
                )
                let posts: Set = forGood ? [] : [gone.id]
                let pictures = Set(forGood ? gone.orderedAssetIDs : [])
                let left = StreamingRevealPolicy.withoutWhatWasHidden(
                    in: arrived, postIDs: posts, assetIDs: pictures,
                    choices: ReaderChoices(hidden: [
                        HiddenChoice(post: gone, hiddenAt: Self.midnight, isStory: !forGood),
                    ])
                ).filter {
                    !posts.contains($0.id) && pictures.isDisjoint(with: $0.orderedAssetIDs)
                }
                let waits = waiting(first, second)
                    .subtracting(current.prefix(depth - 1).flatMap(\.orderedAssetIDs))
                #expect(left.flatMap(\.orderedAssetIDs).sorted()
                    == current.flatMap(\.orderedAssetIDs).filter { !waits.contains($0) }.sorted())
                #expect(left.prefix(depth - 1).map(\.id) == current.prefix(depth - 1).map(\.id))
                #expect(Set(left.map(\.id)).count == left.count)
            }
        }
        // Where nothing was joined, nothing is taken apart.
        let gone = first[4]
        #expect(StreamingRevealPolicy.withoutWhatWasHidden(
            in: first, postIDs: [gone.id], assetIDs: Set(gone.orderedAssetIDs),
            choices: ReaderChoices()
        ) == first)
    }

    @Test func whatWasBesideAHiddenPostStandsInItsPlace() throws {
        let posts = [alone("sheep", 60, 5), alone("one", 12, 0), alone("kite", 90, 6),
                     alone("two", 12.5, 0, off: 1), alone("three", 12.9, 0, off: 1.1)]
        let feed = try feed(posts)
        #expect(pictures(feed) == [["sheep"], ["one", "two", "three"], ["kite"]])
        func left(_ hidden: PostSpec, isStory: Bool = true) -> [[String]] {
            pictures(StreamingRevealPolicy.withoutWhatWasHidden(
                in: feed, postIDs: isStory ? [hidden.id] : [],
                assetIDs: Set(isStory ? [] : hidden.orderedAssetIDs),
                choices: ReaderChoices(hidden: [
                    HiddenChoice(post: hidden, hiddenAt: Self.midnight, isStory: isStory),
                ])
            ))
        }
        for isStory in [true, false] {
            #expect(left(Self.prepared(posts[1]).spec, isStory: isStory)
                == [["sheep"], ["two"], ["three"], ["kite"]])
            #expect(left(Self.prepared(posts[3]).spec, isStory: isStory)
                == [["sheep"], ["one"], ["three"], ["kite"]])
            // Whoever hid the three of them has hidden each.
            #expect(left(feed[1], isStory: isStory) == [["sheep"], ["kite"]])
        }
        #expect(left(feed[0]) == pictures(feed))
    }

    // MARK: - A picture leaves

    /// What is left of this post when these are gone.
    private func left(_ post: PostSpec, without gone: Set<String>, _ posts: [Post]) -> PostSpec? {
        let known = posts.flatMap(\.pictures).map { ($0.id, Self.record($0)) }
        return post.removing(
            gone, assets: Dictionary(uniqueKeysWithValues: known),
            deviceTimeZone: .gmt, configuration: TuningConfiguration()
        )
    }

    /// Alone, the cake would have stayed when a guest was deleted, and the guests when the
    /// cake was. Joined, one picture took them all.
    @Test func aPictureThatLeavesTakesOnlyItsOwn() throws {
        let story = Post(name: "guests", pictures: [
            Picture(id: "a", hour: 12, axis: 0), Picture(id: "b", hour: 13, axis: 1),
        ])
        let lone = alone("cake", 14, 0, off: 0.7)
        for posts in [[story, lone], [lone, story]] {
            let joined = try feed(posts)
            #expect(joined.count == 1)
            func kept(_ gone: Set<String>) -> [String]? {
                left(joined[0], without: gone, posts)?.orderedAssetIDs
            }
            #expect(kept(["cake"]) == ["a", "b"])
            #expect(kept(["a"])?.sorted() == ["b", "cake"])
            #expect(kept(["b"])?.sorted() == ["a", "cake"])
            #expect(kept(["a", "b"]) == ["cake"])
            // One of two was never enough for the guests.
            #expect(kept(["a", "cake"]) == nil)
            #expect(kept(["a", "b", "cake"]) == nil)
            #expect(kept(["other"]) == joined[0].orderedAssetIDs)

            // The two guests are the post they were, in the place of the joined one.
            let guests = try #require(left(joined[0], without: ["cake"], posts))
            #expect(guests.id == joined[0].id && guests.trackID == joined[0].trackID)
            #expect(guests.headline == "guests" && guests.archetype == .montage)
            // Saved, opened, and one more deleted: as if they had never been joined.
            let opened = try JSONDecoder().decode(
                PostSpec.self, from: JSONEncoder().encode(guests)
            )
            #expect(left(opened, without: ["a"], posts) == nil)
            let cake = try #require(left(joined[0], without: ["a", "b"], posts))
            #expect(cake.archetype == .heroShot)
        }
    }

    /// A clip came to the two later, and one of them is deleted. The clip has a page still,
    /// and the words are true of it too.
    @Test func whatJoinedLaterIsStillDrawn() throws {
        func post(_ id: String, _ hour: Double, _ off: Double) -> Post {
            var post = alone(id, hour, 0, off: off)
            post.place = "Kyoto"
            return post
        }
        let posts = [post("noon", 12, 0), post("supper", 44, 0.7)]
        var clip = post("clip", 45, 0.75)
        clip.pictures[0].clip = true
        let trip = try #require(try feed(posts).first)
        #expect(trip.orderedAssetIDs == ["noon", "supper"])
        var grown = trip
        grown.orderedAssetIDs.append("clip")
        let rest = try #require(left(grown, without: ["supper"], posts + [clip]))
        #expect(rest.orderedAssetIDs == ["noon", "clip"] && rest.archetype == .montage)
        #expect(pages(rest, posts + [clip]) == [["noon"], ["clip"]])
        #expect(rest.subhead == "June 1 to 2, 2024")
        // The clip goes as well, and the picture is what it was.
        let one = try #require(left(rest, without: ["clip"], posts + [clip]))
        #expect(one.orderedAssetIDs == ["noon"] && one.archetype == .heroShot)
        #expect(one.headline == "noon")
    }

    @Test func eitherOfTwoLonePicturesStays() throws {
        for shape in [PostArchetype.heroShot, .photoDump, .montage] {
            var posts = [alone("one", 12, 0), alone("two", 12.5, 0, off: 1)]
            for at in posts.indices { posts[at].archetype = shape }
            let post = try feed(posts)[0]
            #expect(left(post, without: ["one"], posts)?.orderedAssetIDs == ["two"])
            #expect(left(post, without: ["two"], posts)?.orderedAssetIDs == ["one"])
        }
    }

    /// The town was what one of them knew. When that one is gone nobody says it.
    @Test func theWordsAreOfWhatIsLeft() throws {
        func post(_ id: String, _ hour: Double, _ off: Double, _ place: String?) -> Post {
            var post = alone(id, hour, 0, off: off)
            post.place = place
            return post
        }
        func words(_ places: [String?], without gone: Set<String>) throws -> [String]? {
            let posts = zip(["a", "b", "c"], places).enumerated().map {
                post($1.0, 12 + Double($0) / 2, Double($0) / 2, $1.1)
            }
            let joined = try feed(posts)
            #expect(joined.count == 1)
            return left(joined[0], without: gone, posts).map {
                #expect($0.captionInputs?.assetCount == $0.orderedAssetIDs.count)
                return [$0.headline, $0.subhead]
            }
        }
        let day = "June 1, 2024"
        #expect(try words(["Cannes", nil, nil], without: ["a"]) == [day, ""])
        #expect(try words(["Cannes", nil, nil], without: ["b"]) == ["Cannes", day])
        #expect(try words(["Cannes", "Cannes", nil], without: ["a"]) == ["Cannes", day])
        #expect(try words([nil, "Cannes", "Cannes"], without: ["a"]) == ["Cannes", day])
        #expect(try words([nil, "Cannes", nil], without: ["a"]) == [day, ""])
    }

    /// A supper on the second day is gone, and with it the second day.
    @Test func theDatesAreOfWhatIsLeft() throws {
        func post(_ id: String, _ hour: Double, _ off: Double) -> Post {
            var post = alone(id, hour, 0, off: off)
            post.place = "Kyoto"
            return post
        }
        let posts = [post("noon", 12, 0), post("walk", 14, 0.5), post("supper", 44, 0.7)]
        let trip = try feed(posts)
        #expect(trip.map(\.subhead) == ["June 1 to 2, 2024"])
        let one = try #require(left(trip[0], without: ["supper"], posts))
        #expect(one.headline == "Kyoto" && one.subhead == "June 1, 2024")
        #expect(one.orderedAssetIDs == ["noon", "walk"])
    }

    /// Pictures saved off a page are taken out of a finished feed the same way.
    @Test func aStrangersPictureTakesOnlyItself() throws {
        func post(_ strange: String) -> [Post] {
            func picture(_ id: String, _ hour: Double, _ axis: Int, _ off: Double) -> Picture {
                Picture(
                    id: id, hour: hour, axis: axis, turned: Self.off(off),
                    header: id != strange, size: id == strange ? (900, 1_200) : (3_024, 4_032)
                )
            }
            return [
                Post(name: "story", pictures: [picture("a", 12, 0, 0), picture("b", 13, 1, 0)]),
                Post(name: "lone", pictures: [picture("c", 14, 0, 0.7)]),
            ]
        }
        for strange in ["a", "b", "c"] {
            let posts = post(strange), joined = try feed(posts)
            #expect(pictures(joined) == [["a", "b", "c"]])
            let kept = PageSizes.removed(
                from: joined, assets: posts.flatMap(\.pictures).map(Self.record),
                signals: [:], choices: ReaderChoices(), deviceTimeZone: .gmt,
                configuration: TuningConfiguration()
            )
            #expect(pictures(kept) == [["a", "b", "c"].filter { $0 != strange }])
        }
    }

    /// Twenty times one picture is deleted, and ten times its neighbour went with it.
    @Test func noPictureGoesForAnother() {
        let input = noonAndEvening(10), queue = ReplayPipeline.run(input).state.queue
        let known = Dictionary(uniqueKeysWithValues: input.assets.map { ($0.stableID, $0) })
        for gone in known.keys.sorted() {
            let left = queue.compactMap {
                $0.removing(
                    [gone], assets: known, deviceTimeZone: .gmt,
                    configuration: input.configuration
                )
            }
            #expect(left.flatMap(\.orderedAssetIDs).sorted()
                == known.keys.filter { $0 != gone }.sorted())
            #expect(left.map(\.id) == queue.map(\.id))
        }
    }

    // MARK: - The opening

    /// What sees to the opening looks at it whether or not two posts further down are one.
    @Test func aJoinArrangesNoOpening() {
        for days in 1...4 {
            let input = noonAndEvening(days)
            let joined = ReplayPipeline.run(input).rankingResult
            let apart = ReplayPipeline.run(input.firstFeedInPieces()).rankingResult
            #expect(joined.posts.count < apart.posts.count)
            #expect(joined.arrangedOpening == apart.arrangedOpening)
        }
    }
}

extension ReplayPipelineInput {
    /// The first feed of this library, while no two of its pictures seemed to have anything in
    /// common: every occasion has a post of its own.
    func firstFeedInPieces() -> ReplayPipelineInput {
        var input = self
        input.isFirstChapter = true
        for (at, asset) in assets.enumerated() {
            guard let length = signals[asset.stableID]?.featureVector.count else { continue }
            var vector = [Double](repeating: 0, count: length)
            vector[at] = 1
            input.signals[asset.stableID]?.featureVector = vector
        }
        return input
    }
}
