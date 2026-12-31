import Foundation

/// The library cut into stories by dates and places alone, before anybody looked at it, and
/// the order in which they are looked at behind somebody who reads.
///
/// A post is as good as what is known of its day. One that is made of a half-read day stays
/// that way for whoever has seen it, and the rest of the day comes as a second post. So
/// behind the reader each story is looked at to its end, first those whose posts stand in
/// front of them.
public struct StoryPlan: Sendable {
    /// A journey with more photographs than this is looked at day by day, and a day with more
    /// of them part by part.
    static let longest = 600
    /// So few are looked at in a few seconds and keep nobody waiting.
    private static let few = 60
    /// Somebody who is still up at four belongs to the evening before.
    static let morning = 5 * 3_600.0
    /// The feed is arranged again when so many posts ahead of the reader have more to tell.
    public static let postsAhead = 8

    /// The photographs of each story, oldest first.
    public private(set) var stories: [[String]] = []
    /// The stories, the one most worth looking at first.
    private var ranked: [Int] = []
    private var storyOf: [String: Int] = [:]
    /// What does not look like a camera's. It comes last.
    private var doubtful: [String] = []

    /// - Parameter assets: everything that can be looked at.
    /// - Parameter trips: the photographs of every journey the lenses know of.
    public init(assets: [AssetRecord], trips: [[String]], deviceTimeZone: TimeZone) {
        let roll = OpeningScanPlan.Roll(assets), occasions = roll.occasions
        // What belongs together, as a forest: each occasion knows one it belongs to.
        var up = Array(occasions.indices)
        func root(_ index: Int) -> Int {
            var index = index
            while up[index] != index { up[index] = up[up[index]]; index = up[index] }
            return index
        }
        var occasionOf: [String: Int] = [:], firstOfDay: [Int: Int] = [:]
        for (index, occasion) in occasions.enumerated() {
            for asset in occasion {
                occasionOf[asset.stableID] = index
                let zone = ReplayLocalCalendar.timeZone(for: asset, fallback: deviceTimeZone)
                let local = asset.creationDate.timeIntervalSince1970
                    + Double(zone.secondsFromGMT(for: asset.creationDate)) - Self.morning
                let day = Int((local / 86_400).rounded(.down))
                if let first = firstOfDay[day] { up[root(index)] = root(first) } else { firstOfDay[day] = index }
            }
        }
        // A day that is too long by itself goes in parts, and no journey is joined to it.
        let days = occasions.indices.map(root)
        var lengths: [Int: Int] = [:]
        for (day, occasion) in zip(days, occasions) { lengths[day, default: 0] += occasion.count }
        func isTooLong(_ index: Int) -> Bool { lengths[days[index]]! > Self.longest }
        for trip in trips where trip.count <= Self.longest {
            let its = trip.compactMap { occasionOf[$0] }.filter { !isTooLong($0) }
            for index in its.dropFirst() { up[root(index)] = root(its[0]) }
        }
        var members: [Int: [Int]] = [:]
        for index in occasions.indices { members[root(index), default: []].append(index) }
        var worth: [Double] = [], halfYears: [Int] = []
        for key in members.keys.sorted() {
            let its = members[key]!.map { occasions[$0] }
            let parts = isTooLong(key) ? Self.parts(of: its.flatMap(\.self)[...]).map { [Array($0)] } : [its]
            let scores = parts.map { $0.map(roll.score).max() ?? 0 }, counts = parts.map { $0.joined().count }
            let main = counts.indices.max { counts[$0] < counts[$1] }
            for (at, story) in parts.enumerated() {
                for asset in story.joined() { storyOf[asset.stableID] = stories.count }
                stories.append(story.joined().map(\.stableID))
                // Each part of a wedding is worth as much as the best days there are. The longest
                // stands for the day and comes first, a few pictures from its morning go by their
                // own worth, and the others come when there is nothing else.
                worth.append(
                    at == main ? scores.max()!.nextUp : counts[at] <= Self.few ? scores[at] : 0
                )
                halfYears.append(OpeningScanPlan.halfYear(story[0][0]))
            }
        }
        doubtful = roll.doubtful.map(\.stableID)
        ranked = Self.spread(worth, over: halfYears)
    }

    /// A wedding, or an album that came in with one date, can be thousands. Looked at to its end it
    /// keeps every other story waiting for minutes. It is cut where the pause is widest, however
    /// small a part is then. Where nobody ever rested, no part is smaller than half of the longest.
    private static func parts(of day: ArraySlice<AssetRecord>) -> [ArraySlice<AssetRecord>] {
        guard day.count > longest else { return [day] }
        func pause(_ at: Int) -> TimeInterval {
            day[at].creationDate.timeIntervalSince(day[at - 1].creationDate)
        }
        func widest(_ places: ClosedRange<Int>) -> Int { places.max { pause($0) < pause($1) }! }
        var cut = widest(day.startIndex + 1...day.endIndex - 1)
        if pause(cut) <= OpeningScanPlan.occasionJumpPause {
            let least = day.startIndex + longest / 2
            cut = widest(least...min(least + longest / 2, day.endIndex - longest / 2))
        }
        return parts(of: day[..<cut]) + parts(of: day[cut...])
    }

    /// As the opening: the best first, and each already taken from the same half-year makes
    /// the next one from it worth less.
    private static func spread(_ worth: [Double], over halfYears: [Int]) -> [Int] {
        var left = worth.indices.sorted { worth[$0] == worth[$1] ? $0 < $1 : worth[$0] > worth[$1] }
        var taken: [Int: Int] = [:], order: [Int] = []
        order.reserveCapacity(left.count)
        while !left.isEmpty {
            var best = 0, value = -1.0
            for place in left.indices.prefix(400) {
                let own = worth[left[place]] * pow(0.85, Double(taken[halfYears[left[place]], default: 0]))
                if own > value { (best, value) = (place, own) }
            }
            let story = left.remove(at: best)
            taken[halfYears[story], default: 0] += 1
            order.append(story)
        }
        return order
    }

    /// Everything not looked at yet: the stories of these photographs first, in their order,
    /// then the others, each to its end, and last what does not look like a camera's.
    public func order(looked: Set<String>, ahead: [String] = []) -> [String] {
        var asked = Set<Int>()
        let first = ahead.compactMap { storyOf[$0] }.filter { asked.insert($0).inserted }
        return (first + ranked.filter { !asked.contains($0) })
            .flatMap { stories[$0].filter { !looked.contains($0) } }
            + doubtful.filter { !looked.contains($0) }
    }

    /// What a feed may be made of while the library is being looked at: all that is known but
    /// the stories that are only begun. Of those that have a post already nothing is held back.
    public func ready(looked: Set<String>, told: [String]) -> Set<String> {
        var isReady = stories.map { $0.allSatisfy(looked.contains) }
        for id in told { if let story = storyOf[id] { isReady[story] = true } }
        return looked.filter { id in storyOf[id].map { isReady[$0] } ?? true }
    }

    /// Whether these posts would be told better now. Everything that belongs to their stories
    /// has been looked at, and some of it had not been when they were made.
    public func knowsMore(
        about posts: some Collection<PostSpec>, looked: Set<String>, than known: Set<String>
    ) -> Bool {
        let theirs = Set(posts.flatMap(\.orderedAssetIDs).compactMap { storyOf[$0] })
            .flatMap { stories[$0] }
        return theirs.allSatisfy(looked.contains) && !theirs.allSatisfy(known.contains)
    }
}
