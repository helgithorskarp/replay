import Foundation

@testable import ReplayCore

/// One day that never was, in a feed that also holds forty-four single pictures of other
/// days, so that the editor's bars stand where they do in a full one.
struct InventedDay {
    struct Shot {
        var id: String
        var day = 0
        var hour: Double
        /// What the app takes for one sitting.
        var event: String
        var worth: Double
        var faces = 0
        /// Whether a camera signed it. If not, it came from somebody.
        var signed = true
        var size = (3024, 4032)
        /// What the junk probe says.
        var junk = 0.01
        /// How much of it is text.
        var text = 0.0
        var spot: Coordinate?
        var favourite = false
    }

    var cluster = "day:2025-08-11"
    var hidden: [String] = []
    var loved: [String] = []
    /// What came by chat and nobody here took.
    var arrived: Set<String> = []
    /// Takes of one picture. Any two others look nothing like each other.
    var alike: [String] = []
    /// Pictures of one thing from two sides, a list for each thing: alike, and not the same
    /// shot.
    var akin: [[String]] = []
    /// What the pictures look like in grey, where that is asked.
    var plates: [String: GreyPlate] = [:]
    /// Posts of one picture that are up already.
    var queued: [Shot] = []
    /// Whether everything has been looked at, so that new posts may be made.
    var isComplete = false
    /// The towns there are.
    var towns: [GazetteerFixture.Row] = []
    /// Where the forty-four were taken, for whoever asks what is away from it.
    var home: Coordinate?
    /// All posts are wanted, and not only those of the day.
    var whole = false

    private static let start = Date(timeIntervalSince1970: 1_754_870_400)

    /// The posts of the feed that show any of these, those that were up first. All but
    /// those `left` over were drawn as one post.
    /// What stands `beside` them has a post of its own.
    func posts(
        of drawn: [Shot], leaving left: [Shot] = [], beside: [Shot] = []
    ) throws -> [[String]] {
        try specs(of: drawn, leaving: left, beside: beside).map(\.orderedAssetIDs)
    }

    func specs(
        of drawn: [Shot], leaving left: [Shot] = [], beside: [Shot] = []
    ) throws -> [PostSpec] {
        let start = Self.start
        // One in ten is as doubtful as a feed's weakest pictures are.
        let days = (1...44).map {
            Shot(
                id: "other-\($0)", day: -45 * $0, hour: 12, event: "e\($0)", worth: 0.75,
                junk: $0 % 10 == 0 ? 0.4 : 0.01, spot: home
            )
        }
        let shots = drawn + days + left + queued + beside
        var assets: [AssetRecord] = []
        var signals: [String: VisionSignals] = [:]
        for (n, shot) in shots.enumerated() {
            assets.append(AssetRecord(
                stableID: shot.id,
                creationDate: start.addingTimeInterval(
                    Double(shot.day) * 86_400 + shot.hour * 3_600
                ),
                coordinate: shot.spot,
                timeZoneIdentifier: "UTC",
                pixelWidth: shot.size.0, pixelHeight: shot.size.1,
                isFavorite: shot.favourite, hasCameraMetadata: shot.signed
            ))
            let look = alike.contains(shot.id) ? shots.firstIndex { alike.contains($0.id) }! : n
            var vector = (0..<64).map { $0 == look ? 1.0 : 0 }
            for thing in akin where thing[0] != shot.id && thing.contains(shot.id) {
                (vector[n], vector[shots.firstIndex { $0.id == thing[0] }!]) = (0.66, 0.75)
            }
            // The probe below reads this one number: ten times it, less five.
            vector[63] = (log(shot.junk / (1 - shot.junk)) + 5) / 10
            signals[shot.id] = VisionSignals(
                assetID: shot.id, aestheticScore: 0.7,
                faceRects: (0..<shot.faces).map {
                    NormalizedRect(x: 0.1 + 0.3 * Double($0), y: 0.3, width: 0.2, height: 0.2)
                },
                sceneLabels: [SceneLabel("outdoor", confidence: 0.85)],
                featureVector: vector,
                textRegionCount: shot.text > 0 ? 6 : 0, textRegionCoverage: shot.text
            )
        }
        func cluster(_ id: String, _ frames: [Shot]) -> ClusterCandidate {
            ClusterCandidate(
                id: id, assetIDs: frames.map(\.id), lens: .day, confidence: 0.9,
                features: ClusterFeatures(span: 40_000), cohesionScore: 0.9
            )
        }
        let clusters = [cluster(self.cluster, drawn)]
            + (days + beside).map { cluster("day:\($0.id)", [$0]) }
        let byID = Dictionary(uniqueKeysWithValues: assets.map { ($0.stableID, $0) })
        @Sendable func candidate(_ id: String, _ ids: [String]) -> PostCandidate {
            let dates = ids.compactMap { byID[$0]?.creationDate }
            return PostCandidate(
                id: id, clusterID: id, lens: .day,
                archetype: ids.count == 1 ? .heroShot : .photoDump,
                orderedAssetIDs: ids, cropHints: [:],
                captionInputs: CaptionInputs(
                    startDate: dates.min()!, endDate: dates.max()!, season: .summer,
                    assetCount: dates.count
                ),
                musicMood: MusicMoodVector(energy: 0.5, valence: 0.5, warmth: 0.5, night: 0),
                cohesionScore: 0.9, noveltySeed: ReplayMath.stableSeed(id)
            )
        }
        let tracks = [MusicTrack(
            id: "t", filename: "t.m4a", moodTags: [], bpm: 90, energy: 0.5, valence: 0.5,
            loopable: true, license: "CC0"
        )]
        var configuration = TuningConfiguration.default
        configuration.openingCount = 0
        configuration.maximumFeedPosts = 100
        configuration.maximumHeroFraction = 1
        var weights = [Double](repeating: 0, count: 64 + 11)
        weights[63] = 10
        configuration.junkProbe = JunkProbe(weights: weights, bias: -5)
        var state = FeedState()
        state.queue = queued.map { shot in
            var post = kept([shot.id])
            post.id = "up:\(shot.id)"
            post.provenance.clusterID = "day:\(shot.id)"
            return post
        }
        if !hidden.isEmpty {
            state.readerChoices.hide(
                HiddenChoice(post: kept(hidden), hiddenAt: start, isStory: true)
            )
        }
        if !loved.isEmpty { state.readerChoices.love(kept(loved), at: start) }
        let telling: @Sendable (String, [String]) -> PreparedPost? = { event, ids in
            try? PostMaterializer.prepare(
                candidate: candidate("\(event):told-last:\(ids[0])", ids), tracks: tracks
            )
        }
        let namer = towns.isEmpty ? nil : PlaceNamer(
            resolver: try GazetteerFixture.resolver(towns), assets: assets, signals: signals,
            placeIdentity: .empty, deviceTimeZone: .gmt
        )
        let result = FeedRanker.rank(
            try PostMaterializer.prepare(
                candidates: clusters.map { candidate($0.id, $0.assetIDs) }, tracks: tracks
            ),
            context: RankingContext(
                assets: assets, signals: signals, clusters: clusters, feedState: state,
                referenceDate: start.addingTimeInterval(400 * 86_400),
                deviceTimeZone: .gmt, configuration: configuration,
                placeIdentity: home == nil
                    ? .empty : PlaceIdentity.build(assets: assets, deviceTimeZone: .gmt),
                placeNamer: namer,
                eventOfAsset: Dictionary(uniqueKeysWithValues: shots.map { ($0.id, $0.event) }),
                worthByID: Dictionary(uniqueKeysWithValues: shots.map { ($0.id, $0.worth) }),
                sameShot: plates.isEmpty ? nil : SameShot.Context(
                    assets: byID, signals: signals, configuration: configuration, plates: plates
                ),
                offered: Set(byID.keys).subtracting(arrived), arrived: arrived,
                telling: isComplete ? telling : nil
            )
        )
        let up = state.queue.map { post in
            result.rejoined?.first { $0.id == post.id } ?? post
        }
        if whole { return up + result.posts }
        let mine = Set((drawn + left + queued).map(\.id))
        return (up + result.posts).filter { !mine.isDisjoint(with: $0.orderedAssetIDs) }
    }

    private func kept(_ ids: [String]) -> PostSpec {
        PostSpec(
            id: "kept", archetype: .photoDump, orderedAssetIDs: ids, cropRects: [:],
            headline: "", subhead: "", trackID: "t", seed: 1,
            provenance: PostProvenance(lens: .day, clusterID: cluster, candidateID: "kept"),
            cohesionScore: 1
        )
    }
}
