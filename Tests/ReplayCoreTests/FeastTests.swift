import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import ReplayCore

/// A day carries the name of a feast only when somebody kept it, and a date only when
/// the camera knew it.
@Suite struct FeastTests {
    /// Eight ordinary days, and one more that a test decides about.
    private struct Library {
        var assets: [AssetRecord]
        var signals: [String: VisionSignals]
        let day: Set<String>

        /// - Parameter shown: what the reader of pictures saw on the pictures of the day.
        init(_ date: String, shown: String? = nil, sure: Double = 0.9, zoneless: Bool = false) {
            (assets, signals) = InventedRoll.days(9, framesPerDay: 6)
            // Away from every feast, whatever day the test asks about.
            for at in assets.indices { assets[at].creationDate -= 200 * 86_400 }
            let start = ISO8601DateFormatter().date(from: date)!
            day = Set((0..<6).map { "roll-4-\($0)" })
            for shot in 0..<6 {
                let at = 24 + shot
                assets[at].creationDate = start.addingTimeInterval(Double(shot) * 600)
                if zoneless {
                    assets[at].coordinate = nil
                    assets[at].timeZoneIdentifier = nil
                }
                signals[assets[at].stableID]?.aestheticScore = 0.9
                if let shown {
                    signals[assets[at].stableID]?.sceneLabels
                        .append(SceneLabel(shown, confidence: sure))
                }
            }
        }

        /// The first ordinary day, moved and given something to show.
        mutating func also(
            _ date: String, shows label: String, sure: Double = 0.9,
            as change: (inout AssetRecord) -> Void = { _ in }
        ) {
            for shot in 0..<6 {
                assets[shot].creationDate = ISO8601DateFormatter().date(from: date)!
                    .addingTimeInterval(Double(shot) * 600)
                signals[assets[shot].stableID]?.sceneLabels.append(SceneLabel(label, confidence: sure))
                change(&assets[shot])
            }
        }

        /// Six different pictures, so that one post tells them all.
        mutating func varied() {
            for shot in 0..<6 {
                signals["roll-4-\(shot)"]?.featureVector = (0..<16).map { $0 == shot ? 1 : 0 }
            }
        }

        func feed(_ zone: TimeZone = .gmt, after state: FeedState = FeedState()) -> [PostSpec] {
            var input = InventedRoll.input(assets: assets, signals: signals)
            input.deviceTimeZone = zone
            input.feedState = state
            input.retainedQueueIsLocked = !state.queue.isEmpty
            input.retainedQueueIsFinished = !state.queue.isEmpty
            return ReplayPipeline.run(input).state.queue
        }

        func posts(_ zone: TimeZone = .gmt) -> [PostSpec] {
            feed(zone).filter { !day.isDisjoint(with: $0.orderedAssetIDs) }
        }

        /// What the posts of that day are headed with.
        func said(_ zone: TimeZone = .gmt) -> Set<String> { Set(posts(zone).map(\.headline)) }
    }

    @Test func anOrdinaryDayHasADate() {
        #expect(Library("2024-02-14T12:00:00Z").said() == ["February 14, 2024"])
        #expect(Library("2023-10-31T12:00:00Z").said() == ["October 31, 2023"])
        #expect(Library("2023-12-25T12:00:00Z").said() == ["December 25, 2023"])
        #expect(Library("2023-12-31T08:00:00Z").said() == ["December 31, 2023"])
    }

    @Test func aFeastSomebodyKeptHasItsName() {
        #expect(Library("2024-02-14T12:00:00Z", shown: "bouquet").said() == ["Valentine's Day 2024"])
        #expect(Library("2023-10-31T12:00:00Z", shown: "costume").said() == ["Halloween 2023"])
        #expect(Library("2023-12-24T12:00:00Z", shown: "christmas_tree").said() == ["Christmas 2023"])
        #expect(Library("2023-12-31T18:00:00Z").said() == ["New Year's Eve 2023"])
        #expect(Library("2023-12-31T08:00:00Z", shown: "sparkler").said() == ["New Year's Eve 2023"])
        #expect(Library("2024-01-01T12:00:00Z").said() == ["New Year's Day 2024"])
        // A guess is not a sign, and neither is the sign of another day.
        #expect(Library("2023-10-31T12:00:00Z", shown: "costume", sure: 0.4).said() == ["October 31, 2023"])
        #expect(Library("2023-10-31T12:00:00Z", shown: "bouquet").said() == ["October 31, 2023"])
    }

    /// The soup on Christmas Eve shows no tree. The library of somebody who has one does.
    @Test func aLibraryKeepsChristmasOrDoesNot() {
        var library = Library("2023-12-24T12:00:00Z")
        library.also("2021-12-18T12:00:00Z", shows: "christmas_tree")
        #expect(library.said() == ["Christmas 2023"])

        // A tree in June is a tree, and a card somebody sent is their Christmas.
        library = Library("2023-12-24T12:00:00Z")
        library.also("2021-06-18T12:00:00Z", shows: "christmas_tree")
        #expect(library.said() == ["December 24, 2023"])
        library = Library("2023-12-24T12:00:00Z")
        library.also("2021-12-18T12:00:00Z", shows: "christmas_tree") {
            $0.hasCameraMetadata = false
            $0.sourceHints = [.shared]
        }
        #expect(library.said() == ["December 24, 2023"])
        library = Library("2023-12-24T12:00:00Z")
        library.also("2021-12-18T12:00:00Z", shows: "christmas_tree") { $0.isScreenshot = true }
        #expect(library.said() == ["December 24, 2023"])
    }

    /// Five takes of the tree, and a last one on which it is hard to see. One of them is left
    /// when the repeats are dropped, and it need not be the clear one.
    @Test func theTreeIsLookedForAmongTheRepeatsToo() {
        func said(_ change: (inout Library) -> Void = { _ in }) -> Set<String> {
            var library = Library("2023-12-24T12:00:00Z")
            library.also("2021-12-18T12:00:00Z", shows: "christmas_tree")
            for shot in 0..<6 {
                let id = "roll-0-\(shot)"
                library.assets[shot].creationDate = ISO8601DateFormatter()
                    .date(from: "2021-12-18T12:00:00Z")! + Double(shot) * 2
                library.signals[id]?.featureVector = (0..<16).map { $0 == 3 ? 1 : 0.001 * Double(shot) }
                library.signals[id]?.faceRects = []
                library.signals[id]?.aestheticScore = 0.5 + Double(shot) / 20
            }
            library.signals["roll-0-5"]?.sceneLabels.removeAll { $0.label == "christmas_tree" }
            library.signals["roll-0-5"]?.sceneLabels.append(SceneLabel("christmas_tree", confidence: 0.3))
            change(&library)
            return library.said()
        }
        #expect(said() == ["Christmas 2023"])
        // What a wall has turned away is still no sign.
        #expect(said { library in
            for shot in 0..<6 {
                library.signals["roll-0-\(shot)"]?.isUtility = true
                library.signals["roll-0-\(shot)"]?.aestheticScore = -0.5
            }
        } == ["December 24, 2023"])
    }

    /// A lit tree in a dark room is one, though the reader of pictures is only half sure. A
    /// cracked telephone is no spider's web, and it is just as sure of that.
    @Test func christmasIsSeenSoonerThanTheOtherFeasts() {
        func said(_ sure: Double) -> Set<String> {
            var library = Library("2026-12-24T12:00:00Z")
            library.also("2026-12-16T02:25:00Z", shows: "christmas_tree", sure: sure)
            return library.said()
        }
        #expect(said(0.448) == ["Christmas 2026"])
        #expect(said(0.3) == ["December 24, 2026"])
        #expect(Library("2023-12-24T12:00:00Z", shown: "christmas_decoration", sure: 0.448).said() == ["Christmas 2023"])
        #expect(Library("2023-10-31T12:00:00Z", shown: "spiderweb", sure: 0.483).said() == ["October 31, 2023"])
    }

    /// When the feed opens nobody has read a header yet, and a card somebody sent looks like
    /// any other picture. Only one that a camera has to have taken shows whose tree it is.
    @Test func aTreeCountsOnceItIsKnownWhoTookIt() {
        func said(_ change: (inout AssetRecord) -> Void) -> Set<String> {
            var library = Library("2023-12-24T12:00:00Z")
            library.also("2021-12-18T12:00:00Z", shows: "christmas_tree") {
                $0.coordinate = nil
                change(&$0)
            }
            return library.said()
        }
        #expect(said { _ in } == ["December 24, 2023"])
        #expect(said { $0.hasCameraMetadata = true } == ["Christmas 2023"])
        #expect(said { $0.mediaType = .livePhoto } == ["Christmas 2023"])
        #expect(said { $0.coordinate = Coordinate(latitude: 52, longitude: -21) } == ["Christmas 2023"])
    }

    /// Half past nine in the morning of New Year's Day in Japan, by a camera that says
    /// neither where nor on which clock. In New York it is still the evening before.
    @Test func aFeastNeedsTheSameDayOnEveryClockTheLibraryKnows() throws {
        let newYork = try #require(TimeZone(identifier: "America/New_York"))
        var library = Library("2024-01-01T00:30:00Z", zoneless: true)
        for at in library.assets.indices where !library.day.contains(library.assets[at].stableID) {
            library.assets[at].coordinate = Coordinate(latitude: 35.68, longitude: 139.76)
            library.assets[at].timeZoneIdentifier = "Asia/Tokyo"
        }
        #expect(library.said(newYork) == ["December 31, 2023"])
        // Once the day is known it has its name.
        for at in library.assets.indices { library.assets[at].timeZoneIdentifier = "GMT+0900" }
        #expect(library.said(newYork) == ["New Year's Day 2024"])
    }

    @Test func aDayThatHasNotComeIsNotTold() {
        let library = Library("2044-02-25T12:00:00Z")
        #expect(!library.feed().isEmpty)
        #expect(library.posts().isEmpty)
    }

    /// Where a camera begins again nobody knows the day, and the pictures are still good.
    @Test func aClockThatBeganAgainNamesNoDay() throws {
        #expect(Library("2000-01-01T00:10:00Z").said() == ["2000"])
        #expect(Library("1980-01-01T12:00:00Z").said() == ["1980"])
        #expect(Library("2000-01-04T12:00:00Z").said() == ["January 4, 2000"])
        let newYork = try #require(TimeZone(identifier: "America/New_York"))
        #expect(Library("1980-01-01T00:10:00Z", zoneless: true).said(newYork) == ["1979"])
    }

    /// A borrowed camera eight hours fast, at a party that ends before midnight.
    @Test func aDeletedPictureDoesNotBringAWrongClockBack() throws {
        var library = Library("2024-03-09T20:00:00Z")
        let party = library.assets.indices.filter { library.day.contains(library.assets[$0].stableID) }
        for (shot, at) in party.enumerated() {
            let id = library.assets[at].stableID
            // One picture of the phone says where it was.
            library.assets[at].coordinate = shot == 0
                ? Coordinate(latitude: 52, longitude: -21) : nil
            library.assets[at].timeZoneIdentifier = shot == 0 ? "Europe/London" : nil
            library.signals[id]?.faceRects = (0..<5).map {
                NormalizedRect(x: 0.1 * Double($0), y: 0.3, width: 0.09, height: 0.12)
            }
            var print = [Double](repeating: 0, count: 16)
            // The fourth shows what the second does, from beside the phone.
            print[shot == 3 ? 1 : shot] = 1
            print[8] = shot == 3 ? 0.45 : 0
            library.signals[id]?.featureVector = print
            guard shot >= 2 else { continue }
            library.assets[at].pixelWidth = 6_000
            library.assets[at].pixelHeight = 4_000
            library.assets[at].creationDate += 8 * 3_600 - 1_140
        }
        let post = try #require(library.posts().max { $0.orderedAssetIDs.count < $1.orderedAssetIDs.count })
        #expect(post.headline == "March 9, 2024")
        let camera = Set(party.dropFirst(2).map { library.assets[$0].stableID })
        try #require(!camera.isDisjoint(with: post.orderedAssetIDs))
        let known = Dictionary(uniqueKeysWithValues: library.assets.map { ($0.stableID, $0) })
        for gone in post.orderedAssetIDs {
            let left = post.removing(
                [gone], assets: known.filter { $0.key != gone }, deviceTimeZone: .gmt,
                configuration: .default
            )
            #expect(left?.headline == "March 9, 2024")
        }

        // Also when only that camera's pictures are left, and after the feed was written to
        // the disk and read again.
        let phone = Set(post.orderedAssetIDs).subtracting(camera)
        try #require(!phone.isEmpty)
        let read = try JSONDecoder().decode(PostSpec.self, from: JSONEncoder().encode(post))
        func without(_ gone: Set<String>, _ assets: [String: AssetRecord]) -> PostSpec? {
            read.removing(gone, assets: assets, deviceTimeZone: .gmt, configuration: .default)
        }
        let alone = try #require(without(phone, known))
        #expect(alone.headline == "March 9, 2024")
        let more = alone.removing(
            [alone.orderedAssetIDs[0]], assets: known, deviceTimeZone: .gmt, configuration: .default
        )
        #expect(more == nil || more?.headline == "March 9, 2024")

        // Once somebody has put the camera's dates right in Photos, those count.
        var right = known
        for id in camera { right[id]?.creationDate -= 32 * 3_600 }
        #expect(without(phone, right)?.headline == "March 8, 2024")
    }

    /// Only a post with a borrowed camera carries its clock.
    @Test func nearlyEveryPostHasNoOtherClock() {
        #expect(Library("2024-03-09T20:00:00Z").feed().allSatisfy { $0.captionInputs?.movedClocks == nil })
    }

    /// What somebody has read stays, whichever picture is deleted, and also in a feed that
    /// was made before anybody asked about feasts.
    @Test func aPostKeepsTheNameItWasReadWith() throws {
        var library = Library("2023-10-31T12:00:00Z")
        for id in library.day { library.signals[id]?.sceneLabels.append(SceneLabel("costume", confidence: 0.3)) }
        library.varied()
        let sign = "roll-4-2"
        library.signals[sign]?.sceneLabels.append(SceneLabel("jack_o_lantern", confidence: 0.9))
        let post = try #require(library.posts().first { $0.orderedAssetIDs.contains(sign) && $0.orderedAssetIDs.count > 2 })
        #expect(post.headline == "Halloween 2023")
        let known = Dictionary(uniqueKeysWithValues: library.assets.map { ($0.stableID, $0) })
        func without(_ gone: Set<String>, of post: PostSpec) -> PostSpec? {
            post.removing(gone, assets: known, deviceTimeZone: .gmt, configuration: .default)
        }
        #expect(without([sign], of: post)?.headline == "Halloween 2023")

        var old = post
        old.captionInputs?.dayWitness = nil
        #expect(old.caption(for: Locale(identifier: "en_US")).date == "Halloween 2023")
        #expect(without([sign], of: old)?.headline == "Halloween 2023")

        // A chapter that was cut off before anybody saw it says what it shows itself.
        var part = try #require(post.captionInputs)
        let time = try #require(known[sign]?.creationDate)
        part.startDate = time + 1
        part.endDate = max(part.endDate, time + 2)
        CaptionOccasionFacts.restate(&part)
        #expect(part.holiday == nil)
        #expect(part.weekday == "Tuesday")
    }

    /// The evening has begun when one picture was taken from four in the afternoon on, by
    /// the clock where it was taken. What somebody has read stays, whichever pictures go.
    @Test func newYearsEveBeginsWithOnePictureOfTheEvening() throws {
        func read(_ start: String) throws -> (post: PostSpec, without: (Set<Int>) -> String?) {
            var library = Library(start)
            library.varied()
            let post = try #require(library.posts().max { $0.orderedAssetIDs.count < $1.orderedAssetIDs.count })
            try #require(post.orderedAssetIDs.count == 6)
            let known = Dictionary(uniqueKeysWithValues: library.assets.map { ($0.stableID, $0) })
            return (post, { shots in
                post.removing(
                    Set(shots.map { "roll-4-\($0)" }), assets: known, deviceTimeZone: .gmt,
                    configuration: .default
                )?.headline
            })
        }
        // Where these pictures are taken it is an hour later: 15:35 to 16:25.
        let eve = try read("2023-12-31T14:35:00Z")
        #expect(eve.post.headline == "New Year's Eve 2023")
        #expect(eve.without([0, 1, 2]) == "New Year's Eve 2023")
        #expect(eve.without([3, 4, 5]) == "New Year's Eve 2023")
        // 15:05 to 15:55.
        let day = try read("2023-12-31T14:05:00Z")
        #expect(day.post.headline == "December 31, 2023")
        #expect(day.without([0, 1, 2]) == "December 31, 2023")
        // Past midnight the days are said, as ever.
        #expect(try read("2023-12-31T22:35:00Z").post.headline == "December 31 to January 1, 2024")
    }

    /// Pictures join a post and leave it before anybody has read it. What it shows in the
    /// end decides, not what it showed when it was begun.
    @Test func aPostThatShowsTheFeastInTheEndHasItsName() {
        var dice = Dice(state: 7)
        var kept = 0
        for _ in 0..<150 {
            var library = Library("2023-10-31T07:00:00Z")
            var time = ISO8601DateFormatter().date(from: "2023-10-31T07:00:00Z")!
                + Double.random(in: 0...18_000, using: &dice)
            let isPlaced = Bool.random(using: &dice), sign = Int.random(in: 0..<6, using: &dice)
            for shot in 0..<6 {
                let id = "roll-4-\(shot)"
                library.assets[24 + shot].creationDate = time
                if !isPlaced {
                    library.assets[24 + shot].coordinate = nil
                    library.assets[24 + shot].timeZoneIdentifier = nil
                }
                time += [120, 600, 1_800, 3_600, 5_400].randomElement(using: &dice)!
                library.signals[id]?.aestheticScore = Double.random(in: 0.2...0.95, using: &dice)
                library.signals[id]?.featureVector = Bool.random(using: &dice)
                    ? [1, 0.2 * Double(shot), 0.3] : (0..<16).map { $0 == shot ? 1 : 0 }
                if shot == sign {
                    library.signals[id]?.sceneLabels.append(SceneLabel("pumpkin", confidence: 0.9))
                }
            }
            for post in library.posts() {
                guard let sheet = post.captionInputs, TimePlaceCaption.localDays(sheet) == 1 else { continue }
                let isShown = post.orderedAssetIDs.contains("roll-4-\(sign)")
                #expect(post.headline == (isShown ? "Halloween 2023" : "October 31, 2023"))
                kept += isShown ? 1 : 0
            }
        }
        #expect(kept > 40)
    }

    private struct Dice: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return state ^ (state >> 29)
        }
    }

    /// A camera that never writes a place, on a trip: nine in the morning of New Year's Day
    /// in Japan. The header of the file says on which clock.
    @Test func aCameraWithoutAPlaceStillSaysOnWhichClock() throws {
        let newYork = try #require(TimeZone(identifier: "America/New_York"))
        var library = Library("2024-01-01T00:00:00Z")
        for at in library.assets.indices {
            library.assets[at].coordinate = nil
            library.assets[at].timeZoneIdentifier = nil
        }
        library.varied()
        let told = library.feed(newYork)
        #expect(library.said(newYork) == ["New Year's Eve 2023"])
        let clock = try Self.clock([kCGImagePropertyExifOffsetTimeOriginal: "+09:00"])
        for at in library.assets.indices { library.assets[at].headerClock = clock }
        #expect(library.said(newYork) == ["New Year's Day 2024"])

        // A post that was told before the header was read keeps its day and its words, in
        // the next feed and when a picture of it is deleted.
        var state = FeedState()
        state.queue = told
        state.rulesEpoch = PipelineRules.epoch
        let words = Dictionary(uniqueKeysWithValues: told.map { ($0.id, $0.headline) })
        let later = library.feed(newYork, after: state)
        for post in told { #expect(later.first { $0.id == post.id }?.headline == words[post.id]) }
        let known = Dictionary(uniqueKeysWithValues: library.assets.map { ($0.stableID, $0) })
        let post = try #require(told.first { $0.orderedAssetIDs.contains("roll-4-0") && $0.orderedAssetIDs.count > 2 })
        let left = post.removing(
            ["roll-4-0"], assets: known, deviceTimeZone: newYork, configuration: .default
        )
        #expect(left?.headline == "New Year's Eve 2023")
    }

    /// A picture on a page of its own, and in a file that is sent, has the day of the clock its
    /// post was told by, whenever its file is read.
    @Test func aPictureOfAPostStaysOnTheClockItWasToldBy() throws {
        let start = try #require(ISO8601DateFormatter().date(from: "2024-01-01T00:00:00Z"))
        let end = start.addingTimeInterval(86_400)
        func post(_ kind: PostArchetype, _ first: String?, _ last: String?) -> PostSpec {
            PostSpec(
                id: "post", archetype: kind, orderedAssetIDs: ["a", "b"], cropRects: [:],
                headline: "", subhead: "", trackID: "", seed: 1,
                provenance: PostProvenance(lens: .outing, clusterID: "", candidateID: ""),
                cohesionScore: 1,
                captionInputs: CaptionInputs(
                    startDate: start, endDate: end, season: .winter,
                    startTimeZoneIdentifier: first, endTimeZoneIdentifier: last,
                    deviceTimeZoneIdentifier: "America/New_York", assetCount: 2
                )
            )
        }
        func zone(_ post: PostSpec, _ date: Date, _ clock: Int?, place: String? = nil) -> TimeZone {
            var asset = AssetRecord(stableID: "a", creationDate: date, timeZoneIdentifier: place)
            asset.headerClock = clock
            return post.spokenTimeZone(of: asset)
        }
        let nine = try #require(HeaderClock.identifier(minutes: 540))
        let newYork = TimeZone(identifier: "America/New_York")
        // Told without a clock, by a neighbour's, or by one for each end: read later or never,
        // it is the same day.
        for clock in [nil, 540, 840] {
            #expect(zone(post(.montage, nil, nil), start, clock) == newYork)
            #expect(zone(post(.montage, "Asia/Tokyo", "Asia/Tokyo"), start, clock).identifier == "Asia/Tokyo")
            #expect(zone(post(.montage, "Asia/Tokyo", "Europe/Paris"), end, clock).identifier == "Europe/Paris")
            #expect(zone(post(.montage, nil, nil), start, clock, place: "Asia/Tokyo").identifier == "Asia/Tokyo")
            #expect(zone(post(.thenAndNow, nil, nil), end, clock) == .current)
            #expect(zone(post(.thenAndNow, "Asia/Tokyo", "Asia/Tokyo"), end, clock) == .current)
        }
        // Told with it.
        #expect(zone(post(.montage, nine, nine), start, 540).secondsFromGMT() == 540 * 60)
        #expect(zone(post(.thenAndNow, nine, "Europe/Paris"), start, 540).secondsFromGMT() == 540 * 60)
    }

    /// The clock is for the words. What is told together, and in which order, does not
    /// depend on which files have been read.
    @Test func theClockOfAHeaderMovesNoPost() throws {
        let newYork = try #require(TimeZone(identifier: "America/New_York"))
        for (at, clock) in [("2024-01-01T00:00:00Z", 540), ("2024-07-01T03:30:00Z", -720), ("2024-12-31T22:00:00Z", 840)] {
            var library = Library(at)
            for shot in library.assets.indices {
                library.assets[shot].coordinate = nil
                library.assets[shot].timeZoneIdentifier = nil
            }
            library.varied()
            let before = library.feed(newYork).map(\.orderedAssetIDs)
            // Every other file has been read: two clocks on one day.
            for shot in library.assets.indices where shot % 2 == 0 { library.assets[shot].headerClock = clock }
            #expect(library.feed(newYork).map(\.orderedAssetIDs) == before)
            for shot in library.assets.indices { library.assets[shot].headerClock = clock }
            #expect(library.feed(newYork).map(\.orderedAssetIDs) == before)
        }
    }

    /// An index from before the field, and what the field costs: 60,000 photographs, all
    /// without a place, in less than a megabyte.
    @Test func theClockIsKeptWithThePhotograph() throws {
        var asset = AssetRecord(stableID: "a", creationDate: .now)
        let old = try JSONEncoder().encode(asset)
        #expect(try JSONDecoder().decode(AssetRecord.self, from: old).headerClock == nil)
        asset.headerClock = -720
        let new = try JSONEncoder().encode(asset)
        #expect(try JSONDecoder().decode(AssetRecord.self, from: new).headerClock == -720)
        #expect((new.count - old.count) * 60_000 < 1_000_000)
    }

    @Test func theHeaderSaysOnWhichClock() throws {
        let original = kCGImagePropertyExifOffsetTimeOriginal
        let digitized = kCGImagePropertyExifOffsetTimeDigitized
        let written = kCGImagePropertyExifOffsetTime
        #expect(try Self.clock([original: "+09:00", digitized: "-05:00"]) == 540)
        #expect(try Self.clock([digitized: "-03:30", written: "+01:00"]) == -210)
        #expect(try Self.clock([written: "+05:45"]) == 345)
        #expect(try Self.clock([original: "+00:00"]) == 0)
        // What is no clock is no answer, and the next one is asked.
        for word in ["", "Z", "+9:00", "09:00", "+0900", "+14:30", "+19:00", "+09:60", " +09:00", "-12:30", "+03:17", "-04:45"] {
            #expect(try Self.clock([original: word]) == nil, "\(word)")
        }
        #expect(try Self.clock([original: "   :  ", digitized: "+09:00"]) == 540)
        #expect(try Self.clock([:]) == nil)
        let zone = try #require(HeaderClock.identifier(minutes: -210).flatMap(TimeZone.init(identifier:)))
        #expect(zone.secondsFromGMT() == -12_600)
    }

    /// What is read off a small photograph that a camera has signed with this.
    private static func clock(_ exif: [CFString: Any]) throws -> Int? {
        let context = try #require(CGContext(
            data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        let file = NSMutableData()
        let writer = try #require(CGImageDestinationCreateWithData(
            file, UTType.jpeg.identifier as CFString, 1, nil
        ))
        CGImageDestinationAddImage(writer, try #require(context.makeImage()), [
            kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFMake: "Maker"],
            kCGImagePropertyExifDictionary: exif,
        ] as CFDictionary)
        try #require(CGImageDestinationFinalize(writer))
        let source = try #require(CGImageSourceCreateWithData(file, nil))
        let head = try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        let camera = head[kCGImagePropertyTIFFDictionary] as? [CFString: Any]
        try #require(camera?[kCGImagePropertyTIFFMake] as? String == "Maker")
        return HeaderClock.minutes(
            exif: head[kCGImagePropertyExifDictionary] as? [CFString: Any] ?? [:]
        )
    }

    /// Somebody puts the date of the pictures right in Photos, and later deletes one of them.
    @Test func aNameDoesNotFollowThePicturesToAnotherDay() throws {
        func left(_ library: Library, _ name: String, movedBy hours: Double) throws -> String? {
            var library = library
            library.varied()
            let post = try #require(library.posts().max { $0.orderedAssetIDs.count < $1.orderedAssetIDs.count })
            try #require(post.headline == name)
            for at in library.assets.indices { library.assets[at].creationDate += hours * 3_600 }
            let moved = Dictionary(uniqueKeysWithValues: library.assets.map { ($0.stableID, $0) })
            let gone = try #require(post.orderedAssetIDs.last)
            return post.removing([gone], assets: moved, deviceTimeZone: .gmt, configuration: .default)?.headline
        }
        let tree = Library("2023-12-25T12:00:00Z", shown: "christmas_tree")
        #expect(try left(tree, "Christmas 2023", movedBy: -170 * 24) == "July 8, 2023")
        #expect(try left(tree, "Christmas 2023", movedBy: 366 * 24) == "Christmas 2024")
        let costume = Library("2023-10-31T12:00:00Z", shown: "costume")
        #expect(try left(costume, "Halloween 2023", movedBy: 3 * 24) == "November 3, 2023")
        // Whole hours are how somebody puts a trip right that the phone had dated at home.
        let trip = Library("2024-03-09T20:00:00Z")
        for hours in [5.0, 8, 9, 14] {
            #expect(try left(trip, "March 9, 2024", movedBy: hours) == "March 10, 2024")
        }
        #expect(try left(Library("2024-03-09T06:00:00Z"), "March 9, 2024", movedBy: -9) == "March 8, 2024")
        let eve = Library("2023-12-31T20:00:00Z")
        #expect(try left(eve, "New Year's Eve 2023", movedBy: 5) == "New Year's Day 2024")
        #expect(try left(eve, "New Year's Eve 2023", movedBy: 26) == "New Year's Day 2024")
        // Half of the pictures are now of the day after.
        #expect(try left(eve, "New Year's Eve 2023", movedBy: 2.6) == "December 31 to January 1, 2024")
    }

    @Test func aFinishedFeedKeepsADayThatHasNotCome() throws {
        var library = Library("2024-05-25T12:00:00Z")
        var state = FeedState()
        state.queue = library.feed()
        state.rulesEpoch = PipelineRules.epoch
        let told = Set(library.posts().map(\.id))
        try #require(!told.isEmpty)
        for at in library.assets.indices where library.day.contains(library.assets[at].stableID) {
            library.assets[at].creationDate += 7_305 * 86_400
        }
        #expect(told.isSubset(of: library.feed(after: state).map(\.id)))
        #expect(library.posts().isEmpty)
    }

    @Test func anOldSheetIsReadWithoutTheWitness() throws {
        let post = try #require(Library("2023-10-31T12:00:00Z").posts().first)
        let sheet = try #require(post.captionInputs)
        #expect(sheet.dayWitness != nil)
        let written = try JSONEncoder().encode(sheet)
        #expect(try JSONDecoder().decode(CaptionInputs.self, from: written) == sheet)
        var old = try #require(JSONSerialization.jsonObject(with: written) as? [String: Any])
        #expect(old.removeValue(forKey: "dayWitness") != nil)
        let read = try JSONDecoder().decode(
            CaptionInputs.self, from: JSONSerialization.data(withJSONObject: old)
        )
        #expect(read.dayWitness == nil)
    }
}
