import Foundation
import Testing
@testable import ReplayCore

/// World A, builder 2 — the front half of assembly: what a post IS before
/// anything orders it. Occasion claims, file copies, moment-aware packing and
/// the nameable anchor a bag must have to ship.
struct AssemblySourceTests {

    // MARK: - helpers

    private static func asset(
        _ id: String,
        _ date: String,
        width: Int = 3024,
        height: Int = 4032,
        screenshot: Bool = false,
        favorite: Bool = false,
        video: Bool = false
    ) -> AssetRecord {
        AssetRecord(
            stableID: id,
            creationDate: ISO8601DateFormatter().date(from: date)!,
            mediaType: video ? .video : .photo,
            duration: video ? 4 : 0,
            pixelWidth: width,
            pixelHeight: height,
            isFavorite: favorite,
            isScreenshot: screenshot
        )
    }

    private static func captionInputs() -> CaptionInputs {
        CaptionInputs(
            startDate: Date(timeIntervalSince1970: 0),
            endDate: Date(timeIntervalSince1970: 0),
            season: .summer,
            labels: [],
            assetCount: 1
        )
    }

    private static func mood() -> MusicMoodVector {
        MusicMoodVector(energy: 0.5, valence: 0.5, warmth: 0.5, night: 0)
    }

    // MARK: - B1  event claims

    @Test("a cluster that claims no occasion keeps nil eventIDs")
    func claimIsHonoured() {
        var bag = ClusterCandidate(
            id: "month:2026-06:footnotes",
            assetIDs: ["a", "b"],
            lens: .day,
            confidence: 0.4,
            features: ClusterFeatures()
        )
        #expect(bag.claimsOccasion == nil)
        bag.claimsOccasion = false
        #expect(bag.claimsOccasion == false)
    }

    @Test("delivery falls back to the claim so old candidates read unchanged")
    func deliveryFallsBack() {
        let claimed = PostCandidate(
            id: "x", clusterID: "c", lens: .day, archetype: .heroShot,
            orderedAssetIDs: ["a"], cropHints: [:],
            captionInputs: Self.captionInputs(), musicMood: Self.mood(),
            cohesionScore: 1, noveltySeed: 0, eventIDs: ["e1"]
        )
        #expect(claimed.deliveredEventIDs == ["e1"])
        let bag = PostCandidate(
            id: "y", clusterID: "c", lens: .day, archetype: .heroShot,
            orderedAssetIDs: ["a"], cropHints: [:],
            captionInputs: Self.captionInputs(), musicMood: Self.mood(),
            cohesionScore: 1, noveltySeed: 0, eventIDs: nil,
            frameEventIDs: ["e1", "e2"]
        )
        #expect(bag.eventIDs == nil)
        #expect(bag.deliveredEventIDs == ["e1", "e2"])
    }

    @Test("a bag hero is still suppressed by the story that tells its moment")
    func heroSuppressionReadsDelivery() {
        func make(_ id: String, _ archetype: PostArchetype, frames: Int,
                  claim: [String]?, delivered: [String]?) -> PostCandidate {
            PostCandidate(
                id: id, clusterID: id, lens: .day, archetype: archetype,
                orderedAssetIDs: (0..<frames).map { "\(id)-\($0)" },
                cropHints: [:], captionInputs: Self.captionInputs(),
                musicMood: Self.mood(), cohesionScore: 1, noveltySeed: 0,
                eventIDs: claim, frameEventIDs: delivered
            )
        }
        let story = make("story", .montage, frames: 4,
                         claim: ["e1"], delivered: ["e1"])
        let bagHero = make("bag", .heroShot, frames: 1,
                           claim: nil, delivered: ["e1"])
        let kept = PostCandidateGenerator.suppressRedundantHeroes(
            [story, bagHero], configuration: .default
        )
        #expect(kept.map(\.id) == ["story"])
    }

    // MARK: - B2  file copies

    @Test("a same-camera burst of distinct moments is never a copy")
    func burstIsNotACopy() {
        let frames = (0..<6).map {
            Self.asset("m\($0)", "2025-07-09T20:30:0\($0)Z")
        }
        for i in frames.indices {
            for j in (i + 1)..<frames.count {
                #expect(AssetCopies.fileRelation(frames[i], frames[j]) == nil)
            }
        }
    }

    @Test("an exact scaled derivative fires, in either order")
    func scaledDerivativeFires() {
        let small = Self.asset("s", "2023-07-01T15:02:38Z", width: 3024, height: 4032)
        let big = Self.asset("b", "2023-07-01T15:02:40Z", width: 6048, height: 8064)
        #expect(AssetCopies.fileRelation(small, big) == .scaledDerivative)
        #expect(AssetCopies.fileRelation(big, small) == .scaledDerivative)
    }

    @Test("a 1.4x re-save is NOT a scaled derivative")
    func modestRescaleDoesNotFire() {
        // 4284x5712 beside 3024x4032: same 3:4 shape, 1.417x long edge. His
        // labels call these two different pictures (2s apart, both `must`,
        // different clusters), and treating them as copies costs a must
        // cluster. The 1.5 bar is where that pair sits on the safe side.
        let a = Self.asset("a", "2023-09-01T10:00:00Z", width: 4284, height: 5712)
        let b = Self.asset("b", "2023-09-01T10:00:02Z", width: 3024, height: 4032)
        #expect(AssetCopies.fileRelation(a, b) == nil)
    }

    @Test("a screen-acquired file beside a camera file is the copy")
    func screenCopyFires() {
        let camera = Self.asset("c", "2026-04-02T15:25:48Z")
        let shot = Self.asset("s", "2026-04-02T15:25:48Z",
                              width: 1170, height: 2532, screenshot: true)
        #expect(AssetCopies.fileRelation(camera, shot) == .screenCopy)
        #expect(AssetCopies.keeper(camera, shot).stableID == "c")
        #expect(AssetCopies.keeper(shot, camera).stableID == "c")
    }

    @Test("the keeper is the largest non-screen file, whatever the order")
    func keeperIsLargest() {
        let big = Self.asset("big", "2023-07-01T15:02:38Z", width: 6048, height: 8064)
        let small = Self.asset("small", "2023-07-01T15:02:40Z")
        #expect(AssetCopies.keeper(big, small).stableID == "big")
        #expect(AssetCopies.keeper(small, big).stableID == "big")
    }

    @Test("video is never called a copy")
    func videoIsExempt() {
        let clip = Self.asset("v", "2023-07-01T15:02:38Z",
                              width: 2160, height: 3840, video: true)
        let still = Self.asset("p", "2023-07-01T15:02:39Z",
                               width: 1080, height: 1920)
        #expect(AssetCopies.fileRelation(clip, still) == nil)
    }

    // MARK: - B3  moment-aware packing

    @Test("packing without moment keys is exactly today's plan")
    func momentKeysAreAdditive() {
        let ids = (0..<6).map { "f\($0)" }
        let plain = PagePacker.plan(
            assetIDs: ids, layout: .mosaic, archetype: .photoDump,
            geometry: { _ in FrameGeometry(aspect: 0.75, isVideo: false) }
        )
        let keyed = PagePacker.plan(
            assetIDs: ids, layout: .mosaic, archetype: .photoDump,
            geometry: { _ in FrameGeometry(aspect: 0.75, isVideo: false,
                                           momentKey: nil) }
        )
        #expect(plain.map(\.shape) == keyed.map(\.shape))
        #expect(plain.map(\.assetIDs) == keyed.map(\.assetIDs))
    }

    @Test("a moment is not split across two pages when it need not be")
    func momentRunIsHeld() {
        // Seven portraits: three of one moment, then four of another. Without
        // moment keys the packer takes 4 then 3; with them it must not cut
        // either run.
        let ids = (0..<7).map { "f\($0)" }
        let keys = ["m1", "m1", "m1", "m2", "m2", "m2", "m2"]
        let pages = PagePacker.plan(
            assetIDs: ids, layout: .mosaic, archetype: .photoDump,
            geometry: { id in
                let index = Int(id.dropFirst())!
                return FrameGeometry(aspect: 0.75, isVideo: false,
                                     momentKey: keys[index])
            }
        )
        for page in pages {
            let onPage = Set(page.assetIDs.map { keys[Int($0.dropFirst())!] })
            #expect(onPage.count == 1)
        }
    }

    @Test("packing never changes frame order and never drops a frame")
    func packingIsAPartition() {
        let ids = (0..<11).map { "f\($0)" }
        let keys = ["a", "a", "b", "b", "b", "c", "d", "d", "e", "e", "e"]
        let pages = PagePacker.plan(
            assetIDs: ids, layout: .mosaic, archetype: .photoDump,
            geometry: { id in
                let index = Int(id.dropFirst())!
                return FrameGeometry(
                    aspect: index == 6 ? 1.5 : 0.75,
                    isVideo: index == 3,
                    momentKey: keys[index]
                )
            }
        )
        #expect(pages.flatMap(\.assetIDs) == ids)
    }

    // MARK: - B4  the nameable anchor

    @Test("a bag with nothing nameable in it has no anchor")
    func anchorlessBagIsRefused() {
        let signal = VisionSignals(assetID: "a", aestheticScore: 0.3)
        let context = PostAnchor.RollContext(
            libraryDayCount: 400, labelDayCounts: ["material": 300],
            aestheticTopQuantile: 0.8
        )
        #expect(
            PostAnchor.hasNameableAnchor(
                assets: [Self.asset("a", "2026-06-26T12:00:00Z")],
                signals: ["a": signal],
                pageAnchorEligible: ["a"],
                context: context
            ) == false
        )
    }

    @Test("a face at real size is something you could name aloud")
    func faceIsAnAnchor() {
        let signal = VisionSignals(
            assetID: "a", aestheticScore: 0.3,
            faceRects: [NormalizedRect(x: 0.3, y: 0.3, width: 0.2, height: 0.2)]
        )
        let context = PostAnchor.RollContext(
            libraryDayCount: 400, labelDayCounts: [:], aestheticTopQuantile: 0.8
        )
        #expect(
            PostAnchor.hasNameableAnchor(
                assets: [Self.asset("a", "2026-06-26T12:00:00Z")],
                signals: ["a": signal],
                pageAnchorEligible: ["a"],
                context: context
            )
        )
    }

    @Test("the rarity bar is read off the roll, not typed in")
    func rarityIsRollRelative() {
        let signal = VisionSignals(
            assetID: "a", aestheticScore: 0.3,
            sceneLabels: [SceneLabel("volcano", confidence: 0.8)]
        )
        let assets = [Self.asset("a", "2026-06-26T12:00:00Z")]
        let common = PostAnchor.RollContext(
            libraryDayCount: 400, labelDayCounts: ["volcano": 200],
            aestheticTopQuantile: 0.8
        )
        let rare = PostAnchor.RollContext(
            libraryDayCount: 400, labelDayCounts: ["volcano": 2],
            aestheticTopQuantile: 0.8
        )
        #expect(
            PostAnchor.hasNameableAnchor(
                assets: assets, signals: ["a": signal],
                pageAnchorEligible: ["a"], context: common
            ) == false
        )
        #expect(
            PostAnchor.hasNameableAnchor(
                assets: assets, signals: ["a": signal],
                pageAnchorEligible: ["a"], context: rare
            )
        )
    }

    @Test("a frame that may not anchor a page cannot be the bag's anchor")
    func anchorMustBeAbleToAnchor() {
        let signal = VisionSignals(
            assetID: "a", aestheticScore: 0.99,
            faceRects: [NormalizedRect(x: 0.2, y: 0.2, width: 0.4, height: 0.4)]
        )
        let context = PostAnchor.RollContext(
            libraryDayCount: 400, labelDayCounts: [:], aestheticTopQuantile: 0.5
        )
        #expect(
            PostAnchor.hasNameableAnchor(
                assets: [Self.asset("a", "2026-06-26T12:00:00Z")],
                signals: ["a": signal],
                pageAnchorEligible: [],
                context: context
            ) == false
        )
    }
}
