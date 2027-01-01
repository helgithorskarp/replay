import Foundation
import Testing
@testable import ReplayCore

/// What stands under each page of a post. All of these towns are in the open sea.
@Suite("Every page says its own day")
struct PageDaysTests {
    private static let home = Coordinate(latitude: -30, longitude: -20)
    private static let north = Coordinate(latitude: -36, longitude: -12)
    private static let nearby = Coordinate(latitude: -36.2, longitude: -12)
    private static let south = Coordinate(latitude: -38, longitude: -12)
    private static let american = Locale(identifier: "en_US")
    private static let places = [("Home Town", home), ("North Haven", north), ("mill Haven", nearby), ("South Haven", south)]

    private static func resolver() throws -> PlaceNameResolver {
        try GazetteerFixture.resolver(places.map {
            GazetteerFixture.town($0.0, $0.1.latitude, $0.1.longitude, population: 60_000)
        })
    }

    /// So many days after noon on the first of June 2024.
    private struct Shot { var at: Coordinate?; var day: Double; var zone = "UTC" }

    private struct Told {
        var post: PostSpec
        var assets: [String: AssetRecord]
        var namer: PlaceNamer?

        func pages(_ pages: [[String]]) -> [String] {
            post.captions(ofPages: pages, for: american) { assets[$0] }
                .map { [$0.place, $0.date].compactMap(\.self).joined(separator: " | ") }
        }
    }

    /// A post of these, for somebody with pictures of thirty-two days at home, or of one a month.
    private func told(
        _ shots: [Shot], place: String? = nil, isSmallLibrary: Bool = false,
        _ change: (inout PostSpec) -> Void = { _ in }
    ) throws -> Told {
        func asset(_ id: String, _ shot: Shot) -> AssetRecord {
            AssetRecord(
                stableID: id, creationDate: Date(timeIntervalSince1970: 1_717_243_200 + shot.day * 86_400),
                coordinate: shot.at, timeZoneIdentifier: shot.zone
            )
        }
        let members = shots.enumerated().map { asset("m\($0)", $1) }
        let roll = members + (0..<(isSmallLibrary ? 8 : 32)).map {
            asset("h\($0)", Shot(at: Self.home, day: -40 - Double($0) * (isSmallLibrary ? 35 : 1)))
        }
        let namer = PlaceNamer(
            resolver: try Self.resolver(), assets: roll, signals: [:],
            placeIdentity: PlaceIdentity.build(assets: roll, deviceTimeZone: .gmt), deviceTimeZone: .gmt
        )
        let sorted = members.sorted { $0.creationDate < $1.creationDate }
        var post = PostSpec(
            id: "p", archetype: .photoDump, orderedAssetIDs: members.map(\.stableID), cropRects: [:],
            headline: "", subhead: "", trackID: "t", seed: 1,
            provenance: PostProvenance(lens: .trip, clusterID: "c", candidateID: "c"), cohesionScore: 1
        )
        post = post.saying(CaptionInputs(
            startDate: sorted[0].creationDate, endDate: sorted.last!.creationDate, season: .summer,
            startTimeZoneIdentifier: sorted[0].timeZoneIdentifier,
            endTimeZoneIdentifier: sorted.last!.timeZoneIdentifier, deviceTimeZoneIdentifier: "UTC",
            placeName: place, assetCount: members.count,
            dayWitness: DayWitness(
                keepsChristmas: true, shown: [], clocks: [],
                zones: members.reduce(into: [:]) { $0[$1.stableID] = $1.timeZoneIdentifier }
            )
        ))
        change(&post)
        post = namer.withItsJourney(
            namer.withoutHome(post.knowingItsNight(of: members, arrived: [], signals: [:]), of: members), of: members
        )
        return Told(
            post: namer.knowingItsTowns(post, of: members),
            assets: Dictionary(uniqueKeysWithValues: members.map { ($0.stableID, $0) }), namer: namer
        )
    }

    /// Never a holiday, a bare month or a year, however long the post is.
    @Test func aLaterPageSaysItsDaysInFull() throws {
        let years = try told([0, 207, 213, 214, 500, 900].map { Shot(at: nil, day: $0) })
        #expect(years.pages([["m0"], ["m1"], ["m2", "m3"], ["m5", "m4"]]) == [
            "2024 to 2026", "December 25, 2024", "December 31 to January 1, 2025", "Oct 14, 2025 to Nov 18, 2026",
        ])
        let day = try told([0, 0.1].map { Shot(at: Self.north, day: $0) })
        #expect(Set(day.pages([["m0"], ["m1"]])).count == 1 && day.post.captionInputs?.dayWitness?.towns == nil)
    }

    /// Half past ten at night on one side of the sea is the next day on the other.
    @Test func everyPictureGoesByItsOwnClock() throws {
        let trip = try told([(0, "America/New_York"), (0.604, "America/New_York"), (0.61, "Atlantic/Reykjavik"),
                             (2, "Atlantic/Reykjavik")].map { Shot(at: Self.north, day: $0, zone: $1) }, place: "Sea")
        #expect(trip.pages([["m0"], ["m1"], ["m2"]]) == [
            "Sea | June 1 to 3, 2024", "Sea | June 1, 2024", "Sea | June 2, 2024",
        ])
    }

    /// Somebody puts the place of a picture right in Photos, and with it the day.
    @Test func aPlaceThatWasPutRightHasItsOwnClock() throws {
        // Half past ten in the evening, and the next morning where it really was.
        let told = try told([(0, "Etc/GMT"), (0.01, "Etc/GMT")].map { Shot(at: nil, day: $0 + 0.4375, zone: $1) })
        #expect(told.post.headline == "June 1, 2024")
        var known = told.assets
        for id in known.keys {
            let sea = Coordinate(latitude: -50, longitude: 120)
            known[id]?.coordinate = sea
            known[id]?.timeZoneIdentifier = CoreTimeZoneResolver.identifier(for: sea)
        }
        #expect(try told.post.spokenTimeZone(of: #require(known["m0"])).secondsFromGMT() == 8 * 3_600)
        var whole = told.post
        whole.orderedAssetIDs.append("")
        whole.archetype = .heroShot
        let again = whole.removing([""], assets: known, deviceTimeZone: .gmt, configuration: .default)
        #expect(again?.headline == "June 2, 2024")
        // One whose place nobody touched keeps the clock it was told by.
        let same = try told.post.spokenTimeZone(of: #require(told.assets["m0"]))
        #expect(same.secondsFromGMT() == 0)
    }

    /// From nine in the evening until one is one evening. With a night's sleep it is two days.
    @Test func aPartyPastMidnightIsOfOneDay() throws {
        for (hours, last) in [([9, 10.5, 12.5, 13], "June 1, 2024"), ([9, 10.5, 15, 15.5], "June 2, 2024")] {
            let night = try told(hours.map { Shot(at: Self.north, day: $0 / 24) })
            #expect(night.pages([["m0"], ["m1"], ["m2", "m3"]])[2].hasSuffix(last))
        }
    }

    @Test func whatHasNoDayOfItsOwnKeepsTheHeading() throws {
        let shots = [0, 1, 2].map { Shot(at: Self.north, day: $0) }, pages = [["m0"], ["m1"], ["m2"]]
        #expect(Set(try told(shots) { $0.captionInputs?.savedIn = [] }.pages(pages)).count == 1, "old prints")
        #expect(Set(try told(shots) { $0.archetype = .thenAndNow }.pages(pages)).count == 1)
        // The day on which a camera that lost the time begins again.
        let lost = try told([-8918, 1, 2].map { Shot(at: nil, day: $0) })
        #expect(lost.pages([["m1"], ["m0"], ["m2"]]) == ["2000 to 2024", "2000 to 2024", "June 3, 2024"])
        let gone = try told(shots).pages([["m0"], ["m1", "gone"], ["m2"]])
        #expect(gone[1] == gone[0] && gone[2] != gone[0])
    }

    private let way = [
        Shot(at: north, day: 0), Shot(at: nearby, day: 1), Shot(at: nil, day: 1.01),
        Shot(at: nil, day: 1.02), Shot(at: home, day: 2), Shot(at: south, day: 3), Shot(at: nil, day: 3.4),
    ]

    @Test func aPageNamesItsOwnTownWhereTheHeadingIsAWay() throws {
        var drive = try told(way)
        let whole = "North Haven to South Haven | "
        #expect(drive.pages([["m0"], ["m1", "m2"], ["m5"]]) == [
            whole + "June 1 to 4, 2024", "Mill Haven | June 2, 2024", "South Haven | June 4, 2024",
        ])
        // Two towns, more guessed than known, nobody near, and home.
        #expect(drive.pages([["m0"], ["m1", "m5"], ["m1", "m2", "m3"], ["m5", "m6"], ["m4"]])
            .allSatisfy { $0.hasPrefix(whole) })
        for isSmall in [true, false] {
            let towns = try told(way, isSmallLibrary: isSmall).post.captionInputs?.dayWitness?.towns
            #expect(towns?["m1"] != nil && towns?["m4"] == nil, "home is never named")
        }
        // Somebody moves the picture on the map in Photos.
        drive.assets["m1"]?.coordinate = Self.south
        #expect(drive.pages([["m0"], ["m1"]])[1].hasPrefix(whole))
        // A place that is true of the whole stays on every page.
        drive.post.captionInputs?.placeName = "The Coast"
        #expect(drive.pages([["m0"], ["m5"]])[1] == "The Coast | June 4, 2024")
    }

    /// Somebody puts two pictures right in Photos, and the post is told again. Its pages say
    /// where they are now, and it is still the same way when another picture goes.
    @Test func aPostThatIsToldAgainKnowsItsTowns() throws {
        var drive = try told(way)
        drive.assets["m1"]?.coordinate = Self.south
        drive.assets["m5"]?.coordinate?.latitude += 0.005
        let members = drive.post.orderedAssetIDs.compactMap { drive.assets[$0] }
        drive.post = try #require(drive.namer).finishing(drive.post, of: members)
        #expect(drive.pages([["m0"], ["m1"], ["m5"]]) == [
            "North Haven to South Haven | June 1 to 4, 2024", "South Haven | June 2, 2024", "South Haven | June 4, 2024",
        ])
        drive.post = try #require(drive.post.removing(
            ["m6"], assets: drive.assets, deviceTimeZone: .gmt, configuration: .default
        ))
        #expect(drive.pages([["m0"], ["m5"]]) == [
            "North Haven to South Haven | June 1 to 4, 2024", "South Haven | June 4, 2024",
        ])
    }

    @Test func itIsSavedAndAnOldFileDoesWithoutIt() throws {
        var drive = try told(way)
        let read = try JSONDecoder().decode(PostSpec.self, from: JSONEncoder().encode(drive.post))
        #expect(read == drive.post && read.captionInputs?.dayWitness?.towns?.isEmpty == false)
        drive.post.captionInputs?.dayWitness?.towns = nil
        let old = try JSONEncoder().encode(drive.post)
        #expect(!String(decoding: old, as: UTF8.self).contains("towns"))
        drive.post = try JSONDecoder().decode(PostSpec.self, from: old)
        #expect(drive.pages([["m0"], ["m1"]])[1] == "North Haven to South Haven | June 2, 2024")
    }

    /// Made of two, and only one is left: it is that post again.
    @Test func aPostThatLosesPartOfItselfStillKnows() throws {
        let joined = try told(way) { post in
            func part(_ id: String, _ ids: [String], _ from: Double, _ to: Double) -> PostSpec {
                var part = post
                (part.id, part.orderedAssetIDs) = (id, ids)
                part.captionInputs?.startDate += from * 86_400
                part.captionInputs?.endDate = post.captionInputs!.startDate + to * 86_400
                return part.saying(part.captionInputs!)
            }
            post.madeOf = [part("a", ["m0"], 0, 0), part("b", (1...6).map { "m\($0)" }, 1, 3.4)]
        }
        for var post in [joined.post, try told(way).post] {
            post = try #require(post.removing(
                ["m0"], assets: joined.assets, deviceTimeZone: .gmt, configuration: .default
            ))
            #expect(Told(post: post, assets: joined.assets).pages([["m4"], ["m1"], ["m5"]]).dropFirst()
                == ["Mill Haven | June 2, 2024", "South Haven | June 4, 2024"])
        }
    }

    /// One of several pictures at either end may go, and the way is the same. When the last one
    /// there goes, or it was put somewhere else, it is not.
    @Test func aWayStaysWhileBothItsEndsDo() throws {
        let days = [0, 0.1, 1, 3, 3.1], spots = [Self.north, Self.north, Self.nearby, Self.south, Self.south]
        for pace in [1, 0.04] {
            var drive = try told(zip(days, spots).map { Shot(at: $1, day: $0 * pace) })
            func left(without gone: Set<String>) -> String? {
                drive.post.removing(gone, assets: drive.assets, deviceTimeZone: .gmt, configuration: .default)
                    .map { $0.captionInputs?.route == nil ? "" : $0.headline }
            }
            #expect(left(without: ["m0"]) == "North Haven to South Haven")
            #expect(left(without: ["m0", "m4"]) == "North Haven to South Haven")
            #expect(left(without: ["m0", "m1"]) == "")
            #expect(left(without: ["m3", "m4"]) == "")
            drive.assets["m1"]?.coordinate = Self.nearby
            #expect(left(without: ["m0"]) == "")
            // Most of what is left does not say where it was.
            drive = try told(zip(days, spots).map { Shot(at: $1, day: $0 * pace) }
                + [0.5, 0.6].map { Shot(at: nil, day: $0 * pace) })
            #expect(left(without: ["m2"]) == "North Haven to South Haven")
            #expect(left(without: ["m1", "m2", "m4"]) == "")
        }
    }

    /// Somebody with few pictures never has their own town over a post, and so not when one
    /// of the posts it was made of has gone either.
    @Test func homeDoesNotComeBackWithWhatIsLeft() throws {
        let shots = [Shot(at: Self.home, day: 0), Shot(at: Self.home, day: 0.1), Shot(at: Self.home, day: 0.2),
                     Shot(at: Self.north, day: 0.3)]
        let day = try told(shots, place: "Home Town", isSmallLibrary: true) { post in
            func part(_ id: String, _ ids: [String], _ place: String) -> PostSpec {
                var part = post
                (part.id, part.orderedAssetIDs) = (id, ids)
                part.captionInputs?.placeName = place
                return part.saying(part.captionInputs!)
            }
            post.madeOf = [part("a", ["m0", "m1", "m2"], "Home Town"), part("b", ["m3"], "North Haven")]
        }
        #expect(day.post.headline == "June 1, 2024")
        let left = day.post.removing(["m3"], assets: day.assets, deviceTimeZone: .gmt, configuration: .default)
        #expect(left?.headline == "June 1, 2024")
    }

    /// The whole way: thirty-two days at home, and four days from one town to another.
    @Test func theFeedKnowsIt() throws {
        let (roll, signals) = InventedRoll.days(36, framesPerDay: 4)
        let assets = roll.enumerated().map { offset, frame in
            var frame = frame
            let day = offset / 4, date = Double(day < 32 ? day * 9 : 400 + day) * 86_400
            frame.creationDate = Date(timeIntervalSince1970: 1_717_243_200 + Double(offset % 4) * 600 + date)
            frame.coordinate = day < 32 ? Self.home : day < 34 ? Self.north : Self.south
            return frame
        }
        var input = InventedRoll.input(assets: assets, signals: signals)
        input.placeNames = try Self.resolver()
        let way = try #require(ReplayPipeline.run(input).state.queue.first { $0.captionInputs?.route != nil })
        #expect(Set(way.captionInputs?.dayWitness?.towns?.values.map(\.name) ?? []) == ["North Haven", "South Haven"])
    }
}
