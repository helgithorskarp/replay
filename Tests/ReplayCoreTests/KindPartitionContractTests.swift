import Foundation
import Testing

@testable import ReplayCore

/// WHOLE OR PARENT — the shipping contract for a partitioned occasion.
///
/// Kind-split's first cut let kinds REPLACE their unit at generation, so the
/// parent was deleted before anyone knew whether the partition could ship. It
/// often could not: kinds die downstream like any candidate, and on lib300 an
/// occasion lost its telling outright (32 posts became 31, twenty-eight slots
/// churned, zero kind posts shipped). On the owner's own roll six of nine kind
/// occasions shipped HALF their partition.
///
/// The law, asserted here in all three of its outcomes: per partition group
/// the feed ships the COMPLETE partition XOR the parent — never a mix, never a
/// half — and partial survival resolves back to the parent.
@Suite(.serialized)
struct KindPartitionContractTests {
    private static let contractOn =
        !RuleSwitches.isDisabled("rank.kindsShipWholeOrNotAtAll")

    // MARK: - The id convention the whole contract hangs on

    @Test
    func aKindAnswersItsParentsId() {
        #expect(
            RankingPolicy.kindPartitionGroup("trip:2023-08-26:story-ch1-kind0")
                == "trip:2023-08-26:story-ch1"
        )
        #expect(
            RankingPolicy.kindPartitionGroup("day:2020-05-18:story-ch0-kind11")
                == "day:2020-05-18:story-ch0"
        )
        // A chapter is not a kind, and neither is a plain cluster or a
        // cohesion sub-story.
        #expect(RankingPolicy.kindPartitionGroup("trip:2023-08-26:story-ch1") == nil)
        #expect(RankingPolicy.kindPartitionGroup("day:2020-05-18") == nil)
        #expect(RankingPolicy.kindPartitionGroup("outing:e1:story-a") == nil)
        // Two kinds of one group answer the same id, and every kind is a
        // sibling of its own parent under the existing convention.
        #expect(
            RankingPolicy.areStorySiblings(
                "trip:X:story-ch1", "trip:X:story-ch1-kind0"
            )
        )
    }

    // MARK: - The ledger

    @Test
    func theLedgerFindsTheKindsTheParentAndEveryFramesOwner() throws {
        let assets = (0..<8).map { kpAsset("f\($0)", kpDate(2024, 3, 4, 12)
            .addingTimeInterval(Double($0) * 60)) }
        let cluster = kpCluster("day:2024-03-04", assets)
        let prepared = try PostMaterializer.prepare(
            candidates: [
                kpCandidate(
                    "kind0", cluster: "day:2024-03-04:story-ch0-kind0",
                    assets: Array(assets[0..<4])
                ),
                kpCandidate(
                    "kind1", cluster: "day:2024-03-04:story-ch0-kind1",
                    assets: Array(assets[4..<8])
                ),
                kpCandidate(
                    "parent", cluster: "day:2024-03-04:story-ch0", assets: assets
                ),
                kpCandidate("stranger", cluster: "outing:elsewhere", assets: assets),
            ],
            tracks: [kpTrack()]
        )
        _ = cluster
        let ledger = KindPartitionLedger(prepared: prepared)
        guard Self.contractOn else {
            #expect(ledger.isEmpty, "the ablated ledger still saw partitions")
            return
        }
        #expect(ledger.kindsByGroup.keys.sorted() == ["day:2024-03-04:story-ch0"])
        #expect(ledger.kindsByGroup["day:2024-03-04:story-ch0"]?.count == 2)
        #expect(ledger.parentByGroup["day:2024-03-04:story-ch0"] == 2)
        #expect(ledger.parentIndices == [2])
        // MOVE-ATOMICITY, asked frame by frame. A frame of kind0 may not join
        // kind1 whoever is currently holding it — the Old Trafford scramble
        // arrived through a FOREIGN lens' fold, not through a sibling.
        #expect(
            ledger.crossesAKindBoundary(
                assetID: "f0", host: 1, prepared: prepared
            ),
            "kind1 was allowed to take a frame minted into kind0"
        )
        #expect(
            !ledger.crossesAKindBoundary(
                assetID: "f0", host: 0, prepared: prepared
            ),
            "a kind was refused one of its own frames"
        )
        // A frame belonging to no kind of this group is nobody's business.
        #expect(
            !ledger.crossesAKindBoundary(
                assetID: "unknown", host: 1, prepared: prepared
            )
        )
        // And a post that is not a kind at all is never guarded: the rule is
        // about the boundary between siblings, not about kinds being generous.
        #expect(
            !ledger.crossesAKindBoundary(
                assetID: "f0", host: 3, prepared: prepared
            )
        )
    }

    /// THE CROSS-PASS HOLE, at the ledger.
    ///
    /// `M2Pipeline` subtracts every retained id from `prepared` before ranking,
    /// so on the pass after a parent shipped, the parent is not a candidate at
    /// all: `parentByGroup` comes back empty and the contract used to read that
    /// as "generation minted no parent" and stand down. The reader's queue is
    /// the other half of the feed, so the ledger reads it too.
    @Test
    func theLedgerSeesAParentTheReaderIsAlreadyHolding() throws {
        let assets = (0..<8).map { kpAsset("f\($0)", kpDate(2024, 3, 4, 12)
            .addingTimeInterval(Double($0) * 60)) }
        // The candidates of a SECOND pass: the kinds, and no parent, because
        // the parent is in the queue and was filtered out upstream.
        let prepared = try PostMaterializer.prepare(
            candidates: [
                kpCandidate(
                    "kind0", cluster: "day:2024-03-04:story-ch0-kind0",
                    assets: Array(assets[0..<4])
                ),
                kpCandidate(
                    "kind1", cluster: "day:2024-03-04:story-ch0-kind1",
                    assets: Array(assets[4..<8])
                ),
            ],
            tracks: [kpTrack()]
        )
        let ledger = KindPartitionLedger(
            prepared: prepared,
            retained: [
                kpQueued("queued-parent", cluster: "day:2024-03-04:story-ch0"),
                kpQueued("queued-stranger", cluster: "outing:elsewhere"),
            ]
        )
        guard Self.contractOn else {
            #expect(ledger.retainedParentGroups.isEmpty)
            return
        }
        #expect(ledger.parentByGroup.isEmpty, "there is no parent in this pass")
        #expect(
            ledger.retainedParentGroups == ["day:2024-03-04:story-ch0"],
            "the queued parent was invisible: \(ledger.retainedParentGroups)"
        )
        // THE RENAME THE WALL WRITES. A retained parent that swallowed a
        // foreign frame is `occasion:<id>:folded`, and the owner's own queued
        // parent wore exactly that suffix — a raw-id match would miss the very
        // posts this was measured on.
        let folded = KindPartitionLedger(
            prepared: prepared,
            retained: [
                kpQueued(
                    "queued-folded",
                    cluster: "occasion:day:2024-03-04:story-ch0:folded"
                )
            ]
        )
        #expect(folded.retainedParentGroups == ["day:2024-03-04:story-ch0"])
        // And a queue holding a KIND is not a queue holding a parent: the
        // group is only closed by the whole telling.
        let kindOnly = KindPartitionLedger(
            prepared: prepared,
            retained: [
                kpQueued(
                    "queued-kind", cluster: "day:2024-03-04:story-ch0-kind0"
                )
            ]
        )
        #expect(kindOnly.retainedParentGroups.isEmpty)
    }

    /// THE DEFECT ITSELF, end to end: on his phone `#114` was a lone
    /// `story-ch1-kind0` sitting ten slots under `#101`, the whole telling of
    /// the same trip day, and every rerun of the session re-shipped the pair.
    /// A kind whose parent the reader is already holding is refused at
    /// candidacy — it can only ever be a second telling of frames on screen.
    @Test(.enabled(if: KindPartitionContractTests.contractOn))
    func aKindIsRefusedBesideTheParentTheReaderIsHolding() throws {
        let (feed, queued) = try kpRankBesideAQueuedParent()
        #expect(!queued.isEmpty, "the fixture never queued a parent at all")
        let clusters = kpOccasionPosts(feed)
        #expect(
            !clusters.contains { RankingPolicy.isKindTelling($0) },
            "a half shipped beside the parent in the queue: \(clusters)"
        )
        // Attributed, not merely absent: the asset-use limits could refuse
        // these frames for their own reasons, and a test that cannot tell the
        // two apart is not evidence for this rule.
        for candidate in ["day:kind0", "day:kind1"] {
            let reasons = feed.explanations
                .first { $0.candidateID == candidate }?.rejectedReasons ?? []
            #expect(
                reasons.contains("parent-telling-already-in-queue"),
                "\(candidate) was not refused for its queued parent: \(reasons)"
            )
        }
        kpExpectNoScramble(feed)
    }

    // MARK: - The queue that was built before the law

    /// The contract cannot re-rank a settled queue, so the pass that makes a
    /// retained queue legal again carries the law: parent and half together,
    /// the half goes.
    @Test(.enabled(if: KindPartitionContractTests.contractOn))
    func theQueueRepairTakesTheHalfAndLeavesTheWholeTelling() {
        let queue = [
            kpQueued("parent", cluster: "day:2024-03-04:story-ch0"),
            kpQueued("kind0", cluster: "day:2024-03-04:story-ch0-kind0"),
            kpQueued("other", cluster: "outing:elsewhere"),
        ]
        let dropped = ReplayPipeline.kindPartitionRepairs(queue, protectedIDs: [])
        #expect(dropped == ["kind0"], "the repair took \(dropped.sorted())")
        // SELF-EXTINGUISHING. A repair that fires every run is a post moving
        // under the reader's thumb every run, and this pass runs three times
        // per assembly.
        let repaired = queue.filter { !dropped.contains($0.id) }
        #expect(
            ReplayPipeline.kindPartitionRepairs(repaired, protectedIDs: []).isEmpty,
            "the repair fired twice on its own output"
        )
        // A complete partition with no parent in the queue is the legal state
        // the contract wants, and nothing touches it.
        let wholePartition = [
            kpQueued("kind0", cluster: "day:2024-03-04:story-ch0-kind0"),
            kpQueued("kind1", cluster: "day:2024-03-04:story-ch0-kind1"),
        ]
        #expect(
            ReplayPipeline.kindPartitionRepairs(wholePartition, protectedIDs: [])
                .isEmpty
        )
    }

    /// WHAT THE READER HAS SEEN WINS — the era, not the shape. Removing a post
    /// somebody has looked at is not a repair, so a seen half beside an unseen
    /// parent takes the PARENT out instead; a tie goes back to the parent,
    /// which tells the whole occasion.
    @Test(.enabled(if: KindPartitionContractTests.contractOn))
    func theQueueRepairSparesWhatTheReaderHasSeen() {
        let queue = [
            kpQueued("parent", cluster: "day:2024-03-04:story-ch0"),
            kpQueued("kind0", cluster: "day:2024-03-04:story-ch0-kind0"),
        ]
        #expect(
            ReplayPipeline.kindPartitionRepairs(queue, protectedIDs: ["kind0"])
                == ["parent"],
            "a post the reader had read was repaired away"
        )
        #expect(
            ReplayPipeline.kindPartitionRepairs(queue, protectedIDs: ["parent"])
                == ["kind0"]
        )
        #expect(
            ReplayPipeline.kindPartitionRepairs(
                queue, protectedIDs: ["parent", "kind0"]
            ) == ["kind0"],
            "both seen is a tie, and a tie belongs to the whole telling"
        )
        // The folded rename again, where the defect was actually measured.
        let folded = [
            kpQueued(
                "parent", cluster: "occasion:day:2024-03-04:story-ch0:folded"
            ),
            kpQueued("kind0", cluster: "day:2024-03-04:story-ch0-kind0"),
        ]
        #expect(
            ReplayPipeline.kindPartitionRepairs(folded, protectedIDs: []) == ["kind0"]
        )
    }

    // MARK: - The three outcomes

    /// COMPLETE. Nothing stands in the partition's way, so it ships whole and
    /// the parent — the same frames, and therefore refused by the ranker's own
    /// asset-use limits even if the hold ever let it through — stays behind.
    @Test(.enabled(if: KindPartitionContractTests.contractOn))
    func aPartitionThatCanShipWholeShipsWholeAndTheParentStandsDown() throws {
        let feed = try kpRank(rival: nil)
        let clusters = kpOccasionPosts(feed)
        #expect(
            Set(clusters) == [
                "day:2024-03-04:story-ch0-kind0",
                "day:2024-03-04:story-ch0-kind1",
            ],
            "expected the whole partition and nothing else, got \(clusters)"
        )
        kpExpectNoScramble(feed)
    }

    /// HALF. A rival telling spends one kind's frames, that kind dies, and the
    /// feed is left holding one half of a discovered partition — six of nine
    /// kind occasions on the owner's roll. The survivor hands its slot back to
    /// the whole telling, which carries the same occasion.
    @Test(.enabled(if: KindPartitionContractTests.contractOn))
    func halfAPartitionResolvesBackToTheParent() throws {
        let feed = try kpRank(rival: 0..<4)
        let clusters = kpOccasionPosts(feed)
        #expect(
            !clusters.contains { RankingPolicy.isKindTelling($0) },
            "half a partition shipped: \(clusters)"
        )
        #expect(
            clusters.contains("day:2024-03-04:story-ch0"),
            "the occasion lost its telling instead of resolving: \(clusters)"
        )
        // The parent arrives trimmed to what the feed does not already show —
        // the rival's frames stay the rival's — so nothing is shown twice.
        let parent = feed.posts.first {
            $0.provenance.clusterID == "day:2024-03-04:story-ch0"
        }
        #expect(parent?.orderedAssetIDs.contains("f0") == false)
        #expect(parent?.orderedAssetIDs.count == 4)
        kpExpectNoScramble(feed)
    }

    /// NONE — the lib300 shape, and the failure that made this contract
    /// necessary. A rival spends two frames of each kind: each four-frame kind
    /// is left under the shrunken-story floor and refused whole, while the
    /// eight-frame parent shrinks to four and still stands. Before this, the
    /// occasion simply vanished from the feed.
    @Test(.enabled(if: KindPartitionContractTests.contractOn))
    func anOccasionWhosePartitionCannotShipIsStillTold() throws {
        let feed = try kpRank(rival: nil, rivalFrames: ["f0", "f1", "f4", "f5"])
        let clusters = kpOccasionPosts(feed)
        #expect(
            !clusters.contains { RankingPolicy.isKindTelling($0) },
            "a kind shipped under the floor: \(clusters)"
        )
        #expect(
            clusters.contains("day:2024-03-04:story-ch0"),
            "the occasion lost its telling entirely (the lib300 defect): \(clusters)"
        )
        kpExpectNoScramble(feed)
    }

    /// THE SWITCH. `REPLAY_DISABLE=rank.kindsShipWholeOrNotAtAll` returns the
    /// pipeline to replace-and-hope: no parent is minted, the ledger is empty,
    /// and every guard it feeds is inert.
    @Test
    func theContractIsAblatable() throws {
        let built = (0..<8).map { kpAsset("f\($0)", kpDate(2024, 3, 4, 12)
            .addingTimeInterval(Double($0) * 60)) }
        let prepared = try PostMaterializer.prepare(
            candidates: [
                kpCandidate(
                    "kind0", cluster: "day:2024-03-04:story-ch0-kind0",
                    assets: Array(built[0..<4])
                ),
                kpCandidate(
                    "kind1", cluster: "day:2024-03-04:story-ch0-kind1",
                    assets: Array(built[4..<8])
                ),
                kpCandidate(
                    "parent", cluster: "day:2024-03-04:story-ch0", assets: built
                ),
            ],
            tracks: [kpTrack()]
        )
        let ledger = KindPartitionLedger(prepared: prepared)
        #expect(ledger.isEmpty == !Self.contractOn)
        #expect(
            ledger.crossesAKindBoundary(
                assetID: "f0", host: 1, prepared: prepared
            ) == Self.contractOn
        )
    }

    // MARK: - Fixture

    /// One day, eight frames, cut into two kinds of four with the parent
    /// minted beside them — and, optionally, a RIVAL telling of those frames
    /// already standing in the reader's queue.
    ///
    /// The rival is RETAINED rather than competing, which is how a kind dies
    /// on a real roll and also the only honest way to stage it: a rival in the
    /// same pass is a telling of the same occasion, so the budget wall folds
    /// whatever survives into it and there is nothing left for the contract to
    /// be tested on. Frames the reader has already been shown are simply spent
    /// — `duplicate-media-recipe` and `feed-asset-use-limit`, exactly the two
    /// refusals the kinds died of on the owner's roll.
    private func kpRank(
        rival: Range<Int>?,
        rivalFrames: [String]? = nil
    ) throws -> RankingResult {
        let world = kpWorld()
        let candidates = [
            kpCandidate(
                "day:kind0", cluster: "day:2024-03-04:story-ch0-kind0",
                assets: Array(world.assets[0..<4])
            ),
            kpCandidate(
                "day:kind1", cluster: "day:2024-03-04:story-ch0-kind1",
                assets: Array(world.assets[4..<8])
            ),
            kpCandidate(
                "day:parent", cluster: "day:2024-03-04:story-ch0",
                assets: world.assets
            ),
        ] + world.filler
        var feedState = FeedState()
        let rivalIDs = rivalFrames ?? rival.map { range in range.map { "f\($0)" } }
        if let rivalIDs {
            let members = world.assets.filter { rivalIDs.contains($0.stableID) }
            let earlier = FeedRanker.rank(
                try PostMaterializer.prepare(
                    candidates: [
                        kpCandidate(
                            "aaa:rival", cluster: "outing:rival", assets: members
                        )
                    ],
                    tracks: [kpTrack()]
                ),
                context: world.context(FeedState())
            )
            feedState.queue = earlier.posts
        }
        return FeedRanker.rank(
            try PostMaterializer.prepare(
                candidates: candidates, tracks: [kpTrack()]
            ),
            context: world.context(feedState)
        )
    }

    /// THE TWO-PASS SHAPE THE PIPELINE ACTUALLY RUNS, which is where the
    /// contract had its hole. The parent shipped on an earlier pass and sits
    /// in the reader's queue; this pass is handed the kinds with the parent
    /// subtracted from the candidate list, exactly as `M2Pipeline` subtracts
    /// every retained id (`alreadyQueued`) before ranking sees it.
    ///
    /// Returns the queue as well, so a test can prove the fixture staged what
    /// it claims rather than passing on an empty queue.
    private func kpRankBesideAQueuedParent() throws -> (RankingResult, [PostSpec]) {
        let world = kpWorld()
        let earlier = FeedRanker.rank(
            try PostMaterializer.prepare(
                candidates: [
                    kpCandidate(
                        "day:parent", cluster: "day:2024-03-04:story-ch0",
                        assets: world.assets
                    )
                ],
                tracks: [kpTrack()]
            ),
            context: world.context(FeedState())
        )
        var feedState = FeedState()
        feedState.queue = earlier.posts
        let candidates = [
            kpCandidate(
                "day:kind0", cluster: "day:2024-03-04:story-ch0-kind0",
                assets: Array(world.assets[0..<4])
            ),
            kpCandidate(
                "day:kind1", cluster: "day:2024-03-04:story-ch0-kind1",
                assets: Array(world.assets[4..<8])
            ),
        ] + world.filler
        let feed = FeedRanker.rank(
            try PostMaterializer.prepare(
                candidates: candidates, tracks: [kpTrack()]
            ),
            context: world.context(feedState)
        )
        return (feed, earlier.posts)
    }

    /// The world every fixture here ranks in.
    private struct KPWorld {
        var assets: [AssetRecord]
        var everything: [AssetRecord]
        var clusters: [ClusterCandidate]
        var filler: [PostCandidate]
        var signals: [String: VisionSignals]
        var configuration: TuningConfiguration

        func context(_ feedState: FeedState) -> RankingContext {
            RankingContext(
                assets: everything,
                signals: signals,
                clusters: clusters + [kpCluster("outing:rival", assets)],
                feedState: feedState,
                referenceDate: kpDate(2026, 1, 1),
                configuration: configuration
            )
        }
    }

    /// One day, eight frames — plus FILLER, so the feed has somewhere else to
    /// go. The selector stops the moment nothing can be placed at the current
    /// slot, and adjacency is POSITIONAL: a toy feed of one occasion stalls on
    /// it and would let this suite mistake "the loop ran out" for "the
    /// contract refused". Four unrelated months break that.
    private func kpWorld() -> KPWorld {
        let day = kpDate(2024, 3, 4, 12)
        let assets = (0..<8).map {
            kpAsset("f\($0)", day.addingTimeInterval(Double($0) * 600))
        }
        var fillerAssets: [AssetRecord] = []
        var clusters: [ClusterCandidate] = [kpCluster("day:2024-03-04", assets)]
        var filler: [PostCandidate] = []
        for month in 0..<4 {
            let start = kpDate(2025, 2 + month, 9, 11)
            let members = (0..<4).map {
                kpAsset(
                    "m\(month)-\($0)", start.addingTimeInterval(Double($0) * 600)
                )
            }
            fillerAssets.append(contentsOf: members)
            clusters.append(kpCluster("day:filler-\(month)", members))
            filler.append(
                kpCandidate(
                    "zzz:filler-\(month)",
                    cluster: "day:filler-\(month)",
                    assets: members
                )
            )
        }
        let everything = assets + fillerAssets
        var configuration = TuningConfiguration.default
        configuration.openingCount = 0
        configuration.maximumFeedPosts = 40
        // The two POSITIONAL cooldowns are measured in slots, and this fixture
        // is shorter than either window — every candidate of the occasion
        // under test would sit inside it forever and the suite would be
        // reading the cooldown rather than the contract. Off here; the
        // gauntlet measures them at feed scale.
        configuration.assetCooldownPositions = 0
        configuration.semanticEventCooldownPositions = 0
        return KPWorld(
            assets: assets,
            everything: everything,
            clusters: clusters,
            filler: filler,
            signals: Dictionary(uniqueKeysWithValues: everything.map {
                ($0.stableID, kpSignal($0.stableID))
            }),
            configuration: configuration
        )
    }

    /// Just the posts that tell the occasion under test — the filler months
    /// exist to keep the selector moving and are never the subject.
    private func kpOccasionPosts(_ feed: RankingResult) -> [String] {
        feed.posts.map(\.provenance.clusterID)
            .filter { $0.contains("2024-03-04") }
    }

    /// THE INVARIANT, said of every feed this suite builds: no shipped post
    /// holds a frame minted into a different kind of its own partition group.
    /// This is the Old Trafford defect stated as a property — `[9 posed, 5
    /// action]` shipping as `[3, 11]` fails it — and it costs nothing to
    /// assert everywhere.
    private func kpExpectNoScramble(_ feed: RankingResult) {
        var ownerOfFrame: [String: [String: String]] = [:]
        for post in feed.posts {
            guard let group = RankingPolicy
                .kindPartitionGroup(post.provenance.clusterID) else { continue }
            for id in post.orderedAssetIDs {
                if let owner = ownerOfFrame[group]?[id] {
                    #expect(
                        owner == post.provenance.clusterID,
                        "frame \(id) shipped in two kinds of \(group)"
                    )
                } else {
                    ownerOfFrame[group, default: [:]][id] =
                        post.provenance.clusterID
                }
            }
        }
    }
}

private func kpDate(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 12) -> Date {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .gmt
    return calendar.date(
        from: DateComponents(year: year, month: month, day: day, hour: hour)
    )!
}

private func kpAsset(_ id: String, _ date: Date) -> AssetRecord {
    var asset = AssetRecord(stableID: id, creationDate: date)
    asset.pixelWidth = 3024
    asset.pixelHeight = 4032
    asset.hasCameraMetadata = true
    return asset
}

/// Vectors far apart in every direction, so nothing here is refused as a
/// near-duplicate and the contract is the only rule under test.
///
/// Seeded from `stableSeed` and NOT from `hashValue`: Swift's hashing is
/// per-process randomized, which made this fixture's near-duplicate verdicts
/// differ between a filtered run and a full one — a test that passes alone and
/// fails in the suite is worse than no test.
private func kpSignal(_ id: String) -> VisionSignals {
    var vector = [Double](repeating: 0, count: 32)
    let slot = Int(ReplayMath.stableSeed(id) % 30)
    vector[slot] = 1.0
    vector[(slot + 7) % 30 + 1] = 0.6
    return VisionSignals(
        assetID: id,
        aestheticScore: 0.8,
        sceneLabels: [SceneLabel("outdoor", confidence: 0.85)],
        featureVector: vector
    )
}

private func kpCluster(_ id: String, _ assets: [AssetRecord]) -> ClusterCandidate {
    ClusterCandidate(
        id: id,
        assetIDs: assets.map(\.stableID),
        lens: .day,
        confidence: 0.9,
        features: ClusterFeatures(),
        cohesionScore: 0.9
    )
}

private func kpCandidate(
    _ id: String,
    cluster: String,
    assets: [AssetRecord]
) -> PostCandidate {
    PostCandidate(
        id: id,
        clusterID: cluster,
        lens: .day,
        archetype: .montage,
        orderedAssetIDs: assets.map(\.stableID),
        cropHints: Dictionary(
            uniqueKeysWithValues: assets.map {
                ($0.stableID, CropHint(frame: .fullBleed9x16))
            }
        ),
        captionInputs: CaptionInputs(
            startDate: assets.map(\.creationDate).min() ?? Date(),
            endDate: assets.map(\.creationDate).max() ?? Date(),
            season: .spring,
            labels: ["outdoor"],
            assetCount: assets.count
        ),
        musicMood: MusicMoodVector(energy: 0.5, valence: 0.5, warmth: 0.5, night: 0),
        cohesionScore: 0.9,
        noveltySeed: ReplayMath.stableSeed(id)
    )
}

/// A post the reader is already holding. Only the two fields the contract
/// reads off a queue are meaningful — its id and the cluster it tells.
private func kpQueued(_ id: String, cluster: String) -> PostSpec {
    PostSpec(
        id: id,
        archetype: .montage,
        orderedAssetIDs: ["\(id)-a", "\(id)-b"],
        cropRects: [:],
        headline: "queued",
        subhead: "",
        trackID: "partition-track",
        seed: ReplayMath.stableSeed(id),
        provenance: PostProvenance(
            lens: .day, clusterID: cluster, candidateID: id
        ),
        cohesionScore: 0.9
    )
}

private func kpTrack() -> MusicTrack {
    MusicTrack(
        id: "partition-track",
        filename: "partition.m4a",
        moodTags: ["warm"],
        bpm: 100,
        energy: 0.5,
        valence: 0.5,
        loopable: true,
        license: "generated"
    )
}
