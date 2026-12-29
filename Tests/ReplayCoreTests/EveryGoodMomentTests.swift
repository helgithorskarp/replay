import Foundation
import Testing

@testable import ReplayCore

/// Good pictures that every wall lets through and nobody picked: what was photographed
/// again and again, a bird met on a walk, one strong picture of an evening.
@Suite("Every good moment gets in")
struct EveryGoodMomentTests {

    private struct Shot {
        var id: String
        /// The occasion it belongs to, a day each.
        var day: Int
        var minute = 0.0
        /// Two pictures look alike when they stand on the same axis.
        var axis: Int
        /// How far they are from that axis, as prints are measured.
        var off = 0.0
        var worth = 0.5
        /// How sure the junk probe is.
        var junk = 0.02
        var score = 0.6
        var faces = 0
        var labels: [SceneLabel] = []
        var clip = false
        var header: Bool? = true
        /// It lost to another take of its shot, and no occasion knows it.
        var lost = false
        /// The animal in it.
        var animal: String?
        /// Its occasion, where a day has more than one.
        var event: String?
        /// Kilometres from home. Nil when no place came with it.
        var away: Double? = 0
        /// The classifier says it is a paper or a screen, and how many lines are on it.
        var utility = false
        var lines: Int?
    }

    private let start = Date(timeIntervalSince1970: 1_700_000_000)

    /// The pictures of every post, first to last, after the pass has run over `posts` in a
    /// library that also holds `left`. `queue` is the feed so far and `seen` what it shows.
    private func feed(
        _ posts: [[Shot]], leaving left: [Shot], loved: [PostSpec] = [],
        queue: [PostSpec] = [], seen: [Shot] = []
    ) -> [PostSpec] {
        pass(posts, leaving: left, loved: loved, queue: queue, seen: seen).posts
    }

    /// The same, and the posts of `queue` that got more pictures.
    private func pass(
        _ posts: [[Shot]], leaving left: [Shot], loved: [PostSpec] = [],
        queue: [PostSpec] = [], seen: [Shot] = []
    ) -> (posts: [PostSpec], rejoined: [PostSpec]) {
        var assets: [AssetRecord] = []
        var signals: [String: VisionSignals] = [:]
        var worth: [String: Double] = [:]
        var events: [String: String] = [:]
        var animals: [String: String] = [:]
        for s in posts.flatMap({ $0 }) + left + seen {
            assets.append(AssetRecord(
                stableID: s.id,
                creationDate: start.addingTimeInterval(Double(s.day) * 86_400 + s.minute * 60),
                coordinate: s.away.map { Coordinate(latitude: 10 + $0 / 111, longitude: 10) },
                mediaType: s.clip ? .video : .photo, duration: s.clip ? 3 : 0,
                pixelWidth: 3024, pixelHeight: 4032, hasCameraMetadata: s.header
            ))
            var vector = [Double](repeating: 0, count: 768)
            vector[s.axis] = cos(2 * asin(s.off / 2))
            vector[s.axis + 1] = sin(2 * asin(s.off / 2))
            // Both probes read their answer off a place of its own, too small to tell two
            // pictures apart by.
            vector[63] = log(s.junk / (1 - s.junk)) / 100
            vector[64] = log(s.worth / (1 - s.worth)) / 100
            signals[s.id] = VisionSignals(
                assetID: s.id, aestheticScore: s.score, isUtility: s.utility,
                faceRects: (0..<s.faces).map {
                    NormalizedRect(x: 0.1 + 0.2 * Double($0), y: 0.3, width: 0.15, height: 0.15)
                },
                sceneLabels: s.labels, featureVector: vector
            )
            signals[s.id]?.textRegionCount = s.lines
            animals[s.id] = s.animal
            guard !s.lost else { continue }
            worth[s.id] = s.worth
            events[s.id] = s.event ?? "day-\(s.day)"
        }
        var configuration = TuningConfiguration.default
        func probe(_ place: Int) -> JunkProbe {
            var weights = [Double](repeating: 0, count: 768 + 11)
            weights[place] = 100
            return JunkProbe(weights: weights, bias: 0)
        }
        configuration.junkProbe = probe(63)
        configuration.worthinessProbe = probe(64)
        let byID = Dictionary(uniqueKeysWithValues: assets.map { ($0.stableID, $0) })
        var state = FeedState()
        state.queue = queue
        state.readerChoices.loved = loved.map { LovedPost(post: $0, lovedAt: start) }
        let known = Set(events.keys)
        let context = RankingContext(
            assets: assets, signals: signals, clusters: [], feedState: state,
            referenceDate: start.addingTimeInterval(86_400 * 900),
            deviceTimeZone: .gmt, configuration: configuration,
            placeIdentity: PlaceIdentity(
                places: [.init(
                    centre: Coordinate(latitude: 10, longitude: 10),
                    dayIndices: Array(0..<40), visitStarts: [0]
                )],
                homeIndex: 0, homecomings: [:]
            ),
            faceAreaBar: 0.003, eventOfAsset: events, worthByID: worth,
            offered: known, takes: Set(byID.keys),
            telling: { event, ids in
                // Generation holds only what won at the wall for repeats.
                known.isSuperset(of: ids)
                    ? Self.post("\(event):told-last:\(ids.min() ?? "")", ids, of: byID) : nil
            }
        )
        var prepared = posts.enumerated().map { Self.post("p\($0)", $1.map(\.id), of: byID) }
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
            assetSubjectKeys: animals, looseBar: 0.8, gone: [],
            pageLaw: PageLaw(assetsByID: byID, signals: signals), context: context
        )
        return (selected.map { prepared[$0].spec }, outcome.rejoined)
    }

    private static func post(
        _ name: String, _ ids: [String], of assets: [String: AssetRecord]
    ) -> PreparedPost {
        let date = assets[ids[0]]?.creationDate ?? .distantPast
        let inputs = CaptionInputs(
            startDate: date, endDate: date, season: .autumn, assetCount: ids.count
        )
        let archetype: PostArchetype = ids.count == 1 ? .heroShot : .montage
        return PreparedPost(
            candidate: PostCandidate(
                id: name, clusterID: name, lens: .day, archetype: archetype,
                orderedAssetIDs: ids, cropHints: [:], captionInputs: inputs,
                musicMood: MusicMoodVector(energy: 0.5, valence: 0.5, warmth: 0.5, night: 0),
                cohesionScore: 0.8, noveltySeed: 1
            ),
            spec: PostSpec(
                id: "post:\(name)", archetype: archetype, orderedAssetIDs: ids,
                cropRects: [:], headline: name, subhead: name, trackID: "t", seed: 1,
                provenance: PostProvenance(lens: .day, clusterID: name, candidateID: name),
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

    private func pictures(_ posts: [[Shot]], leaving left: [Shot]) -> [[String]] {
        feed(posts, leaving: left).map(\.orderedAssetIDs)
    }

    /// Somebody at noon and somebody else a while later, and nothing that looks like the
    /// pictures of the tests. A few are weak ones, as in every feed. The first is of day 0.
    private func stories(_ count: Int = 24) -> [[Shot]] {
        (0..<count).map { day in
            let weak = day % 5 == 1
            return [
                Shot(id: "o\(day)", day: day * 3, axis: 2 * (day % 12), faces: 1),
                Shot(
                    id: "q\(day)", day: day * 3, minute: 40, axis: 2 * ((day + 5) % 12),
                    junk: weak ? 0.3 : 0.02, faces: 1
                ),
            ]
        }
    }

    /// Four presses for a sunset. The wall for repeats kept a dark film of it.
    private func sunset(
        day: Int = 100, minute: Double = 0, worth: Double = 0.57, junk: Double = 0.08
    ) -> [Shot] {
        let film = Shot(
            id: "film", day: day, minute: minute + 1, axis: 40, off: 0.1, worth: 0.1, junk: 0.2,
            score: 0.4, clip: true
        )
        let sun: [Shot] = (0..<3).map { press in
            let at = Double(press)
            return Shot(
                id: "sun\(press)", day: day, minute: minute + 0.2 * at, axis: 40, off: 0.1 * at,
                worth: press == 1 ? worth : worth - 0.1, junk: junk, lost: true
            )
        }
        return [film] + sun
    }

    // MARK: - A moment is judged by all its takes

    @Test func theBestTakeSpeaksForAMoment() {
        #expect(pictures(stories(), leaving: sunset()).contains(["sun1"]))
        #expect(pictures(stories(), leaving: sunset()).count == 25)
    }

    /// The post is made from the take that was kept and shows the other one, cut for it.
    @Test func itsPostIsAboutTheTakeItShows() throws {
        let post = try #require(
            feed(stories(), leaving: sunset()).first { $0.orderedAssetIDs == ["sun1"] }
        )
        #expect(post.cropRects["sun1"] != nil)
        #expect(post.videoTrims.isEmpty)
        #expect(post.archetype == .heroShot)
    }

    @Test func whoPressedTwiceDidNotCareAsMuch() {
        let two = sunset().filter { ["film", "sun1"].contains($0.id) }
        #expect(pictures(stories(), leaving: two).count == 24)
    }

    /// A label to order by is taken four times as well.
    @Test func whatIsPhotographedToLookItUpStaysOut() {
        #expect(pictures(stories(), leaving: sunset(worth: 0.5, junk: 0.34)).count == 24)
        #expect(pictures(stories(), leaving: sunset(worth: 0.8, junk: 0.6)).count == 24)
        var sent = sunset()
        for index in sent.indices {
            sent[index].header = false
            sent[index].away = nil
        }
        #expect(!pictures(stories(), leaving: sent).joined().contains("sun1"))
    }

    /// A page of notes, three times to be sure of it. That the classifier has no name for a
    /// picture says little where somebody pressed again. That it is writing still counts.
    @Test(arguments: [0.35, 0.9])
    func aPageOfWritingIsNoMoment(sure: Double) {
        let named = stories(30).map { $0.map { shot in
            var shot = shot
            shot.labels = [SceneLabel("people", confidence: 0.8)]
            return shot
        } }
        func isTold(lines: Int?, utility: Bool) -> Bool {
            var page = sunset(worth: 0.6, junk: 0.1)
            for index in page.indices {
                page[index].labels = [SceneLabel("wood_processed", confidence: sure)]
                (page[index].utility, page[index].lines) = (utility, lines)
            }
            return pictures(named, leaving: page).joined().contains("sun1")
        }
        #expect(isTold(lines: nil, utility: false))
        #expect(!isTold(lines: 12, utility: true))
        #expect(!isTold(lines: 40, utility: true))
    }

    /// On a day that is told it is no moment either, whichever take the wall for repeats
    /// kept. It joins only if it is as good as any other picture that does.
    @Test(arguments: ["wood_processed", "whiteboard"], [12, 40])
    func aPageOfWritingJoinsNoToldDay(label: String, lines: Int) {
        func day(best: Double, junk: Double, kept: Int) -> [String] {
            let page = (0..<3).map { press in
                Shot(
                    id: "page\(press)", day: 0, minute: 60 + 0.2 * Double(press), axis: 40,
                    off: 0.1 * Double(press), worth: press == 1 ? best : best - 0.05, junk: junk,
                    labels: [SceneLabel(label, confidence: 0.9)], lost: press != kept,
                    utility: true, lines: lines
                )
            }
            return pictures(stories(), leaving: page)[0]
        }
        #expect(day(best: 0.4, junk: 0.15, kept: 0) == ["o0", "q0"])
        #expect(day(best: 0.4, junk: 0.15, kept: 1) == ["o0", "q0"])
        #expect(day(best: 0.6, junk: 0.1, kept: 1) == ["o0", "q0", "page1"])
    }

    /// Along a buffet each tray looks like the next one. The one in the middle was not
    /// taken three times, and it is not the best of them.
    @Test func aRowOfThingsIsNoMoment() {
        let row = [("first", 0, 0.6), ("middle", 0.5, 0.57), ("last", 1, 0.5)].map {
            Shot(id: $0.0, day: 100, minute: $0.1, axis: 40, off: $0.1, worth: $0.2, junk: 0.08)
        }
        #expect(pictures(stories(), leaving: row).count == 24)
    }

    /// Pictures of a job, of which one passes for a picture of a person. The others say what
    /// it is.
    @Test func oneCleanTakeOfAJobIsNoMoment() {
        var job = sunset()
        for index in job.indices where job[index].id != "sun1" { job[index].junk = 0.8 }
        #expect(!pictures(stories(), leaving: job).joined().contains("sun1"))
        for index in job.indices.prefix(2) { job[index].junk = 0.1 }
        #expect(pictures(stories(), leaving: job).joined().contains("sun1"))
    }

    /// The same flowers from a step further back are not company.
    @Test func itsPostIsNotFilledWithTheOtherTakes() {
        var back = sunset(worth: 0.5)[2]
        (back.id, back.off, back.minute, back.lost) = ("back", 0.6, 3, false)
        let after = pictures(stories(), leaving: sunset() + [back])
        #expect(after.filter { !$0[0].hasPrefix("o") } == [["sun1"]])
    }

    /// The day has a post of that hour, and it has room.
    @Test func inAToldDayItIsOneMorePictureOfThatHour() {
        let after = pictures(stories(), leaving: sunset(day: 0, minute: 60))
        #expect(after.count == 24)
        #expect(after[0] == ["o0", "q0", "sun1"])
        // In the evening it is no picture of that post, and the day is told.
        #expect(pictures(stories(), leaving: sunset(day: 0, minute: 400)) == pictures(stories(), leaving: []))
    }

    /// Something seen twenty minutes before the post of that afternoon begins is not another
    /// story either. In the evening there may be one.
    @Test func anHourThatIsToldGetsNoSecondPost() {
        func told(after minutes: Double) -> [[String]] {
            var drive = sunset(day: 0, minute: 40 + minutes)
            for index in drive.indices { drive[index].event = "drive" }
            return pictures(stories(), leaving: drive).filter { $0.contains("sun1") }
        }
        #expect(told(after: 20) == [])
        #expect(told(after: 300) == [["sun1"]])
    }

    /// A race, a parade, an air show: every picture is asked about all of its quarter of an
    /// hour, and there are two thousand of them. That took five seconds of work.
    @Test(arguments: [18, 100])
    func aRaceTakesNoTime(looks: Int) {
        let race: [Shot] = (0..<2_000).map { press in
            let at = Double(press) / 2_000
            return Shot(
                id: "race\(press)", day: 300, minute: 14 * at, axis: 66 + press % looks,
                off: 0.0001 * Double(press % 97), worth: 0.7 + 0.1 * at, lost: press % 5 != 0
            )
        }
        // What this thread works, and not how long it waits for the other tests.
        let start = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
        _ = pictures(stories(), leaving: race)
        #expect(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - start < 1_500_000_000)
    }

    /// The feed has the moment already, by another take or by the thing seen from beside.
    @Test func aMomentTheFeedShowsIsNotToldTwice() {
        let shown = [Shot(id: "seen", day: 100, minute: 2, axis: 40, off: 0.6, faces: 1)]
        #expect(!pictures(stories() + [shown], leaving: sunset()).joined().contains("sun1"))
    }

    /// Of the dog of the house there are such moments every week.
    @Test func theAnimalOfTheHouseKeepsItsShare() {
        let dogs: [Shot] = (0..<48).map { number in
            let (week, press) = (number / 4, Double(number % 4))
            return Shot(
                id: "dog\(number)", day: 100 + 7 * week, minute: press, axis: 28 + 4 * (week % 3),
                off: 0.05 * press + 0.01 * Double(week), worth: 0.7, animal: "dog"
            )
        }
        let after = pictures(stories(30), leaving: dogs)
        #expect(after.count { $0.contains { $0.hasPrefix("dog") } } == 2)
    }

    /// With a heart it is that post again, whatever the wall for repeats says.
    @Test func aPostWithAHeartComesBackWithTheTakeItShowed() throws {
        let told = try #require(
            feed(stories(), leaving: sunset()).first { $0.orderedAssetIDs == ["sun1"] }
        )
        let again = feed(stories(), leaving: Array(sunset(worth: 0.3)), loved: [told])
        #expect(again.contains { $0.orderedAssetIDs == ["sun1"] && $0.id == told.id })
    }

    /// Its best take came from outside the pictures the feed was made of, and comes back with
    /// the post that was given the heart.
    @Test func aPostWithAHeartKeepsTheTakeThatJoinedIt() throws {
        let noon = [
            Shot(id: "noon", day: 100, axis: 50, worth: 0.7, faces: 1),
            Shot(id: "lunch", day: 100, minute: 20, axis: 54, worth: 0.7, faces: 1),
        ]
        let evening = sunset(minute: 60)
        let grown = try #require(feed(stories() + [noon], leaving: evening).first {
            $0.orderedAssetIDs.contains("noon")
        })
        #expect(Set(grown.orderedAssetIDs) == ["noon", "lunch", "sun1"])
        // Nobody would pick the sunset today.
        let again = feed(stories() + [noon], leaving: sunset(minute: 60, worth: 0.3), loved: [grown])
        #expect(again.first { $0.orderedAssetIDs.contains("noon") }.map { Set($0.orderedAssetIDs) }
            == ["noon", "lunch", "sun1"])
    }

    // MARK: - A wild bird is not the animal of the house

    /// Six walks, another bird on each, far from what the others look like.
    private func birds(
        apart: Bool = true, away: Double? = 0, kind: String = "bird"
    ) -> [Shot] {
        (0..<6).map { walk in
            Shot(
                id: "bird\(walk)", day: 100 + 5 * walk, axis: apart ? 26 + 6 * walk : 26,
                off: apart ? 0 : 0.1 * Double(walk), worth: 0.7, animal: kind, away: away
            )
        }
    }

    @Test func birdsMetOnWalksArePicturesOfTheirDays() {
        let after = pictures(stories(), leaving: birds())
        #expect(after.count { $0[0].hasPrefix("bird") } == 6)
    }

    /// A budgie looks like itself every week, and its share is one post in fifteen. The
    /// same goes for a goldfish, and what swims by on holiday is met once.
    @Test(arguments: ["bird", "cat", "dog", "fish", "horse", "rabbit", "reptile"])
    func theOneInTheKitchenIsTheAnimalOfTheHouse(kind: String) {
        func told(apart: Bool) -> Int {
            pictures(stories(), leaving: birds(apart: apart, kind: kind))
                .count { $0[0].hasPrefix("bird") }
        }
        #expect(told(apart: false) == 1)
        #expect(told(apart: true) == 6)
    }

    /// The next visit counts who has had a post. The birds that were told as pictures of
    /// their days took nothing from the dog.
    @Test func wildBirdsLeaveTheDogItsShareLater() {
        let birds = (0..<12).map {
            Shot(id: "bird\($0)", day: 400 + 5 * $0, axis: 26 + 3 * $0, worth: 0.7, animal: "bird")
        }
        func dogs(from day: Int, axis: Int) -> [Shot] {
            (0..<10).map {
                Shot(
                    id: "dog\(day)-\($0)", day: day + 7 * $0, axis: axis,
                    off: 0.3 + 0.03 * Double($0), worth: 0.7, animal: "dog"
                )
            }
        }
        let (first, old) = (stories(60), dogs(from: 500, axis: 24))
        let queue = feed(first, leaving: birds + old)
        #expect(queue.count { $0.orderedAssetIDs[0].hasPrefix("bird") } == 12)
        let more = stories(100).suffix(40).map { $0.map { shot in
            var shot = shot
            shot.id = "new" + shot.id
            return shot
        } }
        let added = feed(
            Array(more), leaving: birds + old + dogs(from: 700, axis: 60), queue: queue,
            seen: first.flatMap { $0 }
        )
        #expect(added.contains { $0.orderedAssetIDs[0].hasPrefix("dog") })
        let pets = (queue + added).count { $0.orderedAssetIDs[0].hasPrefix("dog") }
        #expect(pets * 15 <= queue.count + added.count)
    }

    /// Birds that are only fair get the seats of a pet, once. Whoever opens the app again
    /// has no more of them.
    @Test func aSecondVisitWithNothingNewAddsNothing() {
        let birds = (0..<20).map {
            Shot(id: "bird\($0)", day: 400 + 5 * $0, axis: 26 + 3 * $0, worth: 0.58, animal: "bird")
        }
        let first = stories(60)
        let queue = feed(first, leaving: birds)
        #expect(queue.count { $0.orderedAssetIDs[0].hasPrefix("bird") } == 4)
        let again = pass([], leaving: birds, queue: queue, seen: first.flatMap { $0 })
        #expect(again.posts.isEmpty && again.rejoined.isEmpty)
    }

    /// Each bird with a second view of it, three minutes later. The post has both from the
    /// start, and does not change when the app is opened again.
    @Test func aWildBirdHasItsCompanyFromTheStart() {
        let some = birds().flatMap { bird in
            var view = bird
            (view.id, view.minute, view.off, view.worth) = (bird.id + "b", 3, 0.6, 0.5)
            return [bird, view]
        }
        let first = stories()
        let queue = feed(first, leaving: some)
        let told = queue.map(\.orderedAssetIDs).filter { $0[0].hasPrefix("bird") }
        #expect(Set(told) == Set((0..<6).map { ["bird\($0)", "bird\($0)b"] }))
        let again = pass([], leaving: some, queue: queue, seen: first.flatMap { $0 })
        #expect(again.posts.isEmpty && again.rejoined.isEmpty)
    }

    /// The best take of a moment stays alone, today and at the next opening.
    @Test(arguments: [0.6, 0.75])
    func aSunsetStaysTheOnePictureItWasToldBy(off: Double) {
        var back = sunset(worth: 0.5)[2]
        (back.id, back.off, back.minute, back.lost) = ("back", off, 3, false)
        let first = stories()
        let queue = feed(first, leaving: sunset() + [back])
        #expect(queue.map(\.orderedAssetIDs).filter { !$0[0].hasPrefix("o") } == [["sun1"]])
        let again = pass([], leaving: sunset() + [back], queue: queue, seen: first.flatMap { $0 })
        #expect(again.posts.isEmpty && again.rejoined.isEmpty)
    }

    /// Some dogs are photographed on walks and hardly ever at home. They look like
    /// themselves from week to week all the same.
    @Test(arguments: [0, 0.2, 1])
    func aDogOnWalksIsTheAnimalOfTheHouse(home: Double) {
        let dogs: [Shot] = (0..<160).map { number in
            let (week, press) = (number / 4, Double(number % 4))
            let off: Double = 0.05 * press + 0.01 * Double(week)
            return Shot(
                id: "dog\(number)", day: 200 + 7 * week, minute: press,
                axis: 24 + 3 * (week % 12), off: off, worth: 0.7, animal: "dog",
                away: Double(week) < 40 * home ? 0 : 40
            )
        }
        let after = pictures(stories(60), leaving: dogs)
        #expect(after.count { $0.contains { $0.hasPrefix("dog") } } == 4)
    }

    /// Food that the classifier takes for a bird. Four takes of it are no moment.
    @Test func foodIsNoWildBird() {
        let tray = (0..<4).map {
            Shot(
                id: "tray\($0)", day: 200, minute: 0.2 * Double($0), axis: 40,
                off: 0.1 * Double($0), worth: 0.42, junk: 0.2, animal: "bird"
            )
        }
        #expect(!pictures(stories(), leaving: birds() + tray).joined().contains {
            $0.hasPrefix("tray")
        })
    }

    /// The same three kinds on every visit. At home they would be somebody's pets, and
    /// nobody lives at the zoo.
    @Test func whatLivesElsewhereIsNoCompanion() {
        func told(away: Double) -> Int {
            var animals = birds(away: away)
            for index in animals.indices { animals[index].axis = 26 + 12 * (index / 2) }
            return pictures(stories(), leaving: animals).count { $0[0].hasPrefix("bird") }
        }
        #expect(told(away: 0) == 1)
        #expect(told(away: 40) == 3)
    }

    /// The post of that hour was one picture, and now it is two. What moves in the minute of
    /// the second comes with it, and not when the app is opened again.
    @Test func aPostThatTakesInAMomentGetsAllOfItAtOnce() {
        let film = Shot(
            id: "moves", day: 100, minute: 52, axis: 40, off: 0.75, junk: 0.1, clip: true
        )
        let bird = Shot(id: "bird9", day: 100, minute: 50, axis: 40, worth: 0.8, animal: "bird")
        let walks = birds().map { bird in
            var bird = bird
            bird.day += 100
            return bird
        }
        for (some, joins) in [(sunset(minute: 50), "sun1"), (walks + [bird], "bird9")] {
            let first = [[Shot(id: "o99", day: 100, axis: 24, faces: 1)]] + stories()
            let queue = feed(first, leaving: some + [film])
            #expect(queue[0].orderedAssetIDs == ["o99", joins, "moves"])
            let again = pass(
                [], leaving: some + [film], queue: queue, seen: first.flatMap { $0 }
            )
            #expect(again.posts.isEmpty && again.rejoined.isEmpty)
        }
    }

    // MARK: - What was photographed again and again needs no seat

    /// A feed of forty posts, nearly all of one picture.
    @Test func whatWasPhotographedAgainAndAgainNeedsNoSeat() {
        let walks = stories(1) + (1...40).map {
            [Shot(id: "o\($0)", day: $0 * 2, axis: 2 * ($0 % 12), faces: 1)]
        }
        let wide = Shot(id: "wide", day: 201, axis: 50, worth: 0.8)
        let after = pictures(walks, leaving: sunset(day: 200) + [wide])
        #expect(after.contains(["sun1"]))
        #expect(!after.contains(["wide"]))
    }

    /// Where every post has one picture there is no limit to them, also after a new one.
    @Test func aFeedOfSinglePicturesTakesThemAll() {
        let singles = stories().map { Array($0.prefix(1)) }
        let walk = (0..<3).map {
            Shot(id: "walk\($0)", day: 250, minute: 20 * Double($0), axis: 26 + 4 * $0, worth: 0.8, faces: 2)
        }
        let after = pictures(singles, leaving: walk + sunset())
        #expect(after.contains { $0.count > 1 && $0.contains("walk0") })
        #expect(after.contains(["sun1"]))
    }

    // MARK: - What was there

    /// Nothing that was in the feed goes, and none of it changes places.
    @Test func whatWasThereKeepsItsPlace() {
        let good = (0..<3).map { Shot(id: "good\($0)", day: 300 + $0, axis: 50 + 4 * $0, worth: 0.8) }
        let before = pictures(stories(), leaving: good)
        let after = pictures(stories(), leaving: good + sunset())
        #expect(after.filter { $0 != ["sun1"] } == before)
        #expect(after.count == before.count + 1)
    }
}
