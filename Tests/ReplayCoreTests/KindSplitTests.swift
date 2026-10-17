import Foundation
import Testing
@testable import ReplayCore

/// KIND-SPLIT — his point 16, in his words: "smart social media posts that
/// make sense". Within one occasion, a post is ONE COHERENT KIND of thing.
/// The canonical example, to be generalized: a football game with four posed
/// group photos and eight game videos is TWO posts — the group shots as one,
/// the game clips as another. Kinds are DISCOVERED clusters, never a typed
/// taxonomy, and a uniform occasion stays exactly one post.
///
/// This suite mirrors `SubSceneChapterTests`' fixture builder (scene/jitter
/// vector geometry, faces, face area) with `mediaType`/`duration` knobs added,
/// and keeps that suite's invariant pattern whole: the intended cut happens; a
/// uniform pool NEVER splits; one channel alone never cuts; nothing below
/// floor; the result partitions the pool exactly once; the whole idea is
/// ablatable.
@Suite(.serialized)
struct KindSplitTests {
    // MARK: - Fixtures

    private static let epoch = Date(timeIntervalSince1970: 1_720_000_000)

    /// The whole idea, on or off. `REPLAY_DISABLE=gen.kindSplit` is read once
    /// per process, so the tests that assert a SPLIT stand down under the
    /// ablation and `theRuleIsAblatable` asserts the silence instead. Every
    /// test that asserts a REFUSAL is left running both ways: refusing is the
    /// ablated behaviour too, and the suite must stay green under the switch.
    private static let splitEnabled = !RuleSwitches.isDisabled("gen.kindSplit")

    /// The sitting guard, on or off — `REPLAY_DISABLE=gen.kindSittingGuard`.
    /// The hoodie-day fixture asserts SILENCE with it on and the wrong split
    /// with it off, so both arms are real and the ablation is a harness
    /// rather than a flag check.
    private static let sittingGuardEnabled =
        splitEnabled && !RuleSwitches.isDisabled("gen.kindSittingGuard")

    /// The shipping contract, on or off —
    /// `REPLAY_DISABLE=rank.kindsShipWholeOrNotAtAll`. Ablated, kinds REPLACE
    /// their unit at generation exactly as they did on the night that measured
    /// lib300 32 posts to 31, and the fixtures below assert that older shape
    /// rather than standing down: an ablation nobody exercises is a flag.
    private static let wholeOrParentOn =
        splitEnabled && !RuleSwitches.isDisabled("rank.kindsShipWholeOrNotAtAll")

    /// The two MINT-STAGE seams, on or off. Both are repairs to the way kinds
    /// are drawn rather than to the split itself, so both arms are asserted
    /// here directly: ablated, each is the exact expression it replaced.
    private static let wholePartitionPacingOn =
        !RuleSwitches.isDisabled("gen.kindWholePartitionPacing")
    private static let kindDrawFloorOn =
        !RuleSwitches.isDisabled("gen.kindPartitionDrawFloor")

    /// A frame. `look` seeds an orthogonal component so two frames of the same
    /// scene are near each other and far from another scene's, exactly the
    /// geometry the 768-d sidecar has on his roll. `faces`/`faceArea` drive the
    /// cast channel, `video` the form channel.
    private func frame(
        _ id: String,
        minute: Double,
        scene: Double,
        jitter: Int,
        faces: Int = 1,
        faceArea: Double = 0.04,
        video: Bool = false,
        duration: TimeInterval = 0,
        signalled: Bool = true,
        vectored: Bool = true,
        coordinate: Coordinate? = nil
    ) -> (AssetRecord, VisionSignals?) {
        var asset = AssetRecord(
            stableID: id,
            creationDate: Self.epoch.addingTimeInterval(minute * 60)
        )
        asset.mediaType = video ? .video : .photo
        asset.duration = video ? max(3, duration) : 0
        asset.pixelWidth = 3024
        asset.pixelHeight = 4032
        asset.hasCameraMetadata = true
        asset.coordinate = coordinate
        guard signalled else { return (asset, nil) }
        var vector = [Double](repeating: 0, count: 32)
        vector[0] = scene
        vector[1] = scene * 0.7
        // The jitter axis carries a MAGNITUDE as well as a slot. With a flat
        // 0.8 every within-cell pair of a uniform-jitter cell came back the
        // exact same distance, `poolFence` saw `high == low`, and the look
        // channel fell silent on fixtures where a real 768-d roll has plenty
        // to say — which is a property of the fixture, not of the rule. The
        // scene axis still dominates, so two frames of one scene stay near
        // each other and far from another scene's, exactly as documented.
        vector[3 + (jitter % 28)] = 0.8 - 0.01 * Double(jitter % 28)
        let side = faceArea.squareRoot()
        let signal = VisionSignals(
            assetID: id,
            aestheticScore: 0.8,
            faceRects: (0..<faces).map { index in
                NormalizedRect(
                    x: 0.1 + 0.05 * Double(index),
                    y: 0.4,
                    width: side,
                    height: side
                )
            },
            sceneLabels: [SceneLabel("outdoor", confidence: 0.9)],
            featureVector: vectored ? vector : [],
            videoFrames: []
        )
        return (asset, signal)
    }

    private func context(
        _ built: [(AssetRecord, VisionSignals?)],
        events: [CaptureEvent] = []
    ) -> PostGenerationContext {
        var signals: [String: VisionSignals] = [:]
        for (_, signal) in built {
            guard let signal else { continue }
            signals[signal.assetID] = signal
        }
        return PostGenerationContext(
            assets: built.map(\.0),
            signals: signals,
            configuration: .default,
            events: events
        )
    }

    /// THE FOOTBALL GAME. Four posed group photos (a 3+ lineup at real face
    /// area, scene A) INTERLEAVED among eight game videos (nobody in frame,
    /// scene B), all inside two hours with no gap over four minutes — nothing
    /// a temporal cutter can see, and two kinds any reader can.
    private func footballGame(
        poses: Int = 4,
        clips: Int = 8,
        interleaved: Bool = true,
        vectored: Bool = true,
        silentClips: Int = 0
    ) -> [(AssetRecord, VisionSignals?)] {
        var built: [(AssetRecord, VisionSignals?)] = []
        var minute = 0.0
        var poseIndex = 0
        var clipIndex = 0
        // Interleaved: a pose roughly every third frame. Contiguous: every
        // pose first. Same two kinds either way — time plays no part.
        for slot in 0..<(poses + clips) {
            let wantsPose = interleaved
                ? (slot % 3 == 0 && poseIndex < poses) || clipIndex >= clips
                : poseIndex < poses
            if wantsPose, poseIndex < poses {
                built.append(
                    frame(
                        "pose-\(poseIndex)",
                        minute: minute,
                        scene: 0.2,
                        jitter: poseIndex,
                        faces: 4,
                        faceArea: 0.05,
                        vectored: vectored
                    )
                )
                poseIndex += 1
            } else {
                built.append(
                    frame(
                        "clip-\(clipIndex)",
                        minute: minute,
                        scene: 2.4,
                        jitter: 10 + clipIndex,
                        faces: 0,
                        video: true,
                        duration: 8,
                        signalled: clipIndex >= silentClips,
                        vectored: vectored
                    )
                )
                clipIndex += 1
            }
            minute += 3
        }
        return built
    }

    private func partition(
        _ built: [(AssetRecord, VisionSignals?)],
        minimum: Int = 3,
        events: [CaptureEvent] = []
    ) -> [[AssetRecord]] {
        PostCandidateGenerator.kindPartitions(
            built.map(\.0),
            minimum: minimum,
            context: context(built, events: events)
        )
    }

    private func ids(_ kinds: [[AssetRecord]]) -> [Set<String>] {
        kinds.map { Set($0.map(\.stableID)) }
    }

    // MARK: - 1. The football game

    /// THE HEADLINE BEHAVIOUR. Two kinds, exactly, with exactly the right
    /// members: the poses as one post and the clips as another. Two
    /// categorical facts carry it — form (photo vs video) and cast (a 3+
    /// lineup vs the empty pitch) — so it needs no help from the look channel
    /// at all.
    @Test(.enabled(if: KindSplitTests.splitEnabled))
    func theFootballGameBecomesPosesAndClips() {
        let built = footballGame()
        let kinds = partition(built)
        #expect(kinds.count == 2, "expected two kinds, got \(kinds.map(\.count))")
        let members = ids(kinds)
        let poses = Set((0..<4).map { "pose-\($0)" })
        let clips = Set((0..<8).map { "clip-\($0)" })
        #expect(members.contains(poses), "the poses did not land together: \(members)")
        #expect(members.contains(clips), "the clips did not land together: \(members)")
    }

    /// TIME PLAYS NO PART. The same game with every pose taken up front is the
    /// same two kinds — a kind is not a stretch of the clock.
    @Test(.enabled(if: KindSplitTests.splitEnabled))
    func theSameGameShotInBlocksFindsTheSameTwoKinds() {
        let scattered = ids(partition(footballGame(interleaved: true)))
        let blocked = ids(partition(footballGame(interleaved: false)))
        #expect(scattered.count == 2)
        #expect(scattered == blocked, "the clock changed the answer: \(blocked)")
    }

    /// EXACT PARTITION, the third splitter to owe it. Both existing cutters
    /// (`subSceneChapters`, `timeGapChapters`) return every input frame
    /// exactly once and kind-split is held to the same contract: the harness's
    /// must-cluster gate is a coverage gate, and a splitter that dropped a
    /// frame would pay for it there.
    @Test(.enabled(if: KindSplitTests.splitEnabled))
    func kindsPartitionTheUnitExactlyOnce() {
        let built = footballGame()
        let kinds = partition(built)
        let flattened = kinds.flatMap { $0 }.map(\.stableID)
        #expect(Set(flattened) == Set(built.map(\.0.stableID)))
        #expect(flattened.count == built.count, "frames were duplicated")
        for kind in kinds {
            #expect(
                kind == kind.sorted { $0.creationDate < $1.creationDate },
                "a kind came back out of order"
            )
        }
        // Pairwise disjoint, said out loud rather than inferred from the count.
        let members = ids(kinds)
        for left in 0..<members.count {
            for right in (left + 1)..<members.count {
                #expect(members[left].isDisjoint(with: members[right]))
            }
        }
    }

    /// THE ID CONVENTION, at the minting site: `<cluster>:story-ch0-kind<j>`
    /// for the uncut pool. This exact shape is what makes every existing
    /// `:story-` mechanism work unchanged — no ranking-side edits at all.
    @Test(.enabled(if: KindSplitTests.splitEnabled))
    func theUncutPoolMintsKindSiblings() {
        let built = footballGame(poses: 5, clips: 9)
        let cluster = ClusterCandidate(
            id: "day:2024-07-03",
            assetIDs: built.map(\.0.stableID),
            lens: .day,
            confidence: 0.9,
            features: ClusterFeatures(),
            cohesionScore: 0.8
        )
        let candidates = PostCandidateGenerator.generate(
            cluster: cluster, context: context(built)
        )
        let kindIDs = Set(
            candidates.map(\.clusterID).filter { $0.contains("-kind") }
        )
        #expect(
            kindIDs == [
                "day:2024-07-03:story-ch0-kind0",
                "day:2024-07-03:story-ch0-kind1"
            ],
            "kind ids: \(Set(candidates.map(\.clusterID)))"
        )
        // THE UNCUT POOL'S PARENT wears the `ch0` the pool would have worn had
        // the cutter found a seam, and it carries `:story-ch` deliberately:
        // `suppressChapterShadows` reads that marker, and a fallback wearing
        // the bare cluster id would be shadow-suppressed by its own kinds.
        #expect(
            Set(candidates.map(\.clusterID)).contains("day:2024-07-03:story-ch0")
                == Self.wholeOrParentOn,
            "parent beside the kinds: \(Set(candidates.map(\.clusterID)))"
        )
        // Every consumer of the sibling convention reads these the same way it
        // reads a chapter id.
        for id in kindIDs {
            #expect(id.contains(":story-"))
            #expect(
                RankingPolicy.occasionHistoryKey(id) == "day:2024-07-03",
                "history key fragmented: \(RankingPolicy.occasionHistoryKey(id))"
            )
        }
        let ordered = kindIDs.sorted()
        #expect(RankingPolicy.areStorySiblings(ordered[0], ordered[1]))
    }

    // MARK: - 2. The uniform-pool law

    /// A UNIFORM DUMP NEVER SPLITS. Fourteen photographs of one thing occupy
    /// exactly one cell and the rule never gets past R2, whatever the look
    /// channel might have said about them.
    @Test
    func aUniformPhotoDumpIsOneKind() {
        var built: [(AssetRecord, VisionSignals?)] = []
        for index in 0..<14 {
            built.append(
                frame("u-\(index)", minute: Double(index) * 3, scene: 0.2, jitter: index)
            )
        }
        #expect(partition(built).isEmpty, "a uniform dump split")
    }

    /// FORM PURITY IS NOT A SPLIT. Fourteen clips of one thing are one thing.
    @Test
    func aUniformVideoDumpIsOneKind() {
        var built: [(AssetRecord, VisionSignals?)] = []
        for index in 0..<14 {
            built.append(
                frame(
                    "v-\(index)", minute: Double(index) * 3, scene: 0.2,
                    jitter: index, video: true, duration: 6
                )
            )
        }
        #expect(partition(built).isEmpty, "a uniform clip dump split")
    }

    // MARK: - 3. One channel alone never cuts

    /// LOOK ALONE IS THE TEMPORAL CUTTER'S BUSINESS. Two scene families
    /// interleaved through one photo shoot, same cast band, is one thing's
    /// texture — and it occupies one cell, so the rule refuses before the look
    /// channel is even consulted.
    @Test
    func lookAloneNeverCuts() {
        var built: [(AssetRecord, VisionSignals?)] = []
        for index in 0..<14 {
            built.append(
                frame(
                    "s-\(index)",
                    minute: Double(index) * 3,
                    scene: index.isMultiple(of: 2) ? 0.2 : 4.8,
                    jitter: index
                )
            )
        }
        #expect(partition(built).isEmpty, "look alone cut the pool")
    }

    /// FORM ALONE NEVER CUTS. Six photos and six clips of the same thing, same
    /// cast, same scene: one categorical vote, no corroboration, fold.
    @Test
    func formAloneNeverCuts() {
        var built: [(AssetRecord, VisionSignals?)] = []
        for index in 0..<12 {
            built.append(
                frame(
                    "m-\(index)",
                    minute: Double(index) * 3,
                    scene: 0.2,
                    jitter: index,
                    faces: 1,
                    video: index >= 6,
                    duration: 6
                )
            )
        }
        #expect(partition(built).isEmpty, "form alone cut the pool")
    }

    /// CAST ALONE NEVER CUTS. A couple and a crowd, same scene, same form.
    @Test
    func castAloneNeverCuts() {
        var built: [(AssetRecord, VisionSignals?)] = []
        for index in 0..<12 {
            built.append(
                frame(
                    "c-\(index)",
                    minute: Double(index) * 3,
                    scene: 0.2,
                    jitter: index,
                    faces: index >= 6 ? 4 : 1
                )
            )
        }
        #expect(partition(built).isEmpty, "cast alone cut the pool")
    }

    // MARK: - 4. Mid-pass, the channels that have not spoken yet

    /// ONE CATEGORICAL FACT IS NOT TWO CHANNELS (wave G, G1). With form out of
    /// membership the cast band is the only categorical channel left, so a
    /// pool with NO embeddings at all has exactly one vote to cast and the
    /// rule stays silent — the same posture every one-channel case takes.
    ///
    /// This test used to assert the opposite ("two categorical facts carry the
    /// split with no embeddings at all") and it was TRUE of the two-channel
    /// cell. It is the honest inverse now: mid-pass, before a single vector
    /// exists, a day is one telling. That is the safe direction — a split
    /// nobody can corroborate is a split that does not happen.
    @Test(.enabled(if: KindSplitTests.splitEnabled))
    func theFootballGameWaitsForVectors() {
        let kinds = partition(footballGame(vectored: false))
        #expect(
            kinds.isEmpty,
            "cast alone cut an unvectored pool: \(kinds.map(\.count))"
        )
        // …and with the vectors present the very same frames split, so the
        // silence above is the look channel waiting rather than the rule
        // failing.
        #expect(partition(footballGame()).count == 2)
    }

    /// REFUSAL R1. Mid-pass most of a pool may be unscored, and a partition
    /// drawn over the scored minority is a claim about frames nobody has
    /// looked at. The rule says nothing until it can see.
    @Test
    func aMostlyUnscoredPoolRefusesToPartition() {
        var built = footballGame(poses: 4, clips: 8)
        // Strip signals from 60% of the frames — cast falls silent on them.
        for index in built.indices where index % 5 < 3 {
            built[index] = (built[index].0, nil)
        }
        #expect(partition(built).isEmpty, "R1 did not fire")
    }

    /// THE RESERVE JOINS, IT NEVER FOUNDS. Three clips arrive with no signal
    /// at all: they cannot vote, they cannot found a kind, and they land with
    /// the clips because that is the kind their embeddings look most like.
    /// (Until wave G the fallback for a vector-less straggler was "the largest
    /// kind OF ITS OWN FORM"; form no longer decides membership anywhere, so
    /// the fallback is simply the largest kind.)
    @Test(.enabled(if: KindSplitTests.splitEnabled))
    func silentFramesJoinTheKindTheyLookLike() {
        let built = footballGame(silentClips: 3)
        let kinds = partition(built)
        #expect(kinds.count == 2, "expected two kinds, got \(kinds.map(\.count))")
        let members = ids(kinds)
        #expect(members.contains(Set((0..<8).map { "clip-\($0)" })))
        #expect(members.contains(Set((0..<4).map { "pose-\($0)" })))
    }

    // MARK: - 5. The floor folds, never aborts

    /// TWO POSES IN A TEN-CLIP DAY ARE TEXTURE, NOT A KIND. The below-floor
    /// kind's frames MOVE to the nearest kind — never dropped, never left to
    /// abort the split — and with one kind left the day ships exactly as
    /// today.
    @Test
    func aBelowFloorKindFoldsBackAndTheDayShipsWhole() {
        let built = footballGame(poses: 2, clips: 10)
        #expect(partition(built, minimum: 3).isEmpty, "a 2-frame kind stood alone")
    }

    /// AND THE FRAMES ARE NEVER LOST ON THE WAY. At a floor of three a
    /// three-pose kind still stands, so the fold above is the floor talking
    /// and not the vote.
    @Test(.enabled(if: KindSplitTests.splitEnabled))
    func aKindExactlyAtTheFloorStands() {
        let built = footballGame(poses: 3, clips: 9)
        let kinds = partition(built, minimum: 3)
        #expect(kinds.count == 2, "the floor swallowed a legal kind: \(kinds.map(\.count))")
        #expect(kinds.allSatisfy { $0.count >= 3 })
    }

    // MARK: - 6. The mountain rule

    /// NEAR-IDENTICAL FRAMES MAY NEVER LAND IN TWO POSTS. Ten near-identical
    /// shots must never become two identical-feeling posts, whatever their
    /// bands say — his mountain rule, transposed from the seam to the kind.
    @Test
    func nearDuplicatesAcrossKindsFoldTheKinds() {
        var built: [(AssetRecord, VisionSignals?)] = []
        for index in 0..<6 {
            // Six posed photos and six clips, two categorical votes apart —
            // and each clip's embedding is the twin of a pose's, so every
            // proposed kind straddles a lookalike.
            built.append(
                frame(
                    "twin-p\(index)", minute: Double(index) * 6, scene: 0.2,
                    jitter: index, faces: 4
                )
            )
            built.append(
                frame(
                    "twin-v\(index)", minute: Double(index) * 6 + 1, scene: 0.2,
                    jitter: index, faces: 0, video: true, duration: 5
                )
            )
        }
        #expect(partition(built).isEmpty, "near-duplicates were split into two posts")
    }

    // MARK: - 6b. The sitting guard

    /// THE HOODIE DAY — 2020-05-18, and the wrong split the owner's eyes
    /// caught.
    ///
    /// Twenty-three clips of ONE continuous school goofing session, split on
    /// cast and look into two posts captioned "ten clips" and "five clips",
    /// forty-one slots apart. Both votes were the same session lying: a friend
    /// wandering in and out of frame flips the cast band 0 to 1 and back, and
    /// the within-cell near-duplicates leave the Tukey fence with almost
    /// nothing to clear, so a typical cross-cell pair reads as an outlier.
    ///
    /// The clock is the witness neither channel can be. Every clip here sits
    /// inside one sitting at the sitting law's own gap, so the two cells are
    /// in it TOGETHER and the pair folds.
    private func hoodieDay() -> [(AssetRecord, VisionSignals?)] {
        var built: [(AssetRecord, VisionSignals?)] = []
        for index in 0..<23 {
            // The friend wanders in and out: the cast band flaps across one
            // unbroken run of clips.
            let peopled = index.isMultiple(of: 3)
            built.append(
                frame(
                    "hoodie-\(index)",
                    // Seventy seconds apart — inside the sitting law's gap
                    // from first clip to last, which is what makes this ONE
                    // sitting however the band reads.
                    minute: Double(index) * 70 / 60,
                    scene: peopled ? 1.9 : 0.2,
                    // THE COLLAPSED FENCE, built on purpose: inside each cell
                    // the clips are near-duplicates of each other (one shared
                    // jitter), so the Tukey fence over within-cell pairs sits
                    // at nothing and every cross-cell pair reads as an
                    // outlier. Two frames carry their own jitter so the
                    // channel has the spread `poolFence` requires before it
                    // will answer at all.
                    jitter: index < 2 ? 40 + index : (peopled ? 1 : 0),
                    faces: peopled ? 1 : 0,
                    video: true,
                    duration: 5
                )
            )
        }
        return built
    }

    @Test(.enabled(if: KindSplitTests.sittingGuardEnabled))
    func oneSittingOfGoofingIsOneKindHoweverTheBandFlaps() {
        let sizes = partition(hoodieDay()).map(\.count)
        #expect(
            sizes.isEmpty,
            "a continuous sitting split on a band flap: \(sizes)"
        )
    }

    /// …AND THE GUARD IS THE CLOCK, NOT THE CHANNELS. The identical frames,
    /// identical bands and identical scenes, spread so that each cell keeps to
    /// its own sittings, still split: the rule refuses a cast-and-look split
    /// INSIDE one sitting, never a cast-and-look split as such.
    @Test(.enabled(if: KindSplitTests.splitEnabled))
    func theSameTwoCellsInSeparateSittingsStillSplit() {
        var built: [(AssetRecord, VisionSignals?)] = []
        var minute = 0.0
        var written = 0
        for block in 0..<4 {
            let peopled = block.isMultiple(of: 2)
            for index in 0..<6 {
                built.append(
                    frame(
                        "sit\(block)-\(index)",
                        minute: minute,
                        scene: peopled ? 1.9 : 0.2,
                        jitter: written < 2 ? 40 + written : (peopled ? 1 : 0),
                        faces: peopled ? 1 : 0,
                        video: true,
                        duration: 5
                    )
                )
                written += 1
                minute += 1
            }
            // A pause the sitting law calls a break, so each cell keeps to
            // sittings the other does not occupy.
            minute += 10
        }
        let kinds = partition(built)
        #expect(kinds.count == 2, "sitting-disjoint cells folded: \(kinds.map(\.count))")
    }

    /// OLD TRAFFORD MUST STILL SPLIT. Its poses-versus-action cut is carried
    /// by FORM votes, and the guard never looks at a pair with a form
    /// difference — a football game's poses and clips are seconds apart by
    /// construction and would fold under any clock rule that reached them.
    @Test(.enabled(if: KindSplitTests.splitEnabled))
    func theFootballGameSplitsInsideOneSitting() {
        // Every frame within the sitting gap of the next: one sitting, and
        // exactly the interleaving the brief describes.
        var built: [(AssetRecord, VisionSignals?)] = []
        var minute = 0.0
        var poses = 0
        var clips = 0
        for slot in 0..<12 {
            if slot % 3 == 0, poses < 4 {
                built.append(
                    frame(
                        "otpose-\(poses)", minute: minute, scene: 0.2,
                        jitter: poses, faces: 4, faceArea: 0.05
                    )
                )
                poses += 1
            } else {
                built.append(
                    frame(
                        "otclip-\(clips)", minute: minute, scene: 2.4,
                        jitter: 10 + clips, faces: 0, video: true, duration: 8
                    )
                )
                clips += 1
            }
            minute += 1
        }
        let kinds = partition(built)
        #expect(
            kinds.count == 2,
            "the sitting guard reached a form split: \(kinds.map(\.count))"
        )
    }

    /// THE GUARD IS ABLATABLE, and both arms are real: under
    /// `gen.kindSittingGuard` the hoodie day splits again, which is the
    /// behaviour the owner's eyes rejected and the ablation must be able to
    /// reproduce for measurement.
    @Test(.enabled(if: KindSplitTests.splitEnabled))
    func theSittingGuardIsAblatable() {
        let sizes = partition(hoodieDay()).map(\.count)
        guard Self.sittingGuardEnabled else {
            // The defect itself, reproduced: twenty-three clips of one
            // session cut into two posts. This is what the owner's eyes
            // rejected and what the guard exists to prevent.
            #expect(sizes.count == 2, "the ablated guard still folded: \(sizes)")
            return
        }
        #expect(sizes.isEmpty, "the guard let one sitting split: \(sizes)")
    }

    // MARK: - 7. Chapters first, kinds within

    /// A NIGHT WITH THREE BEATS, ONE OF THEM TWO THINGS AT ONCE, offers the
    /// feed two chapters, the third chapter's two kinds — and the third
    /// chapter ITSELF, as the fallback the shipping contract resolves to when
    /// the partition cannot ship whole.
    ///
    /// Five candidates, all siblings of each other, which is the mechanism by
    /// which more than three same-day tellings may exist at all
    /// (`occasionDayDisjointTellings` counts non-sibling components). Five is
    /// not five posts: the parent and its kinds are the same frames, so the
    /// ranker's asset-use limits let at most one of the two shapes through,
    /// and `resolveKindPartitions` decides which.
    @Test(.enabled(if: KindSplitTests.splitEnabled))
    func aChapterThatIsTwoThingsOffersItsKindsAndItself() {
        let built = concertNight(mixedBeat: true)
        let cluster = ClusterCandidate(
            id: "outing:2024-07-03",
            assetIDs: built.map(\.0.stableID),
            lens: .outing,
            confidence: 0.9,
            features: ClusterFeatures(),
            cohesionScore: 0.8
        )
        let candidates = PostCandidateGenerator.generate(
            cluster: cluster, context: context(built)
        )
        let storyIDs = Set(
            candidates.map(\.clusterID).filter { $0.contains(":story-ch") }
        ).sorted()
        let kinds = storyIDs.filter { $0.contains("-kind") }
        #expect(kinds.count == 2, "expected one partitioned chapter, got \(storyIDs)")
        #expect(
            storyIDs.count == (Self.wholeOrParentOn ? 5 : 4),
            "expected \(Self.wholeOrParentOn ? 5 : 4) siblings, got \(storyIDs)"
        )
        // THE PARENT IS THERE, and it is exactly the group id both kinds
        // answer — which is how the ranker finds it without a side table.
        // Ablated, it is NOT there, which is the replace-and-hope shape.
        let groups = Set(kinds.compactMap(RankingPolicy.kindPartitionGroup))
        #expect(groups.count == 1, "kinds disagreed about their group: \(groups)")
        for group in groups {
            #expect(
                storyIDs.contains(group) == Self.wholeOrParentOn,
                "the partition's parent: \(storyIDs)"
            )
        }
        for left in 0..<storyIDs.count {
            for right in (left + 1)..<storyIDs.count {
                #expect(
                    RankingPolicy.areStorySiblings(storyIDs[left], storyIDs[right]),
                    "\(storyIDs[left]) and \(storyIDs[right]) are not siblings"
                )
            }
        }
    }

    /// THE SAME NIGHT WHOSE THIRD BEAT IS ONE KIND OF THING stays three. The
    /// contract is "more than three tellings only via REAL kinds", and a beat
    /// occupying one cell is not one.
    @Test
    func aNightOfUniformBeatsStaysThreeChapters() {
        let built = concertNight(mixedBeat: false)
        let cluster = ClusterCandidate(
            id: "outing:2024-07-04",
            assetIDs: built.map(\.0.stableID),
            lens: .outing,
            confidence: 0.9,
            features: ClusterFeatures(),
            cohesionScore: 0.8
        )
        let candidates = PostCandidateGenerator.generate(
            cluster: cluster, context: context(built)
        )
        let storyIDs = Set(
            candidates.map(\.clusterID).filter { $0.contains(":story-ch") }
        ).sorted()
        #expect(storyIDs.count == 3, "expected three chapters, got \(storyIDs)")
        #expect(
            !storyIDs.contains { $0.contains("-kind") },
            "a uniform beat kind-split: \(storyIDs)"
        )
    }

    /// Three beats separated by the kind of pause a night takes when it moves
    /// on. The last beat is optionally two things at once: crowd clips and
    /// friends' poses, interleaved.
    private func concertNight(mixedBeat: Bool) -> [(AssetRecord, VisionSignals?)] {
        var built: [(AssetRecord, VisionSignals?)] = []
        var minute = 0.0
        let beats: [(scene: Double, faces: Int, lat: Double)] = [
            (0.2, 0, 51.00),
            (2.4, 4, 51.02),
            (4.8, 1, 51.05),
        ]
        for (beatIndex, beat) in beats.enumerated() {
            for index in 0..<9 {
                let mixed = mixedBeat && beatIndex == 2
                let isPose = mixed && index % 2 == 0
                built.append(
                    frame(
                        "b\(beatIndex)-\(index)",
                        minute: minute,
                        scene: mixed && !isPose ? 7.2 : beat.scene,
                        jitter: beatIndex * 9 + index,
                        faces: mixed ? (isPose ? 4 : 0) : beat.faces,
                        video: mixed && !isPose,
                        duration: 6,
                        coordinate: Coordinate(latitude: beat.lat, longitude: -2.29)
                    )
                )
                minute += 3
            }
            minute += 40 // the walk to the next beat
        }
        return built
    }

    // MARK: - 8. Determinism

    /// SHUFFLE-STABLE AND SEED-INDEPENDENT. Every dictionary is read through
    /// sorted keys and there is no RNG anywhere, so the answer is a property
    /// of the frames and not of the order they arrived in.
    @Test(.enabled(if: KindSplitTests.splitEnabled))
    func theSameFramesInAnyOrderGiveTheSamePartition() {
        let built = footballGame()
        let ordered = partition(built)
        var shuffled = built
        shuffled.reverse()
        var rotated = Array(shuffled.dropFirst(5))
        rotated.append(contentsOf: shuffled.prefix(5))
        #expect(ids(ordered) == ids(partition(rotated)), "input order changed the answer")
        #expect(ids(ordered) == ids(partition(built)), "two calls disagreed")
    }

    // MARK: - 9. The floor, discovered

    /// THE FLOOR COMES OFF THE ROLL'S OWN QUICK-SNATCH SIZE — the QUARTILE of
    /// tellable-event sizes, not the median `chapterFloor` reads, clamped into
    /// `[2, chapterFloor]`. A kind IS often exactly one capture event's worth,
    /// which is the argument `chapterFloor` makes in the other direction.
    @Test
    func theKindFloorIsTheRollsQuartileNotItsMedian() {
        // A roll whose tellings run 3,3,3,4,5,5,7,9,12,14: p25 = 3, p50 = 5.
        let sizes = [3, 3, 3, 4, 5, 5, 7, 9, 12, 14]
        var built: [(AssetRecord, VisionSignals?)] = []
        var events: [CaptureEvent] = []
        var minute = 0.0
        for (eventIndex, size) in sizes.enumerated() {
            var memberIDs: [String] = []
            for index in 0..<size {
                let id = "e\(eventIndex)-\(index)"
                built.append(frame(id, minute: minute, scene: 0.2, jitter: index))
                memberIDs.append(id)
                minute += 3
            }
            minute += 120
            events.append(
                CaptureEvent(
                    id: "event-\(eventIndex)",
                    assetIDs: memberIDs,
                    startDate: Self.epoch,
                    endDate: Self.epoch,
                    localDayKey: "2024-07-03",
                    worthiness: 0.9
                )
            )
        }
        let ctx = context(built, events: events)
        let kind = PostCandidateGenerator.kindFloor(context: ctx)
        let chapter = PostCandidateGenerator.chapterFloor(context: ctx)
        #expect(kind >= 2, "the kind floor sank below a pair: \(kind)")
        #expect(kind <= chapter, "the kind floor rose above the chapter floor: \(kind)")
        #expect(
            kind < chapter,
            "the quartile answered the median's number: kind \(kind), chapter \(chapter)"
        )
        // A library too small to have an opinion gets the high floor, and the
        // high floor is silence.
        let bare = context(footballGame())
        #expect(
            PostCandidateGenerator.kindFloor(context: bare)
                == PostCandidateGenerator.chapterFloor(context: bare),
            "a library with no tellings invented an opinion"
        )
    }

    /// ENTRY IS ARITHMETIC, NOT A NEW BAR: two kinds must both be able to
    /// clear the floor or there is nothing to discover.
    @Test
    func aPoolTooSmallForTwoKindsIsNeverAsked() {
        let built = footballGame(poses: 3, clips: 4)
        #expect(
            PostCandidateGenerator.kindPartitions(
                built.map(\.0), minimum: 4, context: context(built)
            ).isEmpty,
            "a seven-frame pool was asked for two four-frame kinds"
        )
    }

    // MARK: - 10. Ablation and shadow semantics

    /// THE SWITCH. `REPLAY_DISABLE=gen.kindSplit` returns `kindPartitions` to
    /// `[]` before it touches anything, and every call site is written so that
    /// `[]` reproduces today's behaviour byte for byte: the football pool
    /// mints its ordinary whole-pool tellings and not one `-kind` id.
    ///
    /// Both arms are real assertions, so the suite is a genuine ablation
    /// harness rather than a flag check: run it plain and the rule is on; run
    /// it under `REPLAY_DISABLE=gen.kindSplit` and it proves the silence.
    @Test
    func theRuleIsAblatable() {
        let built = footballGame(poses: 5, clips: 9)
        let cluster = ClusterCandidate(
            id: "day:2024-08-19",
            assetIDs: built.map(\.0.stableID),
            lens: .day,
            confidence: 0.9,
            features: ClusterFeatures(),
            cohesionScore: 0.8
        )
        let minted = PostCandidateGenerator.generate(
            cluster: cluster, context: context(built)
        ).map(\.clusterID)
        guard Self.splitEnabled else {
            #expect(
                partition(built).isEmpty,
                "the ablated rule still partitioned"
            )
            #expect(
                !minted.contains { $0.contains("-kind") },
                "the ablated rule still minted kinds: \(Set(minted))"
            )
            return
        }
        #expect(RuleSwitches.isDisabled("gen.kindSplit") == false)
        #expect(partition(built).count == 2)
        #expect(minted.contains { $0.contains("-kind") })
    }

    /// THE PACING CAP, WHICH MUST NOT CUT A PARTITION IN HALF.
    ///
    /// The owner's 2024-01-03 trip built exactly these nine units, and
    /// `prefix(8)` deleted `ch5-kind1` before it was ever drawn — so
    /// `withdrawHalfPartitions` did its job and took `ch5-kind0` too, and a cap
    /// meant to save ONE slot cost the trip TWO and handed the day back to its
    /// parent. Both arms are real: ablated, this is `prefix(cap)` character for
    /// character, which is the shape that lost the two posts.
    @Test
    func theTripPacingCapCutsAtAGroupBoundary() {
        let units = [
            "ch0-kind0", "ch0-kind1", "ch1", "ch2", "ch3",
            "ch4-kind0", "ch4-kind1", "ch5-kind0", "ch5-kind1",
        ].map { suffix in
            PostCandidateGenerator.KindMintUnit(
                suffix: suffix,
                seedDomain: "chapter",
                seedKey: suffix,
                assets: []
            )
        }
        let paced = PostCandidateGenerator.pacedUnits(
            units, cap: 8, cluster: "trip:2024-01-03"
        ).map(\.suffix)
        guard Self.wholePartitionPacingOn else {
            #expect(
                paced == Array(units.map(\.suffix).prefix(8)),
                "the ablated cap did not cut at eight: \(paced)"
            )
            return
        }
        #expect(
            paced == units.map(\.suffix),
            "the cap cut inside ch5's partition: \(paced)"
        )
        // THE PROMISE THE CAP ACTUALLY MAKES is kept: the overflow is one
        // group's kinds and nothing more. A cut that lands on a chapter
        // boundary takes exactly the cap, and a list under the cap is passed
        // through untouched.
        let chapterBoundary = ["ch0-kind0", "ch0-kind1", "ch1", "ch2"]
            .map {
                PostCandidateGenerator.KindMintUnit(
                    suffix: $0, seedDomain: "chapter", seedKey: $0, assets: []
                )
            }
        #expect(
            PostCandidateGenerator.pacedUnits(
                chapterBoundary, cap: 3, cluster: "trip:X"
            ).map(\.suffix) == ["ch0-kind0", "ch0-kind1", "ch1"]
        )
        #expect(
            PostCandidateGenerator.pacedUnits(
                chapterBoundary, cap: 8, cluster: "trip:X"
            ).count == 4
        )
    }

    /// THE DRAW FLOOR, which was punishing the bigger kind. A six-frame kind
    /// capped back to two died at `2 < 3` while the same two frames shipped
    /// from a three-frame chapter, because that chapter's `target` was 2 as
    /// well. Safe only because a thin kind cannot half-tell its occasion: the
    /// partition resolves to the parent, which is today's feed.
    ///
    /// WAVE G moved the small answer from 2 to `storyPairFloor` — a pair is
    /// not a story — and made the floor answer by archetype. The relief for a
    /// kind survives as relief: it still reads the SMALL answer rather than
    /// the ordinary shrunken one.
    @Test
    func aKindOfAPartitionMayFinishSmall() {
        let configuration = TuningConfiguration.default
        let ordinary = max(
            PostCandidateGenerator.smallestStory,
            min(configuration.minimumShrunkenStoryAssets, 6)
        )
        let small = PostCandidateGenerator.smallestStory
        // On the default profile the shrunken floor and the pair floor now
        // MEET at three, so this test can no longer see the relief as a
        // difference — it asserts both answers by name instead. Where a
        // profile sets a deeper shrunken floor the relief is visible again,
        // and the `>=` says which way it may lean.
        #expect(ordinary >= small)
        // A rich pool that is not a kind keeps the full shrunken floor, on or
        // off — this rule buys relief for exactly one class.
        #expect(
            PostCandidateGenerator.drawFloor(
                archetype: .montage,
                occasionIsSmall: false,
                clusterID: "trip:2024-01-03:story-ch5",
                configuration: configuration
            ) == ordinary
        )
        // And a genuinely small occasion always told small.
        #expect(
            PostCandidateGenerator.drawFloor(
                archetype: .montage,
                occasionIsSmall: true,
                clusterID: "day:2024-03-04",
                configuration: configuration
            ) == small
        )
        let kindFloor = PostCandidateGenerator.drawFloor(
            archetype: .montage,
            occasionIsSmall: false,
            clusterID: "trip:2024-01-03:story-ch5-kind1",
            configuration: configuration
        )
        #expect(
            kindFloor == (Self.kindDrawFloorOn ? small : ordinary),
            "the kind floor read \(kindFloor)"
        )
    }

    /// SCRAPS NEVER LEAD — the floor answers by archetype now (wave G, G4).
    /// A hero is one frame and a then-and-now IS a pair; every story shape
    /// starts at three, because two frames of one occasion is the near-dupe
    /// pair his brief calls the cardinal sin.
    @Test
    func theStoryFloorIsThreeAndTheComparisonFloorIsTwo() {
        let configuration = TuningConfiguration.default
        func floor(_ archetype: PostArchetype) -> Int {
            PostCandidateGenerator.drawFloor(
                archetype: archetype,
                occasionIsSmall: true,
                clusterID: "day:2024-03-04",
                configuration: configuration
            )
        }
        #expect(floor(.heroShot) == 1)
        #expect(floor(.thenAndNow) == 2)
        let story = RuleSwitches.isDisabled("gen.scrapsNeverLead")
            ? 2
            : PostCandidateGenerator.storyPairFloor
        #expect(floor(.montage) == story)
        #expect(floor(.photoDump) == story)
        #expect(floor(.tripRecap) == story)
        #expect(floor(.seasonRecap) == story)
    }

    /// PARENT XOR KINDS. When kinds mint, no whole-pool montage of the parent
    /// cluster survives — the same doctrine that already holds for chapters,
    /// working unchanged because a kind id carries `":story-ch"`. Heroes keep
    /// their taster lane.
    @Test
    func kindsShadowTheirParentAndHeroesRideAnyway() {
        func candidate(
            _ name: String,
            cluster clusterID: String,
            archetype: PostArchetype,
            frames: Int
        ) -> PostCandidate {
            PostCandidate(
                id: name,
                clusterID: clusterID,
                lens: .day,
                archetype: archetype,
                orderedAssetIDs: (0..<frames).map { "a\($0)" },
                cropHints: [:],
                captionInputs: CaptionInputs(
                    startDate: Self.epoch,
                    endDate: Self.epoch,
                    season: .summer,
                    labels: [],
                    assetCount: frames
                ),
                musicMood: MusicMoodVector(
                    energy: 0.5, valence: 0.5, warmth: 0.5, night: 0
                ),
                cohesionScore: 0.8,
                noveltySeed: 1
            )
        }
        let survivors = PostCandidateGenerator.suppressChapterShadows(
            [
                candidate(
                    "parent-montage", cluster: "day:2024-07-03",
                    archetype: .montage, frames: 12
                ),
                candidate(
                    "parent-hero", cluster: "day:2024-07-03",
                    archetype: .heroShot, frames: 1
                ),
                candidate(
                    "kind0", cluster: "day:2024-07-03:story-ch0-kind0",
                    archetype: .montage, frames: 4
                ),
                candidate(
                    "kind1", cluster: "day:2024-07-03:story-ch0-kind1",
                    archetype: .montage, frames: 8
                ),
            ],
            configuration: .default
        )
        let survivingIDs = Set(survivors.map(\.id))
        #expect(
            !survivingIDs.contains("parent-montage"),
            "the parent's whole-pool telling rode alongside its kinds"
        )
        #expect(
            survivingIDs.contains("parent-hero"),
            "the hero lost its taster lane"
        )
        #expect(survivingIDs == ["parent-hero", "kind0", "kind1"])
    }
}
