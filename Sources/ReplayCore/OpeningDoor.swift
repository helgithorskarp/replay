import Foundation

/// When a first feed may open.
///
/// The chapter is arranged while it is still being looked at, and the feed opens
/// on the first arrangement whose opening posts stand. So nobody waits for a last
/// photograph that would have changed nothing, and there is no pause at the end
/// in which the feed is put together: it already was.
public struct OpeningDoor: Sendable {
    /// Photographs looked at before the first arrangement. It is never opened on
    /// while there is more to look at. It knows most of the days the feed will open
    /// with, so their words can be read, and the rest of those days looked at, while
    /// the scan goes on.
    public var firstArrangement = 160

    /// Posts there have to be for each one promised.
    ///
    /// The plan takes the best days first, so once eight posts are picked from
    /// thirty, more days hardly change which eight. With three for each one, dull
    /// photographs still got in among the eight. A library full of great days is
    /// there after 200 photographs, most need 400.
    public var choice = 4

    /// A phone that looks quickly uses this long to look further, up to
    /// `DeviceFeedDefaults.chapterFrames`: more to choose from, at no price
    /// anybody notices. A slow one is past it when it has enough to open on.
    public var patience: TimeInterval = 15

    public init() {}

    public static let standard = OpeningDoor()

    /// How many have to be looked at before the next arrangement is worth its
    /// second or two, after one that made `posts` of `looked`: about as many as it
    /// takes to have enough posts, and a third more at the most. One is always made
    /// of a whole chapter.
    public func nextArrangement(after looked: Int, posts: Int) -> Int {
        guard looked > 0 else { return firstArrangement }
        let wanted = DeviceFeedDefaults.openingPosts * choice
        var next = looked + looked / 3
        if posts > 0, posts < wanted {
            next = min(next, max(looked + looked / 12, looked * wanted / posts))
        }
        let chapter = DeviceFeedDefaults.chapterFrames
        return looked < chapter ? min(next, chapter) : next
    }

    /// Whether the posts an arrangement opens with can be promised.
    ///
    /// - Parameter posts: how many posts it made.
    /// - Parameter looked: how many photographs it was made of.
    /// - Parameter waited: seconds since the first of them was looked at.
    /// - Parameter nothingIsLeft: there is not one more photograph to look at.
    public func stands(
        posts: Int, looked: Int, waited: TimeInterval, nothingIsLeft: Bool
    ) -> Bool {
        if nothingIsLeft { return true }
        let promised = DeviceFeedDefaults.openingPosts
        guard looked > firstArrangement, posts >= promised else { return false }
        // Past a point, waiting on is worse than choosing from fewer.
        if looked >= DeviceFeedDefaults.chapterFrames { return true }
        return posts >= promised * choice && waited >= patience
    }

    /// About how many photographs it will have taken when the door opens, for the
    /// line that says how long the wait still is.
    ///
    /// - Parameter posts, arranged: what the last arrangement made of how many
    ///   photographs. Zero before the first.
    /// - Parameter looked: how many have been looked at by now.
    /// - Parameter inThisRun: how many of those since the app was opened.
    /// - Parameter waited: seconds since then.
    public func enoughToOpen(
        posts: Int, arranged: Int, looked: Int, inThisRun: Int, waited: TimeInterval
    ) -> Int {
        let wanted = DeviceFeedDefaults.openingPosts * choice
        // Half of the chapter until a first arrangement has been made.
        var enough = DeviceFeedDefaults.chapterFrames / 2
        if posts > 0, arranged > 0 { enough = arranged * wanted / posts }
        // A quick phone goes on until its patience is up.
        if waited > 1, waited < patience {
            let pace = Double(inThisRun) / waited
            enough = max(enough, looked + Int(pace * (patience - waited)))
        }
        return min(DeviceFeedDefaults.chapterFrames, max(enough, firstArrangement))
    }
}
