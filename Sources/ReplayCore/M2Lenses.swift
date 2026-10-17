import Foundation

public struct LensContext: Sendable {
    // `let`, not `var`: `assetsByID` and `sessionIDsByAssetID` are derived
    // from these at init, and a cached index next to a mutable source is a
    // stale-index trap.
    public let assets: [AssetRecord]
    public let sessions: [Session]
    /// Derived once. `EventLensBuilder.cluster` used to rebuild this map —
    /// 4,978 insertions — per cluster, per assembly, per rerun: 7 million
    /// insertions on the bootstrap assembly alone, the same bug the ranker
    /// already paid for (see the note at RankingPolicy's asset index).
    public let assetsByID: [String: AssetRecord]
    /// Sessions containing each asset, derived once for the same reason:
    /// the per-cluster full-session scan was the other half of that cost.
    public let sessionIDsByAssetID: [String: [String]]
    /// v4 atoms. Empty on the legacy bucket path; event lenses emit nothing
    /// without them.
    public var events: [CaptureEvent]
    public var signals: [String: VisionSignals]
    public var referenceDate: Date
    public var deviceTimeZone: TimeZone
    public var namedPlaces: [String: String]
    public var configuration: TuningConfiguration
    /// Pinned statistical population for percentile-calibrated lenses (hero
    /// eligibility); nil computes from the live context, the historical
    /// behavior. See `CalibrationPopulation`.
    public var calibration: CalibrationPopulation?

    public init(
        assets: [AssetRecord],
        sessions: [Session],
        events: [CaptureEvent] = [],
        signals: [String: VisionSignals] = [:],
        referenceDate: Date = Date(),
        deviceTimeZone: TimeZone = .current,
        namedPlaces: [String: String] = [:],
        configuration: TuningConfiguration = .default,
        calibration: CalibrationPopulation? = nil
    ) {
        self.assets = assets
        self.sessions = sessions
        // Traps on duplicate stableIDs, deliberately — the per-cluster map
        // this replaces used `uniqueKeysWithValues` too, and a silent
        // last-wins merge here would hide a real identity bug.
        assetsByID = Dictionary(
            uniqueKeysWithValues: assets.map { ($0.stableID, $0) }
        )
        var sessionIndex: [String: [String]] = [:]
        for session in sessions {
            for assetID in session.assetIDs {
                sessionIndex[assetID, default: []].append(session.id)
            }
        }
        sessionIDsByAssetID = sessionIndex
        self.events = events
        self.signals = signals
        self.referenceDate = referenceDate
        self.deviceTimeZone = deviceTimeZone
        self.namedPlaces = namedPlaces
        self.configuration = configuration
        self.calibration = calibration
    }
}

/// A lens is deliberately just a pure scan over an immutable library context.
/// Adding a new lens does not require changing the engine or any downstream type.
public protocol ReplayLens: Sendable {
    var lensType: LensType { get }
    func discover(in context: LensContext) -> [ClusterCandidate]
}

public struct LensEngine: Sendable {
    private let lenses: [any ReplayLens]

    public init(lenses: [any ReplayLens] = LensEngine.defaultLenses) {
        self.lenses = lenses
    }

    public static var defaultLenses: [any ReplayLens] {
        [
            TripLens(),
            OutingLens(),
            DayLens(),
            PlaceAffinityLens(),
            AnniversaryLens(),
            SeasonLens(),
            HeroLens(),
            BurstStoryLens(),
            PeopleLensV2()
        ]
    }

    public func discover(in context: LensContext) -> [ClusterCandidate] {
        lenses
            .flatMap { $0.discover(in: context) }
            .sorted {
                if $0.confidence != $1.confidence { return $0.confidence > $1.confidence }
                if $0.lens.rawValue != $1.lens.rawValue {
                    return $0.lens.rawValue < $1.lens.rawValue
                }
                return $0.id < $1.id
            }
    }
}

public struct TripLens: ReplayLens {
    public let lensType: LensType = .trip

    public init() {}

    /// Eligible when consecutive away-from-home sessions cover at least the
    /// configured number of local calendar days. Home is inferred independently
    /// for three-year eras so a relocation does not poison older trip detection.
    public func discover(in context: LensContext) -> [ClusterCandidate] {
        let assetsByID = Dictionary(uniqueKeysWithValues: context.assets.map { ($0.stableID, $0) })
        let sortedSessions = context.sessions.sorted {
            $0.startDate == $1.startDate ? $0.id < $1.id : $0.startDate < $1.startDate
        }
        let homes = homeCoordinatesByEra(context: context)
        var results: [ClusterCandidate] = []
        var emittedAssetSignatures: Set<String> = []

        func flush(_ sessions: [Session]) {
            guard !sessions.isEmpty else { return }
            var seenAssetIDs: Set<String> = []
            let runAssets = sessions
                .flatMap(\.assetIDs)
                .compactMap { assetsByID[$0] }
                .filter { seenAssetIDs.insert($0.stableID).inserted }
                .sorted {
                    $0.creationDate == $1.creationDate
                        ? $0.stableID < $1.stableID
                        : $0.creationDate < $1.creationDate
                }
            let dayKeys = Set(runAssets.map { asset -> String in
                let zone = ReplayMath.timeZone(for: asset, fallback: context.deviceTimeZone)
                let parts = ReplayMath.localComponents(
                    asset.creationDate,
                    timeZone: zone,
                    components: [.year, .month, .day]
                )
                return "\(parts.year ?? 0)-\(parts.month ?? 0)-\(parts.day ?? 0)"
            })
            guard dayKeys.count >= context.configuration.tripMinimumDays else { return }
            guard context.configuration.tripMaximumDays > 0,
                  dayKeys.count <= context.configuration.tripMaximumDays else {
                return
            }
            let distances = sessions.compactMap { session -> Double? in
                guard let coordinate = session.representativeCoordinate else { return nil }
                let era = eraKey(
                    for: session.startDate,
                    timeZone: session.localTimeZoneIdentifier
                        .flatMap(TimeZone.init(identifier:)) ?? context.deviceTimeZone
                )
                guard let eraHomes = homes[era], !eraHomes.isEmpty else { return nil }
                return eraHomes.map {
                    ReplayMath.haversineKilometers($0, coordinate)
                }.min()
            }
            guard !distances.isEmpty else { return }
            let assetSignature = runAssets
                .map(\.stableID)
                .sorted()
                .joined(separator: "\u{1f}")
            guard emittedAssetSignatures.insert(assetSignature).inserted else { return }
            let distanceStrength = min(1, (distances.reduce(0, +) / Double(max(1, distances.count)))
                / max(1, context.configuration.tripDistanceFromHomeKilometers * 3))
            let dayStrength = min(1, Double(dayKeys.count) / 5)
            let confidence = ReplayMath.clamp01(0.54 + 0.25 * distanceStrength + 0.21 * dayStrength)
            // Day-span identity, same rationale as the event-path trip lens:
            // metadata-stable where a membership hash churns mid-stream.
            let sortedDays = dayKeys.sorted()
            results.append(
                LensFeatureBuilder.cluster(
                    id: "trip:\(sortedDays.first ?? "?"):\(sortedDays.last ?? "?")",
                    assets: runAssets,
                    sourceSessions: sessions,
                    lens: lensType,
                    confidence: confidence,
                    context: context
                )
            )
        }

        func distanceFromHome(_ session: Session) -> Double? {
            let era = eraKey(
                for: session.startDate,
                timeZone: session.localTimeZoneIdentifier
                    .flatMap(TimeZone.init(identifier:)) ?? context.deviceTimeZone
            )
            guard let coordinate = session.representativeCoordinate,
                  let eraHomes = homes[era],
                  !eraHomes.isEmpty else { return nil }
            return eraHomes.map {
                ReplayMath.haversineKilometers($0, coordinate)
            }.min()
        }

        func isRemote(_ session: Session) -> Bool {
            guard let distance = distanceFromHome(session) else { return false }
            return distance >= context.configuration.tripDistanceFromHomeKilometers
        }

        let configuredGap = context.configuration.tripMaximumInterSessionGap
        let maximumGap = configuredGap.isNaN || configuredGap < 0 ? 0 : configuredGap
        var run: [Session] = []

        for (index, session) in sortedSessions.enumerated() {
            if isRemote(session) {
                if let previousRemote = run.last,
                   session.startDate.timeIntervalSince(previousRemote.endDate) > maximumGap {
                    flush(run)
                    run.removeAll(keepingCapacity: true)
                }
                run.append(session)
                continue
            }

            // Photo imports can produce one tiny, located-at-home session
            // between two away sessions. Tolerate exactly that shape, without
            // adding the home asset to the trip. Any larger home visit,
            // unlocated session, or terminal singleton ends the trip.
            let nextIndex = index + 1
            let nextSession = nextIndex < sortedSessions.count
                ? sortedSessions[nextIndex]
                : nil
            let bridgesImportSingleton: Bool
            if session.assetIDs.count == 1,
               distanceFromHome(session) != nil,
               let previousRemote = run.last,
               let nextSession,
               isRemote(nextSession),
               nextSession.startDate.timeIntervalSince(previousRemote.endDate) <= maximumGap {
                bridgesImportSingleton = true
            } else {
                bridgesImportSingleton = false
            }
            if !bridgesImportSingleton {
                flush(run)
                run.removeAll(keepingCapacity: true)
            }
        }
        flush(run)
        return results
    }

    private func eraKey(for date: Date, timeZone: TimeZone) -> Int {
        let year = ReplayMath.localComponents(date, timeZone: timeZone, components: [.year]).year ?? 1970
        return year / 3
    }

    private func homeCoordinatesByEra(context: LensContext) -> [Int: [Coordinate]] {
        var coordinateBuckets: [Int: [String: [Coordinate]]] = [:]
        var localDaysByCell: [Int: [String: Set<String>]] = [:]
        for asset in context.assets {
            guard let coordinate = asset.coordinate else { continue }
            let timeZone = ReplayMath.timeZone(
                for: asset,
                fallback: context.deviceTimeZone
            )
            let era = eraKey(
                for: asset.creationDate,
                timeZone: timeZone
            )
            let key = ReplayMath.placeKey(
                for: coordinate,
                gridDegrees: context.configuration.placeGridDegrees
            )
            let day = ReplayMath.localComponents(
                asset.creationDate,
                timeZone: timeZone,
                components: [.year, .month, .day]
            )
            let dayKey = "\(day.year ?? 0)-\(day.month ?? 0)-\(day.day ?? 0)"
            coordinateBuckets[era, default: [:]][key, default: []].append(coordinate)
            localDaysByCell[era, default: [:]][key, default: []].insert(dayKey)
        }

        let minimumResidenceDays = max(1, context.configuration.homeMinimumDistinctDays)
        var result: [Int: [Coordinate]] = [:]
        for (era, cells) in coordinateBuckets {
            let sustainedKeys = cells.keys.filter {
                localDaysByCell[era]?[$0]?.count ?? 0 >= minimumResidenceDays
            }.sorted()
            let selectedKeys: [String]
            if !sustainedKeys.isEmpty {
                selectedKeys = sustainedKeys
            } else if let modalKey = cells.sorted(by: {
                if $0.value.count != $1.value.count { return $0.value.count > $1.value.count }
                return $0.key < $1.key
            }).first?.key {
                selectedKeys = [modalKey]
            } else {
                selectedKeys = []
            }
            result[era] = selectedKeys.compactMap { key in
                guard let coordinates = cells[key], !coordinates.isEmpty else { return nil }
                return Coordinate(
                    latitude: coordinates.map(\.latitude).reduce(0, +)
                        / Double(coordinates.count),
                    longitude: coordinates.map(\.longitude).reduce(0, +)
                        / Double(coordinates.count)
                )
            }
        }
        return result
    }
}

public struct OutingLens: ReplayLens {
    public let lensType: LensType = .outing

    public init() {}

    /// A session becomes an outing when it is dense enough to support a post.
    /// Evening capture increases confidence but is not mandatory.
    public func discover(in context: LensContext) -> [ClusterCandidate] {
        let assetsByID = Dictionary(uniqueKeysWithValues: context.assets.map { ($0.stableID, $0) })
        return context.sessions.compactMap { session in
            let assets = session.assetIDs.compactMap { assetsByID[$0] }
            guard assets.count >= context.configuration.outingMinimumAssets else { return nil }
            let eveningShare = assets.reduce(0.0) { partial, asset in
                let zone = ReplayMath.timeZone(for: asset, fallback: context.deviceTimeZone)
                let hour = ReplayMath.localComponents(
                    asset.creationDate,
                    timeZone: zone,
                    components: [.hour]
                ).hour ?? 12
                return partial + ((hour >= 18 || hour <= 3) ? 1 : 0)
            } / Double(assets.count)
            let density = min(1, Double(assets.count)
                / Double(max(1, context.configuration.outingMinimumAssets * 3)))
            return LensFeatureBuilder.cluster(
                id: "outing:\(session.id)",
                assets: assets,
                sourceSessions: [session],
                lens: lensType,
                confidence: ReplayMath.clamp01(0.46 + 0.31 * density + 0.23 * eveningShare),
                context: context
            )
        }
    }
}

/// A local calendar day that holds enough captures to be worth telling.
///
/// Sessions cut on a three-hour gap, which suits bursty event photography. Real
/// libraries are often sparse — a few frames at lunch, a few more that evening —
/// so most sessions end up below every archetype's minimum and the feed is
/// forced onto calendar-bucket lenses that mix unrelated moments. The day is the
/// smallest unit a person still recognizes as one story, so it recovers those
/// captures without inventing a connection that isn't there.
public struct DayLens: ReplayLens {
    public let lensType: LensType = .day

    public init() {}

    public func discover(in context: LensContext) -> [ClusterCandidate] {
        let grouped = Dictionary(grouping: context.assets) { asset -> String in
            let zone = ReplayMath.timeZone(
                for: asset,
                fallback: context.deviceTimeZone
            )
            let parts = ReplayMath.localComponents(
                asset.creationDate,
                timeZone: zone,
                components: [.year, .month, .day]
            )
            return String(
                format: "%04d-%02d-%02d",
                parts.year ?? 0,
                parts.month ?? 0,
                parts.day ?? 0
            )
        }

        return grouped.keys.sorted().compactMap { key in
            let assets = grouped[key, default: []]
            // Below the full-day floor a day may still be one small real
            // moment — two frames at Meta HQ, a bowling hour — but only when
            // its captures huddle in time. Three singles scattered across a
            // morning, an afternoon and an evening remain documentation of
            // nothing (thin-day rule).
            if assets.count < context.configuration.dayMinimumAssets {
                let span = (assets.last?.creationDate.timeIntervalSince(
                    assets.first?.creationDate ?? Date()
                )) ?? .infinity
                guard assets.count >= 2,
                      span <= context.configuration.vignetteMaximumSpan
                else { return nil }
            }
            // A day that is already one dense session is an Outing; emitting it
            // again here would only produce a duplicate telling of the same
            // moment under a second lens.
            let sessionsOnDay = context.sessions.filter {
                !Set($0.assetIDs).isDisjoint(with: Set(assets.map(\.stableID)))
            }
            if sessionsOnDay.count <= 1,
               assets.count >= context.configuration.outingMinimumAssets {
                return nil
            }
            let spread = min(1, Double(sessionsOnDay.count) / 3)
            let density = min(
                1,
                Double(assets.count)
                    / Double(max(1, context.configuration.dayMinimumAssets * 4))
            )
            return LensFeatureBuilder.cluster(
                id: "day:\(key)",
                assets: assets,
                sourceSessions: sessionsOnDay,
                lens: lensType,
                confidence: ReplayMath.clamp01(0.44 + 0.30 * density + 0.16 * spread),
                context: context
            )
        }
    }
}

public struct PlaceAffinityLens: ReplayLens {
    public let lensType: LensType = .placeAffinity

    public init() {}

    /// Eligible when the same coarse, offline-only grid cell appears in enough
    /// distinct sessions and across enough distinct local calendar months.
    public func discover(in context: LensContext) -> [ClusterCandidate] {
        let assetsByID = Dictionary(uniqueKeysWithValues: context.assets.map { ($0.stableID, $0) })
        let grouped = Dictionary(grouping: context.sessions.compactMap { session -> (String, Session)? in
            guard let coordinate = session.representativeCoordinate else { return nil }
            return (
                ReplayMath.placeKey(
                    for: coordinate,
                    gridDegrees: context.configuration.placeGridDegrees
                ),
                session
            )
        }, by: \.0)

        return grouped.keys.sorted().compactMap { key in
            let values: [(String, Session)] = grouped[key] ?? []
            let unsortedSessions: [Session] = values.map { $0.1 }
            let sessions = unsortedSessions.sorted { lhs, rhs in
                lhs.startDate == rhs.startDate ? lhs.id < rhs.id : lhs.startDate < rhs.startDate
            }
            guard sessions.count >= context.configuration.placeAffinityMinimumSessions else {
                return nil
            }
            let months = Set(sessions.map {
                ReplayMath.monthKey(
                    for: $0.startDate,
                    timeZone: $0.localTimeZoneIdentifier
                        .flatMap(TimeZone.init(identifier:)) ?? context.deviceTimeZone
                )
            })
            guard months.count >= context.configuration.placeAffinityMinimumMonths else {
                return nil
            }
            let assets = sessions.flatMap(\.assetIDs).compactMap { assetsByID[$0] }
            let confidence = ReplayMath.clamp01(
                0.48
                    + min(0.28, Double(sessions.count) * 0.045)
                    + min(0.24, Double(months.count) * 0.04)
            )
            return LensFeatureBuilder.cluster(
                id: "place:\(key)",
                assets: assets,
                sourceSessions: sessions,
                lens: lensType,
                confidence: confidence,
                context: context,
                forcedPlaceKey: key
            )
        }
    }
}

public struct AnniversaryLens: ReplayLens {
    public let lensType: LensType = .anniversary

    public init() {}

    /// Emits same local month/day across years and a reference-week grouping.
    /// The latter catches "N years ago this week" when exact capture days differ.
    public func discover(in context: LensContext) -> [ClusterCandidate] {
        var dayGroups: [String: [AssetRecord]] = [:]
        var referenceWeekAssets: [AssetRecord] = []
        let referenceCalendar = ReplayMath.calendar(timeZone: context.deviceTimeZone)
        let referenceWeek = referenceCalendar.component(.weekOfYear, from: context.referenceDate)

        for asset in context.assets {
            let zone = ReplayMath.timeZone(for: asset, fallback: context.deviceTimeZone)
            let calendar = ReplayMath.calendar(timeZone: zone)
            let components = calendar.dateComponents([.year, .month, .day, .weekOfYear], from: asset.creationDate)
            let dayKey = String(format: "%02d-%02d", components.month ?? 0, components.day ?? 0)
            dayGroups[dayKey, default: []].append(asset)
            if components.weekOfYear == referenceWeek, asset.creationDate < context.referenceDate {
                referenceWeekAssets.append(asset)
            }
        }

        var results: [ClusterCandidate] = []
        for key in dayGroups.keys.sorted() {
            let assets = dayGroups[key, default: []]
            let years = Set(assets.map { asset in
                ReplayMath.localComponents(
                    asset.creationDate,
                    timeZone: ReplayMath.timeZone(for: asset, fallback: context.deviceTimeZone),
                    components: [.year]
                ).year ?? 0
            })
            guard years.count >= 2 else { continue }
            results.append(
                LensFeatureBuilder.cluster(
                    id: "anniversary:day:\(key)",
                    assets: assets,
                    sourceSessions: LensFeatureBuilder.sessions(containing: assets, in: context.sessions),
                    lens: lensType,
                    confidence: ReplayMath.clamp01(0.58 + Double(min(4, years.count)) * 0.08),
                    context: context
                )
            )
        }

        let referenceYears = Set(referenceWeekAssets.map { asset in
            ReplayMath.localComponents(
                asset.creationDate,
                timeZone: ReplayMath.timeZone(for: asset, fallback: context.deviceTimeZone),
                components: [.year]
            ).year ?? 0
        })
        if referenceYears.count >= 2 {
            results.append(
                LensFeatureBuilder.cluster(
                    id: "anniversary:week:\(referenceWeek)",
                    assets: referenceWeekAssets,
                    sourceSessions: LensFeatureBuilder.sessions(
                        containing: referenceWeekAssets,
                        in: context.sessions
                    ),
                    lens: lensType,
                    confidence: ReplayMath.clamp01(0.62 + Double(min(4, referenceYears.count)) * 0.07),
                    context: context
                )
            )
        }
        return results
    }
}

public struct SeasonLens: ReplayLens {
    public let lensType: LensType = .season

    public init() {}

    /// Best-of pools are formed per local season-year. Three assets is enough to
    /// expose a pool; archetype generation later enforces its stricter count.
    public func discover(in context: LensContext) -> [ClusterCandidate] {
        let grouped = Dictionary(grouping: context.assets) { asset -> String in
            let value = ReplayMath.season(
                for: asset.creationDate,
                timeZone: ReplayMath.timeZone(for: asset, fallback: context.deviceTimeZone),
                latitude: asset.coordinate?.latitude
            )
            return "\(value.0.rawValue):\(value.1)"
        }
        return grouped.keys.sorted().flatMap { key -> [ClusterCandidate] in
            let assets = grouped[key, default: []]
            guard assets.count >= context.configuration.seasonMinimumAssets else {
                return []
            }
            // A season is a time bucket, not a place. Left whole it puts a trip
            // abroad and the weeks at home into one story — the single most
            // visible incoherence in a real feed. Split it per coarse place so
            // each telling stays somewhere.
            return placePartitions(of: assets, context: context).compactMap { partition in
                guard partition.assets.count
                    >= context.configuration.seasonMinimumAssets else { return nil }
                let density = min(1, Double(partition.assets.count) / 40)
                return LensFeatureBuilder.cluster(
                    id: partition.suffix.isEmpty
                        ? "season:\(key)"
                        : "season:\(key):\(partition.suffix)",
                    assets: partition.assets,
                    sourceSessions: LensFeatureBuilder.sessions(
                        containing: partition.assets,
                        in: context.sessions
                    ),
                    lens: lensType,
                    confidence: ReplayMath.clamp01(0.42 + 0.46 * density),
                    context: context
                )
            }
        }
    }

    /// Groups by coarse place cell. Unlocated assets join the cell of the
    /// nearest located capture in time, which is where the user actually was.
    /// A single-place season returns one unsuffixed partition, so libraries
    /// without travel keep their existing cluster identity.
    private func placePartitions(
        of assets: [AssetRecord],
        context: LensContext
    ) -> [(suffix: String, assets: [AssetRecord])] {
        let ordered = assets.sorted {
            $0.creationDate == $1.creationDate
                ? $0.stableID < $1.stableID
                : $0.creationDate < $1.creationDate
        }
        func placeKey(_ asset: AssetRecord) -> String? {
            asset.coordinate.flatMap {
                ReplayGeography.isValid($0)
                    ? ReplayMath.placeKey(
                        for: $0,
                        gridDegrees: max(
                            context.configuration.placeGridDegrees,
                            2.0
                        )
                    )
                    : nil
            }
        }
        let locatedKeys = Set(ordered.compactMap(placeKey))
        guard locatedKeys.count > 1 else { return [("", ordered)] }

        var assigned: [String: [AssetRecord]] = [:]
        for (index, asset) in ordered.enumerated() {
            if let key = placeKey(asset) {
                assigned[key, default: []].append(asset)
                continue
            }
            var nearest: String?
            var offset = 1
            while nearest == nil, offset < ordered.count {
                if index - offset >= 0, let key = placeKey(ordered[index - offset]) {
                    nearest = key
                } else if index + offset < ordered.count,
                          let key = placeKey(ordered[index + offset]) {
                    nearest = key
                }
                offset += 1
            }
            if let nearest {
                assigned[nearest, default: []].append(asset)
            }
        }
        return assigned.keys.sorted().map { ($0, assigned[$0] ?? []) }
    }
}

public struct HeroLens: ReplayLens {
    public let lensType: LensType = .hero

    public init() {}

    /// Hero eligibility is intentionally exceptional: top-decile aesthetics and
    /// either a face or a striking scene cue. It runs once signals are available.
    /// A second pass nominates each worthy event's best qualified frame at a
    /// median-quality bar: a moment the library deems worth remembering should
    /// reach the ranker even when no frame is portfolio-grade — occasion
    /// exclusivity ensures these only ship for otherwise-untold events.
    public func discover(in context: LensContext) -> [ClusterCandidate] {
        // Percentile anchors read the pinned calibration when one is set —
        // hero eligibility must not depend on how much of the library
        // happens to be scored (see CalibrationPopulation).
        let scores = context.calibration?.aestheticScores
            ?? context.assets.compactMap { context.signals[$0.stableID]?.aestheticScore }
        guard !scores.isEmpty else { return [] }
        let threshold = ReplayMath.percentile(
            scores,
            context.configuration.heroAestheticPercentile
        )
        let medianQuality = ReplayMath.percentile(scores, 0.5)
        // A moment the library rates worth remembering does not have to be a
        // median-quality frame to be the only record of itself: two figures on
        // the moss at 0.69 and a rooftop panorama at 0.75 both sat under the
        // median and left their days empty.
        let momentQuality = min(
            ReplayMath.percentile(scores, 0.35),
            ReplayMath.percentile(scores, 0.5) * 0.85
        )
        var sessionByAssetID: [String: Session] = [:]
        for session in context.sessions {
            for assetID in session.assetIDs {
                sessionByAssetID[assetID] = session
            }
        }
        let strikingLabels: Set<String> = [
            "aurora", "beach", "concert", "fireworks", "mountain", "ocean",
            "portrait", "snow", "sunrise", "sunset", "waterfall", "wedding"
        ]
        // Pet and fabric close-ups score beautifully and mean nothing: the
        // aesthetic model loves fur and texture. Without a face in frame they
        // are documentation of a subject, not a moment worth its own post.
        // Heroes are stricter than stories about animals. A wildlife
        // encounter is worth a post, but it arrives as several frames — you
        // stop, you take a few — so the story path carries it. A *single*
        // faceless animal frame is the dog on the sofa nine times out of ten,
        // and three of them shipped as heroes when this set was relaxed.
        let subjectOnlyLabels: Set<String> = [
            "animal", "mammal", "canine", "dog", "cat", "pet",
            "material", "textile", "bedding", "food", "tableware", "utensil",
            "cutlery", "dish", "meal", "dessert", "cord", "container",
            "footwear", "shoes",
            "plant", "decorative_plant", "furniture", "housewares",
            "eyeglasses", "optical_equipment"
        ]
        func isSubjectDocumentation(_ signal: VisionSignals) -> Bool {
            guard let top = signal.sceneLabels.first else { return false }
            let label = top.label.lowercased()
            guard subjectOnlyLabels.contains(label) else { return false }
            // A person in the frame rescues a subject shot only when the
            // person is actually the subject: someone at frame scale, not a
            // reflection or a face across the room behind the whisk. Portraits
            // whose leading label is the eyewear rather than the person are
            // the camera describing an object it recognised, not a moment.
            return !signal.faceRects.contains { $0.width * $0.height >= 0.02 }
        }
        func qualifies(_ signal: VisionSignals, bar: Double) -> Bool {
            guard !signal.isUtility, signal.aestheticScore >= bar,
                  !isSubjectDocumentation(signal) else {
                return false
            }
            let labels = Set(
                signal.sceneLabels
                    .filter {
                        $0.confidence
                            >= context.configuration.heroMinimumLabelConfidence
                    }
                    .map(\.label)
            )
            return signal.faceCount > 0
                || !labels.isDisjoint(with: strikingLabels)
                || CoreDedupePolicy.isExperienceMoment(signal)
        }
        var clusters: [ClusterCandidate] = []
        var nominated: Set<String> = []
        // An event that is one person re-recording the same take yields no
        // hero: its "best frame" is a portrait against the same blank wall
        // the killed montage was made of. Both nomination passes honor this.
        var retakeAssetIDs: Set<String> = []
        let assetByID = Dictionary(
            uniqueKeysWithValues: context.assets.map { ($0.stableID, $0) }
        )
        for event in context.events {
            let members = event.assetIDs.compactMap { assetByID[$0] }
            if PostCandidateGenerator.isStaticRetakeSeries(
                members,
                signals: context.signals,
                spreadFloor: context.configuration.retakeFaceRectSpread
            ) {
                retakeAssetIDs.formUnion(event.assetIDs)
            }
        }
        for asset in context.assets {
            guard let signal = context.signals[asset.stableID],
                  !retakeAssetIDs.contains(asset.stableID),
                  qualifies(signal, bar: threshold) else { continue }
            nominated.insert(asset.stableID)
            clusters.append(
                LensFeatureBuilder.cluster(
                    id: "hero:\(asset.stableID)",
                    assets: [asset],
                    sourceSessions: sessionByAssetID[asset.stableID].map { [$0] } ?? [],
                    lens: lensType,
                    confidence: ReplayMath.clamp01(0.58 + signal.aestheticScore * 0.42),
                    context: context
                )
            )
        }
        let assetsByID = Dictionary(
            uniqueKeysWithValues: context.assets.map { ($0.stableID, $0) }
        )
        for event in context.events
        where event.worthiness >= context.configuration.minimumPostWorthiness {
            // A moment the library rates highly gets its best frame minted
            // whatever the frame's aesthetics: a lone certificate photo with
            // the family, a newborn held up to the camera, two figures on the
            // moss — all scored below the median bar and left their day with
            // no post at all. Occasion exclusivity and hero suppression drop
            // these the moment a real story exists for the same moment.
            let strongMoment = event.worthiness >= 0.45
            let bar = strongMoment ? 0 : medianQuality
            let best = event.assetIDs
                .compactMap { id -> (AssetRecord, VisionSignals)? in
                    guard let asset = assetsByID[id],
                          !retakeAssetIDs.contains(id),
                          let signal = context.signals[id],
                          strongMoment
                              ? (!signal.isUtility
                                 && !isSubjectDocumentation(signal)
                                 && (signal.faceCount > 0
                                     || signal.aestheticScore >= momentQuality))
                              : qualifies(signal, bar: bar) else { return nil }
                    return (asset, signal)
                }
                .max { $0.1.aestheticScore < $1.1.aestheticScore }
            guard let (asset, signal) = best,
                  !nominated.contains(asset.stableID) else { continue }
            nominated.insert(asset.stableID)
            clusters.append(
                LensFeatureBuilder.cluster(
                    id: "hero:\(asset.stableID)",
                    assets: [asset],
                    sourceSessions: sessionByAssetID[asset.stableID].map { [$0] } ?? [],
                    lens: lensType,
                    confidence: ReplayMath.clamp01(0.48 + signal.aestheticScore * 0.42),
                    context: context
                )
            )
        }
        return clusters
    }
}

public struct BurstStoryLens: ReplayLens {
    public let lensType: LensType = .burstStory

    public init() {}

    /// Explicit burst identifiers always group. Otherwise at least three assets
    /// captured no more than the configured rapid gap apart form one moment.
    public func discover(in context: LensContext) -> [ClusterCandidate] {
        let assetsByID = Dictionary(uniqueKeysWithValues: context.assets.map { ($0.stableID, $0) })
        var groups: [[AssetRecord]] = Dictionary(
            grouping: context.assets.filter { $0.burstID != nil },
            by: { $0.burstID! }
        ).values.filter { $0.count >= 2 }

        for session in context.sessions {
            let assets = session.assetIDs.compactMap { assetsByID[$0] }.sorted {
                $0.creationDate == $1.creationDate
                    ? $0.stableID < $1.stableID
                    : $0.creationDate < $1.creationDate
            }
            var run: [AssetRecord] = []
            for asset in assets {
                if let previous = run.last,
                   asset.creationDate.timeIntervalSince(previous.creationDate)
                    > context.configuration.burstMaximumGap {
                    if run.count >= 3 { groups.append(run) }
                    run.removeAll(keepingCapacity: true)
                }
                run.append(asset)
            }
            if run.count >= 3 { groups.append(run) }
        }

        var seen: Set<String> = []
        var seenAnchors: [String: Int] = [:]
        return groups.compactMap { rawGroup in
            let group = rawGroup.sorted {
                $0.creationDate == $1.creationDate
                    ? $0.stableID < $1.stableID
                    : $0.creationDate < $1.creationDate
            }
            let signature = group.map(\.stableID).joined(separator: ",")
            guard seen.insert(signature).inserted else { return nil }
            let explicit = group.allSatisfy {
                $0.burstID != nil && $0.burstID == group.first?.burstID
            }
            // A burst is anchored by its opening minute — metadata, and
            // tolerant of its literal first frame being junked mid-stream,
            // where a membership hash renames the burst on every verdict.
            // Two bursts sharing a minute get chronological suffixes
            // (groups arrive time-ordered).
            var anchor = group.first.map {
                String(Int($0.creationDate.timeIntervalSince1970 / 60), radix: 36)
            } ?? "?"
            let anchorCount = seenAnchors[anchor, default: 0] + 1
            seenAnchors[anchor] = anchorCount
            if anchorCount > 1 { anchor += "-\(anchorCount)" }
            return LensFeatureBuilder.cluster(
                id: "burst:\(anchor)",
                assets: group,
                sourceSessions: LensFeatureBuilder.sessions(containing: group, in: context.sessions),
                lens: lensType,
                confidence: ReplayMath.clamp01(
                    (explicit ? 0.72 : 0.56) + min(0.24, Double(group.count) * 0.025)
                ),
                context: context
            )
        }
    }
}

public struct PeopleIdentityGroup: Codable, Hashable, Sendable {
    public var identityID: String
    public var assetIDs: [String]
    public var confidence: Double

    public init(identityID: String, assetIDs: [String], confidence: Double) {
        self.identityID = identityID
        self.assetIDs = assetIDs
        self.confidence = ReplayMath.clamp01(confidence)
    }
}

/// V2 boundary: an App adapter may provide user-approved, on-device identity
/// groups later. Core neither infers identities nor requires this capability.
public protocol PeopleIdentityProviding: Sendable {
    func identityGroups(for assetIDs: [String]) -> [PeopleIdentityGroup]
}

public struct DisabledPeopleIdentityProvider: PeopleIdentityProviding {
    public init() {}
    public func identityGroups(for assetIDs: [String]) -> [PeopleIdentityGroup] { [] }
}

public struct PeopleLensV2: ReplayLens {
    public let lensType: LensType = .peopleV2
    private let provider: any PeopleIdentityProviding

    public init(provider: any PeopleIdentityProviding = DisabledPeopleIdentityProvider()) {
        self.provider = provider
    }

    public func discover(in context: LensContext) -> [ClusterCandidate] {
        let assetsByID = Dictionary(uniqueKeysWithValues: context.assets.map { ($0.stableID, $0) })
        return provider.identityGroups(for: context.assets.map(\.stableID)).compactMap { group in
            let assets = group.assetIDs.compactMap { assetsByID[$0] }
            guard assets.count >= 4 else { return nil }
            return LensFeatureBuilder.cluster(
                id: "people:\(group.identityID)",
                assets: assets,
                sourceSessions: LensFeatureBuilder.sessions(containing: assets, in: context.sessions),
                lens: lensType,
                confidence: group.confidence,
                context: context
            )
        }
    }
}

private enum LensFeatureBuilder {
    static func cluster(
        id: String,
        assets unsortedAssets: [AssetRecord],
        sourceSessions: [Session],
        lens: LensType,
        confidence: Double,
        context: LensContext,
        forcedPlaceKey: String? = nil
    ) -> ClusterCandidate {
        let assets = Dictionary(grouping: unsortedAssets, by: \.stableID)
            .compactMap { $0.value.first }
            .sorted {
                $0.creationDate == $1.creationDate
                    ? $0.stableID < $1.stableID
                    : $0.creationDate < $1.creationDate
            }
        let start = assets.first?.creationDate ?? context.referenceDate
        let end = assets.last?.creationDate ?? start
        var histogram = Array(repeating: 0, count: 24)
        var faceAssets = 0
        var videos = 0
        var placeCounts: [String: Int] = [:]
        for asset in assets {
            let zone = ReplayMath.timeZone(for: asset, fallback: context.deviceTimeZone)
            let hour = ReplayMath.localComponents(
                asset.creationDate,
                timeZone: zone,
                components: [.hour]
            ).hour ?? 12
            histogram[min(23, max(0, hour))] += 1
            if context.signals[asset.stableID]?.faceCount ?? 0 > 0 { faceAssets += 1 }
            if asset.mediaType == .video { videos += 1 }
            if let coordinate = asset.coordinate {
                let key = ReplayMath.placeKey(
                    for: coordinate,
                    gridDegrees: context.configuration.placeGridDegrees
                )
                placeCounts[key, default: 0] += 1
            }
        }
        let zone = assets.first.map {
            ReplayMath.timeZone(for: $0, fallback: context.deviceTimeZone)
        } ?? context.deviceTimeZone
        let seasonValue = ReplayMath.season(
            for: start,
            timeZone: zone,
            latitude: assets.first?.coordinate?.latitude
        )
        let inferredPlace = placeCounts.sorted {
            $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value
        }.first?.key
        let span = max(0, end.timeIntervalSince(start))
        let hours = max(1, span / 3_600)
        let features = ClusterFeatures(
            span: span,
            pace: Double(assets.count) / hours,
            localHourHistogram: histogram,
            season: seasonValue.0,
            seasonYear: seasonValue.1,
            peopleDensity: Double(faceAssets) / Double(max(1, assets.count)),
            videoShare: Double(videos) / Double(max(1, assets.count)),
            placeKey: forcedPlaceKey ?? inferredPlace
        )
        return ClusterCandidate(
            id: id,
            assetIDs: assets.map(\.stableID),
            lens: lens,
            confidence: confidence,
            features: features,
            sourceSessionIDs: sourceSessions.map(\.id).sorted()
        )
    }

    static func sessions(containing assets: [AssetRecord], in sessions: [Session]) -> [Session] {
        let ids = Set(assets.map(\.stableID))
        return sessions.filter { !ids.isDisjoint(with: $0.assetIDs) }
    }
}
