import Foundation

/// HOW LONG A FEED MAY STAY A DRAFT.
///
/// A first indexing pass is local-only on every phone, so a library with
/// photographs in iCloud finishes its pass with assets still deferred. While
/// any are, the feed past the reader's lock is a draft: the reveal lookahead
/// is 0 and every later pass may rebuild everything nobody has read, so the
/// pass that finally brings those assets home can fix an opening assembled
/// without them.
///
/// THE PROBLEM THAT RULE HAS ON ITS OWN. Nothing empties the deferred queue
/// except a pass `DeferredFetchGate` has cleared — an unmetered network AND
/// external power. Most phones meet that nightly. A phone on a metered plan
/// that is never plugged in on Wi-Fi never meets it at all, and there is no
/// other exit: the deferred entries are removed only where an asset is
/// actually scored. So "the feed is provisional while assets are deferred"
/// is, for that user, "the feed is provisional forever" — permanent lookahead
/// 0 with no settled margin ahead of the thumb, and a wholesale rebuild of
/// everything past the lock on every index pass. They would open the app to a
/// different feed every launch for the life of the install.
///
/// So the draft expires. After `deferredDraftLifetime` with no progress the
/// feed finalizes and behaves exactly as a complete library's feed does. If
/// those assets ever do arrive they join by appending, the way a photograph
/// taken this morning joins.
///
/// PROGRESS RESTARTS THE CLOCK, EXPIRY IS FINAL. A heal arriving in
/// instalments must never be cut off half done, so any fall in the deferred
/// count buys the full window again. But an expired draft is never restamped:
/// a feed that has already finalized — reveal retired, lock released — going
/// provisional again would hand the next pass permission to rebuild posts the
/// reader has read, which is the one thing none of this may ever do.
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
