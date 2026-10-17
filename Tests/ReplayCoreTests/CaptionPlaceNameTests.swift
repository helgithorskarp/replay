import Foundation
import Testing
@testable import ReplayCore

/// "When I said place aware I did not mean once in a while say x KM out from…
/// I meant like if I'm at a place NAME THAT PLACE." A post whose frames sit
/// on a named venue captions with the venue's name; anywhere else, the
/// locality answers. Names come from the bundled offline gazetteer through
/// the generation context — no network, identical on Mac and phone.
@Suite(.serialized)
struct CaptionPlaceNameTests {
    private func fixtureURL() throws -> URL {
        var data = Data("RGAZ".utf8)
        func append<T: FixedWidthInteger>(_ value: T) {
            withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
        }
        append(UInt32(1))
        append(UInt32(2))
        func record(lat: Double, lon: Double, layer: UInt8, kind: UInt8, pop: UInt32, name: String) {
            append(Int32((lat * 1e5).rounded()))
            append(Int32((lon * 1e5).rounded()))
            append(layer)
            append(kind)
            append(pop)
            let blob = Array(name.utf8)
            append(UInt16(blob.count))
            data.append(contentsOf: blob)
        }
        record(lat: 51.55581, lon: -0.27955, layer: 1, kind: 1, pop: 0, name: "Wembley Stadium")
        record(lat: 51.55600, lon: -0.29500, layer: 0, kind: 0, pop: 12_000, name: "Wembley")
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("gaz-caption-\(UUID().uuidString).bin")
        try data.write(to: url)
        return url
    }

    private func frame(_ id: String, minute: Double) -> (AssetRecord, VisionSignals) {
        var asset = AssetRecord(
            stableID: id,
            creationDate: Date(timeIntervalSince1970: 1_717_243_200 + minute * 60),
            coordinate: Coordinate(latitude: 51.5561, longitude: -0.2796),
            timeZoneIdentifier: "Europe/London"
        )
        asset.pixelWidth = 3024
        asset.pixelHeight = 4032
        asset.hasCameraMetadata = true
        let signal = VisionSignals(
            assetID: id,
            aestheticScore: 0.8,
            faceRects: [NormalizedRect(x: 0.4, y: 0.4, width: 0.2, height: 0.2)],
            // What a stadium visit actually labels as — the corroboration
            // gate requires the frames to look like the venue's kind.
            sceneLabels: [
                SceneLabel("crowd", confidence: 0.8),
                SceneLabel("outdoor", confidence: 0.9)
            ],
            featureVector: {
                var vector = [Double](repeating: 0, count: 32)
                vector[0] = 0.2
                vector[1] = 0.14
                vector[3 + (Int(minute) % 28)] = 0.8
                return vector
            }()
        )
        return (asset, signal)
    }

    /// Standing NEAR a stadium while photographing dinner: the venue must
    /// stay silent. His device verdict, verbatim: "really annoying when i
    /// was just in some random ass place and it said i was in some idk
    /// museum" — a venue claim needs the FRAMES to corroborate the kind
    /// (a stadium claim needs crowd/sport/arena evidence), else the
    /// locality alone answers. A wrong venue is a trust-killer.
    @Test
    func aVenueWithoutCorroboratingFramesStaysSilent() throws {
        var assets: [AssetRecord] = []
        var signals: [String: VisionSignals] = [:]
        for index in 0..<6 {
            let (asset, signal) = frame("q-\(index)", minute: Double(index) * 9)
            assets.append(asset)
            var quiet = signal
            quiet.sceneLabels = [
                SceneLabel("food", confidence: 0.9),
                SceneLabel("plate", confidence: 0.8)
            ]
            signals[asset.stableID] = quiet
        }
        let cluster = ClusterCandidate(
            id: "day:2024-06-01",
            assetIDs: assets.map(\.stableID),
            lens: .day,
            confidence: 0.9,
            features: ClusterFeatures(),
            cohesionScore: 0.8
        )
        let context = PostGenerationContext(
            assets: assets,
            signals: signals,
            configuration: .default,
            placeNames: try PlaceNameResolver(contentsOf: fixtureURL())
        )
        let candidates = PostCandidateGenerator.generate(
            cluster: cluster, context: context
        )
        #expect(!candidates.isEmpty)
        for candidate in candidates {
            #expect(
                candidate.captionInputs.venueName == nil,
                "\(candidate.id) claimed \(candidate.captionInputs.venueName ?? "nil") over dinner photos"
            )
            #expect(candidate.captionInputs.placeName == "Wembley")
        }
    }

    /// Six frames on Wembley Way: the caption inputs carry the stadium's
    /// name as the venue and the locality beside it — not a label kind, not
    /// a distance, the NAME.
    @Test
    func framesOnAVenueCarryItsNameIntoCaptionInputs() throws {
        var assets: [AssetRecord] = []
        var signals: [String: VisionSignals] = [:]
        for index in 0..<6 {
            let (asset, signal) = frame("w-\(index)", minute: Double(index) * 9)
            assets.append(asset)
            signals[asset.stableID] = signal
        }
        let cluster = ClusterCandidate(
            id: "day:2024-06-01",
            assetIDs: assets.map(\.stableID),
            lens: .day,
            confidence: 0.9,
            features: ClusterFeatures(),
            cohesionScore: 0.8
        )
        let context = PostGenerationContext(
            assets: assets,
            signals: signals,
            configuration: .default,
            placeNames: try PlaceNameResolver(contentsOf: fixtureURL())
        )
        let candidates = PostCandidateGenerator.generate(
            cluster: cluster, context: context
        )
        #expect(!candidates.isEmpty, "a plain six-frame day minted nothing")
        for candidate in candidates {
            #expect(
                candidate.captionInputs.venueName == "Wembley Stadium",
                "\(candidate.id) venue: \(candidate.captionInputs.venueName ?? "nil")"
            )
            #expect(
                candidate.captionInputs.placeName == "Wembley",
                "\(candidate.id) place: \(candidate.captionInputs.placeName ?? "nil")"
            )
        }
    }

    /// "went to Reykjanesbær", from a man who lives there: 21 of 107 posts
    /// on the 0809 device feed were headlined with his own town. When the
    /// roll's home place is genuinely home — a month of distinct days and a
    /// quarter of everywhere the roll goes — its locality never reaches the
    /// caption inputs. The venue still speaks: a named stadium is content
    /// wherever it stands.
    @Test
    func theHomeLocalityIsNeverACaption() throws {
        var assets: [AssetRecord] = []
        var signals: [String: VisionSignals] = [:]
        for index in 0..<6 {
            let (asset, signal) = frame("home-\(index)", minute: Double(index) * 9)
            assets.append(asset)
            signals[asset.stableID] = signal
        }
        let cluster = ClusterCandidate(
            id: "day:2024-06-01",
            assetIDs: assets.map(\.stableID),
            lens: .day,
            confidence: 0.9,
            features: ClusterFeatures(),
            cohesionScore: 0.8
        )
        // Forty distinct days at the frames' own coordinates: the roll
        // demonstrably lives here.
        let home = PlaceIdentity.Place(
            centre: Coordinate(latitude: 51.5561, longitude: -0.2796),
            dayIndices: Array(0..<40),
            visitStarts: [0]
        )
        let context = PostGenerationContext(
            assets: assets,
            signals: signals,
            configuration: .default,
            placeIdentity: PlaceIdentity(
                places: [home], homeIndex: 0, homecomings: [:]
            ),
            placeNames: try PlaceNameResolver(contentsOf: fixtureURL())
        )
        let candidates = PostCandidateGenerator.generate(
            cluster: cluster, context: context
        )
        #expect(!candidates.isEmpty)
        for candidate in candidates {
            #expect(
                candidate.captionInputs.placeName == nil,
                "\(candidate.id) place: \(candidate.captionInputs.placeName ?? "nil")"
            )
            #expect(
                candidate.captionInputs.venueName == "Wembley Stadium",
                "\(candidate.id) venue: \(candidate.captionInputs.venueName ?? "nil")"
            )
        }
    }
}

/// THE CLAIM MUST BE TRUE AT THE SCALE OF THE NAME IT SHIPS UNDER. Visits
/// are counted per 1.5 km cluster; the subhead prints a locality. A lakeside
/// walk, a night drive and a furniture showroom in one town are three honest
/// clusters, each visited once — and "the only visit, ever · Hafnarfjörður"
/// shipped three times over. Merged at the name's scale the registers come
/// back TRUE: the earliest day really is "the first time here".
@Suite
struct NameScaleFactsTests {
    private let town = "Hafnarfjörður"

    private func makeIdentity() -> PlaceIdentity {
        PlaceIdentity(
            places: [
                // The lakeside walk, one day in 2020 (day index 18_495).
                PlaceIdentity.Place(
                    centre: Coordinate(latitude: 64.06, longitude: -21.95),
                    dayIndices: [18_495], visitStarts: [18_495]
                ),
                // The night drive, one day in early 2024.
                PlaceIdentity.Place(
                    centre: Coordinate(latitude: 64.06, longitude: -21.88),
                    dayIndices: [19_752], visitStarts: [19_752]
                ),
                // The showroom, one day in mid 2024.
                PlaceIdentity.Place(
                    centre: Coordinate(latitude: 64.02, longitude: -21.95),
                    dayIndices: [19_917], visitStarts: [19_917]
                ),
            ],
            homeIndex: nil,
            homecomings: [:]
        )
    }

    private func member(day: Int, at centre: Coordinate) -> AssetRecord {
        var asset = AssetRecord(
            stableID: "m\(day)",
            creationDate: Date(
                timeIntervalSince1970: Double(day) * 86_400 + 43_200
            ),
            coordinate: centre,
            timeZoneIdentifier: "Atlantic/Reykjavik"
        )
        asset.hasCameraMetadata = true
        return asset
    }

    @Test
    func theEarliestClusterBecomesTheFirstOfThreeAtTheNamesScale() throws {
        let identity = makeIdentity()
        let members = [member(
            day: 18_495,
            at: Coordinate(latitude: 64.06, longitude: -21.95)
        )]
        let cluster = try #require(identity.facts(
            for: members, deviceTimeZone: TimeZone(identifier: "UTC")!
        ))
        // Cluster scale: one visit, ever — which is what shipped the lie.
        #expect(cluster.visitCount == 1)
        #expect(cluster.firstVisit)
        #expect(!cluster.everReturned)
        let honest = identity.nameScaleFacts(
            replacing: cluster,
            for: members,
            named: town,
            localityOf: { _ in town },
            deviceTimeZone: TimeZone(identifier: "UTC")!
        )
        // Name scale: the first of three — true, and better.
        #expect(honest.visitCount == 3)
        #expect(honest.visitOrdinal == 1)
        #expect(honest.firstVisit)
        #expect(honest.everReturned)
        #expect(honest.visitDays == 3)
    }

    @Test
    func aLaterClusterMayNotClaimTheFirstTimeAtTheNamesScale() throws {
        let identity = makeIdentity()
        let members = [member(
            day: 19_917,
            at: Coordinate(latitude: 64.02, longitude: -21.95)
        )]
        let cluster = try #require(identity.facts(
            for: members, deviceTimeZone: TimeZone(identifier: "UTC")!
        ))
        // Its own cluster says first visit — the Manchester lie.
        #expect(cluster.firstVisit)
        let honest = identity.nameScaleFacts(
            replacing: cluster,
            for: members,
            named: town,
            localityOf: { _ in town },
            deviceTimeZone: TimeZone(identifier: "UTC")!
        )
        #expect(honest.visitOrdinal == 3)
        #expect(!honest.firstVisit)
    }

    /// A name nothing else resolves to changes nothing — the merge finds
    /// only the post's own cluster and the facts pass through untouched.
    @Test
    func aLonelyNameKeepsItsClusterFacts() throws {
        let identity = makeIdentity()
        let members = [member(
            day: 18_495,
            at: Coordinate(latitude: 64.06, longitude: -21.95)
        )]
        let cluster = try #require(identity.facts(
            for: members, deviceTimeZone: TimeZone(identifier: "UTC")!
        ))
        let honest = identity.nameScaleFacts(
            replacing: cluster,
            for: members,
            named: "Elsewhere",
            localityOf: { centre in
                centre.latitude > 64.05 && centre.longitude < -21.9
                    ? "Elsewhere" : town
            },
            deviceTimeZone: TimeZone(identifier: "UTC")!
        )
        #expect(honest == cluster)
    }
}
