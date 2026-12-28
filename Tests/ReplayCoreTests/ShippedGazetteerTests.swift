import Foundation
import Testing
@testable import ReplayCore

/// The file the app ships, asked at places everybody knows. What the rule makes of a
/// row is `PlaceNameResolverTests`' question; whether the rows are right is this one's.
@Suite
struct ShippedGazetteerTests {
    private static let shipped = Result {
        try PlaceNameResolver(contentsOf: URL(filePath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent()
            .appending(path: "ReplayApp/Resources/ReplayGazetteer.bin"))
    }

    private func town(_ latitude: Double, _ longitude: Double) throws
        -> PlaceNameResolver.TownAnswer {
        try Self.shipped.get()
            .town(at: Coordinate(latitude: latitude, longitude: longitude))
    }

    /// A town beside a much bigger one across a border.
    @Test(arguments: [
        ("Tai Po", 22.4507, 114.1644), ("Fanling", 22.4925, 114.1385),
        ("Yuen Long", 22.4445, 114.0222), ("Tin Shui Wai", 22.4600, 114.0020),
        ("Brazzaville", -4.2634, 15.2429), ("Brazzaville", -4.2570, 15.2840),
        ("Kousséri", 12.0760, 15.0300), ("Aflao", 6.1200, 1.1900),
        ("Windsor", 42.2810, -83.0010),
    ])
    func aTownAcrossTheBorderKeepsItsName(
        _ name: String, _ latitude: Double, _ longitude: Double
    ) throws {
        #expect(try town(latitude, longitude).name == name)
    }

    /// The land ends at the border and not halfway to the next town's middle: whole
    /// quarters stand nearer to the middle of the town across the river.
    @Test(arguments: [
        ("N'Djamena", 12.0400, 15.1100), ("N'Djamena", 12.0350, 15.1000),
        ("N'Djamena", 12.0700, 15.0600), ("N'Djamena", 12.1253, 14.9881),
        ("Zhuhai", 22.1120, 113.5020), ("Zhuhai", 22.1200, 113.4900),
        ("Zhuhai", 22.1400, 113.4700), ("Zhuhai", 22.1010, 113.5310),
        ("Tijuana", 32.5345, -117.0352), ("Tijuana", 32.5330, -117.0370),
        ("Kinshasa", -4.3060, 15.3000), ("Kinshasa", -4.3090, 15.2960),
        ("Windsor", 42.3149, -83.0364), ("Lomé", 6.1780, 1.1770),
        ("Macau", 22.1976, 113.5409), ("Macau", 22.1860, 113.5312),
    ])
    func aQuarterBesideTheBorderIsInItsOwnCity(
        _ name: String, _ latitude: Double, _ longitude: Double
    ) throws {
        #expect(try town(latitude, longitude).name == name)
    }

    /// Ground that lies behind a border drawn from one town to the next: the campus Macau
    /// leases inside Hengqin, river islands, quarters in a bend of the river.
    @Test(arguments: [
        // The University of Macau, and Hengqin on three sides of it.
        ("Luhuan", 22.1284, 113.5438), ("Luhuan", 22.1239, 113.5456),
        ("Luhuan", 22.1255, 113.5466), ("Luhuan", 22.1301, 113.5451),
        ("Taipa", 22.1338, 113.5429), ("Taipa", 22.1353, 113.5455),
        ("Zhuhai", 22.0998, 113.5306), ("Zhuhai", 22.1410, 113.5396),
        ("Zhuhai", 22.1190, 113.5447), ("Zhuhai", 22.1307, 113.5388),
        ("Taipa", 22.1588, 113.5423), ("Macau", 22.2112, 113.5389),
        ("Zhuhai", 22.1972, 113.5314), ("Zhuhai", 22.2181, 113.5439),
        // Quarters of Shenzhen on the river, and Hong Kong's north bank.
        ("Shenzhen", 22.5051, 114.0488), ("Shenzhen", 22.5108, 114.0511),
        ("Shenzhen", 22.5449, 114.1472), ("Shenzhen", 22.5466, 114.1494),
        ("Shenzhen", 22.5475, 114.2299), ("Hong Kong", 22.5214, 114.0783),
        ("Fanling", 22.5579, 114.1611), ("Sha Tau Kok", 22.5456, 114.2237),
        // The Congo's islands and the villas behind them.
        ("Kinshasa", -4.3227, 15.2144), ("Kinshasa", -4.3336, 15.2006),
        ("Kinshasa", -4.3600, 15.1845), ("Brazzaville", -4.3088, 15.1813),
        ("Lomé", 6.1200, 1.2053), ("Lomé", 6.1302, 1.2059),
        ("Lomé", 6.1442, 1.2027), ("Aflao", 6.1119, 1.1952),
        // N'Djamena goes on west of Kousséri, and Kousséri north of the first bend.
        ("N'Djamena", 12.1007, 14.9881), ("N'Djamena", 12.1167, 14.9500),
        ("N'Djamena", 12.0119, 15.0584), ("Kousséri", 12.1175, 15.0078),
        ("Kousséri", 12.1138, 15.0175),
    ])
    func groundInABendOfTheBorderIsOnItsOwnSide(
        _ name: String, _ latitude: Double, _ longitude: Double
    ) throws {
        #expect(try town(latitude, longitude).name == name)
    }

    /// Where no town of the right side is near, or several are, the one across the border
    /// is still not the answer.
    @Test(arguments: [
        ("Zhuhai", 22.1320, 113.5432), ("Hong Kong", 22.1031, 114.0278),
        ("Shenzhen", 22.5223, 114.0815), ("Shenzhen", 22.5340, 114.0906),
    ])
    func theTownAcrossTheBorderIsNotSaid(
        _ abroad: String, _ latitude: Double, _ longitude: Double
    ) throws {
        let answer = try town(latitude, longitude)
        #expect(answer.name != abroad)
        #expect(!answer.rivals.contains(abroad))
    }

    /// Hong Kong's half of the port stands in Shenzhen, a few steps from the other half.
    @Test func thePortTheyShareIsNotGivenToOneOfThem() throws {
        #expect(try town(22.5012, 113.9453).name == nil)
    }

    /// San Ysidro has no row of its own; which of the towns around it is said is another
    /// question, but none of them is in Mexico.
    @Test func theLastStreetsBeforeTheBorderAreNotAcrossIt() throws {
        let answer = try town(32.5520, -117.0430)
        #expect(answer.name != "Tijuana")
        #expect(!answer.rivals.contains("Tijuana"))
        #expect(answer.name == "San Diego" || answer.rivals.contains("San Diego"))
    }

    /// A crossing, a beach and a riverside are in the town they are in, a few steps from
    /// the next country.
    @Test(arguments: [
        ("Windsor", 42.3220, -83.0450), ("Aflao", 6.1200, 1.1990),
        ("Shenzhen", 22.5330, 114.1180), ("Shenzhen", 22.5318, 114.1157),
        ("Shenzhen", 22.5325, 114.1165), ("Shenzhen", 22.5355, 114.1185),
        ("Fanling", 22.5015, 114.1280), ("Zhuhai", 22.2190, 113.5490),
        ("Tijuana", 32.5323, -117.1235), ("Tijuana", 32.5328, -117.1215),
        ("Tecate", 32.5735, -116.6300), ("N'Djamena", 12.1070, 15.0350),
        ("N'Djamena", 12.1040, 15.0400), ("Kousséri", 12.0770, 15.0300),
    ])
    func besideTheLineAPlaceIsInItsOwnTown(
        _ name: String, _ latitude: Double, _ longitude: Double
    ) throws {
        #expect(try town(latitude, longitude).name == name)
    }

    /// Quarters in the east of Las Vegas, which nobody away from there has heard of.
    @Test(arguments: [(36.2111, -115.0731), (36.0983, -115.0363), (36.2026, -115.0479)])
    func theEastOfLasVegasIsLasVegas(_ latitude: Double, _ longitude: Double) throws {
        #expect(try town(latitude, longitude).name == "Las Vegas")
    }

    /// Two rows for one place say one name.
    @Test(arguments: [
        ("SeaWorld", 28.40945, -81.46208), ("SeaWorld", 28.41110, -81.46110),
        ("Prague Zoo", 50.11694, 14.40611), ("Prague Zoo", 50.11666, 14.41102),
        ("Sendaviva", 42.18816, -1.57950), ("Sendaviva", 42.19113, -1.57926),
        ("Legoland California", 33.12621, -117.31161),
        ("Saint-Gaudens National Historic Site", 43.49813, -72.37870),
    ])
    func aPlaceThatIsInTheFileTwiceHasOneName(
        _ name: String, _ latitude: Double, _ longitude: Double
    ) throws {
        let spot = Coordinate(latitude: latitude, longitude: longitude)
        #expect(try Self.shipped.get().venues(at: spot).first?.name == name)
    }

    /// Off every town's own ground, and in the suburbs of one or two.
    @Test(arguments: [
        ("Fort Sumter National Monument", 32.7541, -79.8793),
        ("Bill Baggs Cape Florida State Park", 25.6767, -80.1573),
        ("Minute Man National Historical Park", 42.4539, -71.2960),
        ("Noosa National Park", -26.4487, 153.0889),
    ])
    func aParkEverybodyKnowsKeepsItsNameBesideATown(
        _ park: String, _ latitude: Double, _ longitude: Double
    ) throws {
        let walk = AssetRecord(
            stableID: "walk", creationDate: Date(timeIntervalSince1970: 1_717_243_200),
            coordinate: Coordinate(latitude: latitude, longitude: longitude)
        )
        let namer = PlaceNamer(
            resolver: try Self.shipped.get(), assets: [walk], signals: [:],
            placeIdentity: .empty, deviceTimeZone: .gmt
        )
        #expect(namer.name(for: [walk]).venue == park)
    }

    @Test(arguments: [
        ("Shenzhen", 22.5350, 114.0550), ("Shenzhen", 22.5600, 114.2348),
        ("Detroit", 42.3314, -83.0458), ("Detroit", 42.3594, -83.0645),
        ("Tijuana", 32.5140, -117.0190), ("San Diego", 32.7157, -117.1611),
        ("Kinshasa", -4.3900, 15.3100), ("Hong Kong", 22.2940, 114.1722),
        ("Macau", 22.1970, 113.5410), ("Lomé", 6.1300, 1.2220),
    ])
    func theBigCityKeepsItsOwn(
        _ name: String, _ latitude: Double, _ longitude: Double
    ) throws {
        #expect(try town(latitude, longitude).name == name)
    }

    /// The Strip, the airport and the towers of Dubai: nobody says the name the ground
    /// is filed under.
    @Test(arguments: [
        ("Las Vegas", 36.1126, -115.1767), ("Las Vegas", 36.1162, -115.1745),
        ("Las Vegas", 36.1026, -115.1703), ("Las Vegas", 36.0840, -115.1537),
        ("Dubai", 25.1972, 55.2744), ("Dubai", 25.1985, 55.2796),
        ("Jerusalem", 31.7767, 35.2345), ("Jerusalem", 31.7770, 35.2240),
    ])
    func aFamousPlaceIsInTheCityPeopleSay(
        _ name: String, _ latitude: Double, _ longitude: Double
    ) throws {
        #expect(try town(latitude, longitude).name == name)
    }

    /// Stadiums are sold a new name every few years. The photograph keeps the one it was
    /// taken under.
    @Test(arguments: [
        ("Reliant Stadium", "NRG Stadium", 2014, 29.6855, -95.4113),
        ("Telstra Stadium", "Accor Stadium", 2021, -33.8471, 151.0634),
        ("AOL Arena", "Volksparkstadion", 2015, 53.5868, 9.8986),
        ("General Motors Place", "Rogers Arena", 2010, 49.2778, -123.1087),
    ])
    func aGroundHasTheNameOfTheYear(
        _ old: String, _ new: String, _ since: Int, _ latitude: Double, _ longitude: Double
    ) throws {
        let spot = Coordinate(latitude: latitude, longitude: longitude)
        let shipped = try Self.shipped.get()
        #expect(shipped.venues(at: spot, in: since - 1).first?.name == old)
        #expect(shipped.venues(at: spot, in: since).first?.name == new)
        #expect(shipped.venues(at: spot).first?.name == new)
    }

    @Test func aGroundThatIsGoneNamesOnlyWhatWasTakenThere() throws {
        let spot = Coordinate(latitude: 44.9738, longitude: -93.2580)
        let shipped = try Self.shipped.get()
        #expect(shipped.venues(at: spot, in: 2012).map(\.name)
            .contains("Hubert H Humphrey Metrodome"))
        #expect(!shipped.venues(at: spot, in: 2016).map(\.name)
            .contains("Hubert H Humphrey Metrodome"))
    }

    /// The parks people name a day after are marked, and a mini golf course the file
    /// calls a theme park is not.
    @Test func theWellKnownParksSayHowFarTheyGo() throws {
        let shipped = try Self.shipped.get()
        func size(_ latitude: Double, _ longitude: Double) -> Double? {
            shipped.venues(at: Coordinate(latitude: latitude, longitude: longitude))
                .first { [.zoo, .amusementPark].contains($0.kind) }?.size
        }
        #expect(size(33.8121, -117.9190) == 0.28)
        #expect(size(55.6747, 12.5657) == 0.13)
        #expect(size(38.53573, -0.11187) == nil)
    }

    /// A smaller ground stands inside this park, an aquarium. All around it, it is still
    /// the park.
    @Test(arguments: [
        ("Linnanmäki", 60.188862, 24.939508), ("Linnanmäki", 60.188745, 24.939670),
        ("Linnanmäki", 60.18771, 24.94142),
    ])
    func aWellKnownParkKeepsItsNameBesideWhatStandsInIt(
        _ park: String, _ latitude: Double, _ longitude: Double
    ) throws {
        let lunch = AssetRecord(
            stableID: "lunch", creationDate: Date(timeIntervalSince1970: 1_717_243_200),
            coordinate: Coordinate(latitude: latitude, longitude: longitude)
        )
        let namer = PlaceNamer(
            resolver: try Self.shipped.get(), assets: [lunch], signals: [:],
            placeIdentity: .empty, deviceTimeZone: .gmt
        )
        #expect(namer.name(for: [lunch]).venue == park)
    }

    /// Nobody knew how far these grounds go, so nobody stands on them by position alone:
    /// two wharves beside an aquarium in Sydney, a gallery beside the zoo in Rome, a
    /// showground and a garden in Buenos Aires, and the zoo beside a safari park in Singapore.
    @Test(arguments: [
        (-33.8718, 151.2022, "Sydney"), (-33.8675, 151.2019, "Sydney"),
        (41.9170, 12.4823, "Rome"), (-34.5790, -58.4212, "Buenos Aires"),
        (-34.5825, -58.4180, "Buenos Aires"), (1.4044, 103.7910, nil),
    ] as [(Double, Double, String?)])
    func aGroundOfUnknownSizeDoesNotNameItsNeighbours(
        _ latitude: Double, _ longitude: Double, _ town: String?
    ) throws {
        let walk = AssetRecord(
            stableID: "walk", creationDate: Date(timeIntervalSince1970: 1_717_243_200),
            coordinate: Coordinate(latitude: latitude, longitude: longitude)
        )
        let namer = PlaceNamer(
            resolver: try Self.shipped.get(), assets: [walk], signals: [:],
            placeIdentity: .empty, deviceTimeZone: .gmt
        )
        #expect(namer.name(for: [walk]) == PlaceNamer.Name(venue: nil, town: town))
    }

    /// Next door to all of these, and towns of their own.
    @Test(arguments: [
        ("Henderson", 36.0397, -114.9819), ("North Las Vegas", 36.1989, -115.1175),
        // Too far out for Las Vegas to name it, so the suburb does.
        ("Enterprise", 35.9800, -115.2500),
        ("Bethlehem", 31.7049, 35.2038), ("Dubai Marina", 25.0800, 55.1400),
    ])
    func aTownThatIsNoQuarterKeepsItsName(
        _ name: String, _ latitude: Double, _ longitude: Double
    ) throws {
        #expect(try town(latitude, longitude).name == name)
    }
}
