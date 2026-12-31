import Foundation
import Testing
@testable import ReplayCore

/// What the split takes out of a post of its day, and no post shows in the end, goes back
/// to that post. A morning at sea and the sunset over the harbour are one day, and either
/// is better there than nowhere.
@Suite("What was split off comes back")
struct SplitComesBackTests {
    private let gull = InventedDay.Shot(id: "gull", hour: 8, event: "morning", worth: 0.8)
    private let harbour = InventedDay.Shot(
        id: "harbour", hour: 19, event: "evening", worth: 0.56
    )
    private let gannet = InventedDay.Shot(id: "gannet", hour: 8, event: "morning", worth: 0.66)
    private let flowers = InventedDay.Shot(id: "flowers", hour: 13, event: "noon", worth: 0.8)
    private let path = InventedDay.Shot(id: "path", hour: 13.5, event: "noon", worth: 0.7)

    /// Too plain to be a post, and good enough for the day it is from.
    @Test func aPartThatMayNotStandAloneGoesBackToItsDay() throws {
        #expect(try InventedDay().posts(of: [gull, harbour]) == [["gull", "harbour"]])
    }

    /// Somebody deletes the picture that came back. The post is the one it was before, and
    /// with any other deleted it is what it would have been.
    @Test func aPictureThatCameBackTakesNobodyWithItWhenItGoes() throws {
        func left(
            _ shots: [InventedDay.Shot], without gone: String, joinedBy more: String? = nil
        ) throws -> PostSpec? {
            var post = try #require(try InventedDay().specs(of: shots).first)
            #expect(Set(post.orderedAssetIDs) == Set(shots.map(\.id)))
            if let more { post.orderedAssetIDs.append(more) }
            let saved = try JSONDecoder().decode(
                PostSpec.self, from: JSONEncoder().encode(post)
            )
            let assets = shots.map {
                ($0.id, AssetRecord(
                    stableID: $0.id, creationDate: Date(timeIntervalSince1970: 1_754_870_400)
                        .addingTimeInterval($0.hour * 3_600),
                    timeZoneIdentifier: "UTC", pixelWidth: 3_024, pixelHeight: 4_032
                ))
            }
            let rest = saved.removing(
                [gone], assets: Dictionary(uniqueKeysWithValues: assets), deviceTimeZone: .gmt,
                configuration: .default
            )
            #expect(rest == nil || rest?.id == post.id)
            return rest
        }
        #expect(try left([flowers, path, gannet], without: "gannet")?.orderedAssetIDs
            == ["flowers", "path"])
        #expect(try left([flowers, path, gannet], without: "path") == nil)
        let gull = try #require(try left([gull, harbour], without: "harbour"))
        #expect(gull.orderedAssetIDs == ["gull"] && gull.drawnLayout == .single)
        #expect(try left([self.gull, harbour], without: "gull") == nil)
        // Three of four are enough of any post.
        #expect(try left([flowers, path, gannet], without: "path", joinedBy: "clip")?
            .orderedAssetIDs == ["flowers", "gannet", "clip"])
    }

    /// Three are a post without it, and nothing has to be remembered: their pages are laid
    /// with what came back, as before.
    @Test func aPostOfThreeNeedsNoMemory() throws {
        let noon = shots("noon", 5, event: "noon", worth: 0.8) { 13 + 0.2 * Double($0) }
        let post = try #require(try InventedDay().specs(of: noon + [gannet]).first)
        #expect(post.orderedAssetIDs.contains("gannet") && post.madeOf == nil)
        #expect(try InventedDay().specs(of: [gull, harbour]).first?.madeOf?.count == 1)
    }

    /// Good enough for a post, it is one.
    @Test func aPartThatStandsAloneStaysAPost() throws {
        var harbour = harbour
        harbour.worth = 0.8
        #expect(try Set(InventedDay().posts(of: [gull, harbour])) == [["gull"], ["harbour"]])
    }

    /// One picture that shares nothing with the two others of its day was cut out of
    /// their post, and nothing asked after it again.
    @Test func thePictureThatWasCutOutGoesBackToItsDay() throws {
        let day = try InventedDay().posts(of: [flowers, path, gannet])
        #expect(day.count == 1)
        #expect(Set(day[0]) == ["gannet", "flowers", "path"])
        #expect(day[0].first == "flowers")
    }

    /// The day it goes back to may be told in two posts that then become one.
    @Test func itIsBackBeforeTheDayIsJoined() throws {
        let gate = InventedDay.Shot(id: "gate", hour: 8.5, event: "gate", worth: 0.8)
        let posts = try InventedDay(akin: [["gull", "gate"]])
            .posts(of: [gull, harbour], beside: [gate])
        #expect(posts.map(Set.init) == [["gull", "gate", "harbour"]])
    }

    /// What nobody would stop for stays in the library, as before.
    @Test func aPlainPartStaysAway() throws {
        var harbour = harbour
        harbour.worth = 0.45
        #expect(try InventedDay().posts(of: [gull, harbour]) == [["gull"]])
    }

    /// What somebody sent that day may be about anything, and a call on the screen or a
    /// page of writing is no part of a day either.
    @Test func aPartThatNoCameraVouchesForStaysAway() throws {
        var sent = harbour, page = harbour
        sent.signed = false
        page.text = 0.49
        #expect(try InventedDay().posts(of: [gull, sent]) == [["gull"]])
        #expect(try InventedDay().posts(of: [gull, page]) == [["gull"]])
    }

    /// Nor does it go back to another day: the post says when it was.
    @Test func aPartOfAnotherDayStaysAway() throws {
        var harbour = harbour
        harbour.day = 1
        #expect(try InventedDay().posts(of: [gull, harbour]) == [["gull"]])
    }

    /// A page of what a season left over is no day either.
    @Test func looseEndsStayApart() throws {
        let page = InventedDay(cluster: "quarter:2025-Q3:residue")
        #expect(try page.posts(of: [gull, harbour]) == [["gull"]])
    }

    /// A post that was up before took the picture in a moment ago. Once is enough.
    @Test func whatAnotherPostTookInStaysThere() throws {
        let stone = InventedDay.Shot(id: "stone", hour: 19.04, event: "evening", worth: 0.8)
        #expect(try InventedDay(queued: [stone]).posts(of: [gull, harbour])
            == [["stone"], ["gull", "harbour"]])
        #expect(try InventedDay(queued: [stone], isComplete: true).posts(of: [gull, harbour])
            == [["stone", "harbour"], ["gull"]])
    }

    private func shots(
        _ name: String, _ count: Int, event: String? = nil, worth: Double,
        hour: (Int) -> Double
    ) -> [InventedDay.Shot] {
        (0..<count).map {
            InventedDay.Shot(
                id: "\(name)\($0)", hour: hour($0), event: event ?? "\(name)\($0)", worth: worth
            )
        }
    }

    /// Twelve pictures are a post, whoever adds the last of them.
    @Test func aFullPostTakesNoMore() throws {
        let noon = shots("noon", 4, event: "noon", worth: 0.8) { 13 + 0.2 * Double($0) }
        let more = shots("more", 8, event: "noon", worth: 0.8) { 13.1 + 0.2 * Double($0) }
        let early = shots("early", 3, worth: 0.54) { Double(2 * $0) }
        let full = try InventedDay().posts(of: noon + early, leaving: more)
        #expect(full.map(\.count) == [12])
        #expect(full[0].allSatisfy { !$0.hasPrefix("early") })
    }

    /// Where more come back than there is room for, the best do.
    @Test func theBestComeBackFirst() throws {
        let noon = shots("noon", 4, event: "noon", worth: 0.8) { 13 + 0.2 * Double($0) }
        var hours = shots("hour", 11, worth: 0.54) { Double($0 < 6 ? $0 : $0 + 12) }
        hours[10].worth = 0.56
        let day = try InventedDay().posts(of: noon + hours)
        #expect(day.map(\.count) == [10])
        #expect(day[0].contains("hour10"))
    }

    /// Three upright pictures have a page each. A fourth puts all of them on one.
    @Test func whatOnlyMakesTheOthersSmallerStaysAway() throws {
        let noon = shots("noon", 3, event: "noon", worth: 0.8) { 13 + 0.2 * Double($0) }
        let early = shots("early", 2, worth: 0.54) { Double(2 * $0) }
        #expect(try InventedDay().posts(of: noon + early.prefix(1)).map(\.count) == [3])
        #expect(try InventedDay().posts(of: noon + early).map(\.count) == [3])
        #expect(try InventedDay().posts(of: noon.prefix(2) + early).map(\.count) == [3])
    }

    /// A post with a heart stays the one that was given it, and what was hidden is not
    /// brought in by another door.
    @Test func theReadersWordStands() throws {
        #expect(try InventedDay(loved: ["gull"]).posts(of: [gull, harbour]) == [["gull"]])
        #expect(try InventedDay(hidden: ["harbour"]).posts(of: [gull, harbour]) == [["gull"]])
    }

    /// A post that mostly repeats what the reader hid leaves the feed behind the ranking.
    /// One more picture would have made it another post, and kept it there.
    @Test func whatTheReaderHidIsNotSavedByOneMore() throws {
        for hidden in ["flowers", "path"] {
            for isComplete in [false, true] {
                let post = PostSpec(
                    id: "hidden", archetype: .photoDump, orderedAssetIDs: [hidden],
                    cropRects: [:], headline: "", subhead: "", trackID: "t", seed: 1,
                    provenance: PostProvenance(lens: .day, clusterID: "c", candidateID: "h"),
                    cohesionScore: 1
                )
                var choices = ReaderChoices()
                choices.hide(HiddenChoice(post: post, hiddenAt: .now, isStory: true))
                let posts = try InventedDay(hidden: [hidden], isComplete: isComplete)
                    .posts(of: [flowers, path, gannet])
                #expect(posts.filter { !choices.mostlyRepeatsAHiddenStory($0) }
                    .allSatisfy { !$0.contains("flowers") && !$0.contains("path") })
            }
        }
    }

    /// Nor does another picture of an evening the reader put away.
    @Test func anEveningThatWasPutAwayStaysAway() throws {
        let lamp = InventedDay.Shot(id: "lamp", hour: 19.5, event: "evening", worth: 0.8)
        for isComplete in [false, true] {
            #expect(try InventedDay(hidden: ["lamp"], isComplete: isComplete)
                .posts(of: [gull, harbour], leaving: [lamp]) == [["gull"]])
        }
    }

    /// Another post shows the same view already, of that evening or of the same day.
    @Test func whatAnotherPostShowsIsNotShownAgain() throws {
        for (hour, event) in [(18.3, "evening"), (17, "evening"), (17, "other")] {
            var stone = harbour
            (stone.id, stone.hour, stone.event, stone.worth) = ("stone", hour, event, 0.8)
            for isComplete in [false, true] {
                #expect(try InventedDay(
                    alike: ["stone", "harbour"], queued: [stone], isComplete: isComplete
                ).posts(of: [gull, harbour]) == [["stone"], ["gull"]])
            }
        }
    }

    /// Half an hour after the harbour somebody took it once more, as wide as it goes. The last
    /// look finds that view twice in the evening and takes the wide one out. The morning does
    /// not get it instead.
    @Test func whatTheLastLookTookOutStaysOut() throws {
        var gannet = gannet, harbour = harbour, wide = harbour
        gannet.hour = 9
        harbour.worth = 0.8
        (wide.id, wide.hour, wide.worth, wide.size) = ("wide", 19.6, 0.8, (9000, 3800))
        let view = Scene(1).plate()
        let day = InventedDay(
            akin: [["gull", "gannet"], ["harbour", "wide"]],
            plates: ["harbour": view, "wide": view]
        )
        #expect(Set(try day.posts(of: [gull, gannet, harbour, wide]))
            == [["gull", "gannet"], ["harbour"]])
    }

    /// A name is true of every picture. One from another town would take it away.
    @Test func thePostKeepsTheNameOfItsPlace() throws {
        let cannes = Coordinate(latitude: 43.55135, longitude: 7.01275)
        let uttoxeter = Coordinate(latitude: 52.89805, longitude: -1.86495)
        let day = InventedDay(towns: [
            GazetteerFixture.cannes,
            GazetteerFixture.town("Uttoxeter", 52.89805, -1.86495, population: 13_089),
        ])
        for (spot, count) in [(uttoxeter, 2), (cannes, 3)] {
            var flowers = flowers, path = path, gannet = gannet
            (flowers.spot, path.spot, gannet.spot) = (cannes, cannes, spot)
            let post = try #require(try day.specs(of: [flowers, path, gannet]).first)
            #expect(post.orderedAssetIDs.count == count)
            #expect(post.headline == "Cannes")
            #expect(post.subhead == "August 11, 2025")
        }
    }
}
