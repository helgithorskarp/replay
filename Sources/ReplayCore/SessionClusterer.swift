import Foundation

/// Stage-B deterministic time-and-distance clustering.
///
/// The clusterer first partitions assets by local wall-clock gaps. Within each
/// temporal run, it compares consecutive *located* anchors. A run of GPS-less
/// assets between two distant anchors is split at the temporal midpoint, so
/// those assets join the nearer side instead of bridging unrelated places.
public enum SessionClusterer {
    public static func cluster(
        _ assets: [AssetRecord],
        configuration: TuningConfiguration = .default,
        deviceTimeZone: TimeZone = .current
    ) -> [Session] {
        cluster(
            assets,
            timeGap: configuration.sessionTimeGap,
            distanceGapKilometers: configuration.sessionDistanceGapKilometers,
            deviceTimeZone: deviceTimeZone
        )
    }

    public static func cluster(
        _ assets: [AssetRecord],
        timeGap: TimeInterval,
        distanceGapKilometers: Double,
        deviceTimeZone: TimeZone = .current
    ) -> [Session] {
        guard !assets.isEmpty else {
            return []
        }

        let allowedTimeGap = normalizedGap(timeGap)
        let allowedDistanceGap = normalizedGap(distanceGapKilometers)
        let preparedAssets = prepareAndSort(
            assets,
            deviceTimeZone: deviceTimeZone
        )

        var sessions: [Session] = []
        var otherPhone: PreparedAsset?
        for run in runs(of: preparedAssets, allowedTimeGap: allowedTimeGap) {
            let phones = phones(
                in: run, farApart: allowedDistanceGap, otherPhone: &otherPhone
            )
            for (phone, pictures) in phones.enumerated() {
                for part in runs(of: pictures, allowedTimeGap: allowedTimeGap) {
                    sessions += splitByLocatedAnchors(
                        part, allowedDistanceGap: allowedDistanceGap
                    ).map {
                        var session = makeSession(from: $0)
                        if phone > 0 { session.id += otherPhoneMark }
                        return session
                    }
                }
            }
        }

        // Same disambiguation as event IDs: two short sessions sharing a
        // half-hour median bucket get chronological suffixes.
        sessions.sort { lhs, rhs in
            if lhs.startDate != rhs.startDate { return lhs.startDate < rhs.startDate }
            return lhs.id < rhs.id
        }
        var seenIDs: [String: Int] = [:]
        for index in sessions.indices {
            let count = seenIDs[sessions[index].id, default: 0] + 1
            seenIDs[sessions[index].id] = count
            if count > 1 {
                sessions[index].id = "\(sessions[index].id)-\(count)"
            }
        }
        return sessions
    }

    /// Exposes the same stable local-time ordering used by Stage B.
    public static func orderedAssets(
        _ assets: [AssetRecord],
        deviceTimeZone: TimeZone = .current
    ) -> [AssetRecord] {
        prepareAndSort(assets, deviceTimeZone: deviceTimeZone).map(\.asset)
    }

    private struct PreparedAsset {
        var asset: AssetRecord
        var wallClockDate: Date
        var effectiveTimeZoneIdentifier: String
        var validCoordinate: Coordinate?
    }

    private static func prepareAndSort(
        _ assets: [AssetRecord],
        deviceTimeZone: TimeZone
    ) -> [PreparedAsset] {
        assets.map { asset in
            let effectiveTimeZone = ReplayLocalCalendar.timeZone(
                for: asset,
                fallback: deviceTimeZone
            )
            let validCoordinate = asset.coordinate.flatMap {
                ReplayGeography.isValid($0) ? $0 : nil
            }
            return PreparedAsset(
                asset: asset,
                wallClockDate: ReplayLocalCalendar.wallClockDate(
                    for: asset,
                    fallbackTimeZone: deviceTimeZone
                ),
                effectiveTimeZoneIdentifier: effectiveTimeZone.identifier,
                validCoordinate: validCoordinate
            )
        }
        .sorted(by: deterministicLocalOrder)
    }

    private static func deterministicLocalOrder(
        _ lhs: PreparedAsset,
        _ rhs: PreparedAsset
    ) -> Bool {
        if lhs.wallClockDate != rhs.wallClockDate {
            return lhs.wallClockDate < rhs.wallClockDate
        }
        if lhs.asset.creationDate != rhs.asset.creationDate {
            return lhs.asset.creationDate < rhs.asset.creationDate
        }
        return lhs.asset.stableID < rhs.asset.stableID
    }

    private static func runs(
        of pictures: [PreparedAsset], allowedTimeGap: TimeInterval
    ) -> [[PreparedAsset]] {
        var runs: [[PreparedAsset]] = []
        for picture in pictures {
            if let previous = runs.last?.last,
               picture.wallClockDate.timeIntervalSince(previous.wallClockDate) <= allowedTimeGap {
                runs[runs.count - 1].append(picture)
            } else {
                runs.append([picture])
            }
        }
        return runs
    }

    /// Stands behind what a second phone took in another town, wherever days are told apart.
    static let otherPhoneMark = "-elsewhere"
    /// The mark in the name of a sitting or an event.
    static func mark(of id: String) -> String {
        [EventSegmenter.nobodysMark, otherPhoneMark].first(where: id.contains) ?? ""
    }
    /// There and back, with a picture at either end, nobody is as fast as this on land. Whoever
    /// flies does not come back twice before the next pause.
    private static let fastestKilometersPerHour = 150.0
    /// Nobody takes so many before the next pause. A sitting like that is a library that lost
    /// its dates, and every picture in it would be laid beside every other.
    private static let mostTogether = 1_000

    /// Two phones in one library, each in a town of its own at the same hours: what the
    /// library's own phone took, and then what the other did.
    ///
    /// Somebody who travels changes places once. Here the pictures go to and fro, and return
    /// to both towns sooner than anybody could. The phone with fewer pictures is the other
    /// one, and stays it until midnight. What has no place goes with the nearest in time that
    /// has one, and `EventSegmenter` asks what it looks like.
    private static func phones(
        in run: [PreparedAsset], farApart: Double, otherPhone: inout PreparedAsset?
    ) -> [[PreparedAsset]] {
        func kilometers(_ one: PreparedAsset, _ two: PreparedAsset) -> Double {
            guard let here = one.validCoordinate, let there = two.validCoordinate else { return .infinity }
            return ReplayGeography.distanceKilometers(from: here, to: there)
        }
        func day(_ picture: PreparedAsset) -> Double {
            (picture.wallClockDate.timeIntervalSinceReferenceDate / 86_400).rounded(.down)
        }
        let known = otherPhone.flatMap { other in run.first.map { day($0) == day(other) } == true ? other : nil }
        let placed = run.filter { $0.validCoordinate != nil }.sorted {
            ($0.asset.creationDate, $0.asset.stableID) < ($1.asset.creationDate, $1.asset.stableID)
        }
        var stays: [[PreparedAsset]] = []
        for picture in placed {
            if let last = stays.last?.last, kilometers(last, picture) <= farApart {
                stays[stays.count - 1].append(picture)
            } else {
                stays.append([picture])
            }
        }
        guard stays.count > 3 || known != nil, run.count <= mostTogether,
              !RuleSwitches.isDisabled("events.twoThreads")
        else { return [run] }

        // Stays within reach of each other are one place, so a drive with pictures on the way
        // is one as well.
        var places = Array(stays.indices)
        for late in stays.indices {
            for early in 0..<late where places[early] != places[late]
                && stays[early].contains(where: { one in stays[late].contains { kilometers(one, $0) <= farApart } }) {
                let joined = places[late]
                for at in 0...late where places[at] == joined { places[at] = places[early] }
            }
        }
        var returns: [Set<Int>: Int] = [:]
        for back in stays.indices {
            guard let left = places[..<back].lastIndex(of: places[back]) else { continue }
            let (from, to) = (stays[left][stays[left].count - 1], stays[back][0])
            let hours = to.asset.creationDate.timeIntervalSince(from.asset.creationDate) / 3_600
            let way = kilometers(from, stays[left + 1][0]) + kilometers(stays[back - 1].last ?? to, to)
            if places[left + 1] != places[back], way > fastestKilometersPerHour * hours {
                returns[[places[left + 1], places[back]], default: 0] += 1
            }
        }
        func pictures(at place: Int) -> [PreparedAsset] {
            zip(places, stays).filter { $0.0 == place }.flatMap(\.1)
        }
        func isKnown(_ place: Int) -> Bool {
            known.map { other in pictures(at: place).contains { kilometers($0, other) <= farApart } } == true
        }
        let towns = Set(returns.filter { $0.value > 1 }.keys.joined()).sorted()
        let own = towns.filter { !isKnown($0) }.max { pictures(at: $0).count < pictures(at: $1).count }
        let others = towns.isEmpty ? Set(places).filter(isKnown) : Set(towns.filter { $0 != own })
        guard !others.isEmpty else { return [run] }

        let elsewhere = Set(others.flatMap(pictures).map(\.asset.stableID))
        if !towns.isEmpty { otherPhone = placed.last { elsewhere.contains($0.asset.stableID) } }
        let isElsewhere = run.map { picture in
            let nearest = picture.validCoordinate != nil ? picture : placed.min {
                abs($0.asset.creationDate.timeIntervalSince(picture.asset.creationDate))
                    < abs($1.asset.creationDate.timeIntervalSince(picture.asset.creationDate))
            }
            return nearest.map { elsewhere.contains($0.asset.stableID) } == true
        }
        return [false, true].map { answer in
            zip(run, isElsewhere).filter { $0.1 == answer }.map(\.0)
        }
    }

    private static func splitByLocatedAnchors(
        _ run: [PreparedAsset],
        allowedDistanceGap: Double
    ) -> [[PreparedAsset]] {
        let locatedIndices = run.indices.filter {
            run[$0].validCoordinate != nil
        }
        guard locatedIndices.count > 1 else {
            return [run]
        }

        var cutIndices: [Int] = []
        cutIndices.reserveCapacity(locatedIndices.count - 1)

        for pairIndex in 1..<locatedIndices.count {
            let leftIndex = locatedIndices[pairIndex - 1]
            let rightIndex = locatedIndices[pairIndex]
            guard let leftCoordinate = run[leftIndex].validCoordinate,
                  let rightCoordinate = run[rightIndex].validCoordinate,
                  ReplayGeography.distanceKilometers(
                    from: leftCoordinate,
                    to: rightCoordinate
                  ) > allowedDistanceGap
            else {
                continue
            }

            // Both located anchors must remain on their own side. GPS-less
            // assets go to the nearest anchor by local capture time; exact
            // midpoint ties stay with the earlier anchor.
            let leftTime = run[leftIndex].wallClockDate.timeIntervalSinceReferenceDate
            let rightTime = run[rightIndex].wallClockDate.timeIntervalSinceReferenceDate
            let midpoint = leftTime + (rightTime - leftTime) / 2
            var cutIndex = rightIndex
            if rightIndex > leftIndex + 1 {
                for candidateIndex in (leftIndex + 1)..<rightIndex {
                    let candidateTime =
                        run[candidateIndex].wallClockDate.timeIntervalSinceReferenceDate
                    if candidateTime > midpoint {
                        cutIndex = candidateIndex
                        break
                    }
                }
            }
            cutIndices.append(cutIndex)
        }

        guard !cutIndices.isEmpty else {
            return [run]
        }

        var result: [[PreparedAsset]] = []
        var startIndex = run.startIndex
        for cutIndex in cutIndices {
            guard cutIndex > startIndex else {
                continue
            }
            result.append(Array(run[startIndex..<cutIndex]))
            startIndex = cutIndex
        }
        if startIndex < run.endIndex {
            result.append(Array(run[startIndex..<run.endIndex]))
        }
        return result
    }

    private static func makeSession(from run: [PreparedAsset]) -> Session {
        let assetIDs = run.map(\.asset.stableID)
        let dates = run.map(\.asset.creationDate)
        let startDate = dates.min() ?? .distantPast
        let endDate = dates.max() ?? .distantPast
        let representativeCoordinate = ReplayGeography.centroid(
            of: run.compactMap(\.validCoordinate)
        )

        var timeZoneCounts: [String: Int] = [:]
        for asset in run {
            timeZoneCounts[asset.effectiveTimeZoneIdentifier, default: 0] += 1
        }
        let representativeTimeZone = timeZoneCounts.sorted { lhs, rhs in
            if lhs.value != rhs.value {
                return lhs.value > rhs.value
            }
            return lhs.key < rhs.key
        }.first?.key

        // Identity is anchored in time, not membership (as in
        // `EventSegmenter.makeEvent`): the median capture's half-hour bucket survives
        // members arriving mid-stream.
        let sortedDates = dates.sorted()
        let medianDate = sortedDates[sortedDates.count / 2]
        let zone = representativeTimeZone.flatMap(TimeZone.init(identifier:))
            ?? TimeZone(identifier: "GMT") ?? .current
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let parts = calendar.dateComponents([.year, .month, .day], from: startDate)
        let dayKey = String(
            format: "%04d-%02d-%02d",
            parts.year ?? 0, parts.month ?? 0, parts.day ?? 0
        )
        let medianBucket = String(
            Int(medianDate.timeIntervalSince1970 / 1_800), radix: 36
        )
        return Session(
            id: "session-\(dayKey)-\(medianBucket)",
            assetIDs: assetIDs,
            startDate: startDate,
            endDate: endDate,
            representativeCoordinate: representativeCoordinate,
            localTimeZoneIdentifier: representativeTimeZone
        )
    }

    private static func normalizedGap(_ value: Double) -> Double {
        if value.isNaN || value < 0 {
            return 0
        }
        return value
    }
}

extension Session {
    /// What a second phone took in another town meanwhile. See `SessionClusterer`.
    var isOfTheOtherPhone: Bool { id.contains(SessionClusterer.otherPhoneMark) }
    /// What stands behind its day: nothing for the library's own phone.
    var mark: String { SessionClusterer.mark(of: id) }
}
