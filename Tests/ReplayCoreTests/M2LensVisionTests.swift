import Foundation
import Testing
@testable import ReplayCore

@Suite
struct M2LensVisionTests {
    @Test
    func everyLensAndPeopleV2ExtensionCanEmitDeterministically() {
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
                labels: asset.stableID == "hero" ? ["portrait"] : ["city"]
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
        #expect(!TripLens().discover(in: context).isEmpty)
        #expect(!OutingLens().discover(in: context).isEmpty)
        #expect(!PlaceAffinityLens().discover(in: context).isEmpty)
        #expect(!AnniversaryLens().discover(in: context).isEmpty)
        #expect(!SeasonLens().discover(in: context).isEmpty)
        #expect(HeroLens().discover(in: context).contains { $0.assetIDs == ["hero"] })
        #expect(!BurstStoryLens().discover(in: context).isEmpty)

        let people = PeopleLensV2(
            provider: M2LVPeopleProvider(ids: Array(assets.prefix(5).map(\.stableID)))
        ).discover(in: context)
        #expect(people.count == 1)
        #expect(people[0].lens == .peopleV2)

        let custom = LensEngine(lenses: [M2LVCustomLens()]).discover(in: context)
        #expect(custom.map(\.lens) == [.outing])
        #expect(custom.map(\.id) == ["custom-lens"])
        #expect(
            LensEngine().discover(in: context)
                == LensEngine().discover(in: context)
        )
    }

    @Test
    func tripLensKeepsConsecutiveRemoteCitiesTogetherButStopsAtARealHomeVisit() throws {
        let zone = TimeZone(identifier: "Atlantic/Reykjavik") ?? .gmt
        let home = Coordinate(latitude: 64.1466, longitude: -21.9426)
        let lisbon = Coordinate(latitude: 38.7223, longitude: -9.1393)
        let madrid = Coordinate(latitude: 40.4168, longitude: -3.7038)
        let paris = Coordinate(latitude: 48.8566, longitude: 2.3522)
        let rome = Coordinate(latitude: 41.9028, longitude: 12.4964)
        let amsterdam = Coordinate(latitude: 52.3676, longitude: 4.9041)
        let homeSupport = (0..<24).map {
            m2LVAsset(
                "trip-home-support-\($0)",
                m2LVDate(2024, 1, 1, 8, $0),
                home
            )
        }
        let lisbonDay = (0..<2).map {
            m2LVAsset("lisbon-\($0)", m2LVDate(2024, 6, 2, 10, $0), lisbon)
        }
        let importSingleton = m2LVAsset(
            "home-import",
            m2LVDate(2024, 6, 2, 18),
            home
        )
        let madridDay = (0..<2).map {
            m2LVAsset("madrid-\($0)", m2LVDate(2024, 6, 3, 10, $0), madrid)
        }
        let parisDay = (0..<2).map {
            m2LVAsset("paris-\($0)", m2LVDate(2024, 6, 4, 10, $0), paris)
        }
        let homeVisit = (0..<4).map {
            m2LVAsset("home-visit-\($0)", m2LVDate(2024, 6, 4, 20, $0), home)
        }
        let romeDay = (0..<2).map {
            m2LVAsset("rome-\($0)", m2LVDate(2024, 6, 5, 10, $0), rome)
        }
        let amsterdamDay = (0..<2).map {
            m2LVAsset("amsterdam-\($0)", m2LVDate(2024, 6, 6, 10, $0), amsterdam)
        }
        let firstTripAssets = lisbonDay + madridDay + parisDay
        let secondTripAssets = romeDay + amsterdamDay
        let sessions = [
            m2LVSession("lisbon", lisbonDay, zone: zone),
            m2LVSession("home-import", [importSingleton], zone: zone),
            m2LVSession("madrid", madridDay, zone: zone),
            m2LVSession("paris", parisDay, zone: zone),
            m2LVSession("home-visit", homeVisit, zone: zone),
            m2LVSession("rome", romeDay, zone: zone),
            m2LVSession("amsterdam", amsterdamDay, zone: zone)
        ]
        let assets = homeSupport
            + firstTripAssets
            + [importSingleton]
            + homeVisit
            + secondTripAssets
        let context = LensContext(
            assets: assets,
            sessions: sessions,
            deviceTimeZone: zone
        )

        let trips = TripLens().discover(in: context)
        #expect(trips.count == 2)
        #expect(trips.contains { Set($0.assetIDs) == Set(firstTripAssets.map(\.stableID)) })
        #expect(trips.contains { Set($0.assetIDs) == Set(secondTripAssets.map(\.stableID)) })
        #expect(trips.allSatisfy { !$0.assetIDs.contains(importSingleton.stableID) })
        #expect(trips.allSatisfy { Set($0.assetIDs).isDisjoint(with: homeVisit.map(\.stableID)) })

        let reordered = TripLens().discover(
            in: LensContext(
                assets: Array(assets.reversed()),
                sessions: Array(sessions.reversed()),
                deviceTimeZone: zone
            )
        )
        #expect(reordered == trips)

        var strictGap = TuningConfiguration.default
        strictGap.tripMaximumInterSessionGap = 12 * 60 * 60
        let splitByConfiguredGap = TripLens().discover(
            in: LensContext(
                assets: assets,
                sessions: sessions,
                deviceTimeZone: zone,
                configuration: strictGap
            )
        )
        #expect(splitByConfiguredGap.isEmpty)

        var maximumDays = TuningConfiguration.default
        maximumDays.tripMaximumDays = 2
        let cappedTrips = TripLens().discover(
            in: LensContext(
                assets: assets,
                sessions: sessions,
                deviceTimeZone: zone,
                configuration: maximumDays
            )
        )
        #expect(cappedTrips.count == 1)
        #expect(Set(cappedTrips[0].assetIDs) == Set(secondTripAssets.map(\.stableID)))
    }

    @Test
    func tripLensDeduplicatesRepeatedExactAssetRuns() {
        let zone = TimeZone(identifier: "Atlantic/Reykjavik") ?? .gmt
        let home = Coordinate(latitude: 64.1466, longitude: -21.9426)
        let away = Coordinate(latitude: 38.7223, longitude: -9.1393)
        let homeSupport = (0..<20).map {
            m2LVAsset(
                "dedupe-home-\($0)",
                m2LVDate(2024, 1, 2, 8, $0),
                home
            )
        }
        let firstDay = (0..<2).map {
            m2LVAsset("dedupe-away-a-\($0)", m2LVDate(2024, 7, 1, 10, $0), away)
        }
        let secondDay = (0..<2).map {
            m2LVAsset("dedupe-away-b-\($0)", m2LVDate(2024, 7, 2, 10, $0), away)
        }
        let homeVisit = (0..<3).map {
            m2LVAsset("dedupe-visit-\($0)", m2LVDate(2024, 7, 3, 10, $0), home)
        }
        let firstSession = m2LVSession("first-copy-a", firstDay, zone: zone)
        let secondSession = m2LVSession("first-copy-b", secondDay, zone: zone)
        var duplicateFirst = m2LVSession("second-copy-a", firstDay, zone: zone)
        duplicateFirst.startDate = m2LVDate(2024, 7, 4, 10)
        duplicateFirst.endDate = m2LVDate(2024, 7, 4, 11)
        var duplicateSecond = m2LVSession("second-copy-b", secondDay, zone: zone)
        duplicateSecond.startDate = m2LVDate(2024, 7, 5, 10)
        duplicateSecond.endDate = m2LVDate(2024, 7, 5, 11)
        let sessions = [
            firstSession,
            secondSession,
            m2LVSession("dedupe-home-visit", homeVisit, zone: zone),
            duplicateFirst,
            duplicateSecond
        ]
        let assets = homeSupport + firstDay + secondDay + homeVisit
        let context = LensContext(
            assets: assets,
            sessions: sessions,
            deviceTimeZone: zone
        )

        let trips = TripLens().discover(in: context)
        #expect(trips.count == 1)
        #expect(Set(trips[0].assetIDs) == Set((firstDay + secondDay).map(\.stableID)))
        #expect(
            TripLens().discover(
                in: LensContext(
                    assets: Array(assets.reversed()),
                    sessions: Array(sessions.reversed()),
                    deviceTimeZone: zone
                )
            ) == trips
        )
    }

    @Test
    func tripLensTreatsEverySustainedResidenceAsHome() {
        let zone = TimeZone(identifier: "Atlantic/Reykjavik") ?? .gmt
        let reykjavik = Coordinate(latitude: 64.1466, longitude: -21.9426)
        let newYork = Coordinate(latitude: 40.7128, longitude: -74.0060)
        let lisbon = Coordinate(latitude: 38.7223, longitude: -9.1393)
        let reykjavikResidence = (0..<21).map {
            m2LVAsset(
                "residence-reykjavik-\($0)",
                m2LVDate(2024, 1, 1, 9).addingTimeInterval(Double($0) * 86_400),
                reykjavik
            )
        }
        let newYorkResidence = (0..<21).map {
            m2LVAsset(
                "residence-new-york-\($0)",
                m2LVDate(2024, 2, 1, 9).addingTimeInterval(Double($0) * 86_400),
                newYork
            )
        }
        let tripDays = (0..<3).map { day in
            (0..<2).map {
                m2LVAsset(
                    "residence-trip-\(day)-\($0)",
                    m2LVDate(2024, 3, 1 + day, 9, $0),
                    lisbon
                )
            }
        }
        let sessions = [
            m2LVSession(
                "new-york-residence-a",
                [newYorkResidence[19]],
                zone: zone
            ),
            m2LVSession(
                "new-york-residence-b",
                [newYorkResidence[20]],
                zone: zone
            )
        ] + tripDays.enumerated().map {
            m2LVSession("sustained-home-trip-\($0.offset)", $0.element, zone: zone)
        }
        let context = LensContext(
            assets: reykjavikResidence + newYorkResidence + tripDays.flatMap { $0 },
            sessions: sessions,
            deviceTimeZone: zone
        )

        let trips = TripLens().discover(in: context)
        #expect(trips.count == 1)
        #expect(Set(trips[0].assetIDs) == Set(tripDays.flatMap { $0 }.map(\.stableID)))
        #expect(
            trips[0].assetIDs.allSatisfy {
                !$0.hasPrefix("residence-new-york")
            }
        )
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
        let session = m2LVSession("sydney", assets, zone: TimeZone(identifier: "Australia/Sydney")!)
        let clusters = SeasonLens().discover(
            in: LensContext(
                assets: assets,
                sessions: [session],
                deviceTimeZone: .gmt
            )
        )
        #expect(clusters.first?.features.season == .winter)
    }
}

private struct M2LVPeopleProvider: PeopleIdentityProviding {
    var ids: [String]
    func identityGroups(for assetIDs: [String]) -> [PeopleIdentityGroup] {
        [PeopleIdentityGroup(identityID: "person-a", assetIDs: ids, confidence: 0.9)]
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
struct DayLensTests {
    /// A sparse day: a few frames at lunch, a few more that evening. The
    /// three-hour session cut splits this into fragments that are individually
    /// too small for any archetype, so before DayLens the whole day was
    /// unreachable except through calendar-bucket lenses.
    @Test
    func sparseDayIsRecoveredAsOneStory() {
        var assets: [AssetRecord] = []
        for index in 0..<3 {
            assets.append(
                m2LVAsset(
                    "lunch-\(index)",
                    m2LVDate(2026, 5, 12, 12, index * 4),
                    Coordinate(latitude: 64.14, longitude: -21.94)
                )
            )
        }
        for index in 0..<3 {
            assets.append(
                m2LVAsset(
                    "evening-\(index)",
                    m2LVDate(2026, 5, 12, 20, index * 4),
                    Coordinate(latitude: 64.15, longitude: -21.92)
                )
            )
        }

        let sessions = SessionClusterer.cluster(
            assets,
            configuration: .default,
            deviceTimeZone: TimeZone(identifier: "Atlantic/Reykjavik") ?? .gmt
        )
        #expect(sessions.count == 2, "the gap must split this day into fragments")
        // Each fragment is a fraction of the day. This used to also assert the
        // fragments were below `outingMinimumAssets` — true when that floor was
        // six, false now that an outing may be two frames. What DayLens is for
        // survives the change: the day is one story, and neither fragment on
        // its own is it.
        #expect(sessions.allSatisfy { $0.assetIDs.count == 3 })

        let context = LensContext(
            assets: assets,
            sessions: sessions,
            deviceTimeZone: TimeZone(identifier: "Atlantic/Reykjavik") ?? .gmt
        )
        let clusters = DayLens().discover(in: context)
        #expect(clusters.count == 1)
        #expect(clusters.first?.assetIDs.count == 6)
        #expect(clusters.first?.lens == .day)
    }

    /// One dense session already tells this day as an Outing, so DayLens must
    /// stay silent rather than duplicate the same moment under a second lens.
    @Test
    func denseSingleSessionDayIsLeftToTheOutingLens() {
        let assets = (0..<8).map { index in
            m2LVAsset(
                "party-\(index)",
                m2LVDate(2026, 5, 12, 19, index * 6),
                Coordinate(latitude: 64.14, longitude: -21.94)
            )
        }
        let sessions = SessionClusterer.cluster(
            assets,
            configuration: .default,
            deviceTimeZone: TimeZone(identifier: "Atlantic/Reykjavik") ?? .gmt
        )
        #expect(sessions.count == 1)

        let context = LensContext(
            assets: assets,
            sessions: sessions,
            deviceTimeZone: TimeZone(identifier: "Atlantic/Reykjavik") ?? .gmt
        )
        #expect(DayLens().discover(in: context).isEmpty)
        #expect(!OutingLens().discover(in: context).isEmpty)
    }

    /// Below the floor a day is incidental, not a story.
    @Test
    func thinDayIsNotAStory() {
        let assets = (0..<3).map { index in
            m2LVAsset(
                "thin-\(index)",
                m2LVDate(2026, 5, 12, 9 + index * 5, 0),
                nil
            )
        }
        let context = LensContext(
            assets: assets,
            sessions: SessionClusterer.cluster(assets, configuration: .default),
            deviceTimeZone: .gmt
        )
        #expect(DayLens().discover(in: context).isEmpty)
    }
}

@Suite
struct UtilityCorroborationTests {
    /// Measured on a real camera roll, Vision flags `isUtility` on roughly half
    /// of all photos — most with no text and an aesthetic score near the
    /// library median. Trusting the flag alone discarded ordinary snapshots and
    /// starved the feed, so it now requires corroborating evidence.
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
