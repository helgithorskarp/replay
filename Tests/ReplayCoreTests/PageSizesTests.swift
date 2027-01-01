import Foundation
import Testing

@testable import ReplayCore

/// A stranger's portrait saved off a page and one that a friend sent look the same: a
/// face in front, no camera's name, no place. The size a page was made in tells them
/// apart, and it must not cost anybody a photograph of their own.
@Suite("Pictures in the size of a page")
struct PageSizesTests {
    private static let start = Date(timeIntervalSince1970: 1_700_000_000)

    private func still(
        _ id: String, _ width: Int, _ height: Int, header: Bool? = false,
        place: Bool = false, media: MediaType = .photo, favourite: Bool = false,
        screen: Bool = false, day: Double = 0
    ) -> AssetRecord {
        AssetRecord(
            stableID: id, creationDate: Self.start.addingTimeInterval(day * 86_400),
            coordinate: place ? Coordinate(latitude: 10, longitude: 10) : nil,
            timeZoneIdentifier: place ? "GMT" : nil,
            mediaType: media, pixelWidth: width, pixelHeight: height,
            isFavorite: favourite, isScreenshot: screen, hasCameraMetadata: header
        )
    }

    /// What is left after the walls, everybody with a face that fills a good part of
    /// the frame.
    private func kept(_ assets: [AssetRecord]) -> Set<String> {
        let result = CoreDedupePolicy.run(
            assets: assets,
            sessions: assets.map {
                Session(
                    id: "session-\($0.stableID)", assetIDs: [$0.stableID],
                    startDate: $0.creationDate, endDate: $0.creationDate,
                    representativeCoordinate: $0.coordinate,
                    localTimeZoneIdentifier: "Europe/Lisbon"
                )
            },
            signals: Dictionary(uniqueKeysWithValues: assets.map {
                ($0.stableID, VisionSignals(
                    assetID: $0.stableID, aestheticScore: 0.8,
                    faceRects: [.init(x: 0.3, y: 0.3, width: 0.3, height: 0.3)],
                    sceneLabels: [
                        SceneLabel("people", confidence: 0.9),
                        SceneLabel("adult", confidence: 0.9),
                    ],
                    featureVector: [0.4, 0.1]
                ))
            })
        )
        return Set(result.availableAssetIDs)
    }

    @Test("A portrait off a page is nobody's day, however close the face")
    func aStrangersPortrait() {
        let pages = [
            still("square", 1_200, 1_200), still("tall", 900, 1_200, day: 1),
            still("wide", 1_200, 675, day: 2), still("cropped", 1_080, 1_400, day: 3),
            still("cut", 1_080, 781, day: 4),
        ]
        let own = still("own", 4_032, 3_024, header: true, day: 5)
        #expect(kept(pages + [own]) == ["own"])
    }

    @Test("What a camera, a screen or a messenger writes stays")
    func otherSizes() {
        let sizes = [
            (1_600, 1_200), (1_200, 1_600), (2_048, 1_536), (960, 1_280), (1_280, 960),
            (1_440, 1_080), (1_080, 1_440), (1_080, 810), (1_080, 1_920), (1_080, 2_340),
            (1_080, 1_080), (1_080, 1_350), (1_152, 2_048), (750, 1_334), (1_170, 1_560),
        ]
        let sent = sizes.enumerated().map { number, size in
            still("\(size.0)x\(size.1)", size.0, size.1, day: Double(number))
        }
        #expect(sent.filter(PageSizes.isOne).isEmpty)
        #expect(kept(sent) == Set(sent.map(\.stableID)))
    }

    @Test("Whatever speaks for the reader speaks for the picture")
    func whatVouches() {
        let vouched = [
            still("signed", 900, 1_200, header: true),
            still("placed", 900, 1_200, place: true, day: 1),
            still("hearted", 900, 1_200, favourite: true, day: 2),
        ]
        #expect(vouched.filter(PageSizes.isOne).isEmpty)
        #expect(kept(vouched) == ["signed", "placed", "hearted"])
        // Nobody has looked for a camera's name yet, so nobody can say it is missing.
        let unread = still("unread", 900, 1_200, header: nil)
        #expect(PageSizes.isOne(unread) && PageSizes.saved(among: [unread]).isEmpty)
        // A picture that moves is asked like one that stands still.
        let moving = still("moving", 900, 1_200, header: nil, media: .livePhoto)
        #expect(PageSizes.isOne(moving) && PageSizes.saved(among: [moving]).isEmpty)
        #expect(kept([still("made", 900, 1_200, media: .livePhoto)]).isEmpty)
    }

    @Test("An album somebody was handed is theirs")
    func anAlbum() {
        func album(_ count: Int) -> [AssetRecord] {
            (0..<count).map {
                $0.isMultiple(of: 3) ? still("photo-\($0)", 800, 1_200)
                    : still("photo-\($0)", 1_200, 800)
            }
        }
        #expect(PageSizes.saved(among: album(PageSizes.album)).isEmpty)
        #expect(PageSizes.saved(among: album(PageSizes.album - 1)).count == PageSizes.album - 1)
        // So it is while half of their files are still to be read.
        let halfRead = album(PageSizes.album).enumerated().map { number, asset in
            var asset = asset
            if number.isMultiple(of: 2) { asset.hasCameraMetadata = nil }
            return asset
        }
        #expect(PageSizes.saved(among: halfRead).isEmpty)
        // The same number over many days is a habit.
        let habit = (0..<40).map { still("saved-\($0)", 1_200, 800, day: Double($0)) }
        #expect(PageSizes.saved(among: habit).count == 40)
    }

    /// Pictures of one size, so many hours after the start.
    private func handedOver(_ hours: [Double], hearts: Int = 0) -> [AssetRecord] {
        hours.enumerated().map { number, hour in
            still("photo-\(number)", 1_200, 800, favourite: number < hearts, day: hour / 24)
        }
    }

    @Test("An album is as long as the party, in every country", arguments: [
        // The evening of London, the evening of New York, the middle of the day.
        1.0, 6, 14,
    ])
    func anAlbumOverMidnight(from start: Double) {
        // The clock of the start is 22:13 in London.
        let evening = handedOver((0..<16).map { start + Double($0) / 4 })
        #expect(PageSizes.saved(among: evening).isEmpty)
        // Most of them before midnight and a few after it, or the other way round.
        let late = handedOver((0..<13).map { start + Double($0) / 7 })
        #expect(PageSizes.saved(among: late).isEmpty)
        // From two in the afternoon to three at night, with a long dinner.
        let wedding = [0, 1, 2, 3, 4, 4.5, 10, 11, 11.5, 12, 12.5, 13].map { start + $0 }
        #expect(PageSizes.saved(among: handedOver(wedding)).isEmpty)
        // The church in the morning and the party at night: the lots are one day, and neither
        // is large enough alone.
        func twoLots(_ count: Int, pause: Double) -> [AssetRecord] {
            handedOver((0..<count).map { start + Double($0) / 4 + ($0 < count / 2 ? 0 : pause) })
        }
        #expect(PageSizes.saved(among: twoLots(16, pause: 7)).isEmpty)
        #expect(PageSizes.saved(among: twoLots(12, pause: 18)).isEmpty)
        // Not so a few of either, or a day and more between them.
        #expect(PageSizes.saved(among: twoLots(11, pause: 7)).count == 11)
        #expect(PageSizes.saved(among: twoLots(16, pause: 25)).count == 16)
    }

    @Test("A heart on the best of an album takes nobody away")
    func heartsInAnAlbum() {
        let hours = (0..<20).map { Double($0) / 10 }
        for hearts in [1, 9, 19] {
            #expect(PageSizes.saved(among: handedOver(hours, hearts: hearts)).isEmpty)
        }
        // They do not make an album of a few, and are no strangers among them.
        let few = handedOver(Array(hours.prefix(PageSizes.album - 1)), hearts: 3)
        #expect(PageSizes.saved(among: few) == Set(few.dropFirst(3).map(\.stableID)))
    }

    /// Deliveries a day apart, in each somebody in the first picture and a bowl in the
    /// others, or somebody the probe is not sure of.
    private func deliveries(
        _ count: Int, of size: Int, _ width: Int = 1_200, _ height: Int = 900,
        apart: Double = 3
    ) -> [AssetRecord] {
        (0..<count).flatMap { day in
            (0..<size).map { number in
                still(
                    ["child", "bowl", "doubt"][min(number, 2)] + "-\(day)-\(number)",
                    width, height, day: Double(day) + Double(number) * apart / 86_400
                )
            }
        }
    }

    private var sureOfTheChild: TuningConfiguration {
        var configuration = TuningConfiguration.default
        configuration.junkProbe = JunkProbe(
            weights: [-8, 0] + Array(repeating: 0, count: 11), bias: 3
        )
        return configuration
    }

    private func looks(of assets: [AssetRecord]) -> [String: VisionSignals] {
        Dictionary(uniqueKeysWithValues: assets.map { asset in
            let isSeen = !asset.stableID.hasPrefix("bowl")
            return (asset.stableID, VisionSignals(
                assetID: asset.stableID, aestheticScore: 0.8,
                faceRects: isSeen ? [.init(x: 0.3, y: 0.3, width: 0.3, height: 0.3)] : [],
                featureVector: asset.stableID.hasPrefix("doubt") ? [0.7, 0.7] : [1, 0]
            ))
        })
    }

    private func keptOnceSeen(_ assets: [AssetRecord]) -> Set<String> {
        Set(assets.map(\.stableID)).subtracting(PageSizes.saved(
            among: assets, signals: looks(of: assets), plates: [:],
            configuration: sureOfTheChild
        ))
    }

    @Test("What a nursery sends again and again comes in, where somebody is in it", arguments: [
        2, 3, 4, 6,
    ])
    func whatIsGiven(size: Int) {
        for (width, height) in [(1_200, 900), (900, 1_200)] {
            let sent = deliveries(8, of: size, width, height)
            #expect(keptOnceSeen(sent) == Set(sent.map(\.stableID).filter {
                $0.hasPrefix("child")
            }))
            // A finished feed that shows them keeps them.
            #expect(PageSizes.saved(among: sent).isEmpty)
        }
        // A picture of theirs beside it changes nothing, nor does one off a page.
        let sent = deliveries(8, of: size)
        let pages = (0..<30).map { still("child-page-\($0)", 1_200, 675, day: Double($0) + 0.5) }
        #expect(keptOnceSeen(sent + pages).count == 8)
        #expect(PageSizes.saved(among: sent + pages).count == 30)
    }

    @Test("What was saved stays out: one by one, twice, or in the shapes of pages")
    func whatIsSaved() {
        #expect(keptOnceSeen(deliveries(40, of: 1)).isEmpty)
        #expect(keptOnceSeen(deliveries(PageSizes.deliveries - 1, of: 4)).isEmpty)
        #expect(keptOnceSeen(deliveries(20, of: 4, 1_200, 1_200)).isEmpty)
        #expect(keptOnceSeen(deliveries(20, of: 4, 1_200, 630)).isEmpty)
        #expect(keptOnceSeen(deliveries(20, of: 4, 800, 1_200)).isEmpty)
        // Several on a day, but each found by itself.
        #expect(keptOnceSeen(deliveries(20, of: 4, apart: 600)).isEmpty)
        // Hardly ever together.
        let habit = (0..<40).map { still("child-\($0)", 1_200, 900, day: 100 + Double($0)) }
        #expect(keptOnceSeen(deliveries(5, of: 2) + habit).isEmpty)
    }

    @Test("What was given years ago does not become a stranger by what is saved later")
    func whatIsGivenAndThenAHabit() throws {
        let sent = deliveries(8, of: 4)
        let later = (0..<40).map { still("later-\($0)", 1_200, 900, day: 100 + Double($0)) }
        // A finished feed that shows one of them keeps it, and gives up the others.
        #expect(PageSizes.saved(among: sent + later) == Set(later.map(\.stableID)))
        // Also when only a part of a large library is arranged, and there as well nobody
        // new comes in.
        let camera = (0..<400).map {
            still("camera-\($0)", 4_032, 3_024, header: true, day: 200 + Double($0))
        }
        let part = try #require(Surroundings.of(
            ["camera-399"], shown: ["child-3-0"], in: sent + later + camera, reach: 20
        ))
        let arranged = (sent + later).filter { part.contains($0.stableID) }
        #expect(PageSizes.saved(among: arranged) == Set(later.map(\.stableID)))
        #expect(keptOnceSeen(arranged).isEmpty)
        // A few that were found together do not make a habit of single ones a gift.
        let twice = deliveries(PageSizes.deliveries - 1, of: 2)
        #expect(PageSizes.saved(among: twice + later).count == twice.count + later.count)
    }

    @Test("A heart on one picture does not cost the others their place")
    func aHeartAmongWhatIsGiven() {
        let sent = deliveries(PageSizes.deliveries, of: 2).map { asset in
            still(
                asset.stableID, 1_200, 900, favourite: asset.stableID.hasPrefix("bowl"),
                day: asset.creationDate.timeIntervalSince(Self.start) / 86_400
            )
        }
        #expect(PageSizes.saved(among: sent).isEmpty)
        #expect(keptOnceSeen(sent).count == sent.count)
    }

    @Test("What is given is still given when only a part of a large library is arranged")
    func whatIsGivenInALargeLibrary() throws {
        let sent = deliveries(10, of: 4)
        let camera = (0..<400).map {
            still("camera-\($0)", 4_032, 3_024, header: true, day: 20 + Double($0))
        }
        let part = try #require(Surroundings.of(
            ["camera-399"], shown: ["child-3-0"], in: sent + camera, reach: 20
        ))
        #expect(PageSizes.saved(among: sent.filter { part.contains($0.stableID) }).isEmpty)
    }

    @Test("A post somebody has loses the stranger and keeps the rest, unless they love it")
    func aPostThatIsAlreadyThere() {
        let day = (0..<6).map { still("own-\($0)", 4_032, 3_024, header: true) }
        let page = still("page", 900, 1_200)
        func post(_ id: String, _ ids: [String]) -> PostSpec {
            PostSpec(
                id: id, archetype: ids.count == 1 ? .heroShot : .photoDump,
                orderedAssetIDs: ids, cropRects: [:], headline: "Lisbon", subhead: "",
                trackID: "track", seed: 1,
                provenance: PostProvenance(
                    lens: .outing, clusterID: "c-\(id)", candidateID: "k-\(id)"
                ),
                cohesionScore: 1
            )
        }
        let own = day.map(\.stableID)
        let queue = [post("mixed", own + ["page"]), post("alone", ["page"]), post("own", own)]
        func left(_ choices: ReaderChoices = ReaderChoices()) -> [PostSpec] {
            PageSizes.removed(
                from: queue, assets: day + [page], signals: [:], choices: choices,
                deviceTimeZone: .gmt, configuration: TuningConfiguration()
            )
        }
        #expect(left().map(\.id) == ["mixed", "own"])
        #expect(left().allSatisfy { $0.orderedAssetIDs == own })

        // Whoever put a heart on it knows whose picture it is.
        var choices = ReaderChoices()
        choices.love(queue[1], at: page.creationDate)
        #expect(left(choices).map(\.id) == ["mixed", "alone", "own"])
        #expect(left(choices)[0].orderedAssetIDs == own)
    }

    /// The feed of these, made anew or, after a state, finished and gone over once more.
    private func arranged(_ assets: [AssetRecord], after state: FeedState? = nil) -> [PostSpec] {
        feed(of: assets, after: state).queue
    }

    private func feed(of assets: [AssetRecord], after state: FeedState? = nil) -> FeedState {
        ReplayPipeline.run(ReplayPipelineInput(
            assets: assets, signals: looks(of: assets),
            referenceDate: Self.start.addingTimeInterval(400 * 86_400), deviceTimeZone: .gmt,
            musicTracks: [MusicTrack(
                id: "t", filename: "t.m4a", moodTags: ["chill"], bpm: 90,
                energy: 0.5, valence: 0.5, loopable: true, license: "CC0"
            )],
            feedState: state ?? FeedState(), configuration: sureOfTheChild,
            visionScoringComplete: true,
            retainedQueueIsLocked: state != nil, retainedQueueIsFinished: state != nil
        )).state
    }

    private var ownCamera: [AssetRecord] {
        (0..<12).map {
            still("own-\($0)", 4_032, 3_024, header: true, place: true, day: 20 + 3 * Double($0))
        }
    }

    @Test("A nursery's posts are still there when the bowls beside them were deleted")
    func aFinishedFeedAfterTidyingUp() {
        let all = deliveries(8, of: 4) + ownCamera
        let before = feed(of: all)
        let shown = Set(before.queue.flatMap(\.orderedAssetIDs))
        #expect(shown.filter { $0.hasPrefix("child") }.count == 8)
        // Everything goes that is not in the feed.
        let kept = all.filter { shown.contains($0.stableID) }
        let after = arranged(kept, after: before)
        #expect(Array(after.prefix(before.queue.count)) == before.queue)
    }

    @Test("What a nursery sent one at a time stays too, whatever is saved later", arguments: [
        12, 40,
    ])
    func aFinishedFeedAndThenAHabit(count: Int) {
        let single = (0..<6).map { still("child-single-\($0)", 1_200, 900, day: 60 + 3 * Double($0)) }
        let all = deliveries(8, of: 2) + single + ownCamera
        let before = feed(of: all)
        let shown = Set(before.queue.flatMap(\.orderedAssetIDs))
        #expect(shown.isSuperset(of: single.map(\.stableID)))
        let later = (0..<count).map { still("later-\($0)", 1_200, 900, day: 100 + 3 * Double($0)) }
        let after = arranged(all + later, after: before)
        #expect(Array(after.prefix(before.queue.count)) == before.queue)
        // And nobody new comes in with them.
        #expect(!after.flatMap(\.orderedAssetIDs).contains { $0.hasPrefix("later") })
    }

    private func isGiven(_ post: PostSpec) -> Bool {
        post.orderedAssetIDs.contains { !$0.hasPrefix("own") }
    }

    /// The same feed with an interest head, as the app has one, and no picture like another.
    private func judged(
        _ assets: [AssetRecord], after state: FeedState? = nil, face: Double = 0.3,
        without unavailable: Set<String> = [], copies: [String: String] = [:],
        new: Set<String> = [], up: Set<String> = [], anew choices: ReaderChoices? = nil, own: Double = 0.7
    ) -> FeedState {
        ReplayPipeline.run(input(
            assets, after: state, face: face, without: unavailable, copies: copies, new: new, up: up,
            anew: choices, own: own
        )).state
    }

    private func input(
        _ assets: [AssetRecord], after state: FeedState? = nil, face: Double = 0.3,
        without unavailable: Set<String> = [], copies: [String: String] = [:],
        new: Set<String> = [], up: Set<String> = [], anew choices: ReaderChoices? = nil, own: Double = 0.7
    ) -> ReplayPipelineInput {
        // More than any of these libraries has pictures, or two of them would be the same.
        let size = 400
        var configuration = TuningConfiguration.default
        configuration.junkProbe = JunkProbe(
            weights: [-8] + Array(repeating: 0, count: size + 11), bias: 1
        )
        configuration.worthinessProbe = JunkProbe(
            weights: Array(repeating: 0, count: size + 12), bias: 1
        )
        var signals = looks(of: assets)
        for (number, asset) in assets.sorted(by: { $0.stableID < $1.stableID }).enumerated() {
            var vector = Array(repeating: 0.0, count: size + 1)
            (vector[0], vector[1 + number % size]) = (own == 0.7 ? 0.7 : (1 - own * own).squareRoot(), own)
            signals[asset.stableID]?.featureVector = vector
            guard asset.stableID.hasPrefix("child") else { continue }
            signals[asset.stableID]?.faceRects = [.init(x: 0.3, y: 0.3, width: face, height: face)]
        }
        for (copy, original) in copies {
            let print = signals[original]?.featureVector ?? []
            signals[copy]?.featureVector = print
        }
        var fresh = FeedState()
        fresh.readerChoices = choices ?? ReaderChoices()
        var input = ReplayPipelineInput(
            assets: assets, signals: signals,
            referenceDate: Self.start.addingTimeInterval(400 * 86_400), deviceTimeZone: .gmt,
            musicTracks: [MusicTrack(
                id: "t", filename: "t.m4a", moodTags: ["chill"], bpm: 90,
                energy: 0.5, valence: 0.5, loopable: true, license: "CC0"
            )],
            feedState: state ?? fresh, configuration: configuration,
            visionScoringComplete: true,
            retainedQueueIsLocked: state != nil, retainedQueueIsFinished: state != nil,
            unavailableAssetIDs: unavailable
        )
        input.newAssetIDs = new
        input.standingAssetIDs = up
        return input
    }

    private func ids(_ assets: [AssetRecord]) -> Set<String> { Set(assets.map(\.stableID)) }

    /// These again, so many hours later and under other names.
    private func later(_ assets: [AssetRecord], by hours: Double, _ name: String) -> [AssetRecord] {
        assets.map { asset in
            var asset = asset
            asset.stableID += name
            asset.creationDate = asset.creationDate.addingTimeInterval(hours * 3_600)
            return asset
        }
    }

    @Test("The reader's own posts are the same with a nursery as without, and open the feed")
    func givenPicturesTakeNothing() {
        let alone = judged(ownCamera).queue
        let both = judged(deliveries(20, of: 3) + ownCamera).queue
        #expect(!alone.isEmpty && both.contains(where: isGiven))
        #expect(both.filter { !isGiven($0) }.map(\.orderedAssetIDs) == alone.map(\.orderedAssetIDs))
        #expect(both.first.map(isGiven) == false)
        // Two of the reader's own lie between two of them, as long as there are any.
        let places = both.indices.filter { isGiven(both[$0]) }
        let end = both.lastIndex { !isGiven($0) } ?? 0
        for (one, next) in zip(places, places.dropFirst()) where next < end {
            #expect(next - one > 2)
        }
    }

    @Test("What arrives while the parent is out with a camera is not in the post of that outing")
    func givenDuringAnOuting() {
        // Each of the outings has four pictures, and the nursery writes between them.
        let outings = ownCamera + (1...3).flatMap { later(ownCamera, by: Double($0) / 2, "-\($0)") }
        let given = later(deliveries(30, of: 2), by: 20 * 24 + 0.75, "-sent")
        let alone = judged(outings).queue, feed = judged(outings + given).queue
        #expect(feed.contains(where: isGiven))
        for post in feed where isGiven(post) {
            #expect(!post.orderedAssetIDs.contains { $0.hasPrefix("own") })
            #expect(post.orderedAssetIDs.count <= 3)
        }
        #expect(feed.filter { !isGiven($0) }.map(\.orderedAssetIDs) == alone.map(\.orderedAssetIDs))
    }

    /// The rooms and the faces of a nursery look alike all year.
    @Test("What was hidden of one day at a nursery takes no loved picture of another day with it")
    func aHiddenDayAndTheLovedOnes() throws {
        let all = deliveries(8, of: 2) + ownCamera, given = judged(all, own: 0.45).queue.filter(isGiven)
        let hidden = try #require(given.first), loved = given.dropFirst().map(\.orderedAssetIDs)
        try #require(loved.count > 2)
        let after = judged(all, anew: ReaderChoices(
            loved: given.dropFirst().map { LovedPost(post: $0, lovedAt: Self.start) },
            hidden: [HiddenChoice(post: hidden, hiddenAt: Self.start, isStory: true)]
        ), own: 0.45).queue
        let shown = Set(after.flatMap(\.orderedAssetIDs))
        #expect(shown.isSuperset(of: loved.joined()))
        #expect(shown.isDisjoint(with: hidden.orderedAssetIDs))
    }

    @Test("A given picture that stands alone shows somebody, and not from far away")
    func givenAndAlone() {
        let all = deliveries(8, of: 2) + ownCamera
        #expect(judged(all, face: 0.3).queue.contains(where: isGiven))
        #expect(!judged(all, face: 0.05).queue.contains(where: isGiven))
    }

    @Test("Whoever has nothing but what a nursery sends has a feed of it")
    func onlyGiven() {
        #expect(!judged(deliveries(12, of: 2)).queue.isEmpty)
    }

    @Test("A finished feed keeps every post where it is when the nursery sends more")
    func givenLater() {
        let all = deliveries(8, of: 2) + ownCamera
        let before = judged(all)
        #expect(before.queue.contains(where: isGiven))
        let more = later(deliveries(4, of: 2), by: 100 * 24, "-later")
        let after = judged(all + more, after: before, new: ids(more)).queue
        #expect(Array(after.prefix(before.queue.count)) == before.queue)
        #expect(after.flatMap(\.orderedAssetIDs).contains { $0.hasSuffix("-later") })
        #expect(judged(all, after: before).queue == before.queue)
    }

    /// The outings of a parent with four pictures each, and a nursery that writes meanwhile.
    private var outingsAndANursery: [AssetRecord] {
        ownCamera + (1...3).flatMap { later(ownCamera, by: Double($0) / 2, "-\($0)") }
            + later(deliveries(30, of: 3), by: 20 * 24 + 0.75, "-sent")
    }

    /// This feed as it is when an update or another first year makes it anew.
    private func retired(_ state: FeedState) -> FeedState {
        var state = state
        state.rulesEpoch = nil
        return state
    }

    @Test("A feed that is made again has as many posts of a nursery as the first one")
    func givenInAFeedMadeAgain() {
        let all = deliveries(8, of: 2) + ownCamera
        let before = judged(all)
        #expect(before.queue.contains(where: isGiven))
        let after = judged(all, after: retired(before)).queue
        #expect(after.map(\.orderedAssetIDs) == before.queue.map(\.orderedAssetIDs))
        // Also after a version that told every one of them.
        let many = deliveries(30, of: 2) + ownCamera, first = judged(many)
        let again = judged(many, after: retired(first), up: ids(many)).queue
        #expect(again.map(\.orderedAssetIDs) == first.queue.map(\.orderedAssetIDs))
    }

    @Test("A feed that is made again mixes nothing because the old one did")
    func mixedBeforeAndMadeAgain() throws {
        let before = judged(outingsAndANursery)
        var old = retired(before)
        let place = try #require(old.queue.firstIndex { !isGiven($0) })
        old.queue[place].orderedAssetIDs += ["child-0-sent", "child-3-sent", "child-6-sent"]
        let after = judged(outingsAndANursery, after: old).queue
        #expect(after.map(\.orderedAssetIDs) == before.queue.map(\.orderedAssetIDs))
    }

    @Test("What a nursery sent and the reader hid is in no post of a feed that is made again")
    func hiddenAndMadeAgain() {
        let before = judged(outingsAndANursery)
        let own = before.queue.filter { !isGiven($0) }.map(\.orderedAssetIDs)
        let posts = before.queue.filter(isGiven)
        #expect(posts.count > 2)
        for post in posts.prefix(4) {
            var state = retired(before)
            state.queue.removeAll { $0.id == post.id }
            state.hiddenPostIDs = [post.id]
            state.readerChoices.hide(HiddenChoice(post: post, hiddenAt: Self.start, isStory: true))
            let after = judged(outingsAndANursery, after: state).queue
            #expect(Set(after.flatMap(\.orderedAssetIDs)).isDisjoint(with: post.orderedAssetIDs))
            #expect(after.filter { !isGiven($0) }.map(\.orderedAssetIDs) == own)
        }
    }

    @Test("A finished feed keeps the picture without anybody in an old post that mixes both")
    func anOldMixedPost() throws {
        let all = deliveries(8, of: 3) + ownCamera
        var before = judged(all)
        let place = try #require(before.queue.firstIndex { !isGiven($0) })
        let room = try #require(all.first { $0.stableID.hasPrefix("bowl") }).stableID
        before.queue[place].orderedAssetIDs.append(room)
        let after = judged(all, after: before).queue
        #expect(after.first { $0.id == before.queue[place].id }?.orderedAssetIDs
            == before.queue[place].orderedAssetIDs)
    }

    @Test("A given picture that cannot be loaded leaves a finished feed like any other")
    func givenAndUnavailable() throws {
        let all = deliveries(8, of: 2) + ownCamera
        let before = judged(all)
        let gone = try [true, false].map { given in
            try #require(before.queue.first { isGiven($0) == given })
        }
        let pictures = Set(gone.map { $0.orderedAssetIDs[0] })
        let after = judged(all, after: before, without: pictures).queue
        #expect(pictures.isDisjoint(with: after.flatMap(\.orderedAssetIDs)))
        #expect(Set(gone.map(\.id)).isDisjoint(with: after.map(\.id)))
        let others = before.queue.filter { post in !gone.contains { $0.id == post.id } }
        #expect(Array(after.prefix(others.count)) == others)
    }

    @Test("A given post that lost a picture does not come back elsewhere under its old name")
    func givenAndPartlyUnavailable() throws {
        let given = (0..<8).flatMap { day in
            (0..<4).map { still("child-\(day)-\($0)", 1_200, 900, day: Double(day) + Double($0) / 28_800) }
        }
        let all = given + ownCamera
        let before = judged(all)
        for post in before.queue.filter(isGiven).prefix(3) {
            for lost in post.orderedAssetIDs {
                // The app names the pictures of the posts that are up as well.
                for new in [[], Set(post.orderedAssetIDs)] {
                    let after = judged(all, after: before, without: [lost], new: new).queue
                    #expect(!after.contains { $0.id == post.id })
                    #expect(Set(after.map(\.id)).count == after.count)
                }
            }
        }
    }

    @Test("A copy with a heart does not bring back what a nursery sent and the reader hid")
    func aCopyOfWhatWasHidden() throws {
        let copy = still("own-copy", 1_600, 1_200, favourite: true, day: 20.04)
        let before = judged(outingsAndANursery)
        let post = try #require(before.queue.first(where: isGiven))
        var state = before
        state.queue.removeAll { $0.id == post.id }
        func isShown() -> Bool {
            judged(
                outingsAndANursery + [copy], after: state,
                copies: [copy.stableID: post.orderedAssetIDs[0]]
            ).queue.contains { $0.orderedAssetIDs.contains(copy.stableID) }
        }
        #expect(isShown())
        state.hiddenPostIDs = [post.id]
        state.readerChoices.hide(HiddenChoice(post: post, hiddenAt: Self.start, isStory: true))
        #expect(!isShown())
    }

    /// Nobody signed these, so their files say nothing new of them. What somebody sent is told by
    /// itself, and the reader's own posts take none of it in.
    @Test("What a nursery sent stays in posts of its own, and leaves one of the reader's")
    func whatIsGivenIsNotRefused() throws {
        let assets = deliveries(20, of: 3) + ownCamera, input = input(assets)
        let feed = ReplayPipeline.run(input).state.queue, given = feed.filter(isGiven)
        #expect(given.count > 1)
        let all = Set(feed.flatMap(\.orderedAssetIDs))
        #expect(ReplayPipeline.refused(in: input, about: all, of: feed).isEmpty)
        // One that holds such a picture beside an outing was made before anybody knew.
        let child = try #require(given[0].orderedAssetIDs.first)
        var mixed = try #require(feed.first { !isGiven($0) })
        mixed.orderedAssetIDs.append(child)
        let old = feed.filter { $0.id != given[0].id && $0.id != mixed.id } + [mixed]
        #expect(ReplayPipeline.refused(in: input, about: [child], of: old) == [child])
        // Nor is it their own because the feed that is up has told it so.
        var standing = input
        standing.feedState = ReplayPipeline.run(input).state
        standing.feedState.queue = old
        #expect(ReplayPipeline.refused(in: standing, about: [child], of: old) == [child])
        // A page of writing between the children is none of theirs either.
        var read = input
        let note = try #require(given[1].orderedAssetIDs.first)
        read.signals[note]?.faceRects = []
        #expect(ReplayPipeline.refused(in: read, about: [note], of: feed) == [note])
    }

    /// Outings of the parent, and later a delivery of children on each of so many days, all
    /// of them worth telling.
    private func outingsAndChildren(
        _ size: Int, days: Int = 12, hearts: Set<String> = []
    ) -> [AssetRecord] {
        ownCamera + (1...3).flatMap { later(ownCamera, by: Double($0) / 2, "-\($0)") }
            + (0..<days).flatMap { day in
                (0..<size).map { number in
                    let id = "child-\(day)-\(number)"
                    return still(
                        id, 1_200, 900, favourite: hearts.contains(id),
                        day: 100 + Double(day) + Double(number) / 28_800
                    )
                }
            }
    }

    /// The deliveries that more than one post tells.
    private func toldTwice(_ queue: [PostSpec]) -> [String] {
        let told = queue.flatMap { post in
            Set(post.orderedAssetIDs.filter { $0.hasPrefix("child") }
                .map { $0.split(separator: "-")[1] })
        }
        return Dictionary(grouping: told) { $0 }.filter { $0.value.count > 1 }.keys.map(String.init)
    }

    private func pictures(_ posts: [PostSpec]) -> [Set<String>] {
        posts.map { Set($0.orderedAssetIDs) }
    }

    /// The reader's own posts, in their order.
    private func own(_ queue: [PostSpec]) -> [[String]] {
        queue.filter { !isGiven($0) }.map(\.orderedAssetIDs)
    }

    @Test("What a nursery sends in the afternoon is told when a post of that morning stands", arguments: [
        1.0, 3, 5,
    ], [false, true])
    func moreInTheAfternoon(hours: Double, hearted: Bool) throws {
        let morning = outingsAndChildren(3, hearts: hearted ? ["child-11-1"] : [])
        let more = (0..<3).map {
            still("child-more-\($0)", 1_200, 900, day: 111 + hours / 24 + Double($0) / 28_800)
        }
        let first = judged(morning)
        let post = try #require(first.queue.first { $0.orderedAssetIDs[0].hasPrefix("child-11-") })
        var loved = first
        loved.readerChoices.love(post, at: Self.start)
        for state in [first, loved] {
            let after = judged(morning + more, after: state, new: ids(more))
            #expect(Array(after.queue.prefix(first.queue.count)) == first.queue)
            #expect(pictures(Array(after.queue.dropFirst(first.queue.count)))
                == [Set(more.map(\.stableID))])
            #expect(judged(morning + more, after: after).queue == after.queue)
        }
        // Whoever put the morning away hears nothing more of that day, not after an update either.
        var hidden = first
        hidden.queue.removeAll { $0.id == post.id }
        hidden.hiddenPostIDs = [post.id]
        hidden.readerChoices.hide(HiddenChoice(post: post, hiddenAt: Self.start, isStory: true))
        let away = Set(post.orderedAssetIDs + more.map(\.stableID))
        for state in [hidden, retired(hidden)] {
            let after = pictures(judged(morning + more, after: state, new: ids(more)).queue)
            #expect(after.allSatisfy { $0.isDisjoint(with: away) })
        }
    }

    @Test("A nursery's day that the reader hid stays away as a whole, however long the pause", arguments: [
        1.0, 5, 6.5, 8, 14,
    ])
    func aHiddenDay(hours: Double) throws {
        // Nine in the morning, and so many hours later. The next day is another one.
        func sent(_ name: String, after hours: Double) -> [AssetRecord] {
            (0..<3).map {
                still("child-\(name)-\($0)", 1_200, 900,
                      day: 111 + (10.8 + hours) / 24 + Double($0) / 28_800)
            }
        }
        let morning = outingsAndChildren(3, days: 11) + sent("early", after: 0)
        let more = sent("late", after: hours), next = sent("next", after: 24)
        func away(_ post: PostSpec, from state: FeedState) -> FeedState {
            var state = state
            state.queue.removeAll { $0.id == post.id }
            state.hiddenPostIDs = [post.id]
            state.readerChoices.hide(HiddenChoice(post: post, hiddenAt: Self.start, isStory: true))
            return state
        }
        func shows(_ sent: [AssetRecord], _ state: FeedState) -> Bool {
            !Set(state.queue.flatMap(\.orderedAssetIDs)).isDisjoint(with: sent.map(\.stableID))
        }
        // The rest comes after the morning was put away, or both posts stood there already.
        let first = judged(morning), both = judged(morning + more)
        let post = try #require(first.queue.first { $0.orderedAssetIDs[0].hasPrefix("child-early") })
        let hidden = away(post, from: first)
        #expect(shows(more, judged(morning + more, after: first, new: ids(more))))
        for state in [hidden, retired(hidden), retired(away(post, from: both))] {
            let after = judged(morning + more + next, after: state, new: ids(more + next))
            #expect(!shows(more, after) && !shows(Array(morning.suffix(3)), after))
            #expect(shows(next, after))
        }
        // A heart on one of them says more.
        var hearted = more
        hearted[1].isFavorite = true
        #expect(shows([hearted[1]], judged(morning + hearted, after: hidden, new: ids(more))))
    }

    /// Four pictures in the morning and four a few hours later. The feed tells the morning.
    private func twiceADay(_ days: Range<Int>, hours: Double) -> [AssetRecord] {
        days.flatMap { day in
            (0..<8).map { number in
                still("child-\(day)-\(number)", 1_200, 900, day: 100 + Double(day)
                    + (number < 4 ? 0 : hours / 24) + Double(number) / 28_800)
            }
        }
    }

    @Test("What no post told when the feed was made leaves its seat to what comes new", arguments: [
        12, 24, 30,
    ], [1.0, 5])
    func whatHadItsTurn(days: Int, hours: Double) {
        let old = outingsAndChildren(0) + twiceADay(0..<days, hours: hours), first = judged(old)
        #expect(first.queue.contains(where: isGiven))
        // Opened again with nothing new.
        #expect(judged(old, after: first).queue == first.queue)
        let new = ids(twiceADay(80..<81, hours: hours))
        let after = judged(old + twiceADay(80..<81, hours: hours), after: first, new: new).queue
        #expect(Array(after.prefix(first.queue.count)) == first.queue)
        #expect(told(new, in: after) > 0)
    }

    /// How many posts show one of these.
    private func told(_ ids: Set<String>, in queue: [PostSpec]) -> Int {
        queue.count { !ids.isDisjoint(with: $0.orderedAssetIDs) }
    }

    @Test("What was out of reach when the feed was made is told when it comes, however old", arguments: [
        6, 8, 12, 20,
    ], [false, true])
    func whatComesLate(days: Int, wasInTheLibrary: Bool) {
        let all = outingsAndChildren(3, days: days)
        let late = Set((0..<days / 2).flatMap { day in (0..<3).map { "child-\(day)-\($0)" } })
        // It waited in iCloud, or somebody shares it only now.
        let first = wasInTheLibrary ? judged(all, without: late)
            : judged(all.filter { !late.contains($0.stableID) })
        #expect(told(late, in: first.queue) == 0)
        let after = judged(all, after: first, new: late)
        #expect(Array(after.queue.prefix(first.queue.count)) == first.queue)
        #expect(told(late, in: after.queue) == days / 2)
        #expect(told(late, in: judged(all).queue) == days / 2)
        #expect(toldTwice(after.queue).isEmpty)
        #expect(judged(all, after: after).queue == after.queue)
    }

    @Test("A given post that could not be loaded once comes back with its pictures")
    func outOfReachOnce() throws {
        let all = outingsAndChildren(3), first = judged(all)
        let post = try #require(first.queue.first(where: isGiven))
        let gone = Set(post.orderedAssetIDs)
        let away = judged(all, after: first, without: gone)
        #expect(away.queue == first.queue.filter { $0.id != post.id })
        let back = judged(all, after: away, new: gone).queue
        #expect(back.count == first.queue.count && told(gone, in: back) == 1)
    }

    @Test("What nobody has read is told again when the rest of the feed is arranged once more")
    func arrangedAroundWhatWasRead() {
        let all = outingsAndChildren(3), first = judged(all)
        let given = first.queue.filter(isGiven)
        for count in [0, 1, 5] {
            var read = first
            read.queue = first.queue.filter { post in
                given.firstIndex { $0.id == post.id }.map { $0 < count } ?? false
            } + first.queue.filter { !isGiven($0) }
            let shown = Set(first.queue.flatMap(\.orderedAssetIDs))
            let after = judged(all, after: read, up: shown).queue
            #expect(Array(after.prefix(read.queue.count)) == read.queue)
            #expect(Set(pictures(after)) == Set(pictures(first.queue)))
            // Where nothing is missing nothing comes.
            #expect(judged(all, after: first, up: shown).queue == first.queue)
        }
    }

    @Test("The rest of a delivery that is told already makes no second post")
    func theOtherHalf() {
        let all = outingsAndChildren(8), late = Set((4..<8).map { "child-3-\($0)" })
        let first = judged(all, without: late)
        #expect(first.queue.contains { $0.orderedAssetIDs[0].hasPrefix("child-3-") })
        #expect(judged(all, after: first, new: late).queue == first.queue)
    }

    /// Three pictures, every week a few minutes earlier than the last one.
    private func sent(on day: Int) -> [AssetRecord] {
        (0..<3).map {
            still("child-n\(day)-\($0)", 1_200, 900,
                  day: 130.5 + Double(day) - Double(day) / 500 + Double($0) / 28_800)
        }
    }

    @Test("Arranged once more, a full feed keeps what came into it week by week", arguments: [30, 60])
    func whatCameByTheWeekStays(days: Int) {
        var all = outingsAndChildren(3), state = judged(all)
        for day in 0..<days {
            all += sent(on: day)
            state = judged(all, after: state, new: ids(sent(on: day)))
        }
        #expect(state.queue.count > 40)
        let shown = Set(state.queue.flatMap(\.orderedAssetIDs))
        for count in [0, 5, state.queue.count / 2] {
            var read = state
            read.queue = Array(state.queue.prefix(count))
            let after = judged(all, after: read, up: shown).queue
            #expect(after.count == state.queue.count && Set(pictures(after)) == Set(pictures(state.queue)), "\(count) read")
        }
    }

    @Test("Of a nursery that sends every day a full feed tells one delivery a week")
    func everyDay() {
        var all = outingsAndChildren(3), state = judged(all), days: [Int] = []
        let free = 40 - state.queue.count
        for day in 0..<30 {
            let new = sent(on: day)
            all += new
            let before = state.queue
            state = judged(all, after: state, new: ids(new))
            #expect(Array(state.queue.prefix(before.count)) == before)
            if told(ids(new), in: state.queue) > 0 { days.append(day) }
        }
        // The first ones have the seats that are left up to forty posts.
        #expect(free > 7 && days == Array(0..<free) + stride(from: free + 6, to: 30, by: 7))
        #expect(state.queue.count == 42)
        // Somebody who was away for a month finds the newest one.
        let month = (60..<90).flatMap { day in
            (0..<3).map {
                still("child-n\(day)-\($0)", 1_200, 900, day: 130.5 + Double(day) + Double($0) / 28_800)
            }
        }
        let back = judged(all + month, after: state, new: ids(month)).queue
        #expect(back.dropFirst(42).map { $0.orderedAssetIDs[0].split(separator: "-")[1] } == ["n89"])
    }

    @Test("The heart of an outing does not move to the nursery's picture in it", arguments: [1, 3])
    func aLovedOutingWithANurseryInIt(count: Int) throws {
        let all = outingsAndChildren(3)
        var old = judged(all)
        let place = try #require(old.queue.firstIndex { !isGiven($0) })
        let nursery = try #require(old.queue.last(where: isGiven))
        old.queue.removeAll { $0.id == nursery.id }
        old.queue[place].orderedAssetIDs += nursery.orderedAssetIDs.prefix(count)
        // A name that no post of the new feed has, or the heart could not move at all.
        old.queue[place].id = "post:old-mixed:photoDump:v0:17"
        old.readerChoices.love(old.queue[place], at: Self.start)
        let after = judged(all, after: retired(old)).queue
        #expect(!after.filter(old.readerChoices.isLoved).contains(where: isGiven))
    }

    @Test("The reader's own posts are the same whichever picture of a nursery they mark")
    func aMarkTakesNothing() {
        let before = judged(outingsAndANursery)
        #expect(before.queue.contains(where: isGiven))
        // Every one of thirty deliveries: somebody, a bowl, and what the walls doubt.
        for sent in outingsAndANursery where sent.stableID.hasSuffix("-sent") {
            let hearted = outingsAndANursery.map { asset in
                var asset = asset
                asset.isFavorite = asset.stableID == sent.stableID
                return asset
            }
            #expect(own(judged(hearted).queue) == own(before.queue), "\(sent.stableID)")
        }
        for post in before.queue.filter(isGiven) {
            var state = before
            state.readerChoices.love(post, at: Self.start)
            #expect(own(judged(outingsAndANursery, after: retired(state)).queue) == own(before.queue))
        }
    }

    @Test("A delivery with a heart is told once, before the others and with every heart", arguments: [
        2, 4, 8, 11,
    ])
    func aHeartOnADelivery(size: Int) throws {
        let without = judged(outingsAndChildren(size)).queue
        for count in [1, 2, 5, 10] where count <= size {
            let hearts = Set((size - count..<size).map { "child-3-\($0)" })
            let queue = judged(outingsAndChildren(size, hearts: hearts)).queue
            #expect(own(queue) == own(without))
            #expect(toldTwice(queue).isEmpty)
            let post = try #require(queue.first(where: isGiven))
            #expect(hearts.isSubset(of: post.orderedAssetIDs))
            #expect(post.orderedAssetIDs.count == max(count, min(3, size)))
            #expect(post.orderedAssetIDs.allSatisfy { $0.hasPrefix("child-3-") })
            func others(_ queue: [PostSpec]) -> Set<Set<String>> {
                Set(pictures(queue.filter(isGiven).filter {
                    !$0.orderedAssetIDs[0].hasPrefix("child-3-")
                }))
            }
            #expect(others(queue) == others(without))
        }
    }

    @Test("A heart on a picture that no seat was left for brings it in, and one other post goes")
    func aHeartWithoutASeat() throws {
        let without = judged(outingsAndChildren(2, days: 45))
        let told = Set(without.queue.flatMap(\.orderedAssetIDs))
        let day = try #require((0..<45).first { !told.contains("child-\($0)-0") && !told.contains("child-\($0)-1") })
        let all = outingsAndChildren(2, days: 45, hearts: ["child-\(day)-1"])
        let queue = judged(all).queue
        #expect(queue.count == without.queue.count)
        #expect(own(queue) == own(without.queue))
        #expect(queue.first(where: isGiven)?.orderedAssetIDs.contains("child-\(day)-1") == true)
        #expect(Set(pictures(queue)).subtracting(pictures(without.queue)).count == 1)
        // Into a finished feed without a seat as well.
        let after = judged(all, after: without).queue
        #expect(Array(after.prefix(without.queue.count)) == without.queue)
        #expect(after.count == without.queue.count + 1)
        #expect(after.last?.orderedAssetIDs.contains("child-\(day)-1") == true)
    }

    @Test("A post of a nursery that the reader loves shows its heart in a feed made again", arguments: [
        1, 2, 3, 8,
    ])
    func aLovedDelivery(size: Int) {
        let all = outingsAndChildren(size)
        let first = judged(all)
        for post in first.queue.filter(isGiven).suffix(3) {
            var state = first
            state.readerChoices.love(post, at: Self.start)
            for _ in 1...2 { state = judged(all, after: state) }
            #expect(state.queue == first.queue)
            let queue = judged(all, after: retired(state)).queue
            #expect(own(queue) == own(first.queue))
            #expect(Set(pictures(queue)) == Set(pictures(first.queue)))
            let shown = queue.first(where: isGiven)
            #expect(shown.map(state.readerChoices.isLoved) == true)
        }
    }

    @Test("A heart in Photos brings its picture into a finished feed, and nothing else", arguments: [
        1, 2, 3,
    ])
    func aHeartOnAToldDelivery(shown: Int) throws {
        for (size, number) in [(4, 0), (4, 3), (8, 0), (8, 6), (11, 0), (11, 10)] {
            var before = judged(outingsAndChildren(size))
            let place = try #require(before.queue.firstIndex(where: isGiven))
            let told = Array(before.queue[place].orderedAssetIDs.prefix(shown))
            before.queue[place].orderedAssetIDs = told
            let heart = "child-\(told[0].split(separator: "-")[1])-\(number)"
            let all = outingsAndChildren(size, hearts: [heart])
            for new in [[], [heart]] as [Set<String>] {
                let after = judged(all, after: before, new: new)
                #expect(Array(after.queue.prefix(before.queue.count)) == before.queue)
                #expect(after.queue.dropFirst(before.queue.count).map(\.orderedAssetIDs)
                    == (told.contains(heart) ? [] : [[heart]]))
                #expect(judged(all, after: after).queue == after.queue)
            }
            #expect(toldTwice(judged(all, after: retired(before)).queue).isEmpty)
        }
    }

    @Test("What the reader hid stays away when another picture of its delivery gets a heart")
    func aHeartBesideWhatWasHidden() throws {
        let before = judged(outingsAndChildren(8))
        let post = try #require(before.queue.first(where: isGiven))
        let day = post.orderedAssetIDs[0].split(separator: "-")[1]
        var state = before
        state.queue.removeAll { $0.id == post.id }
        state.hiddenPostIDs = [post.id]
        state.readerChoices.hide(HiddenChoice(post: post, hiddenAt: Self.start, isStory: true))
        let all = outingsAndChildren(8, hearts: ["child-\(day)-7"])
        #expect(!post.orderedAssetIDs.contains("child-\(day)-7"))
        for state in [state, retired(state)] {
            let after = judged(all, after: state).queue
            #expect(Set(after.flatMap(\.orderedAssetIDs)).isDisjoint(with: post.orderedAssetIDs))
        }
    }

    @Test("A delivery that an old post mixes with an outing is not told once more")
    func aDeliveryInAnOldMixedPost() throws {
        let all = outingsAndChildren(8)
        var before = judged(all)
        let place = try #require(before.queue.firstIndex { !isGiven($0) })
        let post = try #require(before.queue.first(where: isGiven))
        before.queue.removeAll { $0.id == post.id }
        before.queue[place].orderedAssetIDs.append(post.orderedAssetIDs[0])
        #expect(toldTwice(judged(all, after: before).queue).isEmpty)
    }

    /// An album of twelve, from morning to night of one day and with somebody in every
    /// picture, and the feed that was made of it.
    private func anAlbumInAFeed() -> (all: [AssetRecord], before: FeedState, album: [String]) {
        let album = (0..<PageSizes.album).map {
            still("child-\($0)", 1_200, 800, day: 60 + (2 + 1.8 * Double($0)) / 24)
        }
        let all = album + ownCamera
        return (all, feed(of: all), album.map(\.stableID))
    }

    /// A finished feed after these were deleted in Photos: its posts lose them, and then it
    /// is gone over once more.
    private func arranged(_ assets: [AssetRecord], without gone: Set<String>, after state: FeedState)
        -> [PostSpec] {
        let left = assets.filter { !gone.contains($0.stableID) }
        let byID = Dictionary(uniqueKeysWithValues: left.map { ($0.stableID, $0) })
        var state = state
        state.queue = state.queue.compactMap {
            $0.removing(
                gone, assets: byID, deviceTimeZone: .gmt, configuration: sureOfTheChild
            )
        }
        return arranged(left, after: state)
    }

    @Test("Whoever deletes the doubles of an album keeps its posts", arguments: [1, 3, 6])
    func aFinishedFeedAfterDoublesWereDeleted(count: Int) {
        let (all, before, album) = anAlbumInAFeed()
        let shown = Set(before.queue.flatMap(\.orderedAssetIDs))
        #expect(!shown.isDisjoint(with: album))
        // First what the feed does not show, then what it does.
        let gone = Set((album.filter { !shown.contains($0) } + album.filter(shown.contains))
            .prefix(count))
        let after = arranged(all, without: gone, after: before)
        let expected = shown.intersection(album).subtracting(gone)
        #expect(!expected.isEmpty)
        #expect(Set(after.flatMap(\.orderedAssetIDs)).isSuperset(of: expected))
        // A feed made now would not have them.
        let anew = arranged(all.filter { !gone.contains($0.stableID) })
        #expect(Set(anew.flatMap(\.orderedAssetIDs)).isDisjoint(with: album))
    }

    @Test("Five of one size that somebody saved still leave a finished feed")
    func aFinishedFeedWithAFewSaved() {
        let (all, before, album) = anAlbumInAFeed()
        let shown = before.queue.flatMap(\.orderedAssetIDs).filter(album.contains)
        let kept = Set((shown + album.filter { !shown.contains($0) }).prefix(5))
        #expect(!kept.isDisjoint(with: shown))
        let after = arranged(all, without: Set(album).subtracting(kept), after: before)
        #expect(Set(after.flatMap(\.orderedAssetIDs)).isDisjoint(with: album))
    }

    /// Two lots of one day with seven hours between them, the church and the party.
    private func twoLots(_ first: Int, _ second: Int) -> [AssetRecord] {
        (0..<first + second).map {
            still(
                "child-\($0)", 1_200, 800,
                day: 60 + (2 + 0.2 * Double($0) + ($0 < first ? 0 : 7)) / 24
            )
        }
    }

    @Test("A finished feed keeps an album with a long pause in it", arguments: [
        [5, 7], [7, 5], [6, 6], [1, 11],
    ])
    func aFinishedFeedWithALongPause(lots: [Int]) {
        let album = twoLots(lots[0], lots[1])
        func post(_ id: String, _ assets: ArraySlice<AssetRecord>) -> PostSpec {
            PostSpec(
                id: id, archetype: assets.count == 1 ? .heroShot : .photoDump,
                orderedAssetIDs: assets.map(\.stableID), cropRects: [:], headline: "Lisbon",
                subhead: "", trackID: "track", seed: 1,
                provenance: PostProvenance(
                    lens: .outing, clusterID: "c-\(id)", candidateID: "k-\(id)"
                ),
                cohesionScore: 1
            )
        }
        let queue = [post("day", album.prefix(lots[0])), post("night", album.suffix(lots[1]))]
        func left(_ assets: [AssetRecord]) -> [PostSpec] {
            PageSizes.removed(
                from: queue, assets: assets, signals: [:], choices: ReaderChoices(),
                deviceTimeZone: .gmt, configuration: TuningConfiguration()
            )
        }
        #expect(left(album) == queue)
        // Five saved off pages at two times of a day are still no album.
        let few = Array(album.prefix(min(lots[0], 4)) + album.suffix(5 - min(lots[0], 4)))
        #expect(few.count == 5)
        #expect(Set(left(few).flatMap(\.orderedAssetIDs)).isDisjoint(with: few.map(\.stableID)))
    }

    @Test("Both lots of a day are seen when only a part of a library is arranged")
    func twoLotsInALargeLibrary() throws {
        let album = twoLots(5, 7)
        let camera = (0..<400).map {
            still("camera-\($0)", 4_032, 3_024, header: true, day: 100 + Double($0))
        }
        let part = try #require(Surroundings.of(
            ["camera-399"], shown: ["child-0"], in: album + camera, reach: 20
        ))
        #expect(part.isSuperset(of: album.map(\.stableID)))
    }

    @Test("What is left of an album is seen whole when only a part of a library is arranged")
    func whatIsLeftOfAnAlbumInALargeLibrary() throws {
        let album = (0..<7).map { still("photo-\($0)", 1_200, 800) }
        let camera = (0..<400).map {
            still("camera-\($0)", 4_032, 3_024, header: true, day: 10 + Double($0))
        }
        let part = try #require(Surroundings.of(
            ["camera-399"], shown: ["photo-3"], in: album + camera, reach: 20
        ))
        #expect(part.isSuperset(of: album.map(\.stableID)))
    }

    @Test("An album is still one when only a part of a large library is arranged")
    func anAlbumInALargeLibrary() throws {
        let album = (0..<20).map { still("photo-\($0)", 1_200, 800) }
        let camera = (0..<400).map {
            still("camera-\($0)", 4_032, 3_024, header: true, day: 10 + Double($0))
        }
        let part = try #require(Surroundings.of(
            ["camera-399"], shown: ["photo-3", "photo-9"], in: album + camera, reach: 20
        ))
        #expect(part.count < camera.count)
        #expect(PageSizes.saved(among: album.filter { part.contains($0.stableID) }).isEmpty)
    }

    @Test("The first posts are not looked for among them")
    func theyWaitTheirTurn() {
        let pages = (0..<20).map { still("page-\($0)", 1_200, 675, header: nil, day: Double($0) / 240) }
        let camera = (0..<12).map {
            still("camera-\($0)", 4_032, 3_024, header: nil, place: true, day: 14 + Double($0) / 240)
        }
        let first = OpeningScanPlan.order(assets: pages + camera, limit: 12)
        #expect(first.allSatisfy { $0.hasPrefix("camera") })
    }

    @Test("An album is looked at in its turn, and what was saved one by one after everything", arguments: [
        true, false,
    ])
    func anAlbumHasItsTurn(placed: Bool) {
        // Nobody has read a header yet.
        func album(_ width: Int, _ height: Int) -> [AssetRecord] {
            (0..<20).map {
                still("album-\($0)", width, height, header: nil, day: 40 + Double($0) / 100)
            }
        }
        let pages = (0..<30).map { still("page-\($0)", 1_200, 800, header: nil, day: Double($0)) }
        let camera = (0..<60).map {
            still(
                "camera-\($0)", 4_032, 3_024, header: nil, place: placed,
                day: 50 + Double($0 / 5) + Double($0 % 5) / 100
            )
        }
        let order = OpeningScanPlan.order(assets: pages + album(1_200, 800) + camera, limit: 500)
        #expect(order.count == 110)
        #expect(order.suffix(30).allSatisfy { $0.hasPrefix("page") })
        // Exactly as if the photographer had used another size.
        let other = OpeningScanPlan.order(assets: pages + album(1_600, 1_067) + camera, limit: 500)
        #expect(order == other)
    }
}
