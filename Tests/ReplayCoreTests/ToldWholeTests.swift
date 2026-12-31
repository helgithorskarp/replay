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
    private func placed(
        _ whole: ToldWhole, _ result: [PostSpec], into queue: [PostSpec], hidden: Set<String> = [],
        stays: Set<String> = []
    ) -> [PostSpec] {
        let (new, gone) = whole.told(by: result, in: queue, hidden: hidden, stays: stays)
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
        #expect(placed(whole(all, in: queue), [day], into: queue, stays: ["a"]) == queue)
    }

    @Test
    func `Other posts are not touched`() {
        let queue = [post("a", ["0-0"]), post("b", ["1-0", "1-1"])]
        let result = [post("day", ["0-0", "0-1"]), post("more", ["1-0", "1-1", "1-2"]), post("new", ["5-0"])]
        #expect(Set(placed(whole(["a"], in: queue), result, into: queue).map(\.id)) == ["day", "b"])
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
            let whole = whole(met, in: queue)
            let made = placed(whole, result, into: queue, hidden: hidden, stays: loved)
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
