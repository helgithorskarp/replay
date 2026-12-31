import Foundation
import Testing

@testable import ReplayCore

/// An animal at home is photographed on a hundred ordinary days, and none of them is an
/// occasion. A season of it is a post.
@Suite("The animal of the house by season")
struct SeasonsTests {

    private struct Shot {
        var id: String
        /// Days since the first of June 2024.
        var day: Int
        var minute = 0.0
        /// What it is of. Two of one thing are as far apart as `turned` makes them.
        var axis: Int
        /// The axis it turns to, and how far.
        var towards = 0
        var turned = 0.0
        var worth = 0.6
        var faces = 0
        var labels: [String: Double] = [:]
        var light: [Double]? = [0.3, 0.3, 0.3]
        var clip = false
        var favourite = false
        /// A wall refused it, and it has a heart in Photos.
        var refused = false
    }

    /// The first of June 2024 at noon.
    private let start = Date(timeIntervalSince1970: 1_717_243_200)

    /// The posts of the feed after the last look, or after what follows it, which gathers
    /// lone pictures. Those of `top` were in it before, and with `new` that feed is finished
    /// and these pictures came since.
    private func feed(
        _ posts: [PostSpec], under top: [PostSpec] = [], showing shown: [Shot], leaving left: [Shot],
        looked: Double = 1, choices: ReaderChoices = ReaderChoices(), kind: String = "dog",
        gathered: Bool = false, finishedBut new: Set<String>? = nil, whileItIsRead: Bool = false
    ) -> [PostSpec] {
        var assets: [AssetRecord] = []
        var signals: [String: VisionSignals] = [:]
        for shot in shown + left {
            assets.append(AssetRecord(
                stableID: shot.id,
                creationDate: start.addingTimeInterval(Double(shot.day) * 86_400 + shot.minute * 60),
                coordinate: Coordinate(latitude: 10, longitude: 10), timeZoneIdentifier: "UTC",
                mediaType: shot.clip ? .video : .photo, duration: shot.clip ? 8 : 0,
                pixelWidth: 3024, pixelHeight: 4032, isFavorite: shot.favourite,
                hasCameraMetadata: true
            ))
            var print = [Double](repeating: 0, count: 64)
            print[shot.axis] = cos(shot.turned)
            print[shot.towards] += sin(shot.turned)
            var signal = VisionSignals(
                assetID: shot.id, aestheticScore: 0.6,
                faceRects: (0..<shot.faces).map {
                    NormalizedRect(x: 0.1 + 0.3 * Double($0), y: 0.3, width: 0.2, height: 0.2)
                },
                sceneLabels: shot.labels.sorted { $0.key < $1.key }
                    .map { SceneLabel($0.key, confidence: $0.value) },
                featureVector: print,
                videoFrames: !shot.clip ? [] : (0..<4).map {
                    VideoFrameSignal(time: Double($0), aestheticScore: 0.6, isUtility: false, faceRects: [])
                }
            )
            signal.meanLinearRGB = shot.light
            signals[shot.id] = signal
        }
        var configuration = TuningConfiguration.default
        configuration.junkProbe = JunkProbe(weights: [Double](repeating: 0, count: 64 + 11), bias: -4)
        let byID = Dictionary(uniqueKeysWithValues: assets.map { ($0.stableID, $0) })
        var state = FeedState()
        state.readerChoices = choices
        state.queue = top
        // A photograph that is never to be shown is in no list but its own.
        let never = Set(choices.hidden.filter { !$0.isStory }.flatMap(\.assetIDs))
        let all = (shown + left).filter { !never.contains($0.id) }
        var context = RankingContext(
            assets: assets.filter { !never.contains($0.stableID) }, signals: signals, clusters: [], feedState: state,
            referenceDate: start.addingTimeInterval(86_400 * 900),
            deviceTimeZone: .gmt, configuration: configuration,
            evidenceFraction: looked, isStoryByStory: whileItIsRead, faceAreaBar: 0.003,
            eventOfAsset: Dictionary(uniqueKeysWithValues: all.filter { !$0.refused }.map { ($0.id, "day-\($0.day)") }),
            worthByID: Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0.worth) }),
            sameShot: SameShot.Context(
                assets: byID, signals: signals, configuration: configuration, plates: [:]
            ),
            offered: Set(all.filter { !$0.refused }.map(\.id)),
            hidden: assets.filter { never.contains($0.stableID) },
            loved: Dictionary(uniqueKeysWithValues: all.filter(\.refused).map { ($0.id, "day-\($0.day)") }),
            telling: { event, ids in Self.prepared(Self.post(event + FeedRanker.toldLast + ids[0], ids)) }
        )
        (context.feedIsFinished, context.newAssetIDs) = (new != nil, new ?? [])
        var prepared = posts.map(Self.prepared)
        var selected = Array(prepared.indices)
        var descriptors = prepared.map {
            FeedRanker.storyDescriptor(
                assetIDs: $0.spec.orderedAssetIDs, lens: .day, assetsByID: byID, signals: signals
            )
        }
        var sets = prepared.map { Set($0.spec.orderedAssetIDs) }
        var recipes = prepared.map { $0.spec.orderedAssetIDs.joined() }
        let outcome = FeedRanker.tellMore(
            selected: &selected, prepared: &prepared, descriptors: &descriptors,
            candidateAssetSets: &sets, candidateRecipes: &recipes, assetsByID: byID,
            assetSubjectKeys: Dictionary(uniqueKeysWithValues: all.filter {
                $0.axis >= animals
            }.map { ($0.id, kind) }),
            looseBar: 0.8, gone: [], pageLaw: PageLaw(assetsByID: byID, signals: signals),
            context: context
        )
        if gathered {
            _ = FeedRanker.gather(
                selected: &selected, prepared: &prepared, assetsByID: byID, context: context
            )
        }
        let queue = state.queue.map { post in outcome.rejoined.first { $0.id == post.id } ?? post }
        return queue + selected.map { prepared[$0].spec }
    }

    /// Whatever lies on this axis or beyond is an animal.
    private let animals = 40

    private static func post(_ name: String, _ ids: [String]) -> PostSpec {
        let date = Date(timeIntervalSince1970: 1_717_243_200)
        return PostSpec(
            id: "post:\(name)", archetype: .montage, orderedAssetIDs: ids,
            cropRects: [:], headline: name, subhead: name, trackID: "t", seed: 1,
            provenance: PostProvenance(lens: .day, clusterID: name, candidateID: name),
            cohesionScore: 0.8, captionInputs: CaptionInputs(
                startDate: date, endDate: date, season: .autumn, assetCount: ids.count
            )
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

    /// Posts of two people, months before the animal came.
    private func people(_ count: Int) -> [[Shot]] {
        (0..<count).map { n in
            [Shot(id: "o\(n)", day: -900 + 3 * n, axis: n % 20, faces: 1),
             Shot(id: "q\(n)", day: -900 + 3 * n, minute: 40, axis: (n + 9) % 20, worth: 0.5, faces: 1)]
        }
    }

    /// The animal of the house on a day: the same one in another corner of it.
    private func dog(
        _ n: Int, day: Int, worth: Double = 0.7, sure: Double = 0.8, apart: Double = 0.6
    ) -> Shot {
        Shot(
            id: "dog\(n)", day: day, axis: 40, towards: 41 + n, turned: acos((1 - apart * apart / 2).squareRoot()),
            worth: worth, labels: ["animal": 0.9, "dog": sure]
        )
    }
    /// Five days of one summer. The third is the best picture.
    private var summer: [Shot] {
        (0..<5).map { dog($0, day: 3 + 14 * $0, worth: $0 == 2 ? 0.8 : 0.7) }
    }

    /// The feed of so many people and these, by the pictures of each post.
    private func told(
        _ count: Int = 40, with more: [[Shot]] = [], leaving left: [Shot], looked: Double = 1,
        choices: ReaderChoices = ReaderChoices(), kind: String = "dog", gathered: Bool = false,
        whileItIsRead: Bool = false
    ) -> [[String]] {
        let all = people(count) + more
        return feed(
            all.map { Self.post($0[0].id, $0.map(\.id)) }, showing: all.flatMap(\.self),
            leaving: left, looked: looked, choices: choices, kind: kind, gathered: gathered,
            whileItIsRead: whileItIsRead
        ).map(\.orderedAssetIDs)
    }

    private func isOfTheAnimal(_ post: [String]) -> Bool { post[0].hasPrefix("dog") }

    /// Seasons and no single days: the seats of those are taken.
    private func seasons(_ feed: [[String]]) -> [[String]] {
        feed.filter { isOfTheAnimal($0) && $0.count > 1 }
    }

    // MARK: - What a season is

    @Test func aSummerOfTheDogIsOnePost() {
        // Forty posts have two seats for single days of it, and five days are left of seven.
        let more = [dog(10, day: -30), dog(11, day: -60)]
        let feed = told(leaving: summer + more)
        #expect(seasons(feed).count == 1)
        let post = seasons(feed).first ?? []
        #expect(post.count >= 3)
        // Behind its best picture the others stand as they were taken.
        #expect(post.dropFirst().sorted() == Array(post.dropFirst()))
        // Everything else is there and stands as it did.
        #expect(feed.filter { !isOfTheAnimal($0) } == people(40).map { $0.map(\.id) })
    }

    /// Nobody touches a post that was read, so a summer that is told from its first weeks would
    /// stay without the others. It waits until the library is known.
    @Test func whileTheLibraryIsReadASeasonWaits() {
        let more = [dog(10, day: -30), dog(11, day: -60)]
        let feed = told(leaving: summer + more, whileItIsRead: true)
        #expect(seasons(feed).isEmpty)
        #expect(feed.filter { !isOfTheAnimal($0) } == people(40).map { $0.map(\.id) })
    }

    /// The single days of the animal, so that whatever is left is a season's.
    private var days: [[Shot]] {
        [[dog(19, day: -200, apart: 1.2)], [dog(20, day: -230, apart: 1.2)], [dog(21, day: -260, apart: 1.2)]]
    }
    private func only(
        _ left: [Shot], among count: Int = 42, choices: ReaderChoices = ReaderChoices(),
        kind: String = "dog"
    ) -> [[String]] {
        let own = Set(days.joined().map(\.id))
        return told(count, with: days, leaving: left, choices: choices, kind: kind)
            .filter { isOfTheAnimal($0) && own.isDisjoint(with: $0) }
    }

    @Test func theBestOpensItAndTheRestFollowTheClock() {
        #expect(only(summer) == [["dog2", "dog0", "dog1", "dog3", "dog4"]])
        // Every start of the app shuffles its sets anew, and the order they came in is no reason.
        #expect(only(summer.reversed()) == only(summer))
    }

    @Test func itHasThreeToSixPicturesOfAsManyDays() {
        #expect(only(Array(summer.prefix(2))).isEmpty)
        #expect(only(Array(summer.prefix(3))).map(\.count) == [3])
        #expect(only((0..<9).map { dog($0, day: 3 + 9 * $0) }).map(\.count) == [6])
        // Three of one day, and two days: two days.
        var again = [dog(5, day: 3), dog(6, day: 3)]
        again[0].minute = 200
        again[1].minute = 400
        #expect(only(Array(summer.prefix(2)) + again).isEmpty)
        // The end of August and the first of September are two seasons.
        #expect(only([dog(0, day: 80), dog(1, day: 89), dog(2, day: 95)]).isEmpty)
    }

    @Test func theSamePictureAgainIsNoneOfThem() {
        // Two of these are .3 apart, and nobody sees the difference.
        #expect(only((0..<5).map { dog($0, day: 3 + 14 * $0, apart: 0.3) }).isEmpty)
    }

    /// The dog on the path is told in the post of a walk. Half a minute later it stands on
    /// the same path, and five minutes later it swims.
    @Test func anotherTakeOfAToldMinuteIsNoneOfThem() {
        func feed(after minutes: Double, heart: Bool = false, alone: Bool = false) -> [[String]] {
            var left = summer
            left[1].minute = minutes
            left[1].favourite = heart
            let walk = [dog(22, day: 17), Shot(id: "gate", day: 17, minute: 30, axis: 21),
                        Shot(id: "lake", day: 17, minute: 60, axis: 23)]
            return told(42, with: days + [alone ? [walk[0]] : walk], leaving: left)
        }
        func season(_ feed: [[String]]) -> [String]? { feed.first { $0.first == "dog2" } }
        #expect(season(feed(after: 0.75)) == ["dog2", "dog0", "dog3", "dog4"])
        #expect(season(feed(after: 5)) == ["dog2", "dog0", "dog1", "dog3", "dog4"])
        // What somebody loves is shown, and beside a lone one another take is company.
        #expect(feed(after: 0.75, heart: true).contains(["dog1", "dog0", "dog2", "dog3", "dog4"]))
        #expect(feed(after: 0.75, alone: true).contains(["dog22", "dog1"]))
    }

    @Test func anotherDogDoesNotJoin() {
        var friend = dog(9, day: 40, worth: 0.9)
        friend.axis = 62
        #expect(only(summer + [friend]) == [["dog2", "dog0", "dog1", "dog3", "dog4"]])
    }

    @Test func badLightAndAHiddenHeadDoNotOpenIt() {
        func after(_ change: (inout Shot) -> Void) -> [String] {
            var all = summer
            change(&all[2])
            return only(all).first ?? []
        }
        #expect(!after { $0.light = [0.09, 0.09, 0.09] }.contains("dog2"))
        #expect(!after { $0.light = [0.6, 0.2, 0.2] }.contains("dog2"))
        // A meadow is green.
        #expect(after {
            $0.light = [0.2, 0.3, 0.1]
            $0.labels["outdoor"] = 0.9
        }.first == "dog2")
        // Curled up it joins, and somebody else opens.
        let curled = after { $0.labels["dog"] = 0.35 }
        #expect(curled.contains("dog2") && curled.first != "dog2")
    }

    @Test func whoeverLivesInAHouseHasSeasons() {
        var cats = summer
        for n in cats.indices { cats[n].labels = ["animal": 0.9, "cat": 0.8] }
        #expect(only(cats, kind: "cat").count == 1)
    }

    /// A dog show is a thousand good pictures of two days. They make no season, and nobody
    /// waits for that. The dog at home has one.
    @Test func manyPicturesOfTwoDaysTakeNoTime() {
        let show = (0..<1_500).map { n in
            Shot(
                id: "dog-\(n)", day: n % 2 == 0 ? 3 : 23, minute: Double(n) / 10, axis: 40,
                towards: 41 + n / 2 % 12, turned: 0.5 + 0.3 * Double(n % 97) / 97, worth: 0.8,
                labels: ["animal": 0.9, "dog": 0.8]
            )
        }
        let home = (0..<3).map { n in
            var shot = dog(14 + n, day: 40 + 10 * n)
            shot.axis = 63
            return shot
        }
        for (left, season) in [(show, []), (show + home, [["dog14", "dog15", "dog16"]])] {
            let start = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
            let feed = only(left)
            #expect(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - start < 1_000_000_000)
            #expect(feed.filter { $0.count > 1 } == season)
        }
    }

    // MARK: - Where it stands

    @Test func itStandsAwayFromTheTopAndFromOtherPostsOfTheAnimal() {
        let all = (0..<24).map { dog($0 % 20, day: 3 + 23 * $0) }.enumerated().map { n, shot in
            var shot = shot
            shot.id = "dog-\(n)"
            return shot
        }
        let feed = told(90, leaving: all, gathered: true)
        let places = feed.indices.filter { isOfTheAnimal(feed[$0]) }
        let own = feed.indices.filter { seasons([feed[$0]]).count == 1 }
        #expect(own.count > 1)
        for place in own {
            #expect(place >= 10 && place < feed.count - 1)
            #expect(places.allSatisfy { $0 == place || abs($0 - place) > 4 })
        }
        #expect(places.count * 8 <= feed.count)
    }

    /// Twenty-four lone pictures of the small child are the widest gap between two posts of the
    /// dog. They are about to become six posts, and then there is no room among them.
    @Test func itCountsWhatIsAboutToBeGathered() throws {
        let child = (0..<24).map { n in
            [Shot(
                id: "baby\(n)", day: 200 + 2 * n, axis: n % 20, towards: 20 + n % 20,
                turned: n < 20 ? 0.7 : 1.1, faces: 1, labels: ["baby": 0.9]
            )]
        }
        let all = people(26), dogs = (0..<3).map { [dog(19 + $0, day: -200 - 30 * $0, apart: 1.2)] }
        let shown = all.prefix(12) + dogs.prefix(1) + child + dogs.dropFirst() + all.dropFirst(12)
        let posts = feed(
            shown.map { shots in
                var post = Self.post(shots[0].id, shots.map(\.id))
                if shots.count == 1 { post.archetype = .heroShot }
                return post
            }, showing: shown.flatMap(\.self), leaving: summer
        )
        // What the last step of the ranking makes of them.
        let after = posts.filter { post in
            Int(post.orderedAssetIDs[0].replacing("baby", with: "")).map { $0 % 4 == 0 } ?? true
        }
        #expect(posts.count - after.count == 18)
        let season = try #require(after.firstIndex { $0.provenance.clusterID == "subject:dog:2024S3" })
        for (at, post) in after.enumerated() where post.orderedAssetIDs[0].hasPrefix("dog") && at != season {
            #expect(abs(at - season) > 4, "\(at) and \(season)")
        }
    }

    @Test func oneInEightIsAboutTheAnimal() {
        let taken = (0..<5).map { [dog(12 + $0, day: -200 - 30 * $0, apart: 1.2)] }
        func count(_ people: Int) -> Int {
            seasons(told(people, with: taken, leaving: summer)).count
        }
        #expect(count(41) == 0)
        #expect(count(42) == 1)
    }

    /// A feed on a phone is finished: what comes, comes behind it, and only once.
    @Test func aFinishedFeedKeepsItsPosts() {
        let all = people(42) + days
        let up = all.map { Self.post($0[0].id, $0.map(\.id)) }
        let first = feed([], under: up, showing: all.flatMap(\.self), leaving: summer)
        #expect(first.prefix(45).map(\.id) == up.map(\.id))
        #expect(!first.dropFirst(45).contains { $0.orderedAssetIDs.count > 1 })
        // The last of it is about somebody else for long enough.
        let sorted = Array(up.suffix(3) + up.prefix(42))
        let then = feed([], under: sorted, showing: all.flatMap(\.self), leaving: summer)
        #expect(then.prefix(45).map(\.id) == sorted.map(\.id))
        #expect(then.last?.provenance.clusterID == "subject:dog:2024S3")
        let later = (5..<9).map { dog($0, day: 4 + 9 * $0) }
        let again = feed([], under: then, showing: all.flatMap(\.self), leaving: summer + later)
        #expect(again.filter { $0.provenance.clusterID.hasSuffix("2024S3") }.count == 1)
    }

    @Test func itWaitsUntilEverythingWasLookedAt() {
        #expect(seasons(told(with: days, leaving: summer, looked: 0.7)).isEmpty)
    }

    // MARK: - What the reader decided

    @Test func whatWasHiddenStaysHidden() {
        var choices = ReaderChoices()
        choices.hide(HiddenChoice(post: Self.post("x", ["dog2"]), hiddenAt: start, isStory: false))
        #expect(!only(summer, choices: choices).joined().contains("dog2"))
        // The post was put away. Others of that summer do not bring it back.
        choices = ReaderChoices()
        choices.hide(HiddenChoice(
            post: Self.post("subject:dog:2024S3", ["dog5", "dog6", "dog7"]), hiddenAt: start, isStory: true
        ))
        #expect(only(summer + (5..<8).map { dog($0, day: 6 + 9 * $0) }, choices: choices).isEmpty)
    }

    @Test func oneWithAHeartIsThatPostAgain() {
        var choices = ReaderChoices()
        choices.love(Self.post("subject:dog:2024S3", ["dog4", "dog0", "dog3"]), at: start)
        #expect(only(summer, choices: choices) == [["dog4", "dog0", "dog3"]])
    }

    // MARK: - A day in a collection

    /// The dog on the sofa stands in the collection of its year, and that afternoon was a
    /// birthday.
    @Test func aCollectionDoesNotTellItsDays() {
        let year = [dog(0, day: 3), dog(1, day: 20), dog(2, day: 37)]
        func after(_ cluster: String, _ left: [Shot]) -> [[String]] {
            let all = people(42)
            return feed(
                all.map { Self.post($0[0].id, $0.map(\.id)) } + [Self.post(cluster, year.map(\.id))],
                showing: all.flatMap(\.self) + year, leaving: left
            ).map(\.orderedAssetIDs)
        }
        let cake = Shot(id: "cake", day: 20, minute: 100, axis: 30, worth: 0.75, faces: 2)
        #expect(after("subject:dog:2024M01", [cake]).contains(["cake"]))
        // It stands behind everything that was there.
        #expect(after("subject:dog:2024M01", [cake]).filter { $0 != ["cake"] }
            == after("subject:dog:2024M01", []))
        // What a quarter of the year left over tells no day either.
        #expect(after("quarter:2024-Q2:residue:part-1", [cake]).contains(["cake"]))
        // A post about that day is about that day.
        #expect(!after("day:20", [cake]).contains(["cake"]))
        // An hour of it is told as on any other day.
        let party = [cake, Shot(id: "candles", day: 20, minute: 130, axis: 32, worth: 0.7, faces: 2)]
        #expect(after("subject:dog:2024M01", party).contains { Set($0) == ["cake", "candles"] })
    }

    // MARK: - No time is told twice

    /// What the feed holds of the animal with these collections of it, by cluster. Beside
    /// forty posts of people one collection is enough of it, beside a hundred it is not.
    private func collections(
        _ posts: [(cluster: String, shots: [Shot])], after told: [(cluster: String, shots: [Shot])] = [],
        leaving left: [Shot] = [], among others: Int = 40, finishedBut new: Set<String>? = nil,
        loving loved: [(cluster: String, shots: [Shot])] = []
    ) -> [String: [String]] {
        let all = people(others) + days
        var choices = ReaderChoices()
        loved.forEach { choices.love(Self.post($0.cluster, $0.shots.map(\.id)), at: start) }
        let feed = feed(
            all.map { Self.post($0[0].id, $0.map(\.id)) } + posts.map { Self.post($0.cluster, $0.shots.map(\.id)) },
            under: told.map { Self.post($0.cluster, $0.shots.map(\.id)) },
            showing: all.flatMap(\.self) + (posts + told).flatMap(\.shots), leaving: left, choices: choices,
            gathered: true, finishedBut: new
        ).filter { isOfTheAnimal($0.orderedAssetIDs) && $0.orderedAssetIDs.count > 1 }
        return Dictionary(feed.map { ($0.provenance.clusterID, $0.orderedAssetIDs) }) { one, _ in one }
    }

    /// A year of the animal goes through all of its seasons, whether it shows them or not.
    @Test func aSeasonThatAYearGoesThroughIsNotToldAgain() {
        func summers(beside days: [Int], of animal: String = "dog", among others: Int = 40) -> Int {
            let year = days.enumerated().map { dog(12 + $0, day: $1) }
            return collections([("subject:\(animal):2024M01", year)], leaving: summer, among: others)
                .count { $0.key.hasSuffix("2024S3") }
        }
        #expect(summers(beside: [-400, -350, -300]) == 1)
        #expect(summers(beside: [-90, 2, 120]) == 0)
        #expect(summers(beside: [-90, 120]) == 0)
        #expect(summers(beside: [-90, 2, 120], of: "cat") == 1)
        // A rare guest is welcome again.
        #expect(summers(beside: [-90, 2, 120], among: 100) == 1)
    }

    /// The best of both, as many as each of them had, behind the picture the first one opened on.
    @Test func twoCollectionsOfOneTimeAreOne() {
        let first = (0..<6).map { dog($0, day: -150 + 50 * $0, worth: 0.6) }
        let second = (6..<12).map { dog($0, day: -390 + 50 * $0, worth: $0 < 9 ? 0.8 : 0.5) }
        let before = (12..<15).map { dog($0, day: -800 + 20 * $0) }
        let years = [
            ("subject:dog:2024M01:part1", first), ("subject:dog:2024M01:part0", second),
            ("subject:dog:2022M01", before),
        ]
        let feed = collections(years)
        #expect(Set(feed.keys) == ["subject:dog:2024M01:part1", "subject:dog:2022M01"])
        #expect(feed["subject:dog:2024M01:part1"] == ["dog0", "dog1", "dog6", "dog2", "dog7", "dog8"])
        #expect(feed["subject:dog:2022M01"] == before.map(\.id))
        // A heart in Photos counts for more than how many there are.
        var loved = second
        for at in 3..<6 { loved[at].favourite = true }
        let more = collections([years[0], ("subject:dog:2024M01:part0", loved)])["subject:dog:2024M01:part1"] ?? []
        #expect(more.count == 6 && Set(more).isSuperset(of: ["dog0", "dog9", "dog10", "dog11"]))
        #expect(collections(years, among: 200).mapValues(\.count) == [
            "subject:dog:2024M01:part1": 6, "subject:dog:2024M01:part0": 6, "subject:dog:2022M01": 3,
        ])
    }

    /// Somebody has it, or is about to come to it.
    @Test func aTimeTheFeedHasToldIsNotToldAgain() {
        let told = (0..<6).map { dog($0, day: -150 + 50 * $0) }
        func new(_ days: [Int]) -> [String] {
            let more = days.enumerated().map { dog(6 + $0, day: $1) }
            let feed = collections([("subject:dog:new", more)], after: [("subject:dog:2024M01", told)])
            #expect(feed["subject:dog:2024M01"] == told.map(\.id))
            return feed["subject:dog:new"] ?? []
        }
        #expect(new([-100, 0, 60]).isEmpty)
        #expect(new([-600, -500, -400]) == ["dog6", "dog7", "dog8"])
    }

    /// The sofa again and again, or two days of it: too little is new to make a post of both.
    @Test func whatIsJoinedIsNoShorterThanItWas() {
        func joined(_ first: [Shot], _ second: [Shot]) -> [String: [String]] {
            collections([("subject:dog:first", first), ("subject:dog:second", second)])
        }
        let sofa = (0..<8).map { dog($0, day: $0 < 4 ? 10 * $0 : 10 * $0 - 35, apart: 0.42) }
        #expect(joined(Array(sofa[..<4]), Array(sofa[4...]))
            == ["subject:dog:first": ["dog0", "dog1", "dog2", "dog3"]])
        let twoDays = (0..<8).map { dog($0, day: $0 % 4 < 2 ? 1 : 9) }
        let days = joined(Array(twoDays[..<4]), Array(twoDays[4...]))
        #expect(days.keys.sorted() == ["subject:dog:first"] && days["subject:dog:first"]?.count == 4)
        // What fills it up is not the same view as a better one that came in.
        let own = (0..<4).map { dog($0, day: $0 < 3 ? 30 * $0 : 0, worth: 0.6) }
        let better = (1..<3).map { n in
            var shot = dog(n, day: 30 * n + 5, worth: 0.8)
            (shot.id, shot.turned) = ("better\(n)", shot.turned + 0.1)
            return shot
        }
        #expect(joined(own, better) == ["subject:dog:first": ["dog0", "dog3", "better1", "better2"]])
        // Two pictures are no season. Both stay as they are.
        #expect(joined(Array(sofa[..<2]), [sofa[4], sofa[5]]).mapValues(\.count)
            == ["subject:dog:first": 2, "subject:dog:second": 2])
    }

    /// Two halves of a year were counted as two before they were joined and as one afterwards.
    /// Opened again with nothing new, the feed then told the summer inside that year.
    @Test func openedAgainNoSeasonComes() {
        let years = (5..<17).map { dog($0, day: -150 + 50 * (($0 - 5) % 6) - ($0 < 11 ? 0 : 20), worth: 0.6) }
        for others in stride(from: 25, through: 100, by: 5) {
            // The last posts are not about the animal, or there would be no room for a season.
            let all = people(3) + days + people(others).dropFirst(3), shown = all.flatMap(\.self) + years
            var up = all.map { Self.post($0[0].id, $0.map(\.id)) }
            up.insert(Self.post("subject:dog:2024M01:part0", years[..<6].map(\.id)), at: 12)
            up.insert(Self.post("subject:dog:2024M01:part1", years[6...].map(\.id)), at: 20)
            let once = feed(up, showing: shown, leaving: summer, gathered: true)
            let again = feed([], under: once, showing: shown, leaving: summer, gathered: true)
            #expect(again.count == once.count, "\(others)")
        }
    }

    /// Nobody takes a picture out of the feed that somebody loves, for being one too many.
    @Test func noHeartIsLost() {
        func loved(_ numbers: Range<Int>, from day: Int) -> [Shot] {
            numbers.map { n in
                var shot = dog(n, day: day + 50 * (n - numbers.lowerBound))
                shot.favourite = true
                return shot
            }
        }
        let year = (0..<6).map { dog($0, day: -150 + 50 * $0) }
        let new = collections([("subject:dog:new", loved(6..<9, from: -100))], after: [("subject:dog:told", year)])
        #expect(new["subject:dog:new"] == ["dog6", "dog7", "dog8"] && new["subject:dog:told"] == year.map(\.id))
        func joined(_ one: [Shot], _ other: [Shot]) -> Set<String> {
            Set(collections([("subject:dog:first", one), ("subject:dog:second", other)]).values.joined())
        }
        // More than one post holds.
        let all = loved(0..<6, from: -150) + loved(6..<12, from: -145)
        #expect(joined(Array(all[..<6]), Array(all[6...])) == Set(all.map(\.id)))
        // Two of one day, and two that look alike.
        var alike = loved(6..<9, from: -100)
        alike[1].day = alike[0].day
        alike[2].turned = 0.1
        (alike[0].turned, alike[0].towards) = (0.1, alike[2].towards)
        let both = joined(year, alike)
        #expect(both.isSuperset(of: alike.map(\.id)))
    }

    /// An update makes the feed anew, and a collection somebody loved may not come again as it
    /// was. Then it tells nobody anything, and what tells its months does so for it.
    @Test func aHeartOnWhatTheFeedNoLongerShowsHidesNothing() {
        let loved = (0..<6).map { dog($0, day: -150 + 50 * $0) }
        let year = Array(loved[..<4]) + [dog(6, day: 60)], other = (7..<10).map { dog($0, day: 40 * ($0 - 8)) }
        let feed = collections(
            [("subject:dog:2024M01", year), ("subject:dog:other", other)],
            loving: [("subject:dog:2023M01", loved)]
        )
        // And what they love of it is not what has to make room.
        #expect(feed.keys.sorted() == ["subject:dog:2024M01"])
        #expect(Set(feed["subject:dog:2024M01"] ?? []).isSuperset(of: loved[..<4].map(\.id)))
        // Where it stands in the feed it is told.
        #expect(collections(
            [("subject:dog:2024M01", loved), ("subject:dog:other", other)],
            loving: [("subject:dog:2024M01", loved)]
        ).keys.sorted() == ["subject:dog:2024M01"])
    }

    /// Whoever loves the summer has not put the year around it away.
    @Test func aSeasonHidesOnlyItsOwnWeeks() {
        let summer = (0..<4).map { dog($0, day: 20 * $0) }, year = (4..<10).map { dog($0, day: -150 + 50 * ($0 - 4)) }
        let same = (4..<8).map { dog($0, day: 10 + 15 * ($0 - 4)) }
        func beside(_ other: [Shot], isLoved: Bool) -> Int? {
            let season = [("subject:dog:2024S3", summer)], other = [("subject:dog:2024M01", other)]
            let feed = isLoved ? collections(season + other, loving: season) : collections(other, after: season)
            #expect(feed["subject:dog:2024S3"]?.count == 4)
            return feed["subject:dog:2024M01"]?.count
        }
        for isLoved in [true, false] {
            #expect(beside(year, isLoved: isLoved) == 6, "\(isLoved)")
            #expect(beside(same, isLoved: isLoved) == nil, "\(isLoved)")
        }
    }

    /// Six pictures of four years are no telling of any of them.
    @Test func whatGoesThroughSeveralYearsTellsNone() {
        let years = (0..<6).map { dog($0, day: -900 + 200 * $0) }
        let one = (6..<12).map { dog($0, day: -150 + 50 * ($0 - 6)) }
        let before = (12..<15).map { dog($0, day: -800 + 20 * $0) }
        let all = [("subject:dog:2024M01", one), ("subject:dog:2022M01", before)]
        for feed in [
            collections(all, after: [("subject:dog:2021M01", years)]),
            collections([("subject:dog:2021M01", years)] + all),
        ] { #expect(feed.mapValues(\.count) == [
            "subject:dog:2021M01": 6, "subject:dog:2024M01": 6, "subject:dog:2022M01": 3,
        ]) }
    }

    /// A feed that is finished takes in no second telling either, unless it shows what is new.
    @Test func aFinishedFeedTellsNoTimeAgain() {
        let year = (0..<6).map { dog($0, day: -150 + 50 * $0) }
        let half = (6..<9).map { dog($0, day: -100 + 40 * ($0 - 6)) }
        func again(_ shots: [Shot], new: Set<String> = []) -> Bool {
            collections(
                [("subject:dog:half", shots)], after: [("subject:dog:2024M01", year)], finishedBut: new
            )["subject:dog:half"] != nil
        }
        #expect(!again(half))
        #expect(again(half, new: ["dog8"]))
        #expect(again((6..<9).map { dog($0, day: -900 + 40 * $0) }))
    }

    /// The second meets the first and the third, and they do not meet each other.
    @Test func aChainOfCollectionsIsOne() {
        let first = (0..<3).map { dog($0, day: 20 * $0) }
        let second = (3..<6).map { dog($0, day: 30 + 30 * ($0 - 3)) }
        let third = (6..<9).map { dog($0, day: 80 + 30 * ($0 - 6)) }
        for order in [[first, second, third], [first, third, second], [third, first, second]] {
            let feed = collections(order.enumerated().map { ("subject:dog:\($0)", $1) })
            #expect(feed.keys.sorted() == ["subject:dog:0"] && feed["subject:dog:0"]?.count == 6)
        }
    }

    /// Whoever puts a season of the dog away has not put the birthday away.
    @Test func aHiddenSeasonDoesNotHideItsDays() {
        let cake = Shot(id: "cake", day: 17, minute: 100, axis: 30, worth: 0.75, faces: 2)
        // More of the dog on one of those days, and the same view of it again.
        var sofa = dog(6, day: 17, worth: 0.75), again = dog(1, day: 150)
        (sofa.minute, again.id) = (200, "dog-again")
        func after(_ clusters: [String], _ left: [Shot]? = nil, isStory: Bool = true) -> [[String]] {
            var choices = ReaderChoices()
            for cluster in clusters {
                choices.hide(HiddenChoice(
                    post: Self.post(cluster, ["dog0", "dog1", "dog2"]), hiddenAt: start, isStory: isStory
                ))
            }
            return told(42, with: days, leaving: left ?? summer + [cake, sofa, again], choices: choices)
        }
        for cluster in ["subject:dog:2024S3", "subject:dog:2024M01", "gathered:dog1"] {
            for isStory in [true, false] {
                let feed = after([cluster], isStory: isStory)
                #expect(feed.contains(["cake"]))
                #expect(feed.filter { $0 != ["cake"] } == after([cluster], summer + [sofa, again], isStory: isStory))
                #expect(Set(feed.joined()).isDisjoint(with: ["dog0", "dog1", "dog2", "dog-again"]))
                // Photographs that are never to be shown close the half hour around them, and
                // the sofa was hours later.
                #expect(!isStory || !feed.joined().contains("dog6"))
            }
        }
        // A post about that day is about that day, whatever else was put away.
        #expect(!after(["day:17"]).contains(["cake"]))
        #expect(!after(["day:17", "subject:dog:2024S3"]).contains(["cake"]))
    }

    /// Nor what they gave a heart in Photos on one of those days, though a wall refused it.
    @Test func aHeartOnADayOfAHiddenSeasonIsTold() {
        var drawing = Shot(id: "drawing", day: 17, minute: 100, axis: 30, favourite: true, refused: true)
        func isTold(_ clusters: [String]) -> Bool {
            var choices = ReaderChoices()
            for cluster in clusters {
                choices.hide(HiddenChoice(
                    post: Self.post(cluster, ["dog0", "dog1", "dog2"]), hiddenAt: start, isStory: true
                ))
            }
            return told(42, with: days, leaving: summer + [drawing], choices: choices).joined()
                .contains("drawing")
        }
        #expect(isTold([]))
        #expect(isTold(["subject:dog:2024S3"]))
        #expect(!isTold(["day:17"]), "that day was put away")
        drawing.favourite = false
        #expect(!isTold([]))
    }

    /// Single pictures have only so many seats. Had its day counted, a good one would have got
    /// one before the weakest that did.
    @Test func aBetterPictureOfSuchADayNeedsNoFreeSeat() {
        let year = [dog(0, day: 3), dog(1, day: 20), dog(2, day: 37)], all = people(42)
        let lone = (0..<80).map {
            Shot(
                id: "lone\($0)", day: 100 + $0, axis: 20 + $0 % 18, towards: $0 / 18,
                turned: .pi / 4, worth: 0.7, faces: 2
            )
        }
        func isTold(_ worth: Double) -> Bool {
            let after = feed(
                all.map { Self.post($0[0].id, $0.map(\.id)) }
                    + [Self.post("subject:dog:2024M01", year.map(\.id))],
                showing: all.flatMap(\.self) + year,
                leaving: lone + [Shot(id: "cake", day: 20, minute: 100, axis: 38, worth: worth, faces: 2)]
            ).map(\.orderedAssetIDs)
            #expect(after.count { $0[0].hasPrefix("lone") } < 80)
            return after.contains(["cake"])
        }
        #expect(isTold(0.75))
        #expect(!isTold(0.65))
    }

    /// What the feed tells of these when the reader has put a post away.
    private func after(hiding cluster: String, _ hid: [Shot], isStory: Bool, leaving left: [Shot]) -> [[String]] {
        var choices = ReaderChoices()
        choices.hide(HiddenChoice(
            post: Self.post(cluster, hid.map(\.id)), hiddenAt: start, isStory: isStory
        ))
        return told(42, leaving: hid + left, choices: choices).filter { post in
            left.contains { $0.id == post[0] }
        }
    }

    /// A dog met on three days is no animal of the house, and flowers are no animal. Whoever
    /// puts a collection of them away does not get more of them from its days.
    @Test func aHiddenCollectionTakesItsSubjectWithIt() {
        var dogs = [dog(0, day: 3), dog(1, day: 17), dog(2, day: 31), dog(3, day: 3), dog(4, day: 17)]
        (dogs[3].minute, dogs[4].minute) = (20, 20)
        var sofa = dog(6, day: 17, worth: 0.75, apart: 1)
        sofa.minute = 45
        func flower(_ n: Int, _ day: Int, _ minute: Double) -> Shot {
            Shot(
                id: "flower\(n)", day: day, minute: minute, axis: 30, towards: 31 + n, turned: 0.65,
                worth: 0.75, labels: ["flower": 0.9, "plant": 0.9, "outdoor": 0.8]
            )
        }
        let flowers = [flower(0, 3, 0), flower(1, 17, 0), flower(2, 31, 0), flower(3, 3, 10), flower(4, 17, 10)]
        let more = [flower(5, 17, 4), flower(6, 31, 5)]
        var cake = Shot(id: "cake", day: 17, minute: 47, axis: 36, worth: 0.75, faces: 2)
        for isStory in [true, false] {
            for name in ["subject:dog:2024M01", "occasion:subject:dog:2024M01:part1:folded"] {
                #expect(after(hiding: name, dogs, isStory: isStory, leaving: [sofa]).isEmpty)
                // The rest of that day is told, and the dog does not come along with it.
                #expect(after(hiding: name, dogs, isStory: isStory, leaving: [sofa, cake]) == [["cake"]])
            }
            #expect(after(hiding: "subject:flower:2024M01", flowers, isStory: isStory, leaving: more).isEmpty)
            // Flowers were put away, and no dog.
            cake.minute = 12
            #expect(after(
                hiding: "subject:flower:2024M01", flowers, isStory: isStory, leaving: more + [cake]
            ) == [["cake"]])
            cake.minute = 47
        }
        var other = dog(6, day: 17, worth: 0.75, apart: 1)
        other.minute = 25
        #expect(after(hiding: "subject:flower:2024M01", flowers, isStory: true, leaving: [other]) == [["dog6"]])
    }

    /// What was cut out of a collection keeps its name. Where its pictures are of one day, it
    /// is about that day.
    @Test(arguments: ["occasion:subject:dog:2024M01:folded:part-1", "day:17"])
    func aPartOfACollectionIsAboutItsDay(name: String) {
        func cake(_ n: Int, _ minute: Double) -> Shot {
            Shot(id: "cake\(n)", day: 17, minute: minute, axis: 30, towards: 31 + n, turned: 0.7, worth: 0.75, faces: 2)
        }
        let later = [cake(1, 20), cake(2, 40)]
        #expect(after(hiding: name, [cake(0, 0)], isStory: true, leaving: later).isEmpty)
        #expect(after(hiding: name, [cake(0, 0)], isStory: true, leaving: [later[0]]).isEmpty)
        // Shown it has told its day, and that sitting is no second post.
        let all = people(42)
        let feed = feed(
            all.map { Self.post($0[0].id, $0.map(\.id)) } + [Self.post(name, ["cake0"])],
            showing: all.flatMap(\.self) + [cake(0, 0)], leaving: later
        ).map(\.orderedAssetIDs)
        #expect(feed.count { $0[0].hasPrefix("cake") } == 1)
    }
}
