import Foundation
import Testing

@testable import ReplayCore

/// A party does not end at midnight. What no other post tells of its last hours joins the post
/// of the evening, and that is told with the evening's date.
@Suite struct NightGoesOnTests {
    struct Party: Sendable, CustomTestStringConvertible {
        var name: String
        /// Minutes after nine in the evening. Midnight is 180.
        var minutes: [Double]
        /// It was on a journey, so many hours west of the phone.
        var hoursWest = 0
        /// These look much like its first picture.
        var alike = Set<Int>()
        var testDescription: String { name }
    }

    /// Days out long before, and the party. Its pictures have nothing in common but the hour.
    private func library(_ party: Party, on day: String) throws -> ([AssetRecord], [String: VisionSignals]) {
        var (assets, signals) = InventedRoll.days(9, framesPerDay: 6)
        let start = try #require(ISO8601DateFormatter().date(from: "\(day)T21:00:00Z"))
        for at in assets.indices { assets[at].creationDate -= 400 * 86_400 }
        for (shot, minute) in party.minutes.enumerated() {
            var asset = AssetRecord(
                stableID: "party-\(shot)", creationDate: start + minute * 60 + Double(party.hoursWest) * 3_600,
                timeZoneIdentifier: party.hoursWest == 0 ? "UTC" : "Etc/GMT+\(party.hoursWest)"
            )
            asset.hasCameraMetadata = true
            (asset.pixelWidth, asset.pixelHeight) = (4_032, 3_024)
            assets.append(asset)
            signals[asset.stableID] = VisionSignals(
                assetID: asset.stableID, aestheticScore: 0.7 + Double(shot % 5) / 20,
                faceRects: [NormalizedRect(x: 0.35, y: 0.3, width: 0.22, height: 0.26)],
                sceneLabels: [SceneLabel("people", confidence: 0.8)]
            )
        }
        for (at, asset) in assets.enumerated() {
            var vector = [Double](repeating: 0, count: 96)
            vector[at] = 1
            let shot = at - assets.count + party.minutes.count
            if party.alike.contains(shot) { (vector[at], vector[at - shot]) = (0.6, 0.8) }
            signals[asset.stableID]?.featureVector = vector
        }
        return (assets, signals)
    }

    private func feed(
        of party: Party, on day: String = "2024-03-09", behind standing: Bool = false,
        openedAfter opened: Int = 0, reading isRead: Bool = false, hiding hidden: [PostSpec] = [],
        whileItIsRead isFirstTime: Bool = false, comingMeanwhile: Bool = false,
        hearts: Set<Int> = [], loving loved: [PostSpec] = []
    ) throws -> [PostSpec] {
        var (assets, signals) = try library(party, on: day)
        for at in assets.indices where hearts.contains(where: { assets[at].stableID == "party-\($0)" }) {
            assets[at].isFavorite = true
        }
        func isNew(_ id: String) -> Bool { id.hasPrefix("party-") && Int(id.dropFirst(6))! >= opened }
        func made(of assets: [AssetRecord], around state: FeedState?) -> FeedState {
            var input = InventedRoll.input(assets: assets, signals: signals)
            // The last pass asks how much each picture is worth.
            let scalars = JunkProbe.assetScalars(asset: assets[0], signal: signals[assets[0].stableID]!)
            input.configuration.worthinessProbe = JunkProbe(
                weights: Array(repeating: 0, count: 96 + scalars.count), bias: 0.2
            )
            input.feedState.readerChoices.hidden = hidden.map {
                HiddenChoice(post: $0, hiddenAt: input.referenceDate, isStory: true)
            }
            if let state {
                input.feedState = state
                input.retainedQueueIsLocked = true
                input.retainedQueueIsFinished = !isFirstTime
                input.newAssetIDs = Set(assets.map(\.stableID).filter(isNew))
            }
            for post in loved { input.feedState.readerChoices.love(post, at: input.referenceDate) }
            if isFirstTime, let queue = state?.queue {
                input.isStoryByStory = true
                // All of them are promised. Somebody has come to the one of the party, or to the
                // one before it.
                let its = queue.firstIndex { $0.orderedAssetIDs.contains("party-0") }!
                var reveal = StreamingRevealState()
                (reveal.isOpen, reveal.revealedPostIDs) = (true, queue.map(\.id))
                reveal.seenDepth = isRead ? its + 1 : its
                #expect(its > 0)
                input.feedState.streamingReveal = reveal
            }
            return ReplayPipeline.run(input).state
        }
        var before = standing || opened > 0
            ? made(of: assets.filter { !isNew($0.stableID) }, around: nil) : nil
        if isRead, !isFirstTime { before = before.map { TellingHistory.markSeen(throughDepth: $0.queue.count, in: $0) } }
        let made = made(of: assets, around: before).queue
        guard comingMeanwhile, let known = before?.queue else { return made }
        // They came to it after all, before this feed was there.
        var reveal = StreamingRevealState()
        (reveal.isOpen, reveal.revealedPostIDs) = (true, known.map(\.id))
        reveal.seenDepth = known.count
        return StreamingRevealPolicy.withoutCompany(forReached: known, in: made, state: reveal)
    }

    private func own(_ post: PostSpec) -> [Int] {
        post.orderedAssetIDs.compactMap { $0.hasPrefix("party-") ? Int($0.dropFirst(6)) : nil }.sorted()
    }

    @Test(arguments: [
        Party(name: "a picture every fifty minutes", minutes: [0, 50, 110, 170, 200, 280]),
        Party(name: "two before midnight and six after", minutes: [150, 170, 185, 200, 215, 230, 245, 260]),
        Party(name: "six before midnight and two after", minutes: [60, 80, 100, 120, 140, 160, 190, 215]),
        Party(name: "one before and one after", minutes: [172, 186]),
        Party(name: "on a journey", minutes: [60, 80, 100, 120, 140, 160, 190, 215], hoursWest: 5),
        Party(name: "one before and one after on a journey", minutes: [172, 186], hoursWest: 5),
    ], [false, true])
    func allOfItIsTold(_ party: Party, behind standing: Bool) throws {
        let feed = try feed(of: party, behind: standing)
        #expect(Set(feed.flatMap(own)) == Set(party.minutes.indices))
        // One post tells both sides of midnight, and by the day on which it began.
        let late = Set(party.minutes.indices.filter { party.minutes[$0] >= 180 })
        let both = feed.filter { !late.isDisjoint(with: own($0)) && !late.isSuperset(of: own($0)) }
        #expect(!both.isEmpty)
        #expect(both.allSatisfy { $0.headline == "March 9, 2024" })
    }

    /// The app is opened at a quarter to midnight and again the next day. What came after joins
    /// the evening, whether somebody has read it or not.
    @Test(arguments: [false, true])
    func theEveningThatStandsTakesInTheNight(_ isRead: Bool) throws {
        let party = Party(name: "six before midnight and one after", minutes: [60, 80, 100, 120, 140, 160, 190])
        let feed = try feed(of: party, openedAfter: 6, reading: isRead)
        #expect(Set(feed.flatMap(own)) == Set(0..<7))
        #expect(feed.filter { own($0).contains(6) }.map(\.headline) == ["March 9, 2024"])
    }

    /// The app is opened in the middle of a party. What is told of it later joins the post of the
    /// day, for as long as nobody has been to that. Whoever has seen it finds the rest behind it.
    @Test(arguments: [false, true])
    func theRestOfTheDayJoinsItsPost(_ isRead: Bool) throws {
        let party = Party(name: "six, and three more", minutes: [10, 20, 40, 60, 80, 100, 130, 145, 160])
        let posts = try feed(of: party, openedAfter: 6, reading: isRead).map(own).filter { !$0.isEmpty }
        #expect(posts == (isRead ? [Array(0..<6), Array(6..<9)] : [Array(0..<9)]))
    }

    /// The library is still being read, and the day of a post is known to its end by now. Nobody
    /// has come to that post, so it tells the rest too. What was read stays as it was. The rest
    /// is another post where each of it shows something else, and else it waits.
    @Test func aDayThatIsReadToItsEndIsToldToItsEnd() throws {
        func posts(_ later: [Double], reading isRead: Bool, alike: Set<Int> = []) throws -> [[Int]] {
            try feed(
                of: Party(name: "six, and more", minutes: [10, 20, 40, 60, 80, 100] + later, alike: alike),
                openedAfter: 6, reading: isRead, whileItIsRead: true
            ).map(own).filter { !$0.isEmpty }
        }
        #expect(try posts([130, 145], reading: false) == [Array(0..<8)])
        #expect(try posts([130, 145], reading: true) == [Array(0..<6), [6, 7]])
        #expect(try posts([130, 145, 160], reading: true) == [Array(0..<6), [6, 7, 8]])
        #expect(try posts([130, 145, 160], reading: true, alike: [7]) == [Array(0..<6)])
        #expect(try posts([130, 145], reading: true, alike: [7]) == [Array(0..<6)])
        #expect(try posts([130], reading: true) == [Array(0..<6)])
    }

    /// Two pictures of a day that was read look alike, so they wait. With a heart in Photos on
    /// one of them, or on a post of the two, somebody said what they think of them.
    @Test func whatIsLovedOfAReadDayDoesNotWait() throws {
        func posts(hearts: Set<Int> = [], loving loved: [PostSpec] = []) throws -> [PostSpec] {
            try feed(
                of: Party(name: "six, and two more", minutes: [10, 20, 40, 60, 80, 100, 130, 145], alike: [7]),
                openedAfter: 6, reading: true, whileItIsRead: true, hearts: hearts, loving: loved
            ).filter { !own($0).isEmpty }
        }
        #expect(try posts().map(own) == [Array(0..<6)])
        for heart in [6, 7] {
            #expect(try posts(hearts: [heart]).map(own) == [Array(0..<6), [6, 7]], "a heart on \(heart)")
        }
        let both = try #require(try posts(hearts: [7]).last)
        #expect(try posts(loving: [both]).map(own) == [Array(0..<6), [6, 7]])
    }

    /// Somebody comes to that post while the feed is being made in which it tells the rest too.
    /// They see it as it was, and the rest does as if they had been there before.
    @Test func whoComesToADayWhileItIsMadeWholeMeetsItOnce() throws {
        func posts(_ later: [Double], alike: Set<Int> = []) throws -> [[Int]] {
            try feed(
                of: Party(name: "six, and more", minutes: [10, 20, 40, 60, 80, 100] + later, alike: alike),
                openedAfter: 6, whileItIsRead: true, comingMeanwhile: true
            ).map(own).filter { !$0.isEmpty }
        }
        #expect(try posts([130, 145]) == [Array(0..<6), [6, 7]])
        #expect(try posts([130, 145], alike: [7]) == [Array(0..<6)])
        #expect(try posts([130]) == [Array(0..<6)])
    }

    /// Whenever it is opened: nothing is told twice.
    @Test(arguments: [false, true])
    func nothingOfANightIsToldTwice(_ isRead: Bool) throws {
        for minutes in [
            [100, 120, 160, 190, 210], [60, 80, 100, 120, 140, 160, 190, 215], [150, 170, 185, 200, 215, 230, 245, 260],
        ] as [[Double]] {
            for opened in 1..<minutes.count {
                let told = try feed(
                    of: Party(name: "a party", minutes: minutes), openedAfter: opened, reading: isRead
                ).flatMap(own)
                #expect(told.sorted() == Array(minutes.indices), "opened after \(opened) of \(minutes)")
            }
        }
    }


    @Test func newYearsEveKeepsItsName() throws {
        let feed = try feed(
            of: Party(name: "one before and one after", minutes: [172, 186]), on: "2024-12-31"
        )
        #expect(feed.filter { own($0) == [0, 1] }.map(\.headline) == ["New Year's Eve 2024"])
    }

    /// Whoever put the last hours away does not meet the rest of them in the post of the evening.
    @Test func whatWasPutAwayDoesNotJoinTheEvening() throws {
        let party = Party(
            name: "dinner, and dancing at night",
            minutes: [60, 80, 100, 120] + (0..<12).map { 200 + 2 * Double($0) }
        )
        let late = Set(4..<16)
        var hidden = try #require(try feed(of: party).first { late.isSuperset(of: own($0)) && !own($0).isEmpty })
        // It had not shown all of them.
        hidden.orderedAssetIDs = Array(hidden.orderedAssetIDs.prefix(8))
        let after = try feed(of: party, hiding: [hidden])
        #expect(after.contains { !late.isSuperset(of: own($0)) })
        #expect(after.allSatisfy { late.isSuperset(of: own($0)) || late.isDisjoint(with: own($0)) })
    }

    /// A long night is told in several posts. With all of them put away it stays away, and no
    /// other is made of what they had shown.
    @Test func aNightPutAwayInPartsStaysAway() throws {
        let party = Party(
            name: "an hour of dancing", minutes: [60, 80, 100, 120] + (0..<36).map { 200 + 2 * Double($0) }
        )
        let hidden = try feed(of: party).filter { !own($0).isEmpty }
        #expect(hidden.count > 2)
        let after = try feed(of: party, hiding: hidden)
        #expect(after.count > 2 && after.allSatisfy { own($0).isEmpty })
    }

    /// Somebody slept in between, and what they photograph before breakfast is of the next day.
    @Test func whoeverSleptBeginsAnotherDay() throws {
        let feed = try feed(of: Party(name: "a sleep between them", minutes: [160, 170, 420]))
        #expect(feed.allSatisfy { !own($0).contains(2) || own($0) == [2] })
    }
}
