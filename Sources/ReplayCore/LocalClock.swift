import Foundation

/// What a clock on the wall showed when a picture was taken: the same answers as Foundation's
/// calendar, for a fraction of the work.
///
/// A feed asks for the day, the month or the hour of its pictures some hundred thousand times,
/// and making a calendar for each question took longer than comparing the pictures. What costs
/// is how far a zone is from Greenwich, so that is kept; the date is counted from it.
struct LocalClock {
    let year: Int
    let month: Int
    let day: Int
    let hour: Int
    let minute: Int
    let second: Int

    /// Before 1980 zones moved by odd seconds, and long before that the calendar was another
    /// one. For those days, and for any after 2099, Foundation has to be asked: nil.
    init?(_ date: Date, in zone: TimeZone) {
        let instant = date.timeIntervalSinceReferenceDate
        guard instant >= -662_688_000, instant < 3_124_224_000 else { return nil }
        let seconds = Int(instant.rounded(.down)) + Self.zones.offset(of: zone, at: date)
        // Counted from the first of March of the year 0, so that the day too many of a leap
        // year is the last one of its year.
        let days = seconds / 86_400 + 730_791 - (seconds % 86_400 < 0 ? 1 : 0)
        let rest = seconds - (days - 730_791) * 86_400
        let ofEra = days % 146_097
        let years = (ofEra - ofEra / 1_460 + ofEra / 36_524 - ofEra / 146_096) / 365
        let ofYear = ofEra - (365 * years + years / 4 - years / 100)
        let months = (5 * ofYear + 2) / 153
        year = days / 146_097 * 400 + years + (months >= 10 ? 1 : 0)
        month = months < 10 ? months + 3 : months - 9
        day = ofYear - (153 * months + 2) / 5 + 1
        hour = rest / 3_600
        minute = rest / 60 % 60
        second = rest % 60
    }

    /// Which day it is, counted from the first of January 1970. Nil for a date that may be of
    /// the old calendar, or none.
    static func dayNumber(_ year: Int, _ month: Int, _ day: Int) -> Int? {
        guard (1_600...9_999).contains(year), (1...12).contains(month), (1...31).contains(day)
        else { return nil }
        let year = month < 3 ? year - 1 : year
        let ofYear = (153 * (month < 3 ? month + 9 : month - 3) + 2) / 5 + day - 1
        return year * 365 + year / 4 - year / 100 + year / 400 + ofYear - 719_468
    }

    /// The parts somebody asked for. Nil where one of them is not kept here.
    func components(_ wanted: Set<Calendar.Component>) -> DateComponents? {
        var parts = DateComponents()
        for part in wanted {
            switch part {
            case .year: parts.year = year
            case .month:
                parts.month = month
                // Foundation says so too. In a set the day would be another one without it.
                parts.isLeapMonth = false
            case .day: parts.day = day
            case .hour: parts.hour = hour
            case .minute: parts.minute = minute
            case .second: parts.second = second
            default: return nil
            }
        }
        return parts
    }

    /// "2019-07" or "2019-07-04", as `String(format: "%04d-%02d-%02d")` writes it.
    static func key(_ year: Int, _ month: Int, _ day: Int? = nil) -> String {
        guard (0...9_999).contains(year), (0...99).contains(month), (0...99).contains(day ?? 0)
        else {
            let start = String(format: "%04d-%02d", year, month)
            return day.map { start + String(format: "-%02d", $0) } ?? start
        }
        return String(unsafeUninitializedCapacity: 10) { letters in
            func write(_ number: Int, at place: Int) {
                letters[place] = UInt8(48 + number / 10)
                letters[place + 1] = UInt8(48 + number % 10)
            }
            write(year / 100, at: 0)
            write(year % 100, at: 2)
            letters[4] = UInt8(ascii: "-")
            write(month, at: 5)
            guard let day else { return 7 }
            letters[7] = UInt8(ascii: "-")
            write(day, at: 8)
            return 10
        }
    }

    /// The zone of that name, as `TimeZone(identifier:)` makes it. The same few are asked for
    /// for every picture.
    static func zone(_ name: String) -> TimeZone? { zones.zone(name) }

    private static let zones = Zones()

    /// How far each zone was from Greenwich on a day. That says nothing of any picture, and
    /// changes only when iOS learns new rules, with which the app begins anew.
    private final class Zones: @unchecked Sendable {
        private final class Zone {
            let zone: TimeZone?
            var offsets: [Int: Int] = [:]
            init(_ zone: TimeZone?) { self.zone = zone }
        }
        private let lock = NSLock()
        private var known: [String: Zone] = [:]

        private func known(_ name: String, _ make: () -> TimeZone?) -> Zone {
            if let zone = known[name] { return zone }
            let zone = Zone(make())
            if known.count > 600 { known.removeAll() }
            known[name] = zone
            return zone
        }

        func zone(_ name: String) -> TimeZone? {
            lock.lock()
            defer { lock.unlock() }
            return known(name) { TimeZone(identifier: name) }.zone
        }

        func offset(of zone: TimeZone, at date: Date) -> Int {
            let day = Int((date.timeIntervalSinceReferenceDate / 86_400).rounded(.down))
            let name = zone.identifier
            lock.lock()
            defer { lock.unlock() }
            let its = known(name) { TimeZone(identifier: name) }
            if let offset = its.offsets[day] { return offset }
            let morning = Date(timeIntervalSinceReferenceDate: Double(day) * 86_400)
            let offset = zone.secondsFromGMT(for: morning)
            // On a day on which the clocks change every question is asked again.
            guard zone.secondsFromGMT(for: morning + 86_400) == offset else {
                return zone.secondsFromGMT(for: date)
            }
            its.offsets[day] = offset
            return offset
        }
    }
}
