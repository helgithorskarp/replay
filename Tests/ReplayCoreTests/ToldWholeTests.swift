import Foundation
import Testing
@testable import ReplayCore

/// What somebody met half told is told whole at their next visit, and nothing they have seen
/// leaves the feed without another post that shows it.
@Suite
struct ToldWholeTests {
    private let zone = TimeZone(identifier: "UTC")!
    private let noon = Date(timeIntervalSince1970: 1_699_963_200)

    /// "3-2" is the third photograph of day three.
    private func post(_ id: String, _ ids: [String], archetype: PostArchetype = .montage) -> PostSpec {
        PostSpec(
            id: id, archetype: archetype, orderedAssetIDs: ids, cropRects: [:], headline: id,
            subhead: "", trackID: "track", seed: 1,
            provenance: PostProvenance(lens: .day, clusterID: id, candidateID: id), cohesionScore: 1
        )
    }

    private func assets(days: Int = 8, each: Int = 6) -> [String: AssetRecord] {
        Dictionary(uniqueKeysWithValues: (0..<days).flatMap { day in
            (0..<each).map { index in
                let id = "\(day)-\(index)"
                return (id, AssetRecord(
                    stableID: id,
                    creationDate: noon.addingTimeInterval(Double(-day * 86_400 + index * 1_200)),
                    mediaType: .photo, pixelWidth: 3_000, pixelHeight: 4_000
                ))
            }
        })
    }

    private func whole(
        _ met: Set<String>, in queue: [PostSpec], away: Set<String> = [], stays: Set<String> = []
    ) -> ToldWhole {
        ToldWhole(met: met, in: queue, assets: assets(), away: away, deviceTimeZone: zone, stays: stays)
    }

    /// The feed with those posts behind the others.
    ///
    /// - Parameter now: what is asked when the arrangement is ready, if that has changed.
    private func placed(
        _ whole: ToldWhole, _ result: [PostSpec], into queue: [PostSpec], now: ToldWhole? = nil,
        hidden: Set<String> = []
    ) -> [PostSpec] {
        let (new, gone, _) = whole.told(
            by: result, in: queue, now: now ?? whole, assets: assets(), hidden: hidden
        )
        return queue.filter { !gone.contains($0.id) } + new
    }

    @Test
    func `A day in two pieces becomes one post`() {
        let queue = [post("a", ["0-0", "0-1"]), post("b", ["1-0"]), post("c", ["0-2"])]
        let whole = whole(["a"], in: queue)
        #expect(whole.posts == ["a", "c"], "the rest of that day belongs to it")
        #expect(whole.pieces == ["c"])
        let day = post("day", ["0-0", "0-1", "0-2", "0-3"])
        let feed = placed(whole, [day, queue[1]], into: queue)
        #expect(Set(feed.map(\.id)) == ["day", "b"])
        #expect(placed(whole, feed, into: queue).map(\.id) == feed.map(\.id))
    }

    /// The first post of it knew something of the morning and something of the evening.
    @Test
    func `A very full day that was met half told comes in its parts`() {
        let assets = assets(days: 2, each: 20)
        func ids(_ which: some Sequence<Int>) -> [String] { which.map { "0-\($0)" } }
        let queue = [
            post("met", ids(stride(from: 0, to: 20, by: 3))), post("more", ids([1, 7, 13, 19])), post("b", ["1-0"]),
        ]
        func feed(_ parts: [PostSpec], stays: Set<String> = []) -> [String] {
            let whole = ToldWhole(
                met: ["met"], in: queue, assets: assets, away: [], deviceTimeZone: zone, stays: stays
            )
            let (new, gone, _) = whole.told(
                by: parts + [queue[2]], in: queue, now: whole, assets: assets, hidden: []
            )
            return (queue.filter { !gone.contains($0.id) } + new).map(\.id)
        }
        let morning = post("morning", ids(0..<10)), evening = post("evening", ids(10..<20))
        #expect(feed([morning, evening]) == ["b", "morning", "evening"])
        // A picture they have met is in none of them, one of the posts before has a heart, or
        // it is a day like others.
        #expect(feed([morning, post("evening", ids(13..<20))]) == ["met", "more", "b"])
        #expect(feed([morning, evening], stays: ["more"]) == ["met", "more", "b"])
        #expect(feed([post("morning", ids([0, 1, 3, 6, 7])), post("evening", ids([9, 10, 12, 13, 15, 18, 19]))])
            == ["met", "more", "b"])
        // They knew all of it, and one post had a picture of the morning beside the evening. The
        // one that is as it was keeps its place.
        let known = [post("noon", ids(4..<10)), post("dawn", ids(1..<4)), post("late", ids([0] + Array(10..<16)))]
        let whole = ToldWhole(met: ["noon"], in: known, assets: assets, away: [], deviceTimeZone: zone, stays: [])
        let (new, gone, _) = whole.told(
            by: [known[0], post("dawn", ids(0..<4)), post("late", ids(10..<16))], in: known, now: whole,
            assets: assets, hidden: []
        )
        #expect(new.map(\.id) == ["dawn", "late"] && gone == ["dawn", "late"])
        #expect(whole.told(by: known, in: known, now: whole, assets: assets, hidden: []).new.isEmpty)
    }

    /// The largest takes in what the others show as long as one post has room for it. The posts
    /// of a longer day all stay where they are, and are cut anew with what else there is.
    @Test
    func `What is more than one post can show is not in pieces`() {
        let assets = assets(days: 2, each: 20)
        func pieces(_ sizes: [Int]) -> Set<String> {
            var from = 0
            let queue = sizes.enumerated().map { place, size -> PostSpec in
                defer { from += size }
                return post("p\(place)", (from..<from + size).map { "0-\($0)" })
            } + [post("b", ["1-0"])]
            let whole = ToldWhole(met: ["p0"], in: queue, assets: assets, away: [], deviceTimeZone: zone, stays: [])
            #expect(whole.posts == Set(queue.dropLast().map(\.id)))
            return whole.pieces
        }
        #expect(pieces([4, 7, 1]) == ["p0", "p2"])
        #expect(pieces([5, 7, 1]).isEmpty)
        #expect(pieces([6, 7]).isEmpty)
        #expect(pieces([14]).isEmpty)
    }

    @Test
    func `What the new feed does not tell again stays`() {
        let queue = [post("a", ["0-0", "0-1", "0-2"]), post("b", ["1-0"])]
        let whole = whole(["a"], in: queue)
        // One of its pictures is missing, it is in two posts now, or there is nothing more.
        for result in [
            [post("day", ["0-0", "0-1", "0-3", "0-4"])],
            [post("one", ["0-0", "0-3"]), post("two", ["0-1", "0-2"])],
            [post("same", ["0-2", "0-1", "0-0"])], [],
        ] {
            #expect(placed(whole, result + [queue[1]], into: queue) == queue)
        }
    }

    @Test
    func `A piece that stays keeps the new post out`() {
        // The new one shows all of the first and one picture of the second.
        let queue = [post("a", ["0-0"]), post("b", ["0-1", "0-2"])]
        let whole = whole(["a", "b"], in: queue)
        #expect(placed(whole, [post("day", ["0-0", "0-1", "0-3"])], into: queue) == queue)
    }

    @Test
    func `Nothing that was put away comes back`() {
        let queue = [post("a", ["0-0", "0-1"])], day = post("day", ["0-0", "0-1", "0-2", "0-3"])
        let whole = whole(["a"], in: queue)
        #expect(placed(whole, [day], into: queue, hidden: ["0-3"]) == queue)
        #expect(placed(whole, [day], into: queue).map(\.id) == ["day"])
    }

    @Test
    func `Hearts, then and now, and days in iCloud are left alone`() {
        let queue = [
            post("loved", ["0-0"]), post("then", ["1-0", "2-0"], archetype: .thenAndNow),
            post("away", ["3-0"]), post("a", ["4-0"]),
        ]
        let all = Set(queue.map(\.id))
        #expect(whole(all, in: queue, away: ["3-5"], stays: ["loved"]).posts == ["a"])
        // And one that got its heart since.
        let day = post("day", ["4-0", "4-1"])
        #expect(placed(whole(all, in: queue), [day], into: queue, now: whole(all, in: queue, stays: ["a"])) == queue)
    }

    @Test
    func `What is a post of its own of such a day is told too`() {
        let queue = [post("a", ["0-0"]), post("b", ["1-0"]), post("loved", ["2-0"])]
        let whole = whole(["a", "loved"], in: queue, stays: ["loved"])
        let evening = post("evening", ["0-3", "0-4"])
        let others = [post("one", ["1-3"]), post("two", ["2-3"]), post("both", ["0-5", "1-5"]), post("far", ["5-0"])]
        #expect(placed(whole, queue + [evening] + others, into: queue).map(\.id) == ["a", "b", "loved", "evening"])
        #expect(placed(whole, [evening], into: queue, hidden: ["0-4"]) == queue)
    }

    /// A trip of two days. Of the second one a picture is in iCloud, or it is on the screen.
    @Test
    func `Who belongs into one post with a day that waits, waits too`() {
        let queue = [post("a", ["0-0"]), post("b", ["1-0"]), post("c", ["2-0"])]
        let all = Set(queue.map(\.id)), before = whole(all, in: queue)
        let journey = post("journey", ["0-0", "0-1", "1-0", "1-1"]), day = post("day", ["2-0", "2-1"])
        for away in ["1-5", "1-0"] {
            let now = whole(all, in: queue, away: [away])
            #expect(now.posts == ["a", "c"])
            let (new, gone, waits) = before.told(
                by: [journey, day], in: queue, now: now, assets: assets(), hidden: []
            )
            #expect(new.map(\.id) == ["day"])
            #expect(gone == ["c"])
            #expect(waits == ["a", "b"])
        }
        #expect(before.told(by: [journey, day], in: queue, now: before, assets: assets(), hidden: []).waits.isEmpty)
    }

    @Test
    func `Other posts are not touched`() {
        let queue = [post("a", ["0-0"]), post("b", ["1-0", "1-1"])]
        let result = [post("day", ["0-0", "0-1"]), post("more", ["1-0", "1-1", "1-2"]), post("new", ["5-0"])]
        #expect(Set(placed(whole(["a"], in: queue), result, into: queue).map(\.id)) == ["day", "b"])
    }

    /// Lone pictures of three days in one post. Whoever met it was told none of those days.
    @Test
    func `A collection stays and opens no day`() {
        var collection = post("gathered", ["0-0", "1-0", "2-0"])
        collection.provenance.clusterID = "gathered:0-0"
        let queue = [collection, post("a", ["0-1", "0-2"]), post("b", ["1-1"])]
        #expect(whole(["gathered"], in: queue).posts.isEmpty)
        let whole = whole(["gathered", "a"], in: queue)
        #expect(whole.posts == ["a"])
        #expect(whole.pieces.isEmpty)
        let feed = placed(whole, [collection, post("day", ["0-1", "0-2", "0-3"]), post("new", ["2-3"])], into: queue)
        #expect(feed.map(\.id) == ["gathered", "b", "day"])
    }

    /// The pipeline was not told of "piece", so it chose another take of the same shot.
    @Test
    func `Another take of what stays is found`() {
        let queue = [post("a", ["0-0", "0-1"]), post("piece", ["0-2"]), post("b", ["1-0"])]
        let whole = whole(["a"], in: queue), day = post("day", ["0-0", "0-1", "0-3", "0-4", "0-5"])
        var assets = assets(), signals: [String: VisionSignals] = [:]
        // Taken right after "0-2" and "1-0", and after "0-0", which goes into the day itself.
        for (take, of) in [("0-3", "0-2"), ("0-4", "1-0"), ("0-5", "0-0")] {
            let pressed = assets[of]!.creationDate
            assets[take]?.creationDate = pressed.addingTimeInterval(4)
        }
        for (at, ids) in [["0-0", "0-5"], ["0-1"], ["0-2", "0-3"], ["1-0", "0-4"]].enumerated() {
            for id in ids {
                signals[id] = VisionSignals(
                    assetID: id, aestheticScore: 0.8, featureVector: (0..<32).map { $0 == at ? 1 : 0 }
                )
            }
        }
        func repeats(gone: Set<String>, and others: [PostSpec] = []) -> Set<String> {
            whole.repeats(
                in: [day], of: [day] + others, gone: gone, beside: queue, assets: assets, signals: signals, plates: [:],
                configuration: TuningConfiguration()
            )
        }
        #expect(repeats(gone: ["a"]) == ["0-3"])
        #expect(repeats(gone: []) == ["0-3"], "the pipeline knows of the others")
        #expect(repeats(gone: ["a", "piece"]).isEmpty)
        #expect(repeats(gone: ["a"], and: [post("evening", ["0-2", "2-0"])]).isEmpty, "it knew both")
    }

    @Test
    func `For this run nobody has been to them`() {
        let queue = [post("a", ["0-0", "0-1"]), post("b", ["1-0"]), post("c", ["0-2"])]
        var state = FeedState(queue: queue)
        for post in queue { state = TellingHistory.record(post, in: state, wasSeen: true) }
        var input = ReplayPipelineInput(
            assets: Array(assets().values), signals: [:], musicTracks: [], feedState: state
        )
        input.tellWhole(whole(["a"], in: queue))
        #expect(input.feedState.queue.map(\.id) == ["a", "b"])
        #expect(input.metInPart == ["a", "c"])
        #expect(Set(input.feedState.tellingHistory.values.joined().flatMap(\.assetIDs)) == ["1-0"])
    }

    @Test
    func `Whatever is arranged, nothing is lost and nothing stands twice`() {
        var dice = Dice(state: 7)
        for _ in 0..<2_000 {
            func feed(_ name: String) -> [PostSpec] {
                var posts: [PostSpec] = []
                for day in 0..<8 {
                    var ids = (0..<6).map { "\(day)-\($0)" }.shuffled(using: &dice)
                    ids.removeLast(Int.random(in: 0...4, using: &dice))
                    while !ids.isEmpty {
                        let count = min(ids.count, Int.random(in: 1...6, using: &dice))
                        posts.append(post("\(name)\(day)-\(ids[0])", Array(ids.prefix(count))))
                        ids.removeFirst(count)
                    }
                }
                return posts.shuffled(using: &dice)
            }
            let queue = feed("old"), result = feed("new")
            let met = Set(queue.prefix(Int.random(in: 0...queue.count, using: &dice)).map(\.id))
            let loved = Set(queue.filter { _ in Int.random(in: 0..<6, using: &dice) == 0 }.map(\.id))
            let hidden = Set(result.flatMap(\.orderedAssetIDs).filter { _ in Int.random(in: 0..<20, using: &dice) == 0 })
                .subtracting(queue.flatMap(\.orderedAssetIDs))
            let made = placed(
                whole(met, in: queue), result, into: queue, now: whole(met, in: queue, stays: loved), hidden: hidden
            )
            let shown = made.flatMap(\.orderedAssetIDs), before = Set(queue.flatMap(\.orderedAssetIDs))
            #expect(shown.count == Set(shown).count)
            #expect(before.isSubset(of: shown))
            #expect(hidden.isDisjoint(with: shown))
            #expect(queue.filter { loved.contains($0.id) }.allSatisfy(made.contains))
            // One that goes is told by one that shows more.
            for gone in queue where !made.contains(where: { $0.id == gone.id }) {
                #expect(made.contains { Set($0.orderedAssetIDs).isStrictSuperset(of: gone.orderedAssetIDs) })
            }
        }
    }

    private struct Dice: RandomNumberGenerator {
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
