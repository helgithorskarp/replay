import Foundation
import Testing
@testable import ReplayCore

@Suite(.serialized)
struct QualityRankingRegressionTests {
    @Test
    func semanticUtilityRejectsCodeScreensAndDenseTextButKeepsSmallSignsAndTrips() {
        let start = qrDate(2025, 6, 1)
        let assets = [
            qrAsset("code", start),
            qrAsset("meme", start.addingTimeInterval(60)),
            qrAsset("sign", start.addingTimeInterval(120))
        ] + (0..<8).map {
            qrAsset("trip-\($0)", start.addingTimeInterval(86_400 + Double($0) * 600))
        }
        var signals = Dictionary(uniqueKeysWithValues: assets.map {
            (
                $0.stableID,
                VisionSignals(
                    assetID: $0.stableID,
                    aestheticScore: 0.72,
                    sceneLabels: [
                        SceneLabel("outdoor", confidence: 0.9),
                        SceneLabel("travel", confidence: 0.7)
                    ],
                    textRegionCount: 0,
                    textRegionCoverage: 0
                )
            )
        })
        signals["code"] = VisionSignals(
            assetID: "code",
            aestheticScore: 0.51,
            sceneLabels: [
                SceneLabel("document", confidence: 0.80),
                SceneLabel("screenshot", confidence: 0.80)
            ]
        )
        signals["meme"] = VisionSignals(
            assetID: "meme",
            aestheticScore: 0.70,
            faceRects: [.init(x: 0.3, y: 0.4, width: 0.3, height: 0.3)],
            sceneLabels: [
                SceneLabel("people", confidence: 0.84),
                SceneLabel("eyeglasses", confidence: 0.90)
            ],
            textRegionCount: 4,
            textRegionCoverage: 0.38
        )
        signals["sign"] = VisionSignals(
            assetID: "sign",
            aestheticScore: 0.66,
            sceneLabels: [
                SceneLabel("sign", confidence: 0.78),
                SceneLabel("outdoor", confidence: 0.72)
            ],
            textRegionCount: 1,
            textRegionCoverage: 0.07
        )
        let session = qrSession("quality", assets)
        let result = CoreDedupePolicy.run(
            assets: assets,
            sessions: [session],
            signals: signals
        )

        for id in ["code", "meme"] {
            #expect({
                guard case .junk(reason: .semanticUtility)? =
                    result.decision(for: id)?.disposition else {
                    return false
                }
                return true
            }())
        }
        #expect(result.availableAssetIDs.contains("sign"))
        #expect((0..<8).allSatisfy {
            result.availableAssetIDs.contains("trip-\($0)")
        })

        let tripAssets = assets.filter { $0.stableID.hasPrefix("trip-") }
        let tripCluster = ClusterCandidate(
            id: "trip-quality",
            assetIDs: tripAssets.map(\.stableID),
            lens: .trip,
            confidence: 0.9,
            features: ClusterFeatures(span: 2 * 86_400),
            assetCohesion: tripAssets.map {
                AssetCohesion(
                    assetID: $0.stableID,
                    featureDistance: 0,
                    labelOverlap: 1,
                    fit: 1,
                    isDemoted: false
                )
            },
            cohesionScore: 0.92
        )
        let generated = PostCandidateGenerator.generate(
            cluster: tripCluster,
            context: PostGenerationContext(
                assets: tripAssets,
                signals: signals,
                referenceDate: qrDate(2026, 1, 1)
            )
        )
        #expect(generated.contains { $0.archetype == .tripRecap })
    }

    @Test
    func screenRecordingsAreRejectedBeforeDecodeAndLegacySignalsStillDecode() throws {
        let recording = AssetRecord(
            stableID: "recording",
            creationDate: qrDate(2025, 1, 1),
            mediaType: .video,
            duration: 12,
            sourceHints: [.screenRecording]
        )
        let prefilter = MetadataPrefilter.run(assets: [recording])
        #expect(prefilter.includedAssets.isEmpty)
        #expect({
            guard case .junk(reason: .semanticUtility)? =
                prefilter.decision(for: recording.stableID)?.disposition else {
                return false
            }
            return true
        }())

        let legacy = """
        {
          "assetID": "legacy",
          "aestheticScore": 0.75,
          "isUtility": false,
          "faceRects": [],
          "sceneLabels": [],
          "featureVector": [],
          "videoFrames": []
        }
        """
        let decoded = try JSONDecoder().decode(
            VisionSignals.self,
            from: Data(legacy.utf8)
        )
        #expect(decoded.textRegionCount == nil)
        #expect(decoded.textRegionCoverage == nil)
    }

    @Test
    func collapsedOrdinaryBurstDoesNotBecomeAHero() {
        let asset = qrAsset("ordinary-burst", qrDate(2025, 3, 1))
        let signals = [
            asset.stableID: VisionSignals(
                assetID: asset.stableID,
                aestheticScore: 0.51,
                sceneLabels: [SceneLabel("indoor", confidence: 0.8)]
            )
        ]
        let cluster = ClusterCandidate(
            id: "burst-collapsed",
            assetIDs: [asset.stableID],
            lens: .burstStory,
            confidence: 0.9,
            features: ClusterFeatures(),
            cohesionScore: 1
        )
        let generated = PostCandidateGenerator.generate(
            cluster: cluster,
            context: PostGenerationContext(assets: [asset], signals: signals)
        )
        #expect(!generated.contains { $0.archetype == .heroShot })
    }

    @Test
    func rankerRejectsDuplicateRecipesAndCapsHeroFlood() throws {
        var assets: [AssetRecord] = []
        var signals: [String: VisionSignals] = [:]
        var clusters: [ClusterCandidate] = []
        var candidates: [PostCandidate] = []

        for story in 0..<5 {
            let storyAssets = (0..<8).map { media in
                qrAsset(
                    "story-\(story)-\(media)",
                    qrDate(2021 + story, 1 + (story * 2) % 12, 2)
                        .addingTimeInterval(Double(media) * 900)
                )
            }
            assets.append(contentsOf: storyAssets)
            for asset in storyAssets {
                signals[asset.stableID] = VisionSignals(
                    assetID: asset.stableID,
                    aestheticScore: story == 0 ? 0.88 : 0.74,
                    sceneLabels: [
                        SceneLabel("travel-\(story)", confidence: 0.9),
                        SceneLabel("outdoor", confidence: 0.6)
                    ]
                )
            }
            let lens: LensType = story.isMultiple(of: 2) ? .trip : .outing
            let cluster = qrCluster(
                "story-cluster-\(story)",
                ids: storyAssets.map(\.stableID),
                lens: lens
            )
            clusters.append(cluster)
            candidates.append(
                qrCandidate(
                    "story-\(story)-primary",
                    cluster: cluster,
                    archetype: story == 0 ? .tripRecap : .montage,
                    assets: storyAssets
                )
            )
            if story == 0 {
                candidates.append(
                    qrCandidate(
                        "story-0-alternate",
                        cluster: cluster,
                        archetype: .tripRecap,
                        assets: Array(storyAssets.reversed())
                    )
                )
            }
        }

        for hero in 0..<10 {
            let date = qrDate(2020 + hero % 6, 1 + hero % 12, 18)
            let asset = qrAsset("hero-\(hero)", date)
            assets.append(asset)
            signals[asset.stableID] = VisionSignals(
                assetID: asset.stableID,
                aestheticScore: 0.96,
                faceRects: [.init(x: 0.3, y: 0.3, width: 0.2, height: 0.2)],
                sceneLabels: [SceneLabel("portrait-\(hero)", confidence: 0.9)]
            )
            let cluster = qrCluster(
                "hero-cluster-\(hero)",
                ids: [asset.stableID],
                lens: hero.isMultiple(of: 2) ? .hero : .season
            )
            clusters.append(cluster)
            candidates.append(
                qrCandidate(
                    "hero-\(hero)",
                    cluster: cluster,
                    archetype: .heroShot,
                    assets: [asset]
                )
            )
        }

        let prepared = try PostMaterializer.prepare(
            candidates: candidates,
            tracks: [qrTrack()]
        )
        var configuration = TuningConfiguration.default
        configuration.maximumFeedPosts = 30
        // The cap is what a feed owes its stories. A finished feed too short to
        // have any to spare follows another rule, pinned in
        // `heroFractionTracksSelectedStoriesAndRelaxesOnlyForAShortFeed`.
        configuration.shortFeedPosts = 0
        let result = FeedRanker.rank(
            prepared,
            context: RankingContext(
                assets: assets,
                signals: signals,
                clusters: clusters,
                referenceDate: qrDate(2026, 7, 1),
                deviceTimeZone: .gmt,
                configuration: configuration,
                seed: 71
            )
        )

        #expect(result.posts.first?.archetype != .heroShot)
        #expect(result.posts.prefix(5).filter { $0.archetype == .heroShot }.count <= 1)
        // THE CAP IS THE CONFIGURATION'S, NOT A NUMBER TYPED HERE.
        //
        // This asserted `<= 5` with a comment saying heroes track stories
        // one-to-one "at the 0.50 fraction". `maximumHeroFraction` has been
        // 0.65 since the calibration, and 0.65 is not a one-to-one ratio: the
        // ranker admits a hero while
        // `heroPostCount < max(1, floor(nonHeroPostCount * f / (1 - f)))`,
        // which at 0.65 is 1.857 heroes per story, not 1. So the test had been
        // red for weeks while measuring nothing — a typed constant left behind
        // by a knob that moved, which is the same failure mode
        // `TunedProfile`'s shadow assignments had.
        //
        // Derived from the shipped formula, the assertion survives the next
        // recalibration and still fails if the wall itself breaks. Both counts
        // are read from the finished feed, and `nonHeroPostCount` only grows
        // during selection, so the final non-hero count is a valid ceiling for
        // every admission decision the run made.
        let fraction = min(0.90, max(0, configuration.maximumHeroFraction))
        let heroes = result.posts.filter { $0.archetype == .heroShot }.count
        let stories = result.posts.count - heroes
        let allowed = max(
            1,
            Int((Double(stories) * fraction / max(0.01, 1 - fraction)).rounded(.down))
        )
        #expect(
            heroes <= allowed,
            """
            \(heroes) heroes rode \(stories) stories, past the \
            maximumHeroFraction \(fraction) ceiling of \(allowed)
            """
        )
        // …and the wall is BINDING on this fixture. Without this the bound
        // above passes on any feed that simply ran out of heroes to offer, and
        // a hero cap nobody's feed ever reaches is a cap nobody is testing.
        #expect(
            result.explanations.contains {
                $0.rejectedReasons.contains("hero-feed-cap")
                    || $0.rejectedReasons.contains("opening-hero-cap")
            },
            """
            no candidate was refused for the hero cap, so this fixture does \
            not exercise the rule it is named for
            """
        )
        #expect(
            result.selectedCandidateIDs.filter {
                $0 == "story-0-primary" || $0 == "story-0-alternate"
            }.count == 1
        )
        #expect(
            result.explanations.contains {
                ($0.candidateID == "story-0-primary"
                    || $0.candidateID == "story-0-alternate")
                    && $0.rejectedReasons.contains("duplicate-media-recipe")
            }
        )
    }

    @Test
    func exactAndSemanticMemoriesRespectInclusiveCooldowns() throws {
        let shared = qrAsset("shared", qrDate(2024, 1, 1))
        let fillerA = qrAsset("filler-a", qrDate(2024, 3, 1))
        let fillerB = qrAsset("filler-b", qrDate(2024, 5, 1))
        let newAsset = qrAsset("new", qrDate(2024, 7, 1))
        let retained = [
            qrPost("retained-shared", assetIDs: [shared.stableID], lens: .hero),
            qrPost("retained-a", assetIDs: [fillerA.stableID], lens: .trip),
            qrPost("retained-b", assetIDs: [fillerB.stableID], lens: .outing)
        ]
        let cluster = qrCluster(
            "reuse-cluster",
            ids: [shared.stableID, newAsset.stableID],
            lens: .season
        )
        let candidate = qrCandidate(
            "reuse-at-boundary",
            cluster: cluster,
            archetype: .montage,
            assets: [shared, newAsset]
        )
        let prepared = try PostMaterializer.prepare(
            candidates: [candidate],
            tracks: [qrTrack()]
        )
        var configuration = TuningConfiguration.default
        configuration.openingCount = 0
        configuration.assetCooldownPositions = 3
        configuration.maximumFeedPosts = 10
        let state = FeedState(
            queue: retained,
            lastShownPositions: [shared.stableID: 0]
        )
        let exact = FeedRanker.rank(
            prepared,
            context: RankingContext(
                assets: [shared, fillerA, fillerB, newAsset],
                signals: [
                    shared.stableID: VisionSignals(
                        assetID: shared.stableID,
                        aestheticScore: 0.8
                    ),
                    newAsset.stableID: VisionSignals(
                        assetID: newAsset.stableID,
                        aestheticScore: 0.8
                    )
                ],
                clusters: [cluster],
                feedState: state,
                configuration: configuration
            )
        )
        #expect(exact.posts.isEmpty)
        #expect(
            exact.explanation(for: candidate.id)?.rejectedReasons.contains(
                "persisted-asset-cooldown"
            ) == true
        )

        let auroraA = qrAsset("aurora-a", qrDate(2025, 11, 3, 21))
        let auroraB = qrAsset(
            "aurora-b",
            qrDate(2025, 11, 3, 21).addingTimeInterval(133)
        )
        let semanticSignals = Dictionary(uniqueKeysWithValues: [auroraA, auroraB].map {
            (
                $0.stableID,
                VisionSignals(
                    assetID: $0.stableID,
                    aestheticScore: 0.85,
                    sceneLabels: [
                        SceneLabel("outdoor", confidence: 0.79),
                        SceneLabel("sky", confidence: 0.78),
                        SceneLabel("aurora", confidence: 0.77),
                        SceneLabel("night_sky", confidence: 0.30)
                    ]
                )
            )
        })
        let semanticClusters = [
            qrCluster("aurora-one", ids: [auroraA.stableID], lens: .hero),
            qrCluster("aurora-two", ids: [auroraB.stableID], lens: .season)
        ]
        let semanticCandidates = [
            qrCandidate(
                "aurora-one",
                cluster: semanticClusters[0],
                archetype: .heroShot,
                assets: [auroraA]
            ),
            qrCandidate(
                "aurora-two",
                cluster: semanticClusters[1],
                archetype: .heroShot,
                assets: [auroraB]
            )
        ]
        configuration.openingCount = 0
        configuration.assetCooldownPositions = 1
        configuration.semanticEventCooldownPositions = 8
        configuration.maximumHeroFraction = 0.9
        let semantic = FeedRanker.rank(
            try PostMaterializer.prepare(
                candidates: semanticCandidates,
                tracks: [qrTrack()]
            ),
            context: RankingContext(
                assets: [auroraA, auroraB],
                signals: semanticSignals,
                clusters: semanticClusters,
                configuration: configuration
            )
        )
        #expect(semantic.posts.count == 1)
        #expect(
            semantic.explanations.contains {
                $0.rejectedReasons.contains("semantic-event-cooldown")
            }
        )
    }

    @Test
    func broadRecapsDoNotActAsUniversalSemanticDuplicates() throws {
        let recapStart = qrAsset("recap-start", qrDate(2024, 1, 1))
        let outing = qrAsset("outing", qrDate(2024, 6, 12))
        let recapEnd = qrAsset("recap-end", qrDate(2024, 12, 20))
        let assets = [recapStart, outing, recapEnd]
        let signals = Dictionary(uniqueKeysWithValues: assets.map {
            (
                $0.stableID,
                VisionSignals(
                    assetID: $0.stableID,
                    aestheticScore: 0.8,
                    sceneLabels: [
                        SceneLabel("outdoor", confidence: 0.85),
                        SceneLabel("people", confidence: 0.72)
                    ]
                )
            )
        })
        let recapCluster = qrCluster(
            "year-recap",
            ids: [recapStart.stableID, recapEnd.stableID],
            lens: .season
        )
        let outingCluster = qrCluster(
            "june-outing",
            ids: [outing.stableID],
            lens: .hero
        )
        let prepared = try PostMaterializer.prepare(
            candidates: [
                qrCandidate(
                    "year-recap",
                    cluster: recapCluster,
                    archetype: .seasonRecap,
                    assets: [recapStart, recapEnd]
                ),
                qrCandidate(
                    "june-outing",
                    cluster: outingCluster,
                    archetype: .heroShot,
                    assets: [outing]
                )
            ],
            tracks: [qrTrack()]
        )
        var configuration = TuningConfiguration.default
        configuration.openingCount = 0
        configuration.maximumFeedPosts = 10
        configuration.maximumHeroFraction = 0.9
        let ranked = FeedRanker.rank(
            prepared,
            context: RankingContext(
                assets: assets,
                signals: signals,
                clusters: [recapCluster, outingCluster],
                configuration: configuration
            )
        )

        #expect(ranked.posts.count == 2)
        #expect(
            ranked.explanations.allSatisfy {
                !$0.rejectedReasons.contains("semantic-event-cooldown")
            }
        )
    }

    @Test
    func heroFractionTracksSelectedStoriesAndRelaxesOnlyForAShortFeed() throws {
        var assets: [AssetRecord] = []
        var signals: [String: VisionSignals] = [:]
        var clusters: [ClusterCandidate] = []
        var candidates: [PostCandidate] = []
        let nonHeroLenses: [LensType] = [
            .trip, .outing, .season, .placeAffinity, .trip, .outing
        ]

        for index in 0..<6 {
            let asset = qrAsset(
                "story-\(index)",
                qrDate(2024, index + 1, 10)
            )
            let cluster = qrCluster(
                "story-cluster-\(index)",
                ids: [asset.stableID],
                lens: nonHeroLenses[index]
            )
            assets.append(asset)
            signals[asset.stableID] = VisionSignals(
                assetID: asset.stableID,
                aestheticScore: 0.72,
                sceneLabels: [
                    SceneLabel("story-\(index)", confidence: 0.9)
                ]
            )
            clusters.append(cluster)
            candidates.append(
                qrCandidate(
                    "story-\(index)",
                    cluster: cluster,
                    archetype: index.isMultiple(of: 2) ? .montage : .photoDump,
                    assets: [asset]
                )
            )
        }
        for index in 0..<8 {
            let asset = qrAsset(
                "hero-memory-\(index)",
                qrDate(2023, index + 1, 20)
            )
            let cluster = qrCluster(
                "hero-memory-cluster-\(index)",
                ids: [asset.stableID],
                lens: .hero
            )
            assets.append(asset)
            signals[asset.stableID] = VisionSignals(
                assetID: asset.stableID,
                aestheticScore: 0.96,
                sceneLabels: [
                    SceneLabel("memory-\(index)", confidence: 0.9)
                ]
            )
            clusters.append(cluster)
            candidates.append(
                qrCandidate(
                    "hero-memory-\(index)",
                    cluster: cluster,
                    archetype: .heroShot,
                    assets: [asset]
                )
            )
        }

        var configuration = TuningConfiguration.default
        configuration.maximumFeedPosts = 20
        configuration.minimumFeedPosts = 8
        func rank(evidence: Double) throws -> RankingResult {
            FeedRanker.rank(
                try PostMaterializer.prepare(
                    candidates: candidates,
                    tracks: [qrTrack()]
                ),
                context: RankingContext(
                    assets: assets,
                    signals: signals,
                    clusters: clusters,
                    configuration: configuration,
                    evidenceFraction: evidence
                )
            )
        }
        // While the library is still being read, stories may yet arrive, so
        // the fraction is the whole law.
        let ranked = try rank(evidence: 0.99)
        let heroCount = ranked.posts.filter {
            $0.archetype == .heroShot
        }.count

        // With the 0.50 hero fraction (single-moment occasions ship as
        // heroes by design — the scene-group gate declines their montages,
        // and the forgotten-video singles are the feed's best recall): six
        // stories allow up to 6 heroes; the position-by-position fraction
        // check lags the final ratio during interleaving, landing at 4–6.
        #expect(ranked.posts.count >= 10)
        #expect((4...6).contains(heroCount))
        #expect(
            ranked.posts.prefix(5).filter {
                $0.archetype == .heroShot
            }.count <= 1
        )
        #expect(
            !ranked.constraintWarnings.contains {
                $0.contains("Hero fraction relaxed")
            }
        )

        // Once everything is read, this feed is as long as its library makes
        // it, so the lone pictures the fraction held back follow the stories.
        let whole = try rank(evidence: 1)
        #expect(whole.posts.filter { $0.archetype == .heroShot }.count == 8)
        #expect(whole.posts.count > ranked.posts.count)
        #expect(
            whole.posts.prefix(5).filter { $0.archetype == .heroShot }.count <= 1
        )
        #expect(whole.constraintWarnings.contains { $0.contains("Hero fraction relaxed") })

        let heroOnlyCandidates = candidates.filter {
            $0.archetype == .heroShot
        }
        let heroOnlyClusters = clusters.filter {
            $0.lens == .hero
        }
        let heroOnlyAssets = assets.filter {
            $0.stableID.hasPrefix("hero-memory-")
        }
        let heroOnly = FeedRanker.rank(
            try PostMaterializer.prepare(
                candidates: heroOnlyCandidates,
                tracks: [qrTrack()]
            ),
            context: RankingContext(
                assets: heroOnlyAssets,
                signals: signals,
                clusters: heroOnlyClusters,
                configuration: configuration
            )
        )

        // A library that offers nothing but lone pictures is shown its lone
        // pictures: the hero *fraction* relaxes, adjacency never does.
        #expect(heroOnly.posts.count >= 2)
        #expect(heroOnly.posts.count <= heroOnlyCandidates.count)
        for index in heroOnly.posts.indices.dropFirst() {
            #expect(
                heroOnly.posts[index - 1].provenance.lens
                    != heroOnly.posts[index].provenance.lens
                    || heroOnly.posts[index - 1].provenance.clusterID
                        != heroOnly.posts[index].provenance.clusterID
            )
        }
        #expect(
            heroOnly.constraintWarnings.contains {
                $0.contains("Hero fraction relaxed")
            }
        )
    }

    @Test
    func provisionalRankingReplacesUnlikedRecipesButPreservesUserState() {
        let unliked = qrPost("unliked", assetIDs: ["a"], lens: .hero)
        let liked = qrPost("liked", assetIDs: ["b"], lens: .trip)
        let history = TellingRecord(
            seed: 1,
            openingAssetID: "a",
            headline: "January frame",
            assetIDs: ["a"]
        )
        let state = FeedState(
            queue: [unliked, liked],
            tellingHistory: ["cluster": [history]],
            likedPostIDs: [liked.id],
            hiddenAssetIDs: ["hidden"],
            excludedDateRanges: [
                DateRange(start: qrDate(2020, 1, 1), end: qrDate(2020, 2, 1))
            ],
            lastShownPositions: ["a": 0, "b": 1]
        )
        let provisional = StreamingRankingPolicy.rankingBase(
            from: state,
            isProvisionalIndex: true
        )
        #expect(provisional.queue.map(\.id) == [liked.id])
        #expect(provisional.lastShownPositions == ["b": 0])
        #expect(provisional.likedPostIDs == state.likedPostIDs)
        #expect(provisional.tellingHistory == state.tellingHistory)
        #expect(provisional.hiddenAssetIDs == state.hiddenAssetIDs)
        #expect(provisional.excludedDateRanges == state.excludedDateRanges)
        #expect(
            StreamingRankingPolicy.rankingBase(
                from: state,
                isProvisionalIndex: false
            ) == state
        )
    }
}

private func qrDate(
    _ year: Int,
    _ month: Int,
    _ day: Int,
    _ hour: Int = 12
) -> Date {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .gmt
    return calendar.date(
        from: DateComponents(
            year: year,
            month: month,
            day: day,
            hour: hour
        )
    )!
}

private func qrAsset(_ id: String, _ date: Date) -> AssetRecord {
    AssetRecord(stableID: id, creationDate: date)
}

private func qrSession(_ id: String, _ assets: [AssetRecord]) -> Session {
    Session(
        id: id,
        assetIDs: assets.map(\.stableID),
        startDate: assets.map(\.creationDate).min()!,
        endDate: assets.map(\.creationDate).max()!,
        representativeCoordinate: nil,
        localTimeZoneIdentifier: "GMT"
    )
}

private func qrCluster(
    _ id: String,
    ids: [String],
    lens: LensType
) -> ClusterCandidate {
    ClusterCandidate(
        id: id,
        assetIDs: ids,
        lens: lens,
        confidence: 0.9,
        features: ClusterFeatures(),
        cohesionScore: 0.9
    )
}

private func qrCandidate(
    _ id: String,
    cluster: ClusterCandidate,
    archetype: PostArchetype,
    assets: [AssetRecord]
) -> PostCandidate {
    let start = assets.map(\.creationDate).min()!
    let end = assets.map(\.creationDate).max()!
    return PostCandidate(
        id: id,
        clusterID: cluster.id,
        lens: cluster.lens,
        archetype: archetype,
        orderedAssetIDs: assets.map(\.stableID),
        cropHints: Dictionary(
            uniqueKeysWithValues: assets.map {
                ($0.stableID, CropHint(frame: .fullBleed9x16))
            }
        ),
        captionInputs: CaptionInputs(
            startDate: start,
            endDate: end,
            season: .summer,
            labels: ["outdoor"],
            assetCount: assets.count
        ),
        musicMood: MusicMoodVector(
            energy: 0.5,
            valence: 0.5,
            warmth: 0.5,
            night: 0
        ),
        cohesionScore: 0.9,
        noveltySeed: ReplayMath.stableSeed(id)
    )
}

private func qrPost(
    _ id: String,
    assetIDs: [String],
    lens: LensType
) -> PostSpec {
    PostSpec(
        id: id,
        archetype: .heroShot,
        orderedAssetIDs: assetIDs,
        cropRects: Dictionary(uniqueKeysWithValues: assetIDs.map { ($0, .full) }),
        headline: "One frame",
        subhead: "From 2025",
        trackID: "quality-track",
        seed: 1,
        provenance: PostProvenance(
            lens: lens,
            clusterID: "\(id)-cluster",
            candidateID: id
        ),
        cohesionScore: 1
    )
}

private func qrTrack() -> MusicTrack {
    MusicTrack(
        id: "quality-track",
        filename: "quality.m4a",
        moodTags: ["warm"],
        bpm: 100,
        energy: 0.5,
        valence: 0.5,
        loopable: true,
        license: "generated"
    )
}
