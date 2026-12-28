import Foundation
import Testing
@testable import ReplayCore

/// Which town is this, and whose ground. Weighting distance by the logarithm of
/// population lets any district half a kilometre away beat the city it stands in.
@Suite
struct PlaceNameResolverTests {
    private typealias Fixture = GazetteerFixture

    private func town(
        _ rows: [Fixture.Row], at latitude: Double, _ longitude: Double
    ) throws -> PlaceNameResolver.TownAnswer {
        try Fixture.resolver(rows)
            .town(at: Coordinate(latitude: latitude, longitude: longitude))
    }

    // MARK: - the town

    /// A district's point can be nearer than its city's.
    @Test func aDistrictYieldsToItsCity() throws {
        let answer = try town(
            [Fixture.london, Fixture.holborn], at: 51.5145, -0.1220
        )
        #expect(answer.name == "London")
        #expect(answer.isInATown)
    }

    /// A district whose own ground holds the middle of a far bigger city is
    /// the middle of that city.
    @Test func theMiddleOfABiggerCityIsThatCity() throws {
        let answer = try town(
            [
                Fixture.town("Berlin", 52.52437, 13.41053, population: 3_426_354),
                Fixture.town("Mitte", 52.52003, 13.40489, population: 102_338),
            ],
            at: 52.5200, 13.4049
        )
        #expect(answer.name == "Berlin")
    }

    /// A crowded quarter kilometres from the city's filed point is still the city.
    @Test func aCrowdedQuarterOfAMetropolisYieldsToIt() throws {
        let answer = try town(
            [
                Fixture.town(
                    "Rio de Janeiro", -22.90642, -43.18223,
                    population: 6_747_815
                ),
                Fixture.town("Copacabana", -22.96898, -43.18563, population: 128_919),
            ],
            at: -22.9711, -43.1823
        )
        #expect(answer.name == "Rio de Janeiro")
    }

    /// The other half of the rule, or it would only be "the biggest wins".
    @Test func anIndependentTownBesideAMetropolisKeepsItsName() throws {
        let pasadena = try town(
            [
                Fixture.town("Los Angeles", 34.05223, -118.24368, population: 3_820_914),
                Fixture.town("Pasadena", 34.14778, -118.14452, population: 142_250),
            ],
            at: 34.1460, -118.1510
        )
        #expect(pasadena.name == "Pasadena")

        let harvardSquare = try town(
            [
                Fixture.town("Boston", 42.35843, -71.05977, population: 653_833),
                Fixture.town("Cambridge", 42.3751, -71.10561, population: 110_402),
            ],
            at: 42.3734, -71.1189
        )
        #expect(harvardSquare.name == "Cambridge")
    }

    /// Eight kilometres from a village of three thousand is not that village.
    @Test func aVillageDoesNotNameASpotFarOutsideIt() throws {
        let rows = [Fixture.town("Fairford", 51.70816, -1.78128, population: 3_236)]
        let far = try town(rows, at: 51.7800, -1.7813)
        #expect(far.name == nil)
        #expect(far.rivals.isEmpty)
        let near = try town(rows, at: 51.7300, -1.7813)
        #expect(near.name == "Fairford")
        #expect(!near.isInATown, "2.4 km out is the village's to name, not its ground")
    }

    /// Halfway between two towns of one size, neither has the better claim,
    /// and a coin toss printed as a fact is a wrong place half the time.
    @Test func halfwayBetweenTwoTownsNamesNeither() throws {
        let answer = try town(
            [Fixture.cannes, Fixture.antibes], at: 43.5664, 7.0690
        )
        #expect(answer.name == nil)
        #expect(Set(answer.rivals) == ["Cannes", "Antibes"])
    }

    /// On the bridge from Lisbon the city still pulls harder, and the town at
    /// the far end is half as far away. A quarter of the city standing there
    /// instead takes nothing from its name.
    @Test func aTownMuchNearerMayBeTheOneAndAQuarterMayNot() throws {
        let lisbon = Fixture.town("Lisbon", 38.72509, -9.1498, population: 517_802)
        let across = try town(
            [lisbon, Fixture.town("Almada", 38.67902, -9.1569, population: 101_500)],
            at: 38.6944, -9.1545
        )
        #expect(across.name == nil)
        #expect(across.rivals == ["Lisbon", "Almada"])
        let quarter = try town(
            [lisbon, Fixture.town("Alcântara", 38.67902, -9.1569, population: 13_900)],
            at: 38.6944, -9.1545
        )
        #expect(quarter.name == "Lisbon")
    }

    /// Past the edge of a town of thirty thousand, a larger one next door may
    /// be the one. Seven kilometres off it is only the next town, and inside
    /// the first one nobody else is asked.
    @Test func aLargerTownNextDoorIsAskedAtTheEdge() throws {
        let small = Fixture.town("Smallton", 51.5000, -1.5000, population: 30_000)
        func answer(
            larger: Double, at spot: Double
        ) throws -> PlaceNameResolver.TownAnswer {
            try town(
                [small, Fixture.town("Largeton", larger, -1.5000, population: 90_000)],
                at: spot, -1.5000
            )
        }
        let edge = try answer(larger: 51.4710, at: 51.5150)
        #expect(edge.name == nil)
        #expect(edge.rivals == ["Smallton", "Largeton"])
        #expect(try answer(larger: 51.4500, at: 51.5150).name == "Smallton")
        #expect(try answer(larger: 51.4710, at: 51.5050).name == "Smallton")
    }

    /// Four kilometres out is still the village's road, and an hour's walk
    /// from a hamlet of a thousand.
    @Test func aHamletNamesLessThanAVillage() throws {
        func name(population: UInt32) throws -> String? {
            try town(
                [Fixture.town("Fairford", 51.70816, -1.78128, population: population)],
                at: 51.7441, -1.7813
            ).name
        }
        #expect(try name(population: 1_000) == nil)
        #expect(try name(population: 3_236) == "Fairford")
    }

    @Test func aTownNobodyCountedNamesNothing() throws {
        let answer = try town(
            [Fixture.london, Fixture.town("Charing Cross", 51.5080, -0.1247, population: 0)],
            at: 51.5080, -0.1247
        )
        #expect(answer.name == "London")
    }

    /// The middle of the North Sea: nobody names it, and the resolver must
    /// say so rather than reach for the nearest coast.
    @Test func openWaterIsNowhere() throws {
        let resolver = try Fixture.resolver([Fixture.london])
        let sea = Coordinate(latitude: 55.0, longitude: 3.0)
        #expect(resolver.town(at: sea).name == nil)
        #expect(resolver.venues(at: sea).isEmpty)
        let nonsense = Coordinate(latitude: .nan, longitude: 400)
        #expect(resolver.town(at: nonsense).name == nil)
        #expect(resolver.venues(at: nonsense).isEmpty)
    }

    // MARK: - the border

    private static let bigton = Fixture.town(
        "Bigton", 48.0000, 8.0000, population: 5_000_000, country: "AA"
    )
    private static func smallton(_ country: String) -> Fixture.Row {
        Fixture.town("Smallton", 48.0700, 8.0000, population: 100_000, country: country)
    }

    /// Eight kilometres from a city of millions a town is part of it, or it is abroad.
    @Test func nothingIsPartOfACityAbroad() throws {
        func name(_ country: String) throws -> String? {
            try town([Self.bigton, Self.smallton(country)], at: 48.0710, 8.0010).name
        }
        #expect(try name("AA") == "Bigton")
        #expect(try name("") == "Bigton", "a file that does not say changes nothing")
        #expect(try name("BB") == "Smallton")
    }

    /// The border as the file draws it, 5.6 km from Bigton and 2.2 km from Smallton.
    private static let border = Fixture.Border(
        latitude: 48.0500, longitude: 8.0000, north: "BB", south: "AA", metresOff: 300
    )

    /// The land ends at the border, however near the middle of the town over there is.
    @Test func theBorderAndNotHalfwayDecides() throws {
        let resolver = try Fixture.resolver(
            [Self.bigton, Self.smallton("BB")], borders: [Self.border]
        )
        func answer(_ latitude: Double) -> PlaceNameResolver.TownAnswer {
            resolver.town(at: Coordinate(latitude: latitude, longitude: 8.0010))
        }
        for latitude in [48.0050, 48.0350, 48.0460] {
            #expect(answer(latitude).name == "Bigton", "\(latitude)")
        }
        for latitude in [48.0540, 48.0660] {
            #expect(answer(latitude).name == "Smallton", "\(latitude)")
        }
    }

    /// Near the line its own side is asked first, and the other one only where that has no
    /// town at all.
    @Test func atTheBorderThePictureIsOnTheSideItWasTakenOn() throws {
        func answer(_ rows: [Fixture.Row], _ latitude: Double) throws -> PlaceNameResolver.TownAnswer {
            try Fixture.resolver(rows, borders: [Self.border])
                .town(at: Coordinate(latitude: latitude, longitude: 8.0010))
        }
        let both = [Self.bigton, Self.smallton("BB")]
        #expect(try answer(both, 48.0480).name == "Bigton")
        #expect(try answer(both, 48.0520).name == "Smallton")
        #expect(try answer([Self.bigton], 48.0520).name == "Bigton")
        #expect(try answer([Self.bigton], 48.0540).name == nil)
    }

    /// The city over the border does not name the land for want of a town.
    @Test func aCityDoesNotNameTheLandOverTheBorder() throws {
        func answer(_ borders: [Fixture.Border]) throws -> PlaceNameResolver.TownAnswer {
            try Fixture.resolver([Self.bigton], borders: borders)
                .town(at: Coordinate(latitude: 48.1490, longitude: 8.0010))
        }
        #expect(try answer([Self.border]).name == nil)
        #expect(try answer([Self.border]).rivals.isEmpty)
        #expect(try answer([]).name == "Bigton")
    }

    /// Nor is it read under a picture that was taken over there.
    @Test func aCitysReachEndsAtTheBorder() throws {
        func reaches(_ borders: [Fixture.Border]) throws -> Bool {
            try Fixture.resolver([Self.bigton, Self.smallton("BB")], borders: borders)
                .town("Bigton", reaches: Coordinate(latitude: 48.0710, longitude: 8.0010))
        }
        #expect(try reaches([]))
        #expect(try !reaches([Self.border]))
    }

    // MARK: - a marked quarter

    /// Larger than a third of its city and outside its middle, and still nobody says it.
    @Test func aMarkedQuarterIsItsCity() throws {
        func name(isQuarter: Bool) throws -> String? {
            try town(
                [
                    Fixture.town("Las Vegas", 36.17497, -115.13722, population: 641_903),
                    Fixture.town(
                        "Paradise", 36.09719, -115.14666, population: 223_167,
                        isQuarter: isQuarter
                    ),
                ],
                at: 36.1126, -115.1767
            ).name
        }
        #expect(try name(isQuarter: false) == "Paradise")
        #expect(try name(isQuarter: true) == "Las Vegas")
    }

    /// The middle of a marked quarter whose neighbour stands nearer than its city does.
    @Test func whenAQuarterStepsBackItsCitySpeaks() throws {
        let rows = [
            Fixture.town("Bigton", 36.1750, -42.1372, population: 641_903),
            Fixture.town("North Bigton", 36.1989, -42.1175, population: 262_527),
            Fixture.town("Eastgate", 36.2111, -42.0731, population: 205_618, isQuarter: true),
        ]
        for (latitude, longitude) in [(36.2111, -42.0731), (36.2000, -42.0700), (36.2050, -42.0850)] {
            #expect(try town(rows, at: latitude, longitude).name == "Bigton")
        }
        #expect(try town(rows, at: 36.2000, -42.1190).name == "North Bigton")
        // Without its city it is the town it is.
        #expect(try town(Array(rows.dropFirst(2)), at: 36.2111, -42.0731).name == "Eastgate")
    }

    // MARK: - the cells of the file

    /// The file is read in cells of a fifth of a degree, and a photograph may stand on
    /// the very line between two.
    @Test func aTownIsFoundFromEveryEdgeOfACell() throws {
        for edge in -450...450 {
            let latitude = Double(edge) / 5
            for away in [-0.21, -0.03, 0.03, 0.21] where abs(latitude + away) < 90 {
                let resolver = try Fixture.resolver([
                    Fixture.town("Bigton", latitude + away, -42.0, population: 5_000_000),
                ])
                let answer = resolver.town(at: Coordinate(latitude: latitude, longitude: -42.0))
                #expect(answer.name == "Bigton", "\(latitude), \(away)")
            }
        }
    }

    // MARK: - the words

    /// The file's second names and qualifiers are its own bookkeeping. A
    /// person says the part in front.
    @Test func aTownIsSaidTheWayAPersonSaysIt() throws {
        func said(_ name: String) throws -> String? {
            try town(
                [Fixture.town(name, 46.0, 6.0, population: 50_000)], at: 46.0, 6.0
            ).name
        }
        #expect(try said("Zürich (Kreis 1) / Lindenhof") == "Zürich")
        #expect(try said("Church End, Eversholt") == "Church End")
        #expect(try said("Biel/Bienne") == "Biel")
    }

    /// A number is how a city files its own quarters, however far out they lie
    /// and however many people live in them. It takes a city to say so: a
    /// village called after a milestone is called that.
    @Test func aNumberedDistrictIsItsCity() throws {
        let marseille = Fixture.town("Marseille", 43.29695, 5.38107, population: 877_215)
        func saidNorthOfMarseille(_ name: String) throws -> String? {
            try town(
                [marseille, Fixture.town(name, 43.37224, 5.35386, population: 77_770)],
                at: 43.37224, 5.35386
            ).name
        }
        #expect(try saidNorthOfMarseille("Marseille 15") == "Marseille")
        #expect(try saidNorthOfMarseille("Paris 16 Passy") == "Marseille")
        #expect(try saidNorthOfMarseille("Paris 12e Arrondissement") == "Marseille")
        // A number inside a name is part of the name.
        #expect(try saidNorthOfMarseille("29 Palms") == "29 Palms")
        #expect(try saidNorthOfMarseille("Colonia 20 de Noviembre")
            == "Colonia 20 de Noviembre")

        let bucharest = [
            Fixture.town("Bucharest", 44.43225, 26.10626, population: 1_877_155),
            Fixture.town("Sector 6", 44.43579, 26.01649, population: 367_760),
        ]
        #expect(try town(bucharest, at: 44.4358, 26.0165).name == "Bucharest")

        let milestone = [
            Fixture.town("Mile 91", 8.46596, -12.21457, population: 15_491),
            Fixture.town("Magburaka", 8.72306, -11.9488, population: 14_915),
        ]
        #expect(try town(milestone, at: 8.4660, -12.2146).name == "Mile 91")
    }

    @Test func aVenueKeepsItsNumberAndLosesItsSecondName() throws {
        func said(_ name: String) throws -> [String] {
            try Fixture.resolver([Fixture.venue(name, .pier, 37.8087, -122.4098)])
                .venues(at: Coordinate(latitude: 37.8087, longitude: -122.4098))
                .map(\.name)
        }
        #expect(try said("Pier 39") == ["Pier 39"])
        #expect(try said("Universal Studios, Hollywood") == ["Universal Studios"])
        // A place that no longer stands cannot have been visited.
        #expect(try said("Fleishhacker Pool (historical)").isEmpty)
    }

    // MARK: - the ground

    /// A stadium owns its concourse, a museum is one building, and nobody's
    /// ground reaches the next street over.
    @Test func eachKindOwnsAsMuchGroundAsItCovers() throws {
        let resolver = try Fixture.resolver([
            Fixture.venue("Wembley Stadium", .stadium, 51.55581, -0.27955),
            Fixture.venue("Tate Modern", .museum, 51.50761, -0.09941),
        ])
        func names(_ latitude: Double, _ longitude: Double) -> [String] {
            resolver.venues(
                at: Coordinate(latitude: latitude, longitude: longitude)
            ).map(\.name)
        }
        // 330 m from the centre circle, then 600 m.
        #expect(names(51.5588, -0.2796) == ["Wembley Stadium"])
        #expect(names(51.5612, -0.2796).isEmpty)
        // 90 m from the turbine hall, then 330 m.
        #expect(names(51.5084, -0.0994) == ["Tate Modern"])
        #expect(names(51.5106, -0.0994).isEmpty)
    }

    @Test func theNearestVenueComesFirst() throws {
        let resolver = try Fixture.resolver([
            Fixture.venue("Trafalgar Square", .square, 51.50805, -0.12816),
            Fixture.venue("Nelson's Column", .monument, 51.50777, -0.12792),
        ])
        let found = resolver.venues(
            at: Coordinate(latitude: 51.50776, longitude: -0.12791)
        )
        #expect(found.map(\.name) == ["Nelson's Column", "Trafalgar Square"])
        #expect((found.first?.kilometres ?? 1) < 0.01)
    }
}
