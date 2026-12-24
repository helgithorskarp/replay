import Foundation

/// THE OVERNIGHT PASS: what a background window is for, and when to ask for
/// the next one.
///
/// A large roll does not finish scoring in one sitting, so the rest of it
/// happens while the phone is on its charger.
///
/// ## WHY A VALUE TYPE, AND WHY HERE
///
/// Every decision below is arithmetic over facts the app already knows, and
/// none of it needs a `BGTaskScheduler`, a `ProcessInfo`, or a device. Kept in
/// `ReplayCore` it is covered by `swift test` on the Mac; kept inside
/// `BackgroundIndexing` it would be covered by nothing at all, which is how a
/// schedule that postponed itself for ever survived for months.
///
/// ## WHAT THIS FILE REFUSES TO PROMISE
///
/// iOS grants background windows on its own terms — budget, usage history,
/// thermal state, Low Power Mode, and whether the user has opened the app
/// lately. Nothing here can make a window happen. What it can do is make sure
/// that (a) a request is always outstanding, (b) the request asks for the
/// soonest floor its actual remaining work justifies rather than a reflexive
/// day, and (c) a window that arrives with nothing to do is handed straight
/// back instead of re-deriving work that is already done. The measurement of
/// what iOS really grants is the trace's job, not this file's — see
/// `bg.submit` / `bg.window.*` in `FirstOpenTrace`.
public enum BackgroundPassPolicy {

    // MARK: - what is left to do

    /// Everything the schedule and the window dispatcher need to know about
    /// unfinished work. Deliberately flat and `Sendable`: it is read on the
    /// main actor and reasoned about in tests.
    public struct WorkState: Equatable, Sendable {
        /// Assets in the library with no entry in the scoring checkpoint.
        public var unscoredAssetCount: Int
        /// A full pass has completed at least once.
        public var firstPassComplete: Bool
        /// PhotoKit reported changes that were parked rather than indexed.
        public var hasDeferredLibraryChange: Bool
        /// Assets whose pixels live in iCloud, waiting for Wi-Fi + charger.
        public var hasDeferredFetchWork: Bool

        public init(
            unscoredAssetCount: Int = 0,
            firstPassComplete: Bool = false,
            hasDeferredLibraryChange: Bool = false,
            hasDeferredFetchWork: Bool = false
        ) {
            self.unscoredAssetCount = unscoredAssetCount
            self.firstPassComplete = firstPassComplete
            self.hasDeferredLibraryChange = hasDeferredLibraryChange
            self.hasDeferredFetchWork = hasDeferredFetchWork
        }

        /// Scoring has something to do. `hasDeferredFetchWork` counts: those
        /// assets were seen and skipped, and the pass that brings them home is
        /// the indexing pass.
        public var scoringHasWork: Bool {
            !firstPassComplete
                || unscoredAssetCount > 0
                || hasDeferredLibraryChange
                || hasDeferredFetchWork
        }
    }

    // MARK: - what a window should spend itself on

    /// What a granted window should do, decided BEFORE it starts.
    ///
    /// The question is asked at all because `indexLibrary` is not free on a
    /// library that is already scored: it still pays the metadata fetch, the
    /// record index and a whole pipeline rerun — minutes on a 15,000-asset
    /// roll — to arrive at the feed that already exists.
    public enum Work: String, Equatable, Sendable {
        /// Nothing outstanding. The window is handed straight back.
        case none
        /// Assets to score, or changes and iCloud originals to bring in.
        case scoring
    }

    public static func work(for state: WorkState) -> Work {
        state.scoringHasWork ? .scoring : .none
    }

    // MARK: - the next request

    /// A `BGProcessingTaskRequest` in the abstract.
    public struct Request: Equatable, Sendable {
        /// Seconds from now for `earliestBeginDate`. A FLOOR, never a
        /// promise: the system may exceed it by as much as it likes, and on a
        /// phone with a poor background budget it routinely will.
        public var earliestBeginDelay: TimeInterval
        public var requiresExternalPower: Bool
        public var requiresNetworkConnectivity: Bool
        /// Recorded in the trace so a night with no window can be told apart
        /// from a night the app never asked for one.
        public var reason: Reason

        public enum Reason: String, Equatable, Sendable {
            case firstPassUnfinished
            case scoringIncomplete
            case deferredFetch
            case settled
        }

        public init(
            earliestBeginDelay: TimeInterval,
            requiresExternalPower: Bool,
            requiresNetworkConnectivity: Bool,
            reason: Reason
        ) {
            self.earliestBeginDelay = earliestBeginDelay
            self.requiresExternalPower = requiresExternalPower
            self.requiresNetworkConnectivity = requiresNetworkConnectivity
            self.reason = reason
        }
    }

    /// A library that has never been read through once. Fifteen minutes, so
    /// the pass lands in the night the phone is put on the charger rather than
    /// the next one.
    public static let unfinishedDelay: TimeInterval = 15 * 60
    /// Real work outstanding on a settled library. Hours, not a day.
    public static let outstandingDelay: TimeInterval = 2 * 60 * 60
    /// Nothing to do but look again tomorrow.
    public static let settledDelay: TimeInterval = 24 * 60 * 60

    /// The request the app should have outstanding for this state.
    ///
    /// The ordering is by urgency: a feed the owner cannot read yet, then the
    /// queue that needs the network, then the rest of the scoring, and
    /// tomorrow when nothing is left.
    public static func request(for state: WorkState) -> Request {
        let power = true
        if !state.firstPassComplete {
            return Request(
                earliestBeginDelay: unfinishedDelay,
                requiresExternalPower: power,
                requiresNetworkConnectivity: false,
                reason: .firstPassUnfinished
            )
        }
        if state.hasDeferredFetchWork {
            return Request(
                earliestBeginDelay: outstandingDelay,
                requiresExternalPower: power,
                requiresNetworkConnectivity: true,
                reason: .deferredFetch
            )
        }
        if state.unscoredAssetCount > 0 || state.hasDeferredLibraryChange {
            return Request(
                earliestBeginDelay: outstandingDelay,
                requiresExternalPower: power,
                requiresNetworkConnectivity: false,
                reason: .scoringIncomplete
            )
        }
        return Request(
            earliestBeginDelay: settledDelay,
            requiresExternalPower: power,
            requiresNetworkConnectivity: false,
            reason: .settled
        )
    }

    // MARK: - whether a window may be spent at all

    /// WHETHER A GRANTED WINDOW MAY BE SPENT ON A FIRST PASS NOBODY FINISHED.
    ///
    /// `prepareForBackgroundPass` refuses a window unless the reader has been
    /// shown a feed, and the reason is good: a FIRST index belongs in front of
    /// them, where the loading screen explains what the phone is doing. It was
    /// written as `lastCompletedAt != nil`, that was found to refuse every
    /// window on exactly the phones with the most work left — the owner's had
    /// scored 1,768 of 5,040 and had never once finished — and it was widened
    /// to "or the reveal has opened", which was the correct reading of the
    /// intent at the time.
    ///
    /// Then the first-pass hold welded the reveal shut for the whole of every
    /// first pass, and that widening silently became the original bug again:
    /// an interrupted first pass is, by construction, one where
    /// `lastCompletedAt == nil` AND `isOpen == false`, so a big roll that
    /// cannot finish in one sitting is refused background windows FOR EVER.
    /// The overnight pass this whole file exists for could never run on the
    /// only phone that needed it.
    ///
    /// The third clause is what the other two were always trying to say. A
    /// pass that has scored enough to have cleared the reveal's own
    /// eligibility arithmetic is no longer a cold start being explained by a
    /// loading screen: it is a long tail, and a long tail is work that should
    /// stop being the user's wait. The threshold is DERIVED — it is the gate's
    /// own target, the same number the loading bar is drawn against — rather
    /// than a count somebody picked, so it moves with the roll instead of
    /// fitting one.
    ///
    /// `REPLAY_DISABLE=bg.finishesAnInterruptedFirstPass` restores the shipped
    /// refusal.
    public static func admitsWindow(
        firstPassComplete: Bool,
        revealIsOpen: Bool,
        scoredAssetCount: Int,
        revealEligibilityTarget: Int
    ) -> Bool {
        if firstPassComplete || revealIsOpen { return true }
        guard !RuleSwitches.isDisabled("bg.finishesAnInterruptedFirstPass")
        else { return false }
        // A target of zero means the plan is not known — a cold process that
        // has never held a library. Nothing has been scored against it either,
        // so this is a refusal by arithmetic rather than a special case.
        guard revealEligibilityTarget > 0 else { return false }
        return scoredAssetCount >= revealEligibilityTarget
    }

    // MARK: - replacing a pending request

    /// Whether an already-pending request may be left exactly where it is.
    ///
    /// **THE POINT IS WHAT THIS REFUSES TO DO.** `scheduleNextPass()` runs on
    /// every transition to `.active`. The original implementation cancelled
    /// the outstanding request and submitted a fresh one dated 24 hours from
    /// that moment, so a user who opened Replay once a day reset the clock for
    /// ever and the task was never once eligible. The whole feature was dead
    /// and looked fine, because the plist wiring was correct.
    ///
    /// So the only two grounds for replacing a pending request are that it
    /// begins LATER than the current state justifies, or that its network
    /// requirement no longer matches. Both directions of the network test
    /// matter: a request that still demands connectivity for a deferred queue
    /// that has since drained is strictly harder for the system to satisfy
    /// than the one we now want.
    ///
    /// - Parameter pendingBeginsIn: seconds from now until the pending
    ///   request's `earliestBeginDate`. Negative when it is already eligible.
    public static func pendingIsAdequate(
        pendingBeginsIn: TimeInterval,
        pendingRequiresNetwork: Bool,
        wanted: Request,
        slack: TimeInterval = 60
    ) -> Bool {
        guard pendingRequiresNetwork == wanted.requiresNetworkConnectivity
        else { return false }
        return pendingBeginsIn <= wanted.earliestBeginDelay + slack
    }
}

// MARK: - the window

/// Why a background window stopped. Written to the trace verbatim, so a night
/// that ran out of time can be told apart from a night that finished.
public enum BackgroundWindowOutcome: String, Equatable, Sendable {
    /// Nothing left to do.
    case completed
    /// The system took the window back (`expirationHandler`).
    case expired
    /// The pass was cancelled from outside (the user opened the app).
    case cancelled
}
