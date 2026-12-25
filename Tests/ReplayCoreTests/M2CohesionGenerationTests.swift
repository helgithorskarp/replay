import Foundation
import Testing
@testable import ReplayCore

@Suite
struct M2CohesionGenerationTests {
    @Test
    func cohesionDemotesSinglePollutantAndSplitsTwoTightStories() {
        let normalIDs = (0..<6).map { "normal-\($0)" }
        let outlierID = "document"
        var signals = Dictionary(uniqueKeysWithValues: normalIDs.enumerated().map {
            (
                $0.element,
                m2CGSignal(
                    $0.element,
                    vector: [0.08 + Double($0.offset) * 0.004, 0.12],
                    label: "concert"
                )
            )
        })
        signals[outlierID] = m2CGSignal(outlierID, vector: [0.98, 0.92], label: "document")
        let polluted = ClusterCandidate(
            id: "polluted",
            assetIDs: normalIDs + [outlierID],
            lens: .outing,
            confidence: 0.9,
            features: ClusterFeatures()
        )
        let judged = CohesionJudge.judge(cluster: polluted, signals: signals)
        #expect(judged.clusters.count == 1)
        #expect(
            judged.clusters[0].assetCohesion.first {
                $0.assetID == outlierID
            }?.isDemoted == true
        )
        #expect(judged.decisions.contains {
            guard case .cohesionDemoted(let clusterID, _, _) = $0.disposition else {
                return false
            }
            return clusterID == "polluted" && $0.assetID == outlierID
        })

        var splitSignals: [String: VisionSignals] = [:]
        let groupA = (0..<5).map { "story-a-\($0)" }
        let groupB = (0..<5).map { "story-b-\($0)" }
        for (index, id) in groupA.enumerated() {
            splitSignals[id] = m2CGSignal(
                id,
                vector: [0.08 + Double(index) * 0.006, 0.12],
                label: "concert"
            )
        }
        for (index, id) in groupB.enumerated() {
            splitSignals[id] = m2CGSignal(
                id,
                vector: [0.84 + Double(index) * 0.006, 0.80],
                label: "celebration"
            )
        }
        let splitOutlier = "split-document"
        // Euclidean scale: a pollutant inside a real story measures ~1.0
        // from the story centroid (unit-normalized feature prints), not the
        // 0.4 the old dimension-normalized metric implied.
        splitSignals[splitOutlier] = m2CGSignal(
            splitOutlier,
            vector: [1.4, 1.6],
            label: "document"
        )
        let fused = ClusterCandidate(
            id: "fused",
            assetIDs: groupA + groupB + [splitOutlier],
            lens: .outing,
            confidence: 0.9,
            features: ClusterFeatures()
        )
        let split = CohesionJudge.judge(cluster: fused, signals: splitSignals)
        #expect(split.didSplit)
        #expect(split.clusters.count == 2)
        #expect(Set(split.clusters.map { Set($0.assetIDs) }) == Set([Set(groupA), Set(groupB)]))
        #expect(split.decisions.contains {
            guard case .cohesionDemoted(let clusterID, _, _) = $0.disposition else {
                return false
            }
            return clusterID == "fused" && $0.assetID == splitOutlier
        })
        #expect(
            split == CohesionJudge.judge(cluster: fused, signals: splitSignals)
        )
    }

    @Test
    func generationCoversEveryArchetypeWithVariantsCropsAndBestVideoTrim() {
        let start = m2CGDate(2022, 6, 1, 10)
        var assets: [AssetRecord] = []
        var signals: [String: VisionSignals] = [:]
        for index in 0..<36 {
            let id = "media-\(index)"
            let isVideo = index == 3
            let asset = AssetRecord(
                stableID: id,
                creationDate: start.addingTimeInterval(Double(index) * 86_400),
                mediaType: isVideo ? .video : .photo,
                duration: isVideo ? 12 : 0
            )
            assets.append(asset)
            signals[id] = VisionSignals(
                assetID: id,
                aestheticScore: 0.62 + Double(index % 10) / 40,
                faceRects: index.isMultiple(of: 3)
                    ? [NormalizedRect(x: 0.35, y: 0.3, width: 0.2, height: 0.22)]
                    : [],
                sceneLabels: [SceneLabel("outdoor", confidence: 0.85)],
                featureVector: [Double(index % 7) / 10, Double(index % 5) / 10],
                videoFrames: isVideo
                    ? [
                        VideoFrameSignal(
                            time: 1,
                            aestheticScore: 0.4,
                            isUtility: false,
                            featureVector: [0.1, 0.2]
                        ),
                        VideoFrameSignal(
                            time: 8,
                            aestheticScore: 0.95,
                            isUtility: false,
                            featureVector: [0.1, 0.2]
                        )
                    ]
                    : []
            )
        }
        // Same local date in a later era for ThenAndNow.
        let anniversaryIDs = ["anniversary-old", "anniversary-new"]
        let anniversaryAssets = [
            AssetRecord(stableID: anniversaryIDs[0], creationDate: m2CGDate(2020, 9, 4, 12)),
            AssetRecord(stableID: anniversaryIDs[1], creationDate: m2CGDate(2024, 9, 4, 12))
        ]
        for asset in anniversaryAssets {
            assets.append(asset)
            signals[asset.stableID] = m2CGSignal(
                asset.stableID,
                vector: [0.4, 0.4],
                label: "street",
                score: 0.8
            )
        }
        let heroID = "hero-only"
        let hero = AssetRecord(stableID: heroID, creationDate: m2CGDate(2023, 7, 2, 12))
        assets.append(hero)
        signals[heroID] = VisionSignals(
            assetID: heroID,
            aestheticScore: 1,
            faceRects: [NormalizedRect(x: 0.4, y: 0.3, width: 0.2, height: 0.2)],
            sceneLabels: [SceneLabel("mountain", confidence: 0.95)],
            featureVector: [0.5, 0.5]
        )

        func cluster(
            _ id: String,
            _ ids: [String],
            _ lens: LensType,
            season: Season = .summer
        ) -> ClusterCandidate {
            ClusterCandidate(
                id: id,
                assetIDs: ids,
                lens: lens,
                confidence: 0.9,
                features: ClusterFeatures(season: season, seasonYear: 2022),
                assetCohesion: ids.map {
                    AssetCohesion(
                        assetID: $0,
                        featureDistance: 0.1,
                        labelOverlap: 0.8,
                        fit: 0.9,
                        isDemoted: false
                    )
                },
                cohesionScore: 0.9
            )
        }
        let clusters = [
            cluster("trip", Array(assets.prefix(18).map(\.stableID)), .trip),
            cluster("outing", Array(assets[10..<24].map(\.stableID)), .outing),
            cluster("hero", [heroID], .hero),
            cluster("anniversary", anniversaryIDs, .anniversary),
            cluster("season", Array(assets[20..<34].map(\.stableID)), .season)
        ]
        let candidates = PostCandidateGenerator.generate(
            clusters: clusters,
            context: PostGenerationContext(
                assets: assets,
                signals: signals,
                referenceDate: m2CGDate(2026, 1, 1, 12),
                baseSeed: 41
            )
        )
        #expect(Set(candidates.map(\.archetype)) == Set(PostArchetype.allCases))
        for archetype in PostArchetype.allCases {
            #expect(candidates.filter { $0.archetype == archetype }.count >= 2)
        }
        for candidate in candidates {
            #expect(Set(candidate.cropHints.keys) == Set(candidate.orderedAssetIDs))
            switch candidate.archetype {
            case .photoDump:
                #expect(candidate.cropHints.values.allSatisfy { $0.frame == .gridCell })
                #expect(candidate.orderedAssetIDs.allSatisfy { id in
                    assets.first { asset in asset.stableID == id }?.mediaType != .video
                })
            case .seasonRecap:
                #expect(candidate.cropHints.values.allSatisfy { $0.frame == .card4x5 })
            default:
                #expect(candidate.cropHints.values.allSatisfy { $0.frame == .fullBleed9x16 })
            }
            #expect(candidate.videoTrims.values.allSatisfy { $0.duration <= 4 })
        }
        let trim = candidates.compactMap { $0.videoTrims["media-3"] }.first
        #expect(trim?.start == 6)
        #expect(trim?.duration == 4)
    }
}

private func m2CGSignal(
    _ id: String,
    vector: [Double],
    label: String,
    score: Double = 0.75
) -> VisionSignals {
    VisionSignals(
        assetID: id,
        aestheticScore: score,
        sceneLabels: [SceneLabel(label, confidence: 0.9)],
        featureVector: vector
    )
}

private func m2CGDate(
    _ year: Int,
    _ month: Int,
    _ day: Int,
    _ hour: Int
) -> Date {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .gmt
    return calendar.date(
        from: DateComponents(year: year, month: month, day: day, hour: hour)
    )!
}

@Suite
struct PostWorthinessTests {
    private func asset(_ id: String) -> AssetRecord {
        AssetRecord(stableID: id, creationDate: Date(timeIntervalSince1970: 1_700_000_000))
    }

    /// The Tums case from a real device feed: four photos of a heartburn-tablet
    /// box grouped perfectly — and must still generate nothing but, at most, an
    /// exceptional hero.
    @Test
    func utilitySubjectClusterGeneratesNoStories() {
        let ids = (0..<5).map { "tums-\($0)" }
        var signals: [String: VisionSignals] = [:]
        for id in ids {
            signals[id] = VisionSignals(
                assetID: id,
                aestheticScore: 0.55,
                sceneLabels: [
                    SceneLabel("medicine", confidence: 0.8),
                    SceneLabel("packaging", confidence: 0.6)
                ],
                featureVector: [0.3, 0.3]
            )
        }
        let cluster = ClusterCandidate(
            id: "tums",
            assetIDs: ids,
            lens: .day,
            confidence: 0.8,
            features: ClusterFeatures(season: .summer, seasonYear: 2025),
            assetCohesion: ids.map {
                AssetCohesion(assetID: $0, featureDistance: 0.05, labelOverlap: 0.9, fit: 0.95, isDemoted: false)
            },
            cohesionScore: 0.95
        )
        let candidates = PostCandidateGenerator.generate(
            cluster: cluster,
            context: PostGenerationContext(
                assets: ids.map(asset),
                signals: signals
            )
        )
        #expect(candidates.allSatisfy { $0.archetype == .heroShot })
    }

    /// Ordinary scenes with unknown vocabulary stay worthy: the gate fails
    /// open on labels it has never heard of.
    @Test
    func unknownSceneVocabularyStaysWorthy() {
        let ids = (0..<6).map { "street-\($0)" }
        let signals = Dictionary(uniqueKeysWithValues: ids.map { id in
            (id, VisionSignals(
                assetID: id,
                aestheticScore: 0.7,
                sceneLabels: [SceneLabel("cobblestone alley", confidence: 0.7)],
                featureVector: [0.4, 0.4]
            ))
        })
        let score = PostCandidateGenerator.clusterWorthiness(
            ids.map(asset),
            context: PostGenerationContext(assets: ids.map(asset), signals: signals)
        )
        #expect(score >= TuningConfiguration.default.minimumPostWorthiness)
    }
}

@Suite
struct CalendarBucketDumpTests {
    /// Real-device bug: the anniversary lens groups by month+day across YEARS
    /// (by design, for then-and-now), and photo dumps were allowed from any
    /// lens — so a saved 2024 football image landed inside a 2025 family-trip
    /// post dated the same July day. Calendar buckets may only tell their own
    /// honest framings.
    @Test
    func crossYearAnniversaryClusterNeverDumps() {
        var assets: [AssetRecord] = []
        var signals: [String: VisionSignals] = [:]
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        for year in [2024, 2025] {
            for index in 0..<4 {
                let id = "jul5-\(year)-\(index)"
                assets.append(AssetRecord(
                    stableID: id,
                    creationDate: calendar.date(
                        from: DateComponents(year: year, month: 7, day: 5, hour: 12 + index)
                    )!
                ))
                signals[id] = VisionSignals(
                    assetID: id,
                    aestheticScore: 0.7,
                    sceneLabels: [SceneLabel("city", confidence: 0.7)],
                    featureVector: [0.4, 0.4]
                )
            }
        }
        let cluster = ClusterCandidate(
            id: "anniversary:day:07-05",
            assetIDs: assets.map(\.stableID),
            lens: .anniversary,
            confidence: 0.8,
            features: ClusterFeatures(season: .summer, seasonYear: 2025),
            assetCohesion: assets.map {
                AssetCohesion(assetID: $0.stableID, featureDistance: 0.1, labelOverlap: 0.8, fit: 0.9, isDemoted: false)
            },
            cohesionScore: 0.9
        )
        let candidates = PostCandidateGenerator.generate(
            cluster: cluster,
            context: PostGenerationContext(assets: assets, signals: signals)
        )
        #expect(candidates.allSatisfy {
            $0.archetype == .thenAndNow || $0.archetype == .heroShot
        })
    }
}

/// A frame nobody has scored yet carries NO OPINION about its cluster's
/// cohesion — it used to enter as a PERFECT member (fit 1, distance 0), so a
/// half-scored cluster outscored a fully-scored one and stole its generation
/// slot during every streamed pass. Measured on his 0808 index: 146 unscored
/// assets were entering cohesion as perfect fits with the readiness gate
/// already stood down.
@Suite
struct CohesionNeutralFitTests {
    @Test
    func unscoredMembersCarryNoOpinion() {
        // Six scored members of one mediocre-cohesion story...
        let scoredIDs = (0..<6).map { "scored-\($0)" }
        var signals = Dictionary(uniqueKeysWithValues: scoredIDs.enumerated().map {
            (
                $0.element,
                m2CGSignal(
                    $0.element,
                    // Spread wide enough that fits land mid-range, not 1.0.
                    vector: [0.1 + Double($0.offset) * 0.11, 0.5 - Double($0.offset) * 0.08],
                    label: "outing"
                )
            )
        })
        let scoredOnly = ClusterCandidate(
            id: "scored-only",
            assetIDs: scoredIDs,
            lens: .outing,
            confidence: 0.9,
            features: ClusterFeatures()
        )
        let scoredScore = CohesionJudge.judge(
            cluster: scoredOnly, signals: signals
        ).clusters[0].cohesionScore ?? 0

        // ...plus six unscored ghosts: the score may not move UP.
        let ghostIDs = (0..<6).map { "ghost-\($0)" }
        let mixed = ClusterCandidate(
            id: "mixed",
            assetIDs: scoredIDs + ghostIDs,
            lens: .outing,
            confidence: 0.9,
            features: ClusterFeatures()
        )
        let mixedScore = CohesionJudge.judge(
            cluster: mixed, signals: signals
        ).clusters[0].cohesionScore ?? 0
        #expect(
            mixedScore <= scoredScore + 0.0001,
            "ghosts inflated cohesion: \(scoredScore) -> \(mixedScore)"
        )
        _ = signals
    }
}
