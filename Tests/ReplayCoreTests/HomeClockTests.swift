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
    }

    /// Nothing has a place on this journey. It began when the last picture was taken at home,
    /// and hours after that one nobody is far away yet.
    @Test func aJourneyWithoutPlacesGoesByThePhone() {
        let atHomeUntilNow = Self.places(9...60, in: Self.home)
        func clock(_ daysAgo: Double, _ life: [AssetRecord]) -> String {
            Self.clock(of: Self.picture(daysAgo), among: life, phone: Self.phoneAway)
        }
        // These are of the morning at home and of the evening on the phone's clock.
        for daysAgo in [0.1, 2.25, 8.25] { #expect(clock(daysAgo, atHomeUntilNow) == Self.away) }
        for daysAgo in [8.8, 12.5] { #expect(clock(daysAgo, atHomeUntilNow) == Self.home) }
        // They came today, and by the clock of today their afternoons at home would be nights.
        let afternoons = (2...8).map { Self.picture(Double($0)) }
        for daysAgo in [2.25, 8.25] { #expect(clock(daysAgo, atHomeUntilNow + afternoons) == Self.home) }
        #expect(clock(0.1, atHomeUntilNow + afternoons) == Self.away)
        // Whoever moved long ago, and whose camera has named no place since.
        let moved = Self.places(150...350, in: Self.home)
        #expect(Self.clock(of: Self.picture(80.25), among: moved, phone: Self.phoneAway) == Self.away)
        #expect(Self.clock(of: Self.picture(200.5), among: moved, phone: Self.phoneAway) == Self.home)
    }

    /// The camera names no place at home, and did on two journeys.
    @Test func placesOfJourneysAloneAreNoHome() {
        let journeys = Self.places(20...30, in: Self.away) + Self.places(200...212, in: Self.away)
        for daysAgo in [5.5, 50.5, 205.5, 900] {
            #expect(Self.clock(of: Self.picture(daysAgo), among: journeys, phone: Self.phoneAtHome) == Self.home)
        }
    }

    /// Every week somebody sends pictures from far away, with their places. By that clock the
    /// afternoons at home would be nights.
    @Test func picturesFromAfarAreNoHome() {
        let sent = stride(from: 3, to: 360, by: 7).map { Self.picture(Double($0) + 0.4, in: Self.away) }
        let own = (1...200).map { Self.picture(Double($0)) }
        #expect(Self.clock(of: Self.picture(50.5), among: sent + own, phone: Self.phoneAtHome) == Self.home)
        // On a journey it is the other way round: the phone's clock makes nights of them.
        let life = Self.places(9...60, in: Self.home)
        #expect(Self.clock(of: Self.picture(50.5), among: life + own, phone: Self.phoneAway) == Self.home)
    }

    @Test func whoeverMovedLivesWhereTheyAreNow() {
        let moved = Self.places(400...900, in: Self.home) + Self.places(5...200, in: Self.away)
        #expect(Self.clock(of: Self.picture(50.5), among: moved, phone: Self.phoneAway) == Self.away)
        #expect(Self.clock(of: Self.picture(50.5), among: moved, phone: Self.phoneAtHome) == Self.away)
        // Most of the last year was in the old country, and one picture came from there since.
        let lately = Self.places(130...360, in: Self.home) + Self.places(2...128, in: Self.away)
            + [Self.picture(10.3, in: Self.home)]
        for (daysAgo, zone) in [(60.5, Self.away), (10.1, Self.away), (200.5, Self.home)] {
            #expect(Self.clock(of: Self.picture(daysAgo), among: lately, phone: Self.phoneAway) == zone)
        }
    }

    /// Home for a day between two journeys, or for a week and away for a week, is home.
    @Test func betweenTwoJourneysTheyAreAtHome() {
        func clock(_ daysAgo: Double, _ life: [AssetRecord]) -> String {
            Self.clock(of: Self.picture(daysAgo), among: life, phone: Self.phoneAway)
        }
        var there = Self.places(21...60, in: Self.home)
        there += Self.places(12...20, in: Self.away)
        there += Self.places(9...11, in: Self.home)
        there += Self.places(1...3, in: Self.away)
        #expect(clock(10.5, there) == Self.home)
        #expect(clock(6, there) == Self.home)
        #expect(clock(2.5, there) == Self.away)

        var commuter = Self.places(121...300, in: Self.home)
        for week in 0..<17 {
            let days = (week * 7 + 1)...(week * 7 + 7)
            commuter += Self.places(days, in: week.isMultiple(of: 2) ? Self.away : Self.home)
        }
        #expect(clock(10.5, commuter) == Self.home)
        #expect(clock(24.5, commuter) == Self.home)
        #expect(clock(5.5, commuter) == Self.away)

        // Weeks on a third clock say nothing about where the phone is now.
        var elsewhere = Self.places(30...90, in: Self.home)
        elsewhere += Self.places(3...28, in: "Etc/GMT-9")
        elsewhere.append(Self.picture(2, in: Self.home))
        #expect(clock(29.5, elsewhere) == Self.home)
        #expect(clock(1.9, elsewhere) == Self.home)
        #expect(clock(0.5, elsewhere) == Self.away)
    }

    /// In summer London has the clock of Algiers, and in winter it has not.
    @Test func clocksThatAreOneOnlyInSummerAreTwo() {
        let life = Self.places(1...60, in: "Europe/London")
        let algiers = TimeZone(identifier: "Africa/Algiers")!
        for days in [0.0, 134] {
            let today = Self.today.addingTimeInterval(days * Self.day)
            #expect(HomeClock.told(life, phone: algiers, today: today).zone.identifier == "Europe/London")
        }
    }

    @Test func whereNobodyKnowsHomeThePhoneSaysIt() {
        for few in [
            [], Self.places(20...28, in: Self.home),
            Self.places(20...40, in: Self.home) + Self.places(41...70, in: "Etc/GMT-9")
                + Self.places(71...90, in: "Etc/GMT+5"),
        ] {
            #expect(Self.clock(of: Self.picture(50.5), among: few, phone: Self.phoneAway) == Self.away)
        }
        // A life far behind says it of its own time, and nobody knows where they were since.
        let before = Self.places(500...560, in: Self.home)
        for (daysAgo, zone) in [(50.5, Self.away), (530.5, Self.home), (900, Self.home)] {
            #expect(Self.clock(of: Self.picture(daysAgo), among: before, phone: Self.phoneAway) == zone)
        }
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
