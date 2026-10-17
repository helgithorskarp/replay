import Foundation
import Testing
@testable import ReplayCore

/// THE SEASON IS A FACT ABOUT THE FRAMES, NOT A DEFAULT. Only the season and
/// trip lenses ever filled `ClusterFeatures.season`; every day/outing/hero
/// cluster shipped the `.winter` placeholder, which the calendar guard then
/// treated as truth — "winter zoo day" sailed over a May afternoon at a
/// tropical zoo (his 0809 feed, pos 3) while a correct "spring" word would
/// have been rejected as a contradiction. The pipeline must derive the season
/// from the post's own members; no test may hand it the answer.
@Suite(.serialized)
struct CaptionSeasonFactTests {
    private func frame(_ id: String, minute: Double) -> (AssetRecord, VisionSignals) {
        var asset = AssetRecord(
            stableID: id,
            // 2023-05-24 ~10:00 UTC — late May in any timezone on Earth.
            creationDate: Date(timeIntervalSince1970: 1_684_922_400 + minute * 60)
        )
        asset.pixelWidth = 3024
        asset.pixelHeight = 4032
        asset.hasCameraMetadata = true
        let signal = VisionSignals(
            assetID: id,
            aestheticScore: 0.8,
            faceRects: [NormalizedRect(x: 0.4, y: 0.4, width: 0.2, height: 0.2)],
            sceneLabels: [SceneLabel("outdoor", confidence: 0.9)],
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

    /// The device refresh path re-derives caption inputs for a retained post;
    /// it must not re-poison the season from the cluster's placeholder after
    /// generation already computed it from the members.
    @Test
    func aRefreshDoesNotRepoisonTheSeasonFromTheClusterDefault() {
        var assets: [AssetRecord] = []
        var signals: [String: VisionSignals] = [:]
        for index in 0..<4 {
            let (asset, signal) = frame("ref-\(index)", minute: Double(index) * 7)
            assets.append(asset)
            signals[asset.stableID] = signal
        }
        let cluster = ClusterCandidate(
            id: "day:2023-05-24",
            assetIDs: assets.map(\.stableID),
            lens: .day,
            confidence: 0.9,
            features: ClusterFeatures(),
            cohesionScore: 0.8
        )
        let context = PostGenerationContext(
            assets: assets,
            signals: signals,
            configuration: .default
        )
        let candidates = PostCandidateGenerator.generate(
            cluster: cluster, context: context
        )
        guard var candidate = candidates.first else {
            Issue.record("a plain four-frame day minted nothing")
            return
        }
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
        #expect(
            candidate.captionInputs.season == .spring,
            "refresh re-poisoned a May post to \(candidate.captionInputs.season)"
        )
    }

    /// Music warmth read the same placeholder: every non-season cluster was
    /// scored as winter (cold base 0.32). A sunny outdoor May post must carry
    /// the warm base.
    @Test
    func aMayPostIsNotScoredWithWinterMusicWarmth() {
        var assets: [AssetRecord] = []
        var signals: [String: VisionSignals] = [:]
        for index in 0..<4 {
            let (asset, signal) = frame("warm-\(index)", minute: Double(index) * 7)
            assets.append(asset)
            signals[asset.stableID] = signal
        }
        let cluster = ClusterCandidate(
            id: "day:2023-05-24",
            assetIDs: assets.map(\.stableID),
            lens: .day,
            confidence: 0.9,
            features: ClusterFeatures(),
            cohesionScore: 0.8
        )
        let context = PostGenerationContext(
            assets: assets,
            signals: signals,
            configuration: .default
        )
        let candidates = PostCandidateGenerator.generate(
            cluster: cluster, context: context
        )
        guard var candidate = candidates.first else {
            Issue.record("a plain four-frame day minted nothing")
            return
        }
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
        #expect(
            candidate.musicMood.warmth > 0.6,
            "an outdoor May post scored winter-cold warmth \(candidate.musicMood.warmth)"
        )
    }

    /// A May day cluster whose features carry the untouched default must still
    /// caption itself as spring — the season has to be recomputed from the
    /// members the post actually ships.
    @Test
    func aMayDayClusterCaptionsItselfAsSpringNotTheDefaultWinter() {
        var assets: [AssetRecord] = []
        var signals: [String: VisionSignals] = [:]
        for index in 0..<8 {
            let (asset, signal) = frame("may-\(index)", minute: Double(index) * 7)
            assets.append(asset)
            signals[asset.stableID] = signal
        }
        let cluster = ClusterCandidate(
            id: "day:2023-05-24",
            assetIDs: assets.map(\.stableID),
            lens: .day,
            confidence: 0.9,
            features: ClusterFeatures(),
            cohesionScore: 0.8
        )
        let context = PostGenerationContext(
            assets: assets,
            signals: signals,
            configuration: .default
        )
        let candidates = PostCandidateGenerator.generate(
            cluster: cluster, context: context
        )
        #expect(!candidates.isEmpty, "a plain eight-frame day minted nothing")
        for candidate in candidates {
            #expect(
                candidate.captionInputs.season == .spring,
                "\(candidate.id) captions a May day as \(candidate.captionInputs.season) — the default leaked"
            )
        }
    }
}
