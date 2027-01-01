import Foundation
import Testing
@testable import ReplayCore

/// What somebody meets when they come back: something new to them, in a feed
/// that has lost nothing.
@Suite
struct VisitOrderTests {
    private let zone = TimeZone(identifier: "UTC")!
    private let now = Date(timeIntervalSince1970: 1_700_000_000)
    private let day: TimeInterval = 86_400

    private func post(_ id: String, assets: [String]? = nil) -> PostSpec {
        PostSpec(
            id: id,
            archetype: .montage,
            orderedAssetIDs: assets ?? ["\(id)-a", "\(id)-b"],
            cropRects: [:],
            headline: id,
            subhead: "",
            trackID: "track",
            seed: UInt64(abs(id.utf8.reduce(7) { $0 &* 31 &+ Int($1) })),
            provenance: PostProvenance(
                lens: .outing, clusterID: "cluster-\(id)", candidateID: id
            ),
            cohesionScore: 1
        )
    }

    private func records(
        _ posts: [PostSpec], daysAgo: [String: Double] = [:]
    ) -> [String: AssetRecord] {
        var result: [String: AssetRecord] = [:]
        for post in posts {
            for assetID in post.orderedAssetIDs {
                result[assetID] = AssetRecord(
                    stableID: assetID,
                    creationDate: now.addingTimeInterval(
                        -(daysAgo[post.id] ?? 500) * day
                    ),
                    mediaType: .photo,
                    pixelWidth: 3_000,
                    pixelHeight: 4_000
                )
            }
        }
        return result
    }

    private func history(
        _ read: [(PostSpec, Double?)]
    ) -> [String: [TellingRecord]] {
        var state = FeedState(queue: read.map(\.0))
        for (post, daysAgo) in read {
            state = TellingHistory.markSeen(
                postIDs: [post.id],
                at: now.addingTimeInterval(-(daysAgo ?? 0) * day),
                in: state
            )
        }
        return state.tellingHistory
    }

    private func arranged(
        _ posts: [PostSpec],
        daysAgo: [String: Double] = [:],
        read: [(PostSpec, Double?)] = [],
        lastVisitDaysAgo: Double? = 1,
        words: [String: String] = [:]
    ) -> [PostSpec] {
        VisitOrder.arrange(
            queue: posts,
            assets: records(posts, daysAgo: daysAgo),
            signals: Dictionary(uniqueKeysWithValues: words.map {
                ($0.key, HardDaysTests.signal($0.key, [$0.value: 0.6]))
            }),
            tellingHistory: history(read),
            lastVisitAt: lastVisitDaysAgo.map {
                now.addingTimeInterval(-$0 * day)
            },
            now: now,
            deviceTimeZone: zone
        )
    }

    // MARK: A new visit

    @Test
    func unreadComesFirstAndReadComesBackLongestAgoFirst() {
        let posts = "abcdef".map { post(String($0)) }
        let order = arranged(
            posts, read: [(posts[0], 2), (posts[1], 9), (posts[3], 5)]
        )
        #expect(order.map(\.id) == ["c", "e", "f", "b", "d", "a"])
    }

    // MARK: What they read the last time

    private func visit(
        _ posts: [PostSpec], daysAgo: [String: Double] = [:], read: [(PostSpec, Double?)]
    ) -> (posts: [String], opensOn: String?) {
        let visit = VisitOrder.visit(
            queue: posts, assets: records(posts, daysAgo: daysAgo),
            tellingHistory: history(read), lastVisitAt: now.addingTimeInterval(-day),
            longestPause: day / 4, now: now, deviceTimeZone: zone
        )
        return (visit.posts.map(\.id), visit.opensOn)
    }

    /// Yesterday they went from the first post to the fourth. Today the fifth is on the screen,
    /// and whoever turns back finds the fourth. What they read last week stands at the end.
    @Test
    func whatWasReadInTheLastVisitStandsRightAboveTheNext() {
        let posts = "abcdefghij".map { post(String($0)) }
        let order = visit(posts, read: [
            (posts[8], 7), (posts[9], 7.01),
            (posts[0], 1.03), (posts[1], 1.02), (posts[2], 1.01), (posts[3], 1),
        ])
        #expect(order.posts == ["a", "b", "c", "d", "e", "f", "g", "h", "j", "i"])
        #expect(order.opensOn == "e")
    }

    /// Six hours lie between two visits, and what was read before them belongs to the first.
    @Test
    func aPauseEndsWhatWasReadTheLastTime() {
        let posts = "abcdefghij".map { post(String($0)) }
        let order = visit(posts, read: [
            (posts[0], 1.6), (posts[1], 1.55), (posts[2], 1.2), (posts[3], 1.1), (posts[4], 1),
        ])
        #expect(order.posts == ["c", "d", "e", "f", "g", "h", "i", "j", "a", "b"])
        #expect(order.opensOn == "f")
    }

    /// They read four posts in the evening, and had the app open for a moment at breakfast and
    /// again at noon. What they look for now is a post of the evening. The week before is over.
    @Test
    func aGlanceIsNoVisit() {
        let posts = "abcdefghijklmn".map { post(String($0)) }
        let evening: [(PostSpec, Double?)] = [
            (posts[1], 1.43), (posts[2], 1.42), (posts[3], 1.41), (posts[4], 1.4),
        ]
        let order = visit(posts, read: [(posts[0], 8)] + evening + [(posts[5], 1), (posts[6], 0.7)])
        #expect(order.posts == "bcdefghijklmna".map(String.init))
        #expect(order.opensOn == "h")
        // Two posts are a glance too, and three are not.
        let two = visit(posts, read: evening + [(posts[5], 1), (posts[6], 0.999)])
        #expect(two.posts.prefix(7) == ["b", "c", "d", "e", "f", "g", "a"])
        let three = visit(posts, read: evening + [(posts[5], 1), (posts[6], 0.999), (posts[7], 0.998)])
        #expect(three.posts.prefix(4) == ["f", "g", "h", "a"])
    }

    /// Their iPhone was set a year ahead for an evening, and is right again. What they read
    /// then was not read last. It is met again some day, also on its own day and when something
    /// joins it.
    @Test
    func nobodyKnowsWhenItWasOfAClockThatRanAhead() {
        let posts = "abcdefghij".map { post(String($0)) }
        let ahead: [(PostSpec, Double?)] = [(posts[8], -365), (posts[9], -364.99)]
        let yesterday: [(PostSpec, Double?)] = [(posts[0], 1.01), (posts[1], 1)]
        let order = visit(posts, read: ahead + yesterday)
        #expect(order.posts == "abcdefghij".map(String.init))
        #expect(order.opensOn == "c")
        // One of them is of this day a year ago.
        #expect(visit(posts, daysAgo: ["i": 365], read: ahead + yesterday).opensOn == "i")

        var state = FeedState(queue: posts, tellingHistory: history(ahead + yesterday))
        state.queue[9].orderedAssetIDs.append("j-late")
        let grown = VisitOrder.visit(
            queue: state.queue,
            assets: records(posts).merging(records([post("late", assets: ["j-late"])], daysAgo: ["late": 0.5])) { $1 },
            tellingHistory: state.tellingHistory, lastVisitAt: now.addingTimeInterval(-day),
            longestPause: day / 4, now: now, deviceTimeZone: zone
        )
        #expect(grown.opensOn == "j")
    }

    /// They have read nearly all of it in one evening. There is a feed below all the same, and
    /// the first thing they read is the first to come back.
    @Test
    func neverMoreThanHalfOfTheFeedStandsAbove() {
        let posts = "abcdefgh".map { post(String($0)) }
        let read = posts.prefix(7).enumerated().map { ($1, Optional(1.07 - Double($0) / 100)) }
        let order = visit(posts, read: read)
        #expect(order.posts == ["d", "e", "f", "g", "h", "a", "b", "c"])
        #expect(order.opensOn == "h")
        // Nothing is left to read, and the feed begins again.
        let all = visit(Array(posts.prefix(7)), read: read)
        #expect(all.posts == ["a", "b", "c", "d", "e", "f", "g"])
        #expect(all.opensOn == "a")
    }

    /// What has something new in it is met again, and nothing gets lost or doubled.
    @Test
    func aPostThatGrewSinceTheyReadItStandsBelow() {
        let posts = "abcdef".map { post(String($0)) }
        let read: [(PostSpec, Double?)] = [(posts[0], 1.01), (posts[1], 1)]
        var state = FeedState(queue: posts, tellingHistory: history(read))
        state.queue[1].orderedAssetIDs.append("b-late")
        let visit = VisitOrder.visit(
            queue: state.queue,
            assets: records(posts).merging(records([post("late", assets: ["b-late"])], daysAgo: ["late": 0.5])) { $1 },
            tellingHistory: state.tellingHistory, lastVisitAt: now.addingTimeInterval(-day),
            longestPause: day / 4, now: now, deviceTimeZone: zone
        )
        #expect(visit.posts.map(\.id) == ["a", "b", "c", "d", "e", "f"])
        #expect(visit.opensOn == "b")
    }

    /// An update makes the feed anew. Of somebody who has read nearly all of the old one it
    /// would open on the few posts that did not get in before.
    @Test(arguments: [2, 3, 4, 6])
    func whoeverHasReadMostOfItGetsTheNewFeedFromItsBeginning(count: Int) throws {
        let old = "abcdef".map { post(String($0)) }
        var state = FeedState(
            queue: old, tellingHistory: history(old.prefix(count).map { ($0, 1) })
        )
        let anew = [post("new")] + old
        func order(_ state: FeedState) -> [String] {
            VisitOrder.arrange(
                queue: anew, assets: records(anew), tellingHistory: state.tellingHistory,
                readThroughAt: state.readThroughAt, lastVisitAt: now, now: now,
                deviceTimeZone: zone
            ).map(\.id)
        }
        state.startsAgain(at: now)
        let isReadThrough = count * 2 > old.count
        #expect((state.readThroughAt != nil) == isReadThrough)
        #expect((order(state) == anew.map(\.id)) == isReadThrough)

        // It is kept with the rest, and an arrangement does not lose it.
        let saved = try JSONDecoder().decode(FeedState.self, from: JSONEncoder().encode(state))
        #expect(saved.carryingPipelineResult(FeedState()).readThroughAt == state.readThroughAt)

        // What they read of the new one goes behind the rest on the next visit.
        guard isReadThrough else { return }
        state.queue = anew
        state = TellingHistory.markSeen(
            postIDs: ["new", "a"], at: now.addingTimeInterval(60), in: state
        )
        #expect(order(state) == ["b", "c", "d", "e", "f", "new", "a"])
        // A second update finds a feed of which little was read.
        state.startsAgain(at: now.addingTimeInterval(day))
        #expect(state.readThroughAt == now)
    }

    /// The old post told a whole day, and the new feed tells it in two. Whoever has read one of
    /// them has not read the other.
    @Test
    func whatOnlyTheOldPostHeldIsNotReadInTheNewFeed() {
        let whole = post("day", assets: ["a", "b", "c", "d"])
        var state = FeedState(queue: [whole], tellingHistory: history([(whole, 30)]))
        state.startsAgain(at: now.addingTimeInterval(-day))
        state.queue = [post("day", assets: ["a", "b"]), post("evening", assets: ["c", "d"])]
        state = TellingHistory.markSeen(postIDs: ["day"], at: now, in: state)
        func read(since: Date?) -> [String: Date] {
            VisitOrder.readDates(
                queue: state.queue, tellingHistory: state.tellingHistory, since: since
            )
        }
        #expect(read(since: state.readThroughAt) == ["day": now])
        // In the old one they have, and nothing that was on the screen is new.
        #expect(read(since: nil) == ["day": now, "evening": now.addingTimeInterval(-30 * day)])
        #expect(VisitOrder.shown(in: state.tellingHistory) == ["a", "b", "c", "d"])

        // Read once more it stays that way, also when an arrangement comes in between.
        state = state.carryingPipelineResult(state)
        state = TellingHistory.markSeen(
            postIDs: ["day"], at: now.addingTimeInterval(60), in: state
        )
        #expect(read(since: state.readThroughAt) == ["day": now.addingTimeInterval(60)])
        // A picture that leaves a post they are reading was on the screen all the same.
        state.queue[0] = post("day", assets: ["a"])
        state = TellingHistory.markSeen(
            postIDs: ["day"], at: now.addingTimeInterval(120), in: state
        )
        state.queue[1] = post("evening", assets: ["b"])
        #expect(read(since: state.readThroughAt).keys.sorted() == ["day", "evening"])
    }

    @Test
    func newPhotographsLeadThreeAtATime() {
        let posts = "abcdefgh".map { post(String($0)) }
        let fresh = Dictionary(
            uniqueKeysWithValues: "defgh".map { (String($0), 0.5) }
        )
        #expect(
            arranged(posts, daysAgo: fresh).map(\.id)
                == ["d", "e", "f", "a", "g", "h", "b", "c"]
        )
    }

    /// Somebody reads the post of the evening, and what they photograph after that joins it.
    /// The next day it stands with the new ones, not behind all they have never read.
    @Test
    func aReadPostWithSomethingNewIsNew() {
        let posts = "abc".map { post(String($0)) }
        var grown = posts[0]
        grown.orderedAssetIDs.append("late")
        func order(taken daysAgo: Double, wasSeen: Bool = false) -> [String] {
            var assets = records([grown] + posts.dropFirst(), daysAgo: ["a": 2])
            assets["late"]?.creationDate = now.addingTimeInterval(-daysAgo * day)
            return VisitOrder.arrange(
                queue: [posts[1], grown, posts[2]], assets: assets,
                tellingHistory: history([(wasSeen ? grown : posts[0], 1)]),
                lastVisitAt: now.addingTimeInterval(-0.9 * day), now: now, deviceTimeZone: zone
            ).map(\.id)
        }
        // Before they left, and after it.
        #expect(order(taken: 0.95) == ["a", "b", "c"])
        #expect(order(taken: 0.5) == ["a", "b", "c"])
        // Taken shortly before they read the post, and looked at only after that.
        #expect(order(taken: 1.01) == ["a", "b", "c"])
        #expect(order(taken: 1.5) == ["a", "b", "c"])
        #expect(order(taken: 1.5, wasSeen: true) == ["b", "c", "a"])
        // Older than the days they lived with the feed: it only came in later.
        #expect(order(taken: 2.5) == ["b", "c", "a"])
        #expect(order(taken: 400) == ["b", "c", "a"])
        // The clock of the camera runs ahead.
        #expect(order(taken: -3) == ["a", "b", "c"])
        #expect(order(taken: -3, wasSeen: true) == ["b", "c", "a"])
    }

    /// Somebody wants a photograph back that they have seen. Its post is one they have not
    /// read, and what else was on the screen stays known.
    @Test
    func whatIsWantedBackCountsAsNeverShown() {
        let lone = post("lone", assets: ["wanted"])
        let pair = post("pair", assets: ["other", "wanted"]), rest = post("rest", assets: ["other"])
        let before = history([(lone, 9), (pair, 8)])
        let after = VisitOrder.wantedBack(["wanted"], in: before)
        #expect(VisitOrder.shown(in: before) == ["wanted", "other"])
        #expect(VisitOrder.shown(in: after) == ["other"])
        #expect(VisitOrder.readDates(queue: [lone], tellingHistory: before).count == 1)
        #expect(VisitOrder.readDates(queue: [lone], tellingHistory: after).isEmpty)
        #expect(VisitOrder.readDates(queue: [rest], tellingHistory: after).count == 1)
        #expect(VisitOrder.wantedBack([], in: before) == before)
    }

    /// It may come back beside a picture they know, and nobody has read that post either. Once
    /// it was on the screen again the post is one they have read.
    @Test
    func whatIsWantedBackIsMetInWhateverPostItComes() {
        let old = post("old", assets: ["wanted", "known"]), read = post("read")
        let (first, last) = (post("first"), post("last"))
        let before = history([(old, 30), (read, 30)])
        func order(_ back: PostSpec, _ history: [String: [TellingRecord]]) -> [String] {
            let queue = [first, back, last, read]
            return VisitOrder.arrange(
                queue: queue, assets: records(queue), tellingHistory: history,
                lastVisitAt: now.addingTimeInterval(-day), now: now, deviceTimeZone: zone
            ).map(\.id)
        }
        let after = VisitOrder.wantedBack(["wanted"], in: before)
        for pictures in [["wanted"], ["wanted", "known"], ["known", "wanted"]] {
            let back = post("back", assets: pictures)
            #expect(order(back, before) == ["first", "last", "back", "read"])
            #expect(order(back, after) == ["first", "back", "last", "read"])
            let met = TellingHistory.markSeen(
                postIDs: ["back"], at: now.addingTimeInterval(-2 * day),
                in: FeedState(queue: [back], tellingHistory: after)
            ).tellingHistory
            #expect(order(back, met) == ["first", "last", "read", "back"])
            // And with another heart once more.
            #expect(
                order(back, VisitOrder.wantedBack(["wanted"], in: met))
                    == ["first", "back", "last", "read"]
            )
        }
        // What stood beside it is still one they know.
        #expect(
            order(post("back", assets: ["known"]), after) == ["first", "last", "back", "read"]
        )
    }

    @Test
    func aNewPostAlreadyReadIsNotNew() {
        let posts = "abc".map { post(String($0)) }
        #expect(
            arranged(posts, daysAgo: ["a": 0.5], read: [(posts[0], 0.2)])
                .map(\.id) == ["b", "c", "a"]
        )
    }

    @Test
    func thisDayInAnEarlierYearOpensTheVisit() {
        let posts = "abcd".map { post(String($0)) }
        // Two years back to the same date, with no leap day between.
        let days = 730.0
        #expect(
            arranged(posts, daysAgo: ["c": days, "d": 0.5]).map(\.id)
                == ["c", "d", "a", "b"]
        )
        // Read long ago it still opens. Read yesterday it looks as if the feed had begun again.
        #expect(
            arranged(posts, daysAgo: ["c": days], read: [(posts[2], 15)])
                .first?.id == "c"
        )
        for read in [0.0, 1, 13] {
            #expect(
                arranged(posts, daysAgo: ["c": days], read: [(posts[2], read)])
                    .map(\.id) == ["a", "b", "d", "c"]
            )
        }
    }

    /// What the app shows when it opens is the first page of the visit. A lone picture without
    /// a face, of today's date or not, comes after the next post that shows somebody.
    @Test
    func aVisitOpensOnAPostThatShowsSomebody() {
        let lone = post("lone", assets: ["stone"]), view = post("view", assets: ["sea", "hill"])
        let party = post("party", assets: ["guest", "cake"]), grave = post("grave", assets: ["mourner", "tomb"])
        func first(
            _ queue: [PostSpec], daysAgo: [String: Double] = [:], read: [(PostSpec, Double?)] = [],
            facesOf faces: Set<String> = ["guest", "mourner"]
        ) -> [String] {
            let assets = records(queue, daysAgo: daysAgo)
            return VisitOrder.arrange(
                queue: queue, assets: assets,
                signals: Dictionary(uniqueKeysWithValues: assets.keys.map { id in
                    (id, HardDaysTests.signal(
                        id, id == "tomb" ? ["grave": 0.6] : [:], faces: faces.contains(id) ? 1 : 0
                    ))
                }),
                tellingHistory: history(read), lastVisitAt: now.addingTimeInterval(-day),
                now: now, deviceTimeZone: zone
            ).map(\.id)
        }
        #expect(first([lone, view, party]) == ["party", "lone", "view"])
        #expect(first([view, lone, party], daysAgo: ["lone": 730]) == ["party", "lone", "view"])
        // With a face of its own, or as one of several pictures, it stays the first.
        #expect(first([lone, view, party], facesOf: ["stone", "guest"]) == ["lone", "view", "party"])
        #expect(first([view, lone, party]) == ["view", "lone", "party"])
        // So it does where nobody is near, or only at a grave, or in a post they have read.
        #expect(first([lone, view], facesOf: []) == ["lone", "view"])
        #expect(first([lone, grave, view]) == ["lone", "grave", "view"])
        #expect(first([lone, view, party], read: [(party, 3)]) == ["lone", "view", "party"])
        let views = (0..<8).map { post("view\($0)") }
        #expect(first([lone] + views + [party]).first == "lone")
        #expect(first([lone] + views.dropLast() + [party]).first == "party")
    }

    /// A year after a funeral nobody is met by the grave, read or unread. Another
    /// post of that date still opens the visit.
    @Test
    func aHardDayNeverOpensTheVisit() {
        let posts = "abcd".map { post(String($0)) }
        let grave = ["c-b": "grave"]
        #expect(
            arranged(posts, daysAgo: ["c": 730], words: grave).map(\.id)
                == ["a", "b", "c", "d"]
        )
        #expect(
            arranged(posts, daysAgo: ["c": 730], read: posts.map { ($0, 3) }, words: grave)
                .map(\.id) == ["a", "b", "c", "d"]
        )
        #expect(
            arranged(posts, daysAgo: ["c": 730, "d": 365], words: grave).map(\.id)
                == ["d", "a", "b", "c"]
        )
        // Photographs of yesterday come first, and here they are of a ward.
        #expect(
            arranged(posts, daysAgo: ["b": 0.5, "c": 0.5], words: ["b-a": "hospital"])
                .map(\.id) == ["c", "b", "a", "d"]
        )
        #expect(
            arranged(posts, daysAgo: ["b": 0.5], words: ["b-a": "hospital"]).map(\.id)
                == ["a", "b", "c", "d"]
        )
        #expect(arranged([posts[0]], words: ["a-a": "grave"]).map(\.id) == ["a"])
    }

    /// The picture of that day may be part of a trip of six days, and the trip is about it
    /// too. A post of the day alone comes before the trip.
    @Test
    func aTripThroughThisDayOpensTheVisit() {
        let trip = post("trip"), other = post("other"), own = post("own")
        /// What opens the visit when the trip has pictures so many days ago.
        func first(
            _ ages: (Double, Double), of queue: [PostSpec], read: [(PostSpec, Double?)] = []
        ) -> String? {
            var assets = records(queue, daysAgo: ["own": 730])
            assets["trip-a"]?.creationDate = now.addingTimeInterval(-ages.0 * day)
            assets["trip-b"]?.creationDate = now.addingTimeInterval(-ages.1 * day)
            return VisitOrder.arrange(
                queue: queue, assets: assets, tellingHistory: history(read),
                lastVisitAt: nil, now: now, deviceTimeZone: zone
            ).first?.id
        }
        #expect(first((730, 728), of: [other, trip]) == "trip")
        #expect(first((733, 730), of: [other, trip]) == "trip")
        #expect(first((743, 730), of: [other, trip]) == "trip")
        // Longer than two weeks, around the day and not on it, over two years, or this year.
        #expect(first((744, 730), of: [other, trip]) == "other")
        #expect(first((731, 729), of: [other, trip]) == "other")
        #expect(first((1_095, 730), of: [other, trip]) == "other")
        #expect(first((0, 1), of: [other, trip]) == "other")
        // The day itself comes first, read or not, unless that was in the last two weeks.
        #expect(first((730, 728), of: [trip, other, own]) == "own")
        #expect(first((730, 728), of: [trip, other, own], read: [(own, 15)]) == "own")
        #expect(first((730, 728), of: [other, trip, own], read: [(own, 0)]) == "trip")
        #expect(first((730, 728), of: [other, trip], read: [(trip, 15)]) == "trip")
        #expect(first((730, 728), of: [other, trip], read: [(trip, 3)]) == "other")
        #expect(first((730, 728), of: [other, trip], read: [(trip, 0)]) == "other")
    }

    @Test
    func aRemadePostOfPhotographsAlreadyReadCountsAsRead() {
        let old = post("old", assets: ["1", "2", "3", "4"])
        let remade = post("remade", assets: ["2", "3", "4", "5"])
        let unread = post("unread")
        #expect(
            arranged([remade, unread], read: [(old, 4)]).map(\.id)
                == ["unread", "remade"]
        )
        // The same when they were read one by one, and not when it was one of the three.
        let lone = ["2", "3", "4"].map { post($0, assets: [$0]) }
        let three = post("three", assets: ["2", "3", "4"])
        #expect(arranged([three, unread], read: lone.map { ($0, 4) }).map(\.id) == ["unread", "three"])
        #expect(arranged([three, unread], read: [(lone[1], 4)]).map(\.id) == ["three", "unread"])
    }

    /// Somebody read the one picture of a trip. The feed made anew tells it with four more,
    /// of another occasion, with the same id and the same opener, and those they never saw.
    @Test
    func aJoinedPostIsReadWhenHalfOfItWas() {
        let snow = post("snow", assets: ["1"]), rest = post("rest", assets: ["2", "3", "4", "5"])
        let unread = post("unread")
        func trip(_ parts: [PostSpec]) -> PostSpec {
            var trip = snow
            trip.orderedAssetIDs = parts.flatMap(\.orderedAssetIDs)
            trip.madeOf = parts
            trip.provenance.clusterID = "occasion:cluster-snow:folded"
            return trip
        }
        let five = trip([snow, rest]), two = trip([snow, post("ice", assets: ["2"])])
        #expect(arranged([five, unread], read: [(snow, 4)]).map(\.id) == ["snow", "unread"])
        #expect(arranged([five, unread], read: [(rest, 4)]).map(\.id) == ["unread", "snow"])
        #expect(arranged([five, unread], read: [(five, 4)]).map(\.id) == ["unread", "snow"])
        #expect(arranged([two, unread], read: [(snow, 4)]).map(\.id) == ["unread", "snow"])
        // One that only got a picture back is the post they read.
        var back = trip([snow, rest])
        back.madeOf = [snow]
        #expect(arranged([back, unread], read: [(snow, 4)]).map(\.id) == ["unread", "snow"])
    }

    /// Three lone pictures, each read as a post of its own, now stand in one. Together they
    /// are not new, and it goes by the last of the three.
    @Test
    func aPostGatheredFromReadPostsIsRead() {
        let parts = (1...3).map { post("flower \($0)", assets: ["\($0)"]) }, unread = post("unread")
        var gathered = parts[0]
        gathered.orderedAssetIDs = parts.flatMap(\.orderedAssetIDs)
        gathered.madeOf = parts
        func read(_ count: Int) -> [String: Date] {
            var state = FeedState(queue: parts + [unread])
            for (index, part) in parts.prefix(count).enumerated() {
                state = TellingHistory.record(
                    part, in: state, wasSeen: true, seenAt: now.addingTimeInterval(Double(index - 9) * day)
                )
            }
            return VisitOrder.readDates(
                queue: [gathered, unread], tellingHistory: state.tellingHistory
            )
        }
        #expect(read(3) == [gathered.id: now.addingTimeInterval(-7 * day)])
        #expect(read(2) == [gathered.id: now.addingTimeInterval(-8 * day)])
        #expect(read(1).isEmpty)
    }

    /// A joined post that goes by the name of its first part shares a record with it. The
    /// record holds what was on screen: the first part alone, until somebody read the whole.
    @Test
    func aJoinedPostReadToTheEndIsRead() {
        let snow = post("snow", assets: ["1"]), rest = post("rest", assets: ["2", "3", "4", "5"])
        let unread = post("unread")
        var trip = snow
        trip.orderedAssetIDs += rest.orderedAssetIDs
        trip.madeOf = [snow, rest]
        for wasRead in [true, false] {
            var state = TellingHistory.record(
                snow, in: FeedState(queue: [trip, unread]), wasSeen: wasRead,
                seenAt: wasRead ? now.addingTimeInterval(-4 * day) : nil
            )
            #expect(VisitOrder.readDates(
                queue: state.queue, tellingHistory: state.tellingHistory
            ).isEmpty)
            let yesterday = now.addingTimeInterval(-day)
            state = TellingHistory.markSeen(postIDs: [trip.id], at: yesterday, in: state)
            #expect(VisitOrder.readDates(
                queue: state.queue, tellingHistory: state.tellingHistory
            ) == [trip.id: yesterday])
            // A pass that began before it was read brings the record it began with.
            let carried = state.carryingPipelineResult(TellingHistory.record(
                snow, in: FeedState(queue: [trip, unread]), wasSeen: wasRead
            ))
            #expect(VisitOrder.readDates(
                queue: carried.queue, tellingHistory: carried.tellingHistory
            ) == [trip.id: yesterday])
        }
    }

    /// A trip is about each of its days, and opens the visit on one of them.
    @Test
    func aTripOpensTheVisitOnceAndNotEveryDay() {
        let trip = post("trip", assets: (0..<8).map { "day\($0)" })
        let posts = [trip] + (0..<12).map { post("p\($0)") }
        var assets = records(posts)
        for at in 0..<8 {
            assets["day\(at)"]?.creationDate = now.addingTimeInterval(Double(at - 730) * day)
        }
        var state = FeedState(queue: posts), opened: [String] = []
        for visit in 0..<9 {
            let today = now.addingTimeInterval(Double(visit) * day)
            state.queue = VisitOrder.arrange(
                queue: state.queue, assets: assets, tellingHistory: state.tellingHistory,
                lastVisitAt: today.addingTimeInterval(-day), now: today, deviceTimeZone: zone
            )
            opened.append(state.queue[0].id)
            state = TellingHistory.markSeen(postIDs: [opened[visit]], at: today, in: state)
        }
        #expect(opened == ["trip"] + (0..<8).map { "p\($0)" })
    }

    /// Over many shapes of feed: a permutation, the same one every time, and
    /// one that asking twice does not change.
    @Test
    func noPostIsLostOrDoubledAndTheOrderIsStable() {
        var generator = SplitMix(state: 9)
        for _ in 0..<200 {
            let count = Int(generator.next() % 40)
            let posts = (0..<count).map { post("p\($0)") }
            var ages: [String: Double] = [:]
            var read: [(PostSpec, Double?)] = []
            for post in posts {
                switch generator.next() % 5 {
                case 0: ages[post.id] = 0.3
                case 1: ages[post.id] = 730
                case 2: read.append((post, Double(generator.next() % 30)))
                default: break
                }
            }
            let once = arranged(posts, daysAgo: ages, read: read)
            #expect(once.count == posts.count)
            #expect(Set(once.map(\.id)) == Set(posts.map(\.id)))
            #expect(arranged(posts, daysAgo: ages, read: read) == once)
            #expect(arranged(once, daysAgo: ages, read: read) == once)
        }
    }

    /// Seen from a phone five hours behind home, the evening before is still the same day.
    @Test(arguments: [("the fifteenth", 2.0, false), ("the fourteenth", -21.0, true)])
    func aYearAgoTodayIsTheDayThePageSays(name: String, hoursAfterMidnight: Double, isToday: Bool) {
        // 14 November 2023, a quarter past five in the afternoon where the phone is.
        let phone = TimeZone(identifier: "Etc/GMT+5")!
        var told = post(name)
        // Midnight at home between the fourteenth and the fifteenth, a year before.
        let taken = Date(timeIntervalSince1970: 1_668_470_400 + hoursAfterMidnight * 3_600)
        told.captionInputs = CaptionInputs(
            startDate: taken, endDate: taken, season: .autumn,
            deviceTimeZoneIdentifier: "UTC", assetCount: 2
        )
        let posts = [post("other"), told]
        var assets = records(posts)
        for id in told.orderedAssetIDs { assets[id]?.creationDate = taken }
        let order = VisitOrder.arrange(
            queue: posts, assets: assets, tellingHistory: [:], lastVisitAt: now, now: now,
            deviceTimeZone: phone
        )
        #expect(order.first?.id == (isToday ? name : "other"))
    }

    /// A party from ten to twenty past midnight is of New Year's Eve, and of no other day.
    @Test(arguments: [("the last of December", 0.0, true), ("the first of January", 1.0, false)])
    func anEveningPastMidnightIsOfTheDayItBegan(name: String, daysLater: Double, isToday: Bool) {
        let noon = Date(timeIntervalSince1970: 1_704_024_000 + daysLater * day)
        let start = Date(timeIntervalSince1970: 1_672_524_000), end = start + 140 * 60
        var told = post("party")
        told.captionInputs = CaptionInputs(
            startDate: start, endDate: end, season: .winter, startTimeZoneIdentifier: "UTC",
            endTimeZoneIdentifier: "UTC", deviceTimeZoneIdentifier: "UTC", assetCount: 2,
            dayWitness: DayWitness(keepsChristmas: false, shown: [], clocks: [], isOneNight: true)
        )
        let posts = [post("other"), told]
        var assets = records(posts, daysAgo: ["other": 700])
        assets["party-a"]?.creationDate = start
        assets["party-b"]?.creationDate = end
        let order = VisitOrder.arrange(
            queue: posts, assets: assets, tellingHistory: [:], lastVisitAt: noon, now: noon,
            deviceTimeZone: .gmt
        )
        #expect(order.first?.id == (isToday ? "party" : "other"))
    }

    // MARK: During a visit

    private func slipped(
        _ arriving: [PostSpec],
        into current: [PostSpec],
        visible: String?,
        read: Set<String> = [],
        dropping: Set<String> = [],
        new: Set<String>? = nil,
        others: Int = 0
    ) -> [String] {
        VisitOrder.slippingIn(
            current.filter { !dropping.contains($0.id) } + arriving,
            into: current,
            startingIDs: Set(current.map(\.id)),
            visibleID: visible,
            newAssetIDs: new ?? Set(arriving.flatMap(\.orderedAssetIDs)),
            others: others,
            isUnread: { !read.contains($0.id) }
        ).map(\.id)
    }

    @Test
    func newPostsWaitBehindTheNextUnreadPage() {
        let feed = "abcde".map { post(String($0)) }
        let new = (1...4).map { post("n\($0)") }
        #expect(
            slipped(new, into: feed, visible: "b", read: ["a", "b", "c"])
                == ["a", "b", "c", "d", "n1", "n2", "n3", "e", "n4"]
        )
    }

    @Test
    func nothingBeforeOrUnderTheThumbMoves() {
        let feed = (0..<30).map { post("p\($0)") }
        let new = (0..<9).map { post("n\($0)") }
        for index in feed.indices {
            let order = slipped(new, into: feed, visible: "p\(index)")
            #expect(order[index] == "p\(index)")
            #expect(Array(order.prefix(index + 1)) == feed.prefix(index + 1).map(\.id))
            #expect(order.filter { $0.hasPrefix("p") } == feed.map(\.id))
            #expect(Set(order).count == feed.count + new.count)
            if index + 1 < feed.count {
                #expect(order[index + 1] == "p\(index + 1)")
            }
        }
    }

    @Test
    func onTheLastPageTheyFollowIt() {
        let feed = "ab".map { post(String($0)) }
        #expect(
            slipped([post("n")], into: feed, visible: "b", read: ["a", "b"])
                == ["a", "b", "n"]
        )
        #expect(slipped([post("n")], into: [], visible: nil) == ["n"])
    }

    @Test
    func thePageOnScreenStaysAndKeepsItsPhotographs() {
        let feed = "abc".map { post(String($0)) }
        let retelling = post("n", assets: ["b-a", "x"])
        #expect(
            slipped([retelling], into: feed, visible: "b", dropping: ["b", "c"])
                == ["a", "b"]
        )
    }

    /// One new photograph is no reason to bring in what was left out of the
    /// feed when it was made, except to stand in for a post that left.
    @Test
    func onlyNewPhotographsBringPosts() {
        let feed = "ab".map { post(String($0)) }
        let found = [post("old1"), post("old2"), post("new", assets: ["x", "y"])]
        #expect(
            slipped(found, into: feed, visible: "a", new: ["y"])
                == ["a", "b", "new"]
        )
        #expect(
            slipped(found, into: feed, visible: "a", new: ["y"], others: 1)
                == ["a", "b", "new", "old1"]
        )
        #expect(slipped(found, into: feed, visible: "a", new: []) == ["a", "b"])
    }

    /// What a post of `before` is after a catch-up made `after` of it, having read "new".
    private func standing(_ before: [String], made after: [String]) -> PostSpec {
        var month = post("month", assets: after)
        month.headline = "February to March"
        return VisitOrder.slippingIn(
            [post("a"), month], into: [post("a"), post("month", assets: before)],
            startingIDs: ["a", "month"], visibleID: "a", newAssetIDs: ["new"], others: 0,
            isUnread: { _ in true }
        )[1]
    }

    /// The feed had a month of three. A fourth picture that was there when it was made is no
    /// reason for the month to change, nor for what it says.
    @Test
    func aPostThatStandsTakesInNoOldPicture() {
        let post = standing(["1", "2", "3"], made: ["1", "old", "2", "3"])
        #expect(post.orderedAssetIDs == ["1", "2", "3"])
        #expect(post.headline == "month")
    }

    @Test
    func aPostThatStandsTakesInANewPicture() {
        #expect(standing(["1", "2", "3"], made: ["1", "2", "new", "3"]).orderedAssetIDs == ["1", "2", "new", "3"])
        let post = standing(["1", "2"], made: ["1", "2", "old", "new"])
        #expect(post.orderedAssetIDs == ["1", "2", "old", "new"])
        #expect(post.headline == "February to March")
    }

    @Test
    func aPostThatLostAPictureIsTheOneThatWasMadeOfTheRest() {
        #expect(standing(["1", "2", "3"], made: ["1", "3"]).orderedAssetIDs == ["1", "3"])
        #expect(standing(["1", "2", "3"], made: ["1", "old", "3"]).orderedAssetIDs == ["1", "old", "3"])
        // The same pictures in another order, or with other words, are the version just made.
        #expect(standing(["1", "2"], made: ["2", "1"]).headline == "February to March")
    }

    /// A post of two that lost one leaves the feed, and its other photograph
    /// comes back as a post of its own. That one has been read.
    @Test
    func whatWasReadStandsInBehindEverything() {
        let feed = "abc".map { post(String($0)) }
        let found = [post("again"), post("fresh")]
        #expect(
            slipped(found, into: feed, visible: "a", read: ["a", "again"], new: [], others: 2)
                == ["a", "b", "fresh", "c", "again"]
        )
        #expect(
            slipped(found, into: feed, visible: "a", read: ["a", "again"], new: [], others: 1)
                == ["a", "b", "c", "again"]
        )
    }

    /// Somebody deletes one picture of a post of two, and the post leaves with the other. They
    /// recover it, and the post is back behind the rest. Not where the other stands in a post of
    /// its own by now, and not twice when a new picture came in with it.
    @Test
    func aPostThatLeftWithOnePictureComesBackWithIt() {
        func order(_ found: PostSpec, into feed: [PostSpec], new: Set<String>) -> [String] {
            VisitOrder.slippingIn(
                feed + [found], into: feed, startingIDs: Set(feed.map(\.id)),
                visibleID: "a", newAssetIDs: new, shown: ["deleted", "other"],
                returned: ["deleted"], others: 0, isUnread: { _ in false }
            ).map(\.id)
        }
        let feed = "ab".map { post(String($0)) }, pair = post("pair", assets: ["deleted", "other"])
        #expect(order(pair, into: feed, new: ["deleted"]) == ["a", "b", "pair"])
        #expect(order(pair, into: feed, new: []) == ["a", "b"])
        let alone = feed + [post("alone", assets: ["other"])]
        #expect(order(pair, into: alone, new: ["deleted"]) == ["a", "b", "alone"])
        let more = post("more", assets: ["deleted", "other", "new"])
        #expect(order(more, into: feed, new: ["deleted", "new"]) == ["a", "b", "more"])
    }

    /// Hidden while the catch-up ran, and brought back while it ran.
    @Test
    func whatTheReaderDidMeanwhileStands() {
        let feed = "abc".map { post(String($0)) }
        let merged = VisitOrder.slippingIn(
            feed,
            into: [feed[0], feed[2], post("back")],
            startingIDs: ["a", "b", "c"],
            visibleID: "a",
            newAssetIDs: [],
            others: 0,
            isUnread: { _ in true }
        )
        #expect(merged.map(\.id) == ["a", "c", "back"])
    }

    // MARK: Deleted photographs

    @Test
    func aPostOutlivesADeletedPhotographUntilTooLittleIsLeft() {
        var trip = post("trip", assets: ["1", "2", "3", "4", "5"])
        trip.cropRects = ["2": .full, "3": .full]
        let assets = records([trip])
        func without(_ gone: Set<String>, _ post: PostSpec) -> [String]? {
            post.removing(
                gone, assets: assets, deviceTimeZone: zone,
                configuration: .default
            )?.orderedAssetIDs
        }
        #expect(without(["9"], trip) == ["1", "2", "3", "4", "5"])
        #expect(without(["2", "4"], trip) == ["1", "3", "5"])
        #expect(without(["1", "2", "4"], trip) == nil)
        #expect(without(["pair-a"], post("pair")) == nil)
        let trimmed = trip.removing(
            ["2"], assets: assets, deviceTimeZone: zone, configuration: .default
        )
        #expect(trimmed?.id == trip.id)
        #expect(trimmed?.cropRects == ["3": .full])

        var hero = post("hero", assets: ["1", "2"])
        hero.archetype = .heroShot
        #expect(without(["1"], hero) == ["2"])
        #expect(without(["1", "2"], hero) == nil)
    }

    /// Two halves of a day are one post to whoever reads it.
    @Test
    func aJoinedPostStaysWhileEnoughOfItIsLeft() {
        var both = post("both", assets: ["1", "2", "3", "4", "5", "6", "7"])
        both.madeOf = [post("one", assets: ["1", "2", "3"]), post("two", assets: ["4", "5", "6", "7"])]
        let assets = records([both])
        func without(_ gone: Set<String>) -> [String]? {
            both.removing(
                gone, assets: assets, deviceTimeZone: zone, configuration: .default
            )?.orderedAssetIDs
        }
        #expect(without(["4", "5", "6", "7"]) == ["1", "2", "3"])
        #expect(without(["1", "4", "5"]) == ["2", "3", "6", "7"])
        #expect(without(["1", "4", "5", "6"]) == ["2", "3", "7"])
        #expect(without(["1", "2", "4", "5", "6"]) == nil)
    }

    /// One good picture that was given others of its minute is a post by itself again when
    /// they go. Without that picture the others are none.
    @Test
    func aLonePictureOutlivesTheCompanyItWasGiven() {
        func joined(_ ids: [String], bornAs archetype: PostArchetype) -> PostSpec {
            var grown = post("day", assets: ids)
            grown.provenance.candidateID = "day:\(archetype.rawValue):v0:7"
            grown.layout = .carousel
            return grown
        }
        func without(_ gone: Set<String>, _ post: PostSpec) -> PostSpec? {
            post.removing(
                gone, assets: records([post]), deviceTimeZone: zone,
                configuration: .default
            )
        }
        let pair = joined(["good", "blurry"], bornAs: .heroShot)
        let alone = without(["blurry"], pair)
        #expect(alone?.orderedAssetIDs == ["good"])
        #expect(alone?.archetype == .heroShot)
        #expect(alone?.drawnLayout == .single)
        #expect(alone?.id == pair.id)
        #expect(without(["good"], pair) == nil)
        #expect(without(["good", "blurry"], pair) == nil)

        let three = joined(["good", "blurry", "clip"], bornAs: .heroShot)
        #expect(without(["blurry"], three)?.orderedAssetIDs == ["good", "clip"])
        #expect(without(["blurry"], three)?.archetype == .montage)
        #expect(without(["blurry", "clip"], three)?.orderedAssetIDs == ["good"])
        // Two pictures that were only a post together still are.
        #expect(without(["blurry"], joined(["good", "blurry"], bornAs: .montage)) == nil)
    }

    /// The feed may open such a post on another of its pictures. The one it was made of is
    /// still the one it stands on, wherever it comes.
    @Test
    func aLonePictureOutlivesTheOpenerItWasGiven() {
        func joined(_ ids: [String], cluster: String) -> PostSpec {
            var grown = post("day", assets: ids)
            grown.provenance.clusterID = cluster
            grown.provenance.candidateID = "hero:founder:heroShot:v0:7"
            return grown
        }
        func without(_ gone: Set<String>, _ post: PostSpec) -> PostSpec? {
            post.removing(
                gone, assets: records([post]), deviceTimeZone: zone,
                configuration: .default
            )
        }
        let turned = joined(["dog", "founder"], cluster: "hero:founder")
        #expect(without(["dog"], turned)?.orderedAssetIDs == ["founder"])
        #expect(without(["dog"], turned)?.archetype == .heroShot)
        #expect(without(["founder"], turned) == nil)
        let three = joined(["dog", "founder", "cat"], cluster: "hero:founder")
        #expect(without(["dog", "cat"], three)?.orderedAssetIDs == ["founder"])
        #expect(without(["dog"], three)?.orderedAssetIDs == ["founder", "cat"])

        // Two lone pictures told as one: the other opens it, and was a post by itself too.
        let both = joined(["other", "founder"], cluster: "occasion:hero:founder:folded")
        #expect(without(["other"], both)?.orderedAssetIDs == ["founder"])
        #expect(without(["founder"], both)?.orderedAssetIDs == ["other"])
    }

    @Test
    func theCaptionIsWrittenAgainFromWhatIsLeft() throws {
        var trip = post("trip", assets: ["1", "2", "3", "4"])
        var assets = records([trip])
        let start = Date(timeIntervalSince1970: 1_687_000_000)
        for (offset, id) in trip.orderedAssetIDs.enumerated() {
            assets[id]?.creationDate = start
                .addingTimeInterval(id == "4" ? 40 * day : Double(offset) * 60)
        }
        trip.captionInputs = CaptionInputs(
            startDate: start, endDate: start.addingTimeInterval(40 * day),
            season: .summer, assetCount: 4
        )
        trip.headline = TimePlaceCaption
            .write(inputs: try #require(trip.captionInputs)).copy.headline
        let trimmed = try #require(trip.removing(
            ["4"], assets: assets, deviceTimeZone: zone, configuration: .default
        ))
        #expect(trimmed.headline != trip.headline)
        #expect(trimmed.captionInputs?.endDate == start.addingTimeInterval(120))
        #expect(trimmed.captionInputs?.assetCount == 3)
    }

    /// A loved or hidden post stays however little is left of it, and says the days of that.
    @Test
    func whatIsLeftOfAKeptPostSaysItsOwnDays() throws {
        let then = Date(timeIntervalSince1970: 1_434_000_000), now = then.addingTimeInterval(3_290 * day)
        var both = post("both", assets: ["then", "now"])
        both.archetype = .thenAndNow
        both.cropRects = ["then": .full, "now": .full]
        var assets = records([both])
        assets["then"]?.creationDate = then
        assets["now"]?.creationDate = now
        both = both.saying(CaptionInputs(
            startDate: then, endDate: now, season: .summer, placeName: "Lisbon", assetCount: 2
        ))
        #expect(both.subhead.contains("2015") && both.subhead.contains("2024"))
        func left(of post: PostSpec, _ ids: Set<String>) -> PostSpec? {
            post.telling(only: ids.contains, assets: assets, deviceTimeZone: zone)
        }
        let one = try #require(left(of: both, ["now"]))
        #expect(one.orderedAssetIDs == ["now"] && one.id == both.id)
        #expect(one.cropRects == ["now": .full])
        #expect(one.subhead.contains("2024") && !one.subhead.contains("2015"))
        #expect(one.captionInputs?.startDate == now)
        #expect(left(of: both, ["then", "now"]) == both)
        #expect(left(of: both, []) == nil)

        // Of two that were joined, the one that is left does not take the other's town.
        var parts = [post("a", assets: ["then"]), post("b", assets: ["now"])]
        for (index, town) in ["Lisbon", "Porto"].enumerated() {
            let date = index == 0 ? then : now
            parts[index].captionInputs = CaptionInputs(
                startDate: date, endDate: date, season: .summer, placeName: town, assetCount: 1
            )
        }
        both.madeOf = parts
        #expect(left(of: both, ["now"])?.captionInputs?.placeName == "Porto")
        #expect(left(of: both, ["then"])?.captionInputs?.placeName == "Lisbon")
    }

    /// A post cut back to one day may name it, and one cut back to an ordinary
    /// day may not go on naming the holiday that left.
    @Test
    func theHolidayGoesWithItsPhotographs() throws {
        let utc = try #require(TimeZone(secondsFromGMT: 0))
        // The last evening of 2023 and the first day of 2024.
        let eve = Date(timeIntervalSince1970: 1_704_052_800)
        var turn = post("turn", assets: ["1", "2", "3", "4", "5", "6"])
        var assets = records([turn])
        for (offset, id) in turn.orderedAssetIDs.enumerated() {
            assets[id]?.creationDate = eve
                .addingTimeInterval((offset < 3 ? 0 : day) + Double(offset))
        }
        turn.captionInputs = CaptionInputs(
            startDate: eve, endDate: eve.addingTimeInterval(day + 5),
            season: .winter, assetCount: 6
        )
        func holiday(without gone: Set<String>) -> String? {
            turn.removing(
                gone, assets: assets, deviceTimeZone: utc,
                configuration: .default
            )?.captionInputs?.holiday
        }
        #expect(holiday(without: ["1"]) == nil)
        #expect(holiday(without: ["1", "2", "3"]) == "New Year's Day")
        #expect(holiday(without: ["4", "5", "6"]) == "New Year's Eve")
    }

    // MARK: Marks

    @Test
    func aPageTurnDuringARunSurvivesTheRun() {
        let a = post("a"), b = post("b")
        let before = FeedState(queue: [a, b])
        let live = TellingHistory.markSeen(postIDs: ["b"], at: now, in: before)
        let minted = TellingHistory.record(a, in: before, wasSeen: false)
        let carried = live.carryingPipelineResult(minted)
        #expect(
            VisitOrder.readDates(
                queue: carried.queue, tellingHistory: carried.tellingHistory
            ) == ["b": now]
        )
        #expect(carried.tellingHistory.count == 2)
    }

    /// Another picture of its minute can join a post. Not under somebody's eyes.
    @Test
    func thePageOnScreenKeepsItsPictures() {
        let live = FeedState(queue: [
            post("a", assets: ["1"]), post("b", assets: ["2"]), post("c", assets: ["3", "4"]),
        ])
        let minted = FeedState(queue: [
            post("a", assets: ["1", "5"]), post("b", assets: ["2", "6"]), post("c", assets: ["3"]),
        ])
        func after(reading id: String?) -> [[String]] {
            live.carryingPipelineResult(minted, reading: id).queue.map(\.orderedAssetIDs)
        }
        #expect(after(reading: nil) == [["1", "5"], ["2", "6"], ["3"]])
        #expect(after(reading: "b") == [["1", "5"], ["2"], ["3"]])
        // What has to leave leaves.
        #expect(after(reading: "c") == [["1", "5"], ["2", "6"], ["3"]])
    }

    @Test
    func aRecordFromBeforeTheDateExistedReadsAsLongestAgo() throws {
        let json = """
        {"seed":1,"openingAssetID":"x","headline":"h","assetIDs":["x"],"wasSeen":true}
        """
        let record = try JSONDecoder().decode(
            TellingRecord.self, from: Data(json.utf8)
        )
        #expect(record.wasSeen)
        #expect(record.seenAt == nil)
    }

    private struct SplitMix {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }
}
