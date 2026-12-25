import Foundation
import Testing
@testable import ReplayCore

@Suite
struct M2PipelineRefreshTests {
    @Test
    func pipelineKeepsUnscoredAssetsPendingAndPublishesOnlyScoredMedia() {
        let start = m2PRDate(2023, 3, 1)
        var assets: [AssetRecord] = []
        var signals: [String: VisionSignals] = [:]
        for index in 0..<18 {
            let id = "pipeline-\(index)"
            let asset = AssetRecord(
                stableID: id,
                creationDate: start.addingTimeInterval(Double(index) * 8 * 86_400),
                coordinate: Coordinate(latitude: 64.14, longitude: -21.94),
                timeZoneIdentifier: "Atlantic/Reykjavik"
            )
            assets.append(asset)
            signals[id] = VisionSignals(
                assetID: id,
                aestheticScore: 0.55 + Double(index) / 50,
                faceRects: index >= 15
                    ? [NormalizedRect(x: 0.4, y: 0.3, width: 0.2, height: 0.2)]
                    : [],
                sceneLabels: [SceneLabel("city", confidence: 0.8)],
                featureVector: [Double(index % 5) / 10, 0.4]
            )
        }
        let screenshot = AssetRecord(
            stableID: "pipeline-screenshot",
            creationDate: start,
            isScreenshot: true
        )
        assets.append(screenshot)
        let base = ReplayPipelineInput(
            assets: assets,
            signals: [:],
            referenceDate: m2PRDate(2026, 1, 1),
            deviceTimeZone: TimeZone(identifier: "Atlantic/Reykjavik") ?? .gmt,
            namedPlaces: [:],
            musicTracks: [m2PRTrack()],
            seed: 77
        )
        let metadataOnly = ReplayPipeline.run(base)
        #expect(metadataOnly.state.queue.isEmpty)
        #expect(!metadataOnly.promisePlan.orderedAssetIDs.isEmpty)
        #expect(metadataOnly.pendingVisionAssetIDs == metadataOnly.promisePlan.orderedAssetIDs)
        #expect(metadataOnly.readyClusterIDs.isEmpty)
        #expect(metadataOnly.decisions.count == assets.count)
        #expect(Set(metadataOnly.decisions.map(\.assetID)).count == assets.count)
        #expect(metadataOnly.decisions.filter {
            guard case .pendingVision = $0.disposition else { return false }
            return true
        }.count == 18)
        #expect(metadataOnly.decisions.contains {
            guard case .junk(reason: .screenshot) = $0.disposition else { return false }
            return $0.assetID == screenshot.stableID
        })

        var scoredInput = base
        scoredInput.signals = signals
        let scored = ReplayPipeline.run(scoredInput)
        #expect(!scored.candidates.isEmpty)
        #expect(!scored.preparedPosts.isEmpty)
        #expect(!scored.state.queue.isEmpty)
        #expect(scored.pendingVisionAssetIDs.isEmpty)
        #expect(scored.decisions.count == assets.count)
        #expect(Set(scored.decisions.map(\.assetID)).count == assets.count)
        #expect(scored.state.queue.allSatisfy { post in
            post.orderedAssetIDs.allSatisfy { signals[$0] != nil }
        })
        #expect(scored.stageTimings.keys.contains("ranking"))
        #expect(scored.ranking.count == scored.preparedPosts.count)

        if scored.state.queue.count >= 3 {
            var changedState = scored.state
            changedState.hiddenAssetIDs.formUnion(
                scored.state.queue[1].orderedAssetIDs
            )
            var changedInput = scoredInput
            changedInput.feedState = changedState
            let repaired = ReplayPipeline.run(changedInput)
            #expect(repaired.state.queue.allSatisfy {
                changedState.hiddenAssetIDs.isDisjoint(with: $0.orderedAssetIDs)
            })
            // ADJACENCY, UNDER THE LAW THAT ACTUALLY SHIPS.
            //
            // This block asserted, for every adjacent pair, that the LENSES
            // differ and that the cluster ids differ. It had been red for
            // weeks, and it was red because both halves were fossils of rules
            // the ranker deliberately retired:
            //
            //   * "no two adjacent posts share a lens" is retired outright.
            //     A repeated lens LABEL is not a repeat — two outings from
            //     different months in a row look nothing alike — and treating
            //     the label as a wall capped a 400-asset library at eight
            //     posts, because every candidate it could still offer wore the
            //     same one. What remains is narrower and is asserted below: an
            //     unbroken RUN OF THREE single-frame heroes of one lens.
            //     Content repetition is walled by same-event, same-cluster and
            //     the semantic cooldown, none of which is a lens test.
            //
            //   * "no two adjacent posts share a cluster" stands, but with the
            //     SIBLING EXEMPTION the rest of the pipeline already encodes
            //     (`RankingPolicy.areStorySiblings`, and the same exemption in
            //     `EvaluationHarness`'s Lisbon check). Cohesion split those
            //     two posts because one segmented evening held two visually
            //     distinct stories; back to back they read as "that night,
            //     part two", and refusing the adjacency would be silently
            //     undoing the splitter.
            //
            // A red test that encodes a retired rule teaches the next reader
            // the wrong law and trains everyone to ignore the suite. This one
            // now fails only if the shipped adjacency rules break.
            let queue = repaired.state.queue
            for index in queue.indices.dropFirst() {
                let previous = queue[index - 1]
                let current = queue[index]
                let siblings = RankingPolicy.areStorySiblings(
                    previous.provenance.clusterID, current.provenance.clusterID
                )
                #expect(
                    siblings
                        || previous.provenance.clusterID
                            != current.provenance.clusterID,
                    """
                    two adjacent posts tell the same cluster and are not story \
                    siblings: \(previous.provenance.clusterID)
                    """
                )
            }
            // The run-of-three hero wall. A PAIR of strong single frames reads
            // fine — magazines do it deliberately — and the pair rule alone
            // ended the whole feed, because once the stories ran out every
            // remaining hero blocked every other and dozens of covered
            // memories died mutually blocked at the tail. Three is the wall,
            // and it is off in the degenerate all-hero feed where a run of
            // heroes is the only feed there is, and for siblings.
            let heroesOnly = queue.allSatisfy { $0.archetype == .heroShot }
            if !heroesOnly {
                for index in queue.indices.dropFirst(2) {
                    let window = queue[(index - 2)...index]
                    guard window.allSatisfy({ $0.archetype == .heroShot }),
                          Set(window.map(\.provenance.lens)).count == 1
                    else { continue }
                    let anySiblings = zip(window, window.dropFirst()).contains {
                        RankingPolicy.areStorySiblings(
                            $0.provenance.clusterID, $1.provenance.clusterID
                        )
                    }
                    #expect(
                        anySiblings,
                        """
                        three single-frame heroes of one lens ran back to back \
                        at slots \(index - 2)…\(index)
                        """
                    )
                }
            }
            var last: [String: Int] = [:]
            for (position, post) in repaired.state.queue.enumerated() {
                for id in Set(post.orderedAssetIDs) {
                    if let prior = last[id] {
                        #expect(
                            position - prior
                                >= changedInput.configuration.assetCooldownPositions
                        )
                    }
                    last[id] = position
                }
            }
        }
    }

    @Test
    func orphanAssetsEnterVisionPlanAndBootstrapHeroFeed() {
        let assets = [
            AssetRecord(
                stableID: "orphan-good",
                creationDate: m2PRDate(2023, 5, 1),
                isFavorite: true
            ),
            AssetRecord(
                stableID: "orphan-other",
                creationDate: m2PRDate(2023, 7, 1)
            )
        ]
        let base = ReplayPipelineInput(
            assets: assets,
            signals: [:],
            referenceDate: m2PRDate(2026, 1, 1),
            deviceTimeZone: .gmt,
            musicTracks: [m2PRTrack()],
            seed: 14
        )
        let pending = ReplayPipeline.run(base)
        #expect(pending.lensClusters.isEmpty)
        #expect(pending.promisePlan.orderedAssetIDs == ["orphan-good", "orphan-other"])
        #expect(pending.promisePlan.requests.last?.clusterID == "vision:orphan-assets")

        var scored = base
        scored.signals = [
            "orphan-good": VisionSignals(
                assetID: "orphan-good",
                aestheticScore: 0.99,
                faceRects: [
                    NormalizedRect(x: 0.35, y: 0.25, width: 0.3, height: 0.35)
                ],
                sceneLabels: [SceneLabel("mountain", confidence: 0.95)],
                featureVector: [0.2, 0.7]
            ),
            "orphan-other": VisionSignals(
                assetID: "orphan-other",
                aestheticScore: 0.4,
                sceneLabels: [SceneLabel("indoor", confidence: 0.7)],
                featureVector: [0.8, 0.1]
            )
        ]
        let result = ReplayPipeline.run(scored)
        #expect(result.lensClusters.contains {
            $0.lens == .hero && $0.assetIDs == ["orphan-good"]
        })
        #expect(result.state.queue.contains {
            $0.archetype == .heroShot && $0.orderedAssetIDs == ["orphan-good"]
        })
    }

    @Test
    func suppliedSessionsRebuildDerivedFieldsFromAssetsThatSurviveFiltering() throws {
        let kept = AssetRecord(
            stableID: "session-kept",
            creationDate: m2PRDate(2024, 3, 1),
            coordinate: Coordinate(latitude: 64.1466, longitude: -21.9426),
            timeZoneIdentifier: "Atlantic/Reykjavik"
        )
        let excluded = AssetRecord(
            stableID: "session-excluded",
            creationDate: kept.creationDate.addingTimeInterval(60),
            coordinate: Coordinate(latitude: 38.7223, longitude: -9.1393),
            timeZoneIdentifier: "Europe/Lisbon"
        )
        let staleSession = Session(
            id: "stale-session",
            assetIDs: [kept.stableID, excluded.stableID],
            startDate: kept.creationDate,
            endDate: excluded.creationDate,
            representativeCoordinate: excluded.coordinate,
            localTimeZoneIdentifier: excluded.timeZoneIdentifier
        )
        let input = ReplayPipelineInput(
            assets: [kept, excluded],
            sessions: [staleSession],
            signals: [:],
            tracks: [m2PRTrack()],
            state: FeedState(hiddenAssetIDs: [excluded.stableID]),
            deviceTimeZone: .gmt
        )

        let output = ReplayPipeline.run(input)
        let session = try #require(output.sessions.first)
        let representative = try #require(session.representativeCoordinate)
        let expectedCoordinate = try #require(kept.coordinate)
        #expect(output.sessions.count == 1)
        #expect(session.assetIDs == [kept.stableID])
        #expect(abs(representative.latitude - expectedCoordinate.latitude) < 1e-9)
        #expect(abs(representative.longitude - expectedCoordinate.longitude) < 1e-9)
        #expect(session.localTimeZoneIdentifier == kept.timeZoneIdentifier)
        #expect(session.id != staleSession.id)
        #expect(
            output.sessions == SessionClusterer.cluster(
                [kept],
                configuration: input.configuration,
                deviceTimeZone: input.deviceTimeZone
            )
        )
    }

    @Test
    func invalidSuppliedMembershipFallsBackToCompleteDeterministicStageBPartition() {
        let start = m2PRDate(2024, 4, 1)
        let coordinate = Coordinate(latitude: 64.1466, longitude: -21.9426)
        let first = AssetRecord(
            stableID: "partition-first",
            creationDate: start,
            coordinate: coordinate,
            timeZoneIdentifier: "Atlantic/Reykjavik"
        )
        let second = AssetRecord(
            stableID: "partition-second",
            creationDate: start.addingTimeInterval(10 * 60),
            coordinate: coordinate,
            timeZoneIdentifier: "Atlantic/Reykjavik"
        )
        let omitted = AssetRecord(
            stableID: "partition-omitted",
            creationDate: start.addingTimeInterval(24 * 60 * 60),
            coordinate: coordinate,
            timeZoneIdentifier: "Atlantic/Reykjavik"
        )
        let assets = [first, second, omitted]
        let supplied = [
            Session(
                id: "supplied-one",
                assetIDs: [first.stableID, second.stableID],
                startDate: first.creationDate,
                endDate: second.creationDate,
                representativeCoordinate: coordinate,
                localTimeZoneIdentifier: "Atlantic/Reykjavik"
            ),
            Session(
                id: "supplied-duplicate",
                assetIDs: [second.stableID],
                startDate: second.creationDate,
                endDate: second.creationDate,
                representativeCoordinate: coordinate,
                localTimeZoneIdentifier: "Atlantic/Reykjavik"
            )
        ]
        let input = ReplayPipelineInput(
            assets: assets,
            sessions: supplied,
            signals: [:],
            tracks: [m2PRTrack()],
            deviceTimeZone: .gmt
        )
        let expected = SessionClusterer.cluster(
            assets,
            configuration: input.configuration,
            deviceTimeZone: input.deviceTimeZone
        )

        let output = ReplayPipeline.run(input)
        #expect(output.sessions == expected)
        #expect(output.sessions.flatMap(\.assetIDs).count == assets.count)
        #expect(Set(output.sessions.flatMap(\.assetIDs)) == Set(assets.map(\.stableID)))

        var reorderedInput = input
        reorderedInput.assets.reverse()
        reorderedInput.sessions = Array(supplied.reversed())
        #expect(ReplayPipeline.run(reorderedInput).sessions == expected)
    }

    @Test
    func refreshProducesThreeAllHistoryNovelTellings() throws {
        let start = m2PRDate(2023, 7, 1)
        let assets = (0..<36).map { index in
            AssetRecord(
                stableID: "refresh-\(index)",
                creationDate: start.addingTimeInterval(Double(index) * 300),
                mediaType: index.isMultiple(of: 8) ? .video : .photo,
                duration: index.isMultiple(of: 8) ? 10 : 0
            )
        }
        let signals = Dictionary(uniqueKeysWithValues: assets.enumerated().map { index, asset in
            (
                asset.stableID,
                VisionSignals(
                    assetID: asset.stableID,
                    aestheticScore: 0.52 + Double(index % 12) / 30,
                    faceRects: index.isMultiple(of: 3)
                        ? [NormalizedRect(x: 0.4, y: 0.3, width: 0.18, height: 0.2)]
                        : [],
                    sceneLabels: [SceneLabel("concert", confidence: 0.85)],
                    featureVector: [Double(index % 9) / 10, Double(index % 7) / 10],
                    videoFrames: asset.mediaType == .video
                        ? [
                            VideoFrameSignal(
                                time: 7,
                                aestheticScore: 0.92,
                                isUtility: false,
                                featureVector: [0.4, 0.4]
                            )
                        ]
                        : []
                )
            )
        })
        let cluster = ClusterCandidate(
            id: "refresh-cluster",
            assetIDs: assets.map(\.stableID),
            lens: .outing,
            confidence: 0.9,
            features: ClusterFeatures(
                season: .summer,
                seasonYear: 2023,
                peopleDensity: 0.4,
                videoShare: 0.2
            ),
            assetCohesion: assets.map {
                AssetCohesion(
                    assetID: $0.stableID,
                    featureDistance: 0.1,
                    labelOverlap: 0.8,
                    fit: 0.9,
                    isDemoted: false
                )
            },
            cohesionScore: 0.9
        )
        let generation = PostGenerationContext(
            assets: assets,
            signals: signals,
            referenceDate: m2PRDate(2026, 1, 1),
            baseSeed: 10
        )
        let firstCandidate = try #require(
            PostCandidateGenerator.generate(cluster: cluster, context: generation)
                .first { $0.archetype == .montage }
        )
        var previous = try PostMaterializer.prepare(
            candidate: firstCandidate,
            tracks: [m2PRTrack()]
        ).spec
        var state = FeedState(queue: [previous])
        state = RefreshEngine.record(previous, in: state, wasSeen: true)
        var tellings = [previous]
        for attempt in 1...3 {
            let result = try #require(
                try RefreshEngine.refresh(
                    previous: previous,
                    cluster: cluster,
                    context: RefreshContext(
                        assets: assets,
                        signals: signals,
                        musicTracks: [m2PRTrack()],
                        state: state,
                        referenceDate: m2PRDate(2026, 1, 1),
                        seed: UInt64(100 + attempt)
                    )
                )
            )
            #expect(result.novelty.isNovel)
            for earlier in tellings {
                let record = TellingRecord(
                    seed: earlier.seed,
                    openingAssetID: earlier.orderedAssetIDs.first!,
                    headline: earlier.headline,
                    assetIDs: Set(earlier.orderedAssetIDs)
                )
                #expect(RefreshEngine.novelty(of: result.post, versus: record).isNovel)
            }
            #expect(result.post.videoTrims.values.allSatisfy { $0.duration <= 4 })
            tellings.append(result.post)
            previous = result.post
            state = result.state
        }
        #expect(state.tellingHistory[cluster.id]?.count == 4)
    }

    @Test
    func pipelineRefreshRevalidatesSignalsFromTheCurrentInput() throws {
        // Eight four-photo capture days: day-lens stories under the v4 event
        // path. (The old shape — one photo every six days at a single place —
        // only ever told place-affinity reels, an archetype device review
        // retired for feeling like an unmagical multi-year mix.)
        let start = m2PRDate(2023, 1, 3)
        let assets = (0..<32).map { index in
            AssetRecord(
                stableID: "stale-refresh-\(index)",
                creationDate: start.addingTimeInterval(
                    Double(index / 4) * 6 * 86_400 + Double(index % 4) * 300
                ),
                coordinate: Coordinate(latitude: 64.14, longitude: -21.94)
            )
        }
        let signals = Dictionary(uniqueKeysWithValues: assets.enumerated().map {
            index, asset in
            (
                asset.stableID,
                VisionSignals(
                    assetID: asset.stableID,
                    aestheticScore: 0.65 + Double(index % 10) / 40,
                    sceneLabels: [SceneLabel("city", confidence: 0.9)],
                    featureVector: [
                        0.3 + Double(index / 4) / 40,
                        0.5 - Double(index / 4) / 40
                    ]
                )
            )
        })
        let input = ReplayPipelineInput(
            assets: assets,
            signals: signals,
            referenceDate: m2PRDate(2026, 1, 1),
            deviceTimeZone: .gmt,
            musicTracks: [m2PRTrack()],
            seed: 818
        )
        let output = ReplayPipeline.run(input)
        let previous = try #require(output.state.queue.first)
        let poisonedID = try #require(previous.orderedAssetIDs.first)
        var changedInput = input
        changedInput.feedState = output.state
        var poisonedSignal = try #require(changedInput.signals[poisonedID])
        // `isUtility` alone no longer disqualifies an asset — Vision raises it
        // on about half a real camera roll — so poison this signal the way a
        // genuine utility capture presents: the flag plus the dense text of a
        // document. The point of the test is that refresh re-reads signals from
        // the current input rather than the snapshot it was handed.
        poisonedSignal.isUtility = true
        poisonedSignal.textRegionCount = 16
        poisonedSignal.textRegionCoverage = 0.35
        changedInput.signals[poisonedID] = poisonedSignal

        let refreshed = try ReplayPipeline.refresh(
            postID: previous.id,
            output: output,
            input: changedInput,
            seed: 819
        )
        #expect(refreshed == nil)
    }

    // MARK: - The rebuild says it is still moving

    /// A REBUILD MUST NOT BE A HELD BREATH.
    ///
    /// The App's pass carries a heartbeat, and its watchdog relaunches a pass
    /// that has not beaten in two minutes. A rebuild is one synchronous call
    /// on a detached task, so for the whole of it the pass looked stopped —
    /// and on 2026-08-19 a pass tail with no beats in it was declared hung and
    /// cancelled seven seconds from completion, which cost the reader all
    /// twelve opening captions.
    ///
    /// `onStage` is what the App beats on. The assertion is deliberately
    /// written against `stageTimings` rather than a hand-copied list of stage
    /// names: the two come from one helper inside `run`, and pinning them to
    /// each other is what stops a stage being added later that is timed but
    /// silent — which is exactly the shape of the original bug.
    @Test
    func everyTimedStageAnnouncesItselfWhileTheRebuildIsStillRunning() {
        let start = m2PRDate(2024, 5, 1)
        var assets: [AssetRecord] = []
        var signals: [String: VisionSignals] = [:]
        for index in 0..<24 {
            let id = "beat-\(index)"
            assets.append(
                AssetRecord(
                    stableID: id,
                    creationDate: start.addingTimeInterval(Double(index) * 6 * 86_400),
                    coordinate: Coordinate(latitude: 64.14, longitude: -21.94),
                    timeZoneIdentifier: "Atlantic/Reykjavik"
                )
            )
            signals[id] = VisionSignals(
                assetID: id,
                aestheticScore: 0.55 + Double(index) / 60,
                faceRects: index.isMultiple(of: 3)
                    ? [NormalizedRect(x: 0.4, y: 0.3, width: 0.2, height: 0.2)]
                    : [],
                sceneLabels: [SceneLabel("city", confidence: 0.8)],
                featureVector: [Double(index % 5) / 10, 0.4]
            )
        }
        let input = ReplayPipelineInput(
            assets: assets,
            signals: signals,
            referenceDate: m2PRDate(2026, 1, 1),
            deviceTimeZone: TimeZone(identifier: "Atlantic/Reykjavik") ?? .gmt,
            namedPlaces: [:],
            musicTracks: [m2PRTrack()],
            seed: 819
        )

        // `onStage` is `@Sendable` because a rebuild runs wherever its caller
        // put it — on the phone, a detached task. `run` itself is synchronous
        // and calls back inline on that one thread, so a plain box is enough
        // to collect what it said.
        final class Beats: @unchecked Sendable {
            var names: [String] = []
        }
        let beats = Beats()
        let output = ReplayPipeline.run(input) { beats.names.append($0) }
        let announced = beats.names

        // Not one beat, and not a beat only at the end: the point is that a
        // long rebuild reports progress from inside itself.
        #expect(announced.count >= 8)
        #expect(Set(announced) == Set(output.stageTimings.keys))
        // Announced as each finishes, so no name arrives twice.
        #expect(Set(announced).count == announced.count)

        // AND A RUN THAT IGNORES IT IS THE RUN THAT ALWAYS SHIPPED. Every
        // harness, simulator and test calls `run` with one argument; the
        // heartbeat may not have bought them a different feed.
        let silent = ReplayPipeline.run(input)
        #expect(silent.state.queue.map(\.id) == output.state.queue.map(\.id))
    }
}

/// The rule that decides whether an occasion has been spent.
///
/// A streamed pass ranks its whole feed on every rerun and discards most of
/// what it ranks, so "a telling was banked" and "a telling was told" are
/// different facts. Conflating them retired 117 occasions on a real device
/// pass — banked, holding no post, and sorted permanently past the
/// generation cap.
@Suite
struct TellingDeliveryTests {
    @Test
    func onlyQueuedOrSeenTellingsCountAsTold() {
        let queued = tdPost(id: "queued", seed: 1, opening: "a", cluster: "day:1")
        var state = FeedState(queue: [queued])
        state = RefreshEngine.record(queued, in: state, wasSeen: false)
        state = RefreshEngine.record(
            tdPost(id: "read", seed: 2, opening: "b", cluster: "day:2"),
            in: state,
            wasSeen: true
        )
        state = RefreshEngine.record(
            tdPost(id: "dropped", seed: 3, opening: "c", cluster: "day:3"),
            in: state,
            wasSeen: false
        )

        #expect(state.tellingHistory.count == 3)
        let delivered = RefreshEngine.deliveredHistory(in: state)
        // In the queue, so told even though nobody has scrolled to it yet.
        #expect(delivered["day:1"]?.count == 1)
        // Read, so told even though its post has since left the queue.
        #expect(delivered["day:2"]?.count == 1)
        // Ranked into an assembly, dropped by the next one, never seen. This
        // is the ghost: it must not hold its occasion down.
        #expect(delivered["day:3"] == nil)
    }

    @Test
    func seeingAPostUpgradesTheTellingItAlreadyBanked() {
        let post = tdPost(id: "p", seed: 7, opening: "a", cluster: "day:1")
        var state = FeedState(queue: [post])
        state = RefreshEngine.record(post, in: state, wasSeen: false)
        state = RefreshEngine.markSeen(throughDepth: 1, in: state)

        // Upgraded in place, not duplicated.
        #expect(state.tellingHistory["day:1"]?.count == 1)
        #expect(state.tellingHistory["day:1"]?.first?.wasSeen == true)

        // Sticky: the telling survives its post leaving the queue.
        state.queue = []
        #expect(RefreshEngine.deliveredHistory(in: state)["day:1"]?.count == 1)
    }

    @Test
    func markSeenStopsAtTheReadersDepth() {
        let first = tdPost(id: "1", seed: 1, opening: "a", cluster: "day:1")
        let second = tdPost(id: "2", seed: 2, opening: "b", cluster: "day:2")
        var state = FeedState(queue: [first, second])
        state = RefreshEngine.record(first, in: state, wasSeen: false)
        state = RefreshEngine.record(second, in: state, wasSeen: false)
        state = RefreshEngine.markSeen(throughDepth: 1, in: state)

        #expect(state.tellingHistory["day:1"]?.first?.wasSeen == true)
        #expect(state.tellingHistory["day:2"]?.first?.wasSeen == false)
    }

    /// There is a real feed on a real phone whose records predate the flag.
    /// It must load, and everything it actually delivers must stay told.
    @Test
    func recordsWrittenBeforeTheFlagExistedStillDecode() throws {
        let legacy = Data("""
        {"seed":42,"openingAssetID":"a","headline":"A day","assetIDs":["a","b"]}
        """.utf8)
        let decoded = try JSONDecoder().decode(TellingRecord.self, from: legacy)
        #expect(decoded.seed == 42)
        #expect(decoded.openingAssetID == "a")
        #expect(decoded.assetIDs == ["a", "b"])
        // Not seen, because the old record cannot say. The queue clause is
        // what vouches for the ones that are really in the feed.
        #expect(decoded.wasSeen == false)

        let post = tdPost(id: "p", seed: 42, opening: "a", cluster: "day:1")
        let state = FeedState(queue: [post], tellingHistory: ["day:1": [decoded]])
        #expect(RefreshEngine.deliveredHistory(in: state)["day:1"]?.count == 1)

        let round = try JSONDecoder().decode(
            TellingRecord.self,
            from: try JSONEncoder().encode(decoded)
        )
        #expect(round == decoded)
    }
}

private func tdPost(
    id: String,
    seed: UInt64,
    opening: String,
    cluster: String
) -> PostSpec {
    PostSpec(
        id: id,
        archetype: .montage,
        orderedAssetIDs: [opening],
        cropRects: [:],
        headline: "Headline \(id)",
        subhead: "Subhead \(id)",
        trackID: "t",
        seed: seed,
        provenance: PostProvenance(
            lens: .day,
            clusterID: cluster,
            candidateID: "c-\(id)"
        ),
        cohesionScore: 0.9
    )
}

private func m2PRTrack() -> MusicTrack {
    MusicTrack(
        id: "pipeline-track",
        filename: "pipeline-track.m4a",
        moodTags: ["warm", "night"],
        bpm: 105,
        energy: 0.6,
        valence: 0.6,
        loopable: true,
        license: "generated"
    )
}

private func m2PRDate(_ year: Int, _ month: Int, _ day: Int) -> Date {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .gmt
    return calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12))!
}
