import Foundation

/// When a first feed may open.
///
/// The chapter is arranged while it is still being looked at, and the feed opens
/// on the first arrangement whose opening posts stand. So nobody waits for a last
/// photograph that would have changed nothing, and there is no pause at the end
/// in which the feed is put together: it already was.
public struct OpeningDoor: Sendable {
    /// Photographs looked at before the first arrangement. While there is more to
    /// look at, only somebody who has waited for `limit` is let in on it. It knows
    /// most of the days the feed will open with, so their words can be read, and the
    /// rest of those days looked at, while the scan goes on.
    public var firstArrangement = 160

    /// Posts there have to be for each one promised.
    ///
    /// The plan takes the best days first, so once eight posts are picked from
    /// forty, more days hardly change which eight. From thirty-two, the largest
    /// library still opened with pictures it had better ones for, and the posts right
    /// behind the first eight were worse than those of a chapter looked at to the
    /// end. A library full of great days is there after 270 photographs, most need
    /// 500 or 600.
    public var choice = 5

    /// A slow phone opens with less to choose from and not later: past each of
    /// these there is one post less for each one promised.
    ///
    /// The first is where a phone that needs a quarter of a second for a look has
    /// made its choice. At 45 seconds such a phone opened four seconds sooner, and
    /// what it opened with was what the larger choice is there to prevent.
    public var lessChoiceAfter: [TimeInterval] = [60, 70]

    /// From here on even the first arrangement may open the feed.
    public var limit: TimeInterval { lessChoiceAfter.last ?? .infinity }

    /// From here on nobody waits for more than the first few posts to be read, nor for
    /// posts that are not among the best days of a library.
    public var atTheLatest: TimeInterval = 90

    /// The first so many of the opening are enough to begin with when the others take long.
    public static let postsToBeginWith = 3

    /// A phone that looks quickly uses this long to look further, up to
    /// `DeviceFeedDefaults.chapterFrames`: more to choose from, at no price
    /// anybody notices. A slow one is past it when it has enough to open on. Three
    /// times as long bought nothing more: the choice is what decides.
    public var patience: TimeInterval = 5

    /// Where nearly all photographs lie in iCloud, this long is waited for more to choose from.
    /// Whatever else is on the phone is found behind the open feed.
    public var patienceWithFew: TimeInterval = 20

    /// Whether what the feed opens with tells its days whole. It holds more pictures then, and
    /// each of them has to be read before anybody sees it.
    public var tellsItsDays = true

    public init() {}

    public static let standard = OpeningDoor()

    /// The door for a phone that has been looking at this many photographs a second.
    ///
    /// Half as quick as the phone above, one was past the first of its steps with
    /// half the photographs, and waited for up to two minutes for a choice that
    /// hardly bettered the first eight. It settles for less from here on, twenty
    /// seconds earlier and as long as that takes.
    ///
    /// - Parameter pace: nil before anybody can say.
    public static func forAPhone(looking pace: Double?) -> OpeningDoor {
        var door = standard
        if let pace, pace < slowPace, !RuleSwitches.isDisabled("opening.slowPhone") {
            door.lessChoiceAfter = [40, 50, 60, 70]
        }
        if let pace, pace < quickPace { door.tellsItsDays = false }
        return door
    }

    /// Below this a feed that told its days whole opened up to three seconds later, and whoever
    /// gave a page three seconds came to its end before there was more. It is a quarter of what a
    /// new phone does, and there the days are told whole when the rest is known.
    static let quickPace = 13.0

    /// This door for a later arrangement of the same feed. How it tells its days is settled by the
    /// first one: the pictures of that are being read, and with others the wait would begin again.
    public func after(_ first: OpeningDoor?) -> OpeningDoor {
        var door = self
        door.tellsItsDays = first?.tellsItsDays ?? tellsItsDays
        return door
    }

    /// Between a phone that needs a quarter of a second for a look, which is ten a
    /// second with everything else it does, and one that needs half of one.
    static let slowPace = 8.0

    /// The posts there have to be to choose the promised ones from, for somebody
    /// who has waited this long.
    public func wanted(after waited: TimeInterval) -> Int {
        let less = lessChoiceAfter.count { waited >= $0 }
        return DeviceFeedDefaults.openingPosts * max(1, choice - less)
    }

    /// How many posts there are to choose from in a feed. Two that were told together were two
    /// to choose from, and nobody waits for a third because they are one now.
    public func choice(in feed: [PostSpec]) -> Int {
        guard tellsItsDays, !RuleSwitches.isDisabled("opening.tellsItsDays"),
              feed.count >= DeviceFeedDefaults.openingPosts else { return feed.count }
        return feed.reduce(0) { $0 + Self.parts(of: $1) }
    }

    /// How many posts of a feed are read before it opens. Reading takes its time for every
    /// picture. So these show no more of them than as many posts as are promised did before
    /// their days were told whole, and the next are read while somebody looks at these.
    public func opening(of feed: [PostSpec]) -> Int {
        let promised = DeviceFeedDefaults.openingPosts
        guard tellsItsDays, !RuleSwitches.isDisabled("opening.tellsItsDays"), feed.count >= promised
        else { return promised }
        func pictures(_ posts: some Sequence<PostSpec>) -> Int {
            posts.reduce(0) { $0 + $1.orderedAssetIDs.count }
        }
        let before = pictures(feed.flatMap { $0.madeOf ?? [$0] }.prefix(promised))
        return (Self.fewestToRead..<promised).first { pictures(feed.prefix($0 + 1)) > before } ?? promised
    }

    /// Nobody gets to the end of so many before the next ones are read.
    private static let fewestToRead = 5

    private static func parts(of post: PostSpec) -> Int { max(1, post.madeOf?.count ?? 1) }

    /// How many have to be looked at before the next arrangement is worth its
    /// second or two, after one that made `posts` of `looked`: about as many as it
    /// takes to have enough posts, and a third more at the most, or one for each post
    /// that is promised where there are few. One is always made of a whole chapter.
    public func nextArrangement(
        after looked: Int, posts: Int, waited: TimeInterval
    ) -> Int {
        guard looked > 0 else { return firstArrangement }
        let wanted = wanted(after: waited)
        var next = looked + max(DeviceFeedDefaults.openingPosts, looked / 3)
        if posts > 0, posts < wanted {
            next = min(next, max(looked + looked / 12, looked * wanted / posts))
        }
        let chapter = DeviceFeedDefaults.chapterFrames
        return looked < chapter ? min(next, chapter) : next
    }

    /// How many it takes for an arrangement when there is nothing more to look at just now.
    ///
    /// - Parameter tried: how many had their turn. After a whole chapter of them nearly all lie in
    ///   iCloud, and nobody waits until the rest of a large library was tried as well.
    public func fewest(tried: Int) -> Int {
        tried >= DeviceFeedDefaults.chapterFrames ? 0 : firstArrangement
    }

    /// Whether the posts an arrangement opens with can be promised.
    ///
    /// - Parameter posts: how many posts it made.
    /// - Parameter looked: how many photographs it was made of.
    /// - Parameter tried: how many had their turn, with those that lie in iCloud only and were
    ///   passed over. Nil where that is nothing else.
    /// - Parameter waited: seconds since the first of them was looked at.
    /// - Parameter nothingIsLeft: there is not one more photograph to look at.
    /// - Parameter isStandingStill: the phone is too hot to look at another one, and
    ///   nobody can say for how long.
    public func stands(
        posts: Int, looked: Int, tried: Int? = nil, waited: TimeInterval, nothingIsLeft: Bool,
        isStandingStill: Bool = false
    ) -> Bool {
        if nothingIsLeft { return true }
        // The best days were looked at first, and there is no more than this in them.
        if posts > 0, tried ?? looked >= DeviceFeedDefaults.chapterFrames, waited >= atTheLatest {
            return true
        }
        guard posts >= DeviceFeedDefaults.openingPosts else { return false }
        if isStandingStill { return true }
        // Nearly all lie in iCloud, and the best days had their turn.
        guard looked >= firstArrangement else {
            return tried ?? 0 >= DeviceFeedDefaults.chapterFrames && waited >= patienceWithFew
        }
        // Past a point, waiting on is worse than choosing from fewer.
        if looked >= DeviceFeedDefaults.chapterFrames { return true }
        guard looked > firstArrangement || waited >= limit else { return false }
        return posts >= wanted(after: waited) && waited >= patience
    }

    /// When an arrangement that does not stand yet may stand by itself, because
    /// less is asked of it then. Nil when nothing is asked less any more.
    public func nextStep(after waited: TimeInterval) -> TimeInterval? {
        ([patience, atTheLatest] + lessChoiceAfter).filter { $0 > waited }.min()
    }

    /// About how many photographs it will have taken when the door opens, for the
    /// line that says how long the wait still is.
    ///
    /// - Parameter posts, arranged: what the last arrangement made of how many
    ///   photographs. Zero before the first.
    /// - Parameter looked: how many have been looked at by now.
    /// - Parameter pace: how many a second. Nil before anybody can say.
    /// - Parameter waited: seconds waited so far.
    public func enoughToOpen(
        posts: Int, arranged: Int, looked: Int, pace: Double?, waited: TimeInterval
    ) -> Int {
        let chapter = DeviceFeedDefaults.chapterFrames
        if arranged >= chapter, posts < DeviceFeedDefaults.openingPosts {
            guard posts > 0 else { return .max }
            return looked + Int((pace ?? 0) * max(0, atTheLatest - waited))
        }
        // It opens at the first of these moments at which there are enough: when a
        // quick phone's patience is up, and whenever less is asked.
        let counts = ([patience] + lessChoiceAfter).map { moment in
            let wanted = wanted(after: max(moment, waited))
            // Half of the chapter until a first arrangement has been made.
            let enough = posts > 0 && arranged > 0
                ? arranged * wanted / posts
                : chapter / 2 * wanted / (DeviceFeedDefaults.openingPosts * choice)
            guard waited < moment else { return enough }
            guard let pace else { return moment == patience ? enough : chapter }
            return max(enough, looked + Int(pace * (moment - waited)))
        }
        return min(chapter, max(counts.min() ?? chapter, firstArrangement))
    }
}

/// How long somebody has been waiting for a first feed.
///
/// An app that was left stands still sooner or later. The time it slept through was
/// spent somewhere else, and is no reason to open on less.
public struct OpeningClock: Sendable {
    /// While photographs are looked at it is asked many times a second, and while
    /// the last words are read after some seconds.
    static let longestPause: TimeInterval = 10

    public private(set) var waited: TimeInterval
    private var last: TimeInterval

    /// - Parameter now: seconds on a clock that only goes forward.
    public init(at now: TimeInterval, waited: TimeInterval = 0) {
        last = now
        self.waited = waited
    }

    /// - Parameter isStanding: nothing can be done at the moment, and not for the phone's sake.
    public mutating func waited(at now: TimeInterval, isStanding: Bool = false) -> TimeInterval {
        if !isStanding { waited += min(max(0, now - last), Self.longestPause) }
        last = now
        return waited
    }
}

/// The days a feed is about to open with are looked at to the end before it does.
///
/// A chapter takes a dozen photographs of each day, and the one that made the day
/// may not be among them. The rest of the opening's days goes to the head of the
/// line with every arrangement, but a day that comes in with the last one has not
/// had its turn. That took the first photograph of a feed from a dim picture to a
/// bright one of the same minute. It is waited for once, so no wait goes round and
/// round.
public struct OpeningDays: Sendable {
    /// The days of this many posts go to the head of the line. The posts right
    /// behind the opening are the ones that get into it next.
    public static let postsAhead = DeviceFeedDefaults.openingPosts * 3 / 2

    private var awaited: Set<String>?
    private var wereAwaited = false

    public init() {}

    /// What an arrangement did not know of the days it opens with, and what to look
    /// at first, those included.
    ///
    /// - Parameter opening: how many posts it opens with.
    public static func rest(
        of posts: [PostSpec], assets: [AssetRecord], known: Set<String>,
        opening: Int = DeviceFeedDefaults.openingPosts
    ) -> (missing: [String], first: [String]) {
        let shown = posts.prefix(postsAhead).map(\.orderedAssetIDs)
        let missing = OpeningScanPlan.rest(
            ofDaysWith: shown.prefix(opening).flatMap { $0 },
            assets: assets, looked: known
        )
        return (missing, missing + OpeningScanPlan.rest(
            ofDaysWith: shown.flatMap { $0 }, assets: assets,
            looked: known.union(missing)
        ))
    }

    /// An arrangement stands, and is only waiting for the rest of its days.
    public var isWaiting: Bool { awaited != nil }

    /// Whether an arrangement that stands may open the feed.
    ///
    /// - Parameter missing: what it did not know of the days it opens with.
    public mutating func mayOpen(missing: Set<String>) -> Bool {
        if wereAwaited || missing.isEmpty || RuleSwitches.isDisabled("opening.wholeDays") {
            return true
        }
        if awaited == nil { awaited = missing }
        return false
    }

    /// Whether the next arrangement will know those days.
    public func areLookedAt(_ looked: Set<String>) -> Bool {
        awaited?.isSubset(of: looked) ?? false
    }

    /// The next arrangement is being made.
    public mutating func arrangeAgain() {
        if awaited != nil { wereAwaited = true }
        awaited = nil
    }
}
