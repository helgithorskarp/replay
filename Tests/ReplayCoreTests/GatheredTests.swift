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
        var spot: Coordinate?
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
        read: Set<String> = [], first: Bool = false, finished: Bool = false, prints: Set<String> = [],
        whileItIsRead: Bool = false
    ) -> (posts: [PostSpec], grown: [PostSpec]) {
        let others = (0..<ahead).map { n in
            (0..<2).map { Lone(id: "other\(n)-\($0)", day: -500 - Double(n), shows: [:]) }
        }
        var assets: [AssetRecord] = [], signals: [String: VisionSignals] = [:]
        for (at, one) in (others.joined() + lone + unseen + queued).enumerated() {
            assets.append(AssetRecord(
                stableID: one.id, creationDate: Self.may.addingTimeInterval((one.day + 0.5) * 86_400),
                coordinate: one.spot, mediaType: LivePhotoTests.media(clip: one.clip), pixelWidth: 3024, pixelHeight: 4032,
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
                deviceTimeZone: .gmt, isFirstChapter: first, isStoryByStory: whileItIsRead,
                feedIsFinished: finished,
                prints: prints, offered: Set(assets.map(\.stableID))
            )
        )
        #expect(outcome.gone.count + selected.count == prepared.count)
        #expect(selected.prefix(min(ahead, 10)).elementsEqual(0..<min(ahead, 10)))
        return (selected.dropFirst(ahead).map { prepared[$0].spec }, outcome.grown)
    }

    private func babies(_ days: [Double], _ shows: [String: Double] = ["baby": 0.9]) -> [Lone] {
        days.map { Lone(id: "d\(Int($0))", day: $0, shows: shows) }
    }
    private func pictures(_ feed: (posts: [PostSpec], grown: [PostSpec])) -> [[String]] {
        feed.posts.map(\.orderedAssetIDs)
    }
    /// Days on which the child of the house is there too.
    private let atHome = (0..<8).map { Lone(id: "home\($0)", day: Double($0 * 4) + 1) }

    // MARK: - A small child

    /// One picture nearly every day, and one post after the other.
    @Test func aSmallChildIsToldMonthByMonth() {
        let feed = feed(babies((0..<20).map { Double($0 * 3) }))
        #expect(pictures(feed) == [
            ["d0", "d3", "d6", "d9"], ["d12", "d15", "d18", "d21"], ["d24", "d27", "d30", "d33"],
            ["d36", "d39", "d42", "d45"], ["d48", "d51", "d54", "d57"],
        ])
        #expect(feed.posts.map(\.headline) == ["May 2024", "May 2024", "May to June 2024", "June 2024", "June 2024"])
        #expect(feed.posts.allSatisfy { $0.subhead.isEmpty })
    }

    /// Pictures of that month may still come, and so may another bird.
    @Test func nothingOfAMonthIsToldBeforeAllOfItIsKnown() {
        #expect(feed(babies((0..<8).map { Double($0 * 3) }), whileItIsRead: true).posts.count == 8)
        #expect(feed(birds([0, 30, 60]), whileItIsRead: true).posts.count == 3)
    }

    /// The clock of an old print tells when it was scanned, not when that child was small.
    @Test func aScannedPrintIsOfNoMonth() {
        let days = babies([1, 4, 7, 10, 13])
        #expect(pictures(feed(days, unseen: atHome)) == [["d1", "d4", "d7", "d10"], ["d13"]])
        #expect(pictures(feed(days, unseen: atHome, prints: ["d7"]))
            == [["d1", "d4", "d10", "d13"], ["d7"]])
        // Nor is one bird of three.
        #expect(feed(birds([0, 30, 60])).posts.count == 1)
        #expect(feed(birds([0, 30, 60]), prints: ["bird30"]).posts.count == 3)
    }

    /// It stands where the first of them stood, and what is between them stays there.
    @Test func thePostStandsWhereTheFirstStood() {
        let feed = feed([
            Lone(id: "c", day: 9), Lone(id: "sheep", day: 90, shows: [:]),
            Lone(id: "a", day: 1), Lone(id: "kite", day: 95, shows: [:]), Lone(id: "b", day: 5),
        ], unseen: atHome)
        #expect(pictures(feed) == [["c", "a", "b"], ["sheep"], ["kite"]])
        let post = feed.posts[0]
        #expect(post.id == "post c" && post.trackID == "song of c")
        #expect(post.archetype == .montage)
        #expect(post.provenance.eventIDs == ["event a", "event b", "event c"])
        // It is a telling of none of its days, and says of nobody what it shows.
        #expect(post.provenance.clusterID == "gathered:c")
        #expect(!RankingPolicy.occasionScaleLenses.contains(post.provenance.lens))
        #expect(post.madeOf?.map(\.id) == ["post c", "post a", "post b"])
        #expect(post.captionInputs?.assetCount == 3)
    }

    @Test func aVisitorsBabyStaysAlone() {
        #expect(feed(babies([0, 1, 2])).posts.count == 3)
        // Nor one that is there on five days of a life full of others.
        let life = (0..<30).map { Lone(id: "life\($0)", day: Double($0), shows: [:]) }
        #expect(feed(babies([0, 1, 2, 3, 4]), unseen: life).posts.count == 5)
        #expect(feed(babies([0, 1, 2, 3, 4])).posts.count == 2)
    }

    /// Three days of a bigger child are three unrelated days, and it is not the baby.
    @Test func aBiggerChildNeedsFour() {
        #expect(feed(babies([0, 3, 6], ["child": 0.8]), unseen: atHome).posts.count == 3)
        #expect(feed(babies([0, 3, 6, 9], ["child": 0.8]), unseen: atHome).posts.count == 1)
        let both = babies([0, 3], ["baby": 0.9]) + babies([6, 9, 12], ["child": 0.8, "baby": 0.4])
        #expect(feed(both, unseen: atHome).posts.count == 5)
    }

    @Test func aTeenagersYearStaysAsItIs() {
        let year = babies((0..<26).map { Double($0 * 14) }, ["child": 0.8])
        #expect(feed(year).posts.count == 26)
        let named = babies((0..<20).map { Double($0 * 3) }, ["child": 0.7, "teen": 0.8])
        #expect(feed(named).posts.count == 20)
    }

    @Test func aMonthIsAMonthAndNoPictureTwice() {
        #expect(feed(babies([0, 15, 31]), unseen: atHome).posts.count == 1)
        #expect(feed(babies([0, 15, 32]), unseen: atHome).posts.count == 3)
        // Two of one day, and the same one again.
        #expect(feed(babies([0, 3]) + [Lone(id: "again", day: 3.2)], unseen: atHome).posts.count == 3)
        func again(_ off: Double) -> Int {
            feed([
                Lone(id: "a", day: 0, axis: 0), Lone(id: "b", day: 3, axis: 0, off: off),
                Lone(id: "c", day: 6, axis: 1),
            ], unseen: atHome).posts.count
        }
        #expect(again(0.35) == 3)
        #expect(again(0.45) == 1)
    }

    /// What was taken in the bath or at the beach may stand alone.
    @Test func aChildThatBathesStaysAlone() {
        for word in [
            "bath", "bathroom", "shower", "diaper", "swimsuit", "swimming", "jacuzzi", "sunbathing",
        ] {
            let bathing = Lone(id: "bathing", day: 6, shows: ["baby": 0.9, word: 0.2])
            #expect(feed(babies([0, 3]) + [bathing], unseen: atHome).posts.count == 3, "\(word)")
        }
        let garden = Lone(id: "garden", day: 6, shows: ["baby": 0.9, "swimsuit": 0.1, "grass": 0.8])
        #expect(feed(babies([0, 3]) + [garden], unseen: atHome).posts.count == 1)
    }

    /// A town that is true of one picture is not said of all.
    @Test func aPlaceOnlyIfAllShareIt() {
        func heading(_ places: [String?]) -> [String] {
            let lone = zip(babies([0, 3, 6]), places).map { one, place in
                var one = one; one.place = place; return one
            }
            return feed(lone, unseen: atHome).posts.map(\.headline)
        }
        #expect(heading([nil, nil, nil]) == ["May 1 to 7, 2024"])
        #expect(heading(["Kyoto", nil, "Kyoto"]) == ["May 1 to 7, 2024"])
    }

    /// The child at home and the child on a journey are two things to remember, and the journey
    /// has a place to name. A picture that knows no place says nothing against either.
    @Test func aChildFarFromHomeIsNoDayOfItsMonth() {
        func month(_ kilometres: Double?) -> [[String]] {
            var month = babies([0, 3, 6, 9])
            for at in month.indices { month[at].spot = Coordinate(latitude: 10, longitude: -30) }
            month[2].spot = kilometres.map { Coordinate(latitude: 10 + $0 / 111.2, longitude: -30) }
            return pictures(feed(month, unseen: atHome))
        }
        #expect(month(0) == [["d0", "d3", "d6", "d9"]])
        #expect(month(nil) == [["d0", "d3", "d6", "d9"]])
        #expect(month(40) == [["d0", "d3", "d6", "d9"]])
        #expect(month(60) == [["d0", "d3", "d9"], ["d6"]])
        #expect(month(1_500) == [["d0", "d3", "d9"], ["d6"]])
    }

    /// A week elsewhere leaves the month at home a month, and a child with two homes has a
    /// month in each of them.
    @Test func aMonthIsMadeOfWhatWasTakenThere() {
        func told(_ days: [Double], far: Set<Int>, nowhere: Set<Int> = []) -> [[String]] {
            var lone = babies(days)
            for at in lone.indices where !nowhere.contains(at) {
                lone[at].spot = Coordinate(latitude: far.contains(at) ? 14 : 10, longitude: -30)
            }
            return pictures(feed(lone, unseen: atHome))
        }
        let days = [0, 3, 6, 9, 12, 15].map(Double.init)
        #expect(told(days, far: [1, 2]) == [["d0", "d9", "d12", "d15"], ["d3"], ["d6"]])
        #expect(told(days, far: [0, 1]) == [["d0"], ["d3"], ["d6", "d9", "d12", "d15"]])
        // The first of them knows no place, and the second is the one from elsewhere.
        #expect(told(Array(days.prefix(4)), far: [1], nowhere: [0]) == [["d0", "d6", "d9"], ["d3"]])
        // Whoever moves house in the middle of it has a month here and one there.
        #expect(told(days, far: [3, 4, 5]) == [["d0", "d3", "d6"], ["d9", "d12", "d15"]])
        // Those that know no place are not far away, and make no month of a journey.
        #expect(told(days, far: [1, 2], nowhere: [4, 5]) == [["d0", "d9", "d12", "d15"], ["d3"], ["d6"]])
        #expect(told([0, 12, 15, 35, 44], far: [2], nowhere: [1, 3]) == [["d0", "d12", "d15"], ["d35"], ["d44"]])
        #expect(told((0..<12).map { Double($0 * 3) }, far: [1, 3, 5, 7, 9, 11]) == [
            ["d0", "d6", "d12", "d18"], ["d3", "d9", "d15", "d21"], ["d24", "d27", "d30", "d33"],
        ])
    }

    /// Four make a month of a bigger child. Three at home and one elsewhere are better together
    /// than each alone, and a month was one before anybody asked for its places.
    @Test func whereNoRegionHasEnoughTheMonthStays() {
        var month = babies([0, 3, 6, 9], ["child": 0.8])
        for at in month.indices { month[at].spot = Coordinate(latitude: at == 3 ? 14 : 10, longitude: -30) }
        let home = (0..<8).map { Lone(id: "home\($0)", day: Double($0 * 4) + 1, shows: ["child": 0.8]) }
        #expect(pictures(feed(month, unseen: home)) == [["d0", "d3", "d6", "d9"]])
    }

    /// A broken position is no place. It is farther than everything from everywhere, itself too.
    @Test(.timeLimit(.minutes(1)), arguments: [-180, 0, Double.nan])
    func aBrokenPlaceIsNone(_ degrees: Double) {
        var month = babies([0, 3, 6, 9])
        for at in month.indices { month[at].spot = Coordinate(latitude: 10, longitude: -30) }
        month[2].spot = Coordinate(latitude: degrees, longitude: degrees)
        #expect(pictures(feed(month, unseen: atHome)) == [["d0", "d3", "d6", "d9"]])
    }

    /// A heading that names a holiday is true of that day only, so such a picture joins no month.
    @Test func christmasIsNoDayOfAMonth() {
        var month = babies([0, 3, 6, 9])
        month[3].holiday = "Christmas"
        #expect(pictures(feed(month, unseen: atHome)) == [["d0", "d3", "d6"], ["d9"]])
        var trees = birds([0, 370, 735])
        for at in trees.indices { trees[at].holiday = "Christmas" }
        #expect(feed(trees).posts.count == 3)
    }

    // MARK: - What stays as it is

    @Test func theFirstTenAndWhatIsJudgedStay() {
        let three = babies([0, 3, 6]), apart = [["d0"], ["d3"], ["d6"]]
        #expect(pictures(feed(three, unseen: atHome)) == [["d0", "d3", "d6"]])
        // The first of them is the tenth post.
        #expect(pictures(feed(three, ahead: 9, unseen: atHome)) == apart)
        #expect(feed(babies([0, 3, 6, 9]), ahead: 9, unseen: atHome).posts.map(\.orderedAssetIDs.count) == [1, 3])
        // What is up already stands before them.
        let up = (0..<4).map { Lone(id: "up\($0)", day: -300, shows: [:]) }
        let queue = up.map { Self.spec([$0.id], at: Self.may, .heroShot) }
        #expect(feed(three, ahead: 6, unseen: atHome, queue: queue, of: up).posts.count == 1)

        let post = Self.spec(["d3"], at: Self.may, .heroShot)
        let heart = ReaderChoices(loved: [LovedPost(post: post, lovedAt: Self.may)])
        #expect(pictures(feed(three, unseen: atHome, choices: heart)) == apart)
        #expect(pictures(feed(three, unseen: atHome, liked: ["post d3"])) == apart)
        let hidden = ReaderChoices(hidden: [HiddenChoice(post: post, hiddenAt: Self.may, isStory: true)])
        #expect(pictures(feed(three, unseen: atHome, choices: hidden)) == apart)
        func with(_ change: (inout Lone) -> Void) -> Int {
            var three = three
            change(&three[1])
            return feed(three, unseen: atHome).posts.count
        }
        #expect(with { $0.favorite = true } == 1, "a heart in Photos parts nobody")
        #expect(with { $0.clip = true } == 3)
        #expect(with { $0.archetype = .thenAndNow } == 3)
        #expect(feed(three, unseen: atHome, first: true).posts.count == 3)
    }

    // MARK: - When the feed is made again

    /// A month takes in what came since, up to four, unless somebody has read it.
    @Test func aMonthGrowsUntilItIsRead() throws {
        let before = babies([0, 3, 6]), up = (0..<10).map { Lone(id: "up\($0)", day: -300, shows: [:]) }
        let month = feed(before, unseen: atHome).posts[0]
        let queue = up.map { Self.spec([$0.id], at: Self.may, .heroShot) } + [month]
        let new = babies([9, 12, 15, 60])
        func later(
            _ choices: ReaderChoices = ReaderChoices(), read: Set<String> = [], finished: Bool = false
        ) -> (posts: [PostSpec], grown: [PostSpec]) {
            feed(
                new, unseen: atHome, queue: queue, of: up + before, choices: choices, read: read,
                finished: finished
            )
        }
        let grown = later()
        #expect(grown.grown.map(\.orderedAssetIDs) == [["d0", "d3", "d6", "d9"]])
        #expect(grown.grown.map(\.id) == [month.id])
        let post = try #require(grown.grown.first)
        #expect(post.provenance.clusterID == month.provenance.clusterID)
        #expect(post.headline == "May 2024")
        #expect(post.madeOf?.count == 4)
        #expect(pictures(grown) == [["d12"], ["d15"], ["d60"]])
        #expect(later(read: [month.id]).grown.isEmpty)
        // What was taken today comes as a post of its own once the feed is finished, or its
        // month would take it to a place far behind.
        #expect(later(finished: true).grown.isEmpty)
        #expect(pictures(later(finished: true)) == [["d9"], ["d12"], ["d15"], ["d60"]])
        #expect(later(ReaderChoices(loved: [LovedPost(post: month, lovedAt: Self.may)])).grown.isEmpty)
    }

    /// What was taken elsewhere takes no seat from the next one at home.
    @Test func aMonthGrowsWhereItWasTaken() {
        func at(_ latitude: Double, _ days: [Double]) -> [Lone] {
            babies(days).map { var one = $0; one.spot = Coordinate(latitude: latitude, longitude: -30); return one }
        }
        let before = at(10, [0, 3, 6]), up = (0..<10).map { Lone(id: "up\($0)", day: -300, shows: [:]) }
        let queue = up.map { Self.spec([$0.id], at: Self.may, .heroShot) } + feed(before, unseen: atHome).posts
        let later = feed(at(14, [9]) + at(10, [12]), unseen: atHome, queue: queue, of: up + before)
        #expect(later.grown.map(\.orderedAssetIDs) == [["d0", "d3", "d6", "d12"]])
        #expect(pictures(later) == [["d9"]])
    }

    /// A heart belongs to the pictures: a feed that is made from nothing gives them back as
    /// one post, also where the rule would choose others.
    @Test func whatGotAHeartIsThatPostAgain() {
        let month = feed(babies([0, 3, 6]), unseen: atHome).posts[0]
        let heart = ReaderChoices(loved: [LovedPost(post: month, lovedAt: Self.may)])
        let again = feed(babies([-3, 0, 3, 6, 9, 12]), unseen: atHome, choices: heart)
        #expect(pictures(again) == [["d-3", "d9", "d12"], ["d0", "d3", "d6"]])
        #expect(heart.isLoved(again.posts[1]))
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

    @Test func whatIsNoLoneThingStaysAlone() {
        var loved = birds([0, 40, 80]); loved[1].favorite = true
        #expect(feed(loved).posts.count == 1, "a heart in Photos parts nobody")
        var film = birds([0, 40, 80]); film[1].clip = true
        #expect(feed(film).posts.count == 3)
        var friend = birds([0, 40, 80]); friend[1].faces = 1
        #expect(feed(friend).posts.count == 3)
        #expect(feed(birds([0, 40, 80]), liked: ["post bird40"]).posts.count == 3)
        // The tenth place stays, and so does a picture the child has taken.
        #expect(feed(birds([0, 40, 80]), ahead: 9).posts.count == 3)
        #expect(feed(birds([0, 40, 80, 120]), ahead: 9).posts.count == 2)
        #expect(feed(babies([0, 3, 6]), unseen: atHome).posts.count == 1)
    }

    /// What the rule of the child left alone is not collected by this one: a child seen from
    /// behind has no face, and is no thing.
    @Test func nobodyIsPartOfASeries() {
        func posts(_ shows: [String: Double]) -> Int {
            var three = birds([0, 2, 4])
            for at in three.indices { three[at].shows = shows }
            // Babies are no part of this life, so the other rule takes none of them.
            return feed(three).posts.count
        }
        #expect(posts(["baby": 0.9, "bath": 0.8]) == 3)
        // Where the phone has no word for the child, it has one for what it wears.
        #expect(posts(["diaper": 0.06]) == 3)
        for somebody in ["people", "baby", "child", "adult", "crowd"] {
            #expect(posts([somebody: 0.4]) == 3, "\(somebody)")
        }
        #expect(posts(["bird": 0.9, "people": 0.1]) == 1)
        #expect(posts(["cat": 0.9, "bathroom": 0.7]) == 1, "the cats of the house")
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

    // MARK: - The whole way

    /// Fourteen outings, and one picture a day of the baby at home.
    private func life(babyDays: Range<Int>) -> ReplayPipelineInput {
        var (assets, signals) = InventedRoll.days(14, framesPerDay: 2)
        for (at, asset) in assets.enumerated() {
            if at % 2 == 1 {
                assets[at].creationDate = asset.creationDate.addingTimeInterval(7 * 3_600)
                assets[at].coordinate?.latitude += 0.09
            }
            // One day has one person in it.
            var vector = Self.axis(at - at % 2)
            if at % 2 == 1 { vector[at - 1] = 0.755; vector[at] = 0.656 }
            signals[asset.stableID]?.featureVector = vector
            signals[asset.stableID]?.aestheticScore = 0.8
        }
        for day in babyDays {
            let id = "baby-\(day)"
            assets.append(AssetRecord(
                stableID: id,
                creationDate: Date(timeIntervalSince1970: 1_714_557_600 + Double(day * 2) * 86_400),
                timeZoneIdentifier: "UTC"
            ))
            signals[id] = VisionSignals(
                assetID: id, aestheticScore: 0.7,
                faceRects: [NormalizedRect(x: 0.35, y: 0.3, width: 0.22, height: 0.26)],
                sceneLabels: [SceneLabel("baby", confidence: 0.9)], featureVector: Self.axis(60 + day)
            )
        }
        return InventedRoll.input(assets: assets, signals: signals)
    }
    private static func axis(_ at: Int) -> [Double] {
        var vector = [Double](repeating: 0, count: 256)
        vector[at] = 1
        return vector
    }
    private func ofTheBaby(_ queue: [PostSpec]) -> [PostSpec] {
        queue.filter { $0.orderedAssetIDs.contains { $0.hasPrefix("baby") } }
    }

    /// Two of a month were taken on an island, and nobody knows where the others were.
    @Test(arguments: [(3, "May 2024"), (5, "Small Island")])
    func aMonthIsOnlyOnAnIslandIfAllOfItIs(_ there: Int, _ heading: String) throws {
        var input = life(babyDays: 0..<14)
        let island = Set((0..<there).map { "baby-\($0)" })
        for at in input.assets.indices where island.contains(input.assets[at].stableID) {
            input.assets[at].coordinate = Coordinate(latitude: -44, longitude: -12)
        }
        input.placeNames = try GazetteerFixture.resolver(
            [GazetteerFixture.town("Far Town", -30, -20, population: 60_000)],
            lands: Lands("Small Island|island|XX|-44 -12 10||")
        )
        let first = try #require(ofTheBaby(ReplayPipeline.run(input).state.queue).first {
            $0.orderedAssetIDs.contains("baby-0")
        })
        #expect(first.orderedAssetIDs.count == 4)
        #expect(first.provenance.clusterID.hasPrefix("gathered:") == (there == 3))
        #expect(island.isSuperset(of: first.orderedAssetIDs) == (there == 5))
        #expect(first.headline == heading)
    }

    /// Nobody knows where the first of the month was taken. They were at home the day before it,
    /// and on the island that evening.
    @Test(arguments: [false, true])
    func theDayTheyCameIsNoDayOnTheIsland(_ cameThatEvening: Bool) throws {
        var input = life(babyDays: 0..<14)
        let island = Coordinate(latitude: -44, longitude: -12)
        for at in input.assets.indices where ["baby-1", "baby-2", "baby-3"].contains(input.assets[at].stableID) {
            input.assets[at].coordinate = island
        }
        let first = try #require(input.assets.first { $0.stableID == "baby-0" }).creationDate
        func more(_ hours: Double, _ spot: Coordinate) {
            input.assets.append(AssetRecord(
                stableID: "more\(hours)", creationDate: first.addingTimeInterval(hours * 3_600),
                coordinate: spot, timeZoneIdentifier: "UTC"
            ))
        }
        more(-20, Coordinate(latitude: -30, longitude: -20))
        more(8 * 24, island)
        if cameThatEvening { more(11, island) }
        input.placeNames = try GazetteerFixture.resolver(
            [GazetteerFixture.town("Far Town", -30, -20, population: 60_000)],
            lands: Lands("Small Island|island|XX|-44 -12 10||")
        )
        let post = try #require(ofTheBaby(ReplayPipeline.run(input).state.queue).first {
            $0.orderedAssetIDs.contains("baby-0")
        })
        #expect(post.orderedAssetIDs.count == 4)
        #expect(Set((0...4).map { "baby-\($0)" }).isSuperset(of: post.orderedAssetIDs))
        #expect(post.headline == "May 2024")
    }

    /// The same when that picture is the first of the post.
    @Test(arguments: [3.0, 5, 7])
    func norIfItIsThePictureThePostOpensWith(_ hours: Double) throws {
        var input = life(babyDays: 3..<14)
        let (home, island) = (Coordinate(latitude: -30, longitude: -20), Coordinate(latitude: -44, longitude: -12))
        for at in input.assets.indices where ["baby-12", "baby-13"].contains(input.assets[at].stableID) {
            input.assets[at].coordinate = island
        }
        input.signals["baby-11"]?.aestheticScore = 0.705
        let date = try #require(input.assets.first { $0.stableID == "baby-11" }).creationDate
        for (after, spot) in [(-hours - 1, home), (hours, island)] {
            input.assets.append(AssetRecord(
                stableID: "more\(after)", creationDate: date.addingTimeInterval(after * 3_600),
                coordinate: spot, timeZoneIdentifier: "UTC"
            ))
        }
        input.placeNames = try GazetteerFixture.resolver(
            [GazetteerFixture.town("Far Town", -30, -20, population: 60_000)],
            lands: Lands("Small Island|island|XX|-44 -12 10||")
        )
        let post = try #require(ofTheBaby(ReplayPipeline.run(input).state.queue).first {
            $0.orderedAssetIDs.contains("baby-11")
        })
        #expect(post.orderedAssetIDs == ["baby-11", "baby-12", "baby-13"])
        #expect(post.headline == "May 23 to 27, 2024")
    }

    /// What was gathered stays gathered when photographs come in, keeps its place and its
    /// heart, and no picture is shown twice or lost.
    @Test func whatWasGatheredOutlivesTheNextArrangement() throws {
        let first = ReplayPipeline.run(life(babyDays: 0..<14)).state
        let months = first.queue.filter { $0.provenance.clusterID.hasPrefix("gathered:") }
        #expect(!months.isEmpty)
        for (shown, finished) in [(first.queue.count, true), (first.queue.count, false), (3, false)] {
            var later = life(babyDays: 0..<17)
            later.feedState = FeedState().carryingPipelineResult(first)
            later.feedState.readerChoices.love(months[0], at: Self.may)
            later.feedState.likedPostIDs = [months[0].id]
            if !finished {
                later.feedState.streamingReveal = StreamingRevealPolicy.open(
                    StreamingRevealState(), assembledQueueIDs: first.queue.map(\.id),
                    publishedDepth: shown
                )
            }
            later.retainedQueueIsLocked = true
            later.retainedQueueIsFinished = finished
            let second = ReplayPipeline.run(later).state
            #expect(second.queue.prefix(first.queue.count).map(\.id) == first.queue.map(\.id))
            #expect(second.queue.contains(months[0]))
            #expect(second.readerChoices.isLoved(months[0]))
            let all = second.queue.flatMap(\.orderedAssetIDs)
            #expect(Set(all).count == all.count)
            #expect(Set(all).isSuperset(of: first.queue.flatMap(\.orderedAssetIDs)))
            #expect(all.count { $0.hasPrefix("baby") } == 17)
        }
    }

    /// They exchanged a picture of a gathered post for another take of it, and loved the post.
    /// Made anew the feed shows it as they loved it, and the first take nowhere.
    @Test func aFeedMadeAnewKeepsEveryTakeTheyLoved() throws {
        var its = life(babyDays: 0..<14)
        // The last pass asks how much each picture is worth, and theirs is worth less.
        var weights = [Double](repeating: 0, count: 256 + JunkProbe.assetScalars(
            asset: its.assets[0], signal: try #require(its.signals[its.assets[0].stableID])
        ).count)
        its.configuration.junkProbe = JunkProbe(weights: weights, bias: -3)
        weights[255] = -2
        its.configuration.worthinessProbe = JunkProbe(weights: weights, bias: 0.2)
        let month = try #require(ReplayPipeline.run(its).state.queue.first {
            $0.provenance.clusterID.hasPrefix("gathered:")
        })
        let first = month.orderedAssetIDs[1]
        let asset = try #require(its.assets.first { $0.stableID == first })
        its.assets.append(AssetRecord(
            stableID: "again", creationDate: asset.creationDate.addingTimeInterval(40),
            timeZoneIdentifier: "UTC"
        ))
        let seen = try #require(its.signals[first])
        var look = seen.featureVector.map { $0 * 0.9 }
        look[255] = 0.436
        its.signals["again"] = VisionSignals(
            assetID: "again", aestheticScore: 0.6, faceRects: seen.faceRects,
            sceneLabels: seen.sceneLabels, featureVector: look
        )
        var loved = month
        loved.orderedAssetIDs[1] = "again"
        its.feedState.readerChoices.love(loved, at: Self.may)
        let shown = ReplayPipeline.run(its).state.queue.flatMap(\.orderedAssetIDs)
        #expect(Set(shown).isSuperset(of: loved.orderedAssetIDs))
        #expect(!shown.contains(first))
        #expect(Set(shown).count == shown.count)
    }

    /// A day loses all of its pictures but one, and its post leaves the feed. The month
    /// takes in the one that is left, and it stays on show.
    @Test(arguments: [7, 11])
    func whatIsLeftOfADeletedDayStaysOnShow(babyDays count: Int) {
        let left = "roll-13-0", gone: Set = ["roll-13-1", "more-200", "more-201"]
        func library(whole: Bool) -> ReplayPipelineInput {
            var its = life(babyDays: -24..<(-24 + count)), signals = its.signals
            // Two more of that outing, so that it is a post of a day.
            for (at, minutes) in [(200, 40.0), (201, 75.0)] {
                guard var more = its.assets.first(where: { $0.stableID == left }),
                      var sign = signals[left] else { continue }
                (more.stableID, sign.assetID) = ("more-\(at)", "more-\(at)")
                more.creationDate += minutes * 60
                sign.featureVector = sign.featureVector.map { $0 * 0.755 }
                sign.featureVector[at] = 0.656
                its.assets.append(more)
                signals[more.stableID] = sign
            }
            signals[left]?.sceneLabels = [SceneLabel("baby", confidence: 0.9)]
            return InventedRoll.input(
                assets: its.assets.filter { whole || !gone.contains($0.stableID) },
                signals: signals.filter { whole || !gone.contains($0.key) }
            )
        }
        let first = ReplayPipeline.run(library(whole: true)).state
        #expect(first.queue.contains { $0.orderedAssetIDs.contains(left) })
        var again = library(whole: false)
        let library = Dictionary(uniqueKeysWithValues: again.assets.map { ($0.stableID, $0) })
        let current = first.queue.compactMap {
            $0.removing(gone, assets: library, deviceTimeZone: .gmt, configuration: .default)
        }
        #expect(!current.contains { $0.orderedAssetIDs.contains(left) })
        again.feedState = FeedState().carryingPipelineResult(first)
        again.feedState.queue = current
        (again.retainedQueueIsLocked, again.retainedQueueIsFinished) = (true, true)
        let shown = VisitOrder.slippingIn(
            ReplayPipeline.run(again).state.queue, into: current,
            startingIDs: Set(current.map(\.id)), visibleID: current[0].id, newAssetIDs: [],
            others: first.queue.count - current.count, isUnread: { _ in true }
        )
        #expect(shown.contains { $0.orderedAssetIDs.contains(left) })
    }

    /// What was gathered counts as the lone pictures it was made of. Counted as one post it
    /// left seats for others, and each opening filled them with what the feed had turned away.
    @Test func openedAgainAGatheredFeedTakesInNoMoreThanItsLonePictures() {
        let first = ReplayPipeline.run(life(babyDays: 0..<60)).state, known = first.queue
        let shown = Set(known.flatMap(\.orderedAssetIDs))
        func news(_ queue: [PostSpec]) -> [String] {
            var again = life(babyDays: 0..<60)
            again.feedState = FeedState().carryingPipelineResult(first)
            again.feedState.queue = queue
            again.retainedQueueIsLocked = true
            again.retainedQueueIsFinished = true
            return Set(ReplayPipeline.run(again).state.queue.flatMap(\.orderedAssetIDs))
                .subtracting(shown).sorted()
        }
        let apart = known.flatMap { post in
            post.provenance.clusterID.hasPrefix("gathered:") ? post.madeOf ?? [] : [post]
        }
        #expect(apart.count > known.count)
        #expect(news(known) == news(apart))
        // One that was kept without its parts counts the same.
        #expect(news(known.map { var post = $0; post.madeOf = nil; return post }) == news(apart))
    }

    /// The bars for a new post are read off the feed that stands there, and so is the share
    /// of the pet.
    @Test func aNewPostMeetsTheBarsOfTheFeedBeforeItWasGathered() {
        func runs(worth: Double, dog: Bool = false, areGathered: Bool) -> Bool {
            let others = (0..<40).map { "other\($0)" }, dogs = (0..<8).map { "dog\($0)" }
            let ids = others + dogs + ["new"]
            let assets = ids.enumerated().map { at, id in
                AssetRecord(stableID: id, creationDate: Self.may.addingTimeInterval(Double(at) * 86_400))
            }
            let byID = Dictionary(uniqueKeysWithValues: assets.map { ($0.stableID, $0) })
            var state = FeedState()
            for lone in [others, dogs] {
                for start in stride(from: 0, to: lone.count, by: 4) {
                    let parts = lone[start..<start + 4].map {
                        Self.spec([$0], at: byID[$0]!.creationDate, .heroShot)
                    }
                    var post = Self.spec(parts.flatMap(\.orderedAssetIDs), at: Self.may, .montage)
                    post.provenance.clusterID = "gathered:\(lone[start])"
                    post.madeOf = parts
                    state.queue += areGathered ? [post] : parts
                }
            }
            let signals = Dictionary(uniqueKeysWithValues: ids.enumerated().map { at, id in
                (id, VisionSignals(assetID: id, aestheticScore: 0.6, featureVector: Self.axis(at)))
            })
            var prepared = [Self.prepared(Self.spec(["new"], at: byID["new"]!.creationDate, .heroShot))]
            var selected = [0], sets = [Set(["new"])], recipes = ["new"]
            var descriptors = [FeedRanker.storyDescriptor(
                assetIDs: ["new"], lens: .day, assetsByID: byID, signals: signals
            )]
            _ = FeedRanker.editPosts(
                selected: &selected, prepared: &prepared, descriptors: &descriptors,
                candidateAssetSets: &sets, candidateRecipes: &recipes, assetsByID: byID,
                assetSubjectKeys: Dictionary(uniqueKeysWithValues: (dogs + (dog ? ["new"] : [])).map { ($0, "dog") }),
                looseBar: 0.7,
                context: RankingContext(
                    assets: assets, signals: signals, clusters: [], feedState: state,
                    referenceDate: Self.may.addingTimeInterval(86_400 * 400), deviceTimeZone: .gmt,
                    worthByID: Dictionary(uniqueKeysWithValues: ids.map { ($0, $0 == "new" ? worth : 0.47) })
                )
            )
            return !selected.isEmpty
        }
        for areGathered in [false, true] {
            #expect(!runs(worth: 0.45, areGathered: areGathered), "gathered \(areGathered)")
            #expect(runs(worth: 0.6, areGathered: areGathered), "gathered \(areGathered)")
            #expect(!runs(worth: 0.6, dog: true, areGathered: areGathered), "gathered \(areGathered)")
        }
    }

    /// The last pass gives seats to single pictures, to the pet and to films by the posts
    /// that stand there, and ends at the longest a feed may be.
    @Test(arguments: ["wide", "dog", "film", "day"])
    func theLastPassCountsThePicturesOfAGatheredPost(left: String) {
        /// What it tells behind forty posts of two pictures and forty lone ones, a few of
        /// which show the dog.
        func told(areGathered: Bool, longest: Int = 400) -> [[String]] {
            let pairs = (0..<40).map { ["pair\($0)", "other\($0)"] }
            let lone = (0..<40).map { $0 < 8 ? "dog\($0)" : "lone\($0)" }
            let news: [String] = switch left {
            case "day": (0..<3).map { "day\($0)" }
            default: (0..<14).map { "\(left)-new\($0)" }
            }
            var (assets, signals): ([AssetRecord], [String: VisionSignals]) = ([], [:])
            var (worth, events): ([String: Double], [String: String]) = ([:], [:])
            func add(_ id: String, day: Int, minute: Double = 0, axis: Int, worth its: Double) {
                let isFilm = id.hasPrefix("film")
                assets.append(AssetRecord(
                    stableID: id,
                    creationDate: Self.may.addingTimeInterval(Double(day) * 86_400 + minute * 60),
                    coordinate: Coordinate(latitude: 10, longitude: 10),
                    mediaType: isFilm ? .video : .photo, duration: isFilm ? 8 : 0,
                    pixelWidth: 3024, pixelHeight: 4032, hasCameraMetadata: true
                ))
                var vector = [Double](repeating: 0, count: 256)
                vector[axis] = 1
                signals[id] = VisionSignals(
                    assetID: id, aestheticScore: 0.6,
                    faceRects: id.contains("new") ? [] : [NormalizedRect(x: 0.1, y: 0.3, width: 0.15, height: 0.15)],
                    sceneLabels: [SceneLabel("outdoor", confidence: 0.8)], featureVector: vector,
                    videoFrames: !isFilm ? [] : (0..<4).map {
                        VideoFrameSignal(time: Double($0), aestheticScore: 0.6, isUtility: false, faceRects: [])
                    }
                )
                (worth[id], events[id]) = (its, "event\(day)")
            }
            for (at, pair) in pairs.enumerated() {
                add(pair[0], day: at * 3, axis: at % 20, worth: 0.5)
                add(pair[1], day: at * 3, minute: 40, axis: (at + 9) % 20, worth: at % 5 == 1 ? 0.42 : 0.5)
            }
            for (at, id) in lone.enumerated() { add(id, day: 200 + at * 3, axis: 30 + at, worth: 0.5) }
            for (at, id) in news.enumerated() {
                add(
                    id, day: left == "day" ? 400 : 400 + at * 5, minute: left == "day" ? Double(at) * 20 : 0,
                    axis: 100 + at, worth: left == "film" ? 0.45 : 0.8
                )
            }
            let byID = Dictionary(uniqueKeysWithValues: assets.map { ($0.stableID, $0) })
            @Sendable func post(_ ids: [String]) -> PostSpec {
                Self.spec(ids, at: byID[ids[0]]!.creationDate, ids.count == 1 ? .heroShot : .montage)
            }
            var state = FeedState()
            state.queue = pairs.map(post)
            for start in stride(from: 0, to: lone.count, by: 4) {
                let parts = lone[start..<start + 4].map { post([$0]) }
                var month = post(parts.flatMap(\.orderedAssetIDs))
                (month.provenance.clusterID, month.madeOf) = ("gathered:\(lone[start])", parts)
                state.queue += areGathered ? [month] : parts
            }
            var configuration = TuningConfiguration.default
            configuration.maximumFeedPosts = longest
            configuration.junkProbe = JunkProbe(weights: [Double](repeating: 0, count: 256 + 11), bias: -3)
            var (selected, prepared): ([Int], [PreparedPost]) = ([], [])
            var (sets, recipes): ([Set<String>], [String]) = ([], [])
            var descriptors: [StoryDescriptor] = []
            _ = FeedRanker.tellMore(
                selected: &selected, prepared: &prepared, descriptors: &descriptors,
                candidateAssetSets: &sets, candidateRecipes: &recipes, assetsByID: byID,
                assetSubjectKeys: Dictionary(uniqueKeysWithValues: byID.keys.filter { $0.hasPrefix("dog") }.map { ($0, "dog") }),
                looseBar: 0.8, gone: [], pageLaw: PageLaw(assetsByID: byID, signals: signals),
                context: RankingContext(
                    assets: assets, signals: signals, clusters: [], feedState: state,
                    referenceDate: Self.may.addingTimeInterval(86_400 * 900), deviceTimeZone: .gmt,
                    configuration: configuration, faceAreaBar: 0.003, eventOfAsset: events,
                    worthByID: worth,
                    sameShot: SameShot.Context(
                        assets: byID, signals: signals, configuration: configuration, plates: [:]
                    ),
                    offered: Set(byID.keys),
                    telling: { event, ids in
                        var spec = post(ids)
                        spec.provenance.clusterID = event + FeedRanker.toldLast + ids[0]
                        return Self.prepared(spec)
                    }
                )
            )
            return selected.map { prepared[$0].spec.orderedAssetIDs }
        }
        #expect(told(areGathered: true) == told(areGathered: false))
        #expect(told(areGathered: true, longest: 80) == told(areGathered: false, longest: 80))
    }

    /// Somebody turned pages while the feed was made again: what they saw alone comes back
    /// alone, and what had joined it is still there.
    @Test func whatTheReaderReachedComesBackAndTheRestStays() throws {
        var input = life(babyDays: 0..<14)
        input.isFirstChapter = true
        let sketch = ReplayPipeline.run(input).state, first = sketch.queue
        #expect(ofTheBaby(first).count > 10)
        func open(_ depth: Int) -> StreamingRevealState {
            StreamingRevealPolicy.open(
                StreamingRevealState(), assembledQueueIDs: first.map(\.id),
                publishedDepth: depth, promisedPosts: depth
            )
        }
        var again = life(babyDays: 0..<14)
        again.feedState = FeedState().carryingPipelineResult(sketch)
        again.feedState.queue = Array(first.prefix(3))
        again.feedState.streamingReveal = open(3)
        again.retainedQueueIsLocked = true
        let second = ReplayPipeline.run(again).state.queue
        #expect(second.contains { $0.provenance.clusterID.hasPrefix("gathered:") })
        // What the days of the three still have to say waits for the next visit, unless somebody
        // comes to it meanwhile.
        let everything = first.flatMap(\.orderedAssetIDs).sorted()
        let waiting = Set(everything).subtracting(second.flatMap(\.orderedAssetIDs))
        #expect(waiting.count <= 3)
        #expect(Set(second.flatMap(\.orderedAssetIDs)).isSubset(of: everything))
        for depth in 4...first.count {
            var state = open(depth)
            state.seenDepth = depth
            let kept = StreamingRevealPolicy.keeping(
                reached: Array(first[3..<depth]),
                in: StreamingRevealPolicy.withoutCompany(forReached: first, in: second, state: state),
                state: state
            )
            #expect(kept.prefix(depth).map(\.id) == first.prefix(depth).map(\.id))
            let left = waiting.subtracting(first.prefix(depth).flatMap(\.orderedAssetIDs))
            #expect(kept.flatMap(\.orderedAssetIDs).sorted() == everything.filter { !left.contains($0) })
            #expect(Set(kept.map(\.id)).count == kept.count)
        }
    }
}
