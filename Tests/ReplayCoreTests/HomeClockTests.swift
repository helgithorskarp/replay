import Foundation
import Testing

@testable import ReplayCore

/// The feed of a life is the same wherever the phone is when it is made.
struct HomeClockTests {
    private static let day: TimeInterval = 86_400
    /// The morning of the day the feed is made.
    private static let today = Date(timeIntervalSince1970: 1_780_012_800)
    private static let home = "Etc/GMT+10", away = "Etc/GMT-3"
    private static var phoneAtHome: TimeZone { TimeZone(identifier: home)! }
    private static var phoneAway: TimeZone { TimeZone(identifier: away)! }

    /// A picture from so many days ago, with a place in this zone or with none.
    private static func picture(_ daysAgo: Double, in zone: String? = nil) -> AssetRecord {
        AssetRecord(
            stableID: "\(daysAgo)-\(zone ?? "none")",
            creationDate: today.addingTimeInterval(-daysAgo * day),
            coordinate: zone.map { Coordinate(latitude: -30, longitude: $0 == home ? -145 : 45) },
            timeZoneIdentifier: zone
        )
    }

    private static func places(_ days: ClosedRange<Int>, in zone: String) -> [AssetRecord] {
        days.map { picture(Double($0), in: zone) }
    }

    private static func clock(of picture: AssetRecord, among others: [AssetRecord], phone: TimeZone) -> String {
        let told = HomeClock.told(others + [picture], phone: phone, today: today)
        return ReplayMath.timeZone(for: told.assets.last!, fallback: told.zone).identifier
    }

    @Test func aPictureWithoutAPlaceGoesByTheClockOfHome() {
        let life = Self.places(20...60, in: Self.home) + Self.places(100...106, in: Self.away)
        for daysAgo in [30.5, 80, 900] {
            for phone in [Self.phoneAtHome, Self.phoneAway] {
                #expect(Self.clock(of: Self.picture(daysAgo), among: life, phone: phone) == Self.home)
            }
        }
        // One with a place knows better.
        #expect(Self.clock(of: Self.picture(103.5, in: Self.away), among: life, phone: Self.phoneAway) == Self.away)
    }

    @Test func whatCameOnThisJourneyGoesByThePhone() {
        let life = Self.places(9...60, in: Self.home) + Self.places(1...6, in: Self.away)
        func clock(_ daysAgo: Double) -> String {
            Self.clock(of: Self.picture(daysAgo), among: life, phone: Self.phoneAway)
        }
        #expect(clock(5.5) == Self.away)
        #expect(clock(0.1) == Self.away)
        #expect(clock(8) == Self.home)
        // Nothing has a place yet on this journey, and the phone knows where it is today.
        let atHomeUntilNow = Self.places(3...60, in: Self.home)
        #expect(Self.clock(of: Self.picture(0.1), among: atHomeUntilNow, phone: Self.phoneAway) == Self.away)
        #expect(Self.clock(of: Self.picture(2), among: atHomeUntilNow, phone: Self.phoneAway) == Self.home)
    }

    @Test func whoeverMovedLivesWhereTheyAreNow() {
        let moved = Self.places(400...900, in: Self.home) + Self.places(5...200, in: Self.away)
        #expect(Self.clock(of: Self.picture(50.5), among: moved, phone: Self.phoneAway) == Self.away)
        #expect(Self.clock(of: Self.picture(50.5), among: moved, phone: Self.phoneAtHome) == Self.away)
    }

    @Test func whereNobodyKnowsHomeThePhoneSaysIt() {
        for few in [
            [], Self.places(20...28, in: Self.home),
            Self.places(20...40, in: Self.home) + Self.places(41...70, in: "Etc/GMT-9")
                + Self.places(71...90, in: "Etc/GMT+5"),
        ] {
            #expect(Self.clock(of: Self.picture(50.5), among: few, phone: Self.phoneAway) == Self.away)
        }
        // A life far behind says it where the last year has too little.
        #expect(
            Self.clock(of: Self.picture(50.5), among: Self.places(500...540, in: Self.home), phone: Self.phoneAway)
                == Self.home
        )
    }

    /// Two names of one clock are not a journey.
    @Test func atHomeNothingChanges() {
        let life = Self.places(1...60, in: "Europe/Vienna") + [Self.picture(3.5), Self.picture(0.1)]
        for phone in ["Europe/Vienna", "Europe/Berlin"].compactMap(TimeZone.init(identifier:)) {
            let told = HomeClock.told(life, phone: phone, today: Self.today)
            #expect(told.zone == phone && told.assets == life)
        }
    }

    /// Every second picture has no place, as from a chat or a camera.
    @Test func theFeedIsTheSameWhereverThePhoneIs() {
        var (assets, signals) = InventedRoll.days(40, framesPerDay: 6)
        for at in assets.indices {
            let hasPlace = at.isMultiple(of: 2)
            assets[at].coordinate = hasPlace ? assets[at].coordinate : nil
            assets[at].timeZoneIdentifier = hasPlace ? "Etc/GMT-1" : nil
        }
        func told(_ phone: String) -> [[String]] {
            var input = InventedRoll.input(assets: assets, signals: signals)
            input.deviceTimeZone = TimeZone(identifier: phone)!
            return ReplayPipeline.run(input).state.queue.map {
                [$0.headline, $0.subhead] + $0.orderedAssetIDs
            }
        }
        let atHome = told("Etc/GMT-1")
        #expect(atHome.count > 10)
        #expect(told("Etc/GMT+8") == atHome)
        #expect(told("Etc/GMT-12") == atHome)
    }
}
