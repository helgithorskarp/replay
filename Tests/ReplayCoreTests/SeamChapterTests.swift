import Foundation
import Testing
@testable import ReplayCore

/// THE SPLITTING CONCEPT (his brief, 0808): a long experience splits into
/// several posts ONLY along its real seams — moments that are genuinely
/// different beats — and near-duplicate frames stay together on one side of
/// a seam. A 19-frame day with a 100-minute pause and a scene change is two
/// posts; ten near-identical mountain shots are ONE post no matter how long
/// they span. The old arithmetic (`count / target >= 2`) required 24 frames
/// before it would even look for a seam, so his 19-frame arena day and every
/// 12–23 frame occasion shipped as one long carousel.
@Suite(.serialized)
struct SeamChapterTests {
    private func frame(
        _ id: String,
        minute: Double,
        vector: [Double],
        faces: Int = 1
    ) -> (AssetRecord, VisionSignals) {
        var asset = AssetRecord(
            stableID: id,
            creationDate: Date(
                timeIntervalSince1970: 1_720_000_000 + minute * 60
            )
        )
        asset.pixelWidth = 3024
        asset.pixelHeight = 4032
        asset.hasCameraMetadata = true
        let signal = VisionSignals(
            assetID: id,
            aestheticScore: 0.8,
            faceRects: (0..<faces).map { _ in
                NormalizedRect(x: 0.4, y: 0.4, width: 0.2, height: 0.2)
            },
            sceneLabels: [SceneLabel("outdoor", confidence: 0.9)],
            featureVector: vector
        )
        return (asset, signal)
    }

    /// Vectors: the beat lives in dims 0–1 (the scene), each frame gets its
    /// own orthogonal component (dim 3+index) so no two frames read as
    /// near-duplicates at the library's dedupe scale — beats separate at
    /// centroid scale, frames separate at frame scale, exactly like a real
    /// roll.
    private func beatVector(_ base: Double, frame index: Int) -> [Double] {
        var vector = [Double](repeating: 0, count: 32)
        vector[0] = base
        vector[1] = base * 0.7
        vector[3 + (index % 28)] = 0.8
        return vector
    }

    private func makeScenario(
        beatBBase: Double,
        gapMinutes: Double
    ) -> (ClusterCandidate, PostGenerationContext) {
        var assets: [AssetRecord] = []
        var signals: [String: VisionSignals] = [:]
        // Beat A: ten frames over 40 minutes.
        for index in 0..<10 {
            let (asset, signal) = frame(
                "a-\(index)", minute: Double(index) * 4,
                vector: beatVector(0.2, frame: index)
            )
            assets.append(asset)
            signals[asset.stableID] = signal
        }
        // Beat B: nine frames after the pause.
        for index in 0..<9 {
            let (asset, signal) = frame(
                "b-\(index)", minute: 36 + gapMinutes + Double(index) * 4,
                vector: beatVector(beatBBase, frame: 10 + index)
            )
            assets.append(asset)
            signals[asset.stableID] = signal
        }
        let cluster = ClusterCandidate(
            id: "day:2024-07-03",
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
        return (cluster, context)
    }

    /// Nineteen frames, one 100-minute pause, two genuinely different beats:
    /// two chapter posts, not one long carousel.
    @Test
    func aTwoBeatDaySplitsAtItsSeam() {
        let (cluster, context) = makeScenario(beatBBase: 3.0, gapMinutes: 100)
        PostGenerationTrace.clusterID = "day:2024-07-03"
        defer { PostGenerationTrace.clusterID = nil }
        let candidates = PostCandidateGenerator.generate(
            cluster: cluster, context: context
        )
        let chapters = Set(candidates
            .filter { $0.clusterID.contains(":story-ch") }
            .map(\.clusterID))
        #expect(
            chapters.count >= 2,
            "no chapters minted: \(Set(candidates.map(\.clusterID)))"
        )
    }

    /// A visually consistent event with a real pause still splits — the
    /// concert law, measured before this run: arrival, set and encore look
    /// the same from first frame to last, and a visual merge across a long
    /// pause folded whole nights back into one post (concert clips 17 -> 3).
    @Test
    func aSameSceneEventStillSplitsAtARealPause() {
        let (cluster, context) = makeScenario(beatBBase: 0.21, gapMinutes: 100)
        let candidates = PostCandidateGenerator.generate(
            cluster: cluster, context: context
        )
        let chapters = Set(candidates
            .filter { $0.clusterID.contains(":story-ch") }
            .map(\.clusterID))
        #expect(chapters.count >= 2, "the concert law broke: \(chapters)")
    }

    /// THE MOUNTAIN RULE, his words: ten near-identical shots must never
    /// become two identical-feeling posts. When the frames flanking a
    /// proposed cut sit inside the library's own lookalike radius, the cut
    /// is refused no matter how long the pause was.
    @Test
    func aLookalikeRunNeverStraddlesASeam() {
        var (cluster, context) = makeScenario(beatBBase: 0.2, gapMinutes: 100)
        // The same mountain on both sides of the pause: overwrite the beat-B
        // frames with vectors inside the look radius of beat A's.
        for index in 0..<9 {
            let id = "b-\(index)"
            var vector = [Double](repeating: 0, count: 32)
            vector[0] = 0.2
            vector[1] = 0.14
            vector[3] = 0.8 + 0.01 * Double(index)
            context.signals[id]?.featureVector = vector
        }
        for index in 0..<10 {
            let id = "a-\(index)"
            var vector = [Double](repeating: 0, count: 32)
            vector[0] = 0.2
            vector[1] = 0.14
            vector[3] = 0.8 - 0.01 * Double(index)
            context.signals[id]?.featureVector = vector
        }
        // The fitted lookalike bar a real library carries.
        context.copyBars = AssetCopies.Bars(window: 12, look: 0.35)
        let candidates = PostCandidateGenerator.generate(
            cluster: cluster, context: context
        )
        let chapters = Set(candidates
            .filter { $0.clusterID.contains(":story-ch") }
            .map(\.clusterID))
        #expect(
            chapters.count < 2,
            "near-identical frames were split across posts: \(chapters)"
        )
        _ = cluster
    }

    /// No seam, no split: nineteen frames shot continuously stay one post
    /// even though the count clears every floor.
    @Test
    func aContinuousShootNeverSplits() {
        let (cluster, context) = makeScenario(beatBBase: 3.0, gapMinutes: 4)
        let candidates = PostCandidateGenerator.generate(
            cluster: cluster, context: context
        )
        let chapters = Set(candidates
            .filter { $0.clusterID.contains(":story-ch") }
            .map(\.clusterID))
        #expect(chapters.count < 2, "cut without a seam: \(chapters)")
    }
}
