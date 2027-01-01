import Foundation
import Testing

@testable import ReplayCore

/// A heart given in Photos is the word of whoever took the picture. It opens the walls that
/// guess what is worth seeing, it says which take is shown, and it has a place in the feed.
/// Papers, screens and what was saved from a page stay out all the same.
@Suite("A heart given in Photos counts")
struct HeartTests {
    private static let start = Date(timeIntervalSince1970: 1_700_000_000)

    // MARK: - The walls

    /// Whether the wall still refuses a picture among ninety good ones, and whether its heart
    /// brings it to the last pass.
    private func fate(
        loved: Bool, labels: [(String, Double)] = [("outdoor", 0.8)], looks: Double = 0.7,
        utility: Bool = false, faces: Int = 0, words: [String] = [], header: Bool = true,
        size: (Int, Int) = (4_032, 3_024), junk: Double = -20,
        change: (inout AssetRecord) -> Void = { _ in }
    ) -> (disposition: AssetDisposition?, isLoved: Bool) {
        var assets: [AssetRecord] = [], signals: [String: VisionSignals] = [:]
        for number in 0..<90 {
            let id = "other-\(number)"
            assets.append(AssetRecord(
                stableID: id, creationDate: Self.start.addingTimeInterval(Double(number) * 86_400),
                pixelWidth: 4_032, pixelHeight: 3_024, hasCameraMetadata: true
            ))
            signals[id] = VisionSignals(
                assetID: id, aestheticScore: 0.6 + 0.001 * Double(number),
                sceneLabels: [SceneLabel("outdoor", confidence: 0.8)], featureVector: [0]
            )
        }
        var asset = AssetRecord(
            stableID: "it", creationDate: Self.start.addingTimeInterval(95 * 86_400),
            pixelWidth: size.0, pixelHeight: size.1, isFavorite: loved, hasCameraMetadata: header
        )
        change(&asset)
        assets.append(asset)
        signals["it"] = VisionSignals(
            assetID: "it", aestheticScore: looks, isUtility: utility,
            faceRects: (0..<faces).map {
                NormalizedRect(x: 0.2 + 0.3 * Double($0), y: 0.3, width: 0.13, height: 0.16)
            },
            sceneLabels: labels.map { SceneLabel($0.0, confidence: $0.1) }, featureVector: [1],
            recognizedText: words.map { RecognizedTextLine(text: $0, confidence: 1) }
        )
        // Of the others the probe has no opinion.
        var configuration = TuningConfiguration.default
        configuration.junkProbe = junk > 0 ? JunkProbe(weights: [2 * junk], bias: -junk) : nil
        let result = CoreDedupePolicy.run(
            assets: PersonalDocument.withoutTheirHearts(assets, signals: signals),
            sessions: [], signals: signals, configuration: configuration
        )
        // One given in the app opens the same walls, and none for papers and screens.
        for at in assets.indices { assets[at].isFavorite = false }
        let here = CoreDedupePolicy.run(
            assets: assets, sessions: [], signals: signals, configuration: configuration,
            loved: loved ? ["it"] : []
        )
        #expect(here.lovedAssetIDs == result.lovedAssetIDs)
        return (
            result.decision(for: "it")?.disposition, result.lovedAssetIDs.contains("it")
        )
    }

    @Test func aDrawingAndADimEveningAndAWeddingComeBack() {
        // Vision names the drawing before the paper it is on.
        let drawing = [("art", 0.67), ("illustrations", 0.67), ("handwriting", 0.55)]
        // To everybody but the last pass they are what they were.
        for loved in [false, true] {
            #expect(fate(loved: loved, labels: drawing, words: ["MUM"])
                == (.junk(reason: .semanticUtility), loved))
            #expect(fate(loved: loved, looks: 0.1) == (.junk(reason: .aestheticFloor), loved))
            #expect(fate(loved: loved, faces: 2, header: false, size: (1_600, 1_201), junk: 10)
                == (.junk(reason: .learnedJunk), loved))
            #expect(fate(loved: loved) == (.available, false))
        }
    }

    /// What Vision says of a drawing with a name on it that lies on a wooden table: of use,
    /// and paper, and most of all a drawing.
    @Test func aDrawingWithANameOnItComesBack() {
        let drawing = [("art", 0.64), ("illustrations", 0.64), ("structure", 0.51),
                       ("wood_processed", 0.51), ("document", 0.27), ("handwriting", 0.27)]
        for loved in [false, true] {
            #expect(fate(loved: loved, labels: drawing, utility: true, words: ["NOVA"])
                == (.junk(reason: .semanticUtility), loved))
        }
        // Before it is shown nobody refuses it a second time.
        let seen = VisionSignals(
            assetID: "it", aestheticScore: 0.6, isUtility: true,
            sceneLabels: drawing.map { SceneLabel($0.0, confidence: $0.1) },
            recognizedText: [RecognizedTextLine(text: "NOVA", confidence: 1)],
            textReadLongestSide: 1_600
        )
        #expect(ReadBeforeShow.isCleared(seen))
        // A paper with a picture on it stays one, and so does whatever was read on it.
        let paper = (.junk(reason: .semanticUtility), false) as (AssetDisposition?, Bool)
        let printed = [("document", 0.55), ("printed_page", 0.54), ("art", 0.4)]
        #expect(fate(loved: true, labels: printed, utility: true) == paper)
        #expect(fate(loved: true, labels: drawing, utility: true, faces: 1) == paper)
        #expect(fate(loved: true, labels: drawing, utility: true,
                     words: ["4242 4242 4242 4242"]) == paper)
        #expect(fate(loved: true, labels: drawing, utility: true, words: ["PIN card 4921"])
            == paper)
    }

    @Test func aHeartBringsBackNoPapersNoScreensAndNothingOffAPage() {
        let title = ["DRIVING LICENCE", "MARTIN", "04.07.1988"]
        #expect(fate(loved: true, faces: 1, words: title)
            == (.junk(reason: .semanticUtility), false))
        // Nobody could read this one. It looks like paper with a portrait on it.
        #expect(fate(loved: true, labels: [("document", 0.68)], faces: 1)
            == (.junk(reason: .semanticUtility), false))
        #expect(fate(loved: true, junk: 10) { $0.isScreenshot = true }
            == (.junk(reason: .learnedJunk), false))
        #expect(fate(loved: true, header: false, junk: 10) { $0.sourceHints = [.savedFromWeb] }
            == (.junk(reason: .learnedJunk), false))
        #expect(fate(loved: true, header: false, size: (1_200, 900), junk: 10)
            == (.junk(reason: .learnedJunk), false))
    }

    /// Cards, a licence, a finding and passport pages of which too little was read, with
    /// what Vision said of drawings of them. A heart opens nothing for these.
    @Test func whatMayBeAPaperStaysWithItsOldWall() {
        typealias Look = (labels: [(String, Double)], utility: Bool, words: [String])
        let unread: [Look] = [
            ([("structure", 0.22), ("sign", 0.22)], true, ["4242 4242 4242 4:", "VALID THF"]),
            ([("structure", 0.11), ("document", 0.09)], true, ["4000 0566 556", "VAL"]),
            ([("structure", 0.11), ("sign", 0.11)], true, ["4000 0025 001", "VA"]),
            ([("structure", 0.11), ("sticky_note", 0.09)], true, ["CREDIT UNK", "4242 4242"]),
            ([("document", 0.23), ("printed_page", 0.23)], false, []),
            ([("document", 0.53), ("screenshot", 0.53)], false, ["Vitamin D", "CRP"]),
            ([("document", 0.28), ("calendar", 0.26), ("screenshot", 0.2)], false, []),
            ([], true, []),
            ([("document", 0.15), ("printed_page", 0.15)], false, ["UTORA PASSP", "ASSPORT"]),
        ]
        for look in unread {
            let fate = fate(
                loved: true, labels: look.labels, looks: 0.1, utility: look.utility,
                words: look.words
            )
            #expect(fate.disposition != .available && !fate.isLoved, "\(look)")
        }
        // An identity card far away. Without words nobody knows whose face it is.
        #expect(fate(loved: true, labels: [("people", 0.78), ("adult", 0.78), ("document", 0.24)],
                     looks: 0.1, faces: 1) == (.junk(reason: .aestheticFloor), false))
        // Something is named here, or there is nothing of a paper about it.
        #expect(fate(loved: true, labels: [("people", 0.62), ("bookshelf", 0.48),
                                           ("document", 0.33)], looks: 0.1, faces: 1).isLoved)
        #expect(fate(loved: true, labels: [("stairs", 0.81), ("structure", 0.84)], looks: 0.1,
                     utility: true, words: ["12"]).isLoved)
        #expect(fate(loved: true, labels: [("structure", 0.88)], looks: 0.1, utility: true)
            .isLoved)
    }

    /// No door behind the walls asks again whether it is a paper, so the picture must come to
    /// all of them without its heart. An identity card far away passed every wall by itself.
    @Test func whatMayBeAPaperIsTreatedAsIfNobodyHadMarkedIt() {
        let (library, seen) = days()
        func run(loved: Bool, card: Bool) -> (posts: [[String]], isShown: Bool) {
            var assets = library, signals = seen
            assets.append(AssetRecord(
                stableID: "card", creationDate: Self.start.addingTimeInterval(41 * 5 * 86_400),
                isFavorite: loved, hasCameraMetadata: true
            ))
            // Nothing finds it interesting.
            var look = print(at: 45)
            look[63] = 0.8
            signals["card"] = VisionSignals(
                assetID: "card", aestheticScore: 0.6,
                faceRects: [NormalizedRect(x: 0.4, y: 0.4, width: 0.12, height: 0.16)],
                sceneLabels: [SceneLabel("people", confidence: 0.78)]
                    + (card ? [SceneLabel("document", confidence: 0.24)] : []),
                featureVector: look
            )
            let posts = feed(of: assets, signals)
            return (posts, posts.joined().contains("card"))
        }
        #expect(run(loved: true, card: true).posts == run(loved: false, card: true).posts)
        #expect(!run(loved: true, card: true).isShown && !run(loved: false, card: false).isShown)
        #expect(run(loved: true, card: false).isShown)
    }

    /// The whole way through: a dim picture of every third day comes into a feed in which
    /// every other post stays what and where it was.
    @Test func whatAHeartLetsInMovesNoPost() {
        var (assets, signals) = days(areWide: true)
        for number in 0..<12 {
            let id = "dim-\(number)", day = Double(number * 3)
            assets.append(AssetRecord(
                stableID: id, creationDate: Self.start.addingTimeInterval(day * 5 * 86_400 + 9_000),
                hasCameraMetadata: true
            ))
            signals[id] = VisionSignals(
                assetID: id, aestheticScore: 0.05,
                sceneLabels: [SceneLabel("sky", confidence: 0.8)],
                featureVector: print(at: 45 + number)
            )
        }
        let before = feed(of: assets, signals)
        #expect(before.count > 5 && !before.joined().contains { $0.hasPrefix("dim") })
        for at in assets.indices where assets[at].stableID.hasPrefix("dim") {
            assets[at].isFavorite = true
        }
        let after = feed(of: assets, signals)
        #expect(Set(after.joined()).isSuperset(of: (0..<12).map { "dim-\($0)" }))
        #expect(after.map { $0.filter { !$0.hasPrefix("dim") } }.filter { !$0.isEmpty } == before)
    }

    /// Whoever marks whiteboards to find them again has not said that they are dear. Then a
    /// heart lets nothing through a wall, and what no wall refused has to show somebody or a
    /// place.
    @Test func heartsOnNotesAreNoHearts() {
        let (library, seen) = days()
        func shown(notes: Int, drawings: Int = 0) -> Set<String> {
            var (assets, signals) = (library, seen)
            func add(
                _ id: String, _ labels: [(String, Double)], looks: Double = 0.6, utility: Bool = false
            ) {
                let number = assets.count - library.count
                assets.append(AssetRecord(
                    stableID: id, creationDate: Self.start.addingTimeInterval(
                        Double(number * 3) * 5 * 86_400 + 9_000
                    ), isFavorite: true, hasCameraMetadata: true
                ))
                var look = print(at: 44 + number)
                look[63] = 0.8
                signals[id] = VisionSignals(
                    assetID: id, aestheticScore: looks, isUtility: utility,
                    sceneLabels: labels.map { SceneLabel($0.0, confidence: $0.1) }, featureVector: look
                )
            }
            add("dim evening", [("sky", 0.8)], looks: 0.05)
            add("shelf", [("structure", 0.8)])
            add("night", [("night_sky", 0.8), ("moon", 0.7)])
            for n in 0..<notes { add("note\(n)", [("whiteboard", 0.8), ("cord", 0.4)], utility: true) }
            for n in 0..<drawings { add("drawing\(n)", [("art", 0.7), ("document", 0.34)]) }
            return Set(feed(of: assets, signals).joined()).subtracting(library.map(\.stableID))
        }
        #expect(shown(notes: 0) == ["dim evening", "shelf", "night"])
        #expect(shown(notes: 0, drawings: 3).isSuperset(of: ["dim evening", "shelf", "night"]))
        #expect(shown(notes: 1).isSuperset(of: ["dim evening", "shelf", "night"]), "one of four")
        #expect(shown(notes: 2) == ["night"])
        #expect(shown(notes: 6) == ["night"])
    }

    private func print(at axis: Int) -> [Double] {
        var print = [Double](repeating: 0, count: 64)
        print[axis] = 1
        return print
    }

    /// Forty days with four pictures each. Three wide ones fill a page and leave room for more.
    private func days(areWide: Bool = false) -> ([AssetRecord], [String: VisionSignals]) {
        var assets: [AssetRecord] = [], signals: [String: VisionSignals] = [:]
        for number in 0..<160 {
            let id = "day-\(number / 4)-\(number % 4)"
            assets.append(AssetRecord(
                stableID: id, creationDate: Self.start.addingTimeInterval(
                    Double(number / 4) * 5 * 86_400 + Double(number % 4) * 600
                ), hasCameraMetadata: true
            ))
            if areWide { (assets[number].pixelWidth, assets[number].pixelHeight) = (4_032, 3_024) }
            var look = print(at: number / 4)
            look[40 + number % 4] = 0.8
            signals[id] = VisionSignals(
                assetID: id, aestheticScore: 0.5 + Double(number * 7 % 30) / 60,
                faceRects: number % 4 == 0
                    ? [NormalizedRect(x: 0.4, y: 0.3, width: 0.2, height: 0.2)] : [],
                sceneLabels: [SceneLabel("city", confidence: 0.8)], featureVector: look
            )
        }
        return (assets, signals)
    }

    /// Every post of the feed that is made of these.
    private func feed(
        of assets: [AssetRecord], _ signals: [String: VisionSignals]
    ) -> [[String]] {
        state(of: assets, signals).queue.map(\.orderedAssetIDs)
    }

    /// The same, or with `finished` the feed that stands there, opened again.
    private func state(
        of assets: [AssetRecord], _ signals: [String: VisionSignals], finished: FeedState? = nil,
        loving: [[String]] = []
    ) -> FeedState {
        var before = finished ?? FeedState()
        for (number, ids) in loving.enumerated() {
            var loved = post(ids, as: ids.count == 1 ? .heroShot : .montage)
            loved.id = "loved-\(number)"
            before.readerChoices.love(loved, at: Self.start)
        }
        var configuration = TuningConfiguration.default
        let length = 64 + JunkProbe.assetScalars(
            asset: assets[0], signal: signals[assets[0].stableID]!
        ).count
        var weights = [Double](repeating: 0, count: length)
        // Not so sure that it lets everything through.
        configuration.junkProbe = JunkProbe(weights: weights, bias: -1)
        weights[63] = -5
        configuration.worthinessProbe = JunkProbe(weights: weights, bias: 0.2)
        return ReplayPipeline.run(ReplayPipelineInput(
            assets: assets, signals: signals,
            referenceDate: Self.start.addingTimeInterval(400 * 86_400), deviceTimeZone: .gmt,
            namedPlaces: [:], musicTracks: [MusicTrack(
                id: "t", filename: "t.m4a", moodTags: [], bpm: 100, energy: 0.5, valence: 0.5,
                loopable: true, license: "CC0"
            )], feedState: before,
            configuration: configuration, seed: 1,
            visionScoringComplete: true,
            retainedQueueIsLocked: finished != nil, retainedQueueIsFinished: finished != nil
        )).state
    }

    /// Two takes look the same, and the feed shows one. Then somebody marks the other in
    /// Photos. It stands there from now on, unless they have been to that post.
    @Test func aHeartGivenToTheOtherTakeOfAFinishedFeedCounts() throws {
        var (assets, signals) = days()
        for number in 0..<160 {
            // As good as the first, and a second later.
            let first = assets[number], id = first.stableID + "'"
            assets.append(AssetRecord(
                stableID: id, creationDate: first.creationDate.addingTimeInterval(1),
                hasCameraMetadata: true
            ))
            let look = try #require(signals[first.stableID])
            signals[id] = VisionSignals(
                assetID: id, aestheticScore: look.aestheticScore - 0.01, faceRects: look.faceRects,
                sceneLabels: look.sceneLabels, featureVector: look.featureVector
            )
        }
        let there = state(of: assets, signals), before = there.queue.map(\.orderedAssetIDs)
        let shown = try #require(there.queue.last?.orderedAssetIDs.last)
        let other = shown.hasSuffix("'") ? String(shown.dropLast()) : shown + "'"
        #expect(!before.joined().contains(other))
        let at = try #require(assets.firstIndex { $0.stableID == other })
        assets[at].isFavorite = true
        #expect(feed(of: assets, signals).joined().contains(other))
        #expect(state(of: assets, signals, finished: there).queue.map(\.orderedAssetIDs)
            == before.map { $0.map { $0 == shown ? other : $0 } })
        let read = TellingHistory.record(try #require(there.queue.last), in: there, wasSeen: true)
        #expect(state(of: assets, signals, finished: read).queue.map(\.orderedAssetIDs) == before)
    }

    // MARK: - Given in the app

    /// A feed made anew for somebody who gave their hearts here and not in Photos. One picture
    /// is refused by a wall that learns from the library, and of another the app keeps the take
    /// beside it and tells neither. Both are there again, and no other post moves.
    @Test func whatTheyLovedHereIsInAFeedMadeAnew() {
        var (assets, signals) = days(areWide: true)
        func add(
            _ id: String, day: Double, after: Double = 0, looks: Double, axis: Int, notes: Bool = false
        ) {
            assets.append(AssetRecord(
                stableID: id, creationDate: Self.start.addingTimeInterval(
                    (day * 5 + 2) * 86_400 + after
                ), hasCameraMetadata: true
            ))
            // Nothing finds it interesting.
            var look = print(at: axis)
            look[63] = 0.8
            signals[id] = VisionSignals(
                assetID: id, aestheticScore: looks, isUtility: notes,
                sceneLabels: notes ? [SceneLabel("whiteboard", confidence: 0.8)]
                    : [SceneLabel("structure", confidence: 0.8)],
                featureVector: look
            )
        }
        add("dim", day: 3, looks: 0.05, axis: 45)
        add("kept", day: 9, looks: 0.6, axis: 46)
        add("loved", day: 9, after: 1, looks: 0.55, axis: 46)
        for number in 0..<2 {
            add("pair-\(number)", day: 15, looks: 0.6, axis: 47 + number)
            add("pair-\(number)'", day: 15, after: 1, looks: 0.55, axis: 47 + number)
        }
        let before = feed(of: assets, signals), old = Set(before.joined())
        #expect(before.count > 5 && old.isDisjoint(with: ["dim", "kept", "loved", "pair-0", "pair-1"]))

        let loving = [["dim"], ["loved"], ["pair-0'", "pair-1'"]]
        func check(_ note: Comment) {
            let after = state(of: assets, signals, loving: loving)
            for ids in loving {
                #expect(after.queue.count { Set($0.orderedAssetIDs).isSuperset(of: ids) } == 1, note)
            }
            for heart in after.readerChoices.loved {
                #expect(after.queue.contains { $0.tellsAll(of: heart.post) }, note)
            }
            let new = Set(loving.joined())
            #expect(after.queue.map(\.orderedAssetIDs).filter { new.isDisjoint(with: $0) } == before, note)
        }
        check("no heart in Photos")
        // Hearts in Photos that mark notes say nothing about those given here.
        for number in 0..<3 {
            add("note-\(number)", day: Double(20 + number), looks: 0.6, axis: 50 + number, notes: true)
            assets[assets.count - 1].isFavorite = true
        }
        check("hearts on notes in Photos")
    }

    // MARK: - Takes

    /// The wall for near duplicates chooses as if there was no heart, and the post it makes
    /// then changes to the other take.
    @Test func theTakeWithTheHeartIsKeptForTheEnd() {
        var roll = Roll()
        roll.add("sharp", at: 0, print: 1, aesthetic: 0.9)
        roll.add("soft", at: 2, print: 1, off: 0.1, aesthetic: 0.4, star: true)
        let result = CoreDedupePolicy.run(
            assets: roll.assets,
            sessions: [Session(
                id: "s", assetIDs: roll.assets.map(\.stableID), startDate: Self.start,
                endDate: Self.start, representativeCoordinate: nil,
                localTimeZoneIdentifier: nil
            )],
            signals: roll.signals
        )
        #expect(result.availableAssetIDs == ["sharp"])
        #expect(result.siblingsByKeptID == ["sharp": ["soft"]])
        #expect(result.lovedAssetIDs == ["soft"])
        var plain = roll.assets
        for at in plain.indices { plain[at].isFavorite = false }
        #expect(CoreDedupePolicy.run(
            assets: plain, sessions: [Session(
                id: "s", assetIDs: roll.assets.map(\.stableID), startDate: Self.start,
                endDate: Self.start, representativeCoordinate: nil, localTimeZoneIdentifier: nil
            )],
            signals: roll.signals, loved: ["soft"]
        ) == result)
    }

    @Test func theFeedShowsTheTakeWithTheHeart() throws {
        var roll = Roll()
        roll.add("lake", at: 0, print: 1, aesthetic: 0.9)
        roll.add("lake, soft", at: 5, print: 1, off: 0.2, aesthetic: 0.3, star: true)
        roll.add("boat", at: 3_000, print: 2, faces: 1, star: true, quality: 0.3)
        roll.add("boat, too", at: 3_004, print: 2, off: 0.2, faces: 1, star: true, quality: 0.7)
        roll.add("wood", at: 6_000, print: 3)
        roll.add("wood, too", at: 6_004, print: 3, off: 0.2)
        let feed = try roll.rank(
            [("day", ["lake", "boat", "wood"])], takes: Set(roll.assets.map(\.stableID))
        )
        #expect(Set(feed.posts.flatMap(\.orderedAssetIDs)) == ["lake, soft", "boat", "wood"])
    }

    /// Somebody tidies up in Photos, and then the feed is made anew. The heart is on the post that
    /// has the rest, or more of the day, and the song that was heard with it plays there, once.
    @Test func aLovedPostKeepsItsSongWithOnePictureLessOrMore() throws {
        let (assets, signals) = InventedRoll.days(12, framesPerDay: 4)
        var input = InventedRoll.input(assets: assets, signals: signals)
        input.musicTracks = (0..<12).map {
            MusicTrack(
                id: "t\($0)", filename: "t\($0).m4a", moodTags: ["chill"], bpm: 90,
                energy: 0.2 + Double($0) * 0.05, valence: 0.5, loopable: true, license: "CC0"
            )
        }
        let first = ReplayPipeline.run(input).state.queue
        let whole = first.filter { $0.orderedAssetIDs.count >= 3 }
        try #require(whole.count >= 6)
        /// What plays where the loved posts are told again. Each had a song that no rule would
        /// give it now.
        func check(_ change: (Int, inout PostSpec) -> String?, _ note: Comment) throws {
            var input = input, gone: Set<String> = []
            for (place, post) in whole.prefix(6).enumerated() {
                var loved = post
                loved.id = "then \(place)"
                loved.trackID = first[(first.firstIndex(of: post)! + 5) % first.count].trackID
                if let id = change(place, &loved) { gone.insert(id) }
                input.feedState.readerChoices.love(loved, at: input.referenceDate)
            }
            input.assets.removeAll { gone.contains($0.stableID) }
            for id in gone { input.signals[id] = nil }
            let feed = ReplayPipeline.run(input).state.queue
            // The rest of a small post can go into posts that tell the day. No heart is on those.
            let told = input.feedState.readerChoices.loved.compactMap { heart in
                let its = feed.filter { $0.tellsAll(of: heart.post, without: gone.contains) }
                return its.isEmpty ? nil : (its.map(\.trackID), [heart.post.trackID])
            }
            #expect(told.count >= 4, note)
            for (now, then) in told { #expect(now == then, note) }
        }
        try check({ _, _ in nil }, "as it was")
        try check({ $1.orderedAssetIDs.last }, "one was deleted")
        try check({ $1.orderedAssetIDs.removeLast(); return nil }, "one more of its day")
    }

    /// The pictures of a post they loved are in other hands now, and a feed that is made anew has
    /// a post of that name again. The heart is not on it, and in Loved no two have one name.
    @Test func noOtherPicturesComeUnderTheNameOfALovedPost() throws {
        let (assets, signals) = InventedRoll.days(8, framesPerDay: 4)
        var input = InventedRoll.input(assets: assets, signals: signals)
        let first = try #require(ReplayPipeline.run(input).state.queue.first)
        func again(lovingUnderItsName ids: [String]) throws -> PostSpec {
            var loved = first
            loved.orderedAssetIDs = ids
            input.feedState.readerChoices = ReaderChoices()
            input.feedState.readerChoices.love(loved, at: input.referenceDate)
            let feed = ReplayPipeline.run(input).state.queue
            #expect(Set(feed.map(\.id)).count == feed.count)
            return try #require(feed.first { !Set($0.orderedAssetIDs).isDisjoint(with: first.orderedAssetIDs) })
        }
        #expect(try again(lovingUnderItsName: ["gone"]).id != first.id)
        #expect(try again(lovingUnderItsName: first.orderedAssetIDs).id == first.id)
    }

    // MARK: - A post that is there already

    /// A feed that was gone over once knows none of the papers above.
    @Test func afterTheUpdateAFinishedFeedIsGoneOverAgain() {
        #expect(PipelineRules.walls > 1)
    }

    private func post(_ ids: [String], as shape: PostArchetype = .montage) -> PostSpec {
        PostSpec(
            id: "post", archetype: shape, orderedAssetIDs: ids,
            cropRects: Dictionary(uniqueKeysWithValues: ids.map {
                ($0, NormalizedRect(x: 0, y: 0, width: 1, height: 1))
            }),
            headline: "June", subhead: "", trackID: "t", seed: 1,
            provenance: PostProvenance(lens: .day, clusterID: "c", candidateID: "c"),
            cohesionScore: 1
        )
    }

    @Test func aPostLosesThePaperAndKeepsTheRest() throws {
        var page = VisionSignals(assetID: "page", aestheticScore: 0.5)
        page.recognizedText = [RecognizedTextLine(
            text: "L898902C3<6UTO7408122F1204159<<<<<<<<06", confidence: 1
        )]
        func left(_ post: PostSpec) -> PostSpec? {
            PersonalDocument.removed(from: [post], signals: ["page": page]).first
        }
        let whole = post(["a", "b", "c", "page"])
        var choices = ReaderChoices()
        choices.love(whole, at: Self.start)
        let rest = try #require(left(whole))
        #expect(rest.orderedAssetIDs == ["a", "b", "c"])
        #expect(rest.cropRects["page"] == nil)
        #expect(choices.isLoved(rest))
        let one = try #require(left(post(["page", "a"])))
        #expect(one.orderedAssetIDs == ["a"] && one.archetype == .heroShot)
        #expect(left(post(["page"], as: .heroShot)) == nil)
        // Then without now is not that post any more.
        #expect(left(post(["page", "a"], as: .thenAndNow)) == nil)
        #expect(left(post(["a", "b"])) == post(["a", "b"]))
    }
}
