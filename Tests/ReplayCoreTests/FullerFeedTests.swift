import Foundation
import Testing

@testable import ReplayCore

/// The finished feed looks once more at what it leaves behind. It may add, and it may
/// never take away.
@Suite("A fuller feed")
struct FullerFeedTests {

    private struct Frame {
        var id: String
        /// The occasion it belongs to, a day each.
        var day: Int
        var minute = 0.0
        /// Two frames look alike when they stand on the same axis.
        var axis: Int
        /// How far from that axis, 0 for the very same picture.
        var turned = 0.0
        var worth = 0.5
        var score = 0.6
        var junk = 0.0
        var faces = 1
        var labels: [SceneLabel] = []
        var clip = false
        var seconds = 8.0
        /// In how many of the four moments looked at in a clip somebody is seen.
        var seen = 0
        /// Only one moment of the clip was looked at.
        var glanced = false
        var header: Bool? = true
        var place = true
        /// Where that was, when it matters. All the others were taken at one spot.
        var spot: Coordinate?
        var size = (3024, 4032)
        var favourite = false
        /// A wall refused it, and only its heart speaks for it.
        var refused = false
        /// Its people stand close by, and not from head to foot.
        var near = true
        /// What the first of its faces does, when somebody has looked. That face fills a
        /// good part of the picture then.
        var mood: FaceExpression?
        var plate: GreyPlate?
        /// How far the last of its faces stands from its place, in widths of that face.
        var moved = 0.0
        /// How many of its faces are small ones, behind the others.
        var far = 0
        /// Where exactly its people are, when that matters.
        var people: [NormalizedRect]?
        /// It lost to another take of its moment at the duplicate wall.
        var lost = false
        /// Nobody has looked at it yet: its original still lies in iCloud.
        var away = false
    }

    private let start = Date(timeIntervalSince1970: 1_700_000_000)
    /// What this library calls alike.
    private let alike = 0.8

    /// The pictures of every post, first to last, after the pass has run over `posts`
    /// in a library that also holds `left`. Those of `top` were in the feed before.
    private func feed(
        _ posts: [[Frame]], under top: [[Frame]] = [], leaving left: [Frame], looked: Double = 1,
        first: Bool = false, pets: Set<String> = [], arrived: Set<String> = [],
        choices: ReaderChoices = ReaderChoices(), gone: Set<String> = [],
        repeats: Set<String> = [],
        limit: Int? = nil, lens: LensType = .day,
        banished: [Frame] = [], pageless: Set<String> = [], loose: Double? = nil,
        read: Bool = false, grounds: [GazetteerFixture.Row] = [], already: Int = 0,
        finished: Bool = false, new: Set<String> = [], names: [Int: String] = [:],
        shapes: [Int: PostArchetype] = [:], together: Bool = false, picked: Bool = false,
        whileItIsRead: Bool = false
    ) -> [[String]] {
        var assets: [AssetRecord] = []
        var hidden: [AssetRecord] = []
        var signals: [String: VisionSignals] = [:]
        var worth: [String: Double] = [:]
        var events: [String: String] = [:]
        var loved: [String: String] = [:]
        var plates: [String: GreyPlate] = [:]
        var lost: [String: GreyPlate] = [:]
        for f in (top + posts).flatMap({ $0 }) + left + banished {
            plates[f.id] = f.plate
            let asset = AssetRecord(
                stableID: f.id,
                creationDate: start.addingTimeInterval(
                    Double(f.day) * 86_400 + f.minute * 60
                ),
                coordinate: f.place ? f.spot ?? Coordinate(latitude: 10, longitude: 10) : nil,
                mediaType: LivePhotoTests.media(clip: f.clip, header: f.header),
                duration: f.clip ? f.seconds : 0,
                pixelWidth: f.size.0, pixelHeight: f.size.1,
                isFavorite: f.favourite, hasCameraMetadata: LivePhotoTests.read(f.header)
            )
            var vector = [Double](repeating: 0, count: 64)
            vector[f.axis] = cos(f.turned)
            vector[f.axis + 1] = sin(f.turned)
            vector[63] = f.junk
            signals[f.id] = VisionSignals(
                assetID: f.id, aestheticScore: f.score,
                faceRects: f.people ?? (0..<f.faces).map {
                    let side = $0 >= f.faces - f.far
                        ? 0.06 : f.mood != nil && f.near ? 0.3 : f.near ? 0.15 : 0.06
                    return NormalizedRect(
                        x: 0.1 + 0.2 * Double($0) + ($0 == f.faces - 1 ? f.moved * side : 0),
                        y: 0.3, width: side, height: side
                    )
                },
                sceneLabels: f.labels, featureVector: vector,
                videoFrames: !f.clip || f.glanced ? [] : (0..<4).map { moment in
                    VideoFrameSignal(
                        time: Double(moment), aestheticScore: 0.6, isUtility: false,
                        faceRects: moment < f.seen
                            ? [NormalizedRect(x: 0.4, y: 0.3, width: 0.15, height: 0.15)] : []
                    )
                }
            )
            signals[f.id]?.expression = f.mood
            if banished.contains(where: { $0.id == f.id }) {
                hidden.append(asset)
                continue
            }
            assets.append(asset)
            worth[f.id] = f.worth
            if f.away { (signals[f.id], worth[f.id]) = (nil, nil) }
            if f.lost {
                lost[f.id] = f.plate
                plates[f.id] = nil
            } else if f.refused {
                loved[f.id] = "day-\(f.day)"
            } else {
                events[f.id] = "day-\(f.day)"
            }
        }
        var configuration = TuningConfiguration.default
        var weights = [Double](repeating: 0, count: 64 + 11)
        weights[63] = 10
        configuration.junkProbe = JunkProbe(weights: weights, bias: -3)
        if let limit { configuration.maximumFeedPosts = limit }
        let byID = Dictionary(uniqueKeysWithValues: assets.map { ($0.stableID, $0) })
        var state = FeedState()
        state.readerChoices = choices
        state.queue = top.enumerated().map { number, frames in
            Self.post("t\(number)", frames.map(\.id), at: byID[frames[0].id]?.creationDate).spec
        }
        var sameShot = SameShot.Context(
            assets: byID, signals: signals, configuration: configuration, plates: plates
        )
        sameShot.lostPlates = lost
        if read { state = TellingHistory.record(state.queue[0], in: state, wasSeen: true) }
        let context = RankingContext(
            assets: assets, signals: signals, clusters: [], feedState: state,
            referenceDate: start.addingTimeInterval(86_400 * 400),
            deviceTimeZone: .gmt, configuration: configuration,
            evidenceFraction: looked, isFirstChapter: first, isStoryByStory: whileItIsRead,
            feedIsFinished: finished, newAssetIDs: new, werePicked: picked,
            placeNamer: (try? GazetteerFixture.resolver(grounds)).map {
                PlaceNamer(
                    resolver: $0, assets: assets, signals: signals, placeIdentity: .empty,
                    deviceTimeZone: .gmt
                )
            },
            faceAreaBar: 0.003, eventOfAsset: events, worthByID: worth,
            sameShot: sameShot,
            offered: Set(events.keys).subtracting(arrived), arrived: arrived, hidden: hidden,
            takes: Set(lost.keys),
            loved: loved,
            telling: { event, ids in
                pageless.isSuperset(of: ids)
                    ? nil : Self.post(
                        event + FeedRanker.toldLast + ids[0], ids, at: byID[ids[0]]?.creationDate
                    )
            }
        )
        var prepared = posts.enumerated().map { number, frames in
            Self.post(
                names[number] ?? "p\(number)", frames.map(\.id),
                at: byID[frames[0].id]?.creationDate, lens: lens
            )
        }
        for (post, shape) in shapes { prepared[post].spec.archetype = shape }
        for post in 0..<already {
            prepared[post].spec.captionInputs?.venueName = grounds[0].name
        }
        var selected = Array(prepared.indices)
        var descriptors = prepared.map {
            FeedRanker.storyDescriptor(
                assetIDs: $0.spec.orderedAssetIDs, lens: .day,
                assetsByID: byID, signals: signals
            )
        }
        var sets = prepared.map { Set($0.spec.orderedAssetIDs) }
        var recipes = prepared.map { $0.spec.orderedAssetIDs.joined() }
        let outcome = FeedRanker.tellMore(
            selected: &selected, prepared: &prepared, descriptors: &descriptors,
            candidateAssetSets: &sets, candidateRecipes: &recipes,
            assetsByID: byID,
            assetSubjectKeys: Dictionary(uniqueKeysWithValues: pets.map { ($0, "dog") }),
            looseBar: loose ?? alike, gone: gone, repeats: repeats,
            pageLaw: PageLaw(assetsByID: byID, signals: signals), context: context
        )
        if together {
            // What comes after it, in the order of the ranking.
            _ = FeedRanker.tellTogether(
                selected: &selected, prepared: &prepared, descriptors: &descriptors,
                candidateAssetSets: &sets, candidateRecipes: &recipes, assetsByID: byID,
                pageLaw: PageLaw(assetsByID: byID, signals: signals), context: context
            )
            _ = FeedRanker.gather(
                selected: &selected, prepared: &prepared, assetsByID: byID, context: context
            )
            FeedRanker.letFillerWait(
                in: &selected, prepared: prepared, assetsByID: byID, context: context
            )
        }
        let held = state.queue.map { old in outcome.rejoined.first { $0.id == old.id } ?? old }
        let new = selected.map { prepared[$0].spec }
        // The last sweep of the pipeline.
        return (held + (finished ? new : ReplayPipeline.withoutOtherTakes(
            ofWhatTheyLovedIn: new, beside: held, choices: choices,
            hearts: Set(assets.filter(\.isFavorite).map(\.stableID)), timeZone: .gmt,
            in: context.sameShot
        ))).map(\.orderedAssetIDs)
    }

    private static func post(
        _ name: String, _ ids: [String], at date: Date?, lens: LensType = .day
    ) -> PreparedPost {
        let date = date ?? Date(timeIntervalSince1970: 1_700_000_000)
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
                provenance: PostProvenance(lens: lens, clusterID: name, candidateID: name),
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

    /// A post of the first day: somebody at noon and somebody an hour later.
    private let told = [
        Frame(id: "a", day: 0, axis: 0), Frame(id: "c", day: 0, minute: 60, axis: 4),
    ]
    /// Twenty-one posts of two pictures, so that single ones have room. None of them
    /// shows what axis 56 does and beyond.
    private var pairs: [[Frame]] {
        [told] + (1...20).map { day in
            [Frame(id: "o\(day)", day: day * 3, axis: 2 * (day % 28)),
             Frame(id: "q\(day)", day: day * 3, minute: 40, axis: 2 * ((day + 9) % 28))]
        }
    }
    /// Twenty more posts, each of a day of its own.
    private var others: [[Frame]] {
        (1...20).map { [Frame(id: "o\($0)", day: $0 * 3, axis: 2 * ($0 % 28))] }
    }

    /// Fifty posts more, all of the same two people, so that the feed shows by itself how good
    /// a picture has to be.
    private var hundred: [[Frame]] {
        (1...50).map { day in
            [Frame(id: "h\(day)", day: day * 5 + 2, axis: 0),
             Frame(id: "i\(day)", day: day * 5 + 2, minute: 40, axis: 4)]
        }
    }

    // MARK: - A first feed

    /// The door counts the posts a first feed is chosen from. A post nobody told is none
    /// of those, and with it the feed opened on fewer photographs.
    @Test func aFirstFeedGetsFullerPostsAndNoNewOnes() {
        let left = [
            Frame(id: "b", day: 0, minute: 30, axis: 8),
            Frame(id: "x", day: 100, axis: 12, worth: 0.7, faces: 2),
            Frame(id: "y", day: 100, minute: 20, axis: 16, worth: 0.7, faces: 2),
        ]
        let before = feed([told] + others, leaving: left, first: true)
        #expect(before[0] == ["a", "b", "c"])
        #expect(before.count == 21)
        #expect(feed([told] + others, leaving: left).count == 22)
    }

    /// Of a clip that is only in iCloud one picture was seen. It is fetched and looked at
    /// whole before it is shown, and nobody waits for that before their first feed.
    @Test func aClipSomebodyOnlyGlancedAtWaits() {
        func after(glanced: Bool, looked: Double = 1, first: Bool = false) -> [String] {
            let clip = Frame(
                id: "clip", day: 0, minute: 30, axis: 8, clip: true, seen: 4, glanced: glanced
            )
            return feed([told] + others, leaving: [clip], looked: looked, first: first)[0]
        }
        #expect(after(glanced: true, first: true) == ["a", "c"])
        #expect(after(glanced: true, looked: 0.6) == ["a", "c"])
        #expect(after(glanced: true) == ["a", "clip", "c"])
        #expect(after(glanced: false, looked: 0.6) == ["a", "clip", "c"])
    }

    // MARK: - Company for a picture that is alone

    /// How far to turn from an axis to be this far from it.
    private func off(_ distance: Double) -> Double { 2 * asin(distance / 2) }

    /// In a story another picture of the same minute is a repeat. Beside one that is alone
    /// it is what makes them a post.
    @Test func aPictureThatIsAloneGetsMoreOfItsMinute() {
        let alone = Frame(id: "alone", day: 0, axis: 0)
        let soon = Frame(id: "soon", day: 0, minute: 0.5, axis: 0, turned: off(0.65))
        #expect(feed([[alone]] + others, leaving: [soon])[0] == ["alone", "soon"])
        #expect(feed([told] + others, leaving: [soon])[0] == ["a", "c"])
        // It is no longer that minute.
        var late = soon
        late.minute = 4
        #expect(feed([[alone]] + others, leaving: [late])[0] == ["alone"])
        late.minute = -0.5
        #expect(feed([[alone]] + others, leaving: [late])[0] == ["alone", "soon"])
    }

    /// A post of one moment ends where it would begin to repeat itself.
    @Test func itGetsTwoMoreAtMost() {
        let alone = Frame(id: "alone", day: 0, axis: 0)
        // Each a little further round than the one before.
        let minute = (1...5).map {
            Frame(
                id: "m\($0)", day: 0, minute: 0.4 * Double($0), axis: 0,
                turned: off(0.6) * Double($0)
            )
        }
        #expect(feed([[alone]] + others, leaving: minute)[0].count == 3)
    }

    /// The same picture once more is no company.
    @Test func theSameAgainIsNoCompany() {
        let alone = Frame(id: "alone", day: 0, axis: 0)
        for distance in [0, 0.2, 0.5] {
            let again = Frame(id: "again", day: 0, minute: 0.3, axis: 0, turned: off(distance))
            #expect(feed([[alone]] + others, leaving: [again])[0] == ["alone"])
        }
        // The pixels lie on top of each other, whatever the print says.
        let wall = Scene(1).plate()
        var first = alone, copy = Frame(id: "copy", day: 0, minute: 0.5, axis: 0, turned: off(0.65))
        first.plate = wall
        copy.plate = wall
        #expect(feed([[first]] + others, leaving: [copy])[0] == ["alone"])
        let dull = Frame(id: "dull", day: 0, minute: 0.5, axis: 0, turned: off(0.65), junk: 1)
        #expect(feed([[alone]] + others, leaving: [dull])[0] == ["alone"])
    }

    /// Two selfies seconds apart: once with a smile and once without.
    @Test func aSmileMakesItAnotherPicture() {
        let smiling = FaceExpression(faces: 1, smiling: 1), serious = FaceExpression(faces: 1)
        func pair(_ other: FaceExpression?, off distance: Double, near: Bool = true) -> [String] {
            let one = Frame(id: "one", day: 0, axis: 0, near: near, mood: smiling)
            let two = Frame(
                id: "two", day: 0, minute: 0.3, axis: 0, turned: off(distance), near: near,
                mood: other
            )
            return feed([[one]] + others, leaving: [two])[0]
        }
        #expect(pair(serious, off: 0.45) == ["one", "two"])
        #expect(pair(smiling, off: 0.45) == ["one"])
        #expect(pair(nil, off: 0.45) == ["one"])
        #expect(pair(serious, off: 0.25) == ["one"])
        // Too far away to see it.
        #expect(pair(serious, off: 0.45, near: false) == ["one"])
        #expect(pair(FaceExpression(faces: 1, shut: 1), off: 0.65) == ["one"])
    }

    /// The still and the clip of one moment, pixel on pixel. Whoever read a smile in one of
    /// them and none in the other read one of them wrong.
    @Test func aSmileOnlyTheReaderSawIsNoOtherPicture() {
        func pair(_ first: GreyPlate, _ second: GreyPlate, clip: Bool) -> [String] {
            let one = Frame(
                id: "one", day: 0, axis: 0, mood: FaceExpression(faces: 1, smiling: 1), plate: first
            )
            let two = Frame(
                id: "two", day: 0, minute: 0.05, axis: 0, turned: off(0.52), clip: clip,
                mood: FaceExpression(faces: 1), plate: second
            )
            return feed([[one]] + others, leaving: [two])[0]
        }
        let table = Scene(1)
        for clip in [true, false] {
            #expect(pair(table.plate(), table.plate(side: 0.96, gain: 0.9), clip: clip) == ["one"])
            // In the same room somebody turned to the camera.
            #expect(pair(
                table.plate(people: 2), table.plate(people: 3), clip: clip
            ) == ["one", "two"])
        }
    }

    /// A group, and three seconds later the same group out of focus and a little closer. The
    /// pixels line up no more, and still it is one picture.
    @Test func aGroupPressedTwiceIsNoCompany() {
        func pair(
            faces: Int, seconds: Double = 3, moved: Double = 0, clip: Bool = false,
            behind: Int = 0, marked: Bool = false
        ) -> [String] {
            let one = Frame(id: "one", day: 0, axis: 0, faces: faces, favourite: marked)
            let two = Frame(
                id: "two", day: 0, minute: seconds / 60, axis: 0, turned: off(0.62),
                faces: faces + behind, clip: clip, favourite: marked, moved: moved, far: behind
            )
            return feed([[one]] + others, leaving: [two])[0]
        }
        #expect(pair(faces: 5) == ["one"])
        #expect(pair(faces: 5, moved: 0.4) == ["one"])
        #expect(pair(faces: 5, moved: 0.75) == ["one", "two"])
        #expect(pair(faces: 5, seconds: 35) == ["one", "two"])
        #expect(pair(faces: 5, clip: true) == ["one", "two"])
        #expect(pair(faces: 1) == ["one", "two"])
        // Others stepped in behind them, or somebody marked both.
        #expect(pair(faces: 2, behind: 2) == ["one", "two"])
        #expect(pair(faces: 2) == ["one"])
        #expect(pair(faces: 5, marked: true) == ["one", "two"])
    }

    /// Pressed twice, and the focus missed once. Whether the sharp one came first or the
    /// other, the second shows nothing new.
    @Test func theSameViewOutOfFocusIsNoCompany() {
        func pair(
            _ first: GreyPlate, _ second: GreyPlate, seconds: Double = 6, clip: Bool = false,
            faces: Int = 0, mood: FaceExpression? = nil, moved: Double = 0
        ) -> [String] {
            let one = Frame(
                id: "one", day: 0, axis: 0, faces: faces,
                mood: mood.map { FaceExpression(faces: $0.faces) }, plate: first
            )
            let two = Frame(
                id: "two", day: 0, minute: seconds / 60, axis: 0, turned: off(0.68),
                faces: faces, clip: clip, mood: mood, plate: second, moved: moved
            )
            return feed([[one]] + others, leaving: [two])[0]
        }
        let here = Scene(1).plate(people: 2), again = Scene(1).plate(people: 3)
        let soft = again.outOfFocus()
        #expect(pair(here, again) == ["one", "two"])
        #expect(pair(here, soft) == ["one"])
        #expect(pair(here, soft, clip: true) == ["one"])
        #expect(pair(here, again, clip: true) == ["one", "two"])
        #expect(pair(soft, here) == ["one"])
        // Something else out of focus, somebody who smiles now, and the view a minute on.
        #expect(pair(here, Scene(4).plate(people: 3).outOfFocus()) == ["one", "two"])
        let smile = FaceExpression(faces: 1, smiling: 1)
        #expect(pair(here, soft, faces: 1, mood: smile) == ["one", "two"])
        #expect(pair(here, soft, seconds: 60) == ["one", "two"])
        // Two people, and one of them has moved: that is another moment.
        for (first, second) in [(here, soft), (soft, here)] {
            #expect(pair(first, second, seconds: 28, faces: 2) == ["one"])
            #expect(pair(first, second, seconds: 28, faces: 2, moved: 0.4) == ["one"])
            #expect(pair(first, second, seconds: 28, faces: 2, moved: 0.75) == ["one", "two"])
        }
    }

    /// What another post shows is no company either: not the shot of a minute later, and
    /// not the copy a friend sent of an evening the feed tells on its own day.
    @Test func whatAnotherPostShowsIsNoCompany() {
        let alone = Frame(id: "alone", day: 0, axis: 0)
        let shown = [Frame(id: "shown", day: 0, minute: 4, axis: 12), told[1]]
        let again = Frame(
            id: "again", day: 0, minute: 2, axis: 12, turned: off(0.3), worth: 0.6
        )
        #expect(feed([[alone]] + others, leaving: [again])[0] == ["alone", "again"])
        #expect(feed([[alone], shown] + others, leaving: [again])[0] == ["alone"])
        // Nor is what was left over beside it.
        let rest = Frame(id: "rest", day: 0, minute: 0.4, axis: 0, turned: off(0.6))
        #expect(feed([[alone]] + others, leaving: [rest])[0] == ["alone", "rest"])
        #expect(feed([[alone], shown] + others, leaving: [again, rest])[0] == ["alone"])
        // Nor another take of what the other post has of two people at a table, whoever has
        // moved since: that minute would stand in two posts.
        func supper(moved: Double) -> [String] {
            let two = Frame(id: "two", day: 0, axis: 0, faces: 2)
            let next = Frame(
                id: "next", day: 0, minute: 28 / 60, axis: 0, turned: off(0.68), faces: 2,
                moved: moved
            )
            let seen = Frame(
                id: "seen", day: 0, minute: 41 / 60, axis: 0, turned: off(1), faces: 2
            )
            return feed([[two], [seen, told[1]]] + others, leaving: [next])[0]
        }
        #expect(supper(moved: 0) == ["two"])
        #expect(supper(moved: 0.75) == ["two"])
        // The very shot, pixel on pixel, is no other moment because the reader of faces
        // missed somebody in it. That may be a clip, or a file with the same date.
        for (seconds, faces, clip) in [
            (1.0, 2, false), (1, 1, false), (1, 0, false), (1, 0, true), (0, 1, false),
        ] {
            let two = Frame(id: "two", day: 0, axis: 0, faces: 2, plate: Scene(5).plate())
            let next = Frame(
                id: "next", day: 0, minute: 28 / 60, axis: 0, turned: off(0.68), faces: 2,
                plate: Scene(1).plate()
            )
            let seen = Frame(
                id: "seen", day: 0, minute: (28 + seconds) / 60, axis: 0, turned: off(0.70),
                faces: faces, clip: clip, plate: Scene(1).plate(gain: 0.97)
            )
            #expect(feed([[two], [seen, told[1]]] + others, leaving: [next])[0] == ["two"])
        }

        let table = Scene(1).plate()
        let evening = [
            Frame(id: "evening", day: 70, axis: 12, faces: 5, plate: table),
            Frame(id: "street", day: 70, minute: 60, axis: 20),
        ]
        let sent = Frame(
            id: "sent", day: 0, minute: 0.5, axis: 12, turned: off(0.35), faces: 5,
            header: false, place: false, plate: table
        )
        #expect(feed([[alone]] + others, leaving: [sent])[0] == ["alone", "sent"])
        #expect(feed([[alone], evening] + others, leaving: [sent])[0] == ["alone"])
    }

    /// In front of one wall the pixels line up whoever stands there.
    @Test func whoStoodThereAMomentAgoIsCompany() {
        func pair(faces: Int, seconds: Double) -> [String] {
            let wall = Scene(1).plate()
            let two = Frame(id: "two", day: 0, axis: 0, faces: 2, plate: wall)
            let group = Frame(
                id: "group", day: 0, minute: -seconds / 60, axis: 0, turned: off(0.65),
                faces: faces, plate: wall
            )
            return feed([[two]] + others, leaving: [group])[0]
        }
        #expect(pair(faces: 5, seconds: 35) == ["two", "group"])
        #expect(pair(faces: 2, seconds: 35) == ["two"])
        // Nobody walks in that fast. A face more or fewer is the detector then.
        #expect(pair(faces: 5, seconds: 2) == ["two"])
    }

    /// Somebody in a photograph: who it is, and the middle of their face across it and up it.
    /// The reader of faces does not find everybody.
    private struct Person {
        var who: Int, x: Double, y = 0.6, width = 0.1, isFound = true
    }

    /// The same people for a camera that is held aside or comes closer.
    private func seen(_ people: [Person], closer: Double = 1, aside: Double = 0) -> [Person] {
        people.map {
            var person = $0
            person.x = 0.5 + ($0.x - 0.5) * closer + aside
            person.y = 0.6 + ($0.y - 0.6) * closer
            person.width *= closer
            return person
        }
    }

    /// The small grey picture of them before one wall. Everybody's face and shoulders are a
    /// pattern of their own.
    private func plate(of people: [Person]) -> GreyPlate {
        GreyPlate(width: 72, height: 96, grey: (0..<72 * 96).map { at in
            let x = Double(at % 72) + 0.5, y = Double(at / 72) + 0.5
            for person in people {
                let side = 2.4 * person.width * 72
                let across = (x - person.x * 72) / side + 0.5
                let down = (y - (1 - person.y) * 96) / side + 0.5
                guard 0..<1 ~= across, 0..<1 ~= down else { continue }
                let patch = UInt64(person.who * 49 + Int(down * 7) * 7 + Int(across * 7) + 1)
                return UInt8((patch &* 0x9E37_79B9_7F4A_7C15) >> 56)
            }
            return UInt8(100 + at % 72 / 3 + (at % 72 / 9 + at / 648) % 2 * 24)
        })!
    }

    private func frame(_ id: String, _ people: [Person], seconds: Double = 0) -> Frame {
        Frame(id: id, day: 0, minute: seconds / 60, axis: 0, plate: plate(of: people),
              people: people.filter(\.isFound).map {
                  NormalizedRect(
                      x: $0.x - $0.width / 2, y: $0.y - $0.width * 0.375,
                      width: $0.width, height: $0.width * 0.75
                  )
              })
    }

    /// The feed of somebody who has the first picture alone and the other one left.
    private func moment(
        _ first: [Person], _ second: [Person], seconds: Double = 8, off distance: Double = 0.4,
        lost: Bool = false, finished: Bool = false, up: Bool = false, shut: Int? = nil,
        blurred: Bool = false
    ) -> [String] {
        let one = frame("one", first)
        var two = frame("two", second, seconds: seconds)
        two.turned = off(distance)
        two.lost = lost
        two.mood = shut.map { FaceExpression(faces: second.count, shut: $0) }
        if blurred { two.plate = two.plate?.outOfFocus() }
        return feed(up ? others : [[one]] + others, under: up ? [[one]] : [], leaving: [two],
                    finished: finished)[0]
    }

    private let both = ["one", "two"]
    private var three: [Person] {
        [Person(who: 1, x: 0.25), Person(who: 2, x: 0.5, y: 0.65), Person(who: 3, x: 0.75)]
    }

    /// Two friends in turn with the same third one, in front of one wall.
    @Test func otherPeopleAreAnotherMoment() {
        let pair = [Person(who: 1, x: 0.38), Person(who: 3, x: 0.62)]
        for seconds in [4.0, 8, 20, 100] {
            // Somebody has come, and somebody has gone.
            #expect(moment(pair, pair + [Person(who: 2, x: 0.12)], seconds: seconds) == both)
            #expect(moment(pair + [Person(who: 2, x: 0.12)], pair, seconds: seconds) == both)
            // The camera went along with them.
            let wider = seen(pair + [Person(who: 7, x: 0.15)], closer: 0.9, aside: 0.05)
            #expect(moment(pair, wider, seconds: seconds) == both)
        }
        #expect(moment(pair, pair) == ["one"])
        #expect(moment(pair, []) == ["one"])
        // Nearly the very same picture.
        #expect(moment(pair, three, off: 0.25) == ["one"])
    }

    /// The reader of faces misses somebody who stands there as before.
    @Test func whoeverWasOnlyNotFoundIsNobodyNew() {
        let five = (0..<5).map { Person(who: $0, x: 0.12 + 0.19 * Double($0)) }
        func missing(_ who: Int...) -> [Person] {
            five.map { Person(who: $0.who, x: $0.x, isFound: !who.contains($0.who)) }
        }
        for seconds in [4.0, 20, 100] {
            for some in [missing(3, 4), missing(0, 4), missing(1), missing(1, 2, 3)] {
                #expect(moment(five, some, seconds: seconds) == ["one"])
                #expect(moment(some, five, seconds: seconds) == ["one"])
                #expect(moment(five, seen(some, aside: 0.03), seconds: seconds) == ["one"])
            }
            // Another one each time.
            #expect(moment(missing(4), missing(1), seconds: seconds) == ["one"])
        }
    }

    /// A step closer, and the outer two are cut off by the edges.
    @Test func whomACropCutOffIsNobodyNew() {
        let four = [0.1, 0.36, 0.64, 0.9].enumerated().map { Person(who: $0, x: $1) }
        let close = Array(seen(four, closer: 1.5)[1...2])
        for seconds in [4.0, 20, 100] {
            #expect(moment(four, close, seconds: seconds) == ["one"])
            #expect(moment(close, four, seconds: seconds) == ["one"])
            #expect(moment(four, Array(seen(four, aside: 0.2)[0...2]), seconds: seconds) == ["one"])
        }
        // Half of a face at the edge is there and is not there.
        let edge = [Person(who: 1, x: 0.4), Person(who: 2, x: 0.97)]
        #expect(moment(Array(edge.prefix(1)), edge) == ["one"])
    }

    /// Three stand there, and in the second picture one of them does something else.
    @Test func whoeverMovedMakesAnotherMoment() {
        func third(at x: Double, _ y: Double = 0.6) -> [Person] {
            three.prefix(2) + [Person(who: 3, x: x, y: y)]
        }
        for seconds in [2.5, 20, 100] {
            #expect(moment(three, third(at: 0.63), seconds: seconds) == both)
            #expect(moment(three, seen(third(at: 0.63), closer: 1.1), seconds: seconds) == both)
            #expect(moment(three, third(at: 0.77), seconds: seconds) == ["one"])
            // The camera moved, and nobody else.
            for still in [seen(three, aside: 0.1), seen(three, closer: 1.3), seen(three, closer: 0.7)] {
                #expect(moment(three, still, seconds: seconds) == ["one"])
            }
        }
        // A face alone says nothing, and neither do heads in a crowd.
        #expect(moment([three[0]], [three[2]]) == ["one"])
        #expect(moment(seen(three, closer: 0.4), seen(third(at: 0.63), closer: 0.4)) == ["one"])
    }

    /// The horizon leans a little, and nobody has moved.
    @Test func aPhoneHeldALittleAskewMovesNobody() {
        let row = [0.14, 0.38, 0.62, 0.86].enumerated().map { Person(who: $0, x: $1) }
        for people in [three, row, Array(three.prefix(2))] {
            for degrees in [-6.0, -3, 3, 6] {
                let turn = degrees * .pi / 180
                let leaning = people.map {
                    var person = $0
                    let x = $0.x - 0.5, y = ($0.y - 0.5) * 4 / 3
                    person.x = 0.5 + x * cos(turn) - y * sin(turn)
                    person.y = 0.5 + (x * sin(turn) + y * cos(turn)) * 3 / 4
                    return person
                }
                #expect(moment(people, leaning) == ["one"], "\(degrees) \(people.count)")
            }
        }
    }

    /// The second has to be as good a picture as the first. Nobody asks twice whose eyes are
    /// open, and of three one may have them shut: somebody laughs, or bows
    /// their head.
    @Test func anotherMomentIsAGoodPicture() {
        let more = three + [Person(who: 4, x: 0.08, y: 0.4)], two = Array(three.prefix(2))
        #expect(moment(three, more) == both)
        #expect(moment(three, more, blurred: true) == ["one"])
        #expect(moment(three, more, shut: 1) == both)
        #expect(moment(three, more, shut: 2) == ["one"])
        #expect(moment(three, two, shut: 0) == both)
        #expect(moment(three, two, shut: 1) == ["one"])
    }

    /// The wall for takes saw two alike and kept one. That one stands alone, and the other
    /// shows something else.
    @Test func whatLostToAnotherTakeMayBeAnotherMoment() {
        let two = Array(three.prefix(2))
        #expect(moment(three, two, lost: true) == both)
        #expect(moment(three, three, lost: true) == ["one"])
        // A post that was up gets it when everything has been looked at, and not after that.
        #expect(moment(three, two, lost: true, up: true) == both)
        #expect(moment(three, two, lost: true, finished: true, up: true) == ["one"])
    }

    /// Two that have each other take in somebody who is in neither of them.
    @Test func twoTakeInSomebodyNew() {
        func after(_ frames: [[Person]], _ more: [Person]) -> [String] {
            let own = frames.enumerated().map { at, people in
                var own = frame("n\(at)", people, seconds: 10 * Double(at))
                own.turned = -off(0.35 * Double(at))
                return own
            }
            var last = frame("last", more, seconds: 40)
            last.turned = off(0.35)
            return feed([own] + others, leaving: [last])[0]
        }
        let two = Array(three.prefix(2)), other = [three[0], Person(who: 5, x: 0.5, y: 0.65)]
        #expect(after([two, other], three) == ["n0", "n1", "last"])
        // Somebody moved, somebody left, and somebody one of them shows.
        #expect(after([two, other], [three[0], Person(who: 2, x: 0.7)]) == ["n0", "n1"])
        #expect(after([two, other], [three[0]]) == ["n0", "n1"])
        #expect(after([two, three], three) == ["n0", "n1"])
        // Three are enough.
        #expect(after([two, other, two], three) == ["n0", "n1", "n2"])
    }

    /// Whoever is about to be told with others is not alone. The mother beside the child would
    /// take the month apart.
    @Test func anotherMomentTakesNothingOutOfAMonthOrADay() {
        let child = [SceneLabel("baby", confidence: 0.9)]
        let posts = (1...20).map { day in
            [Frame(id: "o\(day)", day: day * 3, axis: 2 * (day % 28), labels: child),
             Frame(id: "q\(day)", day: day * 3, minute: 40, axis: 2 * ((day + 9) % 28), labels: child)]
        }
        let alone = [61, 64, 67].enumerated().map { at, day -> Frame in
            var baby = frame("baby\(at)", [Person(who: at, x: 0.45)])
            (baby.day, baby.axis, baby.labels) = (day, 56 + 2 * at, child)
            return baby
        }
        var mother = frame("mother", [Person(who: 1, x: 0.45), Person(who: 9, x: 0.7)], seconds: 30)
        (mother.day, mother.axis, mother.turned) = (64, 58, off(0.4))
        (mother.labels, mother.lost) = (child, true)
        func end(_ lone: [Frame]) -> [[String]] {
            Array(feed(posts + lone.map { [$0] }, leaving: [mother], together: true).dropFirst(20))
        }
        #expect(end(alone) == [["baby0", "baby1", "baby2"]])
        // Two are no month, and there the other moment has its place.
        #expect(end(Array(alone.prefix(2))) == [["baby0"], ["baby1", "mother"]])
        // Later that day somebody took her once more, and the two are one post.
        var again = frame("again", [Person(who: 1, x: 0.45, y: 0.3)], seconds: 2400)
        (again.day, again.axis, again.turned, again.labels) = (64, 58, -off(0.7), child)
        #expect(end([alone[1], again]) == [["baby1", "again"]])
    }

    /// Forty in rows, and it is asked of every take of them.
    @Test func aClassPhotographIsNoLongerQuestion() {
        var all = (0..<40).map {
            Person(who: $0, x: 0.06 + 0.097 * Double($0 % 10), y: 0.3 + 0.1 * Double($0 / 10),
                   width: 0.06)
        }
        all[39] = Person(who: 39, x: 0.5, y: 0.85, width: 0.06)
        let later = Array(seen(all, aside: 0.004).dropLast())
        let frames = [frame("one", all), frame("two", later, seconds: 8)]
        let assets = Dictionary(uniqueKeysWithValues: frames.map {
            ($0.id, AssetRecord(
                stableID: $0.id, creationDate: start.addingTimeInterval($0.minute * 60),
                mediaType: .photo, pixelWidth: 3024, pixelHeight: 4032
            ))
        })
        let context = SameShot.Context(
            assets: assets,
            signals: Dictionary(uniqueKeysWithValues: frames.map {
                ($0.id, VisionSignals(assetID: $0.id, aestheticScore: 0.8, faceRects: $0.people ?? []))
            }),
            configuration: .default, plates: [
                "one": plate(of: all), "two": plate(of: later),
            ]
        )
        let spent = ContinuousClock().measure {
            #expect(SameShot.isSomebodyMissing(of: "one", in: "two", context: context))
        }
        #expect(spent < .milliseconds(60), "\(spent)")
    }

    /// Two pictures have each other. What moves is still news to them.
    @Test func aClipJoinsTwo() {
        func after(_ frame: Frame) -> [String] { feed([told] + others, leaving: [frame])[0] }
        let clip = Frame(
            id: "clip", day: 0, minute: 0.7, axis: 0, turned: off(0.6), clip: true, seen: 4
        )
        #expect(after(clip) == ["a", "clip", "c"])
        // A story takes in what moves too, but not the very same shot.
        let story = [told + [Frame(id: "d", day: 0, minute: 90, axis: 8)]] + others
        #expect(feed(story, leaving: [clip])[0] == ["a", "clip", "c", "d"])
        var same = clip
        same.turned = off(0.5)
        #expect(feed(story, leaving: [same])[0] == ["a", "c", "d"])
    }

    @Test func whatTheReaderDecidedHoldsForCompanyToo() {
        let alone = Frame(id: "alone", day: 0, axis: 0)
        let soon = Frame(id: "soon", day: 0, minute: 0.5, axis: 0, turned: off(0.65))
        let post = Self.post("p0", ["alone"], at: start).spec
        #expect(feed(
            [[alone]] + others, leaving: [soon],
            choices: ReaderChoices(loved: [LovedPost(post: post, lovedAt: start)])
        )[0] == ["alone"])
        let gone = Self.post("gone", ["z"], at: start).spec
        #expect(!feed(
            [[alone]] + others,
            leaving: [soon, Frame(id: "z", day: 0, minute: 0.6, axis: 0, turned: off(0.75))],
            choices: ReaderChoices(hidden: [HiddenChoice(post: gone, hiddenAt: start, isStory: true)])
        ).joined().contains("soon"))
    }

    /// The first posts of a feed are chosen before the rest has been looked at.
    @Test func thePostsThatWereThereBeforeGetCompanyAtTheEnd() {
        let alone = Frame(id: "alone", day: 0, axis: 0)
        let soon = Frame(id: "soon", day: 0, minute: 0.5, axis: 0, turned: off(0.65))
        func top(looked: Double) -> [[String]] {
            Array(feed(others, under: [[alone], told], leaving: [soon], looked: looked).prefix(2))
        }
        #expect(top(looked: 0.6) == [["alone"], ["a", "c"]])
        #expect(top(looked: 1) == [["alone", "soon"], ["a", "c"]])
    }

    // MARK: - More of the same occasion

    @Test func aPostTakesInWhatItsOccasionLeftBehind() {
        let after = feed([told], leaving: [
            Frame(id: "b", day: 0, minute: 30, axis: 8, size: (4032, 3024)),
            Frame(id: "early", day: 0, minute: -20, axis: 12, size: (4032, 3024)),
        ])
        // In the order it happened, and still opening on the picture it opened on.
        #expect(after == [["a", "early", "b", "c"]])
    }

    @Test func nothingJoinsThatShowsTheSameAgain() {
        let after = feed([told], leaving: [
            Frame(id: "again", day: 0, minute: 0.2, axis: 0, turned: 0.3),
            Frame(id: "hoursLater", day: 0, minute: 100, axis: 4, turned: 0.3),
        ])
        #expect(after == [["a", "c"]])
    }

    /// Minutes apart two pictures of one scene are one picture. Later in the day the
    /// same garden is worth a second look.
    @Test func theSameSceneLaterMayLookALittleAlike() {
        let turned = 2 * asin(alike * 0.8 / 2)
        #expect(feed([told], leaving: [
            Frame(id: "soon", day: 0, minute: 1, axis: 0, turned: turned)
        ]) == [["a", "c"]])
        #expect(feed([told], leaving: [
            Frame(id: "later", day: 0, minute: 31, axis: 0, turned: turned)
        ]) == [["a", "later", "c"]])
    }

    @Test func junkAndDullPicturesStayOut() {
        #expect(feed([told], leaving: [
            Frame(id: "junk", day: 0, minute: 30, axis: 8, junk: 1),
            Frame(id: "dull", day: 0, minute: 40, axis: 12, worth: 0.42),
        ]) == [["a", "c"]])
    }

    /// A street at night, or friends seen from behind: plain to one probe, and the other
    /// is as sure as it can be that nobody saved or photographed a screen.
    @Test func aPlainPictureIsWelcomeWhenBothAreSureOfIt() {
        #expect(feed([told], leaving: [
            Frame(id: "street", day: 0, minute: 30, axis: 8, worth: 0.40, junk: -0.3),
            Frame(id: "shelf", day: 0, minute: 40, axis: 12, worth: 0.40),
        ]) == [["a", "street", "c"]])
    }

    /// Interesting, and worse than anything the feed shows.
    @Test func whatIsWorseThanTheWeakestStaysOut() {
        #expect(feed([told] + hundred, leaving: [
            Frame(id: "poster", day: 0, minute: 30, axis: 8, worth: 0.5, junk: 0.2)
        ])[0] == ["a", "c"])
    }

    @Test func threePicturesOfOneThingAreEnough() {
        // Ten more of one stage, each a little further on.
        let stage = (0..<10).map {
            Frame(
                id: "stage\($0)", day: 0, minute: 5 + 2 * Double($0), axis: 8,
                turned: Double($0) * 2 * asin(alike * 1.05 / 2) / 9
            )
        }
        let after = feed([told], leaving: stage)
        #expect(after[0].filter { $0.hasPrefix("stage") }.count <= 3)
        #expect(after[0].first == "a")
    }

    @Test func aPostStaysShortEnoughToSwipe() {
        let more = (0..<25).map {
            Frame(id: "m\($0)", day: 0, minute: 10 * Double($0) - 100, axis: 2 * $0 + 6)
        }
        #expect(feed([told], leaving: more)[0].count == 10)
    }

    @Test func aClipFromElsewhereHasToBeSurelyNoJunk() {
        let clips = (0..<3).map {
            Frame(id: "clip\($0)", day: 0, minute: 10 + 15 * Double($0), axis: 8 + 2 * $0, clip: true)
        }
        let after = feed([told], leaving: clips + [
            Frame(
                id: "saved", day: 0, minute: 20, axis: 20, junk: 0.1, clip: true,
                header: nil, place: false
            ),
            Frame(
                id: "sent", day: 0, minute: 32.5, axis: 26, junk: -0.2, clip: true,
                header: nil, place: false
            ),
            Frame(id: "slip", day: 0, minute: 25, axis: 22, clip: true, seconds: 1),
        ])
        #expect(Set(after[0]) == ["a", "c", "clip0", "clip1", "clip2", "sent"])
    }

    /// The one frame of a show that was looked at says little for the evening. The same
    /// crowd filmed off a television says nothing.
    @Test func whatHappenedOnFilmNeedsNoGoodFrame() {
        let crowd = [SceneLabel("concert", confidence: 0.8)]
        let after = feed([told], leaving: [
            Frame(id: "song", day: 0, minute: 20, axis: 8, worth: 0.2, labels: crowd, clip: true),
            Frame(
                id: "television", day: 0, minute: 40, axis: 12, worth: 0.2, junk: 0.3,
                labels: crowd, clip: true
            ),
            Frame(id: "walk", day: 0, minute: 80, axis: 16, worth: 0.2, junk: 0.1, clip: true),
        ])
        #expect(after == [["a", "song", "c"]])
    }

    /// A clip somebody is in from beginning to end is about them, whatever its one best
    /// frame looks like.
    @Test func aClipAboutSomebodyNeedsNoGoodFrameEither() {
        #expect(feed([told], leaving: [
            Frame(id: "friend", day: 0, minute: 20, axis: 8, worth: 0.2, junk: 0.1, faces: 0, clip: true, seen: 3),
            Frame(id: "passer-by", day: 0, minute: 40, axis: 12, worth: 0.2, junk: 0.1, faces: 0, clip: true, seen: 1),
        ]) == [["a", "friend", "c"]])
    }

    /// A slide with nobody on it. Nothing on a screen looks like that.
    @Test func aClipThatIsSurelySomewhereNeedsNobodyInIt() {
        #expect(feed([told], leaving: [
            Frame(id: "slide", day: 0, minute: 20, axis: 8, worth: 0.2, faces: 0, clip: true)
        ]) == [["a", "slide", "c"]])
    }

    /// A friend's photograph lost its header in a chat, like everything that is saved
    /// from one. Only when the probe is sure does it count as theirs.
    @Test func aFriendsPhotographIsWelcome() {
        func from(_ name: String, junk: Double) -> Frame {
            Frame(id: name, day: 0, minute: 30, axis: 8, junk: junk, header: false, place: false, size: (1200, 1600))
        }
        let own = (0..<20).map { Frame(id: "own\($0)", day: 200 + $0, axis: 2 * $0, worth: 0.1) }
        #expect(feed([told], leaving: own + [from("friend", junk: 0)]).first == ["a", "friend", "c"])
        #expect(feed([told] + hundred, leaving: own + [from("poster", junk: 0.1)]).first == ["a", "c"])
    }

    /// Apps save their pictures as large as the screen, and some of them are an evening.
    @Test func aPictureAsLargeAsTheScreenHasToBeSurelyNoJunk() {
        func saved(junk: Double) -> Frame {
            Frame(id: "x", day: 0, minute: 30, axis: 8, junk: junk, header: false, size: (1242, 2208))
        }
        #expect(feed([told], leaving: [saved(junk: 0)]).first == ["a", "x", "c"])
        #expect(feed([told], leaving: [saved(junk: 0.1)]).first == ["a", "c"])
    }

    /// Two pictures that have a page each would share one with it.
    /// Five things a friend saw, saved in the same minute, and one the probe doubts. The
    /// minute is that of the saving, so they are no three pictures of one moment.
    @Test func whatAFriendSentInOneGoJoinsWhenItIsSurelyNoJunk() {
        func sent(_ id: String, axis: Int, junk: Double = -0.2) -> Frame {
            Frame(
                id: id, day: 0, minute: 60, axis: axis, junk: junk,
                header: false, place: false, size: (1170, 1560)
            )
        }
        let own = [sent("one", axis: 20), sent("two", axis: 24)]
        let left = [
            sent("three", axis: 28), sent("four", axis: 32), sent("five", axis: 36),
            sent("odd", axis: 40, junk: 0.1),
        ]
        #expect(Set(feed([own] + hundred, leaving: left)[0]) == ["one", "two", "three", "four", "five"])
    }

    /// The walls hold back what was saved in one go. It may join a post, and is never one
    /// by itself.
    @Test func whatTheWallsHeldBackMayOnlyJoin() {
        func saved(_ id: String, day: Int) -> Frame {
            Frame(id: id, day: day, minute: 30, axis: 40, worth: 0.7, junk: -0.2, faces: 3, header: nil)
        }
        let after = feed(
            [told] + (1...20).map { day in
                [Frame(id: "o\(day)", day: day * 3, axis: 2 * (day % 28)),
                 Frame(id: "q\(day)", day: day * 3, minute: 40, axis: 2 * ((day + 9) % 28))]
            },
            leaving: [saved("joins", day: 0), saved("alone", day: 100)],
            arrived: ["joins", "alone"]
        )
        #expect(after[0] == ["a", "joins", "c"])
        #expect(!after.joined().contains("alone"))
    }

    @Test func aPostNeedsAPictureSomebodyStopsFor() {
        let own = [
            Frame(id: "a", day: 0, axis: 0, worth: 0.6),
            Frame(id: "c", day: 0, minute: 60, axis: 4, worth: 0.44),
        ]
        let plain = [
            Frame(id: "x", day: 3, axis: 20, worth: 0.45),
            Frame(id: "y", day: 3, minute: 20, axis: 24, worth: 0.45),
        ]
        let good = Frame(id: "z", day: 3, minute: 40, axis: 28, worth: 0.49)
        #expect(feed([own], leaving: plain) == [["a", "c"]])
        #expect(feed([own], leaving: plain + [good]) == [["a", "c"], ["z", "x", "y"]])
    }

    @Test func whatOnlyMakesTheOthersSmallerStaysOut() {
        let three = told + [Frame(id: "e", day: 0, minute: 90, axis: 8)]
        #expect(feed([three], leaving: [
            Frame(id: "one", day: 0, minute: 30, axis: 12)
        ]) == [["a", "c", "e"]])
    }

    /// Two files of one length minutes apart are one clip, saved twice.
    /// Whoever filmed it has marked it.
    @Test func aFavouriteClipNeedsNoJudgeEither() {
        var clip = Frame(id: "clip", day: 0, minute: 30, axis: 8, junk: 0.1, faces: 0, clip: true)
        #expect(feed([told], leaving: [clip]) == [["a", "c"]])
        clip.favourite = true
        #expect(feed([told], leaving: [clip]) == [["a", "clip", "c"]])
    }

    @Test func aClipThatWasSavedTwiceComesOnce() {
        let after = feed([told], leaving: [
            Frame(id: "clip", day: 0, minute: 20, axis: 8, clip: true, seconds: 37.3),
            Frame(id: "again", day: 0, minute: 24, axis: 12, clip: true, seconds: 37.3),
            Frame(id: "other", day: 0, minute: 28, axis: 16, clip: true, seconds: 12),
        ])
        #expect(after[0].filter { ["clip", "again"].contains($0) }.count == 1)
        #expect(after[0].contains("other"))
    }

    @Test func whatWasHiddenDoesNotComeBackInAnotherPost() {
        let gone = Self.post("gone", ["b", "z"], at: start).spec
        let hidden = ReaderChoices(hidden: [HiddenChoice(post: gone, hiddenAt: start, isStory: true)])
        #expect(feed([told], leaving: [Frame(id: "b", day: 0, minute: 30, axis: 8)], choices: hidden) == [["a", "c"]])
    }

    @Test func aPostWithAHeartStaysAsItIs() {
        let loved = ReaderChoices(loved: [LovedPost(post: Self.post("p0", ["a", "c"], at: start).spec, lovedAt: start)])
        #expect(feed([told], leaving: [Frame(id: "b", day: 0, minute: 30, axis: 8)], choices: loved) == [["a", "c"]])
    }

    /// The heart was given to the post as it was then, and feeds are made again.
    @Test func aPostWithAHeartKeepsWhatItHadTakenIn() {
        let loved = ReaderChoices(loved: [LovedPost(post: Self.post("p0", ["a", "b", "c"], at: start).spec, lovedAt: start)])
        #expect(feed([told], leaving: [
            Frame(id: "b", day: 0, minute: 30, axis: 8), Frame(id: "d", day: 0, minute: 40, axis: 12),
        ], choices: loved) == [["a", "b", "c"]])
    }

    /// The same occasion is told differently in a feed that was made anew. The post they
    /// loved showed that picture, and so does this one. A finished feed changes nothing.
    @Test func aPictureOfAPostWithAHeartIsShownAgain() {
        let loved = ReaderChoices(loved: [LovedPost(post: Self.post("p0", ["a", "b"], at: start).spec, lovedAt: start)])
        let left = [Frame(id: "b", day: 0, minute: 30, axis: 8, worth: 0.2)]
        #expect(feed([told], leaving: left) == [["a", "c"]])
        #expect(feed([told], leaving: left, choices: loved) == [["a", "b", "c"]])
        #expect(feed([told], leaving: left, choices: loved, finished: true) == [["a", "c"]])
        // Unless they never want to see it again, or a wall has taken it out.
        #expect(feed([told], leaving: [], choices: loved, banished: left) == [["a", "c"]])
        #expect(feed([told], leaving: [], choices: loved) == [["a", "c"]])
    }

    /// The new feed tells a day in two posts where they loved one. The post with most of it
    /// takes the rest, or no post would show the heart. The other keeps what is its own, and
    /// one that would be left with a single picture goes along.
    @Test func aPostWithAHeartIsNotTornInTwo() {
        func at(_ id: String, _ minute: Double, _ axis: Int, clip: Bool = false) -> Frame {
            Frame(id: id, day: 100, minute: minute, axis: axis, clip: clip, seconds: 12)
        }
        let early = [at("boat", 0, 0), at("swim", 20, 4), at("own", 40, 8)]
        let late = [at("meal", 300, 16), at("film", 320, 20, clip: true), at("dance", 340, 24), at("night", 360, 28)]
        let theirs = ["boat", "swim", "meal"]
        func day(_ late: [Frame], loved: [[String]], finished: Bool = false) -> [[String]] {
            let mine = Set((early + late).map(\.id))
            return feed(pairs + [early, late], leaving: [], choices: ReaderChoices(
                loved: loved.enumerated().map {
                    LovedPost(post: Self.post("day-\($0)", $1, at: start).spec, lovedAt: start)
                }
            ), finished: finished).filter { !mine.isDisjoint(with: $0) }
        }
        let apart = [early.map(\.id), late.map(\.id)]
        #expect(day(late, loved: []) == apart)
        #expect(day(late, loved: [theirs]) == [["boat", "swim", "own", "meal"], ["dance", "film", "night"]])
        #expect(day(Array(late.prefix(2)), loved: [theirs]) == [["boat", "swim", "own", "meal", "film"]])
        #expect(day([late[0]], loved: [theirs]) == [["boat", "swim", "own", "meal"]])
        // One they loved as it is gives up nothing, and a finished feed stays what it is.
        #expect(day(late, loved: [theirs, apart[1]]) == apart)
        #expect(day(late, loved: [theirs], finished: true) == apart)
        // Ten pictures are a full post.
        func many(_ count: Int) -> [Frame] {
            [late[0]] + (0..<count).map { at("more\($0)", 400 + Double($0) * 20, 32 + $0 * 2) }
        }
        #expect(day(many(6), loved: [["boat", "swim"] + many(6).map(\.id)]).map(\.count) == [10])
        #expect(day(many(7), loved: [["boat", "swim"] + many(7).map(\.id)]).map(\.count) == [3, 8])
    }

    /// Two takes of one shot stood in the post they loved, and a third picture of that hour.
    /// The new feed chose other takes. Theirs stand there again, each in the place of the
    /// take that is likest, and the third beside them.
    @Test func theTakesOfAPostWithAHeartAreTheOnesShown() {
        func take(_ id: String, second: Double, turned: Double, worth: Double = 0.8) -> Frame {
            Frame(id: id, day: 100, minute: second / 60, axis: 56, turned: off(turned), worth: worth)
        }
        let shown = [take("one", second: 0, turned: 0), take("two", second: 40, turned: 0.6)]
        let theirs = [
            take("one again", second: 4, turned: 0.1, worth: 0.3),
            take("two again", second: 44, turned: 0.65, worth: 0.3),
            Frame(id: "third", day: 100, minute: 12, axis: 60, worth: 0.3),
        ]
        let post = Self.post("day", theirs.map(\.id), at: start).spec
        let loved = ReaderChoices(loved: [LovedPost(post: post, lovedAt: start)])
        #expect(feed(pairs + [shown], leaving: theirs).contains(["one", "two"]))
        let again = feed(pairs + [shown], leaving: theirs, choices: loved)
        #expect(again.last == ["one again", "two again", "third"])
        #expect(again.dropLast() == feed(pairs + [shown], leaving: theirs).dropLast())
        // Of a day that nothing else is told of, the post they loved is told again.
        let unloved = feed(pairs, leaving: theirs), told = feed(pairs, leaving: theirs, choices: loved)
        #expect(!unloved.joined().contains { $0.contains("again") })
        #expect(told.filter { !unloved.contains($0) } == [["one again", "two again", "third"]])
        #expect(told.count == unloved.count + 1)
        // One of the two is up already, and the other is the same shot.
        let half = [theirs[0], take("two", second: 8, turned: 0.2)]
        let one = feed(pairs + [[half[0]]], leaving: [half[1]], choices: ReaderChoices(loved: [
            LovedPost(post: Self.post("day", half.map(\.id), at: start).spec, lovedAt: start),
        ]))
        #expect(one.last == ["one again"])
    }

    /// The new feed shows a shot they loved in another post, by the take of six seconds later.
    /// The post they loved shows it as they knew it, and the other one gives up its take.
    @Test(arguments: ["p0", "day-0\(FeedRanker.toldLast)b"])
    func aLovedShotStandsInOnePost(of name: String) {
        let theirs = Frame(id: "b", day: 0, minute: 30, axis: 56)
        let isPart = name == "p0"
        let post = Self.post(name, isPart ? ["a", "c", "b"] : ["b"], at: start).spec
        func told(_ other: Frame) -> Set<[String]> {
            let month = [Frame(id: "m", day: 9, axis: 48), other, Frame(id: "n", day: 12, axis: 52)]
            return Set(feed(
                [self.told, month] + pairs.dropFirst(), leaving: [theirs],
                choices: ReaderChoices(loved: [LovedPost(post: post, lovedAt: start)])
            ).filter { !Set($0).isDisjoint(with: ["a", "b", "b again", "m"]) })
        }
        let whole: Set = isPart ? [["a", "b", "c"]] : [["a", "c"], ["b"]]
        let take = Frame(id: "b again", day: 0, minute: 30.1, axis: 56, turned: off(0.26))
        #expect(told(take) == whole.union([["m", "n"]]))
        // Saved once more the day after, it takes nothing away from the post they loved.
        let copy = Frame(id: "b again", day: 1, axis: 56, header: false, place: false)
        #expect(told(copy).isSuperset(of: whole))
    }

    /// A gathered post they loved has all of its pictures, also where another take of one was
    /// told in the new feed, in a post or alone.
    @Test(arguments: [0.3, 0.5]) func aLovedGatheredPostKeepsItsTake(worth: Double) {
        let three = (0..<3).map {
            Frame(id: "g\($0)", day: 100 + 30 * $0, axis: 50 + 2 * $0, worth: worth, near: false)
        }
        let again = Frame(
            id: "g1 again", day: 130, minute: 0.1, axis: 52, turned: off(0.26), worth: worth, near: false
        )
        let post = Self.post("gathered:g0", three.map(\.id), at: start).spec
        let choices = ReaderChoices(loved: [LovedPost(post: post, lovedAt: start)])
        let month = [Frame(id: "m", day: 120, axis: 40), again, Frame(id: "n", day: 135, axis: 42)]
        for (told, left) in [(month, [["m", "n"]]), ([again], [])] {
            let feed = feed([told] + pairs, leaving: three, choices: choices)
            #expect(Set(feed.filter { !Set($0).isDisjoint(with: ["m", "g0", "g1", "g1 again", "g2"]) })
                == Set([["g0"], ["g1"], ["g2"]] + left))
        }
    }

    /// Two posts of the new feed show another take each of one shot they loved, and theirs is
    /// told all the same.
    @Test func aLovedShotWithTwoOtherTakesIsTold() {
        let one = Frame(id: "b1", day: 0, minute: 30.1, axis: 56, turned: off(0.26))
        let two = Frame(id: "b2", day: 0, minute: 29.9, axis: 56, turned: off(0.26))
        let theirs = Frame(id: "b", day: 0, minute: 30, axis: 56)
        let post = Self.post("day-0\(FeedRanker.toldLast)b", ["b"], at: start).spec
        let told = feed(
            [[Frame(id: "m", day: 9, axis: 48), one, Frame(id: "n", day: 12, axis: 52)],
             [Frame(id: "k", day: 20, axis: 44), two, Frame(id: "l", day: 22, axis: 46)]] + pairs,
            leaving: [theirs], choices: ReaderChoices(loved: [LovedPost(post: post, lovedAt: start)])
        )
        #expect(Set(told.filter { !Set($0).isDisjoint(with: ["m", "k", "b", "b1", "b2"]) })
            == [["m", "n"], ["k", "l"], ["b"]])
    }

    /// A loved post that was told last stays whole, and the other post gives up its take, also
    /// one with a heart in Photos. Two takes that were both loved here both stay.
    @Test(arguments: [true, false]) func aLovedPostIsNotTornApartByATake(favourite: Bool) {
        let take = Frame(
            id: "b1", day: 0, minute: 30.1, axis: 56, turned: off(0.26), favourite: favourite
        )
        let whole = Self.post("day-0\(FeedRanker.toldLast)b", ["x", "b", "y"], at: start).spec
        let month = Self.post("month", ["m", "b1", "n"], at: start).spec
        func told(loving posts: [PostSpec]) -> Set<[String]> {
            Set(feed(
                [[Frame(id: "m", day: 9, axis: 48), take, Frame(id: "n", day: 12, axis: 52)]] + pairs,
                leaving: [
                    Frame(id: "x", day: 0, minute: 20, axis: 8), Frame(id: "b", day: 0, minute: 30, axis: 56),
                    Frame(id: "y", day: 0, minute: 60, axis: 10),
                ],
                choices: ReaderChoices(loved: posts.map { LovedPost(post: $0, lovedAt: start) })
            ).filter { !Set($0).isDisjoint(with: ["x", "b", "b1", "y", "m"]) })
        }
        #expect(told(loving: [whole]) == [["m", "n"], ["x", "b", "y"]])
        #expect(told(loving: [whole, month]) == [["m", "b1", "n"], ["x", "b", "y"]])
    }

    /// Films that a friend sent in one second are many films, also where one has a heart.
    @Test func aFilmSentInTheSameSecondIsNoOtherTake() {
        func film(_ id: String, _ turned: Double, _ seconds: Double) -> Frame {
            Frame(id: id, day: 100, minute: 0, axis: 56, turned: turned, worth: 0.6, clip: true, seconds: seconds, seen: 4, header: nil, place: false)
        }
        let post = Self.post("day-100\(FeedRanker.toldLast)A", ["A"], at: start).spec
        let month = [Frame(id: "m", day: 120, axis: 40), film("B", off(0.78), 35), Frame(id: "n", day: 135, axis: 42)]
        let all = feed(
            [month] + pairs, leaving: [film("A", 0, 20)],
            choices: ReaderChoices(loved: [LovedPost(post: post, lovedAt: start)])
        )
        #expect(all.filter { !Set($0).isDisjoint(with: ["A", "B"]) } == [["m", "B", "n"], ["A"]])
    }

    /// What is left of the other post is still a post, or it goes. Where it would take
    /// something with a heart along, or leave a story they hid, it stays as it was.
    @Test func whatIsLeftOfAPostWithoutItsTake() {
        let frames = [("b", 30.0, 56), ("b1", 30.1, 56), ("m", 300, 40), ("x", 400, 44)]
        let assets = Dictionary(uniqueKeysWithValues: frames.map { name, minute, _ in
            (name, AssetRecord(
                stableID: name, creationDate: start.addingTimeInterval(minute * 60), hasCameraMetadata: true
            ))
        })
        let signals = Dictionary(uniqueKeysWithValues: frames.map { name, _, axis in
            (name, VisionSignals(
                assetID: name, aestheticScore: 0.6, featureVector: (0..<64).map { $0 == axis ? 1 : 0 }
            ))
        })
        func post(_ ids: [String]) -> PostSpec { Self.post(ids.joined(), ids, at: start).spec }
        func left(
            _ ids: [String], loved: [[String]] = [["b"]], hearts: Set<String> = [], hidden: [String] = []
        ) -> [[String]] {
            ReplayPipeline.withoutOtherTakes(
                ofWhatTheyLovedIn: [post(ids), post(["b"])], choices: ReaderChoices(
                    loved: loved.map { LovedPost(post: post($0), lovedAt: start) },
                    hidden: [HiddenChoice(post: post(hidden), hiddenAt: start, isStory: true)]
                ), hearts: hearts, timeZone: .gmt,
                in: SameShot.Context(assets: assets, signals: signals, configuration: .default, plates: [:])
            ).map(\.orderedAssetIDs)
        }
        #expect(left(["m", "b1", "x"]) == [["m", "x"], ["b"]])
        #expect(left(["m", "b1"]) == [["b"]])
        #expect(left(["b1"]) == [["b"]])
        #expect(left(["m", "b1"], hearts: ["m"]) == [["m", "b1"], ["b"]])
        #expect(left(["m", "b1"], loved: [["b"], ["m", "x"]]) == [["m", "b1"], ["b"]])
        #expect(left(["m", "b1", "x"], hidden: ["m"]) == [["b"]])
        #expect(left(["m", "b1", "x"], hearts: ["x"], hidden: ["m"]) == [["m", "b1", "x"], ["b"]])
        // The post with the heart is never touched, whatever else stands in it.
        #expect(left(["m", "b1", "x"], loved: [["b"], ["m", "x"]]) == [["m", "b1", "x"], ["b"]])
    }

    /// They loved a post of a day and hid another. Theirs is told, also when the new feed made
    /// one of the two, and nothing else of that day comes with it.
    @Test func hidingAPostTakesNoOtherOfItsDayAway() {
        let theirs = [
            Frame(id: "x", day: 0, minute: 30, axis: 56, worth: 0.2),
            Frame(id: "y", day: 0, minute: 40, axis: 60, worth: 0.2),
        ]
        let rest = Frame(id: "z", day: 0, minute: 50, axis: 52, worth: 0.9, faces: 2)
        let days = Array(pairs.dropFirst())
        let gone = HiddenChoice(
            post: Self.post("gone", ["a", "c"], at: start).spec, hiddenAt: start, isStory: true
        )
        func theDay(_ posts: [[Frame]], loved: Bool, leaving left: [Frame]) -> [[String]] {
            let post = Self.post("mine", ["x", "y"], at: start).spec
            let choices = ReaderChoices(
                loved: loved ? [LovedPost(post: post, lovedAt: start)] : [], hidden: [gone]
            )
            return feed(posts, leaving: left, choices: choices).filter {
                !Set($0).isDisjoint(with: ["a", "c", "x", "y", "z"])
            }
        }
        #expect(theDay(days, loved: false, leaving: told + theirs + [rest]).isEmpty)
        #expect(theDay(days, loved: true, leaving: told + theirs + [rest]) == [["x", "y"]])
        let whole = told + [theirs[0]]
        #expect(theDay(days + [whole], loved: false, leaving: [theirs[1], rest]) == [["a", "c", "x"]])
        #expect(theDay(days + [whole], loved: true, leaving: [theirs[1], rest]) == [["x", "y"]])
        // Of a post that is mostly another day they see the rest of it, with theirs in it.
        let own = [Frame(id: "e", day: 0, minute: 90, axis: 48), Frame(id: "f", day: 0, minute: 99, axis: 46)]
        #expect(theDay(days + [[told[0], theirs[0]] + own], loved: true, leaving: [theirs[1]])
            == [["a", "x", "y", "e", "f"]])
    }

    /// Of two takes they asked never to see the one. The other stood in a post they loved.
    @Test func whatTheyNeverWantToSeeHasNoOtherTake() {
        let post = Self.post("p0", ["a", "b"], at: start).spec
        func shown(_ never: Frame) -> [[String]] {
            feed([told], leaving: [Frame(id: "b", day: 0, minute: 30, axis: 8, worth: 0.2)], choices: ReaderChoices(
                loved: [LovedPost(post: post, lovedAt: start)],
                hidden: [HiddenChoice(
                    post: Self.post("n", [never.id], at: start).spec, hiddenAt: start, isStory: false
                )]
            ), banished: [never])
        }
        #expect(shown(Frame(id: "n", day: 0, minute: 30.1, axis: 8, turned: off(0.3))) == [["a", "c"]])
        #expect(shown(Frame(id: "n", day: 0, minute: 30.1, axis: 12)) == [["a", "b", "c"]])
    }

    /// The feed shows one picture of the day they loved in a post that is about no day. It
    /// stays that, and the rest of theirs is told by itself.
    @Test(arguments: [PostArchetype.thenAndNow, nil])
    func whatIsAboutNoDayTakesInNothingOfOne(as shape: PostArchetype?) {
        let theirs = [
            Frame(id: "x", day: 0, minute: 30, axis: 56, worth: 0.2),
            Frame(id: "y", day: 0, minute: 40, axis: 60, worth: 0.2),
        ]
        let two = [Frame(id: "old", day: 61, axis: 48), told[0]]
        let post = Self.post("mine", ["a", "x", "y"], at: start).spec
        let told = feed(
            pairs.dropFirst() + [two], leaving: theirs,
            choices: ReaderChoices(loved: [LovedPost(post: post, lovedAt: start)]),
            names: shape == nil ? [20: "subject:dog"] : [:], shapes: shape.map { [20: $0] } ?? [:]
        )
        #expect(told.contains(["old", "a"]) && told.contains(["x", "y"]))
    }

    /// A post that was told here and was given a heart is told again as it was.
    @Test func aToldPostWithAHeartComesBackWhole() {
        let post = Self.post("day-100\(FeedRanker.toldLast)x", ["y", "x"], at: start).spec
        let more = untold + [Frame(id: "z", day: 100, minute: 40, axis: 52, worth: 0.9, faces: 2)]
        #expect(!feed(pairs, leaving: more).contains(["y", "x"]))
        #expect(feed(pairs, leaving: more, choices: ReaderChoices(loved: [LovedPost(post: post, lovedAt: start)])).contains(["y", "x"]))
    }

    /// Half of the post is a story the reader put away. It goes, and nothing that it takes
    /// in keeps it.
    @Test func aPostOfAHiddenStoryTakesInNothing() {
        let gone = Self.post("gone", ["a", "z"], at: start).spec
        let hidden = ReaderChoices(hidden: [HiddenChoice(post: gone, hiddenAt: start, isStory: true)])
        #expect(feed([told], leaving: [Frame(id: "b", day: 0, minute: 30, axis: 8)], choices: hidden) == [["a", "c"]])
    }

    /// Pictures the reader never wants to see again are not in the library any more. What
    /// looks like them stays away, and what is left of their occasion makes no post.
    @Test func whatLooksLikeABanishedPictureStaysAwayToo() {
        func feed(_ posts: [[Frame]], leaving left: [Frame], without: Frame) -> [[String]] {
            let choice = HiddenChoice(post: Self.post("gone", [without.id], at: start).spec, hiddenAt: start, isStory: false)
            return self.feed(posts, leaving: left, choices: ReaderChoices(hidden: [choice]), banished: [without])
        }
        let twin = Frame(id: "twin", day: 0, minute: 30, axis: 8, turned: 0.75)
        #expect(feed([told], leaving: [twin], without: Frame(id: "z", day: 0, minute: 90, axis: 8)) == [["a", "twin", "c"]])
        #expect(feed([told], leaving: [twin], without: Frame(id: "z", day: 0, minute: 29.8, axis: 8)) == [["a", "c"]])
        let two = Frame(id: "two", day: 100, axis: 56, faces: 2)
        #expect(feed(pairs, leaving: [two], without: Frame(id: "z", day: 103, axis: 60)).contains(["two"]))
        #expect(!feed(pairs, leaving: [two], without: Frame(id: "z", day: 103, axis: 56, turned: 0.3)).joined().contains("two"))
        #expect(!feed(pairs, leaving: [two], without: Frame(id: "z", day: 100, minute: 20, axis: 60)).joined().contains("two"))
    }

    @Test func whatLooksLikeAHiddenPictureStaysAwayToo() {
        func hiding(_ id: String) -> ReaderChoices {
            ReaderChoices(hidden: [
                HiddenChoice(post: Self.post("gone", [id], at: start).spec, hiddenAt: start, isStory: true)
            ])
        }
        let twin = Frame(id: "twin", day: 0, minute: 30, axis: 8, turned: 0.4)
        #expect(feed([told], leaving: [twin]) == [["a", "twin", "c"]])
        #expect(feed([told], leaving: [twin, Frame(id: "z", day: 0, minute: 28, axis: 8)], choices: hiding("z")) == [["a", "c"]])
        // Also after the one they hid was deleted.
        var deleted = hiding("z")
        #expect(feed([told], leaving: [twin], choices: deleted) == [["a", "twin", "c"]])
        deleted.hidden[0].keptOut = ["twin"]
        #expect(feed([told], leaving: [twin], choices: deleted) == [["a", "c"]])
        // An evening that was put away with its post does not get another one.
        let evening = untold + [Frame(id: "late", day: 100, minute: 300, axis: 48)]
        #expect(feed([told] + others, leaving: evening).count == 22)
        #expect(feed([told] + others, leaving: evening, choices: hiding("late")).count == 21)
    }

    @Test func whatGaveItsSeatToABetterOneStaysOut() {
        #expect(feed([told], leaving: [Frame(id: "b", day: 0, minute: 30, axis: 8)], gone: ["b"]) == [["a", "c"]])
    }

    /// Another take of what the last look took out does not come in: not to a post of its
    /// day, not as a post by itself, and not as company.
    @Test func whatWasTakenOutAsARepeatStaysOut() {
        // Out of another post, and like nothing that the feed shows. A friend sent it the next day.
        var taken = Frame(id: "r", day: 1, axis: 60)
        let again = Frame(id: "s", day: 0, minute: 30, axis: 60, turned: off(0.5), worth: 0.7)
        #expect(feed([told], leaving: [taken, again], repeats: [])[0] == ["a", "s", "c"])
        #expect(feed([told], leaving: [taken, again], repeats: ["r"])[0] == ["a", "c"])

        taken.day = 101
        let alone = Frame(id: "s", day: 100, axis: 60, turned: off(0.5), worth: 0.7, faces: 2)
        #expect(feed(pairs, leaving: [taken, alone], gone: ["r"]).contains(["s"]))
        #expect(!feed(pairs, leaving: [taken, alone], repeats: ["r"]).contains(["s"]))

        let own = [Frame(id: "x", day: 100, axis: 56, faces: 2)]
        let other = Frame(id: "s", day: 100, minute: 1, axis: 60, turned: off(0.5), faces: 2)
        #expect(feed([own], leaving: [taken, other], gone: ["r"])[0] == ["x", "s"])
        #expect(feed([own], leaving: [taken, other], repeats: ["r"])[0] == ["x"])

        // The same child at the same table a year later is another day.
        let later = Frame(id: "r", day: 465, axis: 60)
        #expect(feed(pairs, leaving: [later, alone], repeats: ["r"]).contains(["s"]))
        // A copy of the lone picture itself went. The next take is its company all the same.
        let copy = Frame(id: "r", day: 101, axis: 56, faces: 2, header: false)
        let next = Frame(id: "s", day: 100, minute: 1, axis: 56, turned: off(0.57), faces: 2)
        #expect(feed([own], leaving: [copy, next], gone: ["r"])[0] == ["x", "s"])
        #expect(feed([own], leaving: [copy, next], repeats: ["r"])[0] == ["x", "s"])

        // Whoever marked it wants to see it.
        func marked(_ frame: Frame) -> Frame {
            var frame = frame
            frame.favourite = true
            return frame
        }
        taken.day = 1
        #expect(feed([told], leaving: [taken, marked(again)], repeats: ["r"])[0] == ["a", "s", "c"])
        taken.day = 101
        #expect(feed(pairs, leaving: [taken, marked(alone)], repeats: ["r"]).contains(["s"]))
        #expect(feed([own], leaving: [taken, marked(other)], repeats: ["r"])[0] == ["x", "s"])
    }

    /// What a season left over is about no occasion.
    @Test func aPageOfASeasonDoesNotGrow() {
        #expect(feed([told], leaving: [Frame(id: "b", day: 0, minute: 30, axis: 8)], lens: .season) == [["a", "c"]])
    }

    /// Without a photograph in the feed there is nothing to hold a plain one against.
    @Test func aFeedOfClipsTakesInGoodPicturesOnly() {
        let film = [
            Frame(id: "a", day: 0, axis: 0, clip: true, seen: 4),
            Frame(id: "c", day: 0, minute: 60, axis: 4, clip: true, seen: 4),
        ]
        #expect(feed([film], leaving: [
            Frame(id: "dull", day: 0, minute: 20, axis: 12, worth: 0.42, junk: -0.3),
            Frame(id: "b", day: 0, minute: 30, axis: 8, worth: 0.6),
        ]) == [["a", "b", "c"]])
    }

    // MARK: - An occasion nobody told

    private let untold = [
        Frame(id: "x", day: 100, axis: 40, worth: 0.6),
        Frame(id: "y", day: 100, minute: 30, axis: 44, worth: 0.6),
    ]

    @Test func anOccasionNobodyToldGetsAPost() {
        let before = [told] + others
        let after = feed(before, leaving: untold)
        let place = after.firstIndex { Set($0) == ["x", "y"] }
        // Behind the first screenful, and not the last word either.
        #expect(place.map { $0 >= 12 && $0 < after.count - 1 } == true)
        var rest = after
        if let place { rest.remove(at: place) }
        #expect(rest == before.map { $0.map(\.id) })
    }

    /// One or two pictures that only the last look let in wait for the last third of the
    /// feed. Three are a story like any other, and one that somebody loves does not wait.
    @Test func whatIsOftenFillerWaitsForTheEnd() {
        let lone = (0..<6).map { Frame(
            id: "u\($0)", day: 300 + 3 * $0, axis: 2 * $0, turned: .pi / 2, worth: 0.7, faces: 2
        ) }
        let story = (0..<3).map { Frame(
            id: "s\($0)", day: 330, minute: 40 * Double($0), axis: 44 + 2 * $0, worth: 0.7, faces: 2
        ) }
        let heart = Frame(id: "heart", day: 340, axis: 52, worth: 0.7, faces: 2, favourite: true)
        let before = pairs + hundred
        let after = feed(before, leaving: lone + story + [heart], together: true)
        /// How far down the feed somebody meets it, from 0 to 1.
        func depth(_ id: String) -> Double? {
            after.firstIndex { $0.contains(id) }.map { Double($0) / Double(after.count) }
        }
        #expect(lone.allSatisfy { (depth($0.id) ?? 0) > 0.6 })
        #expect(story.allSatisfy { (depth($0.id) ?? 1) < 0.6 })
        #expect((depth("heart") ?? 1) < 0.6)
        // Whatever was there keeps its order, and the last word.
        let new = Set((lone + story + [heart]).map(\.id))
        #expect(after.filter { new.isDisjoint(with: $0) } == before.map { $0.map(\.id) })
        #expect(after.last == before.last?.map(\.id))
    }

    /// Where such posts are nearly as many as all the others, they do not wait to stand side
    /// by side. They begin behind the first screenful.
    /// While the library is read there is always more to come, so filler waits for the end of
    /// it. Whoever has few posts in front of them gets what there is.
    @Test func whileTheLibraryIsReadFillerWaitsForItsEnd() {
        let lone = (0..<3).map { Frame(
            id: "lone\($0)", day: 300 + 3 * $0, axis: 2 * $0, turned: .pi / 2, worth: 0.7, faces: 2
        ) }
        func told(beside posts: Int, whileItIsRead: Bool) -> Int {
            feed(
                Array(pairs.prefix(posts)), leaving: lone, together: true, whileItIsRead: whileItIsRead
            ).joined().count { $0.hasPrefix("lone") }
        }
        #expect(told(beside: 21, whileItIsRead: false) > 0)
        #expect(told(beside: 21, whileItIsRead: true) == 0)
        #expect(told(beside: 12, whileItIsRead: true) == told(beside: 12, whileItIsRead: false))
        #expect(told(beside: 12, whileItIsRead: true) > 0)
    }

    @Test func inASmallLibraryFillerIsSpread() {
        let lone = (0..<10).map { Frame(
            id: "u\($0)", day: 300 + 3 * $0, axis: 2 * $0, turned: .pi / 2, worth: 0.7, faces: 2
        ) }
        let after = feed(pairs, leaving: lone, together: true)
        let places = after.indices.filter { after[$0].count == 1 }
        #expect(places.count == lone.count)
        #expect(places.first.map { $0 >= 12 && $0 < 15 } == true)
        #expect(zip(places, places.dropFirst()).count { $1 == $0 + 1 } <= 2)
    }

    /// What a quarter of the year left over may all be of one day. Then it is the post of
    /// that day, and takes in what else there is of it.
    @Test func aRemainderOfOneDayTellsIt() {
        let gate = Frame(id: "gate", day: 15, minute: 60, axis: 56, worth: 0.7)
        func after(_ second: Frame) -> [String] {
            var posts = pairs
            posts[5] = [posts[5][0], second]
            return feed(posts, leaving: [gate], names: [5: "quarter:2023-Q4:residue:part-1"])
                .first { $0.contains("o5") } ?? []
        }
        #expect(after(pairs[5][1]).contains("gate"))
        #expect(!after(Frame(id: "other", day: 16, axis: 58)).contains("gate"))
    }

    /// Pressed twice, and the focus missed once. The prints say two pictures, and the
    /// pixels say one.
    @Test func aPostNobodyToldShowsNoShotTwice() {
        let table = Scene(1)
        let day = [
            Frame(id: "x", day: 100, axis: 40, worth: 0.7, plate: table.plate()),
            Frame(
                id: "x again", day: 100, minute: 0.1, axis: 40, turned: off(0.9), worth: 0.6,
                plate: table.plate(x: 0.02, side: 0.96)
            ),
            Frame(id: "y", day: 100, minute: 30, axis: 44, worth: 0.6, plate: Scene(2).plate()),
        ]
        let after = feed([told] + others, leaving: day)
        #expect(after.contains { Set($0) == ["x", "y"] })
        #expect(!after.joined().contains("x again"))
    }

    /// It has to open on a photograph somebody would stop at.
    @Test func anOccasionWithoutAGoodPictureStaysUntold() {
        let plain = [
            Frame(id: "x", day: 100, axis: 40, worth: 0.42),
            Frame(id: "y", day: 100, minute: 30, axis: 44, worth: 0.42),
        ]
        #expect(feed([told] + others, leaving: plain).count == 21)
        let film = [
            Frame(id: "x", day: 100, axis: 40, worth: 0.45, junk: 0.1, clip: true),
            Frame(id: "y", day: 100, minute: 30, axis: 44, worth: 0.45, junk: 0.1, clip: true),
        ]
        #expect(feed([told] + others, leaving: film).count == 21)
    }

    /// Two friends are a post by themselves, and one plain face is not.
    @Test func onePictureTellsAnOccasionWhenItIsMoreThanAFace() {
        let two = Frame(id: "two", day: 100, axis: 56, worth: 0.5, faces: 2)
        let one = Frame(id: "one", day: 103, axis: 58, worth: 0.5, faces: 1)
        let after = feed(pairs, leaving: [two, one])
        #expect(after.contains(["two"]))
        #expect(!after.joined().contains("one"))
    }

    /// Whoever took it has marked it, which is more than a judge can say.
    /// A small bird in a big hedge.
    @Test func whatSomebodyTookAgainAndAgainIsAPost() {
        func count(
            takes: Int, worth: Double = 0.42, others: Double? = nil, score: Double = 0.6,
            junk: Double = 0, faces: Int = 0, apart: Double = 1
        ) -> Int {
            let hedge = (0..<takes).map {
                Frame(
                    id: "h\($0)", day: 100, minute: Double($0) * apart, axis: 56,
                    turned: Double($0) * 0.05, worth: $0 == 0 ? worth : others ?? worth,
                    score: score, junk: junk, faces: faces
                )
            }
            return feed(pairs, leaving: hedge).count - pairs.count
        }
        #expect(count(takes: 4) == 1)
        #expect(count(takes: 4, others: 0.36) == 1, "one take was liked")
        #expect(count(takes: 4, faces: 1) == 0, "a face, which a judge can see")
        #expect(count(takes: 4, score: 0.5) == 0, "a blur")
        #expect(count(takes: 3) == 0)
        #expect(count(takes: 4, worth: 0.38) == 0, "a wall")
        #expect(count(takes: 4, junk: 0.3) == 0, "a label")
        #expect(count(takes: 4, apart: 20) == 0, "one now and then")
    }

    @Test func aFavouriteNeedsNoJudge() {
        var one = Frame(id: "one", day: 100, axis: 56, worth: 0.3)
        #expect(!feed(pairs, leaving: [one]).joined().contains("one"))
        one.favourite = true
        #expect(feed(pairs, leaving: [one]).contains(["one"]))
        // One that is badly taken, one that is a long strip, and one the junk probe doubts.
        for (score, size, junk) in [(0.1, (3024, 4032), 0.0), (0.6, (9000, 3800), 0), (0.6, (3024, 4032), 0.5)] {
            (one.score, one.size, one.junk) = (score, size, junk)
            #expect(feed(pairs, leaving: [one]).contains(["one"]))
            one.favourite = false
            #expect(!feed(pairs, leaving: [one]).joined().contains("one"))
            one.favourite = true
        }
    }

    /// What has a heart comes in behind everything else. Whatever is in the feed without it
    /// stays, and stays where it is.
    @Test func aHeartAddsAndMovesNobody() {
        let untold = (0..<12).map { Frame(
            id: "u\($0)", day: 200 + $0, axis: 30 + 2 * $0, worth: 0.7, faces: 2
        ) }
        let hearts = [
            Frame(id: "same hour", day: 0, minute: 30, axis: 56, score: 0.1, junk: 0.5,
                  favourite: true, refused: true),
            Frame(id: "own day", day: 300, axis: 58, worth: 0.1, score: 0.1,
                  labels: [SceneLabel("document", confidence: 0.9)], favourite: true, refused: true),
            Frame(id: "strip", day: 310, axis: 60, worth: 0.3, faces: 0, size: (9000, 3800),
                  favourite: true),
        ]
        let before = feed(pairs, leaving: untold)
        let after = feed(pairs, leaving: untold + hearts)
        #expect(after[0] == ["a", "same hour", "c"])
        #expect(after.contains(["own day"]) && after.contains(["strip"]))
        let ids = Set(hearts.map(\.id))
        #expect(after.map { $0.filter { !ids.contains($0) } }.filter { !$0.isEmpty } == before)
        // Not while the library is still being read, and not twice.
        #expect(feed(pairs, leaving: untold + hearts, looked: 0.6).joined().allSatisfy {
            !["same hour", "own day"].contains($0)
        })
        var again = hearts[1]
        (again.id, again.minute) = ("again", 1)
        let both = feed(pairs, leaving: [hearts[1], again]).joined()
        #expect(both.count { ["own day", "again"].contains($0) } == 1)
    }

    /// Somebody marked one take, and the feed chose another three seconds away. The one with
    /// the heart stands there then, also in a post that was told last or that nobody has
    /// been to yet.
    @Test func theTakeWithTheHeartStandsWhereTheOtherStood() {
        let shown = Frame(id: "shown", day: 100, axis: 56, worth: 0.8, faces: 2)
        let heart = Frame(
            id: "heart", day: 100, minute: 0.05, axis: 56, turned: off(0.2), worth: 0.5,
            faces: 2, favourite: true, refused: true
        )
        func swapped(_ feed: [[String]]) -> [[String]] {
            feed.map { $0.map { $0 == "shown" ? "heart" : $0 } }
        }
        let before = feed(pairs, leaving: [shown])
        #expect(before.contains(["shown"]))
        #expect(feed(pairs, leaving: [shown, heart]) == swapped(before))
        // The other one has a heart too.
        var both = shown
        both.favourite = true
        #expect(feed(pairs, leaving: [both, heart]) == before)

        let more = Frame(id: "more", day: 100, minute: 20, axis: 58, worth: 0.7)
        let standing = feed(pairs, under: [[shown, more]], leaving: [])
        #expect(standing[0] == ["shown", "more"])
        #expect(feed(pairs, under: [[shown, more]], leaving: [heart]) == swapped(standing))
        #expect(feed(pairs, under: [[shown, more]], leaving: [heart], read: true) == standing)
        var choices = ReaderChoices()
        choices.love(Self.post("t0", ["shown", "more"], at: nil).spec, at: start)
        #expect(feed(pairs, under: [[shown, more]], leaving: [heart], choices: choices)
            == standing)
    }

    /// Within a minute the look is enough, whoever has come into the picture. And what stood
    /// beside it and is the same shot too would be shown twice.
    @Test func ofOneMinuteTheTakeWithTheHeartIsEnough() {
        let one = Frame(id: "one", day: 100, axis: 56, worth: 0.8, faces: 2)
        // Two thirds of what is called alike, and two more people.
        var heart = Frame(
            id: "heart", day: 100, minute: 0.6, axis: 56, turned: off(0.52), faces: 4,
            favourite: true, refused: true
        )
        #expect(feed(pairs, leaving: [one, heart]).contains(["heart"]))
        // Later it is another picture, and stands beside that one.
        heart.minute = 1.2
        #expect(feed(pairs, leaving: [one, heart]).contains(["one", "heart"]))

        // A picture and the clip of the same moment, and a heart on what lies between them.
        let clip = Frame(
            id: "clip", day: 100, minute: 0.4, axis: 56, turned: off(0.6), faces: 2,
            clip: true, seen: 4
        )
        #expect(feed(pairs, leaving: [one, clip]).contains(["one", "clip"]))
        (heart.minute, heart.turned, heart.faces) = (0.2, off(0.3), 2)
        let after = feed(pairs, leaving: [one, clip, heart])
        #expect(after.contains(["heart"]) && !after.joined().contains("clip"))
        // In two posts they are two moments, and it can stand in one of them only.
        let two = pairs + [[one], [clip]]
        #expect(feed(two, leaving: [heart]) == feed(two, leaving: []))
    }

    /// What belongs beside it is found at once, so that the next opening changes nothing.
    @Test func openedAgainItHasTheSameCompany() {
        let one = Frame(id: "one", day: 100, axis: 56, worth: 0.8, faces: 2)
        let heart = Frame(
            id: "heart", day: 100, minute: 0.6, axis: 56, turned: off(0.65), faces: 2,
            favourite: true, refused: true
        )
        let first = feed(pairs, leaving: [one, heart], loose: 1)
        #expect(first.contains(["heart", "one"]))
        let frames = Dictionary(uniqueKeysWithValues: (pairs.joined() + [one, heart]).map { ($0.id, $0) })
        #expect(feed([], under: first.map { $0.compactMap { frames[$0] } }, leaving: [], loose: 1) == first)
    }

    /// Two pictures alike and minutes apart are not one shot taken twice. With a heart the
    /// second stands beside the first. Without room there it is no post of its own.
    @Test func whatIsOnlyAlikeStandsBesideIt() {
        let one = Frame(id: "one", day: 100, axis: 56, worth: 0.8, faces: 2)
        func heart(at minute: Double) -> Frame {
            Frame(id: "heart", day: 100, minute: minute, axis: 56, turned: off(0.65), faces: 2, favourite: true)
        }
        #expect(feed(pairs + [[one]], leaving: [heart(at: 6)]).contains(["one", "heart"]))
        let full = [one] + (0..<9).map { Frame(id: "f\($0)", day: 100, minute: 10, axis: 20 + 2 * $0) }
        #expect(feed(pairs + [full], leaving: [heart(at: 6)]) == feed(pairs + [full], leaving: []))
    }

    /// Nobody knows when what friends sent was taken, and one table with friends looks like
    /// another. Sent months later and with a heart it is a picture of its own.
    @Test func whatWasSentMonthsLaterIsNoSecondLook() {
        func sent(_ id: String, day: Int, turned: Double, heart: Bool) -> Frame {
            Frame(
                id: id, day: day, axis: 56, turned: turned, worth: 0.8, faces: 3, header: false,
                place: false, size: (1280, 960), favourite: heart
            )
        }
        let shown = sent("shown", day: 100, turned: 0, heart: false)
        func areTwo(day: Int) -> Bool {
            let all = feed(
                pairs + [[shown]], leaving: [sent("heart", day: day, turned: off(0.6), heart: true)],
                arrived: ["shown", "heart"]
            )
            return all.contains(["shown"]) && all.contains(["heart"])
        }
        #expect(areTwo(day: 250))
        #expect(!areTwo(day: 100))
    }

    /// A clip with a heart stands in the post of its photograph, which opens on a photograph
    /// all the same while it has one.
    @Test func aClipWithAHeartOpensNoPostOfPhotographs() {
        let shown = Frame(id: "shown", day: 100, axis: 56, worth: 0.8, faces: 2)
        let more = Frame(id: "more", day: 100, minute: 20, axis: 58, worth: 0.7)
        let clip = Frame(
            id: "clip", day: 100, minute: 0.05, axis: 56, turned: off(0.2), faces: 2,
            clip: true, seen: 4, favourite: true, refused: true
        )
        #expect(feed(pairs, under: [[shown, more]], leaving: [clip])[0] == ["more", "clip"])
        #expect(feed(pairs, leaving: [shown, clip]).contains(["clip"]))
    }

    /// A file saved again two years later is the same picture and no take of it. With it the
    /// post would say another day.
    @Test func aCopyOfAnotherYearTakesNoPlace() {
        let shown = Frame(id: "shown", day: 100, axis: 56, worth: 0.8, faces: 2, header: false)
        let copy = Frame(
            id: "copy", day: 300, axis: 56, turned: off(0.1), faces: 2, header: false,
            favourite: true, refused: true
        )
        let before = feed(pairs, leaving: [shown])
        #expect(before.contains(["shown"]))
        #expect(feed(pairs, leaving: [shown, copy]) == before)
    }

    /// The same dog on another day is another moment to whoever gave it a heart.
    @Test func aHeartIsKnownByItsOwnMoment() {
        let lane = Frame(id: "lane", day: 100, axis: 56, faces: 0)
        var hill = Frame(id: "hill", day: 200, axis: 56, turned: off(0.5), worth: 0.8, faces: 0,
                         labels: [SceneLabel("outdoor", confidence: 0.9)])
        func isTold(_ hill: Frame) -> Bool {
            feed(pairs + [[lane]], leaving: [hill]).contains(["hill"])
        }
        #expect(!isTold(hill))
        hill.favourite = true
        #expect(isTold(hill))
        // Twenty minutes later it is that moment still.
        (hill.day, hill.minute) = (100, 20)
        #expect(!isTold(hill))
    }

    /// A picture of friends in a shape no phone makes, and nothing of a camera with it. The
    /// heart says that somebody wants to see it, whether it shows friends or a thing.
    @Test func aHeartOnFriendsNeedsNoCamera() {
        func isTold(_ change: (inout Frame) -> Void) -> Bool {
            var sent = Frame(
                id: "sent", day: 200, axis: 56, worth: 0.8, faces: 2, header: false, place: false,
                size: (1500, 1500), favourite: true
            )
            change(&sent)
            return feed(pairs, leaving: [sent], arrived: ["sent"]).contains(["sent"])
        }
        #expect(isTold { _ in })
        #expect(!isTold { $0.favourite = false })
        #expect(isTold { $0.faces = 0 })
        #expect(!isTold { ($0.faces, $0.favourite) = (0, false) })
    }

    /// The beach of a travel page, saved during the birthday, is no picture of the birthday.
    /// Among others that were saved it may stand. Alone it is a post of its own, whoever is
    /// in it.
    @Test func whatIsOffAPageJoinsNoDayOfTheirOwn() {
        func home(faces: Int = 0, saved: Bool = false) -> [String]? {
            let day = (0..<2).map {
                Frame(
                    id: "d\($0)", day: 100, minute: 6 * Double($0), axis: 40 + 2 * $0,
                    header: saved ? false : true, place: !saved, size: saved ? (1500, 1500) : (3024, 4032)
                )
            }
            let beach = Frame(
                id: "beach", day: 100, minute: 11, axis: 56, worth: 0.3, junk: 0.3, faces: faces,
                header: false, place: false, size: (1280, 960), favourite: true
            )
            return feed(pairs + [day], leaving: [beach], arrived: ["beach"])
                .first { $0.contains("beach") }
        }
        #expect(home() == ["beach"])
        #expect(home(faces: 2) == ["beach"])
        #expect(home(saved: true)?.contains("d0") == true)
    }

    /// What the feed shows stays where it is, also what somebody sent. Its heart changes
    /// nothing about a day, nor about a season.
    @Test func aHeartOnWhatIsShownChangesNothing() {
        func told(_ heart: Bool) -> [[String]] {
            let day = [
                Frame(
                    id: "sent", day: 100, axis: 48, faces: 2, header: false, place: false,
                    size: (1600, 1200), favourite: heart
                ),
                Frame(id: "d0", day: 100, minute: 10, axis: 40),
                Frame(id: "d1", day: 100, minute: 40, axis: 44),
            ]
            let dog = (0..<5).map {
                Frame(
                    id: "g\($0)", day: 200 + $0, axis: 40 + 2 * $0, faces: 0, header: $0 < 4,
                    place: $0 < 4, size: $0 < 4 ? (3024, 4032) : (1600, 1200),
                    favourite: heart && $0 == 4
                )
            }
            return feed(pairs + [day, dog], leaving: [], names: [pairs.count + 1: "subject:dog"])
        }
        #expect(told(true) == told(false))
        #expect(told(true).contains(["sent", "d0", "d1"]))
        #expect(told(true).contains(["g0", "g1", "g2", "g3", "g4"]))
    }

    /// Where hardly any picture names its camera a missing name says nothing. A shape that
    /// none of their pictures has still does.
    @Test func whereNoPictureNamesItsCameraTheShapeSaysIt() {
        func home(_ size: (Int, Int)) -> [String]? {
            let library = (0..<240).map {
                Frame(
                    id: "l\($0)", day: 200 + $0, axis: 2 * ($0 % 20), worth: 0, header: $0 < 70,
                    place: $0 < 70
                )
            }
            let day = (0..<2).map {
                Frame(id: "d\($0)", day: 100, minute: 6 * Double($0), axis: 40 + 2 * $0, header: false, place: false)
            }
            let heart = Frame(
                id: "heart", day: 100, minute: 11, axis: 56, worth: 0.3, junk: 0.1, faces: 0,
                header: false, place: false, size: size, favourite: true
            )
            return feed(pairs + [day], leaving: library + [heart], arrived: ["heart"])
                .first { $0.contains("heart") }
        }
        #expect(home((3024, 4032))?.contains("d0") == true)
        #expect(home((1500, 1000)) == ["heart"])
    }

    /// Eight pictures, saved from a chat in one minute and each with a heart. The clock says
    /// when they were saved, and they are not eight takes of one minute.
    @Test func heartsOnWhatWasSavedTogetherAllCount() {
        func shown(header: Bool) -> Int {
            let saved = (0..<8).map {
                Frame(
                    id: "s\($0)", day: 100, minute: Double($0) / 12, axis: 40 + 2 * $0, worth: 0.6,
                    faces: 2, header: header, place: false, size: (1600, 1200), favourite: true
                )
            }
            return feed(pairs, leaving: saved, arrived: header ? [] : Set(saved.map(\.id)))
                .joined().count { $0.hasPrefix("s") }
        }
        #expect(shown(header: true) == 3)
        #expect(shown(header: false) == 8)
    }

    /// Eight pictures of two tables, saved in one minute. Those of one table are as alike as
    /// pictures of one evening are, and no two of them are one picture.
    @Test func heartsOnOneEveningSavedTogetherAllCount() {
        let saved = (0..<8).map { number in
            Frame(
                id: "s\(number)", day: 100, minute: Double(number) / 12,
                axis: number / 4 * 10 + 40 + number % 2,
                turned: (number % 2 == 0 ? .pi / 2 : 0) + (number % 4 < 2 ? 0.45 : -0.45),
                faces: 2, header: false, place: false, size: (1600, 1200), favourite: true
            )
        }
        #expect(Set(feed(pairs, leaving: saved, arrived: Set(saved.map(\.id))).joined())
            .isSuperset(of: saved.map(\.id)))
    }

    /// The finished feed tells the day three times. What is marked since joins the nearest of
    /// its posts that has room and that nobody has been to. Else it is one more.
    @Test func aHeartOnADayTheFinishedFeedHasToldCounts() {
        func post(_ name: String, _ count: Int, from minute: Double) -> [Frame] {
            (0..<count).map {
                Frame(id: "\(name)\($0)", day: 100, minute: minute + Double($0), axis: 20 + 2 * $0)
            }
        }
        let heart = Frame(
            id: "heart", day: 100, minute: 290, axis: 56, worth: 0.3, faces: 0, favourite: true
        )
        func told(_ last: Int, _ hearts: [Frame], read: Bool = false) -> [[String]] {
            // The one they may have been to is the nearest.
            feed(
                pairs, under: [post("z", 2, from: 280), post("x", 10, from: 0), post("y", last, from: 120)],
                leaving: hearts, read: read, finished: true
            )
        }
        let there = told(2, [])
        #expect(there[0] == ["z0", "z1"] && there[2] == ["y0", "y1"])
        let joined = told(2, [heart])
        #expect(joined[0] == ["z0", "z1", "heart"])
        #expect(Array(joined[1...]) == Array(there[1...]))
        let read = told(2, [heart], read: true)
        #expect(read[0] == there[0] && read[1] == there[1])
        #expect(Set(read[2]) == ["y0", "y1", "heart"])
        // No room anywhere, and two hearts are one post.
        var other = heart
        (other.id, other.minute, other.axis) = ("other", 295, 60)
        let full = told(10, [heart, other], read: true)
        #expect(Array(full.prefix(3)) == Array(told(10, [], read: true).prefix(3)))
        #expect(full.contains { Set($0) == ["heart", "other"] })
        // With thirty hearts on a wedding it is still one wedding, however often it is opened.
        let many = (0..<30).map { (n: Int) -> Frame in
            var one = heart
            (one.id, one.minute, one.axis) = ("h\(n)", 300 + 10 * Double(n), 41 + n % 20)
            return one
        }
        let wedding = told(10, many, read: true)
        #expect(wedding.count == there.count + 1)
        #expect(wedding.joined().count { $0.hasPrefix("h") } == 8)
    }

    /// A heart on a post that was gathered holds on to each of its pictures, also to one that
    /// would make no post of its own any more. They are gathered again after this.
    @Test func eachPictureOfALovedGatheredPostHasASeat() {
        let three = (0..<3).map {
            Frame(id: "g\($0)", day: 100 + 30 * $0, axis: 50 + 2 * $0, worth: 0.3, near: false)
        }
        #expect(!feed(pairs, leaving: three).joined().contains { $0.hasPrefix("g") })
        var post = Self.post("gathered:g0", three.map(\.id), at: start).spec
        var choices = ReaderChoices()
        choices.love(post, at: start)
        let told = feed(pairs, leaving: three, choices: choices)
        #expect(three.allSatisfy { told.contains([$0.id]) })
        // A collection somebody loved that was never told here is none of this pass's business.
        post.provenance.clusterID = "subject:dog"
        choices = ReaderChoices()
        choices.love(post, at: start)
        #expect(!feed(pairs, leaving: three, choices: choices).joined().contains { $0.hasPrefix("g") })
    }

    /// Two pictures and one with a heart are three. Whoever deletes that one has the two again.
    @Test func aPostIsAgainWhatItWasBeforeTheHeart() throws {
        let post = Self.post("two", ["a", "b"], at: start).spec
        var three = post
        three.orderedAssetIDs = ["a", "heart", "b"]
        let assets = Dictionary(uniqueKeysWithValues: ["a", "heart", "b"].map {
            ($0, AssetRecord(stableID: $0, creationDate: start))
        })
        func left(_ post: PostSpec) -> [String]? {
            post.removing(["heart"], assets: assets, deviceTimeZone: .gmt, configuration: .default)?
                .orderedAssetIDs
        }
        #expect(left(three) == nil)
        three.madeOf = [post]
        #expect(left(three) == ["a", "b"])
    }

    /// Whoever tidies up in Photos and keeps the best take still finds it in the feed. Of a
    /// whole afternoon one picture is not the post it was.
    @Test(arguments: [40.0, 9_000.0])
    func theTakeThatWasKeptStillTellsItsMoment(seconds: Double) {
        let assets = Dictionary(uniqueKeysWithValues: ["kept", "also"].enumerated().map {
            ($1, AssetRecord(stableID: $1, creationDate: start.addingTimeInterval(Double($0) * seconds)))
        })
        for gone in ["kept", "also"] {
            var post = Self.post("two", ["kept", "also"], at: start).spec
            post.captionInputs = CaptionInputs(
                startDate: start, endDate: start.addingTimeInterval(seconds), season: .summer,
                assetCount: 2
            )
            func left(wereDeleted: Bool) -> PostSpec? {
                post.removing(
                    [gone], assets: assets, deviceTimeZone: .gmt, configuration: .default,
                    wereDeleted: wereDeleted
                )
            }
            #expect(left(wereDeleted: true)?.orderedAssetIDs
                == (seconds < 60 ? ["kept", "also"].filter { $0 != gone } : nil))
            #expect(left(wereDeleted: true)?.archetype == (seconds < 60 ? .heroShot : nil))
            // What the app takes out itself says nothing about the one that stays.
            #expect(left(wereDeleted: false) == nil)
        }
    }

    /// Two pictures a day are no bag, and neither was shown. And many hearts of one hour
    /// share a post as long as its pages have room.
    @Test func aDayWithHeartsIsNoFloodOfPosts() {
        let loose = [
            Frame(id: "hill", day: 100, axis: 56, worth: 0.3, faces: 0, favourite: true),
            Frame(id: "bearing", day: 100, minute: 200, axis: 58, worth: 0.1, faces: 0),
        ]
        #expect(feed(pairs, leaving: loose).filter { !Set($0).isDisjoint(with: ["hill", "bearing"]) }
            == [["hill"]])
        let many = (0..<6).map { Frame(
            id: "m\($0)", day: 100, minute: 6 * Double($0), axis: 56 + $0, worth: 0.3, faces: 0,
            favourite: true, refused: true
        ) }
        let told = feed(pairs, leaving: many)
        #expect(told.count <= pairs.count + 2)
        #expect(Set(told.joined()).isSuperset(of: many.map(\.id)))
    }

    /// Twenty hearts on a wedding are not twenty posts. What its posts have no room for makes
    /// one more, and none when it was told three times already.
    @Test func manyHeartsOnOneDayStayOneDay() {
        func wedding(told: Int) -> (posts: Int, hearts: Int) {
            let posts = (0..<told).map { n in
                (0..<10).map {
                    Frame(id: "w\(n)-\($0)", day: 100, minute: Double(n * 20 + $0), axis: 20 + (n * 10 + $0) % 30)
                }
            }
            let hearts = (0..<6).map {
                Frame(
                    id: "h\($0)", day: 100, minute: 150 + 80 * Double($0), axis: 52 + $0, worth: 0.3,
                    faces: 0, favourite: true
                )
            }
            let feed = feed(pairs + posts, leaving: hearts)
            return (feed.count - pairs.count - told, feed.joined().count { $0.hasPrefix("h") })
        }
        #expect(wedding(told: 2) == (1, 6))
        #expect(wedding(told: 3) == (0, 0))
    }

    /// By its print the series is like a picture the feed shows, and it was pressed for far
    /// more often than anything told of that day. So it is something else, and one picture of
    /// it joins.
    @Test func whatADayWasPhotographedForIsInItsPost() {
        func after(
            _ presses: Int, for shown: Int = 1, arrived: Bool = false, worth: Double = 0.7
        ) -> [String] {
            // Half as far from the picture of ten minutes ago as anything new has to be.
            let series = (0..<presses).map {
                Frame(
                    id: "s\($0)", day: 0, minute: 70 + 0.1 * Double($0), axis: 4,
                    turned: off(0.5), worth: worth - 0.01 * Double($0), faces: 2
                )
            }
            let others = (1..<shown).map {
                Frame(id: "c\($0)", day: 0, minute: 60 + 0.1 * Double($0), axis: 4, worth: 0.4)
            }
            return feed(
                pairs, leaving: series + others, arrived: arrived ? Set(series.map(\.id)) : []
            )[0]
        }
        #expect(after(8) == ["a", "c", "s0"])
        // Three presses are habit, and what was pressed for as often is told already.
        #expect(after(3) == ["a", "c"])
        #expect(after(8, for: 5) == ["a", "c"])
        #expect(after(8, for: 4) == ["a", "c", "s0"])
        // Eight pictures a friend sent were saved with one press.
        #expect(after(8, arrived: true) == ["a", "c"])
        #expect(after(8, worth: 0.1) == ["a", "c"])
    }

    /// The best picture of a day is too small for a page. The next best is not.
    @Test func theNextBestTellsADayWhoseBestCannot() {
        let day = [
            Frame(id: "tiny", day: 100, axis: 56, worth: 0.8, faces: 2),
            Frame(id: "large", day: 100, minute: 1, axis: 56, turned: 0.3, worth: 0.6, faces: 2),
        ]
        #expect(feed(pairs, leaving: day).contains(["tiny"]))
        #expect(feed(pairs, leaving: day, pageless: ["tiny"]).contains(["large"]))
    }

    /// Two pictures minutes apart are no less of a story when one of them could stand alone.
    @Test func aGoodPairIsToldLikeAFairOne() {
        for worth in [0.5, 0.9] {
            let pair = [
                Frame(id: "one", day: 100, axis: 56, worth: worth, faces: 2),
                Frame(id: "two", day: 100, minute: 2, axis: 58, worth: worth, faces: 3),
            ]
            #expect(feed(pairs, leaving: pair).contains { Set($0) == ["one", "two"] })
        }
    }

    /// What was saved in one go joins a post, and two of it are still nobody's day. Nor are
    /// they when the final judge takes away what was the owner's own.
    @Test func savedPicturesAreNoPostAmongThemselves() {
        let saved = [
            Frame(id: "s1", day: 100, axis: 56, worth: 0.7, junk: -0.2, faces: 3, header: nil, size: (1080, 1350)),
            Frame(id: "s2", day: 100, minute: 20, axis: 60, worth: 0.7, junk: -0.2, faces: 3, header: nil, size: (1080, 1350)),
        ]
        let blurred = Frame(id: "clip", day: 100, minute: 40, axis: 58, score: 0.02, faces: 0, clip: true)
        #expect(feed(pairs, leaving: saved).count == 22)
        #expect(feed(pairs, leaving: saved, arrived: ["s1", "s2"]).count == 21)
        #expect(feed(pairs, leaving: saved + [blurred], arrived: ["s1", "s2"]).count == 21)
    }

    /// Friends photograph a day too. What they send has the shape of a phone's
    /// photograph, shows somebody, and has nothing of a saved picture.
    @Test func whatFriendsSentIsADayTheyHad() {
        let camera = (0..<100).map {
            Frame(id: "r\($0)", day: 200 + $0, axis: 2 * ($0 % 28), worth: 0.1)
        }
        func sent(
            _ id: String = "sent", minute: Double = 0, axis: Int = 56, turned: Double = 0,
            junk: Double = -0.2, faces: Int = 2, near: Bool = true,
            size: (Int, Int) = (1200, 1600)
        ) -> Frame {
            Frame(
                id: id, day: 100, minute: minute, axis: axis, turned: turned, worth: 0.7,
                junk: junk, faces: faces, header: false, place: false, size: size, near: near
            )
        }
        func isTold(_ frames: Frame...) -> Bool {
            let ids = Set(frames.map(\.id))
            return feed(pairs, leaving: camera + frames, arrived: ids).contains { Set($0) == ids }
        }
        #expect(isTold(sent()))
        #expect(isTold(sent("one"), sent("two", minute: 20, axis: 60)))
        #expect(isTold(sent(near: false, size: (1152, 2048))), "from head to foot")
        #expect(!isTold(sent(faces: 0)))
        #expect(!isTold(sent(junk: 0.1)))
        #expect(!isTold(sent(size: (1080, 1350))), "off a page")
        #expect(!isTold(sent(size: (2048, 1152))), "out of a newspaper")
        #expect(!isTold(sent(axis: 0, turned: 0.3)), "a scene the feed has")
    }

    /// The view from the same window a month later.
    @Test func aSceneTheFeedHasIsNoPostByItself() {
        let before = Frame(id: "before", day: 100, axis: 56, worth: 0.5, faces: 2)
        let again = Frame(id: "again", day: 130, axis: 56, turned: 0.5, worth: 0.5, faces: 2)
        #expect(feed(pairs, leaving: [again]).contains(["again"]))
        #expect(!feed(pairs + [[before]], leaving: [again]).joined().contains("again"))
        // Told a moment ago counts as well.
        #expect(feed(pairs, leaving: [before, again]).count == 22)
    }

    /// A press photograph is always good to look at, so how good it is says nothing.
    @Test func aSavedPictureIsNoPostByItself() {
        let camera = (0..<100).map {
            Frame(id: "r\($0)", day: 200 + $0, axis: 2 * ($0 % 28), worth: 0.1)
        }
        func saved(_ faces: Int) -> Frame {
            Frame(id: "saved", day: 100, axis: 56, worth: 0.9, junk: -0.3, faces: faces, header: false, place: false, size: (1000, 2400))
        }
        #expect(!feed(pairs, leaving: camera + [saved(1)]).joined().contains("saved"))
        #expect(feed(pairs, leaving: camera + [saved(3)]).contains(["saved"]))
    }

    /// The editor lowers its bars for a short feed, so that it keeps what it has. What
    /// is added to one has to be as good as in a long one.
    @Test func aShortFeedIsNotFilledUp() {
        #expect(feed([told], leaving: [
            Frame(id: "x", day: 100, axis: 40, worth: 0.36, junk: -0.3),
            Frame(id: "y", day: 100, minute: 30, axis: 44, worth: 0.36, junk: -0.3),
        ]).count == 1)
    }

    @Test func aShortFeedKeepsItsLastWord() {
        let after = feed([told] + others.prefix(3), leaving: untold)
        #expect(after.count == 5)
        #expect(after.first == ["a", "c"])
        #expect(after.last == ["o3"])
    }

    /// The feed has a length, and the best of what nobody told comes first.
    @Test func aFullFeedTakesInTheBestAndNoMore() {
        let better = [
            Frame(id: "z", day: 103, axis: 48, worth: 0.8),
            Frame(id: "w", day: 103, minute: 30, axis: 52, worth: 0.8),
        ]
        let before = [told] + others
        #expect(feed(before, leaving: untold + better, limit: 21).count == 21)
        let after = feed(before, leaving: untold + better, limit: 22)
        #expect(after.count == 22)
        #expect(after.contains { Set($0) == ["z", "w"] })
        #expect(feed(before, leaving: untold + better, limit: 40).count == 23)
    }

    /// What somebody loved is asked last. A feed that is nearly full keeps its place.
    @Test func aFullFeedKeepsAPlaceForAHeart() {
        var plain = Frame(id: "h", day: 140, axis: 62, worth: 0.2)
        let before = [told] + others
        #expect(feed(before, leaving: untold + [plain], limit: 40).count == 22)
        plain.favourite = true
        let one = feed(before, leaving: untold + [plain], limit: 22)
        #expect(one.count == 22 && one.contains(["h"]))
        let two = feed(before, leaving: untold + [plain], limit: 23)
        #expect(two.count == 23 && two.contains(["h"]) && two.contains { Set($0) == ["x", "y"] })
    }

    /// A heart on a clip of half a second makes no post. The place kept for it goes to
    /// somebody else, and a heart that can be told still has its own.
    @Test func aPlaceKeptForAHeartInVainIsGivenBack() {
        func slip(_ number: Int) -> Frame {
            Frame(id: "s\(number)", day: 150 + number, axis: 60, clip: true, seconds: 0.5, favourite: true)
        }
        let before = [told] + others, slips = (0..<4).map(slip)
        let one = feed(before, leaving: untold + [slip(0)], limit: 22)
        #expect(one.count == 22 && one.contains { Set($0) == ["x", "y"] })
        let many = feed(before, leaving: untold + slips, limit: 23)
        #expect(many == feed(before, leaving: untold, limit: 23))
        #expect(many.count == 22)
        let plain = Frame(id: "h", day: 140, axis: 62, worth: 0.2, favourite: true)
        let full = feed(before, leaving: untold + slips + [plain], limit: 22)
        #expect(full.count == 22 && full.contains(["h"]))
        let both = feed(before, leaving: untold + slips + [plain], limit: 23)
        #expect(both.count == 23 && both.contains(["h"]) && both.contains { Set($0) == ["x", "y"] })
    }

    /// A heart that nobody has looked at yet, because its original lies in iCloud, may still
    /// be told. Its place waits for it, also when others are given back.
    @Test func aHeartThatIsStillAwayKeepsItsPlace() {
        let slip = Frame(id: "s", day: 150, axis: 60, clip: true, seconds: 0.5, favourite: true)
        var heart = Frame(id: "h", day: 140, axis: 62, worth: 0.2, favourite: true)
        heart.away = true
        let before = [told] + others
        let waiting = feed(before, leaving: untold + [heart], limit: 22)
        #expect(waiting == before.map { $0.map(\.id) })
        // One place is given back and one is not.
        let one = feed(before, leaving: untold + [heart, slip], limit: 23)
        #expect(one.count == 22 && one.contains { Set($0) == ["x", "y"] })
        #expect(feed(before, leaving: untold + [heart, slip], limit: 22).count == 21)
        // The other heart of that day was looked at and makes no post.
        var beside = slip
        beside.day = 140
        #expect(feed(before, leaving: untold + [heart, beside], limit: 22).count == 21)
        heart.away = false
        let there = feed(before, leaving: untold + [heart, slip], limit: 23)
        #expect(there.count == 23 && there.contains(["h"]))
    }

    /// Where no post was made of anything, what is there says itself what is good enough,
    /// once all of it was looked at. No page and no paper is ever that.
    @Test func whereNothingWasToldTheBestIsTheFeed() {
        #expect(feed([], leaving: untold) == [["x", "y"]])
        #expect(feed([], leaving: untold, looked: 0.5).isEmpty)
        #expect(feed([], leaving: untold, first: true).isEmpty)
        #expect(feed([], leaving: untold.map {
            var paper = $0
            paper.junk = 1
            return paper
        }).isEmpty)
    }

    // MARK: - A dozen photographs

    /// Somebody has hardly any, or gave the app a handful. The robin that would be too plain for
    /// a post of its own beside others is all they see, and a door latch is not even that.
    @Test func whereNothingElseIsToldTheBestThereIsIs() {
        let robin = Frame(id: "robin", day: 100, axis: 12, worth: 0.42, junk: 0.1, faces: 0)
        #expect(feed([], leaving: [robin]) == [["robin"]])
        #expect(feed([told], leaving: [robin]) == [["a", "c"]])
        #expect(feed([], leaving: [robin], looked: 0.5).isEmpty)
        var latch = robin
        latch.junk = 0.3
        #expect(feed([], leaving: [latch]).isEmpty)
        // One of each day, and of a day the best.
        var plainer = robin, later = robin
        (plainer.id, plainer.minute, plainer.worth) = ("plainer", 0.2, 0.41)
        (later.id, later.day, later.axis) = ("later", 103, 20)
        #expect(Set(feed([], leaving: [robin, plainer, later])) == [["robin"], ["later"]])
    }

    /// Twelve pictures do not say whether this phone signs what it takes, so the junk probe
    /// speaks for one without a camera's name. It has to be surer, and the shape has to fit.
    @Test func anUnsignedPictureIsTheBestThereIsWhenTheProbeIsRatherSure() {
        func alone(junk: Double, size: (Int, Int) = (3024, 4032)) -> Bool {
            !feed([], leaving: [Frame(
                id: "x", day: 100, axis: 12, worth: 0.6, junk: junk, header: false, place: false,
                size: size
            )]).isEmpty
        }
        #expect(alone(junk: 0.1))
        #expect(!alone(junk: 0.25))
        #expect(!alone(junk: 0.1, size: (1500, 1000)))
    }

    /// They looked at each of these and gave it to the app. How good it is and who took it was
    /// answered with that, and every day has something, however much one is like another. A
    /// second take is still a repeat.
    @Test func whatWasPickedByHandIsTold() {
        let presents = Frame(
            id: "presents", day: 100, axis: 12, worth: 0.2, score: 0.2, junk: 0.3, faces: 0,
            header: false, place: false, size: (1200, 900)
        )
        var again = presents, later = presents
        (again.id, again.minute, again.turned) = ("again", 0.05, 0.1)
        (later.id, later.day, later.turned) = ("later", 130, 0.6)
        let film = Frame(id: "film", day: 160, axis: 20, worth: 0.1, junk: 0.2, faces: 0, clip: true)
        let left = [presents, again, later, film]
        #expect(feed([told], leaving: left) == [["a", "c"]])
        let after = feed([told], leaving: left, picked: true)
        #expect(after[0] == ["a", "c"])
        #expect(after.count == 4 && Set(after.joined()).isSuperset(of: ["later", "film"]))
        #expect(after.joined().count { ["presents", "again"].contains($0) } == 1)
    }

    /// A quarter of two photographs is the better one, and nothing would do beside it. Where a
    /// feed shows a hundred, they say themselves how good one has to be.
    @Test func aFewPhotographsSayLittleAboutHowGoodOneHasToBe() {
        let fireworks = Frame(id: "x", day: 200, axis: 56, worth: 0.7, faces: 2)
        func shown(beside days: Int) -> Bool {
            let up = (0..<days).map { day in
                [Frame(id: "o\(day)", day: day, axis: 2 * (day % 28), worth: 0.9),
                 Frame(id: "q\(day)", day: day, minute: 40, axis: 2 * ((day + 9) % 28), worth: 0.9)]
            }
            return feed(up, leaving: [fireworks]).contains(["x"])
        }
        #expect(shown(beside: 1))
        #expect(shown(beside: 10))
        #expect(!shown(beside: 60))
    }

    @Test func aTinyPictureHasRoomBesideOthersAndNoPageToItself() {
        func asset(_ id: String, _ long: Int) -> AssetRecord {
            AssetRecord(
                stableID: id, creationDate: start, coordinate: nil, mediaType: .photo,
                duration: 0, pixelWidth: long * 3 / 4, pixelHeight: long
            )
        }
        let assets = (0..<30).map { asset("big\($0)", 4032) } + [asset("tiny", 640)]
        let context = PostGenerationContext(
            assets: assets,
            signals: Dictionary(uniqueKeysWithValues: assets.map {
                ($0.stableID, VisionSignals(assetID: $0.stableID, aestheticScore: 0.6))
            }),
            configuration: .default
        )
        let event = CaptureEvent(
            id: "day", assetIDs: assets.map(\.stableID), startDate: start, endDate: start,
            localDayKey: "2023-11-14"
        )
        func told(_ ids: [String]) -> Bool {
            PostCandidateGenerator.telling(of: event, with: ids, context: context) != nil
        }
        #expect(told(["big0"]))
        #expect(!told(["tiny"]))
        #expect(told(["big0", "tiny"]))
    }

    /// The feed is one of stories. Where half of it is single pictures already, none is
    /// added, unless the whole feed is a short one.
    @Test func singlePicturesDoNotTakeOver() {
        let more = (0..<9).map {
            Frame(id: "two\($0)", day: 200 + $0, axis: 42 + 2 * $0, worth: 0.5, faces: 2)
        }
        let long = [told] + others + others.enumerated().map { number, post in
            post.map {
                var again = $0
                again.id += "'"
                again.day += 100
                again.turned = 0.2 + 0.01 * Double(number)
                return again
            }
        }
        #expect(feed(long, leaving: more).count == long.count)
        #expect(feed([told] + others, leaving: more).count == 21 + more.count)
    }

    /// An evening of songs: the post that has room takes them, and what it has no room
    /// for is a post of its own.
    @Test func theClipsOfAShowAreAPostOfTheirOwn() {
        let crowd = [SceneLabel("concert", confidence: 0.8)]
        let full = (0..<10).map {
            Frame(id: "f\($0)", day: 0, minute: 12 * Double($0), axis: 2 * $0, labels: crowd)
        }
        let songs = (0..<12).map {
            Frame(
                id: "s\($0)", day: 0, minute: 12 * Double($0) + 4, axis: 30 + 2 * $0,
                worth: $0 == 5 ? 0.3 : 0.2, labels: crowd, clip: true
            )
        }
        let after = feed([full] + others, leaving: songs)
        let film = after.filter { $0.contains { $0.hasPrefix("s") } }
        #expect(film.count == 1)
        #expect(film.first?.count == 8)
        #expect(after.first == full.map(\.id))
    }

    /// Three songs are a film. A fourth that looks like the first is not lost for it: the
    /// other telling of the show has photographs between its clips.
    @Test func whatAFilmLeavesOverGoesToTheOtherTellingOfTheShow() {
        let crowd = [SceneLabel("concert", confidence: 0.8)]
        let gate = [
            Frame(id: "gate", day: 100, axis: 44, worth: 0.7, labels: crowd),
            Frame(id: "row", day: 100, minute: 8, axis: 48, worth: 0.7, labels: crowd),
        ]
        let songs = (0..<4).map {
            Frame(
                id: "s\($0)", day: 100, minute: 500 + 10 * Double($0), axis: 30 + 4 * ($0 % 3),
                turned: $0 == 3 ? 2 * asin(alike * 0.65 / 2) : 0,
                worth: $0 == 1 ? 0.3 : 0.2, labels: crowd, clip: true
            )
        }
        let after = feed([told] + others + [gate], leaving: songs).map(Set.init)
        #expect(after.contains(["s0", "s1", "s2"]))
        #expect(after.contains(["gate", "row", "s3"]))
    }

    /// A library of the same screen over and over calls nothing alike. Two takes of one
    /// moment are two takes there as well.
    @Test func twoTakesAreTwoTakesInEveryLibrary() {
        let again = Frame(
            id: "again", day: 0, minute: 0.4, axis: 0, turned: 2 * asin(0.65 / 2), worth: 0.9
        )
        let other = Frame(id: "other", day: 0, minute: 20, axis: 40, worth: 0.9)
        let after = feed([told] + others, leaving: [again, other], loose: 0.2).flatMap { $0 }
        #expect(after.contains("other"))
        #expect(!after.contains("again"))
    }

    /// Four clips from one seat are one clip, and one clip is no post.
    @Test func clipsThatLookAlikeAreNoFilm() {
        let crowd = [SceneLabel("concert", confidence: 0.8)]
        let songs = (0..<4).map {
            Frame(
                id: "s\($0)", day: 100, minute: 5 * Double($0), axis: 30,
                turned: Double($0) * 2 * asin(alike * 0.8 / 2) / 3,
                worth: 0.2, labels: crowd, clip: true
            )
        }
        #expect(feed([told] + others, leaving: songs).count == 21)
    }

    /// What has not been looked at yet may be the picture that tells it.
    @Test func nobodyIsToldBeforeEverythingWasLookedAt() {
        #expect(feed([told] + others, leaving: untold, looked: 0.6).count == 21)
    }

    @Test func aTableAndAWallAreNotAnOuting() {
        let things = (0..<4).map {
            Frame(id: "t\($0)", day: 100, minute: 20 * Double($0), axis: 40 + 2 * $0, worth: 0.6, faces: 0)
        }
        #expect(feed([told] + others, leaving: things).count == 21)
    }

    /// Several plain pictures of a day say little alone. Together they are the day, and no
    /// other post moves for it. Nobody vouches for the same pictures without a place and
    /// without a camera.
    @Test func aDayOfTheirOwnPlainPicturesIsToldAtTheEnd() {
        func walk(place: Bool, header: Bool?) -> [Frame] {
            [Frame(id: "lunch", day: 100, axis: 44, worth: 0.6, header: header, place: place)]
                + (1...3).map {
                    Frame(
                        id: "street\($0)", day: 100, minute: 40 * Double($0), axis: 44 + 4 * $0,
                        worth: 0.40, faces: 0,
                        labels: [SceneLabel("outdoor", confidence: 0.9), SceneLabel("tree", confidence: 0.8)],
                        header: header, place: place
                    )
                }
        }
        // Something the feed shows already is worse than those streets.
        let before = [told + [Frame(id: "d", day: 0, minute: 120, axis: 60, worth: 0.3)]] + others
        for (place, header) in [(true, Bool?.none), (false, true)] {
            var after = feed(before, leaving: walk(place: place, header: header))
            let day = after.firstIndex { $0.contains("lunch") }
            #expect(day.map { after[$0] } == ["lunch", "street1", "street2", "street3"])
            if let day { after.remove(at: day) }
            #expect(after == before.map { $0.map(\.id) })
        }
        let long = before + hundred + (1...5).map {
            [Frame(id: "w\($0)", day: 300 + $0, axis: 60, worth: 0.3)]
        }
        #expect(feed(long, leaving: walk(place: true, header: nil)).count == long.count + 1)
        #expect(feed(long, leaving: walk(place: false, header: nil)).count == long.count)
        #expect(feed(before, leaving: walk(place: true, header: true), looked: 0.6).count == 21)
    }

    /// What is worth seeing there is far away, and the junk probe takes it for something off a
    /// television. That they were there is known, and it is the reason. The day is told behind
    /// everything else, and nothing moves for it.
    @Test func aDayAtAGroundIsToldWhateverItsPicturesShow() {
        let ground = GazetteerFixture.venue("Harbour Park", .zoo, 10.5, 10.5)
        func outing(
            _ name: String = "meadow", day: Int = 100, count: Int = 4, axis: Int = 40,
            header: Bool? = nil, place: Bool = true
        ) -> [Frame] {
            (0..<count).map {
                Frame(
                    id: "\(name)\($0)", day: day, minute: 40 * Double($0), axis: axis + 4 * $0,
                    worth: 0.4, junk: 0.35, faces: 0, header: header, place: place,
                    spot: Coordinate(latitude: 10.5 + 0.00001 * Double(day + $0), longitude: 10.5)
                )
            }
        }
        let before = [told] + others
        for header in [Bool?.none, true] {
            var after = feed(before, leaving: outing(header: header), grounds: [ground])
            let day = after.firstIndex { $0.contains("meadow0") }
            #expect(day.map { Set(after[$0]) } == ["meadow0", "meadow1", "meadow2", "meadow3"])
            if let day { after.remove(at: day) }
            #expect(after == before.map { $0.map(\.id) })
        }
        // Nobody knows that they were there, or it was somewhere else.
        #expect(feed(before, leaving: outing(place: false), grounds: [ground]).count == 21)
        #expect(feed(before, leaving: outing(), grounds: [
            GazetteerFixture.venue("Harbour Park", .zoo, 10.6, 10.5),
        ]).count == 21)
        #expect(feed(before, leaving: outing(), grounds: [
            GazetteerFixture.venue("Harbour Museum", .museum, 10.5, 10.5),
        ]).count == 21)
        // Two of the three look alike. They stayed that long, and the post shows what differs.
        var alike = outing(count: 3)
        (alike[1].axis, alike[1].turned) = (alike[0].axis, 0.3)
        let short = feed(before, leaving: alike, grounds: [ground]).first { $0.contains("meadow2") }
        #expect(short?.count == 2)
        // Two of them are no day, and what has not been looked at may tell it better.
        #expect(feed(before, leaving: outing(count: 2), grounds: [ground]).count == 21)
        #expect(feed(before, leaving: outing(), looked: 0.6, grounds: [ground]).count == 21)
    }

    /// A ground that was visited many times has three of those days told, the ones with the
    /// most to show.
    @Test func oneGroundIsThreeDays() {
        let ground = GazetteerFixture.venue("Harbour Park", .zoo, 10.5, 10.5)
        var taken: [Frame] = []
        for (visit, count) in [3, 5, 4, 3, 4].enumerated() {
            for shot in 0..<count {
                let north = 10.5 + 0.00001 * Double(10 * visit + shot)
                taken.append(Frame(
                    id: "goes\(visit)-\(shot)", day: 100 + 14 * visit, minute: 40 * Double(shot),
                    axis: 2 * ((5 * visit + shot) % 28), worth: 0.4, junk: 0.35, faces: 0,
                    header: nil, spot: Coordinate(latitude: north, longitude: 10.5)
                ))
            }
        }
        func visits(already: Int) -> [String] {
            feed([told] + others, leaving: taken, grounds: [ground], already: already)
                .compactMap { post in
                    post.first { $0.hasPrefix("goes") }.map { String($0.prefix(5)) }
                }.sorted()
        }
        #expect(visits(already: 0) == ["goes1", "goes2", "goes4"])
        // The feed tells of the place already.
        #expect(visits(already: 2) == ["goes1"])
        #expect(visits(already: 3).isEmpty)
    }

    /// Somebody filmed on that walk too. The day is told by its photographs, and a day that
    /// was only filmed still by its clip, where it stood before.
    @Test func oneClipDoesNotTakeTheDayOfItsPhotographs() {
        func clip(_ id: String, day: Int, axis: Int, turned: Double = 0) -> Frame {
            Frame(
                id: id, day: day, minute: 300, axis: axis, turned: turned, worth: 0.6, faces: 0,
                labels: [SceneLabel("outdoor", confidence: 0.9)], clip: true
            )
        }
        func streets(_ labels: [String]) -> [Frame] {
            [Frame(id: "lunch", day: 100, axis: 56, worth: 0.6)] + (1...3).map {
                Frame(
                    id: "street\($0)", day: 100, minute: 40 * Double($0), axis: 40 + 4 * $0,
                    worth: 0.40, faces: 0, labels: labels.map { SceneLabel($0, confidence: 0.9) }
                )
            }
        }
        // Enough posts for the clips to have seats.
        let before = [told + [Frame(id: "d", day: 0, minute: 120, axis: 60, worth: 0.3)]]
            + others + (21...45).map { day in
                [Frame(
                    id: "o\(day)", day: day * 3 + 100, axis: 2 * (day % 16),
                    worth: day < 26 ? 0.3 : 0.5
                )]
            }
        // The clip is of the table once more, so the two are no pair.
        let walk = clip("walk", day: 100, axis: 56, turned: off(0.5))
        let wave = clip("wave", day: 90, axis: 42)
        let alone = feed(before, leaving: [walk, wave])
        #expect(alone.contains(["walk"]) && alone.contains(["wave"]))

        let after = feed(before, leaving: [walk, wave] + streets(["outdoor", "tree"]))
        let day = after.filter { $0.contains { $0.hasPrefix("street") } }
        #expect(day.count == 1 && day[0] == ["lunch", "street1", "street2", "street3"])
        // Everything else stands as if nobody had been on that walk.
        #expect(after.filter { !day.contains($0) } == feed(before, leaving: [wave]))
        // With one place left in the feed the better clip has it, as without those photographs.
        // A weaker one takes it from nobody but the day that would have come last.
        var better = walk
        better.worth = 0.9
        func last(_ left: [Frame], places: Int = 1) -> [[String]] {
            feed(before, leaving: left + streets(["outdoor", "tree"]), limit: before.count + places)
                .filter { !before.map { $0.map(\.id) }.contains($0) }
        }
        #expect(last([better, wave]) == [["walk"]])
        #expect(last([better]) == day)
        #expect(last([wave]) == [["wave"]])
        #expect(Set(last([better, wave], places: 2)) == Set(day + [["wave"]]))
        // Three walls and a lunch are no day, and the clip tells it.
        #expect(feed(before, leaving: [walk, wave] + streets([])).contains(["walk"]))
    }

    /// The same day with the animal of the house in the plain pictures: it has its share, and
    /// a dull one of it is nothing to tell a day by.
    @Test func plainPicturesOfThePetAreNoDay() {
        let day = [Frame(id: "lunch", day: 100, axis: 44, worth: 0.6, place: true)] + (1...3).map {
            Frame(
                id: "walk\($0)", day: 100, minute: 40 * Double($0), axis: 44 + 4 * $0,
                worth: 0.40, faces: 0,
                labels: [SceneLabel("outdoor", confidence: 0.9), SceneLabel("tree", confidence: 0.8)],
                place: true
            )
        }
        // It is on the sofa in four posts already.
        let sofa = (0..<4).map {
            [Frame(id: "sofa\($0)", day: 130 + 7 * $0, axis: 48, turned: 0.01 * Double($0))]
        }
        let before = [told + [Frame(id: "d", day: 0, minute: 120, axis: 60, worth: 0.3)]]
            + others + sofa
        #expect(feed(before, leaving: day).count == 26)
        let pets = sofa.joined().map(\.id) + ["walk1", "walk2", "walk3"]
        #expect(feed(before, leaving: day, pets: Set(pets)).count == 25)
    }

    /// The animal of the house is photographed every week. One post in fifteen is about
    /// it, and it is the picture that looks least like the others.
    @Test func thePetHasAShareOfItsOwn() {
        let dog = (0..<6).map {
            Frame(id: "dog\($0)", day: 100 + 7 * $0, axis: $0 == 4 ? 50 : 40, turned: 0.01 * Double($0), worth: 0.7, faces: 0)
        }
        let known = [Frame(id: "sofa", day: 130, axis: 40, worth: 0.7), Frame(id: "sofa2", day: 130, minute: 50, axis: 44, worth: 0.7)]
        let after = feed([told] + others + [known], leaving: dog, pets: Set(dog.map(\.id) + ["sofa"]))
        #expect(after.count == 23)
        #expect(after.contains(["dog4"]))

        // One dog looks like itself all its life, and its seats ask for themselves what the
        // feed shows. What was taken out as a repeat keeps no picture of another day away.
        let taken = Frame(id: "gone", day: 400, axis: 50, turned: off(0.6), worth: 0.2, faces: 0)
        let pets = Set((dog + [taken]).map(\.id) + ["sofa"])
        #expect(feed([told] + others + [known], leaving: dog + [taken], pets: pets, repeats: ["gone"]) == after)
    }

    /// Every post the dog may have is taken. Two friends out with it are two friends, and an
    /// hour with somebody and the dog is an hour with somebody. The dog by itself waits.
    @Test func whoeverIsWithTheirAnimalIsSomebody() {
        let sofa = (0..<4).map { [Frame(id: "sofa\($0)", day: 130 + 7 * $0, axis: 40, turned: 0.02 * Double($0))] }
        let before = pairs + sofa, up = before.map { $0.map(\.id) }
        func new(_ left: [Frame]) -> [[String]] {
            let pets = Set((sofa.joined() + left).map(\.id))
            let after = feed(before, leaving: left, pets: pets)
            #expect(after.filter(up.contains) == up)
            return after.filter { !up.contains($0) }
        }
        let people = [SceneLabel("people", confidence: 0.8)]
        let friends = Frame(id: "friends", day: 200, axis: 56, worth: 0.8, faces: 2, labels: people)
        #expect(new([friends]) == [["friends"]])
        let ride = (0..<2).map {
            Frame(id: "ride\($0)", day: 210, minute: 30 * Double($0), axis: 58 + 2 * $0, worth: 0.8, labels: people)
        }
        #expect(new(ride) == [["ride0", "ride1"]])
        let dog = (0..<2).map {
            Frame(id: "dog\($0)", day: 210, minute: 30 * Double($0), axis: 58 + 2 * $0, worth: 0.8, faces: 0)
        }
        #expect(new(dog).isEmpty)
        // Half a head at the edge of the picture is nobody.
        var cut = friends
        cut.people = [NormalizedRect(x: 0, y: 0.3, width: 0.15, height: 0.15)]
        #expect(new([cut]).isEmpty)
        // Nor are two heads somewhere behind the dog, which the phone is not sure of.
        var behind = friends
        behind.labels = [SceneLabel("people", confidence: 0.4)]
        #expect(new([behind]).isEmpty)
        // What was put away stays away.
        #expect(!feed(before, leaving: ride, pets: Set((sofa.joined() + ride).map(\.id)), choices: ReaderChoices(
            hidden: [HiddenChoice(post: Self.post("ride", ["ride0"], at: nil).spec, hiddenAt: start, isStory: true)]
        )).joined().contains("ride1"))
    }

    @Test func anAnimalMetOnTheWayIsAPictureLikeAnyOther() {
        #expect(feed([told] + others, leaving: untold, pets: ["x"]).count == 22)
    }

    /// The morning was told and the evening was not.
    @Test func theEveningOfAToldDayIsAnOccasionToo() {
        let evening = [
            Frame(id: "e1", day: 0, minute: 500, axis: 40, worth: 0.6),
            Frame(id: "e2", day: 0, minute: 530, axis: 44, worth: 0.6),
        ]
        let after = feed([told] + others, leaving: evening)
        #expect(after.contains { Set($0) == ["e1", "e2"] })
        #expect(after[0] == ["a", "c"])
    }

    /// Four of one minute: the evening shows three, and the morning is not about it.
    @Test func whatAnEveningLeavesOverIsNoMorning() {
        let after = feed([told] + others, leaving: (0..<4).map {
            Frame(id: "e\($0)", day: 0, minute: 500 + Double($0), axis: 40 + 4 * $0, worth: 0.6)
        })
        #expect(after[0] == ["a", "c"])
        #expect(after.joined().count { $0.hasPrefix("e") } == 3)
    }

    // MARK: - A day that goes on

    /// The app was opened in the middle of a party, and its post has two pictures.
    private let noon = [
        Frame(id: "n0", day: 100, axis: 40, worth: 0.6),
        Frame(id: "n1", day: 100, minute: 10, axis: 44, worth: 0.6),
    ]
    /// What was photographed after that, sooner than another post of a day may begin.
    private let evening = [
        Frame(id: "e0", day: 100, minute: 45, axis: 48, worth: 0.6),
        Frame(id: "e1", day: 100, minute: 58, axis: 52, worth: 0.6),
    ]
    private func goesOn(
        _ evening: [Frame], read: Bool = false, choices: ReaderChoices = ReaderChoices(),
        finished: Bool = true, new: Set<String>? = nil, from noon: [Frame]? = nil,
        pets: Set<String> = [], picked: Bool = false
    ) -> [[String]] {
        feed(
            [], under: [noon ?? self.noon] + pairs, leaving: evening, pets: pets, choices: choices,
            read: read, finished: finished, new: new ?? Set(evening.map(\.id)), picked: picked
        )
    }

    /// The dog of the afternoon belongs to the day as well. It gets no post for itself.
    @Test func theAnimalOfTheHouseIsPartOfADayThatGoesOn() {
        // It was there on four other days, so it is one of theirs.
        let dogs = Set(evening.map(\.id) + pairs.prefix(4).map { $0[0].id })
        #expect(goesOn(evening, pets: dogs)[0] == ["n0", "n1", "e0", "e1"])
        let known = goesOn(evening, read: true, pets: dogs)
        #expect(known.count == 1 + pairs.count)
        #expect(known[0].starts(with: ["n0", "n1"]) && known[0].count > 2)
    }

    /// Whoever picked the noon first and the morning after it wants both.
    @Test func whatIsPickedLaterIsToldThoughItIsOlder() {
        var early = evening
        (early[0].minute, early[1].minute) = (-60, -45)
        #expect(goesOn(early).joined().contains { $0.hasPrefix("e") } == false)
        #expect(Set(goesOn(early, picked: true).joined()).isSuperset(of: ["e0", "e1"]))
    }

    /// While nobody has been to it, the day is one post.
    @Test func aDayThatGoesOnIsToldInItsPost() {
        let after = goesOn(evening)
        #expect(after[0] == ["n0", "n1", "e0", "e1"])
        #expect(after.count == 1 + pairs.count)
    }

    /// Ten pictures are a post, and what comes after them is another.
    @Test func whatAFullDayHasNoRoomForIsToldBehindIt() {
        let morning = (0..<9).map {
            Frame(id: "n\($0)", day: 100, minute: Double($0) * 8 - 60, axis: 34 + 2 * $0, worth: 0.6)
        }
        let late = (0..<3).map {
            Frame(id: "e\($0)", day: 100, minute: 30 + Double($0) * 12, axis: 56 + 2 * $0, worth: 0.6)
        }
        let after = goesOn(late, from: morning)
        #expect(after[0].count == 10)
        #expect(after.count == 2 + pairs.count)
        #expect(Set(after.joined()).isSuperset(of: late.map(\.id)))
    }

    /// A post somebody knows stays as it was, and the evening is one of its own.
    @Test func whoeverHasReadTheNoonGetsTheEveningApart() {
        let after = goesOn(evening, read: true)
        #expect(after[0] == ["n0", "n1"])
        #expect(after.count == 2 + pairs.count)
        #expect(after.contains { Set($0) == ["e0", "e1"] })
    }

    /// One picture is no evening. It stands behind what they know, or it would be nowhere.
    @Test func aSingleLatePictureStandsBehindTheNoon() {
        #expect(goesOn([evening[0]], read: true)[0] == ["n0", "n1", "e0"])
        #expect(goesOn([evening[0]], read: true).count == 1 + pairs.count)
        var dull = evening[0]
        dull.worth = 0.1
        #expect(goesOn([dull], read: true)[0] == ["n0", "n1"])
    }

    /// The feed was made of everything there was, and it changes for nothing but what is new.
    @Test func whatTheFeedWasMadeWithoutDoesNotComeLater() {
        #expect(goesOn(evening, new: [])[0] == ["n0", "n1"])
        #expect(goesOn(evening, new: []).count == 1 + pairs.count)
        #expect(goesOn(evening, finished: false) == goesOn(evening, finished: false, new: []))
        // What comes out of iCloud from before the noon is no evening.
        var early = evening
        (early[0].minute, early[1].minute) = (4, 7)
        #expect(goesOn(early)[0] == ["n0", "n1"])
        #expect(goesOn(early).count == 1 + pairs.count)
    }

    /// Of many new pictures the last are looked at first. They do not make the others old.
    @Test func anEveningThatComesInTwoGoesIsWhole() {
        let first = goesOn([evening[1]])
        #expect(first[0] == ["n0", "n1", "e1"])
        let second = goesOn(
            [evening[0]], new: Set(evening.map(\.id)), from: noon + [evening[1]]
        )
        #expect(second[0] == ["n0", "n1", "e0", "e1"])
    }

    /// A heart holds a post as it was given one, and of an occasion somebody put away nothing
    /// comes back.
    @Test func aHeartAndAHiddenPictureHoldTheDay() {
        let post = Self.post("t0", noon.map(\.id), at: start).spec
        let loved = goesOn(evening, choices: ReaderChoices(loved: [LovedPost(post: post, lovedAt: start)]))
        #expect(loved[0] == ["n0", "n1"])
        #expect(loved.contains { Set($0) == ["e0", "e1"] })
        let gone = HiddenChoice(
            post: Self.post("gone", ["h"], at: start).spec, hiddenAt: start, isStory: true
        )
        let hidden = Frame(id: "h", day: 100, minute: 5, axis: 36, worth: 0.6)
        let after = goesOn(
            evening + [hidden], choices: ReaderChoices(hidden: [gone]), new: ["e0", "e1"]
        )
        #expect(after[0] == ["n0", "n1"])
        #expect(!after.joined().contains("e0") && !after.joined().contains("e1"))
    }

    /// The words of a post name one place.
    @Test func anEveningSomewhereElseIsToldApart() {
        let away = evening.map {
            var frame = $0
            frame.spot = Coordinate(latitude: 10.03, longitude: 10)
            return frame
        }
        let after = goesOn(away)
        #expect(after[0] == ["n0", "n1"])
        #expect(after.contains { Set($0) == ["e0", "e1"] })
    }
}
