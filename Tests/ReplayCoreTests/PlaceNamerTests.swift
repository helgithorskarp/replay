import Foundation
import Testing
@testable import ReplayCore

/// What a post may say about where it was. The gazetteer knows what is near a
/// coordinate, which is not where the day happened: a landmark 100 m off is not the
/// lunch in the picture, "pool" is not a water park, and a neighbouring town is no news
/// about home.
@Suite
struct PlaceNamerTests {
    private typealias Fixture = GazetteerFixture

    /// One frame: where it was, which day, what the classifier and the
    /// describer made of it.
    private struct Frame {
        var latitude: Double?
        var longitude = 0.0
        var day = 0
        var labels: [String] = []
        var sign: String?
        /// Hours after noon of that day; the default follows the order.
        var hour: Double?
    }

    private struct Roll {
        var assets: [AssetRecord] = []
        var signals: [String: VisionSignals] = [:]

        mutating func add(_ frame: Frame) -> AssetRecord {
            let id = "frame-\(assets.count)"
            let asset = AssetRecord(
                stableID: id,
                creationDate: Date(
                    timeIntervalSince1970: 1_717_243_200
                        + Double(frame.day) * 86_400
                        + (frame.hour.map { $0 * 3_600 }
                            ?? Double(assets.count % 60) * 60)
                ),
                coordinate: frame.latitude.map {
                    Coordinate(latitude: $0, longitude: frame.longitude)
                },
                timeZoneIdentifier: "Europe/London"
            )
            var signal = VisionSignals(
                assetID: id,
                aestheticScore: 0.8,
                sceneLabels: frame.labels.map { SceneLabel($0, confidence: 0.8) }
            )
            signal.recognizedText = frame.sign.map {
                [RecognizedTextLine(text: $0, confidence: 0.9)]
            } ?? []
            assets.append(asset)
            signals[id] = signal
            return asset
        }
    }

    /// Ask the namer about `post`, on a roll that also holds `elsewhere`.
    private func name(
        _ rows: [Fixture.Row], _ post: [Frame], elsewhere: [Frame] = [],
        home: PlaceIdentity? = nil
    ) throws -> PlaceNamer.Name {
        var roll = Roll()
        let members = post.map { roll.add($0) }
        for frame in elsewhere { _ = roll.add(frame) }
        return PlaceNamer(
            resolver: try Fixture.resolver(rows),
            assets: roll.assets,
            signals: roll.signals,
            placeIdentity: home ?? PlaceIdentity.build(
                assets: roll.assets, deviceTimeZone: .gmt
            ),
            deviceTimeZone: .gmt
        ).name(for: members)
    }

    /// A roll that lives at this spot: forty separate days of it.
    private func livingAt(_ latitude: Double, _ longitude: Double) -> PlaceIdentity {
        PlaceIdentity(
            places: [
                PlaceIdentity.Place(
                    centre: Coordinate(latitude: latitude, longitude: longitude),
                    dayIndices: Array(0..<40), visitStarts: [0]
                )
            ],
            homeIndex: 0, homecomings: [:]
        )
    }

    private static let westminster = [
        GazetteerFixture.london,
        GazetteerFixture.venue("Trafalgar Square", .square, 51.50805, -0.12816),
    ]
    private static let waterPark = [
        GazetteerFixture.town("Uttoxeter", 52.89805, -1.86495, population: 13_089),
        GazetteerFixture.venue("Alton Towers", .amusementPark, 52.99121, -1.89241),
        GazetteerFixture.town("Cheadle", 52.98659, -1.98944, population: 12_165),
    ]

    /// The namer over a roll of exactly these frames.
    private func namer(
        _ rows: [Fixture.Row], _ frames: [Frame], pinned: Set<String> = []
    ) throws -> (PlaceNamer, [AssetRecord]) {
        var roll = Roll()
        let assets = frames.map { roll.add($0) }
        let namer = PlaceNamer(
            resolver: try Fixture.resolver(rows),
            assets: roll.assets, signals: roll.signals,
            placeIdentity: .empty, pinnedNames: pinned, deviceTimeZone: .gmt
        )
        return (namer, assets)
    }

    private func sheet(
        place: String?, venue: String? = nil, wasRead: Bool = false
    ) -> CaptionInputs {
        CaptionInputs(
            startDate: Date(timeIntervalSince1970: 1_717_243_200),
            endDate: Date(timeIntervalSince1970: 1_717_243_200),
            season: .summer,
            placeName: place,
            placeWasRead: wasRead,
            venueName: venue,
            assetCount: 1
        )
    }

    // MARK: - landmarks

    /// Lunch photographed 100 m from a monument: proximity alone does not name it, and the
    /// city is still true.
    @Test func anUnwitnessedLandmarkFallsBackToTheCity() throws {
        let answer = try name(Self.westminster, [
            Frame(latitude: 51.5085, longitude: -0.1285, sign: "PASTA OF THE DAY"),
            Frame(latitude: 51.5085, longitude: -0.1284, sign: "EXIT"),
            Frame(latitude: 51.5084, longitude: -0.1285),
        ])
        #expect(answer == PlaceNamer.Name(venue: nil, town: "London"))
    }

    /// Silence is not a witness either: nobody has looked at these frames yet.
    @Test func framesThatSaidNothingWitnessNothing() throws {
        let answer = try name(Self.westminster, [
            Frame(latitude: 51.5085, longitude: -0.1285),
            Frame(latitude: 51.5085, longitude: -0.1284),
        ])
        #expect(answer.venue == nil)
        #expect(answer.town == "London")
    }

    @Test func aLandmarkASignNamesIsPrinted() throws {
        let answer = try name(Self.westminster, [
            Frame(latitude: 51.5085, longitude: -0.1285, sign: "TRAFALGAR SQUARE WC2"),
            Frame(latitude: 51.5085, longitude: -0.1284),
        ])
        #expect(answer.venue == "Trafalgar Square")
    }

    /// Landmarks crowd together, and the nearest is not always the one the
    /// photograph is of. The witness picks, not the metre.
    @Test func theWitnessPicksBetweenLandmarksInReach() throws {
        let rows = [
            Fixture.london,
            Fixture.venue("Trafalgar Square", .square, 51.50805, -0.12816),
            Fixture.venue("Nelson's Column", .monument, 51.50777, -0.12792),
        ]
        let answer = try name(rows, [
            Frame(latitude: 51.50776, longitude: -0.12791,
                  sign: "Trafalgar Square"),
        ])
        #expect(answer.venue == "Trafalgar Square")
    }

    /// A museum called Pier is not named by every sign with a pier on it.
    @Test func aOneWordNameStandsAloneOnItsSign() throws {
        let rows = [
            Fixture.london, Fixture.venue("Pier", .museum, 51.5085, -0.1285),
        ]
        let passing = try name(rows, [
            Frame(latitude: 51.5085, longitude: -0.1285, sign: "PIER 39 PARKING"),
        ])
        #expect(passing.venue == nil)
        let proper = try name(rows, [
            Frame(latitude: 51.5085, longitude: -0.1285, sign: "The Pier"),
        ])
        #expect(proper.venue == "Pier")
    }

    // MARK: - grounds

    /// Inside the gates the camera's position is enough. A water slide's labels are only
    /// "pool" and "sky".
    @Test func theMiddleOfAThemeParkNeedsNoLabel() throws {
        let answer = try name(Self.waterPark, [
            Frame(latitude: 52.9920, longitude: -1.8930, labels: ["pool", "sky"]),
            Frame(latitude: 52.9915, longitude: -1.8915),
        ])
        #expect(answer.venue == "Alton Towers")
    }

    /// Downtown, 300 m is a different street, so a ground there needs a witness.
    @Test func aGroundDowntownNeedsAWitness() throws {
        let rows = [
            Fixture.town("Copenhagen", 55.67594, 12.56553, population: 1_153_615),
            Fixture.venue("Tivoli Gardens", .amusementPark, 55.6747, 12.56565),
        ]
        let square = Frame(latitude: 55.6757, longitude: 12.5693, labels: ["food"])
        #expect(try name(rows, [square])
            == PlaceNamer.Name(venue: nil, town: "Copenhagen"))
        let ride = Frame(latitude: 55.6740, longitude: 12.5683, labels: ["rollercoaster"])
        #expect(try name(rows, [square], elsewhere: [ride]).venue == "Tivoli Gardens")
    }

    /// A wax museum is filed as what a theme park is, and in a town the famous street
    /// it stands on is as near to its point as its own rooms are.
    @Test func anAttractionInATownNeedsAWitness() throws {
        let rows = [
            Fixture.town("Bayport", 37.77493, -132.41942, population: 827_526),
            Fixture.venue("Le Donjon de Bayport", .amusementPark, 37.80824, -132.41479),
        ]
        let wharf = Frame(latitude: 37.8080, longitude: -132.4177, labels: ["harbour"])
        #expect(try name(rows, [wharf, wharf])
            == PlaceNamer.Name(venue: nil, town: "Bayport"))
        let ticket = Frame(
            latitude: 37.8080, longitude: -132.4177, sign: "LE DONJON DE BAYPORT"
        )
        #expect(try name(rows, [ticket]).venue == "Le Donjon de Bayport")
        let ride = Frame(latitude: 37.8083, longitude: -132.4149, labels: ["carousel"])
        #expect(try name(rows, [wharf], elsewhere: [ride]).venue
            == "Le Donjon de Bayport")
    }

    /// The price of that, and it is accepted: a zoo or a theme park in a town is told by
    /// the town on a day when nobody took a picture of an animal, a ride or a sign.
    @Test func aZooInATownIsNamedByItsAnimals() throws {
        let kinds: [(PlaceNameResolver.VenueKind, String)] = [(.zoo, "elephant"), (.amusementPark, "carousel")]
        for (kind, label) in kinds {
            let rows = [
                Fixture.town("Bayport", 37.77493, -132.41942, population: 827_526),
                Fixture.venue("Harbour Gardens", kind, 37.80824, -132.41479),
            ]
            let path = Frame(latitude: 37.80851, longitude: -132.41479)
            #expect(try name(rows, [path, path, path])
                == PlaceNamer.Name(venue: nil, town: "Bayport"))
            var seen = path
            seen.labels = [label]
            #expect(try name(rows, [path, path, seen]).venue == "Harbour Gardens")
        }
    }

    /// A stadium stands in its town, and its middle is its own.
    @Test func aStadiumInATownNeedsNone() throws {
        let rows = [
            Fixture.town("Old Harbour", 53.45756, -12.28818, population: 21_447),
            Fixture.venue("Old Harbour", .stadium, 53.4630, -12.2910),
        ]
        let seat = Frame(latitude: 53.4631, longitude: -12.2914)
        #expect(try name(rows, [seat]).venue == "Old Harbour")
    }

    /// A town with a park in it that people name the day after, or do not. 140 m from its
    /// middle a photograph of a sandwich was still taken there.
    @Test func aDayInAWellKnownParkIsNamedAfterItInTheMiddleOfItsTown() throws {
        let lunch = Frame(latitude: 37.81126, longitude: -132.42, labels: ["food"])
        for kind in [PlaceNameResolver.VenueKind.amusementPark, .zoo] {
            for (latitude, people) in [(37.790, UInt32(150_000)), (37.811, 827_526)] {
                func rows(metres: UInt32) -> [Fixture.Row] {
                    [Fixture.town("Bayport", latitude, -132.42, population: people),
                     Fixture.ground("Ferry Gardens", kind, 37.81, -132.42, metres: metres)]
                }
                #expect(try name(rows(metres: 200), [lunch]).venue == "Ferry Gardens")
                // Nobody named it, or its fence is nearer: the town.
                for metres in [0, 100] as [UInt32] {
                    #expect(try name(rows(metres: metres), [lunch])
                        == PlaceNamer.Name(venue: nil, town: "Bayport"))
                }
                // A neighbour's kitchen.
                #expect(try name(
                    rows(metres: 200), [lunch], home: livingAt(37.8120, -132.4210)
                ) == PlaceNamer.Name())
            }
        }
    }

    /// The morning in the park does not name the dinner down the road.
    @Test func aWellKnownParkDoesNotNameTheStreetsAroundIt() throws {
        let rows = [
            Fixture.town("Bayport", 37.790, -132.42, population: 150_000),
            Fixture.ground("Ferry Gardens", .amusementPark, 37.81, -132.42, metres: 200),
        ]
        let ride = Frame(latitude: 37.8105, longitude: -132.42)
        let dinner = Frame(latitude: 37.8150, longitude: -132.42)
        #expect(try name(rows, [dinner, dinner], elsewhere: [ride, ride, ride])
            == PlaceNamer.Name(venue: nil, town: "Bayport"))
        #expect(try name(rows, [ride, ride, dinner]).venue == "Ferry Gardens")
    }

    /// The seals have a row of their own in the file, and the day was in the park.
    @Test func anAquariumInsideAWellKnownParkGivesWayToIt() throws {
        let rows = [
            Fixture.town("Bayport", 37.790, -132.42, population: 150_000),
            Fixture.ground("Ferry Gardens", .amusementPark, 37.81, -132.42, metres: 200),
            Fixture.venue("Seal House", .zoo, 37.8110, -132.42),
            Fixture.venue("Gardens Field", .stadium, 37.8090, -132.42),
        ]
        let pool = Frame(latitude: 37.8111, longitude: -132.42)
        #expect(try name(rows, [pool, pool]).venue == "Ferry Gardens")
        let seat = Frame(latitude: 37.8089, longitude: -132.42)
        #expect(try name(rows, [seat, seat]).venue == "Gardens Field")
    }

    /// A hall in the park has its own row and its own point. A picture near it that shows
    /// nothing of a match was still taken in the park.
    @Test func aHallInsideAWellKnownParkLeavesItItsName() throws {
        let rows = [
            Fixture.town("Bayport", 37.811, -132.42, population: 827_526),
            Fixture.ground("Ferry Gardens", .amusementPark, 37.81, -132.42, metres: 180),
            Fixture.venue("Gardens Hall", .stadium, 37.81, -132.4190),
        ]
        func seen(_ metresEast: Double, _ label: String = "food") -> Frame {
            Frame(latitude: 37.81, longitude: -132.42 + metresEast / 87_960, labels: [label])
        }
        for metres in [0, 60, 100, 150] as [Double] {
            #expect(try name(rows, [seen(metres)]).venue == "Ferry Gardens")
        }
        #expect(try name(rows, [seen(0), seen(0), seen(100), seen(100), seen(100)]).venue
            == "Ferry Gardens")
        #expect(try name(rows, [seen(0), seen(100)]).venue == "Ferry Gardens")
        #expect(try name(rows, [seen(100), seen(100, "stadium")]).venue == "Gardens Hall")
        // Past the fence neither of them is meant.
        #expect(try name(rows, [seen(200)]) == PlaceNamer.Name(venue: nil, town: "Bayport"))
    }

    /// Both are marked. Beside the small one stands whoever is in the large one.
    @Test func aSmallGroundInsideALargeOneIsOnlyAsLargeAsItIs() throws {
        let rows = [
            Fixture.town("Bayport", 37.790, -132.42, population: 150_000),
            Fixture.ground("Ferry Gardens", .amusementPark, 37.81, -132.42, metres: 200),
            Fixture.ground("Seal House", .zoo, 37.8110, -132.42, metres: 20),
        ]
        func seen(_ latitude: Double) -> Frame {
            Frame(latitude: latitude, longitude: -132.42, labels: ["food"])
        }
        #expect(try name(rows, [seen(37.81136)]).venue == "Ferry Gardens")
        #expect(try name(rows, [seen(37.8111)]).venue == "Seal House")
        #expect(try name(rows, [seen(37.8111), seen(37.8095)]).venue == "Ferry Gardens")
        #expect(try name(rows, [seen(37.8125)])
            == PlaceNamer.Name(venue: nil, town: "Bayport"))
    }

    /// Four rides do not make an afternoon in the streets a day in the park.
    @Test func aWellKnownParkNamesOnlyAPostMostlyTakenInIt() throws {
        let rows = [
            Fixture.town("Bayport", 37.790, -132.42, population: 150_000),
            Fixture.ground("Ferry Gardens", .amusementPark, 37.81, -132.42, metres: 130),
        ]
        func seen(_ kilometresNorth: Double) -> Frame {
            Frame(latitude: 37.81 + kilometresNorth / 111.2, longitude: -132.42, labels: ["food"])
        }
        let street = [seen(0.5), seen(0.5)], quarter = Array(repeating: seen(2), count: 4)
        let rides = Array(repeating: seen(0.05), count: 4)
        #expect(try name(rows, street + quarter + rides)
            == PlaceNamer.Name(venue: nil, town: "Bayport"))
        #expect(try name(rows, street + rides).venue == "Ferry Gardens")
        // Pictures that do not know where they were ask for half of the post, as everywhere.
        let sent = Frame(latitude: nil)
        #expect(try name(rows, [seen(0.05), sent]).venue == "Ferry Gardens")
        #expect(try name(rows, [seen(0.05), sent, sent]).venue == nil)
    }

    /// The file has some parks twice, a few hundred metres apart. A picture both of them
    /// hold is still one picture.
    @Test func aParkThatStandsInTheFileTwiceHasOneVoteForEachPicture() throws {
        let rows = [
            Fixture.town("Bayport", 37.790, -132.42, population: 150_000),
            Fixture.ground("Ferry Gardens", .amusementPark, 37.8100, -132.42, metres: 200),
            Fixture.ground("Ferry Gardens", .amusementPark, 37.8110, -132.42, metres: 200),
        ]
        let ride = Frame(latitude: 37.8105, longitude: -132.42, labels: ["food"])
        let dinner = Frame(latitude: 37.8150, longitude: -132.42, labels: ["food"])
        for post in [[ride, dinner, dinner], [ride, ride, dinner, dinner],
                     [ride, ride, dinner, dinner, dinner]] {
            #expect(try name(rows, post) == PlaceNamer.Name(venue: nil, town: "Bayport"))
        }
        #expect(try name(rows, [ride]).venue == "Ferry Gardens")
        #expect(try name(rows, [ride, ride, dinner]).venue == "Ferry Gardens")
    }

    /// A stadium is sold a new name every few years, and one day it is pulled down. A
    /// photograph says what stood there when it was taken.
    @Test func aGroundIsCalledWhatItWasCalledThatYear() throws {
        let rows = [
            Fixture.town("Bayport", 37.77493, -132.41942, population: 827_526),
            Fixture.ground("Harbour Bank Arena", .stadium, 37.83, -132.42, until: 2020),
            Fixture.ground("Coin Dome", .stadium, 37.83, -132.42, since: 2021),
            Fixture.ground("Old Lane", .stadium, 37.72, -132.42, until: 2017),
        ]
        // The roll begins on 1 June 2024.
        func seat(_ year: Int, _ latitude: Double) -> Frame {
            Frame(latitude: latitude + Double(year - 2024) * 1e-5, longitude: -132.42,
                  day: (year - 2024) * 365)
        }
        for (year, now) in [(2010, "Harbour Bank Arena"), (2020, "Harbour Bank Arena"),
                            (2021, "Coin Dome"), (2024, "Coin Dome")] {
            #expect(try name(rows, [seat(year, 37.8301)]).venue == now)
        }
        #expect(try name(rows, [seat(2017, 37.7201)]).venue == "Old Lane")
        #expect(try name(rows, [seat(2018, 37.7201)])
            == PlaceNamer.Name(venue: nil, town: "Bayport"))
        // A post over both names says the newer one, whichever picture opens it.
        for years in [[2019, 2019, 2023], [2023, 2019, 2019]] {
            #expect(try name(rows, years.map { seat($0, 37.8301) }).venue == "Coin Dome")
        }
    }

    /// People stand in every street, and music plays in it. That is no stadium unless
    /// the picture was taken inside one.
    @Test func aCrowdInTheStreetIsNoStadium() throws {
        let rows = [
            Fixture.town("Bayport", 37.77493, -132.41942, population: 827_526),
            Fixture.venue("Harbour Sports Centre", .stadium, 37.83, -132.42),
        ]
        func seen(_ label: String, _ latitude: Double) -> Frame {
            Frame(latitude: latitude, longitude: -132.42, labels: [label])
        }
        let tower = Frame(latitude: 37.8328, longitude: -132.42)
        for label in ["crowd", "concert", "sport"] {
            #expect(try name(rows, [tower, tower, seen(label, 37.8328)])
                == PlaceNamer.Name(venue: nil, town: "Bayport"))
            #expect(try name(rows, [tower, tower], elsewhere: [seen(label, 37.8310)]).venue
                == "Harbour Sports Centre")
        }
        #expect(try name(rows, [tower, tower, seen("stadium", 37.8328)]).venue
            == "Harbour Sports Centre")
        // Downtown, and at a party next door to it, not even there.
        let market = seen("crowd", 37.8315)
        #expect(try name(rows, [market], home: livingAt(37.8325, -132.42)).venue == nil)
        // A club one goes to all season long is not next door.
        var season = livingAt(37.70, -132.42)
        let games = (1...9).map { 100 * $0 }
        season.places.append(.init(
            centre: Coordinate(latitude: 37.83, longitude: -132.42),
            dayIndices: games, visitStarts: games
        ))
        #expect(try name(rows, [market], home: season).venue == "Harbour Sports Centre")
        let middle = [
            Fixture.town("Bayport", 37.83, -132.42, population: 827_526), rows[1],
        ]
        #expect(try name(middle, [market]) == PlaceNamer.Name(venue: nil, town: "Bayport"))
    }

    /// A board at the roadside is filed as a park. The park behind it is one.
    @Test func aPlaqueIsNoPark() throws {
        let plaque = Fixture.venue("Saint Brendan's Church Historical Marker", .park, 37.9, -132.6)
        let stop = Frame(latitude: 37.9001, longitude: -132.6)
        #expect(try name([plaque], [stop, stop]) == PlaceNamer.Name())
        let wood = Fixture.venue("Tall Woods Historic Site", .park, 37.9010, -132.6)
        #expect(try name([plaque, wood], [stop, stop]).venue == "Tall Woods Historic Site")
    }

    /// Half a kilometre out could be the hotel. A roller coaster seen the same
    /// day beside the park, in this post or not, settles it.
    @Test func itsEdgeNeedsSomethingSeenThatDay() throws {
        let edge = [Frame(latitude: 52.9958, longitude: -1.8924)]
        #expect(try name(Self.waterPark, edge).venue == nil)
        let witnessed = try name(Self.waterPark, edge, elsewhere: [
            Frame(latitude: 52.9925, longitude: -1.8924, labels: ["rollercoaster"]),
        ])
        #expect(witnessed.venue == "Alton Towers")
        let anotherDay = try name(Self.waterPark, edge, elsewhere: [
            Frame(latitude: 52.9925, longitude: -1.8924, day: 9, labels: ["rollercoaster"]),
        ])
        #expect(anotherDay.venue == nil)
    }

    /// A picture from the edge belongs to a day inside when most of that day
    /// stood in the middle of the park, whichever post holds it. A day spent
    /// at the edge does not.
    @Test func aDayInTheMiddleOfAParkVouchesForItsEdge() throws {
        let edge = [Frame(latitude: 52.9958, longitude: -1.8924)]
        let inside = [52.9920, 52.9915].map {
            Frame(latitude: $0, longitude: -1.8930, labels: ["pool"])
        }
        #expect(try name(Self.waterPark, edge, elsewhere: inside).venue == "Alton Towers")
        let outside = [52.9961, 52.9955].map {
            Frame(latitude: $0, longitude: -1.8930, labels: ["pool"])
        }
        #expect(try name(
            Self.waterPark, edge, elsewhere: outside + inside.prefix(1)
        ).venue == nil)
    }

    /// Labels match as whole words: "car" must not vouch for "carnival".
    @Test func aLabelIsAWholeWord() throws {
        let answer = try name(Self.waterPark, [
            Frame(latitude: 52.9945, longitude: -1.8924, labels: ["car", "bride"]),
        ])
        #expect(answer.venue == nil)
    }

    /// A picture filed under a place carries that place's one point. The same point on two
    /// days is a label, not where the camera stood.
    @Test func aCoordinateRepeatedOnTwoDaysIsALabelAndNotAPosition() throws {
        let rows = [
            Fixture.london,
            Fixture.venue("Wembley Stadium", .stadium, 51.55581, -0.27955),
        ]
        let point = Frame(latitude: 51.5570, longitude: -0.2790)
        var later = point
        later.day = 40
        #expect(try name(rows, [point]).venue == "Wembley Stadium")
        #expect(try name(rows, [point], elsewhere: [later])
            == PlaceNamer.Name(venue: nil, town: "London"))
    }

    /// Living beside a stadium is not visiting it.
    @Test func aGroundBesideHomeNeedsAWitness() throws {
        let rows = [
            Fixture.london,
            Fixture.venue("Wembley Stadium", .stadium, 51.55581, -0.27955),
        ]
        let home = livingAt(51.5600, -0.2800)
        let dinner = Frame(latitude: 51.5561, longitude: -0.2796, labels: ["food"])
        #expect(try name(rows, [dinner], home: home).venue == nil)
        let match = Frame(latitude: 51.5561, longitude: -0.2796, labels: ["arena"])
        #expect(try name(rows, [match], home: home).venue == "Wembley Stadium")
        #expect(try name(rows, [dinner]).venue == "Wembley Stadium")
    }

    /// The gazetteer holds ninety thousand parks, most of them corners of a
    /// town. A park names the day only where there is no town to name it.
    @Test func aParkNamesOnlyOpenCountry() throws {
        let hydePark = try name(
            [Fixture.london, Fixture.venue("Hyde Park", .park, 51.50735, -0.16571)],
            [Frame(latitude: 51.5074, longitude: -0.1657, labels: ["grass", "tree"])]
        )
        #expect(hydePark == PlaceNamer.Name(venue: nil, town: "London"))
        let yosemite = try name(
            [Fixture.venue("Yosemite National Park", .park, 37.84835, -119.55696)],
            [Frame(latitude: 37.8485, longitude: -119.5571)]
        )
        #expect(yosemite.venue == "Yosemite National Park")
    }

    /// A suburb is built more loosely than a city, and most of its streets lie outside
    /// the circle its people would fill there. The green round the corner is still not
    /// where the day was.
    @Test func aParkInASuburbIsNotOpenCountry() throws {
        let rows = [
            Fixture.town("Downers Grove", 41.80892, -88.01117, population: 49_732),
            Fixture.venue("Northside Park", .park, 41.82809, -88.01729),
        ]
        let kitchen = Frame(latitude: 41.82899, longitude: -88.01729, labels: ["food"])
        #expect(try name(rows, [kitchen, kitchen])
            == PlaceNamer.Name(venue: nil, town: "Downers Grove"))
        #expect(try name(rows, [kitchen, kitchen], home: livingAt(41.82899, -88.01729))
            == PlaceNamer.Name())
        let sign = Frame(latitude: 41.82899, longitude: -88.01729, sign: "Northside Park")
        #expect(try name(rows, [sign]).venue == "Northside Park")
    }

    /// Far out, a city that can still name the road does not take a wood its own name.
    @Test func aParkBeyondTheSuburbsKeepsItsName() throws {
        let rows = [
            Fixture.town("Bayport", 37.77493, -132.41942, population: 827_526),
            Fixture.venue("Tall Woods National Monument", .park, 37.89658, -132.5808),
        ]
        let trail = Frame(latitude: 37.8966, longitude: -132.5809, labels: ["outdoor", "tree"])
        #expect(try name(rows, [trail]).venue == "Tall Woods National Monument")
    }

    /// Whoever lives beside a wood is at home there, however far the next town is.
    @Test func aParkBesideHomeIsHome() throws {
        let rows = [Fixture.venue("Yosemite National Park", .park, 37.84835, -119.55696)]
        let garden = Frame(latitude: 37.8485, longitude: -119.5571)
        #expect(try name(rows, [garden], home: livingAt(37.8490, -119.5575))
            == PlaceNamer.Name())
        #expect(try name(rows, [garden], home: livingAt(37.7000, -119.5575)).venue
            == "Yosemite National Park")
    }

    /// The town that would be said instead is home, and home is never said. A park well
    /// away from the house keeps its name then, a green among its streets does not.
    @Test func aParkOutsideOnesOwnCityKeepsItsName() throws {
        let rows = [
            Fixture.town("Albuquerque", 35.08449, -106.65114, population: 559_121),
            Fixture.venue("Petroglyph National Monument", .park, 35.13964, -106.74910),
            Fixture.town("Downers Grove", 41.80892, -88.01117, population: 49_732),
            Fixture.venue("Northside Park", .park, 41.82809, -88.01729),
        ]
        let trail = Frame(latitude: 35.13965, longitude: -106.74915, labels: ["rocks"])
        #expect(try name(rows, [trail, trail], home: livingAt(35.08, -106.6))
            == PlaceNamer.Name(venue: "Petroglyph National Monument", town: nil))
        #expect(try name(rows, [trail, trail], home: livingAt(35.13, -106.73))
            == PlaceNamer.Name())
        #expect(try name(rows, [trail, trail])
            == PlaceNamer.Name(venue: "Petroglyph National Monument", town: "Albuquerque"))
        let kitchen = Frame(latitude: 41.82899, longitude: -88.01729, labels: ["food"])
        #expect(try name(rows, [kitchen, kitchen], home: livingAt(41.82899, -88.01729))
            == PlaceNamer.Name())
        #expect(try name(rows, [kitchen, kitchen], home: livingAt(41.7950, -88.0100))
            == PlaceNamer.Name())
    }

    /// A house at the edge of one's own city that somebody goes to all the time, a
    /// parent's or a friend's, is not a day out in the green beside it.
    @Test func aParkBesideAHouseOneGoesToAllTheTimeSaysNothing() throws {
        let rows = [
            Fixture.town("Albuquerque", 35.08449, -106.65114, population: 559_121),
            Fixture.venue("Carlos Rey Park", .park, 35.0700, -106.7350),
        ]
        let kitchen = Frame(latitude: 35.0709, longitude: -106.7350, labels: ["food"])
        func home(visits: Int) -> PlaceIdentity {
            var identity = livingAt(35.08449, -106.65114)
            let days = (1...visits).map { 100 * $0 }
            identity.places.append(.init(
                centre: Coordinate(latitude: 35.0709, longitude: -106.7350),
                dayIndices: days, visitStarts: days
            ))
            return identity
        }
        #expect(try name(rows, [kitchen, kitchen], home: home(visits: 8))
            == PlaceNamer.Name())
        // Been to once, it is an outing, and the park is the only name there is.
        #expect(try name(rows, [kitchen, kitchen], home: home(visits: 1)).venue
            == "Carlos Rey Park")
    }

    /// Between two towns nobody can say which one it was. The green there is still no
    /// more than a green, and the post says its date, unless the days around tell.
    @Test func aParkBetweenTwoTownsSaysNeither() throws {
        let rows = [
            Fixture.town("Westbury", 41.80, -88.05, population: 40_000),
            Fixture.town("Eastbury", 41.80, -87.99, population: 40_000),
            Fixture.venue("Meadow Park", .park, 41.80, -88.02),
        ]
        let picnic = Frame(latitude: 41.8002, longitude: -88.02, labels: ["grass"])
        #expect(try name(rows, [picnic, picnic]) == PlaceNamer.Name())
        let hotel = Frame(latitude: 41.80, longitude: -88.049, day: 1)
        #expect(try name(rows, [picnic, picnic], elsewhere: [hotel])
            == PlaceNamer.Name(venue: nil, town: "Westbury"))
        let sign = Frame(latitude: 41.8002, longitude: -88.02, sign: "Meadow Park")
        #expect(try name(rows, [sign]).venue == "Meadow Park")
    }

    /// Going back often does not take a park its name, whichever town could be said.
    @Test func aParkOneReturnsToKeepsItsName() throws {
        let woods = Coordinate(latitude: 37.89658, longitude: -132.5808)
        let rows = [Fixture.venue("Tall Woods National Monument", .park, 37.89658, -132.5808)]
        let city = Fixture.town("Bayport", 37.77493, -132.41942, population: 827_526)
        func home(at latitude: Double, _ longitude: Double, visits: Int) -> PlaceIdentity {
            var identity = livingAt(latitude, longitude)
            let days = (1...visits).map { 100 * $0 }
            identity.places.append(.init(centre: woods, dayIndices: days, visitStarts: days))
            return identity
        }
        let trail = Frame(latitude: 37.8966, longitude: -132.5809, labels: ["outdoor", "tree"])
        for visits in [7, 8] {
            let atHomeInTheCity = home(at: 37.7599, -132.4148, visits: visits)
            #expect(try name(rows + [city], [trail], home: atHomeInTheCity)
                == PlaceNamer.Name(venue: "Tall Woods National Monument", town: nil))
        }
        let fromAbroad = home(at: 51.5, -0.1, visits: 8)
        #expect(try name(rows + [city], [trail], home: fromAbroad)
            == PlaceNamer.Name(venue: "Tall Woods National Monument", town: "Bayport"))
        let besideIt = home(at: 37.9100, -132.5809, visits: 8)
        #expect(try name(rows, [trail], home: besideIt) == PlaceNamer.Name())
    }

    /// The map knows a park by one point, and its paths go on. Where nothing else is
    /// near, the post may open on a photograph taken further up one of them.
    @Test func aParkInOpenCountryIsAsLongAsItsPaths() throws {
        let rows = [Fixture.venue("Yosemite National Park", .park, 37.84835, -119.55696)]
        let inside = Frame(latitude: 37.8485, longitude: -119.5571)
        func opening(at latitude: Double) throws -> String? {
            let cover = Frame(latitude: latitude, longitude: -119.5571)
            return try name(rows, [cover, inside, inside]).venue
        }
        #expect(try opening(at: 37.8542) == "Yosemite National Park")
        #expect(try opening(at: 37.8602) == nil)
    }

    /// A walk in a park, and pictures that joined it without knowing where they were.
    @Test func aGrownPostKeepsTheNameOfItsPark() throws {
        let inside = Frame(latitude: 37.8485, longitude: -119.5571)
        let (namer, assets) = try namer(
            [Fixture.venue("Yosemite National Park", .park, 37.84835, -119.55696)],
            [inside, inside, Frame(), Frame(), Frame()]
        )
        var inputs = sheet(place: nil)
        namer.rename(&inputs, for: assets, founders: Array(assets.prefix(2)))
        #expect(inputs.venueName == "Yosemite National Park")
    }

    /// Most of the post has to have been there.
    @Test func aGroundNeedsMostOfThePost() throws {
        let inside = Frame(latitude: 52.9920, longitude: -1.8930)
        let town = Frame(latitude: 52.8980, longitude: -1.8650)
        let answer = try name(Self.waterPark, [town, inside, town])
        #expect(answer == PlaceNamer.Name(venue: nil, town: "Uttoxeter"))
        // Opened on the ride, it is under neither name.
        #expect(try name(Self.waterPark, [inside, town, town]) == PlaceNamer.Name())
    }

    /// A week around the corner from a park was no week at the park, and the drive home at
    /// night belongs to the day there.
    @Test func aParkIsNotTheNameOfAnotherDay() throws {
        let inside = Frame(latitude: 52.9920, longitude: -1.8930)
        func venue(day: Int, hour: Double, at latitude: Double = 52.9750) throws -> String? {
            let other = Frame(latitude: latitude, longitude: -1.8930, day: day, hour: hour)
            return try name(Self.waterPark, [inside, inside, other], home: livingAt(50.0, -12.0)).venue
        }
        #expect(try venue(day: 0, hour: 2) == "Alton Towers")
        #expect(try venue(day: 0, hour: 11.5) == "Alton Towers")
        #expect(try venue(day: 0, hour: 21) == nil)
        #expect(try venue(day: 3, hour: 2) == nil)
        #expect(try venue(day: 3, hour: 2, at: 52.9921) == "Alton Towers")
        // Six hundred metres from the middle it may be the hotel at the gate.
        #expect(try venue(day: 0, hour: 2, at: 52.9966) == "Alton Towers")
        #expect(try venue(day: 3, hour: 2, at: 52.9966) == nil)
    }

    // MARK: - parks a state has named

    /// A town in the open sea, `kilometres` north of it a spot.
    private static func north(_ kilometres: Double, day: Int = 0, _ labels: String...) -> Frame {
        Frame(
            latitude: 41.80 + kilometres / 111.19, longitude: -42.0, day: day,
            labels: labels.isEmpty ? ["outdoor"] : labels
        )
    }
    private static func park(_ name: String, _ kilometres: Double) -> Fixture.Row {
        Fixture.venue(name, .park, 41.80 + kilometres / 111.19, -42.0)
    }
    private static func town(_ name: String, _ kilometres: Double, people: UInt32) -> Fixture.Row {
        Fixture.town(name, 41.80 + kilometres / 111.19, -42.0, population: people)
    }
    /// Lives in one place and has been to another on so many separate days.
    private func living(_ home: Double, visiting away: Double, times: Int) -> PlaceIdentity {
        var identity = livingAt(41.80 + home / 111.19, -42.0)
        let days = (1...times).map { 100 * $0 }
        identity.places.append(.init(
            centre: Coordinate(latitude: 41.80 + away / 111.19, longitude: -42.0),
            dayIndices: days, visitStarts: days
        ))
        return identity
    }

    /// Between two small towns a green is a green. What a state has named is a day out, and
    /// its name says so in any language.
    @Test(arguments: [
        ("Fort Meadow National Monument", true), ("Bill Meadow Cape State Park", true),
        ("Meadow State Historic Site", true), ("Meadow Bay State Beach", true),
        ("MEADOW PROVINCIAL PARK", true), ("Meadow Hills Country Park", true),
        ("Nationalpark Hohe Wiese", true), ("Parc Naturel Régional de la Prairie", true),
        ("Parque Nacional del Prado", true), ("Parco nazionale del Prato", true),
        ("Niityn Kansallispuisto", true), ("Çayır Milli Parkı", true),
        ("Łąkowski Park Narodowy", true), ("Gan Le’ummi Meadow", true),
        ("Meadow Park", false), ("Meadow Memorial Park", false),
        ("Nationals Park", false), ("United States Parkway", false),
        ("National Avenue Park", false), ("Parque Natural Municipal do Prado", false),
        ("Meadow State Public Shooting Area", false),
    ])
    func aParkAStateHasNamedIsADayOutBetweenTwoTowns(_ park: String, _ isNamed: Bool) throws {
        let rows = [
            Self.town("Westbury", -2.5, people: 40_000), Self.town("Eastbury", 2.5, people: 40_000),
            Self.park(park, 0),
        ]
        let walk = Self.north(0.05)
        #expect(try name(rows, [walk, walk])
            == PlaceNamer.Name(venue: isNamed ? park : nil, town: nil))
        // In the streets of one of them it is a corner of the town.
        let streets = [Self.town("Westbury", 0.5, people: 40_000), Self.park(park, 0)]
        #expect(try name(streets, [walk, walk]) == PlaceNamer.Name(venue: nil, town: "Westbury"))
    }

    /// A house in the middle of a small town is not next door to the park outside it.
    @Test func aStateParkOutsideOnesOwnSmallTownKeepsItsName() throws {
        let rows = [
            Self.town("Smallton", 0, people: 15_000), Self.park("Presque Rock State Park", 3.7),
        ]
        let trail = Self.north(3.75)
        #expect(try name(rows, [trail, trail], home: livingAt(41.80, -42.0))
            == PlaceNamer.Name(venue: "Presque Rock State Park", town: nil))
        // Around the house itself it is.
        #expect(try name(rows, [trail, trail], home: livingAt(41.80 + 1.5 / 111.19, -42.0))
            == PlaceNamer.Name())
    }

    /// A few hundred people do not give their name to what a nation has named, nor a few
    /// more to a wood an hour's walk away.
    @Test func aVillageDoesNotNameTheParkOutsideIt() throws {
        let site = [
            Self.town("Hamlet", 0, people: 600), Self.park("Saint Brendan National Historic Site", 1.2),
        ]
        #expect(try name(site, [Self.north(1.25)]).venue == "Saint Brendan National Historic Site")
        func wood(_ kilometres: Double) throws -> PlaceNamer.Name {
            try name(
                [Self.town("Village", 0, people: 2_400), Self.park("Tall Woods", kilometres)],
                [Self.north(kilometres + 0.05)]
            )
        }
        #expect(try wood(2.5).venue == "Tall Woods")
        #expect(try wood(1.2) == PlaceNamer.Name(venue: nil, town: "Village"))
    }

    /// Eight walks in a wood are eight walks, and the city twenty kilometres away was not
    /// where they were.
    @Test func aWoodOneOftenWalksInKeepsItsName() throws {
        let rows = [
            Self.town("Bayport", 0, people: 827_526), Self.town("Hillside", 42, people: 120_000),
            Self.park("Tall Woods", 18),
        ]
        for times in [7, 8, 30] {
            let home = living(42, visiting: 18, times: times)
            #expect(try name(rows, [Self.north(18.05)], home: home).venue == "Tall Woods", "\(times)")
        }
        let often = living(42, visiting: 18, times: 8)
        let (walk, dinner) = (Self.north(18.05), Self.north(18.05, "food"))
        #expect(try name(rows, [dinner, walk, walk], home: often).venue == "Tall Woods")
        #expect(try name(rows, [dinner, walk], home: often)
            == PlaceNamer.Name(venue: nil, town: "Bayport"))
        // Dinner in its suburbs is dinner in the city.
        let near = [rows[0], rows[1], Self.park("Tall Woods", 15.9)]
        #expect(try name(
            near, [Self.north(15.95, "food")], home: living(42, visiting: 15.95, times: 8)
        ) == PlaceNamer.Name(venue: nil, town: "Bayport"))
    }

    /// Outside one's own city a park has no other name: the city is home. Often is no
    /// reason to say less, a kitchen is.
    @Test func aParkOutsideOnesOwnCityKeepsItsNameHoweverOften() throws {
        for park in ["Stone Pictures National Monument", "Stone Mesa"] {
            let rows = [Self.town("Dukeport", 0, people: 559_121), Self.park(park, 10)]
            let home = living(1, visiting: 10, times: 12)
            let (walk, dinner) = (Self.north(10.05), Self.north(10.05, "interior_room"))
            #expect(try name(rows, [walk, walk], home: home) == PlaceNamer.Name(venue: park, town: nil))
            #expect(try name(rows, [walk, walk, dinner], home: home).venue == park)
            #expect(try name(rows, [walk, dinner, dinner], home: home) == PlaceNamer.Name())
        }
    }

    /// Vision names the people in a room far more often than the room. What it says of a
    /// parent's house beside a park is what it said of real ones, and a tree it does not see
    /// out of doors is a Christmas tree.
    @Test(arguments: [
        ["food"], ["people", "child", "material", "bookshelf"], ["people", "adult", "clothing"],
        ["people", "baby", "textile"], ["people", "structure", "fireplace"],
        ["people", "tree", "christmas_tree"], [],
    ])
    func aHouseOneOftenVisitsBesideAParkIsNoWalk(_ labels: [String]) throws {
        for park in ["Stone Pictures National Monument", "Stone Mesa"] {
            var room = Self.north(10.05)
            room.labels = labels
            let walk = Self.north(10.05)
            let city = Self.town("Dukeport", 0, people: 559_121)
            let ownCity = [city, Self.park(park, 10)]
            let often = living(1, visiting: 10, times: 12)
            #expect(try name(ownCity, [room, room], home: often) == PlaceNamer.Name())
            #expect(try name(ownCity, [walk, room], home: often) == PlaceNamer.Name())
            // Nor where two towns could be the one, or where the town is another.
            let rivals = [
                Self.town("Westbury", 7.5, people: 40_000), Self.town("Eastbury", 12.5, people: 40_000),
                Self.park(park, 10),
            ]
            let away = living(90, visiting: 10, times: 12)
            #expect(try name(rivals, [room, room], home: away) == PlaceNamer.Name())
            #expect(try name(ownCity, [room, room], home: away)
                == PlaceNamer.Name(venue: nil, town: "Dukeport"))
        }
    }

    /// Vision names the sea, a lake or snow without a word about being out of doors. The
    /// sets are what it said of real pictures.
    @Test(arguments: [
        (["ocean", "water", "water_body", "liquid"], true),
        (["people", "adult", "eyeglasses", "water_body", "lake"], true),
        (["water_body", "water", "liquid"], true),
        (["snow", "frozen", "liquid", "water", "jacket"], true),
        (["beach", "people"], true), (["shore"], true), (["river"], true), (["waterfall"], true),
        (["water", "liquid", "food"], false), (["pool", "water", "liquid"], false),
        (["water_body", "water", "pool"], false), (["ocean", "aquarium", "people"], false),
        (["water_body", "lake", "interior_room"], false),
    ])
    func waterAndSnowAreOutOfDoors(_ labels: [String], _ isOutside: Bool) throws {
        let rows = [Self.town("Bayport", 0, people: 827_526), Self.park("Barefoot Beach", 18)]
        var picture = Self.north(18.05)
        picture.labels = labels
        #expect(try name(rows, [picture], home: living(90, visiting: 18.05, times: 8)).venue
            == (isOutside ? "Barefoot Beach" : nil))
    }

    /// A green beside a house takes nothing from its town: the same house a little further on
    /// says it too. Beside what a nation has named, a city beyond whose suburbs it lies is not said.
    @Test func aHouseBesideAGreenKeepsItsTown() throws {
        let city = Self.town("Bayport", 0, people: 827_526)
        let often = living(90, visiting: 18.05, times: 8)
        for labels in ["people", "food"] {
            let room = Self.north(18.05, labels)
            #expect(try name([city], [room], home: often).town == "Bayport")
            #expect(try name([city, Self.park("Gold Park", 18)], [room], home: often)
                == PlaceNamer.Name(venue: nil, town: "Bayport"))
            #expect(try name([city, Self.park("Gold National Monument", 18)], [room], home: often)
                == PlaceNamer.Name())
        }
    }

    /// A village's suburbs end sooner for a walk. A house one often visits stays in them, so
    /// where no town can be said the green beside it does not speak instead.
    @Test func aHouseOutsideAVillageIsNotHeadedWithTheGreen() throws {
        for park in ["River Bluff Park", "Sterling State Park"] {
            let rows = [Self.town("Village", 0, people: 2_400), Self.park(park, 2.5)]
            let (walk, room) = (Self.north(2.55), Self.north(2.55, "people", "child", "material"))
            let atHomeThere = living(-1, visiting: 2.55, times: 8)
            #expect(try name(rows, [walk], home: atHomeThere).venue == park)
            #expect(try name(rows, [room], home: atHomeThere) == PlaceNamer.Name())
            // Nor between two villages that could both be the one.
            let rivals = [
                Self.town("Westham", 0, people: 2_400), Self.town("Eastham", 5.1, people: 2_400),
                Self.park(park, 2.5),
            ]
            let away = living(90, visiting: 2.55, times: 8)
            #expect(try name(rivals, [walk], home: away) == PlaceNamer.Name(venue: park, town: nil))
            #expect(try name(rivals, [room], home: away) == PlaceNamer.Name())
            // The village itself is said of the house, whatever the park beside it is called.
            #expect(try name(rows, [room], home: away)
                == PlaceNamer.Name(venue: nil, town: "Village"))
        }
    }

    // MARK: - the town

    /// Three towns in one post have no common name, however many of its frames
    /// one of them has. A picture that does not say where it was is no such
    /// contradiction, so half the post is enough beside those.
    @Test func theTownIsTheOneMostOfThePostWasIn() throws {
        let rows = [Fixture.london, Fixture.paris, Fixture.cannes]
        let london = Frame(latitude: 51.5085, longitude: -0.1257)
        let paris = Frame(latitude: 48.8534, longitude: 2.3488)
        let cannes = Frame(latitude: 43.5513, longitude: 7.0127)
        #expect(try name(rows, [london, london, paris, cannes]).town == nil)
        #expect(try name(rows, [london, london, Frame(), Frame()]).town == "London")
        #expect(try name(rows, [london, london, paris, paris]).town == nil)
        #expect(try name(rows, [london, paris, cannes, Frame()]).town == nil)
    }

    /// The name must be true of the post, not only of its geotagged frames: one located
    /// frame in four does not place the other three.
    @Test func framesWithNoPositionStillCount() throws {
        let london = Frame(latitude: 51.5085, longitude: -0.1257)
        #expect(try name([Fixture.london], [london, Frame(), Frame(), Frame()]).town == nil)
        #expect(try name([Fixture.london], [london, london, Frame(), Frame()]).town == "London")
        #expect(try name([Fixture.london], [Frame(), Frame()]) == PlaceNamer.Name())
    }

    /// Most of a post chooses its place, and the reader meets it under the
    /// first picture. Two pictures by the sea do not put the one from the
    /// valley there, on the cover or behind it.
    @Test func theNameIsTrueOfEveryPicture() throws {
        let rows = [Fixture.cannes, Fixture.town("Grasse", 43.65783, 6.92537, population: 48_865)]
        let sea = Frame(latitude: 43.5513, longitude: 7.0127)
        // Past the reach of a town this size, and past twice that.
        let suburb = Frame(latitude: 43.6000, longitude: 7.1050)
        let valley = Frame(latitude: 43.8400, longitude: 6.7000)
        #expect(try name(rows, [valley, sea, sea]).town == nil)
        #expect(try name(rows, [sea, sea, valley]).town == nil)
        #expect(try name(rows, [suburb, sea, sea]).town == nil)
        #expect(try name(rows, [sea, sea, suburb]).town == "Cannes")
        #expect(try name(rows, [sea, sea, sea]).town == "Cannes")
    }

    /// A picture that does not know where it was goes by the one taken nearest
    /// to it, in this post or out of it.
    @Test func aFrameWithNoPositionGoesByItsNeighbourInTime() throws {
        let morning = Frame(latitude: 51.5085, longitude: -0.1257, hour: 0)
        let lost = Frame(hour: 8)
        let abroad = Frame(latitude: 48.8534, longitude: 2.3488, hour: 7.5)
        let nearby = Frame(latitude: 51.5100, longitude: -0.1300, hour: 7.5)
        let rows = [Fixture.london, Fixture.paris]
        // Behind the cover silence is no contradiction, on the cover it is.
        #expect(try name(rows, [morning, lost]).town == "London")
        #expect(try name(rows, [lost, morning]).town == nil)
        #expect(try name(rows, [lost, morning], elsewhere: [nearby]).town == "London")
        #expect(try name(rows, [morning, lost], elsewhere: [abroad]).town == nil)
        // Too long before to speak for it.
        var early = abroad
        early.hour = 6
        #expect(try name(rows, [morning, lost], elsewhere: [early]).town == "London")
    }

    /// The match names the post only while the match is what it opens on.
    @Test func aGroundIsNotTheNameOfADinnerAcrossTown() throws {
        let rows = [
            Fixture.london,
            Fixture.venue("Wembley Stadium", .stadium, 51.55584, -0.27958),
        ]
        let match = Frame(latitude: 51.5558, longitude: -0.2796, labels: ["stadium"])
        let dinner = Frame(latitude: 51.5300, longitude: -0.2300)
        #expect(try name(rows, [match, match, match, dinner])
            == PlaceNamer.Name(venue: "Wembley Stadium", town: "London"))
        #expect(try name(rows, [dinner, match, match, match])
            == PlaceNamer.Name(venue: nil, town: "London"))
    }

    /// A quarter with a name of its own does not name a dinner in the city. The
    /// city names both, and only while the dinner is what the reader sees first.
    @Test func theCoverIsInTheCityAndNotInItsQuarter() throws {
        let rows = [
            Fixture.london, Fixture.cannes, Fixture.antibes,
            Fixture.town("Wembley", 51.55242, -0.29686, population: 102_856),
        ]
        let quarter = Frame(latitude: 51.5535, longitude: -0.2900)
        let dinner = Frame(latitude: 51.5300, longitude: -0.2300)
        #expect(try name(rows, [dinner, quarter, quarter, quarter]).town == "London")
        #expect(try name(rows, [quarter, quarter, quarter, dinner]).town == "Wembley")
        // Two towns of a size are two towns, and most of the post chooses.
        let bay = Frame(latitude: 43.5800, longitude: 7.1200)
        let border = Frame(latitude: 43.5630, longitude: 7.0600)
        #expect(try name(rows, [border, bay, bay, bay]).town == "Antibes")
    }

    /// A town is still the same town hours later. A ground is left when the
    /// match is over, so only a picture from the same hour says the cover is of it.
    @Test func aGroundIsBorrowedOnlyFromTheSameHour() throws {
        let rows = [
            Fixture.london,
            Fixture.venue("Wembley Stadium", .stadium, 51.55584, -0.27958),
        ]
        func venue(coverAt hour: Double) throws -> PlaceNamer.Name {
            func match(_ hour: Double) -> Frame {
                Frame(latitude: 51.5558, longitude: -0.2796, labels: ["stadium"], hour: hour)
            }
            return try name(rows, [Frame(hour: hour), match(0), match(0.5), match(1)])
        }
        #expect(try venue(coverAt: 2) == .init(venue: "Wembley Stadium", town: "London"))
        #expect(try venue(coverAt: 5) == .init(venue: nil, town: "London"))
    }

    /// Halfway between two towns, the days around the photograph know which
    /// one the trip was to. With nobody to ask it stays silent.
    @Test func anAmbiguousSpotGoesToTheTownOfTheDaysAroundIt() throws {
        let rows = [Fixture.cannes, Fixture.antibes]
        let between = Frame(latitude: 43.5664, longitude: 7.0690, day: 10)
        let inCannes = Frame(latitude: 43.5513, longitude: 7.0127, day: 12)
        #expect(try name(rows, [between]).town == nil)
        #expect(try name(rows, [between], elsewhere: [inCannes]).town == "Cannes")
        var months = inCannes
        months.day = 60
        #expect(try name(rows, [between], elsewhere: [months]).town == nil)
    }

    /// A photograph from the middle of the city says where the trip went, not
    /// whose streets the bridge ends in. One from the foot of the bridge does.
    @Test func onlyAPictureNextDoorSettlesWhichTown() throws {
        let rows = [
            Fixture.town("Lisbon", 38.72509, -9.1498, population: 517_802),
            Fixture.town("Almada", 38.67902, -9.1569, population: 101_500),
        ]
        let bridge = Frame(latitude: 38.6944, longitude: -9.1545, day: 10)
        let uptown = Frame(latitude: 38.7480, longitude: -9.1500, day: 10)
        #expect(try name(rows, [bridge], elsewhere: [uptown]).town == nil)
        let ashore = Frame(latitude: 38.6800, longitude: -9.1560, day: 10)
        #expect(try name(rows, [bridge], elsewhere: [uptown, ashore]).town == "Almada")
    }

    // MARK: - a post that was cut again

    /// The afternoon at the ground and the evening in town were one post, and
    /// then they were not. Each half answers for its own frames.
    @Test func aCutPostIsAskedAgain() throws {
        let match = Frame(latitude: 52.9920, longitude: -1.8930)
        let evening = Frame(latitude: 52.8980, longitude: -1.8650)
        let (namer, assets) = try namer(
            Self.waterPark, [match, match, match, evening, evening]
        )
        var inputs = sheet(place: nil)
        // Together they were in two places, so they have no name.
        namer.rename(&inputs, for: assets)
        #expect(inputs.venueName == nil)
        #expect(inputs.placeName == nil)
        namer.rename(&inputs, for: Array(assets.prefix(3)))
        #expect(inputs.venueName == "Alton Towers")
        namer.rename(&inputs, for: Array(assets.suffix(2)))
        #expect(inputs.venueName == nil)
        #expect(inputs.placeName == "Uttoxeter")
        // And it is only ever a question about the frames, so putting them
        // back puts the name back.
        namer.rename(&inputs, for: Array(assets.prefix(3)))
        #expect(inputs.venueName == "Alton Towers")
    }

    /// Pictures that do not know where they were join a post that has a name. They take
    /// the majority away, and the name is as true as before.
    @Test func aGrownPostKeepsItsName() throws {
        let sea = Frame(latitude: 43.5513, longitude: 7.0127)
        let valley = Frame(latitude: 43.8400, longitude: 6.7000)
        let (namer, assets) = try namer([Fixture.cannes], [
            sea, Frame(day: 40), Frame(day: 41), Frame(day: 42), valley,
        ])
        let founders = Array(assets.prefix(1)), grown = Array(assets.prefix(4))
        var inputs = sheet(place: nil)
        namer.rename(&inputs, for: grown)
        #expect(inputs.placeName == nil)
        namer.rename(&inputs, for: grown, founders: founders)
        #expect(inputs.placeName == "Cannes")
        // One that is known to be from somewhere else still takes it away.
        namer.rename(&inputs, for: assets, founders: founders)
        #expect(inputs.placeName == nil)
    }

    /// A picture from across town and two that do not know where they were: most of the
    /// post still names the town, and the ground is asked of those who were there first.
    @Test func aGrownPostKeepsTheNameOfItsGround() throws {
        let match = Frame(latitude: 51.5558, longitude: -0.2796, labels: ["stadium"])
        let (namer, assets) = try namer([
            Fixture.london, Fixture.venue("Wembley Stadium", .stadium, 51.55584, -0.27958),
        ], [match, match, Frame(latitude: 51.5750, longitude: -0.2796), Frame(), Frame()])
        var inputs = sheet(place: nil)
        namer.rename(&inputs, for: assets)
        #expect(inputs.venueName == nil)
        namer.rename(&inputs, for: assets, founders: Array(assets.prefix(2)))
        #expect(inputs.venueName == "Wembley Stadium")
        #expect(inputs.placeName == "London")
    }

    /// What the reader wrote, and what a sign in the picture says, are better
    /// words than a gazetteer's. The caller settles those; this leaves them.
    @Test func aPinAndAReadSignOutrankTheGazetteer() throws {
        let (namer, assets) = try namer(
            [Fixture.london], [Frame(latitude: 51.5085, longitude: -0.1257)],
            pinned: ["Grandma's"]
        )
        var pinned = sheet(place: "Grandma's")
        namer.rename(&pinned, for: assets)
        #expect(pinned.placeName == "Grandma's")
        var read = sheet(place: "House of Wonders", wasRead: true)
        namer.rename(&read, for: assets)
        #expect(read.placeName == "House of Wonders")
        var stale = sheet(place: "Paris")
        namer.rename(&stale, for: assets)
        #expect(stale.placeName == "London")
    }

    // MARK: - home

    /// Home is never a caption. A house between two filed towns resolves to either, so
    /// distance is checked as well as the name.
    @Test func homeUnderANeighbouringNameStaysSilent() throws {
        let rows = [Fixture.cannes, Fixture.antibes]
        let home = livingAt(43.5600, 7.0450)
        // Under three kilometres from the door, and over the town line.
        let round = Frame(latitude: 43.5715, longitude: 7.0760)
        #expect(try name(rows, [round]).town == "Antibes")
        #expect(try name(rows, [round], home: home).town == nil)
        // The far side of the home town is six kilometres off, and is home.
        let farSide = Frame(latitude: 43.5500, longitude: 6.9700)
        #expect(try name(rows, [farSide]).town == "Cannes")
        #expect(try name(rows, [farSide], home: home).town == nil)
        // The middle of the next town is somewhere else.
        let nextTown = Frame(latitude: 43.5813, longitude: 7.1249)
        #expect(try name(rows, [nextTown], home: home).town == "Antibes")
    }

    /// `homeIndex` is only the place with the most days; on a small library a weekend away
    /// can win it.
    @Test func aMostVisitedPlaceIsNotYetAHome() throws {
        let weekend = (0..<3).map {
            Frame(latitude: 51.5085, longitude: -0.1257, day: $0)
        }
        #expect(try name([Fixture.london], weekend).town == "London")
    }

    /// Eight days in one town are home when they are spread over a year, and a journey when
    /// they follow each other. Somebody with few pictures had their own town over every post.
    @Test(arguments: [(1, false, "London"), (40, false, nil), (40, true, "London")] as [(Int, Bool, String?)])
    func aSmallLibraryHasAHomeToo(every days: Int, livesElsewhere: Bool, says town: String?) throws {
        let (roll, signals) = InventedRoll.days(8 + (livesElsewhere ? 12 : 0), framesPerDay: 4)
        let assets = roll.enumerated().map { offset, frame in
            var frame = frame
            let day = offset / 4, isInLondon = day < 8
            frame.creationDate = Date(
                timeIntervalSince1970: 1_717_243_200 + Double(offset % 4) * 600
                    + 86_400 * Double(isInLondon ? day * days : (day - 8) * 40 + 20)
            )
            frame.coordinate = isInLondon
                ? Coordinate(latitude: 51.5085, longitude: -0.1257)
                : Coordinate(latitude: 43.5513, longitude: 7.0128)
            return frame
        }
        var input = InventedRoll.input(assets: assets, signals: signals)
        input.placeNames = try Fixture.resolver([Fixture.london, Fixture.cannes])
        let there = Set(assets.prefix(32).map(\.stableID))
        let posts = ReplayPipeline.run(input).state.queue.filter { !there.isDisjoint(with: $0.orderedAssetIDs) }
        #expect(!posts.isEmpty)
        for post in posts {
            #expect(post.captionInputs?.placeName == town)
            #expect((post.headline == "London") == (town != nil))
            #expect(!post.headline.isEmpty)
        }
    }
}
