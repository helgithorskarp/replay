import Foundation
import ReplayCore
import simd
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
        _ id: Int, _ subject: OpeningPicture.Subject, light: Int?
    ) -> OpeningPicture {
        OpeningPicture(id: "post-\(id)", assetID: "\(id)", subject: subject, light: light)
    }

    @Test func peopleComeFirstAndNoLightTwiceInARow() {
        let pictures = [
            picture(0, .scene, light: 0), picture(1, .person, light: 1),
            picture(2, .animal, light: 2), picture(3, .person, light: 1),
            picture(4, .person, light: nil),
        ]
        var shown: Set<String> = [], lately: [Int] = [], order: [String] = []
        while let next = OpeningPicture.next(of: pictures, shown: shown, lately: lately) {
            order.append(next.assetID)
            shown.insert(next.assetID)
            if let light = next.light { lately.append(light) }
        }
        #expect(order == ["1", "4", "2", "0", "3"])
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
