import Foundation
import Testing
@testable import ReplayCore

/// A post whose frames sit on a named venue captions with the venue's name, and
/// otherwise with the locality. Names come from the bundled offline gazetteer through
/// the generation context, with no network.
@Suite(.serialized)
struct CaptionPlaceNameTests {
    /// A namer over one stadium and the town around it.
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

    /// Standing near a stadium while photographing dinner: a venue claim needs the frames to
    /// corroborate its kind (crowd, sport or arena), or the locality answers. These frames
    /// are 310 m from the centre circle; inside the ground's core position alone is enough.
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

    /// Six frames on the approach to the stadium: the caption inputs carry its
    /// name as the venue and the locality beside it — not a label kind, not
    /// a distance, the name.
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

    /// When the home place is genuinely home (a month of distinct days and a quarter of
    /// everywhere the library goes), its locality never reaches the caption inputs. A named
    /// venue still does.
    @Test
    func theHomeLocalityIsNeverACaption() throws {
        var assets: [AssetRecord] = []
        var signals: [String: VisionSignals] = [:]
        for index in 0..<6 {
            let (asset, signal) = frame("home-\(index)", minute: Double(index) * 9)
            assets.append(asset)
            // A crowd next door to one's own house is no match yet.
            var match = signal
            match.sceneLabels.append(SceneLabel("stadium", confidence: 0.8))
            signals[asset.stableID] = match
        }
        let cluster = ClusterCandidate(
            id: "day:2024-06-01",
            assetIDs: assets.map(\.stableID),
            lens: .day,
            confidence: 0.9,
            features: ClusterFeatures(),
            cohesionScore: 0.8
        )
        // Forty distinct days at the frames' coordinates.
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
