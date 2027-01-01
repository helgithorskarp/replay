import Foundation
import Testing

@testable import ReplayCore

/// A day out that was told in pieces is one post, and what was only plain comes in where it
/// tells more of the day than the post did without it.
@Suite("A post tells its day")
struct WholeDayTests {
    struct Shot: Sendable {
        var id: String
        /// Minutes after ten in the morning of the day.
        var minute: Double
        /// Pictures on different axes have nothing in common, 1.41 apart.
        var axis: Int
        /// This far from where the axis begins.
        var off = 0.0
        var worth = 0.6
        var junk = 0.0
        var faces = 1
        var animal = false
        /// Taken 220 kilometres from home.
        var isOut = true
        /// Three of these fill a page. One that stands upright has it to itself.
        var isUpright = false
        var isClip = false
        /// It came without a place and without a camera's name.
        var isSent = false
        /// At sea and in a tunnel no phone knows where it is.
        var isLost = false
        /// What the pauses between the pictures make one occasion.
        var occasion = "day"
        /// So many degrees north of where the day out went.
        var north = 0.0
    }

    /// As many pictures, ten minutes apart, that have nothing in common.
    private static func shots(
        _ count: Int, _ name: String, from minute: Double, axis: Int, every: Double = 10, faces: Int = 1,
        animal: Bool = false, isOut: Bool = true
    ) -> [Shot] {
        (0..<count).map {
            Shot(
                id: "\(name)\($0)", minute: minute + Double($0) * every, axis: axis + $0, faces: faces,
                animal: animal, isOut: isOut
            )
        }
    }

    private static let start = Date(timeIntervalSince1970: 1_717_236_000)
    private static let home = Coordinate(latitude: 10, longitude: 20)
    private static let width = 64

    private static func post(
        _ name: String, _ shots: [Shot], place: String?, isRead: Bool = true, holiday: String? = nil
    ) -> PreparedPost {
        let dates = shots.map { start.addingTimeInterval($0.minute * 60) }, ids = shots.map(\.id)
        var inputs = CaptionInputs(
            startDate: dates.min()!, endDate: dates.max()!, season: .summer, assetCount: ids.count
        )
        // Read off a sign, so it goes where nothing says it any more.
        (inputs.placeName, inputs.placeWasRead) = (place, place != nil && isRead)
        inputs.deviceTimeZoneIdentifier = "GMT"
        inputs.holiday = holiday
        let shape: PostArchetype = ids.count == 1 ? .heroShot : .montage
        return PreparedPost(
            candidate: PostCandidate(
                id: name, clusterID: "day:\(name)", lens: .day, archetype: shape, orderedAssetIDs: ids,
                cropHints: [:], captionInputs: inputs,
                musicMood: MusicMoodVector(energy: 0.5, valence: 0.5, warmth: 0.5, night: 0),
                cohesionScore: 0.8, noveltySeed: 1
            ),
            spec: PostSpec(
                id: name, archetype: shape, orderedAssetIDs: ids, cropRects: [:], headline: name,
                subhead: "", trackID: "t", seed: 1,
                provenance: PostProvenance(lens: .day, clusterID: "day:\(name)", candidateID: name),
                cohesionScore: 0.8, captionInputs: inputs
            ),
            musicMatch: MusicMatch(
                track: MusicTrack(
                    id: "t", filename: "t.m4a", moodTags: [], bpm: 100, energy: 0.5, valence: 0.5,
                    loopable: true, license: "CC0"
                ),
                distance: 0, topMatches: []
            )
        )
    }

    /// The posts after the last pass, in the order of the ranking, and what they were before
    /// this step.
    private func feed(
        _ posts: [[Shot]], leaving left: [Shot] = [], choices: ReaderChoices = ReaderChoices(),
        liked: Set<String> = [], gone: Set<String> = [], hidden: [Shot] = [], first: Bool = false,
        places: [Int: String] = [:], towns: PlaceNameResolver? = nil, holidays: [Int: String] = [:],
        promised: [Shot] = [], standing: [Shot] = [], met: [[Shot]] = [], now: Double = 60 * 24 * 60,
        venues: [Int: String] = [:], otherPhones: Set<Int> = [], metVenue: String? = nil
    ) -> (before: [PostSpec], after: [PostSpec]) {
        // Somebody lives at one place and has been taking a picture a week there.
        var assets = (1...40).map { week in
            AssetRecord(
                stableID: "home\(week)", creationDate: Self.start.addingTimeInterval(-Double(week) * 7 * 86_400),
                coordinate: Self.home, timeZoneIdentifier: "UTC", hasCameraMetadata: true
            )
        }
        var signals: [String: VisionSignals] = [:], worth: [String: Double] = [:], events: [String: String] = [:]
        for shot in promised + standing + (met + posts).flatMap({ $0 }) + left + hidden {
            assets.append(AssetRecord(
                stableID: shot.id, creationDate: Self.start.addingTimeInterval(shot.minute * 60),
                coordinate: shot.isSent || shot.isLost ? nil : Coordinate(latitude: (shot.isOut ? 12 : 10) + shot.north, longitude: 20),
                timeZoneIdentifier: "UTC", mediaType: shot.isClip ? .video : .photo,
                duration: shot.isClip ? 8 : 0, hasCameraMetadata: !shot.isSent
            ))
            assets[assets.count - 1].pixelWidth = shot.isUpright ? 3_024 : 4_032
            assets[assets.count - 1].pixelHeight = shot.isUpright ? 4_032 : 3_024
            var vector = [Double](repeating: 0, count: Self.width)
            let turned = 2 * asin(shot.off / 2)
            vector[2 * shot.axis] = cos(turned)
            vector[2 * shot.axis + 1] = sin(turned)
            vector[Self.width - 1] = shot.junk
            signals[shot.id] = VisionSignals(
                assetID: shot.id, aestheticScore: 0.6,
                faceRects: (0..<shot.faces).map {
                    NormalizedRect(x: 0.1 + 0.2 * Double($0), y: 0.3, width: 0.15, height: 0.15)
                },
                sceneLabels: shot.animal ? [SceneLabel("animal", confidence: 0.8)] : [], featureVector: vector
            )
            worth[shot.id] = shot.worth
            events[shot.id] = shot.occasion
        }
        var configuration = TuningConfiguration.default
        var weights = [Double](repeating: 0, count: Self.width + 11)
        weights[Self.width - 1] = 10
        configuration.junkProbe = JunkProbe(weights: weights, bias: -3)
        var state = FeedState()
        state.readerChoices = choices
        state.likedPostIDs = liked
        // The library is still being read. This one stands further down than anybody has been.
        if !promised.isEmpty { state.queue = [Self.post("promised", promised, place: nil).spec] }
        // Or the feed is finished and has this one, and nobody has come to it yet.
        if !standing.isEmpty { state.queue = [Self.post("standing", standing, place: nil).spec] }
        // Or they met these half told, and this is the run that tells their days whole.
        if !met.isEmpty { state.queue = met.enumerated().map { Self.post("met\($0)", $1, place: nil).spec } }
        for at in state.queue.indices where metVenue != nil { state.queue[at].captionInputs?.venueName = metVenue }
        let byID = Dictionary(uniqueKeysWithValues: assets.map { ($0.stableID, $0) })
        let identity = PlaceIdentity.build(assets: assets, deviceTimeZone: .gmt)
        var context = RankingContext(
            assets: assets, signals: signals, clusters: [], feedState: state,
            referenceDate: Self.start.addingTimeInterval(now * 60), deviceTimeZone: .gmt,
            configuration: configuration, isFirstChapter: first, isStoryByStory: !promised.isEmpty || !met.isEmpty,
            metInPart: met.isEmpty ? [] : Set(state.queue.map(\.id)),
            placeIdentity: identity,
            placeNamer: towns.map {
                PlaceNamer(
                    resolver: $0, assets: assets, signals: signals, placeIdentity: identity, deviceTimeZone: .gmt
                )
            },
            faceAreaBar: 0.003, eventOfAsset: events, worthByID: worth,
            sameShot: SameShot.Context(assets: byID, signals: signals, configuration: configuration),
            offered: Set(left.map(\.id)).subtracting(hidden.map(\.id)), telling: { _, _ in nil }
        )
        context.feedIsFinished = !standing.isEmpty || !met.isEmpty
        var prepared = posts.enumerated().map {
            Self.post("p\($0)", $1, place: places[$0], isRead: towns == nil, holiday: holidays[$0])
        }
        var selected = Array(prepared.indices)
        var descriptors = prepared.map {
            FeedRanker.storyDescriptor(
                assetIDs: $0.spec.orderedAssetIDs, lens: .day, assetsByID: byID, signals: signals
            )
        }
        var sets = prepared.map { Set($0.spec.orderedAssetIDs) }
        var recipes = prepared.map { $0.spec.orderedAssetIDs.joined() }
        let law = PageLaw(assetsByID: byID, signals: signals)
        var fuller = FeedRanker.tellMore(
            selected: &selected, prepared: &prepared, descriptors: &descriptors, candidateAssetSets: &sets,
            candidateRecipes: &recipes, assetsByID: byID, assetSubjectKeys: [:], looseBar: 0.8, gone: gone,
            repeats: [], pageLaw: law, context: context
        )
        func told() -> [PostSpec] {
            state.queue.map { old in fuller.rejoined.first { $0.id == old.id } ?? old }
                + selected.map { prepared[$0].spec }
        }
        let before = told()
        var went = FeedRanker.tellTheOuting(
            selected: &selected, prepared: &prepared, descriptors: &descriptors, candidateAssetSets: &sets,
            candidateRecipes: &recipes, fuller: &fuller, assetsByID: byID, pageLaw: law, context: context
        )
        went += FeedRanker.gather(
            selected: &selected, prepared: &prepared, assetsByID: byID, context: context
        ).gone
        went += FeedRanker.tellTheOuting(
            selected: &selected, prepared: &prepared, descriptors: &descriptors, candidateAssetSets: &sets,
            candidateRecipes: &recipes, fuller: &fuller, beyondTheDay: true, assetsByID: byID, pageLaw: law,
            context: context
        )
        #expect(went.count + selected.count + state.queue.count == before.count)
        let came = FeedRanker.completeTheDays(
            selected: selected, prepared: &prepared, descriptors: &descriptors, candidateAssetSets: &sets,
            candidateRecipes: &recipes, gone: gone, fuller: &fuller, assetsByID: byID, pageLaw: law,
            context: context
        )
        let dayless = FeedRanker.tellTheOuting(
            selected: &selected, prepared: &prepared, descriptors: &descriptors, candidateAssetSets: &sets,
            candidateRecipes: &recipes, fuller: &fuller, inItsJourney: true, assetsByID: byID, pageLaw: law,
            context: context
        )
        for (index, venue) in venues { prepared[index].spec.captionInputs?.venueName = venue }
        for index in otherPhones { prepared[index].spec.provenance.eventIDs = ["day-elsewhere"] }
        let parts = FeedRanker.tellInParts(
            selected: &selected, prepared: &prepared, descriptors: &descriptors, candidateAssetSets: &sets,
            candidateRecipes: &recipes, fuller: &fuller, assetsByID: byID, context: context
        )
        let after = told()
        // Only what somebody hid does not come back with the rest of its day.
        let isAll = choices.hidden.isEmpty
        #expect(after.count + dayless.count + went.count + parts.gone.count == before.count + parts.born.count)
        #expect(Set(after.map(\.id)).count == after.count)
        #expect(!isAll || after.flatMap(\.orderedAssetIDs).count
            == before.flatMap(\.orderedAssetIDs).count + came.pictures)
        #expect(Set(after.flatMap(\.orderedAssetIDs)).count == after.flatMap(\.orderedAssetIDs).count)
        return (before, after)
    }
    private func pictures(_ feed: [PostSpec]) -> [[String]] { feed.map(\.orderedAssetIDs) }

    // MARK: - Pieces of one outing

    struct Case: Sendable, CustomTestStringConvertible {
        var what: String
        var one: [Shot]
        var two: [Shot]
        var areOne: Bool
        var testDescription: String { what }
    }
    private static func apart(
        _ what: String, _ first: Int, _ second: Int, hours: Double, isOut: Bool, faces: Int = 1, look: Double? = nil,
        animal: Bool = false, _ areOne: Bool
    ) -> Case {
        let one = shots(first, "a", from: 0, axis: 0, faces: faces, isOut: isOut)
        var two = shots(
            second, "b", from: one.last!.minute + hours * 60, axis: 14, faces: faces, animal: animal, isOut: isOut
        )
        if let look { (two[0].axis, two[0].off) = (0, look) }
        return Case(what: what, one: one, two: two, areOne: areOne)
    }

    @Test(arguments: [
        apart("a long lunch on a day out", 3, 3, hours: 2.5, isOut: true, true),
        apart("half a day apart on a day out", 3, 3, hours: 4, isOut: true, false),
        apart("half a day apart and back at the same view", 3, 3, hours: 4, isOut: true, look: 0.6, true),
        apart("two pictures five hours later on a day out", 3, 2, hours: 5, isOut: true, true),
        apart("two pictures seven hours later on a day out", 3, 2, hours: 7, isOut: true, false),
        apart("less than an hour apart at home", 3, 3, hours: 0.75, isOut: false, true),
        apart("a long lunch at home", 3, 3, hours: 2.5, isOut: false, false),
        apart("a long lunch at home, and the same scene", 3, 3, hours: 2.5, isOut: false, look: 0.5, true),
        apart("somebody, and somebody five hours later at home", 3, 2, hours: 5, isOut: false, true),
        apart("things, and things five hours later at home", 3, 2, hours: 5, isOut: false, faces: 0, false),
        apart("two things that have nothing in common at home", 1, 1, hours: 0.5, isOut: false, faces: 0, false),
        apart("people, and the cat at home", 3, 3, hours: 0.75, isOut: false, animal: true, false),
        apart("too much for one post", 7, 6, hours: 1, isOut: true, false),
        apart("much, and three more", 11, 3, hours: 1, isOut: true, true),
        apart("too much already", 12, 3, hours: 1, isOut: true, false),
    ])
    func whatBelongsTogetherIsOnePost(_ this: Case) {
        let (before, after) = feed([this.one, this.two])
        #expect(before.count == 2)
        #expect(after.count == (this.areOne ? 1 : 2))
        guard this.areOne else { return #expect(pictures(after) == pictures(before)) }
        // It keeps the name, the first picture and the song of the one that stood first.
        #expect(after[0].id == "p0" && after[0].orderedAssetIDs[0] == "a0")
        #expect(Set(after[0].orderedAssetIDs) == Set((this.one + this.two).map(\.id)))
        #expect(after[0].madeOf?.map(\.id) == ["p0", "p1"])
    }

    /// What stays in front is the post that stood first, and the nearest in time go together
    /// before the others.
    @Test func theNearestGoTogetherFirst() {
        let far = Self.shots(7, "a", from: 0, axis: 0), near = Self.shots(5, "b", from: 200, axis: 8)
        let middle = Self.shots(5, "c", from: 100, axis: 14)
        #expect(pictures(feed([far, near, middle]).after).map(\.count) == [12, 5])
        #expect(feed([far, near, middle]).after.map(\.id) == ["p0", "p1"])
    }

    /// A lone picture goes to the day of the journey beside it, one of them, and not at home.
    @Test func aLonePictureJoinsTheDayBesideIt() {
        let day = Self.shots(4, "a", from: 0, axis: 0)
        let next = Shot(id: "b", minute: 24 * 60, axis: 10), before = Shot(id: "c", minute: -24 * 60, axis: 12)
        #expect(pictures(feed([day, [next]]).after) == [["a0", "a1", "a2", "a3", "b"]])
        #expect(feed([day, [next], [before]]).after.count == 2)
        #expect(feed([Array(day.dropLast()), [next]]).after.count == 1)
        #expect(feed([Array(day.dropLast(2)), [next]]).after.count == 2)
        #expect(feed([day, [Shot(id: "b", minute: 60 * 60, axis: 10)]]).after.count == 2)
        func home(_ shot: Shot) -> Shot { var shot = shot; shot.isOut = false; return shot }
        #expect(feed([day.map(home), [home(next)]]).after.count == 2)
    }

    /// "New Year's Day" is said of one day only, and a picture of the next would take it away.
    @Test func aDayWithANameKeepsIt() {
        let day = Self.shots(4, "a", from: 0, axis: 0), next = Shot(id: "b", minute: 24 * 60, axis: 10)
        #expect(feed([day, [next]]).after.count == 1)
        #expect(feed([day, [next]], holidays: [0: "New Year's Day"]).after.count == 2)
        #expect(feed([day, [next]], holidays: [1: "New Year's Day"]).after.count == 2)
        // More of the same day has the same name.
        let more = Shot(id: "b", minute: 90, axis: 10), named = [0: "New Year's Day", 1: "New Year's Day"]
        #expect(feed([day, [more]], holidays: named).after.count == 1)
    }

    /// Somebody away opens the app every day. A post they have not come to does not take in one
    /// picture of each new day, and the first one of today is of a day that goes on.
    @Test func aPostThatStandsDoesNotReachOut() {
        let day = Self.shots(4, "a", from: 0, axis: 0), next = Shot(id: "b", minute: 24 * 60, axis: 10)
        let blurred = Shot(id: "x", minute: 9_000, axis: 30, worth: 0.01)
        func told(_ new: Shot) -> [[String]] {
            pictures(feed([[new]], leaving: [blurred], standing: day).after)
        }
        #expect(told(next) == [["a0", "a1", "a2", "a3"], ["b"]])
        // What is told of its own day goes to it.
        #expect(told(Shot(id: "b", minute: 90, axis: 10)) == [["a0", "a1", "a2", "a3", "b"]])
        #expect(feed([day, [next]], now: 26 * 60).after.count == 2)
        #expect(feed([day, [next]], now: 49 * 60).after.count == 1)
    }

    /// Three that a journey left over are a post of their own. Fewer are none, and one of them
    /// goes to the day beside it.
    @Test func whatAJourneyLeftOverIsNotTakenApart() {
        let others = (0..<10).map {
            [Shot(id: "o\($0)", minute: -Double(100 + 9 * $0) * 24 * 60, axis: 20 + $0, isOut: false)]
        }
        let day = Self.shots(4, "a", from: 0, axis: 0)
        let alone = [1, 2, 3].map { [Shot(id: "b\($0)", minute: Double($0) * 24 * 60, axis: 9 + $0)] }
        func told(_ count: Int) -> [Int] {
            pictures(feed(others + [day] + alone.prefix(count)).after).dropFirst(10).map(\.count)
        }
        #expect(told(3) == [4, 3])
        #expect(told(2) == [5, 1])
        #expect(told(1) == [5])
    }

    /// Two ports, and a dinner at sea between them that nobody can place. The first port keeps
    /// its name and one picture of the dinner, and the journey gathers what its days left over.
    /// Then the rest of the dinner belongs in there, and not somewhere else in the feed.
    @Test func theDayOfAJourneyGoesToItsPost() throws {
        let towns = try GazetteerFixture.resolver([
            GazetteerFixture.town("Great Haven", 12, 20, population: 330_000),
            GazetteerFixture.town("North Haven", 14, 20, population: 330_000),
        ])
        let others = (0..<10).map {
            [Shot(id: "o\($0)", minute: -Double(100 + 9 * $0) * 24 * 60, axis: 20 + $0, isOut: false)]
        }
        func lost(_ shot: Shot) -> Shot { var shot = shot; shot.isLost = true; return shot }
        let port = [
            Shot(id: "a0", minute: 0, axis: 0), Shot(id: "a1", minute: 70, axis: 1),
            Shot(id: "a2", minute: 540, axis: 2, isLost: true),
        ]
        func told(_ dinner: [Shot], next days: Double = 3, holiday: String? = nil) -> [Int] {
            let next = Shot(id: "c", minute: days * 24 * 60, axis: 3, north: 2)
            return pictures(feed(
                others + [port, [next], dinner], places: [10: "Great Haven", 11: "North Haven"], towns: towns,
                holidays: holiday.map { [12: $0] } ?? [:]
            ).after).dropFirst(10).map(\.count)
        }
        let dinner = Self.shots(2, "b", from: 541, axis: 5).map(lost)
        #expect(told(dinner) == [6])
        // Another evening is a story by itself, but not of a weekend.
        let second = [Shot(id: "b", minute: 24 * 60 + 60, axis: 0, off: 0.7)]
            + Self.shots(3, "d", from: 24 * 60 + 70, axis: 5)
        #expect(told(second) == [4, 4])
        #expect(told(second, next: 2) == [8])
        // A holiday is a post, and so is a dinner of ten.
        #expect(told(dinner, holiday: "New Year's Eve") == [4, 2])
        #expect(told(Self.shots(10, "b", from: 541, axis: 5, every: 7).map(lost)) == [4, 10])
        // What says where it was goes on saying it.
        #expect(told(Self.shots(2, "b", from: 541, axis: 5)).count == 2)
    }

    /// Two days in one town with a few pictures of each are one post, and nothing gets lost.
    /// A day with more to tell is a story by itself, and so is one of another stay. (Two of three
    /// pictures at most are gathered with their journey: `gather`.)
    @Test func twoSmallPostsOfAShortStayAreOne() throws {
        let towns = try GazetteerFixture.resolver([
            GazetteerFixture.town("Great Haven", 12, 20, population: 330_000),
            GazetteerFixture.town("North Haven", 14, 20, population: 330_000),
        ])
        let others = (0..<10).map {
            [Shot(id: "o\($0)", minute: -Double(100 + 9 * $0) * 24 * 60, axis: 20 + $0, isOut: false)]
        }
        let day = 24 * 60.0, first = Self.shots(4, "a", from: 0, axis: 0)
        func told(
            _ second: [Shot], _ third: [Shot] = [], in town: String = "Great Haven",
            holiday: String? = nil, now: Double = 40
        ) -> [Int] {
            let posts = others + [first, second] + (third.isEmpty ? [] : [third])
            let after = feed(
                posts, places: [10: "Great Haven", 11: town, 12: "Great Haven"], towns: towns,
                holidays: holiday.map { [11: $0] } ?? [:], now: now * day
            ).after
            return pictures(after).dropFirst(10).map(\.count)
        }
        let second = Self.shots(2, "b", from: 2 * day, axis: 5)
        #expect(told(second) == [6])
        #expect(told(Self.shots(2, "b", from: 3 * day + 60, axis: 5)) == [4, 2])
        #expect(told(Self.shots(3, "b", from: 2 * day, axis: 5)) == [4, 3])
        #expect(told(second, Self.shots(8, "c", from: day, axis: 8)) == [4, 2, 8])
        #expect(told(second, holiday: "New Year's Eve") == [4, 2])
        #expect(told(second, now: 2.5) == [4, 2], "the second day is not over")
        // Whoever was at home between the two went twice.
        #expect(told(second, [Shot(id: "h", minute: day, axis: 30, isOut: false)]) == [4, 2, 1])
        let north = second.map { shot in var shot = shot; shot.north = 2; return shot }
        #expect(told(north, in: "North Haven") == [4, 2])
        let home = second.map { shot in var shot = shot; shot.isOut = false; return shot }
        #expect(told(home) == [4, 2])
    }

    /// Two days in one state are not two days in one town: its name is said over the posts, and
    /// joins none of them.
    @Test func theNameOfAStateJoinsNothing() throws {
        let others = (0..<10).map {
            [Shot(id: "o\($0)", minute: -Double(100 + 9 * $0) * 24 * 60, axis: 20 + $0, isOut: false)]
        }
        let first = Self.shots(4, "a", from: 0, axis: 0), second = Self.shots(2, "b", from: 2 * 24 * 60, axis: 5)
        func told(_ list: String) throws -> [Int] {
            let towns = try GazetteerFixture.resolver(
                [GazetteerFixture.town("North Haven", 14, 20, population: 3_300)], lands: Lands(list)
            )
            return pictures(feed(others + [first, second], towns: towns, now: 40 * 24 * 60).after)
                .dropFirst(10).map(\.count)
        }
        let corners = "|XX|11 18,11 22,14 22,14 18||"
        #expect(try told("") == [4, 2])
        #expect(try told("Small Island|island|XX|12 20 10||") == [6])
        #expect(try told("Crete|island" + corners) == [6])
        #expect(try told("Utah|region" + corners) == [4, 2])
        // What joined them without the states in the list still does.
        #expect(try told("Utah|region|XX|12 20 10||\nLong Coast|coast|XX|12 20 100||") == [6])
    }

    /// A post that said where it was goes on saying it.
    @Test func theHeadingKeepsItsPlace() {
        let one = Self.shots(3, "a", from: 0, axis: 0), two = Self.shots(3, "b", from: 60, axis: 8)
        #expect(feed([one, two]).after.count == 1)
        // Nobody can tell the two of them by this name.
        #expect(feed([one, two], places: [0: "Weston Bay"]).after.count == 2)
    }

    /// An afternoon in a quarter of a city and in the middle of it was in the city. That is said
    /// when the feed is arranged, and asked here already. In two towns it was in neither.
    @Test func ofTwoQuartersTheHeadingSaysTheCity() throws {
        let towns = try GazetteerFixture.resolver([
            GazetteerFixture.town("Great Haven", 12, 20, population: 9_000_000),
            GazetteerFixture.town("Old Quay", 11.89, 20, population: 330_000),
            GazetteerFixture.town("North Haven", 12.6, 20, population: 60_000),
        ])
        func posts(_ north: Double, _ name: String) -> Int {
            let one = Self.shots(3, "a", from: 0, axis: 0)
            let two = Shot(id: "b", minute: 80, axis: 8, north: north)
            return feed([one, [two]], places: [0: "Great Haven", 1: name], towns: towns).after.count
        }
        #expect(posts(-0.11, "Old Quay") == 1)
        #expect(posts(0.6, "North Haven") == 2)
        // The same for what was left of the day.
        func pictures(_ north: Double) -> Int? {
            let one = Self.shots(3, "a", from: 0, axis: 0)
            let left = Shot(id: "x", minute: 80, axis: 20, worth: 0.35, north: north)
            return feed([one], leaving: [left], places: [0: "Great Haven"], towns: towns)
                .after.first?.orderedAssetIDs.count
        }
        #expect(pictures(0) == 4)
        #expect(pictures(-0.11) == 4)
        #expect(pictures(0.6) == 3)
    }

    /// Somebody has looked at it and said something about it.
    @Test func whatSomebodyLovedOrPutAwayStaysAsItIs() {
        let one = Self.shots(3, "a", from: 0, axis: 0), two = Self.shots(3, "b", from: 60, axis: 8)
        let plain = Shot(id: "x", minute: 12, axis: 20, worth: 0.25), loved = Self.post("p0", one, place: nil).spec
        #expect(feed([one, two], leaving: [plain]).after.count == 1)
        #expect(pictures(feed([one, two], leaving: [plain], liked: ["p0"]).after)[0] == ["a0", "a1", "a2"])
        let choices = ReaderChoices(loved: [LovedPost(post: loved, lovedAt: Self.start)])
        #expect(pictures(feed([one, two], leaving: [plain], choices: choices).after)[0] == ["a0", "a1", "a2"])
    }

    /// Whoever opens the app for the first time meets a day out in one post, with what is
    /// left of it. What stands behind the opening gets its day in the next pass.
    @Test func aFirstFeedTellsItsDaysToo() {
        let one = Self.shots(3, "a", from: 0, axis: 0), two = Self.shots(3, "b", from: 60, axis: 8)
        let plain = Shot(id: "x", minute: 12, axis: 20, worth: 0.25)
        #expect(pictures(feed([one, two], leaving: [plain], first: true).after)
            == pictures(feed([one, two], leaving: [plain]).after))

        let days = (0...DeviceFeedDefaults.openingPosts).map {
            Self.shots(3, "d\($0)", from: Double($0) * 1_440, axis: 0)
        }
        let left = days.indices.map {
            Shot(id: "x\($0)", minute: Double($0) * 1_440 + 12, axis: 20 + $0, worth: 0.25)
        }
        func full(_ first: Bool) -> [Bool] {
            feed(days, leaving: left, first: first).after.map { $0.orderedAssetIDs.count == 4 }
        }
        #expect(full(false) == days.map { _ in true })
        #expect(full(true) == days.indices.map { $0 < DeviceFeedDefaults.openingPosts })
    }

    /// Whoever turns the pages of a first feed quickly gets to its end before there is another.
    /// Behind the opening it stays as long as it was cut.
    @Test func aFirstFeedIsNoShorterBehindItsOpening() {
        let promised = DeviceFeedDefaults.openingPosts
        let days = (0..<promised + 4).map { day in
            [("a", 0.0, 0), ("b", 60.0, 8)].map { name, minute, axis in
                Self.shots(3, "\(name)\(day)-", from: Double(day) * 1_440 + minute, axis: axis)
            }
        }
        func lengths(_ first: Bool) -> [Int] {
            feed(days.flatMap { $0 }, first: first).after.map(\.orderedAssetIDs.count)
        }
        #expect(lengths(false) == days.map { _ in 6 })
        #expect(lengths(true) == Array(repeating: 6, count: promised) + Array(repeating: 3, count: 8))
    }

    // MARK: - What is left of a day

    struct Extra: Sendable, CustomTestStringConvertible {
        var what: String
        var shot: Shot
        var count = 3
        var isOut = true
        var comes: Bool
        var testDescription: String { what }
    }
    @Test(arguments: [
        Extra(what: "plain, and a minute after another", shot: Shot(id: "x", minute: 11, axis: 20, worth: 0.2), comes: true),
        Extra(what: "nothing to see", shot: Shot(id: "x", minute: 11, axis: 20, worth: 0.15), comes: false),
        Extra(what: "plain and far from all of it", shot: Shot(id: "x", minute: 50, axis: 20, worth: 0.25), comes: false),
        Extra(what: "plain, later, and like it", shot: Shot(id: "x", minute: 50, axis: 0, off: 0.9, worth: 0.25), comes: true),
        Extra(what: "where else the day went", shot: Shot(id: "x", minute: 50, axis: 20, worth: 0.35), comes: true),
        Extra(what: "a clip of where else the day went", shot: Shot(id: "x", minute: 50, axis: 20, worth: 0.25, junk: 0.1, isClip: true), comes: true),
        Extra(what: "a clip of nothing to see", shot: Shot(id: "x", minute: 50, axis: 20, worth: 0.15, junk: 0.1, isClip: true), comes: false),
        Extra(what: "a dull clip of another scene", shot: Shot(id: "x", minute: 50, axis: 0, off: 0.92, worth: 0.12, junk: 0.1, isClip: true), comes: true),
        Extra(what: "a clip of another scene that may be nothing", shot: Shot(id: "x", minute: 50, axis: 0, off: 0.92, worth: 0.22, junk: 0.22, isClip: true), comes: true),
        Extra(what: "a clip that is more likely an accident", shot: Shot(id: "x", minute: 50, axis: 0, off: 0.9, worth: 0.25, junk: 0.27, isClip: true), comes: false),
        Extra(what: "a clip somebody sent", shot: Shot(id: "x", minute: 50, axis: 0, off: 0.92, worth: 0.2, junk: 0.1, isClip: true, isSent: true), comes: true),
        Extra(what: "a dull clip somebody sent", shot: Shot(id: "x", minute: 50, axis: 0, off: 0.92, worth: 0.12, junk: 0.1, isClip: true, isSent: true), comes: false),
        Extra(what: "a dull clip of the same thing", shot: Shot(id: "x", minute: 50, axis: 0, off: 0.88, worth: 0.12, junk: 0.1, isClip: true), comes: false),
        Extra(what: "plain beside a fuller post", shot: Shot(id: "x", minute: 11, axis: 20, worth: 0.3), count: 5, comes: false),
        Extra(what: "fair beside a fuller post", shot: Shot(id: "x", minute: 11, axis: 20, worth: 0.36), count: 5, comes: true),
        Extra(what: "the same view a breath later", shot: Shot(id: "x", minute: 0.1, axis: 0, off: 0.7, worth: 0.35), comes: false),
        Extra(what: "three people where one was", shot: Shot(id: "x", minute: 0.1, axis: 0, off: 0.72, worth: 0.35, faces: 3), comes: true),
        Extra(what: "the same view an hour later", shot: Shot(id: "x", minute: 80, axis: 0, off: 0.5, worth: 0.35), comes: false),
        Extra(what: "four hours later and plain", shot: Shot(id: "x", minute: 270, axis: 20, worth: 0.4), comes: false),
        Extra(what: "clutter", shot: Shot(id: "x", minute: 11, axis: 20, worth: 0.3, junk: 0.4), comes: false),
        Extra(what: "of another phone in another town", shot: Shot(id: "x", minute: 11, axis: 20, occasion: "day-elsewhere"), comes: false),
        Extra(what: "two hours later at home", shot: Shot(id: "x", minute: 140, axis: 20, worth: 0.4, isOut: false), isOut: false, comes: false),
        Extra(what: "two hours later at home and like it", shot: Shot(id: "x", minute: 140, axis: 0, off: 0.7, worth: 0.4, isOut: false), isOut: false, comes: true),
    ])
    func whatTellsMoreComesIn(_ this: Extra) {
        let own = Self.shots(this.count, "a", from: 0, axis: 0, isOut: this.isOut)
        let (before, after) = feed([own], leaving: [this.shot])
        #expect(pictures(before) == [own.map(\.id)])
        #expect(after[0].orderedAssetIDs.contains("x") == this.comes)
        // By the clock, and behind the picture the post opens on.
        #expect(after[0].orderedAssetIDs[0] == "a0")
        #expect(after[0].orderedAssetIDs.filter { $0 != "x" } == own.map(\.id))
    }

    /// While the library is read a promised post takes in the rest of its day, and has as much
    /// to ask of it as one that is new. The rest of a day is no evening that came later.
    @Test(arguments: [(3, 0.3, true), (5, 0.3, false), (5, 0.36, true), (8, 0.36, false), (8, 0.5, true)])
    func aFullPostThatWasPromisedAsksForMore(_ count: Int, _ worth: Double, _ comes: Bool) {
        let own = Self.shots(count, "a", from: 0, axis: 0), x = Shot(id: "x", minute: 11, axis: 20, worth: worth)
        let (before, after) = feed([], leaving: [x], promised: own)
        #expect(pictures(before) == [own.map(\.id)])
        #expect(after[0].orderedAssetIDs.contains("x") == comes)
        #expect(after[0].orderedAssetIDs.filter { $0 != "x" } == own.map(\.id))
    }

    /// The same place twice, a year apart. Both days were read and both pictures look like what
    /// they showed, as they must. Any other post of the two would wait for the next visit.
    @Test func aThenAndNowOfTwoReadDaysDoesNotWait() {
        let year = 365 * 24 * 60.0
        let shots = [("then", 0, 0.0), ("now", year, 0), ("then again", 20, 0.3), ("now again", year + 20, 0.4)]
            .map { Shot(id: $0.0, minute: $0.1, axis: 0, off: $0.2) }
        func isTold(_ shape: PostArchetype) -> Bool {
            var assets: [String: AssetRecord] = [:], signals: [String: VisionSignals] = [:]
            for shot in shots {
                assets[shot.id] = AssetRecord(
                    stableID: shot.id, creationDate: Self.start.addingTimeInterval(shot.minute * 60),
                    timeZoneIdentifier: "UTC"
                )
                let turned = 2 * asin(shot.off / 2)
                signals[shot.id] = VisionSignals(
                    assetID: shot.id, aestheticScore: 0.6, featureVector: [cos(turned), sin(turned)]
                )
            }
            var state = FeedState(), reveal = StreamingRevealState()
            state.queue = shots.prefix(2).map { Self.post($0.id, [$0], place: nil).spec }
            (reveal.isOpen, reveal.revealedPostIDs, reveal.seenDepth) = (true, state.queue.map(\.id), 2)
            state.streamingReveal = reveal
            var both = Self.post("both", Array(shots.suffix(2)), place: nil), selected = [0], fuller = FeedRanker.FullerFeed()
            both.spec.archetype = shape
            let waiting = FeedRanker.holdBackWhatWasTold(
                selected: &selected, prepared: [both], fuller: &fuller, assetsByID: assets,
                context: RankingContext(
                    assets: shots.compactMap { assets[$0.id] }, signals: signals, clusters: [], feedState: state,
                    deviceTimeZone: .gmt, isStoryByStory: true
                )
            )
            #expect(selected + waiting == [0])
            return !selected.isEmpty
        }
        #expect(isTold(.thenAndNow))
        #expect(!isTold(.montage))
    }

    /// What somebody put away, what is like it, and what gave its seat to a better one.
    @Test func whatWasPutAwayStaysAway() {
        let own = Self.shots(3, "a", from: 0, axis: 0), plain = Shot(id: "x", minute: 11, axis: 20, worth: 0.25)
        #expect(pictures(feed([own], leaving: [plain]).after) == [["a0", "a1", "x", "a2"]])
        #expect(pictures(feed([own], leaving: [plain], gone: ["x"]).after) == [["a0", "a1", "a2"]])
        let away = Shot(id: "z", minute: 11.1, axis: 20, off: 0.2)
        let choices = ReaderChoices(hidden: [HiddenChoice(
            post: Self.post("h", [away], place: nil).spec, hiddenAt: Self.start, isStory: false
        )])
        #expect(pictures(feed([own], leaving: [plain], choices: choices, hidden: [away]).after) == [["a0", "a1", "a2"]])
        // What they hid was deleted since, and this is another take of it.
        var deleted = ReaderChoices(hidden: [HiddenChoice(
            post: Self.post("h", [away], place: nil).spec, hiddenAt: Self.start, isStory: true
        )])
        #expect(pictures(feed([own], leaving: [plain], choices: deleted).after) == [["a0", "a1", "x", "a2"]])
        deleted.hidden[0].keptOut = ["x"]
        #expect(pictures(feed([own], leaving: [plain], choices: deleted).after) == [["a0", "a1", "a2"]])
    }

    /// The same view, two days before in another post.
    @Test func whatAnotherPostShowsStaysOut() {
        let own = Self.shots(3, "a", from: 0, axis: 0), plain = Shot(id: "x", minute: 11, axis: 20, off: 0.4, worth: 0.25)
        func beside(_ off: Double) -> [String] {
            let other = [Shot(id: "o", minute: -5 * 24 * 60, axis: 20, off: off), Shot(id: "p", minute: -5 * 24 * 60 + 9, axis: 22)]
            return pictures(feed([own, other], leaving: [plain]).after)[0]
        }
        #expect(beside(0.1) == ["a0", "a1", "a2"])
        #expect(beside(1.2) == ["a0", "a1", "x", "a2"])
    }

    /// Three upright pictures have a page each. One more would put three of them on one page.
    @Test func thePicturesStayAsLargeAsTheyWere() {
        func upright(_ shot: Shot) -> Shot { var shot = shot; shot.isUpright = true; return shot }
        let own = Self.shots(3, "a", from: 0, axis: 0).map(upright), more = Shot(id: "x", minute: 3, axis: 10)
        #expect(pictures(feed([own], leaving: [upright(more)]).after) == [["a0", "a1", "a2"]])
        #expect(pictures(feed([own], leaving: [more]).after)[0].count == 4)
    }

    /// The hours after midnight belong to the evening. Whoever slept in between has begun
    /// another day, and what is photographed before breakfast is of that one.
    @Test func nobodySleepsInTheMiddleOfAPost() {
        // Ten in the morning is minute 0, so ten at night is 720. Where they are it is eleven.
        func evening(_ isOut: Bool) -> [Shot] { Self.shots(3, "a", from: 720, axis: 0, isOut: isOut) }
        func late(_ minute: Double, _ isOut: Bool) -> Shot {
            Shot(id: "b", minute: minute, axis: 10, isOut: isOut, occasion: "night")
        }
        for isOut in [false, true] {
            #expect(feed([evening(isOut), [late(850, isOut)]]).after.count == 1)
            // On a journey a picture that is alone goes to the day beside it.
            #expect(feed([evening(isOut), [late(990, isOut)]]).after.count == (isOut ? 1 : 2))
            #expect(pictures(feed([evening(isOut)], leaving: [late(850, isOut)]).after)[0].count == 4)
            #expect(pictures(feed([evening(isOut)], leaving: [late(990, isOut)]).after)[0].count == 3)
        }
    }

    /// However much is left, a post ends somewhere.
    @Test func aPostStaysAPost() {
        let own = Self.shots(3, "a", from: 0, axis: 0, every: 1)
        let much = (0..<20).map { Shot(id: "x\($0)", minute: 3 + Double($0) * 7, axis: 4 + $0, worth: 0.49) }
        let after = feed([own], leaving: much).after
        #expect(after.count == 1 && after[0].orderedAssetIDs.count <= 12)
        #expect(after[0].orderedAssetIDs.count > 5)
    }

    /// When the others are deleted it is the post it was.
    @Test func whatCameInCanGoAgain() throws {
        let own = Self.shots(3, "a", from: 0, axis: 0), plain = Shot(id: "x", minute: 11, axis: 20, worth: 0.25)
        let post = try #require(feed([own], leaving: [plain]).after.first)
        #expect(post.madeOf?.map(\.orderedAssetIDs) == [["a0", "a1", "a2"]] && post.id == "p0")
    }

    // MARK: - A day in its parts

    /// Dressing at home, the church in another town, and the dancing where they began.
    private static let wedding: (dressing: [Shot], church: [Shot], dancing: [Shot]) = {
        var church = shots(8, "church", from: 4 * 60, axis: 8)
        for at in church.indices { church[at].north = 0.2 }
        return (shots(7, "dress", from: 0, axis: 0), church, shots(8, "dance", from: 9 * 60, axis: 16))
    }()

    /// The dressing and the dancing in one post, and another of what was between them, is what
    /// the folding leaves of a wedding.
    @Test func aFullDayIsToldInItsParts() {
        let day = Self.wedding
        let (before, after) = feed([day.dressing + day.dancing, day.church])
        #expect(before.count == 2)
        #expect(Set(after.map { Set($0.orderedAssetIDs) })
            == Set([day.dressing, day.church, day.dancing].map { Set($0.map(\.id)) }))
        // Who showed most of a part goes on with it.
        #expect(after.first { $0.id == "p0" }?.orderedAssetIDs.contains("dance0") == true)
        #expect(after.first { $0.id == "p1" }?.orderedAssetIDs.contains("church0") == true)
    }

    /// The whole of it in one post becomes three, also in the first feed: what somebody has read
    /// there stays as it is.
    @Test(arguments: [false, true]) func onePostOfAWholeWeddingBecomesThree(isFirst: Bool) {
        let day = Self.wedding
        let after = feed([day.dressing + day.church + day.dancing], first: isFirst).after
        #expect(after.map(\.orderedAssetIDs.count).sorted() == [7, 8, 8])
    }

    /// An ordinary day is one post, and so is a full one that never turned or went to one place
    /// that has a name.
    @Test func otherDaysStayAsTheyAre() {
        let morning = Self.shots(6, "a", from: 0, axis: 0), evening = Self.shots(6, "b", from: 9 * 60, axis: 8)
        #expect(feed([morning + evening]).after.count == 1)
        let more = Self.shots(8, "b", from: 9 * 60, axis: 8)
        #expect(feed([morning + more]).after.count == 2)
        #expect(feed([morning + more], venues: [0: "Great Park"]).after.count == 1)
        #expect(feed([Self.shots(14, "a", from: 0, axis: 0, every: 20)]).after.count == 1)
        // The same number of posts with other pictures in them is no gain.
        let two = [morning + Array(more.prefix(7)), Self.shots(2, "c", from: 13 * 60, axis: 24, faces: 0)]
        #expect(pictures(feed(two).after) == pictures(feed(two).before))
        // Three of the evening are no post of their own.
        #expect(feed([Self.shots(11, "a", from: 0, axis: 0) + Self.shots(3, "b", from: 9 * 60, axis: 16)]).after.count == 1)
    }

    /// More than anybody swipes through is told in two, also where the day went on and on.
    @Test func whatIsMuchTooLongIsParted() {
        var day = Self.shots(20, "a", from: 0, axis: 0)
        for at in 9..<20 { day[at].minute += 20 }
        #expect(feed([day]).after.map(\.orderedAssetIDs.count).sorted() == [9, 11])
    }

    /// Three parts with a clear rest between them and nothing else that tells them apart: not
    /// cut in the middle of one, only because that would make two halves.
    @Test func aLongDayIsCutWhereItRested() {
        let day = (0..<3).flatMap { Self.shots(8, "s\($0)", from: Double($0) * 170, axis: 8 * $0) }.map {
            var shot = $0
            // Each opens and ends on the same view, so what comes after a rest is nothing new.
            if shot.id.hasSuffix("0") || shot.id.hasSuffix("7") { (shot.off, shot.axis) = (0, 0) }
            return shot
        }
        let parts = feed([day]).after.map { Set($0.orderedAssetIDs.map { $0.prefix(2) }) }
        #expect(parts.count == 3 && parts.allSatisfy { $0.count == 1 })
    }

    /// What somebody loves stays whole, and a new part never takes the id of what was hidden.
    @Test func aPartIsNobodyElse() {
        let day = Self.wedding, whole = day.dressing + day.dancing
        #expect(feed([whole], choices: Self.loving(whole)).after.count == 1)
        let others = Self.shots(4, "old", from: -9_000, axis: 26)
        for number in 1...2 {
            let old = Self.loving(others, as: "post:p0#turn\(number)").loved[0].post
            for choices in [
                ReaderChoices(hidden: [HiddenChoice(post: old, hiddenAt: Self.start, isStory: true)]),
                Self.loving(others, as: old.id),
            ] {
                let after = feed([whole], choices: choices, hidden: others).after
                #expect(after.count == 2 && !after.contains { $0.id == old.id })
            }
        }
    }

    private static func loving(_ shots: [Shot], as id: String = "p0") -> ReaderChoices {
        ReaderChoices(loved: [LovedPost(post: post(id, shots, place: nil).spec, lovedAt: start)])
    }

    /// The feed is made anew, and one post under the old id shows the whole day. The heart is on
    /// the church, so that comes back as it was loved, and the rest of the day has its parts.
    @Test func aLovedPartComesBackAndTheRestIsCut() throws {
        let day = Self.wedding, whole = day.dressing + day.church + day.dancing
        let church = [day.church[3]] + day.church[..<3] + day.church[4...]
        for liked in [Set<String>(), ["p0"]] {
            let after = feed([whole], choices: Self.loving(church), liked: liked).after
            #expect(after.count == 3)
            let loved = try #require(after.first { $0.id == "p0" })
            #expect(loved.orderedAssetIDs == church.map(\.id))
            #expect(Set(after.map { Set($0.orderedAssetIDs) })
                == Set([day.dressing, day.church, day.dancing].map { Set($0.map(\.id)) }))
        }
        // A post as an older version told it: the dressing and the dancing under one heart.
        let both = day.dressing + day.dancing
        let after = feed([whole], choices: Self.loving(both)).after
        #expect(after.first { $0.id == "p0" }?.orderedAssetIDs == both.map(\.id) && after.count == 2)
        // One of the day that nobody loved is no reason to break a loved post up, nor to lose it.
        #expect(feed([whole], choices: Self.loving(Array(whole.dropLast()))).after.count == 1)
    }

    /// One part was loved in a post of its own. It says when it was, so the two around it are
    /// still told apart, and nobody touches it.
    @Test func aLovedPostBetweenTheTwo() throws {
        let day = Self.wedding, church = Array(day.church.reversed())
        let after = feed([church, day.dressing + day.dancing], choices: Self.loving(church, as: "p0")).after
        #expect(after.first { $0.id == "p0" }?.orderedAssetIDs == church.map(\.id))
        #expect(after.map(\.orderedAssetIDs.count).sorted() == [7, 8, 8])
        // The way there was in the other post, and too short for one. It goes with the dressing,
        // which was nearest, and not to the post they loved.
        let inside = Array(day.church.dropFirst(2))
        let way = feed([inside, day.dressing + day.church.prefix(2) + day.dancing], choices: Self.loving(inside)).after
        #expect(way.first { $0.id == "p0" }?.orderedAssetIDs == inside.map(\.id))
        #expect(Set(way.map { Set($0.orderedAssetIDs) })
            == Set([day.dressing + day.church.prefix(2), inside, day.dancing].map { Set($0.map(\.id)) }))
    }

    /// Two pictures of the church stood in a post of their own, and that has a heart. It stays
    /// as it was loved, and the rest of the day has its parts all the same.
    @Test func aSmallLovedPostStaysAndTheRestIsCut() {
        let day = Self.wedding, pair = Array(day.church.prefix(2))
        let posts = [day.dressing + day.church.dropFirst(2) + day.dancing, pair]
        var both = Self.loving(day.church, as: "old")
        both.loved += Self.loving(pair, as: "p1").loved
        // Also where an older heart is on the whole church.
        for choices in [Self.loving(pair, as: "p1"), both] {
            let after = feed(posts, choices: choices).after
            #expect(after.first { $0.id == "p1" }?.orderedAssetIDs == pair.map(\.id))
            #expect(Set(after.map { Set($0.orderedAssetIDs) })
                == Set([day.dressing, pair, Array(day.church.dropFirst(2)), day.dancing].map { Set($0.map(\.id)) }))
        }
    }

    /// A few pictures after midnight have the next date over them. They stay as they are and
    /// keep nothing else from being told in its parts.
    @Test func theNightDoesNotKeepTheDayWhole() {
        let day = Self.wedding, whole = day.dressing + day.church + day.dancing
        let night = Self.shots(3, "night", from: 14.5 * 60, axis: 26)
        let after = feed([whole, night]).after
        #expect(after.first { $0.id == "p1" }?.orderedAssetIDs == night.map(\.id))
        #expect(after.map(\.orderedAssetIDs.count).sorted() == [3, 7, 8, 8])
        // In one post with the evening only the cut at midnight is left out.
        let late = Self.shots(8, "late", from: 14.5 * 60, axis: 16)
        #expect(Set(feed([day.dressing + day.church + late]).after.map { Set($0.orderedAssetIDs) })
            == Set([day.dressing, day.church + late].map { Set($0.map(\.id)) }))
    }

    /// The day is not cut between two pictures under one heart, or no post would show both.
    @Test func aSmallHeartIsNotCutInTwo() {
        let day = Self.wedding, pair = [day.dressing[6], day.church[0]]
        let after = feed([day.dressing + day.church + day.dancing], choices: Self.loving(pair)).after
        #expect(after.map(\.orderedAssetIDs.count).sorted() == [8, 15])
        #expect(after.first { $0.id == "p0" }?.orderedAssetIDs.contains("church0") == true)
    }

    /// The id says nothing of other photographs, and nobody else wears their heart.
    @Test func aHeartIsNotOnWhatOnlyHasItsId() {
        let day = Self.wedding, others = Self.shots(5, "old", from: -9_000, axis: 26)
        let after = feed([day.dressing + day.church + day.dancing], choices: Self.loving(others), hidden: others).after
        #expect(after.count == 3 && !after.contains { $0.id == "p0" })
    }

    /// Stops of four pictures, so many hours and degrees apart, that have nothing in common.
    private static func stops(_ count: Int, hours: Double, north: Double, more: Int = 0) -> [Shot] {
        (0..<count).flatMap { stop in
            var its = shots(4 + (stop == 0 ? more : 0), "s\(stop)", from: Double(stop) * (30 + hours * 60), axis: 5 * stop)
            for at in its.indices { its[at].north = Double(stop % 2) * north }
            return its
        }
    }

    /// A walk from one place to the next in one town is one outing. Only what is too long for a
    /// post is told in two, and by the clock.
    @Test func aWalkThroughATownIsNoTurn() throws {
        #expect(feed([Self.stops(3, hours: 0.75, north: 0.015, more: 1)]).after.count == 1)
        let sea = Self.stops(4, hours: 0.75, north: 0.015, more: 1), order = sea.map(\.id)
        let after = feed([sea]).after
        #expect(after.count == 2)
        let first = try #require(after.first { $0.orderedAssetIDs.contains("s00") }).orderedAssetIDs
        #expect(Set(first) == Set(order.prefix(first.count)) && (4...13).contains(first.count))
        // To the next town, or a long rest and then something else, is a turn.
        #expect(feed([Self.stops(3, hours: 0.75, north: 0.2, more: 1)]).after.count == 2)
        #expect(feed([Self.stops(3, hours: 1.5, north: 0, more: 1)]).after.count == 2)
    }

    /// Somebody opens the app at noon. The two posts of the morning are its two parts, and not
    /// some of the first with the second.
    @Test func twoPostsBecomeTheTwoParts() {
        let day = Self.wedding
        let after = feed([Array(day.dressing[..<5]) + day.church, Array(day.dressing[5...])], now: 6 * 60).after
        #expect(Set(after.map { Set($0.orderedAssetIDs) })
            == Set([day.dressing, day.church].map { Set($0.map(\.id)) }))
    }

    /// However often a day turned, it has no more parts than its length asks for.
    @Test func aDayHasNoMorePartsThanItIsLong() {
        #expect(feed([Self.stops(4, hours: 2, north: 0.2, more: 1)]).after.count == 2)
        #expect(feed([Self.stops(5, hours: 2, north: 0.2, more: 2)]).after.count == 3)
        // Nor fewer posts than it had.
        let lone = (0..<3).map { [Shot(id: "l\($0)", minute: 700 + Double($0) * 130, axis: 28 + $0, faces: 0, isOut: false)] }
        #expect(feed([Self.stops(3, hours: 2, north: 0, more: 1)] + lone).after.count == 4)
    }

    /// In a small library the parts of the day do not all stand at its end. Something else stands
    /// between them, and the last post stays the last.
    @Test func otherPostsStandBetweenTheParts() {
        let day = Self.wedding, whole = day.dressing + day.church + day.dancing
        func order(_ others: Int, at place: Int) -> [String] {
            var posts = (0..<others).map {
                [Shot(id: "o\($0)", minute: -Double(100 + 9 * $0) * 24 * 60, axis: 20 + $0 % 10, isOut: false)]
            }
            posts.insert(whole, at: place)
            return feed(posts).after.map { $0.orderedAssetIDs.count == 1 ? "." : String($0.orderedAssetIDs.contains("dress0") ? "1" : $0.orderedAssetIDs.contains("church0") ? "2" : "3") }
        }
        // The church keeps the place of the whole, for it has more of it than the others.
        #expect(order(10, at: 8).joined() == "...2...1...3.")
        #expect(order(10, at: 0).joined() == "2....1.....3.")
        // Where there is hardly anything else they follow each other as they were.
        #expect(order(2, at: 1).joined() == ".123.")
        #expect(order(0, at: 0).joined() == "123")
    }

    /// What another phone saw in another town, the animal, the last hours of an evening, a day
    /// with a name: none of it is taken apart or put together here.
    @Test func whatElseADayIsAskedFor() {
        let day = Self.wedding, both = day.dressing + day.dancing
        let there = Self.shots(4, "there", from: 180, axis: 26), cat = Self.shots(4, "cat", from: 180, axis: 26, animal: true)
        for (posts, phones) in [([both, there], Set([1])), ([both, cat], [])] {
            let after = feed(posts, otherPhones: phones).after
            #expect(after.count == 3 && after.contains { $0.orderedAssetIDs == posts[1].map(\.id) })
        }
        // Dancing until after midnight belongs to the evening, and alone it would be another date.
        let late = Self.shots(8, "late", from: 14.5 * 60, axis: 16)
        #expect(feed([day.dressing + late]).after.count == 1)
        #expect(feed([both], holidays: [0: "New Year's Day"]).after.allSatisfy { $0.captionInputs?.holiday != nil })
    }

    /// Whoever opens the app on the evening of such a day keeps what they get, so it has its
    /// parts by then. A feed is made for the last midnight.
    @Test func aFullDayHasItsPartsTheSameEvening() {
        let day = Self.wedding, itsMidnight = -10 * 60.0, theNextOne = 14 * 60.0
        let long = Self.shots(20, "a", from: 0, axis: 0), late = Self.shots(20, "a", from: 11.5 * 60, axis: 0)
        for now in [itsMidnight, theNextOne] {
            #expect(feed([long], now: now).after.count == 2)
            #expect(feed([late], now: now).after.count == 2)
        }
        #expect(feed([day.dressing + day.church], now: itsMidnight).after.count == 2)
    }

    /// One heart on the last of the dressing and the first of the church, and no post shows only
    /// these two: both parts together would be a post of more than there ever was.
    @Test func aHeartOnTwoPartsMakesNoLongerPost() {
        let day = Self.wedding, pair = [day.dressing[6], day.church[0]]
        let posts = [day.dressing + day.church.prefix(6), Array(day.church.suffix(2)) + day.dancing]
        #expect(feed(posts).after.count == 3)
        #expect(pictures(feed(posts, choices: Self.loving(pair, as: "old")).after) == pictures(feed(posts).before))
    }

    /// Some of what was hidden may stand among much else. By itself it would be back, so when
    /// the day is cut it goes, and nothing that was taken beside it goes with it: that is a part
    /// without it, or stands in the one before where it is too little for a post.
    @Test func whatWasHiddenIsNoPartByItself() {
        let day = Self.wedding, dressing = day.dressing.map(\.id), dancing = day.dancing.map(\.id)
        func parts(hiding count: Int) -> Set<Set<String>> {
            let hidden = ReaderChoices(hidden: [HiddenChoice(
                post: Self.post("gone", Array(day.dancing.prefix(count)), place: nil).spec, hiddenAt: Self.start, isStory: true
            )])
            return Set(pictures(feed([day.dressing + day.dancing], choices: hidden).after).map(Set.init))
        }
        #expect(parts(hiding: 4) == [Set(dressing), Set(dancing.dropFirst(4))])
        #expect(parts(hiding: 6) == [Set(dressing + dancing.dropFirst(6))])
        #expect(parts(hiding: 3) == [Set(dressing), Set(dancing)])
    }

    /// Somebody read a post that mixed the dressing with some of the church, while nothing else
    /// of that day was known. At the next visit the day is cut with it. It goes on as the part
    /// that it showed most of, and the church is told once and not in two posts at the same time.
    @Test func whatWasMetIsCutWithTheRestOfItsDay() {
        let day = Self.wedding
        func every(_ rest: Int) -> [Shot] { day.church.enumerated().filter { $0.offset % 2 == rest }.map(\.element) }
        let parts = Set([day.dressing, day.church, day.dancing].map { Set($0.map(\.id)) })
        let after = feed([every(1) + day.dancing], met: [day.dressing + every(0)]).after
        #expect(Set(pictures(after).map(Set.init)) == parts)
        #expect(after[0].id == "met0" && after[0].orderedAssetIDs == day.dressing.map(\.id))
        #expect(after[0].captionInputs?.assetCount == day.dressing.count)
        // Two were met, and one of them had a picture of the morning beside the church.
        let both = feed([day.dancing], met: [[day.church[0], day.dressing[2]] + day.church[1...], day.dressing.filter { $0.id != "dress2" }]).after
        #expect(both[0].orderedAssetIDs == day.church.map(\.id) && both[1].orderedAssetIDs[0] == "dress0")
        #expect(Set(pictures(both).map(Set.init)) == parts)
        // They met all of it, and this run has only another day to tell.
        let other = Self.shots(2, "other", from: -9_000, axis: 27)
        let all = feed([other], met: [day.dressing + every(0), every(1) + day.dancing]).after
        #expect(Set(pictures(all).map(Set.init)) == parts.union([Set(other.map(\.id))]))
    }

    /// A state is no one ground: a day that says it is cut like one that says only its date.
    @Test func aDayMetUnderAStateIsCut() throws {
        let day = Self.wedding, other = Self.shots(2, "other", from: -9_000, axis: 27)
        let towns = try GazetteerFixture.resolver(
            [GazetteerFixture.town("North Haven", 14, 20, population: 3_300)],
            lands: Lands("Utah|region|XX|11 18,11 22,14 22,14 18||\nSmall Island|island|XX|12 20 10||")
        )
        func told(_ name: String?, _ met: [[Shot]]) -> [Int] {
            pictures(feed([other], towns: towns, met: met, metVenue: name).after).map(\.count)
        }
        for met in [[day.dressing + day.church], [day.dressing + day.church, day.dancing]] {
            #expect(told("Utah", met) == told(nil, met))
        }
        #expect(told("Utah", [day.dressing + day.church]) == [8, 2, 7])
        #expect(told("Small Island", [day.dressing + day.church]) == [15, 2])
    }

    /// Posts that were met stay as they are where none tells the hours of another, where one post
    /// could show it all, and where this run is not the one that tells the day whole.
    @Test func whatWasMetStaysWhereNothingIsToldTwice() {
        let day = Self.wedding
        func isLeft(_ posts: [[Shot]], met: [[Shot]]) -> Bool {
            let (before, after) = feed(posts, met: met)
            return pictures(before) == pictures(after) && before.map(\.id) == after.map(\.id)
        }
        #expect(isLeft([day.church], met: [day.dressing, day.dancing]))
        let few = [day.dressing[0], day.church[0], day.church[2], day.church[4]], others = [day.church[1], day.church[3], day.church[5]]
        #expect(isLeft([others], met: [few]))
        #expect(feed([Array(day.church.suffix(4)) + day.dancing], standing: day.dressing + day.church.prefix(4)).after.count == 2)
    }
}
