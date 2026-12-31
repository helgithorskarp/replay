import Foundation
import Testing
@testable import ReplayCore

/// The day, the month and the hour of a picture are counted instead of asked of Foundation.
/// They are what a feed is grouped by, so not one of them may come out another.
@Suite("What the clock showed")
struct LocalClockTests {
    private let zones = [
        "UTC", "Atlantic/Reykjavik", "Europe/Berlin", "Europe/London", "America/New_York",
        "America/St_Johns", "America/Sao_Paulo", "Asia/Kathmandu", "Asia/Tehran",
        "Australia/Lord_Howe", "Pacific/Apia", "Pacific/Kiritimati", "Africa/Casablanca",
        "Antarctica/Troll",
    ]

    private func foundation(_ date: Date, _ zone: TimeZone) -> [Int?] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let parts = calendar.dateComponents(
            [.year, .month, .day, .hour, .minute, .second], from: date
        )
        return [parts.year, parts.month, parts.day, parts.hour, parts.minute, parts.second]
    }

    @Test
    func itSaysWhatFoundationSays() throws {
        for name in zones {
            let zone = try #require(TimeZone(identifier: name))
            // A little less than ten days apart, so that every hour has its turn.
            var dates = stride(from: 320_000_000.0, to: 1_900_000_000, by: 859_213.7)
                .map(Date.init(timeIntervalSince1970:))
            // And around every change of the clocks.
            var change = Date(timeIntervalSince1970: 1_500_000_000)
            for _ in 0..<12 {
                guard let next = zone.nextDaylightSavingTimeTransition(after: change) else { break }
                dates += [-86_400, -3_601, -1, 0, 1, 3_599, 3_600, 7_200, 86_400].map(next.addingTimeInterval)
                change = next
            }
            var wrong = 0
            for date in dates {
                guard let clock = LocalClock(date, in: zone) else { wrong += 1; continue }
                let its = [clock.year, clock.month, clock.day, clock.hour, clock.minute, clock.second]
                if its != foundation(date, zone) { wrong += 1 }
            }
            #expect(wrong == 0, "\(name)")
        }
    }

    /// Before 1980 and after 2099 it does not know, and whoever asks hears it from Foundation.
    @Test
    func aDayItDoesNotKnowIsAskedOfFoundation() throws {
        let zone = try #require(TimeZone(identifier: "Europe/Amsterdam"))
        for year in [-1.0e10, -2.0e9, -3.0e8, 4.2e9, 9.0e9] {
            let date = Date(timeIntervalSince1970: year)
            #expect(LocalClock(date, in: zone) == nil)
            let parts = foundation(date, zone)
            #expect(ReplayMath.hour(date, in: zone) == parts[3])
            #expect(ReplayMath.dayKey(date, in: zone) == String(
                format: "%04d-%02d-%02d", parts[0] ?? 0, parts[1] ?? 0, parts[2] ?? 0
            ))
        }
    }

    /// In most of the world Foundation is asked for the first hours of the day this begins with
    /// and the clock for the rest. A camera that lost its date starts again on just that day.
    @Test
    func aDayIsOneDayWhoeverIsAsked() throws {
        let begins = Date(timeIntervalSinceReferenceDate: -662_688_000)
        for name in ["America/New_York", "Europe/Berlin", "Asia/Tokyo"] {
            let zone = try #require(TimeZone(identifier: name))
            let days = [-1_800.0, 1_800].map {
                ReplayMath.localComponents(
                    begins + $0, timeZone: zone, components: [.year, .month, .day]
                )
            }
            #expect(LocalClock(begins - 1_800, in: zone) == nil)
            #expect(days[0] == days[1] && days[0].hashValue == days[1].hashValue, "\(name)")
        }
    }

    @Test
    func aKeyIsWrittenAsItWas() {
        for (year, month, day) in [(2019, 7, 4), (987, 12, 31), (0, 1, 1), (12_019, 7, 4), (-3, 1, 2)] {
            #expect(LocalClock.key(year, month) == String(format: "%04d-%02d", year, month))
            #expect(LocalClock.key(year, month, day)
                == String(format: "%04d-%02d-%02d", year, month, day))
        }
    }

    @Test
    func daysAreCountedAsFoundationCountsThem() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        for day in stride(from: -100_000, to: 60_000, by: 37) {
            let date = Date(timeIntervalSince1970: Double(day) * 86_400)
            let parts = calendar.dateComponents([.year, .month, .day], from: date)
            #expect(try LocalClock.dayNumber(
                #require(parts.year), #require(parts.month), #require(parts.day)
            ) == day)
        }
    }

    /// What is kept of a zone is kept under its name and the day, so a picture that is told
    /// another zone, or another time, has the hour of that one at once.
    @Test
    func anotherZoneIsAnotherHour() throws {
        let noon = Date(timeIntervalSince1970: 1_720_094_400)
        func hour(_ zone: String, _ date: Date) -> Int? {
            let asset = AssetRecord(stableID: "a", creationDate: date, timeZoneIdentifier: zone)
            return ReplayMath.hour(date, in: ReplayMath.timeZone(for: asset, fallback: .gmt))
        }
        #expect(hour("UTC", noon) == 12)
        #expect(hour("Asia/Tokyo", noon) == 21)
        #expect(hour("America/New_York", noon) == 8)
        #expect(hour("UTC", noon) == 12)
        #expect(hour("America/New_York", noon.addingTimeInterval(180 * 86_400)) == 7)
        #expect(hour("Nowhere/Atall", noon) == 12)
    }
}
