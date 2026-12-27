import Foundation
import Testing

@testable import ReplayCore

/// A greeting that goes round has a band across it with large letters in it. The text
/// reader knows only some scripts, so somebody else's baby stood in the feed under a
/// name in Tamil. No letters here: what is drawn is what every script leaves on a plate.
@Suite("Words laid over a photograph")
struct LetteredBandTests {
    private static let width = 96, height = 72

    /// Something busy, everywhere brighter or darker than a band of tone 90.
    private static func scene(_ x: Int, _ y: Int) -> UInt8 {
        UInt8((x / 7 + y / 5).isMultiple(of: 2) ? 130 + (x * 13 + y * 7) % 60 : 20 + (x * 5) % 30)
    }

    /// Strokes and gaps, two lines clear of the band's edges.
    private static func isInk(
        _ x: Int, _ y: Int, from top: Int, to bottom: Int, over columns: Range<Int> = 8..<88
    ) -> Bool {
        columns.contains(x) && y > top + 2 && y < bottom - 2 && (x * x / 9 + y / 3) % 3 == 0
    }

    private static func plate(_ grey: (Int, Int) -> UInt8) throws -> GreyPlate {
        let pixels = (0..<width * height).map { grey($0 % width, $0 / width) }
        return try #require(GreyPlate(width: width, height: height, grey: pixels))
    }

    private static func banner(
        _ lines: ClosedRange<Int>, ground: UInt8 = 90, ink: UInt8 = 240
    ) throws -> GreyPlate {
        try plate { x, y in
            guard lines.contains(y) else { return scene(x, y) }
            return isInk(x, y, from: lines.lowerBound, to: lines.upperBound) ? ink : ground
        }
    }

    private static let start = Date(timeIntervalSince1970: 1_700_000_000)

    private static func picture(
        _ id: String = "lettered", _ width: Int = 1_200, _ height: Int = 900,
        header: Bool? = false, place: Bool = false, favourite: Bool = false,
        day: Int = 0, second: Int = 12
    ) -> AssetRecord {
        AssetRecord(
            stableID: id,
            creationDate: start.addingTimeInterval(Double(day * 86_400 + second)),
            coordinate: place ? Coordinate(latitude: 10, longitude: 10) : nil,
            mediaType: .photo, pixelWidth: width, pixelHeight: height,
            isFavorite: favourite, hasCameraMetadata: header
        )
    }

    /// Whether it stays beside twelve others that a nursery sent, four on each of three
    /// days. All of them show somebody, and the probe is sure of them all.
    private static func isKept(_ lettered: AssetRecord, _ plate: GreyPlate) -> Bool {
        let assets = [lettered] + (0..<12).map {
            picture("other-\($0)", day: $0 / 4, second: 3 * ($0 % 4))
        }
        var configuration = TuningConfiguration.default
        configuration.junkProbe = JunkProbe(
            weights: [-8, 0] + Array(repeating: 0, count: 11), bias: 3
        )
        let kept = CoreDedupePolicy.run(
            assets: assets,
            sessions: assets.map {
                Session(
                    id: "s-\($0.stableID)", assetIDs: [$0.stableID],
                    startDate: $0.creationDate, endDate: $0.creationDate,
                    representativeCoordinate: nil, localTimeZoneIdentifier: nil
                )
            },
            signals: Dictionary(uniqueKeysWithValues: assets.map {
                ($0.stableID, VisionSignals(
                    assetID: $0.stableID, aestheticScore: 0.8,
                    faceRects: [.init(x: 0.3, y: 0.1, width: 0.3, height: 0.4)],
                    sceneLabels: [SceneLabel("people", confidence: 0.9)],
                    featureVector: [1, 0]
                ))
            }),
            configuration: configuration,
            plates: [lettered.stableID: plate]
        ).availableAssetIDs
        #expect(kept.count { $0 != lettered.stableID } == 12)
        return kept.contains(lettered.stableID)
    }

    @Test("A band with letters goes, wherever it lies", arguments: [
        52...67, 51...71, 0...14, 30...44,
    ])
    func aGreeting(lines: ClosedRange<Int>) throws {
        for (ground, ink) in [(90, 240), (100, 10), (252, 4), (0, 248)] as [(UInt8, UInt8)] {
            let plate = try Self.banner(lines, ground: ground, ink: ink)
            #expect(plate.carriesALetteredBand)
            #expect(!Self.isKept(Self.picture(), plate))
        }
    }

    @Test("So does one that was turned a little on its way", arguments: [-3, -1, 2])
    func aGreetingTurned(lines: Int) throws {
        let plate = try Self.plate { x, y in
            let level = y - lines * (x - Self.width / 2) / Self.width
            guard (40...62).contains(level) else { return Self.scene(x, y) }
            return Self.isInk(x, level, from: 40, to: 62) ? 240 : 90
        }
        #expect(plate.carriesALetteredBand)
        #expect(!Self.isKept(Self.picture(), plate))
    }

    @Test("So does one whose last letter reaches the edge", arguments: [8..<96, 0..<88])
    func aGreetingTooLong(columns: Range<Int>) throws {
        let plate = try Self.plate { x, y in
            guard y > 50 else { return Self.scene(x, y) }
            return Self.isInk(x, y, from: 50, to: 80, over: columns) ? 240 : 90
        }
        #expect(plate.carriesALetteredBand)
        #expect(!Self.isKept(Self.picture(), plate))
    }

    @Test("A camera, a place and a heart each say that it is theirs")
    func theirOwn() throws {
        let plate = try Self.banner(52...67)
        #expect(Self.isKept(Self.picture(header: true), plate))
        #expect(Self.isKept(Self.picture(header: nil, place: true), plate))
        #expect(Self.isKept(Self.picture(favourite: true), plate))
    }

    @Test("Only what comes in because it was given is asked", arguments: [
        (4_032, 3_024), (1_600, 1_200), (1_280, 960), (960, 1_280), (1_080, 810),
    ])
    func anythingElse(width: Int, height: Int) throws {
        let plate = try Self.banner(52...67)
        #expect(Self.isKept(Self.picture("lettered", width, height), plate))
        #expect(!Self.isKept(Self.picture(), plate))
    }

    @Test("Writing that belongs to the scene stays")
    func theScene() throws {
        // A cake with a name on it, and a sign that only one side of the picture cuts.
        let cake = try Self.plate { x, y in
            guard (20..<76).contains(x), (30...50).contains(y) else { return Self.scene(x, y) }
            return Self.isInk(x, y, from: 30, to: 50) ? 240 : 90
        }
        let sign = try Self.plate { x, y in
            guard x < 76, (30...50).contains(y) else { return Self.scene(x, y) }
            return Self.isInk(x, y, from: 30, to: 50) ? 240 : 90
        }
        // A banner over a finish, in the light of one side.
        let finish = try Self.plate { x, y in
            guard (8...24).contains(y) else { return Self.scene(x, y) }
            return Self.isInk(x, y, from: 8, to: 24) ? 250 : UInt8(70 + x)
        }
        // Friends before a white wall: nothing but wall above them, but not below.
        let wall = try Self.plate { x, y in
            guard y < 26 else { return Self.scene(x, y) }
            return y > 8 && x % 24 > 7 ? 40 : 230
        }
        // A bird under an even sky, and a board with nothing on it.
        let bird = try Self.plate { x, y in
            guard y < 28 else { return Self.scene(x, y) }
            return (44..<50).contains(x) && (8..<16).contains(y) ? 20 : 200
        }
        let board = try Self.plate { x, y in (50...66).contains(y) ? 90 : Self.scene(x, y) }
        // A whole page of letters is for other rules.
        let page = try Self.banner(2...68)
        for plate in [cake, sign, finish, wall, bird, board, page] {
            #expect(!plate.carriesALetteredBand)
            #expect(Self.isKept(Self.picture(), plate))
        }
    }
}
