import Foundation

/// Lenses that aggregate whole `CaptureEvent`s.
///
/// A cluster's membership is a union of complete events, so a post can only
/// ever show media that was captured as one occasion (or a deliberate sequence
/// of them).
enum EventLensBuilder {
    /// Mirrors `LensFeatureBuilder.cluster` while recording which whole events
    /// the cluster aggregates.
    static func cluster(
        id: String,
        events: [CaptureEvent],
        lens: LensType,
        confidence: Double,
        context: LensContext,
        forcedPlaceKey: String? = nil
    ) -> ClusterCandidate? {
        let assetsByID = context.assetsByID
        let ordered = events.sorted {
            $0.startDate == $1.startDate ? $0.id < $1.id : $0.startDate < $1.startDate
        }
        var seen: Set<String> = []
        let assets = ordered
            .flatMap(\.assetIDs)
            .filter { seen.insert($0).inserted }
            .compactMap { assetsByID[$0] }
            .sorted {
                $0.creationDate == $1.creationDate
                    ? $0.stableID < $1.stableID
                    : $0.creationDate < $1.creationDate
            }
        guard !assets.isEmpty else { return nil }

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
        var sessionIDs: Set<String> = []
        for assetID in seen {
            if let ids = context.sessionIDsByAssetID[assetID] {
                sessionIDs.formUnion(ids)
            }
        }
        return ClusterCandidate(
            id: id,
            assetIDs: assets.map(\.stableID),
            lens: lens,
            confidence: confidence,
            features: ClusterFeatures(
                span: span,
                pace: Double(assets.count) / hours,
                localHourHistogram: histogram,
                season: seasonValue.0,
                seasonYear: seasonValue.1,
                peopleDensity: Double(faceAssets) / Double(max(1, assets.count)),
                videoShare: Double(videos) / Double(max(1, assets.count)),
                placeKey: forcedPlaceKey ?? inferredPlace
            ),
            sourceSessionIDs: sessionIDs.sorted(),
            eventIDs: ordered.map(\.id)
        )
    }

    /// Home cells per three-year era, for trip detection. An era of its own
    /// keeps a move of house from poisoning older trips.
    static func homeCoordinatesByEra(context: LensContext) -> [Int: [Coordinate]] {
        var coordinateBuckets: [Int: [String: [Coordinate]]] = [:]
        var localDaysByCell: [Int: [String: Set<String>]] = [:]
        for asset in context.assets {
            guard let coordinate = asset.coordinate else { continue }
            let timeZone = ReplayMath.timeZone(for: asset, fallback: context.deviceTimeZone)
            let era = eraKey(for: asset.creationDate, timeZone: timeZone)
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

    static func eraKey(for date: Date, timeZone: TimeZone) -> Int {
        let year = ReplayMath.localComponents(
            date, timeZone: timeZone, components: [.year]
        ).year ?? 1970
        return year / 3
    }

    static func eventTimeZone(_ event: CaptureEvent, fallback: TimeZone) -> TimeZone {
        event.localTimeZoneIdentifier.flatMap(TimeZone.init(identifier:)) ?? fallback
    }
}

/// Consecutive away-from-home events become one trip; each event is a chapter.
public struct EventTripLens: ReplayLens {
    public let lensType: LensType = .trip

    public init() {}

    public func discover(in context: LensContext) -> [ClusterCandidate] {
        let homes = EventLensBuilder.homeCoordinatesByEra(context: context)

        func distanceFromHome(_ event: CaptureEvent) -> Double? {
            guard let coordinate = event.representativeCoordinate else { return nil }
            let zone = EventLensBuilder.eventTimeZone(event, fallback: context.deviceTimeZone)
            let era = EventLensBuilder.eraKey(for: event.startDate, timeZone: zone)
            guard let eraHomes = homes[era], !eraHomes.isEmpty else { return nil }
            return eraHomes.map { ReplayMath.haversineKilometers($0, coordinate) }.min()
        }

        func isRemote(_ event: CaptureEvent) -> Bool {
            guard let distance = distanceFromHome(event) else { return false }
            return distance >= context.configuration.tripDistanceFromHomeKilometers
        }

        let ordered = context.datedEvents.sorted {
            $0.startDate == $1.startDate ? $0.id < $1.id : $0.startDate < $1.startDate
        }
        let configuredGap = context.configuration.tripMaximumInterSessionGap
        let maximumGap = configuredGap.isNaN || configuredGap < 0 ? 0 : configuredGap

        var results: [ClusterCandidate] = []
        var emitted: Set<String> = []
        /// Trips from one day to one other day. There are two when somebody flies
        /// back over the date line, or at home while the pictures of a friend who is
        /// away arrive in the same library.
        var tripsBySpan: [String: Int] = [:]

        func flush(_ run: [CaptureEvent]) {
            guard !run.isEmpty else { return }
            let dayKeys = Set(run.map(\.localDayKey))
            guard dayKeys.count >= context.configuration.tripMinimumDays,
                  context.configuration.tripMaximumDays > 0,
                  dayKeys.count <= context.configuration.tripMaximumDays else { return }
            let distances = run.compactMap(distanceFromHome)
            guard !distances.isEmpty else { return }
            let signature = run.flatMap(\.assetIDs).sorted().joined(separator: "\u{1f}")
            guard emitted.insert(signature).inserted else { return }
            let distanceStrength = min(
                1,
                (distances.reduce(0, +) / Double(max(1, distances.count)))
                    / max(1, context.configuration.tripDistanceFromHomeKilometers * 3)
            )
            let dayStrength = min(1, Double(dayKeys.count) / 5)
            // Trip identity is its day span, which comes from metadata and survives
            // members arriving mid-stream; a membership hash would rename it.
            let sortedDays = dayKeys.sorted()
            let span = "\(sortedDays.first ?? "?"):\(sortedDays.last ?? "?")"
            let earlier = tripsBySpan[span, default: 0]
            tripsBySpan[span] = earlier + 1
            if let cluster = EventLensBuilder.cluster(
                id: "trip:\(span)" + (earlier == 0 ? "" : ":\(earlier + 1)"),
                events: run,
                lens: lensType,
                confidence: ReplayMath.clamp01(
                    0.54 + 0.25 * distanceStrength + 0.21 * dayStrength
                ),
                context: context
            ) {
                results.append(cluster)
            }
        }

        // Each phone has its own way through the days, and what may be of either has none.
        for phone in ["", SessionClusterer.otherPhoneMark] {
            let ordered = ordered.filter { SessionClusterer.mark(of: $0.id) == phone }
            var run: [CaptureEvent] = []
            for (index, event) in ordered.enumerated() {
                if isRemote(event) {
                    if let previous = run.last,
                       event.startDate.timeIntervalSince(previous.endDate) > maximumGap {
                        flush(run)
                        run.removeAll(keepingCapacity: true)
                    }
                    run.append(event)
                    continue
                }
                // Tolerate one tiny located home-import event bridging two away
                // events; anything larger ends the trip.
                let next = index + 1 < ordered.count ? ordered[index + 1] : nil
                let bridges: Bool
                if event.assetCount == 1,
                   distanceFromHome(event) != nil,
                   let previous = run.last,
                   let next,
                   isRemote(next),
                   next.startDate.timeIntervalSince(previous.endDate) <= maximumGap {
                    bridges = true
                } else {
                    bridges = false
                }
                if !bridges {
                    flush(run)
                    run.removeAll(keepingCapacity: true)
                }
            }
            flush(run)
        }
        return results
    }
}

/// One dense event is an outing — the direct v4 analogue of the session lens.
public struct EventOutingLens: ReplayLens {
    public let lensType: LensType = .outing

    public init() {}

    public func discover(in context: LensContext) -> [ClusterCandidate] {
        context.events.compactMap { event in
            guard event.assetCount >= context.configuration.outingMinimumAssets else {
                return nil
            }
            // A single-event cluster has no worthy-event filtering downstream
            // (that pass only runs for multi-event clusters), so an unworthy
            // event — six lecture slides, a shop aisle — must decline here.
            guard event.worthiness >= context.configuration.minimumPostWorthiness else {
                return nil
            }
            let zone = EventLensBuilder.eventTimeZone(event, fallback: context.deviceTimeZone)
            let hour = ReplayMath.localComponents(
                event.startDate, timeZone: zone, components: [.hour]
            ).hour ?? 12
            let evening = (hour >= 18 || hour <= 3) ? 1.0 : 0.0
            let density = min(
                1,
                Double(event.assetCount)
                    / Double(max(1, context.configuration.outingMinimumAssets * 3))
            )
            return EventLensBuilder.cluster(
                id: "outing:\(event.id)",
                events: [event],
                lens: lensType,
                confidence: ReplayMath.clamp01(0.46 + 0.31 * density + 0.23 * evening),
                context: context
            )
        }
    }
}

/// The events of one local day. Only fires when the day is more than a single
/// dense event (that shape is an outing) and enough was captured to tell.
public struct EventDayLens: ReplayLens {
    public let lensType: LensType = .day

    public init() {}

    public func discover(in context: LensContext) -> [ClusterCandidate] {
        let byDay = Dictionary(grouping: context.events, by: \.localDayKey)
        return byDay.keys.sorted().compactMap { key in
            // A day post tells the day's worthy occasions. Including errand events would
            // mix them with real ones.
            let events = byDay[key, default: []].filter {
                $0.worthiness >= context.configuration.minimumPostWorthiness
            }
            let total = events.reduce(0) { $0 + $1.assetCount }
            guard total >= context.configuration.dayMinimumAssets else { return nil }
            if events.count <= 1,
               total >= context.configuration.outingMinimumAssets {
                return nil
            }
            let spread = min(1, Double(events.count) / 3)
            let density = min(
                1,
                Double(total) / Double(max(1, context.configuration.dayMinimumAssets * 4))
            )
            return EventLensBuilder.cluster(
                id: "day:\(key)",
                events: events,
                lens: lensType,
                confidence: ReplayMath.clamp01(0.44 + 0.30 * density + 0.16 * spread),
                context: context
            )
        }
    }
}

/// Returning to the same coarse place across months: the cluster is the union
/// of the events *at that place*, never whatever else shared their sessions.
public struct EventPlaceAffinityLens: ReplayLens {
    public let lensType: LensType = .placeAffinity

    public init() {}

    public func discover(in context: LensContext) -> [ClusterCandidate] {
        let grouped = Dictionary(
            grouping: context.events.compactMap { event -> (String, CaptureEvent)? in
                guard let coordinate = event.representativeCoordinate else { return nil }
                return (
                    ReplayMath.placeKey(
                        for: coordinate,
                        gridDegrees: context.configuration.placeGridDegrees
                    ),
                    event
                )
            },
            by: \.0
        )
        return grouped.keys.sorted().compactMap { key -> ClusterCandidate? in
            let members: [(String, CaptureEvent)] = grouped[key] ?? []
            let unsorted: [CaptureEvent] = members.map { $0.1 }
            let events = unsorted.sorted { lhs, rhs in
                lhs.startDate == rhs.startDate
                    ? lhs.id < rhs.id
                    : lhs.startDate < rhs.startDate
            }
            guard events.count >= context.configuration.placeAffinityMinimumSessions else {
                return nil
            }
            let months = Set(events.map { event in
                ReplayMath.monthKey(
                    for: event.startDate,
                    timeZone: EventLensBuilder.eventTimeZone(
                        event, fallback: context.deviceTimeZone
                    )
                )
            })
            guard months.count >= context.configuration.placeAffinityMinimumMonths else {
                return nil
            }
            let confidence = ReplayMath.clamp01(
                0.48
                    + min(0.28, Double(events.count) * 0.045)
                    + min(0.24, Double(months.count) * 0.04)
            )
            return EventLensBuilder.cluster(
                id: "place:\(key)",
                events: events,
                lens: lensType,
                confidence: confidence,
                context: context,
                forcedPlaceKey: key
            )
        }
    }
}

/// Same local month/day across years — but each year contributes only its
/// best whole event on that day, so a saved image or errand can never ride a
/// real anniversary into the feed.
public struct EventAnniversaryLens: ReplayLens {
    public let lensType: LensType = .anniversary

    public init() {}

    public func discover(in context: LensContext) -> [ClusterCandidate] {
        var byMonthDay: [String: [CaptureEvent]] = [:]
        // An anniversary is a *moment* recurring, not a date coinciding: on a
        // three-year window nearly every month-day has photos in two years,
        // which discovered 171 anniversary clusters and flooded the feed with
        // then-and-nows. Only worthy events with people qualify.
        let significant = context.datedEvents.filter {
            $0.worthiness >= context.configuration.minimumPostWorthiness
                && $0.faceDensity > 0
        }
        for event in significant {
            let zone = EventLensBuilder.eventTimeZone(event, fallback: context.deviceTimeZone)
            let parts = ReplayMath.localComponents(
                event.startDate, timeZone: zone, components: [.month, .day]
            )
            let key = String(format: "%02d-%02d", parts.month ?? 0, parts.day ?? 0)
            byMonthDay[key, default: []].append(event)
        }

        var results: [ClusterCandidate] = []
        for key in byMonthDay.keys.sorted() {
            let events = byMonthDay[key, default: []]
            var bestByYear: [Int: CaptureEvent] = [:]
            for event in events {
                let zone = EventLensBuilder.eventTimeZone(
                    event, fallback: context.deviceTimeZone
                )
                let year = ReplayMath.localComponents(
                    event.startDate, timeZone: zone, components: [.year]
                ).year ?? 0
                if let current = bestByYear[year] {
                    let better = event.worthiness == current.worthiness
                        ? event.id < current.id
                        : event.worthiness > current.worthiness
                    if better { bestByYear[year] = event }
                } else {
                    bestByYear[year] = event
                }
            }
            guard bestByYear.count >= 2 else { continue }
            let selected = bestByYear.keys.sorted().compactMap { bestByYear[$0] }
            if let cluster = EventLensBuilder.cluster(
                id: "anniversary:day:\(key)",
                events: selected,
                lens: lensType,
                confidence: ReplayMath.clamp01(
                    0.58 + Double(min(4, bestByYear.count)) * 0.08
                ),
                context: context
            ) {
                results.append(cluster)
            }
        }

        // "N years ago this week": the best event per past year in the
        // reference week.
        let referenceCalendar = ReplayMath.calendar(timeZone: context.deviceTimeZone)
        let referenceWeek = referenceCalendar.component(
            .weekOfYear, from: context.referenceDate
        )
        var weekBestByYear: [Int: CaptureEvent] = [:]
        for event in significant where event.startDate < context.referenceDate {
            let zone = EventLensBuilder.eventTimeZone(event, fallback: context.deviceTimeZone)
            let calendar = ReplayMath.calendar(timeZone: zone)
            // The week of New Year lies in two years, and both ends of it are one holiday.
            let components = calendar.dateComponents(
                [.yearForWeekOfYear, .weekOfYear], from: event.startDate
            )
            guard components.weekOfYear == referenceWeek else { continue }
            let year = components.yearForWeekOfYear ?? 0
            if let current = weekBestByYear[year] {
                let better = event.worthiness == current.worthiness
                    ? event.id < current.id
                    : event.worthiness > current.worthiness
                if better { weekBestByYear[year] = event }
            } else {
                weekBestByYear[year] = event
            }
        }
        // The first days of a year and its last are not told as two years either.
        var years: Set<Int> = []
        let selected = weekBestByYear.keys.sorted().compactMap { weekBestByYear[$0] }.filter { event in
            let zone = EventLensBuilder.eventTimeZone(event, fallback: context.deviceTimeZone)
            let parts = ReplayMath.localComponents(event.startDate, timeZone: zone, components: [.year])
            return years.insert(parts.year ?? 0).inserted
        }
        if selected.count >= 2 {
            if let cluster = EventLensBuilder.cluster(
                id: "anniversary:week:\(referenceWeek)",
                events: selected,
                lens: lensType,
                confidence: ReplayMath.clamp01(
                    0.62 + Double(min(4, selected.count)) * 0.07
                ),
                context: context
            ) {
                results.append(cluster)
            }
        }
        return results
    }
}

/// A season recap is its handful of best events, one coherent moment each —
/// place-partitioned so a trip abroad never shares a recap with weeks at home.
public struct EventSeasonLens: ReplayLens {
    public let lensType: LensType = .season

    public init() {}

    public func discover(in context: LensContext) -> [ClusterCandidate] {
        let grouped = Dictionary(grouping: context.datedEvents) { event -> String in
            let zone = EventLensBuilder.eventTimeZone(event, fallback: context.deviceTimeZone)
            let value = ReplayMath.season(
                for: event.startDate,
                timeZone: zone,
                latitude: event.representativeCoordinate?.latitude
            )
            return "\(value.0.rawValue):\(value.1)"
        }
        return grouped.keys.sorted().compactMap { key -> ClusterCandidate? in
            let events = grouped[key, default: []]
            // One recap per season-year. Splitting a season across places would publish
            // identically captioned posts; the strongest place carries the season, and the
            // trip lens tells the away events.
            let partitions = placePartitions(of: events, context: context)
                .map { partition -> (worthiness: Double, events: [CaptureEvent]) in
                    (partition.events.reduce(0) { $0 + $1.worthiness }, partition.events)
                }
                .sorted { $0.worthiness > $1.worthiness }
            guard let strongest = partitions.first else { return nil }
            let worthy = strongest.events
                // "Best of the season" cannot include events that would not
                // qualify for any post of their own — a season with only
                // errands simply has no recap.
                .filter {
                    $0.worthiness
                        >= context.configuration.minimumPostWorthiness * 0.8
                }
                .sorted {
                    $0.worthiness == $1.worthiness
                        ? $0.id < $1.id
                        : $0.worthiness > $1.worthiness
                }
                .prefix(max(1, context.configuration.seasonMaximumEvents))
                .sorted {
                    $0.startDate == $1.startDate
                        ? $0.id < $1.id
                        : $0.startDate < $1.startDate
                }
            let total = worthy.reduce(0) { $0 + $1.assetCount }
            guard total >= context.configuration.seasonMinimumAssets else {
                return nil
            }
            let density = min(1, Double(total) / 40)
            return EventLensBuilder.cluster(
                id: "season:\(key)",
                events: Array(worthy),
                lens: lensType,
                confidence: ReplayMath.clamp01(0.42 + 0.46 * density),
                context: context
            )
        }
    }

    private func placePartitions(
        of events: [CaptureEvent],
        context: LensContext
    ) -> [(suffix: String, events: [CaptureEvent])] {
        let ordered = events.sorted {
            $0.startDate == $1.startDate ? $0.id < $1.id : $0.startDate < $1.startDate
        }
        func placeKey(_ event: CaptureEvent) -> String? {
            event.representativeCoordinate.flatMap {
                ReplayGeography.isValid($0)
                    ? ReplayMath.placeKey(
                        for: $0,
                        gridDegrees: max(context.configuration.placeGridDegrees, 2.0)
                    )
                    : nil
            }
        }
        let locatedKeys = Set(ordered.compactMap(placeKey))
        guard locatedKeys.count > 1 else { return [("", ordered)] }

        var assigned: [String: [CaptureEvent]] = [:]
        for (index, event) in ordered.enumerated() {
            if let key = placeKey(event) {
                assigned[key, default: []].append(event)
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
                assigned[nearest, default: []].append(event)
            }
        }
        return assigned.keys.sorted().map { ($0, assigned[$0] ?? []) }
    }
}

extension LensEngine {
    /// The event aggregators, plus the lenses that work below an event (hero =
    /// one exceptional frame, burst = a run inside an event).
    public static var eventLenses: [any ReplayLens] {
        [
            EventTripLens(),
            EventOutingLens(),
            EventDayLens(),
            EventPlaceAffinityLens(),
            EventAnniversaryLens(),
            EventSeasonLens(),
            HeroLens(),
            BurstStoryLens()
        ]
    }
}
