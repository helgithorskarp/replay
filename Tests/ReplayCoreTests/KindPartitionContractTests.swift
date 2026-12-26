import Foundation
import Testing

@testable import ReplayCore

/// Whole or parent: the shipping contract for a partitioned occasion.
///
/// Kinds die downstream like any candidate, so a partition that replaced its parent
/// could lose the occasion or ship half of it. Per partition group the feed ships the
/// complete partition or the parent, never a mix, and partial survival resolves to the parent.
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
        // A frame of kind0 may not join kind1 whoever currently holds it, including through a
        // fold from another lens.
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

    /// `M2Pipeline` subtracts retained ids from `prepared` before ranking, so on a later
    /// pass a queued parent is not a candidate. The ledger reads the queue too.
    @Test
    func theLedgerSeesAParentTheReaderIsAlreadyHolding() throws {
        let assets = (0..<8).map { kpAsset("f\($0)", kpDate(2024, 3, 4, 12)
            .addingTimeInterval(Double($0) * 60)) }
        // A second pass: the kinds and no parent, which is filtered out because it is queued.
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
        // A retained parent that swallowed a foreign frame is `occasion:<id>:folded`, which a
        // raw id match would miss.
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
        // A queued kind does not close the group; only the whole telling does.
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

    /// A kind whose parent the reader already holds is refused at candidacy: it can only
    /// be a second telling of frames on screen.
    @Test(.enabled(if: KindPartitionContractTests.contractOn))
    func aKindIsRefusedBesideTheParentTheReaderIsHolding() throws {
        let (feed, queued) = try kpRankBesideAQueuedParent()
        #expect(!queued.isEmpty, "the fixture never queued a parent at all")
        let clusters = kpOccasionPosts(feed)
        #expect(
            !clusters.contains { RankingPolicy.isKindTelling($0) },
            "a half shipped beside the parent in the queue: \(clusters)"
        )
        // Attributed, not merely absent: asset-use limits could refuse these frames too.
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

    /// The contract cannot re-rank a settled queue, so the pass that makes a retained queue
    /// legal again applies it: with a parent and one half together, the half goes.
    @Test(.enabled(if: KindPartitionContractTests.contractOn))
    func theQueueRepairTakesTheHalfAndLeavesTheWholeTelling() {
        let queue = [
            kpQueued("parent", cluster: "day:2024-03-04:story-ch0"),
            kpQueued("kind0", cluster: "day:2024-03-04:story-ch0-kind0"),
            kpQueued("other", cluster: "outing:elsewhere"),
        ]
        let dropped = ReplayPipeline.kindPartitionRepairs(queue, protectedIDs: [])
        #expect(dropped == ["kind0"], "the repair took \(dropped.sorted())")
        // The repair extinguishes itself. It runs three times per assembly and must not keep
        // moving posts under the reader.
        let repaired = queue.filter { !dropped.contains($0.id) }
        #expect(
            ReplayPipeline.kindPartitionRepairs(repaired, protectedIDs: []).isEmpty,
            "the repair fired twice on its own output"
        )
        // A complete partition with no parent queued is legal and untouched.
        let wholePartition = [
            kpQueued("kind0", cluster: "day:2024-03-04:story-ch0-kind0"),
            kpQueued("kind1", cluster: "day:2024-03-04:story-ch0-kind1"),
        ]
        #expect(
            ReplayPipeline.kindPartitionRepairs(wholePartition, protectedIDs: [])
                .isEmpty
        )
    }

    /// What the reader has seen stays: a seen half beside an unseen parent removes the
    /// parent instead, and a tie goes to the parent.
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
        // The folded rename again.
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

    /// Complete: the partition ships whole and the parent stays behind.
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

    /// Half: a rival spends one kind's frames, that kind dies, and the survivor hands its
    /// slot back to the whole telling.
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

    /// The editor never read the whole telling. What it doubts stays behind when that
    /// telling comes back, and with nothing else left to show the half stands.
    @Test(.enabled(if: KindPartitionContractTests.contractOn))
    func theWholeTellingBringsNothingBackThatTheEditorDoubts() throws {
        let world = kpWorld()
        func told(fromTheStands: [String]) throws -> [[String]] {
            var prepared = try PostMaterializer.prepare(
                candidates: [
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
                ],
                tracks: [kpTrack()]
            )
            var context = world.context(FeedState())
            for id in fromTheStands {
                context.signals[id]?.sceneLabels = ["people", "adult", "grass"].map {
                    SceneLabel($0, confidence: 0.9)
                }
            }
            // The other kind was sent away.
            var selected = [0]
            _ = FeedRanker.resolveKindPartitions(
                partitions: KindPartitionLedger(prepared: prepared),
                selected: &selected, prepared: &prepared,
                assetsByID: Dictionary(
                    uniqueKeysWithValues: world.assets.map { ($0.stableID, $0) }
                ),
                context: context
            )
            return selected.map { prepared[$0].spec.orderedAssetIDs.sorted() }
        }
        let all = (0..<8).map { "f\($0)" }
        #expect(try told(fromTheStands: []) == [all])
        #expect(try told(fromTheStands: ["f5"]) == [all.filter { $0 != "f5" }])
        #expect(try told(fromTheStands: Array(all.dropFirst())) == [Array(all[0..<4])])
    }

    /// None: a rival spends two frames of each four-frame kind, leaving both under the
    /// shrunken-story floor, while the eight-frame parent shrinks to four and still stands.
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

    /// `REPLAY_DISABLE=rank.kindsShipWholeOrNotAtAll` mints no parent, leaves the ledger
    /// empty and makes every guard it feeds inert.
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

    /// One day of eight frames cut into two kinds of four with the parent beside them,
    /// optionally with a rival telling already in the reader's queue.
    ///
    /// The rival is retained rather than competing: a rival in the same pass would be
    /// folded into the same occasion by the budget wall. Retained frames are simply spent
    /// (`duplicate-media-recipe` and `feed-asset-use-limit`).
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

    /// The parent shipped on an earlier pass and sits in the queue; this pass gets the
    /// kinds only, as `M2Pipeline` subtracts retained ids (`alreadyQueued`). Returns the
    /// queue so a test can prove the fixture staged it.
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

    /// One day of eight frames plus four unrelated months of filler. The selector stops
    /// when nothing can be placed, and adjacency is positional, so a one-occasion feed
    /// would stall and look like a refusal by the contract.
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
        // The two positional cooldowns are longer than this fixture, so they are off here.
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

    /// Only the posts that tell the occasion under test.
    private func kpOccasionPosts(_ feed: RankingResult) -> [String] {
        feed.posts.map(\.provenance.clusterID)
            .filter { $0.contains("2024-03-04") }
    }

    /// No shipped post holds a frame minted into a different kind of its partition group,
    /// so `[9 posed, 5 action]` may not ship as `[3, 11]`.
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

/// Vectors far apart, so nothing is refused as a near-duplicate. Seeded from
/// `stableSeed`, since `hashValue` is randomised per process.
private func kpSignal(_ id: String) -> VisionSignals {
    VisionSignals(
        assetID: id,
        aestheticScore: 0.8,
        sceneLabels: [SceneLabel("outdoor", confidence: 0.85)],
        featureVector: Roll.print(Int(ReplayMath.stableSeed(id) % 1_000_000), off: 0)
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

/// A queued post. Only its id and cluster matter to the contract.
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
