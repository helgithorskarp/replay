import Foundation
import Testing

@testable import ReplayCore

/// A stranger's portrait saved off a page and one that a friend sent look the same: a
/// face in front, no camera's name, no place. The size a page was made in tells them
/// apart, and it must not cost anybody a photograph of their own.
@Suite("Pictures in the size of a page")
struct PageSizesTests {
    private static let start = Date(timeIntervalSince1970: 1_700_000_000)

    private func still(
        _ id: String, _ width: Int, _ height: Int, header: Bool? = false,
        place: Bool = false, media: MediaType = .photo, favourite: Bool = false,
        screen: Bool = false, day: Double = 0
    ) -> AssetRecord {
        AssetRecord(
            stableID: id, creationDate: Self.start.addingTimeInterval(day * 86_400),
            coordinate: place ? Coordinate(latitude: 10, longitude: 10) : nil,
            mediaType: media, pixelWidth: width, pixelHeight: height,
            isFavorite: favourite, isScreenshot: screen, hasCameraMetadata: header
        )
    }

    /// What is left after the walls, everybody with a face that fills a good part of
    /// the frame.
    private func kept(_ assets: [AssetRecord]) -> Set<String> {
        let result = CoreDedupePolicy.run(
            assets: assets,
            sessions: assets.map {
                Session(
                    id: "session-\($0.stableID)", assetIDs: [$0.stableID],
                    startDate: $0.creationDate, endDate: $0.creationDate,
                    representativeCoordinate: $0.coordinate,
                    localTimeZoneIdentifier: "Europe/Lisbon"
                )
            },
            signals: Dictionary(uniqueKeysWithValues: assets.map {
                ($0.stableID, VisionSignals(
                    assetID: $0.stableID, aestheticScore: 0.8,
                    faceRects: [.init(x: 0.3, y: 0.3, width: 0.3, height: 0.3)],
                    sceneLabels: [
                        SceneLabel("people", confidence: 0.9),
                        SceneLabel("adult", confidence: 0.9),
                    ],
                    featureVector: [0.4, 0.1]
                ))
            })
        )
        return Set(result.availableAssetIDs)
    }

    @Test("A portrait off a page is nobody's day, however close the face")
    func aStrangersPortrait() {
        let pages = [
            still("square", 1_200, 1_200), still("tall", 900, 1_200, day: 1),
            still("wide", 1_200, 675, day: 2), still("cropped", 1_080, 1_400, day: 3),
            still("cut", 1_080, 781, day: 4),
        ]
        let own = still("own", 4_032, 3_024, header: true, day: 5)
        #expect(kept(pages + [own]) == ["own"])
    }

    @Test("What a camera, a screen or a messenger writes stays")
    func otherSizes() {
        let sizes = [
            (1_600, 1_200), (1_200, 1_600), (2_048, 1_536), (960, 1_280), (1_280, 960),
            (1_440, 1_080), (1_080, 1_440), (1_080, 810), (1_080, 1_920), (1_080, 2_340),
            (1_080, 1_080), (1_080, 1_350), (1_152, 2_048), (750, 1_334), (1_170, 1_560),
        ]
        let sent = sizes.enumerated().map { number, size in
            still("\(size.0)x\(size.1)", size.0, size.1, day: Double(number))
        }
        #expect(sent.filter(PageSizes.isOne).isEmpty)
        #expect(kept(sent) == Set(sent.map(\.stableID)))
    }

    @Test("Whatever speaks for the reader speaks for the picture")
    func whatVouches() {
        let vouched = [
            still("signed", 900, 1_200, header: true),
            still("placed", 900, 1_200, place: true, day: 1),
            still("hearted", 900, 1_200, favourite: true, day: 2),
            still("alive", 900, 1_200, media: .livePhoto, day: 3),
        ]
        #expect(vouched.filter(PageSizes.isOne).isEmpty)
        #expect(kept(vouched) == ["signed", "placed", "hearted", "alive"])
        // Nobody has looked for a camera's name yet, so nobody can say it is missing.
        let unread = still("unread", 900, 1_200, header: nil)
        #expect(PageSizes.isOne(unread) && PageSizes.saved(among: [unread]).isEmpty)
    }

    @Test("An album somebody was handed is theirs")
    func anAlbum() {
        func album(_ count: Int) -> [AssetRecord] {
            (0..<count).map {
                $0.isMultiple(of: 3) ? still("photo-\($0)", 800, 1_200)
                    : still("photo-\($0)", 1_200, 800)
            }
        }
        #expect(PageSizes.saved(among: album(PageSizes.album)).isEmpty)
        #expect(PageSizes.saved(among: album(PageSizes.album - 1)).count == PageSizes.album - 1)
        // So it is while half of their files are still to be read.
        let halfRead = album(PageSizes.album).enumerated().map { number, asset in
            var asset = asset
            if number.isMultiple(of: 2) { asset.hasCameraMetadata = nil }
            return asset
        }
        #expect(PageSizes.saved(among: halfRead).isEmpty)
        // The same number over many days is a habit.
        let habit = (0..<40).map { still("saved-\($0)", 1_200, 800, day: Double($0)) }
        #expect(PageSizes.saved(among: habit).count == 40)
    }

    @Test("A post somebody has loses the stranger and keeps the rest, unless they love it")
    func aPostThatIsAlreadyThere() {
        let day = (0..<6).map { still("own-\($0)", 4_032, 3_024, header: true) }
        let page = still("page", 900, 1_200)
        func post(_ id: String, _ ids: [String]) -> PostSpec {
            PostSpec(
                id: id, archetype: ids.count == 1 ? .heroShot : .photoDump,
                orderedAssetIDs: ids, cropRects: [:], headline: "Lisbon", subhead: "",
                trackID: "track", seed: 1,
                provenance: PostProvenance(
                    lens: .outing, clusterID: "c-\(id)", candidateID: "k-\(id)"
                ),
                cohesionScore: 1
            )
        }
        let own = day.map(\.stableID)
        let queue = [post("mixed", own + ["page"]), post("alone", ["page"]), post("own", own)]
        func left(_ choices: ReaderChoices = ReaderChoices()) -> [PostSpec] {
            PageSizes.removed(
                from: queue, assets: day + [page], choices: choices,
                deviceTimeZone: .gmt, configuration: TuningConfiguration()
            )
        }
        #expect(left().map(\.id) == ["mixed", "own"])
        #expect(left().allSatisfy { $0.orderedAssetIDs == own })

        // Whoever put a heart on it knows whose picture it is.
        var choices = ReaderChoices()
        choices.love(queue[1], at: page.creationDate)
        #expect(left(choices).map(\.id) == ["mixed", "alone", "own"])
        #expect(left(choices)[0].orderedAssetIDs == own)
    }

    @Test("An album is still one when only a part of a large library is arranged")
    func anAlbumInALargeLibrary() throws {
        let album = (0..<20).map { still("photo-\($0)", 1_200, 800) }
        let camera = (0..<400).map {
            still("camera-\($0)", 4_032, 3_024, header: true, day: 10 + Double($0))
        }
        let part = try #require(Surroundings.of(
            ["camera-399"], shown: ["photo-3", "photo-9"], in: album + camera, reach: 20
        ))
        #expect(part.count < camera.count)
        #expect(PageSizes.saved(among: album.filter { part.contains($0.stableID) }).isEmpty)
    }

    @Test("The first posts are not looked for among them")
    func theyWaitTheirTurn() {
        let pages = (0..<20).map { still("page-\($0)", 1_200, 675, header: nil, day: Double($0) / 240) }
        let camera = (0..<12).map {
            still("camera-\($0)", 4_032, 3_024, header: nil, place: true, day: 14 + Double($0) / 240)
        }
        let first = OpeningScanPlan.order(assets: pages + camera, limit: 12)
        #expect(first.allSatisfy { $0.hasPrefix("camera") })
    }
}
