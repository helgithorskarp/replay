import Foundation
import Testing
@testable import ReplayCore

/// The split rule reaches every post, including those behind a split.
///
/// A post inside the opening window cannot have its parts placed next to it, so they go
/// to the end of the opening. The cursor in `splitIncoherentPosts` must not follow them
/// there and skip the posts in between. Seven unions of strangers test this.
@Suite(.serialized)
struct PostCoherenceSplitTests {
    @Test
    func everyPostIsExaminedWhenASplitLandsInsideTheOpeningWindow() throws {
        let posts = 7
        var assets: [AssetRecord] = []
        var candidates: [PostCandidate] = []
        var clusters: [ClusterCandidate] = []
        for post in 0..<posts {
            // Distinct years per post, so nothing upstream merges them.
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
        // No feature vectors, so ATTACH's subject clause never fires.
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

        // Every original bag is reached, not just those outside the opening.
        let parts = ranked.posts.filter {
            $0.provenance.clusterID.contains(":part-")
        }
        let split = Set(
            parts.map { $0.provenance.clusterID.components(separatedBy: ":part-")[0] }
        )
        #expect(split.count == posts)
        #expect(parts.count == posts)
        #expect(ranked.posts.count == posts * 2)

        // Nothing that ships is a union of strangers.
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

    /// Two unrelated frames make each component 50%, a union of strangers. With
    /// nothing larger to lift, each becomes its own post despite the three-frame floor
    /// and singleton components. Neither frame may be deleted.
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
        // The two posts do not share a headline.
        #expect(Set(ranked.posts.map(\.headline)).count == 2)
    }

    /// Evenings on one sofa, and the pet held up to the camera on another day. A good
    /// picture of the pet stays in its collection whatever it looks like; one that is not
    /// of the pet, or that nobody would stop for, still leaves.
    @Test
    func aPortraitWithThePetStaysInItsCollection() throws {
        func shown(_ label: String, worth: Double, cluster id: String) throws -> Bool {
            let sofa = (0..<4).map { csAsset("sofa-\($0)", csDate(2025, 2 + $0, 3)) }
            let assets = sofa + [csAsset("held up", csDate(2025, 9, 9))]
            let cluster = ClusterCandidate(
                id: id, assetIDs: assets.map(\.stableID), lens: .day, confidence: 0.9,
                features: ClusterFeatures(span: 200 * 86_400), cohesionScore: 0.9
            )
            func print(_ axis: Int, _ tilt: Double) -> [Double] {
                (0..<32).map { $0 == axis ? cos(tilt) : $0 == axis + 1 ? sin(tilt) : 0 }
            }
            var signals: [String: VisionSignals] = [:]
            for (n, asset) in assets.enumerated() {
                let isPortrait = n == sofa.count
                signals[asset.stableID] = VisionSignals(
                    assetID: asset.stableID, aestheticScore: 0.8,
                    sceneLabels: [
                        SceneLabel(isPortrait ? label : "dog", confidence: 0.6),
                        SceneLabel("animal", confidence: 0.6),
                    ],
                    featureVector: print(isPortrait ? 20 : 0, isPortrait ? 0 : 0.6 * Double(n % 2))
                )
            }
            var configuration = TuningConfiguration.default
            configuration.openingCount = 0
            let ranked = FeedRanker.rank(
                try PostMaterializer.prepare(
                    candidates: [csCandidate("pet", cluster: cluster, assets: assets)],
                    tracks: [csTrack()]
                ),
                context: RankingContext(
                    assets: assets, signals: signals, clusters: [cluster],
                    referenceDate: csDate(2026, 1, 1), configuration: configuration,
                    worthByID: Dictionary(uniqueKeysWithValues: assets.map {
                        ($0.stableID, $0.stableID == "held up" ? worth : 0.7)
                    })
                )
            )
            let all = Set(ranked.posts.flatMap(\.orderedAssetIDs))
            #expect(all.contains { $0.hasPrefix("sofa") })
            return all.contains("held up")
        }
        #expect(try shown("dog", worth: 0.8, cluster: "subject:dog:2025M01"))
        #expect(try !shown("dog", worth: 0.5, cluster: "subject:dog:2025M01"))
        #expect(try !shown("outdoor", worth: 0.8, cluster: "subject:dog:2025M01"))
        #expect(try !shown("dog", worth: 0.8, cluster: "subject:cat:2025M01"))
    }

    /// Two frames far apart are what a `thenAndNow` is, so it is exempt.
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

    /// Two strangers on a page of leftovers, told as two posts.
    private func strangers(
        _ first: AssetRecord, _ second: AssetRecord, state: FeedState = FeedState()
    ) throws -> [PostSpec] {
        let assets = [first, second]
        let cluster = ClusterCandidate(
            id: "quarter:2025-Q3:residue", assetIDs: assets.map(\.stableID), lens: .season,
            confidence: 0.9, features: ClusterFeatures(span: 77 * 86_400), cohesionScore: 0.9
        )
        var configuration = TuningConfiguration.default
        configuration.openingCount = 0
        configuration.maximumFeedPosts = 40
        configuration.maximumHeroFraction = 0.9
        return FeedRanker.rank(
            try PostMaterializer.prepare(
                candidates: [csCandidate("residue", cluster: cluster, assets: assets)],
                tracks: [csTrack()]
            ),
            context: RankingContext(
                assets: assets,
                signals: Dictionary(uniqueKeysWithValues: assets.map {
                    ($0.stableID, VisionSignals(
                        assetID: $0.stableID, aestheticScore: 0.8,
                        sceneLabels: [SceneLabel("outdoor", confidence: 0.85)]
                    ))
                }),
                clusters: [cluster], feedState: state, referenceDate: csDate(2026, 1, 1),
                configuration: configuration
            )
        ).posts
    }

    /// Other photographs under the id of a part somebody hid would go with it, and under that
    /// of a loved one they would wear its heart.
    @Test(arguments: [true, false])
    func aPartNeverTakesTheIDOfWhatSomebodyChose(isHidden: Bool) throws {
        let one = csAsset("baby-iceland", csDate(2025, 7, 4))
        let other = csAsset("baby-california", csDate(2025, 9, 19))
        let part = try #require(try strangers(one, other).first { $0.id.contains("#part") })
        var state = FeedState()
        if isHidden {
            state.readerChoices.hide(
                HiddenChoice(post: part, hiddenAt: csDate(2025, 12, 1), isStory: true)
            )
        } else {
            state.readerChoices.love(part, at: csDate(2025, 12, 1))
        }

        let others = try strangers(
            csAsset("baby-iceland-2", csDate(2025, 7, 6)),
            csAsset("baby-greece", csDate(2025, 9, 21)), state: state
        )
        #expect(others.count == 2)
        #expect(!others.contains { $0.id == part.id })
        #expect(!others.contains(where: state.readerChoices.hasAHeart))

        // The very same part is still known by its id.
        #expect(try strangers(one, other, state: state).contains { $0.id == part.id })
    }

    /// A rerun may not mint a part id the queue already holds: duplicate identifiers crash
    /// the feed's diffable snapshot.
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

        // A later merge, fold or trim can consume the anchor while the part stays queued.
        var state = FeedState()
        state.queue = first.posts.filter { $0.id.contains("#part") }
        #expect(!state.queue.isEmpty, "the scenario must retain a minted part")

        // A rerun rebuilds the same candidate id, its membership drifting as more assets are
        // scored. Part ids are positional (`#part1`), so a different stranger would wear the
        // retained post's identity.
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

    /// One picture of a supper is taken before midnight and one after it: two occasions on
    /// two dates, and one evening. Somewhere else, or hours later, or only at the turn of the
    /// day by another clock, they stay two things.
    @Test(arguments: [
        (minutes: 23.0, from: 10.0, to: 10.0, isOne: true),
        (minutes: 23.0, from: nil, to: nil, isOne: true),
        (minutes: 23.0, from: 10.0, to: 10.41, isOne: false),
        (minutes: 23.0, from: 10.0, to: nil, isOne: false),
        (minutes: 180.0, from: 10.0, to: 10.0, isOne: false),
    ] as [(minutes: Double, from: Double?, to: Double?, isOne: Bool)])
    func aSupperPastMidnightIsOnePost(
        minutes: Double, from: Double?, to: Double?, isOne: Bool
    ) throws {
        func picture(_ id: String, _ date: Date, _ latitude: Double?) -> AssetRecord {
            AssetRecord(
                stableID: id, creationDate: date,
                coordinate: latitude.map { Coordinate(latitude: $0, longitude: 10) }
            )
        }
        let late = csDate(2025, 5, 20, 23).addingTimeInterval(54 * 60)
        let assets = [
            picture("before", late, from),
            picture("after", late.addingTimeInterval(minutes * 60), to),
        ]
        let cluster = ClusterCandidate(
            id: "trip:2025-05-20:2025-05-21", assetIDs: assets.map(\.stableID), lens: .trip,
            confidence: 0.9, features: ClusterFeatures(span: minutes * 60), cohesionScore: 0.9
        )
        var configuration = TuningConfiguration.default
        configuration.openingCount = 0
        configuration.maximumHeroFraction = 0.9
        let ranked = FeedRanker.rank(
            try PostMaterializer.prepare(
                candidates: [csCandidate("trip", cluster: cluster, assets: assets)],
                tracks: [csTrack()]
            ),
            context: RankingContext(
                assets: assets,
                signals: Dictionary(uniqueKeysWithValues: assets.map {
                    ($0.stableID, VisionSignals(
                        assetID: $0.stableID, aestheticScore: 0.8,
                        sceneLabels: [SceneLabel("outdoor", confidence: 0.85)]
                    ))
                }),
                clusters: [cluster], referenceDate: csDate(2026, 1, 1),
                deviceTimeZone: .gmt, configuration: configuration,
                eventOfAsset: ["before": "event-a", "after": "event-b"]
            )
        )
        #expect(ranked.posts.count == (isOne ? 1 : 2))
        #expect(Set(ranked.posts.flatMap(\.orderedAssetIDs)) == ["before", "after"])
    }

    /// Five pictures of a dinner, two of a walk after midnight, three on the beach the next
    /// afternoon. The night belongs to the evening, so the beach shares no day with it and
    /// is a post of its own.
    @Test
    func theNextAfternoonIsNotPartOfTheEvening() throws {
        let taken: [(id: String, hour: Double, event: String)] = [
            ("dinner0", 21, "dinner"), ("dinner1", 21.5, "dinner"), ("dinner2", 22, "dinner"),
            ("dinner3", 22.5, "dinner"), ("dinner4", 23.4, "dinner"),
            ("walk0", 24.2, "walk"), ("walk1", 24.4, "walk"),
            ("beach0", 38, "beach"), ("beach1", 38.3, "beach"), ("beach2", 38.6, "beach"),
        ]
        let assets = taken.map {
            AssetRecord(
                stableID: $0.id,
                creationDate: csDate(2025, 5, 20, 0).addingTimeInterval($0.hour * 3_600),
                coordinate: Coordinate(latitude: 10, longitude: 10)
            )
        }
        let cluster = ClusterCandidate(
            id: "trip:2025-05-20:2025-05-21", assetIDs: assets.map(\.stableID), lens: .trip,
            confidence: 0.9, features: ClusterFeatures(span: 64_000), cohesionScore: 0.9
        )
        var configuration = TuningConfiguration.default
        configuration.openingCount = 0
        configuration.maximumHeroFraction = 0.9
        let ranked = FeedRanker.rank(
            try PostMaterializer.prepare(
                candidates: [csCandidate("trip", cluster: cluster, assets: assets)],
                tracks: [csTrack()]
            ),
            context: RankingContext(
                assets: assets,
                signals: Dictionary(uniqueKeysWithValues: assets.map {
                    ($0.stableID, VisionSignals(
                        assetID: $0.stableID, aestheticScore: 0.8,
                        sceneLabels: [SceneLabel("outdoor", confidence: 0.85)]
                    ))
                }),
                clusters: [cluster], referenceDate: csDate(2026, 1, 1),
                deviceTimeZone: .gmt, configuration: configuration,
                eventOfAsset: Dictionary(uniqueKeysWithValues: taken.map { ($0.id, $0.event) })
            )
        )
        let posts = ranked.posts.map { Set($0.orderedAssetIDs) }
        #expect(posts.count == 2)
        #expect(posts.contains(Set(taken.suffix(3).map(\.id))), "\(posts)")
        #expect(posts.contains(Set(taken.prefix(7).map(\.id))), "\(posts)")
    }

    /// Two chapters of one evening, and a morning whose page is built like the first. With
    /// too little left to keep every distance, the two pages alike stand next to each
    /// other, and not the evening twice in a row.
    @Test
    func twoTellingsOfOneOccasionArePartedBeforeTwoPagesAlike() throws {
        func post(_ id: String, _ event: String, _ date: Date, pictures: Int)
            -> (ClusterCandidate, [AssetRecord], PostCandidate) {
            let assets = (0..<pictures).map {
                AssetRecord(
                    stableID: "\(id)-\($0)",
                    creationDate: date.addingTimeInterval(Double($0) * 600),
                    pixelWidth: 4_032, pixelHeight: 3_024
                )
            }
            let cluster = ClusterCandidate(
                id: id, assetIDs: assets.map(\.stableID), lens: .outing,
                confidence: event == "evening" ? 0.9 : 0.3,
                features: ClusterFeatures(span: 3_600), cohesionScore: 0.9
            )
            var candidate = csCandidate(id, cluster: cluster, assets: assets)
            candidate.eventIDs = [event]
            return (cluster, assets, candidate)
        }
        let posts = [
            post("outing:evening:story-ch0", "evening", csDate(2024, 5, 4, 18), pictures: 3),
            post("outing:evening:story-ch1", "evening", csDate(2024, 5, 5, 15), pictures: 2),
            post("outing:morning", "morning", csDate(2025, 12, 9, 9), pictures: 3),
        ]
        let assets = posts.flatMap(\.1)
        var configuration = TuningConfiguration.default
        configuration.openingCount = 0
        configuration.maximumHeroFraction = 0.9
        let ranked = FeedRanker.rank(
            try PostMaterializer.prepare(candidates: posts.map(\.2), tracks: [csTrack()]),
            context: RankingContext(
                assets: assets,
                signals: Dictionary(uniqueKeysWithValues: assets.enumerated().map { at, asset in
                    // No picture looks like another.
                    (asset.stableID, VisionSignals(
                        assetID: asset.stableID,
                        aestheticScore: asset.stableID.contains("evening") ? 0.9 : 0.3,
                        sceneLabels: [SceneLabel("outdoor", confidence: 0.85)],
                        featureVector: assets.indices.map { $0 == at ? 1 : 0 }
                    ))
                }),
                clusters: posts.map(\.0), referenceDate: csDate(2026, 1, 1),
                deviceTimeZone: .gmt, configuration: configuration,
                eventOfAsset: Dictionary(uniqueKeysWithValues: posts.flatMap { post in
                    post.1.map { ($0.stableID, post.2.eventIDs![0]) }
                })
            )
        )
        let order = ranked.posts.map(\.provenance.clusterID)
        #expect(order.count == 3)
        #expect(order.dropFirst().first == "outing:morning", "\(order)")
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
