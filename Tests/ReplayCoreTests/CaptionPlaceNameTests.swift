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
    /// The roll's namer over one stadium and the town around it.
    private func namer(
        _ assets: [AssetRecord], _ signals: [String: VisionSignals],
        placeIdentity: PlaceIdentity = .empty
    ) throws -> PlaceNamer {
        PlaceNamer(
            resolver: try GazetteerFixture.resolver([
                GazetteerFixture.venue("Wembley Stadium", .stadium, 51.55581, -0.27955),
                GazetteerFixture.town("Wembley", 51.55600, -0.29500, population: 12_000),
            ]),
            assets: assets, signals: signals,
            placeIdentity: placeIdentity, deviceTimeZone: .current
        )
    }

    private func frame(
        _ id: String, minute: Double, latitude: Double = 51.5561
    ) -> (AssetRecord, VisionSignals) {
        var asset = AssetRecord(
            stableID: id,
            creationDate: Date(timeIntervalSince1970: 1_717_243_200 + minute * 60),
            coordinate: Coordinate(latitude: latitude, longitude: -0.2796),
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
    ///
    /// The frames stand 310 m from the centre circle, across the road. They
    /// used to stand on the grass, and nobody eats dinner there by accident:
    /// inside the ground's core the camera's position is evidence enough.
    @Test
    func aVenueWithoutCorroboratingFramesStaysSilent() throws {
        var assets: [AssetRecord] = []
        var signals: [String: VisionSignals] = [:]
        for index in 0..<6 {
            let (asset, signal) = frame(
                "q-\(index)", minute: Double(index) * 9, latitude: 51.5586
            )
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
            placeNamer: try namer(assets, signals)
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
            placeNamer: try namer(assets, signals)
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

    /// Asking for another telling can swap frames for their neighbours, and
    /// the new telling is named by the frames it ends up holding: here, the
    /// ones from down the road and not the ones from the stands.
    @Test
    func aRefreshedTellingIsNamedByTheFramesItEndsUpWith() throws {
        var assets: [AssetRecord] = []
        var signals: [String: VisionSignals] = [:]
        for index in 0..<12 {
            let (asset, signal) = frame(
                "r-\(index)", minute: Double(index) * 9,
                latitude: index < 6 ? 51.5561 : 51.5650
            )
            assets.append(asset)
            signals[asset.stableID] = signal
        }
        let cluster = ClusterCandidate(
            id: "day:2024-06-01",
            assetIDs: assets.prefix(6).map(\.stableID),
            lens: .day,
            confidence: 0.9,
            features: ClusterFeatures(),
            cohesionScore: 0.8
        )
        let namer = try namer(assets, signals)
        var candidate = try #require(
            PostCandidateGenerator.generate(
                cluster: cluster,
                context: PostGenerationContext(
                    assets: assets, signals: signals, placeNamer: namer
                )
            ).first
        )
        #expect(candidate.captionInputs.venueName == "Wembley Stadium")
        candidate.orderedAssetIDs = assets.suffix(6).map(\.stableID)
        RefreshEngine.refreshDerivedValues(
            &candidate,
            cluster: cluster,
            assetsByID: Dictionary(
                uniqueKeysWithValues: assets.map { ($0.stableID, $0) }
            ),
            context: RefreshContext(
                assets: assets,
                signals: signals,
                musicTracks: [],
                state: FeedState(),
                seed: 7,
                placeNamer: namer
            )
        )
        #expect(candidate.captionInputs.venueName == nil)
        #expect(candidate.captionInputs.placeName == "Wembley")
    }

    /// …and dated by them. The first telling showed the first of June, the
    /// second shows the evening of the first of July, on photographs an ingest
    /// had stamped with its own zone. The months used to stay behind with the
    /// old frames and the raw zone moved an evening into the next day, so this
    /// said "June 2, 2024", a day no frame in it was taken on.
    @Test
    func aRefreshedTellingIsDatedByTheFramesItEndsUpWith() throws {
        var assets: [AssetRecord] = []
        var signals: [String: VisionSignals] = [:]
        // 13:00 in London on 1 June, then 23:30 on 1 July.
        for index in 0..<12 {
            var (asset, signal) = frame(
                "d-\(index)",
                minute: index < 6 ? Double(index) * 9 : 43_824 + Double(index)
            )
            asset.timeZoneIdentifier = "Europe/Helsinki"
            assets.append(asset)
            signals[asset.stableID] = signal
        }
        let cluster = ClusterCandidate(
            id: "day:2024-06",
            assetIDs: assets.prefix(6).map(\.stableID),
            lens: .day,
            confidence: 0.9,
            features: ClusterFeatures(),
            cohesionScore: 0.8
        )
        var candidate = try #require(
            PostCandidateGenerator.generate(
                cluster: cluster,
                context: PostGenerationContext(assets: assets, signals: signals)
            ).first
        )
        func said() -> String {
            TimePlaceCaption.write(inputs: candidate.captionInputs).copy.headline
        }
        #expect(said() == "June 1, 2024")
        candidate.orderedAssetIDs = assets.suffix(6).map(\.stableID)
        RefreshEngine.refreshDerivedValues(
            &candidate,
            cluster: cluster,
            assetsByID: Dictionary(
                uniqueKeysWithValues: assets.map { ($0.stableID, $0) }
            ),
            context: RefreshContext(
                assets: assets,
                signals: signals,
                musicTracks: [],
                state: FeedState(),
                seed: 7
            )
        )
        #expect(said() == "July 1, 2024")
    }

    /// Nobody writes "went to" about the town they live in, and a fifth of one
    /// measured feed was headlined with it. When the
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
        let identity = PlaceIdentity(
            places: [home], homeIndex: 0, homecomings: [:]
        )
        let context = PostGenerationContext(
            assets: assets,
            signals: signals,
            configuration: .default,
            placeIdentity: identity,
            placeNamer: try namer(assets, signals, placeIdentity: identity)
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
