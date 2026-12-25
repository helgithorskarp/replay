import Foundation
import Testing
@testable import ReplayCore

/// What a first open looks at first.
///
/// Every library here is invented. Times are minutes from an arbitrary Monday.
@Suite("The opening scan plan")
struct OpeningScanPlanTests {
    private static let start = Date(timeIntervalSince1970: 1_600_000_000)
    private static let home = Coordinate(latitude: 10, longitude: 10)
    private static let away = Coordinate(latitude: 12, longitude: 14)

    private static func frame(
        _ id: String, minute: Double, at place: Coordinate? = home,
        favourite: Bool = false, screenshot: Bool = false, clip: Bool = false,
        hints: Set<SourceHint> = [], side: Int = 4_000
    ) -> AssetRecord {
        AssetRecord(
            stableID: id,
            creationDate: start.addingTimeInterval(minute * 60),
            coordinate: place,
            mediaType: clip ? .video : .photo,
            duration: clip ? 6 : 0,
            pixelWidth: side, pixelHeight: side * 3 / 4,
            isFavorite: favourite, isScreenshot: screenshot,
            sourceHints: hints
        )
    }

    /// `count` frames, `every` minutes apart.
    private static func day(
        _ name: String, from minute: Double, count: Int, every step: Double = 6,
        at place: Coordinate? = home
    ) -> [AssetRecord] {
        (0..<count).map {
            frame("\(name)-\($0)", minute: minute + Double($0) * step, at: place)
        }
    }

    private static func names(_ ids: [String]) -> [String] {
        ids.reduce(into: []) { names, id in
            let name = String(id.prefix { $0 != "-" })
            if names.last != name { names.append(name) }
        }
    }

    private static let week = 7.0 * 24 * 60

    @Test("Occasions come whole, one after another")
    func whole() {
        let roll = Self.day("a", from: 0, count: 12)
            + Self.day("b", from: Self.week, count: 12)
            + Self.day("c", from: 2 * Self.week, count: 12)
        let ids = OpeningScanPlan.order(assets: roll.shuffled(), limit: 24)
        #expect(ids.count == 24)
        #expect(Self.names(ids).count == 2)
    }

    @Test("Four hours without a picture is a new occasion, three is not")
    func pause() {
        let roll = Self.day("a", from: 0, count: 10)
            + Self.day("b", from: 60 + 3 * 60, count: 10)
            + Self.day("c", from: 60 + 9 * 60, count: 5)
        // Afternoon and evening are one day, so half of it brings the rest.
        #expect(Set(Self.names(OpeningScanPlan.order(assets: roll, limit: 15))) == ["a", "b"])
    }

    @Test("Turning up far away is a new occasion, however short the pause")
    func jump() {
        let roll = Self.day("a", from: 0, count: 10)
            + Self.day("b", from: 90, count: 14, at: Self.away)
        #expect(Self.names(OpeningScanPlan.order(assets: roll, limit: 14)) == ["b"])
    }

    @Test("A day full of things beats an hour of one thing")
    func variety() {
        let burst = (0..<30).map { Self.frame("still-\($0)", minute: Double($0) * 0.05) }
        let roll = burst + Self.day("day", from: Self.week, count: 30, every: 15)
        #expect(Self.names(OpeningScanPlan.order(assets: roll, limit: 10)).first == "day")
    }

    @Test("Somewhere the roll is rarely beats the place it always is")
    func rarity() {
        let ordinary = (0..<20).flatMap {
            Self.day("home\($0)", from: Double($0) * Self.week, count: 12)
        }
        let roll = ordinary + Self.day("away", from: 30 * Self.week, count: 12, at: Self.away)
        #expect(Self.names(OpeningScanPlan.order(assets: roll, limit: 12)) == ["away"])
    }

    @Test("Saved pictures and screenshots wait until the camera has run out")
    func provenance() {
        let saved = (0..<20).map {
            Self.frame("saved-\($0)", minute: Double($0) * 6, at: nil, hints: [.savedFromWeb])
        }
        let screens = (0..<20).map {
            Self.frame("screen-\($0)", minute: Self.week + Double($0) * 6, at: nil, screenshot: true)
        }
        let roll = saved + screens + Self.day("camera", from: 2 * Self.week, count: 12)
        #expect(Self.names(OpeningScanPlan.order(assets: roll, limit: 12)) == ["camera"])
        #expect(OpeningScanPlan.order(assets: roll, limit: 100).count == roll.count)
    }

    @Test("A roll without a single place still leads with its favourite day")
    func noPlaces() {
        // Six frames to a day: too few to count for anything while every one of
        // them is doubted for having no place.
        var roll: [AssetRecord] = []
        for week in 0..<30 {
            for shot in 0..<6 {
                let minute = Double(week) * Self.week + Double(shot) * 6
                roll.append(Self.frame(
                    "day\(week)-\(shot)", minute: minute, at: nil,
                    favourite: week == 17 && shot < 2
                ))
            }
        }
        #expect(Self.names(OpeningScanPlan.order(assets: roll, limit: 6)) == ["day17"])
    }

    @Test("The rest of a day is what was left out of it, and of no other day")
    func restOfTheDay() {
        let roll = Self.day("big", from: 0, count: 40)
            + Self.day("small", from: Self.week, count: 10)
            + Self.day("other", from: 2 * Self.week, count: 40)
        let known = OpeningScanPlan.framesAtFirst
        let looked = Set((0..<known).map { "big-\($0 * 3)" } + (0..<10).map { "small-\($0)" })
        let shown = ["small-2", "big-6", "big-9"]
        let rest = OpeningScanPlan.rest(ofDaysWith: shown, assets: roll, looked: looked)
        #expect(looked.isDisjoint(with: rest))
        #expect(Self.names(rest) == ["big"])
        #expect(looked.count { $0.hasPrefix("big") } + rest.count
            == OpeningScanPlan.framesPerOccasion)
        #expect(OpeningScanPlan.rest(ofDaysWith: [], assets: roll, looked: []).isEmpty)
    }

    @Test("A hundred thousand photographs are put in order without a wait", .timeLimit(.minutes(1)))
    func huge() {
        var roll: [AssetRecord] = []
        for index in 0..<100_000 {
            roll.append(Self.frame("r-\(index)", minute: Double(index) * 40))
        }
        let clock = ContinuousClock()
        var ids: [String] = []
        let took = clock.measure { ids = OpeningScanPlan.order(assets: roll, limit: 800) }
        #expect(ids.count >= 800)
        #expect(Set(ids).count == ids.count)
        #expect(took < .seconds(20))
    }

    @Test("Twenty occasions are not all one summer")
    func years() {
        // Forty full weekends one year, five thinner ones in each of the four
        // years before it.
        let summer = (0..<40).flatMap {
            Self.day("now", from: Double(208 + $0) * Self.week, count: 24, every: 12)
                .map { asset in
                    var copy = asset
                    copy.stableID = "now\(asset.stableID)-\(asset.creationDate)"
                    return copy
                }
        }
        let before = (0..<20).flatMap {
            Self.day("then\($0)", from: Double($0) * 10 * Self.week, count: 16, every: 8)
        }
        let ids = OpeningScanPlan.order(assets: summer + before, limit: 400)
        let byID = Dictionary(uniqueKeysWithValues: (summer + before).map { ($0.stableID, $0) })
        let years = Set(ids.map {
            Calendar(identifier: .gregorian).component(.year, from: byID[$0]!.creationDate)
        })
        #expect(years.count >= 4)
    }

    @Test("A big day gives two dozen, from its first shot to its last")
    func capped() {
        let roll = Self.day("big", from: 0, count: 200)
            + Self.day("other", from: Self.week, count: 30)
        let first = OpeningScanPlan.order(assets: roll, limit: 1)
        #expect(first.count == OpeningScanPlan.framesPerOccasion)
        let picked = first.compactMap { Int($0.split(separator: "-")[1]) }.sorted()
        #expect(picked.first == 0)
        #expect(picked.last! > 185)
        #expect(zip(picked, picked.dropFirst()).allSatisfy { $1 - $0 <= 10 })
    }

    @Test("One of every burst before a second of any, and the favourite of it")
    func bursts() {
        var roll: [AssetRecord] = []
        for burst in 0..<30 {
            for take in 0..<4 {
                let minute = Double(burst) * 5 + Double(take) * 0.05
                roll.append(Self.frame(
                    "b\(burst)-\(take)", minute: minute, favourite: take == 2
                ))
            }
        }
        let chosen = OpeningScanPlan.spread(roll, count: 24)
        let bursts = Set(chosen.map { String($0.stableID.split(separator: "-")[0]) })
        #expect(bursts.count >= 24)
        #expect(chosen.allSatisfy { $0.isFavorite })
    }

    @Test("A small roll is looked at completely, and nothing twice")
    func small() {
        var roll = Self.day("a", from: 0, count: 90, every: 2)
        roll += (0..<40).map { Self.frame("lone\($0)", minute: Double($0 + 2) * Self.week) }
        roll += (0..<20).map {
            Self.frame("x\($0)", minute: Double($0) * 7, at: nil, screenshot: true)
        }
        let ids = OpeningScanPlan.order(assets: roll, limit: 800)
        #expect(Set(ids) == Set(roll.map(\.stableID)))
        #expect(ids.count == roll.count)
    }

    @Test("Asking for more only adds to the end")
    func prefix() {
        let roll = (0..<60).flatMap {
            Self.day("d\($0)", from: Double($0) * Self.week, count: 5 + $0 % 40)
        }
        let short = OpeningScanPlan.order(assets: roll, limit: 200)
        let long = OpeningScanPlan.order(assets: roll, limit: 500)
        #expect(Array(long.prefix(short.count)) == short)
        #expect(OpeningScanPlan.order(assets: roll.shuffled(), limit: 500) == long)
    }

    @Test("Nothing in, nothing out")
    func empty() {
        #expect(OpeningScanPlan.order(assets: [], limit: 800).isEmpty)
        #expect(OpeningScanPlan.order(assets: Self.day("a", from: 0, count: 3), limit: 0).isEmpty)
    }
}
