import Foundation
import Testing
@testable import ReplayCore

/// THE RULE HAS TO REACH EVERY POST, INCLUDING THE ONES BEHIND A SPLIT.
///
/// `splitIncoherentPosts` walks the selected feed with a cursor, and a post
/// inside the opening window cannot have its parts placed next to it — the
/// opening is a designed sequence that this pass may add after but never
/// insert inside. So the parts go to the end of the opening, and the cursor
/// used to follow them there, jumping over every original post in between.
/// Those posts were never asked whether they are one thing.
///
/// The feed below is seven posts, each of them plainly a union of strangers:
/// two frames on one day and two more four hundred days away, no embeddings, so
/// the only relation that can attach them is the calendar and it does not. With
/// a five-post opening the old cursor split post 0, jumped to the far side of
/// the opening and split only posts 5 and 6 — four unions shipped whole.
@Suite(.serialized)
struct PostCoherenceSplitTests {
    @Test
    func everyPostIsExaminedWhenASplitLandsInsideTheOpeningWindow() throws {
        let posts = 7
        var assets: [AssetRecord] = []
        var candidates: [PostCandidate] = []
        var clusters: [ClusterCandidate] = []
        for post in 0..<posts {
            // Two occasions four hundred days apart, two frames each. Distinct
            // years per post so nothing upstream of the rule merges them.
            let near = csDate(2019 + post, 3, 4)
            let far = near.addingTimeInterval(400 * 86_400)
            let frames = [
                csAsset("p\(post)-a", near),
                csAsset("p\(post)-b", near.addingTimeInterval(300)),
                csAsset("p\(post)-c", far),
                csAsset("p\(post)-d", far.addingTimeInterval(300))
            ]
            assets.append(contentsOf: frames)
            let cluster = ClusterCandidate(
                id: "bag-\(post)",
                assetIDs: frames.map(\.stableID),
                lens: .season,
                confidence: 0.9,
                features: ClusterFeatures(span: 400 * 86_400),
                cohesionScore: 0.9
            )
            clusters.append(cluster)
            candidates.append(
                csCandidate("bag-\(post)", cluster: cluster, assets: frames)
            )
        }
        // No feature vectors anywhere: the subject clause of ATTACH never
        // fires, so these bags are held together by nothing at all.
        let signals = Dictionary(uniqueKeysWithValues: assets.map {
            (
                $0.stableID,
                VisionSignals(
                    assetID: $0.stableID,
                    aestheticScore: 0.8,
                    sceneLabels: [SceneLabel("outdoor", confidence: 0.85)]
                )
            )
        })
        let prepared = try PostMaterializer.prepare(
            candidates: candidates,
            tracks: [csTrack()]
        )
        var configuration = TuningConfiguration.default
        configuration.openingCount = 5
        configuration.maximumFeedPosts = 40
        configuration.maximumHeroFraction = 0.9
        let ranked = FeedRanker.rank(
            prepared,
            context: RankingContext(
                assets: assets,
                signals: signals,
                clusters: clusters,
                referenceDate: csDate(2026, 1, 1),
                configuration: configuration
            )
        )

        // Every original bag was reached, not just the ones outside the opening.
        let parts = ranked.posts.filter {
            $0.provenance.clusterID.contains(":part-")
        }
        let split = Set(
            parts.map { $0.provenance.clusterID.components(separatedBy: ":part-")[0] }
        )
        #expect(split.count == posts)
        #expect(parts.count == posts)
        #expect(ranked.posts.count == posts * 2)

        // And the invariant the rule exists to hold: nothing that ships is a
        // union of strangers.
        let assetsByID = Dictionary(uniqueKeysWithValues: assets.map { ($0.stableID, $0) })
        for post in ranked.posts {
            let frames = post.orderedAssetIDs.compactMap { assetsByID[$0] }
            let components = PostCoherence.attachComponents(
                frames: frames.map {
                    PostCoherence.Frame(
                        dayKey: csDayKey($0.creationDate),
                        date: $0.creationDate,
                        vector: []
                    )
                },
                attachHours: configuration.coherenceAttachHours,
                attachDistance: configuration.coherenceAttachDistance
            )
            #expect(
                !PostCoherence.isUnionOfStrangers(
                    components: components,
                    frameCount: frames.count,
                    dominantShare: configuration.coherenceDominantShare
                ),
                "\(post.provenance.clusterID) shipped as a union of strangers"
            )
        }
    }

    /// THE DEFECT HE READ OFF HIS OWN PHONE: *"a year of baby, which is two
    /// frames, has just two posts, one from Iceland one from California, no
    /// correlation."*
    ///
    /// Two frames in two components makes the largest component 50%, so
    /// `isUnionOfStrangers` says yes — and before
    /// `coherenceLoneStrangerPolicy` the pass could do nothing about it twice
    /// over: the examination floor was three frames, and even past it both
    /// components were singletons and nothing met `coherenceMinimumPartFrames`.
    /// The bag shipped whole under a headline true of neither frame.
    ///
    /// Both frames must still reach the feed. Deletion is forbidden here and
    /// was priced at four points of coverage.
    @Test
    func aTwoFrameUnionOfStrangersBecomesTwoPosts() throws {
        let iceland = csAsset("baby-iceland", csDate(2025, 7, 4))
        let california = csAsset("baby-california", csDate(2025, 9, 19))
        let assets = [iceland, california]
        let cluster = ClusterCandidate(
            id: "quarter:2025-Q3:residue",
            assetIDs: assets.map(\.stableID),
            lens: .season,
            confidence: 0.9,
            features: ClusterFeatures(span: 77 * 86_400),
            cohesionScore: 0.9
        )
        let signals = Dictionary(uniqueKeysWithValues: assets.map {
            (
                $0.stableID,
                VisionSignals(
                    assetID: $0.stableID,
                    aestheticScore: 0.8,
                    sceneLabels: [SceneLabel("outdoor", confidence: 0.85)]
                )
            )
        })
        let prepared = try PostMaterializer.prepare(
            candidates: [csCandidate("residue", cluster: cluster, assets: assets)],
            tracks: [csTrack()]
        )
        var configuration = TuningConfiguration.default
        configuration.openingCount = 0
        configuration.maximumFeedPosts = 40
        configuration.maximumHeroFraction = 0.9
        let ranked = FeedRanker.rank(
            prepared,
            context: RankingContext(
                assets: assets,
                signals: signals,
                clusters: [cluster],
                referenceDate: csDate(2026, 1, 1),
                configuration: configuration
            )
        )

        #expect(ranked.posts.count == 2)
        #expect(ranked.posts.allSatisfy { $0.orderedAssetIDs.count == 1 })
        // Neither frame left the feed.
        #expect(
            Set(ranked.posts.flatMap(\.orderedAssetIDs))
                == Set(assets.map(\.stableID))
        )
        // And the two posts do not wear one sentence between them.
        #expect(Set(ranked.posts.map(\.headline)).count == 2)
    }

    /// The exemption that ships WITH the lowered floor: two frames far apart is
    /// what a `thenAndNow` IS, and splitting one destroys the whole post.
    @Test
    func aTwoFrameThenAndNowIsNeverSplit() throws {
        let then = csAsset("then", csDate(2019, 6, 1))
        let now = csAsset("now", csDate(2025, 6, 1))
        let assets = [then, now]
        let cluster = ClusterCandidate(
            id: "anniversary:june",
            assetIDs: assets.map(\.stableID),
            lens: .season,
            confidence: 0.9,
            features: ClusterFeatures(span: 6 * 365 * 86_400),
            cohesionScore: 0.9
        )
        let signals = Dictionary(uniqueKeysWithValues: assets.map {
            (
                $0.stableID,
                VisionSignals(
                    assetID: $0.stableID,
                    aestheticScore: 0.8,
                    sceneLabels: [SceneLabel("outdoor", confidence: 0.85)]
                )
            )
        })
        var candidate = csCandidate("anniversary", cluster: cluster, assets: assets)
        candidate.archetype = .thenAndNow
        let prepared = try PostMaterializer.prepare(
            candidates: [candidate],
            tracks: [csTrack()]
        )
        var configuration = TuningConfiguration.default
        configuration.openingCount = 0
        configuration.maximumFeedPosts = 40
        configuration.maximumHeroFraction = 0.9
        let ranked = FeedRanker.rank(
            prepared,
            context: RankingContext(
                assets: assets,
                signals: signals,
                clusters: [cluster],
                referenceDate: csDate(2026, 1, 1),
                configuration: configuration
            )
        )
        #expect(ranked.posts.count == 1)
        #expect(ranked.posts.first?.orderedAssetIDs.count == 2)
    }

    /// THE 19:31 CRASH ON HIS PHONE (0808): a rerun ranked the same bag again,
    /// split it again, and minted `#part1` a second time while the first
    /// `#part1` was still retained in the queue. The pipeline appended blind,
    /// the feed's diffable snapshot met two identical identifiers, and the app
    /// died mid-scroll. A rerun may tell new stories, but it may never mint an
    /// id the queue already holds.
    @Test
    func aRerunNeverMintsAPartIDTheQueueAlreadyHolds() throws {
        let iceland = csAsset("baby-iceland", csDate(2025, 7, 4))
        let california = csAsset("baby-california", csDate(2025, 9, 19))
        let assets = [iceland, california]
        let cluster = ClusterCandidate(
            id: "quarter:2025-Q3:residue",
            assetIDs: assets.map(\.stableID),
            lens: .season,
            confidence: 0.9,
            features: ClusterFeatures(span: 77 * 86_400),
            cohesionScore: 0.9
        )
        let signals = Dictionary(uniqueKeysWithValues: assets.map {
            (
                $0.stableID,
                VisionSignals(
                    assetID: $0.stableID,
                    aestheticScore: 0.8,
                    sceneLabels: [SceneLabel("outdoor", confidence: 0.85)]
                )
            )
        })
        var configuration = TuningConfiguration.default
        configuration.openingCount = 0
        configuration.maximumFeedPosts = 40
        configuration.maximumHeroFraction = 0.9
        func makeContext(_ feedState: FeedState) -> RankingContext {
            RankingContext(
                assets: assets,
                signals: signals,
                clusters: [cluster],
                feedState: feedState,
                referenceDate: csDate(2026, 1, 1),
                configuration: configuration
            )
        }
        let first = FeedRanker.rank(
            try PostMaterializer.prepare(
                candidates: [csCandidate("residue", cluster: cluster, assets: assets)],
                tracks: [csTrack()]
            ),
            context: makeContext(FeedState())
        )
        #expect(first.posts.count == 2)

        // The pipeline appends the ranked posts and the queue retains them —
        // but a later pass (a merge, a fold, a trim) can consume the ANCHOR
        // while the minted part stays. That is the device state at 19:31:
        // the part in the queue, its base id absent.
        var state = FeedState()
        state.queue = first.posts.filter { $0.id.contains("#part") }
        #expect(!state.queue.isEmpty, "the scenario must retain a minted part")

        // The rerun rebuilds the same candidate id from scratch, as every
        // streamed pass does — and on a streamed pass its MEMBERSHIP drifts,
        // because assets scored between reruns joined the bag. The part id is
        // positional (`#part1`), so a different stranger under the same offset
        // wears the retained post's exact identity with none of its assets.
        let iceland2 = csAsset("baby-iceland-2", csDate(2025, 7, 6))
        let greece = csAsset("baby-greece", csDate(2025, 9, 21))
        let driftedAssets = [iceland2, greece]
        let driftedCluster = ClusterCandidate(
            id: "quarter:2025-Q3:residue",
            assetIDs: driftedAssets.map(\.stableID),
            lens: .season,
            confidence: 0.9,
            features: ClusterFeatures(span: 77 * 86_400),
            cohesionScore: 0.9
        )
        let driftedSignals = Dictionary(uniqueKeysWithValues: driftedAssets.map {
            (
                $0.stableID,
                VisionSignals(
                    assetID: $0.stableID,
                    aestheticScore: 0.8,
                    sceneLabels: [SceneLabel("outdoor", confidence: 0.85)]
                )
            )
        })
        var driftedContext = makeContext(state)
        driftedContext.assets = driftedAssets
        driftedContext.signals = driftedSignals
        driftedContext.clusters = [driftedCluster]
        let second = FeedRanker.rank(
            try PostMaterializer.prepare(
                candidates: [
                    csCandidate("residue", cluster: driftedCluster, assets: driftedAssets)
                ],
                tracks: [csTrack()]
            ),
            context: driftedContext
        )
        let retained = Set(state.queue.map(\.id))
        let fresh = second.posts.map(\.id)
        #expect(Set(fresh).count == fresh.count, "rerun shipped duplicate ids: \(fresh)")
        #expect(
            retained.isDisjoint(with: fresh),
            "rerun re-minted retained ids: \(retained.intersection(Set(fresh)))"
        )
    }

    /// A part is one connected component, and re-reaching one is a no-op — the
    /// reason the cursor may safely walk back over the posts it used to skip.
    @Test
    func aMintedPartCanNeverBeFlagged() {
        let day = csDate(2024, 5, 5)
        let frames = [
            PostCoherence.Frame(dayKey: "2024-05-05", date: day, vector: []),
            PostCoherence.Frame(
                dayKey: "2024-05-05", date: day.addingTimeInterval(120), vector: []
            )
        ]
        let components = PostCoherence.attachComponents(
            frames: frames, attachHours: 8, attachDistance: 0.9
        )
        #expect(components.count == 1)
        #expect(
            !PostCoherence.isUnionOfStrangers(
                components: components, frameCount: 2, dominantShare: 0.7
            )
        )
    }
}

private func csDate(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 12) -> Date {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .gmt
    return calendar.date(
        from: DateComponents(year: year, month: month, day: day, hour: hour)
    )!
}

private func csDayKey(_ date: Date) -> String {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .gmt
    let parts = calendar.dateComponents([.year, .month, .day], from: date)
    return String(
        format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0
    )
}

private func csAsset(_ id: String, _ date: Date) -> AssetRecord {
    AssetRecord(stableID: id, creationDate: date)
}

private func csCandidate(
    _ id: String,
    cluster: ClusterCandidate,
    assets: [AssetRecord]
) -> PostCandidate {
    let start = assets.map(\.creationDate).min()!
    let end = assets.map(\.creationDate).max()!
    return PostCandidate(
        id: id,
        clusterID: cluster.id,
        lens: cluster.lens,
        archetype: .photoDump,
        orderedAssetIDs: assets.map(\.stableID),
        cropHints: Dictionary(
            uniqueKeysWithValues: assets.map {
                ($0.stableID, CropHint(frame: .fullBleed9x16))
            }
        ),
        captionInputs: CaptionInputs(
            startDate: start,
            endDate: end,
            season: .spring,
            labels: ["outdoor"],
            assetCount: assets.count
        ),
        musicMood: MusicMoodVector(energy: 0.5, valence: 0.5, warmth: 0.5, night: 0),
        cohesionScore: 0.9,
        noveltySeed: ReplayMath.stableSeed(id)
    )
}

private func csTrack() -> MusicTrack {
    MusicTrack(
        id: "coherence-track",
        filename: "coherence.m4a",
        moodTags: ["warm"],
        bpm: 100,
        energy: 0.5,
        valence: 0.5,
        loopable: true,
        license: "generated"
    )
}
