import Foundation
import Testing
@testable import ReplayCore

@Suite
struct M2PipelineTests {
    /// Everything of this library was pressed twice. "Never show these photos" or "Hide this
    /// post", and the day was back with the other press of each, which nobody can tell from
    /// what they put away.
    @Test(arguments: [false, true], [false, true])
    func whatIsPutAwayDoesNotComeBackAsItsOtherTakes(isStory: Bool, isMadeAnew: Bool) {
        var roll = Roll()
        for day in 0..<12 {
            for picture in 0..<6 {
                let at = Double(day * 3 * 86_400 + picture * 1_500), look = 6 * day + picture
                roll.add("\(day) \(picture)", at: at, print: look, faces: 1, camera: true)
                roll.add("\(day) \(picture) again", at: at + 3, print: look, off: 0.3, faces: 2,
                         camera: true)
            }
        }
        var input = ReplayPipelineInput(
            assets: roll.assets, signals: roll.signals, referenceDate: m2PRDate(2026, 1, 1),
            deviceTimeZone: .gmt, namedPlaces: [:], musicTracks: [m2PRTrack()], seed: 7
        )
        /// The pictures of a post, each by its moment.
        func moments(_ post: PostSpec) -> Set<String> {
            Set(post.orderedAssetIDs.map { $0.split(separator: " ").prefix(2).joined(separator: " ") })
        }
        let feed = ReplayPipeline.run(input).state
        #expect(feed.queue.count >= 2)
        for post in feed.queue.prefix(2) {
            input.feedState = feed
            input.feedState.queue.removeAll { isMadeAnew || $0.id == post.id }
            input.feedState.readerChoices.hide(
                HiddenChoice(post: post, hiddenAt: input.referenceDate, isStory: isStory)
            )
            if !isStory { input.feedState.hiddenAssetIDs = Set(post.orderedAssetIDs) }
            let after = ReplayPipeline.run(input).state
            for other in after.queue {
                let again = moments(other).intersection(moments(post)).count
                #expect(isStory ? again * 2 < other.orderedAssetIDs.count : again == 0)
            }
            // Whoever takes it back in Settings has everything back.
            #expect(after.hiddenAssetIDs == input.feedState.hiddenAssetIDs)
            #expect(after.readerChoices == input.feedState.readerChoices)
        }
    }

    /// A post of one picture was hidden, and in the next feed the picture stood in the middle of
    /// its day. Whoever hides a post of two means that post: one of them beside three others is
    /// another.
    @Test func aHiddenPostOfOnePictureIsThatPicture() {
        var roll = Roll()
        for day in 0..<12 {
            for picture in 0..<6 {
                let at = Double(day * 3 * 86_400 + picture * 1_500), look = 6 * day + picture
                roll.add("\(day) \(picture)", at: at, print: look, faces: 1, camera: true)
                roll.add("\(day) \(picture) again", at: at + 3, print: look, off: 0.3, faces: 1,
                         camera: true)
            }
        }
        var input = ReplayPipelineInput(
            assets: roll.assets, signals: roll.signals, referenceDate: m2PRDate(2026, 1, 1),
            deviceTimeZone: .gmt, namedPlaces: [:], musicTracks: [m2PRTrack()], seed: 7
        )
        func shown() -> [Set<String>] {
            ReplayPipeline.run(input).state.queue.map { Set($0.orderedAssetIDs) }
        }
        let before = shown()
        /// One picture out of each post of four and more, and another one of it.
        let days = before.filter { $0.count >= 4 }.map { Array($0.sorted().prefix(2)) }
        #expect(days.count >= 2)
        func hide(_ ids: [String]) {
            input.feedState.readerChoices.hide(HiddenChoice(
                post: .sample(id: ids[0], assetIDs: ids), hiddenAt: input.referenceDate, isStory: true
            ))
        }
        days.forEach { hide([$0[0]]) }
        let hidden = input.feedState
        let after = shown()
        for day in days {
            let take = day[0].hasSuffix(" again") ? String(day[0].dropLast(6)) : day[0]
            #expect(after.allSatisfy { $0.isDisjoint(with: [take, take + " again"]) })
            #expect(after.contains { $0.contains(day[1]) }, "the rest of the day is told")
        }
        #expect(hidden.hiddenAssetIDs.isEmpty)
        // Its file went, and another of it is kept out with it.
        input.feedState = FeedState()
        days.forEach { hide(["gone " + $0[0]]) }
        input.feedState.handOn([:], putAway: Dictionary(
            uniqueKeysWithValues: days.map { ("gone " + $0[0], [$0[0]]) }
        ))
        let again = shown()
        #expect(days.allSatisfy { day in again.allSatisfy { !$0.contains(day[0]) } })
        // Two pictures are a story, and it may be told of in part.
        input.feedState = FeedState()
        days.forEach { hide($0) }
        #expect(shown().contains { post in days.contains { !post.isDisjoint(with: $0) } })
    }

    /// Somebody puts a picture away and deletes it in Photos. What it kept out stays out.
    @Test func whoeverDeletesAHiddenPictureDoesNotAskForTheOthers() {
        var roll = Roll()
        roll.add("gone", at: 1_000, print: 1, faces: 1, camera: true)
        roll.add("next", at: 1_003, print: 1, off: 0.3, faces: 1, camera: true)
        roll.add("shown", at: 1_040, print: 1, off: 0.3, faces: 1, camera: true)
        roll.add("another", at: 1_030, print: 5, faces: 1, camera: true)
        let input = ReplayPipelineInput(
            assets: roll.assets, signals: roll.signals, referenceDate: m2PRDate(2026, 1, 1),
            deviceTimeZone: .gmt, namedPlaces: [:], musicTracks: [],
            feedState: FeedState(queue: [.sample(id: "post", assetIDs: ["shown"])]), seed: 7
        )
        #expect(ReplayPipeline.keptOut(with: ["gone", "another"], in: input)
            == ["gone": ["next"], "another": []])
        #expect(ReplayPipeline.keptOut(with: [], in: input).isEmpty)
    }

    /// What was put away takes its own other takes along and not the takes of those. A minute
    /// and a half later it is another picture, and nobody said that they never want to see it.
    @Test func whatIsPutAwayTakesOnlyItsOwnTakesAlong() {
        var roll = Roll()
        for day in 0..<12 {
            let morning = Double(day * 3 * 86_400)
            for picture in 0..<6 {
                roll.add("\(day) \(picture)", at: morning + Double(picture * 1_500),
                         print: 6 * day + picture, faces: 1, camera: true)
            }
            roll.add("\(day) next", at: morning + 50, print: 6 * day, off: 0.6, faces: 1, camera: true)
            roll.add("\(day) after", at: morning + 100, print: 6 * day, off: 1.2, faces: 1, camera: true)
        }
        var input = ReplayPipelineInput(
            assets: roll.assets, signals: roll.signals, referenceDate: m2PRDate(2026, 1, 1),
            deviceTimeZone: .gmt, namedPlaces: [:], musicTracks: [m2PRTrack()], seed: 7
        )
        func shown() -> Set<String> {
            Set(ReplayPipeline.run(input).state.queue.flatMap(\.orderedAssetIDs))
        }
        let before = shown()
        let days = (0..<12).filter { before.contains("\($0) after") }
        #expect(days.count >= 2)
        for day in days {
            input.feedState.hiddenAssetIDs = ["\(day) 0"]
            let after = shown()
            #expect(!after.contains("\(day) next") && after.contains("\(day) after"))
        }
    }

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
            // The adjacency rules that ship:
            //
            //   * no unbroken run of three single-frame heroes of one lens. Two posts may share a
            //     lens label otherwise; content repetition is walled by same-event, same-cluster and
            //     the semantic cooldown.
            //   * no two adjacent posts share a cluster, except story siblings
            //     (`RankingPolicy.areStorySiblings`), which read as part two.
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
            // A pair of strong single frames reads fine; three is the wall, lifted in an all-hero
            // feed and for siblings.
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

    // MARK: - The rebuild says it is still moving

    /// The app's watchdog relaunches a pass that has not beaten in two minutes, and a
    /// rebuild is one synchronous call, so `onStage` is what the app beats on. It is
    /// asserted against `stageTimings`, which comes from the same helper, so no stage can be
    /// timed but silent.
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

        // A run that ignores `onStage` yields the same feed.
        let silent = ReplayPipeline.run(input)
        #expect(silent.state.queue.map(\.id) == output.state.queue.map(\.id))
    }
}

/// Whether an occasion has been spent. A pass ranks its whole feed on every rerun and
/// discards most of it, so "banked" and "told" differ; conflating them retires occasions
/// that hold no post.
@Suite
struct TellingDeliveryTests {
    @Test
    func onlyQueuedOrSeenTellingsCountAsTold() {
        let queued = tdPost(id: "queued", seed: 1, opening: "a", cluster: "day:1")
        var state = FeedState(queue: [queued])
        state = TellingHistory.record(queued, in: state, wasSeen: false)
        state = TellingHistory.record(
            tdPost(id: "read", seed: 2, opening: "b", cluster: "day:2"),
            in: state,
            wasSeen: true
        )
        state = TellingHistory.record(
            tdPost(id: "dropped", seed: 3, opening: "c", cluster: "day:3"),
            in: state,
            wasSeen: false
        )

        #expect(state.tellingHistory.count == 3)
        let delivered = TellingHistory.deliveredHistory(in: state)
        // In the queue, so told even though nobody has scrolled to it yet.
        #expect(delivered["day:1"]?.count == 1)
        // Read, so told even though its post has since left the queue.
        #expect(delivered["day:2"]?.count == 1)
        // Ranked into one assembly, dropped by the next and never seen: it must not hold its
        // occasion down.
        #expect(delivered["day:3"] == nil)
    }

    @Test
    func seeingAPostUpgradesTheTellingItAlreadyBanked() {
        let post = tdPost(id: "p", seed: 7, opening: "a", cluster: "day:1")
        var state = FeedState(queue: [post])
        state = TellingHistory.record(post, in: state, wasSeen: false)
        state = TellingHistory.markSeen(throughDepth: 1, in: state)

        // Upgraded in place, not duplicated.
        #expect(state.tellingHistory["day:1"]?.count == 1)
        #expect(state.tellingHistory["day:1"]?.first?.wasSeen == true)

        // Sticky: the telling survives its post leaving the queue.
        state.queue = []
        #expect(TellingHistory.deliveredHistory(in: state)["day:1"]?.count == 1)
    }

    @Test
    func markSeenStopsAtTheReadersDepth() {
        let first = tdPost(id: "1", seed: 1, opening: "a", cluster: "day:1")
        let second = tdPost(id: "2", seed: 2, opening: "b", cluster: "day:2")
        var state = FeedState(queue: [first, second])
        state = TellingHistory.record(first, in: state, wasSeen: false)
        state = TellingHistory.record(second, in: state, wasSeen: false)
        state = TellingHistory.markSeen(throughDepth: 1, in: state)

        #expect(state.tellingHistory["day:1"]?.first?.wasSeen == true)
        #expect(state.tellingHistory["day:2"]?.first?.wasSeen == false)
    }

    /// Records written before the flag exists must load, and what they deliver stays told.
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
        #expect(TellingHistory.deliveredHistory(in: state)["day:1"]?.count == 1)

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
