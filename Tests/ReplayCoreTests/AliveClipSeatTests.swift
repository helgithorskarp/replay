import Foundation
import Testing
@testable import ReplayCore

/// A clip with people in it must not lose every seat to prettier footage.
///
/// Seat contests break ties on the aesthetic score, so a dark clip with friends in it
/// (about 0.099) loses to faceless pans of the same crowd (0.709 and 0.351). All three
/// read `crowd` over the label bar and count as experience moments; what separates them
/// is that one has people in it.
@Suite("Alive clips win seats")
struct AliveClipSeatTests {

    // MARK: - fixtures

    private static func clip(
        _ id: String, seconds: Double, at offset: TimeInterval
    ) -> AssetRecord {
        var asset = AssetRecord(
            stableID: id,
            creationDate: Date(timeIntervalSince1970: 1_752_120_000 + offset),
            pixelWidth: 720,
            pixelHeight: 1280,
            hasCameraMetadata: true
        )
        asset.mediaType = .video
        asset.duration = seconds
        return asset
    }

    private static func photo(_ id: String, at offset: TimeInterval) -> AssetRecord {
        var asset = AssetRecord(
            stableID: id,
            creationDate: Date(timeIntervalSince1970: 1_752_120_000 + offset),
            pixelWidth: 4032,
            pixelHeight: 3024,
            hasCameraMetadata: true
        )
        asset.mediaType = .photo
        return asset
    }

    /// Dark, two faces at the library's own face scale, crowd 0.45.
    private static var aliveSignal: VisionSignals {
        VisionSignals(
            assetID: "alive",
            aestheticScore: 0.099,
            isUtility: false,
            faceRects: [
                NormalizedRect(x: 0.646, y: 0.607, width: 0.120, height: 0.068),
                NormalizedRect(x: 0.352, y: 0.586, width: 0.143, height: 0.080)
            ],
            sceneLabels: [
                SceneLabel("people", confidence: 0.908),
                SceneLabel("adult", confidence: 0.903),
                SceneLabel("outdoor", confidence: 0.639),
                SceneLabel("crowd", confidence: 0.455)
            ]
        )
    }

    /// Eighteen seconds of the stand, nobody in it, aesthetic 0.709.
    private static var prettyPanSignal: VisionSignals {
        VisionSignals(
            assetID: "pan",
            aestheticScore: 0.709,
            isUtility: false,
            faceRects: [],
            sceneLabels: [
                SceneLabel("people", confidence: 0.83),
                SceneLabel("crowd", confidence: 0.82),
                SceneLabel("outdoor", confidence: 0.66)
            ]
        )
    }

    /// The other pan at 0.351, above `isExperienceMoment`'s 0.15 guard. This is the one the
    /// swap displaces.
    private static var dimPanSignal: VisionSignals {
        VisionSignals(
            assetID: "dimpan",
            aestheticScore: 0.351,
            isUtility: false,
            faceRects: [],
            sceneLabels: [
                SceneLabel("people", confidence: 0.88),
                SceneLabel("crowd", confidence: 0.85),
                SceneLabel("outdoor", confidence: 0.73)
            ]
        )
    }

    private static var stillSignal: VisionSignals {
        VisionSignals(
            assetID: "still",
            aestheticScore: 0.687,
            isUtility: false,
            faceRects: [
                NormalizedRect(x: 0.4, y: 0.4, width: 0.2, height: 0.2)
            ],
            sceneLabels: [
                SceneLabel("people", confidence: 0.94),
                SceneLabel("adult", confidence: 0.94),
                SceneLabel("performance", confidence: 0.36)
            ]
        )
    }

    /// A pocket video, dark and empty: aliveness must not readmit it.
    private static var pocketSignal: VisionSignals {
        VisionSignals(
            assetID: "pocket",
            aestheticScore: 0.04,
            isUtility: false,
            faceRects: [],
            sceneLabels: [SceneLabel("crowd", confidence: 0.5)]
        )
    }

    private static func context(
        _ pairs: [(AssetRecord, VisionSignals)]
    ) -> PostGenerationContext {
        var signals: [String: VisionSignals] = [:]
        for (asset, signal) in pairs {
            signals[asset.stableID] = signal
        }
        return PostGenerationContext(
            assets: pairs.map(\.0),
            signals: signals,
            configuration: .default
        )
    }

    private static var scene: [(AssetRecord, VisionSignals)] {
        [
            (clip("alive", seconds: 8.8, at: 535), aliveSignal),
            (clip("pan", seconds: 18.4, at: 477), prettyPanSignal),
            (clip("dimpan", seconds: 9.7, at: 415), dimPanSignal),
            (photo("still", at: 475), stillSignal)
        ]
    }

    // MARK: - the ladder

    @Test("Aliveness outranks a merely well-exposed clip of the same crowd")
    func theTierIsALadderAndNotABoolean() {
        let context = Self.context(Self.scene)
        let byID = Dictionary(
            uniqueKeysWithValues: Self.scene.map { ($0.0.stableID, $0.0) }
        )
        guard !RuleSwitches.isDisabled("rank.aliveClipsWinSeats") else { return }
        // All three are experience moments by that test alone, so it ties them.
        #expect(CoreDedupePolicy.isExperienceMoment(Self.aliveSignal) == false)
        #expect(CoreDedupePolicy.isExperienceMoment(Self.prettyPanSignal))
        #expect(CoreDedupePolicy.isExperienceMoment(Self.dimPanSignal))
        #expect(
            PostCandidateGenerator.experienceSeatTier(
                byID["alive"]!, context: context
            ) == 2
        )
        #expect(
            PostCandidateGenerator.experienceSeatTier(
                byID["pan"]!, context: context
            ) == 1
        )
        #expect(
            PostCandidateGenerator.experienceSeatTier(
                byID["dimpan"]!, context: context
            ) == 1
        )
        // A photograph is never in this contest.
        #expect(
            PostCandidateGenerator.experienceSeatTier(
                byID["still"]!, context: context
            ) == 0
        )
    }

    @Test("A dark clip of nobody is still not alive")
    func anEmptyPocketClipIsNotAlive() {
        let pocket = Self.clip("pocket", seconds: 12, at: 900)
        let context = Self.context(Self.scene + [(pocket, Self.pocketSignal)])
        #expect(
            PostCandidateGenerator.experienceSeatTier(pocket, context: context) == 0
        )
    }

    @Test("A clip with company but no experience around it is not alive either")
    func companyAloneIsNotAnExperience() {
        let kitchen = Self.clip("kitchen", seconds: 12, at: 1_200)
        let signal = VisionSignals(
            assetID: "kitchen",
            aestheticScore: 0.1,
            faceRects: [
                NormalizedRect(x: 0.3, y: 0.3, width: 0.2, height: 0.2)
            ],
            sceneLabels: [SceneLabel("indoor", confidence: 0.9)]
        )
        let context = Self.context(Self.scene + [(kitchen, signal)])
        #expect(
            PostCandidateGenerator.experienceSeatTier(kitchen, context: context) == 0
        )
    }

    // MARK: - the in-post seat contests

    @Test("The alive clip takes the video seat from the prettier pan")
    func theAliveClipWinsTheVideoCap() {
        var configuration = TuningConfiguration.default
        configuration.maximumVideosPerPost = 1
        var signals: [String: VisionSignals] = [:]
        for (asset, signal) in Self.scene { signals[asset.stableID] = signal }
        let context = PostGenerationContext(
            assets: Self.scene.map(\.0),
            signals: signals,
            configuration: configuration
        )
        let kept = PostCandidateGenerator.capVideosPerPost(
            Self.scene.map(\.0), context: context
        ).map(\.stableID)
        if RuleSwitches.isDisabled("rank.aliveClipsWinSeats") {
            #expect(kept.contains("pan"))
            #expect(!kept.contains("alive"))
        } else {
            #expect(
                kept.contains("alive"),
                "the clip with his friends in it lost the one video seat"
            )
            #expect(!kept.contains("pan"))
        }
        // The stills are never touched by a video cap.
        #expect(kept.contains("still"))
    }

    // MARK: - the last wall

    /// The publication verdict's aesthetic floor is the final gate and spares people-together
    /// as the junk wall's floor does.
    @Test("The publication verdict does not trim an alive clip for exposure")
    func theVerdictSparesTheAliveClip() {
        var signals: [String: VisionSignals] = [:]
        for index in 0..<60 {
            let id = "bg-\(index)"
            signals[id] = VisionSignals(
                assetID: id,
                aestheticScore: index < 4 ? 0.40 : 0.80,
                sceneLabels: [SceneLabel("outdoor", confidence: 0.80)]
            )
        }
        signals["alive"] = Self.aliveSignal
        signals["dimpan"] = Self.dimPanSignal
        signals["still"] = Self.stillSignal
        let bars = PostVerdict.RollBars.measure(signals: signals)
        #expect(bars.aestheticFloor == 0.40)

        let members = ["still", "dimpan", "alive"]
        let assets = Self.scene.filter { members.contains($0.0.stableID) }.map(\.0)
        let inputs = CaptionInputs(
            startDate: assets[0].creationDate,
            endDate: assets[0].creationDate,
            season: .summer,
            timeZoneIdentifier: "UTC",
            labels: ["crowd"],
            assetCount: members.count,
            peopleCount: 2
        )
        let candidate = PostCandidate(
            id: "levis",
            clusterID: "cluster:levis",
            lens: .day,
            archetype: .montage,
            orderedAssetIDs: members,
            cropHints: Dictionary(
                uniqueKeysWithValues: members.map {
                    ($0, CropHint(frame: .fullBleed9x16))
                }
            ),
            captionInputs: inputs,
            musicMood: MusicMoodVector(energy: 0.6, valence: 0.6, warmth: 0.5, night: 1),
            cohesionScore: 0.8,
            noveltySeed: ReplayMath.stableSeed("levis")
        )
        let spec = PostSpec(
            id: "post:levis",
            archetype: .montage,
            orderedAssetIDs: members,
            cropRects: Dictionary(
                uniqueKeysWithValues: members.map { ($0, NormalizedRect.full) }
            ),
            headline: "Levi's Stadium, july",
            subhead: "Santa Clara, July 9, 2025",
            trackID: "track",
            seed: candidate.noveltySeed,
            provenance: PostProvenance(
                lens: .day,
                clusterID: candidate.clusterID,
                candidateID: "levis",
                eventIDs: nil
            ),
            cohesionScore: 0.8,
            captionInputs: inputs
        )
        let post = PreparedPost(
            candidate: candidate,
            spec: spec,
            musicMatch: MusicMatch(
                track: MusicTrack(
                    id: "track", filename: "t.m4a", moodTags: ["night"], bpm: 110,
                    energy: 0.6, valence: 0.6, loopable: true, license: "CC0"
                ),
                distance: 0,
                topMatches: []
            )
        )
        let ruling = PostVerdict.rule(
            on: [post],
            signals: signals,
            configuration: .default,
            assets: assets,
            faceAreaBar: CoreDedupePolicy.companyFaceMinimumArea
        )
        // Without the mercy this post loses both dark clips and falls under the montage floor,
        // so the whole telling goes.
        let survives: Bool
        switch ruling.verdicts[0] {
        case .publish: survives = true
        case .trim(let dropping, _): survives = !dropping.contains("alive")
        case .decline: survives = false
        }
        if RuleSwitches.isDisabled("rank.aliveClipsWinSeats") {
            #expect(
                !survives,
                "the ablated verdict should still convict on exposure alone"
            )
        } else {
            #expect(
                survives,
                "the last wall took the owner's clip off the page for its exposure"
            )
        }
    }

    /// The mercy is for clips only: a dark photograph with faces is still judged on exposure.
    @Test("A dark photograph is still judged on exposure")
    func stillsAreUntouched() {
        var dark = Self.stillSignal
        dark = VisionSignals(
            assetID: "darkstill",
            aestheticScore: 0.05,
            faceRects: Self.aliveSignal.faceRects,
            sceneLabels: Self.aliveSignal.sceneLabels
        )
        let asset = Self.photo("darkstill", at: 500)
        #expect(!CoreDedupePolicy.clipIsAlive(
            asset, signal: dark, faceBar: CoreDedupePolicy.companyFaceMinimumArea
        ))
    }

    // MARK: - the switch

    /// `REPLAY_DISABLE=rank.aliveClipsWinSeats` returns every seat contest to
    /// `isExperienceMoment` alone. The switch is read once per process, so the claim holds
    /// in both halves.
    @Test("The rule ablates")
    func theRuleAblates() {
        let context = Self.context(Self.scene)
        let alive = Self.scene.first { $0.0.stableID == "alive" }!.0
        #expect(
            PostCandidateGenerator.isAliveClip(alive, context: context)
                != RuleSwitches.isDisabled("rank.aliveClipsWinSeats")
        )
        #expect(
            (PostCandidateGenerator.experienceSeatTier(alive, context: context) == 2)
                != RuleSwitches.isDisabled("rank.aliveClipsWinSeats")
        )
    }

    /// Generation reads the bar off the context and ranking is handed the same one.
    @Test("Generation and the ranker ask aliveness at one bar")
    func oneBarForEveryStage() {
        let context = Self.context(Self.scene)
        let alive = Self.scene.first { $0.0.stableID == "alive" }!.0
        let ranking = RankingContext(
            assets: Self.scene.map(\.0),
            signals: Dictionary(
                uniqueKeysWithValues: Self.scene.map { ($0.0.stableID, $0.1) }
            ),
            clusters: [],
            faceAreaBar: PostCandidateGenerator.faceAreaBar(context: context)
        )
        #expect(
            CoreDedupePolicy.clipIsAlive(
                alive, signal: Self.aliveSignal, faceBar: ranking.faceAreaBar
            ) == PostCandidateGenerator.isAliveClip(alive, context: context)
        )
        // A caller that does not pass it falls back to the cap of the discovered bar.
        let unthreaded = RankingContext(assets: [], signals: [:], clusters: [])
        #expect(unthreaded.faceAreaBar == CoreDedupePolicy.companyFaceMinimumArea)
    }

    // MARK: - H3 — a clip's life is the life anywhere in it

    /// A clip's top-level `faceRects` are frame zero's answer. A sixteen-second crowd clip
    /// can have none there and faces in later samples, while stage washes have none anywhere.
    @Test("A clip is alive if any sampled frame of it is")
    func lifeAnywhereInTheClipCounts() {
        let asset = Self.clip("late-life", seconds: 15.9, at: 0)
        var signal = VisionSignals(
            assetID: "late-life",
            aestheticScore: 0.347,
            isUtility: false,
            faceRects: [],
            sceneLabels: [
                SceneLabel("people", confidence: 0.86),
                SceneLabel("crowd", confidence: 0.86)
            ]
        )
        signal.videoFrames = [
            VideoFrameSignal(
                time: 0, aestheticScore: 0.347, isUtility: false,
                faceRects: [], sceneLabels: [], featureVector: []
            ),
            VideoFrameSignal(
                time: 5.3, aestheticScore: 0.13, isUtility: false,
                faceRects: [
                    NormalizedRect(x: 0.35, y: 0.58, width: 0.14, height: 0.08),
                    NormalizedRect(x: 0.64, y: 0.60, width: 0.12, height: 0.07)
                ],
                sceneLabels: [], featureVector: []
            )
        ]
        let alive = CoreDedupePolicy.clipIsAlive(
            asset, signal: signal,
            faceBar: CoreDedupePolicy.companyFaceMinimumArea
        )
        #expect(alive != RuleSwitches.isDisabled("rank.clipLifeIsTheWholeClip"))
    }

    /// Nobody in any sampled frame is still nobody.
    @Test("A clip with nobody in any sampled frame is still not alive")
    func aClipWithNoFaceAnywhereIsNotAlive() {
        let asset = Self.clip("wash", seconds: 16.8, at: 30)
        var signal = VisionSignals(
            assetID: "wash",
            aestheticScore: 0.761,
            isUtility: false,
            faceRects: [],
            sceneLabels: [
                SceneLabel("people", confidence: 0.83),
                SceneLabel("crowd", confidence: 0.81)
            ]
        )
        signal.videoFrames = (0..<6).map { index in
            VideoFrameSignal(
                time: Double(index) * 1.4, aestheticScore: 0.1,
                isUtility: false, faceRects: [], sceneLabels: [],
                featureVector: []
            )
        }
        #expect(
            !CoreDedupePolicy.clipIsAlive(
                asset, signal: signal,
                faceBar: CoreDedupePolicy.companyFaceMinimumArea
            )
        )
    }
}
