import Foundation

/// A small, platform-stable generator used anywhere Replay promises reproducible
/// output. Swift's standard `Hasher` is intentionally randomized between runs,
/// so it must never be used to derive a persisted post seed.
struct ReplaySeededGenerator: Sendable {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed &+ 0x9E37_79B9_7F4A_7C15
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var value = state
        value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
        value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
        return value ^ (value >> 31)
    }

    mutating func nextUnit() -> Double {
        Double(next() >> 11) / Double(UInt64(1) << 53)
    }

    mutating func index(upperBound: Int) -> Int {
        guard upperBound > 1 else { return 0 }
        return Int(next() % UInt64(upperBound))
    }
}

enum ReplayMath {
    static func clamp01(_ value: Double) -> Double {
        min(1, max(0, value.isFinite ? value : 0))
    }

    static func stableSeed(_ components: String...) -> UInt64 {
        var hash: UInt64 = 14_695_981_039_346_656_037
        for byte in components.joined(separator: "\u{1f}").utf8 {
            hash ^= UInt64(byte)
            hash &*= 1_099_511_628_211
        }
        return hash
    }

    /// The share of `sorted` that lies strictly below `value`, 0 to 1.
    static func shareBelow(_ value: Double, in sorted: [Double]) -> Double {
        var low = 0, high = sorted.count
        while low < high {
            let middle = (low + high) / 2
            if sorted[middle] < value { low = middle + 1 } else { high = middle }
        }
        return sorted.isEmpty ? 0 : Double(low) / Double(sorted.count)
    }

    static func percentile(_ values: [Double], _ percentile: Double) -> Double {
        guard !values.isEmpty else { return 0 }
        let sorted = values.sorted()
        let position = clamp01(percentile) * Double(sorted.count - 1)
        let lower = Int(position.rounded(.down))
        let upper = Int(position.rounded(.up))
        guard lower != upper else { return sorted[lower] }
        let fraction = position - Double(lower)
        return sorted[lower] * (1 - fraction) + sorted[upper] * fraction
    }

    /// Plain Euclidean distance; missing vectors are unknown, not far. Not RMS,
    /// which shrinks with dimension and would make every threshold depend on the
    /// embedding's size. Between unit-normalized vectors the scale holds at any
    /// dimension: duplicates under 0.4, same occasion 0.4 to 0.8, unrelated about
    /// 1.1.
    static func vectorDistance(_ lhs: [Double], _ rhs: [Double]) -> Double? {
        guard !lhs.isEmpty, !rhs.isEmpty else { return nil }
        let count = min(lhs.count, rhs.count)
        let one = FeaturePrint.fitted(lhs, to: count), two = FeaturePrint.fitted(rhs, to: count)
        let sum = zip(one.prefix(count), two.prefix(count)).reduce(0.0) {
            $0 + ($1.0 - $1.1) * ($1.0 - $1.1)
        }
        return sqrt(sum)
    }

    static func centroid(_ vectors: [[Double]]) -> [Double] {
        let usable = vectors.filter { !$0.isEmpty }
        guard let dimension = usable.map(\.count).min(), dimension > 0 else {
            return []
        }
        var result = Array(repeating: 0.0, count: dimension)
        for vector in usable {
            let vector = FeaturePrint.fitted(vector, to: dimension)
            for index in 0..<dimension {
                result[index] += vector[index]
            }
        }
        return result.map { $0 / Double(usable.count) }
    }

    static func haversineKilometers(_ lhs: Coordinate, _ rhs: Coordinate) -> Double {
        ReplayGeography.distanceKilometers(from: lhs, to: rhs)
    }

    static func placeKey(for coordinate: Coordinate, gridDegrees: Double) -> String {
        ReplayGeography.coarsePlaceKey(
            for: coordinate,
            gridDegrees: max(0.001, gridDegrees)
        ) ?? "invalid"
    }

    static func timeZone(for asset: AssetRecord, fallback: TimeZone) -> TimeZone {
        (asset.timeZoneIdentifier ?? asset.journeyZone).flatMap(LocalClock.zone) ?? fallback
    }

    /// The zone a caption prints dates and hours in. Capture metadata is trusted
    /// only when the asset has no GPS: an offline ingest stamps its own machine's
    /// zone on every asset, while the coordinate knows better. Clustering and day
    /// bucketing keep reading `timeZone(for:fallback:)`.
    ///
    /// Without a place it is the clock the header names, unless a picture with a place was
    /// taken close by (`HeaderClock.besidePlaces`).
    static func captionTimeZoneIdentifier(for asset: AssetRecord) -> String? {
        placeTimeZoneIdentifier(for: asset) ?? asset.headerClock.flatMap {
            asset.zoneOfPlaceBeside ?? HeaderClock.identifier(minutes: $0)
        }
    }

    /// The zone of the place the asset names itself.
    static func placeTimeZoneIdentifier(for asset: AssetRecord) -> String? {
        if let coordinate = asset.coordinate, ReplayGeography.isValid(coordinate) {
            return CoreTimeZoneResolver.identifier(for: coordinate)
        }
        return asset.timeZoneIdentifier
    }

    /// NOAA's low-precision solar altitude, degrees above the horizon at a
    /// UTC instant. Needs no timezone at all — which is exactly the point:
    /// the frames whose time-of-day captions are most suspect are the ones
    /// whose timezone metadata is missing, and "the sun was 47 degrees above
    /// the horizon" contradicts "after dark" under any reading. Same math as
    /// the loop's quality metric, so the app and its scorer cannot disagree.
    static func solarAltitudeDegrees(
        latitude: Double,
        longitude: Double,
        utc date: Date
    ) -> Double {
        let dayOfYear: Double, hour: Double, minute: Double, second: Double
        if let clock = LocalClock(date, in: .gmt),
           let day = LocalClock.dayNumber(clock.year, clock.month, clock.day),
           let newYear = LocalClock.dayNumber(clock.year, 1, 1) {
            dayOfYear = Double(day - newYear + 1)
            (hour, minute, second) = (
                Double(clock.hour), Double(clock.minute), Double(clock.second)
            )
        } else {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
            dayOfYear = Double(calendar.ordinality(of: .day, in: .year, for: date) ?? 1)
            let parts = calendar.dateComponents([.hour, .minute, .second], from: date)
            hour = Double(parts.hour ?? 0)
            minute = Double(parts.minute ?? 0)
            second = Double(parts.second ?? 0)
        }
        let fractionalYear = 2 * Double.pi / 365 * (dayOfYear - 1 + (hour - 12) / 24)
        let equationOfTime = 229.18 * (0.000075
            + 0.001868 * cos(fractionalYear)
            - 0.032077 * sin(fractionalYear)
            - 0.014615 * cos(2 * fractionalYear)
            - 0.040849 * sin(2 * fractionalYear))
        let declination = 0.006918
            - 0.399912 * cos(fractionalYear)
            + 0.070257 * sin(fractionalYear)
            - 0.006758 * cos(2 * fractionalYear)
            + 0.000907 * sin(2 * fractionalYear)
            - 0.002697 * cos(3 * fractionalYear)
            + 0.00148 * sin(3 * fractionalYear)
        let minutes = hour * 60 + minute + second / 60 + equationOfTime + 4 * longitude
        let wrapped = (minutes / 4).truncatingRemainder(dividingBy: 360)
        let hourAngleDegrees = (wrapped < 0 ? wrapped + 360 : wrapped) - 180
        let hourAngle = hourAngleDegrees * Double.pi / 180
        let radiansLatitude = latitude * Double.pi / 180
        let cosZenith = min(1, max(-1,
            sin(radiansLatitude) * sin(declination)
                + cos(radiansLatitude) * cos(declination) * cos(hourAngle)))
        return 90 - acos(cosZenith) * 180 / Double.pi
    }

    static func calendar(timeZone: TimeZone) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "en_US_POSIX")
        calendar.timeZone = timeZone
        return calendar
    }

    static func localComponents(
        _ date: Date,
        timeZone: TimeZone,
        components: Set<Calendar.Component>
    ) -> DateComponents {
        LocalClock(date, in: timeZone)?.components(components)
            ?? calendar(timeZone: timeZone).dateComponents(components, from: date)
    }

    static func hour(_ date: Date, in timeZone: TimeZone) -> Int? {
        LocalClock(date, in: timeZone)?.hour
            ?? localComponents(date, timeZone: timeZone, components: [.hour]).hour
    }

    static func year(_ date: Date, in timeZone: TimeZone) -> Int? {
        LocalClock(date, in: timeZone)?.year
            ?? localComponents(date, timeZone: timeZone, components: [.year]).year
    }

    /// "2019-07-04", by the clock of that zone.
    static func dayKey(_ date: Date, in timeZone: TimeZone) -> String {
        if let clock = LocalClock(date, in: timeZone) {
            return LocalClock.key(clock.year, clock.month, clock.day)
        }
        let parts = localComponents(date, timeZone: timeZone, components: [.year, .month, .day])
        return LocalClock.key(parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    static func monthKey(for asset: AssetRecord, fallback: TimeZone) -> String {
        monthKey(for: asset.creationDate, timeZone: timeZone(for: asset, fallback: fallback))
    }

    static func monthKey(for date: Date, timeZone: TimeZone) -> String {
        if let clock = LocalClock(date, in: timeZone) {
            return LocalClock.key(clock.year, clock.month)
        }
        let parts = localComponents(date, timeZone: timeZone, components: [.year, .month])
        return LocalClock.key(parts.year ?? 0, parts.month ?? 0)
    }

    static func season(
        for date: Date,
        timeZone: TimeZone,
        latitude: Double? = nil
    ) -> (Season, Int) {
        let components = localComponents(date, timeZone: timeZone, components: [.year, .month])
        let month = components.month ?? 1
        let year = components.year ?? 1970
        let northern: (Season, Int)
        switch month {
        case 3...5: northern = (.spring, year)
        case 6...8: northern = (.summer, year)
        case 9...11: northern = (.autumn, year)
        case 12: northern = (.winter, year)
        default: northern = (.winter, year - 1)
        }
        guard latitude.map({ $0 < 0 }) == true else { return northern }
        switch northern.0 {
        case .winter: return (.summer, northern.1)
        case .spring: return (.autumn, northern.1)
        case .summer: return (.winter, northern.1)
        case .autumn: return (.spring, northern.1)
        }
    }

    static func stableSum(_ values: [String: Double]) -> Double {
        values.keys.sorted().reduce(0) { $0 + (values[$1] ?? 0) }
    }
}
