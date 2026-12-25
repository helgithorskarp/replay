import Foundation

/// The one line under the number while a first feed is being made.
public enum WaitLine: Equatable, Sendable {
    case reading
    case minutesLeft(Int)
    case lessThanAMinute
    case warm
    case resuming
    case finishing

    public var text: String {
        switch self {
        case .reading: "Reading your library"
        case .minutesLeft(let minutes): "About \(minutes) minutes left. Keep Replay open."
        case .lessThanAMinute: "Less than a minute left."
        case .warm: "Your phone is warm, so this is taking a little longer."
        case .resuming: "Picking up where it left off."
        case .finishing: "Finishing your feed"
        }
    }

    /// Only one thing is said at a time, and the most certain one wins.
    public static func current(
        isFinishing: Bool, hasJustResumed: Bool, isWarm: Bool,
        isStandingStill: Bool = false, estimate: WaitEstimate
    ) -> WaitLine {
        // Too hot to go on, so any time left would be counted from nowhere.
        if isStandingStill { return .warm }
        if isFinishing { return .finishing }
        if hasJustResumed { return .resuming }
        guard let minutes = estimate.minutesLeft else { return isWarm ? .warm : .reading }
        // Nearly there is better news than the reason it took longer.
        if minutes <= 1 { return .lessThanAMinute }
        return isWarm ? .warm : .minutesLeft(minutes)
    }
}

/// How long the wait still is, from how fast this phone has been so far.
///
/// Nothing is said until enough photographs have been timed to know, and what
/// is said is in whole minutes, rounded up: finishing early is a pleasure and
/// finishing late is a broken promise. It comes down as fast as the work does.
/// It goes up one minute at a time and never twice in quick succession,
/// because a countdown that jumps about is not believed.
public struct WaitEstimate: Equatable, Sendable {
    /// Photographs timed before a number may be said at all.
    public static let photographsNeeded = 128
    /// Speed is judged on this many of the latest ones, so a phone that slows
    /// down as it warms is noticed.
    static let window = 256
    static let secondsBetweenRises = 20.0

    /// Whole minutes, rounded up. nil until there is something to go by.
    public private(set) var minutesLeft: Int?

    private var timed = 0
    private var gaps: [Double] = []
    private var lastAt: Double?
    private var roseAt = -Double.infinity

    public init() {}

    /// How many photographs still have to be looked at, for a chapter that needs
    /// `wanted` more it can use. Each one that is only in iCloud is replaced by
    /// another, so with most of a library there, nearly all of it is gone through.
    ///
    /// - Parameter looked: how many have been tried so far.
    /// - Parameter failed: how many of those could not be looked at.
    /// - Parameter untried: how many this library has left to try.
    public static func leftToLook(
        wanted: Int, looked: Int, failed: Int, untried: Int
    ) -> Double {
        let untried = Double(max(0, untried)), wanted = Double(max(0, wanted))
        guard failed > 0, looked > 0 else { return min(wanted, untried) }
        let usable = Double(max(0, looked - failed)) / Double(looked)
        return usable * untried <= wanted ? untried : wanted / usable
    }

    /// The clock stops while the app is away, and what it missed is not speed.
    public mutating func interrupted() { lastAt = nil }

    /// One more photograph has been looked at.
    ///
    /// - Parameter now: seconds on a clock that only goes forward.
    /// - Parameter remaining: the work left, in photographs' worth.
    /// - Parameter finishing: seconds of work after the last photograph.
    public mutating func looked(
        at now: Double, remaining: Double, finishing: Double = 0
    ) {
        if let lastAt {
            timed += 1
            gaps.append(max(0, now - lastAt))
            if gaps.count > Self.window { gaps.removeFirst(gaps.count - Self.window) }
        }
        lastAt = now
        guard timed >= Self.photographsNeeded else { return }
        let perPhotograph = gaps.reduce(0, +) / Double(gaps.count)
        let seconds = perPhotograph * max(0, remaining) + finishing
        let minutes = max(1, Int((seconds / 60).rounded(.up)))
        guard let said = minutesLeft, minutes > said else {
            minutesLeft = minutes
            return
        }
        guard now - roseAt >= Self.secondsBetweenRises else { return }
        minutesLeft = said + 1
        roseAt = now
    }
}

/// What the wait screen may show of a feed that is still being made.
///
/// The feed opens with its best posts, and they are met there for the first
/// time. A sketch made half way through the wait knows most of them already,
/// near its own top, so the globe tells the other end of it. What the sketch
/// could not know is put right when the feed is ready.
public enum WaitStories {
    /// How many posts a reader meets before anything the globe has shown.
    public static let kept = 10

    /// The globe's stories, in the order it tells them.
    public static func tellable(_ queue: [PostSpec]) -> [PostSpec] {
        // With so few there would be nothing else to tell.
        guard queue.count > kept * 2 else { return queue.reversed() }
        return queue.suffix(kept).reversed()
    }

    /// The feed with every post the globe has shown a photograph of moved out
    /// of the opening. Nothing else changes order.
    public static func holdingBack(
        _ queue: [PostSpec], told: Set<String>
    ) -> [PostSpec] {
        guard queue.count > kept * 2, !told.isEmpty else { return queue }
        var opening: [PostSpec] = []
        var later: [PostSpec] = []
        var rest = queue[...]
        while opening.count < kept, let post = rest.popFirst() {
            if told.isDisjoint(with: post.orderedAssetIDs) {
                opening.append(post)
            } else {
                later.append(post)
            }
        }
        return opening + later + rest
    }
}
