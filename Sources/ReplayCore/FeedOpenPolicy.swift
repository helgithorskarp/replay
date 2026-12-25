import Foundation

/// Where the feed opens. A memories feed opens at its best page, so resuming
/// the reader's last position is the exception and needs both:
///
///  1. the app was recently active, within `feedResumeWindow`, so this is the
///     same session by feel;
///  2. the post is still there; a rebuilt queue (epoch retirement, hide, lost
///     media) falls back to the top.
///
/// `REPLAY_DISABLE=feed.opensAtTheTop` restores resume-always.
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
