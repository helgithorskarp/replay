import Foundation
import Testing
@testable import ReplayCore

@Suite
struct M2LensVisionTests {
    /// Somebody holds the button down twelve times in one minute. Which burst gets which
    /// name must not hang on the order a dictionary gives them out in.
    @Test
    func burstsOfOneMinuteKeepTheirNames() {
        let assets = (0..<12).flatMap { burst in
            (0..<2).map { shot in
                AssetRecord(
                    stableID: "b\(burst)-\(shot)",
                    creationDate: m2LVDate(2024, 10, 1, 12)
                        .addingTimeInterval(Double(burst * 4 + shot)),
                    burstID: "burst-\(burst)"
                )
            }
        }
        func named(_ assets: [AssetRecord]) -> [String: [String]] {
            Dictionary(uniqueKeysWithValues: BurstStoryLens().discover(
                in: LensContext(assets: assets, sessions: [])
            ).map { ($0.id, $0.assetIDs) })
        }
        let first = named(assets)
        #expect(first.count == 12)
        #expect(first.first { !$0.key.dropFirst(6).contains("-") }?.value == ["b0-0", "b0-1"])
        for _ in 0..<5 { #expect(named(assets.reversed()) == first) }
    }

    @Test
    func heroBurstAndCustomLensesEmit() {
        let zone = TimeZone(identifier: "Atlantic/Reykjavik") ?? .gmt
        let home = Coordinate(latitude: 64.1466, longitude: -21.9426)
        let away = Coordinate(latitude: 38.7223, longitude: -9.1393)
        var assets: [AssetRecord] = []
        var signals: [String: VisionSignals] = [:]
        var sessions: [Session] = []

        for index in 0..<30 {
            let date = m2LVDate(2022 + index / 12, index % 12 + 1, 10, 19)
            let asset = m2LVAsset("home-\(index)", date, home)
            assets.append(asset)
            signals[asset.stableID] = m2LVSignal(asset.stableID, score: 0.55)
            sessions.append(m2LVSession("home-session-\(index)", [asset], zone: zone))
        }
        for day in 0..<3 {
            var tripDay: [AssetRecord] = []
            for index in 0..<8 {
                let asset = m2LVAsset(
                    "trip-\(day)-\(index)",
                    m2LVDate(2024, 6, 2 + day, 10, index * 4),
                    away,
                    media: index == 0 ? .video : .photo
                )
                tripDay.append(asset)
                assets.append(asset)
                signals[asset.stableID] = m2LVSignal(
                    asset.stableID,
                    score: 0.70 + Double(index) / 100,
                    labels: ["travel", "architecture"]
                )
            }
            sessions.append(m2LVSession("trip-day-\(day)", tripDay, zone: zone))
        }
        let anniversaryA = m2LVAsset("anniversary-a", m2LVDate(2021, 8, 14, 12), home)
        let anniversaryB = m2LVAsset("anniversary-b", m2LVDate(2024, 8, 14, 12), home)
        let hero = m2LVAsset("hero", m2LVDate(2024, 9, 9, 12), home)
        let burst = (0..<4).map {
            AssetRecord(
                stableID: "burst-\($0)",
                creationDate: m2LVDate(2024, 10, 1, 12, $0),
                coordinate: home,
                timeZoneIdentifier: zone.identifier,
                burstID: "burst-one"
            )
        }
        for asset in [anniversaryA, anniversaryB, hero] + burst {
            assets.append(asset)
            signals[asset.stableID] = m2LVSignal(
                asset.stableID,
                score: asset.stableID == "hero" ? 0.99 : 0.65,
                faces: asset.stableID == "hero" ? 1 : 0,
                labels: asset.stableID == "hero" ? ["mountain"] : ["city"]
            )
        }
        sessions.append(m2LVSession("anniversary", [anniversaryA, anniversaryB], zone: zone))
        sessions.append(m2LVSession("hero", [hero], zone: zone))
        sessions.append(m2LVSession("burst", burst, zone: zone))

        let context = LensContext(
            assets: assets,
            sessions: sessions,
            signals: signals,
            referenceDate: m2LVDate(2026, 8, 14, 12),
            deviceTimeZone: zone
        )
        #expect(HeroLens().discover(in: context).contains { $0.assetIDs == ["hero"] })
        #expect(!BurstStoryLens().discover(in: context).isEmpty)

        let custom = LensEngine(lenses: [M2LVCustomLens()]).discover(in: context)
        #expect(custom.map(\.lens) == [.outing])
        #expect(custom.map(\.id) == ["custom-lens"])
    }

    @Test
    func promisePlanPrioritizesConfidenceAndDeduplicatesBudget() {
        let date = m2LVDate(2024, 1, 1, 12)
        let assets = (0..<6).map {
            m2LVAsset("promise-\($0)", date.addingTimeInterval(Double($0)), nil)
        }
        let features = ClusterFeatures()
        let low = ClusterCandidate(
            id: "low",
            assetIDs: ["promise-0", "promise-1", "promise-2"],
            lens: .season,
            confidence: 0.2,
            features: features
        )
        let high = ClusterCandidate(
            id: "high",
            assetIDs: ["promise-2", "promise-3", "promise-4", "promise-5"],
            lens: .trip,
            confidence: 0.95,
            features: features
        )
        let plan = VisionPromisePrioritizer.plan(
            clusters: [low, high],
            assets: assets,
            referenceDate: m2LVDate(2026, 1, 1, 12),
            assetBudget: 5
        )
        #expect(plan.requests.first?.clusterID == "high")
        #expect(plan.orderedAssetIDs.count == 5)
        #expect(Set(plan.orderedAssetIDs).count == plan.orderedAssetIDs.count)
        #expect(plan.requests.first?.components["lensConfidence"] != nil)

        let resumed = VisionPromisePrioritizer.plan(
            clusters: [low, high],
            assets: assets,
            referenceDate: m2LVDate(2026, 1, 1, 12),
            alreadyScoredAssetIDs: Set(high.assetIDs),
            assetBudget: 2
        )
        #expect(resumed.orderedAssetIDs == ["promise-0", "promise-1"])
    }

    @Test
    func dedupeRecordsUtilityAndSiblingWithoutCollapsingAnEvent() {
        let start = m2LVDate(2024, 5, 1, 12)
        let assets = [
            m2LVAsset("keeper", start, nil),
            m2LVAsset("duplicate", start.addingTimeInterval(2), nil),
            m2LVAsset("event-later", start.addingTimeInterval(180), nil),
            m2LVAsset("utility", start.addingTimeInterval(240), nil)
        ]
        let signals = [
            "keeper": m2LVSignal("keeper", score: 0.9, vector: [0.2, 0.2]),
            "duplicate": m2LVSignal("duplicate", score: 0.5, vector: [0.21, 0.2]),
            "event-later": m2LVSignal("event-later", score: 0.7, vector: [0.205, 0.2]),
            // A real utility capture carries evidence of being one. Vision's
            // `isUtility` flag alone is not enough — it fires on about half of
            // an ordinary camera roll — so the policy requires corroboration
            // and this fixture supplies the dense text of a document.
            "utility": VisionSignals(
                assetID: "utility",
                aestheticScore: 0.8,
                isUtility: true,
                textRegionCount: 14,
                textRegionCoverage: 0.31
            )
        ]
        let session = m2LVSession("dedupe-session", assets, zone: .gmt)
        let result = CoreDedupePolicy.run(
            assets: assets,
            sessions: [session],
            signals: signals
        )
        #expect(result.availableAssetIDs.contains("keeper"))
        #expect(result.availableAssetIDs.contains("event-later"))
        #expect(result.siblingsByKeptID["keeper"] == ["duplicate"])
        #expect(result.decisions.count == assets.count)
        #expect({
            guard case .junk(reason: .utilityVision)? = result.decision(for: "utility")?.disposition
            else { return false }
            return true
        }())

        let survivors = assets.filter { result.availableAssetIDs.contains($0.stableID) }
        let second = CoreDedupePolicy.run(
            assets: survivors,
            sessions: [m2LVSession("survivors", survivors, zone: .gmt)],
            signals: signals
        )
        #expect(second.availableAssetIDs == result.availableAssetIDs)
    }

    @Test
    func southernHemisphereJuneIsWinter() {
        let sydney = Coordinate(latitude: -33.8688, longitude: 151.2093)
        let assets = (0..<3).map {
            m2LVAsset(
                "sydney-\($0)",
                m2LVDate(2024, 6, 10 + $0, 12),
                sydney
            )
        }
        for asset in assets {
            let season = ReplayMath.season(
                for: asset.creationDate,
                timeZone: TimeZone(identifier: "Australia/Sydney")!,
                latitude: sydney.latitude
            )
            #expect(season.0 == .winter)
        }
    }
}

private struct M2LVCustomLens: ReplayLens {
    let lensType: LensType = .outing
    func discover(in context: LensContext) -> [ClusterCandidate] {
        [
            ClusterCandidate(
                id: "custom-lens",
                assetIDs: Array(context.assets.prefix(2).map(\.stableID)),
                lens: lensType,
                confidence: 1,
                features: ClusterFeatures()
            )
        ]
    }
}

private func m2LVDate(
    _ year: Int,
    _ month: Int,
    _ day: Int,
    _ hour: Int,
    _ minute: Int = 0
) -> Date {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .gmt
    return calendar.date(
        from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute)
    )!
}

private func m2LVAsset(
    _ id: String,
    _ date: Date,
    _ coordinate: Coordinate?,
    media: MediaType = .photo
) -> AssetRecord {
    AssetRecord(
        stableID: id,
        creationDate: date,
        coordinate: coordinate,
        timeZoneIdentifier: "Atlantic/Reykjavik",
        mediaType: media,
        duration: media == .video ? 12 : 0
    )
}

private func m2LVSignal(
    _ id: String,
    score: Double,
    faces: Int = 0,
    labels: [String] = ["city"],
    vector: [Double] = [0.2, 0.3]
) -> VisionSignals {
    VisionSignals(
        assetID: id,
        aestheticScore: score,
        faceRects: Array(
            repeating: NormalizedRect(x: 0.35, y: 0.3, width: 0.2, height: 0.2),
            count: faces
        ),
        sceneLabels: labels.map { SceneLabel($0, confidence: 0.8) },
        featureVector: vector
    )
}

private func m2LVSession(
    _ id: String,
    _ assets: [AssetRecord],
    zone: TimeZone
) -> Session {
    Session(
        id: id,
        assetIDs: assets.map(\.stableID),
        startDate: assets.map(\.creationDate).min()!,
        endDate: assets.map(\.creationDate).max()!,
        representativeCoordinate: assets.compactMap(\.coordinate).first,
        localTimeZoneIdentifier: zone.identifier
    )
}

@Suite
struct UtilityCorroborationTests {
    /// Vision flags `isUtility` on roughly half of ordinary photos, most with no text and a
    /// middling aesthetic score, so the flag alone is not enough and needs corroboration.
    @Test
    func ordinaryPhotoFlaggedUtilityByVisionSurvives() {
        let asset = m2LVAsset("ordinary", m2LVDate(2024, 5, 1, 12), nil)
        let signals = [
            "ordinary": VisionSignals(
                assetID: "ordinary",
                aestheticScore: 0.62,
                isUtility: true,
                textRegionCount: 0,
                textRegionCoverage: 0
            )
        ]
        let result = CoreDedupePolicy.run(
            assets: [asset],
            sessions: [m2LVSession("s", [asset], zone: .gmt)],
            signals: signals
        )
        #expect(result.availableAssetIDs.contains("ordinary"))
    }

    /// A dim photo of people would otherwise fall through the aesthetic ceiling
    /// that corroborates `isUtility`. Faces are decisive evidence of a real
    /// memory, so they veto that path. Genuine document detection
    /// (`isSemanticUtility`, dense text) is a separate rule and still applies.
    @Test
    func dimPhotoWithFacesIsNotTreatedAsUtility() {
        let asset = m2LVAsset("people", m2LVDate(2024, 5, 1, 12), nil)
        var signal = m2LVSignal("people", score: 0.20, faces: 2)
        signal.isUtility = true
        signal.textRegionCount = 0
        signal.textRegionCoverage = 0
        let result = CoreDedupePolicy.run(
            assets: [asset],
            sessions: [m2LVSession("s", [asset], zone: .gmt)],
            signals: ["people": signal]
        )
        #expect(result.availableAssetIDs.contains("people"))
    }

    /// A genuinely poor frame that Vision also calls utility stays junk.
    @Test
    func lowQualityUtilityFrameIsStillJunk() {
        let asset = m2LVAsset("bad", m2LVDate(2024, 5, 1, 12), nil)
        let signals = [
            "bad": VisionSignals(
                assetID: "bad",
                aestheticScore: 0.18,
                isUtility: true,
                textRegionCount: 0,
                textRegionCoverage: 0
            )
        ]
        let result = CoreDedupePolicy.run(
            assets: [asset],
            sessions: [m2LVSession("s", [asset], zone: .gmt)],
            signals: signals
        )
        #expect(!result.availableAssetIDs.contains("bad"))
    }
}
