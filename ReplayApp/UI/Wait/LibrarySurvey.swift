import Foundation
import ReplayCore
import simd

/// What is known of a library before a single photograph has been looked at:
/// how many there are, since when, and where they were taken.
///
/// Made off the main thread, because it grows with the library.
struct LibrarySurvey: Sendable {
    var total = 0
    /// "photos and videos since 2019", what the number counts.
    var noun = ""
    /// Where photographs were taken, the oldest first. An even sample of a very
    /// large library, which keeps its shape.
    var lights: [SIMD3<Float>] = []
    /// For each light, how many of the whole library had been taken by then.
    var taken: [Int] = []
    /// The same places at the size of a city, the one with the most days first.
    var places: [GlobeModel.Cluster] = []

    private static let mostLights = 3_600

    init() {}

    init(records: [AssetRecord], calendar: Calendar = .current) {
        let records = records.sorted { $0.creationDate < $1.creationDate }
        total = records.count
        noun = Self.noun(for: records, calendar: calendar)
        let located = records.indices.filter {
            records[$0].coordinate.map(ReplayGeography.isValid) == true
        }
        let step = Double(max(1, Double(located.count) / Double(Self.mostLights)))
        for position in stride(from: 0.0, to: Double(located.count), by: step) {
            let index = located[Int(position)]
            guard let place = records[index].coordinate else { continue }
            lights.append(GlobePainter.place(
                latitude: place.latitude, longitude: place.longitude
            ))
            taken.append(index + 1)
        }
        places = Self.places(in: records)
    }

    /// How many lights are on when `count` of the library have been counted.
    func lights(at count: Int) -> Int {
        var low = 0, high = taken.count
        while low < high {
            let middle = (low + high) / 2
            if taken[middle] <= count { low = middle + 1 } else { high = middle }
        }
        return low
    }

    static func noun(for records: [AssetRecord], calendar: Calendar) -> String {
        let videos = records.contains { $0.mediaType == .video }
        let photos = records.contains { $0.mediaType != .video }
        let one = records.count == 1
        let kind = switch (photos, videos) {
        case (true, true): "photos and videos"
        case (_, true): one ? "video" : "videos"
        default: one ? "photo" : "photos"
        }
        let dates = records.map(\.creationDate).filter { !MetadataPrefilter.isNoDate($0) }.sorted()
        guard let first = beginning(of: dates, in: calendar.timeZone), let last = dates.last
        else { return kind }
        var style = Date.FormatStyle.dateTime.year()
        style.calendar = calendar
        let isOneYear = calendar.isDate(first, equalTo: last, toGranularity: .year)
        return "\(kind) \(isOneYear ? "from" : "since") \(first.formatted(style))"
    }

    /// Since when the library is there, which is not always its oldest date. A camera that
    /// lost the time begins again years before the first photograph, and one old print that
    /// was scanned is not the year somebody began to take pictures.
    private static func beginning(of dates: [Date], in zone: TimeZone) -> Date? {
        let year = 366 * 86_400.0
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        func isAlone(_ count: Int) -> Bool { count <= 3 && count * 100 <= dates.count }
        var rest = dates[...]
        // Old prints of several years are few only if all of them together are.
        var prints = 0, firstPrint: Date?
        while let first = rest.first,
              let next = rest.indices.dropFirst().first(where: {
                  dates[$0].timeIntervalSince(dates[$0 - 1]) > year
              }) {
            let early = rest[..<next]
            let isFar = dates[next].timeIntervalSince(dates[next - 1]) > 5 * year
            // Whoever does not see that the clock is wrong goes on using the camera.
            let isLostTime = early.allSatisfy { isSoonAfterClocksBegin($0, days: 2, in: calendar) }
                || isFar && isSoonAfterClocksBegin(first, days: 2, in: calendar)
                && early.allSatisfy { isSoonAfterClocksBegin($0, days: 31, in: calendar) }
            if !isLostTime {
                guard isFar, isAlone(early.count) else { break }
                prints += early.count
                firstPrint = firstPrint ?? first
            }
            rest = rest[next...]
        }
        return isAlone(prints) ? rest.first : firstPrint
    }

    /// In the first days after the first of January of these years, or on the day before
    /// it, because a camera writes no zone.
    private static func isSoonAfterClocksBegin(
        _ date: Date, days: Double, in calendar: Calendar
    ) -> Bool {
        [1980, 1999, 2000, 2001].contains {
            guard let start = calendar.date(from: DateComponents(year: $0, month: 1, day: 1))
            else { return false }
            return (-86_400 ..< days * 86_400).contains(date.timeIntervalSince(start))
        }
    }

    /// Photographs less than fifty kilometres apart are one place, about the
    /// size of a city, and weigh as much as the days they were taken on. It stands
    /// on its busiest spot and never on a middle, which can fall into the sea.
    private static func places(in records: [AssetRecord]) -> [GlobeModel.Cluster] {
        struct Spot { var days = 0, last = Int.min, at: Coordinate }
        struct City {
            let at: SIMD3<Double>
            var days = 0, last = Int.min
            var spots: [SIMD2<Int32>: Spot] = [:]
        }
        let reach = cos(50.0 / 6_371)
        var cities: [City] = []
        var latest = 0
        for record in records {
            guard let here = record.coordinate, ReplayGeography.isValid(here) else { continue }
            let at = SIMD3<Double>(GlobePainter.place(
                latitude: here.latitude, longitude: here.longitude
            ))
            // Most photographs were taken where the one before was.
            if !cities.indices.contains(latest) || simd_dot(cities[latest].at, at) < reach {
                latest = cities.firstIndex { simd_dot($0.at, at) >= reach } ?? cities.count
                if latest == cities.count { cities.append(City(at: at)) }
            }
            // The day by the sun there, which is near enough to count days.
            let day = Int((
                (record.creationDate.timeIntervalSince1970 + here.longitude * 240) / 86_400
            ).rounded(.down))
            if day != cities[latest].last {
                cities[latest].last = day
                cities[latest].days += 1
            }
            let cell = SIMD2(
                Int32((here.latitude * 50).rounded()), Int32((here.longitude * 50).rounded())
            )
            var spot = cities[latest].spots[cell] ?? Spot(at: here)
            if day != spot.last { spot.last = day; spot.days += 1 }
            cities[latest].spots[cell] = spot
        }
        let most = Double(cities.map(\.days).max() ?? 1)
        return cities.sorted { $0.days > $1.days }.compactMap { city in
            guard let spot = city.spots.max(by: {
                ($0.value.days, $1.key.x, $1.key.y) < ($1.value.days, $0.key.x, $0.key.y)
            })?.value else { return nil }
            return GlobeModel.Cluster(
                latitude: spot.at.latitude, longitude: spot.at.longitude,
                weight: pow(Double(city.days) / most, 0.45)
            )
        }
    }
}
