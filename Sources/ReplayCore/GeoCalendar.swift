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
    /// Fewer days with a place than these do not say where home is. Nor do days that lie in
    /// fewer weeks: those are a journey, of somebody whose camera names no place at home.
    static let daysThatTell = 10, weeksThatTell = 6
    /// People move. What counts is where they lived in the last year.
    static let lately: TimeInterval = 365 * 86_400
    /// Within these hours of a picture at home, now or before they moved, nobody is far away.
    static let onTheWay: TimeInterval = 6 * 3_600
    /// Between a picture at home and the next one elsewhere they were at home, unless it is
    /// so long that they may have moved.
    static let longestGap: TimeInterval = 60 * 86_400
    /// So many days with a place before and after one say whether that one was a visit.
    static let daysAround = 10
    /// They lived where they spent three in four of the days with a place of some twelve months,
    /// if some of these lie in ten of the months. No journey does that, however long, and no
    /// two summers far away, and hardly ever what somebody sends them.
    static let shareOfAYear = 0.75, monthsOfAYear = 10

    /// Where a picture was taken, and which of the library's clocks that place has.
    private struct Place {
        var date: Date
        var zone: String
        var clock: Int
        var day: Int { Int((date.timeIntervalSinceReferenceDate / 86_400).rounded(.down)) }
    }

    /// Where they lived before they moved, from the first day with a place there to the last.
    private typealias FormerHome = (days: ClosedRange<Date>, clock: Int, zone: String)

    /// These pictures and the zone they go by where they name none. That is the phone's own
    /// at home and wherever nobody can say where home is. One from a time when they lived
    /// elsewhere goes by the clock there.
    static func told(
        _ assets: [AssetRecord], phone: TimeZone, today: Date
    ) -> (assets: [AssetRecord], zone: TimeZone) {
        guard !RuleSwitches.isDisabled("places.homeClock") else { return (assets, phone) }
        // The phone's own is the first. Two zones that show the same all year are one clock.
        func year(_ zone: TimeZone) -> [Int] {
            (0..<53).map { zone.secondsFromGMT(for: today.addingTimeInterval(-lately * Double($0) / 52)) }
        }
        var clocks = [year(phone)], known: [String: Int] = [:]
        func clock(of name: String) -> Int? {
            if let clock = known[name] { return clock }
            guard let shown = TimeZone(identifier: name).map(year) else { return nil }
            let clock = clocks.firstIndex(of: shown) ?? clocks.count
            if clock == clocks.count { clocks.append(shown) }
            known[name] = clock
            return clock
        }
        var places: [Place] = [], others: [Date] = []
        for asset in assets {
            if asset.coordinate.map(ReplayGeography.isValid) == true,
               let zone = asset.timeZoneIdentifier ?? ReplayMath.placeTimeZoneIdentifier(for: asset),
               let clock = clock(of: zone) {
                places.append(Place(date: asset.creationDate, zone: zone, clock: clock))
            } else if asset.timeZoneIdentifier == nil {
                others.append(asset.creationDate)
            }
        }
        places.sort { ($0.date, $0.zone) < ($1.date, $1.zone) }
        var now = (zone: phone, clock: 0), left = Date.distantFuture
        if let home = home(of: places, until: today), home.clock != 0,
           let zone = TimeZone(identifier: home.zone) {
            let since = whenTheyLeft(home.clock, zone, for: phone, places: places, others: others, today: today)
            if fits(zone, better: phone, others.filter { $0 < since }) { (now, left) = ((zone, home.clock), since) }
        }
        let homes = formerHomes(in: places, now: now.clock).filter { home in
            TimeZone(identifier: home.zone).map {
                fits($0, better: now.zone, others.filter(home.days.contains))
            } ?? false
        }
        guard now.clock != 0 || !homes.isEmpty else { return (assets, phone) }
        // Where there was another home, each picture says which clock it goes by.
        return (assets.map { asset in
            let isOfNow = asset.creationDate >= left
            guard asset.timeZoneIdentifier == nil, isOfNow || !homes.isEmpty else { return asset }
            let home = homes.first { $0.days.contains(asset.creationDate) }
            var asset = asset
            asset.journeyZone = home?.zone ?? (isOfNow ? phone : now.zone).identifier
            return asset
        }, now.zone)
    }

    private static func formerHomes(in places: [Place], now: Int) -> [FormerHome] {
        func month(_ place: Place) -> Int { Int((Double(place.day) / 30).rounded(.down)) }
        guard let first = places.first.map(month), let last = places.last.map(month),
              places.contains(where: { $0.clock != now }) else { return [] }
        let months = Dictionary(grouping: places, by: month).mapValues { places in
            Dictionary(grouping: places, by: \.clock).mapValues { Set($0.map(\.day)).count }
        }
        var homes: [FormerHome] = []
        for start in first - 12...last {
            let year = (start..<start + 12).compactMap { months[$0] }
            let days = year.reduce(into: [:]) { days, month in days.merge(month) { $0 + $1 } }
            let enough = shareOfAYear * Double(days.values.reduce(0, +))
            guard let clock = days.first(where: { Double($0.value) >= enough })?.key, clock != now,
                  year.count(where: { $0[clock] != nil }) >= monthsOfAYear else { continue }
            func isThere(_ place: Place) -> Bool {
                place.clock == clock && start..<start + 12 ~= month(place)
            }
            // And up to the first day with a place elsewhere on either side.
            guard var from = places.firstIndex(where: isThere), var to = places.lastIndex(where: isThere)
            else { continue }
            func goesOn(_ one: Int, _ next: Int) -> Bool {
                places[next].clock == clock && places[next].date.timeIntervalSince(places[one].date) <= longestGap
            }
            while from > 0, places[from - 1].clock == clock, goesOn(from - 1, from) { from -= 1 }
            while to + 1 < places.count, goesOn(to, to + 1) { to += 1 }
            var stay = places[from].date - onTheWay...places[to].date + onTheWay
            if let before = homes.last, before.clock == clock, before.days.upperBound >= stay.lowerBound {
                stay = before.days.lowerBound...max(before.days.upperBound, stay.upperBound)
                homes.removeLast()
            }
            let zones = Dictionary(grouping: places[from...to].filter { $0.clock == clock }, by: \.zone).mapValues(\.count)
            homes.append((stay, clock, zones.max { ($0.value, $1.key) < ($1.value, $0.key) }?.key ?? ""))
        }
        return homes
    }

    /// Where more than half of the days with a place were spent.
    private static func home(of places: [Place], until today: Date) -> (zone: String, clock: Int)? {
        func days(_ places: [Place]) -> Set<Int> { Set(places.map(\.day)) }
        for since in [today.addingTimeInterval(-lately), .distantPast] {
            let byClock = Dictionary(grouping: places.lazy.filter { $0.date >= since }, by: \.clock)
            let count = byClock.values.reduce(0) { $0 + days($1).count }
            guard count >= daysThatTell,
                  let most = byClock.values.first(where: { days($0).count * 2 > count }),
                  Set(days(most).map { $0 / 7 }).count >= weeksThatTell else { continue }
            let zones = Dictionary(grouping: most, by: \.zone).mapValues { days($0).count }
            return zones.max { ($0.value, $1.key) < ($1.value, $0.key) }.map { ($0.key, most[0].clock) }
        }
        return nil
    }

    /// From when on a picture without a place is of the journey the phone is on.
    private static func whenTheyLeft(
        _ home: Int, _ zone: TimeZone, for phone: TimeZone, places: [Place], others: [Date], today: Date
    ) -> Date {
        // A day at home among many where the phone is now is a visit, or somebody sent its
        // pictures.
        var days: [(day: Int, isHome: Bool)] = []
        for place in places where place.clock == home || place.clock == 0 {
            if days.last?.day != place.day { days.append((place.day, false)) }
            if place.clock == home { days[days.count - 1].isHome = true }
        }
        let lastDay = days.indices.last { at in
            let near = days[max(0, at - daysAround)...min(days.count - 1, at + daysAround)]
            return days[at].isHome && near.count(where: \.isHome) * 4 >= near.count
        }.map { days[$0].day }
        guard let last = places.last(where: { $0.clock == home && $0.day == lastDay })?.date
        else { return .distantPast }
        let away = places.first { $0.date > last && $0.clock != home }?.date
        // Of yesterday the phone knows it itself.
        let since = last.addingTimeInterval(onTheWay)
        let until = min(away ?? .distantFuture, today.addingTimeInterval(-86_400))
        guard since < until else { return since }
        if let away, away.timeIntervalSince(last) <= longestGap { return until }
        // No place tells where they were between the two, and their nights may.
        let between = others.filter { since <= $0 && $0 < until }
        return nights(in: between, by: phone) > nights(in: between, by: zone) ? until : since
    }

    /// Whether these pictures may be of this clock. The places may have come with pictures that
    /// somebody sent from far away.
    private static func fits(_ zone: TimeZone, better other: TimeZone, _ pictures: [Date]) -> Bool {
        // Of clocks that are close nights say little, and little is wrong by them.
        guard let any = pictures.first,
              abs(zone.secondsFromGMT(for: any) - other.secondsFromGMT(for: any)) >= 4 * 3_600
        else { return true }
        return nights(in: pictures, by: zone) <= 3 + 2 * nights(in: pictures, by: other)
    }

    /// The days on which one of these was taken between two and six in the morning on this
    /// clock. On their own clock hardly anybody has many.
    private static func nights(in pictures: [Date], by zone: TimeZone) -> Int {
        Set(pictures.lazy.compactMap { date -> Int? in
            let time = Int(date.timeIntervalSinceReferenceDate) + zone.secondsFromGMT(for: date)
            let (day, second) = time.quotientAndRemainder(dividingBy: 86_400)
            return (2 * 3_600..<6 * 3_600).contains(second) ? day : nil
        }).count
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
              let capturedTimeZone = LocalClock.zone(identifier)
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
        ReplayMath.localComponents(
            asset.creationDate, timeZone: timeZone(for: asset, fallback: fallbackTimeZone),
            components: requestedComponents
        )
    }
}
