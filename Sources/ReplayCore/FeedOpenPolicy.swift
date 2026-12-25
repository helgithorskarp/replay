import Foundation

/// WHERE THE FEED OPENS, and the one complaint it answers, verbatim: *"i had
/// to scroll fucking up to go to the top"*.
///
/// The feed used to resume unconditionally. Every launch, for the life of the
/// install, landed the reader wherever they had last settled — which is right
/// for a session interrupted by a phone call and wrong for every other launch
/// there is. A memories feed opens at its best page; the reader chose to leave
/// yesterday's position behind by leaving.
///
/// So resuming is now the exception and it has to earn itself twice:
///
///  1. **The app was recently active.** `feedResumeWindow` is the whole rule —
///     inside it the launch is the same session by feel (a glance at a
///     message, a photograph taken, the phone put down on a table), outside it
///     the reader is coming back to the feed rather than back to a place in
///     it.
///  2. **The post is still there.** A rebuilt queue — an epoch retirement, a
///     hide, a pass that dropped the post's media — has no such position to
///     return to, and the old code's silent fallback to index 0 is the right
///     answer here too.
///
/// `REPLAY_DISABLE=feed.opensAtTheTop` restores resume-always, which is the
/// behaviour every build before this one had.
public enum FeedOpenPolicy {
    /// The page the pager is to be PLACED on for this launch. Never travelled
    /// to: see `FeedPagerView.Coordinator.hasPlacedInitialPage`. An animated
    /// arrival at a resumed position is the feed scrolling itself in front of
    /// the reader, which reads as the bug it is trying to fix.
    public enum Opening: Equatable, Sendable {
        case top
        case resume(postID: String)

        public var isResume: Bool {
            if case .resume = self { return true }
            return false
        }

        /// The id to place on, or `nil` for "whatever the feed's first page is".
        public var postID: String? {
            if case let .resume(id) = self { return id }
            return nil
        }
    }

    /// - Parameters:
    ///   - resumePostID: the last reader-driven settle of the previous session,
    ///     as persisted. Only a thumb (or a VoiceOver page turn, which is a
    ///     thumb by another name) ever writes one; the feed putting a post on
    ///     screen by itself does not.
    ///   - resumePostIsInQueue: whether that post survived into the feed the
    ///     reader is about to be shown.
    ///   - lastActiveAt: when the app last left the foreground.
    ///   - opensAtTheTop: the rule itself. `false` is the pre-existing
    ///     resume-always behaviour, kept whole for the ablation.
    public static func opening(
        resumePostID: String?,
        resumePostIsInQueue: Bool,
        lastActiveAt: Date?,
        now: Date,
        opensAtTheTop: Bool,
        configuration: TuningConfiguration
    ) -> Opening {
        guard let resumePostID, !resumePostID.isEmpty, resumePostIsInQueue else {
            return .top
        }
        guard opensAtTheTop else { return .resume(postID: resumePostID) }
        return isNewVisit(
            lastActiveAt: lastActiveAt, now: now, configuration: configuration
        ) ? .top : .resume(postID: resumePostID)
    }

    /// Whether somebody coming back begins again rather than carrying on.
    ///
    /// Nothing recorded, and a stamp in the future (a clock change, a restore
    /// from backup), both begin again: there is no last place worth trusting.
    public static func isNewVisit(
        lastActiveAt: Date?, now: Date, configuration: TuningConfiguration
    ) -> Bool {
        guard let lastActiveAt else { return true }
        let away = now.timeIntervalSince(lastActiveAt)
        return away < 0 || away > configuration.feedResumeWindow
    }
}
