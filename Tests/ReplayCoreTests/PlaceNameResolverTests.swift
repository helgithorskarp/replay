import Foundation
import Testing
@testable import ReplayCore

/// WHICH TOWN IS THIS, and whose ground.
///
/// The picker used to divide distance by the LOGARITHM of the population, and
/// a logarithm says a metropolis is less than twice a parish: any district
/// half a kilometre away beat the city it stands in. The middle of London read
/// "Holborn", and just under half of all printed places agreed with a trusted
/// reference.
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

    /// Covent Garden: Holborn's point is nearer than London's, and nobody
    /// says they went to Holborn.
    @Test func aDistrictYieldsToItsCity() throws {
        let answer = try town(
            [Fixture.london, Fixture.holborn], at: 51.5145, -0.1220
        )
        #expect(answer.name == "London")
        #expect(answer.isInATown)
    }

    /// A district whose own ground holds the middle of a far bigger city IS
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

    /// Copacabana is seven kilometres from the point the file files Rio
    /// under, with a population of its own, and it is still Rio.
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

    /// Eight kilometres of country road from a village of three thousand is
    /// not that village. It used to be, out to twenty.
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
