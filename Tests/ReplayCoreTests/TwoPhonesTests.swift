import Foundation
import Testing

@testable import ReplayCore

/// What two phones and a camera without a position or with a wrong clock do to the day of a picture.
@Suite("Two phones, two towns")
struct TwoPhonesTests {
    private static let lake = Coordinate(latitude: 43.05, longitude: -88)
    /// Sixty kilometres north of it.
    private static let garden = Coordinate(latitude: 43.6, longitude: -88)

    /// Nine ordinary days, and what the test puts beside them.
    private struct Library {
        var (assets, signals) = InventedRoll.days(9, framesPerDay: 6)
        private var pictures = 0

        /// - Parameter look: pictures with the same one show the same surroundings. All are
        ///   of one summer.
        mutating func add(
            _ id: String, _ date: Date, at place: Coordinate? = nil, look: Int, faces: Int = 0,
            size: (Int, Int) = (4_032, 3_024)
        ) {
            assets.append(AssetRecord(
                stableID: id, creationDate: date, coordinate: place,
                timeZoneIdentifier: place.map(CoreTimeZoneResolver.identifier(for:)),
                pixelWidth: size.0, pixelHeight: size.1, hasCameraMetadata: true
            ))
            var print = Array(repeating: 0.0, count: 64)
            (print[look], print[9], print[10 + pictures]) = (0.45, 0.75, 0.48)
            pictures += 1
            signals[id] = VisionSignals(
                assetID: id, aestheticScore: 0.85,
                faceRects: (0..<faces).map {
                    NormalizedRect(x: 0.05 + 0.18 * Double($0), y: 0.3, width: 0.15, height: 0.2)
                },
                sceneLabels: [SceneLabel(["shore", "flower", "forest"][look], confidence: 0.85)],
                featureVector: print
            )
        }

        func posts(of ids: [String], phoneIn zone: String = "GMT") -> [PostSpec] {
            var input = InventedRoll.input(assets: assets, signals: signals)
            input.deviceTimeZone = TimeZone(identifier: zone) ?? .gmt
            return ReplayPipeline.run(input).state.queue
                .filter { !Set(ids).isDisjoint(with: $0.orderedAssetIDs) }
        }
    }

    private static func date(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }

    /// Two people of one shared library are apart for a day and take pictures by turns. Each
    /// has a day of their own, and nothing of it is missing.
    @Test func eachOfTwoPhonesHasItsOwnDay() {
        var library = Library()
        for at in library.assets.indices { library.assets[at].coordinate = Self.lake }
        let noon = Self.date("2024-06-15T16:00:00Z")
        for turn in 0..<5 {
            library.add("lake \(turn)", noon + Double(turn) * 1_200, at: Self.lake, look: 0)
            library.add("garden \(turn)", noon + Double(turn) * 1_200 + 400, at: Self.garden, look: 1)
        }
        // Without a place, a minute from the garden, and it shows the lake.
        library.add("lake 5", noon + 2 * 1_200 + 460, look: 0)
        let all = library.assets.map(\.stableID).filter { $0.hasPrefix("lake") || $0.hasPrefix("garden") }
        let posts = library.posts(of: all)
        for post in posts {
            let people = Set(post.orderedAssetIDs.map { $0.prefix(4) })
            #expect(people.count == 1, "\(post.orderedAssetIDs)")
        }
        let told = Set(posts.map { $0.orderedAssetIDs[0].prefix(4) })
        #expect(told == ["lake", "gard"])
    }

    private func records(_ pictures: [(Double, Coordinate?)]) -> [AssetRecord] {
        let morning = Self.date("2024-06-15T08:00:00Z")
        return pictures.enumerated().map { number, picture in
            AssetRecord(
                stableID: String(format: "%03d", number), creationDate: morning + picture.0 * 60,
                coordinate: picture.1, timeZoneIdentifier: "UTC"
            )
        }
    }

    private func sittings(_ pictures: [(Double, Coordinate?)]) -> [Session] {
        SessionClusterer.cluster(records(pictures), deviceTimeZone: .gmt)
    }

    private func at(_ kilometers: Double) -> Coordinate {
        Coordinate(latitude: 43 + kilometers / 111.2, longitude: -88)
    }

    /// Whoever travels is one person, however far and fast and with whatever way back.
    @Test func whoTravelsHasOnePhone() {
        typealias Pictures = [(minute: Double, kilometer: Double)]
        // Pictures from the car, there and back in an afternoon, at 108 km an hour.
        let drive: Pictures = (0...36).map { (Double($0) * 5, Double(min($0, 36 - $0)) * 9) }
        // The two ends of a road, twice there and back, with a stop at each.
        let errands: Pictures = [(0, 0), (45, 60), (60, 60), (105, 0), (120, 0), (165, 60), (210, 0)]
        let flight: Pictures = [(0, 0), (20, 0), (150, 1_500), (160, 1_502), (170, 1_500)]
        // The first position after the crossing is still the old one, on both sides.
        let ferry: Pictures = [(0, 0), (5, 1), (95, 1), (96, 45), (110, 45), (200, 45), (201, 0)]
        let city: Pictures = (0...40).map { (Double($0) * 4, Double(($0 * 7) % 21)) }
        // A friend was elsewhere and sent one of her pictures, or all of them at once.
        let one: Pictures = [(0, 0), (10, 0), (15, 60), (20, 0), (30, 0)]
        let many: Pictures = [(0, 0), (10, 0), (15, 60), (15.1, 60), (15.2, 61), (15.3, 60), (20, 0)]
        let sameGarden: Pictures = (0...20).map { (Double($0) * 3, Double($0 % 2) / 10) }
        let journeys = [drive, errands, flight, ferry, city, one, many, sameGarden]
        for (number, pictures) in journeys.enumerated() {
            let sessions = sittings(pictures.map { ($0.minute, at($0.kilometer)) })
            let others = sessions.filter { $0.isOfTheOtherPhone }
            #expect(others.isEmpty, "journey \(number)")
            let order = sessions.flatMap { $0.assetIDs }
            #expect(order == order.sorted() && order.count == pictures.count, "journey \(number)")
        }
        #expect(sittings(sameGarden.map { ($0.minute, at($0.kilometer)) }).count == 1)
    }

    /// The phone with fewer pictures is the other one, and in the evening it still is, though
    /// nobody goes to and fro any more. The next day is as every other.
    @Test func theOtherPhoneStaysTheOtherUntilMidnight() {
        let turns: [(Double, Coordinate?)] = [
            (0, at(0)), (5, at(60)), (10, at(0)), (15, at(60)), (20, at(0)), (25, nil),
        ]
        let sessions = sittings(turns + [(400, at(0)), (420, at(60)), (430, at(61)), (1_500, at(60))])
        let other = sessions.filter { $0.isOfTheOtherPhone }.map { $0.assetIDs }
        let own = sessions.filter { !$0.isOfTheOtherPhone }.map { $0.assetIDs }
        #expect(other == [["001", "003"], ["007", "008"]])
        #expect(own == [["000", "002", "004", "005"], ["006"], ["009"]])
    }

    /// Two zeros are no place, and no reason to tell a morning in Japan with the day before.
    @Test func twoZerosAreNoPlace() {
        var library = Library()
        let sea = Coordinate(latitude: 0, longitude: 0)
        let morning = Self.date("2024-11-03T23:02:00Z")
        for turn in 0..<4 { library.add("morning \(turn)", morning + Double(turn) * 300, at: sea, look: 0) }
        let posts = library.posts(of: (0..<4).map { "morning \($0)" }, phoneIn: "Asia/Tokyo")
        #expect(!posts.isEmpty)
        #expect(Set(posts.map(\.headline)) == ["November 4, 2024"])
        #expect(!ReplayGeography.isValid(sea))
        #expect(ReplayGeography.isValid(Coordinate(latitude: 0, longitude: 6.7)))
    }

    /// Pictures that know no place and look like neither town stand in no post of either. The
    /// clock would have put them with the garden, a minute away.
    @Test func whatLooksLikeNeitherTownIsHeadedWithNone() {
        var library = Library()
        for at in library.assets.indices { library.assets[at].coordinate = Self.lake }
        let noon = Self.date("2024-06-15T16:00:00Z")
        for turn in 0..<5 {
            library.add("lake \(turn)", noon + Double(turn) * 1_200, at: Self.lake, look: 0)
            library.add("garden \(turn)", noon + Double(turn) * 1_200 + 400, at: Self.garden, look: 1)
        }
        // After the last picture of the lake, and beyond the last of both.
        for (number, seconds) in [5_140.0, 5_150, 5_260].enumerated() {
            library.add("nobody \(number)", noon + seconds, look: 2)
        }
        let all = library.assets.map(\.stableID).filter { !$0.hasPrefix("roll") }
        let posts = library.posts(of: all)
        for post in posts {
            let people = Set(post.orderedAssetIDs.map { $0.prefix(4) })
            #expect(people.count == 1, "\(post.orderedAssetIDs)")
        }
        #expect(Set(posts.map { $0.orderedAssetIDs[0].prefix(4) }).isSuperset(of: ["lake", "gard"]))
    }

    /// Both are away from home, in two towns, for one day. That is no trip of two days.
    @Test func oneDayOfTwoPhonesAwayIsNoTrip() {
        var library = Library()
        for at in library.assets.indices { library.assets[at].coordinate = Self.lake }
        let noon = Self.date("2024-06-15T16:00:00Z")
        for turn in 0..<5 {
            library.add("lake \(turn)", noon + Double(turn) * 1_200, at: Coordinate(latitude: 46, longitude: -88), look: 0)
            library.add("garden \(turn)", noon + Double(turn) * 1_200 + 400, at: Coordinate(latitude: 46.55, longitude: -88), look: 1)
        }
        let posts = library.posts(of: library.assets.map(\.stableID).filter { !$0.hasPrefix("roll") })
        #expect(posts.count == 2)
        for post in posts {
            #expect(!post.provenance.clusterID.contains("trip:"), "\(post.provenance.clusterID)")
            #expect(Set(post.orderedAssetIDs.map { $0.prefix(4) }).count == 1, "\(post.orderedAssetIDs)")
        }
    }

    /// A library that lost its dates on the way here holds everything in one sitting. Two people
    /// are not told apart in it, and the question is over at once.
    @Test func thousandsOfPlacesInOneSittingTakeNoTime() {
        let country = (0..<10_000).map { number -> (Double, Coordinate?) in
            let place = Coordinate(
                latitude: 20 + Double(number * 7_919 % 5_000) / 100,
                longitude: -120 + Double(number * 104_729 % 6_000) / 100
            )
            return (Double(number) / 60, place)
        }
        let twoTowns = (0..<10_000).map { (Double($0) / 12, Optional(at(Double($0 % 2) * 60))) }
        for pictures in [records(country), records(twoTowns)] {
            let before = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
            let sessions = SessionClusterer.cluster(pictures, deviceTimeZone: .gmt)
            let seconds = Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - before) / 1e9
            #expect(!sessions.contains { $0.isOfTheOtherPhone })
            #expect(seconds < 1, "\(seconds)")
        }
    }

    /// A phone and a camera seven hours fast photograph the same people one evening. That both
    /// have been out together before, when the clock was right, does not make them one camera.
    @Test func aCameraThatWasOutBeforeIsStillSetRight() {
        for wereOutBefore in [false, true] {
            var library = Library()
            let evening = Self.date("2026-02-17T18:00:00Z"), camera = (6_000, 4_000)
            for shot in 0..<4 {
                let later = Double(shot) * 300
                library.add("phone \(shot)", evening + later, at: shot == 1 ? Self.lake : nil, look: 0, faces: 4)
                library.add("camera \(shot)", evening + 7 * 3_600 + later + 30, look: 0, faces: 4, size: camera)
            }
            // The first of both show the same people in much the same picture.
            var print = library.signals["phone 0"]?.featureVector ?? []
            print[1] = 0.4
            library.signals["camera 0"]?.featureVector = print
            if wereOutBefore {
                library.add("autumn 0", evening - 90 * 86_400, at: Self.lake, look: 2)
                library.add("autumn 1", evening - 90 * 86_400 + 300, look: 2, size: camera)
            }
            let shifts = CameraClocks.shifts(for: library.assets, signals: library.signals)
            #expect(shifts == Dictionary(uniqueKeysWithValues: (0..<4).map { ("camera \($0)", -25_200) }))
            let posts = library.posts(of: (0..<4).map { "camera \($0)" })
            #expect(!posts.isEmpty)
            #expect(Set(posts.map(\.headline)) == ["February 17, 2026"])
        }
    }
}
