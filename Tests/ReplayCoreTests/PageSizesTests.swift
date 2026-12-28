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
