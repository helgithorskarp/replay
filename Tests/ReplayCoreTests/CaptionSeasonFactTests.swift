import Foundation
import Testing
@testable import ReplayCore

/// The season is a fact about the frames. Only season and trip lenses fill
/// `ClusterFeatures.season`, so other clusters carry the `.winter` default and the
/// pipeline must derive the season from the post's own members.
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

    /// Music warmth reads the season too: a sunny May post must get the warm base.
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
        guard let candidate = candidates.first else {
            Issue.record("a plain four-frame day minted nothing")
            return
        }
        #expect(
            candidate.musicMood.warmth > 0.6,
            "an outdoor May post scored winter-cold warmth \(candidate.musicMood.warmth)"
        )
    }

    /// A May cluster with the untouched default still captions itself as spring.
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
