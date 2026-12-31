import Foundation
import Testing

@testable import ReplayCore

/// Four months abroad with a camera are no home, however many days of them there are.
@Suite("A long stay is not where somebody lives")
struct StayTests {
    /// Towns that never were, in the open sea and a day apart.
    private static let home = Coordinate(latitude: -30.0, longitude: -20.0)
    private static let abroad = Coordinate(latitude: -36.0, longitude: -12.0)

    private func pictures(_ days: [Int], at spot: Coordinate) -> [AssetRecord] {
        days.map { day in
            AssetRecord(
                stableID: "\(spot.latitude) \(day)",
                creationDate: Date(timeIntervalSince1970: 1_714_564_800 + Double(day) * 86_400),
                coordinate: spot, timeZoneIdentifier: "UTC"
            )
        }
    }

    /// Where they live, with a picture every ten days at home and every other day of the stay.
    private func livedIn(
        before: Int = 20, after: Int = 20, stay: Int = 60, every step: Int = 2, at spot: Coordinate = abroad
    ) -> Coordinate? {
        let last = 200 + stay * step
        return PlaceIdentity.build(
            assets: pictures((0..<before).map { 200 - 10 * ($0 + 1) }, at: Self.home)
                + pictures((0..<stay).map { 200 + step * $0 }, at: spot)
                + pictures((0..<after).map { last + 10 * $0 }, at: Self.home),
            deviceTimeZone: .gmt
        ).livedInHome?.centre
    }

    private func isHome(_ found: Coordinate?, _ spot: Coordinate = home) -> Bool {
        found.map { ReplayGeography.distanceKilometers(from: $0, to: spot) < 1 } == true
    }

    @Test("Whoever went abroad for four months and came back lives where they came back to")
    func cameBack() {
        #expect(isHome(livedIn()))
        #expect(isHome(livedIn(after: 12)), "four months later")
    }

    @Test("While they are away, and in the first weeks after it, nobody can say that it is over")
    func notOver() {
        #expect(isHome(livedIn(before: 40, after: 0), Self.abroad))
        #expect(isHome(livedIn(before: 36, after: 5), Self.abroad))
    }

    @Test("Whoever moved there lives there, also when the old town is older")
    func moved() {
        #expect(isHome(livedIn(before: 40, after: 3), Self.abroad))
    }

    @Test("More than a year is no stay")
    func years() {
        #expect(isHome(livedIn(stay: 60, every: 8), Self.abroad))
    }

    private func home(of assets: [AssetRecord]) -> Coordinate? {
        PlaceIdentity.build(assets: assets, deviceTimeZone: .gmt).livedInHome?.centre
    }

    /// A few streets on is another place, and the days in the first flat are over.
    private static func flat(_ number: Double, in town: Coordinate) -> Coordinate {
        Coordinate(latitude: town.latitude + 0.03 * number, longitude: town.longitude)
    }

    @Test("Whoever changes flats in one town lives there, however often they are at their parents'")
    func flats() {
        let found = home(of: pictures((0..<30).map { 10 * $0 }, at: Self.flat(0, in: Self.home))
            + pictures((0..<60).map { 310 + 5 * $0 }, at: Self.flat(1, in: Self.home))
            + pictures((0..<30).map { 620 + 10 * $0 }, at: Self.flat(2, in: Self.home))
            + pictures((0..<45).map { 3 + 20 * $0 }, at: Self.abroad))
        #expect(isHome(found, Self.flat(1, in: Self.home)))
    }

    @Test("Whoever moved, and then once more in the new town, lives in the new town")
    func movedTwice() {
        let found = home(of: pictures((0..<40).map { 5 * $0 }, at: Self.home)
            + pictures((0..<60).map { 210 + 5 * $0 }, at: Self.flat(0, in: Self.abroad))
            + pictures((0..<40).map { 520 + 8 * $0 }, at: Self.flat(1, in: Self.abroad))
            + pictures((0..<16).map { 515 + 20 * $0 }, at: Self.home))
        #expect(isHome(found, Self.abroad))
    }

    @Test("A weekend there a year later does not make the stay longer")
    func again() {
        #expect(isHome(home(of: pictures((0..<20).map { 10 * $0 }, at: Self.home)
            + pictures((0..<60).map { 200 + 2 * $0 } + [640, 641], at: Self.abroad)
            + pictures((0..<30).map { 325 + 12 * $0 }, at: Self.home))))
    }

    @Test("Another quarter of the same town is no journey")
    func nextDoor() {
        let quarter = Coordinate(latitude: -30.05, longitude: -20.0)
        #expect(isHome(livedIn(at: quarter), quarter))
    }

    /// The town they went to stands over its pictures, and home over none.
    @Test("The town of the stay has its name, and home has none")
    func names() throws {
        let stay = pictures((0..<60).map { 200 + 2 * $0 }, at: Self.abroad)
        let assets = pictures((0..<20).map { 10 * $0 } + (0..<20).map { 320 + 10 * $0 }, at: Self.home) + stay
        let namer = PlaceNamer(
            resolver: try GazetteerFixture.resolver([
                GazetteerFixture.town("Harbour City", -36.0, -12.0, population: 2_592_413),
                GazetteerFixture.town("Home Town", -30.0, -20.0, population: 1_592_413),
            ]),
            assets: assets, signals: [:],
            placeIdentity: PlaceIdentity.build(assets: assets, deviceTimeZone: .gmt), deviceTimeZone: .gmt
        )
        #expect(namer.name(for: [stay[4]]).town == "Harbour City")
        #expect(namer.name(for: [assets[4]]).town == nil)
    }
}
