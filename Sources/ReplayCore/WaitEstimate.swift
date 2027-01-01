import Foundation

/// The one line under the number while a first feed is being made.
public enum WaitLine: Equatable, Sendable {
    case reading
    case minutesLeft(Int)
    case warm
    case photosIsBusy
    case resuming
    case finishing

    public var text: String {
        switch self {
        case .reading: "Choosing your first posts"
        case .minutesLeft(let minutes): "About \(minutes) minutes left. Keep Manstu open."
        case .warm: "Your phone is warm, so this is taking a little longer."
        case .photosIsBusy: "Photos is busy, so this is taking a little longer."
        case .resuming: "Picking up where it left off."
        case .finishing: "Finishing your feed"
        }
    }

    /// Only one thing is said at a time, and the most certain one wins.
    public static func current(
        isFinishing: Bool, hasJustResumed: Bool, isWarm: Bool,
        isStandingStill: Bool = false, photosIsSilent: Bool = false, estimate: WaitEstimate
    ) -> WaitLine {
        // Too hot to go on, so any time left would be counted from nowhere. So it would while
        // Photos answers nothing at all.
        if isStandingStill { return .warm }
        if photosIsSilent, !hasJustResumed { return .photosIsBusy }
        if isFinishing { return .finishing }
        if hasJustResumed { return .resuming }
        guard let minutes = estimate.minutesLeft else { return isWarm ? .warm : .reading }
        // The last minute is not counted, and not explained either.
        if minutes <= 1 { return .reading }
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
/// near its own top, so the globe tells the best of the other half. What the
/// sketch could not know is put right when the feed is ready.
public enum WaitStories {
    /// How many posts a reader meets before anything the globe has shown.
    public static let kept = 10
    /// More than are told while the usual feed is made. Each has to be read before it
    /// is shown, and the opening waits for the same reader.
    public static let atOnce = 6
    /// With fewer left, the next sketch is asked for more.
    public static let few = 3

    /// The globe's stories, the one to tell first in front.
    public static func tellable(
        _ queue: [PostSpec], told: Set<String> = [], gladness: (String) -> Double
    ) -> [PostSpec] {
        // An early arrangement has few posts, all of them from the best days. The
        // feed is going to open with those, so there is nothing to tell yet.
        guard queue.count > kept * 2 else { return [] }
        let half = queue.dropFirst(max(kept, queue.count / 2))
            .filter { post in
                told.isDisjoint(with: post.orderedAssetIDs)
                    && !post.orderedAssetIDs.contains { gladness($0) == -.infinity }
            }
        let glad = half.map { post -> Double in
            post.orderedAssetIDs.map(gladness).max() ?? 0
        }
        let order = half.indices.sorted {
            glad[$0] == glad[$1] ? $0 < $1 : glad[$0] > glad[$1]
        }
        return order.prefix(atOnce).map { half[$0] }
    }

    /// How glad somebody would be to see this photograph come out of the earth: as the
    /// feed itself likes it (`RankingResult.worth`), and more when there is a face to
    /// see again, or an animal. Never of a hard day, and then nothing of its post is told.
    public static func gladness(
        of signal: VisionSignals, worth: Double?, isClip: Bool
    ) -> Double {
        guard !HardDays.Picture(signal).isHard else { return -.infinity }
        let hasSomebody = !signal.faceRects.isEmpty || signal.framing?.people.isEmpty == false
        let hasAnimal = signal.framing?.animals.isEmpty == false
        return (worth ?? signal.aestheticScore) + (hasSomebody ? 0.2 : hasAnimal ? 0.1 : 0)
            // Of a clip the rest would have to be looked at first, which takes a lane
            // for as long as five photographs do.
            - (isClip ? 1 : 0)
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
