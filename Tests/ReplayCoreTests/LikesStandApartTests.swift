import Foundation
import Testing

@testable import ReplayCore

/// When the feed is put together, what repeats a post nearby goes to where it repeats least.
@Suite("Look-alikes stand apart") struct LikesStandApartTests {
    private struct Post {
        var id: String
        var day: Int
        /// Two on one axis open on the same picture.
        var axis: Int
        /// How far from that axis: 0.66 is much alike, and not the same.
        var turned = 0.0
        var filler = false
        var favourite = false
    }
    private let start = Date(timeIntervalSince1970: 1_700_000_000)

    /// Posts of different days that look nothing alike: "p0", "p1", and so on.
    private func posts(_ count: Int) -> [Post] {
        (0..<count).map { Post(id: "p\($0)", day: $0 * 9, axis: $0) }
    }

    private func arranged(_ posts: [Post], behind given: [Post] = []) -> [String] {
        let all = given + posts
        let assets = all.map {
            AssetRecord(
                stableID: $0.id, creationDate: start.addingTimeInterval(Double($0.day) * 86_400),
                isFavorite: $0.favourite
            )
        }
        let signals = all.map { post in
            var vector = [Double](repeating: 0, count: 64)
            vector[post.axis] = cos(post.turned)
            vector[63] = sin(post.turned)
            return (post.id, VisionSignals(
                assetID: post.id, aestheticScore: 0.6, featureVector: vector
            ))
        }
        let prepared = all.map { post in
            let name = post.filler ? "e\(FeedRanker.toldLast)\(post.id)" : "day:\(post.id)"
            let inputs = CaptionInputs(
                startDate: start, endDate: start, season: .autumn, assetCount: 1
            )
            return PreparedPost(
                candidate: PostCandidate(
                    id: name, clusterID: name, lens: .day, archetype: .montage,
                    orderedAssetIDs: [post.id], cropHints: [:], captionInputs: inputs,
                    musicMood: MusicMoodVector(energy: 0.5, valence: 0.5, warmth: 0.5, night: 0),
                    cohesionScore: 0.8, noveltySeed: 1
                ),
                spec: PostSpec(
                    id: "post:\(name)", archetype: .montage, orderedAssetIDs: [post.id],
                    cropRects: [:], headline: name, subhead: name, trackID: "t", seed: 1,
                    provenance: PostProvenance(lens: .day, clusterID: name, candidateID: name),
                    cohesionScore: 0.8, captionInputs: inputs
                ),
                musicMatch: MusicMatch(
                    track: MusicTrack(
                        id: "t", filename: "t.m4a", moodTags: [], bpm: 100,
                        energy: 0.5, valence: 0.5, loopable: true, license: "CC0"
                    ),
                    distance: 0, topMatches: []
                )
            )
        }
        var state = FeedState()
        state.queue = prepared.prefix(given.count).map(\.spec)
        var selected = Array(prepared.indices.dropFirst(given.count))
        FeedRanker.letFillerWait(
            in: &selected, prepared: prepared,
            assetsByID: Dictionary(uniqueKeysWithValues: assets.map { ($0.stableID, $0) }),
            context: RankingContext(
                assets: assets, signals: Dictionary(uniqueKeysWithValues: signals),
                clusters: [], feedState: state,
                referenceDate: start.addingTimeInterval(86_400 * 4_000), deviceTimeZone: .gmt
            )
        )
        return selected.map { all[$0].id }
    }

    private func steps(_ a: String, _ b: String, in feed: [String]) -> Int {
        abs((feed.firstIndex(of: a) ?? 0) - (feed.firstIndex(of: b) ?? 0))
    }

    /// What found no place of its own stands right before the last two, and there it can
    /// show the very picture that the last post shows.
    @Test("The feed does not close on one picture twice", arguments: [22, 30])
    func theEnd(count: Int) {
        var feed = posts(count)
        feed[count - 3].axis = count - 1
        let before = feed.map(\.id), after = arranged(feed)
        #expect(steps("p\(count - 3)", "p\(count - 1)", in: after) >= 9, "\(after)")
        #expect(after.prefix(10) == before.prefix(10) && after.suffix(2) == before.suffix(2))
        // Nothing comes in, nothing goes, and only that one has moved.
        #expect(after.sorted() == before.sorted())
        #expect(after.filter { $0 != "p\(count - 3)" } == before.filter { $0 != "p\(count - 3)" })
    }

    /// Thirteen places before its like nothing is repeated any more. It went on to right behind
    /// the first ten posts, and everything between moved down.
    @Test("What repeats the last post goes no further up than it needs to", arguments: [30, 40, 60])
    func theNearest(count: Int) {
        var feed = posts(count)
        feed[count - 3].axis = count - 1
        #expect(steps("p\(count - 3)", "p\(count - 1)", in: arranged(feed)) == 13)
    }

    @Test("The feed closes on the same two posts, also with a lone picture between them")
    func theLastTwo() {
        // The furthest from its like would be the place between those two.
        var feed = posts(16)
        feed[12].axis = 9
        let lone = (0..<3).map {
            Post(id: "lone\($0)", day: 1_000 + 9 * $0, axis: 40 + $0, filler: true)
        }
        let after = arranged(feed + lone)
        #expect(after.filter { $0.hasPrefix("p") }.suffix(2) == ["p14", "p15"], "\(after)")
    }

    @Test("A lone picture does not stand beside another post of its day")
    func oneDay() {
        var feed = posts(30)
        feed[19].day = 1_000
        feed[28].day = 1_000
        let after = arranged(feed + [Post(id: "lone", day: 1_000, axis: 40, filler: true)])
        #expect(steps("lone", "p19", in: after) >= 2, "\(after)")
        #expect(steps("lone", "p28", in: after) >= 2, "\(after)")
        #expect(after.filter { $0 != "lone" } == feed.map(\.id))
        #expect(after.suffix(2) == ["p28", "p29"])
    }

    @Test("Nor beside one that looks much like it")
    func oneKind() {
        let lone = Post(id: "lone", day: 1_000, axis: 24, turned: 0.66, filler: true)
        let after = arranged(posts(30) + [lone])
        #expect(steps("lone", "p24", in: after) >= 4, "\(after)")
        #expect(after.filter { $0 != "lone" } == posts(30).map(\.id))
    }

    @Test("A long feed keeps its order, and nothing passes what somebody loves")
    func whatStays() {
        // Two alike in the middle of a long feed were put there by the storefront.
        var long = posts(40)
        long[20].axis = 22
        #expect(arranged(long) == long.map(\.id))
        // The first ten posts are not touched in a short one either.
        var short = posts(22)
        short[6].axis = 7
        #expect(arranged(short) == short.map(\.id))
        var loved = posts(22)
        loved[19].axis = 21
        loved[19].favourite = true
        #expect(arranged(loved) == loved.map(\.id))
        loved[19].favourite = false
        loved[18].favourite = true
        #expect(arranged(loved) == loved.map(\.id))
    }

    @Test("What is in front of the reader counts as the beginning")
    func behindAQueue() {
        var given = posts(10)
        given[9].axis = 40
        var new = (20..<30).map { Post(id: "n\($0)", day: $0 * 9, axis: $0) }
        new[0].axis = 40
        let after = arranged(new, behind: given)
        #expect((after.firstIndex(of: "n20") ?? 0) >= 6, "\(after)")
        #expect(after.suffix(2) == ["n28", "n29"])
    }
}
