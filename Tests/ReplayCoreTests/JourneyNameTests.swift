import Foundation
import Testing
@testable import ReplayCore

/// What stands over a post that no one town is true of. All of these towns are in the open sea.
@Suite("What a journey is called")
struct JourneyNameTests {
    private typealias Fixture = GazetteerFixture

    private static let home = Coordinate(latitude: -30, longitude: -20)
    private static let north = Coordinate(latitude: -36, longitude: -12)
    private static let nearby = Coordinate(latitude: -36.2, longitude: -12)
    private static let south = Coordinate(latitude: -38, longitude: -12)
    /// A city, and a quarter of it that has a name of its own.
    private static let city = Coordinate(latitude: -34, longitude: -16)
    private static let quarter = Coordinate(latitude: -34.11, longitude: -16)

    private static func resolver() throws -> PlaceNameResolver {
        func town(_ name: String, _ at: Coordinate, _ people: UInt32 = 60_000) -> Fixture.Row {
            Fixture.town(name, at.latitude, at.longitude, population: people)
        }
        return try Fixture.resolver([
            town("Home Town", home), town("North Haven", north), town("Mill Haven", nearby),
            town("South Haven", south), town("Great Haven", city, 9_000_000), town("Old Quay", quarter, 330_000),
        ])
    }

    /// A picture on that day, or on none that is known where.
    private struct Shot {
        var at: Coordinate?
        var day: Double
    }

    private func asset(_ id: String, _ shot: Shot) -> AssetRecord {
        AssetRecord(
            stableID: id, creationDate: Date(timeIntervalSince1970: 1_717_243_200 + shot.day * 86_400),
            coordinate: shot.at, timeZoneIdentifier: "UTC"
        )
    }

    /// The post of these, told by somebody who was on thirty-two days at home, or on none.
    private func post(_ shots: [Shot], isHomeKnown: Bool = true, elsewhere: [Shot] = []) throws -> PostSpec {
        let members = shots.enumerated().map { asset("m\($0)", $1) }
        let others = elsewhere.enumerated().map { asset("e\($0)", $1) }
            + (isHomeKnown ? (0..<32).map { asset("h\($0)", Shot(at: Self.home, day: -40 - Double($0))) } : [])
        let roll = members + others
        let namer = PlaceNamer(
            resolver: try Self.resolver(), assets: roll, signals: [:],
            placeIdentity: PlaceIdentity.build(assets: roll, deviceTimeZone: .gmt), deviceTimeZone: .gmt
        )
        let dates = members.map(\.creationDate)
        var spec = PostSpec(
            id: "p", archetype: .photoDump, orderedAssetIDs: members.map(\.stableID), cropRects: [:],
            headline: "", subhead: "", trackID: "t", seed: 1,
            provenance: PostProvenance(lens: .trip, clusterID: "c", candidateID: "c"), cohesionScore: 1
        )
        spec = spec.saying(CaptionInputs(
            startDate: dates.min()!, endDate: dates.max()!, season: .summer, timeZoneIdentifier: "UTC",
            assetCount: members.count
        ))
        return namer.withItsJourney(spec, of: members)
    }

    private func said(_ shots: [Shot], isHomeKnown: Bool = true, elsewhere: [Shot] = []) throws -> String? {
        try post(shots, isHomeKnown: isHomeKnown, elsewhere: elsewhere)
            .caption(for: Locale(identifier: "en_US")).place
    }

    /// From where to where, whichever picture opens the post.
    @Test func aJourneyRunsFromTownToTown() throws {
        let way = [Shot(at: Self.south, day: 3), Shot(at: Self.north, day: 1), Shot(at: Self.nearby, day: 2)]
        #expect(try said(way) == "North Haven to South Haven")
        #expect(try said(way, isHomeKnown: false) == "North Haven to South Haven")
        #expect(try post(way).headline == "North Haven to South Haven")
        #expect(try post(way).subhead == "June 2 to 4, 2024")
        // One of them does not know where it was.
        #expect(try said(way + [Shot(at: nil, day: 2.01)]) == "North Haven to South Haven")
    }

    /// There and back again is no way from one to another, nor are towns side by side.
    @Test func whereItIsNoWayNothingIsSaid() throws {
        let north = Shot(at: Self.north, day: 1), south = Shot(at: Self.south, day: 2)
        #expect(try said([north, south, Shot(at: Self.north, day: 3)]) == nil)
        #expect(try said([north, Shot(at: Self.nearby, day: 2)]) == nil)
        // Not one journey.
        #expect(try said([north, Shot(at: Self.south, day: 30)]) == nil)
        // Most of them do not say where they were.
        #expect(try said([north, south, Shot(at: nil, day: 1.5), Shot(at: nil, day: 1.6)]) == nil)
        // From home to somewhere is where they went.
        #expect(try said([Shot(at: Self.home, day: 0), south]) == nil)
    }

    /// Half in the city and half in a quarter of it were in the city.
    @Test func aCityIsTrueOfItsQuarters() throws {
        let both = [Shot(at: Self.city, day: 1), Shot(at: Self.quarter, day: 2)]
        #expect(try said(both) == "Great Haven")
        #expect(try said(both.reversed().map { Shot(at: $0.at, day: 3 - $0.day) }) == "Great Haven")
        #expect(try post(both).captionInputs?.placeName == "Great Haven")
    }

    /// The picture of the first town may be the one that goes.
    @Test func aWayThatLostAnEndIsNoneAnyMore() throws {
        let shots = [
            Shot(at: Self.north, day: 1), Shot(at: Self.nearby, day: 2), Shot(at: Self.south, day: 3),
            Shot(at: Self.south, day: 4),
        ]
        let whole = try post(shots)
        let left = whole.removing(
            ["m0"], assets: Dictionary(uniqueKeysWithValues: shots.enumerated().map { ("m\($0)", asset("m\($0)", $1)) }),
            deviceTimeZone: .gmt, configuration: .default
        )
        #expect(left?.captionInputs?.route == nil)
        #expect(left?.headline == "June 3 to 5, 2024")
    }

    /// A file from before knows none, and a new one keeps it.
    @Test func itIsSavedWithThePost() throws {
        let inputs = try #require(try post([Shot(at: Self.north, day: 1), Shot(at: Self.south, day: 2)]).captionInputs)
        let data = try JSONEncoder().encode(inputs)
        #expect(try JSONDecoder().decode(CaptionInputs.self, from: data) == inputs)
        var old = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(old.removeValue(forKey: "route") != nil)
        let read = try JSONDecoder().decode(CaptionInputs.self, from: JSONSerialization.data(withJSONObject: old))
        #expect(read.route == nil)
    }

    /// The whole way: thirty-two days at home, and four days from one town to another.
    @Test func theFeedSaysIt() throws {
        let (roll, signals) = InventedRoll.days(36, framesPerDay: 4)
        let assets = roll.enumerated().map { offset, frame in
            var frame = frame
            let day = offset / 4
            frame.creationDate = Date(
                timeIntervalSince1970: 1_717_243_200 + Double(offset % 4) * 600
                    + 86_400 * Double(day < 32 ? day * 9 : 400 + day)
            )
            frame.coordinate = day < 32 ? Self.home : day < 34 ? Self.north : Self.south
            return frame
        }
        var input = InventedRoll.input(assets: assets, signals: signals)
        input.placeNames = try Self.resolver()
        let first = Set(assets[128..<136].map(\.stableID)), last = Set(assets[136...].map(\.stableID))
        let both = ReplayPipeline.run(input).state.queue.filter {
            !first.isDisjoint(with: $0.orderedAssetIDs) && !last.isDisjoint(with: $0.orderedAssetIDs)
        }
        #expect(!both.isEmpty)
        #expect(both.allSatisfy { $0.headline == "North Haven to South Haven" }, "\(both.map(\.headline))")
    }
}
