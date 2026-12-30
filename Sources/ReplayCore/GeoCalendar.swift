import Foundation

/// Pure, deterministic geographic helpers shared by clustering and later lenses.
public enum ReplayGeography {
    /// Returns the great-circle distance between two WGS-84 coordinates.
    ///
    /// Invalid coordinates return infinity so callers conservatively treat them
    /// as unrelated rather than accidentally merging them.
    public static func distanceKilometers(
        from lhs: Coordinate,
        to rhs: Coordinate
    ) -> Double {
        guard isValid(lhs), isValid(rhs) else {
            return .infinity
        }

        let earthRadiusKilometers = 6_371.0088
        let latitude1 = degreesToRadians(lhs.latitude)
        let latitude2 = degreesToRadians(rhs.latitude)
        let latitudeDelta = degreesToRadians(rhs.latitude - lhs.latitude)
        let longitudeDelta = degreesToRadians(rhs.longitude - lhs.longitude)

        let haversine =
            sin(latitudeDelta / 2) * sin(latitudeDelta / 2)
            + cos(latitude1) * cos(latitude2)
                * sin(longitudeDelta / 2) * sin(longitudeDelta / 2)
        let centralAngle = 2 * atan2(
            sqrt(max(0, haversine)),
            sqrt(max(0, 1 - haversine))
        )
        return earthRadiusKilometers * centralAngle
    }

    /// Computes a spherical centroid, including locations around the antimeridian.
    public static func centroid(of coordinates: [Coordinate]) -> Coordinate? {
        let validCoordinates = coordinates.filter(isValid)
        guard !validCoordinates.isEmpty else {
            return nil
        }

        var x = 0.0
        var y = 0.0
        var z = 0.0
        for coordinate in validCoordinates {
            let latitude = degreesToRadians(coordinate.latitude)
            let longitude = degreesToRadians(coordinate.longitude)
            x += cos(latitude) * cos(longitude)
            y += cos(latitude) * sin(longitude)
            z += sin(latitude)
        }

        let count = Double(validCoordinates.count)
        x /= count
        y /= count
        z /= count
        let horizontal = sqrt(x * x + y * y)
        guard horizontal > 0 || abs(z) > 0 else {
            return validCoordinates[0]
        }

        return Coordinate(
            latitude: radiansToDegrees(atan2(z, horizontal)),
            longitude: radiansToDegrees(atan2(y, x))
        )
    }

    /// Produces a stable, offline place key by rounding into a coordinate grid.
    public static func coarsePlaceKey(
        for coordinate: Coordinate,
        gridDegrees: Double
    ) -> String? {
        guard isValid(coordinate),
              gridDegrees.isFinite,
              gridDegrees > 0
        else {
            return nil
        }

        let latitudeCell = Int(floor((coordinate.latitude + 90) / gridDegrees))
        let longitudeCell = Int(floor((coordinate.longitude + 180) / gridDegrees))
        return "\(latitudeCell):\(longitudeCell)"
    }

    public static func isValid(_ coordinate: Coordinate) -> Bool {
        coordinate.latitude.isFinite
            && coordinate.longitude.isFinite
            && (-90...90).contains(coordinate.latitude)
            && (-180...180).contains(coordinate.longitude)
            && !isNowhere(coordinate)
    }

    /// Two zeros are what cameras and apps write that do not know where they are. The place
    /// itself is open sea.
    static func isNowhere(_ coordinate: Coordinate) -> Bool {
        coordinate.latitude == 0 && coordinate.longitude == 0
            && !RuleSwitches.isDisabled("places.zeroIsNone")
    }

    /// These pictures, and none of them was taken nowhere. The zone it had was the one of
    /// that sea.
    static func withoutNowhere(_ assets: [AssetRecord]) -> [AssetRecord] {
        guard assets.contains(where: { $0.coordinate.map(isNowhere) == true }) else { return assets }
        return assets.map { asset in
            guard let coordinate = asset.coordinate, isNowhere(coordinate) else { return asset }
            var asset = asset
            asset.coordinate = nil
            if asset.timeZoneIdentifier == CoreTimeZoneResolver.identifier(for: coordinate) {
                asset.timeZoneIdentifier = nil
            }
            return asset
        }
    }

    private static func degreesToRadians(_ degrees: Double) -> Double {
        degrees * .pi / 180
    }

    private static func radiansToDegrees(_ radians: Double) -> Double {
        radians * 180 / .pi
    }
}

/// The clock of home. A picture without a place goes by it, and not by the clock the phone
/// happens to have today: whoever opens the app on a journey would find their evenings at home
/// cut in two, the pictures without a place hours away from those with one.
enum HomeClock {
    /// Fewer days with a place than these do not say where home is.
    static let daysThatTell = 10
    /// People move. What counts is where they lived in the last year.
    static let lately: TimeInterval = 365 * 86_400

    /// These pictures and the zone they go by where they name none. That is the phone's own
    /// at home and wherever nobody can say where home is.
    static func told(
        _ assets: [AssetRecord], phone: TimeZone, today: Date
    ) -> (assets: [AssetRecord], zone: TimeZone) {
        guard !RuleSwitches.isDisabled("places.homeClock") else { return (assets, phone) }
        let places = assets.compactMap { asset -> (date: Date, zone: String)? in
            guard asset.coordinate.map(ReplayGeography.isValid) == true else { return nil }
            return (asset.timeZoneIdentifier ?? ReplayMath.placeTimeZoneIdentifier(for: asset))
                .map { (asset.creationDate, $0) }
        }
        guard let home = home(of: places, until: today), !isOneClock(home, phone, today) else {
            return (assets, phone)
        }
        // What came since they left is of the journey. Of yesterday the phone knows it itself.
        let lastAtHome = places.filter { $0.zone == home.identifier }.map(\.date).max()
        let firstAway = places.filter { $0.date > lastAtHome ?? .distantPast }.map(\.date).min()
        let left = min(firstAway ?? .distantFuture, today.addingTimeInterval(-86_400))
        return (assets.map { asset in
            guard asset.creationDate >= left, asset.timeZoneIdentifier == nil else { return asset }
            var asset = asset
            asset.journeyZone = phone.identifier
            return asset
        }, home)
    }

    /// The zone more than half of the days with a place were spent in.
    private static func home(of places: [(date: Date, zone: String)], until today: Date) -> TimeZone? {
        for since in [today.addingTimeInterval(-lately), .distantPast] {
            var days: [String: Set<Int>] = [:]
            for place in places where place.date >= since {
                days[place.zone, default: []]
                    .insert(Int((place.date.timeIntervalSinceReferenceDate / 86_400).rounded(.down)))
            }
            let count = days.values.reduce(0) { $0 + $1.count }
            guard count >= daysThatTell else { continue }
            return days.first { $0.value.count * 2 > count }.flatMap { TimeZone(identifier: $0.key) }
        }
        return nil
    }

    /// Whether two clocks show the same time, in summer and in winter.
    private static func isOneClock(_ one: TimeZone, _ other: TimeZone, _ today: Date) -> Bool {
        [today, today.addingTimeInterval(-lately / 2)].allSatisfy {
            one.secondsFromGMT(for: $0) == other.secondsFromGMT(for: $0)
        }
    }
}

/// Local-calendar operations that never consult global process locale or timezone.
public enum ReplayLocalCalendar {
    /// Uses capture metadata when it contains a valid IANA timezone identifier.
    /// Coordinates deliberately are not reverse-geocoded: that would violate
    /// Replay's offline-only boundary. The App adapter supplies the identifier.
    public static func timeZone(
        for asset: AssetRecord,
        fallback: TimeZone
    ) -> TimeZone {
        guard let identifier = asset.timeZoneIdentifier ?? asset.journeyZone,
              let capturedTimeZone = TimeZone(identifier: identifier)
        else {
            return fallback
        }
        return capturedTimeZone
    }

    /// A sortable instant whose UTC fields equal the asset's local wall-clock
    /// fields. This lets clustering compare "10:00 to 12:00" across timezones
    /// without relying on the process timezone.
    public static func wallClockDate(
        for asset: AssetRecord,
        fallbackTimeZone: TimeZone
    ) -> Date {
        let resolvedTimeZone = timeZone(for: asset, fallback: fallbackTimeZone)
        let offset = resolvedTimeZone.secondsFromGMT(for: asset.creationDate)
        return asset.creationDate.addingTimeInterval(TimeInterval(offset))
    }

    /// Returns Gregorian local components in the asset's capture timezone.
    public static func components(
        _ requestedComponents: Set<Calendar.Component>,
        for asset: AssetRecord,
        fallbackTimeZone: TimeZone
    ) -> DateComponents {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "en_US_POSIX")
        calendar.timeZone = timeZone(for: asset, fallback: fallbackTimeZone)
        return calendar.dateComponents(requestedComponents, from: asset.creationDate)
    }
}
