import Foundation
import Testing
@testable import ReplayCore

/// What stands over a post that would say only its date. All of these towns and lands are in
/// the open sea.
@Suite("Islands, parks and lakes")
struct LandsTests {
    private typealias Fixture = GazetteerFixture

    private static func spot(_ latitude: Double, _ longitude: Double) -> Coordinate {
        Coordinate(latitude: latitude, longitude: longitude)
    }

    /// Far from everything here.
    private static let home = spot(-30, -20)

    private static let towns: [Fixture.Row] = [
        // Three on one island, too far from each other to name each other's pictures.
        Fixture.town("West Landing", -36, -12.2, population: 2_000),
        Fixture.town("East Landing", -36, -11.8, population: 2_000),
        Fixture.town("South Landing", -36.2, -12, population: 2_000),
        // At the end of a lake.
        Fixture.town("Lake Head", -38, -12, population: 2_000),
        // A city, and two quarters of it that have a name of their own.
        Fixture.town("Great Haven", -34, -16, population: 9_000_000),
        Fixture.town("Old Quay", -34.11, -16, population: 330_000),
        Fixture.town("New Quay", -33.89, -16, population: 330_000),
        Fixture.town("Home Town", -30, -20, population: 60_000),
    ]

    private static let list = """
        # A line that explains the others.
        Three Landings|island|XX|-35.9 -12.3,-35.9 -11.7,-36.3 -11.9,-36.3 -12.1||
        Long Water|lake|XX|-38.2 -12.02,-38.2 -11.98,-38.03 -11.98,-38.03 -12.02||-38 -12 2.5
        Bent Park|park|XX|-40 -12,-40 -11.4,-40.1 -11.4,-40.1 -11.9,-40.5 -11.9,-40.5 -12|2|
        Wide Region|region|XX|-41 -13,-41 -10,-39 -10,-39 -13||
        Lone Rock|mountain|XX|-42 -12 3||
        Bare Rock|mountain|XX|-42 -12 3||
        Date Island|island|XX|35.2 179.8,35.2 -179.8,34.8 -179.8,34.8 179.8||
        Cold Island|island|XX|78.5 -2 30||
        Small Island|island|XX|-44 -12 10||

        """

    /// A picture on that day, or on none that is known where.
    private struct Shot {
        var at: Coordinate?
        var day: Double
    }

    private static func shots(_ spots: [Coordinate?], from day: Double = 1) -> [Shot] {
        spots.enumerated().map { Shot(at: $1, day: day + Double($0) / 24) }
    }

    private static func living(at spot: Coordinate) -> [Shot] {
        (0..<32).map { Shot(at: spot, day: -40 - Double($0)) }
    }

    private func asset(_ id: String, _ shot: Shot) -> AssetRecord {
        AssetRecord(
            stableID: id,
            creationDate: Date(timeIntervalSince1970: 1_717_243_200 + shot.day * 86_400),
            coordinate: shot.at, timeZoneIdentifier: "UTC"
        )
    }

    /// The post of these in a library that also holds `elsewhere`.
    private func post(
        _ shots: [Shot], elsewhere: [Shot] = living(at: home), list: String = Self.list,
        towns: [Fixture.Row] = Self.towns, gatheredOf parts: [Int]? = nil,
        cluster: String = "c", archetype: PostArchetype = .photoDump,
        change: (inout CaptionInputs) -> Void = { _ in }
    ) throws -> PostSpec {
        let members = shots.enumerated().map { asset("m\($0)", $1) }
        let roll = members + elsewhere.enumerated().map { asset("e\($0)", $1) }
        let namer = PlaceNamer(
            resolver: try Fixture.resolver(towns, lands: Lands(list)), assets: roll, signals: [:],
            placeIdentity: PlaceIdentity.build(assets: roll, deviceTimeZone: .gmt),
            deviceTimeZone: .gmt
        )
        let dates = members.map(\.creationDate)
        var inputs = CaptionInputs(
            startDate: dates.min()!, endDate: dates.max()!, season: .summer,
            timeZoneIdentifier: "UTC", assetCount: members.count
        )
        let named = namer.name(for: members)
        (inputs.placeName, inputs.venueName) = (named.town, named.venue)
        change(&inputs)
        var spec = PostSpec(
            id: "p", archetype: archetype, orderedAssetIDs: members.map(\.stableID),
            cropRects: [:], headline: "", subhead: "", trackID: "t", seed: 1,
            provenance: PostProvenance(lens: .trip, clusterID: cluster, candidateID: "c"),
            cohesionScore: 1
        ).saying(inputs)
        if let parts {
            spec.provenance.clusterID = "gathered:m0"
            var left = spec.orderedAssetIDs[...]
            spec.madeOf = parts.map { count in
                var part = spec
                (part.orderedAssetIDs, left) = (Array(left.prefix(count)), left.dropFirst(count))
                return part
            }
        }
        return namer.withItsJourney(spec, of: members)
    }

    private func said(
        _ spots: [Coordinate?], elsewhere: [Shot] = living(at: home), list: String = Self.list
    ) throws -> String? {
        try post(Self.shots(spots), elsewhere: elsewhere, list: list)
            .caption(for: Locale(identifier: "en_US")).place
    }

    // MARK: - Which land

    /// Inside its corners, and a little beyond them. The other half of the box around them is
    /// another place.
    @Test func aParkIsAsLargeAsItsOutline() throws {
        let park = "Bent Park|park|XX|-40 -12,-40 -11.4,-40.1 -11.4,-40.1 -11.9,-40.5 -11.9,-40.5 -12|2|"
        let (west, north) = (Self.spot(-40.4, -11.95), Self.spot(-40.05, -11.5))
        #expect(try said([west, north], list: park) == "Bent Park")
        #expect(try said([west, Self.spot(-40.4, -11.88)], list: park) == "Bent Park")
        #expect(try said([west, Self.spot(-40.4, -11.6)], list: park) == nil)
        let told = try post(Self.shots([west, north]), list: park)
        #expect(told.headline == "Bent Park" && told.subhead == "June 2, 2024")
    }

    @Test func anIslandIsTrueOfAllItsTowns() throws {
        let towns = [Self.spot(-36, -12.2), Self.spot(-36, -11.8), Self.spot(-36.2, -12)]
        for town in towns { #expect(try said([town])?.hasSuffix("Landing") == true) }
        let days = towns.enumerated().map { Shot(at: $1, day: Double($0)) }
        #expect(try post(days).headline == "Three Landings")
        #expect(try post(days, list: "").headline == "June 1 to 3, 2024")
    }

    @Test func aTownAtTheEndOfALakeIsTheLakes() throws {
        let day = [Self.spot(-38.15, -12), Self.spot(-38, -12)]
        #expect(try said(day) == "Long Water")
        let alone = "Long Water|lake|XX|-38.2 -12.02,-38.2 -11.98,-38.03 -11.98,-38.03 -12.02||"
        #expect(try said(day, list: alone) == nil)
    }

    /// The smallest that holds every picture, and of two of one size the first by name.
    @Test func ofTwoLandsTheSmallerIsSaid() throws {
        let (park, beside) = (Self.spot(-40.4, -11.95), Self.spot(-40.4, -11.5))
        #expect(try said([park, park]) == "Bent Park")
        #expect(try said([park, beside]) == "Wide Region")
        #expect(try said([Self.spot(-42, -12)]) == "Bare Rock")
    }

    @Test func aLandMayLieAcrossTheDateLine() throws {
        #expect(try said([Self.spot(35, 179.9), Self.spot(35, -179.9)]) == "Date Island")
        #expect(try said([Self.spot(35, -179.9), Self.spot(35, 179.9)]) == "Date Island")
        #expect(try said([Self.spot(35, 179.7)]) == nil)
        #expect(try said([Self.spot(35, -179.7)]) == nil)
    }

    /// A degree of longitude is 22 kilometres there.
    @Test func farNorthACircleIsStillRound() throws {
        #expect(try said([Self.spot(78.5, -0.8), Self.spot(78.5, -3.2)]) == "Cold Island")
        #expect(try said([Self.spot(78.5, -0.6)]) == nil)
        #expect(try said([Self.spot(78.8, -2)]) == nil)
    }

    // MARK: - True of every picture

    @Test func halfOfThemHaveToKnowWhereTheyWere() throws {
        let park = Self.spot(-40.4, -11.95)
        #expect(try said([park, park, nil, nil]) == "Bent Park")
        #expect(try said([park, nil, park, nil, nil]) == nil)
        // The cover goes by the picture taken next to it.
        #expect(try said([nil, park]) == "Bent Park")
        // What was taken beside one of them was taken somewhere else.
        let away = [Shot(at: Self.spot(-45, -5), day: 1 + 2.1 / 24)]
        #expect(try said([park, park, nil], elsewhere: Self.living(at: Self.home) + away) == nil)
        #expect(try said([nil, nil]) == nil)
    }

    /// Lone pictures of one month can each be from anywhere. What a journey left over is not
    /// that, nor is a picture with another beside it that knows the place.
    @Test func ofAMonthEveryPictureHasToKnow() throws {
        let island = Self.spot(-44, -11.95), (middle, old) = (Self.spot(-34, -16), Self.spot(-34.11, -16))
        func said(
            _ spots: [Coordinate?], of parts: [Int]?, apart: Double = 3, beside: [Shot] = []
        ) throws -> String? {
            let days = spots.enumerated().map { Shot(at: $1, day: 1 + apart * Double($0)) }
            return try post(days, elsewhere: Self.living(at: Self.home) + beside, gatheredOf: parts)
                .caption(for: Locale(identifier: "en_US")).place
        }
        let lone = [1, 1, 1, 1]
        #expect(try said([island, island, island, island], of: lone) == "Small Island")
        #expect(try said([island, island, nil, nil], of: lone) == nil)
        #expect(try said([island, island, nil, nil], of: [2, 2], apart: 2) == "Small Island")
        #expect(try said([island, island, nil, nil], of: [2, 2]) == nil, "no journey is that long")
        #expect(try said([island, island, nil, island], of: lone, beside: [Shot(at: island, day: 7.04)]) == "Small Island")
        #expect(try said([middle, old, middle, old], of: lone) == "Great Haven")
        #expect(try said([middle, old, nil, nil], of: lone) == nil)
        // One in the middle of a stay is of the stay. After the last day they may have gone home,
        // and so they had when something of the next day was taken there.
        #expect(try said([island, nil, island, island], of: lone, apart: 2) == "Small Island")
        #expect(try said([middle, nil, old, middle], of: lone, apart: 2) == "Great Haven")
        #expect(try said([island, island, island, nil], of: lone, apart: 2) == nil)
        let atHome = [Shot(at: Self.home, day: 4)]
        #expect(try said([island, nil, island, island], of: lone, apart: 2, beside: atHome) == nil)
        // On the day they came they were still at home before it, and on the day they left
        // they were at home after it.
        let evening = Shot(at: island, day: 3.3), morning = Shot(at: island, day: 2.7)
        for (beside, name) in [
            ([evening], "Small Island"), ([Shot(at: Self.home, day: 2.2), evening], nil),
            ([morning], "Small Island"), ([morning, Shot(at: Self.home, day: 3.9)], nil),
            ([Shot(at: Self.home, day: 2.7), evening], nil),
            // At home early and late on the same day, and on the island between.
            ([Shot(at: Self.home, day: 2.55), morning, evening, Shot(at: Self.home, day: 3.45)], "Small Island"),
        ] {
            #expect(try said([island, nil, island, island], of: lone, apart: 2, beside: beside) == name)
        }
        #expect(try said([island, island, island, nil], of: lone, apart: 2, beside: [Shot(at: island, day: 6.8)]) == nil)
    }

    /// The first picture is asked no less than the others: hours before they came it was taken at
    /// home, and between two days there on the island, whichever place it has in the post.
    @Test func ofAMonthTheFirstPictureHasToKnowToo() throws {
        let (island, home) = (Self.spot(-44, -11.95), Self.home)
        let (middle, old) = (Self.spot(-34, -16), Self.spot(-34.11, -16))
        func said(
            _ there: [Coordinate], on days: [Double], beside: [Shot], isCover: Bool, inAMonth: Bool = false
        ) throws -> String? {
            var shots = zip(there, days).map { Shot(at: $0, day: $1) }
            shots.insert(Shot(at: nil, day: 3), at: isCover ? 0 : 1)
            return try post(
                shots, elsewhere: Self.living(at: home) + beside,
                gatheredOf: inAMonth ? nil : shots.map { _ in 1 }, cluster: inAMonth ? "month:2024-06" : "c"
            ).caption(for: Locale(identifier: "en_US")).place
        }
        for isCover in [true, false] {
            for (spots, name) in [(Array(repeating: island, count: 4), "Small Island"), ([middle, old, old, middle], "Great Haven")] {
                for hours in [2.0, 5] {
                    // They came that day, and they left that day.
                    let came = [Shot(at: home, day: 3 - (hours + 1) / 24), Shot(at: spots[0], day: 3 + hours / 24)]
                    let left = [Shot(at: spots[0], day: 3 - hours / 24), Shot(at: home, day: 3 + (hours + 1) / 24)]
                    #expect(try said(spots, on: [4, 5, 6, 7], beside: came, isCover: isCover) == nil)
                    #expect(try said(spots, on: [-1, 0, 1, 2], beside: left, isCover: isCover) == nil)
                    #expect(try said(spots, on: [4, 5, 6, 7], beside: came, isCover: isCover, inAMonth: true) == nil)
                }
                // In the middle of the stay, with nothing taken near it.
                let stay = [Shot(at: spots[0], day: 2.6), Shot(at: spots[0], day: 3.4)]
                #expect(try said(spots, on: [1, 5, 6, 7], beside: stay, isCover: isCover) == name)
                // Next to one that knows.
                #expect(try said(spots, on: [4, 5, 6, 7], beside: [Shot(at: spots[0], day: 3.05)], isCover: isCover) == name)
            }
        }
        // Where the pictures belong to one day the first one may look further, as for a town.
        let day = [Shot(at: nil, day: 3), Shot(at: island, day: 3 + 5.0 / 24), Shot(at: island, day: 3.25)]
        #expect(try post(day).headline == "Small Island")
    }

    /// Nor does a series of one thing, a page of what a season left over, or a then and now
    /// say where the others were taken. A journey does.
    @Test func ofASeriesEveryPictureHasToKnow() throws {
        let island = Self.spot(-44, -11.95), (middle, old) = (Self.spot(-34, -16), Self.spot(-34.11, -16))
        func said(
            _ spots: [Coordinate?], on days: [Double], _ cluster: String, _ archetype: PostArchetype = .photoDump
        ) throws -> String? {
            try post(zip(spots, days).map { Shot(at: $0, day: $1) }, cluster: cluster, archetype: archetype)
                .caption(for: Locale(identifier: "en_US")).place
        }
        let days = [1.0, 3, 40, 70]
        for cluster in ["subject:pet:2024-Q2", "month:2024-06:footnotes", "quarter:2024-Q2:residue", "season:2024-summer"] {
            #expect(try said([island, island, nil, nil], on: days, cluster) == nil, "\(cluster)")
            #expect(try said([middle, old, nil, nil], on: days, cluster) == nil, "\(cluster)")
            #expect(try said([island, island, island, island], on: days, cluster) == "Small Island", "\(cluster)")
        }
        #expect(try said([island, nil], on: [1, 800], "c", .thenAndNow) == nil)
        #expect(try said([island, island], on: [1, 800], "c", .thenAndNow) == "Small Island")
        #expect(try said([island, island, nil, nil], on: [1, 3, 4, 6], "trip:2024-06") == "Small Island")
        // They may be long away from it after more days than that.
        for cluster in ["trip:2024-06", "occasion:trip:2024-06:folded"] {
            #expect(try said([island, island, nil, nil], on: [1, 3, 20, 22], cluster) == nil)
            #expect(try said([island, island, island, island], on: [1, 3, 20, 22], cluster) == "Small Island")
        }
    }

    /// The land was said of all of them together, so it is true of those that are left. What
    /// only one of them knew leaves with that one.
    @Test(arguments: [["", "", ""], ["", "South Landing", "West Landing"]])
    func aLandStaysWhenAPictureIsDeleted(_ towns: [String]) throws {
        let spots = [(-36, -12.2), (-36, -11.8), (-36.2, -12), (-36, -12.2)].map(Self.spot)
        let days = Self.shots(spots)
        var whole = try post(days, gatheredOf: [2, 1, 1])
        for at in towns.indices {
            whole.madeOf?[at].captionInputs?.placeName = towns[at].isEmpty ? nil : towns[at]
            whole.madeOf?[at].captionInputs?.venueName = nil
        }
        let assets = Dictionary(uniqueKeysWithValues: days.enumerated().map {
            ("m\($0)", asset("m\($0)", $1))
        })
        func left(_ post: PostSpec, without gone: String) -> String? {
            post.removing(
                [gone], assets: assets, deviceTimeZone: .gmt, configuration: .default, wereDeleted: true
            )?.caption(for: Locale(identifier: "en_US")).place
        }
        #expect(whole.caption(for: Locale(identifier: "en_US")).place == "Three Landings")
        for gone in assets.keys { #expect(left(whole, without: gone) == "Three Landings") }
        whole.madeOf?[1].captionInputs?.venueName = "Three Landings"
        #expect(left(whole, without: "m2") == nil)
    }

    /// Also when all that is left is one of the posts it was made of, unless that one knows
    /// better.
    @Test(arguments: [[2, 1], [3, 1], [2, 2], [1, 1, 1]], [true, false])
    func aNameStaysWhenOnePartIsLeft(_ parts: [Int], isALand: Bool) throws {
        let count = parts.reduce(0, +)
        let spots = isALand
            ? Array(repeating: Self.spot(-44, -11.95), count: count)
            : (0..<count).map { $0 % 2 == 0 ? Self.spot(-34, -16) : Self.spot(-34.11, -16) }
        let name = isALand ? "Small Island" : "Great Haven"
        let days = Self.shots(spots)
        var whole = try post(days, gatheredOf: parts)
        for at in parts.indices {
            whole.madeOf?[at].captionInputs?.venueName = nil
            whole.madeOf?[at].captionInputs?.placeName = nil
        }
        let assets = Dictionary(uniqueKeysWithValues: days.enumerated().map {
            ("m\($0)", asset("m\($0)", $1))
        })
        func left(_ post: PostSpec) -> String? {
            post.removing(
                Set((whole.madeOf ?? []).dropFirst().flatMap(\.orderedAssetIDs)), assets: assets,
                deviceTimeZone: .gmt, configuration: .default, wereDeleted: true
            )?.caption(for: Locale(identifier: "en_US")).place
        }
        #expect(whole.caption(for: Locale(identifier: "en_US")).place == name)
        #expect(left(whole) == name)
        var other = whole
        other.madeOf?[1].captionInputs?.venueName = isALand ? name : nil
        other.madeOf?[1].captionInputs?.placeName = isALand ? nil : name
        #expect(left(other) == nil, "what only the other one knew leaves with it")
        other.madeOf?[0].captionInputs?.placeName = "West Landing"
        #expect(left(other) == "West Landing")
    }

    // MARK: - Where somebody lives

    @Test func whereSomebodyLivesNoLandIsSaid() throws {
        let island = [Self.spot(-44, -11.95), Self.spot(-44, -11.95)]
        #expect(try said(island) == "Small Island")
        // On it, 12 km off it, and far enough.
        for (home, name) in [(-44.06, nil), (-44.2, nil), (-44.3, "Small Island")] {
            #expect(try said(island, elsewhere: Self.living(at: Self.spot(home, -12))) == name)
        }
        // Half of the pictures are from home.
        #expect(try said([Self.home, Self.spot(-30.2, -20)], list: "Home Bay|coast|XX|-30.3 -20 1|50|") == nil)
    }

    /// Somebody with few pictures lives somewhere too.
    @Test func norWhereSomebodyWithFewPicturesLives() throws {
        func now(and then: Coordinate) -> [Shot] {
            (1...7).map { Shot(at: then, day: Double($0) * -31) }
        }
        let island = [Self.spot(-44, -11.95), Self.spot(-44, -11.95)]
        #expect(try said(island, elsewhere: now(and: Self.spot(-44.06, -12))) == nil)
        #expect(try said(island, elsewhere: now(and: Self.home)) == "Small Island")
    }

    @Test func aParkTheyGoToAllTheTimeIsNotSaid() throws {
        let walk = [Self.spot(-40.05, -11.5), Self.spot(-40.05, -11.5)]
        func visits(_ count: Int) -> [Shot] {
            (0..<count).map { Shot(at: Self.spot(-40.45, -11.95), day: -100 - 10 * Double($0)) }
        }
        #expect(try said(walk, elsewhere: Self.living(at: Self.home) + visits(8)) == nil)
        #expect(try said(walk, elsewhere: Self.living(at: Self.home) + visits(3)) == "Bent Park")
    }

    /// A wide land is only said of a stay, whether or not a home is known, and any other as
    /// ever.
    @Test func aStayIsNotALife() throws {
        func days(_ count: Int, _ spot: Coordinate) -> [Shot] {
            // Always somewhere else, so that none of it looks like a home.
            (0..<count).map { Shot(at: Self.spot(spot.latitude + 0.02 * Double($0 % 15), spot.longitude), day: -1 - Double($0)) }
        }
        let north = Self.spot(78.35, -2), park = Self.spot(-40.45, -11.95)
        #expect(try said([north], elsewhere: days(29, north)) == "Cold Island")
        #expect(try said([north], elsewhere: days(30, north)) == nil)
        #expect(try said([park], elsewhere: days(30, park)) == "Bent Park")
        // A season of work there, with a house elsewhere.
        let house = (0..<220).map { Shot(at: Self.home, day: -300 - Double($0)) }
        #expect(try said([north], elsewhere: house + days(29, north)) == "Cold Island")
        #expect(try said([north], elsewhere: house + days(30, north)) == nil)
        #expect(try said([park], elsewhere: house + days(30, park)) == "Bent Park")
    }

    // MARK: - A land as large as a state

    /// 340 kilometres from north to south, with the three landings in it.
    private static let state = "Utah|region|XX|-35 -13.5,-35 -10.5,-38 -10.5,-38 -13.5||"
    private static let hills = spot(-37.5, -11)

    /// Three towns of one state in one day, and no one of them is true of it.
    @Test func whoVisitsSaysTheState() throws {
        let day = [Self.spot(-36, -12.2), Self.spot(-36, -11.8), Self.spot(-36.2, -12), Self.hills]
        #expect(try said(day, list: Self.state) == "Utah")
        #expect(try said(day, list: "") == nil)
        // The island is the smaller one, and the hills are not on it.
        #expect(try said(Array(day.prefix(3)), list: Self.list + Self.state) == "Three Landings")
        #expect(try said(day, list: Self.list + Self.state) == "Utah")
    }

    /// The days of a camera roll beside one post of the second day, as (day, where).
    private func saidInTheHills(_ days: [(Double, Coordinate)]) throws -> String? {
        try said([Self.hills, Self.hills], elsewhere: days.map { Shot(at: $1, day: $0) }, list: Self.state)
    }

    /// Always somewhere else, so that none of it looks like a home.
    private static func around(_ middle: Coordinate, _ days: some Sequence<Int>) -> [(Double, Coordinate)] {
        days.map { (Double($0), spot(middle.latitude + 0.1 * Double(abs($0) % 9), middle.longitude)) }
    }

    @Test func aVisitFromElsewhereSaysTheState() throws {
        let home = (40..<240).map { (-Double($0), Self.home) }, back = [(20.0, Self.home), (21, Self.home)]
        let middle = Self.spot(-37, -12)
        #expect(try saidInTheHills(home + back) == "Utah")
        #expect(try saidInTheHills(home + Self.around(middle, -10...12) + back) == "Utah")
        // They are still there.
        #expect(try saidInTheHills(home + Self.around(middle, -8...4)) == "Utah")
        // They were there in spring too.
        #expect(try saidInTheHills(home + Self.around(middle, -100 ... -95) + back) == "Utah")
        // Nobody knows where they live, but it does not look like here.
        #expect(try saidInTheHills([(-900, Self.home), (-400, Self.spot(-30, -25)), (300, Self.home)]) == "Utah")
    }

    /// The pictures of a new phone begin at home, and the next ones are from a holiday. Then
    /// most of its days are elsewhere.
    @Test(arguments: [14, 28])
    func aHolidayAwayMakesNoVisitOfTheirOwnState(_ length: Int) throws {
        let own = Self.around(Self.spot(-37, -12), stride(from: -5, through: 8, by: 2))
        #expect(try saidInTheHills(own + (10..<(10 + length)).map { (Double($0), Self.spot(10, 60)) }) == nil)
    }

    /// Whoever moved there some weeks ago has not gone home because they were across the border
    /// once, nor because their house stands between the border and the outline.
    @Test(arguments: [16, 20, 25, 28])
    func aDayAcrossTheBorderIsNoWayHome(_ since: Int) throws {
        let old = (40..<240).map { (-Double($0), Self.home) }
        let here = old + Self.around(Self.spot(-37, -12), stride(from: -since, to: 2, by: 2))
        #expect(try saidInTheHills(here) == nil)
        for spot in [Self.spot(-31, -19), Self.spot(-34.95, -12)] {
            #expect(try saidInTheHills(here + [(2, spot)]) == nil)
        }
        let atTheBorder = (0..<since).map { (-Double($0), Self.spot(-34.95, -12)) }
        #expect(try saidInTheHills(old + atTheBorder) == nil)
        // They are home again, or have been elsewhere for longer than any trip.
        #expect(try saidInTheHills(here + [(3, Self.spot(-30.1, -20))]) == "Utah")
        #expect(try saidInTheHills(here + [(3, Self.spot(-31, -19)), (17, Self.spot(-31, -19))]) == "Utah")
    }

    /// What is asked of a state is not asked of an island that people travel to, however large:
    /// there it is thirty days, as it was.
    @Test func aLargeIslandIsSaidAsEver() throws {
        func said(_ days: [(Double, Coordinate)], on list: String = "Crete|island|XX|-35 -13.5,-35 -10.5,-38 -10.5,-38 -13.5||") throws -> String? {
            try self.said([Self.hills, Self.hills], elsewhere: days.map { Shot(at: $1, day: $0) }, list: list)
        }
        let middle = Self.spot(-37, -12), old = (40..<240).map { (-Double($0), Self.home) }
        // A long holiday that goes on.
        for length in [12, 15, 22, 28] {
            let days = old + Self.around(middle, (1 - length)...1)
            #expect(try said(days) == "Crete", "\(length) days")
            #expect(try said(days, on: Self.state) == (length > 14 ? nil : "Utah"), "\(length) days")
        }
        #expect(try said(old + Self.around(middle, stride(from: -35, to: 2, by: 2)) + [(4, Self.home)]) == "Crete")
        // Nobody knows where they live, and they were there the year before.
        let trips = (0..<12).map(Double.init).map { trip -> (Double, Coordinate) in
            (-30 - 31 * trip, Self.spot(-30 + 0.9 * trip, -25 - trip))
        }
        #expect(try said(trips + Self.around(middle, -400 ... -395)) == "Crete")
        // They live 25 kilometres from it.
        #expect(try said((3..<60).map { (-Double($0), Self.spot(-34.775, -13)) }) == "Crete")
    }

    @Test func whoLivesInAStateDoesNotSayIt() throws {
        let town = Self.spot(-35.5, -13), middle = Self.spot(-37, -12), away = Self.spot(-31, -19)
        let old = (40..<240).map { (-Double($0), Self.home) }
        // A house 220 kilometres from the hills, and one across the border.
        #expect(try saidInTheHills((3..<60).map { (-Double($0), town) }) == nil)
        #expect(try saidInTheHills((3..<60).map { (-Double($0), Self.spot(-34.75, -13)) }) == nil)
        // Few pictures, in seven months.
        #expect(try saidInTheHills((1...7).map { (-31 * Double($0), town) }) == nil)
        // So few that nobody knows where they live: all of them here, or most.
        let few = Self.around(middle, stride(from: -300, to: -20, by: 31))
        #expect(try saidInTheHills(few) == nil)
        #expect(try saidInTheHills(few + [(-200, away), (-100, away)]) == nil)
        #expect(try saidInTheHills(few + Self.around(away, -250 ... -225)) == nil)
        // They moved there a month ago, and most of their pictures are of the town before.
        #expect(try saidInTheHills(old + Self.around(middle, stride(from: -26, to: 1, by: 3))) == nil)
        #expect(try saidInTheHills(old + stride(from: -26.0, to: 1, by: 2).map { ($0, town) }) == nil)
        // Half a year ago, with few pictures since and a weekend elsewhere now and then.
        let since = (240..<440).map { (-Double($0), Self.home) } + Self.around(middle, stride(from: -180, to: 0, by: 12))
        #expect(try saidInTheHills(since) == nil)
        #expect(try saidInTheHills(since + [-130, -90, -50, -10].map { ($0, away) }) == nil)
        // Every other month for a day.
        let back = [-25.0, -85, -145, -205, 10].map { ($0, Self.home) }
        #expect(try saidInTheHills(old + back + Self.around(middle, [-50, -110, -170])) == nil)
    }

    // MARK: - The city first

    /// Two quarters of a city, or one and its middle, were both in the city.
    @Test func whoWasInTwoQuartersWasInTheCity() throws {
        let (middle, old, new) = (Self.spot(-34, -16), Self.spot(-34.11, -16), Self.spot(-33.89, -16))
        #expect(try said([middle, old, old, middle]) == "Great Haven")
        #expect(try said([old, middle, middle, old]) == "Great Haven")
        #expect(try post(Self.shots([middle, old, old, middle])).captionInputs?.placeName == "Great Haven")
        // Nobody has been in the city itself, and nobody says so.
        #expect(try said([old, new, new, old]) == nil)
        // Nor of the city somebody lives in.
        #expect(try said([middle, old, old, middle], elsewhere: Self.living(at: Self.spot(-34.04, -16))) == nil)
        // One of them was somewhere else.
        #expect(try said([middle, old, Self.spot(-36, -12.2), old, middle]) == nil)
    }

    // MARK: - A land speaks last

    @Test func aPostThatHasANameKeepsIt() throws {
        let island = [Self.spot(-36, -12.2), Self.spot(-36, -12.2)]
        #expect(try said(island) == "West Landing")
        let days = Self.shots([Self.spot(-36, -12.2), Self.spot(-36, -11.8)])
        #expect(try post(days).headline == "Three Landings")
        #expect(try post(days) { $0.placeName = "Our Place" }.headline == "Our Place")
        #expect(try post(days) { ($0.placeName, $0.placeWasRead) = ("Harbour Fair", true) }.headline == "Harbour Fair")
        // From where to where.
        let way = Self.shots([Self.spot(-36, -12.2), Self.spot(-38, -12)])
        #expect(try post(way, list: "Whole Sea|region|XX|-37 -12 400||").headline == "West Landing to Lake Head")
    }

    /// The page of the earth takes it for a wide name, and the order of a feed for none.
    @Test func itIsAWideName() throws {
        let told = try post(Self.shots([Self.spot(-40.4, -11.95)]))
        #expect(told.captionInputs?.venueName == "Bent Park")
        #expect(told.captionInputs?.placeName == nil)
        #expect(told.captionNamesNothing == true)
    }

    /// A picture from elsewhere joined it. A ground of the same name was there before.
    @Test func aPostThatHasGrownIsAskedAgain() throws {
        let days = Self.shots([Self.spot(-40.4, -11.95), Self.spot(-40.4, -11.5)])
        #expect(try post(days) { $0.venueName = "Bent Park" }.headline == "Wide Region")
        #expect(try post(days, list: "Bent Park|park|XX|-40.4 -11.95 2||") { $0.venueName = "Bent Park" }
            .headline == "June 2, 2024")
        let ground = Self.towns + [Fixture.venue("Bent Park", .park, -40.4, -11.95)]
        #expect(try post(days, towns: ground) { $0.venueName = "Bent Park" }.headline == "Bent Park")
    }

    // MARK: - The list

    @Test(arguments: [
        "No Shape|park|XX|||", "Two Corners|park|XX|-40 -12,-40 -11||", "Too Short|park|XX|-40 -12 3",
        "No Number|park|XX|-40 west 3||",
    ])
    func aLineThatSaysNothingIsRefused(_ line: String) {
        #expect(throws: (any Error).self) { try Lands(line) }
    }

    private static func shipped() throws -> Lands {
        try Lands(contentsOf: URL(filePath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "ReplayApp/Resources/Lands.txt"))
    }

    @Test func theShippedListCanBeRead() throws {
        let lands = try Self.shipped()
        #expect(lands.all.count == 2_855)
        #expect(lands.all.allSatisfy { (0.1...2_000).contains($0.kilometres) })
        #expect(Set(lands.all.map(\.kind)) == [
            "coast", "falls", "island", "lake", "mountain", "park", "region", "site", "valley", "village",
        ])
    }

    /// The smallest land of the list that holds a place, as a picture taken there would say it.
    @Test(arguments: [
        ("Galway", 53.27, -9.05, "Ireland"),
        ("Belfast", 54.6, -5.93, "Northern Ireland"),
        ("Inverness", 57.48, -4.22, "Scotland"),
        ("Bala", 52.91, -3.6, "Wales"),
        ("Trinidad", 21.8, -79.98, "Cuba"),
        ("Paphos", 34.77, 32.42, "Cyprus"),
        ("Kandy", 7.29, 80.63, "Sri Lanka"),
        ("Hualien", 23.98, 121.6, "Taiwan"),
        ("Launceston", -41.44, 147.14, "Tasmania"),
        ("Antsirabe", -19.87, 47.03, "Madagascar"),
        ("Napier", -39.49, 176.92, "North Island"),
        ("Christchurch", -43.53, 172.63, "South Island"),
        ("Furano", 43.34, 142.38, "Hokkaido"),
        ("Kumamoto", 32.8, 130.71, "Kyushu"),
        ("Kochi", 33.56, 133.53, "Shikoku"),
        ("Moab", 38.57, -109.55, "Utah"),
        ("Richfield", 38.77, -112.08, "Utah"),
        ("Sedona", 34.87, -111.76, "Arizona"),
        ("Santa Fe", 35.69, -105.94, "New Mexico"),
        ("Montpelier", 44.26, -72.58, "Vermont"),
        ("Port Jefferson", 40.95, -73.06, "Long Island"),
        ("Calgary", 51.05, -114.07, "Alberta"),
        ("Lunenburg", 44.38, -64.31, "Nova Scotia"),
        ("Alice Springs", -23.7, 133.88, "Northern Territory"),
        ("Broome", -17.96, 122.24, "Western Australia"),
        ("Ballarat", -37.56, 143.85, "Victoria"),
        ("Siena", 43.32, 11.33, "Tuscany"),
        ("Assisi", 43.07, 12.61, "Umbria"),
        ("Aix-en-Provence", 43.53, 5.45, "Provence"),
        ("Quimper", 48, -4.1, "Brittany"),
        ("Rouen", 49.44, 1.1, "Normandy"),
        ("Ronda", 36.74, -5.17, "Andalusia"),
        ("Regensburg", 49.02, 12.1, "Bavaria"),
        ("Sibiu", 45.79, 24.15, "Transylvania"),
        ("Jaisalmer", 26.91, 70.91, "Rajasthan"),
        ("Oaxaca", 17.07, -96.72, "Oaxaca"),
        ("Esquel", -42.91, -71.32, "Patagonia"),
        // Across the border, or too near to it for anybody to say.
        ("Page", 36.92, -111.46, "Arizona"),
        ("Kansas City", 39.1, -94.58, nil),
        ("Cincinnati", 39.1, -84.51, nil),
        ("Detroit", 42.33, -83.05, nil),
        ("El Paso", 31.76, -106.49, nil),
        ("Chester", 53.19, -2.89, nil),
        ("Dundalk", 54, -6.4, "Ireland"),
        ("Salzburg", 47.8, 13.04, nil),
        ("Strasbourg", 48.58, 7.75, nil),
        ("San Marino", 43.94, 12.45, nil),
        ("Monaco", 43.74, 7.42, nil),
        ("Gibraltar", 36.14, -5.35, nil),
        ("Canberra", -35.28, 149.13, nil),
        ("Trevino", 42.73, -2.75, nil),
        ("La Puebla de Arganzon", 42.78, -2.79, nil),
        ("Cave-in-Rock", 37.5, -88.11, nil),
    ] as [(String, Double, Double, String?)])
    func aKnownPlaceIsInItsLand(_ town: String, _ latitude: Double, _ longitude: Double, _ land: String?) throws {
        let spot = Coordinate(latitude: latitude, longitude: longitude)
        #expect(try Self.shipped().all.first { $0.holds(spot) }?.name == land, "\(town)")
    }

    /// The names of the states are those of the list, and no land that was there before is one.
    @Test func theStatesAreInTheList() throws {
        let lands = try Self.shipped().all
        #expect(PlaceNamer.states.count == 146)
        for name in PlaceNamer.states {
            let its = lands.filter { $0.name == name }
            #expect(its.count == 1 && its.allSatisfy { ["island", "region"].contains($0.kind) && $0.kilometres > 30 }, "\(name)")
        }
        #expect(PlaceNamer.states.isDisjoint(with: ["Crete", "Sicily", "Bali", "Corsica", "Greenland"]))
    }

    /// What is asked about a wide land is kept by its name, and a smaller one in it wins.
    @Test func theWideLandsOfTheListAreTheirOwn() throws {
        let lands = try Self.shipped().all, wide = lands.filter { $0.kilometres > 30 }
        let states = ["Utah", "Ireland", "Scotland", "Tuscany", "Kyushu"]
        #expect(Set(states).isSubset(of: wide.map(\.name)))
        for name in states { #expect(lands.count { $0.name == name } == 1, "\(name)") }
        // Of the twins in the list no two lie so close that somebody could mean either.
        let twins = Dictionary(grouping: wide, by: \.name).filter { $0.value.count > 1 }
        #expect(twins.isEmpty, "\(twins.keys.sorted())")
    }

    /// The whole way: thirty-two days at home and four on the island, with the list and
    /// without. Only words differ.
    @Test func theFeedSaysItAndNothingMoves() throws {
        let (roll, signals) = InventedRoll.days(36, framesPerDay: 4)
        let assets = roll.enumerated().map { offset, frame in
            var frame = frame
            let day = offset / 4
            frame.creationDate = Date(
                timeIntervalSince1970: 1_717_243_200 + Double(offset % 4) * 600
                    + 86_400 * Double(day < 32 ? day * 9 : 400 + day)
            )
            frame.coordinate = day < 32 ? Self.home : Self.spot(-44, -11.95)
            return frame
        }
        func feed(_ list: String) throws -> [PostSpec] {
            var input = InventedRoll.input(assets: assets, signals: signals)
            input.placeNames = try Fixture.resolver(Self.towns, lands: Lands(list))
            return ReplayPipeline.run(input).state.queue
        }
        let island = Set(assets[128...].map(\.stableID))
        let (with, without) = (try feed(Self.list), try feed(""))
        #expect(with.map(\.orderedAssetIDs) == without.map(\.orderedAssetIDs))
        #expect(with.map(\.id) == without.map(\.id))
        let there = with.filter { island.isSuperset(of: $0.orderedAssetIDs) }
        #expect(!there.isEmpty && there.allSatisfy { $0.headline == "Small Island" }, "\(there.map(\.headline))")
        #expect(zip(with, without).allSatisfy { $0.headline == $1.headline || island.isSuperset(of: $0.orderedAssetIDs) })
    }
}
