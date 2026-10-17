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

        var temporalRuns: [[PreparedAsset]] = []
        var currentRun: [PreparedAsset] = []
        currentRun.reserveCapacity(preparedAssets.count)

        for asset in preparedAssets {
            if let previous = currentRun.last,
               asset.wallClockDate.timeIntervalSince(previous.wallClockDate)
                    > allowedTimeGap {
                temporalRuns.append(currentRun)
                currentRun = []
            }
            currentRun.append(asset)
        }
        if !currentRun.isEmpty {
            temporalRuns.append(currentRun)
        }

        var sessionAssetRuns: [[PreparedAsset]] = []
        for run in temporalRuns {
            sessionAssetRuns.append(
                contentsOf: splitByLocatedAnchors(
                    run,
                    allowedDistanceGap: allowedDistanceGap
                )
            )
        }

        // Same disambiguation as event IDs: two short sessions sharing a
        // half-hour median bucket get chronological suffixes.
        var sessions = sessionAssetRuns.map(makeSession)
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

        // Identity anchored in time, not membership (see the event-ID note
        // in EventSegmenter.makeEvent): the median capture's half-hour
        // bucket survives members arriving mid-stream, where a membership
        // hash renames the session on every junk verdict.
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
