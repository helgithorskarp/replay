import Foundation

/// THE OVERNIGHT PASS HAS TO FINISH WITHOUT HIM, AND IT NEVER HAS.
///
/// Three feeds have now been pulled off the owner's phone and not one of them
/// carried a model caption. The reason is not the writer: it is that the pass
/// that would have run the writer has never once reached its end on that
/// device. It is pocket-starved (the foreground pass dies when he leaves the
/// app), it was wiped once, it was restarted once — and the background window
/// that exists precisely for this could not finish it either, for two reasons
/// this file and its two callers exist to fix:
///
///   1. **The window ended when scoring ended.** `BGProcessingTask` was
///      completed the instant `indexLibrary` returned. The caption sweep is a
///      detached worker armed at the end of that pass, so it was handed a
///      process that was already being suspended. Zero posts, every night.
///   2. **A finished library asked to be woken tomorrow.** The schedule keys
///      on scoring alone. A phone that has scored everything and described
///      nothing looks "settled" and gets the 24-hour floor — so the one state
///      the owner is actually in is the state that gets the least attention.
///
/// ## WHY A VALUE TYPE, AND WHY HERE
///
/// Every decision below is arithmetic over facts the app already knows, and
/// none of it needs a `BGTaskScheduler`, a `ProcessInfo`, or a device. Kept in
/// `ReplayCore` it is covered by `swift test` on the Mac; kept inside
/// `BackgroundIndexing` it would be covered by nothing at all, which is how
/// the dead-scheduling bug in that file's own header comment survived for
/// months.
///
/// ## WHAT THIS FILE REFUSES TO PROMISE
///
/// iOS grants background windows on its own terms — budget, usage history,
/// thermal state, Low Power Mode, and whether the user has opened the app
/// lately. Nothing here can make a window happen. What it can do is make sure
/// that (a) a request is always outstanding, (b) the request asks for the
/// soonest floor its actual remaining work justifies rather than a reflexive
/// day, and (c) whatever window does arrive is spent on the work that is
/// actually left rather than on re-deriving work that is already done. The
/// measurement of what iOS really grants is the trace's job, not this file's —
/// see `bg.submit` / `bg.window.*` in `FirstOpenTrace`.
public enum BackgroundPassPolicy {

    // MARK: - what is left to do

    /// Everything the schedule and the window dispatcher need to know about
    /// unfinished work. Deliberately flat and `Sendable`: it is read on the
    /// main actor and reasoned about in tests.
    public struct WorkState: Equatable, Sendable {
        /// Assets in the library with no entry in the scoring checkpoint.
        public var unscoredAssetCount: Int
        /// Posts still holding a frame the describer has never looked at.
        ///
        /// IT COUNTED UNBLOOMED CAPTIONS until 0821 — posts whose words were
        /// written by something that had not seen the photograph. The words
        /// stopped waiting on anything the night they became a place and a
        /// date; what the sweep still buys is the EVIDENCE those frames owe
        /// the editor and the walls. Same question, same schedule, honest
        /// name.
        public var undescribedPostCount: Int
        /// Whether the describer's weights are on the device and loadable. No
        /// describer means the sweep cannot buy anything, and a schedule
        /// that keeps waking for it is a battery bill with no feed behind it.
        public var describerIsAvailable: Bool
        /// A full pass has completed at least once.
        public var firstPassComplete: Bool
        /// PhotoKit reported changes that were parked rather than indexed.
        public var hasDeferredLibraryChange: Bool
        /// Assets whose pixels live in iCloud, waiting for Wi-Fi + charger.
        public var hasDeferredFetchWork: Bool
        /// The last sweep window described at least one post. False after a
        /// window that walked the whole queue and changed nothing — see
        /// `request(for:)` for why that has to cost the schedule something.
        public var sweepMadeProgressLastWindow: Bool

        public init(
            unscoredAssetCount: Int = 0,
            undescribedPostCount: Int = 0,
            describerIsAvailable: Bool = false,
            firstPassComplete: Bool = false,
            hasDeferredLibraryChange: Bool = false,
            hasDeferredFetchWork: Bool = false,
            sweepMadeProgressLastWindow: Bool = true
        ) {
            self.unscoredAssetCount = unscoredAssetCount
            self.undescribedPostCount = undescribedPostCount
            self.describerIsAvailable = describerIsAvailable
            self.firstPassComplete = firstPassComplete
            self.hasDeferredLibraryChange = hasDeferredLibraryChange
            self.hasDeferredFetchWork = hasDeferredFetchWork
            self.sweepMadeProgressLastWindow = sweepMadeProgressLastWindow
        }

        /// The sweep has something to do AND something to do it with.
        public var sweepHasWork: Bool {
            undescribedPostCount > 0 && describerIsAvailable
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
    /// The `.sweep` case is the one that pays for this enum's existence. A
    /// window that runs `indexLibrary` on a fully scored library still pays
    /// the metadata fetch, the record index and a whole pipeline rerun —
    /// minutes on a 15,000-asset roll — before the sweep is armed at the very
    /// end. On the night where scoring is done and only the bloom is left,
    /// that is the entire window spent re-deriving a feed that already exists.
    public enum Work: String, Equatable, Sendable {
        /// Nothing outstanding. The window is handed straight back.
        case none
        /// Scoring only: there is no describer, or nothing to bloom.
        case scoring
        /// Skip indexing entirely and give the whole window to the bloom.
        case sweep
        /// Score first; if that finishes inside the window, bloom with what
        /// is left of it.
        case scoringThenSweep
    }

    public static func work(for state: WorkState) -> Work {
        switch (state.scoringHasWork, state.sweepHasWork) {
        case (true, true): .scoringThenSweep
        case (true, false): .scoring
        case (false, true): .sweep
        case (false, false): .none
        }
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
            case captionBloom
            case settled
            case sweepStalled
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
    /// The ordering is by urgency, and only the first two lines existed
    /// before: a feed the owner cannot read yet, then the network-bound
    /// deferred queue. The bloom is the new third — and it is genuinely third,
    /// not first, because unlike a first pass it is not standing between him
    /// and a feed. It is standing between him and a feed worth reading.
    ///
    /// ## THE STALL BRAKE
    ///
    /// `sweepMadeProgressLastWindow == false` drops straight to the settled
    /// floor. A post whose hero cannot be described — no weights, a provenance
    /// refusal, an asset evicted to iCloud — is stamped `template /
    /// sawDescription: false`, which is deliberately NOT finished, so it stays
    /// in `undescribedPostCount` for ever. Without this brake such a library
    /// would ask the system for a charger window every two hours until the
    /// phone was replaced, achieve nothing in each of them, and spend the
    /// app's entire background budget proving it. A night that blooms nothing
    /// buys the next attempt a day.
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
        if state.sweepHasWork {
            guard state.sweepMadeProgressLastWindow else {
                return Request(
                    earliestBeginDelay: settledDelay,
                    requiresExternalPower: power,
                    requiresNetworkConnectivity: false,
                    reason: .sweepStalled
                )
            }
            return Request(
                earliestBeginDelay: outstandingDelay,
                requiresExternalPower: power,
                requiresNetworkConnectivity: false,
                reason: .captionBloom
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

    // MARK: - what a finished window is allowed to conclude

    /// WHETHER THIS WINDOW'S RESULT IS EVIDENCE ABOUT THE LIBRARY.
    ///
    /// The stall brake above costs a night: a sweep that describes nothing drops
    /// the schedule to the 24-hour settled floor, on the argument that a
    /// library full of undescribable posts would otherwise ask for a charger
    /// window every two hours until the phone was replaced.
    ///
    /// That argument holds for exactly two endings. `.stalled` means a full
    /// lap changed nothing, and `.completed` with nothing described means the
    /// same thing from the other side — both are the library saying "there is
    /// nothing here I can describe". `.thermal`, `.expired` and `.cancelled`
    /// say nothing whatsoever about the library: they are the phone being hot,
    /// the system taking its window back, and the reader opening the app. A
    /// window cut off after ninety seconds has not proved anything, and until
    /// now it was read as proof — so one hot night bought the next day of
    /// silence, on a phone that had thousands of posts waiting to be written.
    ///
    /// Returns `nil` when the window is not evidence, meaning "leave the brake
    /// exactly where the last window that WAS evidence left it".
    ///
    /// `REPLAY_DISABLE=bg.thermalIsNotAStall` restores the shipped conflation.
    public static func sweepProgressVerdict(
        outcome: BackgroundWindowOutcome,
        described: Int
    ) -> Bool? {
        if RuleSwitches.isDisabled("bg.thermalIsNotAStall") {
            return outcome == .cancelled ? nil : described > 0
        }
        switch outcome {
        case .completed, .stalled:
            return described > 0
        case .thermal, .expired, .cancelled:
            // A window that described anything before it was cut off is still
            // proof the library is describable — the brake is only ever
            // ARMED by an absence, so a positive count may speak.
            return described > 0 ? true : nil
        }
    }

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

// MARK: - thermal

/// `ProcessInfo.ThermalState` as a plain value, so window policy can be tested
/// without a device that is actually hot.
public enum ThermalLevel: Int, Comparable, Equatable, Sendable {
    case nominal = 0
    case fair = 1
    case serious = 2
    case critical = 3

    public static func < (lhs: ThermalLevel, rhs: ThermalLevel) -> Bool {
        lhs.rawValue < rhs.rawValue
    }

    /// Maps `ProcessInfo.ThermalState.rawValue`. Unknown future cases read as
    /// `.critical`: an unrecognised thermal state is not a reason to keep the
    /// neural engine busy on a phone in someone's bedroom.
    public init(processInfoRawValue: Int) {
        self = ThermalLevel(rawValue: processInfoRawValue) ?? .critical
    }
}

// MARK: - the window

/// Why a background window stopped. Written to the trace verbatim, because
/// "the pass did not finish" is the only fact anyone has ever had about this
/// phone and it explains nothing.
public enum BackgroundWindowOutcome: String, Equatable, Sendable {
    /// Nothing left to do.
    case completed
    /// The system took the window back (`expirationHandler`).
    case expired
    /// Too hot to keep going. The work that remains is rescheduled.
    case thermal
    /// A full lap over the queue changed nothing — every post that is still
    /// undescribed is undescribable right now.
    case stalled
    /// The pass was cancelled from outside (the user opened the app).
    case cancelled
}

/// Chunking and checkpoint discipline for one background window.
///
/// ## WHY CHUNKS AT ALL
///
/// `BGProcessingTask` does not tell you how long you have. It tells you when
/// you are out of time, by calling `expirationHandler`, and it gives you very
/// little after that — enough to stop, not enough to write a 13 MB index. So
/// the rule is not "budget the window", which is impossible, but "never be far
/// from a good checkpoint": a window that is taken back must lose at most one
/// chunk of work, never the night.
///
/// Two independent triggers, because the items are not uniform. Eight posts is
/// a fine chunk when each takes two seconds and a terrible one when a hero has
/// to come down from iCloud first; forty-five seconds is a fine chunk until
/// the describer is answering in 200 ms and the checkpoint is the expensive
/// part. Whichever comes first.
///
/// ## THERMAL
///
/// Scoring tolerates heat that inference does not. `SceneDescriber
/// .admitsInferenceNow()` already refuses at `.serious`, so a sweep that keeps
/// walking at `.serious` is a loop that fetches heroes and describes nothing;
/// scoring at `.serious` is merely slow. `.critical` stops everything — at
/// that point the phone is shedding load and we are part of what it is
/// shedding.
public struct BackgroundWindowController: Equatable, Sendable {

    /// Which kind of work the window is doing, which is what sets the thermal
    /// ceiling.
    public enum Phase: String, Equatable, Sendable {
        case scoring
        case sweep

        /// The highest thermal level at which this phase may continue.
        public var thermalCeiling: ThermalLevel {
            switch self {
            case .scoring: .serious
            case .sweep: .fair
            }
        }
    }

    /// The live facts, sampled by the caller at each decision point.
    public struct Conditions: Equatable, Sendable {
        /// The system called `expirationHandler`.
        public var expired: Bool
        /// Swift concurrency cancellation, i.e. something outside asked us to
        /// stop.
        public var cancelled: Bool
        public var thermal: ThermalLevel
        /// Seconds since the window opened, monotonic.
        public var elapsedSeconds: TimeInterval
        /// Items still outstanding for this phase.
        public var remainingItems: Int
        /// Items this phase has finished since the window opened. A lap that
        /// ends with this unchanged is a stall.
        public var completedItems: Int

        public init(
            expired: Bool = false,
            cancelled: Bool = false,
            thermal: ThermalLevel = .nominal,
            elapsedSeconds: TimeInterval = 0,
            remainingItems: Int = 0,
            completedItems: Int = 0
        ) {
            self.expired = expired
            self.cancelled = cancelled
            self.thermal = thermal
            self.elapsedSeconds = elapsedSeconds
            self.remainingItems = remainingItems
            self.completedItems = completedItems
        }
    }

    /// What the caller should do next.
    ///
    /// `.finish` ALWAYS implies a checkpoint first — there is no outcome where
    /// throwing away the work already done is correct, and making the caller
    /// remember that is how the tail of a pass gets lost.
    public enum Decision: Equatable, Sendable {
        case proceed
        case checkpointAndProceed
        case finish(BackgroundWindowOutcome)
    }

    /// Items between checkpoints.
    public static let checkpointEveryItems = 8
    /// Seconds between checkpoints.
    public static let checkpointEverySeconds: TimeInterval = 45

    public let phase: Phase
    private var itemsAtLastCheckpoint = 0
    private var secondsAtLastCheckpoint: TimeInterval = 0
    /// The value of `completedItems` when the current lap began. A lap that
    /// ends here has described nothing.
    private var itemsAtLapStart = 0
    private var laps = 0

    public init(phase: Phase) {
        self.phase = phase
    }

    /// Evaluated BEFORE each item (or each poll of a worker that runs its own
    /// loop). Order is by irreversibility: a window taken back cannot be
    /// argued with, cancellation is somebody's explicit instruction, heat is a
    /// physical limit, and only then does "is there anything left" get asked.
    public mutating func next(_ conditions: Conditions) -> Decision {
        if conditions.expired { return .finish(.expired) }
        if conditions.cancelled { return .finish(.cancelled) }
        if conditions.thermal > phase.thermalCeiling { return .finish(.thermal) }
        if conditions.remainingItems <= 0 { return .finish(.completed) }
        let itemsSince = conditions.completedItems - itemsAtLastCheckpoint
        let secondsSince = conditions.elapsedSeconds - secondsAtLastCheckpoint
        if itemsSince >= Self.checkpointEveryItems
            || secondsSince >= Self.checkpointEverySeconds {
            itemsAtLastCheckpoint = conditions.completedItems
            secondsAtLastCheckpoint = conditions.elapsedSeconds
            return .checkpointAndProceed
        }
        return .proceed
    }

    /// Called when the worker's own loop has drained and there is still work
    /// outstanding — the sweep's worker finishes a lap and exits rather than
    /// spinning. Returns whether another lap is worth arming.
    ///
    /// A lap that finished nothing is the terminal case: every post left is
    /// one nothing can describe right now, and arming again would walk the
    /// same queue to the same conclusion for the rest of the window.
    public mutating func shouldArmAnotherLap(
        completedItems: Int,
        maximumLaps: Int = 4
    ) -> Bool {
        defer {
            itemsAtLapStart = completedItems
            laps += 1
        }
        guard laps < maximumLaps else { return false }
        guard laps == 0 || completedItems > itemsAtLapStart else { return false }
        return true
    }
}
