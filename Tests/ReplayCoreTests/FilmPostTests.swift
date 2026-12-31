import Foundation
import Testing

@testable import ReplayCore

/// Good clips that no post showed: an evening somebody only filmed, and what a photograph
/// of the same evening shows standing still.
@Suite("Films in the feed")
struct FilmPostTests {

    private struct Shot {
        var id: String
        /// The occasion it belongs to, a day each.
        var day: Int
        var minute = 0.0
        /// Two shots look alike when they stand on the same axis.
        var axis: Int
        /// How far they are from that axis.
        var off = 0.0
        var worth = 0.5
        /// What the junk probe says, 0.05 for nothing and 0.12 for a doubt.
        var junk = 0.0
        var faces = 1
        var clip = false
        var header: Bool? = true
        var place = true
        var seconds = 8.0
        var favourite = false
        /// The long side, in the shape of the phone's own.
        var tall = 4032
        var wide: Int?
        /// What Vision calls it, and how sure it is.
        var labels: [String: Double] = [:]
    }

    private let start = Date(timeIntervalSince1970: 1_700_000_000)

    /// The pictures of every post after the last look, and which of them it told itself.
    private func feed(
        _ posts: [[Shot]], under top: [[Shot]] = [], leaving left: [Shot], looked: Double = 1,
        first: Bool = false, choices: ReaderChoices = ReaderChoices()
    ) -> [[String]] {
        var assets: [AssetRecord] = []
        var signals: [String: VisionSignals] = [:]
        for shot in (top + posts).flatMap({ $0 }) + left {
            assets.append(AssetRecord(
                stableID: shot.id,
                creationDate: start.addingTimeInterval(Double(shot.day) * 86_400 + shot.minute * 60),
                coordinate: shot.place ? Coordinate(latitude: 10, longitude: 10) : nil,
                mediaType: shot.clip ? .video : .photo, duration: shot.clip ? shot.seconds : 0,
                pixelWidth: shot.wide ?? shot.tall * 3 / 4, pixelHeight: shot.tall, isFavorite: shot.favourite, hasCameraMetadata: shot.header
            ))
            var print = [Double](repeating: 0, count: 64)
            let turned = 2 * asin(shot.off / 2)
            print[shot.axis] = cos(turned)
            print[shot.axis + 1] = sin(turned)
            print[63] = shot.junk
            signals[shot.id] = VisionSignals(
                assetID: shot.id, aestheticScore: 0.6,
                faceRects: (0..<shot.faces).map {
                    NormalizedRect(x: 0.1 + 0.2 * Double($0), y: 0.3, width: 0.15, height: 0.15)
                },
                sceneLabels: shot.labels.sorted { $0.key < $1.key }.map { SceneLabel($0.key, confidence: $0.value) },
                featureVector: print,
                videoFrames: !shot.clip ? [] : (0..<4).map {
                    VideoFrameSignal(time: Double($0), aestheticScore: 0.6, isUtility: false, faceRects: [])
                }
            )
        }
        var configuration = TuningConfiguration.default
        var weights = [Double](repeating: 0, count: 64 + 11)
        weights[63] = 10
        configuration.junkProbe = JunkProbe(weights: weights, bias: -3)
        let byID = Dictionary(uniqueKeysWithValues: assets.map { ($0.stableID, $0) })
        var state = FeedState()
        state.readerChoices = choices
        state.queue = top.map { Self.post($0[0].id, $0.map(\.id)).spec }
        let all = (top + posts).flatMap { $0 } + left
        let context = RankingContext(
            assets: assets, signals: signals, clusters: [], feedState: state,
            referenceDate: start.addingTimeInterval(86_400 * 900),
            deviceTimeZone: .gmt, configuration: configuration,
            evidenceFraction: looked, isFirstChapter: first, faceAreaBar: 0.003,
            eventOfAsset: Dictionary(uniqueKeysWithValues: all.map { ($0.id, "day-\($0.day)") }),
            worthByID: Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0.worth) }),
            sameShot: SameShot.Context(
                assets: byID, signals: signals, configuration: configuration, plates: [:]
            ),
            offered: Set(byID.keys),
            telling: { event, ids in Self.post(event + FeedRanker.toldLast + ids[0], ids) }
        )
        var prepared = posts.map { Self.post($0[0].id, $0.map(\.id)) }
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
            candidateAssetSets: &sets, candidateRecipes: &recipes,
            assetsByID: byID, assetSubjectKeys: [:], looseBar: 0.8, gone: [],
            pageLaw: PageLaw(assetsByID: byID, signals: signals), context: context
        )
        let queue = state.queue.map { post in outcome.rejoined.first { $0.id == post.id } ?? post }
        return queue.map(\.orderedAssetIDs) + selected.map { prepared[$0].spec.orderedAssetIDs }
    }

    private static func post(_ name: String, _ ids: [String]) -> PreparedPost {
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let inputs = CaptionInputs(
            startDate: date, endDate: date, season: .autumn, assetCount: ids.count
        )
        return PreparedPost(
            candidate: PostCandidate(
                id: name, clusterID: name, lens: .day, archetype: .montage,
                orderedAssetIDs: ids, cropHints: [:], captionInputs: inputs,
                musicMood: MusicMoodVector(energy: 0.5, valence: 0.5, warmth: 0.5, night: 0),
                cohesionScore: 0.8, noveltySeed: 1
            ),
            spec: PostSpec(
                id: "post:\(name)", archetype: .montage, orderedAssetIDs: ids,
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

    /// So many posts of two pictures, none of which shows what axis 40 does and beyond.
    /// One in ten of them is a weak one.
    private func pairs(_ count: Int) -> [[Shot]] {
        (0..<count).map { day in
            [Shot(id: "o\(day)", day: day * 3, axis: 2 * (day % 20)),
             Shot(
                 id: "q\(day)", day: day * 3, minute: 40, axis: 2 * ((day + 9) % 20),
                 worth: day % 5 == 1 ? 0.42 : 0.5
             )]
        }
    }
    /// The best clip of a day nobody told. Its picture is no better than others.
    private func film(_ id: String = "film", day: Int = 400, minute: Double = 0, axis: Int = 44) -> Shot {
        Shot(id: id, day: day, minute: minute, axis: axis, worth: 0.45, faces: 0, clip: true, labels: ["outdoor": 0.8])
    }

    // MARK: - An occasion somebody only filmed

    @Test func aDaySomebodyOnlyFilmedIsAPost() {
        #expect(feed(pairs(45), leaving: [film()]).contains(["film"]))
        // It tells nothing twice, and a first feed does not wait for it.
        #expect(feed(pairs(45), leaving: [film()], first: true).count == 45)
        #expect(feed(pairs(45), leaving: [film()], looked: 0.6).count == 45)
        #expect(feed(pairs(45), under: [[film("before")]], leaving: [film(minute: 5)]).count == 46)
    }

    @Test func aFilmHasToBeGoodAndTheirOwn() {
        func isTold(_ change: (inout Shot) -> Void) -> Bool {
            var shot = film()
            change(&shot)
            // Clips of this library say where they were taken.
            let slips = (1...3).map { n in
                var slip = film("slip\(n)", day: 500 + n)
                slip.seconds = 1
                return slip
            }
            return feed(pairs(45), leaving: [shot] + slips).joined().contains("film")
        }
        #expect(isTold { _ in })
        #expect(!isTold { $0.worth = 0.2 }, "nothing to stop for")
        #expect(!isTold { $0.junk = 0.3 }, "a filmed television")
        #expect(isTold { $0.junk = 0.3; $0.favourite = true }, "with a heart in Photos it is theirs all the same")
        #expect(!isTold { $0.header = nil; $0.place = false }, "somebody else's")
        #expect(!isTold { $0.seconds = 1 }, "a thumb on the button")
    }

    /// What scores photographs saw one frame of it.
    @Test func lessIsAskedOfAFilmThanOfAPhotograph() {
        func isTold(clip: Bool, worth: Double = 0.35, labels: [String: Double] = ["outdoor": 0.8]) -> Bool {
            var shot = film()
            (shot.clip, shot.worth, shot.labels) = (clip, worth, labels)
            return feed(pairs(45), leaving: [shot]).contains(["film"])
        }
        #expect(isTold(clip: true) && !isTold(clip: false))
        #expect(!isTold(clip: true, worth: 0.24))
        #expect(!isTold(clip: true, labels: ["people": 0.8]), "and nothing goes on in it")
    }

    /// One photograph of a walk and one clip of it are two pictures of that day, whatever each
    /// of them is worth alone.
    @Test func aPlainDayHasItsClipsToo() {
        let photo = Shot(id: "hill", day: 400, axis: 44, worth: 0.5, faces: 0, labels: ["rocks": 0.8])
        func day(_ change: (inout Shot) -> Void) -> [[String]] {
            var clip = Shot(
                id: "clip", day: 400, minute: 30, axis: 48, worth: 0.3, junk: 0.1, faces: 0, clip: true,
                labels: ["rocks": 0.6]
            )
            change(&clip)
            return feed(pairs(45), leaving: [photo, clip]).filter { !Set($0).isDisjoint(with: ["hill", "clip"]) }
        }
        #expect(day { _ in } == [["hill", "clip"]])
        #expect(day { $0.worth = 0.2 }.isEmpty)
        #expect(day { ($0.place, $0.header) = (false, nil) }.isEmpty, "somebody sent it")
        #expect(day { $0.junk = 0.3 }.isEmpty, "a filmed television")
        #expect(feed(pairs(45), leaving: [photo]).count == 45)
        var other = photo
        (other.clip, other.worth, other.junk) = (true, 0.3, 0.1)
        // A picture somebody sent is no picture of their day, and a clip does not make it one.
        for faces in [0, 1] {
            var sent = photo, clip = other
            (sent.header, sent.place, sent.faces) = (false, false, faces)
            (clip.id, clip.minute, clip.axis) = ("clip", 30, 48)
            #expect(feed(pairs(45), leaving: [sent, clip]).count == 45)
        }
        // Two such clips and no photograph are still no day.
        #expect(feed(pairs(45), leaving: [other, Shot(
            id: "clip", day: 400, minute: 30, axis: 48, worth: 0.3, junk: 0.1, faces: 0, clip: true
        )]).count == 45)
    }

    /// With places switched off and the headers in iCloud nothing says where a clip is
    /// from. What the phone films is then known by the clips that do say it.
    @Test func whereNoClipHasAPlaceItsSizeSpeaks() {
        func isTold(ours: Bool = true, _ change: (inout Shot) -> Void) -> Bool {
            var shot = film()
            (shot.place, shot.header) = (false, nil)
            change(&shot)
            let slips = (1...4).map { n in
                var slip = film("slip\(n)", day: 500 + n)
                (slip.seconds, slip.place, slip.header) = (1, false, ours && n == 1 ? true : nil)
                return slip
            }
            return feed(pairs(45), leaving: [shot] + slips).joined().contains("film")
        }
        #expect(isTold { _ in })
        #expect(!isTold { $0.tall = 1280 }, "an app saved it smaller")
        #expect(isTold { $0.tall = 1280; $0.header = true }, "a camera wrote it")
        #expect(!isTold { $0.header = false }, "somebody looked, and no camera wrote it")
        #expect(!isTold(ours: false) { _ in }, "nothing to go by")
    }

    /// Apps save clips of 1920 by 1080 too, so one film of their own in that size says nothing
    /// about the others. No app saves them larger.
    @Test func oneOwnFilmDoesNotSpeakForWhatAppsSave() {
        func told(tall: Int, own: Int = 2) -> Int {
            var ours = film("ours", day: 500)
            (ours.seconds, ours.place, ours.tall, ours.wide) = (1, false, tall, tall * 9 / 16)
            let others = (0..<6).map { n in
                var shot = film("f\(n)", day: 400 + 3 * n, axis: 40 + 2 * n)
                (shot.place, shot.header, shot.tall, shot.wide) = (false, nil, own * tall / 2, own * tall / 2 * 9 / 16)
                return shot
            }
            return feed(pairs(20), leaving: others + [ours]).count - 20
        }
        #expect(told(tall: 1920) == 0)
        #expect(told(tall: 3840) == 6)
        #expect(told(tall: 3840, own: 1) == 0, "smaller than theirs")
        #expect(told(tall: 1920, own: 4) == 0, "larger than theirs, and nobody knows whose")
    }

    /// A heart is the reader's own word for it.
    @Test func aFilmWithAHeartNeedsNothingElseGoingOn() {
        func isTold(_ change: (inout Shot) -> Void) -> Bool {
            var shot = film()
            (shot.labels, shot.faces, shot.favourite) = (["people": 0.8, "adult": 0.8], 1, true)
            change(&shot)
            let slips = (1...3).map { n in
                var slip = film("slip\(n)", day: 500 + n)
                slip.seconds = 1
                return slip
            }
            return feed(pairs(45), leaving: [shot] + slips).contains(["film"])
        }
        #expect(isTold { _ in })
        #expect(!isTold { $0.favourite = false })
        #expect(isTold { $0.header = nil; $0.place = false }, "sent by somebody, and kept")
        #expect(isTold { $0.junk = 0.3 }, "something bright in the dark looks like a television")
        #expect(!isTold { $0.seconds = 1 }, "a thumb on the button")
    }

    /// Somebody in a room is nothing to stop for, unless the clip is a good one.
    @Test func aFilmAloneShowsSomethingGoingOn() {
        func isTold(_ labels: [String: Double], worth: Double = 0.45) -> Bool {
            var shot = film()
            (shot.labels, shot.worth, shot.faces) = (labels, worth, 1)
            return feed(pairs(45), leaving: [shot]).contains(["film"])
        }
        #expect(!isTold(["people": 0.8, "adult": 0.8]))
        #expect(!isTold(["people": 0.8, "child": 0.6]), "a teenager is a child to Vision too")
        #expect(isTold(["people": 0.8], worth: 0.7))
        for label in ["outdoor", "baby", "animal", "recreation", "crowd"] { #expect(isTold([label: 0.6]), "\(label)") }
        #expect(isTold(["people": 0.8, "child": 0.8]))
    }

    // MARK: - Again and again in one go

    /// An evening of clips a few minutes apart, none of which would be a post alone: somebody
    /// in a room, seen from behind.
    private func evening(_ count: Int = 3, day: Int = 400, change: (Int, inout Shot) -> Void = { _, _ in }) -> [Shot] {
        (0..<count).map { n in
            var shot = film("e\(n)", day: day, minute: 4 * Double(n), axis: 44 + 2 * n)
            (shot.labels, shot.worth, shot.junk, shot.seconds) = (["people": 0.7], 0.38, 0.1, 8 + Double(n))
            change(n, &shot)
            return shot
        }
    }
    /// A feed that has a few plain pictures of its own, as every feed has.
    private func plainer(_ count: Int = 45) -> [[Shot]] {
        pairs(count).enumerated().map { at, post in
            var post = post
            if at % 9 == 0 { (post[1].worth, post[1].junk) = (0.36, 0.1) }
            return post
        }
    }
    /// What such a feed shows of it.
    private func shown(_ clips: [Shot], posts: [[Shot]]? = nil, under: [[Shot]] = [], choices: ReaderChoices = ReaderChoices()) -> [[String]] {
        feed(posts ?? plainer(), under: under, leaving: clips, choices: choices).filter { post in
            post.contains { id in clips.contains { $0.id == id } }
        }
    }

    @Test func whoeverFilmsAgainAndAgainWasSomewhere() {
        #expect(shown(evening()).map(Set.init) == [["e0", "e1", "e2"]])
        #expect(shown(evening(2)).isEmpty, "twice is no evening")
        #expect(shown(evening { $1.minute = 40 * Double($0) }).isEmpty, "three times in a day")
        #expect(shown(evening { $1.axis = 44; $1.off = 0.3 * Double($0) }).isEmpty, "three takes of one view")
        #expect(shown(evening { ($1.header, $1.place) = (nil, false) }).isEmpty, "clips that somebody sent")
        #expect(shown(evening { $1.minute = 0; $1.seconds = 8 + 4 * Double($0) }).isEmpty, "the day they were saved")
    }

    /// The evening says that something was going on, and no more than that.
    @Test func theWallsStayForWhatWasFilmedInOneGo() {
        #expect(shown(evening { $1.junk = 0.5 }).isEmpty, "a film on television")
        #expect(shown(evening { if $0 > 0 { $1.junk = 0.5 } }).isEmpty, "an empty room, twice")
        #expect(shown(evening { $1.worth = 0.2 }).isEmpty, "nothing to stop for")
        // Clips that are too plain to be shown still say that they were there.
        #expect(shown(evening { if $0 > 0 { $1.worth = 0.05 } }) == [["e0"]])
        // Three of them are enough, and the best comes first of all.
        let long = shown(evening(6) { $1.worth = $0 == 4 ? 0.39 : 0.38 })
        #expect(long.map(\.count) == [3])
        #expect(long.joined().contains("e4"))
    }

    @Test func anHourTheFeedShowsNeedsNoMoreOfIt() {
        var there = plainer()
        there.append([Shot(id: "there", day: 400, minute: 50, axis: 42)])
        #expect(shown(evening(), posts: there).allSatisfy { $0.contains("there") })
        // It was told the last time the app was opened, or the reader put it away.
        #expect(shown([evening()[2]], under: [Array(evening()[0...1])]).isEmpty)
        let gone = HiddenChoice(post: Self.post("gone", ["e0"]).spec, hiddenAt: start, isStory: false)
        #expect(shown(evening(), choices: ReaderChoices(hidden: [gone])).isEmpty)
    }

    /// What somebody gave a heart is told first, as if nobody had filmed that evening.
    @Test func aHeartKeepsItsOwnPostBesideAnEveningOfFilms() {
        func heart(_ id: String, minute: Double, clip: Bool = true) -> Shot {
            var shot = film(id, day: 400, minute: minute, axis: 58)
            (shot.worth, shot.junk, shot.labels) = (0.3, 0.1, ["people": 0.7])
            (shot.favourite, shot.clip, shot.faces) = (true, clip, clip ? 0 : 1)
            return shot
        }
        #expect(shown(evening() + [heart("h", minute: 14)]) == [["h"]])
        #expect(shown(evening(5) { if $0 == 4 { ($1.favourite, $1.worth) = (true, 0.2) } }) == [["e4"]])
        // Two other posts within half a day do not become three because of the films, which still
        // come where nothing of their own hour is shown.
        let near = [[Shot(id: "m1", day: 399, minute: 900, axis: 0), Shot(id: "m2", day: 399, minute: 935, axis: 2)],
                    [Shot(id: "n1", day: 401, minute: -900, axis: 20), Shot(id: "n2", day: 401, minute: -865, axis: 22)]]
        for clip in [true, false] {
            let posts = shown(evening() + [heart("h", minute: 100, clip: clip)], posts: plainer() + near)
            #expect(Set(posts.map(Set.init)) == [["h"], ["e0", "e1", "e2"]], "\(clip)")
        }
        // However many clips they loved, that takes no seat from an evening.
        let loved = (0..<12).map { n in
            var clip = film("l\(n)", day: 500 + 3 * n, axis: 30 + 2 * (n % 4))
            (clip.off, clip.favourite, clip.labels, clip.worth, clip.junk) = (0.1 * Double(n), true, ["people": 0.7], 0.3, 0.1)
            return clip
        }
        let posts = feed(plainer(48), leaving: loved + evening())
        #expect(posts.count { $0[0].hasPrefix("l") } == 12)
        #expect(posts.map(Set.init).contains(["e0", "e1", "e2"]))
    }

    /// The clock of a picture that somebody sent says when it came, and not that it shows the hour.
    @Test func whatArrivedMeanwhileDoesNotTellTheEvening() {
        func isTold(_ change: (inout Shot) -> Void, posts: [[Shot]]? = nil) -> Bool {
            var shot = Shot(id: "sent", day: 400, minute: 30, axis: 60, header: false, place: false)
            change(&shot)
            return shown(evening(), posts: (posts ?? plainer()) + [[shot]]).map(Set.init) == [["e0", "e1", "e2"]]
        }
        #expect(isTold { _ in })
        #expect(!isTold { $0.header = true }, "their own camera")
        #expect(!isTold { $0.header = nil }, "nobody has looked")
        // Where hardly any picture names its camera, a missing name says nothing.
        let nameless = plainer().map { $0.map { shot in
            var shot = shot
            (shot.header, shot.place) = (false, false)
            return shot
        } }
        #expect(!isTold({ _ in }, posts: nameless))
    }

    @Test func anEveningOfFilmsTurnsNothingRound() {
        let before = feed(plainer(), leaving: [film(day: 500, axis: 60)])
        let after = feed(plainer(), leaving: [film(day: 500, axis: 60)] + evening())
        #expect(after.count == before.count + 1)
        #expect(after.filter { !$0[0].hasPrefix("e") } == before)
        // They share the count of what was only filmed.
        let many = (0..<9).flatMap { time in
            evening(day: 400 + 3 * time) {
                $1.id = "e\($0)-\(time)"
                ($1.axis, $1.off) = ($1.axis + 6 * (time / 3), 0.6 * Double(time % 3))
            }
        }
        #expect(feed(plainer(48), leaving: many).count == 48 + 6)
    }

    /// What somebody films every week is told once, whenever that was.
    @Test(arguments: [8, 48]) func whatLooksTheSameEveryWeekIsToldOnce(posts: Int) {
        let many = (0..<20).flatMap { week in
            evening(day: 400 + 7 * week) { $1.id = "e\($0)-\(week)"; $1.off = 0.02 * Double(week) }
        }
        #expect(shown(many, posts: plainer(posts)).count == 1)
    }

    /// Three photographs from before the break, or a first go at filming.
    @Test(arguments: [0, 0.2, 0.4]) func whatGoesOnAfterABreakIsToldOnce(off: Double) {
        var there = plainer()
        there.append((0..<3).map {
            Shot(id: "s\($0)", day: 400, minute: -100 + 8 * Double($0), axis: 44 + 2 * $0, off: off)
        })
        #expect(shown(evening(), posts: there).isEmpty)
        let first = evening { ($1.id, $1.off) = ("a\($0)", off); $1.minute -= 100; $1.seconds += 5 }
        #expect(shown(first + evening()).count == 1)
    }

    /// A clip with a heart whose file lies in iCloud and has not been read tells its hour as
    /// well as one that says where it was filmed.
    @Test(arguments: [true, false]) func aClipNobodyHasReadTellsItsHour(isRead: Bool) {
        let clips = evening(5) {
            guard $0 == 4 else { return }
            ($1.favourite, $1.worth) = (true, 0.2)
            if !isRead { ($1.header, $1.place) = (nil, false) }
        }
        #expect(shown(clips) == [["e4"]])
        var other = film("h", minute: 30, axis: 58)
        (other.worth, other.junk, other.labels, other.favourite) = (0.3, 0.1, ["people": 0.7], true)
        if !isRead { (other.header, other.place) = (nil, false) }
        #expect(shown(evening() + [other]) == [["h"]])
    }

    /// Most of a feed stays one of photographs.
    @Test func filmsHaveACountOfTheirOwn() {
        let films = (0..<20).map { film("f\($0)", day: 400 + 3 * $0, axis: 40 + $0) }
        #expect(feed(pairs(48), leaving: films).count == 48 + 6)
        // A short feed has room for what there is.
        #expect(feed(pairs(20), leaving: films).count == 40)
    }

    /// They come when everything else has its place, so they turn nothing round.
    @Test func theOthersKeepTheirPicturesAndTheirOrder() {
        var left: [Shot] = []
        for n in 0..<8 {
            let day = 300 + 3 * n, worth = 0.7 - 0.02 * Double(n)
            left.append(Shot(id: "x\(n)", day: day, axis: 40 + 2 * (n / 4), off: 0.3 * Double(n % 4), worth: worth))
            left.append(Shot(id: "y\(n)", day: day, minute: 30, axis: 56 + 2 * (n / 4), off: 0.3 * Double(n % 4), worth: 0.6))
        }
        let films = (0..<4).map { film("f\($0)", day: 400 + 3 * $0, axis: 44 + 2 * $0) }
        let before = feed(pairs(45), leaving: left)
        let after = feed(pairs(45), leaving: left + films)
        #expect(before.count > 45)
        #expect(after.count == before.count + 4)
        #expect(after.filter { !$0[0].hasPrefix("f") } == before)
        #expect(after.last == before.last)
    }

    /// The other films of that minute come along. What began while the first was still
    /// running is the same film once more, and so is one of the same length.
    @Test func itsCompanyIsAnotherFilm() {
        func posts(minute: Double, seconds: Double) -> [[String]] {
            var other = film("other", minute: minute)
            (other.off, other.worth, other.seconds) = (0.6, 0.42, seconds)
            return feed(pairs(45), leaving: [film(), other]).filter { $0.contains("film") }
        }
        #expect(posts(minute: 1, seconds: 12) == [["film", "other"]])
        #expect(posts(minute: 0, seconds: 12) == [["film"]])
        #expect(posts(minute: 1, seconds: 8) == [["film"]])
    }

    /// The next time the app is opened the post is there already, and asks for company again.
    @Test func aFinishedFilmPostTakesInNoCopyOfItself() {
        func post(minute: Double, seconds: Double) -> [String] {
            var other = film("other", minute: minute)
            (other.off, other.worth, other.seconds) = (0.6, 0.42, seconds)
            return feed(pairs(45), under: [[film()]], leaving: [other])[0]
        }
        #expect(post(minute: 1, seconds: 12) == ["film", "other"])
        #expect(post(minute: 0, seconds: 12) == ["film"])
        #expect(post(minute: 1, seconds: 8) == ["film"])
    }

    /// A film of a minute and a cut of it are one film, however long the first runs, in a
    /// new post and in a story. Saved clips carry the date they were saved.
    @Test func aCutOfAFilmIsTheSameFilm() {
        func posts(
            day: Int, after: Double = 0, off: Double = 0.8, saved: Bool = false
        ) -> [[String]] {
            var long = film(day: day), cut = film("cut", day: day, minute: after)
            (long.worth, long.faces, long.seconds) = (0.6, 1, 72)
            (cut.worth, cut.faces, cut.seconds, cut.off) = (0.55, 1, 12, off)
            var posts = pairs(45)
            posts[0].append(Shot(id: "r0", day: 0, minute: 60, axis: 42))
            if saved { (long.header, long.place, cut.header, cut.place) = (nil, false, nil, false) }
            return feed(posts, leaving: [long, cut]).filter { $0.contains("film") || $0.contains("cut") }
        }
        #expect(posts(day: 400) == [["film"]])
        #expect(posts(day: 400, after: 0.5, off: 0.6) == [["film"]])
        #expect(posts(day: 0) == [["o0", "film", "q0", "r0"]])
        #expect(posts(day: 400, after: 1.5) == [["film", "cut"]], "the next film")
        #expect(posts(day: 0, saved: true) == [["o0", "film", "cut", "q0", "r0"]], "nobody knows when they were filmed")
    }

    /// Clips that came over from an old phone all have the date of that hour.
    @Test func filmsOfOneDateOfSavingAreManyFilms() {
        func clips(_ seconds: [Double]) -> [Shot] {
            seconds.enumerated().map { at, seconds in
                var clip = film("c\(at)", axis: 44 + 2 * at)
                clip.seconds = seconds
                return clip
            }
        }
        func told(_ clips: [Shot], hiding hidden: [Shot] = []) -> [String] {
            let gone = hidden.map {
                HiddenChoice(post: Self.post($0.id, [$0.id]).spec, hiddenAt: start, isStory: false)
            }
            return feed(pairs(45), leaving: clips, choices: ReaderChoices(hidden: gone))
                .joined().filter { $0.hasPrefix("c") }.sorted()
        }
        #expect(told(clips([8, 12, 15, 20, 31])) == ["c0", "c1", "c2", "c3", "c4"])
        #expect(told(clips([8, 12])).count == 1, "a film and its cut")
        #expect(told(clips([8, 12, 12])).count == 1, "and the cut saved twice")
        // Two cuts from two parts of a film are no date of saving.
        var parts = clips([72, 12, 20])
        parts[2].minute = 0.5
        #expect(told(parts).count == 1)
    }

    /// One of them was put away, in a day that is told. The others are not that film.
    @Test func hidingOneClipOfADateHidesNoOther() {
        func post(_ seconds: [Double]) -> [String] {
            let clips = seconds.enumerated().map { at, seconds in
                var clip = film("c\(at)", day: 0, minute: 8, axis: 46 + 2 * at)
                (clip.worth, clip.seconds) = (0.6, seconds)
                return clip
            }
            var posts = pairs(45)
            posts[0].append(Shot(id: "r0", day: 0, minute: 60, axis: 44))
            let gone = HiddenChoice(post: Self.post("gone", ["c0"]).spec, hiddenAt: start, isStory: false)
            return feed(posts, leaving: clips, choices: ReaderChoices(hidden: [gone]))[0]
        }
        #expect(post([8, 12, 15, 20]) == ["o0", "c1", "c2", "c3", "q0", "r0"])
        #expect(post([8, 12]) == ["o0", "q0", "r0"])
    }

    /// What the reader put away stays away, whichever file of it is left.
    @Test func aCutOfAHiddenFilmStaysAway() {
        func post(axis: Int, off: Double = 0, isHidden: Bool = true) -> [String] {
            var long = film("long", day: 0, minute: 8, axis: 50)
            var cut = film("cut", day: 0, minute: 8, axis: axis)
            (long.worth, long.seconds) = (0.6, 72)
            (cut.worth, cut.seconds, cut.off) = (0.6, 12, off)
            var posts = pairs(45)
            posts[0].append(Shot(id: "r0", day: 0, minute: 60, axis: 44))
            let gone = HiddenChoice(post: Self.post("gone", ["long"]).spec, hiddenAt: start, isStory: false)
            return feed(
                posts, leaving: isHidden ? [long, cut] : [cut],
                choices: ReaderChoices(hidden: isHidden ? [gone] : [])
            )[0]
        }
        #expect(post(axis: 0, off: 0.65, isHidden: false).contains("cut"), "it is good enough by itself")
        #expect(post(axis: 0, off: 0.65) == ["o0", "q0", "r0"], "beside a photograph like it")
        #expect(post(axis: 56) == ["o0", "q0", "r0"], "like nothing in the post")
    }

    // MARK: - Clips and the post of their own occasion

    @Test func aFilmOfWhatAPhotographShowsIsNoRepeat() {
        func post(off: Double, clip: Bool = true) -> [String] {
            let shot = Shot(
                id: "shot", day: 0, minute: 8, axis: 0, off: off, worth: 0.6, faces: clip ? 0 : 1, clip: clip
            )
            var posts = pairs(45)
            posts[0].append(Shot(id: "r0", day: 0, minute: 60, axis: 44))
            return feed(posts, leaving: [shot])[0]
        }
        #expect(post(off: 0.65) == ["o0", "shot", "q0", "r0"])
        #expect(post(off: 0.5) == ["o0", "q0", "r0"], "the very same shot")
        #expect(post(off: 0.65, clip: false) == ["o0", "q0", "r0"], "another photograph")
    }

    /// What an app saved comes no more often than before.
    @Test func whatMovesIsTheirOwnFilm() {
        func post(off: Double, saved: Bool) -> [String] {
            var shot = Shot(id: "shot", day: 0, minute: 8, axis: 0, off: off, worth: 0.6, faces: 0, clip: true)
            if saved { (shot.header, shot.place) = (nil, false) }
            var posts = pairs(45)
            posts[0].append(Shot(id: "r0", day: 0, minute: 60, axis: 44))
            return feed(posts, leaving: [shot])[0]
        }
        #expect(post(off: 0.65, saved: false).contains("shot"))
        #expect(!post(off: 0.65, saved: true).contains("shot"))
        #expect(post(off: 1.2, saved: true).contains("shot"), "nothing like the photograph, as always")
    }

    /// An evening that has three posts shows enough of itself.
    @Test func whatWasToldThreeTimesTakesInNoMore() {
        func isTold(posts more: Int) -> Bool {
            var posts = pairs(45)
            for n in 0..<more {
                posts.append([Shot(id: "m\(n)", day: 0, minute: 200 + 60 * Double(n), axis: 44 + 4 * n),
                              Shot(id: "n\(n)", day: 0, minute: 230 + 60 * Double(n), axis: 46 + 4 * n)])
            }
            let shot = Shot(id: "shot", day: 0, minute: 8, axis: 0, off: 0.65, worth: 0.6, faces: 0, clip: true)
            return feed(posts, leaving: [shot]).joined().contains("shot")
        }
        #expect(isTold(posts: 1))
        #expect(!isTold(posts: 2))
    }

    /// It takes a seat that is free, and never that of another clip.
    @Test func itPushesNothingOut() {
        let other = (1...7).map { n in
            Shot(id: "c\(n)", day: 0, minute: 60 + 20 * Double(n), axis: 44 + 2 * n, worth: 0.45, faces: 0, clip: true)
        }
        let shot = Shot(id: "shot", day: 0, minute: 8, axis: 0, off: 0.65, worth: 0.8, faces: 0, clip: true)
        var posts = pairs(45)
        posts[0].append(Shot(id: "r0", day: 0, minute: 60, axis: 42))
        let before = feed(posts, leaving: other)[0]
        #expect(before.count == 10)
        #expect(feed(posts, leaving: other + [shot])[0] == before)
        #expect(feed(posts, leaving: other.dropLast() + [shot])[0].contains("shot"))
    }
}
