import Foundation
import Testing
@testable import ReplayCore

/// The order in which a library is looked at behind somebody who reads. All of it is invented.
/// Times are hours from the midnight before a Monday.
@Suite("The library, story by story")
struct StoryPlanTests {
    private static let monday = Date(timeIntervalSince1970: 1_600_041_600)
    private static let home = Coordinate(latitude: 10, longitude: 10)
    private static let away = Coordinate(latitude: 12, longitude: 14)
    private static let week = 7.0 * 24

    /// `count` photographs, six minutes apart.
    private static func shots(
        _ name: String, from hour: Double, count: Int = 4, at place: Coordinate = home, screenshot: Bool = false
    ) -> [AssetRecord] {
        (0..<count).map {
            AssetRecord(
                stableID: "\(name)\($0)", creationDate: monday.addingTimeInterval((hour + Double($0) / 10) * 3_600),
                coordinate: screenshot ? nil : place, timeZoneIdentifier: "GMT", pixelWidth: 4_000, pixelHeight: 3_000,
                isScreenshot: screenshot
            )
        }
    }
    /// `count` photographs, twenty seconds apart.
    private static func crowd(_ name: String, from hour: Double, count: Int) -> [AssetRecord] {
        shots(name, from: hour, count: count).enumerated().map { at, shot in
            var shot = shot
            shot.creationDate = monday.addingTimeInterval(hour * 3_600 + Double(at) * 20)
            return shot
        }
    }
    private static func plan(_ roll: [AssetRecord], trips: [[String]] = []) -> StoryPlan {
        StoryPlan(assets: roll.shuffled(), trips: trips, deviceTimeZone: .gmt)
    }
    private static func post(_ ids: String...) -> PostSpec { .sample(id: ids.joined(), assetIDs: ids) }
    private static func names(_ ids: [String]) -> [String] {
        ids.reduce(into: []) { names, id in
            let name = String(id.prefix { !$0.isNumber })
            if names.last != name { names.append(name) }
        }
    }

    /// Morning, evening and what came after midnight are one day. The next morning is another.
    @Test func aDayIsAStory() {
        let day = Self.shots("morning", from: 9) + Self.shots("evening", from: 20) + Self.shots("night", from: 26)
        let plan = Self.plan(day + Self.shots("next", from: 34))
        #expect(plan.stories.map(Set.init) == [Set(day.map(\.stableID)), ["next0", "next1", "next2", "next3"]])
        // By the clock of the place where it was taken.
        #expect(plan.stories.first == day.map(\.stableID))
    }

    /// One of many hundred photographs would keep everything else waiting.
    @Test func aJourneyIsAStoryUnlessItIsVeryLong() {
        let days = (0..<3).map { Self.shots("day", from: 9 + 24 * Double($0), count: 1, at: Self.away) }
            .enumerated().map { at, shots in shots.map { shot in var shot = shot; shot.stableID = "day\(at)"; return shot } }
        let trip = days.joined().map(\.stableID)
        #expect(Self.plan(Array(days.joined())).stories.count == 3)
        #expect(Self.plan(Array(days.joined()), trips: [trip]).stories == [trip])
        let long = (0..<7).flatMap { Self.shots("long\($0)x", from: 6 + 24 * Double($0), count: 100, at: Self.away) }
        #expect(Self.plan(long, trips: [long.map(\.stableID)]).stories.count == 7)
    }

    /// A wedding of a thousand photographs, and other days. Whoever reads a post of the wedding
    /// comes to another day before all of it has been looked at.
    @Test func aDayOfThousandsKeepsNobodyWaiting() {
        // Three hours without a pause to speak of, and dinner after twenty minutes of none.
        let day = Self.crowd("church", from: 10, count: 500) + Self.crowd("dinner", from: 13.1, count: 700)
        let roll = day + Self.shots("other", from: 10 + Self.week)
        let plan = Self.plan(roll)
        #expect(plan.stories.dropLast().allSatisfy { (300...600).contains($0.count) })
        #expect(plan.stories.first == day.prefix(500).map(\.stableID), "it ends with the church")
        #expect(plan.stories.joined().elementsEqual(roll.map(\.stableID)))
        let order = plan.order(looked: [], ahead: ["church7"])
        #expect(Set(order.prefix(500)) == Set(day.prefix(500).map(\.stableID)))
        #expect(order[500..<504] == ["other0", "other1", "other2", "other3"])
        #expect(plan.order(looked: []).suffix(700) == day.suffix(700).map(\.stableID)[...])
        // Whoever comes to a post of the dinner has the dinner next.
        #expect(plan.order(looked: Set(order.prefix(500)), ahead: ["dinner0"]).first == "dinner0")
        #expect(order.count == roll.count && Set(order) == Set(roll.map(\.stableID)))
        // The church is known, and a post may be made of it.
        #expect(plan.ready(looked: Set(order.prefix(500)), told: []).count == 500)
        // An album that came in with one date has no pause at all.
        let album = day.map { shot in var shot = shot; shot.creationDate = Self.monday; return shot }
        #expect(Self.plan(album).stories.allSatisfy { (300...600).contains($0.count) })
        // One that is no longer than a journey may be is told whole.
        #expect(Self.plan(Array(day.prefix(600))).stories.count == 1)
    }

    /// Sixty photographs at home on the morning they left, and a journey of 550. No day of it is
    /// long, so it stays one story. So do two journeys that share a day.
    @Test func aSharedDayTakesNoJourneyApart() {
        let trip = (0..<10).flatMap { Self.shots("trip\($0)x", from: 24 * Double($0) + ($0 == 0 ? 14 : 9), count: 55, at: Self.away) }
        let others = (0..<40).flatMap { Self.shots("other\($0)x", from: 24 * Double(20 + $0) + 12) }
        let whole = Self.shots("home", from: 6, count: 60) + trip
        let plan = Self.plan(whole + others, trips: [trip.map(\.stableID)])
        #expect(plan.stories.first == whole.map(\.stableID))
        #expect(plan.order(looked: [], ahead: ["home0"]).prefix(610) == whole.map(\.stableID)[...])
        let next = (9..<17).flatMap { Self.shots("next\($0)x", from: 24 * Double($0) + 16, count: 40, at: Self.away) }
        #expect(Self.plan(trip + next, trips: [trip, next].map { $0.map(\.stableID) }).stories.map(\.count) == [870])
    }

    /// They married and left that evening. The wedding goes in parts, and the other days of the
    /// journey are one story that is worth what it was.
    @Test func aJourneyOutlivesTheLongDayItBeganWith() {
        let wedding = Self.crowd("church", from: 8, count: 400) + Self.crowd("dinner", from: 14, count: 400)
        let trip = (0..<5).flatMap { Self.shots("trip\($0)x", from: 24 * Double($0) + ($0 == 0 ? 19 : 9), count: 30, at: Self.away) }
        let others = (0..<40).flatMap { Self.shots("other\($0)x", from: 24 * Double(20 + $0) + 12) }
        let plan = Self.plan(wedding + trip + others, trips: [trip.map(\.stableID)])
        #expect(plan.stories.prefix(3).map(\.count) == [400, 430, 120])
        #expect(plan.stories[2] == trip.dropFirst(30).map(\.stableID))
        #expect(plan.order(looked: []).firstIndex(of: "trip1x0")! < 700)
    }

    /// The morning, three hours of nothing, and an evening. Neither is cut, however small.
    @Test func aLongDayIsCutWhereNobodyTookAnything() {
        let morning = Self.crowd("morning", from: 9, count: 250), evening = Self.crowd("evening", from: 14, count: 380)
        let other = Self.shots("other", from: 10 + Self.week)
        let plan = Self.plan(morning + evening + other)
        #expect(plan.stories == [morning, evening, other].map { $0.map(\.stableID) })
        let looked = Set(plan.order(looked: [], ahead: ["evening0"]).prefix(380))
        #expect(plan.ready(looked: looked, told: []) == Set(evening.map(\.stableID)))
        // Five before breakfast do not stand for the day, and are not left for last either.
        let early = Self.shots("early", from: 6, count: 5), long = Self.shots("day", from: 9, count: 100)
            + Self.crowd("night", from: 19, count: 497)
        let day = Self.plan(early + long + other)
        #expect(day.stories.map(\.count) == [5, 597, 4])
        #expect(day.order(looked: []).first == "day0")
        #expect(day.order(looked: []).prefix(602).suffix(5) == early.map(\.stableID)[...])
    }

    /// Thirty here and there while they got ready, and the wedding in one go. It is the wedding
    /// that waits for nobody.
    @Test func theLongestPartStandsForTheDay() {
        let ready = Self.shots("ready", from: 7, count: 30), wedding = Self.crowd("wedding", from: 14, count: 590)
        let late = Self.shots("late", from: 21, count: 45)
        let others = (0..<40).flatMap { Self.shots("other\($0)x", from: 24 * Double(20 + $0) + 12, count: 12) }
        for day in [ready + wedding, wedding + late, ready + wedding + late] {
            let order = Self.plan(day + others).order(looked: [])
            #expect(order.prefix(590) == wedding.map(\.stableID)[...])
            #expect(order.prefix(day.count + 48).filter { !$0.hasPrefix("other") }.count == day.count)
        }
    }

    /// What the reader comes to next, in that order, and each to its end. Nothing twice, and all.
    @Test func whatStandsInFrontOfTheReaderComesFirst() {
        let roll = ["a", "b", "c", "d", "e"].enumerated().flatMap { at, name in
            Self.shots(name, from: 10 + Double(at) * Self.week)
        }
        let screens = Self.shots("screen", from: 40, screenshot: true)
        let plan = Self.plan(roll + screens)
        let order = plan.order(looked: ["d1", "a3"], ahead: ["d1", "b2", "d0"])
        #expect(Self.names(order).prefix(2) == ["d", "b"])
        #expect(order.prefix(7) == ["d0", "d2", "d3", "b0", "b1", "b2", "b3"])
        #expect(Self.names(order).last == "screen")
        #expect(order.count == Set(order).count)
        #expect(Set(order) == Set((roll + screens).map(\.stableID)).subtracting(["d1", "a3"]))
    }

    /// Three days like any other of one summer, and one of another year.
    @Test func theOthersAreSpreadOverTheYears() {
        let roll = Self.shots("a", from: 10) + Self.shots("b", from: 10 + Self.week)
            + Self.shots("c", from: 10 + 2 * Self.week) + Self.shots("old", from: 10 - 104 * Self.week)
        #expect(Self.names(Self.plan(roll).order(looked: [])).prefix(2).contains("old"))
    }

    /// A day of which half is known waits, unless a post of it stands in the feed already.
    @Test func aFeedIsMadeOfWholeStories() {
        let plan = Self.plan(Self.shots("a", from: 10) + Self.shots("b", from: 10 + Self.week))
        let looked: Set = ["a0", "a1", "a2", "a3", "b0", "b1"]
        #expect(plan.ready(looked: looked, told: []) == ["a0", "a1", "a2", "a3"])
        #expect(plan.ready(looked: looked, told: ["b1"]) == looked)
    }

    /// Only when the whole of them is known, and part of it was not.
    @Test func thePostsAheadCanBeToldBetterOnceTheirDaysAreKnown() {
        let plan = Self.plan(Self.shots("a", from: 10) + Self.shots("b", from: 10 + Self.week))
        let before: Set = ["a0", "a1", "b0", "b1", "b2", "b3"]
        let a = Self.post("a0", "a1"), b = Self.post("b0", "b1")
        #expect(!plan.knowsMore(about: [a, b], looked: before.union(["a2"]), than: before))
        #expect(plan.knowsMore(about: [a, b], looked: before.union(["a2", "a3"]), than: before))
        #expect(!plan.knowsMore(about: [b], looked: before.union(["a2", "a3"]), than: before))
        #expect(!plan.knowsMore(about: [PostSpec](), looked: before, than: before))
    }

    /// A season goes on for months, so its last pictures are looked at long after its first. It
    /// is told when all of it is known, and never from the half that is.
    @Test func whatGoesOnForMonthsWaitsForItsLastPicture() {
        let (assets, signals) = InventedRoll.days(30, framesPerDay: 1)
        func seasons(knowing known: Int) -> Set<String> {
            var input = InventedRoll.input(
                assets: assets,
                signals: signals.filter { Int($0.key.split(separator: "-")[1])! < known }
            )
            input.isStoryByStory = true
            return Set(ReplayPipeline.run(input).readyClusterIDs)
        }
        #expect(seasons(knowing: 30).isSuperset(of: ["season:winter:2023", "season:summer:2024"]))
        #expect(seasons(knowing: 25).contains("season:winter:2023"))
        #expect(!seasons(knowing: 25).contains("season:summer:2024"))
    }
}
