import Foundation
import Testing
@testable import ReplayCore

/// Kind split: within one occasion a post is one coherent kind of thing. A match
/// with four posed group photos and eight game videos is two posts. Kinds are
/// discovered clusters, never a typed taxonomy, and a uniform occasion stays one post.
///
/// Invariants checked here, on the same fixture geometry as `SubSceneChapterTests`
/// with `mediaType` and `duration` added: the intended cut happens, a uniform pool
/// never splits, one channel alone never cuts, nothing is below the floor, the result
/// partitions the pool exactly once, and the rule is ablatable.
@Suite(.serialized)
struct KindSplitTests {
    // MARK: - Fixtures

    private static let epoch = Date(timeIntervalSince1970: 1_720_000_000)

    /// Whether `gen.kindSplit` is on. `REPLAY_DISABLE` is read once per process, so tests
    /// that assert a split stand down under the ablation and `theRuleIsAblatable` asserts
    /// the silence. Tests that assert a refusal run both ways.
    private static let splitEnabled = !RuleSwitches.isDisabled("gen.kindSplit")

    /// Whether `gen.kindSittingGuard` is on. The one-sitting fixture asserts silence with
    /// it on and the split with it off.
    private static let sittingGuardEnabled =
        splitEnabled && !RuleSwitches.isDisabled("gen.kindSittingGuard")

    /// Whether `rank.kindsShipWholeOrNotAtAll` is on. Ablated, kinds replace their unit
    /// at generation, and the fixtures below assert that shape.
    private static let wholeOrParentOn =
        splitEnabled && !RuleSwitches.isDisabled("rank.kindsShipWholeOrNotAtAll")

    /// Two mint-stage rules about how kinds are drawn. Each is asserted both ways:
    /// ablated, it is the plain expression it replaces.
    private static let wholePartitionPacingOn =
        !RuleSwitches.isDisabled("gen.kindWholePartitionPacing")
    private static let kindDrawFloorOn =
        !RuleSwitches.isDisabled("gen.kindPartitionDrawFloor")

    /// A frame. `look` seeds an orthogonal component, so two frames of one scene are near
    /// each other and far from another scene's, as in the 768-dimensional embeddings.
    /// `faces` and `faceArea` drive the cast channel, `video` the form channel.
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
        // The jitter axis carries a magnitude as well as a slot. With a flat value every
        // within-cell pair is equally distant, `poolFence` sees `high == low`, and the look
        // channel says nothing. The scene axis still dominates.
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

    /// A football match: four posed group photos (three or more faces, scene A) among
    /// eight game videos (nobody in frame, scene B), inside two hours with no gap over
    /// four minutes. No temporal cutter can separate them.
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

    /// Two kinds with the right members. Form and cast both separate them, so the look
    /// channel is not needed.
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

    /// The same match with every pose taken first is the same two kinds.
    @Test(.enabled(if: KindSplitTests.splitEnabled))
    func theSameGameShotInBlocksFindsTheSameTwoKinds() {
        let scattered = ids(partition(footballGame(interleaved: true)))
        let blocked = ids(partition(footballGame(interleaved: false)))
        #expect(scattered.count == 2)
        #expect(scattered == blocked, "the clock changed the answer: \(blocked)")
    }

    /// The partition is exact: the harness's must-cluster gate is a coverage gate, so a
    /// splitter may not drop a frame.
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

    /// The id convention is `<cluster>:story-ch0-kind<j>` for the uncut pool, which lets
    /// the existing `:story-` handling apply without changes in ranking.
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
        // The uncut pool's parent carries `ch0` and the `:story-ch` marker, which
        // `suppressChapterShadows` reads. A bare cluster id would be suppressed by its own kinds.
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

    /// Fourteen photographs of one thing occupy one cell, so the split is refused.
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

    /// Fourteen clips of one thing are one thing.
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

    /// Two scene families with the same cast band occupy one cell, so the rule refuses
    /// before the look channel is consulted.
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

    /// Same cast and scene: one categorical vote and nothing to corroborate it.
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

    /// A couple and a crowd in the same scene and form: cast alone never cuts.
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

    /// Form does not decide membership, so cast is the only categorical channel. With no
    /// embeddings there is one vote and the rule stays silent: mid-scan, before any vector
    /// exists, a day is one telling.
    @Test(.enabled(if: KindSplitTests.splitEnabled))
    func theFootballGameWaitsForVectors() {
        let kinds = partition(footballGame(vectored: false))
        #expect(
            kinds.isEmpty,
            "cast alone cut an unvectored pool: \(kinds.map(\.count))"
        )
        // With the vectors present the same frames split.
        #expect(partition(footballGame()).count == 2)
    }

    /// Mid-scan much of a pool may be unscored, and a partition drawn over the scored
    /// minority would be a claim about frames nobody has looked at.
    @Test
    func aMostlyUnscoredPoolRefusesToPartition() {
        var built = footballGame(poses: 4, clips: 8)
        // Strip signals from 60% of the frames — cast falls silent on them.
        for index in built.indices where index % 5 < 3 {
            built[index] = (built[index].0, nil)
        }
        #expect(partition(built).isEmpty, "R1 did not fire")
    }

    /// Clips with no signals cannot vote or found a kind. They join the kind their
    /// embeddings look most like, else the largest.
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

    /// A below-floor kind's frames move to the nearest kind, and with one kind left the
    /// day ships whole.
    @Test
    func aBelowFloorKindFoldsBackAndTheDayShipsWhole() {
        let built = footballGame(poses: 2, clips: 10)
        #expect(partition(built, minimum: 3).isEmpty, "a 2-frame kind stood alone")
    }

    /// At a floor of three a three-pose kind stands.
    @Test(.enabled(if: KindSplitTests.splitEnabled))
    func aKindExactlyAtTheFloorStands() {
        let built = footballGame(poses: 3, clips: 9)
        let kinds = partition(built, minimum: 3)
        #expect(kinds.count == 2, "the floor swallowed a legal kind: \(kinds.map(\.count))")
        #expect(kinds.allSatisfy { $0.count >= 3 })
    }

    // MARK: - 6. The mountain rule

    /// Near-identical shots never land in two posts, whatever their cast bands say.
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

    /// One continuous session of twenty-three clips. A friend wandering in and out of
    /// frame flips the cast band, and near-duplicates leave the Tukey fence close to zero,
    /// so cross-cell pairs read as outliers. The clock shows both cells occupy the same
    /// sitting, so the pair folds.
    private func hoodieDay() -> [(AssetRecord, VisionSignals?)] {
        var built: [(AssetRecord, VisionSignals?)] = []
        for index in 0..<23 {
            // The friend wanders in and out, so the cast band flaps within one run of clips.
            let peopled = index.isMultiple(of: 3)
            built.append(
                frame(
                    "hoodie-\(index)",
                    // Seventy seconds apart, inside the sitting gap from first clip to last.
                    minute: Double(index) * 70 / 60,
                    scene: peopled ? 1.9 : 0.2,
                    // Near-duplicates inside each cell (one shared jitter) put the Tukey fence at nothing,
                    // so every cross-cell pair reads as an outlier. Two frames keep their own jitter to give
                    // `poolFence` the spread it requires.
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

    /// The guard is about the clock: the same frames spread so each cell keeps to its own
    /// sittings still split.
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
            // A break, so the two cells do not share sittings.
            minute += 10
        }
        let kinds = partition(built)
        #expect(kinds.count == 2, "sitting-disjoint cells folded: \(kinds.map(\.count))")
    }

    /// Poses against action must still split. That cut is carried by form votes, and the
    /// guard ignores pairs that differ in form, since a match's poses and clips are seconds apart.
    @Test(.enabled(if: KindSplitTests.splitEnabled))
    func theFootballGameSplitsInsideOneSitting() {
        // Every frame is within the sitting gap of the next.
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

    /// Under `gen.kindSittingGuard` the one-sitting fixture splits again.
    @Test(.enabled(if: KindSplitTests.splitEnabled))
    func theSittingGuardIsAblatable() {
        let sizes = partition(hoodieDay()).map(\.count)
        guard Self.sittingGuardEnabled else {
            // With the guard off, the session is cut into two posts.
            #expect(sizes.count == 2, "the ablated guard still folded: \(sizes)")
            return
        }
        #expect(sizes.isEmpty, "the guard let one sitting split: \(sizes)")
    }

    // MARK: - 7. Chapters first, kinds within

    /// A night with three beats, the third of two kinds, offers two chapters, the third
    /// chapter's two kinds, and the third chapter itself as the fallback when the partition
    /// cannot ship whole. The five are siblings, which is how more than three same-day
    /// tellings can exist. Parent and kinds are the same frames, so asset-use limits let one
    /// shape through and `resolveKindPartitions` picks it.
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
        // The parent's id is the group id both kinds answer, so ranking needs no side table.
        // Ablated, there is no parent.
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

    /// A beat that occupies one cell stays one telling.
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

    /// Three beats separated by pauses. The last is optionally two things at once: crowd
    /// clips and posed friends, interleaved.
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

    /// Dictionaries are read through sorted keys and there is no RNG, so input order does
    /// not change the answer.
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

    /// The floor is the lower quartile of tellable event sizes (not the median that
    /// `chapterFloor` reads), clamped to `[2, chapterFloor]`, since a kind is often one
    /// capture event's worth.
    @Test
    func theKindFloorIsTheRollsQuartileNotItsMedian() {
        // Sizes 3,3,3,4,5,5,7,9,12,14: p25 = 3, p50 = 5.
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
        // A library too small to have an opinion gets the high floor.
        let bare = context(footballGame())
        #expect(
            PostCandidateGenerator.kindFloor(context: bare)
                == PostCandidateGenerator.chapterFloor(context: bare),
            "a library with no tellings invented an opinion"
        )
    }

    /// Two kinds must both be able to clear the floor.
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

    /// `REPLAY_DISABLE=gen.kindSplit` makes `kindPartitions` return `[]`, and every call
    /// site treats that as no split. Both arms are asserted.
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

    /// The pacing cap must not cut a partition in half: `prefix(cap)` that drops one kind
    /// makes `withdrawHalfPartitions` drop its sibling too, losing two posts to save one
    /// slot. Ablated, the cap is exactly `prefix(cap)`.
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
        // The overflow is at most one group's kinds. A cut on a chapter boundary takes exactly
        // the cap, and a list under the cap is untouched.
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

    /// The draw floor must not punish a large kind: a thin kind cannot half-tell its
    /// occasion, because the partition resolves to the parent. A kind reads the small floor,
    /// and the floor depends on the archetype, since a pair is not a story.
    @Test
    func aKindOfAPartitionMayFinishSmall() {
        let configuration = TuningConfiguration.default
        let ordinary = max(
            PostCandidateGenerator.smallestStory,
            min(configuration.minimumShrunkenStoryAssets, 6)
        )
        let small = PostCandidateGenerator.smallestStory
        // On the default profile the shrunken floor and the pair floor are both three, so both
        // answers are asserted by name. A profile with a deeper shrunken floor shows the relief.
        #expect(ordinary >= small)
        // A rich pool that is not a kind keeps the full shrunken floor.
        #expect(
            PostCandidateGenerator.drawFloor(
                archetype: .montage,
                occasionIsSmall: false,
                clusterID: "trip:2024-01-03:story-ch5",
                configuration: configuration
            ) == ordinary
        )
        // A small occasion is told small.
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

    /// The floor depends on the archetype: a hero is one frame and a then-and-now is a pair,
    /// while story shapes start at three.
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

    /// No whole-pool montage of the parent survives beside its kinds, as with chapters,
    /// because a kind id contains `:story-ch`. Heroes keep their own lane.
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
