import Foundation

/// How long a feed may stay a draft.
///
/// A first indexing pass is local only, so a library with photographs in
/// iCloud finishes with assets still deferred. While any are, the feed past
/// the reader's lock is a draft: the reveal lookahead is 0 and a later pass may
/// rebuild everything unread, so the pass that brings those assets home can
/// fix an opening assembled without them.
///
/// The deferred queue empties only through a pass `DeferredFetchGate` has
/// cleared (an unmetered network and external power). A phone that never meets
/// that would stay provisional for ever and rebuild the unread feed on every
/// pass. So the draft expires: after `deferredDraftLifetime` with no progress
/// the feed finalizes, and later arrivals append like new photographs.
///
/// Progress restarts the clock, so a heal arriving in instalments is not cut
/// off. Expiry is final: a finalized feed never goes provisional again, which
/// would let the next pass rebuild posts the reader has read.
public enum DeferredDraftPolicy {
    /// What the checkpoint remembers about the draft. `nil` on both counts is
    /// "no draft" — either the library is complete or nothing has completed a
    /// pass yet.
    public struct State: Equatable, Sendable {
        public var startedAt: Date?
        public var assetCount: Int?

        public init(startedAt: Date? = nil, assetCount: Int? = nil) {
            self.startedAt = startedAt
            self.assetCount = assetCount
        }
    }

    /// Whether the deferred heal is still plausibly on its way.
    ///
    /// An unstamped draft is live: the pass that created it is the one
    /// running now, and a draft created this instant is as live as it gets.
    /// This is also what every checkpoint written before the field existed
    /// decodes to, so an upgrade gets a full window rather than an instantly
    /// expired feed.
    public static func isLive(
        _ state: State,
        now: Date,
        configuration: TuningConfiguration
    ) -> Bool {
        guard let startedAt = state.startedAt else { return true }
        return now.timeIntervalSince(startedAt)
            < max(0, configuration.deferredDraftLifetime)
    }

    /// The state after a completed pass observed `deferredAssetCount`.
    public static func advance(
        _ state: State,
        deferredAssetCount: Int,
        now: Date,
        configuration: TuningConfiguration
    ) -> State {
        guard deferredAssetCount > 0 else { return State() }
        var next = state
        if state.startedAt == nil {
            next.startedAt = now
        } else if isLive(state, now: now, configuration: configuration),
                  let previous = state.assetCount,
                  deferredAssetCount < previous {
            next.startedAt = now
        }
        next.assetCount = deferredAssetCount
        return next
    }
}
