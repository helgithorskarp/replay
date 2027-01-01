import Foundation
import ReplayCore
import simd
import SwiftUI
import Testing
@testable import Replay

/// What the first minute decides: what is counted and shown in which order, how
/// the camera moves, and how soon it lands.
@Suite("The opening")
@MainActor
struct OpeningTests {
    private func record(
        _ id: Int, days: Double, at place: Coordinate? = nil, video: Bool = false
    ) -> AssetRecord {
        AssetRecord(
            stableID: "\(id)",
            creationDate: Date(timeIntervalSince1970: 1_600_000_000 + days * 86_400),
            coordinate: place, mediaType: video ? .video : .photo
        )
    }
    private let lisbon = Coordinate(latitude: 38.72, longitude: -9.14)
    private let paris = Coordinate(latitude: 48.86, longitude: 2.35)
    private let kyoto = Coordinate(latitude: 35.01, longitude: 135.77)

    // MARK: The count

    @Test func theLightsFollowTheNumber() {
        // The library is not in order, half of it knows no place.
        let records = (0..<200).reversed().map {
            record($0, days: Double($0), at: $0 % 2 == 0 ? lisbon : nil)
        }
        let survey = LibrarySurvey(records: records)
        #expect(survey.total == 200)
        #expect(survey.lights.count == 100)
        #expect(survey.lights(at: 0) == 0)
        #expect(survey.lights(at: 1) == 1)
        #expect(survey.lights(at: 100) == 50)
        #expect(survey.lights(at: 200) == 100)
    }

    @Test func aVeryLargeLibraryKeepsItsShape() {
        let records = (0..<20_000).map {
            record($0, days: Double($0) / 10, at: $0 < 10_000 ? lisbon : kyoto)
        }
        let survey = LibrarySurvey(records: records)
        #expect(survey.lights.count <= 3_600)
        #expect(survey.lights(at: 10_000) == survey.lights.count / 2)
        #expect(survey.lights(at: 20_000) == survey.lights.count)
    }

    @Test func theNumberRunsUpToTheWholeLibrary() {
        for total in [1, 2, 12, 1_850, 180_000] {
            let count = LibraryCount(total: total)
            var last = 0
            for step in 0...300 {
                let number = count.number(at: Double(step) / 100)
                #expect(number >= last && number <= total)
                last = number
            }
            #expect(count.seconds <= 2.6)
            #expect(count.number(at: count.seconds - 0.001) < total)
            #expect(count.number(at: count.seconds) == total)
        }
        let halfWay = LibraryCount(total: 1_850)
        #expect(halfWay.number(at: halfWay.seconds / 4) > 1_850 / 2, "fast first")
    }

    @Test func theNumberSaysWhatItCounts() {
        func noun(_ records: [AssetRecord]) -> String { LibrarySurvey(records: records).noun }
        #expect(noun([record(0, days: 0), record(1, days: 900, video: true)])
            == "photos and videos since 2020")
        #expect(noun([record(0, days: 0), record(1, days: 3)]) == "photos from 2020")
        #expect(noun([record(0, days: 0, video: true)]) == "video from 2020")
    }

    /// A camera that lost the time writes a year long before the first photograph.
    @Test func aClockThatBeganAgainIsNotSinceWhenTheLibraryIsThere() throws {
        let calendar = Calendar.current
        func taken(_ year: Int, _ month: Int = 1, _ day: Int = 1, _ count: Int = 1) throws -> [AssetRecord] {
            let date = try #require(calendar.date(from: DateComponents(
                year: year, month: month, day: day, hour: 12
            )))
            return (0..<count).map {
                AssetRecord(
                    stableID: "\(year)-\(month)-\(day)-\($0)",
                    creationDate: date.addingTimeInterval(Double($0) * 60), mediaType: .photo
                )
            }
        }
        func noun(_ records: [AssetRecord]...) -> String {
            LibrarySurvey(records: records.flatMap(\.self)).noun
        }
        let own = try taken(2019, 6, 3) + taken(2020, 8, 9) + taken(2021, 5, 5)
        for year in [1980, 1999, 2000, 2001] {
            #expect(try noun(taken(year), own) == "photos since 2019")
        }
        // Forty of one afternoon, two cameras, and one that is a day off.
        #expect(try noun(taken(2000, 1, 1, 40), own) == "photos since 2019")
        #expect(try noun(taken(1980), taken(2000, 1, 2), taken(2000, 12, 31), own) == "photos since 2019")
        #expect(try noun(taken(1980), taken(2020, 8, 9)) == "photos from 2020")
        // One old print among many, and an album of them.
        let many = try taken(2019, 6, 3, 200) + taken(2020, 8, 9, 200)
        #expect(try noun(taken(1962, 7, 7), many) == "photos since 2019")
        #expect(try noun(taken(1962, 7, 7, 12), many) == "photos since 1962")
        // The same album, a few prints of each year: together they are not alone.
        let album = try [1962, 1970, 1980, 1992, 2002].flatMap { try taken($0, 7, 7, 3) }
        #expect(try noun(album, many) == "photos since 1962")
        #expect(try noun(taken(1962, 7, 7), taken(1980, 7, 7), many) == "photos since 2019")
        #expect(try noun(taken(1962, 7, 7), taken(1980, 7, 7, 12), many) == "photos since 1980")
        // The camera was used for days before anybody set its clock, and once more later.
        let ranOn = try (1...4).flatMap { try taken(2000, 1, $0, 5) }
        #expect(try noun(ranOn, many) == "photos since 2019")
        #expect(try noun(taken(1980, 1, 9), taken(1980), ranOn, taken(2001, 1, 3), taken(2001), many)
            == "photos since 2019")
        // A January that does not begin where clocks do, and one that was gone on from.
        #expect(try noun(taken(2000, 1, 9, 20), many) == "photos since 2000")
        #expect(try noun(ranOn, taken(2000, 2, 20), many) == "photos since 2000")
        #expect(try noun(ranOn, taken(2002, 6, 6, 9), many) == "photos since 2000")
        // Whoever has only a few pictures has not many others.
        #expect(try noun(taken(1994, 7, 7), taken(2019)) == "photos since 1994")
        // New Year's Day of somebody who took photographs that year.
        #expect(try noun(taken(2000), taken(2000, 9, 9), own) == "photos since 2000")
        #expect(try noun(taken(2000)) == "photo from 2000")
    }

    // MARK: Another time

    private func model(_ records: [AssetRecord], post ids: [String] = []) -> AppModel {
        let model = AppModel(photoLibrary: PhotoLibraryAdapter())
        var state = PersistedReplayState()
        state.assets = records
        for asset in records {
            state.signals[asset.stableID] = VisionSignals(
                assetID: asset.stableID, aestheticScore: 0.5, textReadLongestSide: 1_024
            )
        }
        if !ids.isEmpty {
            state.checkpoint.lastCompletedAt = .now
            state.feedState.queue = [PostSpec(
                id: "post", archetype: .photoDump, orderedAssetIDs: ids, cropRects: [:],
                headline: "", subhead: "", trackID: "track", seed: 1,
                provenance: PostProvenance(lens: .hero, clusterID: "cluster", candidateID: "candidate"),
                cohesionScore: 1
            )]
        }
        model.replacePersistedStateForTesting(state)
        model.phase = .indexing
        return model
    }

    private func until(_ seconds: Double = 8, _ isTrue: () -> Bool) async throws {
        for _ in 0..<Int(seconds * 100) where !isTrue() { try await Task.sleep(for: .milliseconds(10)) }
        try #require(isTrue())
    }

    /// The feed opened out of a light once. The next earth is as the first one was.
    @Test func afterALandingTheEarthBeginsAgain() async throws {
        WaitMemory.forget()
        defer { WaitMemory.forget() }
        let model = model([
            record(0, days: 0, at: lisbon), record(1, days: 2, at: paris), record(2, days: 4, at: kyoto),
        ], post: ["2"])
        model.setSceneActive(true)
        let opening = Opening(), globe = opening.globe
        model.isArriving = true
        model.isFirstPageDrawn = true
        opening.start(for: model, calm: false)
        try await until { !model.isArriving && !opening.isLanding }
        for _ in 0..<30 { globe.advance(to: globe.clock(), dt: 1.0 / 30) }
        #expect(globe.flareIndex >= 0 && globe.flareAmount == 1, "it opened out of a light")
        opening.stop()

        // Another year: the number begins over a dark earth.
        let again = Opening()
        again.globe.show(LibrarySurvey(records: model.library))
        again.globe.flare(nearLatitude: paris.latitude, longitude: paris.longitude)
        again.globe.advance(to: 0, dt: 1)
        again.globe.isFree = false
        again.start(for: model, calm: false)
        #expect(again.globe.flareIndex == -1 && again.globe.flareAmount == 0)
        #expect(again.globe.isFree && again.globe.starsShown == 0)
        again.stop()

        // Started over: the welcome has an earth that nobody's photographs stand on.
        await opening.appear()
        #expect(!opening.isLanded)
        #expect(globe.flareIndex == -1 && globe.flareAmount == 0)
        #expect(globe.starPositions.isEmpty && globe.clusters.isEmpty)
        let before = globe.spinLongitude
        globe.turn(by: CGSize(width: 100, height: 0), stageHeight: 600)
        #expect(globe.spinLongitude != before, "and a finger turns it")
        model.pendingSaveTask?.cancel()
    }

    /// A wait can end without a feed, and whoever starts over then meets the same welcome.
    @Test func afterAWaitWithoutAFeedTheEarthBeginsAgain() async throws {
        WaitMemory.forget()
        defer { WaitMemory.forget() }
        let model = model((0..<9).map { record($0, days: Double($0), at: lisbon) })
        let opening = Opening(), globe = opening.globe
        opening.start(for: model, calm: false)
        try await until { opening.isStatusShown }
        // Whatever appears during the wait takes no light away.
        await opening.appear()
        #expect(globe.starPositions.count == 9 && globe.starsShown == .max)
        opening.stop(at: .emptyLibrary)
        #expect(globe.starPositions.count == 9, "the page without a feed goes on with it")
        await opening.appear()
        #expect(globe.starPositions.isEmpty && globe.clusters.isEmpty)
        #expect(globe.starsShown == 0 && globe.isFree && globe.side == nil)
        model.pendingSaveTask?.cancel()
    }

    /// The first photographs were picked, and then the phone was asked for all of them.
    @Test(arguments: [true, false])
    func aWaitThatIsTakenUpAgainCountsWhatThereIsNow(calm: Bool) async throws {
        WaitMemory.counted = 2
        defer { WaitMemory.forget() }
        let few = [record(0, days: 900, at: lisbon), record(1, days: 901, at: lisbon)]
        let model = model(few)
        let opening = Opening()
        opening.start(for: model, calm: calm)
        defer { opening.stop() }
        try await until { opening.number == 2 }
        #expect(opening.noun == "photos from 2023")
        var state = model.persisted
        state.assets = few + (2..<40).map { record($0, days: Double($0), at: kyoto) }
        model.replacePersistedStateForTesting(state)
        try await until { opening.number == 40 }
        #expect(opening.noun == "photos since 2020")
        #expect(opening.globe.clusters.count == 2 && opening.globe.starsShown == .max)
        #expect(opening.isEarthShown && WaitMemory.counted == 40)
        model.pendingSaveTask?.cancel()
    }

    // MARK: Places

    @Test func aCityIsOnePlaceAndTheOneWithMostDaysComesFirst() {
        var records = (0..<4).map { record($0, days: Double($0), at: paris) }
        records += (10..<30).map {
            record($0, days: Double($0), at: Coordinate(
                latitude: lisbon.latitude + ($0 % 5 == 0 ? 0.1 : 0), longitude: lisbon.longitude
            ))
        }
        // Five hundred photographs of one afternoon are one day.
        records += (100..<600).map { record($0, days: 50, at: kyoto) }
        let places = LibrarySurvey(records: records).places
        #expect(places.count == 3)
        #expect(places[0].latitude == lisbon.latitude, "on its busiest spot, not on a middle")
        #expect(places[0].weight == 1)
        #expect(places[1].latitude == paris.latitude)
        #expect(places[2].weight < places[1].weight)
    }

    @Test func theEarthShowsTheSideTheyHaveLivedOn() throws {
        #expect(GlobeModel.litSide(of: []) == nil)
        let survey = LibrarySurvey(records:
            (0..<20).map { record($0, days: Double($0), at: lisbon) }
            + (20..<30).map { record($0, days: Double($0), at: paris) }
            + (30..<33).map { record($0, days: Double($0), at: kyoto) }
        )
        let side = try #require(GlobeModel.litSide(of: survey.places))
        #expect(side.longitude > -9.2 && side.longitude < 2.4, "never the sea on the way to Kyoto")
        #expect(side.latitude > 15 && side.latitude < 40)
    }

    @Test func theFirstEarthIsTheReadersOwnSide() throws {
        let january = Date(timeIntervalSince1970: 1_736_900_000)
        func pose(_ zone: String, _ now: Date) throws -> GlobeModel {
            let globe = GlobeModel()
            globe.faceTheReader(zone: try #require(TimeZone(identifier: zone)), now: now)
            return globe
        }
        let london = try pose("Europe/London", january)
        #expect(london.spinLongitude == 0 && london.viewLatitude == 20)
        let summer = try pose("Europe/London", january.addingTimeInterval(180 * 86_400))
        #expect(summer.spinLongitude == 0, "the earth does not turn with the clocks")
        let sydney = try pose("Australia/Sydney", january)
        #expect(sydney.spinLongitude == 150 && sydney.viewLatitude == -20)
    }

    // MARK: The camera

    /// Runs a globe on a clock of its own and measures how fast the camera goes.
    private func film(
        _ globe: GlobeModel, seconds: Double, clock: inout Double
    ) -> (fastest: Double, jerk: Double) {
        var last = SIMD3(globe.viewLatitude, globe.spinLongitude, globe.distance * 10)
        var speed: SIMD3<Double>?, fastest = 0.0, jerk = 0.0
        for _ in 0..<Int(seconds * 60) {
            clock += 1.0 / 60
            let now = clock
            globe.clock = { now }
            globe.advance(to: now, dt: 1.0 / 60)
            let at = SIMD3(globe.viewLatitude, globe.spinLongitude, globe.distance * 10)
            let next = (at - last) * 60
            if let speed { jerk = max(jerk, simd_length(next - speed)) }
            fastest = max(fastest, simd_length(next))
            speed = next
            last = at
        }
        return (fastest, jerk)
    }

    @Test func aCameraSentElsewhereInFullFlightDoesNotJerk() {
        let globe = GlobeModel()
        var clock = 100.0
        globe.clock = { clock }
        globe.faceTheReader(zone: .gmt, now: .distantPast)
        _ = film(globe, seconds: 0.5, clock: &clock)
        globe.fly(toLatitude: 48.86, longitude: 2.35, duration: 1.2)
        let calm = film(globe, seconds: 0.6, clock: &clock)
        globe.fly(toLatitude: 35, longitude: 60, duration: 1)
        let turned = film(globe, seconds: 1.1, clock: &clock)
        #expect(globe.phase == .onStation)
        #expect(abs(globe.viewLatitude - 35) < 1e-9 && abs(globe.spinLongitude - 60) < 1e-9)
        // From one frame to the next the speed changes by a small part of itself.
        #expect(calm.jerk < calm.fastest * 0.25)
        #expect(turned.jerk < turned.fastest * 0.25)
    }

    @Test func theShortWayIsTaken() {
        let globe = GlobeModel()
        var clock = 100.0
        globe.clock = { clock }
        globe.fly(toLatitude: 0, longitude: 170, duration: 1)
        _ = film(globe, seconds: 1.1, clock: &clock)
        globe.fly(toLatitude: 0, longitude: -170, duration: 1)
        _ = film(globe, seconds: 0.5, clock: &clock)
        #expect(abs(abs(globe.spinLongitude.remainder(dividingBy: 360)) - 180) < 1)
    }

    /// Wherever the camera looks from, the place it flew to is in the middle of
    /// the stage, because that is where the photograph opens.
    @Test func thePlaceIsInTheMiddle() {
        let globe = GlobeModel()
        var clock = 100.0
        globe.clock = { clock }
        globe.fly(toLatitude: 38.72, longitude: -9.14, duration: 1)
        _ = film(globe, seconds: 1.1, clock: &clock)
        let place = GlobePainter.place(latitude: 38.72, longitude: -9.14)
        let seen = globe.projectionMatrix(aspect: 0.64) * globe.modelView
            * SIMD4<Float>(place.x, place.y, place.z, 1)
        #expect(abs(seen.x / seen.w) < 0.001 && abs(seen.y / seen.w) < 0.001)
        // And the earth behind it still curves, below the top of the stage.
        let limb = tan(asin(1 / Float(globe.distance))) / tan(16 * Float.pi / 180)
        let lens = globe.projectionMatrix(aspect: 0.64)[2][1]
        #expect(limb - lens < 0.75)
    }

    @Test func aFingerTurnsTheEarthAndTheTourWaits() {
        let globe = GlobeModel()
        var clock = 100.0
        globe.clock = { clock }
        globe.fly(toLatitude: 38, longitude: 0, duration: 1.2)
        _ = film(globe, seconds: 0.4, clock: &clock)
        let before = globe.spinLongitude
        globe.turn(by: CGSize(width: 40, height: 0), stageHeight: 680)
        #expect(globe.phase == .touring && globe.isTurned)
        #expect(globe.spinLongitude < before, "the ground goes with the finger")
        let held = globe.spinLongitude
        _ = film(globe, seconds: 3, clock: &clock)
        #expect(globe.spinLongitude == held, "and stays under it")
        globe.letGo(at: CGSize(width: 600, height: 0), stageHeight: 680)
        _ = film(globe, seconds: 1, clock: &clock)
        #expect(globe.spinLongitude < held - 1 && globe.isTurned)
        _ = film(globe, seconds: 1.2, clock: &clock)
        #expect(!globe.isTurned)
    }

    /// It goes on moving for as long as the feed takes, and is full only when it
    /// is there.
    @Test func theLineNeverStandsStillWhileTheFeedIsPutTogether() {
        #expect(Opening.line(looked: 0, finishing: nil) == 0)
        #expect(Opening.line(looked: 1, finishing: nil) == Opening.line(looked: 1, finishing: 0))
        for second in 0..<12 {
            let step = Opening.line(looked: 1, finishing: Double(second + 1))
                - Opening.line(looked: 1, finishing: Double(second))
            #expect(step > 0.002, "\(second)")
        }
        #expect(Opening.line(looked: 1, finishing: 600) < 0.99)
    }

    @Test func theHalvesMeetOnTime() {
        let globe = GlobeModel()
        var clock = 100.0
        globe.clock = { clock }
        globe.joinHalves()
        _ = film(globe, seconds: GlobeModel.halvesHold - 0.05, clock: &clock)
        #expect(globe.halves == 1)
        _ = film(globe, seconds: GlobeModel.halvesClose, clock: &clock)
        #expect(globe.halves < 0.05)
        _ = film(globe, seconds: 1, clock: &clock)
        #expect(globe.halves == 0)
    }

    // MARK: The photographs

    private func picture(
        _ id: Int, _ gladness: Double, light: Int?
    ) -> OpeningPicture {
        OpeningPicture(id: "post-\(id)", assetID: "\(id)", gladness: gladness, light: light)
    }

    @Test func theGladdestComesFirstNoLightTwiceInARowAndNoneAtAllLast() {
        let pictures = [
            picture(0, 0.5, light: 0), picture(1, 0.9, light: 1),
            picture(2, 0.6, light: 2), picture(3, 0.9, light: 1),
            picture(4, 0.8, light: nil),
        ]
        var shown: Set<String> = [], lately: [Int] = [], order: [String] = []
        while let next = OpeningPicture.next(of: pictures, shown: shown, lately: lately) {
            order.append(next.assetID)
            shown.insert(next.assetID)
            if let light = next.light { lately.append(light) }
        }
        #expect(order == ["1", "2", "0", "3", "4"])
    }

    private func post(_ id: Int, _ assets: [Int]) -> PostSpec {
        PostSpec(
            id: "post-\(id)", archetype: .photoDump, orderedAssetIDs: assets.map(String.init),
            cropRects: [:], headline: "Lisbon", subhead: "A day", trackID: "track", seed: 1,
            provenance: PostProvenance(lens: .hero, clusterID: "c", candidateID: "c"),
            cohesionScore: 1
        )
    }

    /// Thirty posts of one photograph each, and what the phone has read of them.
    private func waiting(_ records: [AssetRecord], read: Set<Int>) -> AppModel {
        let model = AppModel(photoLibrary: PhotoLibraryAdapter())
        var state = PersistedReplayState()
        state.assets = records
        for record in records {
            var signals = VisionSignals(
                assetID: record.stableID, aestheticScore: 0.5,
                sceneLabels: [SceneLabel("beach", confidence: 0.9)]
            )
            if read.contains(Int(record.stableID) ?? -1) {
                signals.textReadLongestSide = 1_024
                signals.framing = PhotoFraming()
            }
            state.signals[record.stableID] = signals
        }
        model.replacePersistedStateForTesting(state)
        model.phase = .indexing
        return model
    }

    /// A photograph that does not know where it was taken opens out of the light of
    /// the one of its post that was taken nearest to it in time.
    @Test func aPhotographWithoutAPlaceOpensWhereItsPostWas() {
        let records = [
            record(0, days: 0, at: lisbon), record(1, days: 1), record(2, days: 1.2, at: paris),
            record(3, days: 9, at: kyoto), record(4, days: 1),
        ]
        let model = waiting(records, read: [1, 4])
        let globe = GlobeModel()
        globe.show(LibrarySurvey(records: records))
        func light(_ pictures: [String], in post: PostSpec) -> Double? {
            model.light(of: pictures, in: post, on: globe).map { globe.clusters[$0].latitude }
        }
        #expect(light(["1"], in: post(0, [0, 1, 2, 3])) == paris.latitude)
        #expect(light(["1", "3"], in: post(0, [0, 1, 2, 3])) == kyoto.latitude, "its page knows")
        #expect(light(["4"], in: post(1, [4])) == nil)
        model.waitStories = [post(0, [0, 1, 2, 3]), post(1, [4])]
        #expect(model.openingPictures(on: globe).map { $0.light == nil } == [false, true])
    }

    /// Nobody knows where: then it is nobody's light either, wherever the earth
    /// was looking.
    @Test func withoutAPlaceTheEarthTurnsToTheDark() {
        let globe = GlobeModel()
        var clock = 100.0
        globe.clock = { clock }
        globe.show(LibrarySurvey(records: [
            record(0, days: 0, at: lisbon), record(1, days: 1, at: paris), record(2, days: 2, at: kyoto),
        ]))
        for from in [lisbon, paris, kyoto] {
            globe.fly(toLatitude: from.latitude, longitude: from.longitude, duration: 1)
            _ = film(globe, seconds: 1.1, clock: &clock)
            #expect(globe.flyToTheDark(duration: 1) == 1)
            _ = film(globe, seconds: 1.1, clock: &clock)
            #expect(globe.phase == .onStation && globe.distance == GlobeModel.overviewDistance)
            let middle = GlobePainter.place(latitude: globe.viewLatitude, longitude: globe.spinLongitude)
            let near = globe.clusters.map {
                simd_dot(middle, GlobePainter.place(latitude: $0.latitude, longitude: $0.longitude))
            }.max() ?? 1
            #expect(near < cos(15 * .pi / 180))
        }
        #expect(globe.flyToTheDark(duration: 1) < 0.5, "it is there already")
    }

    /// Reading for the globe ends when the feed is being finished. What had been
    /// read by then is told, and was thrown away with every new sketch before.
    @Test func whatHasBeenReadIsStillToldWhenTheFeedIsBeingFinished() {
        let records = (0..<40).map { record($0, days: Double($0), at: lisbon) }
        let model = waiting(records, read: [22, 35])
        model.waitStories = [post(99, [22]), post(98, [23])]
        model.waitIsFinishing = true
        model.beginWaitStories(with: (0..<40).map { post($0, [$0]) }, passGen: 0)
        let told = model.formingPosts.filter { $0.orderedAssetIDs.contains(where: model.mayOpenOnTheEarth) }
        #expect(told.map(\.orderedAssetIDs) == [["22"], ["35"]])
        #expect(!model.isReadingStories)
        // And the opening's own are still kept for the feed.
        model.keepOffTheGlobe(theOpeningOf: ([35] + Array(0..<35)).map { post($0, [$0]) })
        #expect(!model.formingPosts.contains { $0.orderedAssetIDs == ["35"] })
    }

    /// Everything was sent, and the files have said so before the feed was arranged. What that
    /// tells may be told by the earth too, and what was heard since, or is not told, may not.
    @Test func theEarthTellsOfWhatWasSent() {
        let records = (0..<40).map { record($0, days: Double($0), at: lisbon) }
        let model = waiting(records, read: [22, 23, 24])
        for record in records where record.stableID != "24" {
            model.picturesInDoubt.doubt(record.stableID)
        }
        model.picturesInDoubt.arrangementBegins()
        model.picturesInDoubt.doubt("24")
        model.waitIsFinishing = true
        model.beginWaitStories(with: (0..<40).filter { $0 != 23 }.map { post($0, [$0]) }, passGen: 0)
        #expect([22, 23, 24].filter { model.mayOpenOnTheEarth("\($0)") } == [22])
        #expect(model.formingPosts.map(\.orderedAssetIDs) == [["22"]])
    }

    /// Three that have been read are enough to tell. When they know no place, one that
    /// does is read all the same, and they wait for it.
    @Test func aStoryWithAPlaceIsReadBeforeThoseWithoutAreTold() {
        let records = (0..<40).map { record($0, days: Double($0), at: $0 == 39 ? lisbon : nil) }
        let model = waiting(records, read: [30, 31, 32, 33])
        #expect(!model.aPlaceIsComing)
        model.beginWaitStories(with: (0..<40).map { post($0, [$0]) }, passGen: 0)
        #expect(model.formingPosts.map(\.orderedAssetIDs) == [["30"], ["31"], ["32"], ["33"], ["39"]])
        #expect(model.aPlaceIsComing)
        model.waitIsFinishing = true
        #expect(!model.aPlaceIsComing, "nothing more is read, so nobody waits")
    }

    /// After the last photograph the earth goes on moving, and does not begin with
    /// the turn of its swing, where it stands.
    @Test func theEarthMovesOnAfterAPhotograph() {
        let globe = GlobeModel()
        var clock = 100.0
        globe.clock = { clock }
        globe.show(LibrarySurvey(records:
            (0..<20).map { record($0, days: Double($0), at: lisbon) }
            + (20..<30).map { record($0, days: Double($0), at: paris) }
        ))
        globe.faceTheLights()
        // Whenever it comes back, from whichever side.
        for (seconds, longitude) in [(4.0, -40.0), (3.0, 40.0), (6.0, -10.0), (2.5, 15.0)] {
            _ = film(globe, seconds: seconds, clock: &clock)
            globe.fly(toLatitude: 40, longitude: longitude, duration: 1)
            _ = film(globe, seconds: 1.1, clock: &clock)
            globe.flyToOverview(duration: 1.8)
            _ = film(globe, seconds: 2.4, clock: &clock)
            for second in 0..<4 {
                let before = globe.spinLongitude
                _ = film(globe, seconds: 1, clock: &clock)
                #expect(abs(globe.spinLongitude - before) > 2, "\(longitude) \(second)")
            }
        }
    }

    // MARK: The circle

    /// However large the circle is and wherever the face, there is picture in all of
    /// it, and the head is in its middle when it is small.
    @Test func theCircleOpensOnTheFaceAndNeverPastThePicture() throws {
        let centre = CGPoint(x: 220, y: 402)
        for picture in [CGRect(x: 0, y: 0, width: 440, height: 956), CGRect(x: 0, y: 108, width: 440, height: 740)] {
            for head in [
                CGRect(x: 150, y: 400, width: 130, height: 150), CGRect(x: 380, y: 780, width: 60, height: 70),
                CGRect(x: -20, y: 120, width: 40, height: 40), CGRect(x: 20, y: 200, width: 400, height: 480),
            ] {
                let closeUp = try #require(CloseUp(on: head, in: picture, centre: centre))
                var last = CGFloat.zero
                for radius in stride(from: 0.5, through: 700, by: 2) {
                    let seen = closeUp.seen(at: radius), scale = radius / seen.reach
                    #expect(scale > last || scale == 1, "it only grows")
                    #expect(scale <= 1)
                    last = scale
                    guard radius < closeUp.rest else {
                        #expect(CATransform3DIsIdentity(closeUp.transform(at: radius, in: picture.size)))
                        continue
                    }
                    let shown = CGRect(
                        x: seen.middle.x - seen.reach, y: seen.middle.y - seen.reach,
                        width: 2 * seen.reach, height: 2 * seen.reach
                    )
                    #expect(picture.insetBy(dx: -0.01, dy: -0.01).contains(shown), "\(radius)")
                }
            }
        }
        let closeUp = try #require(CloseUp(
            on: CGRect(x: 250, y: 500, width: 100, height: 120),
            in: CGRect(x: 0, y: 0, width: 440, height: 956), centre: centre
        ))
        for radius in [1, 15, 30, 45] {
            let seen = closeUp.seen(at: CGFloat(radius))
            let off = hypot(seen.middle.x - 300, seen.middle.y - 560)
            #expect(off + 40 < seen.reach, "the head is in the circle, and not at its edge")
        }
        // What is in the middle of what is seen is drawn in the middle of the circle.
        let size = CGSize(width: 440, height: 956)
        let drawn = CATransform3DGetAffineTransform(closeUp.transform(at: 80, in: size))
        let seen = closeUp.seen(at: 80)
        let at = CGPoint(x: seen.middle.x - 220, y: seen.middle.y - 478).applying(drawn)
        #expect(abs(at.x + 220 - centre.x) < 0.01 && abs(at.y + 478 - centre.y) < 0.01)
    }

    /// The picture goes by the same clock as the circle.
    @Test func theSpringIsTheSystemsOwn() {
        let spring = Spring(duration: IrisMove.opening, bounce: 0)
        for time in stride(from: 0.0, through: 0.8, by: 0.05) {
            #expect(abs(
                IrisMove.sprung(at: time, duration: IrisMove.opening)
                    - spring.value(target: 1.0, time: time)
            ) < 0.001)
        }
    }

    // MARK: The landing

    /// Whatever stands on the earth when the feed is ready, the first post fills
    /// the glass two seconds later.
    @Test func theLandingIsNeverLate() {
        // From the picture that is only just opening to one that is long open.
        for left in stride(from: IrisMove.opening, through: -3, by: -0.1) {
            let stand = Landing.stand(left: left)
            let spent = stand + 0.1
            #expect(stand + (IrisMove.opening - left) >= 0.5 || stand >= 0.6)
            let landed = spent + Landing.flight(after: spent) + IrisMove.landed
            #expect(landed <= Landing.latest + 0.001)
        }
        #expect(Landing.flight(after: 0.1) == 1)
    }
}
